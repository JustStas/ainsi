import ActivityKit
import Foundation

@MainActor
enum AnalysisLive {
    private typealias Live = Activity<AnalysisAttributes>
    private typealias State = AnalysisAttributes.ContentState
    private static var current: (id: UUID, activity: Live, state: State)?
    private static var pending: Task<Void, Never>?

    static func start(id: UUID) {
        if let current {
            guard current.id != id else { return }
            end(id: current.id, success: false)
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = State(phase: .preparing, count: 0)
        guard let activity = try? Live.request(attributes: .init(startedAt: .now),
                                               content: content(state), pushType: nil) else { return }
        current = (id, activity, state)
    }

    static func update(id: UUID, stage: String, count: Int) {
        guard let active = current, active.id == id else { return }
        let state = State(stage: stage, count: count)
        guard active.state != state else { return }
        current?.state = state
        // Serialize state changes so an older update can't overwrite a newer one.
        let previous = pending
        pending = Task {
            await previous?.value
            guard current?.id == id else { return }
            await active.activity.update(content(state))
        }
    }

    static func end(id: UUID, success: Bool) {
        guard let active = current, active.id == id else { return }
        current = nil
        let previous = pending
        pending = nil
        Task {
            await previous?.value
            let state = State(phase: success ? .ready : .stopped, count: active.state.count)
            await active.activity.end(ActivityContent(state: state, staleDate: nil),
                                      dismissalPolicy: success ? .after(.now.addingTimeInterval(12)) : .immediate)
        }
    }

    static func cleanup() {
        for activity in Live.activities where activity.id != current?.activity.id {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    private static func content(_ state: State) -> ActivityContent<State> {
        ActivityContent(state: state, staleDate: .now.addingTimeInterval(90))
    }
}
