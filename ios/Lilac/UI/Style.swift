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

private extension Color {
    init(_ light: UInt32, _ dark: UInt32) {
        func color(_ v: UInt32) -> UIColor {
            UIColor(red: CGFloat(v >> 16 & 0xFF) / 255, green: CGFloat(v >> 8 & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
        }
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? color(dark) : color(light) })
    }
}

/// The time of day, as a sky. Pale enough in light mode and deep enough in dark mode for ink on top of it.
enum Sky {
    case morning, day, evening, night

    init(minute: Int) {
        switch minute {
        case 5 * 60..<11 * 60: self = .morning
        case 11 * 60..<17 * 60: self = .day
        case 17 * 60..<21 * 60: self = .evening
        default: self = .night
        }
    }

    fileprivate var colors: [Color] {
        switch self {
        case .morning: [Color(0xFFD9C7, 0x4A2B46), Color(0xF3D3EC, 0x35234F)]
        case .day: [Color(0xBFD6FF, 0x1E2F5C), Color(0xD9CCFF, 0x33265C)]
        case .evening: [Color(0xFFC3B0, 0x55263F), Color(0xDDB8F2, 0x3A2160)]
        case .night: [Color(0xB4B4EC, 0x14143A), Color(0xD2C3F5, 0x2A1D52)]
        }
    }

    fileprivate var light: Color {
        switch self {
        case .morning: Color(0xFFF1D6, 0xF2B99A)
        case .day: Color(0xFFFFFF, 0xC9D8FF)
        case .evening: Color(0xFFE3B8, 0xF08F7C)
        case .night: Color(0xFFFFFF, 0xE3DEFF)
        }
    }

    /// Where the sun or moon stands, from 0 to 1 across and down the scene.
    fileprivate var place: UnitPoint {
        switch self {
        case .morning: .init(x: 0.22, y: 0.44)
        case .day: .init(x: 0.74, y: 0.3)
        case .evening: .init(x: 0.8, y: 0.46)
        case .night: .init(x: 0.7, y: 0.3)
        }
    }
}

/// A drawn sky with low hills, edge to edge behind the top of a screen. It stands still and fades into the page.
struct SkyScene: View {
    var sky: Sky

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                LinearGradient(colors: sky.colors, startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [sky.light.opacity(0.9), sky.light.opacity(0)], center: sky.place, startRadius: 8, endRadius: w * 0.6)
                Circle().fill(sky.light).frame(width: 56, height: 56).position(x: w * sky.place.x, y: h * sky.place.y)
                hill(0.18).frame(width: w * 1.3, height: h * 0.7).position(x: w * 0.1, y: h * 0.92)
                hill(0.24).frame(width: w * 1.2, height: h * 0.6).position(x: w * 0.95, y: h * 0.98)
            }
            .frame(width: w, height: h).clipped()
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.6), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
        }
        .accessibilityHidden(true).allowsHitTesting(false)
    }

    private func hill(_ strength: Double) -> some View { Ellipse().fill(Color.lavender.opacity(strength)) }
}

extension View {
    /// Puts the sky behind the first `height` points of a scrolling page and up under the bar. It scrolls with the page and takes no room.
    func sky(_ sky: Sky, height: CGFloat = 320) -> some View {
        background(alignment: .top) {
            // Reaches far above the page so pulling down never shows an edge.
            VStack(spacing: 0) {
                sky.colors[0].frame(height: 600)
                SkyScene(sky: sky).frame(height: height + 160)
            }
            .padding(.top, -760)
        }
    }

    /// The other tabs: only a hint of the same light at the top.
    func glow() -> some View {
        background(alignment: .top) {
            LinearGradient(colors: [.lavender.opacity(0.22), .lavender.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: 280).ignoresSafeArea(edges: .top).accessibilityHidden(true)
        }
    }

    /// Frosted glass over the sky. Solid for anyone who asks iOS for less transparency or more contrast.
    func glass() -> some View { modifier(Glass()) }
}

private struct Glass: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24)
        content
            .background {
                if solid || contrast == .increased { shape.fill(Color.lavenderSoft) } else {
                    shape.fill(.regularMaterial).overlay(shape.fill(Color.lavender.opacity(0.1)))
                }
            }
            .overlay(shape.strokeBorder(Color.white.opacity(0.24)))
            .lifted()
    }
}
