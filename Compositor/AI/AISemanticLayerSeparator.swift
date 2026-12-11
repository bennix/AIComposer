import Foundation
import CoreGraphics

nonisolated struct AISemanticCutout: @unchecked Sendable {
    let name: String
    let image: CGImage
    let unitRect: CGRect
}

/// Model images provide semantic alpha masks only. Every output color comes from the source.
nonisolated enum AISemanticLayerSeparator {
    /// Accept alpha cutouts and opaque black/white semantic masks. RGB artwork is never a mask.
    static func maskImage(_ image: CGImage, count: Int) throws -> CGImage {
        var bytes = try AINanoBananaImages.pixels(image)
        let pixels = image.width * image.height
        let alpha = stride(from: 3, to: bytes.count, by: 4)
        var minAlpha: UInt8 = 255, maxAlpha: UInt8 = 0
        for i in alpha { minAlpha = min(minAlpha, bytes[i]); maxAlpha = max(maxAlpha, bytes[i]) }
        guard maxAlpha > 0 else {
            throw AIImageError.transport(L10n.t("The model returned an empty semantic mask."))
        }
        if minAlpha < 16 || (count == 1 && minAlpha < 255) { return image }
        var neutral = 0, binary = 0, dark = 0, light = 0
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let r = Int(bytes[i]), g = Int(bytes[i + 1]), b = Int(bytes[i + 2])
            let v = (r * 54 + g * 183 + b * 19 + 128) / 256
            if max(r, max(g, b)) - min(r, min(g, b)) <= 12 { neutral += 1 }
            if v <= 24 { dark += 1; binary += 1 }
            if v >= 231 { light += 1; binary += 1 }
        }
        guard neutral * 100 >= pixels * 98, binary * 100 >= pixels * 80 else {
            throw AIImageError.transport(L10n.format("Returned image is not a semantic black/white mask (%d × %d, alpha %d–%d). The source was not changed.", image.width, image.height, Int(minAlpha), Int(maxAlpha)))
        }
        guard light > 0 else {
            throw AIImageError.transport(L10n.t("The model returned an empty semantic mask."))
        }
        guard dark > 0 || count == 1 else {
            throw AIImageError.transport(L10n.t("The semantic mask covers the entire image instead of one object."))
        }
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let v = (Int(bytes[i]) * 54 + Int(bytes[i + 1]) * 183 + Int(bytes[i + 2]) * 19 + 128) / 256
            let a: UInt8 = v >= 128 ? 255 : 0
            bytes[i] = a; bytes[i + 1] = a; bytes[i + 2] = a; bytes[i + 3] = a
        }
        let context = try BrushRaster.context(width: image.width, height: image.height, mask: false)
        guard let output = context.data else { throw ExportError.render }
        bytes.withUnsafeBytes { output.copyMemory(from: $0.baseAddress!, byteCount: bytes.count) }
        guard let mask = context.makeImage() else { throw ExportError.render }
        return mask
    }

    static func validate(_ image: CGImage, count: Int) throws { _ = try maskImage(image, count: count) }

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
            let mask: CGImage
            do { mask = try maskImage(raster.image, count: images.count) }
            catch {
                throw AIImageError.transport(L10n.format("Semantic layer %d (%@): %@", index + 1, names[index], error.localizedDescription))
            }
            let fitted = try AIImagePipeline.fit(mask, to: CGSize(width: width, height: height))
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

/// Fill enclosed zero-alpha regions only; edge-connected transparency is the object's exterior.
nonisolated enum AILayerHoleFill {
    static func coverage(from image: CGImage) throws -> CGImage {
        let width = image.width, height = image.height
        guard width > 0, height > 0, width * height <= 100_000_000 else { throw ProjectError.tooLarge }
        let pixels = try AINanoBananaImages.pixels(image)
        var outside = [UInt8](repeating: 0, count: width * height)
        var queue: [Int32] = []
        func visit(_ index: Int) {
            if outside[index] == 0 && pixels[index * 4 + 3] == 0 {
                outside[index] = 1; queue.append(Int32(index))
            }
        }
        for x in 0..<width { visit(x); visit((height - 1) * width + x) }
        for y in 0..<height { visit(y * width); visit(y * width + width - 1) }
        var head = 0
        while head < queue.count {
            if head % 65536 == 0 { try Task.checkCancellation() }
            let index = Int(queue[head]); head += 1
            let x = index % width, y = index / width
            if x > 0 { visit(index - 1) }
            if x + 1 < width { visit(index + 1) }
            if y > 0 { visit(index - width) }
            if y + 1 < height { visit(index + width) }
        }
        var gray = [UInt8](repeating: 0, count: width * height), count = 0
        for index in gray.indices where pixels[index * 4 + 3] == 0 && outside[index] == 0 {
            gray[index] = 255; count += 1
        }
        guard count > 0 else {
            throw AIImageError.transport(L10n.t("No enclosed transparent holes were found in this layer."))
        }
        return try PSDChannelCoder.maskImage(width: width, height: height, gray: gray)
    }
}
