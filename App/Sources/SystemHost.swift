import AVFoundation
import AppKit
import FyngarinCore

/// Performs commands that need AppKit: media keys, launching apps and URLs, Shortcuts, speech.
final class SystemHost {
    private let synthesizer = AVSpeechSynthesizer()

    static func isMediaKey(_ action: SystemAction) -> Bool {
        [.playPause, .nextTrack, .previousTrack, .volumeUp, .volumeDown, .mute].contains(action)
    }

    /// Media keys via NX system-defined events (same path as the keyboard's media keys).
    func mediaKey(_ action: SystemAction) -> Bool {
        let key: Int32
        switch action {
        case .playPause: key = 16  // NX_KEYTYPE_PLAY
        case .nextTrack: key = 17  // NX_KEYTYPE_NEXT
        case .previousTrack: key = 18  // NX_KEYTYPE_PREVIOUS
        case .volumeUp: key = 0  // NX_KEYTYPE_SOUND_UP
        case .volumeDown: key = 1  // NX_KEYTYPE_SOUND_DOWN
        case .mute: key = 7  // NX_KEYTYPE_MUTE
        default: return false
        }
        for down in [true, false] {
            let flags: UInt = down ? 0xA00 : 0xB00
            let data1 = Int((key << 16) | (down ? 0xA << 8 : 0xB << 8))
            let event = NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: flags), timestamp: 0,
                windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1)
            let cg = event?.cgEvent
            cg?.setIntegerValueField(.eventSourceUserData, value: EventInjector.signature)
            cg?.post(tap: .cghidEventTap)
        }
        return true
    }

    /// Opens an app by name ("Safari"), bundle ID ("com.apple.Safari") or path.
    func openApp(_ name: String) -> Bool {
        let workspace = NSWorkspace.shared
        var url: URL?
        if name.contains("."), let byID = workspace.urlForApplication(withBundleIdentifier: name) {
            url = byID
        } else if name.hasPrefix("/") {
            url = URL(fileURLWithPath: name)
        } else {
            let wanted = name.lowercased().replacingOccurrences(of: ".app", with: "")
            let dirs = ["/Applications", "/System/Applications", "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]
            outer: for dir in dirs {
                guard let items = try? FileManager.default.contentsOfDirectory(atPath: dir) else { continue }
                for item in items where item.hasSuffix(".app") {
                    if item.dropLast(4).lowercased() == wanted {
                        url = URL(fileURLWithPath: dir).appendingPathComponent(item)
                        break outer
                    }
                }
            }
        }
        guard let url else { return false }
        workspace.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        return true
    }

    func openURL(_ string: String) -> Bool {
        let fixed = string.contains("://") ? string : "https://\(string)"
        guard let url = URL(string: fixed), let scheme = url.scheme, ["http", "https", "mailto"].contains(scheme.lowercased()) else {
            return false
        }
        return NSWorkspace.shared.open(url)
    }

    /// Runs a Shortcuts shortcut by name.
    func runShortcut(_ name: String) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        task.arguments = ["run", name]
        do {
            try task.run()
        } catch {
            Log.commands.error("Shortcut failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func speak(_ text: String) {
        synthesizer.stopSpeaking(at: .immediate)
        synthesizer.speak(AVSpeechUtterance(string: text))
    }

    func stopSpeaking() {
        synthesizer.stopSpeaking(at: .immediate)
    }
}
