import SwiftUI

/// These acknowledgments unlock the diary. AnalysisConsent independently governs uploads.
struct BeforeYouStart: View {
    @Environment(\.ainsiTheme) private var theme
    @State private var readPolicy = false
    @State private var understandsEstimates = false
    @State private var document: Notice?
    let onContinue: () -> Void

    private var ready: Bool { readPolicy && understandsEstimates }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Image(AppIconChoice.current.previewName)
                        .resizable().frame(width: 40, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .accessibilityHidden(true)
                    Text("Before you start").font(.title.bold())
                        .foregroundStyle(theme.ink)
                        .accessibilityAddTraits(.isHeader)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Your data").font(.headline).foregroundStyle(theme.ink)
                    Text("Your diary is saved on your iPhone and syncs with your private iCloud when available. The developer has no server that receives your diary or photos.")
                    Text("AI analysis is optional. Sending meal details or photos to OpenAI requires separate permission.")
                    open(.privacy)
                    Divider()
                    acknowledgment("I’ve read the Ainsi Privacy Policy.", checked: $readPolicy, id: "privacy")
                }
                .panel()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Using your numbers").font(.headline).foregroundStyle(theme.ink)
                    Text("Targets, food estimates, scores and forecasts can be wrong. AI can also misidentify foods or portions. Check results before saving.")
                    open(.calculations)
                    Divider()
                    acknowledgment("I understand that all calculations in Ainsi are estimates. Nothing in the app replaces medical advice.", checked: $understandsEstimates, id: "estimates")
                }
                .panel()
                Text("Consult a healthcare professional before making medical decisions.")
                    .font(.footnote)
            }
            .font(.subheadline)
            .foregroundStyle(theme.muted)
            .frame(maxWidth: 520, alignment: .leading)
            .padding(.horizontal, 18).padding(.vertical, 14)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SetupAction(title: ready ? "Continue" : "Check both boxes to continue") {
                guard ready else { return }
                onContinue()
            }
            .disabled(!ready)
            .accessibilityIdentifier("onboarding.continue")
        }
        .background(theme.bg.ignoresSafeArea())
        .sheet(item: $document) { NoticeReader(notice: $0) }
    }

    private func open(_ notice: Notice) -> some View {
        Button { document = notice } label: {
            Label(notice.title, systemImage: "doc.text")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.accent)
        .accessibilityIdentifier("onboarding." + notice.rawValue)
    }

    private func acknowledgment(_ text: String, checked: Binding<Bool>, id: String) -> some View {
        Button { checked.wrappedValue.toggle() } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: checked.wrappedValue ? "checkmark.square.fill" : "square")
                    .font(.title2).foregroundStyle(theme.accent).accessibilityHidden(true)
                Text(text).font(.body.weight(.medium)).foregroundStyle(theme.ink)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(checked.wrappedValue ? "Checked" : "Unchecked")
        .accessibilityAddTraits(checked.wrappedValue ? .isSelected : [])
        .accessibilityIdentifier("onboarding.check." + id)
    }
}

private enum Notice: String, Identifiable {
    case privacy = "privacyPolicy", calculations
    var id: Self { self }
    var title: String { self == .privacy ? "Privacy Policy" : "How Ainsi calculates" }
    var url: URL { self == .privacy ? .ainsiPrivacyPolicy : .ainsiCalculations }
}

/// Both documents are bundled from the same Markdown files published on GitHub.
private struct NoticeReader: View {
    let notice: Notice
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ainsiTheme) private var theme
    @State private var lines: [String] = []
    @State private var failed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                ScrollViewReader { reader in
                    LazyVStack(alignment: .leading, spacing: 14) {
                        Link(destination: notice.url) {
                            Label("View on GitHub", systemImage: "arrow.up.right.square")
                                .frame(minHeight: 44)
                        }
                        .accessibilityIdentifier("onboarding.github")
                        if failed { Text("Couldn’t load this copy. Use the GitHub link to read the document.") }
                        ForEach(lines.indices, id: \.self) { index in
                            paragraph(lines[index]).id(index)
                        }
                    }
                    .padding(.horizontal, 20).padding(.bottom, 30)
                    .textSelection(.enabled)
                    .environment(\.openURL, OpenURLAction { url in
                        guard let fragment = url.fragment, url.path == notice.url.path,
                              let index = lines.firstIndex(where: { line in
                                  guard line.hasPrefix("##") else { return false }
                                  let slug = line.lowercased().filter { $0.isLetter || $0 == " " }
                                      .split(separator: " ").joined(separator: "-")
                                  return slug == fragment
                              }) else { return .systemAction }
                        reader.scrollTo(index, anchor: .top)
                        return .handled
                    })
                }
            }
            .background(theme.bg.ignoresSafeArea())
            .foregroundStyle(theme.ink)
            .tint(theme.accent)
            .navigationTitle(notice.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("onboarding.closeDocument")
                }
            }
        }
        .task {
            let file = notice.url.deletingPathExtension().lastPathComponent
            guard let path = Bundle.main.url(forResource: file, withExtension: "md"),
                  let source = try? String(contentsOf: path, encoding: .utf8) else { failed = true; return }
            lines = source.split(whereSeparator: \.isNewline).map(String.init)
                .filter { !$0.hasPrefix("| ---") && !$0.hasPrefix("# ") }
        }
    }

    @ViewBuilder private func paragraph(_ line: String) -> some View {
        if line.hasPrefix("##") {
            Text(line.drop(while: { $0 == "#" || $0 == " " }))
                .font(line.hasPrefix("###") ? .headline : .title2.bold())
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 8)
        } else {
            let text = line.hasPrefix("|") ? line.split(separator: "|").map {
                $0.trimmingCharacters(in: .whitespaces)
            }.joined(separator: " · ") : line.hasPrefix("- ") ? "• " + line.dropFirst(2) : line
            let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnly)
            let styled = try? AttributedString(markdown: text, options: options, baseURL: notice.url)
            Text(styled ?? AttributedString(text))
        }
    }
}
