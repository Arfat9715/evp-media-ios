import SwiftUI

/// Loop / repeat mode for the player queue. Persisted as the
/// default in Settings and cycled from the player's three-dot menu.
enum LoopMode: String, CaseIterable {
    case off, one, all

    var label: String {
        switch self {
        case .off: return "Loop Off"
        case .one: return "Repeat One"
        case .all: return "Repeat All"
        }
    }

    var next: LoopMode {
        switch self {
        case .off: return .one
        case .one: return .all
        case .all: return .off
        }
    }
}

/// Subtitle text colours offered in the CC sheet and Settings.
/// `vlcValue` is the decimal RGB integer libVLC's freetype
/// renderer expects for `:freetype-color=`.
struct SubtitleColorOption: Identifiable {
    let id: String          // persisted key, e.g. "yellow"
    let name: String
    let color: Color
    let vlcValue: Int

    static let all: [SubtitleColorOption] = [
        SubtitleColorOption(id: "white", name: "White",
                            color: .white, vlcValue: 0xFFFFFF),
        SubtitleColorOption(id: "yellow", name: "Yellow",
                            color: Color(red: 1, green: 0.85, blue: 0.1),
                            vlcValue: 0xFFD91A),
        SubtitleColorOption(id: "orange", name: "Orange",
                            color: Color(red: 1.0, green: 0.65, blue: 0.22), vlcValue: 0xFFA638),
        SubtitleColorOption(id: "green", name: "Green",
                            color: Color(red: 0.35, green: 1, blue: 0.45),
                            vlcValue: 0x59FF73),
        SubtitleColorOption(id: "cyan", name: "Cyan",
                            color: Color(red: 0.35, green: 0.9, blue: 1),
                            vlcValue: 0x59E6FF),
        SubtitleColorOption(id: "pink", name: "Pink",
                            color: Color(red: 1, green: 0.55, blue: 0.8),
                            vlcValue: 0xFF8CCC),
    ]

    static func option(for id: String) -> SubtitleColorOption {
        all.first { $0.id == id } ?? all[0]
    }
}

/// App interface language. English is the default; বাংলা
/// translates the main interface (tabs, library, settings and
/// player menus). Video titles and track names stay as they are.
enum AppLanguage: String, CaseIterable {
    case english = "en"
    case bangla = "bn"

    var displayName: String {
        switch self {
        case .english: return "English"
        case .bangla: return "বাংলা"
        }
    }
}

/// Tiny built-in translation table for the main interface strings.
/// Unknown keys fall back to the English text itself, so nothing
/// can ever render blank.
func tr(_ english: String, _ language: String) -> String {
    guard language == AppLanguage.bangla.rawValue else { return english }
    return banglaStrings[english] ?? english
}

private let banglaStrings: [String: String] = [
    // Tabs
    "Library": "লাইব্রেরি",
    "Folders": "ফোল্ডার",
    "Favorites": "পছন্দের",
    "Settings": "সেটিংস",
    // Library
    "Continue Watching": "দেখা চালিয়ে যান",
    "All Videos": "সব ভিডিও",
    "Newest": "নতুন আগে",
    "Name": "নাম",
    "Search videos, folders…": "ভিডিও, ফোল্ডার খুঁজুন…",
    "Camera Roll": "ক্যামেরা রোল",
    "Downloads": "ডাউনলোড",
    "Playlist": "প্লেলিস্ট",
    "History": "ইতিহাস",
    "Add to Favorites": "পছন্দে যোগ করুন",
    "Remove from Favorites": "পছন্দ থেকে সরান",
    "Add to Playlist": "প্লেলিস্টে যোগ করুন",
    "Remove from Playlist": "প্লেলিস্ট থেকে সরান",
    "Remove from History": "ইতিহাস থেকে সরান",
    "Import Videos": "ভিডিও যোগ করুন",
    "Add Folder (e.g. Downloads)": "ফোল্ডার যোগ করুন (যেমন ডাউনলোড)",
    // Settings
    "Playback": "প্লেব্যাক",
    "Subtitles": "সাবটাইটেল",
    "Audio": "অডিও",
    "Gestures": "জেসচার",
    "Appearance": "চেহারা",
    "Language": "ভাষা",
    "Downloads & Storage": "ডাউনলোড ও স্টোরেজ",
    "About EVP Media": "EVP Media সম্পর্কে",
    "Remember Position": "অবস্থান মনে রাখুন",
    "Skip Step": "স্কিপের ধাপ",
    "Subtitles On by Default": "সাবটাইটেল ডিফল্টে চালু",
    "Subtitle Size": "সাবটাইটেলের আকার",
    "Subtitle Color": "সাবটাইটেলের রং",
    "Loop": "লুপ",
    "Loop Off": "লুপ বন্ধ",
    "Repeat One": "একটি আবার",
    "Repeat All": "সব আবার",
    "Background Audio": "ব্যাকগ্রাউন্ড অডিও",
    "Preferred Audio Language": "পছন্দের অডিও ভাষা",
    // Player
    "Video Info": "ভিডিওর তথ্য",
    "Save Screenshot": "স্ক্রিনশট রাখুন",
    "Share": "শেয়ার",
    "Equalizer": "ইকুয়ালাইজার",
    "Sleep Timer": "স্লিপ টাইমার",
    "A-B Repeat": "A-B রিপিট",
    "Audio Track": "অডিও ট্র্যাক",
    "Playback Speed": "প্লেব্যাক গতি",
    "Off": "বন্ধ",
    "On": "চালু",
]
