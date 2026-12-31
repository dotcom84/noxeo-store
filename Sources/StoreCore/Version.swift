/// Dotted numeric versions; missing parts count as zero.
public struct Version: Comparable, Sendable, Equatable {
    let parts: [Int]

    public init?(_ text: String) {
        let pieces = text.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = pieces.compactMap { p in p.allSatisfy { ("0"..."9").contains($0) } ? Int(p) : nil }
        guard !pieces.isEmpty, numbers.count == pieces.count else { return nil }
        parts = Array(numbers.reversed().drop { $0 == 0 }.reversed())
    }

    public static func < (a: Version, b: Version) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
}
