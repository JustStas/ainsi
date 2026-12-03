import Foundation
import ImageIO
import UIKit
import Vision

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
        let selected = foods.selectedDrafts
        return !selected.isEmpty && selected.allSatisfy { ids.contains($0.id) }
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
