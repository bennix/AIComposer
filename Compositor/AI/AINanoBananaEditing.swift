// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Xu Zhiping. All rights reserved.
// See LICENSING.md for the scope of original and third-party code.

import Foundation
import CoreGraphics

nonisolated enum AINanoBananaAction: String, CaseIterable, Identifiable, Sendable {
    case select, remove, replace, recolor, material, relight, extract, decompose, fillHoles, upscale

    var id: String { rawValue }
    var title: String {
        switch self {
        case .extract: L10n.t("Extract Transparent Object")
        case .fillHoles: L10n.t("Smart Fill Layer Holes")
        case .decompose: L10n.t("Semantically Decompose Current Layer")
        case .upscale: L10n.t("Upscale to 2K / 4K / 8K")
        case .select: L10n.t("Smart Object Selection")
        case .remove: L10n.t("Smart Object Removal")
        case .replace: L10n.t("Smart Object Replacement")
        case .recolor: L10n.t("Smart Object Color")
        case .material: L10n.t("Smart Object Texture")
        case .relight: L10n.t("Smart Environment Lighting")
        }
    }
    var symbol: String {
        switch self {
        case .extract: "scissors"
        case .fillHoles: "bandage"
        case .decompose: "square.3.layers.3d"
        case .upscale: "arrow.up.left.and.arrow.down.right"
        case .select: "viewfinder"
        case .remove: "eraser"
        case .replace: "arrow.triangle.2.circlepath"
        case .recolor: "paintpalette"
        case .material: "square.stack.3d.up"
        case .relight: "sun.max"
        }
    }
    var needsDetails: Bool { [.replace, .recolor, .material, .relight].contains(self) }
    var needsTarget: Bool { self == .select || self == .extract }
    var requiresPixelLayer: Bool { self == .decompose || self == .fillHoles }
    var usesWholeCanvas: Bool { [.select, .extract, .decompose, .fillHoles, .upscale, .relight].contains(self) }
    var editKind: AISheetKind {
        switch self {
        case .select, .extract, .decompose, .upscale: .variation
        case .remove: .removeObject
        case .replace, .fillHoles: .fill
        case .recolor: .recolor
        case .material: .material
        case .relight: .relight
        }
    }

    func prompt(target: String, details: String, hasSelection: Bool) -> String {
        let target = target.trimmingCharacters(in: .whitespacesAndNewlines)
        let defaultTarget = self == .relight ? "the entire scene" : "the object inside the selected region"
        let subject = target.isEmpty ? defaultTarget : target
        let scope = hasSelection ? "Use the supplied mask as the editable region. " : ""
        let keep = "Keep the camera, geometry, identities, text and all unrelated objects unchanged. Change nothing else."
        switch self {
        case .upscale:
            return ""
        case .fillHoles:
            return "Fill only the enclosed transparent holes indicated by the white regions of the supplied mask. Infer the missing content from this layer alone, continuing its shapes, materials, textures and lighting seamlessly. Do not change any existing visible pixels, add objects, fill the exterior transparent background or alter framing. Return the edited image at the original full dimensions. Optional instructions: \(details)"
        case .decompose:
            return "Perform SEMANTIC segmentation of the supplied current-layer image. Identify distinct meaningful objects, regions, text and requested components, such as people, individual cars, trees, buildings, sky, road and lettering. Use the user's requested granularity for parts such as car body, wheels, windows and lights. Do not invent absent objects or split merely into background and foreground. Return 1 to 15 SEPARATE BLACK-AND-WHITE SEMANTIC MASK PNG images, in back-to-front object order. For each mask, paint the selected object's original visible silhouette SOLID WHITE (#FFFFFF) and EVERY OTHER PIXEL SOLID BLACK (#000000). Output opaque RGB masks; no alpha transparency is needed. Keep the original full canvas, aspect ratio, exact position, scale and fine contour. No colors, textures, shading, labels, checkerboards, contact sheets, photographs or rendered object pictures in mask outputs. Do not center, crop, redraw or inpaint. The app will use the white regions to extract the ORIGINAL source pixels into transparent native layers. Return exactly one JSON text manifest {\"layers\":[{\"name\":\"天空\"},{\"name\":\"路面\"},{\"name\":\"左侧汽车\"}]} with a specific semantic name for EACH returned mask, matching its order and count exactly; adapt names to the actual image, never use generic Background, Foreground, Layer 1 or Object 1. User's optional split instructions: \(details)"
        case .select, .extract:
            return "Extract only \(subject) from the original photo onto a true transparent RGBA PNG. Preserve the original full canvas dimensions and the object's exact position, scale and fine edges. All pixels outside the object must be transparent. Do not center, crop, redraw the object, add a background, checkerboard, outline or border."
        case .remove:
            return scope + "Remove \(subject), including its shadow and reflection within the editable region. Reconstruct the revealed background naturally with matching perspective and texture. " + keep
        case .replace:
            return scope + "Replace \(subject) with \(details). Match its placement, perspective, scale, occlusion, lighting and contact shadows. " + keep
        case .recolor:
            return scope + "Change only the color of \(subject) to \(details). Respect any supplied HEX color. Preserve the original material, texture, shading, highlights and fine detail. " + keep
        case .material:
            return scope + "Change the surface material and texture of \(subject) to \(details). Follow its contours, perspective and texture scale. Preserve shape, printed text and object identity. " + keep
        case .relight:
            return "Relight the environment: \(details). Target: \(subject). Make light direction, color temperature, intensity, ambient fill, cast shadows and reflections physically coherent. Keep the camera, architecture, object shapes, identities, placement and text unchanged. Change only illumination and its natural effects."
        }
    }
}

nonisolated enum AINanoBananaImages {
    static func pixels(_ image: CGImage) throws -> [UInt8] {
        let context = try BrushRaster.context(width: image.width, height: image.height, mask: false)
        BrushRaster.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height), mask: false, context: context)
        guard let data = context.data else { throw ExportError.render }
        // BrushRaster uses tightly packed RGBA, with the alpha byte last.
        return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: context.bytesPerRow * image.height))
    }

    static func opaque(_ image: CGImage) throws -> CGImage {
        var bytes = try pixels(image)
        for index in stride(from: 0, to: bytes.count, by: 4) {
            let white = 255 - Int(bytes[index + 3])
            bytes[index] = UInt8(min(255, Int(bytes[index]) + white))
            bytes[index + 1] = UInt8(min(255, Int(bytes[index + 1]) + white))
            bytes[index + 2] = UInt8(min(255, Int(bytes[index + 2]) + white))
            bytes[index + 3] = 255
        }
        let context = try BrushRaster.context(width: image.width, height: image.height, mask: false)
        guard let destination = context.data else { throw ExportError.render }
        bytes.withUnsafeBytes { destination.copyMemory(from: $0.baseAddress!, byteCount: bytes.count) }
        guard let output = context.makeImage() else { throw ExportError.render }
        return output
    }

    static func binaryMask(_ coverage: CGImage, size: CGSize) throws -> CGImage {
        let fitted = try AIImagePipeline.fit(coverage, to: size)
        var bytes = try pixels(fitted)
        for index in stride(from: 0, to: bytes.count, by: 4) {
            let value: UInt8 = bytes[index] >= 128 ? 255 : 0
            bytes[index] = value
            bytes[index + 1] = value
            bytes[index + 2] = value
            bytes[index + 3] = 255
        }
        let context = try BrushRaster.context(width: fitted.width, height: fitted.height, mask: false)
        guard let destination = context.data else { throw ExportError.render }
        bytes.withUnsafeBytes { destination.copyMemory(from: $0.baseAddress!, byteCount: bytes.count) }
        guard let output = context.makeImage() else { throw ExportError.render }
        return output
    }

    static func uploadImage(_ image: CGImage, flattenOnWhite: Bool = true) throws -> CGImage {
        let ratio = Double(image.width) / Double(image.height)
        guard (0.125...8).contains(ratio) else {
            throw AIImageError.transport(L10n.t("Nano Banana edits support aspect ratios from 1:8 to 8:1."))
        }
        var result = try AIImagePipeline.scaledForUpload(image)
        let area = result.width * result.height
        if area < 512 * 512 {
            let factor = sqrt(Double(512 * 512) / Double(area))
            result = try AIImagePipeline.fit(result, to: CGSize(width: ceil(Double(result.width) * factor), height: ceil(Double(result.height) * factor)))
        }
        return try flattenOnWhite ? opaque(result) : result
    }

    static func validateBinaryRequest(_ request: AIImageRequest) throws {
        guard let baseData = request.imagePNG, let maskData = request.coveragePNG,
              !request.transparentBackground else {
            throw AIImageError.transport(L10n.t("Binary editing requires an opaque base image and a matching PNG mask."))
        }
        let base = try AIImagePipeline.image(from: baseData)
        let mask = try AIImagePipeline.image(from: maskData)
        let ratio = Double(base.width) / Double(base.height)
        guard base.width == mask.width, base.height == mask.height,
              base.width * base.height <= 2048 * 2048,
              base.width * base.height >= 512 * 512, (0.125...8).contains(ratio) else {
            throw AIImageError.transport(L10n.t("The base image and mask must match and fit within the 2K editing limit."))
        }
        let baseBytes = try pixels(base)
        let maskBytes = try pixels(mask)
        var hasWhite = false
        for index in stride(from: 0, to: maskBytes.count, by: 4) {
            let value = maskBytes[index]
            guard baseBytes[index + 3] == 255, maskBytes[index + 3] == 255,
                  value == 0 || value == 255,
                  maskBytes[index + 1] == value, maskBytes[index + 2] == value else {
                throw AIImageError.transport(L10n.t("Use an opaque image and a black-and-white mask with white marking the edit."))
            }
            hasWhite = hasWhite || value == 255
        }
        guard hasWhite else { throw AIImageError.noSelection }
    }

    static func markedSelectionGuide(_ image: CGImage, point: CGPoint) throws -> CGImage {
        guard point.x.isFinite, point.y.isFinite, point.x >= 0, point.y >= 0,
              point.x < CGFloat(image.width), point.y < CGFloat(image.height) else {
            throw AIImageError.noSelection
        }
        let context = try BrushRaster.context(width: image.width, height: image.height, mask: false)
        BrushRaster.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height), mask: false, context: context)
        let radius = max(12, CGFloat(min(image.width, image.height)) * 0.025)
        context.setStrokeColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.setLineWidth(max(3, radius * 0.12))
        context.strokeEllipse(in: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
        guard let result = context.makeImage() else { throw ExportError.render }
        return result
    }

    static func validateUpscale(_ image: CGImage, resolution: String) throws {
        let area = image.width * image.height
        let ratio = Double(image.width) / Double(image.height)
        guard min(image.width, image.height) >= 16, max(image.width, image.height) <= 16_384,
              area <= 67_100_000, (0.125...8).contains(ratio) else {
            throw AIImageError.transport(L10n.t("This image exceeds the supported upscale geometry."))
        }
        if resolution == "8K", area <= 2_100_000, max(image.width, image.height) < 4096 {
            throw AIImageError.transport(L10n.t("The 8K request needs a larger intermediate image."))
        }
    }

    static func selectionPath(from cutout: CGImage, canvas: CGSize) throws -> CGPath {
        let bytes = try pixels(cutout)
        var mask = [UInt8](repeating: 0, count: cutout.width * cutout.height)
        var hasTransparent = false
        for index in mask.indices {
            let alpha = bytes[index * 4 + 3]
            hasTransparent = hasTransparent || alpha < 16
            mask[index] = alpha >= 128 ? 255 : 0
        }
        guard hasTransparent, let path = try MagicWand.outline(of: mask, width: cutout.width, height: cutout.height) else {
            throw AIImageError.transport(L10n.t("The model did not return an isolated transparent object. Refine the target description and retry."))
        }
        let inputRatio = CGFloat(cutout.width) / CGFloat(cutout.height)
        guard abs(inputRatio / (canvas.width / canvas.height) - 1) < 0.02 else {
            throw AIImageError.transport(L10n.t("The returned cutout changed the canvas proportions. Retry with a more precise target."))
        }
        var transform = CGAffineTransform(scaleX: canvas.width / CGFloat(cutout.width), y: canvas.height / CGFloat(cutout.height))
        guard let scaled = path.copy(using: &transform) else { throw ExportError.render }
        return scaled
    }
}

nonisolated enum AINanoBananaScenario: String, CaseIterable, Identifiable {
    case panorama, portrait, miniature, comic
    var id: String { rawValue }
    var title: String {
        switch self {
        case .panorama: "4:1 · 叙事长卷"
        case .portrait: "9:16 · 自然人像"
        case .miniature: "3:2 · 微缩光影"
        case .comic: "4:5 · 四格叙事"
        }
    }
    var aspectRatio: String {
        switch self {
        case .panorama: "4:1"
        case .portrait: "9:16"
        case .miniature: "3:2"
        case .comic: "4:5"
        }
    }
    var subject: String {
        switch self {
        case .panorama: "沿河展开的一座古城，从郊野、桥市到城门，人物与建筑形成连续的生活叙事"
        case .portrait: "一位成年人物的日常环境肖像，保持自然表情、肤质与衣料细节"
        case .miniature: "透明玻璃容器中的微缩温室，植株、阶梯与小屋形成有尺度感的世界"
        case .comic: "一个系蓝围巾的小邮差，在四个连续场景中为迷路的鸟送回一封信"
        }
    }
    var purpose: String { self == .comic ? "四格漫画，保留可读的中文对白与一致的主角" : "可分层后期的视觉作品" }
    var direction: String {
        switch self {
        case .panorama: "4:1 横向构图，三个区域自然过渡，散点透视，细线与克制设色，避免现代物件"
        case .portrait: "9:16 竖幅，中近景，自然侧窗光，真实皮肤与织物纹理，避免磨皮和过强 HDR"
        case .miniature: "3:2 微距摄影，透明材质折射、焦散与可信的接触阴影，浅景深，保持微缩尺度"
        case .comic: "4:5 画幅，清晰的 2×2 分镜，依次表现发现、出发、遇阻、抵达；保持角色外观、配色、服装与画风一致；对白简短"
        }
    }
}
