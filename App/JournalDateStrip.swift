import SwiftUI

struct JournalDateStrip: View {
    @Environment(\.ainsiTheme) private var theme
    @State private var stripMirror = DayStripMirror()
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var store: Diary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric private var dayWidth: CGFloat = 44
    @Binding var date: Date
    let today: Date
    var motion: DiaryDayMotion? = nil

    var body: some View {
        HStack(spacing: 0) {
            weekButton(-1)
            GeometryReader { geometry in
                if geometry.size.width > 0 {
                    let minWidth = typeSize.isAccessibilitySize ? max(44, geometry.size.width / 3 - 0.1) : max(44, dayWidth)
                    let days = ScrollingDays(date: date, today: today, size: geometry.size,
                                             minWidth: minWidth, reduceMotion: reduceMotion,
                                             mirror: stripMirror, isRim: false, motion: motion,
                                             select: { date = $0 }, content: dayButton)
                    days.overlay {
                        calendarLens(days)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
            }
            weekButton(1)
        }
        .mainTabHeader()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("date.week.strip")
    }

    private func calendarLens<Content: View>(_ days: ScrollingDays<Content>) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18)
        let width = max(0, days.stride - 2)
        return ZStack {
            if !reduceMotion && !reduceTransparency && contrast == .standard {
                // Compress only the thin band crossing the rim. The center
                // shows the original, slightly enlarged, date without blur.
                ScrollingDays(date: date, today: today, size: days.size, minWidth: days.minWidth,
                              reduceMotion: reduceMotion, mirror: stripMirror, isRim: true,
                              select: { _ in }, content: { dayLabel($0).accessibilityHidden(true) })
                    .background(theme.panel)
                    .scaleEffect(x: 0.925, y: 1.025)
                    .mask {
                        shape.strokeBorder(lineWidth: 5.5)
                            .frame(width: width).blur(radius: 1.35)
                    }
            }
            if #available(iOS 26, *), !reduceTransparency, contrast == .standard {
                Color.clear.frame(width: width)
                    .glassEffect(.clear, in: shape)
                    .mask { shape.strokeBorder(.white.opacity(0.54), lineWidth: 1.5) }
                    .overlay {
                        if colorScheme == .light {
                            shape.strokeBorder(theme.accent.opacity(0.28), lineWidth: 0.8)
                        }
                    }
            } else {
                shape.strokeBorder(theme.accent, lineWidth: 2).frame(width: width)
            }
        }
        .frame(width: days.size.width, height: days.size.height)
        .clipped()
    }

    private func weekButton(_ direction: Int) -> some View {
        let candidate = DiaryWeek.selection(from: date, movingBy: direction, through: today)
        return Button {
            moveWeek(direction)
        } label: {
            Image(systemName: direction < 0 ? "chevron.left.2" : "chevron.right.2")
                .font(.caption.bold()).dynamicTypeSize(...DynamicTypeSize.xxxLarge).frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(candidate == nil)
        .accessibilityLabel(direction < 0 ? "Previous week" : "Next week")
        .accessibilityIdentifier(direction < 0 ? "date.week.previous" : "date.week.next")
    }

    private func moveWeek(_ direction: Int) {
        if let candidate = DiaryWeek.selection(from: date, movingBy: direction, through: today) {
            choose(candidate)
        }
    }

    private func choose(_ day: Date) {
        if motion?.driver?.move(to: day) != true { date = day }
    }

    private func dayLabel(_ day: Date) -> some View {
        let calendar = Day.calendar
        let future = day > today
        let current = calendar.isDate(day, inSameDayAs: today)
        let status = store.logStatus(Day.key(day))
        return VStack(spacing: 5) {
            Text(day.formatted(.dateTime.weekday(typeSize.isAccessibilitySize ? .narrow : .abbreviated).locale(journalLocale)))
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(current ? theme.accent : theme.muted)
            Text(day.formatted(.dateTime.day().locale(journalLocale)))
                .font(.system(.headline, design: .rounded))
            Circle().fill(theme.accent)
                .frame(width: 5, height: 5)
                .opacity(status == .recorded || status == .incomplete ? 1 : 0)
        }
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, minHeight: 52)
        .contentShape(Rectangle())
        .foregroundStyle(theme.ink)
        .opacity(future ? 0.38 : 1)
    }

    private func dayButton(_ day: Date) -> some View {
        let calendar = Day.calendar
        let selected = calendar.isDate(day, inSameDayAs: date)
        let future = day > today
        let current = calendar.isDate(day, inSameDayAs: today)
        let status = store.logStatus(Day.key(day))
        return Button { choose(day) } label: {
            dayLabel(day)
        }
        .buttonStyle(.plain)
        .disabled(future)
        .accessibilityLabel((current ? "Today, " : "") + day.formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(journalLocale)))
        .accessibilityValue(status == .recorded ? "Food logged" : (status == .incomplete || status == .notLogged) ? "Incomplete" : status == .fasting ? "Fasting" : "No entries")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("date.day.\(Day.key(day))")
    }
}

/// A bounded window that recentres before either end. Use calendar days
/// throughout so crossing daylight-saving boundaries cannot shift a cell.
struct DiaryStripDays {
    private let anchor: Date
    private let today: Date
    private let radius = 180
    let lastIndex: Int

    init(around date: Date, through today: Date) {
        let calendar = Day.calendar
        self.today = calendar.startOfDay(for: today)
        anchor = calendar.startOfDay(for: min(date, today))
        // The window is immutable. Keep calendar arithmetic out of scroll callbacks.
        let remaining = calendar.dateComponents([.day], from: anchor, to: self.today).day ?? 0
        lastIndex = min(2 * radius, radius + remaining)
    }

    func index(of date: Date) -> Int {
        let calendar = Day.calendar
        return radius + (calendar.dateComponents([.day], from: anchor, to: calendar.startOfDay(for: date)).day ?? 0)
    }

    func day(at index: Int) -> Date {
        Day.calendar.date(byAdding: .day, value: index - radius, to: anchor) ?? anchor
    }

    func includes(_ date: Date, through currentDay: Date) -> Bool {
        Day.calendar.startOfDay(for: currentDay) == today && abs(index(of: date) - radius) < radius / 2
    }

    func position(x: CGFloat, width: CGFloat, inset: CGFloat) -> CGFloat {
        min(CGFloat(lastIndex), max(0, (x + inset) / width))
    }

    func nearestIndex(x: CGFloat, width: CGFloat, inset: CGFloat) -> Int {
        Int(position(x: x, width: width, inset: inset).rounded())
    }
}

/// Track the day under the lens only from finger-down through the end of inertia.
struct DiaryStripFeedback {
    private var index: Int?

    mutating func begin(at index: Int) { self.index = index }
    mutating func end() { index = nil }

    mutating func crossedDay(at next: Int) -> Bool {
        guard let previous = index, previous != next else { return false }
        index = next
        return true
    }
}

// Only Diary connects a log to the strip. The strip's content offset is the
// single clock for finger tracking, native deceleration and animated jumps.
@MainActor private protocol DiaryScrollDriver: AnyObject {
    func pullLog(by distance: CGFloat)
    func releaseLog(at date: Date)
    func move(to date: Date) -> Bool
    func cancel()
}

@MainActor @Observable final class DiaryDayMotion {
    @ObservationIgnored fileprivate weak var driver: (any DiaryScrollDriver)?
    @ObservationIgnored private var first: Int?
    @ObservationIgnored private var sample: (position: CGFloat, time: TimeInterval)?
    private(set) var pages: [Date] = []
    private(set) var fraction: CGFloat = 0
    private(set) var fast = false

    // Nearby dates from the sheet use the same path as day buttons. Large
    // jumps bypass scrolling so we never race through months of history.
    func pickerSelection(_ date: Binding<Date>) -> Binding<Date> {
        Binding(get: { date.wrappedValue }, set: { value in
            let target = Day.calendar.startOfDay(for: value)
            if self.driver?.move(to: target) != true { date.wrappedValue = target }
        })
    }

    // Keep the selected day and its immediate neighbors live. Long flicks can
    // cross dozens of days, whose lists and nutrition don't need to be built.
    func showsEntries(for day: Date, selected: Date) -> Bool {
        guard !pages.isEmpty else { return true }
        let calendar = Day.calendar
        let offset = calendar.dateComponents([.day], from: calendar.startOfDay(for: selected), to: day).day ?? 0
        return abs(offset) <= 1
    }

    func track(_ position: CGFloat, in days: DiaryStripDays, time: TimeInterval) {
        let index = Int(position.rounded(.down))
        if first != index {
            first = index
            pages = (index...min(index + 1, days.lastIndex)).map(days.day(at:))
        }
        fraction = position - CGFloat(index)
        if let sample {
            // UIKit can send several offsets in a single display frame.
            let elapsed = time - sample.time
            guard elapsed >= 1.0 / 120 else { return }
            let speed = abs(position - sample.position) / CGFloat(elapsed)
            // Separate thresholds avoid flashing near the cutoff.
            if speed > 9 { fast = true }
            if speed < 5 { fast = false }
        }
        sample = (position, time)
    }

    func reset() {
        first = nil
        sample = nil
        pages = []
        fraction = 0
        fast = false
    }
}

/// Only the original strip scrolls independently. Keep the rim aligned even
/// during a drag or animated jump, without publishing frame updates to SwiftUI.
@MainActor private final class DayStripMirror {
    weak var source: DayCollection?
    weak var rim: DayCollection?

    func align() {
        guard let source, let rim, !source.needsPosition, !rim.needsPosition,
              source.bounds.size == rim.bounds.size else { return }
        // A display preference can recreate the rim with a different
        // date window. Today is a stable reference throughout a swipe.
        let x = source.contentOffset.x + (rim.todayX - source.todayX)
        if rim.contentOffset.x != x { rim.contentOffset.x = x }
    }
}

/// SwiftUI can create and size the strip before UIKit attaches it to the
/// window. Apply the initial position once the scrollable content exists.
private final class DayCollection: UICollectionView {
    weak var mirror: DayStripMirror?
    var todayX: CGFloat = 0
    var selectedX: CGFloat = 0
    var needsPosition = true
    var reduceMotion = false {
        didSet {
            if reduceMotion != oldValue { setNeedsLayout() }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            needsPosition = true
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if needsPosition, window != nil, bounds.width > 0, contentSize.width > bounds.width {
            needsPosition = false
            if abs(contentOffset.x - selectedX) > 0.5 {
                setContentOffset(CGPoint(x: selectedX, y: 0), animated: false)
                super.layoutSubviews()
            }
        }
        mirror?.align()
        for cell in visibleCells {
            let distance = abs(cell.center.x - bounds.midX)
            let emphasis = max(0, 1 - distance / max(1, cell.bounds.width))
            let scale = reduceMotion ? 1 : 1 + 0.08 * emphasis
            cell.contentView.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
    }
}

/// Keep the shared diary date stable until scrolling settles.
private struct ScrollingDays<Content: View>: UIViewRepresentable {
    let date: Date
    let today: Date
    let size: CGSize
    let minWidth: CGFloat
    let reduceMotion: Bool
    let mirror: DayStripMirror
    let isRim: Bool
    var motion: DiaryDayMotion? = nil
    let select: (Date) -> Void
    let content: (Date) -> Content

    private var columns: Int {
        [7, 5, 3, 1].first { CGFloat($0) * minWidth <= size.width } ?? 1
    }
    var stride: CGFloat { max(1, floor(size.width / CGFloat(columns))) }
    private var inset: CGFloat { (size.width - stride) / 2 }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> DayCollection {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        let view = DayCollection(frame: CGRect(origin: .zero, size: size), collectionViewLayout: layout)
        view.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "day")
        view.mirror = mirror
        if isRim {
            mirror.rim = view
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
            view.isScrollEnabled = false
        } else {
            mirror.source = view
            motion?.driver = context.coordinator
            view.delegate = context.coordinator
            if #available(iOS 17.5, *) {
                context.coordinator.selection = UISelectionFeedbackGenerator(view: view)
            } else {
                context.coordinator.selection = UISelectionFeedbackGenerator()
            }
            view.accessibilityIdentifier = "date.days"
        }
        view.dataSource = context.coordinator
        view.backgroundColor = .clear
        view.allowsSelection = false // The hosted day buttons handle taps.
        view.contentInsetAdjustmentBehavior = .never
        view.showsHorizontalScrollIndicator = false
        view.scrollsToTop = false
        view.bounces = false
        return view
    }

    func updateUIView(_ view: DayCollection, context: Context) {
        let coordinator = context.coordinator
        let changed = coordinator.row.date != date
        let resized = coordinator.row.columns != columns || coordinator.row.size != size
        let reset = !coordinator.ready || resized || !coordinator.days.includes(date, through: today)
        coordinator.row = self
        if changed || reset { coordinator.feedback.end() }
        view.reduceMotion = reduceMotion
        if reset {
            coordinator.ready = true
            coordinator.days = DiaryStripDays(around: date, through: today)
            view.todayX = CGFloat(coordinator.days.index(of: today)) * stride - inset
            let layout = view.collectionViewLayout as! UICollectionViewFlowLayout
            layout.itemSize = CGSize(width: stride, height: max(1, floor(size.height)))
            // Disabled trailing days fill the space to the right of Today.
            view.contentInset = UIEdgeInsets(top: 0, left: inset, bottom: 0, right: inset - CGFloat(columns / 2) * stride)
            view.reloadData()
        } else {
            view.reconfigureItems(at: view.indexPathsForVisibleItems)
        }
        if changed || reset {
            let index = coordinator.days.index(of: min(date, today))
            let x = CGFloat(index) * stride - inset
            view.selectedX = x
            if isRim {
                view.needsPosition = reset || view.needsPosition
                view.setNeedsLayout()
                return
            }
            if reset || view.needsPosition || view.window == nil {
                view.needsPosition = true
                view.setNeedsLayout()
                return
            }
            let distance = abs(x - view.contentOffset.x)
            // In Diary a changed binding is already settled. Only Overview
            // animates its strip independently from an external selection.
            let animate = motion == nil && !reduceMotion && !UIAccessibility.isVoiceOverRunning && distance <= 7 * stride
            if distance > 0.5 { view.setContentOffset(CGPoint(x: x, y: 0), animated: animate) }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UICollectionViewDataSource, UICollectionViewDelegate, DiaryScrollDriver {
        var row: ScrollingDays
        var days: DiaryStripDays
        var ready = false
        var feedback = DiaryStripFeedback()
        var selection: UISelectionFeedbackGenerator?

        init(_ row: ScrollingDays) {
            self.row = row
            days = DiaryStripDays(around: row.date, through: row.today)
        }

        func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
            days.lastIndex + 1 + row.columns / 2
        }

        func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "day", for: indexPath)
            let button = row.content(days.day(at: indexPath.item))
            cell.contentConfiguration = UIHostingConfiguration { button }.margins(.all, 0)
            return cell
        }

        private func centeredIndex(in scrollView: UIScrollView) -> Int {
            days.nearestIndex(x: scrollView.contentOffset.x, width: row.stride, inset: row.inset)
        }

        private enum Movement { case idle, strip, log, snapping }
        private var movement = Movement.idle

        private func track(_ scroll: UIScrollView) {
            guard let motion = row.motion, !row.reduceMotion, !UIAccessibility.isVoiceOverRunning else { return }
            let position = days.position(x: scroll.contentOffset.x, width: row.stride, inset: row.inset)
            motion.track(position, in: days, time: CACurrentMediaTime())
        }

        func pullLog(by distance: CGFloat) {
            guard let view = row.mirror.source, movement == .idle || movement == .log else { return }
            movement = .log
            let x = min(view.todayX, view.selectedX - distance * row.stride)
            view.setContentOffset(CGPoint(x: x, y: 0), animated: false)
        }

        func releaseLog(at date: Date) {
            guard movement == .log else { return }
            if date != row.date { selection?.selectionChanged() }
            snap(to: days.index(of: date))
        }

        func move(to date: Date) -> Bool {
            let index = days.index(of: date)
            guard let view = row.mirror.source, view.window != nil, !view.needsPosition,
                  !row.reduceMotion, !UIAccessibility.isVoiceOverRunning,
                  index >= 0, index <= days.lastIndex, abs(index - days.index(of: row.date)) <= 7 else {
                cancel()
                return false
            }
            feedback.end()
            snap(to: index)
            return true
        }

        func cancel() {
            guard movement != .idle else { return }
            movement = .idle
            feedback.end()
            if let view = row.mirror.source {
                view.setContentOffset(CGPoint(x: view.selectedX, y: 0), animated: false)
            }
            row.motion?.reset()
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            movement = .strip
            feedback.begin(at: centeredIndex(in: scrollView))
            selection?.prepare()
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            row.mirror.align()
            guard movement != .idle else { return }
            track(scrollView)
            guard movement == .strip,
                  feedback.crossedDay(at: centeredIndex(in: scrollView)) else { return }
            selection?.selectionChanged()
            selection?.prepare()
        }

        func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity _: CGPoint,
                                       targetContentOffset target: UnsafeMutablePointer<CGPoint>) {
            let index = days.nearestIndex(x: target.pointee.x, width: row.stride, inset: row.inset)
            target.pointee.x = CGFloat(index) * row.stride - row.inset
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { settle(scrollView) }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { settle(scrollView) }
        }

        private func settle(_ scrollView: UIScrollView) {
            guard movement == .strip else { return }
            feedback.end()
            snap(to: centeredIndex(in: scrollView))
        }

        private func snap(to index: Int) {
            guard let view = row.mirror.source else { return }
            let x = CGFloat(index) * row.stride - row.inset
            movement = .snapping
            let animate = abs(x - view.contentOffset.x) > 0.5 && !row.reduceMotion && !UIAccessibility.isVoiceOverRunning
            if animate { track(view) }
            view.setContentOffset(CGPoint(x: x, y: 0), animated: animate)
            if !animate { commit(view) }
        }

        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
            if movement == .snapping { commit(scrollView) }
        }

        private func commit(_ scrollView: UIScrollView) {
            // Read the actual resting position, including an interrupted glide.
            movement = .idle
            let day = days.day(at: centeredIndex(in: scrollView))
            row.motion?.reset()
            if day != row.date { row.select(day) }
        }
    }
}

enum DiaryDaySwipe {
    static func neighbor(from date: Date, through today: Date, dx: CGFloat) -> Date? {
        guard dx != 0,
              let next = Day.calendar.date(byAdding: .day, value: dx > 0 ? -1 : 1, to: date),
              next <= today else { return nil }
        return next
    }

    static func commits(dx: CGFloat, projected: CGFloat, width: CGFloat) -> Bool {
        guard width > 0, abs(dx) >= 24, dx * projected > 0 else { return false }
        return abs(dx) >= width * 0.28 || abs(projected) >= width * 0.48
    }
}

private struct DiaryRowFrames: PreferenceKey {
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) {
        value.append(contentsOf: nextValue())
    }
}

extension View {
    // Measure the whole cell, including its insets, without putting a hit target over the List.
    func keepsDiaryRowGestures() -> some View {
        background {
            GeometryReader { geometry in
                Color.clear.preference(key: DiaryRowFrames.self,
                                       value: [geometry.frame(in: .global)])
            }
        }
    }
}

private struct DiaryLogPlaceholder: View {
    @Environment(\.ainsiTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            Text("Food log").font(.title2.bold())
                .foregroundStyle(theme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 15).padding(.bottom, 12)
            ForEach(0..<3) { row in
                Divider()
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 13).frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 8) {
                        Capsule().frame(maxWidth: row == 1 ? 94 : 136, maxHeight: 12)
                        Capsule().frame(maxWidth: 66, maxHeight: 9)
                    }
                    Spacer(minLength: 8)
                    Capsule().frame(maxWidth: 56, maxHeight: 12)
                }
                .foregroundStyle(theme.ink.opacity(0.09))
                .frame(height: 70)
            }
        }
        .padding(.horizontal, 18)
        .background(theme.panel, in: Theme.panelShape)
        .padding(.top, MainTabLayout.gap)
        .padding(.horizontal, MainTabLayout.margin)
        .frame(maxHeight: .infinity, alignment: .top)
        .accessibilityHidden(true)
    }
}

struct DiaryDayPager<Page: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var date: Date
    let today: Date
    let motion: DiaryDayMotion
    @Binding var suppressRowTap: Bool
    @ViewBuilder var page: (Date) -> Page
    @GestureState private var touching = false

    // Scrolling updates the hit map without invalidating the day's nutrition and lists.
    private final class HitMap {
        var rows: [CGRect] = []
    }
    @State private var hitMap = HitMap()
    @State private var acceptsDrag: Bool?

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let pages = motion.pages.isEmpty ? [date] : motion.pages
            HStack(spacing: 0) {
                ForEach(pages, id: \.self) { day in
                    Group {
                        if motion.showsEntries(for: day, selected: date) {
                            page(day)
                        } else {
                            DiaryLogPlaceholder()
                        }
                    }
                    .frame(width: width, height: geometry.size.height)
                    .allowsHitTesting(motion.pages.isEmpty)
                    .accessibilityHidden(day != date)
                    .transition(.identity)
                }
            }
            .frame(width: width, height: geometry.size.height, alignment: .leading)
            .modifier(Slide(width: width, motion: motion))
            .clipped()
            .contentShape(Rectangle())
            .onPreferenceChange(DiaryRowFrames.self) { hitMap.rows = $0 }
            .simultaneousGesture(swipe(width: width))
            .onChange(of: touching) { _, active in
                // System interruptions can cancel the gesture without onEnded.
                if !active, acceptsDrag != nil { finish(to: nil) }
            }
            .onChange(of: geometry.size) { motion.driver?.cancel() }
            .onDisappear {
                motion.driver?.cancel()
                acceptsDrag = nil
                suppressRowTap = false
            }
        }
    }

    // Keep per-frame updates out of the two lists and their nutrition calculations.
    private struct Slide: ViewModifier {
        let width: CGFloat
        let motion: DiaryDayMotion

        func body(content: Content) -> some View {
            content
                .offset(x: -motion.fraction * width)
                .animation(.easeOut(duration: 0.12)) { $0.opacity(motion.fast ? 0.65 : 1) }
        }
    }

    private func swipe(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { value in
                guard width > 0 else { return }
                let dx = value.translation.width
                if acceptsDrag == nil {
                    let onRow = hitMap.rows.contains { $0.contains(value.startLocation) }
                    suppressRowTap = onRow
                    acceptsDrag = motion.pages.isEmpty && !onRow && abs(dx) > 1.4 * abs(value.translation.height)
                }
                guard acceptsDrag == true, !reduceMotion, !UIAccessibility.isVoiceOverRunning else { return }
                motion.driver?.pullLog(by: min(1, max(-1, dx / width)))
            }
            .onEnded { value in
                let dx = value.translation.width
                let commit = DiaryDaySwipe.commits(dx: dx, projected: value.predictedEndTranslation.width, width: width)
                let target = commit ? DiaryDaySwipe.neighbor(from: date, through: today, dx: dx) : nil
                finish(to: target)
            }
    }

    private func finish(to target: Date?) {
        defer {
            acceptsDrag = nil
            // Plain buttons receive touch-up at the end of this same event.
            if suppressRowTap { DispatchQueue.main.async { suppressRowTap = false } }
        }
        guard acceptsDrag == true else { return }
        if reduceMotion || UIAccessibility.isVoiceOverRunning || motion.driver == nil {
            if let target { date = target }
        } else {
            motion.driver?.releaseLog(at: target ?? date)
        }
    }
}
