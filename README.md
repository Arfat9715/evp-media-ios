# EVP Media for iPhone

**Every Video Player Media** — a free, open-source video player by
Mohammad Arafat, made so nobody is left out.

Liquid Glass (iOS 26 style) SwiftUI interface on the **MobileVLCKit
(libVLC)** engine by VideoLAN: every format including MKV, dual-audio
track selection, embedded + external subtitles, gestures (swipe to
seek, side swipes for volume/brightness, double-tap to skip), lock,
rotate, continue watching, favorites, playlist.

## Building

This project uses [XcodeGen](https://github.com/yonaskolb/XcodeGen) and
CocoaPods (for MobileVLCKit):

```sh
brew install xcodegen
./scripts/generate-icons.sh   # app icon + logo (fetches bucket logo if needed)
xcodegen generate
pod install
open EVP.xcworkspace
```

Or push to GitHub — `.github/workflows/ios.yml` builds on a free macOS
runner for both the iOS Simulator and a real iPhone (arm64, unsigned)
and uploads the `.app` bundles. The unsigned device build can be
sideloaded onto a real iPhone (e.g. AltStore / Sideloadly).

## Licence

**EVP Media for iPhone is free software under the GNU General Public
License v3.0 (GPL-3.0)** — see [`LICENSE`](LICENSE). Copyright © 2026
Mohammad Arafat. (This iOS app is a separate repository from the main
EVP Media, which is also GPL-3.0 under Mohammad Arafat's copyright.)

The playback engine is [MobileVLCKit](https://code.videolan.org/videolan/VLCKit)
(libVLC) by VideoLAN and the VLC authors, used unmodified under
**LGPL-2.1-or-later**. Its source code is available from VideoLAN at
https://code.videolan.org/videolan/VLCKit. Credit is also shown in the
app under Settings → About EVP Media.

Icons: [Phosphor Icons](https://phosphoricons.com) (Fill), MIT — see
`CREDITS.md` and `LICENSE-Phosphor.txt`.

Built with the help of Muse (পিপ).
