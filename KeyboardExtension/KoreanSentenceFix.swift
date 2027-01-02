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
        """.split(whereSeparator: \.isWhitespace).map(String.init))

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
    /// 91% 를 맞히고 95% 는 후보에 있다, 멀쩡한 말은 안 바꾼다 (`knownMargin`).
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
    private static let knownMargin = -1.0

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

    /// 비싸진 → 비싸: 아는 말에 `auxiliaries` 가 붙은 것이면 앞말
    private static func stem(of w: String, _ model: KoreanModel) -> String? {
        guard w.count >= 3 else { return nil }
        for n in 2..<w.count {
            let head = String(w.prefix(n)), tail = String(w.dropFirst(n))
            if auxiliaries.contains(tail), Suggestions.joins(head, tail), model.isVocabularyWord(head) { return head }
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
