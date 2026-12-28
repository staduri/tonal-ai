import SwiftUI

/// The only gaps on a screen: 8 inside a group, 16 at the edges and inside cards, 24 between groups.
enum Space {
    static let tight: CGFloat = 8
    static let edge: CGFloat = 16
    static let gap: CGFloat = 16
    static let section: CGFloat = 24
    /// The least height of anything that can be tapped.
    static let touch: CGFloat = 48
}

/// The only four text sizes. Weight and colour may change, size may not.
extension Font {
    /// The one thing to read first. Once per screen.
    static let hero = Font.system(.title, design: .rounded, weight: .bold)
    static let heading = Font.system(.title3, design: .rounded, weight: .semibold)
    static let strong = Font.body.weight(.semibold)
    static let small = Font.footnote
}

/// Forms and lists whose rows are the same colour as the cards. iOS's own rows turn a flat grey in dark mode.
/// Every row is at least `Space.touch` tall here, so rows must not add their own minimum height on top of the row's insets.
struct CardForm<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { Form { Group { content }.listRowBackground(Color.card) }.environment(\.defaultMinListRowHeight, Space.touch) }
}

struct CardList<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { List { Group { content }.listRowBackground(Color.card) }.environment(\.defaultMinListRowHeight, Space.touch) }
}
