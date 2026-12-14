import AppIntents
import Foundation
import WidgetKit

enum HomeWidgetKind: String, CaseIterable {
    case today = "AinsiToday"
    case dots = "AinsiThreeDots"
    case left = "AinsiLeftToday"
    case fluids = "AinsiFluids"
    case weight = "AinsiWeight"
    case quickLog = "AinsiQuickLog"

    var isMedium: Bool { self == .today || self == .dots }
}

// Only navigate. Changes to the diary always require an in-app action or an authenticated intent.
enum WidgetDestination: String, CaseIterable {
    case today, photo, scan, water, weight, progress

    var url: URL { URL(string: "ainsi://widget/" + rawValue)! }

    init?(url: URL) {
        guard let match = Self.allCases.first(where: { $0.url.absoluteString == url.absoluteString }) else { return nil }
        self = match
    }
}

enum WidgetButtonCount: String, AppEnum {
    case zero, one, two, three

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Number of buttons"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .zero: "None", .one: "One", .two: "Two", .three: "Three"
    ]
}

enum WidgetButtonAction: String, AppEnum {
    case photo, scan, glass, water, weight, progress

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Button action"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .photo: "Take a photo", .scan: "Scan barcode", .glass: "Add 250 mL of water",
        .water: "Choose water amount", .weight: "Log weight", .progress: "View progress"
    ]

    var destination: WidgetDestination? {
        switch self {
        case .photo: .photo
        case .scan: .scan
        case .glass: nil // The authenticated button is the only action that writes to the diary.
        case .water: .water
        case .weight: .weight
        case .progress: .progress
        }
    }

    var symbol: String {
        switch self {
        case .photo: "camera.fill"
        case .scan: "barcode.viewfinder"
        case .glass, .water: "drop.fill"
        case .weight: "scalemass.fill"
        case .progress: "chart.xyaxis.line"
        }
    }

    var label: String {
        switch self {
        case .photo: "Photo"
        case .scan: "Scan"
        case .glass: "+250 mL"
        case .water: "Water"
        case .weight: "Weight"
        case .progress: "Progress"
        }
    }
}

struct WidgetButtonsIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Widget buttons"

    @Parameter(title: "Buttons", default: .two) var count: WidgetButtonCount
    @Parameter(title: "First button", default: .photo) var first: WidgetButtonAction
    @Parameter(title: "Second button", default: .scan) var second: WidgetButtonAction
    @Parameter(title: "Third button", default: .weight) var third: WidgetButtonAction

    static var parameterSummary: some ParameterSummary {
        Switch(\.$count) {
            Case(.zero) { Summary { \.$count } }
            Case(.one) {
                Summary {
                    \.$count
                    \.$first
                }
            }
            Case(.three) {
                Summary {
                    \.$count
                    \.$first
                    \.$second
                    \.$third
                }
            }
            DefaultCase {
                Summary {
                    \.$count
                    \.$first
                    \.$second
                }
            }
        }
    }

    var buttons: [WidgetButtonAction] {
        switch count {
        case .zero: []
        case .one: [first]
        case .two: [first, second]
        case .three: [first, second, third]
        }
    }
}

struct AddWidgetWaterIntent: AppIntent {
    static let title: LocalizedStringResource = "Log 250 mL of water"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    #if compiler(>=6.4)
    @available(iOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }
    #endif

    @MainActor func perform() async throws -> some IntentResult {
        #if WIDGET_EXTENSION
        // Before execution targeting, iOS can dispatch the tap in the widget process.
        guard let inbox = WidgetWaterInbox.shared else { throw CocoaError(.fileNoSuchFile) }
        try inbox.save(WidgetWaterTap(date: .now))
        #else
        guard Diary.live.saveWater(ml: WidgetWaterTap.volume, day: Day.key(.now)) else {
            throw CocoaError(.fileWriteUnknown)
        }
        #endif
        WidgetCenter.shared.reloadTimelines(ofKind: HomeWidgetKind.fluids.rawValue)
        return .result()
    }
}

struct WidgetWaterTap: Codable {
    static let volume = 250
    let id: UUID
    let date: Date
    let day: String

    init(date: Date) {
        id = UUID()
        self.date = date
        day = AinsiDaySnapshot.key(date)
    }
}

// One atomic file per tap. The extension never edits the diary or overwrites a concurrent tap.
struct WidgetWaterInbox {
    let directory: URL

    static var shared: Self? {
        AinsiWidgetStore.container.map { Self(directory: $0.appendingPathComponent("Water", isDirectory: true)) }
    }

    private func file(_ tap: WidgetWaterTap) -> URL { directory.appendingPathComponent(tap.id.uuidString) }

    func save(_ tap: WidgetWaterTap) throws {
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        try JSONEncoder().encode(tap).write(to: file(tap), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    var pending: [WidgetWaterTap] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { url -> WidgetWaterTap? in
            guard let id = UUID(uuidString: url.lastPathComponent),
                  let data = try? Data(contentsOf: url),
                  let tap = try? JSONDecoder().decode(WidgetWaterTap.self, from: data),
                  tap.id == id else { return nil }
            return tap
        }.sorted { $0.date < $1.date }
    }

    func remove(_ taps: [WidgetWaterTap]) {
        for tap in taps { try? FileManager.default.removeItem(at: file(tap)) }
    }

    func preview(_ snapshot: AinsiDaySnapshot) -> AinsiDaySnapshot {
        var result = snapshot
        for tap in pending where tap.day == result.day && result.waterIDs?.contains(tap.id) != true {
            result.water = (result.water ?? 0) + Double(WidgetWaterTap.volume)
            result.fluids = (result.fluids ?? 0) + Double(WidgetWaterTap.volume)
        }
        return result
    }
}

extension AinsiDaySnapshot {
    static func example(on date: Date) -> Self {
        Self(day: key(date), kcal: 1560, target: 2200, protein: 98, fat: 56, carbs: 166,
             fiber: 19, proteinGoal: 140, fatGoal: 72, carbsGoal: 248, fiberGoal: 30,
             water: 1000, fluids: 1400, fluidGoal: 2000,
             weight: WidgetWeight(average: 74.2, count: 6, averages: [74.8, 74.6, 74.61, 74.4, 74.45, 74.1, 74.2],
                                  lower: 73.8, upper: 74.6, status: "Within range"))
    }
}
