import SwiftUI

// Today may already be mounted when the tour starts. Give both tabs a stable
// reference, but only measure visible views while a tour is active.
@Observable final class QuickTourTargets {
    var summary: CGRect = .zero
    var goal: CGRect = .zero
    var food: CGRect = .zero
    private(set) var isActive = false

    func start() {
        summary = .zero
        goal = .zero
        food = .zero
        isActive = true
    }

    func end() { isActive = false }
}

extension EnvironmentValues {
    @Entry var quickTourTargets: QuickTourTargets? = nil
}

struct QuickTourAnchor: View {
    enum Target { case summary, goal, food }
    @Environment(\.quickTourTargets) private var targets
    let target: Target
    let isToday: Bool

    init(_ target: Target, isToday: Bool) {
        self.target = target
        self.isToday = isToday
    }

    var body: some View {
        if isToday, let targets, targets.isActive {
            // TabView can reuse the same frame when returning from Progress.
            // Publish it again on appearance, even if its size hasn't changed.
            GeometryReader { proxy in
                let frame = proxy.frame(in: .global)
                Color.clear
                    .onChange(of: frame, initial: true) { _, frame in
                        switch target {
                        case .summary: targets.summary = frame
                        case .food: targets.food = frame
                        case .goal: targets.goal = frame
                        }
                    }
                    .onDisappear {
                        if target == .food { targets.food = .zero }
                    }
            }
            .allowsHitTesting(false)
        }
    }
}

struct QuickTour: View {
    private enum Step: Int { case day = 1, progress, food }
    @State private var step = Step.day
    @State private var visibleStep: Step?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.ainsiTheme) private var theme
    @EnvironmentObject private var store: Diary
    @Binding var tab: HomeTab
    let targets: QuickTourTargets
    let today: String
    let end: () -> Void
    let addFood: () -> Void

    // The tour floats above either appearance, using the inverse text/surface
    // pair and the corresponding high-contrast accent from the selected icon.
    private var accent: Color {
        ThemeBackground.neutral.palette(for: theme.heroAppearance == .light ? .dark : .light,
                                        accent: .current).accent
    }

    private var hasTarget: Bool { store.targets(on: today)?.calories != nil }
    private var manual: Bool { hasTarget && store.settings.manualTargets == true }

    var body: some View {
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            let bounds = CGRect(origin: .zero, size: proxy.size)
            let target = step == .progress ? targets.goal : targets.summary
            let summary = target.offsetBy(dx: -origin.x, dy: -origin.y)
            let food = targets.food.offsetBy(dx: -origin.x, dy: -origin.y)
            // A side tab rail can already be excluded from the overlay's proposed
            // width. Don't subtract that inset a second time from visible rows.
            let safe = contentBounds(bounds, insets: proxy.safeAreaInsets,
                                     anchor: step == .food && !food.isEmpty ? food : summary)
            let showButton = !food.isEmpty && safe.contains(food) && food.maxY <= safe.maxY - 64
            let focus = focusRect(safe: safe, summary: summary, food: showButton ? food : nil)
            let below = safe.maxY - focus.maxY > focus.minY - safe.minY
            // Keep a visible gap on compact screens. The card can scroll when
            // its intrinsic height exceeds the space beside the highlighted row.
            let gap: CGFloat = focus.isEmpty ? 0 : 20
            let space = below ? safe.maxY - focus.maxY : focus.minY - safe.minY
            let height = max(0, min(safe.height - 16, max(156, space - gap - 8)))
            let y = below ? min(focus.maxY + gap, safe.maxY - height - 8)
                          : max(safe.minY + 8, focus.minY - gap - height)

            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.54).ignoresSafeArea()
                    .overlay {
                        if visibleStep == step { outline(focus).blendMode(.destinationOut) }
                    }
                    .compositingGroup()
                if visibleStep == step {
                    outline(focus, border: true)
                        .allowsHitTesting(false)
                    if step == .food && !focus.isEmpty {
                        Button(action: addFood) { Color.clear.contentShape(Rectangle()) }
                            .buttonStyle(.plain)
                            .frame(width: focus.width, height: focus.height)
                            .position(x: focus.midX, y: focus.midY)
                            .accessibilityHidden(true)
                    }
                    ViewThatFits(in: .vertical) {
                        card(showButton: showButton)
                        ScrollView { card(showButton: showButton) }
                    }
                    .clipShape(Theme.panelShape)
                    .background {
                        Theme.panelShape.fill(theme.ink)
                            .shadow(color: .black.opacity(0.34), radius: 16, y: 10)
                            .shadow(color: .black.opacity(0.20), radius: 3, y: 2)
                    }
                    .overlay { TourBorder(accent: accent) }
                    .frame(width: max(0, min(safe.width - 32, 420)), height: height, alignment: below ? .top : .bottom)
                    .position(x: safe.midX, y: y + height / 2)
                }
            }
            .contentShape(Rectangle())
            .accessibilityAction(.escape, end)
            .task(id: step) {
                tab = step == .progress ? .progress : .today
                // Leave only the dimmer during the native tab crossfade. The
                // next tip appears at its measured destination with fresh controls.
                do { try await Task.sleep(for: .milliseconds(300)) }
                catch { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                    visibleStep = step
                }
            }
        }
    }

    private func contentBounds(_ bounds: CGRect, insets: EdgeInsets, anchor: CGRect) -> CGRect {
        let safe = bounds.inset(by: UIEdgeInsets(top: insets.top, left: insets.leading,
                                                 bottom: insets.bottom, right: insets.trailing))
        guard anchor.width > 0, anchor.intersects(bounds) else { return safe }
        let left = max(bounds.minX, min(safe.minX, anchor.minX - 16))
        let right = min(bounds.maxX, max(safe.maxX, anchor.maxX + 16))
        return CGRect(x: left, y: safe.minY, width: max(0, right - left), height: safe.height)
    }

    private func focusRect(safe: CGRect, summary: CGRect, food: CGRect?) -> CGRect {
        if step == .day || step == .progress {
            guard !summary.isEmpty, summary.intersects(safe) else {
                // While the tab lays out, keep the top of Today visible.
                return CGRect(x: safe.midX, y: step == .day ? safe.maxY : safe.minY, width: 0, height: 0)
            }
            return summary.insetBy(dx: step == .progress ? -6 : 0, dy: 0).intersection(safe)
        }
        if step == .food, let food { return food.insetBy(dx: -2, dy: -2) }
        // A populated day may have no visible Add food button. Keep the card's
        // own action available without guessing the system tab bar's position.
        return CGRect(x: safe.midX, y: safe.maxY - 64, width: 0, height: 0)
    }

    private func outline(_ rect: CGRect, border: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24)
        return Group {
            if border {
                shape.stroke(.white.opacity(theme.heroAppearance == .dark ? 0.65 : 1), lineWidth: 2)
                    .shadow(color: .black.opacity(0.35), radius: 3)
            } else {
                shape.fill(.black)
            }
        }
        .frame(width: rect.width, height: rect.height)
        .position(x: rect.midX, y: rect.midY)
        .accessibilityHidden(true)
    }

    private func card(showButton: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles").accessibilityHidden(true)
                    Text("TIP \(step.rawValue) OF 3").font(.caption.bold()).tracking(0.5)
                }
                .font(.footnote)
                .foregroundStyle(accent)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(accent.opacity(0.13), in: Capsule())
                Spacer()
                Button(action: end) {
                    Text("End tour").font(.subheadline.weight(.medium))
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("tour.end")
            }
            Text(title(showButton: showButton)).font(.title3.bold()).foregroundStyle(theme.panel)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("tour.tip.\(step.rawValue)")
            Text(note(showButton: showButton)).font(.subheadline).foregroundStyle(theme.panel.opacity(0.89))
            HStack {
                if step != .day {
                    Button { step = step == .progress ? .day : .progress } label: {
                        Text("Back").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("tour.back")
                }
                Spacer()
                Button {
                    switch step {
                    case .day: step = .progress
                    case .progress: step = .food
                    case .food: addFood()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text(step == .food ? "Add food" : "Next")
                        Image(systemName: step == .food ? "plus" : "arrow.forward")
                            .font(.subheadline.bold()).accessibilityHidden(true)
                    }
                    .padding(.horizontal, 16).frame(minWidth: 112, minHeight: 44)
                    .foregroundStyle(theme.ink).background(accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(step == .food ? "tour.addFood" : "tour.next")
            }
            .font(.headline).padding(.top, 4)
        }
        .tint(theme.panel)
        .padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 14)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func title(showButton: Bool) -> String {
        switch step {
        case .day: "Your day at a glance"
        case .progress: hasTarget ? "Edit your goal in Progress" : "Set a goal in Progress"
        case .food: showButton ? "Add your first meal" : "Add a meal"
        }
    }

    private func note(showButton: Bool) -> String {
        switch step {
        case .day:
            if !hasTarget {
                return store.weights[today] == nil
                    ? "See what you’ve eaten and log your weight. Set daily targets whenever you’re ready."
                    : "See what you’ve eaten and set daily targets whenever you’re ready."
            }
            if store.weights[today] == nil {
                return "Check calories left and log your weight here. Tap Fluids to add a drink."
            }
            return "Check your calories and nutrients here. Tap Fluids to add a drink."
        case .progress:
            if manual { return "Tap Manual targets to edit your numbers. They stay fixed until you change them." }
            if !hasTarget { return "Follow your weight and meals here. Tap Set a goal whenever you’re ready." }
            return "Tap the goal row to edit your plan. Scroll down to Goal progress for your weekly review."
        case .food:
            if showButton { return "Tap Add food for a photo, barcode or manual entry. The + menu also has water and weight." }
            return "Open the + menu to add food, water or weight. Start a meal with a photo, barcode or manual entry."
        }
    }
}

/// Only the thin rim moves. Keeping the animation in its own view leaves
/// layout, text, the cutout and all touch targets stationary.
private struct TourBorder: View {
    let accent: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Theme.panelShape.strokeBorder(accent.opacity(0.60), lineWidth: 1)
            .overlay {
                if !reduceMotion && scenePhase == .active {
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                        let time = context.date.timeIntervalSinceReferenceDate
                        let angle = Angle.degrees(time.truncatingRemainder(dividingBy: 5) * 72)
                        let sheen = AngularGradient(colors: [.clear, accent, .white, accent, .clear],
                                                    center: .center, startAngle: angle, endAngle: angle + .degrees(64))
                        Theme.panelShape.strokeBorder(sheen, lineWidth: 2)
                            .shadow(color: accent.opacity(0.65), radius: 4)
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
