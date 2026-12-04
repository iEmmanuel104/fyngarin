import AppKit
import FyngarinCore

/// Builds `DisplayProfile`s from NSScreen (names, notch insets, ProMotion refresh rates).
enum DisplayManager {
    static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    static func displays() -> [DisplayProfile] {
        let main = CGMainDisplayID()
        return NSScreen.screens.compactMap { screen in
            guard let id = displayID(of: screen) else { return nil }
            return DisplayProfile(
                id: id,
                uuid: DisplayProfile.uuidString(for: id),
                name: screen.localizedName,
                bounds: CGDisplayBounds(id),
                scale: screen.backingScaleFactor,
                topInset: screen.safeAreaInsets.top,
                refreshRate: Double(screen.maximumFramesPerSecond),
                isBuiltin: CGDisplayIsBuiltin(id) != 0,
                isMain: id == main
            )
        }
    }

    static func screen(for display: DisplayProfile?) -> NSScreen? {
        guard let display else { return nil }
        return NSScreen.screens.first { displayID(of: $0) == display.id }
    }
}
