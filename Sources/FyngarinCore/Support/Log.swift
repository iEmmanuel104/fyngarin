import os

/// Unified logging categories. View with:
///   log stream --predicate 'subsystem == "dev.fyngarin.app"' --level debug
public enum Log {
    public static let subsystem = "dev.fyngarin.app"

    public static let app = Logger(subsystem: subsystem, category: "app")
    public static let capture = Logger(subsystem: subsystem, category: "capture")
    public static let tracking = Logger(subsystem: subsystem, category: "tracking")
    public static let gestures = Logger(subsystem: subsystem, category: "gestures")
    public static let commands = Logger(subsystem: subsystem, category: "commands")
    public static let output = Logger(subsystem: subsystem, category: "output")
    public static let devices = Logger(subsystem: subsystem, category: "devices")
    public static let voice = Logger(subsystem: subsystem, category: "voice")
    public static let agent = Logger(subsystem: subsystem, category: "agent")
}
