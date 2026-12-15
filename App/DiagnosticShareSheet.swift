import SwiftUI

// Each presentation owns its file. A second presentation cannot replace a pending share.
final class ShareAttachment: Identifiable {
    let url: URL

    init(filename: String, data: Data) throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        url = folder.appending(component: filename)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    deinit { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
}

struct ShareFile: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

final class DiagnosticReport: Identifiable {
    private let attachment: ShareAttachment?
    var file: URL? { attachment?.url }

    @MainActor init(store: AnalysisDiagnostics? = nil) {
        attachment = try? ShareAttachment(filename: "Ainsi Diagnostics.json", data: (store ?? .shared).report())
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
}
