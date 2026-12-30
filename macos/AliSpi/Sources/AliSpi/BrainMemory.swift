import Foundation

/// Remembers how many finds of each kind past searches brought, to draw them as distant constellations.
/// The queries themselves are never written down.
@MainActor
final class BrainMemory: ObservableObject {
    static let shared = BrainMemory()

    struct Constellation: Codable, Identifiable {
        let id: UInt32  // also the seed of its shape and place
        let counts: [String: Int]
    }

    @Published private(set) var past: [Constellation]

    private static let key = "brainConstellations"
    private static let limit = 36

    private init() {
        past = UserDefaults.standard.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([Constellation].self, from: $0) } ?? []
    }

    func remember(_ results: [CrawlResultItem]) {
        guard !results.isEmpty else { return }
        let counts = Dictionary(grouping: results, by: \.type.rawValue).mapValues(\.count)
        past = (past + [Constellation(id: .random(in: 1...UInt32.max), counts: counts)]).suffix(Self.limit)
        UserDefaults.standard.set(try? JSONEncoder().encode(past), forKey: Self.key)
    }
}

/// The same input always gives the same numbers, so shapes do not jump between frames and launches.
struct SeededRandom {
    private var state: UInt64

    init(_ seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }

    init(text: String) {
        self.init(text.utf8.reduce(1_469_598_103_934_665_603) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 })
    }

    mutating func next() -> CGFloat {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return CGFloat((z ^ (z >> 31)) >> 11) / CGFloat(UInt64(1) << 53)
    }

    mutating func next(in range: ClosedRange<CGFloat>) -> CGFloat {
        range.lowerBound + (range.upperBound - range.lowerBound) * next()
    }
}
