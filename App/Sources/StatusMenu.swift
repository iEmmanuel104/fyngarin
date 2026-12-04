import AppKit
import FyngarinCore

/// The ✋ menu-bar item: status at a glance plus the few things people reach for often.
/// Everything else lives in Settings.
final class StatusMenu: NSObject, NSMenuDelegate {
    private unowned let coordinator: AppCoordinator
    private let item: NSStatusItem
    private var model: AppModel { coordinator.model }

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        refreshIcon()
    }

    func refreshIcon() {
        let symbol: String
        if model.cameraError != nil || !model.accessibilityTrusted {
            symbol = "exclamationmark.triangle"
        } else if model.paused {
            symbol = "hand.raised.slash"
        } else {
            symbol = "hand.point.up.left.fill"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Fyngarin")
        image?.isTemplate = true
        item.button?.image = image
        item.button?.toolTip = statusLine
    }

    private var statusLine: String {
        if let error = model.cameraError { return error }
        if !model.accessibilityTrusted { return "Needs Accessibility permission to move the pointer" }
        if let reason = model.suspendedReason { return "Sleeping (\(reason))" }
        if model.paused { return "Paused" }
        return "Active — \(model.snapshot.state.label)"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let snap = model.snapshot
        menu.addItem(.info("Fyngarin: \(statusLine)"))
        menu.addItem(
            .info(String(format: "Light: %@ · %.0f fps · %@", snap.lighting.label, snap.analysedFPS, model.settings.bindings.preset.label)))
        if !model.accessibilityTrusted {
            menu.addItem(.action("⚠︎ Grant Accessibility permission…") { [weak self] in self?.coordinator.updateTrust(prompt: true) })
        }
        if model.settings.voice.enabled {
            menu.addItem(.action("Talk to Fyngarin  (\(ListenHotKey.displayString))") { [weak self] in self?.coordinator.startListening() })
        }
        if !model.videoEffectWarnings.isEmpty {
            menu.addItem(.action("⚠︎ Camera effects are on — turn off…") { CameraManager.showVideoEffectsSettings() })
        }
        menu.addItem(.separator())
        menu.addItem(
            .action(model.paused ? "Resume  (\(KillSwitch.displayString))" : "Pause  (\(KillSwitch.displayString))") { [weak self] in
                self?.coordinator.togglePause()
            })

        let presets = NSMenu()
        for preset in BindingPreset.allCases where preset != .custom || model.settings.bindings.preset == .custom {
            presets.addItem(
                .action(preset.label, on: model.settings.bindings.preset == preset) { [weak self] in
                    self?.model.settings.bindings.choose(preset)
                })
        }
        menu.addItem(.submenu("Gesture Preset", presets))

        let cameras = NSMenu()
        let current = model.cameraProfile?.id
        for info in CameraManager.availableCameras() {
            cameras.addItem(
                .action("\(info.name)  (\(info.kind))", on: info.id == current) { [weak self] in
                    self?.model.settings.cameraID = info.id
                })
        }
        menu.addItem(.submenu("Camera", cameras))
        menu.addItem(.action(model.hasCalibration ? "Recalibrate…" : "Calibrate…") { [weak self] in self?.coordinator.startCalibration() })
        menu.addItem(.separator())
        menu.addItem(.action("Settings…") { [weak self] in self?.coordinator.showSettings() })
        if coordinator.updater.isEnabled {
            menu.addItem(.action("Check for Updates…") { [weak self] in self?.coordinator.updater.checkForUpdates() })
        }
        menu.addItem(.action("Target Test…") { [weak self] in self?.coordinator.showTargetTest() })
        menu.addItem(.action("Debug View…") { [weak self] in self?.coordinator.showDebug() })

        let guide = NSMenu()
        let set = model.settings.bindings.set(for: model.frontmostBundleID)
        var lines = ["Move your hand: the ring follows the thumb–index midpoint"]
        for trigger in GestureTrigger.allCases where set.command(for: trigger) != .none {
            lines.append("\(trigger.label): \(set.command(for: trigger).label)")
        }
        if set.dragEnabled { lines.append("Pinch & move: drag") }
        if set.scrollEnabled { lines.append("Index + middle together, move: scroll") }
        if set.zoomEnabled { lines.append("Both hands pinch, spread / close: zoom") }
        lines.append("\(KillSwitch.displayString): pause / resume instantly")
        lines.forEach { guide.addItem(.info($0)) }
        menu.addItem(.submenu("Gesture Guide", guide))
        menu.addItem(.separator())
        menu.addItem(.action("Quit Fyngarin") { NSApp.terminate(nil) })
    }
}

// MARK: - Closure-based menu items

final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not supported") }

    @objc private func fire() { handler() }
}

extension NSMenuItem {
    static func action(_ title: String, on: Bool = false, _ handler: @escaping () -> Void) -> NSMenuItem {
        let item = ClosureMenuItem(title: title, handler: handler)
        item.state = on ? .on : .off
        return item
    }

    static func info(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    static func submenu(_ title: String, _ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }
}
