import CoreLocation
import Foundation

/// An OwnTracks `_type: location` message, built field for field the way the
/// OwnTracks iOS app does (`OwnTracking.waypointAsJSON` and
/// `OwnTracksAppDelegate.publishLocation`), so the recorder stores it exactly
/// as it stores OwnTracks uploads. See `OwnTracksLicense.swift`.
struct OwnTracksMessage: Codable, Sendable, Equatable {
    enum Trigger: String, Codable, Sendable {
        case ping = "p"
        case timer = "t"
        case visit = "v"
        case user = "u"
    }

    var type = "location"
    var lat: Double
    var lon: Double
    var tst: Int
    var createdAt: Int?
    var acc: Int?
    var alt: Int?
    var vac: Int?
    var vel: Int?
    var cog: Int?
    var batt: Int?
    var bs: Int?
    var conn: String?
    var m: Int?
    var motionactivities: [String]?
    var t: Trigger?
    var tid: String
    var topic: String

    enum CodingKeys: String, CodingKey {
        case type = "_type"
        case createdAt = "created_at"
        case lat, lon, tst, acc, alt, vac, vel, cog, batt, bs, conn, m, motionactivities, t, tid, topic
    }

    struct Context: Sendable, Equatable {
        var username: String
        var device: String
        var trigger: Trigger?
        var mode: TrackingMode
        var battery: Float?
        var batteryState: Int?
        var conn: String?
        var motionActivities: [String]?
        var now: Date
    }

    /// nil for the fixes OwnTracks refuses to publish: invalid or zero
    /// coordinates, or a negative (invalid) horizontal accuracy.
    init?(location: CLLocation, context: Context) {
        let coordinate = location.coordinate
        guard CLLocationCoordinate2DIsValid(coordinate),
              coordinate.latitude != 0, coordinate.longitude != 0,
              location.horizontalAccuracy >= 0 else { return nil }

        func whole(_ value: Double) -> Int? { value >= 0 ? Int(value.rounded()) : nil }

        lat = (coordinate.latitude * 1e6).rounded() / 1e6
        lon = (coordinate.longitude * 1e6).rounded() / 1e6
        tst = Int(location.timestamp.timeIntervalSince1970.rounded())
        let created = Int(context.now.timeIntervalSince1970.rounded())
        createdAt = abs(created - tst) > 1 ? created : nil
        acc = whole(location.horizontalAccuracy)
        alt = Int(location.altitude.rounded())
        vac = whole(location.verticalAccuracy)
        vel = location.speed >= 0 ? Int((location.speed * 3.6).rounded()) : nil
        cog = whole(location.course)
        batt = context.battery.flatMap { $0 >= 0 ? Int($0 * 100) : nil }
        bs = context.batteryState.flatMap { $0 == 0 ? nil : $0 }
        conn = context.conn
        m = context.mode.ownTracksValue
        motionactivities = context.motionActivities.flatMap { $0.isEmpty ? nil : $0 }
        t = context.trigger
        tid = Self.trackerID(for: context.device)
        topic = "owntracks/\(context.username.lowercased())/\(context.device)"
    }

    /// OwnTracks' default tracker ID (`Friend.effectiveTid`).
    static func trackerID(for device: String) -> String {
        String(device.suffix(2)).uppercased()
    }
}

enum TrackingMode: String, CaseIterable, Codable, Sendable {
    case off, significant, move

    var ownTracksValue: Int? {
        switch self {
        case .off: nil
        case .significant: 1
        case .move: 2
        }
    }
}
