import CoreLocation
import CoreMotion
import Foundation
import Network
import Observation
import UIKit

/// Records the phone's location and uploads it to the recorder, ported from
/// the OwnTracks iOS app's `LocationManager` (monitoring modes, move-mode
/// filter and timer, visits) and `Connection` (persistent queue, HTTP POST).
/// See `OwnTracksLicense.swift`.
///
/// The manager has to exist from `didFinishLaunching`: iOS relaunches a
/// terminated app in the background for significant changes and visits and
/// only delivers them to a delegate set during launch.
@MainActor
@Observable
final class LocationRecorder: NSObject {
    static let shared = LocationRecorder()

    static let devicePrefix = "whib-"
    static let defaultDeviceSuffix = "iphone"
    /// OwnTracks' HTTP-mode defaults (`mindist_preference`, `mintime_preference`).
    static let moveMinDistance: CLLocationDistance = 200
    static let moveMinInterval: TimeInterval = 180
    private static let modeKey = "recorder.mode"
    private static let deviceSuffixKey = "recorder.deviceSuffix"

    private(set) var mode: TrackingMode
    private(set) var deviceSuffix: String
    private(set) var authorization: CLAuthorizationStatus = .notDetermined
    private(set) var queued = 0
    private(set) var lastUploadAt: Date?
    private(set) var lastFixAt: Date?
    private(set) var lastError: String?

    var device: String { Self.devicePrefix + deviceSuffix }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let credentials: any CredentialStore
    @ObservationIgnored private let outbox: LocationOutbox
    @ObservationIgnored private let pub: PubClient
    @ObservationIgnored private var manager: CLLocationManager?
    @ObservationIgnored private let motion = CMMotionActivityManager()
    @ObservationIgnored private var motionActivity: CMMotionActivity?
    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    @ObservationIgnored private var conn: String?
    @ObservationIgnored private var lastUsedLocation: CLLocation?
    @ObservationIgnored private var moveTimer: Timer?
    @ObservationIgnored private var draining = false
    @ObservationIgnored private var nextTrigger: OwnTracksMessage.Trigger?

    init(
        defaults: UserDefaults = .standard,
        credentials: any CredentialStore = KeychainCredentialStore(),
        outbox: LocationOutbox = LocationOutbox(),
        pub: PubClient = PubClient()
    ) {
        self.defaults = defaults
        self.credentials = credentials
        self.outbox = outbox
        self.pub = pub
        mode = defaults.string(forKey: Self.modeKey).flatMap(TrackingMode.init(rawValue:)) ?? .off
        deviceSuffix = defaults.string(forKey: Self.deviceSuffixKey) ?? Self.defaultDeviceSuffix
        super.init()
    }

    func start() {
        guard manager == nil else { return }
        let manager = CLLocationManager()
        manager.delegate = self
        self.manager = manager
        authorization = manager.authorizationStatus
        UIDevice.current.isBatteryMonitoringEnabled = true
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let conn = Self.connValue(path)
            let satisfied = path.status == .satisfied
            Task { @MainActor in self?.networkChanged(conn: conn, satisfied: satisfied) }
        }
        pathMonitor.start(queue: .main)
        apply(mode)
        Task { await drain() }
    }

    func setMode(_ newMode: TrackingMode) {
        mode = newMode
        defaults.set(newMode.rawValue, forKey: Self.modeKey)
        if newMode != .off, let manager, manager.authorizationStatus != .authorizedAlways {
            manager.requestAlwaysAuthorization()
        }
        apply(newMode)
        if newMode != .off {
            nextTrigger = .ping
            manager?.requestLocation()
        }
    }

    func setDeviceSuffix(_ suffix: String) {
        let cleaned = Self.sanitizedSuffix(suffix)
        deviceSuffix = cleaned.isEmpty ? Self.defaultDeviceSuffix : cleaned
        defaults.set(deviceSuffix, forKey: Self.deviceSuffixKey)
    }

    /// The recorder uses the device name as a directory name.
    static func sanitizedSuffix(_ raw: String) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-")
        return String(raw.lowercased().filter { allowed.contains($0) }.prefix(40))
    }

    func sendNow() {
        nextTrigger = .user
        manager?.requestLocation()
    }

    func appBecameActive() {
        if mode == .significant {
            manager?.requestLocation()
        }
        Task { await drain() }
    }

    func signOut() async {
        setMode(.off)
        await outbox.clear()
        queued = 0
        lastUploadAt = nil
        lastFixAt = nil
        lastError = nil
    }

    func refreshQueued() async {
        queued = await outbox.count
    }

    private func apply(_ mode: TrackingMode) {
        guard let manager else { return }
        moveTimer?.invalidate()
        moveTimer = nil
        manager.pausesLocationUpdatesAutomatically = false
        manager.allowsBackgroundLocationUpdates = mode != .off
        switch mode {
        case .move:
            manager.distanceFilter = kCLDistanceFilterNone
            manager.desiredAccuracy = kCLLocationAccuracyBest
            manager.startUpdatingLocation()
            // Continuous updates die with the process, and only these two
            // relaunch a terminated app, which then resumes move mode from
            // `start()`. Without them a night-time termination stops
            // recording until the app is next opened.
            manager.startMonitoringSignificantLocationChanges()
            manager.startMonitoringVisits()
            let timer = Timer(timeInterval: Self.moveMinInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.moveTimerFired() }
            }
            RunLoop.main.add(timer, forMode: .common)
            moveTimer = timer
        case .significant:
            manager.stopUpdatingLocation()
            manager.startMonitoringSignificantLocationChanges()
            manager.startMonitoringVisits()
        case .off:
            manager.stopUpdatingLocation()
            manager.stopMonitoringSignificantLocationChanges()
            manager.stopMonitoringVisits()
        }
        updateMotion()
    }

    private func updateMotion() {
        if mode != .off, CMMotionActivityManager.isActivityAvailable() {
            motion.startActivityUpdates(to: .main) { [weak self] activity in
                MainActor.assumeIsolated { self?.motionActivity = activity }
            }
        } else {
            motion.stopActivityUpdates()
            motionActivity = nil
        }
    }

    private func moveTimerFired() {
        guard let location = manager?.location else { return }
        lastUsedLocation = location
        publish(location, trigger: .timer)
    }

    private func networkChanged(conn: String?, satisfied: Bool) {
        self.conn = conn
        if satisfied { Task { await drain() } }
    }

    nonisolated private static func connValue(_ path: NWPath) -> String? {
        if path.status != .satisfied { return "o" }
        if path.usesInterfaceType(.wifi) { return "w" }
        if path.usesInterfaceType(.cellular) { return "m" }
        return nil
    }

    /// The same filter as OwnTracks' `didUpdateLocations`: time must advance,
    /// and in move mode the phone must have gone `moveMinDistance` since the
    /// last published fix.
    private func received(_ locations: [CLLocation]) {
        for location in locations {
            if let last = lastUsedLocation {
                if location.timestamp.timeIntervalSince(last.timestamp) <= 0 { continue }
                if mode == .move, nextTrigger == nil, location.distance(from: last) < Self.moveMinDistance { continue }
            }
            lastUsedLocation = location
            publish(location, trigger: nextTrigger)
            nextTrigger = nil
        }
    }

    private func publish(_ location: CLLocation, trigger: OwnTracksMessage.Trigger?) {
        guard mode != .off || trigger == .user else { return }
        Task {
            guard let username = try? await credentials.load()?.username else { return }
            let context = OwnTracksMessage.Context(
                username: username,
                device: device,
                trigger: trigger,
                mode: mode,
                battery: UIDevice.current.batteryLevel,
                batteryState: UIDevice.current.batteryState.rawValue,
                conn: conn,
                motionActivities: motionActivity.map(Self.activities),
                now: .now
            )
            guard let message = OwnTracksMessage(location: location, context: context) else { return }
            do {
                try await outbox.append(message)
                lastFixAt = location.timestamp
            } catch {
                lastError = error.localizedDescription
            }
            await drain()
        }
    }

    static func activities(_ activity: CMMotionActivity) -> [String] {
        var names: [String] = []
        if activity.stationary { names.append("stationary") }
        if activity.walking { names.append("walking") }
        if activity.running { names.append("running") }
        if activity.automotive { names.append("automotive") }
        if activity.cycling { names.append("cycling") }
        if activity.unknown { names.append("unknown") }
        return names
    }

    /// Uploads oldest first and stops at the first failure, like OwnTracks'
    /// queue. A background task keeps the app awake past the few seconds a
    /// location wake-up grants.
    func drain() async {
        guard !draining else { return }
        draining = true
        let task = UIApplication.shared.beginBackgroundTask(withName: "Upload locations")
        defer {
            draining = false
            if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
        }
        guard let creds = try? await credentials.load() else {
            queued = await outbox.count
            return
        }
        while let message = await outbox.first {
            do {
                try await pub.send(message, device: device, credentials: creds)
                try await outbox.removeFirst()
                lastUploadAt = .now
                lastError = nil
            } catch {
                lastError = error.localizedDescription
                break
            }
        }
        queued = await outbox.count
    }
}

extension LocationRecorder: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        MainActor.assumeIsolated {
            authorization = status
            apply(mode)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated { received(locations) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) {
        guard let location = manager.location else { return }
        MainActor.assumeIsolated { publish(location, trigger: .visit) }
    }

    /// `requestLocation()` raises an exception unless the delegate implements this.
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
