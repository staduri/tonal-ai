import LilacCore
import SwiftUI

enum Space {
    static let edge: CGFloat = 20
    static let gap: CGFloat = 16
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.card, in: .rect(cornerRadius: 20))
    }
}

struct SectionTitle: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.title3.weight(.semibold)).fontDesign(.rounded).accessibilityAddTraits(.isHeader)
    }
}

struct FilledButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(Color.onLavender)
            .background(Color.lavender.opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.4), in: .rect(cornerRadius: 14))
            .modifier(Pressed(isPressed: configuration.isPressed))
    }
}

struct SoftButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .frame(minHeight: 50)
            .foregroundStyle(Color.lavender)
            .background(Color.lavenderSoft.opacity(configuration.isPressed ? 0.6 : 1), in: .rect(cornerRadius: 14))
            .modifier(Pressed(isPressed: configuration.isPressed))
    }
}

struct CheckMark: View {
    var on: Bool
    var skipped = false
    var body: some View {
        Image(systemName: skipped ? "minus.circle.fill" : on ? "checkmark.circle.fill" : "circle")
            .font(.title2)
            .foregroundStyle(on ? Color.lavender : Color.muted.opacity(0.6))
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.bounce, options: .speed(1.6), value: on)
            .background { Burst(on: on) }
    }
}

func amount(_ q: Double, _ unit: String) -> String {
    let n = q.formatted(.number.precision(.fractionLength(0...2)))
    return unit == "g" || unit == "ml" ? "\(n) \(unit)" : "\(n) \(unit)"
}

func kcal(_ v: Double) -> String { "\(Int(v.rounded()).formatted()) kcal" }

/// One ingredient: tap the row to check it off, tap the amount to change how much was eaten.
struct IngredientRow: View {
    @Environment(AppStore.self) private var store
    var day: DayKey
    var slot: MealSlot
    var item: MealItem
    var onAmount: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button {
                store.edit(day) { d in
                    d.update(slot) { m in
                        guard let i = m.items.firstIndex(where: { $0.id == item.id }) else { return }
                        m.items[i].eaten = m.items[i].isChecked ? nil : m.items[i].quantity
                        m.skipped = false
                    }
                }
            } label: {
                HStack(spacing: 12) {
                    CheckMark(on: item.isChecked)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name).foregroundStyle(Color.ink)
                        Text(item.macrosUnknown == true ? "Calories unknown" : kcal(item.isChecked ? item.eatenMacros.kcal : item.macros.kcal) + (item.estimated == true ? ", estimate" : ""))
                            .font(.footnote).foregroundStyle(Color.muted)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(item.name), \(amount(item.quantity, item.unit))\(item.estimated == true ? ", calories estimated" : "")")
            .accessibilityValue(item.isChecked ? "Eaten" : "Not checked")

            Button(action: onAmount) {
                Text(amount(item.eaten ?? item.quantity, item.unit))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(item.eaten.map { $0 != item.quantity } ?? false ? Color.lavender : Color.muted)
                    .frame(minWidth: 56, minHeight: 44, alignment: .trailing)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Change amount of \(item.name)")
        }
        .frame(minHeight: 48)
        .sensoryFeedback(.selection, trigger: item.isChecked)
    }
}

/// A slot's ingredient rows plus the amount sheet, used on Today and in Meals.
struct IngredientList: View {
    @Environment(AppStore.self) private var store
    var day: DayKey
    var meal: Meal
    @State private var editing: MealItem?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(meal.items) { item in
                IngredientRow(day: day, slot: meal.slot, item: item) { editing = item }
                if item.id != meal.items.last?.id { Divider().padding(.leading, 40) }
            }
        }
        .sheet(item: $editing) { item in
            AmountSheet(item: item, plan: { planned in
                store.edit(day) { d in
                    d.update(meal.slot) { m in
                        guard let i = m.items.firstIndex(where: { $0.id == item.id }) else { return }
                        m.items[i].setQuantity(planned)
                    }
                }
            }) { eaten in
                store.edit(day) { d in
                    d.update(meal.slot) { m in
                        guard let i = m.items.firstIndex(where: { $0.id == item.id }) else { return }
                        m.items[i].eaten = eaten
                    }
                }
            }
        }
    }
}

struct AmountSheet: View {
    @Environment(\.dismiss) private var dismiss
    var item: MealItem
    var plan: (Double) -> Void
    var save: (Double) -> Void
    @State private var value: Double

    init(item: MealItem, plan: @escaping (Double) -> Void, save: @escaping (Double) -> Void) {
        self.item = item
        self.plan = plan
        self.save = save
        _value = State(initialValue: item.eaten ?? item.quantity)
    }

    private var line: String {
        let planned = "You planned \(amount(item.quantity, item.unit))."
        guard item.macrosUnknown != true, value.isFinite, item.quantity > 0 else { return planned }
        return "\(amount(value, item.unit)) is \(kcal(item.macros.kcal * value / item.quantity))\(item.estimated == true ? ", an estimate" : ""). \(planned)"
    }

    private var step: Double { item.quantity >= 100 ? 25 : item.quantity >= 20 ? 5 : 1 }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                HStack(spacing: 20) {
                    Button { value = max(0, value - step) } label: { Image(systemName: "minus").frame(width: 52, height: 52) }
                        .accessibilityLabel("Less")
                    DecimalField(title: "Amount", value: Binding(get: { value }, set: { value = $0 ?? .nan }))
                        .keyboardType(.decimalPad)
                        .font(.system(size: 44, weight: .semibold, design: .rounded))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 140)
                    Button { value += step } label: { Image(systemName: "plus").frame(width: 52, height: 52) }
                        .accessibilityLabel("More")
                }
                .buttonStyle(.bordered)
                Text(line)
                    .foregroundStyle(Color.muted)
                Button("Ate this much") {
                    save(value)
                    dismiss()
                }
                .buttonStyle(FilledButton())
                .disabled(!value.isFinite || value < 0)
                Button("Plan this much instead") {
                    plan(value)
                    dismiss()
                }
                .disabled(!value.isFinite || value <= 0)
            }
            .padding(Space.edge)
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.height(360)])
        .presentationBackground(Color.canvas)
    }
}

struct MacroBars: View {
    var eaten: Macros
    var target: Macros

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(Int(eaten.kcal.rounded()).formatted()).font(.system(.largeTitle, design: .rounded, weight: .semibold)).contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.6).layoutPriority(1)
                Text("of \(Int(target.kcal).formatted()) kcal").foregroundStyle(Color.muted)
                Spacer()
                Text(left).font(.subheadline).foregroundStyle(Color.muted)
            }
            bar(eaten.kcal, target.kcal, .lavender, height: 10)
            HStack(spacing: 16) {
                macro("Protein", eaten.protein, target.protein, .lavender)
                macro("Carbs", eaten.carbs, target.carbs, .honey)
                macro("Fat", eaten.fat, target.fat, .rose)
            }
        }
        .animation(Motion.pop, value: eaten)
    }

    private var left: String {
        let d = Int((target.kcal - eaten.kcal).rounded())
        return d >= 0 ? "\(d.formatted()) left" : "\((-d).formatted()) over"
    }

    private func macro(_ name: String, _ value: Double, _ goal: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(name).font(.footnote).foregroundStyle(Color.muted)
            bar(value, goal, color, height: 6)
            Text("\(Int(value.rounded())) / \(Int(goal.rounded())) g").font(.footnote.monospacedDigit())
        }
        .accessibilityElement(children: .combine)
    }

    private func bar(_ value: Double, _ goal: Double, _ color: Color, height: CGFloat) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.lavenderSoft)
                Capsule().fill(color).frame(width: goal > 0 ? g.size.width * min(1, value / goal) : 0)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

struct MinutePicker: View {
    var title: String
    @Binding var minute: Int
    var body: some View {
        DatePicker(title, selection: Binding(
            get: { DayKey(.now).date(minute: minute) },
            set: { minute = $0.minuteOfDay() }), displayedComponents: .hourAndMinute)
    }
}

/// Saves on every keystroke. The system's number field waits for the keyboard to close, and the decimal pad has no
/// return key, so a typed amount could be lost by tapping the button straight away.
struct DecimalField: View {
    var title: String
    @Binding var value: Double?
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("–", text: $text)
            .keyboardType(.decimalPad).focused($focused)
            .onAppear { text = Self.show(value) }
            .onChange(of: text) { _, t in if focused { value = Self.read(t) } }
            .onChange(of: value) { _, v in if !focused || Self.read(text) != v.flatMap({ $0.isFinite ? $0 : nil }) { text = Self.show(v) } }
            .accessibilityLabel(title)
    }

    static func show(_ v: Double?) -> String {
        guard let v, v.isFinite else { return "" }
        return v.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
    }
    /// Nothing here is ever this large, and a runaway number would crash wherever it is shown as a whole number.
    static func read(_ t: String) -> Double? { Double(t.replacingOccurrences(of: ",", with: ".")).flatMap { abs($0) <= 100_000 ? $0 : nil } }
}

/// A number field that treats empty as "not set".
struct OptionalNumber: View {
    var title: String
    var unit: String
    @Binding var value: Double?
    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                DecimalField(title: title, value: $value)
                    .multilineTextAlignment(.trailing)
                Text(unit).foregroundStyle(Color.muted)
            }
        }
    }
}

extension DayKey {
    var long: String { date(minute: 720).formatted(.dateTime.weekday(.wide).month(.abbreviated).day()) }
    var brief: String { date(minute: 720).formatted(.dateTime.month(.abbreviated).day()) }
}
