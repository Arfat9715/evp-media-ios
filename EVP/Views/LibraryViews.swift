import PhotosUI
import AVFoundation
import Photos
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ThumbnailView: View {
    let item: VideoItem
    @EnvironmentObject var store: LibraryStore
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.16, green: 0.12, blue: 0.30),
                                    Color(red: 0.45, green: 0.16, blue: 0.10)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                PhIcon(name: "film-strip", size: 30).foregroundStyle(.white.opacity(0.5))
            }
        }
        .clipped()
        .task(id: item.id) { await load() }
    }

    private func load() async {
        if let asset = store.asset(for: item) {
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .opportunistic
            let target = CGSize(width: 480, height: 270)
            image = await withCheckedContinuation { continuation in
                var resumed = false
                PHImageManager.default().requestImage(
                    for: asset, targetSize: target, contentMode: .aspectFill, options: options
                ) { result, info in
                    let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                    if !resumed, !degraded || result == nil {
                        resumed = true
                        continuation.resume(returning: result)
                    } else if !resumed, degraded, let result {
                        // Show the fast thumbnail, keep waiting for the sharp one.
                        Task { @MainActor in self.image = result }
                    }
                }
            }
        } else if case .file(let path) = item.source {
            await loadFileThumbnail(LibraryStore.documentsURL.appendingPathComponent(path))
        } else if case .external(let path) = item.source {
            await loadFileThumbnail(URL(fileURLWithPath: path))
        }
    }

    private func loadFileThumbnail(_ url: URL) async {
            image = await Task.detached {
                let asset = AVURLAsset(url: url)
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 480, height: 270)
                if let cg = try? generator.copyCGImage(at: CMTime(seconds: 1, preferredTimescale: 600),
                                                       actualTime: nil) {
                    return UIImage(cgImage: cg)
                }
                return nil
            }.value
    }
}

struct VideoCard: View {
    let item: VideoItem
    var progressFraction: Double? = nil
    let onTap: () -> Void
    @EnvironmentObject var store: LibraryStore

    /// Real duration: the item's own, else what the player
    /// learned. Zero (unknown, e.g. some MKV before first play)
    /// hides the badge instead of showing a bogus 0:00.
    private var displayDuration: TimeInterval {
        if item.duration > 0 { return item.duration }
        if let learned = store.knownDurations[item.id], learned > 0 { return learned }
        return store.progress[item.id]?.duration ?? 0
    }

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topLeading) {
                    ThumbnailView(item: item)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    Text(item.formatBadge)
                        .font(.caption2.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(EVPTheme.orange, in: Capsule())
                        .padding(8)
                    // Favorite / playlist badges, top-trailing:
                    // adding from the long-press menu is visible
                    // on the card itself, not a silent no-op.
                    VStack(alignment: .trailing, spacing: 6) {
                        HStack(spacing: 6) {
                            Spacer()
                            if store.playlist.contains(item.id) {
                                PhIcon(name: "playlist", size: 13)
                                    .foregroundStyle(.white)
                                    .padding(6)
                                    .background(EVPTheme.orange, in: Circle())
                            }
                            if store.favorites.contains(item.id) {
                                PhIcon(name: "heart", size: 13)
                                    .foregroundStyle(.white)
                                    .padding(6)
                                    .background(Color.red, in: Circle())
                            }
                        }
                        Spacer()
                        if displayDuration > 0 {
                            Text(formatTime(displayDuration))
                                .font(.caption.bold())
                                .foregroundStyle(.white)
                                .lineLimit(1).minimumScaleFactor(0.8)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                    }
                    .padding(8)
                }
                .overlay(alignment: .bottom) {
                    if let progressFraction {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.25))
                                Capsule().fill(EVPTheme.orange)
                                    .frame(width: geo.size.width * progressFraction)
                            }
                        }
                        .frame(height: 4)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 6)
                    }
                }
                Text(item.title)
                    .font(.subheadline.bold())
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 38, alignment: .topLeading)
                Text(item.folderName)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
        }
        .buttonStyle(.plain)
    }
}

struct SectionHeader: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.title3.bold())
            .foregroundStyle(.white)
            .lineLimit(2).minimumScaleFactor(0.85)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LibraryView: View {
    @EnvironmentObject var store: LibraryStore
    @AppStorage("evp.appLanguage") private var appLanguage = "en"
    @Binding var playing: PlayRequest?
    @State private var search = ""
    @State private var importRequest: ImportRequest?
    @State private var sortNewest = true
    @State private var libraryToast: String?
    /// Home donation card can be dismissed for good — it must
    /// never annoy. Full text lives in Settings > About.
    @AppStorage("evp.donationCardDismissed") private var donationCardDismissed = false
    /// One-time startup donation popup (user request): shown
    /// once per install, any close choice persists forever.
    @AppStorage("evp.donationPopupShown") private var donationPopupShown = false
    @State private var showDonationPopup = false
    @FocusState private var searchFocused: Bool

    private var filtered: [VideoItem] {
        var list = store.videos
        if !search.isEmpty {
            list = list.filter { $0.title.localizedCaseInsensitiveContains(search)
                || $0.folderName.localizedCaseInsensitiveContains(search) }
        }
        return list.sorted {
            sortNewest ? ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast)
                       : $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                if store.authorization == .limited || store.authorization == .denied
                    || store.authorization == .restricted {
                    permissionBanner
                }
                searchBar
                if search.isEmpty { downloadFileOptions }
                if search.isEmpty, !donationCardDismissed { donationCard }
                if search.isEmpty, !store.folders.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader(title: tr("Folders", appLanguage))
                        HStack(spacing: 12) {
                            ForEach(store.folders.prefix(3)) { folder in
                                NavigationLink(value: folder) { FolderCard(folder: folder) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                }
                if search.isEmpty, !store.continueWatching.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader(title: tr("Continue Watching", appLanguage))
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 14) {
                                ForEach(store.continueWatching) { item in
                                    VideoCard(item: item,
                                              progressFraction: store.progress[item.id]?.fraction) {
                                        playing = PlayRequest(item: item,
                                                              queue: store.continueWatching)
                                    }
                                    .frame(width: 200)
                                }
                            }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        SectionHeader(title: tr("All Videos", appLanguage))
                        Button(sortNewest ? tr("Newest", appLanguage) : tr("Name", appLanguage)) { sortNewest.toggle() }
                            .font(.subheadline.bold())
                            .foregroundStyle(EVPTheme.orangeLight)
                    }
                    if filtered.isEmpty {
                        emptyState
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14),
                                            GridItem(.flexible(), spacing: 14)], spacing: 18) {
                            ForEach(filtered) { item in
                                VideoCard(item: item,
                                          progressFraction: store.progress[item.id]?.fraction) {
                                    playing = PlayRequest(item: item, queue: filtered)
                                }
                                .contextMenu { itemMenu(item) }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 128)
        }
        .scrollDismissesKeyboard(.interactively)
        .overlay(alignment: .bottom) {
            if let libraryToast {
                Text(libraryToast)
                    .font(.subheadline.bold()).foregroundStyle(.white)
                    .lineLimit(2).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .liquidGlass(cornerRadius: 20, tint: EVPTheme.orange)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 104)  // above the floating tab bar
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .animation(EVPAnimation.spring, value: libraryToast)
        .animation(EVPAnimation.spring, value: donationCardDismissed)
        .overlay {
            if showDonationPopup { donationPopup }
        }
        .animation(EVPAnimation.spring, value: showDonationPopup)
        .navigationTitle("")
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            Task { await store.reload() }
            if !donationPopupShown {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    if !donationPopupShown { showDonationPopup = true }
                }
            }
        }
        .onDisappear {
            // Tab switch, folder push or player open: the search
            // keyboard must not stay up over the next screen.
            searchFocused = false
            evpDismissKeyboard()
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { searchFocused = false }
            }
        }
        .sheet(item: $importRequest) { request in
            DocumentPicker(request: request) { urls in
                importRequest = nil
                switch request {
                case .videos:
                    if !urls.isEmpty { Task { await store.importFiles(urls) } }
                case .folder:
                    if let url = urls.first {
                        Task {
                            // A picked file is imported, not
                            // linked as a fake folder; say so.
                            if let notice = await store.addLinkedFolder(url) {
                                showLibraryToast(notice)
                            }
                        }
                    }
                }
            }
            .ignoresSafeArea()
        }
    }

    /// Present the picker only after the + Menu has finished dismissing.
    /// Setting the presentation state inside the Menu button action made
    /// SwiftUI try to present while the menu was still on screen, the
    /// presentation was dropped, and the state stayed "presented" — so
    /// Import Videos appeared to do nothing, every time.
    private func presentImport(_ request: ImportRequest) {
        searchFocused = false
        evpDismissKeyboard()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            importRequest = request
        }
    }

    private func showLibraryToast(_ text: String) {
        libraryToast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            if libraryToast == text { libraryToast = nil }
        }
    }

    @ViewBuilder
    private func itemMenu(_ item: VideoItem) -> some View {
        Button {
            let wasFavorite = store.favorites.contains(item.id)
            store.toggleFavorite(item)
            showLibraryToast(wasFavorite ? "Removed from Favorites" : "Added to Favorites")
        } label: {
            Label {
                Text(tr(store.favorites.contains(item.id)
                        ? "Remove from Favorites" : "Add to Favorites", appLanguage))
            } icon: { PhIcon(name: "heart", size: 18) }
        }
        if store.playlist.contains(item.id) {
            Button {
                store.removeFromPlaylist(item)
                showLibraryToast("Removed from Playlist")
            } label: {
                Label { Text(tr("Remove from Playlist", appLanguage)) }
                    icon: { PhIcon(name: "playlist", size: 18) }
            }
        } else {
            Button {
                store.addToPlaylist(item)
                showLibraryToast("Added to Playlist")
            } label: {
                Label { Text(tr("Add to Playlist", appLanguage)) }
                    icon: { PhIcon(name: "playlist", size: 18) }
            }
        }
    }

    /// Small, quiet donation card on Library home. EVP is free
    /// and open source with no income; the only money asked for
    /// is the store publishing fees (App Store $99/year, Play
    /// Store $25 once) so everyone can install it easily.
    /// One tap on ✕ hides it permanently.
    private var donationCard: some View {
        HStack(spacing: 12) {
            PhIcon(name: "heart", size: 18)
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(EVPTheme.orange.gradient,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("Help publish EVP Media")
                    .font(.subheadline.bold()).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.85)
                Text("Free & open source. Donate for the App Store ($99/yr) & Play Store ($25) fees.")
                    .font(.caption).foregroundStyle(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 6) {
                Link(destination: URL(string: "https://www.patreon.com/c/MohammadArafat")!) {
                    Text("Donate")
                        .font(.subheadline.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(EVPTheme.orange.gradient, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                Link(destination: URL(string: "https://nowpayments.io/donation/evpmedia")!) {
                    Text("Crypto")
                        .font(.subheadline.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.white.opacity(0.14), in: Capsule())
                        .overlay(Capsule().strokeBorder(EVPTheme.orange.opacity(0.65), lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .fixedSize()
            Button { donationCardDismissed = true } label: {
                PhIcon(name: "x", size: 14)
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Hide donation card")
        }
        .padding(14)
        .liquidGlass(cornerRadius: 20)
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }

    /// Small one-time startup popup, styled like the first-open
    /// permission dialog. Any choice marks it shown forever.
    private var donationPopup: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
                .onTapGesture { closeDonationPopup() }
            VStack(spacing: 12) {
                PhIcon(name: "heart", size: 22)
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(EVPTheme.orange.gradient,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Text("Help publish EVP Media")
                    .font(.headline).foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                Text("EVP Media is free & open source. Donations help pay the App Store ($99/yr) and Play Store ($25) fees so everyone can install it easily.")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Link(destination: URL(string: "https://www.patreon.com/c/MohammadArafat")!) {
                    Text("Donate on Patreon")
                        .font(.subheadline.bold()).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).padding(.vertical, 11)
                        .background(EVPTheme.orange.gradient, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .simultaneousGesture(TapGesture().onEnded { closeDonationPopup() })
                Link(destination: URL(string: "https://nowpayments.io/donation/evpmedia")!) {
                    Text("Donate with Crypto")
                        .font(.subheadline.bold()).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).padding(.vertical, 11)
                        .background(.white.opacity(0.14), in: Capsule())
                        .overlay(Capsule().strokeBorder(EVPTheme.orange.opacity(0.65), lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .simultaneousGesture(TapGesture().onEnded { closeDonationPopup() })
                Button { closeDonationPopup() } label: {
                    Text("Later")
                        .font(.subheadline.bold())
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(20)
            .frame(maxWidth: 320)
            .liquidGlass(cornerRadius: 26)
            .padding(.horizontal, 36)
            .transition(.opacity.combined(with: .scale(scale: 0.92)))
        }
    }

    private func closeDonationPopup() {
        donationPopupShown = true
        showDonationPopup = false
    }

    /// Downloads / Files options sit at the TOP of Library home,
    /// above every video section (user request 2026-12-28).
    private var downloadFileOptions: some View {
        HStack(spacing: 12) {
            // Once Downloads is linked, the chip OPENS it — the
            // folder picker is a one-time step, never every tap.
            // Long-press to change or unlink the folder.
            if store.downloadsLinked {
                NavigationLink(value: store.folders.first { $0.id == "downloads" }
                               ?? VideoFolder(id: "downloads", name: "Downloads",
                                              count: 0, icon: "download-simple",
                                              tintName: "blue")) {
                    chipLabel(icon: "download-simple", title: tr("Downloads", appLanguage),
                              subtitle: "Linked \u{00B7} tap to open", linked: true)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button { presentImport(.folder) } label: {
                        Label { Text("Change Folder") } icon: { PhIcon(name: "folder", size: 18) }
                    }
                    Button(role: .destructive) {
                        Task { await store.removeLinkedFolder(named: "Downloads") }
                    } label: {
                        Label { Text("Unlink Downloads") } icon: { PhIcon(name: "x", size: 18) }
                    }
                }
            } else {
                Button { presentImport(.folder) } label: {
                    chipLabel(icon: "download-simple", title: tr("Downloads", appLanguage),
                              subtitle: "Add folder once", linked: false)
                }.buttonStyle(.plain)
            }
            Button { presentImport(.videos) } label: {
                chipLabel(icon: "folder", title: "Files",
                          subtitle: tr("Import Videos", appLanguage), linked: false)
            }.buttonStyle(.plain)
        }
    }

    private func chipLabel(icon: String, title: String,
                           subtitle: String, linked: Bool) -> some View {
        HStack(spacing: 10) {
            PhIcon(name: icon, size: 22).foregroundStyle(EVPTheme.orangeLight)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.bold()).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.85)
                Text(subtitle).font(.caption2).foregroundStyle(.white.opacity(0.55))
                    .lineLimit(2).minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if linked {
                PhIcon(name: "check", size: 16).foregroundStyle(EVPTheme.orangeLight)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
        .liquidGlass(cornerRadius: 20)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image("BucketLogo").renderingMode(.original).resizable().scaledToFit().frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text("EVP ") .font(.title.bold()).foregroundStyle(.white)
                + Text("Media").font(.title.bold()).foregroundStyle(EVPTheme.orangeLight)
                Text("\(store.videos.count) videos · \(store.folders.count) folders")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer()
            Menu {
                Button { presentImport(.videos) } label: {
                    Label { Text(tr("Import Videos", appLanguage)) } icon: { PhIcon(name: "download-simple", size: 18) }
                }
                Button { presentImport(.folder) } label: {
                    Label { Text(tr("Add Folder (e.g. Downloads)", appLanguage)) } icon: { PhIcon(name: "folder", size: 18) }
                }
            } label: {
                PhIcon(name: "plus", size: 23).foregroundStyle(.white)
                    .frame(width: 48, height: 48).liquidGlass(cornerRadius: 24)
            }
            .accessibilityLabel("Import videos or add a folder")
        }
        .padding(.top, 8)
    }

    /// Limited/denied Photos access: only selected videos can show.
    /// One tap to iOS Settings to switch to Allow Full Access.
    private var permissionBanner: some View {
        HStack(spacing: 12) {
            PhIcon(name: "image", size: 22).foregroundStyle(EVPTheme.orangeLight)
            VStack(alignment: .leading, spacing: 2) {
                Text(store.authorization == .limited
                     ? "Limited access — only selected videos show"
                     : "Video access is off")
                    .font(.subheadline.bold()).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Text(store.authorization == .limited
                     ? "Tap Select to add more videos, or allow Full Access in Settings > EVP Media > Photos."
                     : "Allow Full Access in Settings > EVP Media > Photos and every gallery video appears here automatically.")
                    .font(.caption).foregroundStyle(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(store.authorization == .limited ? "Select" : "Settings") {
                if store.authorization == .limited {
                    // Apple's own limited-library picker, in-app —
                    // not a trip to generic Settings.
                    if let scene = UIApplication.shared.connectedScenes
                        .compactMap({ $0 as? UIWindowScene })
                        .first(where: { $0.activationState == .foregroundActive }),
                       let root = scene.keyWindow?.rootViewController {
                        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: root)
                    }
                } else if let url = URL(string: UIApplication.openSettingsURLString) {
                    // Opens EVP Media's own Settings page (Photos
                    // row there), the only route iOS allows once
                    // access was denied.
                    UIApplication.shared.open(url)
                }
            }
            .font(.subheadline.bold()).foregroundStyle(EVPTheme.orangeLight)
            .fixedSize()
        }
        .padding(16)
        .liquidGlass(cornerRadius: EVPMetrics.cardRadius)
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            PhIcon(name: "magnifying-glass", size: 21).foregroundStyle(.white.opacity(0.6))
            TextField(tr("Search videos, folders…", appLanguage), text: $search)
                .foregroundStyle(.white)
                .autocorrectionDisabled()
                .focused($searchFocused)
                .submitLabel(.search)
                .onSubmit { searchFocused = false }
                .frame(maxWidth: .infinity)
            if !search.isEmpty {
                Button { search = "" } label: {
                    PhIcon(name: "x", size: 16).foregroundStyle(.white.opacity(0.6))
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .liquidGlass(cornerRadius: EVPMetrics.barRadius)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            PhIcon(name: "film-strip", size: 44).foregroundStyle(.white.opacity(0.4))
            Text(store.authorization == .denied || store.authorization == .restricted
                 ? "Video access is off. You can still import videos with the + button, or allow access in iOS Settings."
                 : "No videos yet. Tap + to import a video, or add your Downloads folder once and new downloads will appear here automatically.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(28)
        .liquidGlass(cornerRadius: 24)
    }
}

struct FolderCard: View {
    let folder: VideoFolder
    private var tint: Color {
        switch folder.tintName {
        case "blue": return Color(red: 0.25, green: 0.4, blue: 1.0)
        case "pink": return Color(red: 0.95, green: 0.25, blue: 0.55)
        default: return EVPTheme.orange
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PhIcon(name: folder.icon, size: 24)
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text(folder.name).font(.subheadline.bold()).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.85).fixedSize(horizontal: false, vertical: true)
            Text("\(folder.count) videos").font(.caption).foregroundStyle(.white.opacity(0.55)).lineLimit(1).minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .liquidGlass(cornerRadius: 24)
    }
}

struct FoldersView: View {
    @EnvironmentObject var store: LibraryStore
    @AppStorage("evp.appLanguage") private var appLanguage = "en"
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(tr("Folders", appLanguage)).font(.largeTitle.bold()).foregroundStyle(.white)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14),
                                    GridItem(.flexible(), spacing: 14)], spacing: 14) {
                    ForEach(store.folders) { folder in
                        NavigationLink(value: folder) { FolderCard(folder: folder) }
                            .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 128)
        }
        .navigationTitle("")
        .toolbar(.hidden, for: .navigationBar)
    }
}

struct FolderDetailView: View {
    let folder: VideoFolder
    @Binding var playing: PlayRequest?
    @EnvironmentObject var store: LibraryStore
    var body: some View {
        ScrollView {
            if store.videos(in: folder).isEmpty {
                VStack(spacing: 12) {
                    PhIcon(name: "film-strip", size: 44).foregroundStyle(.white.opacity(0.4))
                    Text("No videos in \(folder.name) yet.")
                        .font(.subheadline).foregroundStyle(.white.opacity(0.65))
                        .multilineTextAlignment(.center)
                    Text("Videos you add to Photos will appear here automatically.")
                        .font(.caption).foregroundStyle(.white.opacity(0.45))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(28)
                .liquidGlass(cornerRadius: 24)
                .padding(.horizontal, 18)
                .padding(.top, 24)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14),
                                    GridItem(.flexible(), spacing: 14)], spacing: 18) {
                    ForEach(store.videos(in: folder)) { item in
                        VideoCard(item: item, progressFraction: store.progress[item.id]?.fraction) {
                            playing = PlayRequest(item: item,
                                                  queue: store.videos(in: folder))
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 128)
            }
        }
        .onAppear { Task { await store.reload() } }
        .navigationTitle(folder.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }
}

struct FavoritesView: View {
    @EnvironmentObject var store: LibraryStore
    @AppStorage("evp.appLanguage") private var appLanguage = "en"
    @Binding var playing: PlayRequest?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(tr("Favorites", appLanguage)).font(.largeTitle.bold()).foregroundStyle(.white)
                if store.favoriteItems.isEmpty && store.playlistItems.isEmpty
                    && store.historyItems.isEmpty {
                    Text("Long-press a video in the Library to add it here.")
                        .foregroundStyle(.white.opacity(0.65))
                        .frame(maxWidth: .infinity)
                        .padding(28)
                        .liquidGlass(cornerRadius: 24)
                }
                if !store.favoriteItems.isEmpty {
                    SectionHeader(title: tr("Favorites", appLanguage))
                    grid(store.favoriteItems) { item in
                        Button { store.toggleFavorite(item) } label: {
                            Label { Text(tr("Remove from Favorites", appLanguage)) }
                                icon: { PhIcon(name: "heart", size: 18) }
                        }
                    }
                }
                if !store.playlistItems.isEmpty {
                    SectionHeader(title: tr("Playlist", appLanguage))
                    grid(store.playlistItems) { item in
                        Button { store.removeFromPlaylist(item) } label: {
                            Label { Text(tr("Remove from Playlist", appLanguage)) }
                                icon: { PhIcon(name: "playlist", size: 18) }
                        }
                    }
                }
                if !store.historyItems.isEmpty {
                    SectionHeader(title: tr("History", appLanguage))
                    grid(store.historyItems) { item in
                        Button { store.removeFromHistory(item) } label: {
                            Label { Text(tr("Remove from History", appLanguage)) }
                                icon: { PhIcon(name: "clock-counter-clockwise", size: 18) }
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 128)
        }
        .navigationTitle("")
        .toolbar(.hidden, for: .navigationBar)
    }
    private func grid<MenuContent: View>(
        _ items: [VideoItem],
        @ViewBuilder menu: @escaping (VideoItem) -> MenuContent
    ) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14),
                            GridItem(.flexible(), spacing: 14)], spacing: 18) {
            ForEach(items) { item in
                VideoCard(item: item, progressFraction: store.progress[item.id]?.fraction) {
                    playing = PlayRequest(item: item, queue: items)
                }
                .contextMenu { menu(item) }
            }
        }
    }
}

// MARK: - Import picker

/// Which picker the + button asked for. One sheet, one picker — the old
/// code stacked two `.fileImporter` modifiers on the same view, and
/// SwiftUI only honours one of them, so neither reliably appeared.
enum ImportRequest: Identifiable {
    case videos
    case folder

    var id: String { self == .videos ? "videos" : "folder" }

    var contentTypes: [UTType] {
        switch self {
        case .videos:
            return [.movie, .video, .mpeg4Movie, .quickTimeMovie]
                + ["mkv", "avi", "webm", "wmv", "flv", "ts", "m2ts"]
                    .compactMap { UTType(filenameExtension: $0) }
        case .folder:
            return [.folder]
        }
    }
}

/// UIDocumentPickerViewController wrapped for SwiftUI. `asCopy: false`
/// keeps the original security-scoped URLs: LibraryStore copies imported
/// videos into Documents itself and bookmarks linked folders, both of
/// which need access to the real file/folder, not a temporary copy.
struct DocumentPicker: UIViewControllerRepresentable {
    let request: ImportRequest
    let onPick: ([URL]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: request.contentTypes, asCopy: false)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = request == .videos
        picker.shouldShowFileExtensions = true
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController,
                                context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        var parent: DocumentPicker
        init(parent: DocumentPicker) { self.parent = parent }

        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            parent.onPick(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onPick([])
        }
    }
}
