import CoreImage
import CoreVideo
import CoreGraphics
import Vision
import Foundation

nonisolated enum BinderLayout: String, CaseIterable, Sendable {
    case auto = "Auto", nine = "3 × 3", four = "2 × 2", single = "1 card"

    func guides(in size: CGSize) -> [CGRect] {
        guard self != .auto else { return [] }
        let count = self == .nine ? 3 : (self == .four ? 2 : 1)
        let width = min(size.width, size.height * 0.716) * 0.96
        let step = width / CGFloat(count)
        let origin = CGPoint(x: (size.width - width) / 2, y: (size.height - width / 0.716) / 2)
        return (0..<(count * count)).map { index in
            let x = origin.x + CGFloat(index % count) * step
            let y = origin.y + CGFloat(index / count) * step / 0.716
            return CGRect(x: x, y: y, width: step, height: step / 0.716)
                .insetBy(dx: step * 0.016, dy: step * 0.016)
        }
    }
}

nonisolated final class BinderVision {
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var tracker = PocketTracker()

    func reset() { tracker = PocketTracker() }

    // Input is physically rotated by AVFoundation. Crop to the same aspect fill
    // as the preview before doing any measurements, including in landscape.
    static func visibleArea(image: CGSize, view: CGSize) -> CGRect {
        let scale = max(view.width / image.width, view.height / image.height)
        let w = view.width / scale, h = view.height / scale
        return CGRect(x: (image.width - w) / 2, y: (image.height - h) / 2, width: w, height: h)
    }

    func scan(_ buffer: CVPixelBuffer, view: CGSize, layout: BinderLayout) throws -> ([Pocket], CGImage?) {
        let source = CIImage(cvPixelBuffer: buffer)
        let crop = Self.visibleArea(image: source.extent.size, view: view)
        let frame = source.cropped(to: crop)
            .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
        let size = frame.extent.size
        let small = frame.transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
        let (boxes, cards) = try split(frame, layout: layout)
        let reads = try recognize(cards)
        let artwork = cards.map { fingerprint($0) }
        let scale = CGAffineTransform(scaleX: view.width / size.width, y: view.height / size.height)
        tracker.update(zip(boxes, reads).map { pair in
            let rect = pair.0.applying(scale)
            return (CGRect(x: rect.minX, y: view.height - rect.maxY, width: rect.width, height: rect.height), pair.1)
        }, artwork: artwork)
        return (tracker.pockets, context.createCGImage(small, from: small.extent))
    }

    func snapshot(_ image: CIImage) throws -> (CardRead?, Artwork?) {
        let frame = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX,
                                                            y: -image.extent.minY))
        let (_, cards) = try split(frame, layout: .auto)
        guard let card = cards.first else { return (nil, nil) }
        return (try recognize([card])[0], fingerprint(card))
    }

    private func fingerprint(_ card: CIImage) -> Artwork? {
        let scaled = card.applyingFilter("CILanczosScaleTransform",
                                         parameters: [kCIInputScaleKey: 96 / card.extent.width,
                                                      kCIInputAspectRatioKey: 1])
        guard let sample = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return Artwork(image: sample)
    }

    private func split(_ frame: CIImage, layout: BinderLayout) throws -> ([CGRect], [CIImage]) {
        let size = frame.extent.size
        let small = frame.transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
        let detected = layout == .auto ? try detect(small) : []
        let boxes = layout == .auto ? Self.cardBoxes(detected.map { $0.0 }) : layout.guides(in: size)
        let cards = boxes.map { box -> CIImage in
            guard let observation = detected.first(where: { $0.0 == box })?.1 else {
                return frame.cropped(to: box)
            }
            func point(_ p: CGPoint) -> CIVector {
                CIVector(x: p.x * size.width, y: p.y * size.height)
            }
            return frame.applyingFilter("CIPerspectiveCorrection", parameters: [
                "inputTopLeft": point(observation.topLeft), "inputTopRight": point(observation.topRight),
                "inputBottomLeft": point(observation.bottomLeft), "inputBottomRight": point(observation.bottomRight)
            ])
        }
        return (boxes, cards)
    }

    // Vision and Core Image use a bottom-left origin. Only flip for SwiftUI.
    private func detect(_ image: CIImage) throws -> [(CGRect, VNRectangleObservation)] {
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 24
        request.minimumSize = 0.10
        request.minimumConfidence = 0.55
        request.minimumAspectRatio = 0.55
        request.maximumAspectRatio = 0.88
        request.quadratureTolerance = 18
        try VNImageRequestHandler(ciImage: image, options: [:]).perform([request])
        let scale = CGAffineTransform(scaleX: image.extent.width * 2, y: image.extent.height * 2)
        return (request.results ?? []).compactMap { observation in
            let box = observation.boundingBox.applying(scale)
            return (0.55...0.89).contains(box.width / box.height) ? (box, observation) : nil
        }
    }

    static func cardBoxes(_ candidates: [CGRect]) -> [CGRect] {
        // A binder page has nearly the same aspect ratio as its pockets.
        // Remove a parent only when it contains two distinct smaller cards.
        let cards = candidates.filter { outer in
            let inner = candidates.filter {
                $0.width < outer.width * 0.65 && outer.contains(CGPoint(x: $0.midX, y: $0.midY))
            }
            guard let first = inner.first else { return true }
            return !inner.contains { PocketTracker.overlap(first, $0) < 0.15 }
        }
        var boxes = [CGRect]()
        for rect in cards.sorted(by: { $0.width > $1.width }) {
            guard !boxes.contains(where: {
                PocketTracker.overlap($0, rect) > 0.25 || $0.contains(CGPoint(x: rect.midX, y: rect.midY))
            }) else { continue }
            boxes.append(rect)
            if boxes.count == 12 { break }
        }
        return boxes
    }

    // Pack header and footer strips into one image. This keeps small collector
    // numbers legible without running a separate Vision request for every card.
    private func recognize(_ cards: [CIImage]) throws -> [CardRead?] {
        guard !cards.isEmpty else { return [] }
        let width: CGFloat = 720, band: CGFloat = 160
        let height = CGFloat(cards.count) * 2 * band
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        var sheet = CIImage(color: .white).cropped(to: bounds)
        for (index, frame) in cards.enumerated() {
            let box = frame.extent
            let scale = width / box.width
            let h = min((band - 8) / scale, box.height * 0.15)
            for row in 0...1 {
                let y = row == 0 ? box.maxY - h : box.minY
                let strip = CGRect(x: box.minX, y: y, width: box.width, height: h)
                let offset = CGFloat(2 * index + row) * band + 4
                let tile = frame.cropped(to: strip)
                    .transformed(by: CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                                       tx: -strip.minX * scale, ty: offset - strip.minY * scale))
                sheet = tile.composited(over: sheet)
            }
        }
        guard let image = context.createCGImage(sheet, from: bounds) else { throw URLError(.cannotDecodeContentData) }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        request.usesLanguageCorrection = false
        request.minimumTextHeight = Float(8 / height)
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        var lines = Array(repeating: [(String, CGFloat)](), count: 2 * cards.count)
        for result in request.results ?? [] {
            let index = Int(result.boundingBox.midY * height / band)
            if lines.indices.contains(index), let text = result.topCandidates(1).first {
                lines[index].append((text.string, result.boundingBox.height))
            }
        }
        return cards.indices.map { i in
            let headers = lines[2 * i].sorted { $0.1 > $1.1 }.map { $0.0 }
            let footers = lines[2 * i + 1].map { $0.0 }
            return CardRead.recognize(headers: headers, footers: footers)
        }
    }
}
