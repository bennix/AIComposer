import Foundation
import CoreGraphics
import Testing
import Observation
import Synchronization
@testable import Compositor

struct AINanoBananaTests {
    private func image(width: Int = 512, height: Int = 512, transparent: Bool = false) throws -> CGImage {
        let context = try BrushRaster.context(width: width, height: height, mask: false)
        if !transparent {
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        context.setFillColor(CGColor(red: 0.7, green: 0.2, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: width / 8, y: height / 4, width: width / 4, height: height / 2))
        return try #require(context.makeImage())
    }

    private func request(image: CGImage, mask: CGImage? = nil) throws -> AIImageRequest {
        AIImageRequest(credentials: .empty, model: .nanoBanana3, prompt: "Change the selected surface to blue.", size: .square,
                       imagePNG: try AIImagePipeline.pngData(from: image),
                       coveragePNG: try mask.map { try AIImagePipeline.pngData(from: $0) })
    }

    @Test func exactModelEnablesToolsAndRepairsLegacyRouting() {
        #expect(AIImageModel(rawValue: "google/gemini-nano-banana-3").usesVertexAPI)
        #expect(AIImageModel.nanoBanana3.supportsNanoBananaEditing)
        #expect(!AIImageModel.gemini.supportsNanoBananaEditing)
        #expect(!AIImageModel(rawValue: "google/gemini-nano-banana-3-preview").supportsNanoBananaEditing)
    }

    @Test func catalogMigrationAddsNewModelOnceAndRespectsLaterDeletion() throws {
        let old = Data(#"{"baseURL":"https://zenmux.ai/api/v1","apiKey":"test","defaultModel":"custom/model","imageModels":[{"rawValue":"custom/model","usesVertex":false}]}"#.utf8)
        var decoded = try JSONDecoder().decode(AICredentials.self, from: old)
        #expect(decoded.imageModels.contains(.nanoBanana3))
        #expect(decoded.defaultModel == "custom/model")
        decoded.imageModels.removeAll { $0.supportsNanoBananaEditing }
        let reloaded = try JSONDecoder().decode(AICredentials.self, from: JSONEncoder().encode(decoded))
        #expect(!reloaded.imageModels.contains(.nanoBanana3))
        #expect(reloaded.imageModels.count == 1)
    }

    @Test func binaryEditUsesOfficialMetadataAndNoSizingOverrides() throws {
        let base = try image()
        let coverage = try AIImagePipeline.alphaCoverage(from: image(transparent: true))
        let binary = try AINanoBananaImages.binaryMask(coverage, size: CGSize(width: 512, height: 512))
        let req = try request(image: base, mask: binary)
        let body = try AIImageClient.vertexBody(req)
        let config = try #require(body["generationConfig"] as? [String: Any])
        let imageConfig = try #require(config["imageConfig"] as? [String: Any])
        #expect(imageConfig["imageSize"] == nil)
        #expect(imageConfig["aspectRatio"] == nil)
        let tags = AIImageClient.vertexParts(req).compactMap { ($0["imageMetadata"] as? [String: String])?["referenceType"] }
        #expect(tags == ["BASE_IMAGE", "MASK"])
        var legacy = req
        legacy.model = .gemini
        #expect(AIImageClient.vertexParts(legacy).allSatisfy { $0["imageMetadata"] == nil })
    }

    @Test func invalidBinaryMaskFailsBeforeSending() throws {
        let base = try image()
        let gray = try BrushRaster.context(width: 512, height: 512, mask: false)
        gray.setFillColor(gray: 0.5, alpha: 1)
        gray.fill(CGRect(x: 0, y: 0, width: 512, height: 512))
        let mask = try #require(gray.makeImage())
        #expect(throws: (any Error).self) { try AIImageClient.vertexBody(request(image: base, mask: mask)) }
        #expect(throws: (any Error).self) { try AIImageClient.vertexBody(request(image: base, mask: image(width: 32))) }
        let black = try BrushRaster.context(width: 512, height: 512, mask: true)
        #expect(throws: (any Error).self) {
            try AIImageClient.vertexBody(request(image: base, mask: AINanoBananaImages.binaryMask(#require(black.makeImage()), size: CGSize(width: 512, height: 512))))
        }
    }

    @Test func transparentSelectionPreservesOriginalPositionAndRejectsOpaqueResults() throws {
        let cutout = try image(width: 64, height: 64, transparent: true)
        let path = try AINanoBananaImages.selectionPath(from: cutout, canvas: CGSize(width: 128, height: 128))
        #expect(path.contains(CGPoint(x: 30, y: 50)))
        #expect(!path.contains(CGPoint(x: 100, y: 50)))
        #expect(abs(path.boundingBox.minX - 16) < 1)
        #expect(abs(path.boundingBox.minY - 32) < 1)
        #expect(throws: (any Error).self) { try AINanoBananaImages.selectionPath(from: image(), canvas: CGSize(width: 512, height: 512)) }
        var req = try request(image: image())
        req.transparentBackground = true
        let body = try AIImageClient.vertexBody(req)
        let config = try #require(body["generationConfig"] as? [String: Any])
        let imageConfig = try #require(config["imageConfig"] as? [String: Any])
        #expect(imageConfig["background"] as? String == "TRANSPARENT")
    }

    @Test func multiImageResponsePreservesAllLayersAndSkipsThinkingImages() throws {
        let thought = Data([1]).base64EncodedString()
        let background = Data([2]).base64EncodedString()
        let foreground = Data([3]).base64EncodedString()
        let body = """
        {"candidates":[{"content":{"parts":[{"thought":true,"inlineData":{"mimeType":"image/png","data":"\(thought)"}},{"inlineData":{"mimeType":"image/png","data":"\(background)"}},{"inlineData":{"mimeType":"image/png","data":"\(foreground)"}}]}}]}
        """
        let result = try AIImageClient.parseVertexImage(Data(body.utf8))
        #expect(result.data == Data([2]))
        #expect(result.additionalImages == [Data([3])])
    }

    @Test @MainActor func decompositionCreatesNativeFolderAndUndoIsAtomic() throws {
        let session = EditorSession()
        session.createDocument(width: 64, height: 64, emptyLayer: true)
        let original = try #require(session.document)
        let background = try image(width: 64, height: 64)
        let foreground = try image(width: 64, height: 64, transparent: true)
        try session.commitNanoBananaLayers([background, foreground], canvas: original.size)
        let layers = try #require(session.document).layers
        let group = try #require(layers.first { $0.isGroup })
        let children = layers.filter { $0.parentID == group.id }
        #expect(children.count == 2)
        #expect(children[0].name == L10n.t("Background"))
        #expect(children.allSatisfy { $0.transform.origin == .zero && $0.transform.size == original.size })
        session.undo()
        #expect(session.document?.layers.count == original.layers.count)
        session.redo()
        #expect(session.document?.layers.count == layers.count)
        let beforeFailure = session.document
        #expect(throws: (any Error).self) { try session.commitNanoBananaLayers([background, background], canvas: original.size) }
        #expect(session.document == beforeFailure)
    }

    @Test @MainActor func currentLayerDecompositionKeepsLocalPixelsPlacementAndParent() async throws {
        let credentialsURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: credentialsURL) }
        let settings = AISettingsController(store: try AICredentialsStore(fileURL: credentialsURL, keys: InMemoryAISecretKeyStore()))
        settings.credentials.apiKey = "test"; settings.selectedModel = .nanoBanana3
        let session = EditorSession()
        var folder = ImageLayer(name: "Folder", blankSize: CGSize(width: 128, height: 128))
        folder.isGroup = true; folder.opacity = 0.7
        var source = ImageLayer(asset: try AIImagePipeline.asset(from: image(width: 64, height: 64, transparent: true), name: "Subject"), origin: CGPoint(x: -20, y: 13))
        source.parentID = folder.id; source.opacity = 0.45
        source.transform.rotation = 23; source.transform.flipX = true
        let other = ImageLayer(asset: try AIImagePipeline.asset(from: image(width: 128, height: 128), name: "Unrelated"), origin: .zero)
        session.document = CanvasDocument(width: 128, height: 128, layers: [folder, source, other])
        session.activeLayerID = source.id
        let prepared = try session.layerDecompositionSource()
        #expect(prepared.image.width == 64 && prepared.image.height == 64)
        #expect(prepared.placement == source.transform)
        #expect(prepared.coverage != nil)
        let background = try AIImagePipeline.pngData(from: image(width: 64, height: 64))
        let cutout = try AIImagePipeline.pngData(from: image(width: 64, height: 64, transparent: true))
        let parts = [background, cutout].map { ["inlineData": ["mimeType": "image/png", "data": $0.base64EncodedString()]] }
        let payload = try JSONSerialization.data(withJSONObject: ["candidates": [["content": ["parts": parts]]]])
        await session.runNanoBanana(action: .decompose, target: "", details: "", settings: settings,
            client: AIImageClient(session: NanoBananaStub(data: payload)))
        #expect(session.importError == nil)
        #expect(session.aiBackgroundJobs.last?.state == .completed)
        let group = try #require(session.document?.layers.first { $0.isGroup && $0.id != folder.id })
        #expect(group.parentID == folder.id && group.opacity == source.opacity)
        #expect(group.mask != nil && group.transform == source.transform)
        let children = try #require(session.document).layers.filter { $0.parentID == group.id }
        #expect(children.count == 2 && children.allSatisfy { $0.transform == source.transform })
        #expect(session.document?.layers.first { $0.id == source.id }?.isVisible == false)
        #expect(session.document?.layers.last == other)
        try LayerHierarchy.validate(#require(session.document).layers.map(\.hierarchyRecord))
        session.undo()
        #expect(session.document?.layers == [folder, source, other])
        session.redo()
        #expect(session.document?.layers.contains { $0.id == group.id } == true)
    }

    @Test @MainActor func decompositionWaitsIfTheSourceLayerWasEdited() async throws {
        let session = EditorSession()
        session.insertGenerated(try AIImagePipeline.asset(from: image(width: 64, height: 64), name: "Source"))
        let sourceID = try #require(session.activeLayerID)
        await session.runAIBackground(title: "Decompose", decomposesLayer: true) { worker in
            do {
                let source = try worker.layerDecompositionSource()
                session.document?.layers[0].transform.origin.x += 12
                try worker.commitNanoBananaLayers([self.image(width: 64, height: 64), self.image(width: 64, height: 64, transparent: true)],
                                                  canvas: CGSize(width: 64, height: 64), source: source)
            } catch { worker.importError = error.localizedDescription }
        }
        let job = try #require(session.aiBackgroundJobs.last)
        #expect(job.state == .ready && !session.canApplyAIBackgroundJob(job.id))
        #expect(session.document?.layers.count == 1)
        #expect(session.document?.layers.first?.id == sourceID && session.document?.layers.first?.isVisible == true)
        #expect(job.message != nil)
        session.cancelAIBackgroundJob(job.id)
    }

    @Test @MainActor func currentLayerDecompositionBakesLiveClippingIntoItsOwnAlpha() throws {
        let session = EditorSession()
        var base = ImageLayer(asset: try AIImagePipeline.asset(from: image(width: 64, height: 64, transparent: true), name: "Base"), origin: .zero)
        base.opacity = 0.5
        var source = ImageLayer(asset: try AIImagePipeline.asset(from: image(width: 64, height: 64), name: "Source"), origin: .zero)
        source.maskSourceID = base.id
        session.document = CanvasDocument(width: 128, height: 128, layers: [base, source])
        session.activeLayerID = source.id
        let prepared = try session.layerDecompositionSource()
        let coverage = try #require(prepared.coverage)
        let bytes = try #require(coverage.dataProvider?.data) as Data
        #expect(bytes.contains(0) && bytes.contains { $0 >= 126 && $0 <= 129 })
        #expect(prepared.image.width == 64 && prepared.placement == source.transform)
    }

    @Test func upscaleContainsOnlyImageAndUsesDedicatedTask() throws {
        var req = try request(image: image())
        req.upscaleResolution = "4K"
        let body = try AIImageClient.vertexBody(req)
        let config = try #require(body["generationConfig"] as? [String: Any])
        let imageConfig = try #require(config["imageConfig"] as? [String: Any])
        #expect(imageConfig["task"] as? String == "UPSCALE")
        #expect(imageConfig["imageSize"] as? String == "4K")
        let parts = AIImageClient.vertexParts(req)
        #expect(parts.count == 1)
        #expect(parts[0]["text"] == nil && parts[0]["imageMetadata"] == nil)
        req.upscaleResolution = "8K"
        #expect(throws: (any Error).self) { try AIImageClient.vertexBody(req) }
    }

    @Test @MainActor func selectionAndDecompositionRunThroughTheEditorEntryPoint() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try AICredentialsStore(fileURL: url, keys: InMemoryAISecretKeyStore())
        let settings = AISettingsController(store: store)
        settings.credentials.apiKey = "test"
        settings.selectedModel = .nanoBanana3
        let session = EditorSession()
        session.insertGenerated(try AIImagePipeline.asset(from: image(width: 64, height: 64), name: "Original"))
        let cutout = try AIImagePipeline.pngData(from: image(width: 64, height: 64, transparent: true))
        let background = try AIImagePipeline.pngData(from: image(width: 64, height: 64))
        func client(_ images: [Data]) throws -> AIImageClient {
            let parts = images.map { ["inlineData": ["mimeType": "image/png", "data": $0.base64EncodedString()]] }
            let payload = try JSONSerialization.data(withJSONObject: ["candidates": [["content": ["parts": parts]]]])
            return AIImageClient(session: NanoBananaStub(data: payload))
        }
        session.selectTool(.wand)
        await session.runNanoBanana(action: .select, target: "left object", details: "", selectionPoint: CGPoint(x: 16, y: 24), settings: settings, client: try client([cutout]))
        #expect(session.importError == nil)
        #expect(session.tool == .wand)
        #expect(session.selection?.path.contains(CGPoint(x: 16, y: 24)) == true)
        #expect(session.document?.layers.count == 1)
        #expect(!session.isProjectBusy && !session.isGeneratingAI)
        #expect(session.canOpenAIGenerate)
        let rightContext = try BrushRaster.context(width: 64, height: 64, mask: false)
        rightContext.setFillColor(gray: 1, alpha: 1)
        rightContext.fill(CGRect(x: 40, y: 16, width: 16, height: 32))
        let right = try AIImagePipeline.pngData(from: #require(rightContext.makeImage()))
        await session.runNanoBanana(action: .select, target: "right object", details: "", selectionMode: .add,
                                   settings: settings, client: try client([right]))
        #expect(session.selection?.path.contains(CGPoint(x: 16, y: 24)) == true)
        #expect(session.selection?.path.contains(CGPoint(x: 48, y: 24)) == true)
        await session.runNanoBanana(action: .select, target: "right object", details: "", selectionMode: .subtract,
                                   settings: settings, client: try client([right]))
        #expect(session.selection?.path.contains(CGPoint(x: 16, y: 24)) == true)
        #expect(session.selection?.path.contains(CGPoint(x: 48, y: 24)) == false)
        await session.runNanoBanana(action: .decompose, target: "", details: "", settings: settings, client: try client([background, cutout]))
        #expect(session.importError == nil)
        #expect(session.canOpenAIGenerate)
        #expect(session.document?.layers.count == 4)
        #expect(session.document?.layers.filter { $0.isGroup }.count == 1)
        session.undo()
        #expect(session.document?.layers.count == 1)
        session.redo()
        #expect(session.activeLayer?.isGroup == true)
        session.deselect()
        await session.runNanoBanana(action: .select, target: "left object", details: "", settings: settings, client: try client([cutout]))
        #expect(session.activeLayer?.isGroup == false)
        #expect(session.activeLayer?.parentID != nil)
        #expect(session.selection?.movesPixels == true)
        let pixelLayer = session.activeLayerID
        session.undo()
        session.redo()
        #expect(session.activeLayerID == pixelLayer)
        #expect(session.selection?.movesPixels == true)
    }

    @Test @MainActor func strictLocalCompositeKeepsPixelsImmediatelyOutsideSelection() async throws {
        func solid(_ gray: CGFloat) throws -> CGImage {
            let context = try BrushRaster.context(width: 64, height: 64, mask: false)
            context.setFillColor(gray: gray, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
            return try #require(context.makeImage())
        }
        let original = try solid(0.2)
        let session = EditorSession()
        session.insertGenerated(try AIImagePipeline.asset(from: original, name: "Original"))
        let selection = DocumentSelection(path: CGPath(rect: CGRect(x: 16, y: 16, width: 16, height: 16), transform: nil), antialiased: false)
        let work = try AIImagePipeline.workImage(canvas: original, selection: selection)
        try session.commitAIEdit(generated: solid(0.8), work: work, kind: .fill, selection: selection, preserveUnselected: true)
        #expect(session.document?.layers.first?.asset?.image === original)
        #expect(session.activeLayer?.mask != nil)
        let rendered = try await ImageExporter.shared.render(#require(session.projectSnapshot()))
        let edited = rendered.image
        let before = try AINanoBananaImages.pixels(original)
        let after = try AINanoBananaImages.pixels(edited)
        for point in [(15, 20), (32, 20), (20, 15), (20, 32)] {
            let offset = (point.1 * 64 + point.0) * 4
            #expect(Array(before[offset..<(offset + 4)]) == Array(after[offset..<(offset + 4)]))
        }
        #expect(before[(20 * 64 + 20) * 4] != after[(20 * 64 + 20) * 4])
    }


    @Test @MainActor func nativeAndNanoBananaDialogsDoNotOverlap() {
        let session = EditorSession()
        #expect(session.canOpen(.generate))
        session.nanoBananaAction = .decompose
        #expect(!session.canOpen(.generate))
        session.nanoBananaAction = nil
        #expect(session.canOpen(.generate))
    }


    @Test @MainActor func availabilityRemainsObservedWhileGenerationIsBusy() {
        let session = EditorSession()
        session.isProjectBusy = true
        session.isGeneratingAI = true
        let notified = Mutex(false)
        withObservationTracking {
            #expect(!session.canOpenAIGenerate)
        } onChange: {
            notified.withLock { $0 = true }
        }
        session.isProjectBusy = false
        session.isGeneratingAI = false
        #expect(notified.withLock { $0 })
        #expect(session.canOpenAIGenerate)
    }

    @Test func clickGuideMarksTheRequestedPointWithoutChangingTheOriginal() throws {
        let original = try image()
        let guide = try AINanoBananaImages.markedSelectionGuide(original, point: CGPoint(x: 100, y: 100))
        let source = try AINanoBananaImages.pixels(original)
        let marked = try AINanoBananaImages.pixels(guide)
        let edge = (100 * 512 + 113) * 4
        #expect(marked[edge] > 240 && marked[edge + 1] < 40 && marked[edge + 2] < 40)
        #expect(source[edge + 1] == 255)
        let center = (100 * 512 + 100) * 4
        #expect(Array(marked[center..<(center + 4)]) == Array(source[center..<(center + 4)]))
        #expect(throws: (any Error).self) {
            try AINanoBananaImages.markedSelectionGuide(original, point: CGPoint(x: -1, y: 10))
        }
    }


    @Test @MainActor func nanoSelectionCarriesOriginalPixelsThroughRepeatedMovesAndUndo() async throws {
        let original = try image(width: 64, height: 64, transparent: true)
        let session = EditorSession()
        session.insertGenerated(try AIImagePipeline.asset(from: original, name: "Original"))
        session.applySelection(CGPath(rect: CGRect(x: 8, y: 16, width: 16, height: 32), transform: nil),
                               mode: .replace, name: "Select object", movesPixels: true)
        #expect(session.dragsSelectedPixels(command: false, shift: false, option: false))
        #expect(!session.dragsSelectedPixels(command: false, shift: true, option: false))
        #expect(!session.dragsSelectedPixels(command: false, shift: false, option: true))
        func canvasPixels() throws -> [UInt8] {
            let document = try #require(session.document)
            let rendered = try #require(session.selectionSample(document, sampleAllLayers: false))
            return try AINanoBananaImages.pixels(rendered)
        }
        let before = try canvasPixels()
        await session.nudgePixels(dx: 8, dy: 0)
        #expect(session.selection?.movesPixels == true)
        #expect(session.selection?.path.boundingBoxOfPath.minX == 16)
        let moved = try canvasPixels()
        try #require(moved.count == 64 * 64 * 4)
        #expect(moved[(20 * 64 + 10) * 4 + 3] == 0)
        #expect(Array(moved[(20 * 64 + 30) * 4..<(20 * 64 + 31) * 4]) == Array(before[(20 * 64 + 22) * 4..<(20 * 64 + 23) * 4]))
        await session.nudgePixels(dx: 8, dy: 0)
        #expect(session.selection?.movesPixels == true)
        #expect(session.selection?.path.boundingBoxOfPath.minX == 24)
        session.undo()
        #expect(session.selection?.path.boundingBoxOfPath.minX == 16)
        session.undo()
        #expect(session.selection?.path.boundingBoxOfPath.minX == 8)
        #expect(try canvasPixels() == before)
        session.applySelection(CGPath(rect: CGRect(x: 0, y: 0, width: 8, height: 8), transform: nil), mode: .replace, name: "Normal selection")
        #expect(!session.dragsSelectedPixels(command: false, shift: false, option: false))
        #expect(session.dragsSelectedPixels(command: true, shift: false, option: false))
    }

}

nonisolated private struct NanoBananaStub: AIURLSessioning {
    let data: Data
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        #expect(request.url?.absoluteString.contains("gemini-nano-banana-3:generateContent") == true)
        return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}
