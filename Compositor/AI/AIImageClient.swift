import Foundation
import CoreGraphics
import OSLog

nonisolated struct AIGeneratedImage: Sendable {
    let data: Data
    var additionalImages: [Data] = []
    var revisedPrompt: String?
    var semanticLayerNames: [String] = []
}

nonisolated struct AIImageRequest: Sendable {
    var credentials: AICredentials
    var model: AIImageModel
    var prompt: String
    var size: AIImageSize
    var quality: String = "auto"
    var referencePNGs: [Data] = []
    var poseGuidePNG: Data? = nil
    var imagePNG: Data? = nil
    /// OpenAI Images alpha mask (transparent = edit).
    var maskPNG: Data? = nil
    /// Same-size black/white selection mask for Vertex / Gemini.
    var coveragePNG: Data? = nil
    var selectionHint: String? = nil
    var transparentBackground: Bool = false
    var upscaleResolution: String? = nil
    var rasterLayers: Bool = false
    var aspectRatioOverride: String? = nil
    var resolution: String = "2K"
}

nonisolated protocol AIURLSessioning: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

nonisolated extension URLSession: AIURLSessioning {}

nonisolated struct AIImageClient: Sendable {
    var session: any AIURLSessioning
    var timeout: TimeInterval

    init(session: any AIURLSessioning = URLSession(configuration: Self.configuration()),
         timeout: TimeInterval = 180) {
        self.session = session
        self.timeout = timeout
    }

    static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 180
        configuration.timeoutIntervalForResource = 900
        return configuration
    }

    func testKey(_ credentials: AICredentials) async throws -> String {
        let value = credentials.trimmed
        guard let base = value.endpoint else { throw AICredentialError.invalidURL }
        guard value.hasAPIKey else { throw AICredentialError.missingKey }
        var request = URLRequest(url: base.appending(path: "models"))
        request.httpMethod = "GET"
        request.setValue("Bearer \(value.apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 20
        let (data, response) = try await session.data(for: request)
        try Self.throwIfFailed(data: data, response: response)
        if let count = Self.modelCount(in: data) {
            return L10n.format("API key works. %d models are visible on this account.", count)
        }
        return L10n.t("API key works.")
    }

    func generate(_ request: AIImageRequest) async throws -> AIGeneratedImage {
        guard request.referencePNGs.count <= 5 else { throw AIImageError.transport("参考图最多 5 张。") }
        if request.model.usesVertexAPI {
            return try await generateVertex(request)
        }
        if request.imagePNG != nil || !request.referencePNGs.isEmpty || request.poseGuidePNG != nil {
            return try await editOpenAI(request)
        }
        return try await generateOpenAI(request)
    }

    func generateOpenAI(_ request: AIImageRequest) async throws -> AIGeneratedImage {
        let credentials = request.credentials.trimmed
        guard let base = credentials.endpoint else { throw AICredentialError.invalidURL }
        var http = URLRequest(url: base.appending(path: "images/generations"))
        http.httpMethod = "POST"
        http.setValue("Bearer \(credentials.apiKey)", forHTTPHeaderField: "Authorization")
        http.setValue("application/json", forHTTPHeaderField: "Content-Type")
        http.timeoutInterval = timeout
        http.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": request.model.rawValue,
            "prompt": request.prompt,
            "n": 1,
            "size": request.size.rawValue,
            "quality": request.quality
        ])
        let (data, response) = try await session.data(for: http)
        try Self.throwIfFailed(data: data, response: response)
        return try Self.parseOpenAIImage(data)
    }

    func editOpenAI(_ request: AIImageRequest) async throws -> AIGeneratedImage {
        let credentials = request.credentials.trimmed
        guard let base = credentials.endpoint else {
            throw AICredentialError.invalidURL
        }
        var prompt = request.prompt
        if !Self.attachmentInstruction(request).isEmpty { prompt += "\n" + Self.attachmentInstruction(request) }
        if let hint = request.selectionHint, !hint.isEmpty, !prompt.contains(hint) {
            prompt += " " + hint
        }
        var form = MultipartForm()
        form.add("model", request.model.rawValue)
        form.add("prompt", prompt)
        form.add("n", "1")
        form.add("size", request.size.rawValue)
        let images = (request.imagePNG.map { [$0] } ?? []) + request.referencePNGs + (request.poseGuidePNG.map { [$0] } ?? [])
        guard !images.isEmpty, request.referencePNGs.count <= 5 else { throw AIImageError.transport("参考图最多 5 张，且图像请求不能为空。") }
        for (index, image) in images.enumerated() {
            form.addFile(images.count == 1 ? "image" : "image[]", filename: "image-\(index).png", mime: "image/png", data: image)
        }
        if let mask = request.maskPNG {
            form.addFile("mask", filename: "mask.png", mime: "image/png", data: mask)
        }
        var http = URLRequest(url: base.appending(path: "images/edits"))
        http.httpMethod = "POST"
        http.setValue("Bearer \(credentials.apiKey)", forHTTPHeaderField: "Authorization")
        http.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
        http.timeoutInterval = timeout
        http.httpBody = form.finished
        let (data, response) = try await session.data(for: http)
        try Self.throwIfFailed(data: data, response: response)
        return try Self.parseOpenAIImage(data)
    }

    func generateVertex(_ request: AIImageRequest) async throws -> AIGeneratedImage {
        let credentials = request.credentials.trimmed
        guard let openAI = credentials.endpoint else { throw AICredentialError.invalidURL }
        let url = Self.vertexGenerateURL(from: openAI, model: request.model)
        let body = try Self.vertexBody(request)
        var http = URLRequest(url: url)
        http.httpMethod = "POST"
        http.setValue("Bearer \(credentials.apiKey)", forHTTPHeaderField: "Authorization")
        http.setValue("application/json", forHTTPHeaderField: "Content-Type")
        http.timeoutInterval = request.model.supportsNanoBananaEditing ? max(timeout, 600) : timeout
        http.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: http)
        try Self.throwIfFailed(data: data, response: response)
        return try Self.parseVertexImage(data)
    }

    static func vertexBody(_ request: AIImageRequest) throws -> [String: Any] {
        var imageConfig: [String: Any] = ["aspectRatio": request.size.aspectRatio, "imageSize": "1K"]
        if request.model.supportsNanoBananaEditing {
            imageConfig = ["imageSize": request.resolution, "imageOutputOptions": ["mimeType": "image/png"]]
            if let image = request.imagePNG {
                let source = try AIImagePipeline.image(from: image)
                imageConfig["imageSize"] = "\(source.width)x\(source.height)"
            } else {
                imageConfig["aspectRatio"] = request.aspectRatioOverride ?? request.size.aspectRatio
            }
            if request.coveragePNG != nil {
                try AINanoBananaImages.validateBinaryRequest(request)
                imageConfig.removeValue(forKey: "imageSize")
            }
            if request.transparentBackground {
                imageConfig["background"] = "TRANSPARENT"
            }
            if let resolution = request.upscaleResolution {
                guard ["2K", "4K", "8K"].contains(resolution), request.imagePNG != nil,
                      request.coveragePNG == nil, request.maskPNG == nil,
                      request.referencePNGs.isEmpty, request.poseGuidePNG == nil else {
                    throw AIImageError.transport("Upscaling requires one image and a 2K, 4K or 8K resolution.")
                }
                try AINanoBananaImages.validateUpscale(try AIImagePipeline.image(from: request.imagePNG!), resolution: resolution)
                imageConfig["task"] = "UPSCALE"
                imageConfig["imageSize"] = resolution
                imageConfig.removeValue(forKey: "aspectRatio")
            }
        }
        var config: [String: Any] = ["responseModalities": ["TEXT", "IMAGE"], "imageConfig": imageConfig]
        if request.rasterLayers && request.model.supportsNanoBananaEditing {
            config["thinkingConfig"] = ["thinkingLevel": "HIGH"]
        }
        return ["contents": [["role": "user", "parts": vertexParts(request)]], "generationConfig": config]
    }

    func recognizeText(credentials: AICredentials, imagePNG: Data, extra: String = "") async throws -> AIRecognizedText {
        let value = credentials.trimmed
        guard let base = value.endpoint else { throw AICredentialError.invalidURL }
        guard value.hasAPIKey else { throw AICredentialError.missingKey }
        var http = URLRequest(url: base.appending(path: "chat/completions"))
        http.httpMethod = "POST"
        http.setValue("Bearer \(value.apiKey)", forHTTPHeaderField: "Authorization")
        http.setValue("application/json", forHTTPHeaderField: "Content-Type")
        http.timeoutInterval = timeout
        http.httpBody = try JSONSerialization.data(withJSONObject: AIRecognizedText.chatBody(
            model: value.effectiveMultimodalModel,
            imagePNG: imagePNG,
            extra: extra
        ))
        let (data, response) = try await session.data(for: http)
        try Self.throwIfFailed(data: data, response: response)
        return try AIRecognizedText.parse(AIRecognizedText.parseChatContent(data))
    }

    static func attachmentInstruction(_ request: AIImageRequest) -> String {
        guard !request.referencePNGs.isEmpty || request.poseGuidePNG != nil else { return "" }
        var lines: [String] = []
        let offset = request.imagePNG == nil ? 0 : 1
        if offset == 1 { lines.append("附图 1 是待编辑的画布背景，不是身份脸图或用户参考图 1。") }
        for index in request.referencePNGs.indices {
            lines.append("附图 \(offset + index + 1) = 用户参考图 \(index + 1)。")
        }
        if request.poseGuidePNG != nil {
            lines.append("附图 \(offset + request.referencePNGs.count + 1) = IK 人偶姿态引导图，仅用于编号人物的身体姿态和空间关系，不是身份、服装或场景来源。")
        }
        return lines.joined(separator: "\n")
    }

    /// Background photograph, same-size selection mask, and the edit prompt in one request.
    static func vertexParts(_ request: AIImageRequest) -> [[String: Any]] {
        if request.model.supportsNanoBananaEditing, request.upscaleResolution != nil, let image = request.imagePNG {
            // Official UPSCALE requests reject every nonblank text part and mask metadata.
            return [["inlineData": ["mimeType": "image/png", "data": image.base64EncodedString()]]]
        }
        var parts: [[String: Any]] = []
        if let image = request.imagePNG {
            parts.append(["text": request.rasterLayers
                ? "Source layer image. Semantically separate only the visible content of this layer."
                : L10n.t("ai.prompt.backgroundPhoto")])
            var part: [String: Any] = ["inlineData": ["mimeType": "image/png", "data": image.base64EncodedString()]]
            if request.model.supportsNanoBananaEditing, request.coveragePNG != nil {
                part["imageMetadata"] = ["referenceType": "BASE_IMAGE"]
            }
            parts.append(part)
        }
        for (index, image) in request.referencePNGs.enumerated() {
            parts.append(["text": "参考图 \(index + 1) / Reference image \(index + 1). Use as visual reference; follow the user's creation instructions."])
            parts.append(["inlineData": ["mimeType": "image/png", "data": image.base64EncodedString()]])
        }
        if let pose = request.poseGuidePNG {
            parts.append(["text": "IK 人偶姿态引导图：图中编号对应人物编号。仅控制姿态与位置，不复制人偶的脸、材质、颜色或数字。"])
            parts.append(["inlineData": ["mimeType": "image/png", "data": pose.base64EncodedString()]])
        }
        if let coverage = request.coveragePNG {
            parts.append(["text": L10n.t("ai.prompt.selectionMask")])
            var part: [String: Any] = ["inlineData": ["mimeType": "image/png", "data": coverage.base64EncodedString()]]
            if request.model.supportsNanoBananaEditing { part["imageMetadata"] = ["referenceType": "MASK"] }
            parts.append(part)
        } else if let mask = request.maskPNG {
            parts.append(["text": L10n.t("ai.prompt.mask")])
            parts.append(["inlineData": ["mimeType": "image/png", "data": mask.base64EncodedString()]])
        }
        parts.append(["text": L10n.t("ai.prompt.editInstruction")])
        parts.append(["text": request.prompt])
        if let hint = request.selectionHint, !hint.isEmpty {
            parts.append(["text": hint])
        }
        if request.coveragePNG != nil || request.maskPNG != nil {
            parts.append(["text": L10n.t("ai.prompt.returnEditedPhoto")])
            parts.append(["text": L10n.t("ai.prompt.noBorder")])
        }
        if !request.transparentBackground && !request.rasterLayers { parts.append(["text": L10n.t("ai.prompt.fillFrame")]) }
        return parts
    }

    static func vertexGenerateURL(from openAIBase: URL, model: AIImageModel) -> URL {
        let slug = model.rawValue.split(separator: "/", maxSplits: 1)
        let provider = slug.first.map(String.init) ?? "google"
        let name = slug.count > 1 ? String(slug[1]) : model.rawValue
        var root = openAIBase.absoluteString
        if root.hasSuffix("/") { root.removeLast() }
        if root.hasSuffix("/v1") { root.removeLast(3) }
        if root.hasSuffix("/api") { root.removeLast(4) }
        return URL(string: "\(root)/api/vertex-ai/v1/publishers/\(provider)/models/\(name):generateContent")!
    }

    static func parseOpenAIImage(_ data: Data) throws -> AIGeneratedImage {
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let items = json?["data"] as? [[String: Any]] ?? []
        guard let first = items.first else { throw AIImageError.noImageInResponse }
        if let b64 = first["b64_json"] as? String, let decoded = Data(base64Encoded: b64) {
            return AIGeneratedImage(data: decoded, revisedPrompt: first["revised_prompt"] as? String)
        }
        if let urlText = first["url"] as? String, let url = URL(string: urlText),
           let downloaded = try? Data(contentsOf: url) {
            return AIGeneratedImage(data: downloaded, revisedPrompt: first["revised_prompt"] as? String)
        }
        throw AIImageError.noImageInResponse
    }

    static func parseVertexImage(_ data: Data) throws -> AIGeneratedImage {
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let candidates = json?["candidates"] as? [[String: Any]] ?? []
        let parts = (candidates.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
        var images: [Data] = []
        for part in parts where part["thought"] as? Bool != true {
            if let inline = part["inlineData"] as? [String: Any] ?? part["inline_data"] as? [String: Any],
               let b64 = inline["data"] as? String, let decoded = Data(base64Encoded: b64),
               !decoded.isEmpty {
                let mime = inline["mimeType"] as? String ?? inline["mime_type"] as? String
                if mime == nil || mime?.hasPrefix("image/") == true { images.append(decoded) }
            }
        }
        guard let first = images.first else { throw AIImageError.noImageInResponse }
        let text = parts.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined(separator: "\n")
        let names = AISemanticLayers.names(from: text)
        Logger(subsystem: "com.aicomposer.ai", category: "response").info("Image response: images=\(images.count, privacy: .public), parsedNames=\(names.count, privacy: .public), textBytes=\(text.utf8.count, privacy: .public)")
        return AIGeneratedImage(data: first, additionalImages: Array(images.dropFirst()),
                                semanticLayerNames: names)
    }

    static func throwIfFailed(data: Data, response: URLResponse) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            throw AIImageError.http(status, message(from: data, status: status))
        }
    }

    static func message(from data: Data, status: Int) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = json["error"] as? [String: Any] {
                if let message = error["message"] as? String, !message.isEmpty { return message }
            }
            if let message = json["message"] as? String, !message.isEmpty { return message }
        }
        if let text = String(data: data, encoding: .utf8), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return text
        }
        return "The image service returned HTTP \(status)."
    }

    static func modelCount(in data: Data) -> Int? {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if let data = json?["data"] as? [Any] { return data.count }
        return nil
    }
}

nonisolated struct MultipartForm: Sendable {
    let boundary: String
    private(set) var body = Data()

    init(boundary: String = "----CompositorForm\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))") {
        self.boundary = boundary
    }

    var contentType: String { "multipart/form-data; boundary=\(boundary)" }

    mutating func add(_ name: String, _ value: String) {
        body.append("--\(boundary)\r\n")
        body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
        body.append("\(value)\r\n")
    }

    mutating func addFile(_ name: String, filename: String, mime: String, data: Data) {
        body.append("--\(boundary)\r\n")
        body.append("Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\n")
        body.append("Content-Type: \(mime)\r\n\r\n")
        body.append(data)
        body.append("\r\n")
    }

    var finished: Data {
        var data = body
        data.append("--\(boundary)--\r\n")
        return data
    }
}

private extension Data {
    mutating func append(_ string: String) {
        append(Data(string.utf8))
    }
}

extension MultipartForm {
    var assembled: Data { finished }
}
