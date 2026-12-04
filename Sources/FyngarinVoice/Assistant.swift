import ClaudeForFoundationModels
import Foundation
import FoundationModels
import FyngarinCore

/// Runs a command for the assistant and returns a short result for the model ("Opened Safari").
/// The app implements it (confirmation for risky commands happens there).
public typealias AssistantPerform = @Sendable (Command) async -> String

/// The assistant: understands free-form requests and acts through Fyngarin's command tools.
/// Uses Apple's on-device model by default, or Claude with the user's own API key.
public final class Assistant: @unchecked Sendable {
    public enum Provider: Equatable, Sendable {
        case onDevice
        case claude(apiKey: String)
    }

    public static let instructions = """
        You are Fyngarin, a voice assistant that controls the user's Mac. Use the tools to act; \
        never claim you did something you didn't do with a tool. Prefer one tool call per request. \
        Reply in one short sentence (under 15 words) that will be spoken aloud. \
        If no tool fits, say briefly what you can do instead.
        """

    private let provider: Provider
    private let perform: AssistantPerform
    private var session: LanguageModelSession?
    private var lastUse = Date.distantPast
    private let lock = NSLock()

    public init(provider: Provider, perform: @escaping AssistantPerform) {
        self.provider = provider
        self.perform = perform
    }

    /// nil when the chosen provider is usable, else a human-readable reason.
    public static func unavailableReason(for provider: Provider) -> String? {
        switch provider {
        case .claude(let key):
            return key.isEmpty ? "Add your Anthropic API key in Settings ▸ Voice & Assistant." : nil
        case .onDevice:
            switch SystemLanguageModel.default.availability {
            case .available: return nil
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible: return "This Mac doesn't support Apple Intelligence."
                case .appleIntelligenceNotEnabled: return "Turn on Apple Intelligence in System Settings to use the on-device assistant."
                case .modelNotReady: return "Apple's on-device model is still downloading. Try again shortly."
                @unknown default: return "Apple's on-device model isn't available right now."
                }
            }
        }
    }

    var tools: [any Tool] {
        [
            OpenAppTool(perform: perform), OpenWebsiteTool(perform: perform), PointerTool(perform: perform),
            ShortcutTool(perform: perform), TypeTextTool(perform: perform), SystemTool(perform: perform),
            RunShortcutTool(perform: perform), FyngarinTool(perform: perform),
        ]
    }

    private func currentSession() -> LanguageModelSession {
        lock.withLock {
            // Keep context for quick follow-ups ("…now go to apple.com"); start fresh after 2 minutes.
            if let session, Date().timeIntervalSince(lastUse) < 120 {
                lastUse = Date()
                return session
            }
            let new: LanguageModelSession
            switch provider {
            case .onDevice:
                new = LanguageModelSession(tools: tools, instructions: Self.instructions)
            case .claude(let key):
                // Default model per Anthropic guidance; low effort keeps spoken replies quick.
                let model = ClaudeLanguageModel(name: .opus5_5, auth: .apiKey(key), fixedEffort: .low, fallbacks: .serverDefault)
                new = LanguageModelSession(model: model, tools: tools, instructions: Self.instructions)
            }
            session = new
            lastUse = Date()
            return new
        }
    }

    public func reset() {
        lock.withLock { session = nil }
    }

    /// Handles one request and returns the reply to show and speak.
    public func respond(to request: String) async throws -> String {
        let response = try await currentSession().respond(to: request)
        return response.content.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Tools (each one turns a model call into a Fyngarin command)

struct OpenAppTool: Tool {
    let perform: AssistantPerform
    let name = "open_app"
    let description = "Open or switch to an app on this Mac, by its name (e.g. Safari, Notes, Visual Studio Code)."

    @Generable struct Arguments {
        @Guide(description: "The app's name as it appears in Applications")
        var name: String
    }

    func call(arguments: Arguments) async throws -> String {
        // Names only: never let the model open an arbitrary path on disk.
        guard Command.isAppName(arguments.name) else { return "Refused: give an app name, not a file path." }
        return await perform(.openApp(arguments.name))
    }
}

struct OpenWebsiteTool: Tool {
    let perform: AssistantPerform
    let name = "open_website"
    let description = "Open a website in the default browser."

    @Generable struct Arguments {
        @Guide(description: "The address, e.g. apple.com or https://news.ycombinator.com")
        var url: String
    }

    func call(arguments: Arguments) async throws -> String { await perform(.openURL(arguments.url)) }
}

struct PointerTool: Tool {
    let perform: AssistantPerform
    let name = "pointer"
    let description = "Click, double-click or right-click where the pointer is, or scroll the content under it."

    @Generable struct Arguments {
        @Guide(description: "What to do", .anyOf(["click", "double_click", "right_click", "scroll_up", "scroll_down"]))
        var action: String
    }

    func call(arguments: Arguments) async throws -> String {
        let command: Command
        switch arguments.action {
        case "double_click": command = .click(button: .left, count: 2)
        case "right_click": command = .click(button: .right, count: 1)
        case "scroll_up": command = .scroll(dx: 0, dy: 600, phase: nil, momentum: nil)
        case "scroll_down": command = .scroll(dx: 0, dy: -600, phase: nil, momentum: nil)
        default: command = .click(button: .left, count: 1)
        }
        return await perform(command)
    }
}

struct ShortcutTool: Tool {
    let perform: AssistantPerform
    let name = "press_keys"
    let description = "Press a keyboard shortcut in the front app, e.g. 'cmd+t' for a new tab, 'cmd+shift+n', 'escape', 'right'."

    @Generable struct Arguments {
        @Guide(description: "Shortcut like cmd+t, cmd+shift+3, ctrl+left, escape, space, return")
        var keys: String
    }

    func call(arguments: Arguments) async throws -> String {
        guard let combo = KeyComboParser.parse(arguments.keys) else { return "I couldn't read the shortcut \(arguments.keys)." }
        return await perform(.keyShortcut(combo))
    }
}

struct TypeTextTool: Tool {
    let perform: AssistantPerform
    let name = "type_text"
    let description = "Type text into the focused text field. The user is asked to confirm first."

    @Generable struct Arguments {
        var text: String
    }

    func call(arguments: Arguments) async throws -> String { await perform(.typeText(arguments.text)) }
}

struct SystemTool: Tool {
    let perform: AssistantPerform
    let name = "system"
    let description = "Mac-wide actions: windows, desktops, media playback, volume and zoom."

    @Generable struct Arguments {
        @Guide(description: "The action", .anyOf(SystemAction.allCases.map(\.rawValue)))
        var action: String
    }

    func call(arguments: Arguments) async throws -> String {
        guard let action = SystemAction(rawValue: arguments.action) else { return "Unknown action \(arguments.action)." }
        return await perform(.system(action))
    }
}

struct RunShortcutTool: Tool {
    let perform: AssistantPerform
    let name = "run_shortcut"
    let description = "Run one of the user's Shortcuts (from the Shortcuts app) by name. The user is asked to confirm first."

    @Generable struct Arguments {
        var name: String
    }

    func call(arguments: Arguments) async throws -> String { await perform(.runShortcut(arguments.name)) }
}

struct FyngarinTool: Tool {
    let perform: AssistantPerform
    let name = "fyngarin"
    let description = "Control Fyngarin itself: pause or resume hand control, calibrate, open settings."

    @Generable struct Arguments {
        @Guide(description: "The action", .anyOf(["pause", "resume", "calibrate", "showSettings"]))
        var action: String
    }

    func call(arguments: Arguments) async throws -> String {
        guard let action = AppAction(rawValue: arguments.action) else { return "Unknown action." }
        return await perform(.app(action))
    }
}
