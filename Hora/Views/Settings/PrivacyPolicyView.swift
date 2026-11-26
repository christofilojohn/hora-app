import SwiftUI

/// Settings → Privacy Policy: the bundled policy, rendered natively.
struct PrivacyPolicyView: View {
    private let blocks: [PrivacyPolicy.Block] = PrivacyPolicy.text().map(PrivacyPolicy.blocks(from:)) ?? []
    private let webURL = PrivacyPolicy.webURL()
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    view(for: block)
                }
                if let webURL {
                    Button {
                        openURL(webURL)
                    } label: {
                        Label("Open on the web", systemImage: "safari")
                    }
                    .padding(.top, 8)
                    .accessibilityIdentifier("privacy.web")
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .readableWidth(700)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Privacy Policy")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("privacyPolicy")
    }

    @ViewBuilder
    private func view(for block: PrivacyPolicy.Block) -> some View {
        switch block {
        case .title(let text):
            Text(text)
                .font(.title.bold())
                .accessibilityAddTraits(.isHeader)
        case .heading(let text):
            Text(text)
                .font(.title3.bold())
                .padding(.top, 10)
                .accessibilityAddTraits(.isHeader)
        case .paragraph(let text):
            Text(Self.inline(text))
                .fixedSize(horizontal: false, vertical: true)
        case .bullet(let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•").foregroundStyle(.secondary).accessibilityHidden(true)
                Text(Self.inline(text))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}
