import Foundation
import ImageIO
import UIKit
import Vision

/// Owns one add operation, independent of the dashboard's browsing date.
struct CaptureSession {
    private var explicitDay: String?
    private var draftDay: String?
    var note = ""
    var restaurant = ""
    var city = ""
    var website = ""
    var draftCountry: String?
    var summary = ""
    var photos: [CapturePhoto] = []
    var drafts: [FoodDraft] = []

    var pinned: Bool { explicitDay != nil || draftDay != nil }

    func destination(for browsingDay: String) -> String {
        explicitDay ?? draftDay ?? browsingDay
    }

    mutating func select(_ day: String) { explicitDay = day }

    mutating func record(_ draft: CaptureDraft) {
        // A country can be chosen before the first photo or text. It must
        // neither create an empty diary draft nor change the global default.
        if draft.isEmpty && draftDay == nil { return }
        draftDay = draft.isEmpty ? nil : draft.day
        draftCountry = draft.isEmpty ? nil : draft.country
    }

    func snapshot(for browsingDay: String, country: String, analysing: Bool) -> CaptureDraft {
        CaptureDraft(day: destination(for: browsingDay), note: note, restaurant: restaurant, city: city,
                     website: website, country: country, summary: summary, foods: drafts,
                     photoIDs: photos.map(\.id), analysing: analysing)
    }
}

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

    // A short standalone name can be handed to the manual editor. Keep
    // descriptions of a whole meal and drafts with any other input separate.
    var manualName: String? {
        let name = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !analysing, foods.isEmpty, photoIDs.isEmpty, summary.isEmpty,
              restaurant.isEmpty, city.isEmpty, website.isEmpty,
              !name.isEmpty, name.count <= 80,
              !name.contains(where: { $0.isNewline || ",;+&/".contains($0) }),
              !name.lowercased().split(whereSeparator: \.isWhitespace).contains(where: { $0 == "and" || $0 == "и" })
        else { return nil }
        return name
    }

    // A termination between writing the diary and deleting the draft must
    // not offer those entries for a second save.
    func alreadyLogged(_ entries: [Food]) -> Bool {
        Self.alreadyLogged(selectedFoodIDs, in: entries)
    }

    fileprivate var selectedFoodIDs: Set<UUID> { Set(foods.selectedDrafts.map(\.id)) }

    fileprivate static func alreadyLogged(_ selected: Set<UUID>, in entries: [Food]) -> Bool {
        !selected.isEmpty && selected.isSubset(of: Set(entries.map(\.id)))
    }
}

struct CaptureDraftSummary: Identifiable, Equatable {
    let store: CaptureDraftStore
    let day: String
    let title: String
    private let selectedFoodIDs: Set<UUID>
    var id: URL { store.directory }

    fileprivate init(store: CaptureDraftStore, draft: CaptureDraft) {
        self.store = store
        day = draft.day
        let note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        let names = draft.foods.selectedDrafts.lazy.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
        let fallbackTitle = draft.photoIDs.isEmpty ? "Meal draft" : "Photo draft"
        title = names.first { !$0.isEmpty } ?? (note.isEmpty ? fallbackTitle : note)
        selectedFoodIDs = draft.selectedFoodIDs
    }

    func alreadyLogged(_ entries: [Food]) -> Bool {
        CaptureDraft.alreadyLogged(selectedFoodIDs, in: entries)
    }
}

extension Notification.Name {
    static let ainsiMealDraftRemoved = Self("AinsiMealDraftRemoved")
}

struct CaptureDraftRemoval: Identifiable, Equatable {
    let id = UUID()
    let meal: CaptureDraftStore

    fileprivate init(meal: CaptureDraftStore) {
        self.meal = meal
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

    static func imported(_ data: Data) async -> CapturePhoto? {
        await Task.detached(priority: .userInitiated) {
            autoreleasepool { () -> CapturePhoto? in
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 2048
                ]
                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
                return CapturePhoto(image: UIImage(cgImage: thumb))
            }
        }.value
    }

    fileprivate init?(id: UUID, jpeg: Data) {
        guard let image = UIImage(data: jpeg), max(image.size.width, image.size.height) <= 2048 else { return nil }
        self.id = id
        self.jpeg = jpeg
        self.image = image
    }
}

/// One private folder per draft. Photos are immutable. Publishing the small
/// manifest last keeps interrupted updates from replacing a usable draft.
struct CaptureDraftStore: Equatable {
    let directory: URL
    private var manifest: URL { directory.appendingPathComponent("draft.json") }

    init(diaryURL: URL) {
        directory = diaryURL.deletingLastPathComponent()
            .appendingPathComponent(".\(diaryURL.lastPathComponent).draft", isDirectory: true)
    }

    private init(directory: URL) { self.directory = directory }

    private var archivePrefix: String { directory.lastPathComponent + ".saved." }
    private var removalPrefix: String { directory.lastPathComponent + ".removed." }

    /// A new meal has a stable sidecar, created only after the first save.
    func newMeal() -> Self { savedMeal(UUID()) }

    private func savedMeal(_ id: UUID) -> Self {
        Self(directory: directory.deletingLastPathComponent()
            .appendingPathComponent(archivePrefix + id.uuidString, isDirectory: true))
    }

    func ownsMealDirectory(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        // Compare the parents, which both exist. On a device /var and
        // /private/var can resolve differently for an existing meal folder
        // and the absent legacy draft, or after moving a folder for Undo.
        let candidate = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        let parent = directory.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        let name = url.lastPathComponent
        return candidate.path == parent.path && (name == directory.lastPathComponent || isSavedMealName(name))
    }

    func stageMealRemoval(_ meal: Self) throws -> CaptureDraftRemoval? {
        let removal = CaptureDraftRemoval(meal: meal)
        let staged = try removalDirectory(removal)
        // A same-directory move preserves the manifest, photographs and file protection.
        do {
            try FileManager.default.moveItem(at: meal.directory, to: staged)
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            // Today may be showing the old row after a discard or a cloud deletion.
            // Keep any previous Undo intact and invalidate the stale editor.
            guard try !meal.hasDraftManifest() else { throw error }
            meal.notifyRemoval()
            return nil
        }
        meal.notifyRemoval()
        meal.notifyChange()
        return removal
    }

    func undoMealRemoval(_ removal: CaptureDraftRemoval) throws {
        let staged = try removalDirectory(removal)
        // Do not overwrite a draft created by another device during the Undo window.
        try FileManager.default.moveItem(at: staged, to: removal.meal.directory)
        removal.meal.notifyChange()
    }

    func finishMealRemoval(_ removal: CaptureDraftRemoval) throws {
        try removeStagedMeal(at: removalDirectory(removal))
    }

    func clearInterruptedMealRemovals(except active: CaptureDraftRemoval? = nil) throws {
        let parent = directory.deletingLastPathComponent()
        let files: [URL]
        do { files = try FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: []) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return }
        for file in files {
            let name = file.lastPathComponent
            guard name.hasPrefix(removalPrefix),
                  let id = UUID(uuidString: String(name.dropFirst(removalPrefix.count))),
                  name == removalPrefix + id.uuidString, id != active?.id else { continue }
            try removeStagedMeal(at: file)
        }
    }

    private func removalDirectory(_ removal: CaptureDraftRemoval) throws -> URL {
        guard ownsMealDirectory(removal.meal.directory) else { throw CocoaError(.fileWriteInvalidFileName) }
        return directory.deletingLastPathComponent()
            .appendingPathComponent(removalPrefix + removal.id.uuidString, isDirectory: true)
    }

    private func removeStagedMeal(at path: URL) throws {
        do { try FileManager.default.removeItem(at: path) }
        catch let error as CocoaError where error.code == .fileNoSuchFile {}
    }

    func mealSummaries() throws -> [CaptureDraftSummary] {
        let stores = [self] + (try savedDirectories()).map { Self(directory: $0) }
        // A failed read must leave that draft untouched and let the others appear.
        return stores.compactMap { store -> (summary: CaptureDraftSummary, modified: Date)? in
            guard let draft = try? store.readDraft() else { return nil }
            let modified = (try? store.manifest.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return (CaptureDraftSummary(store: store, draft: draft), modified ?? .distantPast)
        }.sorted {
            if $0.modified != $1.modified { return $0.modified > $1.modified }
            return $0.summary.id.path < $1.summary.id.path
        }.map(\.summary)
    }

    private func isSavedMealName(_ name: String) -> Bool {
        name.hasPrefix(archivePrefix) && UUID(uuidString: String(name.dropFirst(archivePrefix.count))) != nil
    }

    private func savedDirectories(including keys: [URLResourceKey] = []) throws -> [URL] {
        do {
            let urls = try FileManager.default.contentsOfDirectory(at: directory.deletingLastPathComponent(),
                                                                   includingPropertiesForKeys: keys)
            return urls.filter { isSavedMealName($0.lastPathComponent) }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
    }

    /// Preserve even unreadable data without decoding or copying a single photo.
    @discardableResult
    func park() throws -> Self {
        let saved = newMeal()
        try FileManager.default.moveItem(at: directory, to: saved.directory)
        notifyChange()
        return saved
    }

    func parked() throws -> [Self] {
        try savedDirectories(including: [.creationDateKey]).sorted {
            let lhs = try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate
            let rhs = try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate
            return (lhs ?? .distantPast) > (rhs ?? .distantPast)
        }.map { Self(directory: $0) }
    }

    func restore(_ saved: Self) throws {
        guard saved.directory.lastPathComponent.hasPrefix(archivePrefix),
              saved.directory.deletingLastPathComponent() == directory.deletingLastPathComponent()
        else { throw CocoaError(.fileReadInvalidFileName) }
        // moveItem refuses to overwrite another active draft.
        try FileManager.default.moveItem(at: saved.directory, to: directory)
        notifyChange()
    }

    func label(for code: String) throws -> Self {
        guard let gtin = BarcodeCode.validated(code) else { throw CocoaError(.fileWriteInvalidFileName) }
        return Self(directory: directory.deletingLastPathComponent()
            .appendingPathComponent(directory.lastPathComponent + ".label." + gtin, isDirectory: true))
    }

    func load() throws -> CaptureDraft? {
        let draft = try readDraft()
        if draft == nil {
            // A first save may have been interrupted before publication.
            try clear()
        }
        return draft
    }

    func consumeManualDraft(matching source: CaptureDraft, saved: [Food]) throws -> Bool {
        // The user may have entered a different food or a cloud edit may
        // have replaced the source while the manual editor was open.
        guard let name = source.manualName,
              saved.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }),
              try readDraft() == source else { return false }
        try clear()
        return true
    }

    func hasDraftManifest() throws -> Bool {
        try read(manifest) != nil
    }

    private func readDraft() throws -> CaptureDraft? {
        guard let data = try read(manifest) else { return nil }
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
        try write(draft, photos: photos)
        notifyChange()
    }

    private func notifyRemoval() {
        NotificationCenter.default.post(name: .ainsiMealDraftRemoved, object: directory)
    }

    private func notifyChange() {
        NotificationCenter.default.post(name: .init("AinsiSidecarChanged"), object: directory)
    }

    private func write(_ draft: CaptureDraft, photos: [CapturePhoto]) throws {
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
            notifyChange()
        } catch let error as CocoaError where error.code == .fileNoSuchFile {}
    }

    /// Explicit discard also dismisses a stale row if the files are already gone.
    /// Keep this separate from load(), which cleans up unpublished directories.
    func discardMeal() throws {
        try clear()
        notifyRemoval()
    }

    // Build 49 requires an array, even when there are no attachments.
    // Ignore legacy JPEG data on decode. It must never reach local storage.
    private struct CloudDraft: Codable {
        var draft: CaptureDraft
        let photos: [String] = []
        enum CodingKeys: String, CodingKey { case draft, photos }
        init(_ draft: CaptureDraft) { self.draft = draft }
        init(from decoder: Decoder) throws {
            draft = try decoder.container(keyedBy: CodingKeys.self).decode(CaptureDraft.self, forKey: .draft)
        }
    }

    private static func portable(_ draft: CaptureDraft) throws -> Data? {
        var copy = draft
        copy.photoIDs = []
        copy.analysing = false
        guard !copy.isEmpty else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(CloudDraft(copy))
    }

    static func removingCloudPhotos(_ data: Data) throws -> Data? {
        let incoming = try JSONDecoder().decode(CloudDraft.self, from: data)
        return try portable(incoming.draft)
    }

    // Only the known suffixes can ever be used to address a file next to the diary.
    private func destination(_ key: String) throws -> Self {
        if key == "current" { return self }
        if key.hasPrefix("saved."), let id = UUID(uuidString: String(key.dropFirst(6))),
           key == "saved." + id.uuidString {
            return savedMeal(id)
        }
        let code = String(key.dropFirst(6))
        guard key.hasPrefix("label."), BarcodeCode.validated(code) == code else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        return try label(for: code)
    }

    func cloudEntries() throws -> [String: Data] {
        let names: [String]
        do { names = try FileManager.default.contentsOfDirectory(atPath: directory.deletingLastPathComponent().path) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [:] }
        let prefix = directory.lastPathComponent + "."
        var entries = [String: Data]()
        for name in names where name == directory.lastPathComponent || name.hasPrefix(prefix + "saved.") || name.hasPrefix(prefix + "label.") {
            let key = name == directory.lastPathComponent ? "current" : String(name.dropFirst(prefix.count))
            let store = try destination(key)
            guard let manifest = try store.read(store.manifest) else { continue }
            let draft = try JSONDecoder().decode(CaptureDraft.self, from: manifest)
            try validate(draft)
            entries[key] = try Self.portable(draft)
        }
        return entries
    }

    func applyCloudEntries(_ entries: [String: Data]) throws {
        let existing = try cloudEntries()
        guard existing != entries else { return }
        // Check all manifests before replacing any local draft. Keep the source
        // photos on this phone when a peer edits the same recognised meal.
        let updates = try entries.compactMap { key, bytes -> (Self, CaptureDraft, Bool)? in
            guard existing[key] != bytes else { return nil }
            let target = try destination(key)
            var incoming = try JSONDecoder().decode(CloudDraft.self, from: bytes).draft
            incoming.photoIDs = []
            incoming.analysing = false
            try validate(incoming)
            guard let prior = try target.read(target.manifest) else { return (target, incoming, false) }
            let local = try JSONDecoder().decode(CaptureDraft.self, from: prior)
            guard !local.photoIDs.isEmpty else { return (target, incoming, false) }
            let matchingFood = !Set(local.foods.map(\.id)).isDisjoint(with: incoming.foods.map(\.id))
            let matchingText = !local.note.isEmpty && local.note == incoming.note && local.day == incoming.day
            // An explicit saved UUID identifies the meal even after a peer changes its title or day.
            if key.hasPrefix("saved.") || matchingFood || matchingText {
                incoming.photoIDs = local.photoIDs
                return (target, incoming, false)
            }
            return (target, incoming, true)
        }
        for (target, draft, parkLocal) in updates {
            if parkLocal {
                // An unrelated remote draft cannot borrow or destroy these photos.
                try FileManager.default.moveItem(at: target.directory, to: newMeal().directory)
                notifyChange()
            }
            if draft.photoIDs.isEmpty {
                try target.write(draft, photos: [])
            } else {
                try JSONEncoder().encode(draft).write(to: target.manifest, options: [.atomic, .completeFileProtection])
            }
        }
        for key in existing.keys where entries[key] == nil {
            let target = try destination(key)
            try FileManager.default.removeItem(at: target.directory)
            if ownsMealDirectory(target.directory) { target.notifyRemoval() }
        }
        NotificationCenter.default.post(name: .init("AinsiDraftsImported"), object: directory)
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

/// Best-effort trimming for English Deliveroo order screenshots. Works on the
/// upright export for the request only. The user's local draft is unchanged.
enum ReceiptPrivacy {
    struct Line {
        let text: String
        let box: CGRect // Normalised coordinates, origin at top left.
    }

    static func bounds(in lines: [Line]) -> CGRect? {
        func matches(_ pattern: String) -> [Line] {
            lines.filter { $0.text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        }
        let headers = matches(#"^order\s*#\s*\d+$"#)
        let dates = matches(#"^delivered\s+\d{1,2}\s+[a-z]+\s+\d{4}$"#)
        let orders = matches(#"^your order\s*\([1-9]\d* items?\)$"#)
        let service = matches("^service fee$")
        let delivery = matches("^delivery fee$")
        guard headers.count == 1, dates.count == 1, orders.count == 1,
              service.count <= 1, delivery.count <= 1,
              let fee = (service + delivery).min(by: { $0.box.minY < $1.box.minY })?.box else { return nil }

        let header = headers[0].box
        let date = dates[0].box
        let order = orders[0].box
        // Leave space for glyphs that extend beyond the detected text boxes.
        let top = header.maxY + header.height / 2
        let bottom = fee.minY - fee.height / 2
        guard 0 < top, top < date.minY, date.maxY < order.minY, order.maxY < bottom, bottom < 1,
              lines.contains(where: { // Merchant name above and aligned with the date.
                  $0.box.minY > top && $0.box.maxY <= date.minY
                    && $0.box.minX <= date.minX + 0.05 && $0.box.maxX > date.minX
                    && $0.text.rangeOfCharacter(from: .letters) != nil
              }),
              lines.contains(where: { // Food text between heading and fees.
                  $0.box.minY > order.maxY && $0.box.maxY < bottom && $0.text.rangeOfCharacter(from: .letters) != nil
              }),
              !lines.contains(where: { $0.box.minY < bottom && $0.box.maxY > bottom }) else { return nil }
        return CGRect(x: 0, y: top, width: 1, height: bottom - top)
    }

    static func prepare(_ data: Data) async -> Data {
        await Task.detached(priority: .userInitiated) {
            autoreleasepool { trimmedJPEG(data) ?? data }
        }.value
    }

    private static func trimmedJPEG(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.height > image.width, image.height <= 2048 else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        do { try VNImageRequestHandler(cgImage: image, options: [:]).perform([request]) }
        catch { return nil }
        let lines = (request.results ?? []).compactMap { observation -> Line? in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            var box = observation.boundingBox
            box.origin.y = 1 - box.maxY
            return Line(text: text.trimmingCharacters(in: .whitespacesAndNewlines), box: box)
        }
        guard let rect = bounds(in: lines) else { return nil }
        let pixels = rect.applying(CGAffineTransform(scaleX: CGFloat(image.width), y: CGFloat(image.height)))
        let output = NSMutableData()
        guard let crop = image.cropping(to: pixels.integral),
              let destination = CGImageDestinationCreateWithData(output, "public.jpeg" as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, crop, [kCGImageDestinationLossyCompressionQuality: 0.94] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
