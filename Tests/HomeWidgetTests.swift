import SwiftUI
import XCTest
@testable import Ainsi

@MainActor final class HomeWidgetTests: XCTestCase {
    func testSixUniqueGalleryItemsAndActionURLs() {
        XCTAssertEqual(HomeWidgetKind.allCases.filter(\.isMedium), [.today, .dots])
        XCTAssertEqual(HomeWidgetKind.allCases.filter { !$0.isMedium }, [.left, .fluids, .weight, .quickLog])
        XCTAssertEqual(Set(HomeWidgetKind.allCases.map(\.rawValue)).count, 6)
        for destination in WidgetDestination.allCases {
            XCTAssertEqual(WidgetDestination(url: destination.url), destination)
        }
        for value in ["https://widget/photo", "ainsi://widget/add", "ainsi://widget/water?ml=250",
                      "ainsi://widget/weight#save", "ainsi://elsewhere/photo", "ainsi://widget/scan/extra"] {
            XCTAssertNil(WidgetDestination(url: URL(string: value)!))
        }
    }

    func testGlassesSurviveRelaunchAndRetryAndNeverEndAFast() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = WidgetWaterInbox(directory: root.appendingPathComponent("pending"))
        let date = Day.date("2026-12-14"), day = Day.key(date)
        let tap = WidgetWaterTap(date: date)
        try inbox.save(tap)
        try inbox.save(tap)
        try inbox.save(WidgetWaterTap(date: date.addingTimeInterval(1)))
        try inbox.save(WidgetWaterTap(date: date.addingTimeInterval(-1)))
        let file = root.appendingPathComponent("test.json")
        let diary = Diary(url: file)
        diary.setLogStatus(.fasting, day: day, overridingFood: true)
        let before = diary.widgetSnapshot(for: date)
        XCTAssertEqual(inbox.preview(before).fluids, 500)
        XCTAssertEqual(inbox.preview(before).water, 500)
        diary.importWidgetWater(from: inbox)
        XCTAssertEqual(diary.waterEntries(day: day).count, 2)
        XCTAssertEqual(diary.waterEntries(day: "2026-12-13").first?.ml, 250)
        XCTAssertEqual(diary.waterEntries(day: day).first?.loggedAt, date)
        XCTAssertEqual(diary.cloudState.logStatus(day, hasFood: false), .fasting)
        XCTAssertTrue(inbox.pending.isEmpty)
        try inbox.save(tap)
        let restored = Diary(url: file)
        XCTAssertEqual(inbox.preview(restored.widgetSnapshot(for: date)).fluids, 500)
        restored.importWidgetWater(from: inbox)
        XCTAssertEqual(restored.hydration(day: day).water, 500)
        XCTAssertTrue(restored.deleteWater(id: tap.id, day: day))
        try inbox.save(tap)
        restored.importWidgetWater(from: inbox)
        XCTAssertEqual(restored.hydration(day: day).fluids, 250)
    }

    func testUnreadableDiaryRetainsPendingWater() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = WidgetWaterInbox(directory: root.appendingPathComponent("pending"))
        try inbox.save(WidgetWaterTap(date: .now))
        let file = root.appendingPathComponent("test.json")
        try Data("invalid".utf8).write(to: file)
        let diary = Diary(url: file)
        XCTAssertTrue(diary.readFailed)
        diary.importWidgetWater(from: inbox)
        XCTAssertEqual(inbox.pending.count, 1)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "invalid")
    }
}

extension HomeWidgetTests {
    func testHomeWidgetSizesAndAppearances() throws {
        let day = AinsiDaySnapshot.example(on: .now)
        let sparse = AinsiDaySnapshot(day: day.day, kcal: 12345, protein: 56, carbs: 0,
                                      partial: ["kcal", "protein"], fiber: 0, fiberGoal: 30,
                                      water: 0, fluids: 0, fluidGoal: 0)
        var over = day
        over.kcal = 2360
        over.protein = 155
        over.fluids = 2750
        over.weight = WidgetWeight(average: 85, count: 1, averages: [nil, nil, nil, nil, nil, nil, 85])
        let sizes: [(CGFloat, CGFloat)] = [(292, 141), (338, 158), (364, 170)]
        for (width, height) in sizes {
            for scheme in [ColorScheme.light, .dark] {
                let theme = ThemeBackground.neutral.palette(for: scheme, accent: .classic)
                for (sample, snapshot) in [day, sparse, over].enumerated() {
                    let grid = VStack(spacing: 12) {
                        row(.today, .dots, snapshot, width, height, theme)
                        HStack(spacing: 12) {
                            ForEach([HomeWidgetKind.left, .fluids, .weight, .quickLog], id: \.self) { kind in
                                self.tile(kind, snapshot, height, height, theme)
                            }
                        }
                    }
                    .padding(12)
                    .background(theme.bg)
                    .environment(\.ainsiTheme, theme)
                    .environment(\.colorScheme, scheme)
                    .dynamicTypeSize(.large)
                    let renderer = ImageRenderer(content: grid)
                    renderer.scale = 2
                    let image = try XCTUnwrap(renderer.uiImage)
                    XCTAssertEqual(image.size.height, height * 2 + 36, accuracy: 1)
                    XCTAssertEqual(image.size.width, max(width * 2 + 12, height * 4 + 36) + 24, accuracy: 1)
                    let attachment = XCTAttachment(image: image)
                    attachment.name = "home-\(Int(width))-\(scheme == .light ? "light" : "dark")-\(sample)"
                    attachment.lifetime = .keepAlways
                    add(attachment)
                }
            }
        }
    }

    private func row(_ a: HomeWidgetKind, _ b: HomeWidgetKind, _ day: AinsiDaySnapshot,
                     _ width: CGFloat, _ height: CGFloat, _ theme: Theme) -> some View {
        HStack(spacing: 12) {
            tile(a, day, width, height, theme)
            tile(b, day, width, height, theme)
        }
    }

    private func tile(_ kind: HomeWidgetKind, _ day: AinsiDaySnapshot,
                      _ width: CGFloat, _ height: CGFloat, _ theme: Theme) -> some View {
        HomeWidgetContent(kind: kind, day: day)
            .frame(width: width, height: height)
            .background(theme.panel, in: RoundedRectangle(cornerRadius: 24))
    }
}
