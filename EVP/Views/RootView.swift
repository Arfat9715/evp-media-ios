import Photos
import SwiftUI

struct RootView: View {
    @EnvironmentObject var store: LibraryStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = 0
    @State private var playing: PlayRequest?
    @State private var playingURL: URL?
    @State private var preparing = false
    @State private var prepareError: String?
    @AppStorage("evp.askedPermission") private var askedPermission = false
    @AppStorage("evp.appLanguage") private var appLanguage = "en"
    @AppStorage("evp.appearanceTheme") private var appearanceTheme = EVPAppearanceTheme.liquidGlassDark.rawValue

    private var needsPermissionPrompt: Bool {
        !askedPermission && store.authorization == .notDetermined
    }

    var body: some View {
        ZStack {
            background
            NavigationStack {
                ZStack {
                    Group {
                        switch tab {
                        case 0: LibraryView(playing: $playing)
                        case 1: FoldersView()
                        case 2: FavoritesView(playing: $playing)
                        default: SettingsView()
                        }
                    }
                    .id(tab)
                    .transition(.opacity.combined(with: .scale(scale: 0.99)))
                    VStack {
                        Spacer()
                        tabBar
                    }
                }
                .navigationDestination(for: VideoFolder.self) { folder in
                    FolderDetailView(folder: folder, playing: $playing)
                        .background(background)
                }
                .toolbar(.hidden, for: .navigationBar)
            }
            if needsPermissionPrompt {
                permissionDialog
            }
            if preparing {
                VStack(spacing: 12) {
                    ProgressView().tint(EVPTheme.orangeLight)
                    Text("Preparing video…").foregroundStyle(.white).font(.subheadline.bold())
                }
                .padding(24)
                .liquidGlass(cornerRadius: EVPMetrics.cardRadius)
            }
        }
        .preferredColorScheme(.dark)
        .task {
            if store.authorization == .authorized || store.authorization == .limited {
                askedPermission = true
                await store.reload()
            } else if askedPermission {
                await store.reload()
            }
        }
        .onOpenURL { url in
            // Video opened from Files / browser download: copy it into
            // the Library (so it stays) and play it in EVP.
            Task {
                if let item = await store.handleOpenedFile(url) {
                    tab = 0
                    // Queue = whole library if it is in there yet,
                    // else just this video (prev/next disabled).
                    let queue = store.videos.contains { $0.id == item.id }
                        ? store.videos : [item]
                    playing = PlayRequest(item: item, queue: queue)
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await store.reload() } }
        }
        .onChange(of: tab) { _, _ in
            // Covers programmatic tab changes too (onOpenURL).
            evpDismissKeyboard()
        }
        .onChange(of: playing) { _, request in
            guard let request else { return }
            evpDismissKeyboard()
            Task { await prepare(request) }
        }
        .fullScreenCover(item: Binding(
            get: { playingURL.map { PlayableVideo(request: playing!, url: $0) } },
            set: { if $0 == nil { playingURL = nil; playing = nil } }
        )) { playable in
            PlayerView(item: playable.request.item, url: playable.url,
                       queue: playable.request.queue,
                       resumeAt: store.resumePosition(for: playable.request.item))
                .environmentObject(store)
        }
        .alert("Could not open video", isPresented: Binding(
            get: { prepareError != nil }, set: { if !$0 { prepareError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(prepareError ?? "")
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.errorMessage ?? "")
        }
    }

    private func prepare(_ request: PlayRequest) async {
        preparing = true
        defer { preparing = false }
        do {
            playingURL = try await store.playableURL(for: request.item)
        } catch {
            prepareError = error.localizedDescription
            playing = nil
        }
    }

    private var theme: EVPAppearanceTheme {
        EVPAppearanceTheme(rawValue: appearanceTheme) ?? .liquidGlassDark
    }

    private var background: some View {
        ZStack {
            EVPTheme.background.ignoresSafeArea()
            RadialGradient(colors: [theme.glowA.opacity(theme.glowOpacity), .clear],
                           center: .topTrailing, startRadius: 40, endRadius: 420)
                .ignoresSafeArea()
            RadialGradient(colors: [theme.glowB.opacity(theme.glowOpacity * 0.8), .clear],
                           center: .bottomLeading, startRadius: 40, endRadius: 460)
                .ignoresSafeArea()
        }
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            tabButton(0, icon: "video-camera", label: tr("Library", appLanguage))
            tabButton(1, icon: "folder", label: tr("Folders", appLanguage))
            tabButton(2, icon: "heart", label: tr("Favorites", appLanguage))
            tabButton(3, icon: "sun", label: tr("Settings", appLanguage))
        }
        .padding(6)
        .liquidGlass(cornerRadius: 34)
        .padding(.horizontal, 18)
        .padding(.bottom, 10)
    }

    private func tabButton(_ index: Int, icon: String, label: String) -> some View {
        Button {
            // Before the switch, so the search keyboard never carries
            // over and floats above the next tab.
            evpDismissKeyboard()
            withAnimation(EVPAnimation.spring) { tab = index }
        } label: {
            VStack(spacing: 3) {
                PhIcon(name: icon, size: 24)
                Text(label).font(.caption2.bold())
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(tab == index ? .white : .white.opacity(0.55))
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background {
                if tab == index {
                    Capsule().fill(EVPTheme.orange.gradient)
                        .shadow(color: EVPTheme.orange.opacity(0.5), radius: 10, y: 4)
                }
            }
        }
        .buttonStyle(GlassPressStyle())
        .elasticDrag(maxOffset: 8, stretch: 0.03)
    }

    /// Small native-style first-open dialog: just Allow / Don't Allow.
    private var permissionDialog: some View {
        ZStack {
            Color.black.opacity(0.25).ignoresSafeArea()
            VStack(spacing: 0) {
                Image("BucketLogo").renderingMode(.original).resizable().scaledToFit()
                    .frame(width: 54, height: 54)
                    .padding(.top, 22)
                Text("EVP Media Would Like to Access Your Videos")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 22)
                    .padding(.top, 12)
                Text("Choose Allow Full Access and every video in your gallery appears in the Library automatically. Your videos stay on your iPhone.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.65))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 22)
                    .padding(.top, 6)
                    .padding(.bottom, 20)
                Divider().overlay(.black.opacity(0.18))
                HStack(spacing: 0) {
                    Button("Don't Allow") {
                        askedPermission = true
                        Task { await store.reload() }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .foregroundStyle(.white.opacity(0.85))
                    Divider().frame(height: 48).overlay(.black.opacity(0.18))
                    Button("Allow") {
                        askedPermission = true
                        Task { await store.requestAccess() }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .font(.body.bold())
                    .foregroundStyle(EVPTheme.orangeLight)
                }
            }
            .frame(width: 290)
            .liquidGlass(cornerRadius: 28)
        }
    }
}

struct PlayableVideo: Identifiable {
    let request: PlayRequest
    let url: URL
    var id: String { request.item.id + url.path }
}
