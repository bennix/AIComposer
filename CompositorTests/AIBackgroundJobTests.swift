import AppKit
import Testing
@testable import Compositor

@MainActor
struct AIBackgroundJobTests {
    private func image(_ gray: CGFloat = 0.2) throws -> CGImage {
        let context = try BrushRaster.context(width: 64, height: 64, mask: false)
        context.setFillColor(gray: gray, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        return try #require(context.makeImage())
    }
    private func session() throws -> EditorSession {
        let session = EditorSession()
        session.insertGenerated(try AIImagePipeline.asset(from: image(), name: "Original"))
        session.applySelection(CGPath(rect: CGRect(x: 16, y: 16, width: 24, height: 24), transform: nil),
                               mode: .replace, name: "Select")
        return session
    }
    private func pixels(_ session: EditorSession) async throws -> [UInt8] {
        let rendered = try await ImageExporter.shared.render(#require(session.projectSnapshot()))
        return try AINanoBananaImages.pixels(rendered.image)
    }

    @Test func repairIsAnEditableMaskAndOriginalSurvivesUndoAndVisibilityComparison() async throws {
        let session = try session()
        let source = try #require(session.activeLayer)
        let before = try await pixels(session)
        let work = try AIImagePipeline.workImage(canvas: #require(source.asset?.image), selection: session.selection)
        try session.commitAIEdit(generated: image(0.9), work: work, kind: .removeObject, selection: session.selection)
        #expect(session.document?.layers.first == source)
        let patch = try #require(session.activeLayer)
        #expect(patch.id != source.id)
        let mask = try #require(patch.mask)
        #expect(LayerMask.isValid(mask.asset.image))
        let data = try #require(mask.asset.image.dataProvider?.data) as Data
        #expect(data.contains { $0 > 0 && $0 < 255 })
        let after = try await pixels(session)
        #expect(after != before)
        #expect(Array(after[0..<4]) == Array(before[0..<4]))
        session.toggleLayerVisibility(patch.id)
        #expect(try await pixels(session) == before)
        session.undo() // visibility
        session.undo() // patch insertion
        #expect(session.document?.layers == [source])
        session.redo()
        #expect(session.activeLayer?.mask != nil)
        #expect(try await pixels(session) == after)
    }

    @Test func pendingRequestAllowsEditingAndDoesNotStealTheNewSelectionOrActiveLayer() async throws {
        let session = try session()
        let source = try #require(session.activeLayer)
        let capturedSelection = session.selection
        let work = try AIImagePipeline.workImage(canvas: #require(source.asset?.image), selection: capturedSelection)
        let generated = try image(0.9)
        let gate = AITestGate()
        let task = Task {
            await session.runAIBackground(title: "Repair") { worker in
                await gate.wait()
                #expect(worker.selection == capturedSelection)
                #expect(worker.activeLayer == source)
                try? worker.commitAIEdit(generated: generated, work: work, kind: .fill, selection: capturedSelection)
            }
        }
        while !gate.started { await Task.yield() }
        #expect(!session.isProjectBusy && !session.isGeneratingAI && !session.showsBusy)
        #expect(session.canEditLayers)
        session.addBlankLayer()
        let current = session.activeLayerID
        session.applySelection(CGPath(rect: CGRect(x: 2, y: 2, width: 8, height: 8), transform: nil), mode: .replace, name: "Next selection")
        let nextSelection = session.selection
        gate.release()
        await task.value
        #expect(session.document?.layers.count == 3)
        #expect(session.document?.layers.first == source)
        #expect(session.activeLayerID == current)
        #expect(session.selection == nextSelection)
        #expect(session.aiBackgroundJobs.first?.state == .completed)
        session.undo()
        #expect(session.document?.layers.count == 2)
        #expect(session.activeLayerID == current)
    }

    @Test func sourceChangesKeepTheResultReadyUntilExplicitApply() async throws {
        let session = try session()
        let generated = try AIImagePipeline.asset(from: image(0.9), name: "Result")
        let gate = AITestGate()
        let task = Task {
            await session.runAIBackground(title: "Repair") { worker in
                await gate.wait()
                worker.insertGenerated(generated)
            }
        }
        while !gate.started { await Task.yield() }
        let sourceID = try #require(session.activeLayerID)
        session.renameLayer(sourceID, to: "Changed source")
        gate.release(); await task.value
        let job = try #require(session.aiBackgroundJobs.first)
        #expect(job.state == .ready)
        #expect(session.document?.layers.count == 1)
        session.applyAIBackgroundJob(job.id)
        #expect(session.document?.layers.count == 2)
        #expect(session.document?.layers.first?.name == "Changed source")
    }

    @Test func cancellationAndDocumentChangesNeverInsertIntoAnotherCanvas() async throws {
        for cancel in [false, true] {
            let session = try session()
            let asset = try AIImagePipeline.asset(from: image(0.9), name: "Result")
            let gate = AITestGate()
            let task = Task {
                await session.runAIBackground(title: "Generate") { worker in
                    await gate.wait()
                    worker.insertGenerated(asset)
                }
            }
            while !gate.started { await Task.yield() }
            let id = try #require(session.aiBackgroundJobs.first?.id)
            if cancel { session.cancelAIBackgroundJob(id) }
            else { session.document = CanvasDocument(width: 32, height: 32) }
            let before = session.document
            gate.release(); await task.value
            #expect(session.document == before)
            #expect(session.aiBackgroundJobs.first?.state == (cancel ? .cancelled : .ready))
            if !cancel { #expect(!session.canApplyAIBackgroundJob(id)) }
        }
    }

    @Test func fullNanoRequestClosesTheSheetAndUsesTheCapturedSelection() async throws {
        let session = try session()
        let source = try #require(session.activeLayer)
        let settings = AISettingsController(loadFromStore: false)
        settings.credentials.apiKey = "test-key"
        settings.selectedModel = .nanoBanana3
        let png = try AIImagePipeline.pngData(from: image(0.9))
        let gate = AITestGate()
        let client = AIImageClient(session: DeferredAIResponse(gate: gate, png: png))
        session.nanoBananaAction = .remove
        let task = Task { await session.runNanoBanana(action: .remove, target: "object", details: "", settings: settings, client: client) }
        while !gate.started { await Task.yield() }
        #expect(session.nanoBananaAction == nil)
        #expect(session.canEditLayers && !session.isGeneratingAI && !session.isProjectBusy)
        let next = CGPath(rect: CGRect(x: 1, y: 1, width: 6, height: 6), transform: nil)
        session.applySelection(next, mode: .replace, name: "Next object")
        let nextSelection = session.selection
        settings.selectedModel = .gemini
        gate.release(); await task.value
        #expect(session.aiBackgroundJobs.first?.state == .completed)
        #expect(session.document?.layers.first == source)
        #expect(session.document?.layers.last?.mask != nil)
        #expect(session.selection == nextSelection)
        #expect(session.importError == nil)
    }

    @Test func fullGenerateRequestDoesNotLockAnEmptyEditor() async throws {
        let session = EditorSession()
        let settings = AISettingsController(loadFromStore: false)
        settings.credentials.apiKey = "test-key"
        settings.selectedModel = .nanoBanana3
        let gate = AITestGate()
        let client = AIImageClient(session: DeferredAIResponse(gate: gate, png: try AIImagePipeline.pngData(from: image())))
        session.aiSheet = .generate
        let task = Task { await session.runAI(kind: .generate, prompt: "A small gray sculpture", model: .nanoBanana3, size: .square, settings: settings, client: client) }
        while !gate.started { await Task.yield() }
        #expect(session.aiSheet == nil)
        #expect(!session.isProjectBusy && !session.isGeneratingAI)
        gate.release(); await task.value
        #expect(session.document?.layers.count == 1)
        #expect(session.aiBackgroundJobs.first?.state == .completed)
    }

    @Test func lateObjectSelectionWaitsForExplicitApplyAndUndoRestoresTheNewSelection() async throws {
        let session = try session()
        let gate = AITestGate()
        let resultPath = CGPath(rect: CGRect(x: 8, y: 8, width: 12, height: 12), transform: nil)
        let task = Task {
            await session.runAIBackground(title: "Select object", selectionOnly: true) { worker in
                await gate.wait()
                worker.applySelection(resultPath, mode: .replace, name: "Object", movesPixels: true)
            }
        }
        while !gate.started { await Task.yield() }
        session.applySelection(CGPath(rect: CGRect(x: 40, y: 40, width: 8, height: 8), transform: nil), mode: .replace, name: "Next")
        let next = session.selection
        gate.release(); await task.value
        let job = try #require(session.aiBackgroundJobs.first)
        #expect(job.state == .ready)
        #expect(session.selection == next)
        session.applyAIBackgroundJob(job.id)
        #expect(session.selection?.movesPixels == true)
        #expect(session.selection?.path.boundingBoxOfPath == resultPath.boundingBoxOfPath)
        session.undo()
        #expect(session.selection == next)
    }

    @Test func resultInsertionKeepsFolderHierarchyValidWhenChildrenAreAddedDuringTheRequest() async throws {
        let session = try session()
        session.groupSelectedLayers()
        let groupID = try #require(session.activeLayerID)
        let asset = try AIImagePipeline.asset(from: image(0.9), name: "Result")
        let gate = AITestGate()
        let task = Task {
            await session.runAIBackground(title: "Generate") { worker in
                await gate.wait()
                worker.insertGenerated(asset)
            }
        }
        while !gate.started { await Task.yield() }
        session.addBlankLayer()
        let childID = session.activeLayerID
        gate.release(); await task.value
        let layers = try #require(session.document?.layers)
        try LayerHierarchy.validate(layers.map(\.hierarchyRecord))
        #expect(layers.last?.parentID == nil)
        #expect(layers.first(where: { $0.id == childID })?.parentID == groupID)
        #expect(session.activeLayerID == childID)
    }

    @Test func backgroundErrorsStayInTheTaskListWithoutPresentingAnAlert() async throws {
        let session = try session()
        let before = session.document
        await session.runAIBackground(title: "Failure") { $0.importError = "Test request failed" }
        #expect(session.document == before)
        #expect(session.importError == nil)
        #expect(session.aiBackgroundJobs.first?.state == .failed)
        #expect(session.aiBackgroundJobs.first?.message == "Test request failed")
    }

    @Test func completedRequestWaitsWhileTheNextAIParameterSheetIsOpen() async throws {
        let session = try session()
        let source = session.activeLayerID
        let asset = try AIImagePipeline.asset(from: image(0.9), name: "Result")
        let gate = AITestGate()
        let task = Task {
            await session.runAIBackground(title: "Generate") { worker in
                await gate.wait()
                worker.insertGenerated(asset)
            }
        }
        while !gate.started { await Task.yield() }
        session.aiSheet = .fill
        let originalSelection = session.selection
        gate.release(); await task.value
        let job = try #require(session.aiBackgroundJobs.first)
        #expect(job.state == .ready)
        #expect(session.activeLayerID == source)
        #expect(session.selection == originalSelection)
        #expect(!session.canApplyAIBackgroundJob(job.id))
        session.aiSheet = nil
        session.applyAIBackgroundJob(job.id)
        #expect(session.document?.layers.count == 2)
    }

    @Test func resultCannotJoinAnUnfinishedSelectionGestureUndoTransaction() async throws {
        let session = try session()
        let gate = AITestGate()
        let asset = try AIImagePipeline.asset(from: image(0.9), name: "Result")
        let task = Task {
            await session.runAIBackground(title: "Generate") { worker in
                await gate.wait()
                worker.insertGenerated(asset)
            }
        }
        while !gate.started { await Task.yield() }
        #expect(session.beginSelectionMove())
        gate.release(); await task.value
        let job = try #require(session.aiBackgroundJobs.first)
        #expect(job.state == .ready)
        #expect(!session.canApplyAIBackgroundJob(job.id))
        session.endSelectionMove()
        let before = session.document
        session.applyAIBackgroundJob(job.id)
        #expect(session.document?.layers.count == 2)
        session.undo()
        #expect(session.document == before)
    }

    @Test func generationWithoutAnExistingDocumentCreatesOneOnlyOnCompletion() async throws {
        let session = EditorSession()
        let asset = try AIImagePipeline.asset(from: image(), name: "Generated")
        await session.runAIBackground(title: "Generate") { $0.insertGenerated(asset) }
        #expect(session.document?.layers.count == 1)
        #expect(session.aiBackgroundJobs.first?.state == .completed)
    }
}

@MainActor
private final class AITestGate {
    var started = false
    private var continuation: CheckedContinuation<Void, Never>?
    func wait() async {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            started = true
        }
    }
    func release() { continuation?.resume(); continuation = nil }
}

nonisolated private struct DeferredAIResponse: AIURLSessioning {
    let gate: AITestGate
    let png: Data
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        #expect(request.url?.absoluteString.contains("gemini-nano-banana-3:generateContent") == true)
        await gate.wait()
        let body = try JSONSerialization.data(withJSONObject: ["candidates": [["content": ["parts": [["inlineData": ["mimeType": "image/png", "data": png.base64EncodedString()]]]]]]])
        return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}
