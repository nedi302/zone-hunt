import Foundation

/// Deterministic shrinking-zone path. Mirrors ZoneGeometry.java so iOS and
/// Android clients draw the exact same circles for a shared game id.
final class ZoneGeometry {
    struct Zone {
        let lat: Double
        let lng: Double
        let radiusMeters: Int
    }

    struct Frame {
        let current: Zone
        let next: Zone
        let elapsedMs: Int64
        let nextChangeMs: Int64
        let lastStage: Bool
        let stageIndex: Int

        var remainingMs: Int64 { max(0, nextChangeMs - elapsedMs) }
    }

    static let stageMs: Int64 = 5 * 60_000

    let originLat: Double
    let originLng: Double
    let initialRadiusMeters: Int
    let shrinkMetersPerMinute: Int
    let roundDurationMs: Int64
    let seed: Int64

    private let changeTimesMs: [Int64]
    private let zones: [Zone]

    static func seedFor(_ gameId: String) -> Int64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for scalar in gameId.utf16 {
            hash ^= UInt64(scalar)
            hash = hash &* 0x100000001b3
        }
        if hash == 0x8000000000000000 { return 0 }
        return Int64(bitPattern: hash)
    }

    init(originLat: Double, originLng: Double, initialRadiusMeters: Int,
         shrinkMetersPerMinute: Int, roundDurationMs: Int64, seed: Int64) {
        let radius = max(GameSettings.absoluteMinRadius, initialRadiusMeters)
        let shrink = max(0, shrinkMetersPerMinute)
        let duration = max(0, roundDurationMs)
        self.originLat = originLat
        self.originLng = originLng
        self.initialRadiusMeters = radius
        self.shrinkMetersPerMinute = shrink
        self.roundDurationMs = duration
        self.seed = seed

        var times: [Int64] = [0]
        if duration <= 0 {
            times.append(Self.stageMs)
        } else {
            var time = Self.stageMs
            while time < duration {
                times.append(time)
                time += Self.stageMs
            }
            if times[times.count - 1] != duration {
                times.append(duration)
            }
        }
        self.changeTimesMs = times
        self.zones = Self.buildZones(times: times,
                                     originLat: originLat,
                                     originLng: originLng,
                                     initialRadius: radius,
                                     shrink: shrink,
                                     seed: seed)
    }

    func frameAt(_ huntingElapsedMs: Int64) -> Frame {
        let duration = changeTimesMs[changeTimesMs.count - 1]
        let elapsed = max(0, min(duration, huntingElapsedMs))
        var index = changeTimesMs.count - 2
        for i in 0..<(changeTimesMs.count - 1) {
            if elapsed < changeTimesMs[i + 1] {
                index = i
                break
            }
        }
        let start = changeTimesMs[index]
        let end = changeTimesMs[index + 1]
        let fraction = end <= start ? 1.0 : Double(elapsed - start) / Double(end - start)
        let from = zones[index]
        let to = zones[index + 1]
        let lat = from.lat + (to.lat - from.lat) * fraction
        let lng = from.lng + (to.lng - from.lng) * fraction
        let radius = max(GameSettings.absoluteMinRadius,
                         Int((Double(from.radiusMeters)
                              + Double(to.radiusMeters - from.radiusMeters) * fraction).rounded()))
        return Frame(current: Zone(lat: lat, lng: lng, radiusMeters: radius),
                     next: to,
                     elapsedMs: elapsed,
                     nextChangeMs: end,
                     lastStage: index == changeTimesMs.count - 2,
                     stageIndex: index)
    }

    var initialZone: Zone { zones[0] }
    var finalZone: Zone { zones[zones.count - 1] }
    var stageCount: Int { zones.count }

    private static func buildZones(times: [Int64], originLat: Double, originLng: Double,
                                   initialRadius: Int, shrink: Int, seed: Int64) -> [Zone] {
        var result: [Zone] = [Zone(lat: originLat, lng: originLng,
                                   radiusMeters: radius(initial: initialRadius, shrink: shrink, at: 0))]
        var random = JavaRandom(seed: seed)
        var angle = random.nextDouble() * Double.pi * 2.0

        for i in 1..<times.count {
            let previous = result[i - 1]
            let newRadius = radius(initial: initialRadius, shrink: shrink, at: times[i])
            let maxStep = max(0, previous.radiusMeters - newRadius)
            if i > 1 {
                angle += (random.nextDouble() - 0.5) * 170.0 * .pi / 180.0
            }
            let step = maxStep <= 0 ? 0 : Double(maxStep) * (0.70 + random.nextDouble() * 0.30)
            let north = cos(angle) * step
            let east = sin(angle) * step
            var lat = previous.lat + Geo.latitudeOffset(north)
            var lng = previous.lng + Geo.longitudeOffset(previous.lat, east)

            let actual = Geo.distance(previous.lat, previous.lng, lat, lng)
            if actual > Double(maxStep) && actual > 0 {
                let scale = Double(maxStep) / actual
                lat = previous.lat + (lat - previous.lat) * scale
                lng = previous.lng + (lng - previous.lng) * scale
            }
            result.append(Zone(lat: lat, lng: lng, radiusMeters: max(GameSettings.absoluteMinRadius, newRadius)))
        }
        return result
    }

    private static func radius(initial: Int, shrink: Int, at elapsedMs: Int64) -> Int {
        let minutes = Double(max(0, elapsedMs)) / 60_000.0
        let value = Int((Double(initial) - Double(shrink) * minutes).rounded())
        return max(GameSettings.absoluteMinRadius, value)
    }
}
