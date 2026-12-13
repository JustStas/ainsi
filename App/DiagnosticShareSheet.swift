import SwiftUI

final class DiagnosticReport: Identifiable {
    let file: URL?

    @MainActor init(store: AnalysisDiagnostics? = nil) {
        // Each presentation owns its file. A second presentation cannot replace a pending share.
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let url = folder.appending(path: "Ainsi Diagnostics.json")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try (store ?? .shared).report().write(to: url, options: [.atomic, .completeFileProtection])
            file = url
        } catch {
            try? FileManager.default.removeItem(at: folder)
            file = nil
        }
    }

    deinit {
        if let file { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    }
}

struct DiagnosticShareSheet: View {
    let report: DiagnosticReport
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let file = report.file {
            ShareFile(url: file)
        } else {
            ContentUnavailableView {
                Label("Couldn’t prepare diagnostics", systemImage: "exclamationmark.triangle")
            } description: {
                Text("Check the free space on your iPhone and try again.")
            } actions: {
                Button("Close") { dismiss() }
            }
        }
    }

    private struct ShareFile: UIViewControllerRepresentable {
        let url: URL

        func makeUIViewController(context: Context) -> UIActivityViewController {
            UIActivityViewController(activityItems: [url], applicationActivities: nil)
        }

        func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
    }
}
