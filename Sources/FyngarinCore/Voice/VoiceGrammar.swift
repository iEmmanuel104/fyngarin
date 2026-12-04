import Foundation

/// What a spoken phrase means.
public struct VoiceIntent: Equatable, Sendable {
    public var commands: [Command]
    /// Short spoken/visible confirmation ("Opening Safari").
    public var reply: String

    public init(_ commands: [Command], reply: String) {
        self.commands = commands
        self.reply = reply
    }

    public var needsConfirmation: Bool { commands.contains(where: \.isRisky) }
}

/// Fast, deterministic voice commands handled on-device without a language model.
/// Anything it doesn't recognise goes to the assistant.
public enum VoiceGrammar {
    static let wakePrefixes = ["hey jarvis", "ok jarvis", "jarvis", "hey fyngarin", "fyngarin"]
    static let politeness = ["please", "could you", "can you", "would you", "i want to", "i'd like to", "go ahead and", "now"]

    /// Lowercases, strips punctuation, wake words and filler.
    public static func normalize(_ text: String) -> String {
        var s = text.lowercased()
        s = s.replacingOccurrences(of: "’", with: "'")
        // Drop punctuation, but keep dots inside words ("apple.com").
        let chars = Array(s)
        s = String(
            chars.indices.map { i -> Character in
                let c = chars[i]
                if c == "." {
                    let before = i > 0 && (chars[i - 1].isLetter || chars[i - 1].isNumber)
                    let after = i + 1 < chars.count && (chars[i + 1].isLetter || chars[i + 1].isNumber)
                    return before && after ? c : " "
                }
                return ",!?;:\"".contains(c) ? " " : c
            })
        s = s.split(separator: " ").joined(separator: " ")
        for prefix in wakePrefixes where s.hasPrefix(prefix + " ") || s == prefix {
            s = String(s.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        for filler in politeness {
            s = s.replacingOccurrences(of: filler + " ", with: "")
            if s.hasSuffix(" " + filler) { s = String(s.dropLast(filler.count + 1)) }
        }
        return s.trimmingCharacters(in: .whitespaces)
    }

    private static let fixed: [String: VoiceIntent] = {
        func k(_ combo: KeyCombo) -> [Command] { [.keyShortcut(combo)] }
        func cmd(_ key: Character) -> KeyCombo { KeyComboParser.parse("cmd \(key)")! }
        var table: [String: VoiceIntent] = [:]
        func add(_ phrases: [String], _ intent: VoiceIntent) { phrases.forEach { table[$0] = intent } }

        add(["click", "tap", "left click", "press"], VoiceIntent([.click(button: .left, count: 1)], reply: "Click"))
        add(["double click", "double tap"], VoiceIntent([.click(button: .left, count: 2)], reply: "Double-click"))
        add(["right click", "secondary click", "context menu"], VoiceIntent([.click(button: .right, count: 1)], reply: "Right-click"))
        add(["scroll down"], VoiceIntent([.scroll(dx: 0, dy: -450, phase: nil, momentum: nil)], reply: "Scrolling down"))
        add(["scroll up"], VoiceIntent([.scroll(dx: 0, dy: 450, phase: nil, momentum: nil)], reply: "Scrolling up"))
        add(
            ["scroll down a lot", "scroll way down"],
            VoiceIntent([.scroll(dx: 0, dy: -1400, phase: nil, momentum: nil)], reply: "Scrolling down"))
        add(
            ["scroll up a lot", "scroll way up"], VoiceIntent([.scroll(dx: 0, dy: 1400, phase: nil, momentum: nil)], reply: "Scrolling up"))
        add(["page down", "next page"], VoiceIntent(k(.pageDown), reply: "Page down"))
        add(["page up", "previous page"], VoiceIntent(k(.pageUp), reply: "Page up"))
        add(["go back", "back"], VoiceIntent(k(cmd("[")), reply: "Back"))
        add(["go forward", "forward"], VoiceIntent(k(cmd("]")), reply: "Forward"))
        add(["new tab"], VoiceIntent(k(cmd("t")), reply: "New tab"))
        add(["close tab", "close window"], VoiceIntent(k(.closeWindow), reply: "Closing"))
        add(["copy", "copy that"], VoiceIntent(k(cmd("c")), reply: "Copied"))
        add(["paste", "paste it"], VoiceIntent(k(cmd("v")), reply: "Pasted"))
        add(["cut"], VoiceIntent(k(cmd("x")), reply: "Cut"))
        add(["undo", "undo that"], VoiceIntent(k(cmd("z")), reply: "Undone"))
        add(["redo"], VoiceIntent(k(KeyComboParser.parse("cmd shift z")!), reply: "Redone"))
        add(["select all"], VoiceIntent(k(cmd("a")), reply: "Selected all"))
        add(["save", "save it"], VoiceIntent(k(cmd("s")), reply: "Saved"))
        add(["find", "search this page"], VoiceIntent(k(cmd("f")), reply: "Find"))
        add(["reload", "refresh", "reload page", "refresh page"], VoiceIntent(k(cmd("r")), reply: "Reloading"))
        add(["switch app", "switch apps", "next app"], VoiceIntent(k(.appSwitcherNext), reply: "Switching app"))
        add(["mission control", "show all windows"], VoiceIntent([.system(.missionControl)], reply: "Mission Control"))
        add(["app windows", "show app windows"], VoiceIntent([.system(.appExpose)], reply: "App windows"))
        add(["show desktop"], VoiceIntent([.system(.showDesktop)], reply: "Desktop"))
        add(["next desktop", "next space"], VoiceIntent([.system(.spaceRight)], reply: "Next desktop"))
        add(["previous desktop", "previous space", "last desktop"], VoiceIntent([.system(.spaceLeft)], reply: "Previous desktop"))
        add(
            ["play", "pause music", "play music", "play pause", "resume music", "stop music"],
            VoiceIntent([.system(.playPause)], reply: "Play / pause"))
        add(["next track", "next song", "skip", "skip song"], VoiceIntent([.system(.nextTrack)], reply: "Next track"))
        add(["previous track", "previous song", "last song"], VoiceIntent([.system(.previousTrack)], reply: "Previous track"))
        add(["volume up", "louder", "turn it up"], VoiceIntent([.system(.volumeUp), .system(.volumeUp)], reply: "Louder"))
        add(["volume down", "quieter", "turn it down"], VoiceIntent([.system(.volumeDown), .system(.volumeDown)], reply: "Quieter"))
        add(["mute", "unmute"], VoiceIntent([.system(.mute)], reply: "Mute"))
        add(["zoom in", "make it bigger"], VoiceIntent([.system(.zoomIn)], reply: "Zoom in"))
        add(["zoom out", "make it smaller"], VoiceIntent([.system(.zoomOut)], reply: "Zoom out"))
        add(["pause", "pause tracking", "stop tracking", "pause hands", "stop"], VoiceIntent([.app(.pause)], reply: "Paused"))
        add(["resume", "resume tracking", "start tracking", "unpause"], VoiceIntent([.app(.resume)], reply: "Resumed"))
        add(["calibrate", "recalibrate"], VoiceIntent([.app(.calibrate)], reply: "Calibrating"))
        add(["open settings", "settings", "preferences"], VoiceIntent([.app(.showSettings)], reply: "Settings"))
        return table
    }()

    /// Returns an intent for a recognised command, or nil to hand the phrase to the assistant.
    public static func parse(_ transcript: String) -> VoiceIntent? {
        let s = normalize(transcript)
        guard !s.isEmpty else { return nil }
        if let intent = fixed[s] { return intent }

        // "press <shortcut>" / "hit <key>"
        for verb in ["press ", "hit ", "keyboard shortcut "] where s.hasPrefix(verb) {
            if let combo = KeyComboParser.parse(String(s.dropFirst(verb.count))) {
                return VoiceIntent([.keyShortcut(combo)], reply: "Pressing \(combo.display)")
            }
        }
        // "type <text>"
        for verb in ["type ", "write ", "dictate "] where s.hasPrefix(verb) {
            let text = originalTail(transcript, after: verb.trimmingCharacters(in: .whitespaces))
            guard !text.isEmpty else { return nil }
            return VoiceIntent([.typeText(text)], reply: "Typing")
        }
        // "go to apple.com" / "open apple.com" / "open safari"
        for verb in ["go to ", "open website ", "visit ", "browse to "] where s.hasPrefix(verb) {
            let target = String(s.dropFirst(verb.count)).replacingOccurrences(of: " dot ", with: ".").replacingOccurrences(
                of: " ", with: "")
            if looksLikeDomain(target) { return VoiceIntent([.openURL(target)], reply: "Opening \(target)") }
        }
        for verb in ["open ", "launch ", "start ", "switch to ", "show "] where s.hasPrefix(verb) {
            var target = String(s.dropFirst(verb.count))
            for suffix in [" app", " application"] where target.hasSuffix(suffix) { target = String(target.dropLast(suffix.count)) }
            let compact = target.replacingOccurrences(of: " dot ", with: ".").replacingOccurrences(of: " ", with: "")
            if looksLikeDomain(compact) { return VoiceIntent([.openURL(compact)], reply: "Opening \(compact)") }
            guard Command.isAppName(target), target.split(separator: " ").count <= 4 else { return nil }
            let name = target.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
            return VoiceIntent([.openApp(name)], reply: "Opening \(name)")
        }
        // "run shortcut <name>"
        for verb in ["run shortcut ", "run the shortcut "] where s.hasPrefix(verb) {
            let name = originalTail(transcript, after: verb.trimmingCharacters(in: .whitespaces))
            return name.isEmpty ? nil : VoiceIntent([.runShortcut(name)], reply: "Running \(name)")
        }
        return nil
    }

    static func looksLikeDomain(_ s: String) -> Bool {
        let parts = s.split(separator: ".")
        guard parts.count >= 2, let tld = parts.last, (2...6).contains(tld.count), tld.allSatisfy(\.isLetter) else { return false }
        return parts.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } }
    }

    /// The words after `verb` in the original transcript (keeps the speaker's capitalisation).
    static func originalTail(_ transcript: String, after verb: String) -> String {
        guard let range = transcript.range(of: verb, options: .caseInsensitive) else { return "" }
        return transcript[range.upperBound...].trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
    }
}
