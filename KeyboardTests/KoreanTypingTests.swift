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

    /// 로마자로도 읽히는 한국어 단어 (새해 = togo = とご) 를 한 글자씩 쳐도 한국어로 들어간다: 언어 순서와 앞말이 무엇이든
    @MainActor func testKoreanWordsThatReadAsRomaji() throws {
        let words = ["새해", "모두", "대해", "해야", "냄새", "담배", "해야해", "여태", "덤벼", "마담", "무대", "열려", "초대", "해야돼",
                     "내야", "두개", "생애", "염려", "현대", "대개"]
        for order: [LanguagePreferences.Language] in [[.korean, .english, .japanese], [.korean, .japanese, .english], [.japanese, .korean, .english]] {
            let preferences = LanguagePreferences(order: order), h = KeyboardViewController.makeHeuristic(preferences: preferences)
            for before in ["", "dkssud ", "arigatou "] {
                var wrong: [String] = []
                for word in words {
                    let session = KeyboardViewController.makeSession(converter: nil, preferences: preferences, heuristic: h)
                    let client = FakeClient(), keys = try XCTUnwrap(DubeolsikLayout.keys(for: word))
                    func type(_ text: String) {
                        for c in text {
                            let key: InputSession.Key = c.isLetter ? .letter(c) : .printable(c)
                            if !session.handle(key, client: client) { client.insertText(String(c), replacing: nil) }
                        }
                    }
                    type(before)
                    let start = client.text
                    var shown: [String] = []
                    for c in keys { type(String(c)); shown.append(client.marked) }
                    type(" ")
                    let out = client.text.dropFirst(start.count).trimmingCharacters(in: .whitespaces)
                    if out != word { wrong.append("\(word)→\(out)(\(shown.joined(separator: ",")))") }
                }
                print("=====EVAL OVERLAP \(order.map(\.rawValue)) 앞말[\(before)] 틀림 \(wrong.count)/\(words.count) \(wrong.joined(separator: " "))")
                XCTAssertEqual(wrong, [], "\(order) \(before)")
            }
        }
    }

    /// 한국어 단어를 치다 한あA 를 한 번 잘못 눌러도 (새해 → とご) 그 단어가 계속 일본어로 바뀌지 않는다. 일본어 단어 (とる) 는 전처럼 기억한다
    @MainActor func testSlippedSwitchIsNotRemembered() throws {
        let preferences = LanguagePreferences(order: [.korean, .english, .japanese])
        for (keys, japanese, next) in [("togo", "とご", "새해"), ("godi", "ごぢ", "해야"), ("toru", "とる", "とる")] {
            let session = KeyboardViewController.makeSession(converter: nil, preferences: preferences, heuristic: KeyboardViewController.makeHeuristic(preferences: preferences))
            session.engine.forget(keys)
            defer { session.engine.forget(keys) }
            func type(_ client: FakeClient, switching: Bool) -> String {
                for c in keys { _ = session.handle(.letter(c), client: client) }
                for _ in 0..<4 where switching && client.marked != japanese { _ = session.handle(.cycle, client: client) }
                session.commit(client: client)
                return client.text
            }
            XCTAssertEqual(type(FakeClient(), switching: true), japanese, "바꾼 그때는 일본어로")
            let after = type(FakeClient(), switching: false)
            print("=====EVAL SWITCH \(keys) 한 번 바꾼 뒤 → \(after)")
            XCTAssertEqual(after, next, keys)
        }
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

    /// 드문 단어와 붙여 쓴 말의 오타 (고챠준다고, 쓰거싳은데): 멀쩡한 말은 그대로
    @MainActor func testWideFix() throws {
        let model = heuristic.korean
        func wide(_ word: String) throws -> String? {
            let keys = try XCTUnwrap(DubeolsikLayout.keys(for: word), word)
            let start = CACurrentMediaTime()
            let fix = Suggestions.koreanWide(word: word, keys: keys, model: model)
            print(String(format: "=====EVAL WIDE %@ → %@ %.1fms", word, fix ?? "nil", (CACurrentMediaTime() - start) * 1000))
            return fix
        }
        for (typed, right) in [("고챠준다고", "고쳐준다고"), ("고챠줘", "고쳐줘"), ("고챠주냐", "고쳐주냐"),
                               ("쓰거싳은데", "쓰고싶은데"), ("쓰거싶은데", "쓰고싶은데"), ("하고싳어", "하고싶어")] {
            XCTAssertEqual(try wide(typed), right, typed)
        }
        for word in ["고쳐주냐", "고쳐준다고", "쓰고싶은데", "쓰고싶었는데", "올라와버려", "안녕하세요", "오타가", "장음", "댕댕이", "갓생"] {
            XCTAssertNil(try wide(word), word)
        }
    }

    /// 띄어쓰기 없이 이어 친 글의 오타: 키보드와 같은 순서로 고친다
    @MainActor func testSentenceFix() throws {
        let model = heuristic.korean
        func fix(_ text: String) throws -> String? {
            let keys = try XCTUnwrap(DubeolsikLayout.keys(for: text), text)
            let first = Suggestions.korean(word: text, keys: keys, model: model).autocorrect
                ?? Suggestions.koreanWide(word: text, keys: keys, model: model)
            let start = CACurrentMediaTime()
            let out = first ?? KoreanSentenceFix.fix(keys: keys, model: model)
            print(String(format: "=====EVAL SENTENCE %@ → %@ %.1fms", text, out ?? "nil", (CACurrentMediaTime() - start) * 1000))
            return out
        }
        for (typed, right) in [("더비씨진것같디", "더비싸진것같다"), ("왜이렇개안되지", "왜이렇게안되지"), ("나중애다시할게", "나중에다시할게"),
                               ("이거진짜맛잇다", "이거진짜맛있다"), ("오늘날씨너무좋디", "오늘날씨너무좋다"), ("내일만나자고햇어", "내일만나자고했어"),
                               ("비씨진", "비싸진")] {
            XCTAssertEqual(try fix(typed), right, typed)
        }
        // 띄어 쳤으면 앞말을 본다 (혼자 있는 같디 는 같이 일 수도 있다)
        XCTAssertEqual(Suggestions.korean(word: "같디", keys: "rkxel", model: model, before: { "것" }).autocorrect, "같다")
        for text in ["더비싸진것같다", "민준이랑밥먹었어", "김치볶음밥먹을래", "아이폰키보드가이상해", "오늘뭐먹을래", "진짜웃기다"] {
            XCTAssertNil(try fix(text), text)
        }
    }

    /// 깨진 글자 (빠뜨린 키·두 번 누른 키) 와 ㅋㅋ·ㅠㅠ·ㄹㅇ 이 붙은 글
    @MainActor func testBrokenFix() {
        let model = heuristic.korean
        func fix(_ keys: String) -> String? {
            let start = CACurrentMediaTime()
            let out = KoreanSentenceFix.fix(keys: keys, model: model)
            let d = heuristic.decide(keys, context: DecisionContext())
            print(String(format: "=====EVAL BROKEN %@ → %@ %.1fms (%@, 영어 %.2f)", HangulComposer.compose(keys: keys)?.text ?? keys, out ?? "nil",
                         (CACurrentMediaTime() - start) * 1000, "\(d.language)", heuristic.english.averageLogProbability(keys.lowercased())))
            return out
        }
        for (keys, right) in [("dkssudgktpy", "안녕하세요"), ("rakdnj", "고마워"), ("rkatkgkqslekk", "감사합니다"),
                              ("ejqlTlwlsrjtrkxelzz", "더비싸진것같다ㅋㅋ"), ("fddlrjwlsWkaktdltek", "ㄹㅇ이거진짜맛있다")] {
            XCTAssertEqual(fix(keys), right, keys)
        }
        for keys in ["rhakdnjb", "rhakdnjzz", "rcdmsep", "zzzz", "dkssud", "fdakwsp", "dhzzzz"] { XCTAssertNil(fix(keys), keys) }
        // 영어 오타를 한글로 바꾸지 않는다
        for word in ["keybaord", "tomorow", "becuase", "recieve", "definately", "langauge", "programing", "github", "youtbue", "instagrm"] {
            let misread = KoreanSentenceFix.isMisreadKorean(word, english: heuristic.english) ? fix(word) : nil
            XCTAssertNil(misread, word)
        }
    }

    /// 후보 줄에서 ちゅっt 를 고르면 chutt 가 아니라 ちゅっ 가 들어간다
    @MainActor func testSokuonAtEnd() {
        func type(_ keys: String) -> (InputSession, FakeClient) {
            let session = KeyboardViewController.makeSession(converter: nil, preferences: LanguagePreferences(order: [.japanese, .korean, .english]))
            let client = FakeClient()
            for c in keys { _ = session.handle(.letter(c), client: client) }
            return (session, client)
        }
        let (session, client) = type("chutt")
        XCTAssertEqual(client.marked, "ちゅっt")
        XCTAssertEqual(session.sokuonLetter, "t")
        session.commitKana(client: client)
        XCTAssertEqual(client.text, "ちゅっ")
        // っ 다음에 이어 치면 그대로, っ 가 아닌 자음은 안 뗀다
        XCTAssertEqual(type("chotto").0.sokuonLetter, "")
        XCTAssertEqual(type("watashihag").0.sokuonLetter, "")
        XCTAssertEqual(type("tt").0.sokuonLetter, "")
        let (greeting, field) = type("arigatou")
        greeting.commitKana(client: field)
        XCTAssertEqual(field.text, "ありがとう")
    }

    /// 로마자 오타의 후보: 멀쩡한 일본어·영어·치는 중인 말에는 안 뜬다
    @MainActor func testRomajiTypos() throws {
        let model = try XCTUnwrap(JapaneseModel.shared)
        func fixes(_ keys: String) -> [String] {
            let start = CACurrentMediaTime()
            let out = model.typoFixes(for: keys, slips: Suggestions.oneSlip(keys)).map(\.kana)
            print(String(format: "=====EVAL ROMAJI %@ → %@ %.1fms", keys, out.joined(separator: " "), (CACurrentMediaTime() - start) * 1000))
            return out
        }
        for (keys, kana) in [("arigstou", "ありがとう"), ("arigatougozaimasi", "ありがとうございます"), ("onegsishimasu", "おねがいします"),
                             ("daisuji", "だいすき"), ("yorosjiku", "よろしく"), ("ganbstte", "がんばって")] {
            XCTAssertEqual(fixes(keys).first, kana, keys)
        }
        for keys in ["arigatou", "ohayou", "kawaii", "daisuki", "arigat", "chutt", "hello", "github", "keyboard", "thank"] {
            XCTAssertEqual(fixes(keys), [], keys)
        }
        // 고르면 로마자가 고쳐지고, 이어서 확정된다
        let session = KeyboardViewController.makeSession(converter: nil, preferences: LanguagePreferences(order: [.japanese, .korean, .english]))
        let client = FakeClient()
        for c in "arigstou" { _ = session.handle(.letter(c), client: client) }
        session.retypeJapanese("arigatou", client: client)
        XCTAssertEqual(client.marked, "ありがとう")
        session.commitKana(client: client)
        XCTAssertEqual(client.text, "ありがとう")
    }
}

/// 글자 칸 흉내: 확정된 글 뒤에 치던 글이 붙는다
private final class FakeClient: TextClient {
    private(set) var text = ""
    private(set) var marked = ""
    private var all: NSString { (text + marked) as NSString }

    func setMarkedText(_ text: String) { marked = text }
    func setMarkedText(_ text: String, replacing range: NSRange) {
        self.text = all.replacingCharacters(in: range, with: "")
        marked = text
    }
    func insertText(_ text: String, replacing range: NSRange?) {
        if let range { self.text = all.replacingCharacters(in: range, with: text) } else { self.text += text }
        marked = ""
    }
    func selectedRange() -> NSRange { NSRange(location: all.length, length: 0) }
    func markedRange() -> NSRange {
        marked.isEmpty ? NSRange(location: NSNotFound, length: 0)
            : NSRange(location: (text as NSString).length, length: (marked as NSString).length)
    }
    func text(in range: NSRange) -> String? { NSMaxRange(range) <= all.length ? all.substring(with: range) : nil }
}
