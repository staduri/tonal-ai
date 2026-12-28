import SwiftUI

/// A stand-in for a whole page (or list) that is still loading: the real shape, greyed out, breathing gently.
/// Only for waits that hold up the page. A busy button or row keeps its spinner.
struct Skeleton: ViewModifier {
    /// What VoiceOver hears instead of the made-up text inside.
    var label: String
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var dim = false

    func body(content: Content) -> some View {
        content
            .redacted(reason: .placeholder)
            .opacity(dim && !still ? 0.5 : 1)
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .onAppear { pulse() }
            .onChange(of: still) { _, _ in pulse() }
    }

    private func pulse() {
        guard !still else { dim = false; return }
        withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) { dim = true }
    }
}

extension View {
    /// Shows this view as a placeholder while the real one loads. See `Skeleton`.
    func skeleton(_ label: String = "Loading") -> some View { modifier(Skeleton(label: label)) }
}
