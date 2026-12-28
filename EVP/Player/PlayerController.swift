import AVFoundation
import Foundation
import MobileVLCKit
import Photos
import SwiftUI
import UIKit

struct AudioTrackOption: Identifiable {
    let id: Int32          // VLCMediaPlayer audio track index
    let name: String
    var label: String { name.isEmpty ? "Audio \(id)" : name }
    var shortLabel: String {
        let first = name.split(separator: " ").first.map(String.init) ?? ""
        return first.isEmpty ? "Audio" : first
    }
}

struct SubtitleOption: Identifiable {
    let id: String         // VLCMediaPlayer subtitle index, as string
    let index: Int32
    let name: String
    var label: String { name.isEmpty ? "Subtitles" : name }
}

/// Playback engine: MobileVLCKit (libVLC) by VideoLAN, LGPL-2.1-or-later.
/// This is what makes MKV / dual-audio / embedded + external subtitles work
/// on a real iPhone. All EVP UI lives outside this file.
@MainActor
final class PlayerController: NSObject, ObservableObject, VLCMediaPlayerDelegate {
    @Published var isPlaying = false
    @Published var currentTime: TimeInterval = 0
    @Published var totalTime: TimeInterval = 0
    @Published var errorMessage: String?
    @Published var audioTracks: [AudioTrackOption] = []
    @Published var selectedAudioID: Int32?
    @Published var subtitles: [SubtitleOption] = []
    @Published var selectedSubtitleID: String?
    @Published var rate: Float = 1.0
    @Published var volume: Float = 1.0
    @Published var isReady = false
    @Published var videoAspect: CGFloat = 0

    let player = VLCMediaPlayer()
    private let url: URL
    private let resumeAt: TimeInterval
    private var didStart = false
    private var didApplyPreferences = false
    private var timer: Timer?
    private weak var surfaceView: UIView?
    var onProgress: ((TimeInterval, TimeInterval) -> Void)?
    private var thumbnailCache: [Int: UIImage] = [:]
    private var thumbnailsUnsupported = false
    private var didPrefetchThumbnails = false

    init(url: URL, resumeAt: TimeInterval) {
        self.url = url
        self.resumeAt = resumeAt
        super.init()
        player.delegate = self
        let media = VLCMedia(url: url)
        // Subtitle size from Settings (libVLC freetype relative size).
        let size = UserDefaults.standard.double(forKey: "evp.subtitleSize")
        if size > 0 {
            media.addOption("--freetype-rel-fontsize=\(max(10, min(40, Int(size))))")
        }
        player.media = media
    }

    /// Called once the video surface view exists (drawable must be set
    /// before play, or libVLC has nowhere to draw).
    func attachSurface(_ view: UIView) {
        surfaceView = view
        guard player.drawable == nil else { return }
        // Fit the picture to the full-screen surface (never a
        // fixed/native-size box), keeping the video's own aspect.
        player.scaleFactor = 0
        player.videoAspectRatio = nil
        player.drawable = view
        start()
    }

    /// Rotation/resize left a persistent black screen: libVLC keeps the
    /// old vout size. Re-attaching the drawable restarts vout at the new
    /// bounds; playback position continues.
    func refreshSurface() {
        guard let view = surfaceView, player.drawable != nil else { return }
        // Stretch first, then restart vout at the new full-screen
        // bounds in the same pass, so rotate never leaves a
        // shrunken/switched/black picture behind.
        view.layoutIfNeeded()
        player.scaleFactor = 0
        player.videoAspectRatio = nil
        player.drawable = nil
        player.drawable = view
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    private func start() {
        guard !didStart else { return }
        didStart = true
        player.play()
        // External subtitle file sitting next to the video (Downloads).
        for ext in ["srt", "ass", "ssa", "vtt"] {
            let sidecar = url.deletingPathExtension().appendingPathExtension(ext)
            if FileManager.default.fileExists(atPath: sidecar.path) {
                player.addPlaybackSlave(sidecar, type: .subtitle, enforce: false)
                break
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        let ms = player.time.intValue
        if ms >= 0, player.state != .stopped { currentTime = TimeInterval(ms) / 1000 }
        if let length = player.media?.length.intValue, length > 0 {
            totalTime = TimeInterval(length) / 1000
        }
        let size = player.videoSize
        if size.width > 0, size.height > 0 {
            let aspect = size.width / size.height
            if abs(aspect - videoAspect) > 0.01 { videoAspect = aspect }
        }
        if isPlaying { onProgress?(currentTime, totalTime) }
    }

    func play() { player.play() }
    func pause() { player.pause() }
    func togglePlay() { isPlaying ? pause() : play() }

    func seek(to time: TimeInterval) {
        let clamped = min(max(time, 0), max(totalTime, 0))
        currentTime = clamped
        guard totalTime > 0 else { return }
        // At the end libVLC ignores position seeks; restart first, then
        // seek by absolute time (also makes skip-back from the end work).
        if player.state == .ended || player.state == .stopped {
            player.play()
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 350_000_000)
                self.player.time = VLCTime(int: Int32(clamped * 1000))
            }
        } else {
            player.time = VLCTime(int: Int32(clamped * 1000))
        }
    }
    func skip(by delta: TimeInterval) { seek(to: currentTime + delta) }

    func setRate(_ newRate: Float) {
        rate = newRate
        player.rate = newRate
    }

    func setVolume(_ newVolume: Float) {
        volume = min(max(newVolume, 0), 1)
        player.audio?.volume = Int32(volume * 100)
    }

    func selectAudio(_ option: AudioTrackOption) {
        player.currentAudioTrackIndex = option.id
        selectedAudioID = option.id
    }

    func selectSubtitle(_ option: SubtitleOption?) {
        player.currentVideoSubTitleIndex = option?.index ?? -1
        selectedSubtitleID = option?.id
    }

    func stop() {
        onProgress?(currentTime, totalTime)
        timer?.invalidate()
        timer = nil
        player.stop()
    }

    /// Screenshot of the current frame, saved to Photos.
    func saveScreenshot() async -> Bool {
        let path = NSTemporaryDirectory() + "evp-screenshot-\(UUID().uuidString).png"
        player.saveVideoSnapshot(at: path, withWidth: 0, andHeight: 0)
        var image: UIImage?
        for _ in 0..<20 {
            if let loaded = UIImage(contentsOfFile: path) { image = loaded; break }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        guard let image else { return false }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }
            return true
        } catch {
            return false
        }
    }

    /// Frame thumbnail for the scrub preview. AVAsset handles
    /// MP4/MOV/M4V etc.; MKV and friends return nil and the UI falls
    /// back to a time-only bubble (never a broken box).
    func thumbnail(at time: TimeInterval) async -> UIImage? {
        guard !thumbnailsUnsupported, url.isFileURL, totalTime > 0 else { return nil }
        let bucket = Int(time / 2)  // one cached frame per 2 seconds
        if let cached = thumbnailCache[bucket] { return cached }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 320, height: 320)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)
        do {
            let (cgImage, _) = try await generator.image(
                at: CMTime(seconds: min(max(time, 0), totalTime), preferredTimescale: 600))
            let image = UIImage(cgImage: cgImage)
            if thumbnailCache.count > 120 { thumbnailCache.removeAll() }
            thumbnailCache[bucket] = image
            return image
        } catch {
            thumbnailsUnsupported = true
            return nil
        }
    }

    /// Warm the cache across the timeline so scrubbing feels instant.
    func prefetchThumbnails() {
        guard !didPrefetchThumbnails, totalTime > 0 else { return }
        didPrefetchThumbnails = true
        Task { @MainActor in
            for step in 0...10 {
                if thumbnailsUnsupported { break }
                _ = await thumbnail(at: totalTime * Double(step) / 10)
            }
        }
    }

    var videoInfo: [(String, String)] {
        var rows: [(String, String)] = []
        rows.append(("Duration", formatTime(totalTime)))
        let size = player.videoSize
        if size.width > 0 { rows.append(("Resolution", "\(Int(size.width)) × \(Int(size.height))")) }
        rows.append(("Audio tracks", "\(audioTracks.count)"))
        rows.append(("Subtitle tracks", "\(subtitles.count)"))
        rows.append(("Engine", "MobileVLCKit (libVLC)"))
        return rows
    }

    // MARK: - VLCMediaPlayerDelegate

    nonisolated func mediaPlayerStateChanged(_ aNotification: Notification) {
        Task { @MainActor in self.handleStateChange() }
    }

    nonisolated func mediaPlayerTimeChanged(_ aNotification: Notification) {
        Task { @MainActor in self.tick() }
    }

    private func handleStateChange() {
        switch player.state {
        case .playing:
            isPlaying = true
            isReady = true
            tick()
            refreshTracks()
            if !didApplyPreferences {
                didApplyPreferences = true
                if resumeAt > 5 { seek(to: resumeAt) }
                applyPreferences()
                if rate != 1 { player.rate = rate }
                setVolume(volume)
            }
        case .paused:
            isPlaying = false
        case .ended:
            isPlaying = false
            onProgress?(totalTime, totalTime)
        case .error:
            isPlaying = false
            errorMessage = "This video could not be played."
        case .esAdded:
            refreshTracks()
        default:
            break
        }
    }

    private func refreshTracks() {
        // Index 0 in both lists is libVLC's fake "Disabled" track — skip it.
        let audioNames = (player.audioTrackNames as? [String]) ?? []
        let audioIndexes = (player.audioTrackIndexes as? [NSNumber]) ?? []
        audioTracks = zip(audioIndexes, audioNames).dropFirst().map {
            AudioTrackOption(id: $0.0.int32Value, name: $0.1)
        }
        let currentAudio = player.currentAudioTrackIndex
        selectedAudioID = audioTracks.contains { $0.id == currentAudio }
            ? currentAudio : audioTracks.first?.id

        let subNames = (player.videoSubTitlesNames as? [String]) ?? []
        let subIndexes = (player.videoSubTitlesIndexes as? [NSNumber]) ?? []
        subtitles = zip(subIndexes, subNames).dropFirst().map {
            SubtitleOption(id: "\($0.0.int32Value)", index: $0.0.int32Value, name: $0.1)
        }
        let currentSub = player.currentVideoSubTitleIndex
        selectedSubtitleID = subtitles.contains { $0.index == currentSub }
            ? "\(currentSub)" : nil
    }

    private func applyPreferences() {
        let defaults = UserDefaults.standard
        // Preferred audio language (Settings → Audio): VLC track names
        // usually carry the language, e.g. "English" / "Hindi".
        let preferred = defaults.string(forKey: "evp.preferredAudioLanguage") ?? ""
        if !preferred.isEmpty {
            let wanted = Locale.current.localizedString(forLanguageCode: preferred) ?? preferred
            if let match = audioTracks.first(where: {
                $0.name.localizedCaseInsensitiveContains(wanted)
                    || $0.name.localizedCaseInsensitiveContains(preferred)
            }) {
                selectAudio(match)
            }
        }
        // Subtitles on by default (Settings → Subtitles).
        let subtitlesOn = defaults.object(forKey: "evp.subtitlesDefaultOn") as? Bool ?? true
        if subtitlesOn, selectedSubtitleID == nil, let first = subtitles.first {
            selectSubtitle(first)
        } else if !subtitlesOn {
            selectSubtitle(nil)
        }
    }
}

/// Hosts the libVLC video surface in SwiftUI.
/// No EVP logo is drawn over the video.
/// libVLC sizes its video subview once, when the drawable is set; without
/// this the picture stays in a small box at the top on rotation/resize.
final class VLCSurfaceView: UIView {
    var onFirstLayout: (() -> Void)?
    var onResize: (() -> Void)?
    private var lastSize: CGSize = .zero
    private var resizeWork: DispatchWorkItem?
    override func layoutSubviews() {
        super.layoutSubviews()
        for subview in subviews {
            subview.frame = bounds
            subview.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        }
        guard bounds.width > 0, bounds.height > 0 else { return }
        if let onFirstLayout {
            self.onFirstLayout = nil
            lastSize = bounds.size
            onFirstLayout()
            return
        }
        if abs(bounds.width - lastSize.width) > 1 || abs(bounds.height - lastSize.height) > 1 {
            lastSize = bounds.size
            resizeWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.onResize?() }
            resizeWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
        }
    }
}

struct VLCPlayerSurface: UIViewRepresentable {
    let controller: PlayerController
    func makeUIView(context: Context) -> VLCSurfaceView {
        let view = VLCSurfaceView()
        view.backgroundColor = .black
        view.clipsToBounds = true
        view.contentMode = .scaleAspectFit
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.onFirstLayout = { [weak controller, weak view] in if let view { controller?.attachSurface(view) } }
        view.onResize = { [weak controller] in controller?.refreshSurface() }
        return view
    }
    func updateUIView(_ uiView: VLCSurfaceView, context: Context) {
        uiView.setNeedsLayout()
    }
}
