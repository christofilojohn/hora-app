import Foundation

/// The privacy policy, read from the bundled `privacy-policy.md` (its one source,
/// `docs/privacy-policy.md`). Publisher and contact come from Info.plist, which gets them
/// from the `HORA_PUBLISHER_NAME` / `HORA_PRIVACY_CONTACT` build settings in project.yml.
nonisolated enum PrivacyPolicy {
    static let resourceName = "privacy-policy"

    /// `{{TOKEN}}` in the markdown → Info.plist key.
    static let placeholders: [(token: String, infoKey: String)] = [
        ("HORA_PUBLISHER_NAME", "HoraPublisherName"),
        ("HORA_PRIVACY_CONTACT", "HoraPrivacyContact"),
    ]

    enum Block: Equatable, Hashable {
        case title(String)
        case heading(String)
        case paragraph(String)
        case bullet(String)
    }

    static func markdown(bundle: Bundle = .main) -> String? {
        guard let url = bundle.url(forResource: resourceName, withExtension: "md") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    /// The policy with its placeholders filled from `bundle`'s Info.plist. A missing or empty
    /// value stays visibly marked as `[TOKEN]`.
    static func text(bundle: Bundle = .main) -> String? {
        guard let raw = markdown(bundle: bundle) else { return nil }
        var values: [String: String] = [:]
        for p in placeholders {
            values[p.token] = bundle.object(forInfoDictionaryKey: p.infoKey) as? String
        }
        return substitute(raw, values: values)
    }

    static func substitute(_ text: String, values: [String: String]) -> String {
        var out = text
        for p in placeholders {
            let value = values[p.token]?.trimmingCharacters(in: .whitespaces) ?? ""
            out = out.replacingOccurrences(of: "{{\(p.token)}}", with: value.isEmpty ? "[\(p.token)]" : value)
        }
        return out
    }

    /// The hosted copy (`HORA_PRIVACY_URL`), when one is set.
    static func webURL(bundle: Bundle = .main) -> URL? {
        guard let s = (bundle.object(forInfoDictionaryKey: "HoraPrivacyURL") as? String)?
            .trimmingCharacters(in: .whitespaces), !s.isEmpty,
              let url = URL(string: s), url.scheme == "https" || url.scheme == "http" else { return nil }
        return url
    }

    /// The small markdown subset the policy uses: `#`, `##`, `- ` bullets and paragraphs
    /// (consecutive lines join). Inline markup (`**bold**`) is left for the view.
    static func blocks(from markdown: String) -> [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: " "))) }
            paragraph = []
        }
        for raw in markdown.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flush()
            } else if line.hasPrefix("## ") {
                flush()
                blocks.append(.heading(String(line.dropFirst(3))))
            } else if line.hasPrefix("# ") {
                flush()
                blocks.append(.title(String(line.dropFirst(2))))
            } else if line.hasPrefix("- ") {
                flush()
                blocks.append(.bullet(String(line.dropFirst(2))))
            } else if case .bullet(let text) = blocks.last, paragraph.isEmpty, raw.hasPrefix("  ") {
                blocks[blocks.count - 1] = .bullet(text + " " + line)
            } else {
                paragraph.append(line)
            }
        }
        flush()
        return blocks
    }
}
