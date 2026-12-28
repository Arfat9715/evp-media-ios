import SwiftUI
import UIKit

/// Appearance designs (Settings -> Appearance). Liquid Glass Dark
/// is the approved default; the others recolour the accent, the
/// background glow and the glass tint across the whole app
/// (library, tab bar, settings and player controls).
enum EVPAppearanceTheme: String, CaseIterable, Identifiable {
    case liquidGlassDark
    case oceanGlass
    case violetGlass
    case emeraldGlass
    case roseGlass
    case goldenGlass
    case clearGlass
    case solidDark

    var id: String { rawValue }

    static var current: EVPAppearanceTheme {
        EVPAppearanceTheme(rawValue: UserDefaults.standard.string(forKey: "evp.appearanceTheme") ?? "")
            ?? .liquidGlassDark
    }

    var name: String {
        switch self {
        case .liquidGlassDark: return "Liquid Glass Dark"
        case .oceanGlass: return "Ocean Glass"
        case .violetGlass: return "Violet Glass"
        case .emeraldGlass: return "Emerald Glass"
        case .roseGlass: return "Rose Glass"
        case .goldenGlass: return "Golden Glass"
        case .clearGlass: return "Clear Glass"
        case .solidDark: return "Solid Dark"
        }
    }

    var detail: String {
        switch self {
        case .liquidGlassDark: return "Floating glass, orange accents"
        case .oceanGlass: return "Deep blue glass, cyan accents"
        case .violetGlass: return "Purple glass, violet accents"
        case .emeraldGlass: return "Green glass, emerald accents"
        case .roseGlass: return "Rose glass, pink accents"
        case .goldenGlass: return "Warm glass, golden accents"
        case .clearGlass: return "Colourless glass, white accents"
        case .solidDark: return "Calm dark, minimal glow"
        }
    }

    var accent: Color {
        switch self {
        case .liquidGlassDark: return Color(red: 1.0, green: 0.48, blue: 0.08)
        case .oceanGlass: return Color(red: 0.05, green: 0.55, blue: 1.0)
        case .violetGlass: return Color(red: 0.58, green: 0.30, blue: 1.0)
        case .emeraldGlass: return Color(red: 0.05, green: 0.78, blue: 0.45)
        case .roseGlass: return Color(red: 1.0, green: 0.30, blue: 0.55)
        case .goldenGlass: return Color(red: 1.0, green: 0.72, blue: 0.10)
        case .clearGlass: return Color(red: 0.92, green: 0.94, blue: 0.98)
        case .solidDark: return Color(red: 1.0, green: 0.48, blue: 0.08)
        }
    }

    var accentLight: Color {
        switch self {
        case .liquidGlassDark: return Color(red: 1.0, green: 0.65, blue: 0.22)
        case .oceanGlass: return Color(red: 0.35, green: 0.85, blue: 1.0)
        case .violetGlass: return Color(red: 0.80, green: 0.58, blue: 1.0)
        case .emeraldGlass: return Color(red: 0.40, green: 1.0, blue: 0.70)
        case .roseGlass: return Color(red: 1.0, green: 0.58, blue: 0.78)
        case .goldenGlass: return Color(red: 1.0, green: 0.85, blue: 0.40)
        case .clearGlass: return .white
        case .solidDark: return Color(red: 1.0, green: 0.65, blue: 0.22)
        }
    }

    var background: Color {
        switch self {
        case .liquidGlassDark: return Color(red: 0.035, green: 0.03, blue: 0.055)
        case .oceanGlass: return Color(red: 0.015, green: 0.045, blue: 0.09)
        case .violetGlass: return Color(red: 0.055, green: 0.025, blue: 0.10)
        case .emeraldGlass: return Color(red: 0.015, green: 0.07, blue: 0.05)
        case .roseGlass: return Color(red: 0.09, green: 0.025, blue: 0.05)
        case .goldenGlass: return Color(red: 0.09, green: 0.06, blue: 0.015)
        case .clearGlass: return Color(red: 0.04, green: 0.04, blue: 0.045)
        case .solidDark: return Color(red: 0.02, green: 0.02, blue: 0.025)
        }
    }

    /// Background glow colours (top-trailing / bottom-leading).
    var glowA: Color { accent }
    var glowB: Color {
        switch self {
        case .liquidGlassDark: return .purple
        case .oceanGlass: return Color(red: 0.0, green: 0.85, blue: 0.85)
        case .violetGlass: return Color(red: 1.0, green: 0.35, blue: 0.85)
        case .emeraldGlass: return Color(red: 0.1, green: 0.85, blue: 0.75)
        case .roseGlass: return Color(red: 0.65, green: 0.30, blue: 1.0)
        case .goldenGlass: return Color(red: 1.0, green: 0.45, blue: 0.10)
        case .clearGlass: return Color(red: 0.55, green: 0.60, blue: 0.70)
        case .solidDark: return Color(red: 0.25, green: 0.25, blue: 0.30)
        }
    }

    var glowOpacity: Double { self == .solidDark ? 0.05 : 0.24 }

    /// Tint baked into every glass surface. Nil for the approved
    /// default, so Liquid Glass Dark looks exactly as before.
    var glassTint: Color? {
        switch self {
        case .liquidGlassDark, .clearGlass: return nil
        case .solidDark: return Color(red: 0.10, green: 0.10, blue: 0.12)
        default: return accent
        }
    }

    /// Clear Glass uses Apple's clearer glass variant.
    var usesClearGlass: Bool { self == .clearGlass }
}

enum EVPTheme {
    /// Accent colour of the chosen appearance (orange by default).
    static var orange: Color { EVPAppearanceTheme.current.accent }
    static var orangeLight: Color { EVPAppearanceTheme.current.accentLight }
    static var background: Color { EVPAppearanceTheme.current.background }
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
/// When the label already carries iOS 26 *interactive* Liquid Glass
/// (`interactiveGlass: true`), the system itself does the press
/// scale/bounce, shimmer and touch illumination, so the custom
/// scale is skipped there — stacking both double-squishes the
/// button. On iOS 17-25 (no interactive glass) the custom scale
/// stays, so press feedback never disappears.
struct GlassPressStyle: ButtonStyle {
    var interactiveGlass: Bool = false
    func makeBody(configuration: Configuration) -> some View {
        if interactiveGlass, #available(iOS 26.0, *) {
            configuration.label
        } else {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.94 : 1)
                .opacity(configuration.isPressed ? 0.85 : 1)
                .animation(EVPAnimation.snappy, value: configuration.isPressed)
        }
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
    /// Interactive Liquid Glass (iOS 26): the surface itself reacts
    /// to touch — press scale/bounce, shimmer, illumination under
    /// the finger and drag response, like Apple's own glass
    /// buttons. For tappable controls only; bars, cards, titles
    /// and popups stay plain glass. No effect on iOS 17-25, where
    /// the material fallback + GlassPressStyle carry the feedback.
    var interactive: Bool = false
    /// Apple morphing options (iOS 26): give the button and the
    /// options card it opens the SAME morphID in the same
    /// @Namespace, inside one GlassEffectContainer, and the
    /// system morphs the glass itself from button into card
    /// (and back) when the ID hands over — exactly how Apple's
    /// own glass buttons expand into their options. Only one
    /// of the pair carries the ID at a time. No effect on
    /// iOS 17-25, where matchedGeometryEffect does the morph.
    var morphID: String? = nil
    var morphNamespace: Namespace.ID? = nil
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, *) {
            // True Liquid Glass: NO opaque/black backing — glassEffect itself
            // refracts/blurs what is behind (video, library). Tint via glass.
            content
                .background { shape.fill(.white.opacity(raised ? 0.14 : 0.07)) }
                .glassEffect(glass, in: shape)
                .modifier(GlassMorphIDModifier(id: morphID,
                                               namespace: morphNamespace))
                .overlay(rim)
                .shadow(color: .black.opacity(raised ? 0.30 : 0.18), radius: raised ? 7 : 14, y: raised ? 3 : 6)
        } else {
            // Fallback: real blur material only, faint tint, no black fill.
            content
                .background { shape.fill(.ultraThinMaterial) }
                .background {
                    if let tint { shape.fill(tint.opacity(0.18)) }
                    else if let themeTint = EVPAppearanceTheme.current.glassTint {
                        shape.fill(themeTint.opacity(0.14))
                    }
                }
                .background { if raised { shape.fill(.white.opacity(0.14)) } }
                .overlay(rim)
                .shadow(color: .black.opacity(raised ? 0.32 : 0.20), radius: raised ? 8 : 16, y: raised ? 3 : 7)
        }
    }
    @available(iOS 26.0, *)
    private var glass: Glass {
        let theme = EVPAppearanceTheme.current
        var glass = theme.usesClearGlass ? Glass.clear : Glass.regular
        if let tint {
            glass = glass.tint(tint.opacity(0.35))
        } else if let themeTint = theme.glassTint {
            glass = glass.tint(themeTint.opacity(0.22))
        }
        if interactive { glass = glass.interactive() }
        return glass
    }
    private var rim: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(LinearGradient(colors: raised ? [.white.opacity(0.65), .white.opacity(0.22), .black.opacity(0.16), .white.opacity(0.35)] : [.white.opacity(0.35), .white.opacity(0.10), .black.opacity(0.08), .white.opacity(0.18)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: raised ? 1.2 : 1)
            .allowsHitTesting(false)
    }
}

extension View {
    func liquidGlass(cornerRadius: CGFloat = 24, tint: Color? = nil, raised: Bool = false,
                     interactive: Bool = false,
                     morphID: String? = nil,
                     morphNamespace: Namespace.ID? = nil) -> some View {
        modifier(GlassModifier(cornerRadius: cornerRadius, tint: tint, raised: raised,
                               interactive: interactive,
                               morphID: morphID, morphNamespace: morphNamespace))
    }
}

/// Applies glassEffectID when a morph identity is given
/// (iOS 26 only; a no-op everywhere else).
struct GlassMorphIDModifier: ViewModifier {
    var id: String?
    var namespace: Namespace.ID?
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), let id, let namespace {
            content.glassEffectID(id, in: namespace)
        } else {
            content
        }
    }
}

/// One GlassEffectContainer around the whole player surface,
/// so a glass button and the options card it morphs into are
/// always in the same container (Apple's requirement for the
/// morph). Spacing is kept tiny so neighbouring controls do
/// not liquid-merge into each other — only the same-ID pair
/// morphs. Plain passthrough on iOS 17-25.
struct MorphGlassContainerModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 4) { content }
        } else {
            content
        }
    }
}

extension View {
    func morphGlassContainer() -> some View {
        modifier(MorphGlassContainerModifier())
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
                .liquidGlass(cornerRadius: size / 2, tint: tint, raised: raised, interactive: true)
                .frame(width: max(size, 44), height: max(size, 44))
                .contentShape(Circle())
        }
        .buttonStyle(GlassPressStyle(interactiveGlass: true))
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
