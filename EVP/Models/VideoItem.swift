import Foundation
import Photos

/// One playable video, either from the Photos library or imported into
/// the app's Documents folder (Files / document picker).
struct VideoItem: Identifiable, Hashable {
    enum Source: Hashable {
        case photo(assetID: String)
        case file(path: String) // relative to Documents
        case external(path: String) // absolute path in a user-linked folder (e.g. Downloads)
    }

    let id: String
    let title: String
    let duration: TimeInterval
    let source: Source
    let folderName: String
    let formatBadge: String
    let createdAt: Date?

    var isImported: Bool {
        if case .photo = source { return false }
        return true
    }
}

/// What the user tapped, plus the list it was tapped in (All
/// Videos, a folder, Favorites, Playlist, Continue Watching).
/// That list is the player's queue: the bottom previous/next
/// buttons walk it, disabled at either end (no wrap-around).
struct PlayRequest: Identifiable, Hashable {
    let item: VideoItem
    let queue: [VideoItem]
    var id: String { item.id }
    var index: Int { queue.firstIndex { $0.id == item.id } ?? 0 }
}

struct VideoFolder: Identifiable, Hashable {
    let id: String
    let name: String
    let count: Int
    let icon: String
    let tintName: String
}

struct WatchProgress: Codable {
    var position: TimeInterval
    var duration: TimeInterval
    var updatedAt: Date
    var fraction: Double {
        duration > 0 ? min(max(position / duration, 0), 1) : 0
    }
}
