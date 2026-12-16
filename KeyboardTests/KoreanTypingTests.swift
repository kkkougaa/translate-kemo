import QuartzCore
import SeamtypeCore
import XCTest

/// 오타·맞춤법·초성체 판단 (로그에 결과를 찍어 둔다)
final class KoreanTypingTests: XCTestCase {
    private lazy var heuristic = KeyboardViewController.makeHeuristic(preferences: LanguagePreferences(order: [.korean, .english]))

    private func decide(_ keys: String) -> String {
        let d = heuristic.decide(keys, context: DecisionContext())
        print("DECIDE \(keys) → \(d.output) (\(d.language))")
        return d.output
    }

    func testChatAbbreviationsStayKorean() {
        XCTAssertEqual(decide("rc"), "ㄱㅊ")
        XCTAssertEqual(decide("dz"), "ㅇㅋ")
        XCTAssertEqual(decide("dw"), "ㅇㅈ")
        XCTAssertEqual(decide("fd"), "ㄹㅇ")
        XCTAssertEqual(decide("rcdmsep"), "ㄱㅊ은데")
        XCTAssertEqual(decide("zzzz"), "ㅋㅋㅋㅋ")
    }

    func testEnglishStaysEnglish() {
        XCTAssertEqual(decide("hello"), "hello")
        XCTAssertEqual(decide("dr"), "dr")
        XCTAssertEqual(decide("github"), "github")
        for word in ["re", "cc", "dad", "ad", "aw", "gf", "af", "tf", "gee", "sd", "de", "ok", "hi"] {
            XCTAssertEqual(decide(word), word, word)
        }
        XCTAssertEqual(decide("dkssud"), "안녕")
    }

    func testSpellFix() {
        XCTAssertEqual(KoreanSpellFix.fix("할께"), "할게")
        XCTAssertEqual(KoreanSpellFix.fix("먹을께요"), "먹을게요")
        XCTAssertNil(KoreanSpellFix.fix("선생님께"))
        XCTAssertEqual(KoreanSpellFix.fix("몇일"), "며칠")
        XCTAssertEqual(KoreanSpellFix.fix("됬어"), "됐어")
        XCTAssertEqual(KoreanSpellFix.fix("학생이였다"), "학생이었다")
        XCTAssertEqual(KoreanSpellFix.fix("않해"), "안 해")
        XCTAssertNil(KoreanSpellFix.fix("않아"))
        XCTAssertNil(KoreanSpellFix.fix("안녕"))
    }

    @MainActor func testTwoSlips() {
        let model = heuristic.korean
        // 흔한 음절로만 된 진짜 낱말·조사 붙은 말은 안 고친다 (장음 → 방금, 오타가 → 노아가 였다)
        XCTAssertNil(Suggestions.koreanTwoSlips(word: "장음", keys: "wkddma", model: model))
        XCTAssertNil(Suggestions.koreanTwoSlips(word: "오타가", keys: "dhxkrk", model: model))
        // 안녕하세요 의 두 군데 실수: dkssudgktpdy → dlssudgktpdy(ㅏ→ㅣ) + gk→gl
        let start = CACurrentMediaTime()
        let fix = Suggestions.koreanTwoSlips(word: "익녕하세요", keys: "dlrsudgktpdy", model: model)
        print(String(format: "TWOSLIP %@ %.1fms", fix ?? "nil", (CACurrentMediaTime() - start) * 1000))
        for (keys, typed) in [("ehdtod", "동생"), ("tkfkd", "사랑"), ("rkatk", "감사"), ("qkqh", "바보")] {
            let s = CACurrentMediaTime()
            let wrong = HangulComposer.compose(keys: keys)?.text ?? keys
            print(String(format: "TWOSLIP %@(%@) → %@ %.1fms", keys, wrong, Suggestions.koreanTwoSlips(word: wrong, keys: keys, model: model) ?? "nil", (CACurrentMediaTime() - s) * 1000))
            _ = typed
        }
        // 실제 두 군데 틀린 예
        for keys in ["dkssyf", "tkfkdgo", "rkatkgkqslek", "ehdtoddl"] {
            let wrong = HangulComposer.compose(keys: keys)?.text ?? keys
            let s = CACurrentMediaTime()
            let out = Suggestions.koreanTwoSlips(word: wrong, keys: keys, model: model)
            print(String(format: "TWOSLIP %@ → %@ %.1fms", wrong, out ?? "nil", (CACurrentMediaTime() - s) * 1000))
        }
    }
}
