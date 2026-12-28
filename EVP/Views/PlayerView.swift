import AVFoundation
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
    // Three-dot menu: custom Liquid Glass card that morphs out
    // of its button (matched geometry + spring), instead of the
    // native Menu, whose iOS 26 morph is not guaranteed and
    // does not exist at all on iOS 17-25. Loop / A-B expand
    // inline inside the card as a second level.
    @State private var showMoreMenu = false
    @State private var moreMenuSection: MoreMenuSection?
    @Namespace private var moreMenuNamespace
    @Namespace private var popupNamespace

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

    enum PanMode { case undecided, seek, brightness, volume }

    struct GestureIndicator: Equatable {
        enum Kind { case volume, brightness }
        let kind: Kind
        let value: Double  // 0...1
    }

    @AppStorage("evp.seekStep") private var seekStep = 10.0
    @AppStorage("evp.gesturesEnabled") private var gesturesEnabled = true
    @AppStorage("evp.rememberPosition") private var rememberPosition = true
    // Fill = picture crops to cover the whole screen; Fit = whole
    // video visible with black bars. Persisted across videos/launches.
    @AppStorage("evp.videoFill") private var videoFill = false
    @AppStorage("evp.loopMode") private var loopModeRaw = LoopMode.off.rawValue
    @AppStorage("evp.backgroundAudio") private var backgroundAudio = true
    @AppStorage("evp.appLanguage") private var appLanguage = "en"
    @AppStorage("evp.subtitleSize") private var subtitleSize = 20.0
    @AppStorage("evp.subtitleColor") private var subtitleColor = "white"

    private var loopMode: LoopMode { LoopMode(rawValue: loopModeRaw) ?? .off }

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
                                resumeAt: store.progress[next.id]?.position ?? 0)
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
            }
            .frame(width: fullSize.width, height: fullSize.height)
            .clipped()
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
            } else if controlsVisible {
                controls(compact: compact, landscape: landscape, insets: insets)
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
                Color.black.opacity(0.28)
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
                Color.black.opacity(0.28)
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
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .liquidGlass(cornerRadius: 20, tint: EVPTheme.orange)
                        .padding(.top, insets.top + 64)
                    Spacer()
                }
                .allowsHitTesting(false)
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
                        .liquidGlass(cornerRadius: 22, tint: EVPTheme.orange)
                }
                .padding(28)
                .liquidGlass(cornerRadius: 28)
                .padding(.leading, 32 + insets.leading)
                .padding(.trailing, 32 + insets.trailing)
            }
        }
        .frame(width: fullSize.width, height: fullSize.height)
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
            showControls()
        }
        .onDisappear {
            sleepTask?.cancel()
            sleepTask = nil
            controller.stop()
            setOrientation(.portrait)
        }
        .onChange(of: controller.isPlaying) { _, playing in
            if !playing { showControls() }  // pause/end: controls return, stay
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
        }
        .onChange(of: scenePhase) { _, phase in
            handleScenePhase(phase)
        }
    }

    // MARK: - Controls (no logo over video, no Settings button)

    private func controls(compact: Bool, landscape: Bool, insets: EdgeInsets) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: compact ? 8 : 12) {
                GlassCircleButton(icon: "caret-left", size: compact ? EVPMetrics.topButtonCompact : EVPMetrics.topButton,
                              iconSize: compact ? EVPMetrics.topIconCompact : EVPMetrics.topIcon) { dismiss() }
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.subheadline.bold()).foregroundStyle(.white)
                        .lineLimit(compact ? 1 : 2).truncationMode(.tail)
                    Text("\(item.formatBadge) · \(item.folderName)")
                        .font(.caption).foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1).truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .frame(minHeight: compact ? EVPMetrics.topButtonCompact : EVPMetrics.topButton)
                .liquidGlass(cornerRadius: (compact ? EVPMetrics.topButtonCompact : EVPMetrics.topButton) / 2)
                .layoutPriority(0)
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
                            if !showMoreMenu {
                                RoundedRectangle(
                                    cornerRadius: (compact ? EVPMetrics.topButtonCompact
                                                           : EVPMetrics.topButton) / 2,
                                    style: .continuous)
                                    .fill(.white.opacity(0.08))
                                    .matchedGeometryEffect(id: "evp-more-menu",
                                                           in: moreMenuNamespace)
                            }
                        }
                        .liquidGlass(cornerRadius: (compact ? EVPMetrics.topButtonCompact : EVPMetrics.topButton) / 2)
                        .contentShape(Circle())
                }
                .buttonStyle(GlassPressStyle())
                .accessibilityLabel("More options")
                .accessibilityAddTraits(showMoreMenu ? [.isSelected] : [])
                .elasticDrag()
            }
            .padding(.leading, (compact ? 12 : 16) + insets.leading)
            .padding(.trailing, (compact ? 12 : 16) + insets.trailing)
            .padding(.top, 10 + insets.top)

            // No centre transport row: play/pause and previous/
            // next live in the bottom capsule (the controller), so
            // the picture itself stays clear and there is only
            // one set of transport buttons to look for.
            Spacer().allowsHitTesting(false)

            bottomCapsule(compact: compact, landscape: landscape, insets: insets)
                .padding(.leading, (compact ? 12 : 16) + insets.leading)
                .padding(.trailing, (compact ? 12 : 16) + insets.trailing)
                .padding(.bottom, 14 + insets.bottom)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        let cardWidth = min(landscape ? 320 : 304,
                            fullSize.width - insets.leading - insets.trailing - 24)
        let top = insets.top + 10 + buttonSize + 8
        let maxCardHeight = max(220, fullSize.height - top - insets.bottom - 16)
        // Estimated content height (8 rows + divider + padding,
        // plus the expanded section when open). The card hugs
        // this height in portrait and caps + scrolls in
        // landscape; if Dynamic Type makes rows taller than the
        // estimate the card simply scrolls a little, so every
        // row stays reachable either way.
        var estimatedHeight: CGFloat = 8 * 43 + 9 + 16 + 16
        if moreMenuSection == .loop { estimatedHeight += 3 * 40 + 6 }
        if moreMenuSection == .abRepeat {
            estimatedHeight += CGFloat(abStart != nil || abEnd != nil ? 3 : 2) * 40 + 6
        }
        let cardHeight = min(estimatedHeight, maxCardHeight)
        return ScrollView(showsIndicators: false) {
            VStack(spacing: 2) {
                moreMenuRow(icon: "info", title: tr("Video Info", appLanguage)) {
                    closeMoreMenu()
                    showInfo = true
                }
                moreMenuRow(icon: "camera", title: tr("Save Screenshot", appLanguage)) {
                    closeMoreMenu()
                    Task { await screenshot() }
                }
                moreMenuRow(icon: "playlist", title: tr("Add to Playlist", appLanguage)) {
                    closeMoreMenu()
                    store.addToPlaylist(item)
                    showToast("Added to Playlist")
                }
                moreMenuRow(icon: "share", title: tr("Share", appLanguage)) {
                    closeMoreMenu()
                    showShare = true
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
                }
            }
            .padding(8)
        }
        .frame(width: cardWidth, height: cardHeight)
        .background {
            if showMoreMenu {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(.white.opacity(0.08))
                    .matchedGeometryEffect(id: "evp-more-menu",
                                           in: moreMenuNamespace)
            }
        }
        .liquidGlass(cornerRadius: 26)
        .transition(.opacity
            .combined(with: .scale(scale: 0.82, anchor: .topTrailing))
            .combined(with: .offset(y: -6)))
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
            .padding(.horizontal, 12).padding(.vertical, 11)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(GlassPressStyle())
        .elasticDrag(maxOffset: 8, stretch: 0.025)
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
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(selected ? EVPTheme.orange.opacity(0.20)
                                 : .white.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(GlassPressStyle())
        .elasticDrag(maxOffset: 8, stretch: 0.025)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    /// Previous/next video in the queue (not -10/+10: those stay
    /// on double-tap). Dimmed and disabled at either end.
    private func queueButton(icon: String, enabled: Bool, label: String,
                             compact: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            PhIcon(name: icon, size: compact ? 20 : 22)
                .foregroundStyle(.white)
                .frame(width: compact ? 42 : 46, height: compact ? 42 : 46)
                .liquidGlass(cornerRadius: compact ? 21 : 23,
                             tint: EVPTheme.orange.opacity(0.6))
                .frame(width: 52, height: 52)
                .contentShape(Circle())
                .opacity(enabled ? 1 : 0.35)
        }
        .buttonStyle(GlassPressStyle())
        .disabled(!enabled || switching)
        .accessibilityLabel(label)
        .elasticDrag(maxOffset: 11, enabled: enabled && !switching)
    }

    private func surfaceSize(_ screen: CGSize) -> CGSize {
        let aspect = controller.videoAspect
        guard videoFill, aspect > 0, screen.width > 0, screen.height > 0 else {
            return screen
        }
        if screen.width / screen.height > aspect {
            return CGSize(width: screen.width, height: screen.width / aspect)
        }
        return CGSize(width: screen.height * aspect, height: screen.height)
    }

    private func toggleFill() {
        videoFill.toggle()
        showToast(videoFill ? "Fill screen" : "Fit video")
        showControls()
    }

    /// Bottom transport row inside the capsule: previous video,
    /// play/pause, next video centred, fullscreen at the trailing
    /// edge. This is the one primary controller; the top bar
    /// keeps back/title/rotate/lock/menu only. -10/+10 seconds
    /// live on double-tap left/right, not here.
    private func controllerRow(compact: Bool, landscape: Bool) -> some View {
        ZStack {
            HStack(spacing: 20) {
                queueButton(icon: "skip-back", enabled: hasPrevious,
                            label: "Previous video", compact: compact) {
                    goPrevious()
                }
                Button { controller.togglePlay(); showControls() } label: {
                    PhIcon(name: controller.isPlaying ? "pause" : "play",
                           size: compact ? 22 : 24)
                        .foregroundStyle(.white)
                        .frame(width: compact ? 48 : 52, height: compact ? 48 : 52)
                        .liquidGlass(cornerRadius: compact ? 24 : 26, tint: EVPTheme.orange)
                        .frame(width: 56, height: 56)
                        .contentShape(Circle())
                }
                .buttonStyle(GlassPressStyle())
                .accessibilityLabel(controller.isPlaying ? "Pause" : "Play")
                .elasticDrag(maxOffset: 11)
                queueButton(icon: "skip-forward", enabled: hasNext,
                            label: "Next video", compact: compact) {
                    goNext()
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private func bottomCapsule(compact: Bool, landscape: Bool, insets: EdgeInsets) -> some View {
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
                GlassCircleButton(icon: videoFill ? "shrink" : "expand",
                                  size: 32, iconSize: EVPMetrics.pillIcon,
                                  tint: videoFill ? EVPTheme.orange : nil) { toggleFill() }
                .accessibilityLabel(videoFill ? "Fit video" : "Fill screen")
                GlassCircleButton(icon: landscape ? "corners-in" : "corners-out",
                                  size: 32, iconSize: EVPMetrics.pillIcon) {
                    toggleOrientation(landscape: landscape)
                }
                .accessibilityLabel("Fullscreen")
            }
            controllerRow(compact: compact, landscape: landscape)
            if compact {
                // Portrait: pills share the width equally, volume on its own
                // row — nothing can overflow or stretch vertically.
                HStack(spacing: 8) {
                    pillButton(kind: .audio, icon: "speaker-high",
                               label: selectedAudioShort == "—" ? "Audio" : selectedAudioShort,
                               active: false, expand: true) { togglePopup(.audio) }
                    pillButton(kind: .subtitles, icon: "closed-captioning",
                               label: controller.selectedSubtitleID == nil ? "CC Off" : "CC On",
                               active: controller.selectedSubtitleID != nil,
                               expand: true) { togglePopup(.subtitles) }
                    pillButton(kind: .speed, icon: "gauge",
                               label: String(format: "%.2gx", controller.rate),
                               active: controller.rate != 1, expand: true) { togglePopup(.speed) }
                }
                // No volume slider: side-slide gesture controls volume.
                // Fullscreen sits in the controller row above.
            } else {
                HStack(spacing: 10) {
                    pillButton(kind: .audio, icon: "speaker-high",
                               label: "Audio · \(selectedAudioShort)",
                               active: false, expand: true) { togglePopup(.audio) }
                    pillButton(kind: .subtitles, icon: "closed-captioning",
                               label: controller.selectedSubtitleID == nil ? "CC · Off" : "CC · On",
                               active: controller.selectedSubtitleID != nil,
                               expand: true) { togglePopup(.subtitles) }
                    pillButton(kind: .speed, icon: "gauge",
                               label: String(format: "%.2gx", controller.rate),
                               active: controller.rate != 1, expand: true) { togglePopup(.speed) }
                }
            }
        }
        .padding(.horizontal, EVPMetrics.barPadding).padding(.vertical, compact ? 6 : 12)
        .frame(maxWidth: .infinity)
        // The capsule covers much of the landscape screen, so
        // double-tap / vertical swipe starting on its empty
        // areas must still work (they only lived on the surface
        // underneath before, which the capsule blocks).
        .background { capsuleGestureLayer(insets: insets) }
        .liquidGlass(cornerRadius: EVPMetrics.barRadius)
        .contentShape(RoundedRectangle(cornerRadius: EVPMetrics.barRadius, style: .continuous))
        .allowsHitTesting(true)
        // No elastic drag on the whole capsule: each button/pill inside
        // squishes on its own, like individual iPhone controls.
    }

    private var selectedAudioShort: String {
        controller.audioTracks.first { $0.id == controller.selectedAudioID }?.shortLabel ?? "—"
    }

    private func pillButton(kind: SmallPopup, icon: String, label: String, active: Bool, expand: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                PhIcon(name: icon, size: EVPMetrics.pillIcon)
                Text(label).font(.system(size: 14, weight: .bold))
                    .lineLimit(1).minimumScaleFactor(0.72)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(minWidth: expand ? nil : 118)
            .frame(maxWidth: expand ? .infinity : nil)
            .frame(height: EVPMetrics.pillHeight)
            .background {
                // Morph source: the popup card grows out of
                // this pill, exactly like the three-dot menu.
                if !popupOpen(kind) {
                    RoundedRectangle(cornerRadius: EVPMetrics.pillRadius, style: .continuous)
                        .fill(.white.opacity(0.08))
                        .matchedGeometryEffect(id: "evp-popup-\(kind)", in: popupNamespace)
                }
            }
            .liquidGlass(cornerRadius: EVPMetrics.pillRadius, tint: active ? EVPTheme.orange : nil)
            .frame(height: 44)  // full iOS hit target, visual pill stays 36
            .contentShape(Capsule())
        }
        .buttonStyle(GlassPressStyle())
        .elasticDrag(maxOffset: 10, stretch: 0.04)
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
    private func togglePopup(_ kind: SmallPopup) {
        hideTask?.cancel(); controlsVisible = true
        if kind != .subtitles { showSubtitleStyle = false }
        // Same morph spring as the three-dot menu.
        withAnimation(.spring(response:0.42,dampingFraction:0.78)) {
            switch kind {
            case .audio: showAudio.toggle(); showSubtitles=false; showSpeed=false
            case .subtitles: showSubtitles.toggle(); showAudio=false; showSpeed=false
            case .speed: showSpeed.toggle(); showAudio=false; showSubtitles=false
            }
        }
        if showAudio || showSubtitles || showSpeed { /* stay open, no auto-hide */ } else { showControls() }
    }
    private func closePopup() {
        withAnimation(.spring(response:0.36,dampingFraction:0.86)) { showAudio=false; showSubtitles=false; showSpeed=false; showSubtitleStyle=false }
        showControls()
    }
    private func popupRow(_ label:String, selected:Bool, action:@escaping()->Void)->some View{
        Button(action:action){ HStack{ Text(label).font(.subheadline.bold()).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8); Spacer(minLength:8); if selected{ PhIcon(name:"check",size:18).foregroundStyle(EVPTheme.orangeLight)} }
        .padding(.horizontal,14).padding(.vertical,10)
        .background(selected ? EVPTheme.orange.opacity(0.28) : .white.opacity(0.06), in:RoundedRectangle(cornerRadius:16,style:.continuous))
        .contentShape(RoundedRectangle(cornerRadius:16,style:.continuous)) }.buttonStyle(GlassPressStyle()).elasticDrag(maxOffset:8,stretch:0.025)
    }
    private func smallPopup(compact:Bool,insets:EdgeInsets,fullSize:CGSize)->some View{
        VStack{ Spacer().allowsHitTesting(false)
            VStack(alignment:.leading,spacing:6){
                if showSpeed {
                    HStack(spacing:6){ ForEach([Float(0.5),1.0,1.5,2.0],id:\.self){ v in
                        Button{ controller.setRate(v); closePopup() } label:{ Text(String(format:"%.2gx",v)).font(.subheadline.bold()).foregroundStyle(.white).frame(maxWidth:.infinity).padding(.vertical,10).background(controller.rate==v ? EVPTheme.orange.opacity(0.45) : .white.opacity(0.07),in:Capsule()) }.buttonStyle(GlassPressStyle()).elasticDrag(maxOffset:8,stretch:0.04) } }
                } else if showAudio {
                    if controller.audioTracks.isEmpty { Text("One audio track").font(.subheadline.bold()).foregroundStyle(.white.opacity(0.8)).padding(.horizontal,6).padding(.vertical,4) }
                    ForEach(controller.audioTracks){ o in popupRow(o.shortLabel,selected:o.id==controller.selectedAudioID){ controller.selectAudio(o); closePopup() } }
                } else if showSubtitles, showSubtitleStyle {
                    popupRow("‹  " + tr("Subtitle Style",appLanguage),selected:false){ withAnimation(.spring(response:0.38,dampingFraction:0.85)){ showSubtitleStyle=false } }
                    subtitleStyleControls
                } else if showSubtitles {
                    popupRow("Off",selected:controller.selectedSubtitleID==nil){ controller.selectSubtitle(nil); closePopup() }
                    if controller.subtitles.isEmpty { Text("No subtitle tracks").font(.caption.bold()).foregroundStyle(.white.opacity(0.65)).padding(.horizontal,6) }
                    ForEach(controller.subtitles){ o in popupRow(o.label,selected:o.id==controller.selectedSubtitleID){ controller.selectSubtitle(o); closePopup() } }
                    popupRow(tr("Subtitle Style",appLanguage),selected:false){ withAnimation(.spring(response:0.38,dampingFraction:0.85)){ showSubtitleStyle=true } }
                }
            }
            .padding(8).frame(maxWidth:compact ? 330 : 360)
            .background {
                if let kind = openPopupKind {
                    RoundedRectangle(cornerRadius:24,style:.continuous)
                        .fill(.white.opacity(0.08))
                        .matchedGeometryEffect(id:"evp-popup-\(kind)",in:popupNamespace)
                }
            }
            .liquidGlass(cornerRadius:24)
            .padding(.leading,(compact ? 12:16)+insets.leading).padding(.trailing,(compact ? 12:16)+insets.trailing)
            // Sit just above bottom capsule (seek+transport+pills)
            .padding(.bottom,insets.bottom + (compact ? 196 : 188))
            .transition(.opacity.combined(with:.scale(scale:0.82,anchor:.bottom)).combined(with:.offset(y:10)))
        }
        .frame(width:fullSize.width,height:fullSize.height)
    }
    /// Subtitle size + colour, inside the CC sheet as requested.
    /// libVLC reads these when media is created, so Apply Now
    /// rebuilds playback at the same position with the new style.
    private var subtitleStyleControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("Subtitle Size", appLanguage)).foregroundStyle(.white).bold()
                Spacer()
                Text("\(Int(subtitleSize))").foregroundStyle(EVPTheme.orangeLight)
                    .bold().monospacedDigit()
            }
            Slider(value: $subtitleSize, in: 14...32, step: 1)
                .tint(EVPTheme.orange)
            Text(tr("Subtitle Color", appLanguage)).foregroundStyle(.white).bold()
            HStack(spacing: 12) {
                ForEach(SubtitleColorOption.all) { option in
                    Button {
                        subtitleColor = option.id
                    } label: {
                        Circle().fill(option.color)
                            .frame(width: 34, height: 34)
                            .overlay(Circle().strokeBorder(
                                subtitleColor == option.id
                                    ? EVPTheme.orange : .black.opacity(0.18),
                                lineWidth: subtitleColor == option.id ? 3 : 1))
                    }
                    .buttonStyle(GlassPressStyle())
                    .elasticDrag(maxOffset: 8, stretch: 0.05)
                    .accessibilityLabel(option.name)
                }
                Spacer()
                Text(SubtitleColorOption.option(for: subtitleColor).name)
                    .foregroundStyle(.white.opacity(0.75)).font(.subheadline.bold())
            }
            Button {
                controller.applySubtitleStyle()
                closePopup()
                showToast("Subtitle style applied")
                showControls()
            } label: {
                Text("Apply Now").font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 11)
                    .liquidGlass(cornerRadius: 18, tint: EVPTheme.orange)
            }
            .buttonStyle(GlassPressStyle())
            .elasticDrag(maxOffset: 8, stretch: 0.02)
            Text("Style also applies automatically to the next video.")
                .font(.caption).foregroundStyle(.white.opacity(0.55))
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
    }

    private var infoContent: some View {
        VStack(spacing: 2) {
            ForEach(controller.videoInfo, id: \.0) { row in
                HStack {
                    Text(row.0).foregroundStyle(.white.opacity(0.65))
                    Spacer()
                    Text(row.1).foregroundStyle(.white).bold()
                }
                .padding(.vertical, 6)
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
        let cardWidth = min(360, fullSize.width - insets.leading - insets.trailing - 24)
        let top = insets.top + 10 + (compact ? EVPMetrics.topButtonCompact : EVPMetrics.topButton) + 8
        let maxHeight = max(220, fullSize.height - top - insets.bottom - 16)
        return VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline.bold()).foregroundStyle(.white)
            if showEqualizer {
                // Only the equalizer is tall enough to scroll;
                // info/sleep hug their content like a menu card.
                ScrollView(showsIndicators: false) { equalizerContent }
                    .frame(maxHeight: maxHeight - 52)
            } else if showInfo { infoContent }
            else { sleepTimerContent }
        }
        .padding(16)
        .frame(width: cardWidth)
        .liquidGlass(cornerRadius: 26)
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
                Text(label).foregroundStyle(.white).font(.body)
                Spacer()
                if selected {
                    PhIcon(name: "check", size: 22).foregroundStyle(EVPTheme.orangeLight)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .liquidGlass(cornerRadius: 20, tint: selected ? EVPTheme.orange.opacity(0.5) : nil)
        }
        .buttonStyle(GlassPressStyle())
        .elasticDrag(maxOffset: 8, stretch: 0.02)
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
            .padding(16)
            .liquidGlass(cornerRadius: EVPMetrics.cardRadius)

            // libVLC's built-in presets.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(controller.eqPresetNames, id: \.self) { name in
                        Button(name) { controller.selectEqualizerPreset(named: name) }
                            .font(.subheadline.bold()).foregroundStyle(.white)
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .liquidGlass(cornerRadius: 18,
                                         tint: controller.eqEnabled
                                             && controller.eqPresetName == name
                                             ? EVPTheme.orange : nil)
                            .buttonStyle(GlassPressStyle())
                            .elasticDrag(maxOffset: 8, stretch: 0.04)
                    }
                }
                .padding(.vertical, 2)
            }

            VStack(spacing: 12) {
                eqSliderRow(label: "Preamp", value: controller.eqPreamp) {
                    controller.setEqualizerPreamp($0)
                }
                ForEach(Array(controller.eqBands.enumerated()), id: \.offset) { index, gain in
                    eqSliderRow(label: eqBandLabel(index), value: gain) {
                        controller.setEqualizerBand(index, gain: $0)
                    }
                }
            }
            .padding(16)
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
        HStack(spacing: 12) {
            Text(label).font(.caption.bold()).foregroundStyle(.white)
                .frame(width: 62, alignment: .leading).monospacedDigit()
            Slider(value: Binding(get: { Double(value) },
                                  set: { set(Float($0)) }),
                   in: -20...20, step: 0.5)
                .tint(EVPTheme.orange)
            Text(String(format: "%+.0f dB", value))
                .font(.caption.bold()).foregroundStyle(EVPTheme.orangeLight)
                .frame(width: 52, alignment: .trailing).monospacedDigit()
        }
    }

    private var sleepTimerContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if sleepDeadline != nil {
                HStack(spacing: 10) {
                    PhIcon(name: "moon", size: 22).foregroundStyle(EVPTheme.orangeLight)
                    Text("Pausing in \(formatTime(sleepRemaining))")
                        .foregroundStyle(.white).bold().monospacedDigit()
                    Spacer()
                }
                .padding(16)
                .liquidGlass(cornerRadius: EVPMetrics.cardRadius, tint: EVPTheme.orange)
            }
            ForEach([15, 30, 45, 60], id: \.self) { minutes in
                sheetRow(label: "\(minutes) minutes",
                         selected: sleepDeadline != nil
                             && abs(sleepRemaining - Double(minutes * 60)) < 30) {
                    setSleepTimer(minutes: minutes)
                    showSleepTimer = false
                }
            }
            if sleepDeadline != nil {
                Button(role: .destructive) {
                    cancelSleepTimer()
                    showSleepTimer = false
                    showToast("Sleep timer off")
                } label: {
                    Text("Turn Off").foregroundStyle(.red)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 16).padding(.vertical, 14)
                        .liquidGlass(cornerRadius: 20)
                }
                .buttonStyle(GlassPressStyle())
                .elasticDrag(maxOffset: 8, stretch: 0.02)
            }
            Text("Playback pauses when the timer ends.")
                .font(.caption).foregroundStyle(.white.opacity(0.55))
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
    private func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .background:
            if backgroundAudio {
                try? AVAudioSession.sharedInstance().setActive(true)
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
        // Audio/CC/speed pills, top back/rotate/lock), that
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
               abs(point.x - size.width / 2) < 60 {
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
            if point.y > size.height - insets.bottom - 196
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
        // Transport row centre, measured up from the capsule's
        // bottom edge (14pt screen padding + safe-area inset +
        // 12pt capsule padding + 36pt pills + 10pt spacing +
        // half the play button).
        let center = CGPoint(
            x: size.width / 2,
            y: size.height - 14 - insets.bottom - 12 - 36 - 10
                - (compact ? 24 : 26))
        let queueOffset: CGFloat = compact ? 63 : 71
        let pillY = size.height - 14 - insets.bottom - 12 - 18
        let topY = insets.top + 10 + (compact ? 20 : 22)
        let topStep: CGFloat = (compact ? 40 : 44) + (compact ? 8 : 12)
        let menuX = size.width - (compact ? 12 : 16) - insets.trailing
            - (compact ? 20 : 22)
        let action: (() -> Void)?
        if abs(point.x - center.x) < 34, abs(point.y - center.y) < 34 {
            action = { controller.togglePlay(); showControls() }
        } else if hasPrevious,
                  abs(point.x - (center.x - queueOffset)) < 30,
                  abs(point.y - center.y) < 30 {
            action = { goPrevious() }
        } else if hasNext,
                  abs(point.x - (center.x + queueOffset)) < 30,
                  abs(point.y - center.y) < 30 {
            action = { goNext() }
        } else if abs(point.y - (center.y - (compact ? 24 : 26) - 24)) < 24,
                  point.x > size.width - (compact ? 12 : 16) - insets.trailing
                      - EVPMetrics.barPadding - 84 {
            // Fill / Fullscreen beside the timeline, right side:
            // first tap works too, not just showing controls.
            let rightEdge = size.width - (compact ? 12 : 16) - insets.trailing
                - EVPMetrics.barPadding
            if point.x > rightEdge - 42 {
                action = { toggleOrientation(landscape: landscape) }
            } else {
                action = { toggleFill() }
            }
        } else if abs(point.y - pillY) < 26 {
            // Audio / CC / speed pills share the width equally
            // in both orientations: first tap opens the popup.
            let inner = size.width - 2 * ((compact ? 12 : 16) + EVPMetrics.barPadding)
                - insets.leading - insets.trailing
            let third = inner / 3
            let x = point.x - (compact ? 12 : 16) - insets.leading
                - EVPMetrics.barPadding
            if x < third { action = { togglePopup(.audio) } }
            else if x < third * 2 { action = { togglePopup(.subtitles) } }
            else { action = { togglePopup(.speed) } }
        } else if abs(point.y - topY) < 28 {
            // Top row: back / rotate / lock / three-dot menu.
            if point.x < (compact ? 12 : 16) + insets.leading + topStep {
                action = { dismiss() }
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
            if abs(dx) > abs(dy) * 1.15, abs(dx) > 12 {
                panMode = .seek
            } else if abs(dy) > abs(dx) * 1.15, abs(dy) > 12 {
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
            indicator = GestureIndicator(kind: .brightness, value: Double(brightness))
        case .volume:
            let volume = min(max(panStartVolume - Float(dy) / 350, 0), 1)
            controller.setVolume(volume)
            indicator = GestureIndicator(kind: .volume, value: Double(volume))
        case .undecided:
            break
        }
    }

    private func handlePanEnded(_ translation: CGSize) {
        guard gesturesEnabled, !locked, !showMoreMenu else { return }
        if panMode == .seek {
            controller.skip(by: Double(translation.width) / 8)
        }
        panMode = .undecided
        gestureLabel = nil
        indicator = nil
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
        toast = text
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            toast = nil
        }
    }

    private func screenshot() async {
        showControls()
        showToast(await controller.saveScreenshot())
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
                if max(abs(t.x), abs(t.y)) > 12 {
                    parent.onPanChanged(size, panStartFraction)
                }
            case .ended, .cancelled:
                if max(abs(t.x), abs(t.y)) > 12 {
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
