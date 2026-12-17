import SwiftUI
import WidgetKit
import XCTest
@testable import Ainsi

@MainActor final class WatchLayoutTests: XCTestCase {
    private let rectangles: [WatchMetric] = [.summary, .dots, .macros, .fluids, .weight, .left]
    private let circles: [WatchMetric] = [.calories, .protein, .hydration, .percent, .average, .rings]

    func testWatchGallery() {
        let all = rectangles + circles
        XCTAssertEqual(Set(all), Set(WatchMetric.allCases))
        XCTAssertEqual(Set(all.map(\.title)).count, 12)
        for kind in rectangles { XCTAssertTrue(kind.families.contains(.accessoryRectangular), kind.title) }
        for kind in circles { XCTAssertTrue(kind.families.contains(.accessoryCircular), kind.title) }
        XCTAssertTrue(WatchMetric.calories.families.contains(.accessoryInline))
    }

    func testWatchLayouts() throws {
        let day = AinsiDaySnapshot.example(on: .now)
        let partial = AinsiDaySnapshot(day: day.day, kcal: 12345, protein: 125, carbs: 1045,
                                       partial: ["kcal", "protein", "carbs"], fiber: 0,
                                       water: 750, fluids: 1450, fluidGoal: 0)
        var over = day
        over.kcal = 2450
        over.protein = 155
        over.fluids = 2800
        over.weight = WidgetWeight(average: 105.3, count: 1, averages: [nil, nil, nil, nil, nil, nil, 105.3])
        let samples = [("today", day), ("partial", partial), ("empty", AinsiDaySnapshot(day: day.day)), ("over", over)]
        // Smart Stack cards and circular watch face slots, in points.
        for (mm, width, height, diameter) in [(40, 152, 69.5, 42), (45, 184, 80.5, 50)] as [(Int, CGFloat, CGFloat, CGFloat)] {
            for (sample, snapshot) in samples {
                let name = "watch-\(mm)mm-\(sample)"
                let cards = try rectangles.map {
                    try render($0, snapshot, .accessoryRectangular, width, height, name)
                }
                let gauges = try circles.map {
                    try render($0, snapshot, .accessoryCircular, diameter, diameter, name)
                }
                let sheet = VStack(spacing: 12) {
                    ForEach(0..<2) { row in
                        HStack(spacing: 12) {
                            ForEach(0..<3) { column in
                                Image(uiImage: cards[row * 3 + column])
                                    .frame(width: width, height: height)
                                    .background(Color(white: 0.15), in: RoundedRectangle(cornerRadius: height / 4))
                            }
                        }
                    }
                    HStack(spacing: 0) {
                        ForEach(gauges.indices, id: \.self) { index in
                            Image(uiImage: gauges[index]).frame(width: (width * 3 + 24) / 6)
                        }
                    }
                }
                .padding(12)
                .background(Color.black)
                let renderer = ImageRenderer(content: sheet)
                renderer.scale = 2
                let png = try XCTUnwrap(renderer.uiImage?.pngData())
                let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
                attachment.name = name
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }

    private func render(_ kind: WatchMetric, _ day: AinsiDaySnapshot, _ family: WidgetFamily,
                        _ width: CGFloat, _ height: CGFloat, _ sample: String) throws -> UIImage {
        // Leave transparent space outside the slot so the frame cannot hide overflowing content.
        let margin: CGFloat = 4
        let view = WatchComplicationView(kind: kind, day: day, family: family)
            .frame(width: width, height: height)
            .padding(margin)
            .environment(\.colorScheme, .dark)
            .dynamicTypeSize(.large)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.uiImage)
        let bitmap = try XCTUnwrap(image.cgImage)
        let label = "\(sample) \(kind.title)"
        let bounds = CGRect(x: 0, y: 0, width: bitmap.width, height: bitmap.height)
        var pixels = [UInt8](repeating: 0, count: bitmap.width * bitmap.height * 4)
        try pixels.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: bitmap.width, height: bitmap.height,
                                                  bitsPerComponent: 8, bytesPerRow: bitmap.width * 4,
                                                  space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(bitmap, in: bounds)
            XCTAssertTrue(bytes.contains { $0 > 32 }, "Empty rendering for \(label)")
            let inset = (margin - 1) * image.scale // Allow one point for antialiasing.
            context.clear(bounds.insetBy(dx: inset, dy: inset))
            XCTAssertFalse(bytes.contains { $0 > 16 }, "Content outside the slot for \(label)")
        }
        return image
    }
}
