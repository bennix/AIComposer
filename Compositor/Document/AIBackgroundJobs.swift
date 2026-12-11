import Foundation
import CoreGraphics

struct AIBackgroundJob: Identifiable {
    enum State { case running, ready, completed, failed, cancelled }
    let id: UUID
    let title: String
    let startedAt = Date()
    let documentID: UUID?
    let canvasSize: CGSize?
    let anchorID: UUID?
    let sourceName: String
    let originalActiveID: UUID?
    let originalSelectedIDs: Set<UUID>
    let originalMaskTarget: Bool
    let originalTool: NavigationTool
    var originalSelection: DocumentSelection?
    var source: ImageLayer?
    var state: State = .running
    var message: String?
    var layers: [ImageLayer] = []
    var generatedDocument: CanvasDocument?
    var resultActiveID: UUID?
    var selectsMask = false
    var selectionOnly = false
    var fillsLayerHoles = false
    var layerScoped: Bool { decomposesLayer || fillsLayerHoles }
    var decomposesLayer = false
    var decompositionDependencies: [ImageLayer] = []
    var resultSource: ImageLayer?
    var resultSelection: DocumentSelection?
    var resultTool: NavigationTool = .idle
}

extension EditorSession {
    var hasAIBackgroundCapacity: Bool {
        aiBackgroundJobs.filter { $0.state == .running || $0.state == .ready }.count < 4
    }

    func runAI(kind: AISheetKind, prompt: String, referencePNGs: [Data] = [], poseGuidePNG: Data? = nil,
               model: AIImageModel, size: AIImageSize,
               expand: (left: Int, right: Int, top: Int, bottom: Int) = (0, 0, 0, 0),
               settings: AISettingsController = .shared, nanoBananaAspectRatio: String? = nil,
               nanoBananaResolution: String = "2K", client: AIImageClient = AIImageClient()) async {
        // Canvas geometry and live-text conversion still use their exclusive transaction workflow.
        if kind == .expand || kind == .recognizeText || !settings.credentials.hasAPIKey {
            await performAI(kind: kind, prompt: prompt, referencePNGs: referencePNGs, poseGuidePNG: poseGuidePNG,
                            model: model, size: size, expand: expand, settings: settings,
                            nanoBananaAspectRatio: nanoBananaAspectRatio, nanoBananaResolution: nanoBananaResolution, client: client)
            return
        }
        guard canOpenAIGenerate else { return }
        if brushStroke != nil { await finishBrush() }
        commitTransform()
        let captured = AISettingsController(loadFromStore: false)
        captured.credentials = settings.credentials
        await runAIBackground(title: kind.layerName) { worker in
            await worker.performAI(kind: kind, prompt: prompt, referencePNGs: referencePNGs, poseGuidePNG: poseGuidePNG,
                                   model: model, size: size, settings: captured,
                                   nanoBananaAspectRatio: nanoBananaAspectRatio, nanoBananaResolution: nanoBananaResolution, client: client)
        }
    }

    func runNanoBanana(action: AINanoBananaAction, target: String, details: String,
                       referencePNGs: [Data] = [], upscaleResolution: String = "2K",
                       selectionPoint: CGPoint? = nil, selectionMode: SelectionMode = .replace,
                       settings: AISettingsController = .shared, client: AIImageClient = AIImageClient()) async {
        if action == .upscale || !settings.credentials.hasAPIKey || !settings.selectedModel.supportsNanoBananaEditing {
            await performNanoBanana(action: action, target: target, details: details, referencePNGs: referencePNGs,
                                    upscaleResolution: upscaleResolution, selectionPoint: selectionPoint,
                                    selectionMode: selectionMode, settings: settings, client: client)
            return
        }
        guard canOpenAIGenerate else { return }
        if brushStroke != nil { await finishBrush() }
        commitTransform()
        let captured = AISettingsController(loadFromStore: false)
        captured.credentials = settings.credentials
        await runAIBackground(title: action.title, selectionOnly: action == .select, decomposesLayer: action == .decompose, fillsLayerHoles: action == .fillHoles) { worker in
            await worker.performNanoBanana(action: action, target: target, details: details, referencePNGs: referencePNGs,
                                          upscaleResolution: upscaleResolution, selectionPoint: selectionPoint,
                                          selectionMode: selectionMode, settings: captured, client: client)
        }
    }

    /// A private editor owns an immutable request snapshot; network callbacks never touch the live target.
    func runAIBackground(title: String, selectionOnly: Bool = false, decomposesLayer: Bool = false, fillsLayerHoles: Bool = false, operation: @escaping @MainActor (EditorSession) async -> Void) async {
        guard hasAIBackgroundCapacity else { return }
        let layerScoped = decomposesLayer || fillsLayerHoles
        let worker = EditorSession()
        worker.document = document
        worker.activeLayerID = activeLayerID
        worker.selectedLayerIDs = selectedLayerIDs
        worker.tool = tool
        let originalIDs = Set(document?.layers.map(\.id) ?? [])
        let id = UUID()
        aiBackgroundJobs.removeAll { $0.state == .completed || $0.state == .cancelled }
        while aiBackgroundJobs.count >= 8, let old = aiBackgroundJobs.firstIndex(where: { $0.state == .failed }) {
            aiBackgroundJobs.remove(at: old)
        }
        aiBackgroundJobs.append(AIBackgroundJob(id: id, title: title, documentID: document?.id,
            canvasSize: document?.size, anchorID: layerScoped ? activeLayerID : document?.layers.last?.id,
            sourceName: activeLayer?.name ?? title, originalActiveID: activeLayerID,
            originalSelectedIDs: selectedLayerIDs, originalMaskTarget: isMaskSelected, originalTool: tool,
            originalSelection: selection, source: activeLayer))
        aiBackgroundJobs[aiBackgroundJobs.count - 1].fillsLayerHoles = fillsLayerHoles
        aiBackgroundJobs[aiBackgroundJobs.count - 1].decomposesLayer = decomposesLayer
        aiBackgroundJobs[aiBackgroundJobs.count - 1].decompositionDependencies = layerScoped ? layerDecompositionDependencies() : []
        aiSheet = nil
        nanoBananaAction = nil
        let task = Task { @MainActor [self] in
            await operation(worker)
            defer { aiBackgroundTasks[id] = nil }
            guard !Task.isCancelled, let index = aiBackgroundJobs.firstIndex(where: { $0.id == id }),
                  aiBackgroundJobs[index].state == .running else { return }
            if let error = worker.importError {
                aiBackgroundJobs[index].state = .failed
                aiBackgroundJobs[index].message = error
                aiBackgroundJobs[index].source = nil
                aiBackgroundJobs[index].decompositionDependencies = []
                aiBackgroundJobs[index].originalSelection = nil
                return
            }
            let created = worker.document?.layers.filter { !originalIDs.contains($0.id) } ?? []
            guard !created.isEmpty || (selectionOnly && worker.selection != nil) else {
                aiBackgroundJobs[index].state = .failed
                aiBackgroundJobs[index].message = L10n.t("No image returned.")
                aiBackgroundJobs[index].source = nil
                aiBackgroundJobs[index].decompositionDependencies = []
                aiBackgroundJobs[index].originalSelection = nil
                return
            }
            aiBackgroundJobs[index].selectionOnly = selectionOnly
            aiBackgroundJobs[index].resultSource = selectionOnly ? worker.activeLayer : nil
            aiBackgroundJobs[index].resultSelection = worker.selection
            aiBackgroundJobs[index].resultTool = worker.tool
            aiBackgroundJobs[index].layers = created
            aiBackgroundJobs[index].generatedDocument = originalIDs.isEmpty && aiBackgroundJobs[index].documentID == nil ? worker.document : nil
            aiBackgroundJobs[index].resultActiveID = worker.activeLayerID
            aiBackgroundJobs[index].selectsMask = worker.isMaskSelected
            aiBackgroundJobs[index].state = .ready
            let source = aiBackgroundJobs[index].source
            let resultSource = aiBackgroundJobs[index].resultSource
            let dependenciesUnchanged = aiBackgroundJobs[index].decompositionDependencies.allSatisfy { dependency in
                document?.layers.first(where: { $0.id == dependency.id }) == dependency
            }
            let unchanged = dependenciesUnchanged && (source == nil || document?.layers.first(where: { $0.id == source?.id }) == source)
                && (resultSource == nil || document?.layers.first(where: { $0.id == resultSource?.id }) == resultSource)
            if layerScoped && !unchanged {
                aiBackgroundJobs[index].message = L10n.t(fillsLayerHoles ? "The source layer changed. Undo those changes to apply this layer repair, or cancel and retry." : "The source layer changed. Undo those changes to apply this decomposition, or cancel and retry.")
            }
            if unchanged, (!selectionOnly || selection == aiBackgroundJobs[index].originalSelection), canApplyAIBackgroundJob(id) { applyAIBackgroundJob(id) }
        }
        aiBackgroundTasks[id] = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if Task.isCancelled { cancelAIBackgroundJob(id) }
    }

    func canApplyAIBackgroundJob(_ id: UUID) -> Bool {
        guard let job = aiBackgroundJobs.first(where: { $0.id == id }), job.state == .ready,
              document?.id == job.documentID, document?.size == job.canvasSize,
              aiSheet == nil, nanoBananaAction == nil, !history.isEditing,
              lassoDraft == nil, shapeDraft == nil, blendPreview == nil else { return false }
        if job.layerScoped {
            guard let source = job.source, document?.layers.first(where: { $0.id == source.id }) == source,
                  job.decompositionDependencies.allSatisfy({ dependency in document?.layers.first(where: { $0.id == dependency.id }) == dependency }) else { return false }
        }
        if job.selectionOnly, let target = job.resultActiveID,
           document?.layers.contains(where: { $0.id == target }) != true { return false }
        if document == nil { return !isProjectBusy && !isGeneratingAI && !isImporting && !showsNewDocument && !showsImporter }
        return canEditLayers
    }

    func applyAIBackgroundJob(_ id: UUID) {
        guard canApplyAIBackgroundJob(id), let index = aiBackgroundJobs.firstIndex(where: { $0.id == id }) else { return }
        let job = aiBackgroundJobs[index]
        let newIDs = Set(job.layers.map(\.id))
        var layers = job.layers
        // Results are composites of the captured canvas. Do not apply an existing folder's opacity twice.
        for i in layers.indices where !job.layerScoped && layers[i].parentID.map({ !newIDs.contains($0) }) == true {
            layers[i].parentID = nil
        }
        let existing = document?.layers ?? []
        let all = existing + layers
        let imagePixels = all.reduce(0) { $0 + ($1.asset.map { $0.image.width * $0.image.height } ?? 0) }
        let maskPixels = all.reduce(0) { $0 + ($1.mask.map { $0.asset.image.width * $0.asset.image.height } ?? 0) }
        guard all.count <= 10_000, imagePixels <= 100_000_000, maskPixels <= 100_000_000 else {
            aiBackgroundJobs[index].message = ProjectError.tooLarge.localizedDescription
            return
        }
        let followsResult = activeLayerID == job.originalActiveID && selection == job.originalSelection
            && selectedLayerIDs == job.originalSelectedIDs && isMaskSelected == job.originalMaskTarget && tool == job.originalTool
        beginEdit(job.title)
        if job.selectionOnly {
            activeLayerID = job.resultActiveID
            isMaskSelected = false
            document?.selection = job.resultSelection
            selectTool(job.resultTool)
        } else if document == nil, var generated = job.generatedDocument {
            generated.layers = layers
            document = generated
            viewport.fit(documentSize: generated.size)
        } else {
            var anchor = job.anchorID
            if !job.layerScoped {
                while let parent = existing.first(where: { $0.id == anchor })?.parentID { anchor = parent }
            }
            if job.decomposesLayer, let sourceID = job.source?.id,
               let sourceIndex = document?.layers.firstIndex(where: { $0.id == sourceID }) {
                document?.layers[sourceIndex].isVisible = false
            }
            var insertion = anchor.flatMap { id in existing.firstIndex(where: { $0.id == id }) }.map { $0 + 1 } ?? existing.count
            if let anchor {
                let children = descendantIDs(of: anchor)
                while insertion < existing.count && children.contains(existing[insertion].id) { insertion += 1 }
            }
            document?.layers.insert(contentsOf: layers, at: insertion)
        }
        if followsResult && !job.selectionOnly {
            activeLayerID = job.resultActiveID
            isMaskSelected = job.selectsMask
            if job.selectsMask { document?.selection = nil }
        }
        endEdit()
        aiBackgroundJobs[index].state = .completed
        aiBackgroundJobs[index].layers = []
        aiBackgroundJobs[index].generatedDocument = nil
        aiBackgroundJobs[index].source = nil
        aiBackgroundJobs[index].decompositionDependencies = []
        aiBackgroundJobs[index].originalSelection = nil
        aiBackgroundJobs[index].resultSelection = nil
        aiBackgroundJobs[index].resultSource = nil
    }

    func cancelAIBackgroundJob(_ id: UUID) {
        aiBackgroundTasks[id]?.cancel()
        if let index = aiBackgroundJobs.firstIndex(where: { $0.id == id }) {
            aiBackgroundJobs[index].state = .cancelled
            aiBackgroundJobs[index].layers = []
            aiBackgroundJobs[index].generatedDocument = nil
            aiBackgroundJobs[index].source = nil
            aiBackgroundJobs[index].decompositionDependencies = []
            aiBackgroundJobs[index].originalSelection = nil
            aiBackgroundJobs[index].resultSelection = nil
            aiBackgroundJobs[index].resultSource = nil
        }
    }

    func dismissAIBackgroundJob(_ id: UUID) {
        cancelAIBackgroundJob(id)
        aiBackgroundJobs.removeAll { $0.id == id }
    }
}
