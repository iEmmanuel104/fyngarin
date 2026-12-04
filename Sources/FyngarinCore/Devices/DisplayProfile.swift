import ApplicationServices
import CoreGraphics
import Foundation

/// A physical display, described in global Quartz coordinates (top-left origin, points).
public struct DisplayProfile: Equatable, Sendable {
    public var id: CGDirectDisplayID
    /// Stable across reboots and reconnects; used to key calibrations.
    public var uuid: String
    public var name: String
    /// Global bounds in points (Quartz, top-left origin) — what CGEvent uses.
    public var bounds: CGRect
    /// Pixels per point (2 on Retina).
    public var scale: Double
    /// Height of the top unsafe area (camera housing / menu bar) in points; 0 if none.
    public var topInset: Double
    /// Refresh rate (60, 120 for ProMotion).
    public var refreshRate: Double
    public var isBuiltin: Bool
    public var isMain: Bool

    public init(
        id: CGDirectDisplayID, uuid: String, name: String, bounds: CGRect, scale: Double, topInset: Double,
        refreshRate: Double, isBuiltin: Bool, isMain: Bool
    ) {
        self.id = id
        self.uuid = uuid
        self.name = name
        self.bounds = bounds
        self.scale = scale
        self.topInset = topInset
        self.refreshRate = refreshRate
        self.isBuiltin = isBuiltin
        self.isMain = isMain
    }

    /// Normalized [0,1] point on this display → global point (clamped inside the display).
    public func globalPoint(_ p: Point2) -> CGPoint {
        CGPoint(
            x: min(bounds.maxX - 1, max(bounds.minX, bounds.minX + p.x * bounds.width)),
            y: min(bounds.maxY - 1, max(bounds.minY, bounds.minY + p.y * bounds.height))
        )
    }

    /// Global point → normalized point on this display (not clamped).
    public func normalized(_ point: CGPoint) -> Point2 {
        Point2((point.x - bounds.minX) / max(1, bounds.width), (point.y - bounds.minY) / max(1, bounds.height))
    }

    public var summary: String {
        String(
            format: "%@ — %.0f×%.0f pt @%.0fx, %.0f Hz%@", name, bounds.width, bounds.height, scale, refreshRate,
            topInset > 0 ? String(format: ", notch %.0f pt", topInset) : "")
    }

    /// Reads all active displays from Quartz. Names and insets come from AppKit (see the app's NSScreen adapter);
    /// this fallback is enough for tests and headless use.
    public static func activeDisplays() -> [DisplayProfile] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        let main = CGMainDisplayID()
        return ids.prefix(Int(count)).map { id in
            let mode = CGDisplayCopyDisplayMode(id)
            let bounds = CGDisplayBounds(id)
            let pixelWidth = Double(mode?.pixelWidth ?? Int(bounds.width))
            return DisplayProfile(
                id: id,
                uuid: uuidString(for: id),
                name: CGDisplayIsBuiltin(id) != 0 ? "Built-in Display" : "Display \(id)",
                bounds: bounds,
                scale: bounds.width > 0 ? pixelWidth / bounds.width : 1,
                topInset: 0,
                refreshRate: mode.map { $0.refreshRate > 0 ? $0.refreshRate : 60 } ?? 60,
                isBuiltin: CGDisplayIsBuiltin(id) != 0,
                isMain: id == main
            )
        }
    }

    public static func uuidString(for id: CGDirectDisplayID) -> String {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
            let string = CFUUIDCreateString(nil, uuid) as String?
        else { return "display-\(id)" }
        return string
    }
}

/// Which display hand control drives.
public enum DisplayTarget: Codable, Hashable, Sendable {
    case main
    case underCursor
    case specific(uuid: String)

    public var label: String {
        switch self {
        case .main: return "Main display"
        case .underCursor: return "Display under the pointer"
        case .specific: return "Specific display"
        }
    }

    /// Picks the display for this target; falls back to the main display, then any display.
    public func resolve(in displays: [DisplayProfile], cursor: CGPoint?) -> DisplayProfile? {
        switch self {
        case .main:
            break
        case .underCursor:
            if let cursor, let hit = displays.first(where: { $0.bounds.contains(cursor) }) { return hit }
        case .specific(let uuid):
            if let match = displays.first(where: { $0.uuid == uuid }) { return match }
        }
        return displays.first(where: \.isMain) ?? displays.first
    }
}

/// Key for storing a calibration: a camera looks at a display from a fixed spot.
public func calibrationKey(cameraID: String, displayUUID: String) -> String { "\(cameraID)|\(displayUUID)" }
