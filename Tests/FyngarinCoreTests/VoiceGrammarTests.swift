import XCTest

@testable import FyngarinCore

final class KeyComboParserTests: XCTestCase {
    func testParsesCommonForms() {
        let t = KeyComboParser.parse("cmd+shift+t")!
        XCTAssertEqual(t.keyCode, 0x11)
        XCTAssertTrue(t.command && t.shift && !t.option && !t.control)
        XCTAssertEqual(KeyComboParser.parse("command w"), KeyCombo(keyCode: 0x0D, keyLabel: "W", command: true))
        XCTAssertEqual(KeyComboParser.parse("⌘W")?.keyCode, 0x0D)
        XCTAssertEqual(KeyComboParser.parse("control left arrow"), KeyCombo(keyCode: 0x7B, keyLabel: "←", control: true))
        XCTAssertEqual(KeyComboParser.parse("space")?.keyCode, 0x31)
        XCTAssertEqual(KeyComboParser.parse("enter")?.keyCode, 0x24)
        XCTAssertEqual(KeyComboParser.parse("F11")?.keyCode, 0x67)
        XCTAssertEqual(KeyComboParser.parse("cmd =")?.keyCode, 0x18)
    }

    func testRejectsNonsense() {
        XCTAssertNil(KeyComboParser.parse(""))
        XCTAssertNil(KeyComboParser.parse("cmd"))
        XCTAssertNil(KeyComboParser.parse("banana"))
    }
}

final class VoiceGrammarTests: XCTestCase {
    func intent(_ s: String) -> VoiceIntent? { VoiceGrammar.parse(s) }

    func testNormalizeStripsWakeWordsAndFiller() {
        XCTAssertEqual(VoiceGrammar.normalize("Hey Jarvis, please open Safari!"), "open safari")
        XCTAssertEqual(VoiceGrammar.normalize("Jarvis scroll down please"), "scroll down")
        XCTAssertEqual(VoiceGrammar.normalize("  Can you   click  "), "click")
    }

    func testFixedCommands() {
        XCTAssertEqual(intent("click")?.commands, [.click(button: .left, count: 1)])
        XCTAssertEqual(intent("Double click.")?.commands, [.click(button: .left, count: 2)])
        XCTAssertEqual(intent("right click")?.commands, [.click(button: .right, count: 1)])
        XCTAssertEqual(intent("Mission Control")?.commands, [.system(.missionControl)])
        XCTAssertEqual(intent("next song")?.commands, [.system(.nextTrack)])
        XCTAssertEqual(intent("pause tracking")?.commands, [.app(.pause)])
        XCTAssertEqual(intent("new tab")?.commands, [.keyShortcut(KeyCombo(keyCode: 0x11, keyLabel: "T", command: true))])
        if case .scroll(_, let dy, _, _)? = intent("scroll down")?.commands.first {
            XCTAssertLessThan(dy, 0, "scroll down moves content up")
        } else {
            XCTFail("scroll down")
        }
    }

    func testOpenAppsAndWebsites() {
        XCTAssertEqual(intent("open safari")?.commands, [.openApp("Safari")])
        XCTAssertEqual(intent("Hey Jarvis launch visual studio code")?.commands, [.openApp("Visual Studio Code")])
        XCTAssertEqual(intent("open the music app")?.commands, [.openApp("The Music")], "keeps words it can't classify")
        XCTAssertEqual(intent("go to apple.com")?.commands, [.openURL("apple.com")])
        XCTAssertEqual(intent("open apple dot com")?.commands, [.openURL("apple.com")])
        XCTAssertEqual(intent("visit news.ycombinator.com")?.commands, [.openURL("news.ycombinator.com")])
    }

    func testPressTypeAndShortcuts() {
        XCTAssertEqual(intent("press command shift t")?.commands.first, .keyShortcut(KeyComboParser.parse("cmd shift t")!))
        XCTAssertEqual(intent("hit escape")?.commands.first, .keyShortcut(.escape))
        let typing = intent("type Hello World.")
        XCTAssertEqual(typing?.commands, [.typeText("Hello World")])
        XCTAssertTrue(typing?.needsConfirmation ?? false, "typing must be confirmed")
        XCTAssertEqual(intent("run shortcut Morning Routine")?.commands, [.runShortcut("Morning Routine")])
        XCTAssertTrue(intent("close tab")?.needsConfirmation ?? false)
        XCTAssertFalse(intent("open safari")?.needsConfirmation ?? true)
    }

    func testUnknownPhrasesGoToTheAssistant() {
        XCTAssertNil(intent("what's on my calendar tomorrow"))
        XCTAssertNil(intent("summarize this page and email it to my team"))
        XCTAssertNil(intent(""))
        XCTAssertNil(intent("hey jarvis"))
        XCTAssertNil(intent("type"))
    }
}
