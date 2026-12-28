import SwiftUI

enum EVPTheme {
    static let orange = Color(red: 1.0, green: 0.48, blue: 0.08)
    static let orangeLight = Color(red: 1.0, green: 0.65, blue: 0.22)
    static let background = Color(red: 0.035, green: 0.03, blue: 0.055)
}

/// One size system for every bar/capsule in the app, so the top bar,
/// bottom capsule, search bar, tab bar and cards all resize equally.
enum EVPMetrics {
    static let barRadius: CGFloat = 26        // bottom capsule, search bar
    static let cardRadius: CGFloat = 24       // cards, banners, sheets
    static let pillHeight: CGFloat = 36       // Audio / CC / speed pills
    static let pillRadius: CGFloat = 18
    static let pillIcon: CGFloat = 17
    static let topButtonCompact: CGFloat = 40 // portrait: back/rotate/lock/…
    static let topButton: CGFloat = 44        // landscape
    static let topIconCompact: CGFloat = 22   // bolder-looking Fill icons
    static let topIcon: CGFloat = 24
    static let barPadding: CGFloat = 14
}

/// Apple-style motion: one spring everywhere, so every bar, pill and
/// button moves with the same smooth feel.
enum EVPAnimation {
    static let spring = Animation.spring(response: 0.38, dampingFraction: 0.86)
    static let snappy = Animation.spring(response: 0.28, dampingFraction: 0.82)
    static let fade = Animation.easeOut(duration: 0.25)
}

/// Press feedback like native iOS controls: gentle scale, spring back.
struct GlassPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(EVPAnimation.snappy, value: configuration.isPressed)
    }
}

/// Liquid Glass surface. Uses the real iOS 26 glassEffect when available,
/// and a material + specular rim fallback on earlier systems so the
/// design still reads as floating glass everywhere.
struct GlassModifier: ViewModifier {
    var cornerRadius: CGFloat = 24
    var tint: Color? = nil

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .background(tint?.opacity(0.35) ?? Color.clear)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(rim)
                .shadow(color: .black.opacity(0.30), radius: 16, y: 7)
        } else {
            content
                .background((tint ?? Color.white).opacity(tint == nil ? 0.06 : 0.28),
                            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(rim)
                .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
        }
    }

    private var rim: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(
                LinearGradient(colors: [.white.opacity(0.70), .white.opacity(0.10),
                                        .white.opacity(0.06), .white.opacity(0.32)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 1.2)
    }
}

extension View {
    func liquidGlass(cornerRadius: CGFloat = 24, tint: Color? = nil) -> some View {
        modifier(GlassModifier(cornerRadius: cornerRadius, tint: tint))
    }
}

/// Phosphor Fill icon (bundled SVG, template-rendered). See CREDITS.md.
struct PhIcon: View {
    let name: String
    var size: CGFloat = 22
    var body: some View {
        Image("ph-\(name)")
            .resizable()
            .renderingMode(.template)
            .scaledToFit()
            .frame(width: size, height: size)
    }
}

struct GlassCircleButton: View {
    let icon: String
    var size: CGFloat = 46
    var iconSize: CGFloat = 21
    var tint: Color? = nil
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            PhIcon(name: icon, size: iconSize)
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .liquidGlass(cornerRadius: size / 2, tint: tint)
                .contentShape(Circle())
        }
        .buttonStyle(GlassPressStyle())
    }
}

func formatTime(_ seconds: TimeInterval) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let total = Int(seconds.rounded())
    let h = total / 3600, m = (total % 3600) / 60, s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s)
                 : String(format: "%d:%02d", m, s)
}
