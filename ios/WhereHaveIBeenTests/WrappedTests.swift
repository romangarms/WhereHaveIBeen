import Foundation
import MapKit
import Testing
@testable import WhereHaveIBeen

struct WrappedTests {
    private let now = Date(timeIntervalSince1970: 1_797_800_000)

    private func year() throws -> WrappedYear { try Fixtures.decode(WrappedYear.self, named: "wrapped") }
    private func group() throws -> WrappedGroup { try Fixtures.decode(WrappedGroup.self, named: "wrapped-group") }

    private func kickers(_ cards: [WrappedCard]) -> [String] {
        cards.compactMap { card in
            for case .kicker(let text) in card.blocks { return text }
            return nil
        }
    }

    @Test func fullStoryHasEveryCardInOrder() throws {
        let cards = WrappedStory.cards(me: try year(), group: try group(), now: now)
        #expect(kickers(cards) == [
            "WhereHaveIBeen Wrapped", "On the ground", "Month by month", "Longest drive", "Biggest day",
            "Highway 9 runs to Skidpad", "Top speed", "Stuck in traffic", "Places", "Where you spent your days",
            "Furthest from home", "In the air", "New roads", "Highest point", "Rush hour",
            "Everyone", "Together", "Highway 9, all of us", "The group's favourite places", "Group stats",
            "That was 2026",
        ])
        #expect(cards[1].blocks.contains(.big(value: "13,172", unit: "miles")))
        #expect(cards[5].blocks.contains(.lead("47 from San Jose · 47 from Santa Cruz")))
        #expect(cards[3].blocks.contains(.lead("Santa Cruz, California to Los Angeles, California")))
    }

    @Test func groupCardsAreLeftOutWithoutAGroup() throws {
        let cards = WrappedStory.cards(me: try year(), group: nil, now: now)
        #expect(!kickers(cards).contains("Everyone"))
        #expect(kickers(cards).last == "That was 2026")
    }

    @Test func accountWithoutDataDecodes() throws {
        let empty = try APIJSON.decoder.decode(WrappedYear.self, from: Data(#"{"year":2026,"empty":true}"#.utf8))
        #expect(!empty.hasData)
        #expect(try year().hasData)
    }

    @Test func withheldGroupFiguresDecode() throws {
        let json = #"{"year":2026,"contributors":2,"min_group":3,"ground_km":null,"busiest_day":null,"flights":null,"traffic_hours":null,"cities":null,"countries":null,"top_cities":[],"new_roads_km2":null,"routes":{"hwy9":{"name":"Highway 9","finish":"Skidpad","drivers":null,"runs":null,"by_month":null}}}"#
        let group = try APIJSON.decoder.decode(WrappedGroup.self, from: Data(json.utf8))
        let cards = WrappedStory.cards(me: try year(), group: group, now: now)
        #expect(kickers(cards).suffix(2) == ["Everyone", "That was 2026"])
    }

    @Test func firstYearAccountIsNotToldItStayedHome() throws {
        var me = try year()
        me.coverage?.firstYear = true
        me.coverage?.firstTst = 1_780_000_000
        let cards = WrappedStory.cards(me: me, group: nil, now: now)
        guard case .calendar(let months)? = cards[0].visual else {
            Issue.record("expected a calendar")
            return
        }
        #expect(months[0].days.allSatisfy { $0 == .outside })
        #expect(cards.contains { $0.blocks.contains(.title("Every road was new")) })
    }

    @Test func calendarStartsWeeksOnMonday() {
        let months = WrappedCalendar.months(year: 2026, byDay: ["2026-01-02": 10], joined: nil, today: "2026-01-03")
        #expect(months.map(\.days.count) == [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31])
        #expect(months[0].leading == 3)
        #expect(months[0].days.prefix(4) == [.shade(0), .shade(1), .shade(0), .outside])
    }

    @Test func januaryStillShowsLastYear() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        func year(_ iso: String) throws -> Int {
            WrappedModel.currentYear(now: try Date(iso, strategy: .iso8601), calendar: calendar)
        }
        #expect(try year("2026-12-23T12:00:00Z") == 2026)
        #expect(try year("2027-01-31T12:00:00Z") == 2026)
        #expect(try year("2027-02-01T12:00:00Z") == 2027)
    }

    @Test func durationsRoundWithoutSixtyMinutes() {
        #expect(WrappedText.duration(3_599) == "1h 0m")
        #expect(WrappedText.duration(90 * 60) == "1h 30m")
        #expect(WrappedText.hour(0) == "12 AM")
        #expect(WrappedText.hour(17) == "5 PM")
    }

    @Test func linesContinuePastTheAntimeridian() {
        let points = WrappedMapFit.projected([[170, 40], [179, 45], [-179, 45], [-150, 40]])
        #expect(zip(points, points.dropFirst()).allSatisfy { $0.x < $1.x })
    }

    @Test func aFarHighlightIsCentredInsteadOfFittingTheWholeTrack() {
        let spec = WrappedMapSpec(lines: [[[-122, 37], [-74, 40.7]]], point: [-74, 40.7], minZoom: 9)
        let rect = WrappedMapFit.adjusted(WrappedMapFit.rect(for: spec), spec: spec, usable: CGSize(width: 300, height: 300))
        let centre = MKMapPoint(x: rect.midX, y: rect.midY).coordinate
        #expect(abs(centre.longitude + 74) < 0.01)
        #expect(abs(rect.width - 300 * 2048) < 1)
    }

    @Test func wrappedEndpointsCarryTheYear() {
        let base = APIClient.productionBaseURL
        #expect(Endpoint.wrapped(year: 2026).url(baseURL: base).absoluteString == "https://mini.romangarms.com/api/me/wrapped?year=2026")
        #expect(Endpoint.wrappedGroup(year: 2026).url(baseURL: base).absoluteString == "https://mini.romangarms.com/api/wrapped/group?year=2026")
    }

    @MainActor @Test func modelBuildsTheStoryFromTheStore() async {
        let cache = DiskCache(directory: FileManager.default.temporaryDirectory.appending(path: "whib-tests-\(UUID().uuidString)"))
        let credentials = InMemoryCredentialStore(Credentials(username: "u", password: "p"))
        let model = WrappedModel(year: 2026, store: TrackStore(api: MockAPIClient(), credentials: credentials, cache: cache))
        await model.load()
        guard case .ready(let cards) = model.phase else {
            Issue.record("expected a story, got \(model.phase)")
            return
        }
        #expect(cards.count == 21)
    }
}
