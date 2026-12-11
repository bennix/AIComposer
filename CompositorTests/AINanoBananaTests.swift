import Foundation
import CoreGraphics
import Testing
import Observation
import Synchronization
@testable import Compositor

struct AINanoBananaTests {
    private func image(width: Int = 512, height: Int = 512, transparent: Bool = false, right: Bool = false, both: Bool = false) throws -> CGImage {
        let context = try BrushRaster.context(width: width, height: height, mask: false)
        if !transparent {
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        context.setFillColor(CGColor(red: 0.7, green: 0.2, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: right ? width * 5 / 8 : width / 8, y: height / 4, width: width / 4, height: height / 2))
        if both { context.fill(CGRect(x: width * 5 / 8, y: height / 4, width: width / 4, height: height / 2)) }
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
        let background = try image(width: 64, height: 64, transparent: true)
        let foreground = try image(width: 64, height: 64, transparent: true, right: true)
        try session.commitNanoBananaLayers([background, foreground], names: ["天空", "汽车"], canvas: original.size)
        let layers = try #require(session.document).layers
        let group = try #require(layers.first { $0.isGroup })
        let children = layers.filter { $0.parentID == group.id }
        #expect(children.count == 2)
        #expect(children[0].name == "天空")
        #expect(children.allSatisfy { $0.transform.origin == .zero && $0.transform.size == original.size })
        session.undo()
        #expect(session.document?.layers.count == original.layers.count)
        session.redo()
        #expect(session.document?.layers.count == layers.count)
        let beforeFailure = session.document
        #expect(throws: (any Error).self) { try session.commitNanoBananaLayers([image(width: 64, height: 64), background], names: ["天空", "汽车"], canvas: original.size) }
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
        var source = ImageLayer(asset: try AIImagePipeline.asset(from: image(width: 64, height: 64, transparent: true, both: true), name: "Subject"), origin: CGPoint(x: -20, y: 13))
        source.parentID = folder.id; source.opacity = 0.45
        source.transform.rotation = 23; source.transform.flipX = true
        let other = ImageLayer(asset: try AIImagePipeline.asset(from: image(width: 128, height: 128), name: "Unrelated"), origin: .zero)
        session.document = CanvasDocument(width: 128, height: 128, layers: [folder, source, other])
        session.activeLayerID = source.id
        let prepared = try session.layerDecompositionSource()
        #expect(prepared.image.width == 64 && prepared.image.height == 64)
        #expect(prepared.placement == source.transform)
        #expect(try AINanoBananaImages.pixels(prepared.image).enumerated().contains { $0.offset % 4 == 3 && $0.element == 0 })
        let background = try AIImagePipeline.pngData(from: image(width: 64, height: 64, transparent: true))
        let cutout = try AIImagePipeline.pngData(from: image(width: 64, height: 64, transparent: true, right: true))
        var parts: [[String: Any]] = [background, cutout].map { ["inlineData": ["mimeType": "image/png", "data": $0.base64EncodedString()]] }
        parts.insert(["text": #"{"layers":[{"name":"天空"},{"name":"汽车"}]}"#], at: 0)
        let payload = try JSONSerialization.data(withJSONObject: ["candidates": [["content": ["parts": parts]]]])
        await session.runNanoBanana(action: .decompose, target: "", details: "", settings: settings,
            client: AIImageClient(session: NanoBananaStub(data: payload)))
        #expect(session.importError == nil)
        #expect(session.aiBackgroundJobs.last?.state == .completed)
        let group = try #require(session.document?.layers.first { $0.isGroup && $0.id != folder.id })
        #expect(group.parentID == folder.id && group.opacity == source.opacity)
        #expect(group.mask == nil && group.transform == source.transform)
        let children = try #require(session.document).layers.filter { $0.parentID == group.id }
        #expect(children.count == 2)
        #expect(children.allSatisfy { abs($0.transform.size.width - 16) < 0.001 && abs($0.transform.size.height - 32) < 0.001 })
        let expectedCenter = CGPoint(x: 0.25, y: 0.5).applying(source.transform.unitToDocument)
        #expect(hypot(children[0].transform.center.x - expectedCenter.x, children[0].transform.center.y - expectedCenter.y) < 0.001)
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
                try worker.commitNanoBananaLayers([self.image(width: 64, height: 64, transparent: true), self.image(width: 64, height: 64, transparent: true, right: true)],
                                                  names: ["天空", "汽车"], canvas: CGSize(width: 64, height: 64), source: source)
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
        let coverage = try AIImagePipeline.alphaCoverage(from: prepared.image)
        let bytes = try #require(coverage.dataProvider?.data) as Data
        #expect(bytes.contains(0) && bytes.contains { $0 >= 126 && $0 <= 129 })
        #expect(prepared.image.width == 64 && prepared.placement == source.transform)
    }

    @Test func semanticLayerManifestKeepsImageNamesAndRejectsGenericOrMissingLabels() throws {
        let payload = #"{"candidates":[{"content":{"parts":[{"thought":true,"text":"{\"layers\":[{\"name\":\"Wrong\"}]}"},{"text":"```json\n{\"layers\":[{\"name\":\"路面\"},{\"name\":\"左侧汽车\"},{\"name\":\"标牌文字\"}]}\n```"},{"inlineData":{"mimeType":"image/png","data":"AQ=="}},{"inlineData":{"mimeType":"image/png","data":"Ag=="}},{"inlineData":{"mimeType":"image/png","data":"Aw=="}}]}}]}"#
        let result = try AIImageClient.parseVertexImage(Data(payload.utf8))
        #expect(result.semanticLayerNames == ["路面", "左侧汽车", "标牌文字"])
        #expect(result.data == Data([1]) && result.additionalImages == [Data([2]), Data([3])])
        #expect(throws: (any Error).self) { try AISemanticLayers.validatedNames(["Background", "Foreground 1"], count: 2) }
        #expect(throws: (any Error).self) { try AISemanticLayers.validatedNames(["汽车"], count: 2) }
        #expect(throws: (any Error).self) { try AISemanticLayers.validatedNames(["图层 1"], count: 1) }
    }

    private func holedImage(openToEdge: Bool = false) throws -> CGImage {
        let context = try BrushRaster.context(width: 64, height: 64, mask: false)
        context.setFillColor(gray: 0.3, alpha: 1)
        context.fill(CGRect(x: 8, y: 8, width: 48, height: 48))
        context.clear(CGRect(x: 24, y: 24, width: 16, height: 16))
        if openToEdge { context.clear(CGRect(x: 0, y: 28, width: 32, height: 8)) }
        return try #require(context.makeImage())
    }

    @Test func holeCoverageExcludesExteriorAndExistingPixels() throws {
        let original = try holedImage()
        let coverage = try AINanoBananaImages.pixels(AILayerHoleFill.coverage(from: original))
        let pixels = try AINanoBananaImages.pixels(original)
        #expect(coverage[(32 * 64 + 32) * 4] == 255)
        #expect(coverage[0] == 0)
        for i in 0..<(64 * 64) where pixels[i * 4 + 3] > 0 { #expect(coverage[i * 4] == 0) }
        #expect(throws: (any Error).self) { try AILayerHoleFill.coverage(from: holedImage(openToEdge: true)) }
        #expect(throws: (any Error).self) { try AILayerHoleFill.coverage(from: image()) }
    }

    @Test @MainActor func layerHoleFillKeepsSourceAndPlacementAndUndoesAtomically() async throws {
        let settings = AISettingsController(loadFromStore: false)
        settings.credentials.apiKey = "test"; settings.selectedModel = .nanoBanana3
        let session = EditorSession()
        var folder = ImageLayer(name: "Folder", blankSize: CGSize(width: 128, height: 128)); folder.isGroup = true
        var source = ImageLayer(asset: try AIImagePipeline.asset(from: holedImage(), name: "Road"), origin: CGPoint(x: -10, y: 14))
        source.parentID = folder.id; source.opacity = 0.7
        source.transform.rotation = 0.2
        session.document = CanvasDocument(width: 128, height: 128, layers: [folder, source])
        session.selectLayer(source.id)
        let output = try AIImagePipeline.pngData(from: image(width: 64, height: 64))
        let payload = try JSONSerialization.data(withJSONObject: ["candidates": [["content": ["parts": [["inlineData": ["mimeType": "image/png", "data": output.base64EncodedString()]]]]]]])
        await session.runNanoBanana(action: .fillHoles, target: "", details: "", settings: settings, client: AIImageClient(session: NanoBananaStub(data: payload)))
        #expect(session.aiBackgroundJobs.last?.state == .completed)
        let layers = try #require(session.document).layers
        #expect(layers.count == 3 && layers[1] == source)
        #expect(layers[2].parentID == folder.id && layers[2].transform == source.transform)
        #expect(layers[2].opacity == source.opacity && layers[2].mask != nil)
        session.undo()
        #expect(session.document?.layers == [folder, source])
        session.redo()
        #expect(session.document?.layers.count == 3)
    }

    @Test @MainActor func holeFillWaitsWhenSourceChangesAndNoHolesStopBeforeNetwork() async throws {
        let session = EditorSession()
        session.insertGenerated(try AIImagePipeline.asset(from: holedImage(), name: "Source"))
        await session.runAIBackground(title: "Fill", fillsLayerHoles: true) { worker in
            do {
                let source = try worker.layerDecompositionSource()
                let mask = try AILayerHoleFill.coverage(from: source.image)
                session.document?.layers[0].transform.origin.x += 5
                try worker.commitLayerHoleFill(self.image(width: 64, height: 64), coverage: mask, source: source)
            } catch { worker.importError = error.localizedDescription }
        }
        let job = try #require(session.aiBackgroundJobs.last)
        #expect(job.state == .ready && !session.canApplyAIBackgroundJob(job.id))
        #expect(session.document?.layers.count == 1 && session.document?.layers[0].isVisible == true)
        session.cancelAIBackgroundJob(job.id)
        let settings = AISettingsController(loadFromStore: false)
        settings.credentials.apiKey = "test"; settings.selectedModel = .nanoBanana3
        let opaque = EditorSession()
        opaque.insertGenerated(try AIImagePipeline.asset(from: image(width: 64, height: 64), name: "Opaque"))
        await opaque.runNanoBanana(action: .fillHoles, target: "", details: "", settings: settings, client: AIImageClient(session: NanoBananaStub(data: Data())))
        #expect(opaque.aiBackgroundJobs.last?.state == .failed)
        #expect(opaque.aiBackgroundJobs.last?.message == L10n.t("No enclosed transparent holes were found in this layer."))
        #expect(opaque.document?.layers.count == 1)
    }

    @Test func semanticNamesAcceptAlternativeJSONAndSeparateBlocks() {
        #expect(AISemanticLayers.names(from: #"{"layers":["汽车","路面"]}"#) == ["汽车", "路面"])
        #expect(AISemanticLayers.names(from: #"{"objects":[{"label":"汽车"},{"label":"路面"}]}"#) == ["汽车", "路面"])
        #expect(AISemanticLayers.names(from: #"{"name":"汽车"} text {"name":"路面"}"#) == ["汽车", "路面"])
        #expect(AISemanticLayers.names(from: #"{"layers":[{"name":"标牌 {A}"}]}"#) == ["标牌 {A}"])
    }

    @Test func semanticNamesAreOptionalWithoutInventingObjectIdentity() throws {
        #expect(AISemanticLayers.resolvedNames([], count: 2) == ["AI · 1", "AI · 2"])
        #expect(AISemanticLayers.resolvedNames(["汽车"], count: 2) == ["AI · 1", "AI · 2"])
        #expect(AISemanticLayers.resolvedNames(["汽车", "Layer 2"], count: 2) == ["汽车", "AI · 2"])
        #expect(try AISemanticLayers.validatedNames(AISemanticLayers.resolvedNames([], count: 2), count: 2).count == 2)
        #expect(AISemanticLayers.resolvedNames([], count: 16).isEmpty)
    }

    @Test func semanticRequestAsksForOpaqueMasksWithoutAForcedPlate() throws {
        let prompt = AINanoBananaAction.decompose.prompt(target: "", details: "拆出车身、车轮和车灯", hasSelection: false)
        #expect(prompt.contains("SEMANTIC") && prompt.contains("车身、车轮和车灯"))
        #expect(prompt.contains("BLACK-AND-WHITE SEMANTIC MASK") && prompt.contains("no alpha transparency is needed"))
        var req = try request(image: image(transparent: true))
        req.prompt = prompt; req.rasterLayers = true; req.transparentBackground = false
        let body = try AIImageClient.vertexBody(req)
        let config = try #require(body["generationConfig"] as? [String: Any])
        #expect((config["imageConfig"] as? [String: Any])?["background"] == nil)
        let text = AIImageClient.vertexParts(req).compactMap { $0["text"] as? String }.joined(separator: " ")
        #expect(text.contains("Source layer image") && !text.contains("First return one fully opaque"))
    }

    @Test @MainActor func semanticObjectsCanStartWithTransparencyAndAOneObjectSceneIsValid() throws {
        let session = EditorSession()
        session.createDocument(width: 64, height: 64, emptyLayer: true)
        let object = try image(width: 64, height: 64, transparent: true)
        try session.commitNanoBananaLayers([object, object, object], names: ["车身", "车轮", "车灯"], canvas: CGSize(width: 64, height: 64))
        let group = try #require(session.activeLayerID)
        #expect(session.document?.layers.filter { $0.parentID == group }.map(\.name) == ["车身", "车轮", "车灯"])
        session.undo()
        try session.commitNanoBananaLayers([object], names: ["汽车"], canvas: CGSize(width: 64, height: 64))
        let oneGroup = try #require(session.activeLayerID)
        #expect(session.document?.layers.filter { $0.parentID == oneGroup }.map(\.name) == ["汽车"])
    }

    @Test func semanticMasksPartitionOriginalPixelsIncludingTranslucencyAndRemainders() throws {
        let context = try BrushRaster.context(width: 20, height: 10, mask: false)
        context.setFillColor(CGColor(red: 0.8, green: 0.3, blue: 0.1, alpha: 0.5))
        context.fill(CGRect(x: 0, y: 0, width: 20, height: 10))
        let source = try #require(context.makeImage())
        func mask(_ rect: CGRect) throws -> ExportRaster {
            let context = try BrushRaster.context(width: 20, height: 10, mask: false)
            context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
            context.fill(rect)
            return ExportRaster(image: try #require(context.makeImage()))
        }
        let objects = try AISemanticLayerSeparator.separate([
            mask(CGRect(x: 0, y: 0, width: 12, height: 10)),
            mask(CGRect(x: 8, y: 0, width: 8, height: 10))],
            names: ["车身", "车轮"], source: ExportRaster(image: source))
        #expect(objects.map(\.name) == [L10n.t("Unassigned pixels"), "车身", "车轮"])
        let result = try BrushRaster.context(width: 20, height: 10, mask: false)
        for object in objects {
            let r = object.unitRect
            let placement = LayerTransform(origin: CGPoint(x: r.minX * 20, y: r.minY * 10),
                size: CGSize(width: r.width * 20, height: r.height * 10))
            LayerRenderer.draw(object.image, transform: placement, center: placement.center,
                               opacity: 1, blendMode: .normal, mask: nil, in: result)
        }
        let before = try AINanoBananaImages.pixels(source)
        let after = try AINanoBananaImages.pixels(#require(result.makeImage()))
        #expect(before == after)
        #expect(objects[1].image.width == 8 && objects[2].image.width == 8)
    }

    @Test func opaqueRGBSemanticMasksWorkWithoutAnAlphaChannel() throws {
        func mask(_ rect: CGRect) throws -> CGImage {
            let context = try #require(CGContext(data: nil, width: 20, height: 10, bitsPerComponent: 8,
                bytesPerRow: 80, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
            context.setFillColor(gray: 0, alpha: 1); context.fill(CGRect(x: 0, y: 0, width: 20, height: 10))
            context.setFillColor(gray: 1, alpha: 1); context.fill(rect)
            return try #require(context.makeImage())
        }
        let left = try mask(CGRect(x: 0, y: 0, width: 10, height: 10))
        let right = try mask(CGRect(x: 10, y: 0, width: 10, height: 10))
        try AISemanticLayerSeparator.validate(left, count: 2)
        let source = try image(width: 20, height: 10)
        let layers = try AISemanticLayerSeparator.separate([ExportRaster(image: left), ExportRaster(image: right)],
            names: ["汽车", "道路"], source: ExportRaster(image: source))
        #expect(layers.map(\.name) == ["汽车", "道路"])
        #expect(layers.allSatisfy { $0.image.width == 10 && $0.image.height == 10 })
        let context = try BrushRaster.context(width: 20, height: 10, mask: false)
        for object in layers {
            let rect = object.unitRect
            let transform = LayerTransform(origin: CGPoint(x: rect.minX * 20, y: rect.minY * 10),
                size: CGSize(width: rect.width * 20, height: rect.height * 10))
            LayerRenderer.draw(object.image, transform: transform, center: transform.center,
                opacity: 1, blendMode: .normal, mask: nil, in: context)
        }
        #expect(try AINanoBananaImages.pixels(#require(context.makeImage())) == AINanoBananaImages.pixels(source))
    }

    @Test func opaqueArtworkIsNotSilentlyTreatedAsASemanticMask() throws {
        let artwork = try image(width: 64, height: 64)
        #expect(throws: (any Error).self) { try AISemanticLayerSeparator.maskImage(artwork, count: 2) }
        let empty = try BrushRaster.context(width: 16, height: 16, mask: false)
        empty.setFillColor(gray: 0, alpha: 1); empty.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        #expect(throws: (any Error).self) { try AISemanticLayerSeparator.maskImage(#require(empty.makeImage()), count: 2) }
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
        let background = try AIImagePipeline.pngData(from: image(width: 64, height: 64, transparent: true))
        func client(_ images: [Data]) throws -> AIImageClient {
            var parts: [[String: Any]] = images.map { ["inlineData": ["mimeType": "image/png", "data": $0.base64EncodedString()]] }
            if images.count == 2 { parts.insert(["text": #"{"layers":[{"name":"天空"},{"name":"汽车"}]}"#], at: 0) }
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
        await session.runNanoBanana(action: .decompose, target: "", details: "", settings: settings, client: try client([background, AIImagePipeline.pngData(from: image(width: 64, height: 64, transparent: true, right: true))]))
        #expect(session.importError == nil)
        #expect(session.canOpenAIGenerate)
        #expect(session.document?.layers.count == 5)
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
