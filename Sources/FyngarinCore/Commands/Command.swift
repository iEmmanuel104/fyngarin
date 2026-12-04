import Foundation

/// A gesture the user can bind to an action.
public enum GestureTrigger: String, Codable, CaseIterable, CodingKeyRepresentable, Sendable {
    case pinchTap
    case pinchHold
    case swipeLeft, swipeRight, swipeUp, swipeDown
    case fistHold
    case palmHold

    public var label: String {
        switch self {
        case .pinchTap: return "Pinch & release"
        case .pinchHold: return "Pinch & hold"
        case .swipeLeft: return "Swipe left (open hand)"
        case .swipeRight: return "Swipe right (open hand)"
        case .swipeUp: return "Swipe up (open hand)"
        case .swipeDown: return "Swipe down (open hand)"
        case .fistHold: return "Hold a fist"
        case .palmHold: return "Hold an open palm still"
        }
    }

    public var isSwipe: Bool { [.swipeLeft, .swipeRight, .swipeUp, .swipeDown].contains(self) }
}

public enum MouseButton: String, Codable, Sendable { case left, right }

/// A keyboard shortcut. `keyCode` is a macOS virtual key code (kVK_*).
public struct KeyCombo: Codable, Equatable, Hashable, Sendable {
    public var keyCode: UInt16
    public var command = false
    public var option = false
    public var control = false
    public var shift = false
    /// Human label for the key itself ("→", "=", "F11").
    public var keyLabel: String

    public init(keyCode: UInt16, keyLabel: String, command: Bool = false, option: Bool = false, control: Bool = false, shift: Bool = false)
    {
        self.keyCode = keyCode
        self.keyLabel = keyLabel
        self.command = command
        self.option = option
        self.control = control
        self.shift = shift
    }

    public var display: String {
        (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "") + keyLabel
    }

    // Common keys (kVK_* values).
    public static let rightArrow = KeyCombo(keyCode: 0x7C, keyLabel: "→")
    public static let leftArrow = KeyCombo(keyCode: 0x7B, keyLabel: "←")
    public static let upArrow = KeyCombo(keyCode: 0x7E, keyLabel: "↑")
    public static let downArrow = KeyCombo(keyCode: 0x7D, keyLabel: "↓")
    public static let space = KeyCombo(keyCode: 0x31, keyLabel: "Space")
    public static let escape = KeyCombo(keyCode: 0x35, keyLabel: "Esc")
    public static let returnKey = KeyCombo(keyCode: 0x24, keyLabel: "↩")
    public static let tab = KeyCombo(keyCode: 0x30, keyLabel: "⇥")
    public static let pageUp = KeyCombo(keyCode: 0x74, keyLabel: "Page Up")
    public static let pageDown = KeyCombo(keyCode: 0x79, keyLabel: "Page Down")
    public static let zoomIn = KeyCombo(keyCode: 0x18, keyLabel: "=", command: true)
    public static let zoomOut = KeyCombo(keyCode: 0x1B, keyLabel: "-", command: true)
    public static let missionControl = KeyCombo(keyCode: 0x7E, keyLabel: "↑", control: true)
    public static let appExpose = KeyCombo(keyCode: 0x7D, keyLabel: "↓", control: true)
    public static let spaceLeft = KeyCombo(keyCode: 0x7B, keyLabel: "←", control: true)
    public static let spaceRight = KeyCombo(keyCode: 0x7C, keyLabel: "→", control: true)
    public static let showDesktop = KeyCombo(keyCode: 0x67, keyLabel: "F11")
    public static let appSwitcherNext = KeyCombo(keyCode: 0x30, keyLabel: "⇥", command: true)
    public static let closeWindow = KeyCombo(keyCode: 0x0D, keyLabel: "W", command: true)
}

/// System-level actions.
public enum SystemAction: String, Codable, CaseIterable, Sendable {
    case missionControl, appExpose, showDesktop, spaceLeft, spaceRight
    case playPause, nextTrack, previousTrack, volumeUp, volumeDown, mute
    case zoomIn, zoomOut

    public var label: String {
        switch self {
        case .missionControl: return "Mission Control"
        case .appExpose: return "App windows (Exposé)"
        case .showDesktop: return "Show desktop"
        case .spaceLeft: return "Previous desktop"
        case .spaceRight: return "Next desktop"
        case .playPause: return "Play / pause"
        case .nextTrack: return "Next track"
        case .previousTrack: return "Previous track"
        case .volumeUp: return "Volume up"
        case .volumeDown: return "Volume down"
        case .mute: return "Mute"
        case .zoomIn: return "Zoom in (⌘=)"
        case .zoomOut: return "Zoom out (⌘-)"
        }
    }

    /// Keyboard equivalent, when the action is a standard macOS shortcut.
    public var keyCombo: KeyCombo? {
        switch self {
        case .missionControl: return .missionControl
        case .appExpose: return .appExpose
        case .showDesktop: return .showDesktop
        case .spaceLeft: return .spaceLeft
        case .spaceRight: return .spaceRight
        case .zoomIn: return .zoomIn
        case .zoomOut: return .zoomOut
        default: return nil
        }
    }
}

/// Fyngarin's own actions.
public enum AppAction: String, Codable, CaseIterable, Sendable {
    case togglePause, pause, resume, calibrate, listen, showSettings

    public var label: String {
        switch self {
        case .togglePause: return "Pause / resume Fyngarin"
        case .pause: return "Pause Fyngarin"
        case .resume: return "Resume Fyngarin"
        case .calibrate: return "Calibrate"
        case .listen: return "Listen for a voice command"
        case .showSettings: return "Open Fyngarin settings"
        }
    }
}

/// The single vocabulary shared by gestures, voice, the assistant and external callers
/// ("everything is a command"). Pointer positions are normalized to the target display.
public enum Command: Codable, Equatable, Sendable {
    case none
    /// Click at the current pointer position.
    case click(button: MouseButton, count: Int)
    case keyShortcut(KeyCombo)
    case typeText(String)
    case openApp(String)
    case openURL(String)
    case system(SystemAction)
    case runShortcut(String)
    case app(AppAction)
    case speak(String)

    /// True for an app name ("Safari") or bundle ID, false for a file path. Voice and the assistant may only
    /// open apps by name; a path (which could point anywhere on disk) is accepted only from the user's own bindings.
    public static func isAppName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return !trimmed.isEmpty && !trimmed.contains("/") && !trimmed.hasPrefix("~") && !trimmed.contains(":")
    }

    // Pointer stream produced by the router (not user-bindable).
    case pointerMove(Point2)
    case pointerDown(Point2)
    case pointerDrag(Point2)
    case pointerUp(Point2)
    case pointerClick(Point2, button: MouseButton, count: Int)
    case scroll(dx: Double, dy: Double, phase: ScrollPhase?, momentum: MomentumPhase?)
    /// The engine's own pause state changed (release any held button).
    case pauseChanged(Bool)

    public var label: String {
        switch self {
        case .none: return "Nothing"
        case .click(let button, let count):
            if button == .right { return "Right-click" }
            return count >= 2 ? "Double-click" : "Click"
        case .keyShortcut(let combo): return "Press \(combo.display)"
        case .typeText(let text): return "Type “\(text)”"
        case .openApp(let name): return "Open \(name)"
        case .openURL(let url): return "Open \(url)"
        case .system(let action): return action.label
        case .runShortcut(let name): return "Run shortcut “\(name)”"
        case .app(let action): return action.label
        case .speak(let text): return "Say “\(text)”"
        case .pointerMove: return "Move pointer"
        case .pointerDown: return "Press"
        case .pointerDrag: return "Drag"
        case .pointerUp: return "Release"
        case .pointerClick(_, let button, let count): return Command.click(button: button, count: count).label
        case .scroll: return "Scroll"
        case .pauseChanged(let paused): return paused ? "Paused" : "Resumed"
        }
    }

    /// Commands that change things outside Fyngarin in ways that are hard to undo; the assistant asks first.
    public var isRisky: Bool {
        switch self {
        case .typeText, .runShortcut: return true
        case .keyShortcut(let combo): return combo.command && [0x0C, 0x0D, 0x33].contains(combo.keyCode)  // ⌘Q, ⌘W, ⌘⌫
        default: return false
        }
    }
}
