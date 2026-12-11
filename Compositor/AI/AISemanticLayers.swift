import Foundation

/// The model's image order and semantic names form one contract; never guess labels from prose.
nonisolated enum AISemanticLayers {
    private struct Manifest: Decodable {
        struct Layer: Decodable { let name: String }
        let layers: [Layer]
    }

    static func names(from text: String) -> [String] {
        guard text.utf8.count <= 65_536, let start = text.firstIndex(of: "{"),
              let end = text.lastIndex(of: "}"), start <= end,
              let data = String(text[start...end]).data(using: .utf8),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
              (1...15).contains(manifest.layers.count) else { return [] }
        return manifest.layers.map(\.name)
    }

    static func validatedNames(_ names: [String], count: Int) throws -> [String] {
        let values = names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let generic = #"^(background|foreground|layer|object|背景|前景|图层|物体|对象)[\s_\-]*[0-9０-９]*$"#
        guard (1...15).contains(count), values.count == count,
              values.allSatisfy({ !$0.isEmpty && $0.count <= 120
                  && $0.rangeOfCharacter(from: .controlCharacters) == nil
                  && $0.range(of: generic, options: [.regularExpression, .caseInsensitive]) == nil }) else {
            throw AIImageError.transport(L10n.t("Semantic decomposition needs a specific object name for each returned image. Try again or describe the objects to separate."))
        }
        return values
    }
}
