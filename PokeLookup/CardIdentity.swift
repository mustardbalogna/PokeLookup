import Foundation
import CoreGraphics

nonisolated struct CardRead: Hashable, Identifiable, Sendable {
    let name: String
    let number: Int
    let total: Int
    var id: Self { self }
    var hasNumber: Bool { total > 0 }
    var fraction: String { hasNumber ? "\(number)/\(total)" : "" }
    var query: String { "\(name) \(fraction)" }

    init?(name: String, printed: String, allowPartial: Bool = false) {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count <= 60, cleaned.filter(\.isLetter).count >= 2 || allowPartial else { return nil }
        guard let match = printed.firstMatch(of: #/(?:^|[^a-zA-Z0-9])(\d{1,3})\s*[/⁄／]\s*(\d{1,3})(?:$|[^0-9])/#),
              let number = Int(match.1), let total = Int(match.2),
              number > 0, total > 0 else {
            guard allowPartial, printed.isEmpty, cleaned.filter(\.isLetter).count >= 3 else { return nil }
            self.name = cleaned
            self.number = 0
            self.total = 0
            return
        }
        self.name = cleaned
        self.number = number
        self.total = total
    }

    static func recognize(headers: [String], footers: [String]) -> Self? {
        var best = ""
        for header in headers {
            let name = header
                .replacingOccurrences(of: #"(?i)^\s*(?:basic|stage\s*[12]|vstar power|trainer|supporter|item)\b\s*"#,
                                      with: "", options: .regularExpression)
                .replacingOccurrences(of: #"(?i)\s*(?:hp\s*\d*|\d{2,3}\s*hp\b|\s+\d{2,3}\b).*"#,
                                      with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.lowercased().contains("evolves from"), name.filter(\.isLetter).count >= 3,
                  name.count <= 45 else { continue }
            best = name
            break
        }
        for footer in footers where !footer.isEmpty {
            if let card = Self(name: best, printed: footer, allowPartial: true) { return card }
        }
        return Self(name: best, printed: "", allowPartial: true)
    }

    static func key(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .filter { $0.isLetter || $0.isNumber }
    }

    func matches(name candidate: String) -> Bool {
        guard !name.isEmpty else { return false }
        let key = Self.key(name), other = Self.key(candidate)
        if key == other { return true }
        // The HP badge and the ex/V suffix often form separate Vision observations.
        return ["ex", "gx", "v", "vmax", "vstar"].contains { other == key + $0 }
    }
}

nonisolated struct Pocket: Identifiable, Sendable {
    let id: UUID
    var rect: CGRect
    var read: CardRead?
    var hits = 0
    var misses = 0
    var artwork: Artwork?
    var stable: CardRead? { hits >= 2 ? read : nil }
}

nonisolated struct PocketTracker {
    private(set) var pockets: [Pocket] = []

    // Match by position, not by card ID. Two copies can be on the same page.
    mutating func update(_ observations: [(CGRect, CardRead?)], artwork: [Artwork?] = []) {
        var remaining = pockets
        var next = [Pocket]()
        for (position, observation) in observations.enumerated() {
            let (rect, reading) = observation
            let sample = artwork.indices.contains(position) ? artwork[position] : nil
            let scored = remaining.indices.map { ($0, Self.overlap(remaining[$0].rect, rect)) }
            let best = scored.max(by: { $0.1 < $1.1 })
            let previous = best.flatMap { remaining[$0.0].artwork }
            let similarity = sample.flatMap { current in previous.map { current.similarity(to: $0) } }
            guard let (index, score) = best, score > 0.45, (similarity ?? 1) >= 0.50 else {
                next.append(Pocket(id: UUID(), rect: rect, read: reading,
                                   hits: reading == nil ? 0 : 1, artwork: sample))
                continue
            }
            var pocket = remaining.remove(at: index)
            pocket.rect = rect
            pocket.artwork = sample
            if let reading {
                if let prior = pocket.read, prior.hasNumber, !reading.hasNumber,
                   prior.name == reading.name, (similarity ?? 0) > 0.85 {
                    // Keep a previously confirmed number through a moment of glare.
                    if pocket.hits < 2 { pocket.read = reading }
                } else {
                    pocket.hits = reading == pocket.read ? pocket.hits + 1 : 1
                    pocket.read = reading
                }
                pocket.misses = 0
            } else {
                pocket.misses += 1
                if pocket.misses >= 2 {
                    pocket.read = nil
                    pocket.hits = 0
                }
            }
            next.append(pocket)
        }
        pockets = next
    }

    static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let common = a.intersection(b)
        guard !common.isNull else { return 0 }
        let area = common.width * common.height
        return area / (a.width * a.height + b.width * b.height - area)
    }
}
