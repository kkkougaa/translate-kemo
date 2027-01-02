import Foundation
import SeamtypeCore

/// translate-kemo: 띄어쓰기 없이 이어 친 한국어의 오타 (더비씨진것같디 → 더비싸진것같다).
/// 글을 아는 단어들로 쪼개면서 (더 + 비싸진 + 것 + 같다) 조각마다 한 군데 실수까지 고쳐 보고, 앞말과 어울리는 정도를
/// 더해 가장 그럴듯한 길을 고른다. 친 그대로 아는 말로 다 쪼개지면 안 고치고, 고친 뒤에도 모르는 조각이 남으면 안 고친다.
/// 띄어쓰기는 친 대로 둔다. 숫자는 사전으로 만든 오타 모의실험에서 골랐다 (한 군데 실수 68% 맞음, 2% 틀림).
@MainActor
enum KoreanSentenceFix {
    private static let slipCost = -7.0
    /// 시프트를 빠뜨리거나 더 누른 것 (햇어 → 했어) 은 흔한 실수라 싸게
    private static let shiftCost = -4.0
    /// 모르는 조각: 음절마다, 그리고 조각마다
    private static let unknownSyllable = -9.0, unknownPiece = -3.0, brokenPiece = -6.0
    /// 친 그대로보다 이만큼 (로그) 그럴듯해야 고친다
    private static let gain = 4.0
    private static let longestWord = 6, beamWidth = 6

    /// 혼자 한 단어로 쓰는 한 음절. 아무 음절이나 단어로 보면 어떤 글이든 쪼개진다
    private static let single = Set("왜더다또안못잘좀꼭막참그이저내네너나난넌걔쟤뭐뭘것거걸게건수때데줄중듯만큼번개명시분일월년한두세네첫집돈밥술물말일옷책차방길몸손눈입앞뒤위옆밖속날밤낮해줘봐가와자썸헐짱".map(String.init))

    /// ~아/어 뒤에 붙어 한 단어처럼 쓰는 말 (비싸 + 진): 이렇게 만든 말은 사전에 없어도 아는 말이다
    private static let auxiliaries = Set("""
        진 져 졌어 졌다 졌네 졌는데 졌지 졌음 지네 지는 지고 지면 지니까 질 질까 짐 지게 진다 져서 져요 졌어요
        줘 준 줄 줘서 줬어 준다 주네 주냐 주는 주고 주면 줄게 줄래 줬네 줬는데 주세요
        봐 봤어 본 볼게 볼까 봐야 봐도 보고 봤는데 버려 버렸어 버린 놔 놨어 둬 뒀어
        지긴 지기 지기도 지기는 지길 지게도 지거나 지거든 지던 지더라 지던데 지잖아 지려고 지려면 지려나 지자 지자마자 지도록 지냐 지나 지죠 지나요 진다고 진다면 진다는 진데 진대 질게 질지 질수록 졌던 졌네요 졌나 졌냐 졌거든 졌으면 졌을 졌다고 졌더라 졌잖아 졌는지 졌습니다 집니다
        주긴 주기 주기도 주거나 주던 주더라 주잖아 주려고 주자 주냐 주나 주죠 주니 주니까 주셔서 주셨어 주신 주실 주시면 준다고 준다면 준대 줄까 줄지 줬던 줬나 줬냐 줬거든 줬으면 줬다 줬다고 줬더니 줬잖아 줬어요 줘요 줘도 줘라 줍니다
        보긴 보기 보기도 보니 보니까 보면 보자 보는 보는데 보던 보려고 보지 보죠 본다 볼래 볼게요 볼까요 봤다 봤네 봤던 봤지 봤더니 봤으면 봤어요 봐요 봐라 봐서 봅시다 보세요
        버리긴 버리고 버리는 버리면 버리자 버리네 버릴 버릴까 버렸다 버렸네 버렸는데 버렸지 버려서 버려요 버렸어요 놓고 놓은 놓을 놨는데 놨다 놨네 놔서 놔도 두고 두면 둘게 둔 둬서 둬야 뒀는데 뒀다
        봐야지 봐야겠다 봐야겠네 봐야겠어 봐야 봐야돼 줘야지 줘야겠다 줘야 줘야돼 줬음 줘봐 둬야지 둬야겠다 져야 져도
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// ~다 앞의 말에 그대로 붙는 어미 (배고프다 → 배고프긴). 사전에 없다고 멀쩡한 말을 고치지 않게
    private static let endings = ["긴", "기는", "기도", "기만", "던데", "던데요", "잖아", "잖아요"]

    private struct Path {
        var score = 0.0
        var words: [String] = []
        var slips = 0
        var unknown = 0
        /// 다음 단어의 앞말 (모르는 조각 뒤면 문장 처음으로)
        var last = KoreanContext.start
    }

    /// 글자 한 칸 (음절이나 깨진 낱자) 과 그 키
    private struct Unit {
        var character: Character
        var keys: String
        var isJamo: Bool { !("가"..."힣").contains(character) }
    }

    /// `keys`: 친 두벌식 키. 깨진 낱자가 섞여도 (안녕하세ㅛ, ㄱ마워) 고치고, 앞뒤의 ㅋㅋ·ㅠㅠ·ㄹㅇ 은 그대로 둔다.
    static func fix(keys: String, before: String = KoreanContext.start, model: KoreanModel) -> String? {
        let context = KoreanContext.shared
        guard context.isAvailable, keys.count <= 50, let composed = HangulComposer.compose(keys: keys),
              !model.isVocabularyWord(composed.text) else { return nil }
        guard let (units, head, tail) = split(composed.text) else { return nil }
        let broken = units.contains(where: \.isJamo)
        guard (broken ? 2 : 3)...14 ~= units.count, units.filter(\.isJamo).count <= 2 else { return nil }

        let score = scorer(model)
        guard let own = paths(units, before: before, fixing: false, model: model, score: score).first, own.unknown > 0 else { return nil }
        let found = paths(units, before: before, fixing: true, model: model, score: score)
        guard let fixed = found.first, fixed.slips > 0, fixed.unknown == 0, fixed.slips <= max(1, units.count / 3),
              broken || fixed.words.count >= 2 || stem(of: fixed.words[0], model) != nil,
              fixed.score - own.score >= gain else { return nil }
        let text = fixed.words.joined()
        // 비슷하게 그럴듯한 다른 글이 있으면 안 고친다
        if let other = found.first(where: { $0.words.joined() != text }), fixed.score - other.score < (broken ? 2 : 1.1) { return nil }
        return head + text + tail
    }

    /// 친 글을 글자 칸으로: 앞의 초성체와 끝의 ㅋㅋ·ㅠㅠ 는 떼어 둔다
    private static func split(_ text: String) -> (units: [Unit], head: String, tail: String)? {
        var units: [Unit] = []
        for c in text {
            guard let k = DubeolsikLayout.keys(for: String(c)) ?? jamoKeys[c] else { return nil }
            units.append(Unit(character: c, keys: k))
        }
        // 끝의 채팅 낱자는 떼어 두었다가 다시 붙인다
        var tail = ""
        while let last = units.last, last.isJamo, KoreanModel.chatJamo.contains(last.character) {
            tail = String(last.character) + tail
            units.removeLast()
        }
        if tail.count == 1, !"ㅋㅎㅠㅜ".contains(tail), let k = jamoKeys[Character(tail)] { // 혼자 남은 자음은 오타다
            units.append(Unit(character: Character(tail), keys: k))
            tail = ""
        }
        // 다ㅋㅋ 를 이어 치면 닼ㅋ 이 된다: 받침으로 붙은 것도 떼어 낸다
        if let first = tail.first, "ㅋㅎ".contains(first), let key = jamoKeys[first], let last = units.last, !last.isJamo,
           last.keys.hasSuffix(key), last.keys.count > 2,
           let open = HangulComposer.compose(keys: String(last.keys.dropLast())), open.strayJamo.isEmpty, open.text.count == 1 {
            units[units.count - 1] = Unit(character: Character(open.text), keys: String(last.keys.dropLast()))
            tail = String(first) + tail
        }
        // 앞의 초성체 (ㄹㅇ맛잇다). 뒤가 조사·어미면 (ㄱㅊ은데) 통째로 한 단어라 둔다
        let lead = units.prefix { $0.isJamo }.count
        var head = ""
        if lead >= 2 {
            head = String(units.prefix(lead).map(\.character))
            units.removeFirst(lead)
            guard let next = units.first, !"은는음임".contains(next.character) else { return nil }
        }
        return (units, head, tail)
    }

    private static func scorer(_ model: KoreanModel) -> (String, String) -> Double {
        let context = KoreanContext.shared
        var scores: [String: Double] = [:]
        return { (w: String, previous: String) -> Double in
            let key = previous + " " + w
            if let s = scores[key] { return s }
            var s = context.score(w, before: previous, model: model)
            if model.vocabularyCount(w) == 0, !model.isVocabularyWord(w), let stem = stem(of: w, model) {
                s = max(s, context.score(stem, before: previous, model: model) - 3)
            }
            scores[key] = s
            return s
        }
    }

    /// 한글 글의 두벌식 키 (홀로 있는 낱자도)
    static func keys(of text: String) -> String? {
        var out = ""
        for c in text {
            guard let k = DubeolsikLayout.keys(for: String(c)) ?? jamoKeys[c] else { return nil }
            out += k
        }
        return out
    }

    /// 사람이 틀렸다고 짚은 어절의 고침: 가장 그럴듯한 것과 (아는 말인데 더 나은 게 없으면 nil) 후보 넷까지.
    /// 저절로 고칠 때와 달리 빠뜨린 키를 늘 넣어 보고, 비슷한 후보가 있어도 1등을 고른다. 모의실험: 한 군데 틀린 말의
    /// 90% 쯤 맞히고 96% 는 후보에 있다. 아는 말로 읽히는 오타 (고쳐자긴하네요) 도 85% 쯤 바꾸고,
    /// 멀쩡한 말을 짚으면 4% 쯤 잘못 바꾼다 (`knownMargin`; 원래 글이 막대 맨 앞에 뜬다).
    static func suggest(keys: String, before: String, after: String?, model: KoreanModel) -> (best: String?, all: [String]) {
        guard KoreanContext.shared.isAvailable, keys.count <= 50, let text = HangulComposer.compose(keys: keys)?.text,
              let (units, head, tail) = split(text), (1...14).contains(units.count) else { return (nil, []) }
        let score = scorer(model), typed = String(units.map(\.character))
        guard let own = paths(units, before: before, after: after, fixing: false, bold: true, model: model, score: score).first else { return (nil, []) }
        var all: [String] = [], top: Path?
        for path in paths(units, before: before, after: after, fixing: true, bold: true, model: model, score: score) {
            let word = path.words.joined()
            guard path.unknown == 0, path.slips > 0, path.slips <= max(2, units.count / 2), word != typed, !all.contains(word) else { continue }
            if top == nil { top = path }
            all.append(word)
            if all.count == 4 { break }
        }
        guard let top else { return (nil, []) }
        let sure = own.unknown > 0 || top.score - own.score >= knownMargin
        return (sure ? head + all[0] + tail : nil, all.map { head + $0 + tail })
    }
    private static let knownMargin = -4.0

    /// 영어로 판단됐지만 깨진 한글일 수 있는 키인가
    static func isMisreadKorean(_ keys: String, english: EnglishModel) -> Bool {
        keys.count >= 6 && keys.allSatisfy { $0.isASCII && $0.isLetter } && !english.isKnownWord(keys.lowercased())
            && english.averageLogProbability(keys.lowercased()) < -3.5
    }

    private static let jamoKeys: [Character: String] = {
        var map: [Character: String] = [:]
        for k in "qwertyuiopasdfghjklzxcvbnmQWERTOP" {
            if let jamo = DubeolsikLayout.jamo(for: k), map[jamo] == nil { map[jamo] = String(k) }
        }
        return map
    }()

    /// 그럴듯하게 쪼갠 길들, 좋은 것부터. 자리마다 점수 높은 `beamWidth` 개만 이어 간다
    private static func paths(_ units: [Unit], before: String, after: String? = nil, fixing: Bool, bold: Bool = false, model: KoreanModel,
                              score: (String, String) -> Double) -> [Path] {
        var beams = [[String: Path]](repeating: [:], count: units.count + 1)
        beams[0][before] = Path(last: before)
        for i in units.indices {
            let states = beams[i].sorted { $0.value.score != $1.value.score ? $0.value.score > $1.value.score : $0.key < $1.key }.prefix(beamWidth)
            guard !states.isEmpty else { continue }
            for j in (i + 1)...min(units.count, i + longestWord) {
                let span = units[i..<j], piece = String(span.map(\.character)), broken = span.contains(where: \.isJamo)
                var options: [(word: String, cost: Double, slips: Int, unknown: Int)] = []
                if !broken, isWord(piece, model) {
                    options.append((word: piece, cost: 0, slips: 0, unknown: 0))
                } else if j - i <= 4 {
                    options.append((word: piece, cost: unknownSyllable * Double(j - i) + unknownPiece + (broken ? brokenPiece : 0), slips: 0, unknown: 1))
                }
                if fixing, j - i > 1 { // 한 음절짜리는 이웃이 너무 많아 안 고친다
                    for (w, cost) in neighbors(of: piece, keys: span.map(\.keys).joined(), broken: broken, free: broken || bold) where isWord(w, model) {
                        options.append((word: w, cost: cost, slips: 1, unknown: 0))
                    }
                }
                for (_, path) in states {
                    let previous = path.last
                    for o in options {
                        var total = path.score + o.cost + (o.unknown > 0 ? 0 : score(o.word, previous))
                        if let after, j == units.count, o.unknown == 0 { total += 0.7 * score(after, o.word) }
                        let last = o.unknown > 0 ? KoreanContext.start : o.word
                        // 후보를 여럿 낼 때는 끝 단어가 같은 길도 따로 둔다
                        let key = bold ? (path.words + [o.word]).joined(separator: " ") + (o.unknown > 0 ? "?" : "") : last
                        if let held = beams[j][key], held.score >= total { continue }
                        beams[j][key] = Path(score: total, words: path.words + [o.word],
                                             slips: path.slips + o.slips, unknown: path.unknown + o.unknown, last: last)
                    }
                }
            }
        }
        return beams[units.count].values.sorted { $0.score != $1.score ? $0.score > $1.score : $0.words.joined() < $1.words.joined() }
    }

    private static func isWord(_ w: String, _ model: KoreanModel) -> Bool {
        if w.count == 1 { return single.contains(w) }
        return model.isVocabularyWord(w) || w.count >= 3 && (model.vocabularyCount(w) >= 3 || stem(of: w, model) != nil)
    }

    /// 비싸진 → 비싸, 배고프긴 → 배고프다: 아는 말에 `auxiliaries` 나 `endings` 가 붙은 것이면 그 말
    private static func stem(of w: String, _ model: KoreanModel) -> String? {
        guard w.count >= 3 else { return nil }
        for n in 2..<w.count {
            let head = String(w.prefix(n)), tail = String(w.dropFirst(n))
            if auxiliaries.contains(tail), Suggestions.joins(head, tail), model.isVocabularyWord(head) { return head }
        }
        for ending in endings where w.hasSuffix(ending) && w.count > ending.count {
            let base = w.dropLast(ending.count) + "다"
            if model.isVocabularyWord(String(base)) { return String(base) }
        }
        return nil
    }

    /// 한 군데 실수를 되돌린 말들과 그 값. 깨진 조각이면 빠뜨린 키도 넣어 보고, 글자 수가 달라져도 된다
    private static func neighbors(of piece: String, keys: String, broken: Bool, free: Bool) -> [String: Double] {
        var out: [String: Double] = [:]
        func add(_ k: String, _ cost: Double) {
            guard let c = HangulComposer.compose(keys: k), c.strayJamo.isEmpty, c.text != piece,
                  free ? c.text.count >= (broken ? 2 : 1) : c.text.count == piece.count else { return }
            out[c.text] = max(out[c.text] ?? -.infinity, cost)
        }
        for k in Suggestions.oneSlip(keys) { add(k, slipCost) }
        let chars = Array(keys)
        for i in chars.indices where "qwertop".contains(chars[i].lowercased()) {
            var c = chars
            c[i] = Character(chars[i].isUppercase ? chars[i].lowercased() : chars[i].uppercased())
            add(String(c), shiftCost)
        }
        if free, piece.count <= (broken ? 5 : 4) {
            for i in 0...chars.count {
                for letter in "qwertyuiopasdfghjklzxcvbnmQWERTOP" {
                    var c = chars
                    c.insert(letter, at: i)
                    add(String(c), slipCost)
                }
            }
        }
        return out
    }
}
