import SwiftUI

// Measurements cross a List, NavigationStack and TabView. Keep them local to
// one tour, and only measure the actual visible diary while the tour is open.
@Observable final class QuickTourTargets {
    var summary: CGRect = .zero
    var goal: CGRect = .zero
    var food: CGRect = .zero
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
        if isToday, let targets {
            Color.clear
                .allowsHitTesting(false)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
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
    }
}

struct QuickTour: View {
    private enum Step: Int { case day = 1, progress, food }
    @State private var step = Step.day
    @Environment(\.ainsiTheme) private var theme
    @EnvironmentObject private var store: Diary
    @Binding var tab: HomeTab
    let targets: QuickTourTargets
    let today: String
    let end: () -> Void
    let addFood: () -> Void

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
            let space = below ? safe.maxY - focus.maxY : focus.minY - safe.minY
            let height = max(0, min(safe.height - 16, max(218, space - 26)))
            let y = below ? min(focus.maxY + 18, safe.maxY - height - 8)
                          : max(safe.minY + 8, focus.minY - height - 18)

            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.47).ignoresSafeArea()
                    .overlay { outline(focus).blendMode(.destinationOut) }
                    .compositingGroup()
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
                .background(theme.panel, in: Theme.panelShape)
                .frame(width: max(0, min(safe.width - 32, 420)), height: height, alignment: below ? .top : .bottom)
                .position(x: safe.midX, y: y + height / 2)
            }
            .contentShape(Rectangle())
            .accessibilityAction(.escape, end)
            .onChange(of: step) { _, page in
                tab = page == .progress ? .progress : .today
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
                return CGRect(x: safe.midX, y: safe.minY, width: 0, height: 0)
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
            if border { shape.stroke(.white, lineWidth: 2) }
            else { shape.fill(.black) }
        }
        .frame(width: rect.width, height: rect.height)
        .position(x: rect.midX, y: rect.midY)
        .accessibilityHidden(true)
    }

    private func card(showButton: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("TIP  \(step.rawValue) / 3").font(.footnote.bold()).foregroundStyle(theme.positive)
                Spacer()
                Button(action: end) {
                    Text("End tour").font(.subheadline.weight(.medium))
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("tour.end")
            }
            Text(title(showButton: showButton)).font(.title3.bold()).foregroundStyle(theme.ink)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("tour.tip.\(step.rawValue)")
            Text(note(showButton: showButton)).font(.subheadline).foregroundStyle(theme.muted)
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
                    Text(step == .food ? "Add food" : "Next")
                        .padding(.horizontal, 16).frame(minWidth: 120, minHeight: 44)
                        .foregroundStyle(theme.bg).background(theme.positive, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(step == .food ? "tour.addFood" : "tour.next")
            }
            .font(.headline).padding(.top, 6)
        }
        .tint(theme.accent)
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
