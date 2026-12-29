import MomentumKit
import SwiftUI
import UIKit

extension Text {
    /// Hebrew reads right to left inside its own block, English left to right, whatever the app's language is.
    func natural() -> some View { writingDirection(strategy: .contentBased) }
}

extension View {
    /// The screen's side margin.
    func gutter() -> some View { padding(.horizontal, Tokens.s5) }
}

/// A capsule button: the accent for the one main action, a quiet surface for the rest.
struct SmallPill: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, Tokens.s4)
            .frame(minHeight: 34)
            .foregroundStyle(prominent ? Tokens.onSignal : Tokens.foreground)
            .background(prominent ? Tokens.signal : configuration.isPressed ? Tokens.pressed : Tokens.quiet, in: Capsule())
            .opacity(prominent && configuration.isPressed ? 0.8 : 1)
            .frame(minHeight: Tokens.target)
            .contentShape(Rectangle())
    }
}

/// A chip that fills with the accent when it is the chosen one.
struct ChoiceChip<Label: View>: View {
    var on: Bool
    /// Fills the row evenly instead of hugging its words.
    var wide = false
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) { label }
                .font(on ? .subheadline.weight(.semibold) : .subheadline)
                .lineLimit(1)
                .padding(.horizontal, 13)
                .frame(minWidth: 40, maxWidth: wide ? .infinity : nil, minHeight: 36)
                .foregroundStyle(on ? Tokens.onSignal : Tokens.foreground)
                .background(on ? Tokens.signal : Tokens.quiet, in: Capsule())
                .frame(minHeight: Tokens.target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

extension ChoiceChip where Label == Text {
    init(_ title: String, on: Bool, wide: Bool = false, action: @escaping () -> Void) {
        self.init(on: on, wide: wide, action: action) { Text(title) }
    }
}

/// The first letter of someone's name in a circle.
struct Initial: View {
    let text: String
    var mine = false
    var size: CGFloat = 24

    var body: some View {
        Text(text)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(mine ? Tokens.signal : Tokens.foreground)
            .frame(width: size, height: size)
            .background(mine ? Tokens.signalSoft : Tokens.quiet, in: Circle())
            .accessibilityHidden(true)
    }
}

/// A quiet label above a group of controls.
struct FieldLabel<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 6) { content }
            .font(.footnote)
            .foregroundStyle(Tokens.faint)
            .gutter()
            .padding(.top, Tokens.s2)
    }
}

/// "Overdue 8", with an optional button at the end.
struct ListHeader<End: View>: View {
    let title: String
    let count: Int
    @ViewBuilder var end: End

    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Tokens.foreground)
            Text("\(count)").font(.subheadline).monospacedDigit().foregroundStyle(Tokens.faint)
            Spacer(minLength: 0)
            end
        }
        .padding(.leading, Tokens.s5)
        .padding(.trailing, Tokens.s3)
        .frame(minHeight: Tokens.target)
        .padding(.top, 6)
        .accessibilityElement(children: .contain)
    }
}

extension ListHeader where End == EmptyView {
    init(_ title: String, _ count: Int) { self.init(title: title, count: count) { EmptyView() } }
}

/// A group that opens and closes.
struct FoldHeader: View {
    let title: String
    let count: Int
    @Binding var open: Bool

    var body: some View {
        Button { withAnimation(Tokens.glide) { open.toggle() } } label: {
            HStack(spacing: 6) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Tokens.foreground)
                Text("\(count)").font(.subheadline).monospacedDigit().foregroundStyle(Tokens.faint)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Tokens.faint)
                    .rotationEffect(.degrees(open ? 90 : 0))
            }
            .gutter()
            .frame(minHeight: Tokens.target)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 6)
        .accessibilityValue(open ? "Open" : "Closed")
    }
}

/// One grey sentence where a list would be.
struct QuietLine: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.subheadline).foregroundStyle(Tokens.faint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .gutter()
            .padding(.vertical, Tokens.s2)
    }
}

/// The large title of a tab, a quiet word next to it, and its buttons.
struct DeskHeader<Trailing: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: Tokens.s2) {
                Text(title).font(.title.weight(.semibold)).foregroundStyle(Tokens.foreground)
                if let detail { Text(detail).font(.body).foregroundStyle(Tokens.faint).monospacedDigit() }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Tokens.s2)
            trailing
        }
        .padding(.leading, Tokens.s5)
        .padding(.trailing, Tokens.s2)
        .frame(minHeight: 56)
        .background(Tokens.background)
    }
}

struct RoundIcon: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 18, weight: .medium))
                .foregroundStyle(Tokens.foreground)
                .frame(width: Tokens.target, height: Tokens.target)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Today, Tomorrow, Next week, No date, or any day from a calendar.
struct WhenPicker: View {
    let days: Days
    let due: LocalDate?
    let pick: (LocalDate?) -> Void
    @State private var calendar = false

    var body: some View {
        let quick: [(String, LocalDate?)] = [("Today", days.today), ("Tomorrow", days.tomorrow), ("Next week", days.nextWeek), ("No date", nil)]
        let other = due.map { d in d >= days.today && !quick.contains { $0.1 == d } } ?? false
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(quick, id: \.0) { name, date in
                        ChoiceChip(name, on: due == date) { choose(date) }
                    }
                    ChoiceChip(on: other || calendar, action: { withAnimation(Tokens.glide) { calendar.toggle() } }) {
                        Image(systemName: "calendar")
                    }
                    .accessibilityLabel("Other day")
                }
                .padding(.horizontal, Tokens.s4)
            }
            if calendar { DayCalendar(days: days, due: due, pick: choose) }
        }
    }

    private func choose(_ date: LocalDate?) {
        withAnimation(Tokens.glide) { calendar = false }
        pick(date)
    }
}

struct DayCalendar: View {
    let days: Days
    let due: LocalDate?
    let pick: (LocalDate?) -> Void

    var body: some View {
        DatePicker("Day", selection: Binding(
            get: { (due ?? days.today).at(hour: 12, minute: 0, in: .current) },
            set: { pick(LocalDate($0, in: .current)) }
        ), displayedComponents: .date)
        .datePickerStyle(.graphical)
        .labelsHidden()
        .environment(\.calendar, calendar)
        .padding(.horizontal, Tokens.s4)
    }

    private var calendar: Calendar {
        var c = Calendar.current
        c.firstWeekday = days.weekStart + 1
        return c
    }
}

/// None, then every project I can write to.
struct ProjectPicker: View {
    let projects: [DeskProject]
    let chosen: UUID?
    var canBePrivate = true
    let pick: (UUID?) -> Void

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ChoiceChip("None", on: chosen == nil) { pick(nil) }.disabled(!canBePrivate).opacity(canBePrivate ? 1 : 0.4)
                    ForEach(projects) { project in
                        ChoiceChip(project.name, on: chosen == project.id) { pick(project.id) }.id(project.id)
                    }
                }
                .padding(.horizontal, Tokens.s4)
            }
            .onAppear { if let chosen { scroll.scrollTo(chosen, anchor: .center) } }
        }
    }
}

/// A sheet as tall as what is in it, up to the whole screen.
struct FittedSheet<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var height: CGFloat = 320

    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, Tokens.s6)
                .padding(.bottom, Tokens.s3)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .presentationDetents([.height(height)])
        .deskSheet()
    }
}

extension View {
    func deskSheet() -> some View {
        presentationDragIndicator(.visible)
            .presentationBackground(Tokens.elevated)
            .presentationCornerRadius(Tokens.radiusSheet)
    }
}

/// The bar after an action: what happened, and Undo while nobody has seen it yet.
struct ToastBar: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let desk = app.desk
        ZStack {
            if let notice = desk.notice {
                bar(notice) { Button("OK") { desk.clearNotice() } }
            } else if let held = desk.outbox.held {
                bar(held.action.label) {
                    Button("Undo") { withAnimation(Tokens.glide) { desk.undo() } }
                        .accessibilityIdentifier("toast.undo")
                }
                .id(held.id)
            }
        }
        .animation(Tokens.glide, value: desk.outbox.held?.id)
        .animation(Tokens.glide, value: desk.notice)
    }

    private func bar(_ text: String, @ViewBuilder button: () -> some View) -> some View {
        HStack(spacing: 0) {
            Text(text).font(.subheadline).foregroundStyle(Tokens.foreground).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            button().font(.subheadline.weight(.semibold)).foregroundStyle(Tokens.signal)
                .buttonStyle(.plain)
                .padding(.horizontal, Tokens.s5)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
        }
        .padding(.leading, Tokens.s5)
        .frame(minHeight: 48)
        .background(Tokens.quiet, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Tokens.border) }
        .padding(.horizontal, Tokens.gutter)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
