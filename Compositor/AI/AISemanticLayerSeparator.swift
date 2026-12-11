import Foundation
import CoreGraphics

nonisolated struct AISemanticCutout: @unchecked Sendable {
    let name: String
    let image: CGImage
    let unitRect: CGRect
}

/// Model images provide semantic alpha masks only. Every output color comes from the source.
nonisolated enum AISemanticLayerSeparator {
    static func validate(_ image: CGImage, count: Int) throws {
        let bytes = try AINanoBananaImages.pixels(image)
        let alpha = stride(from: 3, to: bytes.count, by: 4)
        guard alpha.contains(where: { bytes[$0] > 0 }),
              count == 1 || alpha.contains(where: { bytes[$0] < 16 }) else {
            throw AIImageError.transport(L10n.t("Each semantic layer must contain a visible object with true transparency outside it. No layers were changed."))
        }
    }

    static func separate(_ images: [ExportRaster], names: [String], source: ExportRaster,
                         pixelBudget: Int = 100_000_000) throws -> [AISemanticCutout] {
        let names = try AISemanticLayers.validatedNames(names, count: images.count)
        let width = source.image.width, height = source.image.height
        guard (1...30_000).contains(width), (1...30_000).contains(height),
              width * height <= 100_000_000 else { throw ProjectError.tooLarge }
        let original = try AINanoBananaImages.pixels(source.image)
        var owner = [UInt8](repeating: 0, count: width * height)
        var confidence = [UInt8](repeating: 0, count: width * height)
        for (index, raster) in images.enumerated() {
            try Task.checkCancellation()
            let ratio = CGFloat(raster.image.width) / CGFloat(raster.image.height)
            guard abs(ratio / (CGFloat(width) / CGFloat(height)) - 1) < 0.02 else {
                throw AIImageError.transport(L10n.t("The returned layers do not share the original canvas proportions."))
            }
            try validate(raster.image, count: images.count)
            let fitted = try AIImagePipeline.fit(raster.image, to: CGSize(width: width, height: height))
            let pixels = try AINanoBananaImages.pixels(fitted)
            for y in 0..<height {
                try Task.checkCancellation()
                for x in 0..<width {
                    let i = y * width + x, alpha = pixels[i * 4 + 3]
                    // Ties go to the frontmost semantic object. No source pixel is duplicated.
                    if original[i * 4 + 3] > 0, alpha > 0, alpha >= confidence[i] {
                        confidence[i] = alpha; owner[i] = UInt8(index + 1)
                    }
                }
            }
        }
        let count = images.count + 1
        var minX = [Int](repeating: width, count: count), minY = [Int](repeating: height, count: count)
        var maxX = [Int](repeating: -1, count: count), maxY = [Int](repeating: -1, count: count)
        for y in 0..<height {
            try Task.checkCancellation()
            for x in 0..<width where original[(y * width + x) * 4 + 3] > 0 {
                let index = Int(owner[y * width + x])
                minX[index] = min(minX[index], x); maxX[index] = max(maxX[index], x)
                minY[index] = min(minY[index], y); maxY[index] = max(maxY[index], y)
            }
        }
        guard (1..<count).allSatisfy({ maxX[$0] >= minX[$0] }) else {
            throw AIImageError.transport(L10n.t("A semantic object has no visible source pixels. Try again with clearer split instructions."))
        }
        var result: [AISemanticCutout] = [], used = 0
        for index in 0..<count where maxX[index] >= minX[index] {
            try Task.checkCancellation()
            let w = maxX[index] - minX[index] + 1, h = maxY[index] - minY[index] + 1
            guard w * h <= pixelBudget - used else { throw ProjectError.tooLarge }
            used += w * h
            let context = try BrushRaster.context(width: w, height: h, mask: false)
            context.clear(CGRect(x: 0, y: 0, width: w, height: h))
            guard let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { throw ExportError.render }
            for y in 0..<h {
                try Task.checkCancellation()
                for x in 0..<w {
                    let sourceIndex = (y + minY[index]) * width + x + minX[index]
                    guard Int(owner[sourceIndex]) == index else { continue }
                    for c in 0..<4 { bytes[(y * w + x) * 4 + c] = original[sourceIndex * 4 + c] }
                }
            }
            guard let image = context.makeImage() else { throw ExportError.render }
            result.append(AISemanticCutout(name: index == 0 ? L10n.t("Unassigned pixels") : names[index - 1], image: image,
                unitRect: CGRect(x: CGFloat(minX[index]) / CGFloat(width), y: CGFloat(minY[index]) / CGFloat(height),
                                 width: CGFloat(w) / CGFloat(width), height: CGFloat(h) / CGFloat(height))))
        }
        return result
    }
}
