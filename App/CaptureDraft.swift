import Foundation
import UIKit

/// Local state of the Add tab. Incomplete editor fields are meaningful even
/// before they can be converted to diary entries.
struct CaptureDraft: Codable, Equatable {
    var day: String
    var note = ""
    var restaurant = ""
    var city = ""
    var website = ""
    var country = "GB"
    var summary = ""
    var foods: [FoodDraft] = []
    var photoIDs: [UUID] = []
    var analysing = false

    var isEmpty: Bool {
        note.isEmpty && restaurant.isEmpty && city.isEmpty && website.isEmpty && foods.isEmpty && photoIDs.isEmpty
    }

    // A termination between writing the diary and deleting the draft must
    // not offer those entries for a second save.
    func alreadyLogged(_ entries: [Food]) -> Bool {
        let ids = Set(entries.map(\.id))
        return !foods.isEmpty && foods.allSatisfy { ids.contains($0.id) }
    }
}

struct CapturePhoto: Identifiable {
    let id: UUID
    let image: UIImage
    let jpeg: Data

    init(image: UIImage) {
        // Render only pixels. Use the same size-limited export for local
        // recovery and analysis so neither receives source GPS or EXIF data.
        let scale = min(image.scale, 2048 / max(image.size.width, image.size.height))
        let size = CGSize(width: max(1, (image.size.width * scale).rounded()),
                          height: max(1, (image.size.height * scale).rounded()))
        let rect = CGRect(origin: .zero, size: size)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        id = UUID()
        jpeg = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.86) {
            UIColor.white.setFill()
            $0.fill(rect)
            image.draw(in: rect)
        }
        self.image = UIImage(data: jpeg) ?? image
    }

    fileprivate init?(id: UUID, jpeg: Data) {
        guard let image = UIImage(data: jpeg), max(image.size.width, image.size.height) <= 2048 else { return nil }
        self.id = id
        self.jpeg = jpeg
        self.image = image
    }
}

/// One private folder per diary. Photos are immutable. Publishing the small
/// manifest last keeps interrupted updates from replacing a usable draft.
struct CaptureDraftStore {
    let directory: URL
    private var manifest: URL { directory.appendingPathComponent("draft.json") }

    init(diaryURL: URL) {
        directory = diaryURL.deletingLastPathComponent()
            .appendingPathComponent(".\(diaryURL.lastPathComponent).draft", isDirectory: true)
    }

    func load() throws -> CaptureDraft? {
        guard let data = try read(manifest) else {
            // A first save may have been interrupted before publication.
            try clear()
            return nil
        }
        let draft = try JSONDecoder().decode(CaptureDraft.self, from: data)
        try validate(draft)
        return draft
    }

    func photos(for draft: CaptureDraft) throws -> [CapturePhoto] {
        try draft.photoIDs.compactMap { id in
            guard let data = try read(photoFile(id)) else { return nil }
            return CapturePhoto(id: id, jpeg: data)
        }
    }

    func save(_ draft: CaptureDraft, photos: [CapturePhoto]) throws {
        try validate(draft)
        guard photos.map(\.id) == draft.photoIDs else { throw CocoaError(.fileWriteUnknown) }
        let data = try JSONEncoder().encode(draft)
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true,
                                  attributes: [.protectionKey: FileProtectionType.complete])
        // Exclude the parent before writing any content, including atomic
        // replacements and temporary files.
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        for photo in photos {
            let path = photoFile(photo.id)
            if !files.fileExists(atPath: path.path) {
                try photo.jpeg.write(to: path, options: [.atomic, .completeFileProtection])
            }
        }
        try data.write(to: manifest, options: [.atomic, .completeFileProtection])
        let current = Set(draft.photoIDs.map { photoFile($0).lastPathComponent })
        for file in try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            where file.pathExtension == "jpg" && !current.contains(file.lastPathComponent) {
            try files.removeItem(at: file)
        }
    }

    func clear() throws {
        do {
            try FileManager.default.removeItem(at: directory)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {}
    }

    private func validate(_ draft: CaptureDraft) throws {
        guard draft.day.count == 10, Day.key(Day.date(draft.day)) == draft.day, !draft.isEmpty,
              draft.photoIDs.count <= Analyzer.maximumImages,
              Set(draft.photoIDs).count == draft.photoIDs.count,
              Set(draft.foods.map(\.id)).count == draft.foods.count else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    private func read(_ url: URL) throws -> Data? {
        do { return try Data(contentsOf: url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }

    private func photoFile(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString + ".jpg")
    }
}
