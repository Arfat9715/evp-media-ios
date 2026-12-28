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
    /// Native pixel size (Original aspect mode); .zero until known.
    @Published var videoPixelSize: CGSize = .zero
    @Published var hasEnded = false
    // Equalizer (MobileVLCKit VLCAudioEqualizer), persisted.
    @Published var eqEnabled = false
    @Published var eqPresetName = "Flat"
    @Published var eqPreamp: Float = 0
    @Published var eqBands: [Float] = []
    @Published var eqFrequencies: [Float] = []
    // Audio / subtitle delay in milliseconds, persisted.
    @Published var audioDelayMs = 0
    @Published var subtitleDelayMs = 0

    let player = VLCMediaPlayer()
    private var url: URL
    private var resumeAt: TimeInterval
    private var didStart = false
    private var didApplyPreferences = false
    private var suppressResume = false
    private var pendingSeek: TimeInterval?
    private var pauseAfterRestart = false
    // User's track choices survive replay/restart (fresh media
    // resets libVLC to its defaults) and track-list refreshes.
    private var desiredAudioID: Int32?
    private var desiredSubtitleIndex: Int32?
    private var subtitleChoiceMade = false
    private var timer: Timer?
    private weak var surfaceView: UIView?
    var onProgress: ((TimeInterval, TimeInterval) -> Void)?
    private var thumbnailCache: [Int: UIImage] = [:]
    private var thumbnailAsset: AVURLAsset?
    private var thumbnailsUnsupported = false
    private var didPrefetchThumbnails = false

    init(url: URL, resumeAt: TimeInterval) {
        self.url = url
        self.resumeAt = resumeAt
        super.init()
        player.delegate = self
        // Playback speed persists across videos and app launches.
        let savedRate = UserDefaults.standard.float(forKey: "evp.playbackRate")
        if savedRate > 0 { rate = savedRate }
        loadEqualizerSettings()
        let defaults = UserDefaults.standard
        audioDelayMs = defaults.integer(forKey: "evp.audioDelayMs")
        subtitleDelayMs = defaults.integer(forKey: "evp.subtitleDelayMs")
        player.media = makeMedia()
        applyEqualizer()
    }

    private func makeMedia() -> VLCMedia {
        let media = VLCMedia(url: url)
        // Subtitle size + colour (CC sheet / Settings). libVLC
        // media options use the ":name=value" form; the freetype
        // relative size is a divisor (16 = normal, smaller =
        // bigger text), so the UI size is mapped onto it:
        // UI 14 -> 23 (small), 20 -> 16 (normal), 32 -> 10 (huge).
        let defaults = UserDefaults.standard
        let size = defaults.double(forKey: "evp.subtitleSize")
        let uiSize = size > 0 ? min(max(size, 14), 32) : 20
        let relSize = Int((16.0 * 20.0 / uiSize).rounded())
        media.addOption(":freetype-rel-fontsize=\(relSize)")
        let colorID = defaults.string(forKey: "evp.subtitleColor") ?? "white"
        media.addOption(":freetype-color=\(SubtitleColorOption.option(for: colorID).vlcValue)")
        return media
    }

    /// Rebuild the current media at the same position so new
    /// subtitle size/colour options take effect immediately.
    /// Track choices, speed and volume are preserved.
    func applySubtitleStyle() {
        restart(from: currentTime, resumePlaying: isPlaying)
    }

    private func addSidecarSubtitles() {
        // External subtitle file sitting next to the video (Downloads).
        for ext in ["srt", "ass", "ssa", "vtt"] {
            let sidecar = url.deletingPathExtension().appendingPathExtension(ext)
            if FileManager.default.fileExists(atPath: sidecar.path) {
                player.addPlaybackSlave(sidecar, type: .subtitle, enforce: false)
                break
            }
        }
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

    /// Switch to another video in the queue without tearing the
    /// player down: same surface, same fullscreen, new media.
    /// Speed and volume carry over; per-video state (tracks,
    /// thumbnails, resume, aspect) starts clean so the previous
    /// video's choices never leak into the next one.
    func load(url newURL: URL, resumeAt newResumeAt: TimeInterval) {
        onProgress?(currentTime, totalTime)  // save outgoing position
        url = newURL
        resumeAt = newResumeAt
        isPlaying = false
        currentTime = 0
        totalTime = 0
        errorMessage = nil
        audioTracks = []
        selectedAudioID = nil
        subtitles = []
        selectedSubtitleID = nil
        isReady = false
        videoAspect = 0
        videoPixelSize = .zero
        hasEnded = false
        didApplyPreferences = false
        suppressResume = false
        pendingSeek = nil
        desiredAudioID = nil
        desiredSubtitleIndex = nil
        subtitleChoiceMade = false
        thumbnailCache = [:]
        thumbnailAsset = nil
        thumbnailsUnsupported = false
        didPrefetchThumbnails = false
        player.stop()
        player.media = makeMedia()
        if let view = surfaceView {
            player.scaleFactor = 0
            player.videoAspectRatio = nil
            player.drawable = nil
            player.drawable = view
        }
        player.play()
        addSidecarSubtitles()
    }

    private func start() {
        guard !didStart else { return }
        didStart = true
        player.play()
        addSidecarSubtitles()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        let ms = player.time.intValue
        if player.state == .ended, totalTime > 0 {
            currentTime = totalTime
        } else if ms >= 0, player.state != .stopped {
            currentTime = TimeInterval(ms) / 1000
        }
        if let length = player.media?.length.intValue, length > 0 {
            totalTime = TimeInterval(length) / 1000
        }
        let size = player.videoSize
        if size.width > 0, size.height > 0 {
            let aspect = size.width / size.height
            if abs(aspect - videoAspect) > 0.01 { videoAspect = aspect }
            if size != videoPixelSize { videoPixelSize = size }
        }
        // Reconcile with engine truth (not while ended/stopped,
        // where optimistic replay state must survive a tick).
        if player.state == .playing { isPlaying = true }
        else if player.state == .paused { isPlaying = false }
        if isPlaying { onProgress?(currentTime, totalTime) }
    }

    func play() {
        // After the end, libVLC's play() alone leaves a black,
        // unrecoverable screen: the media must be rebuilt.
        if hasEnded || player.state == .ended
            || (didStart && player.state == .stopped) {
            restart(from: 0)
        } else {
            player.play()
        }
    }
    func pause() {
        // Optimistic: icon flips on tap even if libVLC's state
        // notification is late/missed (that left pause dead in v6:
        // toggle read a stale isPlaying and called play() again).
        isPlaying = false
        player.pause()
    }
    func togglePlay() {
        // Decide from the engine's real state, never only the
        // published flag.
        if player.isPlaying || player.state == .playing
            || player.state == .buffering {
            pause()
        } else {
            isPlaying = true
            play()
        }
    }

    /// Rebuild the media and play again (replay after end, or
    /// seek/skip-back from the end). Drawable is re-attached so
    /// the picture comes back instead of staying black; speed,
    /// volume and the user's audio/subtitle choices re-apply
    /// when playback starts (see handleStateChange).
    private func restart(from time: TimeInterval, resumePlaying: Bool = true) {
        pauseAfterRestart = !resumePlaying
        hasEnded = false
        suppressResume = true
        didApplyPreferences = false
        pendingSeek = time > 0.5 ? time : nil
        currentTime = time
        player.stop()
        player.media = makeMedia()
        if let view = surfaceView {
            player.scaleFactor = 0
            player.videoAspectRatio = nil
            player.drawable = nil
            player.drawable = view
        }
        player.play()
        addSidecarSubtitles()
    }

    func seek(to time: TimeInterval) {
        // Never seek to the exact end: libVLC drops into .ended
        // and ignores everything after that.
        let upper = totalTime > 0 ? max(totalTime - 0.25, 0) : 0
        let clamped = min(max(time, 0), upper)
        currentTime = clamped
        guard totalTime > 0 else { return }
        if hasEnded || player.state == .ended || player.state == .stopped {
            restart(from: clamped)
        } else {
            player.time = VLCTime(int: Int32(clamped * 1000))
        }
    }
    func skip(by delta: TimeInterval) {
        if hasEnded, delta > 0 { return }  // already at the end
        seek(to: currentTime + delta)
    }

    func setRate(_ newRate: Float) {
        rate = newRate
        player.rate = newRate
        UserDefaults.standard.set(newRate, forKey: "evp.playbackRate")
    }

    func setVolume(_ newVolume: Float) {
        volume = min(max(newVolume, 0), 1)
        player.audio?.volume = Int32(volume * 100)
    }

    // MARK: - Equalizer

    var eqPresetNames: [String] {
        VLCAudioEqualizer.presets.map(\.name)
    }

    private func loadEqualizerSettings() {
        let defaults = UserDefaults.standard
        eqEnabled = defaults.bool(forKey: "evp.eqEnabled")
        eqPresetName = defaults.string(forKey: "evp.eqPreset") ?? "Flat"
        eqPreamp = defaults.float(forKey: "evp.eqPreamp")
        let savedBands = (defaults.array(forKey: "evp.eqBands") as? [Double]) ?? []
        // Band frequencies come from libVLC itself (10 bands).
        let probe = VLCAudioEqualizer()
        eqFrequencies = probe.bands
            .sorted { $0.index < $1.index }
            .map(\.frequency)
        eqBands = eqFrequencies.indices.map { index in
            index < savedBands.count ? Float(savedBands[index]) : 0
        }
    }

    private func saveEqualizerSettings() {
        let defaults = UserDefaults.standard
        defaults.set(eqEnabled, forKey: "evp.eqEnabled")
        defaults.set(eqPresetName, forKey: "evp.eqPreset")
        defaults.set(eqPreamp, forKey: "evp.eqPreamp")
        defaults.set(eqBands.map(Double.init), forKey: "evp.eqBands")
    }

    /// Install the current EQ curve on the player (or remove it
    /// when off). Assigning a VLCAudioEqualizer applies it right
    /// away and it stays across media changes.
    func applyEqualizer() {
        guard eqEnabled else {
            player.equalizer = nil
            return
        }
        let equalizer = VLCAudioEqualizer()
        equalizer.preAmplification = min(max(eqPreamp, -20), 20)
        for band in equalizer.bands where Int(band.index) < eqBands.count {
            band.amplification = min(max(eqBands[Int(band.index)], -20), 20)
        }
        player.equalizer = equalizer
    }

    func setEqualizerEnabled(_ enabled: Bool) {
        eqEnabled = enabled
        saveEqualizerSettings()
        applyEqualizer()
    }

    func selectEqualizerPreset(named name: String) {
        guard let preset = VLCAudioEqualizer.presets.first(where: { $0.name == name })
        else { return }
        let equalizer = VLCAudioEqualizer(preset: preset)
        eqPresetName = name
        eqPreamp = equalizer.preAmplification
        eqBands = equalizer.bands
            .sorted { $0.index < $1.index }
            .map(\.amplification)
        eqEnabled = true
        saveEqualizerSettings()
        player.equalizer = equalizer
    }

    func setEqualizerBand(_ index: Int, gain: Float) {
        guard eqBands.indices.contains(index) else { return }
        eqBands[index] = gain
        eqPresetName = "Custom"
        eqEnabled = true
        saveEqualizerSettings()
        applyEqualizer()
    }

    func setEqualizerPreamp(_ gain: Float) {
        eqPreamp = gain
        eqPresetName = "Custom"
        eqEnabled = true
        saveEqualizerSettings()
        applyEqualizer()
    }

    // MARK: - Audio / subtitle delay

    /// libVLC delay properties are in microseconds; a positive
    /// value delays that stream. Re-applied whenever playback
    /// (re)starts, because new media resets them.
    func applyDelays() {
        player.currentAudioPlaybackDelay = audioDelayMs * 1000
        player.currentVideoSubTitleDelay = subtitleDelayMs * 1000
    }

    func setAudioDelayMs(_ ms: Int) {
        audioDelayMs = min(max(ms, -5000), 5000)
        UserDefaults.standard.set(audioDelayMs, forKey: "evp.audioDelayMs")
        applyDelays()
    }

    func setSubtitleDelayMs(_ ms: Int) {
        subtitleDelayMs = min(max(ms, -5000), 5000)
        UserDefaults.standard.set(subtitleDelayMs, forKey: "evp.subtitleDelayMs")
        applyDelays()
    }

    func selectAudio(_ option: AudioTrackOption) {
        desiredAudioID = option.id
        player.currentAudioTrackIndex = option.id
        selectedAudioID = option.id
    }

    func selectSubtitle(_ option: SubtitleOption?) {
        subtitleChoiceMade = true
        desiredSubtitleIndex = option?.index
        player.currentVideoSubTitleIndex = option?.index ?? -1
        selectedSubtitleID = option?.id
    }

    func stop() {
        onProgress?(currentTime, totalTime)
        timer?.invalidate()
        timer = nil
        player.stop()
    }

    private var isSavingScreenshot = false

    /// Screenshot of the current frame, saved to Photos.
    /// Returns the toast text to show. Never crashes the app:
    /// tapping Screenshot used to exit EVP in the simulator, so
    /// libVLC's snapshot is no longer the first (or only) path —
    /// see captureFrame(). Every failure degrades to a toast,
    /// and if Photos is unavailable the PNG is kept in EVP's
    /// own files (visible in the Files app) instead of lost.
    func saveScreenshot() async -> String {
        guard !isSavingScreenshot else { return "Saving screenshot\u{2026}" }
        isSavingScreenshot = true
        defer { isSavingScreenshot = false }

        guard let image = await captureFrame() else {
            return "Could not capture this frame"
        }

        var status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if status == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        }
        if status == .authorized || status == .limited {
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAsset(from: image)
                }
                return "Screenshot saved to Photos"
            } catch {
                // Fall through to the in-app copy below.
            }
        }
        return saveScreenshotToFiles(image)
            ? "Saved in EVP files (Photos permission is off)"
            : "Could not save screenshot"
    }

    /// Current frame, safest path first:
    /// 1. AVAssetImageGenerator — exact frame for MP4/MOV/M4V etc.
    ///    (the formats AVFoundation can read), no libVLC involved.
    /// 2. libVLC snapshot — needed for MKV/WebM/AVI etc., but only
    ///    with a live video output and explicit dimensions
    ///    (the old 0x0 call while the surface was being
    ///    re-attached is the suspected crash).
    /// 3. The video surface itself, if it actually drew pixels.
    private func captureFrame() async -> UIImage? {
        if let image = await avAssetFrame() { return image }
        if let image = await vlcSnapshot() { return image }
        return surfaceSnapshot()
    }

    private func avAssetFrame() async -> UIImage? {
        guard url.isFileURL, totalTime > 0 else { return nil }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1920, height: 1920)
        let tolerance = CMTime(seconds: 0.25, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        let time = CMTime(seconds: min(max(currentTime, 0), totalTime),
                          preferredTimescale: 600)
        guard let (cgImage, _) = try? await generator.image(at: time) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    private func vlcSnapshot() async -> UIImage? {
        let size = player.videoSize
        guard player.state == .playing || player.state == .paused,
              size.width > 0, size.height > 0 else { return nil }
        // Explicit size, capped: never 0x0, never a huge frame.
        let scale = min(1, 1920 / max(size.width, size.height))
        let width = Int32(max(1, (size.width * scale).rounded()))
        let height = Int32(max(1, (size.height * scale).rounded()))
        let path = NSTemporaryDirectory() + "evp-screenshot-\(UUID().uuidString).png"
        defer { try? FileManager.default.removeItem(atPath: path) }
        player.saveVideoSnapshot(at: path, withWidth: width, andHeight: height)
        // Snapshot is written asynchronously; wait for a complete,
        // decodable file (size stable across two checks).
        var lastSize: Int64 = -1
        for _ in 0..<20 {
            try? await Task.sleep(nanoseconds: 150_000_000)
            let attrs = try? FileManager.default.attributesOfItem(atPath: path)
            let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            if fileSize > 0, fileSize == lastSize,
               let image = UIImage(contentsOfFile: path) {
                return image
            }
            lastSize = fileSize
        }
        return nil
    }

    private func surfaceSnapshot() -> UIImage? {
        guard let view = surfaceView,
              view.bounds.width > 0, view.bounds.height > 0 else { return nil }
        let renderer = UIGraphicsImageRenderer(bounds: view.bounds)
        let image = renderer.image { _ in
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: false)
        }
        // libVLC draws with OpenGL/Metal, which drawHierarchy
        // often captures as plain black — don't save that.
        return isMostlyBlack(image) ? nil : image
    }

    private func isMostlyBlack(_ image: UIImage) -> Bool {
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let cgImage = image.cgImage,
              let context = CGContext(
                data: &pixels, width: side, height: side,
                bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return true }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
        var bright = 0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            if pixels[i] > 24 || pixels[i + 1] > 24 || pixels[i + 2] > 24 { bright += 1 }
        }
        return bright < side * side / 50
    }

    private func saveScreenshotToFiles(_ image: UIImage) -> Bool {
        guard let data = image.pngData(),
              let documents = FileManager.default.urls(
                for: .documentDirectory, in: .userDomainMask).first
        else { return false }
        let folder = documents.appendingPathComponent("Screenshots", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let file = folder.appendingPathComponent("EVP-\(stamp).png")
        return (try? data.write(to: file, options: .atomic)) != nil
    }

    /// Frame thumbnail for the scrub preview. AVAsset handles
    /// MP4/MOV/M4V etc. (imported and Downloads files are plain
    /// file URLs, so they work too); MKV and friends have no
    /// AVFoundation video track and return nil, and the UI falls
    /// back to a time-only bubble (never a broken box).
    /// A single failed frame must NOT poison the whole timeline:
    /// prefetch used to request the exact end time, fail, and
    /// mark thumbnails unsupported forever — that is why the
    /// preview never showed. Only a missing video track does.
    func thumbnail(at time: TimeInterval) async -> UIImage? {
        guard !thumbnailsUnsupported, url.isFileURL, totalTime > 0 else {
            return nearestCachedThumbnail(to: time)
        }
        let bucket = Int(time / 2)  // one cached frame per 2 seconds
        if let cached = thumbnailCache[bucket] { return cached }
        let asset = thumbnailAsset ?? AVURLAsset(url: url)
        thumbnailAsset = asset
        // No AVFoundation video track (MKV/WebM/AVI...): unsupported.
        let tracks = try? await asset.loadTracks(withMediaType: .video)
        guard let tracks, !tracks.isEmpty else {
            thumbnailsUnsupported = true
            return nearestCachedThumbnail(to: time)
        }
        let assetDuration = CMTimeGetSeconds(asset.duration)
        let limit = assetDuration.isFinite && assetDuration > 0
            ? assetDuration : totalTime
        // Never request the exact end (or past it): AVFoundation
        // fails there even for perfectly good files.
        let clamped = min(max(time, 0), max(limit - 0.1, 0))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 320, height: 320)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)
        for attempt in [clamped, max(clamped - 0.5, 0), 0] {
            if let (cgImage, _) = try? await generator.image(
                at: CMTime(seconds: attempt, preferredTimescale: 600)) {
                let image = UIImage(cgImage: cgImage)
                if thumbnailCache.count > 120 { thumbnailCache.removeAll() }
                thumbnailCache[bucket] = image
                return image
            }
        }
        // Transient failure: show the closest frame we have
        // instead of no thumbnail at all, and keep trying later.
        return nearestCachedThumbnail(to: time)
    }

    private func nearestCachedThumbnail(to time: TimeInterval) -> UIImage? {
        let bucket = Int(time / 2)
        return thumbnailCache.min { abs($0.key - bucket) < abs($1.key - bucket) }?.value
    }

    /// Warm the cache across the timeline so scrubbing feels instant.
    /// Fractions stay inside the video (never the exact end).
    func prefetchThumbnails() {
        guard !didPrefetchThumbnails, totalTime > 0 else { return }
        didPrefetchThumbnails = true
        Task { @MainActor in
            for step in 0..<10 {
                if thumbnailsUnsupported { break }
                _ = await thumbnail(at: totalTime * (Double(step) + 0.5) / 10)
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
            hasEnded = false
            isReady = true
            tick()
            refreshTracks()
            if !didApplyPreferences {
                didApplyPreferences = true
                if let pendingSeek {
                    self.pendingSeek = nil
                    if pendingSeek > 0.5 {
                        player.time = VLCTime(int: Int32(pendingSeek * 1000))
                    }
                } else if !suppressResume, resumeAt > 5 {
                    seek(to: resumeAt)
                }
                applyPreferences()
                setVolume(volume)
                applyDelays()
                if pauseAfterRestart {
                    pauseAfterRestart = false
                    player.pause()
                }
            }
            // libVLC resets rate on new media/restart: re-apply
            // the persisted speed whenever playback (re)starts.
            if player.rate != rate { player.rate = rate }
            // Same for the equalizer if stop() dropped it.
            if eqEnabled, player.equalizer == nil { applyEqualizer() }
        case .paused:
            isPlaying = false
        case .ended:
            isPlaying = false
            hasEnded = true
            if totalTime > 0 { currentTime = totalTime }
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
        // Dedupe by name + index: v11 still showed two
        // "Stereo" rows for one track, so libVLC reports the
        // duplicate under a *different* index and index-only
        // dedupe cannot collapse it. A repeated generic
        // channel-layout name ("Stereo", "Mono", ...) is the
        // same track reported again — keep only the first.
        // Real dual audio stays distinct: tracks with
        // different names (English / Espanol) are all kept,
        // and even same-named non-generic tracks (e.g. two
        // "English", main + commentary) are kept, numbered.
        // The fake Disabled entry is filtered by its -1
        // index instead of position, so a real first track
        // is never dropped.
        let genericAudioNames: Set<String> = [
            "", "stereo", "mono", "surround", "5.1", "7.1",
            "2.0", "2.1", "audio", "track",
        ]
        var seenAudioIDs = Set<Int32>()
        var seenGenericNames = Set<String>()
        var nameCounts: [String: Int] = [:]
        audioTracks = zip(audioIndexes, audioNames).compactMap {
            let id = $0.0.int32Value
            guard id >= 0, seenAudioIDs.insert(id).inserted else { return nil }
            let name = $0.1.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = name.lowercased()
                .split(separator: " ").joined(separator: " ")
            if genericAudioNames.contains(key) {
                guard seenGenericNames.insert(key).inserted else { return nil }
                return AudioTrackOption(id: id, name: name)
            }
            let count = (nameCounts[key] ?? 0) + 1
            nameCounts[key] = count
            return AudioTrackOption(
                id: id, name: count > 1 ? "\(name) \(count)" : name)
        }
        let currentAudio = player.currentAudioTrackIndex
        if let desiredAudioID, audioTracks.contains(where: { $0.id == desiredAudioID }) {
            // Keep (and re-apply) the user's dual-audio choice:
            // a refresh must not silently switch tracks back.
            selectedAudioID = desiredAudioID
            if currentAudio != desiredAudioID {
                player.currentAudioTrackIndex = desiredAudioID
            }
        } else {
            selectedAudioID = audioTracks.contains { $0.id == currentAudio }
                ? currentAudio : audioTracks.first?.id
        }

        let subNames = (player.videoSubTitlesNames as? [String]) ?? []
        let subIndexes = (player.videoSubTitlesIndexes as? [NSNumber]) ?? []
        var seenSubIDs = Set<Int32>()
        subtitles = zip(subIndexes, subNames).compactMap {
            let id = $0.0.int32Value
            guard id >= 0, seenSubIDs.insert(id).inserted else { return nil }
            return SubtitleOption(id: "\(id)", index: id, name: $0.1)
        }
        let currentSub = player.currentVideoSubTitleIndex
        if subtitleChoiceMade {
            if let desiredSubtitleIndex,
               subtitles.contains(where: { $0.index == desiredSubtitleIndex }) {
                selectedSubtitleID = "\(desiredSubtitleIndex)"
                if currentSub != desiredSubtitleIndex {
                    player.currentVideoSubTitleIndex = desiredSubtitleIndex
                }
            } else {
                selectedSubtitleID = nil
                if currentSub != -1 { player.currentVideoSubTitleIndex = -1 }
            }
        } else {
            selectedSubtitleID = subtitles.contains { $0.index == currentSub }
                ? "\(currentSub)" : nil
        }
    }

    private func applyPreferences() {
        let defaults = UserDefaults.standard
        // Preferred audio language (Settings → Audio): VLC track names
        // usually carry the language, e.g. "English" / "Hindi".
        let preferred = defaults.string(forKey: "evp.preferredAudioLanguage") ?? ""
        if desiredAudioID == nil, !preferred.isEmpty {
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
        if subtitleChoiceMade {
            // Explicit choice already re-applied in refreshTracks.
        } else if subtitlesOn, selectedSubtitleID == nil, let first = subtitles.first {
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
            // Only a real rotation (portrait <-> landscape)
            // needs the drawable re-attached. A same-orientation
            // resize — Fullscreen/Fill growing the surface box —
            // is already handled by stretching the video
            // subview above; re-attaching there restarted vout
            // and looked like the video reloading.
            let wasLandscape = lastSize.width > lastSize.height
            let isLandscape = bounds.width > bounds.height
            lastSize = bounds.size
            guard wasLandscape != isLandscape else { return }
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
