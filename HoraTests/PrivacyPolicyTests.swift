import CryptoKit
import Foundation
import Testing
@testable import Hora

@Suite("Privacy policy and manifests")
struct PrivacyPolicyTests {
    static let headings = [
        "Who we are",
        "What we collect",
        "What stays on your device",
        "What goes to Apple, if you choose",
        "Your calendar",
        "Permissions",
        "Lock Screen, widgets and private timers",
        "Keeping and deleting your data",
        "Children",
        "If you are in the EU, EEA or UK",
        "Changes to this policy",
        "Contact",
    ]

    @Test func bundledPolicyIsCompleteAndFilledIn() throws {
        let text = try #require(PrivacyPolicy.text())
        #expect(text.count > 2000)
        #expect(!text.contains("{{"), "every placeholder is substituted")
        #expect(!text.contains("[HORA_") && !text.contains("[PUBLISHER") && !text.contains("[PRIVACY"),
                "publisher and contact are set in project.yml")
        let publisher = try #require(Bundle.main.object(forInfoDictionaryKey: "HoraPublisherName") as? String)
        #expect(text.contains("published by \(publisher)"))
        let blocks = PrivacyPolicy.blocks(from: text)
        #expect(blocks.first == .title("Hora Privacy Policy"))
        let found = blocks.compactMap { if case .heading(let h) = $0 { h } else { nil } }
        #expect(found == Self.headings)
        #expect(blocks.contains { if case .bullet = $0 { true } else { false } })
    }

    @Test func placeholdersFallBackToAVisibleMarker() {
        let s = PrivacyPolicy.substitute("By {{HORA_PUBLISHER_NAME}} at {{HORA_PRIVACY_CONTACT}}.",
                                         values: ["HORA_PUBLISHER_NAME": "Example", "HORA_PRIVACY_CONTACT": " "])
        #expect(s == "By Example at [HORA_PRIVACY_CONTACT].")
    }

    @Test func parserJoinsLinesAndSplitsBlocks() {
        let md = "# T\n\nOne\ntwo\n\n## H\n- a\n- b\n\nEnd"
        #expect(PrivacyPolicy.blocks(from: md) == [.title("T"), .paragraph("One two"), .heading("H"), .bullet("a"), .bullet("b"), .paragraph("End")])
    }

    @Test func webURLIsOptional() {
        // HORA_PRIVACY_URL is empty by default; nothing else depends on it.
        if let url = PrivacyPolicy.webURL() { #expect(url.scheme?.hasPrefix("http") == true) }
    }

    /// docs/privacy-policy.html records the SHA-256 of the markdown it was made from; a
    /// mismatch means tools/make_privacy_policy.py wasn't re-run after editing the policy.
    @Test func hostedHTMLMatchesTheBundledMarkdown() throws {
        let html = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/privacy-policy.html")
        guard let page = try? String(contentsOf: html, encoding: .utf8) else { return }  // repo not reachable
        let md = try #require(PrivacyPolicy.markdown())
        let digest = SHA256.hash(data: Data(md.utf8)).map { String(format: "%02x", $0) }.joined()
        #expect(page.contains("<meta name=\"source-sha256\" content=\"\(digest)\">"),
                "regenerate docs/privacy-policy.html with python3 tools/make_privacy_policy.py")
        let publisher = try #require(Bundle.main.object(forInfoDictionaryKey: "HoraPublisherName") as? String)
        #expect(page.contains("published by \(publisher)"), "the page has project.yml's publisher name")
        #expect(!page.contains("[HORA_"))
        // site/privacy.html (the folder to host) is written by the same script, byte for byte.
        let site = html.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("site/privacy.html")
        #expect((try? String(contentsOf: site, encoding: .utf8)) == page, "re-run tools/make_privacy_policy.py")
    }

    private func manifest(at url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    private func reasons(_ m: [String: Any]) -> [String: [String]] {
        let types = m["NSPrivacyAccessedAPITypes"] as? [[String: Any]] ?? []
        return Dictionary(uniqueKeysWithValues: types.map { ($0["NSPrivacyAccessedAPIType"] as? String ?? "", $0["NSPrivacyAccessedAPITypeReasons"] as? [String] ?? []) })
    }

    @Test func appAndWidgetCarryPrivacyManifests() throws {
        let app = Bundle.main.bundleURL
        let widget = try #require(Bundle.main.builtInPlugInsURL).appendingPathComponent("HoraWidgets.appex")
        for root in [app, widget] {
            let m = try manifest(at: root.appendingPathComponent("PrivacyInfo.xcprivacy"))
            #expect(m["NSPrivacyTracking"] as? Bool == false)
            #expect((m["NSPrivacyTrackingDomains"] as? [String])?.isEmpty == true)
            #expect((m["NSPrivacyCollectedDataTypes"] as? [Any])?.isEmpty == true)
            #expect(reasons(m) == [
                "NSPrivacyAccessedAPICategoryUserDefaults": ["CA92.1"],
                "NSPrivacyAccessedAPICategoryFileTimestamp": ["C617.1"],
            ])
        }
    }

    @Test(.enabled(if: WatchLink.shipsWatchApp, "the watch app is not embedded in this build"))
    func watchAppAndComplicationsCarryPrivacyManifests() throws {
        let watch = Bundle.main.bundleURL.appendingPathComponent("Watch/HoraWatch.app")
        let complications = watch.appendingPathComponent("PlugIns/HoraWatchWidgets.appex")
        for root in [watch, complications] {
            let m = try manifest(at: root.appendingPathComponent("PrivacyInfo.xcprivacy"))
            #expect(m["NSPrivacyTracking"] as? Bool == false)
            #expect((m["NSPrivacyCollectedDataTypes"] as? [Any])?.isEmpty == true)
            // Audited: no UserDefaults, file timestamps, boot time, disk space or keyboards.
            #expect(reasons(m).isEmpty)
        }
    }
}
