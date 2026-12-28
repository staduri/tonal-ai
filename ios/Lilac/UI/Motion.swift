import LilacCore
import SwiftUI

/// Lilac's few movements. All are short, none blocks a tap, and all stand still when Reduce Motion is on.
enum Motion {
    static let pop = Animation.spring(duration: 0.38, bounce: 0.32)
    static let press = Animation.spring(duration: 0.22, bounce: 0.4)
}

/// Gives way under the finger and springs back.
struct Pressed: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var still
    var isPressed: Bool
    func body(content: Content) -> some View {
        content.scaleEffect(isPressed && !still ? 0.96 : 1).animation(Motion.press, value: isPressed)
    }
}

/// For whole cards and rows that open something.
struct PopButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(.rect).modifier(Pressed(isPressed: configuration.isPressed))
    }
}

/// Rises into place once, a beat after the item before it.
private struct PopIn: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var still
    var index: Int
    @State private var shown = false
    func body(content: Content) -> some View {
        content
            .opacity(shown || still ? 1 : 0)
            .scaleEffect(shown || still ? 1 : 0.94, anchor: .top)
            .offset(y: shown || still ? 0 : 18)
            .onAppear {
                guard !shown else { return }
                withAnimation(Motion.pop.delay(Double(min(index, 6)) * 0.05)) { shown = true }
            }
    }
}

extension View {
    func popIn(_ index: Int = 0) -> some View { modifier(PopIn(index: index)) }

    /// Lifts a card off the page.
    func lifted() -> some View { shadow(color: Color.lavender.opacity(0.16), radius: 14, y: 6) }
}

extension AnyTransition {
    /// One card leaves as the next arrives.
    static func card(still: Bool) -> AnyTransition {
        still ? .opacity : .asymmetric(insertion: .scale(scale: 0.92).combined(with: .opacity).combined(with: .offset(y: 22)),
                                       removal: .scale(scale: 0.96).combined(with: .opacity))
    }
}

/// Dots that fly out when something is ticked. Only for the tap itself, never when a row merely appears.
struct Burst: View {
    @Environment(\.accessibilityReduceMotion) private var still
    var on: Bool
    @State private var out = false
    @State private var visible = false

    var body: some View {
        ZStack {
            ForEach(0..<8, id: \.self) { i in
                Circle().fill(i.isMultiple(of: 2) ? Color.lavender : Color.rose)
                    .frame(width: 5, height: 5)
                    .offset(y: out ? -24 : -8)
                    .rotationEffect(.degrees(Double(i) * 45))
            }
        }
        .scaleEffect(out ? 0.6 : 1)
        .opacity(visible ? (out ? 0 : 1) : 0)
        .allowsHitTesting(false).accessibilityHidden(true)
        .onChange(of: on) { _, now in
            guard now, !still else { return }
            (out, visible) = (false, true)
            withAnimation(.easeOut(duration: 0.38)) { out = true } completion: { visible = false }
        }
    }
}

/// Shown once when the last planned activity of a week is done.
struct WeekDoneView: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.dismiss) private var dismiss
    var sessions: Int
    @State private var falling = false

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Image("Buddy").resizable().scaledToFit().frame(height: 220).accessibilityHidden(true).popIn()
            Text("That's the week done").font(.hero).multilineTextAlignment(.center).popIn(1)
            Text("\(sessions) activities done, nothing left on the plan.").foregroundStyle(Color.muted).multilineTextAlignment(.center).popIn(2)
            Spacer()
            Button("Nice") { dismiss() }.buttonStyle(FilledButton())
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { if !still { confetti } }
        .background(alignment: .top) { SkyScene(sky: .evening).frame(height: 360).ignoresSafeArea() }
        .background(Color.canvas)
        .sensoryFeedback(.success, trigger: falling)
        .onAppear { falling = true }
        .presentationDetents([.medium, .large])
    }

    private var confetti: some View {
        GeometryReader { g in
            ForEach(0..<36, id: \.self) { i in
                let x = Double((i * 73) % 100) / 100, wait = Double((i * 37) % 100) / 100
                RoundedRectangle(cornerRadius: 2)
                    .fill([Color.lavender, .rose, .lavenderSoft][i % 3])
                    .frame(width: 7, height: 12)
                    .rotationEffect(.degrees(falling ? Double(i * 97 % 720) : 0))
                    .position(x: g.size.width * x, y: falling ? g.size.height + 40 : -40)
                    .animation(.easeIn(duration: 1.6 + wait).delay(wait * 0.5), value: falling)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
