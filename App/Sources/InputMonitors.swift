import AppKit
import Carbon.HIToolbox
import FyngarinCore
import QuartzCore

/// Watches the real keyboard / trackpad so hand control yields while you type or
/// use the trackpad (prevents the cursor fighting you).
final class InputActivityMonitor {
    var keyboardQuietPeriod = 1.5
    var pointerQuietPeriod = 1.0

    private var monitors: [Any] = []
    private let lock = NSLock()
    private var lastKey = -Double.infinity
    private var lastPointer = -Double.infinity

    func start() {
        if let m = NSEvent.addGlobalMonitorForEvents(
            matching: [.keyDown],
            handler: { [weak self] _ in
                self?.mark(key: true)
            })
        {
            monitors.append(m)
        }
        if let m = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .leftMouseDragged, .scrollWheel],
            handler: { [weak self] event in
                // Ignore the events we synthesized ourselves.
                if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == EventInjector.signature { return }
                self?.mark(key: false)
            })
        {
            monitors.append(m)
        }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    private func mark(key: Bool) {
        let now = CACurrentMediaTime()
        lock.lock()
        if key { lastKey = now } else { lastPointer = now }
        lock.unlock()
    }

    func shouldSuppress(now: Double, lastInjection: Double) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if now - lastKey < keyboardQuietPeriod { return true }
        // Belt and braces: an event arriving within 4 ms of our own post is probably ours.
        let isOurs = abs(lastPointer - lastInjection) < 0.004
        return !isOurs && now - lastPointer < pointerQuietPeriod
    }
}

/// Global hotkeys via Carbon (they need no extra permission). One app-wide handler dispatches
/// by hotkey ID, so each shortcut only runs its own action.
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    private var handlerRef: EventHandlerRef?
    private var actions: [UInt32: () -> Void] = [:]
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var nextID: UInt32 = 1

    private init() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ in
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                    MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
                guard status == noErr else { return status }
                DispatchQueue.main.async { HotKeyCenter.shared.actions[hotKeyID.id]?() }
                return noErr
            }, 1, &eventType, nil, &handlerRef)
    }

    /// Registers a shortcut; returns false if another app already owns it.
    @discardableResult
    func register(keyCode: Int, modifiers: Int, action: @escaping () -> Void) -> Bool {
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(keyCode), UInt32(modifiers), EventHotKeyID(signature: OSType(0x4659_4E47), id: id), GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        refs[id] = ref
        actions[id] = action
        return true
    }
}

/// ⌃⌥⌘F pauses / resumes from anywhere.
enum KillSwitch {
    static let displayString = "⌃⌥⌘F"

    @discardableResult
    static func register(_ action: @escaping () -> Void) -> Bool {
        HotKeyCenter.shared.register(keyCode: kVK_ANSI_F, modifiers: cmdKey | optionKey | controlKey, action: action)
    }
}

/// ⌃⌥Space starts (or stops) push-to-talk.
enum ListenHotKey {
    static let displayString = "⌃⌥Space"

    @discardableResult
    static func register(_ action: @escaping () -> Void) -> Bool {
        HotKeyCenter.shared.register(keyCode: kVK_Space, modifiers: optionKey | controlKey, action: action)
    }
}
