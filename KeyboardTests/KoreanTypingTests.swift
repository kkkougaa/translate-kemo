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
        XCTAssertEqual(KoreanSpellFix.fix("처음이예요"), "처음이에요")
        for word in ["고양이예요", "고양이였다", "아이였어", "사이였는데", "종이예요", "놀이였어요", "민준이였어"] {
            XCTAssertNil(KoreanSpellFix.fix(word), word) // '이' 로 끝나는 말은 이게 맞다
        }
        XCTAssertNil(KoreanSpellFix.fix("않아"))
        XCTAssertNil(KoreanSpellFix.fix("안녕"))
    }

    /// 멈췄다 이어 친 글자를 따로 넣어 본 뒤: 앞 단어가 남아 있는지 (보냈는지)
    func testWordGoneAfterSend() {
        let gone = { ProxyClient.wordGone($0, probe: $1, old: $2, now: $3, settled: $4) }
        XCTAssertEqual(gone("왜", "ㄴ", "왜", "ㄴ", false), true) // 보냈다
        XCTAssertEqual(gone("왜", "ㄴ", "어 왜", "어 왜ㄴ", false), false) // 그대로 있다
        XCTAssertNil(gone("왜", "ㄴ", "왜", "왜", true)) // 앱이 아직 안 알려 줬다
        XCTAssertNil(gone("ㅋ", "ㅋ", "ㅋ", "ㅋ", false)) // 옛 글인지 새 글인지 아직 모른다
        XCTAssertEqual(gone("ㅋ", "ㅋ", "ㅋ", "ㅋ", true), true)
        XCTAssertEqual(gone("ㅋ", "ㅋ", "ㅋㅋ", "ㅋㅋㅋ", false), false)
    }

    /// 배운 터치 영역은 보정 세기에 따른 한도 (약하게 15% / 보통 20% / 강하게 25%) 까지만 옮긴다
    func testTouchShiftLimit() {
        let d = LanguagePreferences.defaults
        let saved = [TouchCalibration.key, KeyFeedback.correctionKey].map { ($0, d?.object(forKey: $0)) }
        defer { for (key, value) in saved { d?.set(value, forKey: key) } }
        d?.set("k:10:300:-300", forKey: TouchCalibration.key) // 평균 오른쪽 30pt, 위 30pt
        d?.removeObject(forKey: KeyFeedback.correctionKey)
        let size = CGSize(width: 30, height: 40)
        XCTAssertEqual(TouchCalibration().offset("k", size: size)?.dx ?? 0, 6, accuracy: 0.01)
        XCTAssertEqual(TouchCalibration().offset("k", size: size)?.dy ?? 0, -8, accuracy: 0.01)
        d?.set(0, forKey: KeyFeedback.correctionKey)
        XCTAssertEqual(TouchCalibration().offset("k", size: size)?.dx ?? 0, 4.5, accuracy: 0.01)
        d?.set(2, forKey: KeyFeedback.correctionKey)
        XCTAssertEqual(TouchCalibration().offset("k", size: size)?.dx ?? 0, 7.5, accuracy: 0.01)
    }

    /// 일본어로 뜻 없는 읽기보다 온전한 한글이 먼저 (to → 새, と 아님)
    func testCleanHangulOverMeaninglessKana() {
        let h = KeyboardViewController.makeHeuristic(preferences: LanguagePreferences(order: [.korean, .japanese, .english]))
        for previous: Language? in [nil, .korean, .japanese] {
            let d = h.decide("to", context: DecisionContext(previousLanguage: previous))
            print("DECIDE to after \(String(describing: previous)) → \(d.output) \(d.explanation)")
            XCTAssertNotEqual(d.output, "と", "\(String(describing: previous))")
        }
        XCTAssertEqual(h.decide("arigatou", context: DecisionContext()).output, "ありがとう")
    }

    /// 오타 후보를 앞뒤 말에 맞게 고른다
    @MainActor func testContext() {
        let model = heuristic.korean, context = KoreanContext.shared
        XCTAssertTrue(context.isAvailable) // 자료 파일이 있다
        XCTAssertEqual(KoreanContext.lastWord(of: "ㅋㅋ 나는 "), "나는")
        XCTAssertEqual(KoreanContext.lastWord(of: "응. "), KoreanContext.start)
        XCTAssertGreaterThan(context.score("만날", before: "내일은", model: model), context.score("만일", before: "내일은", model: model))
        XCTAssertGreaterThan(context.score("힘이", before: "갈수록", model: model), context.score("신이", before: "갈수록", model: model))
        // 뒷말까지 보고 앞 단어를 다시 고른다
        XCTAssertEqual(Suggestions.better(than: "다리가", among: ["다리가", "거리가"], before: "^", after: "먼데", model: model), "거리가")
        XCTAssertEqual(Suggestions.better(than: "잡기", among: ["잡기", "잡길"], before: "단단히", after: "바랄게요", model: model), "잡길")
        XCTAssertNil(Suggestions.better(than: "거리가", among: ["다리가", "거리가"], before: "^", after: "먼데", model: model))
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
