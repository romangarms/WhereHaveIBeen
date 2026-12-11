import CoreLocation
import Foundation
import Synchronization
import Testing
@testable import WhereHaveIBeen

final class PubStubURLProtocol: URLProtocol {
    static let status = Mutex(200)
    static let requests = Mutex<[URLRequest]>([])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var recorded = request
        if let stream = request.httpBodyStream {
            stream.open()
            var body = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                if read <= 0 { break }
                body.append(buffer, count: read)
            }
            stream.close()
            recorded.httpBody = body
        }
        Self.requests.withLock { $0.append(recorded) }
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status.withLock { $0 }, httpVersion: nil, headerFields: [:])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("[]".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor
@Suite(.serialized)
struct LocationRecordingTests {
    private let credentials = Credentials(username: "Roman", password: "secret")
    private let fixTime = Date(timeIntervalSince1970: 1_765_000_000)

    private func location(lat: Double = 37.774929_4, lon: Double = -122.419415_6, acc: Double = 8.4,
                          speed: Double = 25, course: Double = 271.6, vacc: Double = 3.2) -> CLLocation {
        CLLocation(coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon), altitude: 15.7,
                   horizontalAccuracy: acc, verticalAccuracy: vacc, course: course, speed: speed, timestamp: fixTime)
    }

    private func context(trigger: OwnTracksMessage.Trigger? = nil, now: Date? = nil) -> OwnTracksMessage.Context {
        OwnTracksMessage.Context(username: "Roman", device: "whib-iphone", trigger: trigger, mode: .move,
                                 battery: 0.87, batteryState: 2, conn: "w",
                                 motionActivities: ["automotive"], now: now ?? fixTime)
    }

    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "outbox-\(UUID().uuidString).json")
    }

    @Test func messageMatchesOwnTracksFields() throws {
        let message = try #require(OwnTracksMessage(location: location(), context: context(trigger: .visit)))
        #expect(message.lat == 37.774929)
        #expect(message.lon == -122.419416)
        #expect(message.tst == 1_765_000_000)
        #expect(message.createdAt == nil)
        #expect(message.acc == 8)
        #expect(message.alt == 16)
        #expect(message.vac == 3)
        #expect(message.vel == 90)
        #expect(message.cog == 272)
        #expect(message.batt == 87)
        #expect(message.bs == 2)
        #expect(message.conn == "w")
        #expect(message.m == 2)
        #expect(message.t == .visit)
        #expect(message.tid == "NE")
        #expect(message.topic == "owntracks/roman/whib-iphone")

        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(message)) as? [String: Any])
        #expect(json["_type"] as? String == "location")
        #expect(json["t"] as? String == "v")
        #expect(json["motionactivities"] as? [String] == ["automotive"])
        #expect(json["created_at"] == nil)
    }

    @Test func unknownValuesAreLeftOut() throws {
        var ctx = context()
        ctx.battery = -1
        ctx.batteryState = 0
        ctx.motionActivities = []
        ctx.now = fixTime.addingTimeInterval(600)
        let message = try #require(OwnTracksMessage(location: location(speed: -1, course: -1, vacc: -1), context: ctx))
        #expect(message.vel == nil && message.cog == nil && message.vac == nil)
        #expect(message.batt == nil && message.bs == nil && message.motionactivities == nil)
        #expect(message.createdAt == 1_765_000_600)
    }

    @Test func invalidFixesAreNotPublished() {
        #expect(OwnTracksMessage(location: location(acc: -1), context: context()) == nil)
        #expect(OwnTracksMessage(location: location(lat: 0), context: context()) == nil)
        #expect(OwnTracksMessage(location: location(lat: 91), context: context()) == nil)
    }

    @Test func deviceSuffixIsSanitized() {
        #expect(LocationRecorder.sanitizedSuffix("My iPhone_17!") == "myiphone17")
        #expect(LocationRecorder.sanitizedSuffix("work-phone") == "work-phone")
    }

    @Test func outboxSurvivesRelaunch() async throws {
        let url = tempURL()
        let first = try #require(OwnTracksMessage(location: location(), context: context()))
        var second = first
        second.tst += 60
        let outbox = LocationOutbox(url: url)
        try await outbox.append(first)
        try await outbox.append(second)

        let reopened = LocationOutbox(url: url)
        #expect(await reopened.count == 2)
        #expect(await reopened.first == first)
        try await reopened.removeFirst()
        #expect(await LocationOutbox(url: url).first == second)
        await reopened.clear()
        #expect(await LocationOutbox(url: url).count == 0)
    }

    @Test func pubRequestMatchesOwnTracksHTTPMode() throws {
        let message = try #require(OwnTracksMessage(location: location(), context: context()))
        let request = try PubClient().request(for: message, device: "whib-iphone", credentials: credentials)
        #expect(request.url?.absoluteString == "https://mini.romangarms.com/pub")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == credentials.basicAuthorizationValue)
        #expect(request.value(forHTTPHeaderField: "X-Limit-U") == "roman")
        #expect(request.value(forHTTPHeaderField: "X-Limit-D") == "whib-iphone")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(try JSONDecoder().decode(OwnTracksMessage.self, from: request.httpBody ?? Data()) == message)
    }

    @Test func drainUploadsInOrderAndKeepsFailuresQueued() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PubStubURLProtocol.self]
        let outbox = LocationOutbox(url: tempURL())
        let defaults = try #require(UserDefaults(suiteName: "recorder-tests"))
        defaults.removePersistentDomain(forName: "recorder-tests")
        let recorder = LocationRecorder(defaults: defaults, credentials: InMemoryCredentialStore(credentials),
                                        outbox: outbox, pub: PubClient(session: URLSession(configuration: configuration)))
        let first = try #require(OwnTracksMessage(location: location(), context: context()))
        var second = first
        second.tst += 60
        try await outbox.append(first)
        try await outbox.append(second)

        PubStubURLProtocol.requests.withLock { $0 = [] }
        PubStubURLProtocol.status.withLock { $0 = 503 }
        await recorder.drain()
        #expect(recorder.queued == 2)
        #expect(recorder.lastError == "Server returned 503")
        #expect(PubStubURLProtocol.requests.withLock { $0.count } == 1)

        PubStubURLProtocol.requests.withLock { $0 = [] }
        PubStubURLProtocol.status.withLock { $0 = 200 }
        await recorder.drain()
        #expect(recorder.queued == 0)
        #expect(recorder.lastError == nil)
        let sent = PubStubURLProtocol.requests.withLock { $0 }.compactMap {
            try? JSONDecoder().decode(OwnTracksMessage.self, from: $0.httpBody ?? Data())
        }
        #expect(sent.map(\.tst) == [first.tst, second.tst])
        #expect(PubStubURLProtocol.requests.withLock { $0 }.allSatisfy {
            $0.value(forHTTPHeaderField: "X-Limit-D") == "whib-iphone"
        })
    }
}
