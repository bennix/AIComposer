// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Xu Zhiping. All rights reserved.
// See LICENSING.md for the scope of original and third-party code.

import AppKit

extension EditorSession {
    var canMoveSelectedObjectToLayer: Bool {
        !isTransferringObject && pixelMove == nil && canPaint && !isMaskSelected && selection?.isEmpty == false && activeLayer?.asset != nil
    }

    var objectDestinationLayers: [ImageLayer] {
        document?.layers.filter { $0.id != activeLayerID && !$0.isGroup && $0.adjustment == nil } ?? []
    }

    /// Cut the selected original pixels and merge/place them without changing their document coordinates.
    /// All rendering succeeds before either layer is changed, then both changes form one undo entry.
    func moveSelectedObject(to destinationID: UUID? = nil) async {
        guard canMoveSelectedObjectToLayer, let document, let source = activeLayer,
              let sourceImage = source.asset?.image, let selected = selection else { return }
        let target: ImageLayer?
        if let destinationID {
            guard let destination = objectDestinationLayers.first(where: { $0.id == destinationID }) else { return }
            target = destination
        } else {
            guard document.layers.count < 10_000 else { return }
            target = nil
        }
        isTransferringObject = true
        isProjectBusy = true
        defer {
            isProjectBusy = false
            isTransferringObject = false
        }
        do {
            let sourceBounds = CGRect(x: 0, y: 0, width: sourceImage.width, height: sourceImage.height)
                .applying(BrushRaster.pixelToDocument(source.transform, width: sourceImage.width, height: sourceImage.height)).integral
            guard let lifted = try renderSelectedPixels(from: source, mask: false, bounds: sourceBounds) else { return }
            let asset = try AIImagePipeline.asset(from: lifted.image, name: L10n.t("Selected Object"))
            var placed: ImageLayer
            if let target {
                placed = target
                if target.asset != nil {
                    let transform = LayerTransform(origin: lifted.region.origin, size: lifted.region.size)
                    let merged = try FloatingMerge.merge(lifted.image, transform: transform, into: target)
                    placed.asset = merged.asset
                    placed.transform = merged.transform
                    placed.mask = merged.mask
                } else {
                    if var mask = placed.mask {
                        mask.placement = target.maskTransform
                        placed.mask = mask
                    }
                    placed.asset = asset
                    placed.transform = LayerTransform(origin: lifted.region.origin, size: lifted.region.size)
                }
                placed.text = nil
                placed.shape = nil
            } else {
                placed = ImageLayer(asset: asset, origin: lifted.region.origin)
                placed.parentID = source.parentID
                placed.opacity = source.opacity
                placed.blendMode = source.blendMode
            }
            let oldTargetPixels = target?.asset.map { $0.image.width * $0.image.height } ?? 0
            let newTargetPixels = placed.asset.map { $0.image.width * $0.image.height } ?? 0
            let otherMaskPixels = document.layers.filter { $0.id != target?.id }
                .reduce(0) { $0 + ($1.mask.map { $0.asset.image.width * $0.asset.image.height } ?? 0) }
            let newMaskPixels = placed.mask.map { $0.asset.image.width * $0.asset.image.height } ?? 0
            guard otherMaskPixels + newMaskPixels <= 100_000_000 else { throw ProjectError.tooLarge }
            let cut = try makeRasterEdit(for: source, editingBounds: sourceBounds)
            cut.pixelLimit -= max(0, newTargetPixels - oldTargetPixels)
            try cut.clearPixels()
            let replacement = placed
            try await commitRasterEdit(cut, name: "Move Object to Layer", validateBeforeCommit: {
                self.document?.id == document.id && self.selection == selected
                    && self.document?.layers.first(where: { $0.id == source.id }) == source
                    && (target == nil || self.document?.layers.first(where: { $0.id == target?.id }) == target)
            }) {
                if let target, let index = self.document?.layers.firstIndex(where: { $0.id == target.id }) {
                    self.document?.layers[index] = replacement
                } else if let index = self.document?.layers.firstIndex(where: { $0.id == source.id }) {
                    self.document?.layers.insert(replacement, at: index + 1)
                }
                self.activeLayerID = replacement.id
                self.isMaskSelected = false
            }
        } catch {
            brushError = error.localizedDescription
        }
    }
}
