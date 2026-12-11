import Foundation

/// The model's image order and semantic names form one contract; never guess labels from prose.
nonisolated enum AISemanticLayers {
    /// Accept complete manifests and per-image JSON blocks without guessing from prose.
    static func names(from text: String) -> [String] {
        guard text.utf8.count <= 65_536 else { return [] }
        func decode(_ value: Any) -> [String]? {
            if let list = value as? [String] { return list }
            if let list = value as? [[String: Any]] {
                let names = list.compactMap { $0["name"] as? String ?? $0["label"] as? String }
                return names.count == list.count ? names : nil
            }
            if let object = value as? [String: Any] {
                for key in ["layers", "objects", "masks", "names"] {
                    if let list = object[key], let names = decode(list) { return names }
                }
                if let name = object["name"] as? String { return [name] }
            }
            return nil
        }
        // Scan balanced JSON containers; braces inside quoted names are harmless.
        var start: String.Index?, stack: [Character] = [], quoted = false, escaped = false
        var names: [String] = []
        for i in text.indices {
            let c = text[i]
            if quoted {
                if escaped { escaped = false }
                else if c == "\\" { escaped = true }
                else if c == "\"" { quoted = false }
                continue
            }
            if c == "\"", start != nil { quoted = true; continue }
            if c == "{" || c == "[" {
                if stack.isEmpty { start = i }
                stack.append(c)
            } else if c == "}" || c == "]", let opening = stack.last {
                guard (opening == "{" && c == "}") || (opening == "[" && c == "]") else { return [] }
                stack.removeLast()
                if stack.isEmpty, let begin = start {
                    if let data = String(text[begin...i]).data(using: .utf8),
                       let json = try? JSONSerialization.jsonObject(with: data),
                       let parsed = decode(json) { names.append(contentsOf: parsed) }
                    start = nil
                }
            }
        }
        return (1...15).contains(names.count) ? names : []
    }

    /// Names are optional metadata. A count mismatch cannot safely map labels to masks.
    static func resolvedNames(_ names: [String], count: Int) -> [String] {
        guard (1...15).contains(count) else { return [] }
        return (0..<count).map { index in
            if names.count == count,
               let name = try? validatedNames([names[index]], count: 1).first { return name }
            return "AI · \(index + 1)"
        }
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
