import ActivityKit
import Foundation

struct AnalysisAttributes: ActivityAttributes {
    let startedAt: Date

    // Only these fixed phases and an item count can leave the app for the Lock Screen.
    struct ContentState: Codable, Hashable {
        enum Phase: String, Codable {
            case preparing, analyzing, searching, calculating, reconnecting, ready, stopped
        }
        let phase: Phase
        let count: Int

        init(phase: Phase, count: Int) {
            self.phase = phase
            self.count = max(0, count)
        }

        init(stage: String, count: Int) {
            let text = stage.lowercased()
            let phase: Phase
            if text.contains("reconnect") { phase = .reconnecting }
            else if ["menu", "sources", "search"].contains(where: text.contains) { phase = .searching }
            else if ["nutrient", "calculat", "estimat", "checking"].contains(where: text.contains) { phase = .calculating }
            else if ["preparing", "reading"].contains(where: text.contains) { phase = .preparing }
            else { phase = .analyzing }
            self.init(phase: phase, count: count)
        }
    }
}
