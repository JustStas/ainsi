import SwiftUI

struct AddFan: View {
    let onFood: () -> Void
    let onWater: () -> Void
    let onCancel: () -> Void
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.black.opacity(0.24).ignoresSafeArea()
                .onTapGesture(perform: onCancel).accessibilityHidden(true)
            HStack(alignment: .bottom, spacing: 12) {
                action("Water", icon: "drop.fill", id: "water", perform: onWater)
                    .offset(x: expanded ? 0 : 90, y: expanded ? 0 : 46)
                action("Food", icon: "fork.knife", id: "food", perform: onFood)
                    .offset(y: expanded ? -58 : 46)
            }
            .padding(.trailing, 16).padding(.bottom, 86)
            .opacity(expanded ? 1 : 0)
            Button(action: onCancel) {
                Image(systemName: "xmark").font(.headline).frame(width: 52, height: 52)
                    .background(theme.panel, in: Circle())
            }
            .accessibilityLabel("Close").padding(.trailing, 42).padding(.bottom, 0)
        }
        .foregroundStyle(theme.ink).buttonStyle(.plain)
        .onAppear { withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { expanded = true } }
        .accessibilityAction(.escape, onCancel)
    }

    private func action(_ title: String, icon: String, id: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: icon).font(.headline)
                .padding(.horizontal, 20).frame(minHeight: 54)
                .background(theme.panel, in: Capsule())
                .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
        }.accessibilityIdentifier("add." + id)
    }
}

private func volume(_ ml: Double) -> String {
    ml.formatted(.number.precision(.fractionLength(0)).grouping(.never)) + " mL"
}

struct HydrationRow: View {
    let day: String
    @EnvironmentObject private var store: Diary
    @Environment(\.ainsiTheme) private var theme
    @AppStorage("fluidGoalMl") private var goal = 0
    @State private var openedDay: String?

    var body: some View {
        let total = store.hydration(day: day)
        let amount = goal > 0 ? "\(volume(total.fluids)) of \(volume(Double(goal)))" : volume(total.fluids)
        Button { openedDay = day } label: {
            HStack(spacing: 12) {
                Image(systemName: "drop.fill").font(.title3).foregroundStyle(theme.accent)
                    .frame(width: 40, height: 40).background(theme.accent.opacity(0.12), in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text("Fluids · \(amount)").font(.headline)
                    Text("Includes \(volume(total.water)) of water").font(.subheadline).foregroundStyle(theme.muted)
                    if goal > 0 {
                        ProgressView(value: min(1, total.fluids / Double(goal))).tint(theme.accent)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(theme.muted)
            }
            .monospacedDigit().foregroundStyle(theme.ink).padding(14)
            .background(theme.panel, in: Theme.panelShape).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityIdentifier("hydration.summary")
        .accessibilityLabel("Fluids \(amount), including \(volume(total.water)) of water")
        .sheet(isPresented: Binding(get: { openedDay != nil }, set: { if !$0 { openedDay = nil } })) {
            if let openedDay { WaterSheet(day: openedDay) }
        }
    }
}

struct WaterSheet: View {
    let day: String
    @EnvironmentObject private var store: Diary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ainsiTheme) private var theme
    @AppStorage("lastWaterMl") private var last = 250
    @AppStorage("fluidGoalMl") private var goal = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var input = ""
    @State private var editing: UUID?
    @State private var confirmDelete = false
    @State private var failed = false
    @FocusState private var focused: Bool

    private var amount: Int? {
        guard let n = Int(input), WaterEntry.validVolume.contains(n) else { return nil }
        return n
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 18) {
                        Text(Day.date(day), format: .dateTime.weekday(.wide).day().month(.wide).year())
                            .font(.subheadline).foregroundStyle(theme.muted).id("water.top")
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
                                if editing == nil { last = amount }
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
                        details
                    }.padding()
                }
                .onChange(of: editing) { _, _ in proxy.scrollTo("water.top", anchor: .top) }
            }
            .scrollDismissesKeyboard(.interactively)
            .background(theme.bg).foregroundStyle(theme.ink)
            .navigationTitle(editing == nil ? "Water" : "Edit water").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { focused = false } }
            }
            .alert("Couldn’t update water", isPresented: $failed) { Button("OK") {} }
        }
        .presentationDetents([.height(480), .large]).presentationDragIndicator(.visible)
        .onAppear { if input.isEmpty { input = String(last) } }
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
            Divider()
            NavigationLink { FluidGoalEditor(goal: $goal) } label: {
                HStack {
                    Text("Daily fluid goal")
                    Spacer()
                    Text(goal > 0 ? volume(Double(goal)) : "Off").foregroundStyle(theme.muted)
                    Image(systemName: "chevron.right").font(.footnote.bold())
                }.frame(minHeight: 44)
            }.buttonStyle(.plain)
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
                Text("Includes plain water and other drinks. Leave empty to turn off your goal.")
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
