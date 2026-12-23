import Foundation

/// Polylines of `[lon, lat]` positions, split where recording paused.
typealias WrappedLines = [[[Double]]]

struct WrappedPlace: Codable, Sendable, Equatable {
    var name: String
    var admin1: String?
    var cc: String?
    var country: String?
}

/// `/api/me/wrapped`. An account with nothing recorded gets only `year` and
/// `empty`, so every section is optional.
struct WrappedYear: Codable, Sendable, Equatable {
    struct Coverage: Codable, Sendable, Equatable {
        var points: Int
        var daysTracked: Int
        var firstTst: Int?
        var medianMovingGapS: Double?
        var firstYear: Bool?
    }

    struct Drive: Codable, Sendable, Equatable {
        var distanceKm: Double
        var startTst: Int
        var endTst: Int
        var from: WrappedPlace?
        var to: WrappedPlace?
        var track: WrappedLines
    }

    struct Day: Codable, Sendable, Equatable {
        var date: String
        var distanceKm: Double
        var track: WrappedLines
    }

    struct Ground: Codable, Sendable, Equatable {
        var distanceKm: Double
        var byMonthKm: [Double]
        var byWeekdayKm: [Double]
        var byHourKm: [Double]
        var busiestDay: Day?
        var lateNightDrives: Int
        var longestDrive: Drive?
    }

    struct Speed: Codable, Sendable, Equatable {
        struct Rail: Codable, Sendable, Equatable {
            var kmh: Double
            var place: WrappedPlace?
        }

        var topKmh: Double?
        var topTst: Int?
        var topPlace: WrappedPlace?
        var topPoint: [Double]?
        var topTrack: WrappedLines
        var fastestGround: Rail?
    }

    struct Traffic: Codable, Sendable, Equatable {
        struct WorstDay: Codable, Sendable, Equatable {
            var date: String
            var track: WrappedLines
            var jams: WrappedLines
        }

        var available: Bool
        var minutes: Int
        var worstDay: WorstDay?
    }

    struct Altitude: Codable, Sendable, Equatable {
        var maxM: Double
        var tst: Int
        var place: WrappedPlace?
        var point: [Double]
        var track: WrappedLines
    }

    struct Flights: Codable, Sendable, Equatable {
        struct Longest: Codable, Sendable, Equatable {
            var from: WrappedPlace?
            var to: WrappedPlace?
            var coords: [[Double]]
        }

        var count: Int
        var distanceKm: Double
        var longest: Longest?
    }

    struct Places: Codable, Sendable, Equatable {
        struct Country: Codable, Sendable, Equatable {
            var name: String
        }

        struct Top: Codable, Sendable, Equatable {
            var name: String
            var admin1: String?
            var cc: String?
            var country: String?
            var days: Int
            var home: Bool
            var lon: Double
            var lat: Double

            var place: WrappedPlace { WrappedPlace(name: name, admin1: admin1, cc: cc, country: country) }
        }

        var cities: Int
        var passedThrough: Int
        var states: Int
        var countries: Int
        var countryList: [Country]
        var top: [Top]
        var pins: [[Double]]
        /// Each entry is `[lon, lat, days]` on a 0.01° grid.
        var heat: [[Double]]
    }

    struct Furthest: Codable, Sendable, Equatable {
        var distanceKm: Double
        var tst: Int
        var lat: Double
        var lon: Double
        var place: WrappedPlace?
        var track: WrappedLines
    }

    struct Route: Codable, Sendable, Equatable {
        struct Run: Codable, Sendable, Equatable {
            var track: WrappedLines
        }

        var name: String
        var finish: String
        var finishPoint: [Double]
        var runs: Int
        var byMonth: [Int]
        var byWeekday: [Int]
        var climbs: [String: Int]
        var sides: [String: String]
        var list: [Run]
    }

    struct NewRoads: Codable, Sendable, Equatable {
        var approxKm: Double
        var feature: GeoJSONFeature<EmptyProperties>?
    }

    var year: Int
    var empty: Bool?
    var tz: String?
    var coverage: Coverage?
    var ground: Ground?
    var speed: Speed?
    var traffic: Traffic?
    var altitude: Altitude?
    var flights: Flights?
    var places: Places?
    var furthest: Furthest?
    var routes: [String: Route]?
    var newRoads: NewRoads?
    /// "Top N%" buckets keyed by `ground_km`, `cities` and `route:<id>`.
    var ranks: [String: Int]?
    var byDayKm: [String: Double]?

    var hasData: Bool { empty != true && (coverage?.points ?? 0) > 0 }
}

/// `/api/wrapped/group`. The server leaves out any figure with too few
/// contributors to stay anonymous.
struct WrappedGroup: Codable, Sendable, Equatable {
    struct Day: Codable, Sendable, Equatable {
        var date: String
        var distanceKm: Double
    }

    struct City: Codable, Sendable, Equatable {
        var name: String
        var admin1: String?
        var cc: String?
        var visitors: Int
        var lon: Double?
        var lat: Double?
    }

    struct Route: Codable, Sendable, Equatable {
        var name: String
        var finish: String
        var drivers: Int?
        var runs: Int?
        var line: WrappedLines?
        var finishPoint: [Double]?
    }

    var year: Int
    var contributors: Int
    var groundKm: Double?
    var flights: Int?
    var busiestDay: Day?
    var trafficHours: Double?
    var cities: Int?
    var countries: Int?
    var topCities: [City]
    var newRoadsKm2: Double?
    var routes: [String: Route]
}
