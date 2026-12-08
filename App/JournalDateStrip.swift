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

    var body: some View {
        HStack(spacing: 0) {
            weekButton(-1)
            GeometryReader { geometry in
                if geometry.size.width > 0 {
                    let minWidth = typeSize.isAccessibilitySize ? max(44, geometry.size.width / 3 - 0.1) : max(44, dayWidth)
                    let days = ScrollingDays(date: date, today: today, size: geometry.size,
                                             minWidth: minWidth, reduceMotion: reduceMotion,
                                             mirror: stripMirror, isRim: false,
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
            date = candidate
        }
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
        return Button { date = day } label: {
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

    func nearestIndex(x: CGFloat, width: CGFloat, inset: CGFloat) -> Int {
        min(lastIndex, max(0, Int(((x + inset) / width).rounded())))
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
            let animate = !reduceMotion && !UIAccessibility.isVoiceOverRunning && distance <= 7 * stride
            if distance > 0.5 { view.setContentOffset(CGPoint(x: x, y: 0), animated: animate) }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UICollectionViewDataSource, UICollectionViewDelegate {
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

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            feedback.begin(at: centeredIndex(in: scrollView))
            selection?.prepare()
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            row.mirror.align()
            guard scrollView.isDragging || scrollView.isDecelerating,
                  feedback.crossedDay(at: centeredIndex(in: scrollView)) else { return }
            selection?.selectionChanged()
            selection?.prepare()
        }

        func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity _: CGPoint,
                                       targetContentOffset target: UnsafeMutablePointer<CGPoint>) {
            // UIKit projects momentum from the release velocity. Snap its destination,
            // then commit the actual resting day even if a second touch stops the glide.
            let index = days.nearestIndex(x: target.pointee.x, width: row.stride, inset: row.inset)
            target.pointee.x = CGFloat(index) * row.stride - row.inset
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { settle(scrollView) }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { settle(scrollView) }
        }

        private func settle(_ scrollView: UIScrollView) {
            feedback.end()
            let index = centeredIndex(in: scrollView)
            let day = days.day(at: index)
            let x = CGFloat(index) * row.stride - row.inset
            if abs(x - scrollView.contentOffset.x) > 0.5 {
                scrollView.setContentOffset(CGPoint(x: x, y: 0), animated: !row.reduceMotion)
            }
            if day != row.date { row.select(day) }
        }
    }
}
