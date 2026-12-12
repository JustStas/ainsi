import SwiftUI

struct AddFan: View {
    let expanded: Bool
    let onFood: () -> Void
    let onWater: () -> Void
    let onCancel: () -> Void

    @Namespace private var glass
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if expanded {
                Color.black.opacity(0.14)
                    .ignoresSafeArea(edges: .top)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onCancel)
                    .accessibilityHidden(true)
            }
            if #available(iOS 26.0, *) {
                GlassEffectContainer(spacing: 20) { actions }
            } else {
                actions
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .allowsHitTesting(expanded)
        .accessibilityHidden(!expanded)
        .accessibilityAction(.escape, onCancel)
        .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: expanded)
    }

    private var actions: some View {
        VStack(alignment: .trailing, spacing: 14) {
            if expanded {
                action("Food", icon: "fork.knife", id: "food", perform: onFood)
                action("Water", icon: "drop.fill", id: "water", perform: onWater)
            }
        }
        .padding(MainTabLayout.margin)
        .foregroundStyle(theme.ink)
    }

    private func action(_ title: String, icon: String, id: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: icon).font(.headline)
                .padding(.horizontal, 4).frame(minHeight: 34)
        }
        .controlSize(.large)
        .modifier(FanSurface(id: id, glass: glass))
        .accessibilityIdentifier("add." + id)
        .transition(.scale(scale: 0.1, anchor: .bottomTrailing).combined(with: .opacity))
    }
}

private struct FanSurface: ViewModifier {
    let id: String
    let glass: Namespace.ID

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .buttonStyle(.glass)
                .glassEffectID(id, in: glass)
                .glassEffectTransition(.materialize)
        } else {
            content.buttonStyle(.bordered).background(.regularMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
        }
    }
}

private func volume(_ ml: Double) -> String {
    ml.formatted(.number.precision(.fractionLength(0)).grouping(.never)) + " mL"
}

struct FluidProgress {
    enum Bar: Equatable {
        case consumed(water: Double, other: Double)
        case remaining(Double)
    }

    static let defaultGoal = 2000
    let water: Double
    let fluids: Double
    let goal: Int

    var other: Double { max(0, fluids - water) }
    var remaining: Double { max(0, Double(goal) - fluids) }
    // Keep both drinks visible in proportion, even after the goal is reached.
    private var scale: Double { max(1, Double(goal), fluids) }
    var waterFraction: Double { water / scale }
    var otherFraction: Double { other / scale }

    func bar(showRemaining: Bool) -> Bar? {
        guard goal > 0 else { return nil }
        if showRemaining { return .remaining(remaining / Double(goal)) }
        return .consumed(water: waterFraction, other: otherFraction)
    }
}

struct HydrationRow: View {
    let day: String
    let progress: FluidProgress
    let showRemaining: Bool
    var onLoggedDay: ((String) -> Void)? = nil
    @Environment(\.ainsiTheme) private var theme
    @State private var openedDay: String?

    private var waterColor: Color { theme.heroAppearance == .dark ? .cyan : .blue }
    private var otherColor: Color { theme.heroAppearance == .dark ? .mint : .teal }

    var body: some View {
        let total = volume(progress.fluids)
        let target = volume(Double(progress.goal))
        let amount = progress.goal > 0 ? "\(total) of \(target)" : total
        let remaining = showRemaining && progress.goal > 0
        let caption = remaining ? "\(volume(progress.remaining)) left" : amount
        Button { openedDay = day } label: {
            VStack(alignment: .leading, spacing: 7) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        title
                        Spacer(minLength: 4)
                        value(caption)
                    }
                    VStack(alignment: .leading, spacing: 4) { title; value(caption) }
                }
                if let bar = progress.bar(showRemaining: showRemaining) {
                    GeometryReader { proxy in
                        switch bar {
                        case .consumed(let water, let other):
                            HStack(spacing: 0) {
                                waterColor.frame(width: proxy.size.width * water)
                                otherColor.frame(width: proxy.size.width * other)
                            }
                        case .remaining(let fraction):
                            theme.lime.frame(width: proxy.size.width * fraction)
                        }
                    }
                    .frame(height: 8)
                    .background(theme.heroInk.opacity(0.12))
                    .clipShape(Capsule())
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        legend("Water", progress.water, waterColor)
                        Spacer(minLength: 0)
                        legend("Other drinks", progress.other, otherColor)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        legend("Water", progress.water, waterColor)
                        legend("Other drinks", progress.other, otherColor)
                    }
                }
            }
            .monospacedDigit().foregroundStyle(theme.heroInk)
            .padding(9).background(waterColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityIdentifier("hydration.summary")
        .accessibilityLabel("Fluids \(amount), Water \(volume(progress.water)), Other drinks \(volume(progress.other))")
        .accessibilityValue(remaining ? caption : "")
        .accessibilityHint("Log water or change your daily fluid goal.")
        .sheet(isPresented: Binding(get: { openedDay != nil }, set: { if !$0 { openedDay = nil } })) {
            if let openedDay { WaterSheet(day: openedDay, onLoggedDay: onLoggedDay) }
        }
    }

    private var title: some View {
        Label("Fluids", systemImage: "drop.fill").font(.subheadline.weight(.medium))
    }

    private func value(_ text: String) -> some View {
        Text(text).font(.system(.body, design: .rounded, weight: .semibold))
    }

    private func legend(_ name: String, _ ml: Double, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text("\(name) \(volume(ml))").font(.caption.weight(.medium))
        }
    }
}

struct WaterSheet: View {
    @State private var day: String
    @State private var pickingDay = false
    let onLoggedDay: ((String) -> Void)?
    @EnvironmentObject private var store: Diary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ainsiTheme) private var theme
    @AppStorage("lastWaterMl") private var last = 250
    @AppStorage("fluidGoalMl") private var goal = FluidProgress.defaultGoal
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var input = ""
    @State private var editing: UUID?
    @State private var confirmDelete = false
    @State private var failed = false
    @FocusState private var focused: Bool

    init(day: String, entry: WaterEntry? = nil, onLoggedDay: ((String) -> Void)? = nil) {
        _day = State(initialValue: day)
        self.onLoggedDay = onLoggedDay
        _editing = State(initialValue: entry?.id)
        _input = State(initialValue: entry.map { String($0.ml) } ?? "")
    }

    private var amount: Int? {
        guard let n = Int(input), WaterEntry.validVolume.contains(n) else { return nil }
        return n
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 18) {
                        dateField.id("water.top")
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            TextField("0", text: $input)
                                .keyboardType(.numberPad).focused($focused)
                                .font(.system(.largeTitle, design: .rounded, weight: .bold))
                                .multilineTextAlignment(.trailing).frame(width: 144)
                                .accessibilityLabel("Water in millilitres").accessibilityIdentifier("water.amount")
                            Text("mL").font(.title2.weight(.medium)).foregroundStyle(theme.muted)
                            Image(systemName: "pencil").foregroundStyle(theme.muted).accessibilityHidden(true)
                        }
                        .contentShape(Rectangle()).onTapGesture { focused = true }
                        if amount == nil && !input.isEmpty {
                            Text("Enter 1 to 10,000 mL.").font(.footnote).foregroundStyle(theme.warning)
                        }
                        presets
                        Button {
                            guard let amount else { return }
                            if store.saveWater(ml: amount, day: day, id: editing) {
                                if editing == nil {
                                    last = amount
                                    onLoggedDay?(day)
                                }
                                dismiss()
                            } else { failed = true }
                        } label: {
                            Text(editing == nil ? "Add water" : "Save changes").frame(maxWidth: .infinity)
                        }
                        .controlSize(.large).ainsiActionStyle(prominent: true).disabled(amount == nil)
                        .accessibilityIdentifier("water.save")
                        if editing != nil {
                            Button("Delete water", role: .destructive) { confirmDelete = true }
                                .accessibilityIdentifier("water.delete")
                                .confirmationDialog("Delete this water entry?", isPresented: $confirmDelete) {
                                    Button("Delete entry", role: .destructive) {
                                        guard let editing else { return }
                                        if store.deleteWater(id: editing, day: day) { dismiss() } else { failed = true }
                                    }
                                }
                        }
                        if editing == nil { details }
                    }.padding()
                }
                .onChange(of: editing) { _, _ in proxy.scrollTo("water.top", anchor: .top) }
            }
            .scrollDismissesKeyboard(.interactively)
            .background(theme.bg).foregroundStyle(theme.ink)
            .navigationTitle(editing == nil ? "Water" : "Edit water").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if focused {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", systemImage: "keyboard.chevron.compact.down") { focused = false }
                    }
                }
            }
            .alert("Couldn’t update water", isPresented: $failed) { Button("OK") {} }
            .sheet(isPresented: $pickingDay) {
                JournalCalendarPicker(date: Binding(get: { Day.date(day) }, set: { day = Day.key($0) }),
                                      today: Day.calendar.startOfDay(for: .now), identifier: "water.calendar",
                                      onClose: { pickingDay = false })
            }
        }
        .presentationDetents([.height(editing == nil ? 510 : 390), .large]).presentationDragIndicator(.visible)
        .onAppear { if input.isEmpty { input = String(last) } }
    }

    @ViewBuilder private var dateField: some View {
        let date = Day.date(day).formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(journalLocale))
        if editing == nil {
            Button {
                focused = false
                pickingDay = true
            } label: {
                Label(date, systemImage: "calendar")
                    .font(.subheadline.weight(.medium)).foregroundStyle(theme.accent)
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Logging for " + date)
            .accessibilityIdentifier("water.date")
        } else {
            Text(date).font(.subheadline).foregroundStyle(theme.muted)
        }
    }

    private var presets: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: typeSize.isAccessibilitySize ? 2 : 4), spacing: 8) {
            ForEach([200, 250, 330, 500], id: \.self) { ml in
                Button {
                    focused = false
                    input = String(ml)
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: [200: "drop", 250: "mug", 330: "cup.and.saucer"][ml] ?? "waterbottle")
                        Text("\(ml)").font(.headline.monospacedDigit())
                    }
                    .frame(maxWidth: .infinity, minHeight: 72)
                    .foregroundStyle(amount == ml ? theme.heroInk : theme.ink)
                    .background(amount == ml ? theme.hero : theme.panel, in: RoundedRectangle(cornerRadius: 18))
                }
                .buttonStyle(.plain).accessibilityLabel("\(ml) mL")
                .accessibilityIdentifier("water.preset.\(ml)").accessibilityAddTraits(amount == ml ? .isSelected : [])
            }
        }
    }

    private var details: some View {
        let total = store.hydration(day: day)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Fluids · \(volume(total.fluids))").font(.headline)
            Text("Water \(volume(total.water)) · Other drinks \(volume(total.fluids - total.water))")
                .font(.subheadline).foregroundStyle(theme.muted)
            Divider()
            NavigationLink { FluidGoalEditor(goal: $goal) } label: {
                HStack {
                    Text("Daily fluid goal")
                    Spacer()
                    Text(goal > 0 ? volume(Double(goal)) : "Off").foregroundStyle(theme.muted)
                    Image(systemName: "chevron.right").font(.footnote.bold())
                }.frame(minHeight: 44)
            }.buttonStyle(.plain)
            ForEach(store.waterEntries(day: day)) { entry in
                Button {
                    focused = false
                    editing = entry.id
                    input = String(entry.ml)
                } label: {
                    HStack {
                        Label(volume(Double(entry.ml)), systemImage: "drop.fill")
                        Spacer()
                        Image(systemName: editing == entry.id ? "checkmark" : "pencil")
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("water.entry")
            }

        }.panel()
    }
}

private struct FluidGoalEditor: View {
    @Binding var goal: Int
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""

    var body: some View {
        Form {
            Section {
                TextField("Goal in mL", text: $input).keyboardType(.numberPad)
            } footer: {
                Text("This goal includes water and other drinks. The default is 2,000 mL a day. Adjust it to your needs or clear the field to turn it off.")
            }
        }
        .navigationTitle("Daily fluid goal").navigationBarTitleDisplayMode(.inline)
        .onAppear { input = goal > 0 ? String(goal) : "" }
        .toolbar {
            Button("Save") {
                goal = Int(input) ?? 0
                dismiss()
            }.disabled(!input.isEmpty && !(1...10000).contains(Int(input) ?? 0))
        }
    }
}
