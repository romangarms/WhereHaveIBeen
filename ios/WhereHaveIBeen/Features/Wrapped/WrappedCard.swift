import Foundation

enum WrappedTheme: Sendable {
    case blue, amber, green, ink, rose, violet
}

struct WrappedMapSpec: Equatable, Sendable {
    enum LineStyle: Equatable, Sendable {
        case track, road, flight, overlapping
    }

    struct Bubble: Equatable, Sendable {
        var position: [Double]
        /// Share of the largest bubble, 0...1.
        var size: Double
    }

    var lines: WrappedLines = []
    var lineStyle: LineStyle = .track
    var jams: WrappedLines = []
    var showsEnds = false
    var point: [Double]?
    var area: GeoJSONGeometry?
    var pins: [[Double]] = []
    var heat: [[Double]] = []
    /// Numbered markers, matching the list under the map.
    var labels: [[Double]] = []
    var bubbles: [Bubble] = []
    /// Centre on `point` at this web-map zoom rather than going wider.
    var minZoom: Double?
}

struct WrappedFigure: Equatable, Sendable {
    var value: String
    var label: String
}

struct WrappedListRow: Equatable, Sendable {
    var name: String
    var value: String
    var isHome = false
}

enum WrappedVisual: Equatable, Sendable {
    case map(WrappedMapSpec)
    case calendar([WrappedCalendar.Month])
    case globe(laps: Double)
    case clock(byHour: [Double])
    case moon(fraction: Double)
}

enum WrappedBlock: Equatable, Sendable {
    case kicker(String)
    case hero(String)
    case title(String)
    case big(value: String, unit: String)
    case lead(String)
    case note(String)
    case fine(String)
    case rank(Int)
    case months([Double])
    case figures([WrappedFigure], columns: Int)
    case list([WrappedListRow])
    case share(String)
}

struct WrappedCard: Equatable, Sendable {
    var theme: WrappedTheme
    var visual: WrappedVisual?
    var visualBelow = false
    var blocks: [WrappedBlock]
}

enum WrappedCalendar {
    enum Level: Equatable, Sendable {
        /// Before the account joined, or still to come.
        case outside
        /// 0 is a day without driving; 1...5 are shades by distance.
        case shade(Int)
    }

    struct Month: Equatable, Sendable {
        var name: String
        /// Empty cells before the 1st in a week that starts on Monday.
        var leading: Int
        var days: [Level]
    }

    static func months(year: Int, byDay: [String: Double], joined: String?, today: String) -> [Month] {
        let distances = byDay.values.filter { $0 > 0 }.sorted()
        let steps = [0.25, 0.5, 0.75, 0.92].map { p in
            distances.isEmpty ? 1 : distances[min(distances.count - 1, Int(p * Double(distances.count)))]
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return (1...12).compactMap { month in
            guard let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
                  let days = calendar.range(of: .day, in: .month, for: first) else { return nil }
            let levels = days.map { day -> Level in
                let iso = String(format: "%04d-%02d-%02d", year, month, day)
                if let joined, iso < joined { return .outside }
                if iso > today { return .outside }
                let km = byDay[iso] ?? 0
                return .shade(km <= 0 ? 0 : 1 + steps.count { km > $0 })
            }
            return Month(
                name: String(WrappedText.months[month - 1].prefix(3)),
                leading: (calendar.component(.weekday, from: first) + 5) % 7,
                days: levels)
        }
    }
}

enum WrappedText {
    static let months = ["January", "February", "March", "April", "May", "June", "July",
                         "August", "September", "October", "November", "December"]
    static let weekdays = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]

    static func number(_ value: Double, _ decimals: Int = 0) -> String {
        StatFormatter.number(value, decimals: decimals)
    }

    static func number(_ value: Int) -> String {
        StatFormatter.number(Double(value), decimals: 0)
    }

    static func miles(_ km: Double) -> String {
        number(km / StatFormatter.kmPerMile)
    }

    static func place(_ place: WrappedPlace?) -> String {
        guard let place else { return "somewhere quiet" }
        guard let region = place.cc == "US" ? place.admin1 : place.country,
              !region.isEmpty, region != place.name else { return place.name }
        return "\(place.name), \(region)"
    }

    static func duration(_ seconds: Int) -> String {
        let minutes = Int((Double(seconds) / 60).rounded())
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes) min"
    }

    static func hour(_ hour: Int) -> String {
        "\(hour % 12 == 0 ? 12 : hour % 12) \(hour < 12 ? "AM" : "PM")"
    }

    static func count(_ value: Int, _ singular: String, _ plural: String) -> String {
        value == 1 ? singular : plural
    }

    static func indexOfMax<Value: Comparable>(_ values: [Value]) -> Int {
        values.indices.max { values[$0] < values[$1] || (values[$0] == values[$1] && $0 > $1) } ?? 0
    }
}

/// Turns the two responses into the story, card for card the web app's
/// `wrapped.js`.
struct WrappedStory {
    private static let earthKm = 40_075.0
    private static let moonKm = 384_400.0

    private let me: WrappedYear
    private let now: Date
    private let timeZone: TimeZone
    private var cards: [WrappedCard] = []

    static func cards(me: WrappedYear, group: WrappedGroup?, now: Date = Date()) -> [WrappedCard] {
        var story = WrappedStory(me: me, now: now)
        story.addPersonal()
        if let group { story.addGroup(group) }
        story.addOutro()
        return story.cards
    }

    private init(me: WrappedYear, now: Date) {
        self.me = me
        self.now = now
        timeZone = me.tz.flatMap(TimeZone.init(identifier:)) ?? TimeZone(identifier: "America/Los_Angeles")!
    }

    private mutating func add(_ theme: WrappedTheme, _ visual: WrappedVisual?, visualBelow: Bool = false, _ blocks: [WrappedBlock?]) {
        cards.append(WrappedCard(theme: theme, visual: visual, visualBelow: visualBelow, blocks: blocks.compactMap { $0 }))
    }

    private func rank(_ key: String) -> WrappedBlock? {
        me.ranks?[key].map(WrappedBlock.rank)
    }

    private func date(_ tst: Int) -> String {
        format(Date(timeIntervalSince1970: TimeInterval(tst)), "MMMM d", timeZone)
    }

    private func isoDate(_ date: Date) -> String {
        format(date, "yyyy-MM-dd", timeZone)
    }

    private func longDate(_ iso: String) -> String {
        guard let date = try? Date(iso, strategy: .iso8601.year().month().day()) else { return iso }
        return format(date, "EEEE, MMMM d", .gmt)
    }

    private func format(_ date: Date, _ pattern: String, _ zone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    // MARK: Personal

    private mutating func addPersonal() {
        guard let coverage = me.coverage else { return }
        let firstYear = coverage.firstYear ?? false
        // Someone who joined mid-year has blank months that mean "not yet",
        // not "stayed home".
        let joined = firstYear ? coverage.firstTst.map { isoDate(Date(timeIntervalSince1970: TimeInterval($0))) } : nil
        let joinedLate = joined.flatMap { $0 > "\(me.year)-01-14" ? $0 : nil }

        let days = WrappedText.number(coverage.daysTracked)
        let intro = if joinedLate != nil, let first = coverage.firstTst {
            "You joined on \(date(first)). \(days) days on the map since. Tap to see where they took you."
        } else {
            "\(days) days on the map. Tap to see where they took you."
        }
        let calendar = WrappedCalendar.months(year: me.year, byDay: me.byDayKm ?? [:], joined: joinedLate, today: isoDate(now))
        add(.blue, .calendar(calendar), visualBelow: true, [
            .kicker("WhereHaveIBeen Wrapped"), .hero("Your \(String(me.year))"), .lead(intro),
        ])

        if let ground = me.ground { addGround(ground, joinedLate: joinedLate) }
        addRoutes()
        if let speed = me.speed { addSpeed(speed, sparse: (coverage.medianMovingGapS ?? 0) > 60) }
        if let traffic = me.traffic { addTraffic(traffic) }
        if let places = me.places { addPlaces(places) }

        if let furthest = me.furthest, furthest.distanceKm > 50 {
            add(.violet, .map(WrappedMapSpec(lines: furthest.track, point: [furthest.lon, furthest.lat], minZoom: 4)), [
                .kicker("Furthest from home"), .big(value: WrappedText.miles(furthest.distanceKm), unit: "miles"),
                .lead(WrappedText.place(furthest.place)), .note(date(furthest.tst)),
            ])
        }

        if let flights = me.flights, flights.count > 0 {
            let map = flights.longest.map { WrappedVisual.map(WrappedMapSpec(lines: [$0.coords], lineStyle: .flight, showsEnds: true)) }
            add(.blue, map, [
                .kicker("In the air"),
                .big(value: WrappedText.number(flights.count), unit: WrappedText.count(flights.count, "flight", "flights")),
                .lead("\(WrappedText.miles(flights.distanceKm)) miles up there"),
                flights.longest.map { .note("Longest: \(WrappedText.place($0.from)) to \(WrappedText.place($0.to))") },
            ])
        }

        if let roads = me.newRoads, let area = roads.feature?.geometry {
            let map = WrappedVisual.map(WrappedMapSpec(area: area))
            if firstYear {
                add(.green, map, [
                    .kicker("New roads"), .title("Every road was new"),
                    .lead("Your first year on the map: \(WrappedText.miles(roads.approxKm)) miles of road, all of it first-time."),
                ])
            } else if roads.approxKm > 1 {
                add(.green, map, [
                    .kicker("New roads"), .big(value: WrappedText.miles(roads.approxKm), unit: "miles"),
                    .lead("of road you'd never been on before \(String(me.year))"),
                ])
            }
        }

        if let altitude = me.altitude, altitude.maxM > 300 {
            add(.ink, .map(WrappedMapSpec(lines: altitude.track, point: altitude.point, minZoom: 9)), [
                .kicker("Highest point"),
                .big(value: WrappedText.number(altitude.maxM * StatFormatter.feetPerMetre), unit: "ft"),
                .lead("near \(WrappedText.place(altitude.place))"), .note(date(altitude.tst)),
            ])
        }

        if let ground = me.ground, ground.distanceKm > 0 {
            let late = ground.lateNightDrives
            add(.violet, .clock(byHour: ground.byHourKm), [
                .kicker("Rush hour"),
                .title("Most on the move around \(WrappedText.hour(WrappedText.indexOfMax(ground.byHourKm)))"),
                late > 0 ? .lead("\(WrappedText.number(late)) \(WrappedText.count(late, "drive", "drives")) started between midnight and 4 AM.") : nil,
            ])
        }
    }

    private mutating func addGround(_ ground: WrappedYear.Ground, joinedLate: String?) {
        if ground.distanceKm > 0 {
            let laps = ground.distanceKm / Self.earthKm
            add(.amber, .globe(laps: laps), [
                .kicker("On the ground"), .big(value: WrappedText.miles(ground.distanceKm), unit: "miles"),
                .lead(laps >= 1
                    ? "That's \(WrappedText.number(laps, 1))× around the Earth."
                    : "That's \(WrappedText.number(laps * 100))% of the way around the Earth."),
                rank("ground_km"),
            ])

            let top = WrappedText.indexOfMax(ground.byMonthKm)
            let topKm = ground.byMonthKm[top]
            add(.green, nil, [
                .kicker("Month by month"), .title("\(WrappedText.months[top]) was your biggest month"),
                .lead("\(WrappedText.miles(topKm)) miles · \(WrappedText.number(topKm)) km"),
                .months(ground.byMonthKm),
                joinedLate.flatMap { Int($0.dropFirst(5).prefix(2)) }.map { .note("Since you joined in \(WrappedText.months[$0 - 1]).") },
            ])
        }

        if let drive = ground.longestDrive {
            add(.ink, .map(WrappedMapSpec(lines: drive.track, showsEnds: true)), [
                .kicker("Longest drive"), .big(value: WrappedText.miles(drive.distanceKm), unit: "miles"),
                .lead("\(WrappedText.place(drive.from)) to \(WrappedText.place(drive.to))"),
                .note("\(date(drive.startTst)) · \(WrappedText.duration(drive.endTst - drive.startTst))"),
            ])
        }

        if let day = ground.busiestDay {
            let weekday = WrappedText.weekdays[WrappedText.indexOfMax(ground.byWeekdayKm)]
            add(.violet, .map(WrappedMapSpec(lines: day.track, showsEnds: true)), [
                .kicker("Biggest day"), .big(value: WrappedText.miles(day.distanceKm), unit: "miles"),
                .lead(longDate(day.date)), .note("Your favourite day to drive: \(weekday)s."),
            ])
        }
    }

    private mutating func addRoutes() {
        for (id, route) in (me.routes ?? [:]).sorted(by: { $0.key < $1.key }) where route.runs > 0 {
            let sides = route.climbs.filter { $0.value > 0 }.sorted { lhs, rhs in
                lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value > rhs.value
            }
            let climbs = sides.map { side, count -> String in
                let name = route.sides[side] ?? side
                return "\(WrappedText.number(count)) from \(name.hasSuffix(" side") ? String(name.dropLast(5)) : name)"
            }
            let weekday = WrappedText.weekdays[WrappedText.indexOfMax(route.byWeekday)]
            let month = WrappedText.months[WrappedText.indexOfMax(route.byMonth)]
            add(.rose, .map(WrappedMapSpec(lines: route.list.flatMap(\.track), lineStyle: .overlapping, point: route.finishPoint)), [
                .kicker("\(route.name) runs to \(route.finish)"),
                .big(value: WrappedText.number(route.runs), unit: WrappedText.count(route.runs, "run", "runs")),
                climbs.isEmpty ? nil : .lead(climbs.joined(separator: " · ")),
                .note("Mostly \(weekday)s. \(month) was the big month."),
                rank("route:\(id)"),
            ])
        }
    }

    private mutating func addSpeed(_ speed: WrappedYear.Speed, sparse: Bool) {
        guard let top = speed.topKmh, top > 0, let tst = speed.topTst else { return }
        func mph(_ kmh: Double) -> String { WrappedText.number(kmh / StatFormatter.kmPerMile) }
        add(.amber, .map(WrappedMapSpec(lines: speed.topTrack, point: speed.topPoint)), [
            .kicker("Top speed"), .big(value: mph(top), unit: "mph"),
            .lead("\(date(tst)), near \(WrappedText.place(speed.topPlace))"),
            speed.fastestGround.map {
                .note("Also \(mph($0.kmh)) mph near \(WrappedText.place($0.place)). That was a train, right?")
            },
            .fine((sparse ? "The fastest your phone happened to record. " : "") + "Only you can see this."),
        ])
    }

    private mutating func addTraffic(_ traffic: WrappedYear.Traffic) {
        guard traffic.available, traffic.minutes >= 10 else { return }
        let worst = traffic.worstDay
        let mapped = worst.flatMap { $0.track.isEmpty ? nil : WrappedMapSpec(lines: $0.track, jams: $0.jams) }
        add(.ink, mapped.map(WrappedVisual.map), [
            .kicker("Stuck in traffic"),
            traffic.minutes >= 120
                ? .big(value: WrappedText.number(Double(traffic.minutes) / 60, 1), unit: "hours")
                : .big(value: WrappedText.number(traffic.minutes), unit: "minutes"),
            .lead("crawling on the highway this year"),
            worst.map { .note("Worst: \(longDate($0.date))\(mapped == nil ? "" : ", in red").") },
        ])
    }

    private mutating func addPlaces(_ places: WrappedYear.Places) {
        guard places.cities > 0 else { return }
        let countries = places.countryList.map(\.name).joined(separator: " · ")
        add(.green, places.pins.isEmpty ? nil : .map(WrappedMapSpec(pins: places.pins)), [
            .kicker("Places"),
            .figures([
                WrappedFigure(value: WrappedText.number(places.cities), label: WrappedText.count(places.cities, "town", "towns")),
                WrappedFigure(value: WrappedText.number(places.states), label: "states & regions"),
                WrappedFigure(value: WrappedText.number(places.countries), label: WrappedText.count(places.countries, "country", "countries")),
            ], columns: 3),
            .note("Stopped in \(WrappedText.number(places.cities)) \(WrappedText.count(places.cities, "town", "towns")) and passed through \(WrappedText.number(places.passedThrough)) more. \(countries)"),
            rank("cities"),
        ])

        guard !places.top.isEmpty else { return }
        let heat = places.heat.isEmpty ? nil : WrappedVisual.map(
            WrappedMapSpec(heat: places.heat, labels: places.top.map { [$0.lon, $0.lat] }))
        add(.blue, heat, [
            .kicker("Where you spent your days"),
            .list(places.top.map {
                WrappedListRow(
                    name: WrappedText.place($0.place),
                    value: "\(WrappedText.number($0.days)) \(WrappedText.count($0.days, "day", "days"))",
                    isHome: $0.home)
            }),
        ])
    }

    // MARK: Group

    private mutating func addGroup(_ group: WrappedGroup) {
        guard group.contributors > 0 else { return }
        add(.rose, nil, [
            .kicker("Everyone"), .title("Meanwhile, the whole group…"),
            .lead("\(WrappedText.number(group.contributors)) people on WhereHaveIBeen in \(String(group.year)). These are totals only, nobody's individual numbers."),
        ])

        if let km = group.groundKm {
            let moons = km / Self.moonKm
            add(.amber, .moon(fraction: moons), [
                .kicker("Together"), .big(value: WrappedText.miles(km), unit: "miles"),
                .lead(moons >= 1
                    ? "\(WrappedText.number(moons, 1))× the way to the Moon."
                    : "\(WrappedText.number(moons * 100))% of the way to the Moon."),
                group.flights.map { .note("Plus \(WrappedText.number($0)) flights.") },
            ])
        }

        for (_, route) in group.routes.sorted(by: { $0.key < $1.key }) {
            guard let runs = route.runs, runs > 0 else { continue }
            let map = route.line.map { WrappedVisual.map(WrappedMapSpec(lines: $0, lineStyle: .road, point: route.finishPoint)) }
            let drivers = route.drivers.map { ", by \(WrappedText.number($0)) different drivers" } ?? ""
            add(.rose, map, [
                .kicker("\(route.name), all of us"), .big(value: WrappedText.number(runs), unit: "runs"),
                .lead("up to \(route.finish)\(drivers)"),
            ])
        }

        // Only cities with coordinates get a marker, so they come first to keep
        // the marker numbers in step with the list.
        let top = group.topCities.prefix(5)
        let cities = top.filter { $0.lat != nil && $0.lon != nil } + top.filter { $0.lat == nil || $0.lon == nil }
        if let most = cities.map(\.visitors).max() {
            let bubbles = cities.compactMap { city -> WrappedMapSpec.Bubble? in
                guard let lat = city.lat, let lon = city.lon else { return nil }
                return .init(position: [lon, lat], size: Double(city.visitors) / Double(max(most, 1)))
            }
            let map = bubbles.isEmpty ? nil : WrappedVisual.map(WrappedMapSpec(labels: bubbles.map(\.position), bubbles: bubbles))
            add(.blue, map, [
                .kicker("The group's favourite places"),
                .list(cities.map {
                    // The group response has no country names, only codes.
                    let place = WrappedPlace(name: $0.name, admin1: $0.admin1, cc: $0.cc, country: nil)
                    return WrappedListRow(name: WrappedText.place(place), value: "\(WrappedText.number($0.visitors)) of us")
                }),
            ])
        }

        let figures = [
            group.countries.map { WrappedFigure(value: WrappedText.number($0), label: WrappedText.count($0, "country", "countries")) },
            group.cities.map { WrappedFigure(value: WrappedText.number($0), label: "towns stopped in") },
            group.trafficHours.map { WrappedFigure(value: WrappedText.number($0), label: "hours in traffic") },
            group.newRoadsKm2.map { WrappedFigure(value: WrappedText.number($0 / StatFormatter.sqKmPerSqMile), label: "mi² of new ground") },
        ].compactMap { $0 }
        if !figures.isEmpty || group.busiestDay != nil {
            add(.green, nil, [
                .kicker("Group stats"), figures.isEmpty ? nil : .figures(figures, columns: 2),
                group.busiestDay.map {
                    .note("The group's biggest day: \(longDate($0.date)), \(WrappedText.miles($0.distanceKm)) miles between us.")
                },
            ])
        }
    }

    // MARK: Outro

    private mutating func addOutro() {
        var figures: [WrappedFigure] = []
        if let ground = me.ground {
            figures.append(WrappedFigure(value: WrappedText.miles(ground.distanceKm), label: "miles"))
        }
        if let places = me.places {
            figures.append(WrappedFigure(value: WrappedText.number(places.cities), label: WrappedText.count(places.cities, "town", "towns")))
            figures.append(WrappedFigure(value: WrappedText.number(places.countries), label: WrappedText.count(places.countries, "country", "countries")))
        }
        for (_, route) in (me.routes ?? [:]).sorted(by: { $0.key < $1.key }) where route.runs > 0 {
            figures.append(WrappedFigure(value: WrappedText.number(route.runs), label: "\(route.name) \(WrappedText.count(route.runs, "run", "runs"))"))
        }
        if let flights = me.flights, flights.count > 0 {
            figures.append(WrappedFigure(value: WrappedText.number(flights.count), label: WrappedText.count(flights.count, "flight", "flights")))
        }
        if me.coverage?.firstYear != true, let roads = me.newRoads, roads.approxKm > 1 {
            figures.append(WrappedFigure(value: WrappedText.miles(roads.approxKm), label: "miles of new road"))
        }
        let summary = figures.map { "\($0.value) \($0.label)" }.joined(separator: ", ")
        add(.ink, nil, [
            .kicker("That was \(String(me.year))"), .figures(Array(figures.prefix(6)), columns: 2),
            .share("My \(String(me.year)) on WhereHaveIBeen: \(summary)."),
            .fine("The summary contains only these totals, no places or routes."),
        ])
    }
}
