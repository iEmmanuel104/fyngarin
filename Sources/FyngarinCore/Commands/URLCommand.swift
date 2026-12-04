import Foundation

/// Parses `fyngarin://` URLs so other tools (Shortcuts, scripts, a JARVIS core) can drive Fyngarin.
///
/// Any web page can open a URL, so only harmless commands are accepted here: Fyngarin's own
/// controls and system/media actions. Clicking, typing, shortcuts and launching apps are refused.
///
///     fyngarin://pause   fyngarin://resume   fyngarin://toggle   fyngarin://calibrate
///     fyngarin://settings   fyngarin://listen   fyngarin://system/playPause   fyngarin://system/missionControl
public enum URLCommand {
    public static let scheme = "fyngarin"

    public static func parse(_ url: URL) -> Command? {
        guard url.scheme?.lowercased() == scheme else { return nil }
        let host = (url.host ?? "").lowercased()
        let path = url.pathComponents.filter { $0 != "/" }
        switch host {
        case "pause": return .app(.pause)
        case "resume": return .app(.resume)
        case "toggle": return .app(.togglePause)
        case "calibrate": return .app(.calibrate)
        case "settings": return .app(.showSettings)
        case "listen": return .app(.listen)
        case "system":
            guard let name = path.first, let action = SystemAction.allCases.first(where: { $0.rawValue.lowercased() == name.lowercased() })
            else { return nil }
            return .system(action)
        default:
            return nil
        }
    }
}
