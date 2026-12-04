import Foundation

/// What every gesture does, plus which continuous gestures are on.
public struct BindingSet: Codable, Equatable, Sendable {
    public var bindings: [GestureTrigger: Command]
    public var dragEnabled: Bool
    public var scrollEnabled: Bool
    public var zoomEnabled: Bool

    public init(bindings: [GestureTrigger: Command], dragEnabled: Bool = true, scrollEnabled: Bool = true, zoomEnabled: Bool = true) {
        self.bindings = bindings
        self.dragEnabled = dragEnabled
        self.scrollEnabled = scrollEnabled
        self.zoomEnabled = zoomEnabled
    }

    public func command(for trigger: GestureTrigger) -> Command { bindings[trigger] ?? .none }

    /// Pushes the enable flags into a gesture config so unused gestures can't misfire.
    public func apply(to config: inout GestureConfig) {
        config.dragEnabled = dragEnabled
        config.scrollEnabled = scrollEnabled
        config.zoomEnabled = zoomEnabled
        config.swipesEnabled = GestureTrigger.allCases.contains { $0.isSwipe && command(for: $0) != .none }
        config.palmHoldEnabled = command(for: .palmHold) != .none
        config.fistTogglesPause = command(for: .fistHold) == .app(.togglePause)
    }
}

/// Ready-made binding sets.
public enum BindingPreset: String, Codable, CaseIterable, Sendable {
    case touch, presenter, media, custom

    public var label: String {
        switch self {
        case .touch: return "Touch (default)"
        case .presenter: return "Presenter"
        case .media: return "Media"
        case .custom: return "Custom"
        }
    }

    public var summary: String {
        switch self {
        case .touch: return "Pinch to click, drag and scroll like a touchscreen. Fist pauses."
        case .presenter: return "Touch, plus open-hand swipes for next / previous slide."
        case .media: return "Touch, plus swipes for tracks and volume, palm hold to play / pause."
        case .custom: return "Your own bindings."
        }
    }

    public var bindingSet: BindingSet {
        var touch: [GestureTrigger: Command] = [
            .pinchTap: .click(button: .left, count: 1),
            .pinchHold: .click(button: .right, count: 1),
            .fistHold: .app(.togglePause),
        ]
        switch self {
        case .touch, .custom:
            return BindingSet(bindings: touch)
        case .presenter:
            touch[.swipeLeft] = .keyShortcut(.rightArrow)  // flick content left = next slide
            touch[.swipeRight] = .keyShortcut(.leftArrow)
            return BindingSet(bindings: touch)
        case .media:
            touch[.swipeLeft] = .system(.nextTrack)
            touch[.swipeRight] = .system(.previousTrack)
            touch[.swipeUp] = .system(.volumeUp)
            touch[.swipeDown] = .system(.volumeDown)
            touch[.palmHold] = .system(.playPause)
            return BindingSet(bindings: touch)
        }
    }
}

/// The user's bindings: a base set plus optional per-app overrides (keyed by bundle ID).
public struct GestureBindings: Codable, Equatable, Sendable {
    public var preset: BindingPreset
    public var base: BindingSet
    public var appOverrides: [String: BindingSet]

    public init(preset: BindingPreset = .touch, base: BindingSet? = nil, appOverrides: [String: BindingSet] = [:]) {
        self.preset = preset
        self.base = base ?? preset.bindingSet
        self.appOverrides = appOverrides
    }

    /// The set in force for the frontmost app.
    public func set(for bundleID: String?) -> BindingSet {
        bundleID.flatMap { appOverrides[$0] } ?? base
    }

    public mutating func choose(_ preset: BindingPreset) {
        self.preset = preset
        if preset != .custom { base = preset.bindingSet }
    }

    public mutating func bind(_ trigger: GestureTrigger, to command: Command, forApp bundleID: String? = nil) {
        if let bundleID {
            var set = appOverrides[bundleID] ?? base
            set.bindings[trigger] = command
            appOverrides[bundleID] = set
        } else {
            base.bindings[trigger] = command
            preset = .custom
        }
    }
}

/// How forgiving gestures are.
public enum Sensitivity: String, Codable, CaseIterable, Sendable {
    case precise, balanced, relaxed

    public var label: String {
        switch self {
        case .precise: return "Precise — steadier pointer, firmer pinch"
        case .balanced: return "Balanced"
        case .relaxed: return "Relaxed — lighter pinch, more forgiving"
        }
    }

    public func apply(to c: inout GestureConfig) {
        switch self {
        case .balanced:
            break
        case .precise:
            c.filterMinCutoff = 0.7
            c.pinchEnter = 0.20
            c.pinchExit = 0.30
            c.dragSlop = 0.015
        case .relaxed:
            c.filterMinCutoff = 0.9
            c.pinchEnter = 0.25
            c.pinchExit = 0.36
            c.dragSlop = 0.018
            c.longPressDuration = 0.8
        }
    }
}
