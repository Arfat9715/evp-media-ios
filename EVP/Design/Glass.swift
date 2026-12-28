import SwiftUI
import UIKit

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

/// Apple Gallery-style elastic drag, per individual button/pill only
/// (never a whole bar/capsule): pulling that one control
/// moves and stretches it slightly toward the finger (rubber-band,
/// capped so it never travels far), and letting go springs it back
/// with a soft bounce. It is a *simultaneous* gesture with a small
/// minimum distance, so a plain tap still fires the button exactly
/// as before, and dragging off the control and releasing still
/// cancels the tap like a native iOS button. Player swipe gestures
/// live on the surface underneath and are untouched.
struct ElasticDragModifier: ViewModifier {
    /// Furthest the control can be pulled from its resting place.
    var maxOffset: CGFloat = 14
    /// Extra stretch along the drag direction at full pull.
    var stretch: CGFloat = 0.06
    var enabled: Bool = true

    @State private var offset: CGSize = .zero
    @State private var pull: CGSize = .zero  // raw finger translation

    func body(content: Content) -> some View {
        content
            .scaleEffect(x: scaleX, y: scaleY, anchor: anchor)
            .offset(offset)
            .simultaneousGesture(
                DragGesture(minimumDistance: 24)  // remote/real taps drift a few pt; below this the button tap must win
                    .onChanged { value in
                        guard enabled else { return }
                        let t = value.translation
                        pull = t
                        // Rubber band: follows the finger at first,
                        // then resists, asymptotically capped.
                        offset = CGSize(
                            width: maxOffset * CGFloat(tanh(Double(t.width * 0.35 / maxOffset))),
                            height: maxOffset * CGFloat(tanh(Double(t.height * 0.35 / maxOffset))))
                    }
                    .onEnded { _ in
                        withAnimation(.spring(response: 0.38, dampingFraction: 0.55)) {
                            offset = .zero
                            pull = .zero
                        }
                    }
            )
            .onChange(of: enabled) { _, isEnabled in
                if !isEnabled {
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.55)) {
                        offset = .zero
                        pull = .zero
                    }
                }
            }
    }

    private var scaleX: CGFloat {
        1 + stretch * min(abs(pull.width) / 60, 1)
    }
    private var scaleY: CGFloat {
        1 + stretch * min(abs(pull.height) / 60, 1)
    }
    /// Anchor on the side opposite the pull (dominant axis only),
    /// so the control stretches *toward* the finger instead of
    /// growing evenly in every direction.
    private var anchor: UnitPoint {
        if abs(pull.width) >= abs(pull.height) {
            return UnitPoint(x: pull.width > 0 ? 0 : 1, y: 0.5)
        }
        return UnitPoint(x: 0.5, y: pull.height > 0 ? 0 : 1)
    }
}

extension View {
    func elasticDrag(maxOffset: CGFloat = 14, stretch: CGFloat = 0.06,
                     enabled: Bool = true) -> some View {
        modifier(ElasticDragModifier(maxOffset: maxOffset, stretch: stretch,
                                     enabled: enabled))
    }
}

/// Liquid Glass surface. Uses the real iOS 26 glassEffect when available,
/// and a material + specular rim fallback on earlier systems so the
/// design still reads as floating glass everywhere.
struct GlassModifier: ViewModifier {
    var cornerRadius: CGFloat = 24
    var tint: Color? = nil
    /// Raised control sitting INSIDE another glass surface (the
    /// bottom bar): slightly brighter fill, stronger specular rim
    /// and a tighter shadow, so each button stays recognisable as
    /// its own piece of glass instead of merging flat into the bar.
    var raised: Bool = false
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, *) {
            // True Liquid Glass: NO opaque/black backing — glassEffect itself
            // refracts/blurs what is behind (video, library). Tint via glass.
            content
                .background { if raised { shape.fill(.white.opacity(0.14)) } }
                .glassEffect(tint.map { Glass.regular.tint($0.opacity(0.35)) } ?? .regular, in: shape)
                .overlay(rim)
                .shadow(color: .black.opacity(raised ? 0.30 : 0.18), radius: raised ? 7 : 14, y: raised ? 3 : 6)
        } else {
            // Fallback: real blur material only, faint tint, no black fill.
            content
                .background { shape.fill(.ultraThinMaterial) }
                .background { if let tint { shape.fill(tint.opacity(0.18)) } }
                .background { if raised { shape.fill(.white.opacity(0.14)) } }
                .overlay(rim)
                .shadow(color: .black.opacity(raised ? 0.32 : 0.20), radius: raised ? 8 : 16, y: raised ? 3 : 7)
        }
    }
    private var rim: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(LinearGradient(colors: raised ? [.white.opacity(0.65), .white.opacity(0.22), .black.opacity(0.16), .white.opacity(0.35)] : [.white.opacity(0.35), .white.opacity(0.10), .black.opacity(0.08), .white.opacity(0.18)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: raised ? 1.2 : 1)
            .allowsHitTesting(false)
    }
}

extension View {
    func liquidGlass(cornerRadius: CGFloat = 24, tint: Color? = nil, raised: Bool = false) -> some View {
        modifier(GlassModifier(cornerRadius: cornerRadius, tint: tint, raised: raised))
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
    var raised: Bool = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            PhIcon(name: icon, size: iconSize)
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .liquidGlass(cornerRadius: size / 2, tint: tint, raised: raised)
                .frame(width: max(size, 44), height: max(size, 44))
                .contentShape(Circle())
        }
        .buttonStyle(GlassPressStyle())
        .elasticDrag()
    }
}

/// Resign whatever text field is first responder, wherever it lives.
/// Switching tabs replaces the whole tab view (`.id(tab)` in RootView),
/// and SwiftUI does not reliably take the keyboard down with a removed
/// TextField — it stayed floating over the next tab/screen. Every tab
/// switch, navigation push/pop and picker presentation calls this first.
func evpDismissKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                    to: nil, from: nil, for: nil)
}

func formatTime(_ seconds: TimeInterval) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let total = Int(seconds.rounded())
    let h = total / 3600, m = (total % 3600) / 60, s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s)
                 : String(format: "%d:%02d", m, s)
}
