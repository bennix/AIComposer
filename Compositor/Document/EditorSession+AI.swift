import Foundation
import CoreGraphics

extension EditorSession {
    var canOpenAIGenerate: Bool {
        // Always observe generation and delayed busy state before checking the unobserved lock.
        _ = showsBusy
        return hasAIBackgroundCapacity && !isGeneratingAI && !isImporting && levels == nil && hueSaturation == nil && filterEdit == nil && !isProjectBusy
    }

    func canOpen(_ kind: AISheetKind) -> Bool {
        guard canOpenAIGenerate, nanoBananaAction == nil else { return false }
        switch kind.input {
        case .none: return true
        case .canvas, .canvasOrSelection, .expand: return document != nil
        case .selection: return document != nil && (selection?.isEmpty == false || hasAIObjectTarget)
        }
    }

    var canOpenAIFill: Bool { canOpen(.fill) }
    var canOpenAIRemove: Bool { canOpen(.removeObject) }
    var canOpenAIHandwriting: Bool { canOpen(.handwriting) }
    var canOpenAIExpand: Bool { canOpen(.expand) }

    func openAI(_ kind: AISheetKind) {
        guard canOpen(kind) else {
            if kind.needsSelection { importError = AIImageError.noSelection.localizedDescription }
            return
        }
        commitTransform()
        cancelCrop()
        cancelLasso()
        aiSheet = kind
    }

    func insertGenerated(_ asset: ImportedImage, origin: CGPoint? = nil, atBottom: Bool = false,
                         displaySize: CGSize? = nil) {
        beginEdit(asset.name)
        defer { endEdit() }
        if document == nil {
            document = CanvasDocument(width: asset.image.width, height: asset.image.height)
            viewport.fit(documentSize: document!.size)
        }
        guard let document else { return }
        let layerWidth = displaySize?.width ?? CGFloat(asset.image.width)
        let layerHeight = displaySize?.height ?? CGFloat(asset.image.height)
        let placed = origin ?? CGPoint(
            x: floor((CGFloat(document.width) - layerWidth) / 2),
            y: floor((CGFloat(document.height) - layerHeight) / 2)
        )
        var layer = ImageLayer(asset: asset, origin: placed)
        if let displaySize { layer.transform.size = displaySize }
        layer.parentID = atBottom ? nil : (activeLayer?.isGroup == true ? activeLayerID : activeLayer?.parentID)
        if atBottom {
            self.document?.layers.insert(layer, at: 0)
        } else {
            if let parent = layer.parentID { collapsedGroupIDs.remove(parent) }
            self.document?.layers.append(layer)
        }
        activeLayerID = layer.id
    }

    func performAI(
        kind: AISheetKind,
        prompt: String,
        referencePNGs: [Data] = [],
        poseGuidePNG: Data? = nil,
        model: AIImageModel,
        size: AIImageSize,
        expand: (left: Int, right: Int, top: Int, bottom: Int) = (0, 0, 0, 0),
        settings: AISettingsController = .shared,
        nanoBananaAspectRatio: String? = nil,
        nanoBananaResolution: String = "2K",
        client: AIImageClient = AIImageClient()
    ) async {
        let credentials = settings.credentials.trimmed
        guard credentials.hasAPIKey else {
            importError = AICredentialError.missingKey.localizedDescription
            return
        }
        if kind.needsSelection, !hasAIEditRegion(for: kind) {
            importError = AIImageError.noSelection.localizedDescription
            return
        }
        if brushStroke != nil { await finishBrush() }
        commitTransform()
        cancelCrop()
        isGeneratingAI = true
        isProjectBusy = true
        defer {
            isProjectBusy = false
            isGeneratingAI = false
        }
        do {
            if kind == .recognizeText {
                try await runAIRecognizeText(extra: prompt, credentials: credentials, client: client)
                return
            }
            let combined = AIImagePipeline.combinedPrompt(
                kind: kind,
                extra: prompt,
                hasSelection: hasAIEditRegion(for: kind)
            )
            if kind.requiresPrompt && combined.isEmpty {
                importError = AIImageError.emptyPrompt.localizedDescription
                return
            }
            switch kind.input {
            case .none:
                let image = try await client.generate(AIImageRequest(
                    credentials: credentials, model: model, prompt: combined, size: size, referencePNGs: referencePNGs, poseGuidePNG: poseGuidePNG,
                    aspectRatioOverride: nanoBananaAspectRatio, resolution: nanoBananaResolution))
                let asset = try AIImagePipeline.asset(from: image.data, name: kind.layerName)
                aiSheet = nil
                insertGenerated(asset)
            case .expand:
                try await runAIExpand(prompt: combined, model: model, size: size, expand: expand,
                                      credentials: credentials, client: client)
            case .canvas, .selection, .canvasOrSelection:
                try await runAIEdit(kind: kind, prompt: combined, referencePNGs: referencePNGs, poseGuidePNG: poseGuidePNG, model: model, size: size,
                                    credentials: credentials, client: client)
            }
        } catch {
            importError = error.localizedDescription
        }
    }

    private func editSelection(for kind: AISheetKind) -> DocumentSelection? {
        switch kind.input {
        case .selection, .canvasOrSelection: selection
        default: nil
        }
    }

    /// Pixel marquee, or the painted pixels of one or more selected objects (including live text).
    var hasAIObjectTarget: Bool { !aiEditableLayers().isEmpty }

    func hasAIEditRegion(for kind: AISheetKind) -> Bool {
        switch kind.input {
        case .selection: selection?.isEmpty == false || hasAIObjectTarget
        case .canvasOrSelection: true
        default: false
        }
    }

    /// Selected pixel / text layers, expanding a selected folder to its painted descendants.
    func aiEditableLayers() -> [ImageLayer] {
        guard let document else { return [] }
        var ids = selectedLayerIDs
        for id in selectedLayerIDs { ids.formUnion(descendantIDs(of: id)) }
        let visible = document.effectiveVisibleIDs
        return document.renderLayers.filter {
            ids.contains($0.id) && visible.contains($0.id) && !$0.isGroup
                && $0.asset != nil && $0.adjustment == nil
        }
    }

    private func runAIEdit(
        kind: AISheetKind,
        prompt: String,
        referencePNGs: [Data],
        poseGuidePNG: Data?,
        model: AIImageModel,
        size: AIImageSize,
        credentials: AICredentials,
        client: AIImageClient
    ) async throws {
        guard let snapshot = projectSnapshot() else { throw AIImageError.noDocument }
        let raster = try await ImageExporter.shared.render(snapshot)
        let work = try aiWorkImage(canvas: raster.image, kind: kind)
        let sendImage = try model.supportsNanoBananaEditing
            ? AINanoBananaImages.uploadImage(work.image)
            : AIImagePipeline.scaledForUpload(work.image)
        let sendMask = try work.mask.map { try AIImagePipeline.scaledForUpload($0) }
        let sendCoverage = try work.coverage.map {
            try AIImagePipeline.sendCoverage(from: $0, selection: work.selectionInWork)
        }
        let maskPNG = try sendMask.map { try AIImagePipeline.pngData(from: $0) }
        let coveragePNG = try sendCoverage.map {
            try AIImagePipeline.pngData(from: model.supportsNanoBananaEditing
                ? AINanoBananaImages.binaryMask($0, size: CGSize(width: sendImage.width, height: sendImage.height))
                : AIImagePipeline.rgbMask(from: try AIImagePipeline.scaledForUpload($0)))
        }
        let matched = AIImageSize.matching(width: work.image.width, height: work.image.height)
        let result = try await client.generate(AIImageRequest(
            credentials: credentials,
            model: model,
            prompt: prompt,
            size: kind.showsSizePicker ? size : matched,
            referencePNGs: referencePNGs,
            poseGuidePNG: poseGuidePNG,
            imagePNG: AIImagePipeline.pngData(from: sendImage),
            maskPNG: maskPNG,
            coveragePNG: coveragePNG,
            selectionHint: AIImagePipeline.selectionHint(for: work)
        ))
        var image = try AIImagePipeline.image(from: result.data)
        let target = CGSize(
            width: CGFloat(work.image.width) * kind.upscaleFactor,
            height: CGFloat(work.image.height) * kind.upscaleFactor
        )
        image = try model.supportsNanoBananaEditing
            ? AIImagePipeline.fit(image, to: target) : AIImagePipeline.placed(image, on: target)
        aiSheet = nil
        try commitAIEdit(generated: image, work: work, kind: kind, selection: editSelection(for: kind),
                         preserveUnselected: model.supportsNanoBananaEditing)
    }

    private func aiWorkImage(canvas: CGImage, kind: AISheetKind) throws -> AIWorkImage {
        if let selection = editSelection(for: kind), !selection.isEmpty {
            return try AIImagePipeline.workImage(canvas: canvas, selection: selection)
        }
        let objects = aiEditableLayers()
        if !objects.isEmpty, kind.input == .selection || kind.input == .canvasOrSelection {
            var coverage = try AIImagePipeline.coverage(
                of: objects,
                canvas: CGSize(width: canvas.width, height: canvas.height)
            )
            if kind.invertsObjectMask, let inverted = AIImagePipeline.invertCoverage(coverage) {
                coverage = inverted
            }
            return try AIImagePipeline.workImage(
                canvas: canvas,
                coverage: coverage,
                selection: AIImagePipeline.bounds(
                    of: objects,
                    canvas: CGSize(width: canvas.width, height: canvas.height)
                )
            )
        }
        return try AIImagePipeline.workImage(canvas: canvas, selection: nil)
    }

    /// Source layers for contextual targeting and editable-text conversion.
    func aiTargetLayer() -> ImageLayer? { aiTargetLayers().first }

    func aiTargetLayers() -> [ImageLayer] {
        let objects = aiEditableLayers()
        if !objects.isEmpty { return objects }
        if let layer = activeLayer, !layer.isGroup, layer.asset != nil, layer.adjustment == nil {
            return [layer]
        }
        if let layer = document?.layers.reversed().first(where: {
            !$0.isGroup && $0.isVisible && $0.asset != nil && $0.adjustment == nil
        }) {
            return [layer]
        }
        return []
    }

    func commitAIEdit(
        generated: CGImage,
        work: AIWorkImage,
        kind: AISheetKind,
        selection: DocumentSelection?,
        preserveUnselected: Bool = false
    ) throws {
        let hasRegion = work.coverage != nil || selection.map { !$0.isEmpty } == true
        if hasRegion, kind.upscaleFactor <= 1 {
            let coverage: CGImage
            if let local = work.coverage {
                coverage = local
            } else if let selection, !selection.isEmpty {
                let full = try selection.coverage(width: Int(work.canvasSize.width), height: Int(work.canvasSize.height))
                coverage = try AIImagePipeline.crop(
                    full,
                    to: CGRect(origin: work.origin, size: CGSize(width: work.image.width, height: work.image.height))
                )
            } else {
                throw AIImageError.noSelection
            }
            try insertAIRepair(generated, work: work, coverage: coverage, actionName: kind.layerName)
            return
        }
        let asset = try AIImagePipeline.asset(from: generated, name: kind.layerName)
        let display = kind.upscaleFactor > 1
            ? CGSize(width: work.image.width, height: work.image.height)
            : nil
        insertGenerated(asset, origin: work.origin, displaySize: display)
    }

    func applyAIPatch(_ patch: CGImage, work: AIWorkImage, actionName: String) throws {
        if let coverage = work.coverage {
            try insertAIRepair(patch, work: work, coverage: coverage, actionName: actionName)
        } else {
            insertGenerated(try AIImagePipeline.asset(from: patch, name: actionName), origin: work.origin)
        }
    }

    /// Keep generated pixels intact; the editable, inward-feathered mask controls the seam.
    private func insertAIRepair(_ image: CGImage, work: AIWorkImage, coverage: CGImage, actionName: String) throws {
        guard let document, document.layers.count < 10_000 else { throw ProjectError.tooLarge }
        let imagePixels = document.layers.reduce(0) { $0 + ($1.asset.map { $0.image.width * $0.image.height } ?? 0) }
        let maskPixels = document.layers.reduce(0) { $0 + ($1.mask.map { $0.asset.image.width * $0.asset.image.height } ?? 0) }
        guard imagePixels + image.width * image.height <= 100_000_000,
              maskPixels + coverage.width * coverage.height <= 100_000_000 else { throw ProjectError.tooLarge }
        let feathered = try AIImagePipeline.repairCoverage(coverage, selection: work.selectionInWork)
        var layer = ImageLayer(asset: try AIImagePipeline.asset(from: image, name: actionName), origin: work.origin)
        layer.mask = LayerMask(asset: try LayerMask.asset(from: feathered))
        beginEdit(actionName)
        self.document?.layers.append(layer)
        activeLayerID = layer.id
        isMaskSelected = true
        endEdit()
    }

    private func runAIRecognizeText(
        extra: String,
        credentials: AICredentials,
        client: AIImageClient
    ) async throws {
        if let selection, !selection.isEmpty, let snapshot = projectSnapshot() {
            let raster = try await ImageExporter.shared.render(snapshot)
            let work = try AIImagePipeline.workImage(canvas: raster.image, selection: selection)
            let style = try await recognizeStyle(
                from: work.image,
                box: CGSize(width: work.image.width, height: work.image.height),
                extra: extra,
                credentials: credentials,
                client: client
            )
            let image = try Self.textImage(style)
            aiSheet = nil
            addPixelLayer(
                image,
                at: work.origin,
                name: Self.layerName(for: style.content),
                editName: AISheetKind.recognizeText.layerName,
                text: LayerText(style: style, image: image)
            )
            editActiveText()
            return
        }
        let targets = aiEditableLayers().filter { $0.liveText == nil && $0.asset != nil }
        guard !targets.isEmpty else {
            if aiEditableLayers().contains(where: { $0.liveText != nil }) {
                throw AIImageError.transport(L10n.t("The selected type is already editable text."))
            }
            throw AIImageError.noSelection
        }
        var converted: [(ImageLayer, LayerTextStyle)] = []
        for target in targets {
            guard let image = target.asset?.image else { continue }
            let style = try await recognizeStyle(
                from: image,
                box: target.transform.size,
                extra: extra,
                credentials: credentials,
                client: client
            )
            converted.append((target, style))
        }
        guard !converted.isEmpty else { throw AIImageError.noTextInResponse }
        aiSheet = nil
        beginEdit(AISheetKind.recognizeText.layerName)
        for (layer, style) in converted {
            try writeLiveText(on: layer, style: style)
        }
        endEdit()
        if let first = converted.first {
            selectLayer(first.0.id)
            editActiveText()
        }
    }

    private func recognizeStyle(
        from image: CGImage,
        box: CGSize,
        extra: String,
        credentials: AICredentials,
        client: AIImageClient
    ) async throws -> LayerTextStyle {
        let send = try AIImagePipeline.scaledForUpload(image)
        let recognized = try await client.recognizeText(
            credentials: credentials,
            imagePNG: AIImagePipeline.pngData(from: send),
            extra: extra
        )
        return recognized.style(box: box, fallbackColor: AIRecognizedText.sampleOpaqueColor(from: image))
    }

    private func writeLiveText(on layer: ImageLayer, style: LayerTextStyle) throws {
        guard let index = document?.layers.firstIndex(where: { $0.id == layer.id }) else { return }
        let image = try Self.textImage(style)
        let thumbnail = try PixelInvert.thumbnail(of: image)
        document?.layers[index] = ImageLayer(
            id: layer.id,
            asset: ImportedImage(image: image, thumbnail: thumbnail, name: Self.layerName(for: style.content)),
            name: Self.layerName(for: style.content),
            isVisible: layer.isVisible,
            transform: layer.transform,
            parentID: layer.parentID,
            isGroup: false,
            opacity: layer.opacity,
            blendMode: layer.blendMode,
            mask: layer.mask,
            maskSourceID: layer.maskSourceID,
            adjustment: nil,
            shape: nil,
            effects: layer.effects,
            text: LayerText(style: style, image: image)
        )
    }

    private func runAIExpand(
        prompt: String,
        model: AIImageModel,
        size _: AIImageSize,
        expand: (left: Int, right: Int, top: Int, bottom: Int),
        credentials: AICredentials,
        client: AIImageClient
    ) async throws {
        guard document != nil, let snapshot = projectSnapshot() else { throw AIImageError.noDocument }
        let left = max(0, expand.left), right = max(0, expand.right)
        let top = max(0, expand.top), bottom = max(0, expand.bottom)
        guard left + right + top + bottom > 0 else {
            throw AIImageError.transport("Enter at least one side to expand.")
        }
        let raster = try await ImageExporter.shared.render(snapshot)
        let work = try AIImagePipeline.expand(canvas: raster.image, left: left, right: right, top: top, bottom: bottom)
        let sendImage = try model.supportsNanoBananaEditing
            ? AINanoBananaImages.uploadImage(work.image) : AIImagePipeline.scaledForUpload(work.image)
        let sendMask = try work.mask.map { try AIImagePipeline.scaledForUpload($0) }
        let sendCoverage = try work.coverage.map { try AIImagePipeline.scaledForUpload($0) }
        let maskPNG = try sendMask.map { try AIImagePipeline.pngData(from: $0) }
        let coveragePNG = try sendCoverage.map {
            try AIImagePipeline.pngData(from: model.supportsNanoBananaEditing
                ? AINanoBananaImages.binaryMask($0, size: CGSize(width: sendImage.width, height: sendImage.height))
                : AIImagePipeline.rgbMask(from: $0))
        }
        let matched = AIImageSize.matching(width: Int(work.canvasSize.width), height: Int(work.canvasSize.height))
        let result = try await client.generate(AIImageRequest(
            credentials: credentials,
            model: model,
            prompt: prompt,
            size: matched,
            imagePNG: AIImagePipeline.pngData(from: sendImage),
            maskPNG: maskPNG,
            coveragePNG: coveragePNG,
            selectionHint: L10n.t("ai.prompt.expandSeam")
        ))
        var image = try AIImagePipeline.image(from: result.data)
        image = try AIImagePipeline.placed(image, on: work.canvasSize)
        let original = CGRect(x: left, y: top, width: raster.image.width, height: raster.image.height)
        let overlap = AIImagePipeline.expandOverlap(
            original: CGSize(width: raster.image.width, height: raster.image.height),
            left: left, right: right, top: top, bottom: bottom
        )
        let border = try AIImagePipeline.expandBorder(from: image, original: original, overlap: overlap)
        let options = CanvasSizeOptions(
            width: Int(work.canvasSize.width),
            height: Int(work.canvasSize.height),
            anchor: 4,
            fill: nil,
            contentOffset: CGPoint(x: left, y: top)
        )
        let resized = try await CanvasResizer.shared.resize(snapshot, to: options)
        aiSheet = nil
        applyDocumentSize(resized, actionName: AISheetKind.expand.layerName)
        insertGenerated(try AIImagePipeline.asset(from: border, name: AISheetKind.expand.layerName),
                        origin: .zero)
    }
}

extension EditorSession {
    var canOpenNanoBanana: Bool {
        AISettingsController.shared.selectedModel.supportsNanoBananaEditing && canOpenAIGenerate
            && document != nil && aiSheet == nil && nanoBananaAction == nil
    }

    func openNanoBanana(_ action: AINanoBananaAction) {
        guard canOpenNanoBanana, !action.requiresPixelLayer || canDecomposeActiveLayer else { return }
        commitTransform()
        cancelCrop()
        cancelLasso()
        nanoBananaAction = action
    }

    func activateNanoBananaPixelTarget(path: CGPath, preferredPoint: CGPoint?) {
        guard let document else { return }
        let bounds = path.boundingBoxOfPath
        let center = preferredPoint ?? CGPoint(x: bounds.midX, y: bounds.midY)
        var candidates = [center]
        for row in 0..<8 {
            let y = bounds.minY + bounds.height * (CGFloat(row) + 0.5) / 8
            for column in 0..<8 {
                let x = bounds.minX + bounds.width * (CGFloat(column) + 0.5) / 8
                candidates.append(CGPoint(x: x, y: y))
            }
        }
        for point in candidates where path.contains(point, using: .winding) {
            if let id = LayerHit.layer(under: point, in: document, visible: document.effectiveVisibleIDs),
               let layer = document.layers.first(where: { $0.id == id }), layer.asset != nil, !layer.isGroup {
                activeLayerID = id
                isMaskSelected = false
                return
            }
        }
    }

    func performNanoBanana(
        action: AINanoBananaAction,
        target: String,
        details: String,
        referencePNGs: [Data] = [],
        upscaleResolution: String = "2K",
        selectionPoint: CGPoint? = nil,
        selectionMode: SelectionMode = .replace,
        settings: AISettingsController = .shared,
        client: AIImageClient = AIImageClient()
    ) async {
        let model = settings.selectedModel
        guard model.supportsNanoBananaEditing else {
            importError = L10n.t("Choose Nano Banana 3 to use these tools.")
            return
        }
        guard !isGeneratingAI, canOpenAIGenerate else { return }
        guard settings.credentials.hasAPIKey else {
            importError = AICredentialError.missingKey.localizedDescription
            return
        }
        let hasSelection = selection?.isEmpty == false
        guard !action.needsTarget || !target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              action.usesWholeCanvas || hasSelection || !target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !action.needsDetails || !details.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            importError = L10n.t("Describe the target and the requested change.")
            return
        }
        if brushStroke != nil { await finishBrush() }
        commitTransform()
        cancelCrop()
        isGeneratingAI = true
        isProjectBusy = true
        defer { isProjectBusy = false; isGeneratingAI = false }
        do {
            if action == .fillHoles {
                try await performLayerHoleFill(details: details, settings: settings, client: client)
                nanoBananaAction = nil
                return
            }
            guard let snapshot = projectSnapshot() else { throw AIImageError.noDocument }
            let decomposition = try action == .decompose ? layerDecompositionSource() : nil
            let raster: ExportRaster
            if let decomposition { raster = ExportRaster(image: decomposition.image) }
            else { raster = try await ImageExporter.shared.render(snapshot) }
            let selectedRegion = action.usesWholeCanvas ? nil : selection
            let work = try AIImagePipeline.workImage(canvas: raster.image, selection: selectedRegion)
            let source = try action == .upscale && work.image.width * work.image.height > 2_100_000
                ? work.image : AINanoBananaImages.uploadImage(work.image, flattenOnWhite: action != .upscale && action != .decompose)
            let sourceSize = CGSize(width: source.width, height: source.height)
            let coverage = try work.coverage.map { try AINanoBananaImages.binaryMask($0, size: sourceSize) }
            var editPrompt = action.prompt(target: target, details: details, hasSelection: coverage != nil)
            var requestReferences = action == .select ? [] : referencePNGs
            if action == .select, let selectionPoint {
                let point = CGPoint(x: selectionPoint.x * sourceSize.width / work.canvasSize.width,
                                    y: selectionPoint.y * sourceSize.height / work.canvasSize.height)
                let marked = try AINanoBananaImages.markedSelectionGuide(source, point: point)
                requestReferences = [try AIImagePipeline.pngData(from: marked)]
                editPrompt += " Image 1 is the clean original. Image 2 is only a targeting guide. Extract the single object underneath the center of the red circle from Image 1. Do not include any red mark."
            }
            var sourcePNG = try AIImagePipeline.pngData(from: source)
            if action == .upscale, upscaleResolution == "8K", source.width * source.height <= 2_100_000,
               max(source.width, source.height) < 4096 {
                // A 4K intermediate gives small inputs enough pixels for the official 8K minimum.
                let intermediate = try await client.generate(AIImageRequest(
                    credentials: settings.credentials.trimmed, model: model, prompt: "", size: .square,
                    imagePNG: sourcePNG, upscaleResolution: "4K"))
                sourcePNG = intermediate.data
            }
            let response = try await client.generate(AIImageRequest(
                credentials: settings.credentials.trimmed,
                model: model,
                prompt: editPrompt,
                size: AIImageSize.matching(width: source.width, height: source.height),
                referencePNGs: requestReferences,
                imagePNG: sourcePNG,
                coveragePNG: try coverage.map { try AIImagePipeline.pngData(from: $0) },
                selectionHint: coverage == nil ? nil : AIImagePipeline.selectionHint(for: work),
                transparentBackground: action == .select || action == .extract,
                upscaleResolution: action == .upscale ? upscaleResolution : nil,
                rasterLayers: action == .decompose
            ))
            let output = try AIImagePipeline.image(from: response.data)
            if action == .select {
                let path = try AINanoBananaImages.selectionPath(from: output, canvas: work.canvasSize)
                // Selection transactions require an idle editor. No suspension occurs during this commit.
                isProjectBusy = false
                isGeneratingAI = false
                beginEdit(action.title)
                applySelection(path, mode: selectionMode, name: action.title, movesPixels: true)
                activateNanoBananaPixelTarget(path: selection?.path ?? path, preferredPoint: selectionPoint)
                if selectionPoint == nil || tool != .wand { selectTool(.marquee) }
                endEdit()
            } else if action == .decompose {
                let images = try ([response.data] + response.additionalImages).map { try AIImagePipeline.image(from: $0) }
                guard let decomposition else { throw AIImageError.noDocument }
                let rasters = images.map { ExportRaster(image: $0) }
                let sourceRaster = ExportRaster(image: decomposition.image)
                let names = AISemanticLayers.resolvedNames(response.semanticLayerNames, count: images.count)
                let budget = 100_000_000 - snapshot.images.values.reduce(0) { $0 + $1.image.width * $1.image.height }
                let task = Task.detached {
                    try AISemanticLayerSeparator.separate(rasters, names: names, source: sourceRaster, pixelBudget: budget)
                }
                let cutouts = try await withTaskCancellationHandler {
                    try await task.value
                } onCancel: { task.cancel() }
                try Task.checkCancellation()
                try commitNanoBananaLayers(images, names: names, canvas: work.canvasSize, source: decomposition, cutouts: cutouts)
            } else if action == .extract {
                _ = try AINanoBananaImages.selectionPath(from: output, canvas: work.canvasSize)
                insertGenerated(try AIImagePipeline.asset(from: output, name: action.title), origin: .zero, displaySize: work.canvasSize)
            } else if action == .upscale {
                let ratio = CGFloat(output.width) / CGFloat(output.height)
                guard abs(ratio / (work.canvasSize.width / work.canvasSize.height) - 1) < 0.02 else {
                    throw AIImageError.transport(L10n.t("The returned image changed the original canvas proportions."))
                }
                let resized = try await ImageResizer.shared.resize(snapshot, to: ImageSizeOptions(
                    width: output.width, height: output.height, resolution: snapshot.manifest.resolution ?? 72))
                let asset = try AIImagePipeline.asset(from: output, name: action.title + " · " + upscaleResolution)
                beginEdit(action.title)
                applyImageSize(resized)
                insertGenerated(asset, origin: .zero)
                endEdit()
            } else {
                let aligned = try AIImagePipeline.fit(output, to: CGSize(width: work.image.width, height: work.image.height))
                if coverage != nil {
                    try commitAIEdit(generated: aligned, work: work, kind: action.editKind, selection: selectedRegion, preserveUnselected: true)
                } else {
                    insertGenerated(try AIImagePipeline.asset(from: aligned, name: action.title), origin: .zero)
                }
            }
            nanoBananaAction = nil
        } catch {
            importError = error.localizedDescription
        }
    }
}


extension EditorSession {
    /// Decode, validate and prepare every asset before changing the native layer stack.
    func commitNanoBananaLayers(_ images: [CGImage], names: [String], canvas: CGSize, source: AILayerDecompositionSource? = nil, cutouts: [AISemanticCutout]? = nil) throws {
        let names = try AISemanticLayers.validatedNames(names, count: images.count)
        let prepared: [AISemanticCutout]
        if let cutouts { prepared = cutouts }
        else if let source {
            prepared = try AISemanticLayerSeparator.separate(images.map { ExportRaster(image: $0) }, names: names,
                                                            source: ExportRaster(image: source.image))
        } else {
            prepared = try images.enumerated().map { index, image in
                try AISemanticLayerSeparator.validate(image, count: images.count)
                return AISemanticCutout(name: names[index], image: image, unitRect: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
        }
        guard let document, !prepared.isEmpty, images.count <= 15,
              document.layers.count + prepared.count + 1 <= 10_000 else {
            throw AIImageError.transport(L10n.t("Semantic decomposition must return one to fifteen named object layers."))
        }
        var group = ImageLayer(name: L10n.t("Nano Banana Layers"), blankSize: canvas)
        group.isGroup = true
        if let source {
            group.name = source.layer.name + " · " + L10n.t("Semantic Decomposition")
            group.parentID = source.layer.parentID
            group.opacity = source.layer.opacity
            group.isVisible = source.layer.isVisible
            group.transform = source.placement
        }
        let layers = try prepared.map { cutout -> ImageLayer in
            let name = cutout.name
            var layer = ImageLayer(asset: try AIImagePipeline.asset(from: cutout.image, name: name), origin: .zero)
            layer.parentID = group.id
            let original = source?.placement ?? LayerTransform(origin: .zero, size: canvas)
            let rect = cutout.unitRect
            let map = CGAffineTransform(a: rect.width, b: 0, c: 0, d: rect.height, tx: rect.minX, ty: rect.minY)
                .concatenating(original.unitToDocument)
            layer.transform = original.placing(map)
            layer.blendMode = source?.layer.blendMode ?? .normal
            return layer
        }
        beginEdit(L10n.t("Semantic Decomposition"))
        if let source, let index = self.document?.layers.firstIndex(where: { $0.id == source.layer.id }) {
            self.document?.layers[index].isVisible = false
            self.document?.layers.insert(contentsOf: [group] + layers, at: index + 1)
        } else {
            self.document?.layers.append(contentsOf: [group] + layers)
        }
        activeLayerID = group.id
        collapsedGroupIDs.remove(group.id)
        endEdit()
    }
}


extension EditorSession {
    /// Capture local pixels, infer only missing regions, then insert a positioned masked repair.
    private func performLayerHoleFill(details: String, settings: AISettingsController, client: AIImageClient) async throws {
        let source = try layerDecompositionSource()
        let raster = ExportRaster(image: source.image)
        let task = Task.detached { try AILayerHoleFill.coverage(from: raster.image) }
        let coverage = try await withTaskCancellationHandler {
            try await task.value
        } onCancel: { task.cancel() }
        let send = try AINanoBananaImages.uploadImage(source.image)
        let mask = try AINanoBananaImages.binaryMask(coverage, size: CGSize(width: send.width, height: send.height))
        let response = try await client.generate(AIImageRequest(
            credentials: settings.credentials.trimmed, model: settings.selectedModel,
            prompt: AINanoBananaAction.fillHoles.prompt(target: "", details: details, hasSelection: true),
            size: AIImageSize.matching(width: send.width, height: send.height),
            imagePNG: AIImagePipeline.pngData(from: send), coveragePNG: AIImagePipeline.pngData(from: mask)))
        try Task.checkCancellation()
        let output = try AIImagePipeline.image(from: response.data)
        guard abs((CGFloat(output.width) / CGFloat(output.height)) / (CGFloat(source.image.width) / CGFloat(source.image.height)) - 1) < 0.02 else {
            throw AIImageError.transport(L10n.t("The returned image changed the original canvas proportions."))
        }
        let fitted = try AIImagePipeline.fit(output, to: CGSize(width: source.image.width, height: source.image.height))
        try commitLayerHoleFill(fitted, coverage: coverage, source: source)
    }

    func commitLayerHoleFill(_ image: CGImage, coverage: CGImage, source: AILayerDecompositionSource) throws {
        guard let document, let index = document.layers.firstIndex(where: { $0.id == source.layer.id }),
              document.layers[index] == source.layer else { throw AIImageError.noDocument }
        let imagePixels = document.layers.reduce(0) { $0 + ($1.asset.map { $0.image.width * $0.image.height } ?? 0) }
        let maskPixels = document.layers.reduce(0) { $0 + ($1.mask.map { $0.asset.image.width * $0.asset.image.height } ?? 0) }
        guard document.layers.count < 10_000, imagePixels + image.width * image.height <= 100_000_000,
              maskPixels + coverage.width * coverage.height <= 100_000_000 else { throw ProjectError.tooLarge }
        let name = source.layer.name + " · " + AINanoBananaAction.fillHoles.title
        var layer = ImageLayer(asset: try AIImagePipeline.asset(from: image, name: name), origin: .zero)
        layer.transform = source.placement
        layer.parentID = source.layer.parentID
        layer.opacity = source.layer.opacity
        layer.blendMode = source.layer.blendMode
        layer.isVisible = source.layer.isVisible
        layer.mask = LayerMask(asset: try LayerMask.asset(from: coverage))
        beginEdit(AINanoBananaAction.fillHoles.title)
        self.document?.layers.insert(layer, at: index + 1)
        activeLayerID = layer.id
        isMaskSelected = true
        endEdit()
    }
}
