import Foundation
import CoreGraphics
import ImageIO

// Compare the spatial distribution of light and colour, ignoring sleeves and
// outer borders. Mean centring and unit length reduce sensitivity to exposure.
nonisolated struct Artwork: Sendable {
    static let width = 12
    static let height = 16
    private let vector: [Float]

    init?(image: CGImage) {
        let w = Self.width, h = Self.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let rendered = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h,
                                          bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard rendered else { return nil }
        self.init(rgba: pixels)
    }

    init?(rgba: [UInt8]) {
        guard rgba.count == Self.width * Self.height * 4 else { return nil }
        var features = [Float]()
        for y in 1..<(Self.height - 1) {
            for x in 1..<(Self.width - 1) {
                let start = (y * Self.width + x) * 4
                features.append(contentsOf: rgba[start..<(start + 3)].map { Float($0) })
            }
        }
        let mean = features.reduce(0, +) / Float(features.count)
        let centered = features.map { $0 - mean }
        let norm = centered.reduce(Float.zero) { $0 + $1 * $1 }.squareRoot()
        guard norm > 10 * Float(centered.count).squareRoot() else { return nil }
        vector = centered.map { $0 / norm }
    }

    func similarity(to other: Self) -> Float {
        zip(vector, other.vector).reduce(Float.zero) { $0 + $1.0 * $1.1 }
    }
}

nonisolated struct Identification: Sendable {
    let read: CardRead
    let candidates: [CardMatch]
    let automatic: CardMatch?

    // Scores are correlations, not probabilities. Require a clear margin over
    // the runner-up, especially for the same artwork used in multiple sets.
    init(read: CardRead, cards: [CardMatch], scores: [String: Float]) {
        self.read = read
        let exact = cards.filter { read.hasNumber && read.matches(name: $0.name) }
        let ranked = cards.sorted { (scores[$0.id] ?? -2) > (scores[$1.id] ?? -2) }
        candidates = ranked
        guard let best = ranked.first, let score = scores[best.id] else {
            automatic = exact.count == 1 ? exact.first : nil
            return
        }
        let margin = score - (ranked.dropFirst().first.flatMap { scores[$0.id] } ?? -1)
        if exact.count == 1 && best == exact.first && score >= 0.40 {
            automatic = best
        } else if (exact.isEmpty || exact.contains(best)), scores.count == cards.count,
                  margin >= 0.12, score >= (read.hasNumber ? 0.78 : 0.87) {
            automatic = best
        } else {
            automatic = nil
        }
    }
}

actor ArtworkIndex {
    static let shared = ArtworkIndex()
    private var cache = [URL: Task<Artwork?, Never>]()

    private func reference(_ url: URL) async -> Artwork? {
        if let job = cache[url] { return await job.value }
        let job = Task<Artwork?, Never> {
            guard let data = try? await Network.fetch(url),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
            return Artwork(image: image)
        }
        cache[url] = job
        let result = await job.value
        if result == nil { cache[url] = nil }
        return result
    }

    func identify(_ read: CardRead, sample: Artwork?) async throws -> Identification {
        let cards = try await CardCatalogue.shared.candidates(for: read)
        try Task.checkCancellation()
        var scores = [String: Float]()
        // Avoid downloading dozens of prints for a common name without a number.
        if let sample, cards.count <= 16 {
            await withTaskGroup(of: (String, Float)?.self) { group in
                for card in cards {
                    guard let url = card.image else { continue }
                    group.addTask {
                        guard !Task.isCancelled, let art = await self.reference(url) else { return nil }
                        return (card.id, sample.similarity(to: art))
                    }
                }
                for await pair in group {
                    if let (id, score) = pair { scores[id] = score }
                }
            }
        }
        return Identification(read: read, cards: cards, scores: scores)
    }
}
