<div align="center">

<img src="docs/logo.png" alt="EVP Media bucket logo" width="150" />

# EVP Media for iPhone

### Every Video Player Media

**A free, open-source video player for iPhone — made so nobody is left out.**

Play every format on your iPhone, including the ones the built-in player
cannot open. A beautiful Liquid Glass interface, dual-audio and subtitle
control, gestures, and a library that finds all your videos automatically.

<br />

[![Platform](https://img.shields.io/badge/platform-iPhone%20%7C%20iOS%2017%2B-000000?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/Arfat9715/evp-media-ios)
[![SwiftUI](https://img.shields.io/badge/SwiftUI-Liquid%20Glass-F05138?style=for-the-badge&logo=swift&logoColor=white)](#design)
[![Engine](https://img.shields.io/badge/engine-MobileVLCKit%20(libVLC)-FF7900?style=for-the-badge)](#credits--licences)
[![Licence](https://img.shields.io/badge/licence-GPL--3.0-blue?style=for-the-badge)](LICENSE)
[![Free](https://img.shields.io/badge/free-forever-brightgreen?style=for-the-badge)](#privacy)

[Features](#features) ·
[Design](#design) ·
[Install](#install) ·
[Build from source](#build-from-source) ·
[Privacy](#privacy) ·
[Credits & licences](#credits--licences)
[Main EVP Media repository](https://github.com/Arfat9715/evp-media) | [EVP Media for Android](https://github.com/Arfat9715/evp-media-android)
<br />

<img src="docs/demo.gif" alt="EVP Media for iPhone animated demo — Liquid Glass video library and player" width="720" />

</div>

---

## Why EVP Media?

Many phones can record and download videos they then cannot play. A movie
arrives as an **MKV** with two audio tracks, a download lands outside the
Photos library, subtitles are in a separate file — and the default player
simply gives up.

**EVP Media (Every Video Player Media)** is a free player for everyone,
inspired by VLC, built around one idea: *research the real problems people
have with video players, and solve those.* No ads, no account, no tracking,
no paid “pro” unlock. The iPhone version lives in this repository; the main
EVP Media project for Windows, macOS, Linux and Android is at
[Arfat9715/evp-media](https://github.com/Arfat9715/evp-media), with its
website at [evp-media.pages.dev](https://evp-media.pages.dev/).

> **Status:** in active development. The design below is approved and the
> app is being built and tested. It is not on the App Store yet — see
> [Install](#install) for how to run it today.

## Design

EVP Media for iPhone is designed in Apple's **Liquid Glass** style
(iOS 26 look): translucent, blurred glass bars floating over your video,
soft springy button animations, and controls that stay small so the video
itself is never spoiled. Portrait and landscape videos adapt automatically,
and in landscape the controls sit over the full-screen video with visible
blur — the picture never shrinks to make room for buttons.

Every icon is a real [Phosphor Icons](https://phosphoricons.com) **Fill**
icon — no emoji, no text-only buttons.

The pictures below are the approved **design mockups** the app is built to
match. They are design images, not photographs of a running build; real
screenshots will replace them as testing finishes.

<div align="center">

| First open — one permission | Video library |
| :---: | :---: |
| <img src="docs/screenshots/permission.png" alt="Design mockup: first-open permission dialog asking for full access to the video library" width="270" /> | <img src="docs/screenshots/library.png" alt="Design mockup: EVP Media video library with folders and thumbnails" width="270" /> |
| *Ask once, then every video just appears* | *All your videos, folder by folder* |

| Settings |
| :---: |
| <img src="docs/screenshots/settings.png" alt="Design mockup: EVP Media settings with language, subtitle and playback options" width="270" /> |
| *Language, subtitles and playback — your way* |

<img src="docs/screenshots/player.png" alt="Design mockup: EVP Media landscape player with glass controls over the video" width="720" />

*The landscape player: glass controls over full-screen video, nothing in the way.*

</div>

## Features

### 📚 Your whole library, automatically

- **One permission, once.** On first open, EVP Media asks for full access
  to your video library a single time. After that, every video on your
  iPhone appears by itself — no hunting for files one by one.
- **Folder-wise library** with thumbnails, so camera videos, downloads and
  received clips stay organised the way they already are on your phone.
- **Downloads included.** Videos saved by your browser or other apps,
  outside the Photos library, show up too — and you can **link extra
  folders** so their videos join the library permanently.
- **Continue watching** — pick up exactly where you stopped.
- **Favourites, history and playlists** for the videos you come back to.
- **Search** your library by name.

### ▶️ A player that plays everything

Powered by the **MobileVLCKit (libVLC)** engine from VideoLAN — the same
family of engine behind VLC — EVP Media opens the formats other iPhone
players refuse:

| Format | | Format | | Format | |
| --- | :---: | --- | :---: | --- | :---: |
| MKV | ✅ | MP4 / M4V | ✅ | MOV | ✅ |
| AVI | ✅ | WebM | ✅ | WMV | ✅ |
| FLV | ✅ | TS / M2TS | ✅ | MPG / MPEG | ✅ |
| 3GP | ✅ | MP3 / audio files | ✅ | …and many more | ✅ |

- **Previous / next video** buttons right beside play/pause — move through
  a folder or playlist without going back to the library.
- **Fit and Fill** — watch with the whole picture visible, or fill the
  screen edge to edge. Both buttons live beside the timeline.
- **Lock** the controls so a stray touch cannot pause your movie, and
  **Rotate** to flip orientation with one tap.
- **Background audio** — keep listening with the screen off or while using
  another app, with lock-screen controls.
- **Screenshot & share** — grab the current frame to Photos, or share the
  video, straight from the player.

### 👆 Gestures, the iPhone way

| Gesture | What it does |
| --- | --- |
| Double-tap left / right side | Skip back / forward 10 seconds |
| Swipe left / right on the video | Seek, with a preview of where you will land |
| Swipe up / down on the right side | Volume |
| Swipe up / down on the left side | Brightness |
| Drag the timeline | It thickens under your finger, with a **thumbnail filmstrip** above it showing exactly where you are scrubbing |

### 🔊 Audio & subtitles — the important things, done properly

- **Dual / multiple audio tracks:** if a movie carries two or more
  languages, switch between them in one tap. This is a headline feature,
  not an afterthought.
- **Subtitles:** embedded tracks and external subtitle files, selectable
  from the CC button.
- **Subtitle size, colour and delay** — make captions readable for your
  eyes and line them up with the dialogue.
- **Equalizer** for shaping the sound to your headphones or speaker.
- **Playback speed** control, from slow study to fast review.

### ⋯ The three-dot menu

Everything else lives one tap away, in an iPhone-style animated menu:
video **info**, **screenshot**, **share**, **playlist**, **equalizer**,
**loop** (including **A–B repeat** for practising one scene), and a
**sleep timer** that stops playback after you fall asleep.

### 🌍 English & Bangla

The interface speaks **English** by default for everyone, with a
**Bangla (বাংলা)** option in Settings — EVP Media is made in Bangladesh,
for the whole world.

## Install

EVP Media for iPhone is **not on the App Store yet**. Publishing there
requires Apple's developer program at **US$99 per year**, which is a real
cost for a free, no-profit project — so for now the app is distributed as
source code and unsigned builds you can install yourself, free.

**[⬇️ Download v0.03](https://github.com/Arfat9715/evp-media-ios/releases/tag/v0.03)**

### Option 1 — Sideload onto your iPhone (no Mac needed)

1. Download the unsigned device build (`EVP-Device-app-unsigned.zip`) from
   the project's build artifacts / releases when available, and unzip it.
2. Install it with a free sideloading tool such as
   [AltStore](https://altstore.io/) or
   [Sideloadly](https://sideloadly.io/), signing in with your own Apple ID.
3. On the iPhone, trust the developer profile under
   **Settings → General → VPN & Device Management**.

> ⚠️ **The 7-day rule:** apps sideloaded with a free Apple ID stop opening
> after **7 days** and must be re-installed/refreshed with the same tool.
> That is an Apple restriction on free accounts, not an EVP Media limit.
> Your videos and settings are not deleted when this happens.

### Option 2 — Run it in the iOS Simulator

Download the simulator build (`EVP-Simulator-app.zip`) on a Mac, unzip it,
and drag **EVP Media.app** onto a running iOS Simulator window — or build
from source below.

### Option 3 — Build it yourself

See [Build from source](#build-from-source). Building with your own Apple
ID in Xcode installs straight onto your iPhone.

## Build from source

You need a **Mac with Xcode** for a local build. The project is generated
with [XcodeGen](https://github.com/yonaskolb/XcodeGen) and pulls the
MobileVLCKit engine with [CocoaPods](https://cocoapods.org/):

```sh
git clone https://github.com/Arfat9715/evp-media-ios.git
cd evp-media-ios

brew install xcodegen        # once, if you don't have it
./scripts/generate-icons.sh  # app icon + bucket logo from logo.png
xcodegen generate            # creates EVP.xcodeproj from project.yml
pod install                  # fetches MobileVLCKit (libVLC)
open EVP.xcworkspace         # always open the workspace, not the project
```

Then choose a simulator or your iPhone in Xcode and press **Run**.
Deployment target is **iOS 17.0**; the interface is styled after iOS 26
Liquid Glass. No code signing is needed for the simulator; for a real
device, select your own team under *Signing & Capabilities* (a free Apple
ID works, with the 7-day limit above).

### Cloud builds with Codemagic

No Mac? This repository ships a [`codemagic.yaml`](codemagic.yaml) for
[Codemagic](https://codemagic.io/), which builds on a cloud Mac:

- **iOS Simulator** build (unsigned) → `EVP-Simulator-app.zip`
- **Real iPhone (arm64)** build (unsigned) → `EVP-Device-app-unsigned.zip`,
  ready for sideloading as described above

Connect the repository in Codemagic and start the **EVP Media iOS Build**
workflow; the zipped apps and build logs appear as artifacts when it
finishes.

## Privacy

EVP Media is built to be trusted:

- **No tracking, no analytics, no ads, no account.** Nothing about you or
  your videos leaves your iPhone.
- The **full-access permission** is asked **once**, for one reason: so all
  your videos appear in the library automatically instead of you picking
  them one at a time. Your videos stay on your device; EVP Media only
  reads them to play them.
- Screenshots you take in the player are saved to your Photos only when
  you tap the button.

## Project structure

```text
EVP/
├── EVPApp.swift            App entry point
├── Design/                 Liquid Glass design system
├── Models/                 Library, video items, playback settings
├── Player/                 MobileVLCKit playback controller
├── Views/                  Library, player, settings, root
└── Assets.xcassets/        Bucket logo + Phosphor Fill icons
docs/                       Logo and design mockups used in this README
scripts/generate-icons.sh   Generates app icon + logo from logo.png
project.yml                 XcodeGen project definition
Podfile                     MobileVLCKit dependency
codemagic.yaml              Cloud build (simulator + device)
```

## ❤️ Help publish EVP Media — donate

EVP Media is **completely free and open source (GPL-3.0)**, with no ads
and no income. To publish it on the **App Store** and the **Play Store**
— so everyone can install it easily, with one tap — we need donations
for the store fees:

- **Apple App Store:** US$99 **every year**
- **Google Play Store:** US$25 **once**

Please donate if you can. Every contribution helps bring EVP Media to
everyone.

**[Donate on Patreon →](https://www.patreon.com/c/MohammadArafat)**
(patreon.com/c/MohammadArafat)

**[Donate with crypto →](https://nowpayments.io/donation/evpmedia)**
(300+ cryptocurrencies via NOWPayments)

## Contributing & testing

EVP Media improves gradually, with help from the community — like Linux.
If you have an iPhone, **free testing is the most valuable help**: install
a build, play your real videos (especially MKV files with dual audio and
subtitles), and report what breaks. Developers are welcome to open issues
and pull requests; please keep the design language — Liquid Glass,
Phosphor Fill icons, small controls, video first.

## Credits & licences

**EVP Media for iPhone** is free software under the
**GNU General Public License v3.0 (GPL-3.0)** — see [`LICENSE`](LICENSE).

Copyright © 2026 **Mohammad Arafat**.

This iPhone app is a separate repository from the main
[EVP Media](https://github.com/Arfat9715/evp-media) project, which is also
GPL-3.0 under Mohammad Arafat's copyright. The orange-and-white striped
**bucket logo** is Mohammad Arafat's own.

| Component | Author | Licence |
| --- | --- | --- |
| EVP Media for iPhone (this app) | Mohammad Arafat | [GPL-3.0](LICENSE) |
| [MobileVLCKit](https://code.videolan.org/videolan/VLCKit) (libVLC playback engine) | VideoLAN and the VLC authors | LGPL-2.1-or-later |
| [Phosphor Icons](https://phosphoricons.com) (Fill) | Phosphor Icons | [MIT](LICENSE-Phosphor.txt) |

MobileVLCKit is used **unmodified**, as a dynamic framework via CocoaPods,
so it can be replaced with another build of the same library as the LGPL
allows. Its source code is available from VideoLAN at
<https://code.videolan.org/videolan/VLCKit>. Credit is also shown inside
the app under **Settings → About EVP Media**, and full details are in
[`CREDITS.md`](CREDITS.md).

Built with the help of Muse (পিপ).

---

<div align="center">

<img src="docs/logo.png" alt="EVP Media bucket logo" width="72" />

**EVP Media — Every Video Player Media.**
Free for everyone, forever, so nobody is left out.

[Main project](https://github.com/Arfat9715/evp-media) ·
[Website](https://evp-media.pages.dev/) ·
[iPhone repository](https://github.com/Arfat9715/evp-media-ios)

</div>
