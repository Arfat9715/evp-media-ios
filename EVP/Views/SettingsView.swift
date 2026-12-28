import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var store: LibraryStore
    @AppStorage("evp.rememberPosition") private var rememberPosition = true
    @AppStorage("evp.seekStep") private var seekStep = 10.0
    @AppStorage("evp.subtitlesDefaultOn") private var subtitlesDefaultOn = true
    @AppStorage("evp.subtitleSize") private var subtitleSize = 20.0
    @AppStorage("evp.preferredAudioLanguage") private var preferredAudioLanguage = ""
    @AppStorage("evp.gesturesEnabled") private var gesturesEnabled = true
    @AppStorage("evp.subtitleColor") private var subtitleColor = "white"
    @AppStorage("evp.loopMode") private var loopModeRaw = LoopMode.off.rawValue
    @AppStorage("evp.backgroundAudio") private var backgroundAudio = true
    @AppStorage("evp.appLanguage") private var appLanguage = "en"
    @AppStorage("evp.appearanceTheme") private var appearanceTheme = EVPAppearanceTheme.liquidGlassDark.rawValue
    @FocusState private var audioFieldFocused: Bool
    @State private var confirmClearImported = false
    @State private var confirmClearProgress = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                group {
                    row(icon: "play", tint: EVPTheme.orange, title: tr("Playback", appLanguage),
                        subtitle: "Resume, skip step") { playbackDetail }
                    row(icon: "subtitles", tint: .purple, title: tr("Subtitles", appLanguage),
                        subtitle: subtitlesDefaultOn ? "On by default" : "Off by default") { subtitleDetail }
                    row(icon: "waveform", tint: .blue, title: tr("Audio", appLanguage),
                        subtitle: preferredAudioLanguage.isEmpty ? "Original track" : "Prefer \(preferredAudioLanguage.uppercased())") { audioDetail }
                    row(icon: "hand", tint: .teal, title: tr("Gestures", appLanguage),
                        subtitle: gesturesEnabled ? "Swipe seek, volume, brightness" : "Off") { gestureDetail }
                }
                group {
                    row(icon: "palette", tint: .pink, title: tr("Appearance", appLanguage),
                        subtitle: (EVPAppearanceTheme(rawValue: appearanceTheme) ?? .liquidGlassDark).name) { appearanceDetail }
                    row(icon: "translate", tint: .green, title: tr("Language", appLanguage),
                        subtitle: AppLanguage(rawValue: appLanguage)?.displayName ?? "English") { languageDetail }
                    row(icon: "hard-drives", tint: .gray, title: tr("Downloads & Storage", appLanguage),
                        subtitle: storageText) { storageDetail }
                }
                group {
                    row(icon: "info", tint: EVPTheme.orange, title: tr("About EVP Media", appLanguage),
                        subtitle: "Version 0.03 · Open source") { aboutDetail }
                }
                Text("Playback engine: MobileVLCKit / libVLC by VideoLAN (LGPL-2.1-or-later). Icons: Phosphor (MIT).")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.45))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 128)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("")
        .toolbar(.hidden, for: .navigationBar)
        .onDisappear { evpDismissKeyboard() }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image("BucketLogo").renderingMode(.original).resizable().scaledToFit().frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("Settings", appLanguage)).font(.largeTitle.bold()).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Text("EVP Media · Every Video Player Media")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, 8)
    }

    private var storageText: String {
        let bytes = store.importedBytes()
        let mb = Double(bytes) / 1_048_576
        return mb < 0.1 ? "No imported files" : String(format: "Imported: %.1f MB", mb)
    }

    private func group<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
            .liquidGlass(cornerRadius: EVPMetrics.cardRadius)
    }

    private func row<Destination: View>(icon: String, tint: Color, title: String,
                                        subtitle: String,
                                        @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink {
            detailPage(title: title) { destination() }
        } label: {
            HStack(spacing: 14) {
                PhIcon(name: icon, size: 21)
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(tint.gradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body).foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(subtitle).font(.caption).foregroundStyle(.white.opacity(0.55))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                PhIcon(name: "caret-left", size: 16)
                    .foregroundStyle(.white.opacity(0.4))
                    .rotationEffect(.degrees(180))
                    .fixedSize()
            }
            .padding(.horizontal, 16).padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func detailPage<Content: View>(title: String,
                                           @ViewBuilder content: () -> Content) -> some View {
        ZStack {
            EVPTheme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) { content() }
                    .padding(18)
                    .padding(.bottom, 32)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .onDisappear {
            audioFieldFocused = false
            evpDismissKeyboard()
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { audioFieldFocused = false }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    private func toggleRow(_ title: String, _ subtitle: String, _ value: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle).font(.caption).foregroundStyle(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Toggle("", isOn: value).labelsHidden().tint(EVPTheme.orange)
                .fixedSize()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .liquidGlass(cornerRadius: EVPMetrics.cardRadius)
    }

    // MARK: - Detail pages (every control is wired to real behaviour)

    private var playbackDetail: some View {
        VStack(spacing: 14) {
            toggleRow("Remember Position", "Resume videos where you left off", $rememberPosition)
            VStack(alignment: .leading, spacing: 10) {
                Text("Skip Step").foregroundStyle(.white).bold()
                Picker("Skip Step", selection: $seekStep) {
                    ForEach([5.0, 10.0, 15.0, 30.0], id: \.self) { value in
                        Text("\(Int(value))s").tag(value)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .liquidGlass(cornerRadius: EVPMetrics.cardRadius)
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("Loop", appLanguage)).foregroundStyle(.white).bold()
                Picker(tr("Loop", appLanguage), selection: $loopModeRaw) {
                    ForEach(LoopMode.allCases, id: \.rawValue) { mode in
                        Text(tr(mode.label, appLanguage)).tag(mode.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: .infinity)
                Text("Also in the player's three-dot menu.")
                    .fixedSize(horizontal: false, vertical: true)
                    .font(.caption).foregroundStyle(.white.opacity(0.55))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .liquidGlass(cornerRadius: EVPMetrics.cardRadius)
            toggleRow(tr("Background Audio", appLanguage),
                      "Keep playing when the app is in the background or the screen is locked",
                      $backgroundAudio)
        }
    }

    private var subtitleDetail: some View {
        VStack(spacing: 14) {
            toggleRow("Subtitles On by Default",
                      "Automatically select the first subtitle track", $subtitlesDefaultOn)
            VStack(alignment: .leading, spacing: 10) {
                Text("Subtitle Size · \(Int(subtitleSize))").foregroundStyle(.white).bold()
                Slider(value: $subtitleSize, in: 14...32, step: 1).tint(EVPTheme.orange)
                Text("Applies the next time a video starts, or use Apply Now in the player's CC sheet.")
                    .font(.caption).foregroundStyle(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .liquidGlass(cornerRadius: EVPMetrics.cardRadius)
            VStack(alignment: .leading, spacing: 12) {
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
                        .accessibilityLabel(option.name)
                    }
                    Spacer()
                    Text(SubtitleColorOption.option(for: subtitleColor).name)
                        .foregroundStyle(.white.opacity(0.75)).font(.subheadline.bold())
                        .fixedSize()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .liquidGlass(cornerRadius: EVPMetrics.cardRadius)
        }
    }

    private var audioDetail: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Preferred Audio Language").foregroundStyle(.white).bold()
            Text("When a video has several audio tracks, EVP picks this language automatically. Use a code like en, bn, hi — or leave empty for the original track.")
                .font(.subheadline).foregroundStyle(.white.opacity(0.65))
                .fixedSize(horizontal: false, vertical: true)
            TextField("e.g. en", text: $preferredAudioLanguage)
                .foregroundStyle(.white)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($audioFieldFocused)
                .submitLabel(.done)
                .onSubmit { audioFieldFocused = false }
                .frame(maxWidth: .infinity)
                .padding(14)
                .liquidGlass(cornerRadius: 20)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .liquidGlass(cornerRadius: EVPMetrics.cardRadius)
    }

    private var gestureDetail: some View {
        VStack(spacing: 14) {
            toggleRow("Player Gestures",
                      "Swipe left/right to seek · left side up/down for brightness · right side for volume · double-tap sides to skip",
                      $gesturesEnabled)
        }
    }

    private var appearanceDetail: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Choose a design. It changes the whole app — Library, tab bar, Settings and player controls.")
                .font(.subheadline).foregroundStyle(.white.opacity(0.65))
                .fixedSize(horizontal: false, vertical: true)
            ForEach(EVPAppearanceTheme.allCases) { theme in
                Button {
                    withAnimation(EVPAnimation.spring) {
                        appearanceTheme = theme.rawValue
                    }
                } label: {
                    HStack(spacing: 14) {
                        // Mini preview in the theme's own colours.
                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(theme.background)
                            RadialGradient(colors: [theme.glowA.opacity(0.55), .clear],
                                           center: .topTrailing, startRadius: 2, endRadius: 52)
                            RadialGradient(colors: [theme.glowB.opacity(0.45), .clear],
                                           center: .bottomLeading, startRadius: 2, endRadius: 52)
                            Capsule().fill(.white.opacity(0.16))
                                .overlay(Capsule().strokeBorder(.white.opacity(0.45), lineWidth: 1))
                                .frame(width: 44, height: 16)
                                .offset(y: 10)
                            Circle().fill(theme.accent.gradient)
                                .frame(width: 18, height: 18)
                                .offset(y: -12)
                        }
                        .frame(width: 64, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(.white.opacity(0.18), lineWidth: 1))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(theme.name).foregroundStyle(.white).bold()
                                .fixedSize(horizontal: false, vertical: true)
                            Text(theme.detail).font(.caption)
                                .foregroundStyle(.white.opacity(0.55))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if appearanceTheme == theme.rawValue {
                            PhIcon(name: "check", size: 22)
                                .foregroundStyle(theme.accentLight)
                                .fixedSize()
                        }
                    }
                    .padding(14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(GlassPressStyle())
                .liquidGlass(cornerRadius: EVPMetrics.cardRadius,
                             tint: appearanceTheme == theme.rawValue ? theme.accent : nil)
                .accessibilityLabel(theme.name)
            }
        }
    }

    private var languageDetail: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(AppLanguage.allCases, id: \.rawValue) { language in
                Button {
                    withAnimation(EVPAnimation.spring) {
                        appLanguage = language.rawValue
                    }
                } label: {
                    HStack(spacing: 12) {
                        Text(language.displayName).foregroundStyle(.white)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if appLanguage == language.rawValue {
                            PhIcon(name: "check", size: 20)
                                .foregroundStyle(EVPTheme.orangeLight)
                                .fixedSize()
                        }
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Text("বাংলা translates the main interface. Video titles and track names stay as they are. More languages will be added by the community — EVP Media is open source, translations are welcome.")
                .font(.caption).foregroundStyle(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .liquidGlass(cornerRadius: EVPMetrics.cardRadius)
    }

    private var storageDetail: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                Text("Imported Videos").foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(storageText).foregroundStyle(.white.opacity(0.65))
                    .fixedSize()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .liquidGlass(cornerRadius: EVPMetrics.cardRadius)
            VStack(alignment: .leading, spacing: 10) {
                Text("Linked Folders").foregroundStyle(.white).bold()
                Text("Add your Downloads folder once from the Library + button. New videos downloaded there then appear in the Library automatically — no picking one by one. iOS does not let any app silently read other apps' downloads, so this one-time folder pick is required.")
                    .font(.caption).foregroundStyle(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
                if store.linkedFolderNames.isEmpty {
                    Text("No folder linked yet.").foregroundStyle(.white.opacity(0.65))
                }
                ForEach(store.linkedFolderNames, id: \.self) { name in
                    HStack(spacing: 12) {
                        Text(name).foregroundStyle(.white)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Remove", role: .destructive) {
                            Task { await store.removeLinkedFolder(named: name) }
                        }
                        .fixedSize()
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .liquidGlass(cornerRadius: EVPMetrics.cardRadius)
            Button(role: .destructive) { confirmClearImported = true } label: {
                Text("Delete Imported Videos").frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .liquidGlass(cornerRadius: EVPMetrics.cardRadius)
            Button(role: .destructive) { confirmClearProgress = true } label: {
                Text("Clear Watch History").frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .liquidGlass(cornerRadius: EVPMetrics.cardRadius)
        }
        .confirmationDialog("Delete all imported videos?", isPresented: $confirmClearImported) {
            Button("Delete", role: .destructive) { Task { await store.clearImported() } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Clear watch history?", isPresented: $confirmClearProgress) {
            Button("Clear", role: .destructive) { store.clearProgress() }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var aboutDetail: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image("BucketLogo").renderingMode(.original).resizable().scaledToFit().frame(width: 56, height: 56)
                VStack(alignment: .leading) {
                    Text("EVP Media").font(.title3.bold()).foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Every Video Player Media · Version 0.03")
                        .font(.caption).foregroundStyle(.white.opacity(0.6))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("A free, open-source video player by Mohammad Arafat — made so nobody is left out, on every device.")
                .foregroundStyle(.white.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
            Divider().overlay(.black.opacity(0.18))
            // Donation: EVP is free and open source with no income. The
            // only money asked for is the store publishing fees, so
            // everyone can install it easily from the official stores.
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    PhIcon(name: "heart", size: 20)
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(EVPTheme.orange.gradient,
                                    in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    Text("Help Publish EVP Media")
                        .font(.headline).foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text("EVP Media is completely free and open source (GPL-3.0), with no ads and no income. To publish it on the App Store and the Play Store — so everyone can install it easily — we need donations for the store fees: Apple charges $99 every year, and Google Play charges $25 once. Please donate if you can. Every contribution helps bring EVP Media to everyone.")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                Link(destination: URL(string: "https://www.patreon.com/c/MohammadArafat")!) {
                    HStack(spacing: 8) {
                        PhIcon(name: "heart", size: 18)
                        Text("Donate on Patreon").bold()
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(EVPTheme.orange.gradient,
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Text("patreon.com/c/MohammadArafat")
                    .font(.caption).foregroundStyle(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
                Link(destination: URL(string: "https://nowpayments.io/donation/evpmedia")!) {
                    HStack(spacing: 8) {
                        PhIcon(name: "heart", size: 18)
                        Text("Donate with Crypto").bold()
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(.white.opacity(0.14),
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(EVPTheme.orange.opacity(0.65), lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Text("300+ cryptocurrencies · nowpayments.io/donation/evpmedia")
                    .font(.caption).foregroundStyle(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Divider().overlay(.black.opacity(0.18))
            Text("Credits & Licences").font(.headline).foregroundStyle(.white)
            Text("• Playback engine: MobileVLCKit (libVLC) by VideoLAN and the VLC authors — LGPL-2.1-or-later. Source: code.videolan.org/videolan/VLCKit\n• Icons: Phosphor Icons — MIT.\n• Built with the help of Muse (পিপ).")
                .font(.subheadline).foregroundStyle(.white.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .liquidGlass(cornerRadius: EVPMetrics.cardRadius)
    }
}
