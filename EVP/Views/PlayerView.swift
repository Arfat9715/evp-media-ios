import SwiftUI
import UIKit

struct PlayerView: View {
    let item: VideoItem
    let url: URL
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
    @State private var showInfo = false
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

    init(item: VideoItem, url: URL, resumeAt: TimeInterval) {
        self.item = item
        self.url = url
        _controller = StateObject(wrappedValue: PlayerController(url: url, resumeAt: resumeAt))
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
        let insets = geo.safeAreaInsets
        let fullSize = CGSize(
            width: geo.size.width + insets.leading + insets.trailing,
            height: geo.size.height + insets.top + insets.bottom)
        let compact = fullSize.width < 560
        let landscape = fullSize.width > fullSize.height
        ZStack {
            Color.black
            // Video surface is always the full physical screen,
            // edge to edge, in both orientations. Controls below
            // are an overlay on top of it, never a layout sibling
            // that can shrink or move the picture on rotate.
            VLCPlayerSurface(controller: controller)
                .frame(width: fullSize.width, height: fullSize.height)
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
                    .transition(.opacity.combined(with: .scale(scale: 0.985))
                        .combined(with: .offset(y: 8)))
            }
            if let gestureLabel {
                Text(gestureLabel)
                    .font(.headline.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .liquidGlass(cornerRadius: 22)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
            if let indicator {
                // Volume/brightness feedback: icon, percent and a
                // bar, on the side being swiped (brightness left,
                // volume right), like the system HUD.
                HStack {
                    if indicator.kind == .volume { Spacer() }
                    VStack(spacing: 8) {
                        PhIcon(name: indicator.kind == .volume ? "speaker-high" : "sun",
                               size: 26)
                            .foregroundStyle(.white)
                        Text("\(Int((indicator.value * 100).rounded()))%")
                            .font(.headline.bold()).foregroundStyle(.white)
                            .monospacedDigit()
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.28))
                            Capsule().fill(EVPTheme.orange)
                                .frame(width: 96 * min(max(indicator.value, 0), 1))
                        }
                        .frame(width: 96, height: 6)
                    }
                    .padding(.horizontal, 18).padding(.vertical, 14)
                    .liquidGlass(cornerRadius: 24)
                    if indicator.kind == .brightness { Spacer() }
                }
                .padding(.horizontal, 28 + max(insets.leading, insets.trailing))
                .allowsHitTesting(false)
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
                .padding(.horizontal, 32)
            }
        }
        .frame(width: fullSize.width, height: fullSize.height)
        // Shift from the safe-area origin back to the physical
        // screen corner: video full-screen, controls inset.
        .offset(x: -insets.leading, y: -insets.top)
        }
        .statusBarHidden(!controlsVisible || locked)
        .onAppear {
            let storeRef = store
            let itemID = item.id
            let remember = rememberPosition
            controller.onProgress = { [weak storeRef] position, duration in
                guard remember else { return }
                storeRef?.recordProgress(id: itemID, position: position, duration: duration)
            }
            showControls()
        }
        .onDisappear {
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
        .sheet(isPresented: $showAudio) { audioSheet }
        .sheet(isPresented: $showSubtitles) { subtitleSheet }
        .sheet(isPresented: $showSpeed) { speedSheet }
        .sheet(isPresented: $showInfo) { infoSheet }
    }

    // MARK: - Controls (no logo over video, no Settings button)

    private func controls(compact: Bool, landscape: Bool, insets: EdgeInsets) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: compact ? 8 : 12) {
                GlassCircleButton(icon: "caret-left", size: compact ? EVPMetrics.topButtonCompact : EVPMetrics.topButton,
                              iconSize: compact ? EVPMetrics.topIconCompact : EVPMetrics.topIcon) { dismiss() }
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.subheadline.bold()).foregroundStyle(.white)
                        .lineLimit(2).truncationMode(.tail)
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
                Menu {
                    Button { showInfo = true } label: { Label("Video Info", systemImage: "info.circle") }
                    Button { Task { await screenshot() } } label: {
                        Label("Save Screenshot", systemImage: "camera")
                    }
                    Button { store.addToPlaylist(item); showToast("Added to Playlist") } label: {
                        Label("Add to Playlist", systemImage: "list.bullet")
                    }
                    ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
                } label: {
                    PhIcon(name: "dots-three-vertical",
                           size: compact ? EVPMetrics.topIconCompact : EVPMetrics.topIcon)
                        .foregroundStyle(.white)
                        .frame(width: compact ? EVPMetrics.topButtonCompact : EVPMetrics.topButton,
                               height: compact ? EVPMetrics.topButtonCompact : EVPMetrics.topButton)
                        .liquidGlass(cornerRadius: (compact ? EVPMetrics.topButtonCompact : EVPMetrics.topButton) / 2)
                }
            }
            .padding(.leading, (compact ? 12 : 16) + insets.leading)
            .padding(.trailing, (compact ? 12 : 16) + insets.trailing)
            .padding(.top, 10 + insets.top)

            // No centre transport row: play/pause and skip live
            // in the bottom capsule (the primary controller), so
            // the picture itself stays clear and there is only
            // one set of transport buttons to look for.
            Spacer().allowsHitTesting(false)

            bottomCapsule(compact: compact, landscape: landscape)
                .padding(.leading, (compact ? 12 : 16) + insets.leading)
                .padding(.trailing, (compact ? 12 : 16) + insets.trailing)
                .padding(.bottom, 14 + insets.bottom)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func skipButton(icon: String, delta: TimeInterval, compact: Bool) -> some View {
        Button { controller.skip(by: delta); showControls() } label: {
            VStack(spacing: 1) {
                PhIcon(name: icon, size: compact ? 18 : 20)
                Text("\(Int(seekStep))s").font(.caption2.bold())
            }
            .foregroundStyle(.white)
            .frame(width: compact ? 42 : 46, height: compact ? 42 : 46)
            .liquidGlass(cornerRadius: compact ? 21 : 23, tint: EVPTheme.orange.opacity(0.6))
            .contentShape(Circle())
        }
        .buttonStyle(GlassPressStyle())
        .accessibilityLabel(delta < 0 ? "Back \(Int(seekStep)) seconds"
                                      : "Forward \(Int(seekStep)) seconds")
    }

    /// Bottom transport row inside the capsule: -10s, play/pause,
    /// +10s centred, fullscreen at the trailing edge. This is the
    /// one primary controller; the top bar keeps back/title/
    /// rotate/lock/menu only.
    private func controllerRow(compact: Bool, landscape: Bool) -> some View {
        ZStack {
            HStack(spacing: compact ? 18 : 22) {
                skipButton(icon: "rewind", delta: -seekStep, compact: compact)
                Button { controller.togglePlay(); showControls() } label: {
                    PhIcon(name: controller.isPlaying ? "pause" : "play",
                           size: compact ? 22 : 24)
                        .foregroundStyle(.white)
                        .frame(width: compact ? 48 : 52, height: compact ? 48 : 52)
                        .liquidGlass(cornerRadius: compact ? 24 : 26, tint: EVPTheme.orange)
                        .contentShape(Circle())
                }
                .buttonStyle(GlassPressStyle())
                .accessibilityLabel(controller.isPlaying ? "Pause" : "Play")
                skipButton(icon: "fast-forward", delta: seekStep, compact: compact)
            }
            HStack {
                Spacer()
                GlassCircleButton(icon: landscape ? "corners-in" : "corners-out",
                                  size: EVPMetrics.pillHeight, iconSize: EVPMetrics.pillIcon) {
                    toggleOrientation(landscape: landscape)
                }
            }
        }
    }

    private func bottomCapsule(compact: Bool, landscape: Bool) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Text(formatTime(scrubTime ?? controller.currentTime))
                    .font(.caption.bold()).foregroundStyle(.white)
                    .monospacedDigit().lineLimit(1)
                    .frame(width: 48, alignment: .leading)
                SeekBar(value: controller.currentTime, total: controller.totalTime,
                        thumbnail: { await controller.thumbnail(at: $0) },
                        onScrubChange: { scrubTime = $0 }) { target in
                    controller.seek(to: target)
                    showControls()
                }
                .layoutPriority(1)
                Text(formatTime(controller.totalTime))
                    .font(.caption.bold()).foregroundStyle(.white)
                    .monospacedDigit().lineLimit(1)
                    .frame(width: 48, alignment: .trailing)
            }
            controllerRow(compact: compact, landscape: landscape)
            if compact {
                // Portrait: pills share the width equally, volume on its own
                // row — nothing can overflow or stretch vertically.
                HStack(spacing: 8) {
                    pillButton(icon: "speaker-high",
                               label: "Audio · \(selectedAudioShort)",
                               active: false, expand: true) { showAudio = true }
                    pillButton(icon: "closed-captioning",
                               label: controller.selectedSubtitleID == nil ? "CC · Off" : "CC · On",
                               active: controller.selectedSubtitleID != nil,
                               expand: true) { showSubtitles = true }
                    pillButton(icon: "gauge",
                               label: String(format: "%.2gx", controller.rate),
                               active: controller.rate != 1, expand: true) { showSpeed = true }
                }
                // No volume slider: side-slide gesture controls volume.
                // Fullscreen sits in the controller row above.
            } else {
                HStack(spacing: 10) {
                    pillButton(icon: "speaker-high",
                               label: "Audio · \(selectedAudioShort)",
                               active: false, expand: false) { showAudio = true }
                    pillButton(icon: "closed-captioning",
                               label: controller.selectedSubtitleID == nil ? "CC · Off" : "CC · On",
                               active: controller.selectedSubtitleID != nil,
                               expand: false) { showSubtitles = true }
                    pillButton(icon: "gauge",
                               label: String(format: "%.2gx", controller.rate),
                               active: controller.rate != 1, expand: false) { showSpeed = true }
                    Spacer(minLength: 8)
                }
            }
        }
        .padding(.horizontal, EVPMetrics.barPadding).padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .liquidGlass(cornerRadius: EVPMetrics.barRadius)
    }

    private var selectedAudioShort: String {
        controller.audioTracks.first { $0.id == controller.selectedAudioID }?.shortLabel ?? "—"
    }

    private func pillButton(icon: String, label: String, active: Bool, expand: Bool,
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
            .liquidGlass(cornerRadius: EVPMetrics.pillRadius, tint: active ? EVPTheme.orange : nil)
            .contentShape(Capsule())
        }
        .buttonStyle(GlassPressStyle())
    }

    // MARK: - Sheets

    private var audioSheet: some View {
        trackSheet(title: "Audio Track") {
            if controller.audioTracks.isEmpty {
                Text("This video has one audio track.").foregroundStyle(.white.opacity(0.7))
            }
            ForEach(controller.audioTracks) { option in
                sheetRow(label: option.label,
                         selected: option.id == controller.selectedAudioID) {
                    controller.selectAudio(option)
                    showAudio = false
                }
            }
        }
    }

    private var subtitleSheet: some View {
        trackSheet(title: "Subtitles") {
            sheetRow(label: "Off", selected: controller.selectedSubtitleID == nil) {
                controller.selectSubtitle(nil)
                showSubtitles = false
            }
            if controller.subtitles.isEmpty {
                Text("No subtitle tracks in this video.").foregroundStyle(.white.opacity(0.7))
            }
            ForEach(controller.subtitles) { option in
                sheetRow(label: option.label,
                         selected: option.id == controller.selectedSubtitleID) {
                    controller.selectSubtitle(option)
                    showSubtitles = false
                }
            }
        }
    }

    private var speedSheet: some View {
        trackSheet(title: "Playback Speed") {
            ForEach([Float(0.5), 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { value in
                sheetRow(label: String(format: "%.2gx", value),
                         selected: controller.rate == value) {
                    controller.setRate(value)
                    showSpeed = false
                }
            }
        }
    }

    private var infoSheet: some View {
        trackSheet(title: "Video Info") {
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

    private func trackSheet<Content: View>(title: String,
                                           @ViewBuilder content: () -> Content) -> some View {
        ZStack {
            EVPTheme.background.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.title3.bold()).foregroundStyle(.white)
                    .padding(.bottom, 8)
                ScrollView { VStack(spacing: 8) { content() } }
            }
            .padding(22)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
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
        .buttonStyle(.plain)
    }

    // MARK: - Gestures
    // UIKit recognizers: SwiftUI SpatialTapGesture + simultaneous drag
    // swallowed single taps in testing (controls never came back).
    // Single tap fires immediately; double tap also re-shows controls,
    // so the net result is always visible controls after a double tap.

    private func gestureLayer(size: CGSize, insets: EdgeInsets) -> some View {
        PlayerGestureOverlay(
            onSingleTap: { point in
                // First tap must not be swallowed just showing the
                // controls: if it lands where play/pause, -10/+10
                // or unlock sits, that action happens too (after a
                // beat, so a double tap can cancel it). Anywhere
                // else it simply toggles the controls.
                if locked {
                    if point.y > size.height - 110,
                       abs(point.x - size.width / 2) < 60 {
                        locked = false
                        showControls()
                    }
                    return
                }
                if controlsVisible {
                    pendingTapTask?.cancel()
                    hideTask?.cancel()
                    withAnimation(EVPAnimation.spring) { controlsVisible = false }
                    return
                }
                withAnimation(EVPAnimation.spring) { showControls() }
                let compact = size.width < 560
                // Transport row is in the bottom capsule: above
                // the pills row, below the timeline. Its centre
                // is measured up from the capsule's bottom edge
                // (14pt screen padding + safe-area inset + 12pt
                // capsule padding + 36pt pills + 10pt spacing +
                // half the play button).
                let center = CGPoint(
                    x: size.width / 2,
                    y: size.height - 14 - insets.bottom - 12 - 36 - 10
                        - (compact ? 24 : 26))
                let skipOffset: CGFloat = compact ? 63 : 71
                let action: (() -> Void)?
                if abs(point.x - center.x) < 34, abs(point.y - center.y) < 34 {
                    action = { controller.togglePlay(); showControls() }
                } else if abs(point.x - (center.x - skipOffset)) < 30,
                          abs(point.y - center.y) < 30 {
                    action = { controller.skip(by: -seekStep); showControls() }
                } else if abs(point.x - (center.x + skipOffset)) < 30,
                          abs(point.y - center.y) < 30 {
                    action = { controller.skip(by: seekStep); showControls() }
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
            },
            onDoubleTap: { fraction in
                // Fraction of the gesture view's own width, so
                // left always means back (a stale/mismatched width
                // made left double-taps jump +10s).
                pendingTapTask?.cancel()
                guard gesturesEnabled, !locked else { return }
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
            },
            onPanBegan: {
                panMode = .undecided
                panStartVolume = controller.volume
                panStartBrightness = UIScreen.main.brightness
            },
            onPanChanged: { translation, startFraction in
                guard gesturesEnabled, !locked else { return }
                let dx = translation.width, dy = translation.height
                if panMode == .undecided {
                    // Decide once, then lock: a vertical swipe can
                    // never flip into a seek halfway through.
                    if abs(dx) > abs(dy) * 1.4 {
                        panMode = .seek
                    } else if abs(dy) > abs(dx) * 1.4 {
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
            },
            onPanEnded: { translation in
                guard gesturesEnabled, !locked else { return }
                if panMode == .seek {
                    controller.skip(by: Double(translation.width) / 8)
                }
                panMode = .undecided
                gestureLabel = nil
                indicator = nil
                showControls()
            })
        .frame(width: size.width, height: size.height)
    }

    // MARK: - Helpers

    private func showControls() {
        controlsVisible = true
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if !Task.isCancelled, controller.isPlaying, !locked {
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
        setOrientation(landscape ? .portrait : .landscapeRight)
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
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientation)) { _ in }
        scene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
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
                Circle().fill(.white)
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
                                if previewBucket == bucket { preview = image }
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
                        .strokeBorder(.white.opacity(0.35), lineWidth: 1))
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
        view.addGestureRecognizer(single)
        view.addGestureRecognizer(double)
        view.addGestureRecognizer(pan)
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject {
        var parent: PlayerGestureOverlay
        private var panStartFraction: CGFloat = 0
        init(parent: PlayerGestureOverlay) { self.parent = parent }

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
                if max(abs(t.x), abs(t.y)) > 24 {
                    parent.onPanChanged(size, panStartFraction)
                }
            case .ended, .cancelled:
                if max(abs(t.x), abs(t.y)) > 24 {
                    parent.onPanEnded(size)
                }
            default:
                break
            }
        }
    }
}
