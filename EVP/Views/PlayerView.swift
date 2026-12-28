import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

struct PlayerView: View {
    // Current video + the queue it came from. Previous/next in
    // the bottom controller walk this list (disabled at the
    // ends, no wrap); switching swaps the media in place so
    // fullscreen/orientation never tear down.
    let queue: [VideoItem]
    @State private var item: VideoItem
    @State private var url: URL
    @State private var queueIndex: Int
    @State private var switching = false
    @EnvironmentObject var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var controller: PlayerController

    @State private var controlsVisible = true
    @State private var locked = false
    @State private var manualOrientation = false
    @State private var didAutoOrient = false
    @State private var showAudio = false
    @State private var showSubtitles = false
    @State private var showSpeed = false
    @State private var showSubtitleStyle = false
    @State private var showInfo = false
    @State private var showEqualizer = false
    @State private var showSleepTimer = false
    @State private var showShare = false
    @State private var audioOnly = false
    // Fullscreen = immersive fill in the CURRENT orientation
    // (no rotation, no reload); Rotate (top) is the only
    // button that turns the screen. Entering remembers the
    // Fill/Fit choice so exiting restores it exactly.
    @State private var isFullscreen = false
    @State private var modeBeforeFullscreen: AspectMode = .fit

    /// Fill button cycles every video format/aspect mode,
    /// one per tap (toast names it): Fit -> Fill/Crop ->
    /// Stretch -> 16:9 -> 4:3 -> 21:9 -> 1:1 -> Original.
    enum AspectMode: String, CaseIterable {
        case fit, fill, stretch, r16x9, r4x3, r21x9, r1x1, original
        var label: String {
            switch self {
            case .fit: return "Fit"
            case .fill: return "Fill"
            case .stretch: return "Stretch"
            case .r16x9: return "16:9"
            case .r4x3: return "4:3"
            case .r21x9: return "21:9"
            case .r1x1: return "1:1"
            case .original: return "Original"
            }
        }
        /// Forced display aspect for the ratio modes.
        var ratio: CGFloat? {
            switch self {
            case .r16x9: return 16 / 9
            case .r4x3: return 4 / 3
            case .r21x9: return 21 / 9
            case .r1x1: return 1
            default: return nil
            }
        }
        var next: AspectMode {
            let all = AspectMode.allCases
            return all[(all.firstIndex(of: self)! + 1) % all.count]
        }
    }
    // Three-dot menu: custom Liquid Glass card that morphs out
    // of its button (matched geometry + spring), instead of the
    // native Menu, whose iOS 26 morph is not guaranteed and
    // does not exist at all on iOS 17-25. Loop / A-B expand
    // inline inside the card as a second level.
    @State private var showMoreMenu = false
    @State private var moreMenuSection: MoreMenuSection?
    @Namespace private var moreMenuNamespace
    @Namespace private var popupNamespace
    // Press-and-hold on the round Audio / CC / Speed buttons:
    // holding opens that button's small popup, dragging up
    // highlights an option, releasing selects it (like iOS
    // context menus). A plain tap still just toggles the popup.
    @State private var pressedPopupKind: SmallPopup?
    @State private var holdPopupKind: SmallPopup?
    @State private var holdHighlight: Int?
    @State private var holdTask: Task<Void, Never>?
    @State private var holdMoved = false

    enum MoreMenuSection { case loop, abRepeat }
    // Sleep timer: wall-clock deadline + 1s ticker for countdown.
    @State private var sleepDeadline: Date?
    @State private var sleepRemaining: TimeInterval = 0
    @State private var sleepTask: Task<Void, Never>?
    // A-B repeat points for the current video.
    @State private var abStart: TimeInterval?
    @State private var abEnd: TimeInterval?
    @Environment(\.scenePhase) private var scenePhase
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?
    @State private var gestureLabel: String?
    @State private var scrubTime: TimeInterval?
    @State private var hideTask: Task<Void, Never>?
    @State private var pendingTapTask: Task<Void, Never>?
    // Pan axis is locked once a swipe starts, and volume/
    // brightness are computed from their values at swipe start
    // (cumulative translation re-applied to the live value made
    // vertical swipes jump straight to 0%/100% and flip to seek).
    @State private var panMode: PanMode = .undecided
    @State private var panStartVolume: Float = 1
    @State private var panStartBrightness: CGFloat = 0.5
    @State private var indicator: GestureIndicator?
    @State private var indicatorTask: Task<Void, Never>?

    enum PanMode { case undecided, seek, brightness, volume }

    struct GestureIndicator: Equatable {
        enum Kind { case volume, brightness }
        let kind: Kind
        let value: Double  // 0...1
    }

    @AppStorage("evp.seekStep") private var seekStep = 10.0
    @AppStorage("evp.gesturesEnabled") private var gesturesEnabled = true
    @AppStorage("evp.rememberPosition") private var rememberPosition = true
    // Aspect mode (Fill button cycles it). Persisted across
    // videos/launches.
    @AppStorage("evp.aspectMode") private var aspectModeRaw = AspectMode.fit.rawValue
    private var aspectMode: AspectMode { AspectMode(rawValue: aspectModeRaw) ?? .fit }
    @AppStorage("evp.loopMode") private var loopModeRaw = LoopMode.off.rawValue
    @AppStorage("evp.backgroundAudio") private var backgroundAudio = true
    @AppStorage("evp.appLanguage") private var appLanguage = "en"
    @AppStorage("evp.subtitleSize") private var subtitleSize = 20.0
    @AppStorage("evp.subtitleColor") private var subtitleColor = "white"

    private var loopMode: LoopMode { LoopMode(rawValue: loopModeRaw) ?? .off }

    /// Bottom glass bar geometry, one source of truth so the
    /// bar, the Audio/CC/Speed popup, the three-dot card and
    /// the Info/EQ/Sleep cards can never disagree about where
    /// the bar's top edge is (they used to: every popup was
    /// capped 8-16pt too low and slid behind the bar).
    /// Portrait: 6pt above the safe-area bottom, clear of
    /// the home indicator. Landscape (user request): the bar
    /// sits down near the screen's rounded bottom corner
    /// with just a small 8pt gap below it, like Apple's own
    /// landscape player — the buttons themselves stay well
    /// above the home indicator, only the glass reaches low.
    private static let bottomBarGap: CGFloat = 6
    private static func bottomBarBottomPadding(landscape: Bool,
                                               insets: EdgeInsets) -> CGFloat {
        landscape ? 8 : bottomBarGap + insets.bottom
    }
    /// Capsule height: timeline row (44) + spacing + controller
    /// row (60 compact / 68) + vertical padding (6 / 12 x2).
    private static func bottomBarHeight(compact: Bool) -> CGFloat {
        compact ? 118 : 146
    }
    /// Distance from the physical bottom edge to the bar's
    /// top edge.
    private static func bottomBarTopFromBottom(compact: Bool,
                                               landscape: Bool,
                                               insets: EdgeInsets) -> CGFloat {
        bottomBarBottomPadding(landscape: landscape, insets: insets)
            + bottomBarHeight(compact: compact)
    }

    init(item: VideoItem, url: URL, queue: [VideoItem], resumeAt: TimeInterval) {
        let resolvedQueue = queue.isEmpty ? [item] : queue
        self.queue = resolvedQueue
        _item = State(initialValue: item)
        _url = State(initialValue: url)
        _queueIndex = State(initialValue: resolvedQueue.firstIndex { $0.id == item.id } ?? 0)
        _controller = StateObject(wrappedValue: PlayerController(url: url, resumeAt: resumeAt))
    }

    private var hasPrevious: Bool {
        queueIndex > 0 || (loopMode == .all && queue.count > 1)
    }
    private var hasNext: Bool {
        queueIndex < queue.count - 1 || (loopMode == .all && queue.count > 1)
    }

    private func goPrevious() {
        goToQueue(queueIndex > 0 ? queueIndex - 1 : queue.count - 1)
    }
    private func goNext() {
        goToQueue(queueIndex < queue.count - 1 ? queueIndex + 1 : 0)
    }

    private func goToQueue(_ target: Int) {
        guard !switching, queue.indices.contains(target) else { return }
        switching = true
        Task { @MainActor in
            defer { switching = false }
            let next = queue[target]
            do {
                let nextURL = try await store.playableURL(for: next)
                controller.load(url: nextURL,
                                resumeAt: store.resumePosition(for: next))
                item = next
                url = nextURL
                queueIndex = target
                scrubTime = nil
                abStart = nil
                abEnd = nil
                // New video, new shape: let it auto-orient again.
                manualOrientation = false
                didAutoOrient = false
                bindProgress()
                showControls()
            } catch {
                showToast("Could not open that video")
                showControls()
            }
        }
    }

    private func bindProgress() {
        let storeRef = store
        let itemID = item.id
        let remember = rememberPosition
        controller.onProgress = { [weak storeRef] position, duration in
            guard remember else { return }
            storeRef?.recordProgress(id: itemID, position: position, duration: duration)
        }
    }

    var body: some View {
        // This GeometryReader stays INSIDE the safe area on
        // purpose: ignoring the safe area makes its insets read
        // zero, so controls slid up under the status bar
        // (time/charge) and Dynamic Island. Real insets come
        // from here; the full physical screen size is the safe
        // size plus those insets, and the stack is offset back
        // to the screen corner so the video stays edge to edge.
        GeometryReader { geo in
        // Geometry insets drive the full-screen math, but when
        // the status bar is hidden they can read zero and the
        // top bar slides under the Dynamic Island / charge row
        // in portrait. The window's insets are always real, so
        // controls pad by whichever is larger.
        let geoInsets = geo.safeAreaInsets
        let windowInsets = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?
            .keyWindow?.safeAreaInsets ?? .zero
        let insets = EdgeInsets(
            top: max(geoInsets.top, windowInsets.top),
            leading: max(geoInsets.leading, windowInsets.left),
            bottom: max(geoInsets.bottom, windowInsets.bottom),
            trailing: max(geoInsets.trailing, windowInsets.right))
        let fullSize = CGSize(
            width: geo.size.width + geoInsets.leading + geoInsets.trailing,
            height: geo.size.height + geoInsets.top + geoInsets.bottom)
        let compact = fullSize.width < 560
        let landscape = fullSize.width > fullSize.height
        ZStack {
            Color.black
            // Video surface is always the full physical screen,
            // edge to edge, in both orientations. Controls below
            // are an overlay on top of it, never a layout sibling
            // that can shrink or move the picture on rotate.
            // Fill mode enlarges the surface box to the video's own
            // aspect so libVLC's fit-to-box picture covers the
            // screen; the overflow is clipped (crop, no stretch).
            // Fit mode is exactly the screen: whole video, bars.
            ZStack {
                Color.black
                VLCPlayerSurface(controller: controller)
                    .frame(width: surfaceSize(fullSize).width,
                           height: surfaceSize(fullSize).height)
                    // Stretch / ratio / Original modes reshape the
                    // rendered picture itself (non-uniform scale of
                    // the surface); Fit/Fill keep scale 1. No media
                    // reload, playback position untouched.
                    .scaleEffect(x: surfaceScale(fullSize).width,
                                 y: surfaceScale(fullSize).height)
                    .animation(EVPAnimation.spring, value: aspectModeRaw)
            }
            .frame(width: fullSize.width, height: fullSize.height)
            .clipped()
            if audioOnly {
                VStack(spacing: 14) {
                    PhIcon(name: "speaker-high", size: 54)
                        .foregroundStyle(EVPTheme.orangeLight)
                        .padding(26).liquidGlass(cornerRadius: 36, tint: EVPTheme.orange)
                    Text("Audio Only").font(.title3.bold()).foregroundStyle(.white)
                    Text(item.title).font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(2).multilineTextAlignment(.center)
                }
                .padding(.horizontal, 40)
                .frame(width: fullSize.width, height: fullSize.height)
                .background(Color.black)
                .allowsHitTesting(false)
            }
            gestureLayer(size: fullSize, insets: insets)
            if locked {
                VStack {
                    Spacer()
                    GlassCircleButton(icon: "lock-open", size: 48, iconSize: 23) {
                        locked = false
                        showControls()
                    }
                    .padding(.bottom, 36 + insets.bottom)
                }
                .padding(.leading, insets.leading)
                .padding(.trailing, insets.trailing)
                .frame(width: fullSize.width, height: fullSize.height)
            } else if controlsVisible {
                controls(compact: compact, landscape: landscape, insets: insets, fullSize: fullSize)
                    .zIndex(3)  // always above the gesture surface
                    .transition(.opacity.combined(with: .scale(scale: 0.985))
                        .combined(with: .offset(y: 8)))
            }
            if showMoreMenu, !locked {
                // Backdrop: dims the video like a native menu and
                // swallows every tap/pan, so tap-to-toggle and the
                // swipe gestures underneath can never fire while
                // the menu is open. Tapping anywhere outside the
                // card (including on the three-dot button itself)
                // closes it and restarts the auto-hide timer.
                Color.black.opacity(0.12)
                    .frame(width: fullSize.width, height: fullSize.height)
                    .contentShape(Rectangle())
                    .onTapGesture { closeMoreMenu() }
                    .transition(.opacity)
                    .zIndex(6)
                moreMenuCard(compact: compact, landscape: landscape,
                             insets: insets, fullSize: fullSize)
                    .zIndex(7)
            }
            if (showAudio || showSubtitles || showSpeed), !locked, controlsVisible {
                smallPopup(compact: compact, insets: insets, fullSize: fullSize).zIndex(8)
            }
            if (showInfo || showEqualizer || showSleepTimer), !locked {
                // Info / Equalizer / Sleep: small glass cards like
                // the three-dot menu, never a big sheet window.
                Color.black.opacity(0.12)
                    .frame(width: fullSize.width, height: fullSize.height)
                    .contentShape(Rectangle())
                    .onTapGesture { closeCardPopups() }
                    .transition(.opacity)
                    .zIndex(6)
                cardPopup(compact: compact, insets: insets, fullSize: fullSize)
                    .zIndex(7)
            }
            if let gestureLabel {
                Text(gestureLabel)
                    .font(.headline.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .liquidGlass(cornerRadius: 22)
                    // Centred in the safe rect (padding = insets),
                    // so it can never sit under the notch/island.
                    .padding(.leading, insets.leading)
                    .padding(.trailing, insets.trailing)
                    .padding(.top, insets.top)
                    .padding(.bottom, insets.bottom)
                    .frame(width: fullSize.width, height: fullSize.height)
                    .allowsHitTesting(false)
                    .zIndex(4)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
            if let indicator {
                // Volume/brightness feedback: icon, percent and a
                // bar, on the side being swiped (brightness left,
                // volume right), like the system HUD.
                let level = min(max(indicator.value, 0), 1)
                HStack {
                    if indicator.kind == .volume { Spacer() }
                    // Premium vertical Liquid Glass HUD, like the
                    // system volume/brightness pill: the fill rises
                    // smoothly with the finger, icon glows with level.
                    VStack(spacing: 10) {
                        ZStack {
                            Circle().fill(EVPTheme.orange.opacity(0.22 + 0.30 * level))
                                .frame(width: 46, height: 46)
                            PhIcon(name: indicator.kind == .volume ? "speaker-high" : "sun",
                                   size: 24)
                                .foregroundStyle(.white)
                                .scaleEffect(0.92 + 0.16 * level)
                        }
                        .shadow(color: EVPTheme.orange.opacity(0.45 * level), radius: 10)
                        ZStack(alignment: .bottom) {
                            Capsule().fill(.white.opacity(0.16))
                            Capsule()
                                .fill(LinearGradient(
                                    colors: [EVPTheme.orange, EVPTheme.orangeLight],
                                    startPoint: .bottom, endPoint: .top))
                                .frame(height: max(10, 104 * level))
                                .shadow(color: EVPTheme.orange.opacity(0.55), radius: 6)
                        }
                        .frame(width: 10, height: 104)
                        .overlay(alignment: .top) {
                            Capsule().fill(.white.opacity(0.35))
                                .frame(width: 3, height: 96).offset(x: -1.5, y: 4)
                                .allowsHitTesting(false)
                        }
                        Text("\(Int((level * 100).rounded()))%")
                            .font(.headline.bold()).foregroundStyle(.white)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        Text(indicator.kind == .volume ? "VOLUME" : "BRIGHTNESS")
                            .font(.system(size: 9, weight: .bold))
                            .tracking(1.4)
                            .foregroundStyle(.white.opacity(0.65))
                    }
                    // Fixed size for BOTH HUDs: the VOLUME and
                    // BRIGHTNESS labels have different text widths,
                    // which made one HUD thicker than the other.
                    // Same width and height, whichever is swiped.
                    .frame(width: 92, height: 216)
                    .animation(.spring(response: 0.22, dampingFraction: 0.9),
                               value: indicator.value)
                    .padding(.horizontal, 16).padding(.vertical, 16)
                    .liquidGlass(cornerRadius: 32)
                    if indicator.kind == .brightness { Spacer() }
                }
                // Side-specific insets: brightness hugs the leading
                // edge, volume the trailing edge, and whichever side
                // carries the notch in landscape gets its full inset
                // plus a margin. Top/bottom insets centre the HUD in
                // the safe rect, below the Dynamic Island in portrait
                // and above the home indicator in both orientations.
                .padding(.leading, 16 + insets.leading)
                .padding(.trailing, 16 + insets.trailing)
                .padding(.top, insets.top)
                .padding(.bottom, insets.bottom)
                .frame(width: fullSize.width, height: fullSize.height)
                .allowsHitTesting(false)
                .zIndex(5)
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
            if let toast {
                VStack {
                    Text(toast)
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                        .lineLimit(3).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 420)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .liquidGlass(cornerRadius: 20, tint: EVPTheme.orange)
                        .padding(.top, insets.top + 64)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.leading, insets.leading)
                .padding(.trailing, insets.trailing)
                .frame(width: fullSize.width, height: fullSize.height)
                .allowsHitTesting(false)
                .zIndex(20)  // toast always on top (screenshot etc.)
            }
            if sleepDeadline != nil, controlsVisible, !locked {
                VStack {
                    HStack(spacing: 7) {
                        PhIcon(name: "moon", size: 15)
                        Text(formatTime(sleepRemaining))
                            .font(.caption.bold()).monospacedDigit()
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .liquidGlass(cornerRadius: 18, tint: EVPTheme.orange)
                    .padding(.top, insets.top + 64)
                    Spacer()
                }
                .padding(.leading, insets.leading)
                .padding(.trailing, insets.trailing)
                .frame(width: fullSize.width, height: fullSize.height)
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
            if let error = controller.errorMessage {
                VStack(spacing: 14) {
                    PhIcon(name: "info", size: 40).foregroundStyle(EVPTheme.orangeLight)
                    Text("Could not play this video").font(.headline).foregroundStyle(.white)
                    Text(error).font(.subheadline).foregroundStyle(.white.opacity(0.7))
                        .multilineTextAlignment(.center)
                    Button("Close") { dismiss() }
                        .font(.headline).foregroundStyle(.white)
                        .padding(.horizontal, 22).padding(.vertical, 10)
                        .liquidGlass(cornerRadius: 22, tint: EVPTheme.orange, interactive: true)
                }
                .padding(28)
                .frame(maxWidth: 420)
                .liquidGlass(cornerRadius: 28)
                .padding(.leading, 32 + insets.leading)
                .padding(.trailing, 32 + insets.trailing)
                .frame(width: fullSize.width, height: fullSize.height)
            }
        }
        .frame(width: fullSize.width, height: fullSize.height)
        // iOS 26: one GlassEffectContainer for the whole player,
        // so the three-dot / Audio / CC / Speed buttons morph
        // into their options cards with Apple's own glass morph
        // (glassEffectID handover). Passthrough on iOS 17-25.
        .morphGlassContainer()
        // Pin to safe-area origin first: without this SwiftUI
        // centres the oversized stack in the safe rect, and in
        // landscape (notch inset on one side only) the whole
        // picture shifted/cropped toward the notch side.
        .frame(width: geo.size.width, height: geo.size.height,
               alignment: .topLeading)
        // Shift from the safe-area origin back to the physical
        // screen corner: video full-screen, controls inset.
        .offset(x: -geoInsets.leading, y: -geoInsets.top)
        }
        .preferredColorScheme(.dark)
        .tint(EVPTheme.orange)
        .statusBarHidden(!controlsVisible || locked)
        .onAppear {
            bindProgress()
            setupRemoteCommands()
            updateNowPlaying()
            showControls()
        }
        .onDisappear {
            holdTask?.cancel()
            sleepTask?.cancel()
            sleepTask = nil
            teardownRemoteCommands()
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            controller.stop()
            setOrientation(.portrait)
        }
        .onChange(of: controller.isPlaying) { _, playing in
            if !playing { showControls() }  // pause/end: controls return, stay
            updateNowPlaying()
        }
        .onChange(of: controller.videoAspect) { _, aspect in
            autoOrient(aspect: aspect)
        }
        .onChange(of: controller.totalTime) { _, total in
            if total > 0 { controller.prefetchThumbnails() }
        }
        .animation(EVPAnimation.spring, value: controlsVisible)
        .animation(EVPAnimation.spring, value: gestureLabel)
        .animation(EVPAnimation.spring, value: indicator)
        .animation(EVPAnimation.spring, value: toast)
        .sheet(isPresented: $showShare) { ShareSheet(items: [url]) }
        .onChange(of: controlsVisible) { _, visible in
            // Controls gone (lock, auto-hide) => menu gone too.
            if !visible { showMoreMenu = false; showAudio = false; showSubtitles = false; showSpeed = false; showSubtitleStyle = false; showInfo = false; showEqualizer = false; showSleepTimer = false }
        }
        .onChange(of: controller.hasEnded) { _, ended in
            if ended { handlePlaybackEnded() }
        }
        .onChange(of: controller.currentTime) { _, time in
            // A-B repeat: jump back to A when B is reached.
            if let abStart, let abEnd, abEnd > abStart,
               time >= abEnd, controller.isPlaying {
                controller.seek(to: abStart)
            }
            updateNowPlaying()
        }
        .onChange(of: scenePhase) { _, phase in
            handleScenePhase(phase)
        }
    }

    // MARK: - Controls (no logo over video, no Settings button)

    private func controls(compact: Bool, landscape: Bool, insets: EdgeInsets, fullSize: CGSize) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: compact ? 8 : 12) {
                GlassCircleButton(icon: "caret-left", size: compact ? EVPMetrics.topButtonCompact : EVPMetrics.topButton,
                              iconSize: compact ? EVPMetrics.topIconCompact : EVPMetrics.topIcon) { dismiss() }
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.subheadline.bold()).foregroundStyle(.white)
                        .lineLimit(compact ? 1 : 2).truncationMode(.tail)
                    Text("\(item.formatBadge) · \(item.folderName)")
                        .font(.caption).foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1).minimumScaleFactor(0.8).truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .frame(minHeight: compact ? EVPMetrics.topButtonCompact : EVPMetrics.topButton)
                // Glass blur behind the file name/title, as
                // before: real Liquid Glass (not a black box),
                // same height as the top round buttons.
                .liquidGlass(cornerRadius: (compact ? EVPMetrics.topButtonCompact
                                                   : EVPMetrics.topButton) / 2)
                .layoutPriority(0)
                // Landscape has the extra width, so Audio Only
                // also gets its own top button there, beside
                // Rotate/Lock/three-dot. In portrait it stays
                // inside the three-dot menu only, so the title
                // keeps its room. Same state either way.
                if landscape {
                    GlassCircleButton(icon: "speaker-high", size: compact ? EVPMetrics.topButtonCompact : EVPMetrics.topButton,
                                  iconSize: compact ? EVPMetrics.topIconCompact : EVPMetrics.topIcon,
                                  tint: audioOnly ? EVPTheme.orange : nil) { toggleAudioOnly() }
                        .accessibilityLabel("Audio Only")
                        .accessibilityAddTraits(audioOnly ? [.isSelected] : [])
                }
                // Rotate sits beside Lock, as approved.
                GlassCircleButton(icon: "arrows-clockwise", size: compact ? EVPMetrics.topButtonCompact : EVPMetrics.topButton,
                              iconSize: compact ? EVPMetrics.topIconCompact : EVPMetrics.topIcon) { toggleOrientation(landscape: landscape) }
                GlassCircleButton(icon: "lock", size: compact ? EVPMetrics.topButtonCompact : EVPMetrics.topButton,
                              iconSize: compact ? EVPMetrics.topIconCompact : EVPMetrics.topIcon) {
                    locked = true
                    controlsVisible = false
                }
                // Three-dot button: opens the custom glass card
                // (moreMenuCard) with a morph/spring from this
                // exact circle. The translucent shape behind the
                // icon is the matched-geometry source; when the
                // menu opens it hands over to the card's shape,
                // so the glass itself grows out of the button
                // (Liquid Glass morph feel on iOS 17+, where the
                // native Menu has no such animation).
                Button { toggleMoreMenu() } label: {
                    PhIcon(name: "dots-three-vertical",
                           size: compact ? EVPMetrics.topIconCompact : EVPMetrics.topIcon)
                        .foregroundStyle(.white)
                        .frame(width: compact ? EVPMetrics.topButtonCompact : EVPMetrics.topButton,
                               height: compact ? EVPMetrics.topButtonCompact : EVPMetrics.topButton)
                        .background {
                            // iOS 17-25 morph source; on iOS 26 the
                            // glassEffectID below does the morph.
                            if #available(iOS 26.0, *) {
                            } else if !showMoreMenu {
                                RoundedRectangle(
                                    cornerRadius: (compact ? EVPMetrics.topButtonCompact
                                                           : EVPMetrics.topButton) / 2,
                                    style: .continuous)
                                    .fill(.white.opacity(0.08))
                                    .matchedGeometryEffect(id: "evp-more-menu",
                                                           in: moreMenuNamespace)
                            }
                        }
                        .liquidGlass(cornerRadius: (compact ? EVPMetrics.topButtonCompact : EVPMetrics.topButton) / 2, interactive: true,
                                     morphID: showMoreMenu ? nil : "evp-more-menu",
                                     morphNamespace: moreMenuNamespace)
                        .contentShape(Circle())
                }
                .buttonStyle(GlassPressStyle(interactiveGlass: true))
                .accessibilityLabel("More options")
                .accessibilityAddTraits(showMoreMenu ? [.isSelected] : [])
            }
            .padding(.leading, (compact ? 12 : 16) + insets.leading)
            .padding(.trailing, (compact ? 12 : 16) + insets.trailing)
            .padding(.top, 10 + insets.top)

            // No centre transport row: play/pause and previous/
            // next live in the bottom capsule (the controller), so
            // the picture itself stays clear and there is only
            // one set of transport buttons to look for.
            Spacer().allowsHitTesting(false)

            // Landscape + three-dot (or Audio/CC/Speed popup)
            // open: the bottom glass bar goes away for as long
            // as the card is open, so the card gets the full
            // height and no row hides behind the bar. Closing
            // the card brings it straight back. Portrait keeps
            // the bar. The capsule is REMOVED, not just faded:
            // opacity 0 on iOS 26 Liquid Glass inside the
            // GlassEffectContainer still rendered the bar in
            // the Revyl v9 test. A clear placeholder of the
            // same height keeps the top bar from jumping.
            // During a press-hold-drag on Audio/CC/Speed the
            // bar stays (the finger is on its pill and the
            // drag must not lose its view); it hides on
            // release if the popup stays open.
            let popupOpen = showAudio || showSubtitles || showSpeed
            let hideBottomBar = landscape
                && (showMoreMenu || (popupOpen && holdPopupKind == nil))
            Group {
                if hideBottomBar {
                    Color.clear
                        .frame(height: Self.bottomBarHeight(compact: compact))
                        .accessibilityHidden(true)
                        .transition(.opacity)
                } else {
                    bottomCapsule(compact: compact, landscape: landscape,
                                  insets: insets, fullSize: fullSize)
                        .transition(.opacity.combined(with: .offset(y: 24)))
                }
            }
            .padding(.leading, (compact ? 12 : 16) + insets.leading)
            .padding(.trailing, (compact ? 12 : 16) + insets.trailing)
            .padding(.bottom, Self.bottomBarBottomPadding(landscape: landscape,
                                                           insets: insets))
            .animation(.spring(response: 0.36, dampingFraction: 0.86),
                       value: hideBottomBar)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// One Audio Only toggle shared by the three-dot row
    /// (portrait + landscape) and the landscape top button,
    /// so both always show/flip the same state.
    private func toggleAudioOnly() {
        audioOnly.toggle()
        if audioOnly {
            backgroundAudio = true
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
            if !controller.isPlaying { controller.play() }
        }
        showToast(audioOnly ? "Audio Only · background play on" : "Audio Only off")
    }

    // MARK: - Three-dot menu (Liquid Glass morph card)

    private func toggleMoreMenu() {
        if showMoreMenu { closeMoreMenu() } else { openMoreMenu() }
    }

    private func openMoreMenu() {
        moreMenuSection = nil
        // Pause auto-hide while the menu is open: controls (and
        // the button the card morphs from) must stay put.
        hideTask?.cancel()
        controlsVisible = true
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) {
            showMoreMenu = true
        }
    }

    private func closeMoreMenu() {
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
            showMoreMenu = false
        }
        // Menu closed: the normal auto-hide timer runs again.
        showControls()
    }

    /// The card itself: anchored under the three-dot button at
    /// the top-trailing corner, inside the safe area in both
    /// orientations (notch / Dynamic Island / home indicator
    /// all come from `insets`). It grows out of the button via
    /// the matched-geometry glass shape plus a spring
    /// scale/opacity from the top-trailing corner, and shrinks
    /// back into the button on close. In landscape the card is
    /// height-capped and scrolls, so no row is ever clipped
    /// off-screen. All eight actions are the exact ones the
    /// native Menu used to run.
    private func moreMenuCard(compact: Bool, landscape: Bool,
                              insets: EdgeInsets, fullSize: CGSize) -> some View {
        let buttonSize = compact ? EVPMetrics.topButtonCompact : EVPMetrics.topButton
        let cardWidth = min(landscape ? 282 : 268,
                            fullSize.width - insets.leading - insets.trailing
                                - 2 * (compact ? 12 : 16))
        let top = insets.top + 10 + max(buttonSize, 44) + 8
        // Landscape: the bottom glass bar hides while this
        // menu is open, so the card may use the height down
        // to the bottom padding — every row (A-B included)
        // reachable without scrolling past the bar. Portrait
        // keeps the bar, so the card still caps above it.
        // Either way the card scrolls inside its cap.
        let barTopFromBottom = landscape
            ? Self.bottomBarBottomPadding(landscape: true, insets: insets)
            : Self.bottomBarTopFromBottom(compact: compact,
                                          landscape: false, insets: insets)
        let maxCardHeight = max(150, fullSize.height - top - barTopFromBottom - 8)
        // Estimated content height (8 rows + divider + padding,
        // plus the expanded section when open). The card hugs
        // this height in portrait and caps + scrolls in
        // landscape; if Dynamic Type makes rows taller than the
        // estimate the card simply scrolls a little, so every
        // row stays reachable either way.
        var estimatedHeight: CGFloat = 9 * 36 + 17 + 16
        if moreMenuSection == .loop { estimatedHeight += 3 * 38 + 6 }
        if moreMenuSection == .abRepeat {
            estimatedHeight += CGFloat(abStart != nil || abEnd != nil ? 3 : 2) * 38 + 6
        }
        let cardHeight = min(estimatedHeight, maxCardHeight)
        return ScrollViewReader { proxy in
        ScrollView(showsIndicators: true) {
            VStack(spacing: 2) {
                moreMenuRow(icon: "info", title: tr("Video Info", appLanguage)) {
                    closeMoreMenu()
                    showInfo = true
                }
                moreMenuRow(icon: "camera", title: tr("Save Screenshot", appLanguage)) {
                    closeMoreMenu()
                    Task { await screenshot() }
                }
                moreMenuRow(icon: "playlist",
                            title: tr(store.playlist.contains(item.id)
                                      ? "Remove from Playlist" : "Add to Playlist",
                                      appLanguage),
                            active: store.playlist.contains(item.id)) {
                    closeMoreMenu()
                    if store.playlist.contains(item.id) {
                        store.removeFromPlaylist(item)
                        showToast("Removed from Playlist")
                    } else {
                        store.addToPlaylist(item)
                        showToast("Added to Playlist")
                    }
                }
                moreMenuRow(icon: "share", title: tr("Share", appLanguage)) {
                    closeMoreMenu()
                    showShare = true
                }
                moreMenuRow(icon: "speaker-high",
                            title: "Audio Only",
                            value: audioOnly ? "On" : "Off",
                            active: audioOnly) {
                    toggleAudioOnly()
                    closeMoreMenu()
                    showControls()
                }
                Divider().background(.black.opacity(0.18))
                    .padding(.horizontal, 12).padding(.vertical, 4)
                moreMenuRow(icon: loopMode == .one ? "repeat-once" : "repeat",
                            title: tr("Loop", appLanguage),
                            value: tr(loopMode.label, appLanguage),
                            active: loopMode != .off,
                            expandable: true,
                            expanded: moreMenuSection == .loop) {
                    toggleMoreMenuSection(.loop)
                }
                if moreMenuSection == .loop {
                    VStack(spacing: 2) {
                        ForEach(LoopMode.allCases, id: \.rawValue) { mode in
                            moreMenuSubRow(title: tr(mode.label, appLanguage),
                                           selected: loopMode == mode) {
                                loopModeRaw = mode.rawValue
                                showToast(tr(mode.label, appLanguage))
                                closeMoreMenu()
                                showControls()
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .id("menu-loop")
                }
                moreMenuRow(icon: "waveform",
                            title: tr("Equalizer", appLanguage),
                            value: controller.eqEnabled ? controller.eqPresetName : nil,
                            active: controller.eqEnabled) {
                    closeMoreMenu()
                    showEqualizer = true
                }
                moreMenuRow(icon: "moon",
                            title: tr("Sleep Timer", appLanguage),
                            value: sleepDeadline == nil ? nil : formatTime(sleepRemaining),
                            active: sleepDeadline != nil) {
                    closeMoreMenu()
                    showSleepTimer = true
                }
                moreMenuRow(icon: "arrows-clockwise",
                            title: tr("A-B Repeat", appLanguage),
                            value: abStart != nil && abEnd != nil
                                ? "\(formatTime(abStart ?? 0))–\(formatTime(abEnd ?? 0))"
                                : nil,
                            active: abStart != nil && abEnd != nil,
                            expandable: true,
                            expanded: moreMenuSection == .abRepeat) {
                    toggleMoreMenuSection(.abRepeat)
                }
                if moreMenuSection == .abRepeat {
                    VStack(spacing: 2) {
                        moreMenuSubRow(title: abStart.map { "Set A (\(formatTime($0)))" } ?? "Set A",
                                       icon: "play") {
                            abStart = controller.currentTime
                            if let abEnd, abEnd <= controller.currentTime { self.abEnd = nil }
                            showToast("A set · \(formatTime(controller.currentTime))")
                            closeMoreMenu()
                            showControls()
                        }
                        moreMenuSubRow(title: abEnd.map { "Set B (\(formatTime($0)))" } ?? "Set B",
                                       icon: "pause") {
                            if let abStart, controller.currentTime > abStart + 1 {
                                abEnd = controller.currentTime
                                showToast("A-B repeat · \(formatTime(abStart)) – \(formatTime(controller.currentTime))")
                            } else {
                                showToast("Set A first, then B after it")
                            }
                            closeMoreMenu()
                            showControls()
                        }
                        if abStart != nil || abEnd != nil {
                            moreMenuSubRow(title: "Clear A-B", icon: "x",
                                           destructive: true) {
                                abStart = nil
                                abEnd = nil
                                showToast("A-B repeat cleared")
                                closeMoreMenu()
                                showControls()
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .id("menu-ab")
                }
            }
            .padding(8)
        }
        .onChange(of: moreMenuSection) { _, section in
            // Expanding Loop / A-B scrolls it into view, so its
            // rows are reachable even in short landscape.
            guard let section else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                withAnimation(EVPAnimation.spring) {
                    proxy.scrollTo(section == .loop ? "menu-loop" : "menu-ab",
                                   anchor: .bottom)
                }
            }
        }
        }
        .frame(width: cardWidth, height: cardHeight)
        .background {
            if #available(iOS 26.0, *) {
            } else if showMoreMenu {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(.white.opacity(0.08))
                    .matchedGeometryEffect(id: "evp-more-menu",
                                           in: moreMenuNamespace)
            }
        }
        // Same morph ID the three-dot button just gave up:
        // Apple's glass morphs the button into this card.
        .liquidGlass(cornerRadius: 26,
                     morphID: showMoreMenu ? "evp-more-menu" : nil,
                     morphNamespace: moreMenuNamespace)
        .transition(morphTransition(anchor: .topTrailing, offsetY: -6))
        .padding(.top, top)
        .padding(.trailing, (compact ? 12 : 16) + insets.trailing)
        .frame(width: fullSize.width, height: fullSize.height,
               alignment: .topTrailing)
    }

    private func toggleMoreMenuSection(_ section: MoreMenuSection) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.spring(response: 0.38, dampingFraction: 0.85)) {
            moreMenuSection = moreMenuSection == section ? nil : section
        }
    }

    private func moreMenuRow(icon: String, title: String,
                             value: String? = nil, active: Bool = false,
                             expandable: Bool = false, expanded: Bool = false,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                PhIcon(name: icon, size: 20)
                    .foregroundStyle(active ? EVPTheme.orangeLight : .white)
                    .frame(width: 26)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 8)
                if let value {
                    Text(value)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .monospacedDigit()
                }
                if expandable {
                    // Phosphor caret-left, rotated: right when
                    // collapsed, down when the section is open.
                    PhIcon(name: "caret-left", size: 16)
                        .foregroundStyle(.white.opacity(0.55))
                        .rotationEffect(.degrees(expanded ? -90 : 180))
                        .animation(EVPAnimation.snappy, value: expanded)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(GlassPressStyle())
        .accessibilityLabel(value.map { "\(title), \($0)" } ?? title)
    }

    private func moreMenuSubRow(title: String, icon: String? = nil,
                                selected: Bool = false, destructive: Bool = false,
                                action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Color.clear.frame(width: 38, height: 1)
                if let icon {
                    PhIcon(name: icon, size: 18)
                        .foregroundStyle(destructive ? .red : .white.opacity(0.85))
                }
                Text(title)
                    .font(.subheadline.weight(selected ? .bold : .medium))
                    .foregroundStyle(destructive ? .red : .white)
                    .lineLimit(1).minimumScaleFactor(0.85)
                    .monospacedDigit()
                Spacer(minLength: 8)
                if selected {
                    PhIcon(name: "check", size: 18)
                        .foregroundStyle(EVPTheme.orangeLight)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(selected ? EVPTheme.orange.opacity(0.20)
                                 : .white.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(GlassPressStyle())
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    /// Previous/next video in the queue (not -10/+10: those stay
    /// on double-tap). Dimmed and disabled at either end.
    private func queueButton(icon: String, enabled: Bool, label: String,
                             compact: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            PhIcon(name: icon, size: compact ? 24 : 26)
                .foregroundStyle(.white)
                .frame(width: compact ? 48 : 54, height: compact ? 48 : 54)
                .liquidGlass(cornerRadius: compact ? 24 : 27,
                             tint: EVPTheme.orange.opacity(0.6), raised: true, interactive: true)
                .frame(width: compact ? 52 : 58, height: compact ? 52 : 58)
                .contentShape(Circle())
                .opacity(enabled ? 1 : 0.35)
        }
        .buttonStyle(GlassPressStyle(interactiveGlass: true))
        .disabled(!enabled || switching)
        .accessibilityLabel(label)
    }

    private func surfaceSize(_ screen: CGSize) -> CGSize {
        let aspect = controller.videoAspect
        guard aspectMode == .fill, aspect > 0, screen.width > 0, screen.height > 0 else {
            return screen
        }
        if screen.width / screen.height > aspect {
            return CGSize(width: screen.width, height: screen.width / aspect)
        }
        return CGSize(width: screen.height * aspect, height: screen.height)
    }

    /// Non-uniform scale that turns the fit-to-screen picture
    /// into the chosen format. libVLC fits the native aspect
    /// inside the surface box, so the fitted picture size is
    /// known; scaling the surface by target/fitted stretches
    /// the picture to exactly the target shape.
    private func surfaceScale(_ screen: CGSize) -> CGSize {
        let aspect = controller.videoAspect
        guard aspect > 0, screen.width > 0, screen.height > 0 else {
            return CGSize(width: 1, height: 1)
        }
        // Picture size when fitted whole inside the screen.
        let fitted: CGSize = screen.width / screen.height > aspect
            ? CGSize(width: screen.height * aspect, height: screen.height)
            : CGSize(width: screen.width, height: screen.width / aspect)
        let target: CGSize
        switch aspectMode {
        case .fit, .fill:
            return CGSize(width: 1, height: 1)
        case .stretch:
            target = screen
        case .original:
            // Native pixel size, never scaled up past the screen.
            let px = controller.videoPixelSize
            guard px.width > 0, px.height > 0 else {
                return CGSize(width: 1, height: 1)
            }
            let w = min(fitted.width, px.width)
            target = CGSize(width: w, height: w / aspect)
        case .r16x9, .r4x3, .r21x9, .r1x1:
            let ratio = aspectMode.ratio ?? aspect
            target = screen.width / screen.height > ratio
                ? CGSize(width: screen.height * ratio, height: screen.height)
                : CGSize(width: screen.width, height: screen.width / ratio)
        }
        return CGSize(width: target.width / fitted.width,
                      height: target.height / fitted.height)
    }

    /// Each tap moves to the next format; toast names it.
    private func toggleFill() {
        let next = aspectMode.next
        aspectModeRaw = next.rawValue
        showToast(next.label)
        showControls()
    }

    /// Fullscreen fills the whole screen and hides the
    /// controls, in whatever orientation the phone already
    /// is — it never rotates (that is the top Rotate button)
    /// and never reloads the video: same player, same
    /// position, only the surface box grows. Tap brings the
    /// controls back; tapping again exits and restores the
    /// previous Fill/Fit choice.
    private func toggleFullscreen() {
        if isFullscreen {
            isFullscreen = false
            aspectModeRaw = modeBeforeFullscreen.rawValue
            showControls()
        } else {
            modeBeforeFullscreen = aspectMode
            isFullscreen = true
            aspectModeRaw = AspectMode.fill.rawValue
            hideTask?.cancel()
            withAnimation(EVPAnimation.spring) { controlsVisible = false }
        }
    }

    /// ONE controller line: the round Audio / CC buttons, then
    /// previous / play-pause / next, then the round Speed
    /// button — all on the same row, never a separate row
    /// underneath. -10/+10 seconds live on double-tap
    /// left/right, not here. Compact sizes keep all six round
    /// controls inside a portrait phone's width.
    /// Width actually available to the controller row inside the
    /// screen padding, safe-area insets and capsule padding.
    private func controllerAvailableWidth(compact: Bool, insets: EdgeInsets,
                                          fullSize: CGSize) -> CGFloat {
        fullSize.width - insets.leading - insets.trailing
            - 2 * ((compact ? 12 : 16) + EVPMetrics.barPadding)
    }

    /// Row spacing: full size normally, tighter only when a narrow
    /// portrait phone would otherwise clip the six round buttons.
    private func controllerSpacing(compact: Bool, insets: EdgeInsets,
                                   fullSize: CGSize) -> CGFloat {
        guard compact else { return 16 }
        let fixed: CGFloat = 44 + 44 + 52 + 60 + 52 + 44
        let available = controllerAvailableWidth(compact: compact,
                                                 insets: insets, fullSize: fullSize)
        return min(7, max(2, (available - fixed) / 5))
    }

    /// Button centres relative to the row centre, derived from the
    /// real hit-frame widths + spacing (audio cc prev play next speed).
    private func controllerOffsets(compact: Bool, insets: EdgeInsets,
                                   fullSize: CGSize) -> [CGFloat] {
        let widths: [CGFloat] = compact ? [44, 44, 52, 60, 52, 44]
                                        : [50, 50, 58, 68, 58, 50]
        let spacing = controllerSpacing(compact: compact, insets: insets,
                                        fullSize: fullSize)
        let total = widths.reduce(0, +) + spacing * CGFloat(widths.count - 1)
        var x = -total / 2
        return widths.map { w in
            defer { x += w + spacing }
            return x + w / 2
        }
    }

    /// Centre of the safe rect: in landscape the notch inset is on
    /// one side only, so the controller row (centred inside the
    /// safe rect) is NOT at fullSize.width / 2. Popups and the
    /// first-tap hit test must anchor to this, not the raw centre.
    private func safeCenterX(insets: EdgeInsets, fullSize: CGSize) -> CGFloat {
        (insets.leading + fullSize.width - insets.trailing) / 2
    }

    private func controllerRow(compact: Bool, landscape: Bool,
                               insets: EdgeInsets, fullSize: CGSize) -> some View {
        HStack(spacing: controllerSpacing(compact: compact, insets: insets,
                                          fullSize: fullSize)) {
            pillButton(kind: .audio, icon: "speaker-high",
                       label: "Audio", active: false,
                       expand: false, compact: compact) { togglePopup(.audio) }
            pillButton(kind: .subtitles, icon: "closed-captioning",
                       label: controller.selectedSubtitleID == nil ? "CC Off" : "CC On",
                       active: controller.selectedSubtitleID != nil,
                       expand: false, compact: compact) { togglePopup(.subtitles) }
            queueButton(icon: "skip-back", enabled: hasPrevious,
                        label: "Previous video", compact: compact) {
                goPrevious()
            }
            Button { controller.togglePlay(); showControls() } label: {
                PhIcon(name: controller.isPlaying ? "pause" : "play",
                       size: compact ? 28 : 30)
                    .foregroundStyle(.white)
                    .frame(width: compact ? 58 : 64, height: compact ? 58 : 64)
                    .liquidGlass(cornerRadius: compact ? 29 : 32, tint: EVPTheme.orange, raised: true, interactive: true)
                    .frame(width: compact ? 60 : 68, height: compact ? 60 : 68)
                    .contentShape(Circle())
            }
            .buttonStyle(GlassPressStyle(interactiveGlass: true))
            .accessibilityLabel(controller.isPlaying ? "Pause" : "Play")
            queueButton(icon: "skip-forward", enabled: hasNext,
                        label: "Next video", compact: compact) {
                goNext()
            }
            pillButton(kind: .speed, icon: "gauge",
                       label: String(format: "%.2gx", controller.rate),
                       active: controller.rate != 1,
                       expand: false, compact: compact) { togglePopup(.speed) }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private func bottomCapsule(compact: Bool, landscape: Bool, insets: EdgeInsets, fullSize: CGSize) -> some View {
        VStack(spacing: compact ? 2 : 10) {
            HStack(spacing: 10) {
                Text(formatTime(scrubTime ?? controller.currentTime))
                    .font(.caption.bold()).foregroundStyle(.white)
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                    .frame(width: 54, alignment: .leading)
                SeekBar(value: controller.currentTime, total: controller.totalTime,
                        thumbnail: { await controller.thumbnail(at: $0) },
                        onScrubChange: { scrubTime = $0; if $0 != nil { hideTask?.cancel() } }) { target in
                    controller.seek(to: target)
                    showControls()
                }
                .layoutPriority(1)
                .zIndex(2)  // thumbnail bubble floats above the capsule
                Text(formatTime(controller.totalTime))
                    .font(.caption.bold()).foregroundStyle(.white)
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                    .frame(width: 54, alignment: .trailing)
                // Side buttons beside the timeline, one aligned row.
                GlassCircleButton(icon: aspectMode == .fit ? "expand" : "shrink",
                                  size: 32, iconSize: EVPMetrics.pillIcon,
                                  tint: aspectMode == .fit ? nil : EVPTheme.orange, raised: true) { toggleFill() }
                .accessibilityLabel("Aspect ratio \(aspectMode.label), tap to change")
                GlassCircleButton(icon: isFullscreen ? "corners-in" : "corners-out",
                                  size: 32, iconSize: EVPMetrics.pillIcon,
                                  tint: isFullscreen ? EVPTheme.orange : nil, raised: true) {
                    toggleFullscreen()
                }
                .accessibilityLabel(isFullscreen ? "Exit fullscreen" : "Fullscreen")
                .accessibilityAddTraits(isFullscreen ? [.isSelected] : [])
            }
            controllerRow(compact: compact, landscape: landscape, insets: insets, fullSize: fullSize)
        }
        .padding(.horizontal, EVPMetrics.barPadding).padding(.vertical, compact ? 6 : 12)
        .frame(maxWidth: .infinity)
        // ONE full glass bar, as before: a single Liquid Glass
        // border enclosing the whole area from the timeline
        // down to below the controller line — timeline and
        // controller sit inside the same glass, not floating
        // separately over the video. Real glassEffect blur
        // (ultraThinMaterial fallback), never a black box.
        .liquidGlass(cornerRadius: EVPMetrics.barRadius)
        // The capsule covers much of the landscape screen, so
        // double-tap / vertical swipe starting on its empty
        // areas must still work (they only lived on the surface
        // underneath before, which the capsule blocks).
        // No gesture layer on the capsule at all: its double-tap
        // recognizer could cancel/undo bottom-button taps
        // (pause appeared dead in v6). Double-tap seek/toggle
        // lives on the video surface only.
        // The glass is the bar above, not a black box: no
        // opaque fill anywhere. Buttons inside carry interactive
        // Liquid Glass, so each reacts to touch like Apple's own
        // glass controls.
        .allowsHitTesting(true)
    }

    private var selectedAudioShort: String {
        controller.audioTracks.first { $0.id == controller.selectedAudioID }?.shortLabel ?? "—"
    }

    private func pillButton(kind: SmallPopup, icon: String, label: String, active: Bool, expand: Bool,
                            compact: Bool = false,
                            action: @escaping () -> Void) -> some View {
        VStack(spacing: 1) {
            PhIcon(name: icon, size: compact ? 15 : 16)
            Text(kind == .speed ? label : (kind == .subtitles ? (controller.selectedSubtitleID == nil ? "Off" : "On") : "Audio"))
                .font(.system(size: 8, weight: .bold)).lineLimit(1)
        }
        .foregroundStyle(.white)
        .frame(width: compact ? 38 : 44, height: compact ? 38 : 44)
        .background {
            // Morph source (iOS 17-25): the popup card grows
            // out of this pill, exactly like the three-dot menu.
            // On iOS 26 the glassEffectID below does it natively.
            if #available(iOS 26.0, *) {
            } else if !popupOpen(kind) {
                Circle()
                    .fill(.white.opacity(0.08))
                    .matchedGeometryEffect(id: "evp-popup-\(kind)", in: popupNamespace)
            }
        }
        .liquidGlass(cornerRadius: compact ? 19 : 22, tint: active ? EVPTheme.orange : nil, raised: true, interactive: true,
                     morphID: popupOpen(kind) ? nil : "evp-popup-\(kind)",
                     morphNamespace: popupNamespace)
        .frame(width: compact ? 44 : 50, height: compact ? 44 : 50)
        .contentShape(Circle())
        // Press scale only as the pre-iOS 26 fallback: on iOS 26
        // the interactive glass itself scales/shimmers under the
        // finger, and stacking this on top double-squishes.
        .scaleEffect(pillPressedScale(kind))
        .opacity(pillPressedOpacity(kind))
        .animation(EVPAnimation.snappy, value: pressedPopupKind == kind)
        // One gesture for tap AND press-hold-swipe-select, so
        // the two can never fight: a quick release is a tap
        // (toggle), holding 0.35s opens the popup and the same
        // finger then drags up to an option and releases to
        // choose it. Releasing with nothing highlighted keeps
        // the popup open for a normal tap choice.
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if pressedPopupKind != kind {
                        pressedPopupKind = kind
                        holdMoved = false
                        hideTask?.cancel()
                        controlsVisible = true
                        holdTask?.cancel()
                        holdTask = Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 350_000_000)
                            guard !Task.isCancelled, pressedPopupKind == kind,
                                  !holdMoved else { return }
                            holdPopupKind = kind
                            holdHighlight = nil
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            openPopup(kind)
                        }
                    }
                    if holdPopupKind == kind {
                        updateHoldHighlight(kind: kind, compact: compact,
                                            translation: value.translation)
                    } else if hypot(value.translation.width,
                                    value.translation.height) > 14 {
                        holdMoved = true
                        holdTask?.cancel()
                    }
                }
                .onEnded { value in
                    holdTask?.cancel()
                    holdTask = nil
                    let wasHold = holdPopupKind == kind
                    let highlight = holdHighlight
                    pressedPopupKind = nil
                    holdPopupKind = nil
                    holdHighlight = nil
                    if wasHold {
                        if let highlight {
                            performHoldOption(kind: kind, index: highlight)
                        }
                    } else if hypot(value.translation.width,
                                    value.translation.height) < 24 {
                        action()
                    }
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind == .speed ? "Speed \(label)"
                            : kind == .subtitles ? "Subtitles" : "Audio track")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
    }

    private func pillPressedScale(_ kind: SmallPopup) -> CGFloat {
        if #available(iOS 26.0, *) { return 1 }
        return pressedPopupKind == kind ? 0.94 : 1
    }
    private func pillPressedOpacity(_ kind: SmallPopup) -> Double {
        if #available(iOS 26.0, *) { return 1 }
        return pressedPopupKind == kind ? 0.88 : 1
    }

    /// Rows in a hold popup, top-to-bottom as drawn (including
    /// non-selectable placeholder rows, so drag geometry and
    /// the drawn rows always line up).
    private func holdOptionCount(_ kind: SmallPopup) -> Int {
        switch kind {
        case .speed: return 4
        case .audio: return max(1, controller.audioTracks.count)
        case .subtitles:
            return 2 + (controller.subtitles.isEmpty ? 1 : controller.subtitles.count)
        }
    }

    private func updateHoldHighlight(kind: SmallPopup, compact: Bool,
                                     translation: CGSize) {
        let count = holdOptionCount(kind)
        // Popup sits just above the glass bar: its bottom
        // row centre is this far above the button centre, rows
        // are 32pt with 4pt spacing (36pt stride) — the same
        // numbers smallPopup draws with, both orientations.
        let bottomCenter: CGFloat = compact ? 112 : 130  // popup bottom row centre above button centre, popup capped 8pt above the glass bar's real top edge
        let stride: CGFloat = 36
        let up = -translation.height
        guard count > 0, abs(translation.width) <= 110,
              up >= bottomCenter - 20,
              up <= bottomCenter + CGFloat(count - 1) * stride + 34 else {
            holdHighlight = nil
            return
        }
        let steps = Int(((up - bottomCenter) / stride).rounded())
        let index = min(max(count - 1 - steps, 0), count - 1)
        if index != holdHighlight {
            holdHighlight = index
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    private func performHoldOption(kind: SmallPopup, index: Int) {
        switch kind {
        case .speed:
            let values: [Float] = [0.5, 1.0, 1.5, 2.0]
            guard values.indices.contains(index) else { return }
            controller.setRate(values[index])
            closePopup()
        case .audio:
            guard controller.audioTracks.indices.contains(index) else { return }
            controller.selectAudio(controller.audioTracks[index])
            closePopup()
        case .subtitles:
            if index == 0 {
                controller.selectSubtitle(nil)
                closePopup()
            } else if index == holdOptionCount(.subtitles) - 1 {
                withAnimation(.spring(response: 0.38, dampingFraction: 0.85)) {
                    showSubtitleStyle = true
                }
            } else if controller.subtitles.indices.contains(index - 1) {
                controller.selectSubtitle(controller.subtitles[index - 1])
                closePopup()
            }
            // Empty-list placeholder row: release does nothing,
            // popup stays open.
        }
    }

    private func popupOpen(_ kind: SmallPopup) -> Bool {
        switch kind {
        case .audio: return showAudio
        case .subtitles: return showSubtitles
        case .speed: return showSpeed
        }
    }
    private var openPopupKind: SmallPopup? {
        if showAudio { return .audio }
        if showSubtitles { return .subtitles }
        if showSpeed { return .speed }
        return nil
    }
    private func closeCardPopups() {
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
            showInfo = false; showEqualizer = false; showSleepTimer = false
        }
        showControls()
    }

    // MARK: - Sheets


    enum SmallPopup { case audio, subtitles, speed }
    private func openPopup(_ kind: SmallPopup) {
        hideTask?.cancel(); controlsVisible = true
        if kind != .subtitles { showSubtitleStyle = false }
        // Same morph spring as the three-dot menu.
        withAnimation(.spring(response:0.42,dampingFraction:0.78)) {
            showAudio = kind == .audio
            showSubtitles = kind == .subtitles
            showSpeed = kind == .speed
        }
    }
    private func togglePopup(_ kind: SmallPopup) {
        if popupOpen(kind) { closePopup() } else { openPopup(kind) }
    }
    private func closePopup() {
        withAnimation(.spring(response:0.36,dampingFraction:0.86)) { showAudio=false; showSubtitles=false; showSpeed=false; showSubtitleStyle=false }
        showControls()
    }
    /// Card transition: on iOS 26 the glass itself morphs
    /// (glassEffectID), so only the content fades — a scale
    /// transform on top would fight the morph. On iOS 17-25
    /// the old scale/offset grow-from-button transition stays.
    private func morphTransition(anchor: UnitPoint, offsetY: CGFloat,
                                 scale: CGFloat = 0.82) -> AnyTransition {
        if #available(iOS 26.0, *) {
            return .opacity
        }
        return .opacity
            .combined(with: .scale(scale: scale, anchor: anchor))
            .combined(with: .offset(y: offsetY))
    }
    private func popupRow(_ label:String, selected:Bool, highlighted:Bool=false, action:@escaping()->Void)->some View{
        Button(action:action){ HStack(spacing:6){ Text(label).font(.footnote.bold()).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.65); Spacer(minLength:4); if selected{ PhIcon(name:"check",size:14).foregroundStyle(EVPTheme.orangeLight)} }
        .padding(.horizontal,10).frame(height:32)
        .background(highlighted ? EVPTheme.orange.opacity(0.60) : selected ? EVPTheme.orange.opacity(0.28) : .white.opacity(0.06), in:RoundedRectangle(cornerRadius:12,style:.continuous))
        .scaleEffect(highlighted ? 1.04 : 1)
        .animation(EVPAnimation.snappy, value: highlighted)
        .contentShape(RoundedRectangle(cornerRadius:12,style:.continuous)) }.buttonStyle(GlassPressStyle())
    }
    /// Small vertical Liquid Glass popup attached directly
    /// above the exact round button that was tapped (Audio /
    /// CC on the left, Speed on the right) — it morphs out
    /// of that button like the Arafat Quest link hover, never
    /// a wide card floating over the timeline.
    private func smallPopup(compact:Bool,insets:EdgeInsets,fullSize:CGSize)->some View{
        let kind = openPopupKind
        let landscape = fullSize.width > fullSize.height
        // Wider in landscape: CC/audio labels truncated at 138pt.
        let width: CGFloat = min(showSubtitleStyle ? (landscape ? 244 : 204)
                                     : (showSpeed ? 82 : (landscape ? 208 : 156)),
                                 fullSize.width - insets.leading - insets.trailing - 16)
        // Button centre offsets from the safe-rect centre, derived
        // from the same geometry controllerRow draws with.
        let offsets = controllerOffsets(compact: compact, insets: insets,
                                        fullSize: fullSize)
        let offset: CGFloat = kind == .audio ? offsets[0]
            : kind == .subtitles ? offsets[1] : offsets[5]
        let minX = insets.leading + 8
        let maxX = max(minX, fullSize.width - insets.trailing - width - 8)
        let anchorX = min(max(safeCenterX(insets: insets, fullSize: fullSize)
                                + offset - width / 2, minX), maxX)
        // Height-capped in both orientations (many subtitle
        // tracks scroll inside the small popup instead of
        // running off the top of the screen); rows are 32pt
        // with 4pt spacing, matching hold-drag geometry.
        // Capped 8pt above the glass bar's REAL top edge
        // (bar is 118/146 tall; the old 110/138 estimate put
        // the popup's bottom rows behind the bar in landscape,
        // unreachable). In landscape the bar also hides while
        // this popup is open (see controls), so nothing can
        // cover the popup either way.
        let bottomPad = Self.bottomBarTopFromBottom(compact: compact,
                                                    landscape: landscape,
                                                    insets: insets) + 8
        let rowCount = kind.map { holdOptionCount($0) } ?? 1
        let contentHeight = showSubtitleStyle ? (landscape ? 238 : 268)
            : CGFloat(rowCount) * 36 - 4 + 12
        let available = fullSize.height - bottomPad - insets.top - 12
        let popupHeight = min(contentHeight, max(96, available))
        return ZStack{
            // Landscape: the bottom bar (and its pill) hides
            // while this popup is open, so tap-outside is the
            // close path, like the three-dot menu. Portrait
            // keeps the pill visible to toggle closed. The
            // backdrop never steals an in-progress hold-drag:
            // that touch already began on the pill.
            if landscape {
                Color.black.opacity(0.12)
                    .frame(width:fullSize.width,height:fullSize.height)
                    .contentShape(Rectangle())
                    .onTapGesture { closePopup() }
                    .transition(.opacity)
            }
            VStack{ Spacer().allowsHitTesting(false)
            HStack(spacing:0){
                Spacer().frame(width:anchorX).allowsHitTesting(false)
                ScrollViewReader { proxy in
                    // Scroll indicator only when rows are
                    // actually capped (short landscape), so it
                    // is obvious more rows are reachable.
                    ScrollView(showsIndicators:contentHeight > popupHeight) {
                        VStack(alignment:.leading,spacing:4){
                            if showSpeed {
                                ForEach(Array([Float(0.5),1.0,1.5,2.0].enumerated()),id:\.offset){ index,v in
                                    Button{ controller.setRate(v); closePopup() } label:{
                                        HStack{ Text(String(format:"%.2gx",v)).font(.footnote.bold()).foregroundStyle(.white); Spacer(minLength:2); if controller.rate==v{ PhIcon(name:"check",size:13).foregroundStyle(EVPTheme.orangeLight)} }
                                        .padding(.horizontal,10).frame(height:32)
                                        .background(holdHighlight==index && holdPopupKind == .speed ? EVPTheme.orange.opacity(0.60) : controller.rate==v ? EVPTheme.orange.opacity(0.35) : .white.opacity(0.06),in:RoundedRectangle(cornerRadius:12,style:.continuous))
                                        .scaleEffect(holdHighlight==index && holdPopupKind == .speed ? 1.04 : 1)
                                        .animation(EVPAnimation.snappy, value: holdHighlight)
                                        .contentShape(RoundedRectangle(cornerRadius:12,style:.continuous))
                                    }.buttonStyle(GlassPressStyle())
                                    .id(index)
                                }
                            } else if showAudio {
                                if controller.audioTracks.isEmpty {
                                    Text("One audio track").font(.footnote.bold()).foregroundStyle(.white.opacity(0.8))
                                        .padding(.horizontal,6).frame(height:32).id(0)
                                }
                                ForEach(Array(controller.audioTracks.enumerated()),id:\.offset){ index,o in
                                    popupRow(o.label,selected:o.id==controller.selectedAudioID,
                                             highlighted:holdPopupKind == .audio && holdHighlight==index){
                                        controller.selectAudio(o); closePopup()
                                    }.id(index)
                                }
                            } else if showSubtitles, showSubtitleStyle {
                                popupRow("‹  " + tr("Subtitle Style",appLanguage),selected:false){ withAnimation(.spring(response:0.38,dampingFraction:0.85)){ showSubtitleStyle=false } }
                                subtitleStyleControls
                            } else if showSubtitles {
                                popupRow("Off",selected:controller.selectedSubtitleID==nil,
                                         highlighted:holdPopupKind == .subtitles && holdHighlight==0){
                                    controller.selectSubtitle(nil); closePopup()
                                }.id(0)
                                if controller.subtitles.isEmpty {
                                    Text("No subtitle tracks").font(.caption2.bold()).foregroundStyle(.white.opacity(0.65))
                                        .padding(.horizontal,6).frame(height:32).id(1)
                                }
                                ForEach(Array(controller.subtitles.enumerated()),id:\.offset){ index,o in
                                    popupRow(o.label,selected:o.id==controller.selectedSubtitleID,
                                             highlighted:holdPopupKind == .subtitles && holdHighlight==index+1){
                                        controller.selectSubtitle(o); closePopup()
                                    }.id(index+1)
                                }
                                popupRow(tr("Subtitle Style",appLanguage),selected:false,
                                         highlighted:holdPopupKind == .subtitles && holdHighlight==rowCount-1){
                                    withAnimation(.spring(response:0.38,dampingFraction:0.85)){ showSubtitleStyle=true }
                                }.id(rowCount-1)
                            }
                        }
                        .padding(6).frame(width:width)
                    }
                    .frame(width:width,height:popupHeight)
                    .onChange(of: holdHighlight) { _, index in
                        // Keep the highlighted row visible while
                        // hold-dragging through a long list.
                        if let index {
                            withAnimation(EVPAnimation.snappy) {
                                proxy.scrollTo(index, anchor: .center)
                            }
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius:20,style:.continuous))
                .background {
                    if #available(iOS 26.0, *) {
                    } else if let kind {
                        RoundedRectangle(cornerRadius:20,style:.continuous)
                            .fill(.white.opacity(0.08))
                            .matchedGeometryEffect(id:"evp-popup-\(kind)",in:popupNamespace)
                    }
                }
                // Same morph ID the tapped pill just gave up, so
                // Apple's glass morphs pill -> options popup.
                .liquidGlass(cornerRadius:20,
                             morphID: kind.map { "evp-popup-\($0)" },
                             morphNamespace: popupNamespace)
                Spacer(minLength:0).allowsHitTesting(false)
            }
            // Attached just above the glass bar's top border,
            // growing upward from the tapped button.
            .padding(.bottom,bottomPad)
            .transition(morphTransition(anchor: .bottom, offsetY: 14, scale: 0.55))
            }
        }
        .frame(width:fullSize.width,height:fullSize.height)
    }
    /// Subtitle size + colour, inside the CC sheet as requested.
    /// libVLC reads these when media is created, so Apply Now
    /// rebuilds playback at the same position with the new style.
    private var subtitleStyleControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(tr("Subtitle Size", appLanguage)).foregroundStyle(.white).bold()
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer()
                Text("\(Int(subtitleSize))").foregroundStyle(EVPTheme.orangeLight)
                    .bold().monospacedDigit()
            }
            Slider(value: $subtitleSize, in: 14...32, step: 1)
                .tint(EVPTheme.orange)
            Text(tr("Subtitle Color", appLanguage)).foregroundStyle(.white).bold()
                .lineLimit(1).minimumScaleFactor(0.8)
            HStack(spacing: 7) {
                ForEach(SubtitleColorOption.all) { option in
                    Button {
                        subtitleColor = option.id
                    } label: {
                        Circle().fill(option.color)
                            .frame(width: 23, height: 23)
                            .overlay(Circle().strokeBorder(
                                subtitleColor == option.id
                                    ? EVPTheme.orange : .black.opacity(0.18),
                                lineWidth: subtitleColor == option.id ? 3 : 1))
                    }
                    .buttonStyle(GlassPressStyle())
                    .accessibilityLabel(option.name)
                }
                Spacer()
                Text(SubtitleColorOption.option(for: subtitleColor).name)
                    .foregroundStyle(.white.opacity(0.75)).font(.subheadline.bold())
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            Button {
                controller.applySubtitleStyle()
                closePopup()
                showToast("Subtitle style applied")
                showControls()
            } label: {
                Text("Apply Now").font(.headline).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity).padding(.vertical, 9)
                    .liquidGlass(cornerRadius: 18, tint: EVPTheme.orange, interactive: true)
            }
            .buttonStyle(GlassPressStyle(interactiveGlass: true))
            Text("Style also applies automatically to the next video.")
                .font(.caption2).foregroundStyle(.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
    }

    private var infoContent: some View {
        VStack(spacing: 2) {
            ForEach(controller.videoInfo, id: \.0) { row in
                HStack(alignment: .top) {
                    Text(row.0).font(.footnote).foregroundStyle(.white.opacity(0.65))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 12)
                    Text(row.1).font(.footnote).foregroundStyle(.white).bold()
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
            }
        }
    }

    /// Small glass card for Video Info / Equalizer / Sleep
    /// Timer: morphs in under the three-dot button with the
    /// same spring as the menu, scrolls inside its own cap,
    /// backdrop tap closes. No sheet window anywhere.
    private func cardPopup(compact: Bool, insets: EdgeInsets, fullSize: CGSize) -> some View {
        let title = showInfo ? "Video Info"
            : showEqualizer ? tr("Equalizer", appLanguage)
            : tr("Sleep Timer", appLanguage)
        // Small on-screen popup under the three-dot button in
        // both orientations, never a separate window: narrow,
        // height-capped (equalizer scrolls inside), anchored
        // top-trailing inside the safe area.
        let cardWidth = min(compact ? 282 : 320,
                            fullSize.width - insets.leading - insets.trailing
                                - 2 * (compact ? 12 : 16))
        let top = insets.top + 10 + max(compact ? EVPMetrics.topButtonCompact
                                                : EVPMetrics.topButton, 44) + 8
        // Cap above the bottom glass bar in landscape too, and
        // every sub-panel scrolls inside the cap (info/sleep
        // used to overlap the bar and clip their last rows).
        let barTopFromBottom = Self.bottomBarTopFromBottom(
            compact: compact,
            landscape: fullSize.width > fullSize.height,
            insets: insets)
        let available = fullSize.height - top - barTopFromBottom - 8
        let maxHeight = min(max(170, available), compact ? 560 : 340)
        return VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.bold()).foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.85)
            ScrollView(showsIndicators: true) {
                if showEqualizer { equalizerContent }
                else if showInfo { infoContent }
                else { sleepTimerContent }
            }
            .frame(maxHeight: maxHeight - 44)
        }
        .padding(12)
        .frame(width: cardWidth)
        .liquidGlass(cornerRadius: 24)
        .transition(.opacity
            .combined(with: .scale(scale: 0.82, anchor: .topTrailing))
            .combined(with: .offset(y: -6)))
        .padding(.top, top)
        .padding(.trailing, (compact ? 12 : 16) + insets.trailing)
        .frame(width: fullSize.width, height: fullSize.height, alignment: .topTrailing)
    }

    private func sheetRow(label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(label).foregroundStyle(.white).font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if selected {
                    PhIcon(name: "check", size: 18).foregroundStyle(EVPTheme.orangeLight)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .liquidGlass(cornerRadius: 18, tint: selected ? EVPTheme.orange.opacity(0.5) : nil, interactive: true)
        }
        .buttonStyle(GlassPressStyle(interactiveGlass: true))
    }

    // MARK: - Equalizer & sleep timer sheets

    private var equalizerContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Equalizer").foregroundStyle(.white).bold()
                    Text(controller.eqEnabled ? controller.eqPresetName : "Off")
                        .font(.caption).foregroundStyle(.white.opacity(0.55))
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { controller.eqEnabled },
                    set: { controller.setEqualizerEnabled($0) }))
                    .labelsHidden().tint(EVPTheme.orange)
            }
            .padding(10)
            .liquidGlass(cornerRadius: EVPMetrics.cardRadius)

            // libVLC's built-in presets.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(controller.eqPresetNames, id: \.self) { name in
                        Button(name) { controller.selectEqualizerPreset(named: name) }
                            .font(.footnote.bold()).foregroundStyle(.white)
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .liquidGlass(cornerRadius: 18,
                                         tint: controller.eqEnabled
                                             && controller.eqPresetName == name
                                             ? EVPTheme.orange : nil, interactive: true)
                            .buttonStyle(GlassPressStyle(interactiveGlass: true))
                    }
                }
                .padding(.vertical, 2)
            }

            VStack(spacing: 8) {
                eqSliderRow(label: "Preamp", value: controller.eqPreamp) {
                    controller.setEqualizerPreamp($0)
                }
                ForEach(Array(controller.eqBands.enumerated()), id: \.offset) { index, gain in
                    eqSliderRow(label: eqBandLabel(index), value: gain) {
                        controller.setEqualizerBand(index, gain: $0)
                    }
                }
            }
            .padding(10)
            .liquidGlass(cornerRadius: EVPMetrics.cardRadius)
            .opacity(controller.eqEnabled ? 1 : 0.55)
        }
    }

    private func eqBandLabel(_ index: Int) -> String {
        guard controller.eqFrequencies.indices.contains(index) else { return "Band \(index + 1)" }
        let hz = controller.eqFrequencies[index]
        return hz >= 1000
            ? String(format: "%.0fk Hz", hz / 1000)
            : String(format: "%.0f Hz", hz)
    }

    private func eqSliderRow(label: String, value: Float,
                             set: @escaping (Float) -> Void) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.caption2.bold()).foregroundStyle(.white)
                .frame(width: 52, alignment: .leading).monospacedDigit()
            Slider(value: Binding(get: { Double(value) },
                                  set: { set(Float($0)) }),
                   in: -20...20, step: 0.5)
                .tint(EVPTheme.orange)
            Text(String(format: "%+.0f dB", value))
                .font(.caption2.bold()).foregroundStyle(EVPTheme.orangeLight)
                .frame(width: 46, alignment: .trailing).monospacedDigit()
        }
    }

    private var sleepTimerContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if sleepDeadline != nil {
                HStack(spacing: 10) {
                    PhIcon(name: "moon", size: 18).foregroundStyle(EVPTheme.orangeLight)
                    Text("Pausing in \(formatTime(sleepRemaining))")
                        .font(.subheadline).foregroundStyle(.white).bold().monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.85)
                    Spacer()
                }
                .padding(10)
                .liquidGlass(cornerRadius: EVPMetrics.cardRadius, tint: EVPTheme.orange)
            }
            sheetRow(label: "Off", selected: sleepDeadline == nil) {
                cancelSleepTimer()
                showSleepTimer = false
                showToast("Sleep timer off")
            }
            ForEach([15, 30, 45, 60], id: \.self) { minutes in
                sheetRow(label: "\(minutes) minutes",
                         selected: sleepDeadline != nil
                             && abs(sleepRemaining - Double(minutes * 60)) < 30) {
                    setSleepTimer(minutes: minutes)
                    showSleepTimer = false
                }
            }
            Text("Playback pauses when the timer ends.")
                .font(.caption).foregroundStyle(.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
        }
    }

    // MARK: - Loop, sleep timer, background audio

    private func handlePlaybackEnded() {
        switch loopMode {
        case .one:
            controller.play()  // rebuilds media from 0 after end
            showControls()
        case .all:
            if queue.count > 1 {
                goNext()  // wraps to the first video at the end
            } else {
                controller.play()
            }
        case .off:
            break  // stay on the ended video, controls return
        }
    }

    private func setSleepTimer(minutes: Int) {
        sleepTask?.cancel()
        let deadline = Date().addingTimeInterval(Double(minutes * 60))
        sleepDeadline = deadline
        sleepRemaining = Double(minutes * 60)
        showToast("Sleep timer · \(minutes) min")
        showControls()
        sleepTask = Task { @MainActor in
            while !Task.isCancelled {
                let remaining = deadline.timeIntervalSinceNow
                if remaining <= 0 {
                    sleepDeadline = nil
                    sleepRemaining = 0
                    controller.pause()
                    showToast("Sleep timer · paused")
                    showControls()
                    break
                }
                sleepRemaining = remaining
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private func cancelSleepTimer() {
        sleepTask?.cancel()
        sleepTask = nil
        sleepDeadline = nil
        sleepRemaining = 0
    }

    /// Background audio: with the playback audio session and the
    /// audio background mode (project.yml), libVLC keeps playing
    /// when the app is backgrounded or the screen locks; only the
    /// video surface stops drawing, and it is refreshed on return.
    /// If the user turned Background Audio off in Settings,
    /// playback pauses instead.
    // Lock-screen / Control Centre controls + Now Playing.
    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        let c = controller
        center.playCommand.removeTarget(nil)
        center.playCommand.addTarget { _ in c.play(); return .success }
        center.pauseCommand.removeTarget(nil)
        center.pauseCommand.addTarget { _ in c.pause(); return .success }
        center.togglePlayPauseCommand.removeTarget(nil)
        center.togglePlayPauseCommand.addTarget { _ in c.togglePlay(); return .success }
        center.skipForwardCommand.preferredIntervals = [10]
        center.skipForwardCommand.removeTarget(nil)
        center.skipForwardCommand.addTarget { _ in c.skip(by: 10); return .success }
        center.skipBackwardCommand.preferredIntervals = [10]
        center.skipBackwardCommand.removeTarget(nil)
        center.skipBackwardCommand.addTarget { _ in c.skip(by: -10); return .success }
        center.changePlaybackPositionCommand.removeTarget(nil)
        center.changePlaybackPositionCommand.addTarget { event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            c.seek(to: e.positionTime); return .success
        }
    }
    private func teardownRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        [center.playCommand, center.pauseCommand, center.togglePlayPauseCommand,
         center.skipForwardCommand, center.skipBackwardCommand,
         center.changePlaybackPositionCommand].forEach { $0.removeTarget(nil) }
    }
    private func updateNowPlaying() {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.title,
            MPMediaItemPropertyArtist: "EVP Media",
            MPNowPlayingInfoPropertyElapsedPlaybackTime: controller.currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: controller.isPlaying ? Double(controller.rate) : 0,
        ]
        if controller.totalTime > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = controller.totalTime
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = controller.isPlaying ? .playing : .paused
    }

    private func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .background:
            if backgroundAudio || audioOnly {
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
                try? AVAudioSession.sharedInstance().setActive(true)
                updateNowPlaying()
            } else if controller.isPlaying {
                controller.pause()
            }
        case .active:
            controller.refreshSurface()
        default:
            break
        }
    }

    // MARK: - Gestures
    // UIKit recognizers: SwiftUI SpatialTapGesture + simultaneous drag
    // swallowed single taps in testing (controls never came back).
    // Single tap fires immediately; double tap also re-shows controls,
    // so the net result is always visible controls after a double tap.

    private func gestureLayer(size: CGSize, insets: EdgeInsets) -> some View {
        PlayerGestureOverlay(
            onSingleTap: { point in handleSingleTap(point, size: size, insets: insets) },
            onDoubleTap: { fraction in handleDoubleTap(fraction) },
            onPanBegan: { handlePanBegan() },
            onPanChanged: { translation, startFraction in
                handlePanChanged(translation, startFraction: startFraction)
            },
            onPanEnded: { translation in handlePanEnded(translation) })
        .frame(width: size.width, height: size.height)
    }

    /// Double-tap / vertical-swipe surface for the bottom
    /// capsule's empty areas (landscape: the capsule blocks the
    /// gesture layer underneath, so side double-taps and volume/
    /// brightness swipes starting there did nothing).
    private func capsuleGestureLayer(insets: EdgeInsets) -> some View {
        GeometryReader { geo in
            Color.clear
                .contentShape(Rectangle())
                // Double-tap only. A drag recognizer here covered
                // the whole capsule (under every button) and stole
                // / cancelled bottom-button taps in testing, so
                // volume/brightness/seek swipes start on the video
                // surface, never on the controller capsule.
                .simultaneousGesture(
                    SpatialTapGesture(count: 2).onEnded { value in
                        guard geo.size.width > 0 else { return }
                        handleDoubleTap(value.location.x / geo.size.width)
                    })
        }
    }

    private func handleSingleTap(_ point: CGPoint, size: CGSize, insets: EdgeInsets) {
        // First tap must not be swallowed just showing the
        // controls: if it lands where a control sits (transport,
        // round Audio/CC/speed buttons, top back/rotate/lock), that
        // action happens too (after a beat, so a double tap can
        // cancel it). Anywhere else it toggles the controls.
        if showMoreMenu {
            // The backdrop normally intercepts this tap first;
            // if one ever reaches here, it only closes the menu,
            // never toggles the controls underneath it.
            closeMoreMenu()
            return
        }
        if locked {
            if point.y > size.height - 110,
               abs(point.x - safeCenterX(insets: insets, fullSize: size)) < 60 {
                locked = false
                showControls()
            }
            return
        }
        if controlsVisible {
            // A tap that lands on the bottom capsule or top bar
            // (even between buttons) must never hide the
            // controls — that made bottom buttons feel dead:
            // a near-miss hid everything instead of pressing.
            if point.y > size.height - insets.bottom - (size.width < 560 ? 142 : 164)
                || point.y < insets.top + 72 {
                showControls()
                return
            }
            pendingTapTask?.cancel()
            hideTask?.cancel()
            withAnimation(EVPAnimation.spring) { controlsVisible = false }
            return
        }
        withAnimation(EVPAnimation.spring) { showControls() }
        let compact = size.width < 560
        let landscape = size.width > size.height
        // The one controller line sits at the capsule's bottom:
        // Audio / CC / previous / play / next / Speed, all on
        // that single row. Centre measured up from the bottom
        // edge (14pt screen padding + safe-area inset + capsule
        // vertical padding + half the row height).
        let center = CGPoint(
            x: safeCenterX(insets: insets, fullSize: size),
            y: size.height - 14 - insets.bottom - (compact ? 6 : 12)
                - (compact ? 30 : 34))
        // Button centre offsets from the row centre, matching
        // controllerRow's widths + spacing in each orientation.
        let offsets = controllerOffsets(compact: compact, insets: insets,
                                        fullSize: size)
        let centers = offsets.map { center.x + $0 }
        let topY = insets.top + 10 + (compact ? 20 : 22)
        let topStep: CGFloat = (compact ? 40 : 44) + (compact ? 8 : 12)
        let menuX = size.width - (compact ? 12 : 16) - insets.trailing
            - (compact ? 20 : 22)
        let action: (() -> Void)?
        if abs(point.y - center.y) < (compact ? 32 : 36),
           let hit = centers.indices.min(by: {
               abs(point.x - centers[$0]) < abs(point.x - centers[$1])
           }), abs(point.x - centers[hit]) < (compact ? 26 : 34) {
            // First tap on the controller line itself: the
            // round Audio/CC/Speed buttons work exactly like
            // previous/play/next, on the same row.
            switch hit {
            case 0: action = { togglePopup(.audio) }
            case 1: action = { togglePopup(.subtitles) }
            case 2: action = hasPrevious ? { goPrevious() } : nil
            case 3: action = { controller.togglePlay(); showControls() }
            case 4: action = hasNext ? { goNext() } : nil
            default: action = { togglePopup(.speed) }
            }
        } else if abs(point.y - (center.y - (compact ? 30 : 34) - (compact ? 2 : 10) - 22)) < 24,
                  point.x > size.width - (compact ? 12 : 16) - insets.trailing
                      - EVPMetrics.barPadding - 84 {
            // Fill / Fullscreen beside the timeline, right side:
            // first tap works too, not just showing controls.
            let rightEdge = size.width - (compact ? 12 : 16) - insets.trailing
                - EVPMetrics.barPadding
            if point.x > rightEdge - 42 {
                action = { toggleFullscreen() }
            } else {
                action = { toggleFill() }
            }
        } else if abs(point.y - topY) < 28 {
            // Top row: back / rotate / lock / three-dot menu.
            if point.x < (compact ? 12 : 16) + insets.leading + topStep {
                action = { dismiss() }
            } else if landscape, abs(point.x - (menuX - topStep * 3)) < topStep / 2 {
                action = { toggleAudioOnly() }
            } else if abs(point.x - (menuX - topStep * 2)) < topStep / 2 {
                action = { toggleOrientation(landscape: landscape) }
            } else if abs(point.x - (menuX - topStep)) < topStep / 2 {
                action = { locked = true; controlsVisible = false }
            } else if abs(point.x - menuX) < topStep / 2 {
                action = { openMoreMenu() }
            } else {
                action = nil
            }
        } else {
            action = nil
        }
        if let action {
            pendingTapTask?.cancel()
            pendingTapTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 280_000_000)
                if !Task.isCancelled { action() }
            }
        }
    }

    private func handleDoubleTap(_ fraction: CGFloat) {
        // Fraction of the gesture view's own width, so left
        // always means back (a stale/mismatched width made
        // left double-taps jump +10s).
        pendingTapTask?.cancel()
        guard gesturesEnabled, !locked, !showMoreMenu else { return }
        if fraction < 1.0 / 3.0 {
            controller.skip(by: -seekStep)
            flashLabel("-\(Int(seekStep))s")
        } else if fraction > 2.0 / 3.0 {
            controller.skip(by: seekStep)
            flashLabel("+\(Int(seekStep))s")
        } else {
            controller.togglePlay()
        }
        showControls()
    }

    private func handlePanBegan() {
        panMode = .undecided
        panStartVolume = controller.volume
        panStartBrightness = UIScreen.main.brightness
    }

    private func handlePanChanged(_ translation: CGSize, startFraction: CGFloat) {
        guard gesturesEnabled, !locked, !showMoreMenu else { return }
        let dx = translation.width, dy = translation.height
        if panMode == .undecided {
            // Decide once, then lock: a vertical swipe can never
            // flip into a seek halfway through. The ratio is
            // forgiving so a slightly diagonal vertical swipe
            // still shows the volume/brightness HUD.
            if abs(dx) >= abs(dy), abs(dx) > 10 {
                panMode = .seek
            } else if abs(dy) > abs(dx), abs(dy) > 10 {
                panMode = startFraction < 0.5 ? .brightness : .volume
            } else {
                return
            }
        }
        switch panMode {
        case .seek:
            let delta = Double(dx) / 8
            flashLabel("\(delta >= 0 ? "+" : "")\(Int(delta))s - \(formatTime(controller.currentTime + delta))")
        case .brightness:
            let brightness = min(max(panStartBrightness - dy / 500, 0.05), 1)
            UIScreen.main.brightness = brightness
            indicatorTask?.cancel()
            indicator = GestureIndicator(kind: .brightness, value: Double(brightness))
        case .volume:
            let volume = min(max(panStartVolume - Float(dy) / 350, 0), 1)
            controller.setVolume(volume)
            indicatorTask?.cancel()
            indicator = GestureIndicator(kind: .volume, value: Double(volume))
        case .undecided:
            break
        }
    }

    private func handlePanEnded(_ translation: CGSize) {
        guard gesturesEnabled, !locked, !showMoreMenu else { return }
        if panMode == .seek {
            let delta = Double(translation.width) / 8
            controller.skip(by: delta)
            // Keep the seek label up briefly after release
            // instead of clearing it in the same instant.
            flashLabel("\(delta >= 0 ? "+" : "")\(Int(delta))s - \(formatTime(controller.currentTime))")
        }
        panMode = .undecided
        // HUD stays ~0.9s after the finger lifts (it used to
        // vanish instantly, so quick swipes showed no HUD).
        indicatorTask?.cancel()
        indicatorTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            if !Task.isCancelled { indicator = nil }
        }
        showControls()
    }

    // MARK: - Helpers

    private func showControls() {
        controlsVisible = true
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            if !Task.isCancelled, controller.isPlaying, !locked, !showMoreMenu, !showAudio, !showSubtitles, !showSpeed, !showInfo, !showEqualizer, !showSleepTimer, !showShare, !showSubtitleStyle, scrubTime == nil {
                withAnimation(EVPAnimation.spring) { controlsVisible = false }
            }
        }
    }

    @State private var labelTask: Task<Void, Never>?
    private func flashLabel(_ text: String) {
        gestureLabel = text
        labelTask?.cancel()
        labelTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            if !Task.isCancelled { gestureLabel = nil }
        }
    }

    private func showToast(_ text: String) {
        // Token task: an older toast's timer must never clear a
        // newer one (screenshot result vanished that way).
        toastTask?.cancel()
        withAnimation(EVPAnimation.spring) { toast = text }
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if !Task.isCancelled {
                withAnimation(EVPAnimation.spring) { toast = nil }
            }
        }
    }

    private func screenshot() async {
        showControls()
        showToast("Saving screenshot\u{2026}")
        let result = await controller.saveScreenshot()
        showToast(result)
        showControls()
    }

    private func toggleOrientation(landscape: Bool) {
        manualOrientation = true
        setOrientation(landscape ? .portrait : .landscape)
        showControls()
    }

    /// Portrait video stays portrait, landscape video goes landscape,
    /// once, until Arafat rotates manually.
    private func autoOrient(aspect: CGFloat) {
        guard !manualOrientation, !didAutoOrient, aspect > 0 else { return }
        didAutoOrient = true
        if aspect > 1.15 { setOrientation(.landscapeRight) }
        else if aspect < 0.87 { setOrientation(.portrait) }
    }

    private func setOrientation(_ orientation: UIInterfaceOrientationMask) {
        // The app-delegate mask is what iOS honours; without it
        // requestGeometryUpdate silently does nothing and the
        // rotate button appears dead in portrait.
        OrientationLock.mask = orientation
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })
            ?? UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene }).first
        else { return }
        scene.keyWindow?.rootViewController?
            .setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientation)) { _ in }
    }
}

/// Timeline like iPhone Photos: the bar thickens while dragging, a
/// glass preview bubble (frame thumbnail + time) floats above the
/// finger, and scrubbing is smooth with a light haptic per second.
/// Unsupported formats (e.g. MKV) show the time bubble only.
struct SeekBar: View {
    let value: TimeInterval
    let total: TimeInterval
    var thumbnail: (TimeInterval) async -> UIImage? = { _ in nil }
    var onScrubChange: (TimeInterval?) -> Void = { _ in }
    let onSeek: (TimeInterval) -> Void

    @State private var scrubbing: Double?
    @State private var preview: UIImage?
    @State private var previewBucket = -1
    @State private var lastHapticSecond = -1

    private var isScrubbing: Bool { scrubbing != nil }

    var body: some View {
        GeometryReader { geo in
            let fraction = total > 0 ? min(max((scrubbing ?? value) / total, 0), 1) : 0
            let trackHeight: CGFloat = isScrubbing ? 14 : 7
            let knob: CGFloat = isScrubbing ? 26 : 18
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.28)).frame(height: trackHeight)
                Capsule().fill(LinearGradient(colors: [EVPTheme.orangeLight, EVPTheme.orange],
                                              startPoint: .leading, endPoint: .trailing))
                    .frame(width: geo.size.width * fraction, height: trackHeight)
                Circle().fill(EVPTheme.orangeLight)
                    .frame(width: knob, height: knob)
                    .shadow(color: .black.opacity(0.45), radius: 5, y: 2)
                    .offset(x: min(max(0, geo.size.width * fraction - knob / 2),
                                   max(0, geo.size.width - knob)))
                if let scrubbing {
                    previewBubble(time: scrubbing)
                        .offset(x: min(max(0, geo.size.width * fraction - 58),
                                       max(0, geo.size.width - 116)),
                                y: preview == nil ? -54 : -104)
                        .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .bottom)))
                }
            }
            .frame(height: 28)
            .contentShape(Rectangle())
            .animation(EVPAnimation.snappy, value: isScrubbing)
            .animation(EVPAnimation.snappy, value: preview == nil)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard total > 0 else { return }
                        let f = min(max(drag.location.x / geo.size.width, 0), 1)
                        let target = f * total
                        scrubbing = target
                        onScrubChange(target)
                        let second = Int(target)
                        if second != lastHapticSecond {
                            lastHapticSecond = second
                            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5)
                        }
                        let bucket = Int(target / 2)
                        if bucket != previewBucket {
                            previewBucket = bucket
                            Task { @MainActor in
                                let image = await thumbnail(target)
                                // Keep the last frame rather than
                                // blanking the bubble on a miss.
                                if previewBucket == bucket, let image {
                                    preview = image
                                }
                            }
                        }
                    }
                    .onEnded { drag in
                        guard total > 0 else { return }
                        let f = min(max(drag.location.x / geo.size.width, 0), 1)
                        let target = f * total
                        onSeek(target)
                        // Hold the scrub position briefly so the bar does
                        // not jump back before libVLC reports the new time.
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 350_000_000)
                            if scrubbing == target {
                                scrubbing = nil
                                preview = nil
                                previewBucket = -1
                                onScrubChange(nil)
                            }
                        }
                    }
            )
        }
        .frame(height: 28)
    }

    private func previewBubble(time: TimeInterval) -> some View {
        VStack(spacing: 5) {
            if let preview {
                Image(uiImage: preview)
                    .resizable().scaledToFill()
                    .frame(width: 104, height: 59)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(.black.opacity(0.18), lineWidth: 1))
            }
            Text(formatTime(time))
                .font(.caption.bold()).foregroundStyle(.white).monospacedDigit()
        }
        .padding(6)
        .frame(width: 116)
        .liquidGlass(cornerRadius: 16)
    }
}

/// Transparent UIKit gesture surface under the SwiftUI controls.
struct PlayerGestureOverlay: UIViewRepresentable {
    var onSingleTap: (CGPoint) -> Void
    var onDoubleTap: (CGFloat) -> Void  // x as fraction of width
    var onPanBegan: () -> Void
    var onPanChanged: (CGSize, CGFloat) -> Void  // start x as fraction
    var onPanEnded: (CGSize) -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let single = UITapGestureRecognizer(target: context.coordinator,
                                            action: #selector(Coordinator.single(_:)))
        let double = UITapGestureRecognizer(target: context.coordinator,
                                            action: #selector(Coordinator.double(_:)))
        double.numberOfTapsRequired = 2
        let pan = UIPanGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.pan(_:)))
        for recognizer in [single, double, pan] {
            recognizer.delegate = context.coordinator
            recognizer.cancelsTouchesInView = false
            view.addGestureRecognizer(recognizer)
        }
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: PlayerGestureOverlay
        private var panStartFraction: CGFloat = 0
        init(parent: PlayerGestureOverlay) { self.parent = parent }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer)
            -> Bool { true }

        @objc func single(_ recognizer: UITapGestureRecognizer) {
            parent.onSingleTap(recognizer.location(in: recognizer.view))
        }
        @objc func double(_ recognizer: UITapGestureRecognizer) {
            guard let view = recognizer.view, view.bounds.width > 0 else { return }
            parent.onDoubleTap(recognizer.location(in: view).x / view.bounds.width)
        }
        @objc func pan(_ recognizer: UIPanGestureRecognizer) {
            let t = recognizer.translation(in: recognizer.view)
            let size = CGSize(width: t.x, height: t.y)
            switch recognizer.state {
            case .began:
                if let view = recognizer.view, view.bounds.width > 0 {
                    panStartFraction = recognizer.location(in: view).x / view.bounds.width
                }
                parent.onPanBegan()
            case .changed:
                if max(abs(t.x), abs(t.y)) > 8 {
                    parent.onPanChanged(size, panStartFraction)
                }
            case .ended, .cancelled:
                if max(abs(t.x), abs(t.y)) > 8 {
                    parent.onPanEnded(size)
                }
            default:
                break
            }
        }
    }
}

/// System share sheet for the current video file, presented as a
/// sheet so the three-dot card can close first without cancelling it.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
