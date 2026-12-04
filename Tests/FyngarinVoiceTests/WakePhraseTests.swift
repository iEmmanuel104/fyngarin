import XCTest

@testable import FyngarinVoice

final class WakePhraseTests: XCTestCase {
    func testFindsPhraseAndFollowUp() {
        XCTAssertEqual(WakePhrase.match(in: "Hey Jarvis, open Safari."), "open safari.")
        XCTAssertEqual(WakePhrase.match(in: "okay jarvis scroll down"), "scroll down")
        XCTAssertEqual(WakePhrase.match(in: "hey jarvis"), "")
    }

    func testUsesTheLastWakePhrase() {
        XCTAssertEqual(WakePhrase.match(in: "hey jarvis never mind. hey jarvis new tab"), "new tab")
    }

    func testIgnoresOrdinarySpeech() {
        XCTAssertNil(WakePhrase.match(in: "I was talking about Jarvis from the movie"))
        XCTAssertNil(WakePhrase.match(in: "open safari"))
        XCTAssertNil(WakePhrase.match(in: ""))
    }

    func testCustomPhrases() {
        XCTAssertEqual(WakePhrase.match(in: "Computer, lights", phrases: ["computer"]), "lights")
    }
}
