import CoreGraphics
import Foundation

struct AILayerDecompositionSource {
    let layer: ImageLayer
    let image: CGImage
    let placement: LayerTransform
    let coverage: CGImage?
}

extension EditorSession {
    var canDecomposeActiveLayer: Bool {
        canOpenNanoBanana && activeLayer?.asset != nil && activeLayer?.isGroup == false
            && activeLayer?.adjustment == nil
    }

    /// Render only the layer's local pixels. Its document placement is carried separately,
    /// so rotation, flips and pixels beyond the canvas survive the round trip.
    func layerDecompositionSource() throws -> AILayerDecompositionSource {
        guard let layer = activeLayer, let asset = layer.asset, !layer.isGroup,
              layer.adjustment == nil else {
            throw AIImageError.transport(L10n.t("Select a pixel layer to decompose."))
        }
        let mask = layer.mask?.clipImage(placement: layer.maskTransform, over: layer.transform,
                                         width: asset.image.width, height: asset.image.height)
        var image: CGImage
        let placement: LayerTransform
        if let effects = LayerEffectsRenderer.cached(asset.image, mask: mask, effects: layer.effects) {
            image = effects.image
            placement = LayerEffectsRenderer.placed(layer.transform, image: image, inset: effects.inset)
        } else {
            let context = try BrushRaster.context(width: asset.image.width, height: asset.image.height, mask: false)
            let local = LayerTransform(origin: .zero, size: CGSize(width: asset.image.width, height: asset.image.height))
            LayerRenderer.draw(asset.image, transform: local, center: local.center, opacity: 1,
                               blendMode: .normal, mask: mask, in: context)
            guard let rendered = context.makeImage() else { throw ExportError.render }
            image = rendered
            placement = layer.transform
        }
        if let clipping = try decompositionClippingCoverage(for: layer, placement: placement, width: image.width, height: image.height) {
            let context = try BrushRaster.context(width: image.width, height: image.height, mask: false)
            let local = LayerTransform(origin: .zero, size: CGSize(width: image.width, height: image.height))
            LayerRenderer.draw(image, transform: local, center: local.center, opacity: 1, blendMode: .normal, mask: clipping, in: context)
            guard let clipped = context.makeImage() else { throw ExportError.render }
            image = clipped
        }
        let pixels = try AINanoBananaImages.pixels(image)
        let alpha = stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] }
        let coverage: CGImage?
        if alpha.allSatisfy({ $0 == 255 }) { coverage = nil }
        else { coverage = try PSDChannelCoder.maskImage(width: image.width, height: image.height, gray: alpha) }
        return AILayerDecompositionSource(layer: layer, image: image, placement: placement, coverage: coverage)
    }

    /// Bake live clipping into the local alpha without including the base's visible colors.
    private func decompositionClippingCoverage(for layer: ImageLayer, placement: LayerTransform, width: Int, height: Int) throws -> CGImage? {
        guard var next = layer.maskSourceID else { return nil }
        let records = Dictionary(uniqueKeysWithValues: (document?.layers ?? []).map { ($0.id, $0) })
        let map = placement.unitToDocument.inverted().concatenating(CGAffineTransform(scaleX: CGFloat(width), y: CGFloat(height)))
        var coverage = [UInt8](repeating: 255, count: width * height)
        var visited: Set<UUID> = [layer.id]
        while true {
            guard visited.count < 256, visited.insert(next).inserted,
                  let base = records[next], let asset = base.asset else { throw ProjectError.invalid }
            let mask = base.mask?.clipImage(placement: base.maskTransform, over: base.transform,
                                            width: asset.image.width, height: asset.image.height)
            let context = try BrushRaster.context(width: width, height: height, mask: false)
            context.concatenate(map)
            var opacity = base.opacity
            var parent = base.parentID
            while let id = parent, let folder = records[id] { opacity *= folder.opacity; parent = folder.parentID }
            if let effects = LayerEffectsRenderer.cached(asset.image, mask: mask, effects: base.effects) {
                let placed = LayerEffectsRenderer.placed(base.transform, image: effects.image, inset: effects.inset)
                LayerRenderer.draw(effects.image, transform: placed, center: placed.center, opacity: opacity,
                                   blendMode: .normal, mask: nil, in: context)
            } else {
                LayerRenderer.draw(asset.image, transform: base.transform, center: base.transform.center, opacity: opacity,
                                   blendMode: .normal, mask: mask, in: context)
            }
            guard let image = context.makeImage() else { throw ExportError.render }
            let pixels = try AINanoBananaImages.pixels(image)
            for i in coverage.indices { coverage[i] = UInt8((Int(coverage[i]) * Int(pixels[i * 4 + 3]) + 127) / 255) }
            guard let source = base.maskSourceID else { break }
            next = source
        }
        return try PSDChannelCoder.maskImage(width: width, height: height, gray: coverage)
    }

    func layerDecompositionDependencies() -> [ImageLayer] {
        let layers = document?.layers ?? []
        let records = Dictionary(uniqueKeysWithValues: layers.map { ($0.id, $0) })
        var ids = Set<UUID>(), bases = Set<UUID>()
        var next = activeLayer?.maskSourceID
        while let id = next, bases.insert(id).inserted, let base = records[id] {
            ids.insert(id)
            var parent = base.parentID
            while let ancestor = parent, ids.insert(ancestor).inserted { parent = records[ancestor]?.parentID }
            next = base.maskSourceID
        }
        return layers.filter { ids.contains($0.id) }
    }

    /// Shared by table-level and cell-level contextual menus; selected rows never collapse a multi-selection.
    func prepareLayerContextMenu(_ id: UUID) {
        guard canEditLayers, !selectedLayerIDs.contains(id) else { return }
        selectLayer(id)
    }
}
