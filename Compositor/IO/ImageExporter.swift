import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

nonisolated enum ExportError: LocalizedError {
    case tooLarge, render, encode
    var errorDescription: String? {
        switch self {
        case .tooLarge: "Image export supports canvases up to 100 megapixels and 30,000 pixels per side."
        case .render: "The canvas could not be rendered. Try a smaller canvas."
        case .encode: "The image could not be encoded."
        }
    }
}

actor ImageExporter {
    static let shared = ImageExporter()

    func render(_ snapshot: ProjectSnapshot) throws -> ExportRaster {
        let width = snapshot.manifest.width, height = snapshot.manifest.height
        guard (1...30_000).contains(width), (1...30_000).contains(height),
              width * height <= 100_000_000 else { throw ExportError.tooLarge }
        return try autoreleasepool {
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                throw ExportError.render
            }
            context.clear(CGRect(x: 0, y: 0, width: width, height: height))
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            let records = Dictionary(uniqueKeysWithValues: snapshot.manifest.layers.map { ($0.id, $0) })
            for layer in snapshot.manifest.layers {
                guard layer.imageFile == nil || snapshot.images[layer.id] != nil,
                      layer.maskFile == nil || snapshot.masks[layer.id] != nil else { throw ProjectError.missingImage }
            }
            try LiveMaskGraph.validate(snapshot.manifest.layers)
            let live = LiveMaskRenderer(bounds: CGRect(x: 0, y: 0, width: width, height: height), source: { records[$0]?.maskSourceID }) { id, target in
                guard let layer = records[id], let image = snapshot.images[id]?.image else { return }
                let opacity = layer.effectiveOpacity(in: records)
                let mask = snapshot.mask(for: layer).flatMap { $0.clipImage(placement: $0.placement, over: layer.transform, width: image.width, height: image.height) }
                let effects = LayerEffectsRenderer.cached(image, mask: mask, effects: layer.effects)
                func drawLayer(_ mode: LayerBlendMode, _ into: CGContext) {
                    if let effects {
                        let grown = LayerEffectsRenderer.placed(layer.transform, image: effects.image, inset: effects.inset)
                        LayerRenderer.draw(effects.image, transform: grown, center: grown.center,
                            opacity: opacity, blendMode: mode, mask: nil, in: into)
                        return
                    }
                    LayerRenderer.draw(image, transform: layer.transform, center: layer.transform.center,
                        opacity: opacity, blendMode: mode, mask: mask, in: into)
                }
                let mode = layer.blendMode ?? .normal
                // Core Graphics blends these two wrong; see SeparableBlend.
                if SeparableBlend.isCoreGraphicsWrong(mode), SeparableBlend.draw(mode, in: target, body: { drawLayer(.normal, $0) }) { return }
                drawLayer(mode, target)
            }
            live.adjustment = { records[$0]?.adjustment }
            live.adjustmentOpacity = { records[$0]?.effectiveOpacity(in: records) ?? 1 }
            live.adjustmentClip = { id, ctx in
                if let layer = records[id], let image = snapshot.mask(for: layer)?.enabledImage {
                    FolderMaskClip(image: image, transform: layer.transform).apply(center: layer.transform.center, in: ctx)
                }
            }
            live.prepareStacks(LayerHierarchy.visibleLayers(snapshot.manifest.layers).map(\.id), parent: { records[$0]?.parentID }, blend: { records[$0]?.blendMode ?? .normal })
            FolderMaskClip.draw(LayerHierarchy.visibleLayers(snapshot.manifest.layers).map(\.id), parent: { records[$0]?.parentID }, clip: { id in
                guard let folder = records[id], let image = snapshot.mask(for: folder)?.enabledImage else { return nil }
                let clip = FolderMaskClip(image: image, transform: folder.transform)
                return { clip.apply(center: folder.transform.center, in: $0) }
            }, in: context) { live.drawComposite($0, in: context) }
            guard let image = context.makeImage() else { throw ExportError.render }
            return ExportRaster(image: image, resolution: snapshot.manifest.resolution ?? 72)
        }
    }

    func pngData(_ snapshot: ProjectSnapshot) throws -> Data {
        let raster = try render(snapshot)
        return try encode(raster.image, type: .png, properties: [
            kCGImagePropertyDPIWidth: raster.resolution, kCGImagePropertyDPIHeight: raster.resolution
        ] as CFDictionary)
    }

    private func encode(_ image: CGImage, type: UTType, properties: CFDictionary? = nil) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            throw ExportError.encode
        }
        CGImageDestinationAddImage(destination, image, properties)
        guard CGImageDestinationFinalize(destination) else { throw ExportError.encode }
        return data as Data
    }

    func jpeg(_ raster: ExportRaster, options: JPEGOptions) throws -> JPEGResult {
        try Task.checkCancellation()
        return try autoreleasepool {
            let image = raster.image
            guard let context = CGContext(data: nil, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw ExportError.render }
            context.setFillColor(CGColor(colorSpace: context.colorSpace!,
                components: [options.red, options.green, options.blue, 1])!)
            let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            context.fill(bounds)
            context.draw(image, in: bounds)
            guard let flattened = context.makeImage() else { throw ExportError.render }
            try Task.checkCancellation()
            let data = try encode(flattened, type: .jpeg,
                properties: [kCGImageDestinationLossyCompressionQuality: min(1, max(0, options.quality)),
                             kCGImagePropertyDPIWidth: raster.resolution,
                             kCGImagePropertyDPIHeight: raster.resolution] as CFDictionary)
            try Task.checkCancellation()
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1000,
                    kCGImageSourceCreateThumbnailWithTransform: true
                  ] as CFDictionary) else { throw ExportError.encode }
            return JPEGResult(data: data, preview: preview)
        }
    }

    /// Complex dependent stacks use a visible compatibility composite and hidden source pixels.
    nonisolated static func needsPSDComposite(_ snapshot: ProjectSnapshot) -> Bool {
        snapshot.manifest.layers.contains {
            $0.adjustment != nil || $0.maskSourceID != nil || ($0.isGroup == true && $0.maskFile != nil)
        }
    }

    func psdData(_ snapshot: ProjectSnapshot) throws -> Data {
        let composite = try render(snapshot).image
        let fallback = Self.needsPSDComposite(snapshot)
        var layers: [PSDRecord] = []
        let keys: [LayerBlendMode: String] = [.normal: "norm", .multiply: "mul ", .screen: "scrn",
            .overlay: "over", .softLight: "sLit", .darken: "dark", .lighten: "lite", .difference: "diff",
            .colorDodge: "div ", .colorBurn: "idiv", .hue: "hue ", .saturation: "sat ",
            .color: "colr", .luminosity: "lum "]
        var usedPixels = 0
        for original in snapshot.manifest.layers {
            try Task.checkCancellation()
            var record = PSDRecord(id: original.id, parentID: fallback ? nil : original.parentID, name: original.name)
            record.isVisible = !fallback && original.isVisible
            record.opacity = original.opacity ?? 1
            record.blendKey = keys[original.blendMode ?? .normal] ?? "norm"
            if original.isGroup == true {
                if fallback { continue }
                record.isGroup = true
                record.blendKey = "pass"
                layers.append(record)
                continue
            }
            guard let asset = snapshot.images[original.id] else { continue }
            var transform = original.transform
            if let effects = LayerEffectsRenderer.cached(asset.image, mask: nil, effects: original.effects) {
                transform = LayerEffectsRenderer.placed(transform, image: effects.image, inset: effects.inset)
            }
            let corners = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)].map { transform.point($0) }
            let left = floor(corners.map(\.x).min()!), top = floor(corners.map(\.y).min()!)
            let width = Int(ceil(corners.map(\.x).max()!) - left)
            let height = Int(ceil(corners.map(\.y).max()!) - top)
            guard width > 0, height > 0, width <= 30_000, height <= 30_000,
                  width * height <= 100_000_000 - usedPixels else { throw ExportError.tooLarge }
            usedPixels += width * height
            var shifted = original.transform
            shifted.origin.x -= left; shifted.origin.y -= top
            var layer = ProjectLayerRecord(id: original.id, name: original.name, isVisible: true,
                transform: shifted, imageFile: original.imageFile, opacity: 1, blendMode: .normal,
                maskFile: original.maskFile, maskEnabled: original.maskEnabled,
                maskPlacement: original.maskPlacement, maskLinked: original.maskLinked,
                shape: original.shape, effects: original.effects, text: original.text)
            if var placement = layer.maskPlacement {
                placement.origin.x -= left; placement.origin.y -= top; layer.maskPlacement = placement
            }
            // Aligned pixel masks stay independently editable; other placements are baked into alpha.
            let separateMask = original.effects == nil && original.transform.rotation == 0
                && !original.transform.flipX && !original.transform.flipY
                && original.maskPlacement == nil && original.transform.origin.x == left && original.transform.origin.y == top
                && snapshot.masks[original.id]?.image.width == width && snapshot.masks[original.id]?.image.height == height
            if separateMask {
                record.mask = snapshot.masks[original.id]?.image
                record.maskEnabled = original.maskEnabled ?? true
                record.maskLinked = original.maskLinked ?? true
                layer.maskFile = nil; layer.maskEnabled = nil
            }
            var manifest = snapshot.manifest
            manifest = ProjectManifest(documentID: manifest.documentID, width: width, height: height,
                activeLayerID: layer.id, layers: [layer])
            record.image = try render(ProjectSnapshot(manifest: manifest, images: snapshot.images, masks: snapshot.masks)).image
            record.bounds = CGRect(x: left, y: top, width: CGFloat(width), height: CGFloat(height))
            layers.append(record)
        }
        if fallback || layers.isEmpty {
            var preview = PSDRecord(id: UUID(), name: "Composite")
            preview.image = composite
            preview.bounds = CGRect(x: 0, y: 0, width: composite.width, height: composite.height)
            layers.append(preview)
        }
        return try PSDWriter.data(PSDDocument(width: snapshot.manifest.width, height: snapshot.manifest.height,
            resolution: snapshot.manifest.resolution ?? 72, layers: layers), composite: composite)
    }

    func exportPSD(_ snapshot: ProjectSnapshot, to url: URL) throws {
        try write(psdData(snapshot), to: url)
    }

    func exportPNG(_ snapshot: ProjectSnapshot, to url: URL) throws {
        let data = try pngData(snapshot)
        try write(data, to: url)
    }

    func write(_ data: Data, to url: URL) throws {
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { target in
            do { try data.write(to: target, options: .atomic) }
            catch { writeError = error }
        }
        if let error = coordinationError ?? writeError { throw error }
    }
}

nonisolated struct ExportRaster: @unchecked Sendable {
    let image: CGImage
    var resolution: Double = 72
}
nonisolated struct JPEGOptions: Equatable, Sendable {
    var quality: Double = 0.85
    var red: CGFloat = 1
    var green: CGFloat = 1
    var blue: CGFloat = 1
}
nonisolated struct JPEGResult: @unchecked Sendable {
    let data: Data
    let preview: CGImage
}
