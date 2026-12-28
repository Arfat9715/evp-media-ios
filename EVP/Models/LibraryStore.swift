import AVFoundation
import UIKit
import Foundation
import Photos
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class LibraryStore: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
    @Published var authorization: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published var videos: [VideoItem] = []
    @Published var folders: [VideoFolder] = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    @Published var favorites: Set<String> = [] {
        didSet { save(favorites, key: "evp.favorites") }
    }
    @Published var playlist: [String] = [] {
        didSet { save(playlist, key: "evp.playlist") }
    }
    /// Real durations learned from the player / file metadata,
    /// keyed by video id. MKV files report 0 through AVFoundation,
    /// so the grid uses this instead of showing 0:00.
    @Published var knownDurations: [String: TimeInterval] = [:] {
        didSet { save(knownDurations, key: "evp.durations") }
    }
    @Published var progress: [String: WatchProgress] = [:] {
        didSet {
            if let data = try? JSONEncoder().encode(progress) {
                UserDefaults.standard.set(data, forKey: "evp.progress")
            }
        }
    }

    private var assetsByID: [String: PHAsset] = [:]
    /// Folders the user linked once (e.g. the Files Downloads folder).
    /// iOS gives no silent access to other apps' downloads, so this
    /// one-time pick + a saved bookmark is the full-access equivalent:
    /// after that, new videos in the folder appear automatically.
    @Published var linkedFolderNames: [String] = []
    private var linkedFolderURLs: [URL] = [] // security scope kept open
    private var watchers: [DispatchSourceFileSystemObject] = []
    private var reloadTask: Task<Void, Never>?

    override init() {
        super.init()
        favorites = load(Set<String>.self, key: "evp.favorites") ?? []
        playlist = load([String].self, key: "evp.playlist") ?? []
        knownDurations = load([String: TimeInterval].self, key: "evp.durations") ?? [:]
        if let data = UserDefaults.standard.data(forKey: "evp.progress"),
           let decoded = try? JSONDecoder().decode([String: WatchProgress].self, from: data) {
            progress = decoded
        }
        // Refresh automatically when videos are added to / removed from
        // Photos while the app is running.
        PHPhotoLibrary.shared().register(self)
        NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.reload() }
        }
        resolveLinkedFolders()
        startWatchingDocuments()
    }

    deinit { PHPhotoLibrary.shared().unregisterChangeObserver(self) }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        // Reload now and again shortly after: media added while the app
        // is open (e.g. uploaded to the simulator) sometimes lands in
        // Photos a moment after the change notification.
        Task { @MainActor in
            await self.reload()
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            await self.reload()
        }
    }

    // MARK: - Permission

    func requestAccess() async {
        authorization = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        if authorization == .authorized || authorization == .limited {
            await reload()
        }
    }

    // MARK: - Loading

    func reload() async {
        authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        isLoading = true
        defer { isLoading = false }
        var items: [VideoItem] = []
        var folderList: [VideoFolder] = []
        assetsByID = [:]

        if authorization == .authorized || authorization == .limited {
            // All videos from Photos.
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            let result = PHAsset.fetchAssets(with: .video, options: options)
            result.enumerateObjects { asset, _, _ in
                MainActor.assumeIsolated { self.assetsByID[asset.localIdentifier] = asset }
                items.append(VideoItem(
                    id: asset.localIdentifier,
                    title: Self.title(for: asset),
                    duration: asset.duration,
                    source: .photo(assetID: asset.localIdentifier),
                    folderName: "Camera Roll",
                    formatBadge: Self.badge(for: asset),
                    createdAt: asset.creationDate))
            }
            if result.count > 0 {
                folderList.append(VideoFolder(id: "camera-roll", name: "Camera Roll",
                                              count: result.count, icon: "camera", tintName: "orange"))
            }

            // User albums that contain videos become folders.
            let albums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
            albums.enumerateObjects { collection, _, _ in
                let albumOptions = PHFetchOptions()
                albumOptions.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue)
                let count = PHAsset.fetchAssets(in: collection, options: albumOptions).count
                if count > 0 {
                    folderList.append(VideoFolder(
                        id: collection.localIdentifier,
                        name: collection.localizedTitle ?? "Album",
                        count: count, icon: "film-strip", tintName: "pink"))
                }
            }
        }

        // File videos: app Documents (incl. Inbox from "Open in EVP",
        // Files sharing, AirDrop) scanned recursively, plus every
        // user-linked folder such as Downloads.
        let fileItems = self.fileItems()
        items.append(contentsOf: fileItems)
        var ordered: [VideoFolder] = []
        if let camera = folderList.first(where: { $0.id == "camera-roll" }) { ordered.append(camera) }
        // One Downloads folder only: imported files and a linked
        // folder actually named "Downloads" are the same place to
        // the user, so they merge into the single entry below
        // instead of showing "Downloads" twice.
        let downloadsCount = fileItems.filter { isInDownloads($0) }.count
        // No bogus empty "Downloads" folder before anything is
        // imported or linked.
        if downloadsCount > 0 || downloadsLinked {
            ordered.append(VideoFolder(id: "downloads", name: "Downloads",
                                       count: downloadsCount, icon: "download-simple", tintName: "blue"))
        }
        for folder in linkedFolderURLs where folder.lastPathComponent != "Downloads" {
            let count = fileItems.filter {
                if case .external(let path) = $0.source { return path.hasPrefix(folder.path + "/") }
                return false
            }.count
            ordered.append(VideoFolder(id: "linked:\(folder.path)", name: folder.lastPathComponent,
                                       count: count, icon: "folder", tintName: "blue"))
        }
        ordered.append(contentsOf: folderList.filter { $0.id != "camera-roll" })

        videos = items
        folders = ordered
    }

    func videos(in folder: VideoFolder) -> [VideoItem] {
        switch folder.id {
        case "camera-roll":
            return videos.filter { !$0.isImported }
        case "downloads":
            return videos.filter { isInDownloads($0) }
        case let id where id.hasPrefix("linked:"):
            let prefix = String(id.dropFirst("linked:".count)) + "/"
            return videos.filter {
                if case .external(let path) = $0.source { return path.hasPrefix(prefix) }
                return false
            }
        default:
            guard let collection = PHAssetCollection.fetchAssetCollections(
                withLocalIdentifiers: [folder.id], options: nil).firstObject else { return [] }
            var ids = Set<String>()
            let options = PHFetchOptions()
            options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue)
            PHAsset.fetchAssets(in: collection, options: options).enumerateObjects { asset, _, _ in
                ids.insert(asset.localIdentifier)
            }
            return videos.filter { ids.contains($0.id) }
        }
    }

    /// Imported/Documents files plus anything in a linked folder
    /// named Downloads — the one merged Downloads folder.
    private func isInDownloads(_ item: VideoItem) -> Bool {
        switch item.source {
        case .file: return true
        case .external(let path):
            return linkedFolderURLs.contains {
                $0.lastPathComponent == "Downloads" && path.hasPrefix($0.path + "/")
            }
        case .photo: return false
        }
    }

    var continueWatching: [VideoItem] {
        videos
            .filter { item in
                guard let p = progress[item.id] else { return false }
                return p.position > 5 && p.fraction < 0.95
            }
            .sorted { (progress[$0.id]?.updatedAt ?? .distantPast) > (progress[$1.id]?.updatedAt ?? .distantPast) }
    }

    /// Watch history: every video with saved progress, most
    /// recent first (including finished ones, which drop out of
    /// Continue Watching).
    var historyItems: [VideoItem] {
        videos
            .filter { progress[$0.id] != nil }
            .sorted { (progress[$0.id]?.updatedAt ?? .distantPast)
                > (progress[$1.id]?.updatedAt ?? .distantPast) }
    }

    var favoriteItems: [VideoItem] { videos.filter { favorites.contains($0.id) } }
    var playlistItems: [VideoItem] { playlist.compactMap { id in videos.first { $0.id == id } } }

    func toggleFavorite(_ item: VideoItem) {
        if favorites.contains(item.id) { favorites.remove(item.id) } else { favorites.insert(item.id) }
    }

    func addToPlaylist(_ item: VideoItem) {
        if !playlist.contains(item.id) { playlist.append(item.id) }
    }

    func removeFromPlaylist(_ item: VideoItem) {
        playlist.removeAll { $0 == item.id }
    }

    func removeFromHistory(_ item: VideoItem) {
        progress.removeValue(forKey: item.id)
    }

    func recordProgress(id: String, position: TimeInterval, duration: TimeInterval) {
        guard duration > 0, position >= 0 else { return }
        if knownDurations[id] != duration { knownDurations[id] = duration }
        // The player reports every 0.5s; writing + encoding the whole
        // progress map that often is wasted work. Save at most every
        // ~2 seconds of movement (the final save on close/pause lands
        // within that window), but always save the finished state.
        if let existing = progress[id],
           abs(existing.position - position) < 2,
           position < duration - 1 {
            return
        }
        progress[id] = WatchProgress(position: position, duration: duration, updatedAt: Date())
    }

    /// Where a reopened video should start: where the user stopped,
    /// per-video, persisted across launches. Zero (start over) when
    /// Remember Position is off in Settings, when they barely started
    /// (first 5s), or when they essentially finished — reopening a
    /// finished movie must start from the beginning, not at the end.
    func resumePosition(for item: VideoItem) -> TimeInterval {
        let defaults = UserDefaults.standard
        // AppStorage default is true, so a missing key means ON.
        let remember = defaults.object(forKey: "evp.rememberPosition") == nil
            || defaults.bool(forKey: "evp.rememberPosition")
        guard remember, let saved = progress[item.id] else { return 0 }
        guard saved.position > 5 else { return 0 }
        if saved.duration > 0,
           saved.fraction >= 0.95 || saved.duration - saved.position <= 10 {
            return 0
        }
        return saved.position
    }

    // MARK: - Resolving a playable URL

    /// Returns a local file URL libVLC can open. Photos assets that are
    /// not plain files (iCloud / edited) are exported to a temp file first.
    func playableURL(for item: VideoItem) async throws -> URL {
        switch item.source {
        case .file(let path):
            return Self.documentsURL.appendingPathComponent(path)
        case .external(let path):
            resolveLinkedFolders() // keeps the security scope open for playback
            return URL(fileURLWithPath: path)
        case .photo(let assetID):
            guard let asset = assetsByID[assetID]
                    ?? PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject
            else { throw LibraryError.assetMissing }
            let avAsset = try await Self.requestAVAsset(for: asset)
            if let urlAsset = avAsset as? AVURLAsset, urlAsset.url.isFileURL {
                return urlAsset.url
            }
            return try await Self.export(avAsset, name: assetID)
        }
    }

    func asset(for item: VideoItem) -> PHAsset? {
        if case .photo(let id) = item.source { return assetsByID[id] }
        return nil
    }

    private static func requestAVAsset(for asset: PHAsset) async throws -> AVAsset {
        try await withCheckedThrowingContinuation { continuation in
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, info in
                if let avAsset {
                    continuation.resume(returning: avAsset)
                } else {
                    let error = info?[PHImageErrorKey] as? Error ?? LibraryError.assetMissing
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func export(_ asset: AVAsset, name: String) async throws -> URL {
        let safeName = name.replacingOccurrences(of: "/", with: "_")
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("evp-\(safeName).mp4")
        if FileManager.default.fileExists(atPath: output.path) { return output }
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough)
                ?? AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality)
        else { throw LibraryError.exportFailed }
        session.outputURL = output
        session.outputFileType = .mp4
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { continuation.resume() }
        }
        guard session.status == .completed else {
            throw session.error ?? LibraryError.exportFailed
        }
        return output
    }

    // MARK: - Import

    static var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    static var importedURL: URL { documentsURL.appendingPathComponent("Imported", isDirectory: true) }

    /// Copies picked/opened videos into Documents/Imported so they stay
    /// in the Library permanently. Returns the first imported item.
    @discardableResult
    func importFiles(_ urls: [URL]) async -> VideoItem? {
        try? FileManager.default.createDirectory(at: Self.importedURL, withIntermediateDirectories: true)
        var firstRelative: String?
        for url in urls where Self.videoExtensions.contains(url.pathExtension.lowercased()) {
            if url.path.hasPrefix(Self.documentsURL.path + "/") {
                firstRelative = firstRelative ?? String(url.path.dropFirst(Self.documentsURL.path.count + 1))
                continue
            }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
            var destination = Self.importedURL.appendingPathComponent(url.lastPathComponent)
            var counter = 2
            while FileManager.default.fileExists(atPath: destination.path) {
                let base = url.deletingPathExtension().lastPathComponent
                destination = Self.importedURL.appendingPathComponent(
                    "\(base) (\(counter)).\(url.pathExtension)")
                counter += 1
            }
            do {
                var copyError: NSError?
                var coordinatorError: NSError?
                NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinatorError) { readURL in
                    do { try FileManager.default.copyItem(at: readURL, to: destination) }
                    catch { copyError = error as NSError }
                }
                if let error = copyError ?? coordinatorError { throw error }
                firstRelative = firstRelative ?? "Imported/\(destination.lastPathComponent)"
            } catch {
                errorMessage = "Could not import \(url.lastPathComponent)."
            }
        }
        await reload()
        guard let firstRelative else { return nil }
        return videos.first { $0.id == "file:\(firstRelative)" }
    }

    /// A video opened from Files / a browser download via "Open in EVP
    /// Media" (or Share) is copied into the Library and returned to play.
    func handleOpenedFile(_ url: URL) async -> VideoItem? {
        guard url.isFileURL else { return nil }
        return await importFiles([url])
    }

    // MARK: - Linked folders (one-time pick, then automatic)

    /// True only for a real directory. The folder picker is
    /// restricted to [.folder], but Files still let a file be
    /// picked in the Revyl v9 test, and bookmarking it created
    /// a bogus 0-video "folder" named after the file — so the
    /// picked URL is always verified here, never trusted.
    static func isDirectory(_ url: URL) -> Bool {
        if let values = try? url.resourceValues(forKeys: [.isDirectoryKey]),
           let isDirectory = values.isDirectory {
            return isDirectory
        }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path,
                                              isDirectory: &isDirectory)
            && isDirectory.boolValue
    }

    /// Links a picked folder. Returns a toast message when
    /// the pick was handled some other way (a picked video
    /// file is imported instead of becoming a fake folder).
    @discardableResult
    func addLinkedFolder(_ url: URL) async -> String? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard Self.isDirectory(url) else {
            // A file, not a folder: never bookmark it as one.
            if Self.videoExtensions.contains(url.pathExtension.lowercased()) {
                await importFiles([url])
                return "Imported \(url.lastPathComponent) — pick the Downloads folder itself to link it"
            }
            errorMessage = "That was a file, not a folder. Pick the Downloads folder itself, and every video inside it will appear automatically."
            return nil
        }
        guard let bookmark = try? url.bookmarkData(options: [],
                                                   includingResourceValuesForKeys: nil,
                                                   relativeTo: nil) else {
            errorMessage = "Could not link that folder."
            return nil
        }
        var bookmarks = UserDefaults.standard.array(forKey: "evp.folderBookmarks") as? [Data] ?? []
        let normalized = url.standardizedFileURL.resolvingSymlinksInPath().path
        if !linkedFolderURLs.contains(where: {
            $0.standardizedFileURL.resolvingSymlinksInPath().path == normalized
        }) {
            bookmarks.append(bookmark)
            UserDefaults.standard.set(bookmarks, forKey: "evp.folderBookmarks")
        }
        resolveLinkedFolders()
        await reload()
        return nil
    }

    /// True once the user has linked their Downloads folder:
    /// the Library chip then opens it instead of asking again.
    var downloadsLinked: Bool {
        linkedFolderURLs.contains { $0.lastPathComponent == "Downloads" }
    }

    func removeLinkedFolder(named name: String) async {
        var bookmarks = UserDefaults.standard.array(forKey: "evp.folderBookmarks") as? [Data] ?? []
        bookmarks.removeAll { data in
            var stale = false
            let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI],
                               relativeTo: nil, bookmarkDataIsStale: &stale)
            return url?.lastPathComponent == name
        }
        UserDefaults.standard.set(bookmarks, forKey: "evp.folderBookmarks")
        for url in linkedFolderURLs where url.lastPathComponent == name {
            url.stopAccessingSecurityScopedResource()
        }
        linkedFolderURLs.removeAll { $0.lastPathComponent == name }
        linkedFolderNames = Array(NSOrderedSet(array: linkedFolderURLs.map(\.lastPathComponent))) as? [String] ?? []
        await reload()
    }

    private func resolveLinkedFolders() {
        let bookmarks = UserDefaults.standard.array(forKey: "evp.folderBookmarks") as? [Data] ?? []
        var keptBookmarks: [Data] = []
        for data in bookmarks {
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI],
                                     relativeTo: nil, bookmarkDataIsStale: &stale) else {
                keptBookmarks.append(data)  // unresolvable now; keep, retry later
                continue
            }
            let scoped = url.startAccessingSecurityScopedResource()
            // Bogus bookmark from before the file/folder check:
            // it resolves to a regular file, so it showed as a
            // 0-video folder named after that file. Drop it for
            // good. A merely unavailable folder (not a regular
            // file) keeps its bookmark.
            let isRegularFile = (try? url.resourceValues(
                forKeys: [.isRegularFileKey]))?.isRegularFile == true
            if isRegularFile && !Self.isDirectory(url) {
                if scoped { url.stopAccessingSecurityScopedResource() }
                continue
            }
            keptBookmarks.append(data)
            guard Self.isDirectory(url),
                  !linkedFolderURLs.contains(where: {
                      $0.standardizedFileURL.resolvingSymlinksInPath().path
                          == url.standardizedFileURL.resolvingSymlinksInPath().path
                  }) else {
                if scoped { url.stopAccessingSecurityScopedResource() }
                continue
            }
            // Security scope held for app lifetime (not stopped).
            linkedFolderURLs.append(url)
        }
        if keptBookmarks.count != bookmarks.count {
            UserDefaults.standard.set(keptBookmarks, forKey: "evp.folderBookmarks")
        }
        linkedFolderNames = Array(NSOrderedSet(array: linkedFolderURLs.map(\.lastPathComponent))) as? [String] ?? []
    }

    /// Auto-refresh when a file lands in Documents / Imported / Inbox
    /// while the app is open (Files copy, AirDrop, "Open in EVP").
    private func startWatchingDocuments() {
        let inbox = Self.documentsURL.appendingPathComponent("Inbox", isDirectory: true)
        for dir in [Self.documentsURL, Self.importedURL, inbox] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let fd = open(dir.path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd, eventMask: [.write, .delete, .rename, .extend], queue: .main)
            source.setEventHandler { [weak self] in
                guard let self else { return }
                self.reloadTask?.cancel()
                self.reloadTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    if !Task.isCancelled { await self.reload() }
                }
            }
            source.setCancelHandler { close(fd) }
            source.resume()
            watchers.append(source)
        }
    }

    static let videoExtensions: Set<String> = [
        "mp4", "mov", "mkv", "avi", "webm", "m4v", "ts", "m2ts", "mts",
        "flv", "wmv", "mpg", "mpeg", "3gp", "3g2", "vob", "divx", "rmvb",
    ]

    /// Every file video: Documents recursively (Imported, Inbox, any
    /// subfolder copied via Files) + linked folders recursively.
    private func fileItems() -> [VideoItem] {
        resolveLinkedFolders()
        var seen = Set<String>()
        // Same video copied into Imported AND still in the linked
        // Downloads folder must appear once, not twice.
        var seenNameSize = Set<String>()
        var items: [VideoItem] = []
        func scan(_ root: URL, external: Bool) {
            let keys: [URLResourceKey] = [.creationDateKey, .isRegularFileKey]
            guard let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return }
            for case let url as URL in enumerator {
                let values = try? url.resourceValues(
                    forKeys: [.isRegularFileKey, .fileSizeKey])
                let nameSize = "\(url.lastPathComponent.lowercased())|\(values?.fileSize ?? -1)"
                guard Self.videoExtensions.contains(url.pathExtension.lowercased()),
                      values?.isRegularFile == true,
                      seen.insert(url.standardizedFileURL.path).inserted,
                      seenNameSize.insert(nameSize).inserted else { continue }
                let created = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
                let relative = String(url.path.dropFirst(Self.documentsURL.path.count + 1))
                let id = external ? "ext:\(url.path)" : "file:\(relative)"
                // Cached/learned duration first (MKV reports 0 via
                // AVFoundation); learn + cache any real duration.
                var duration = knownDurations[id] ?? 0
                if duration <= 0 {
                    duration = Self.duration(ofFile: url)
                    if duration > 0 { knownDurations[id] = duration }
                }
                items.append(VideoItem(
                    id: id,
                    title: url.deletingPathExtension().lastPathComponent,
                    duration: duration,
                    source: external ? .external(path: url.path) : .file(path: relative),
                    folderName: external
                        ? url.deletingLastPathComponent().lastPathComponent
                        : "Downloads",
                    formatBadge: url.pathExtension.uppercased(),
                    createdAt: created))
            }
        }
        scan(Self.documentsURL, external: false)
        for folder in linkedFolderURLs { scan(folder, external: true) }
        return items.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
    }

    private static func duration(ofFile url: URL) -> TimeInterval {
        let asset = AVURLAsset(url: url)
        let seconds = CMTimeGetSeconds(asset.duration)
        if seconds.isFinite, seconds > 0 { return seconds }
        // AVFoundation cannot read Matroska: MKV/WebM duration
        // comes from the file's own Info element instead of 0:00.
        let ext = url.pathExtension.lowercased()
        if ext == "mkv" || ext == "webm" || ext == "mka" {
            return matroskaDuration(ofFile: url)
        }
        return 0
    }

    /// Minimal Matroska Info scan: TimestampScale (0x2AD7B1,
    /// unsigned int, default 1,000,000 ns) x Duration (0x4489,
    /// float32/float64). Only the first megabyte is read, where
    /// the Info element lives; implausible values are rejected.
    private static func matroskaDuration(ofFile url: URL) -> TimeInterval {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return 0 }
        defer { try? handle.close() }
        let data: Data
        do { data = try handle.read(upToCount: 1_048_576) ?? Data() }
        catch { return 0 }
        let bytes = [UInt8](data)
        guard bytes.count > 16 else { return 0 }
        var scale = 1_000_000.0
        var i = 0
        while i + 4 < bytes.count {
            if bytes[i] == 0x2A, bytes[i + 1] == 0xD7, bytes[i + 2] == 0xB1 {
                let sizeByte = bytes[i + 3]
                if sizeByte >= 0x81, sizeByte <= 0x88 {
                    let count = Int(sizeByte - 0x80)
                    if i + 4 + count <= bytes.count {
                        var value: UInt64 = 0
                        for byte in bytes[(i + 4)..<(i + 4 + count)] {
                            value = (value << 8) | UInt64(byte)
                        }
                        if value > 0, value < 1_000_000_000 { scale = Double(value) }
                    }
                }
                break
            }
            i += 1
        }
        i = 0
        while i + 3 < bytes.count {
            if bytes[i] == 0x44, bytes[i + 1] == 0x89 {
                var value = 0.0
                if bytes[i + 2] == 0x84, i + 7 <= bytes.count {
                    var bits: UInt32 = 0
                    for byte in bytes[(i + 3)..<(i + 7)] {
                        bits = (bits << 8) | UInt32(byte)
                    }
                    value = Double(Float(bitPattern: bits))
                } else if bytes[i + 2] == 0x88, i + 11 <= bytes.count {
                    var bits: UInt64 = 0
                    for byte in bytes[(i + 3)..<(i + 11)] {
                        bits = (bits << 8) | UInt64(byte)
                    }
                    value = Double(bitPattern: bits)
                }
                if value.isFinite, value > 0 {
                    let seconds = value * scale / 1_000_000_000
                    if seconds > 0, seconds < 7 * 86_400 { return seconds }
                }
            }
            i += 1
        }
        return 0
    }

    func importedBytes() -> Int64 {
        let fm = FileManager.default
        var total: Int64 = 0
        if let enumerator = fm.enumerator(at: Self.importedURL, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let url as URL in enumerator {
                total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            }
        }
        return total
    }

    func clearImported() async {
        try? FileManager.default.removeItem(at: Self.importedURL)
        await reload()
    }

    func clearProgress() { progress = [:] }

    // MARK: - Helpers

    private static func title(for asset: PHAsset) -> String {
        let resources = PHAssetResource.assetResources(for: asset)
        if let name = resources.first?.originalFilename {
            return (name as NSString).deletingPathExtension
        }
        return "Video"
    }

    private static func badge(for asset: PHAsset) -> String {
        let resources = PHAssetResource.assetResources(for: asset)
        if let name = resources.first?.originalFilename {
            let ext = (name as NSString).pathExtension
            if !ext.isEmpty { return ext.uppercased() }
        }
        return "VIDEO"
    }

    private func save<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
    private func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

enum LibraryError: LocalizedError {
    case assetMissing, exportFailed
    var errorDescription: String? {
        switch self {
        case .assetMissing: return "This video could not be found in your library."
        case .exportFailed: return "This video could not be prepared for playback."
        }
    }
}
