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
    private static let unknownSyllable = -9.0, unknownPiece = -3.0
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
    }

    static func fix(_ word: String, before: String = KoreanContext.start, model: KoreanModel) -> String? {
        let context = KoreanContext.shared
        guard context.isAvailable, (3...14).contains(word.count), !model.isVocabularyWord(word),
              word.unicodeScalars.allSatisfy({ (0xAC00...0xD7A3).contains($0.value) }) else { return nil }
        let chars = Array(word)
        var scores: [String: Double] = [:]
        let score = { (w: String, previous: String) -> Double in
            let key = previous + " " + w
            if let s = scores[key] { return s }
            var s = context.score(w, before: previous, model: model)
            if model.vocabularyCount(w) == 0, !model.isVocabularyWord(w), let stem = stem(of: w, model) {
                s = max(s, context.score(stem, before: previous, model: model) - 3)
            }
            scores[key] = s
            return s
        }
        let own = best(chars, before: before, fixing: false, model: model, score: score)
        guard let own, own.unknown > 0,
              let fixed = best(chars, before: before, fixing: true, model: model, score: score),
              fixed.slips > 0, fixed.unknown == 0, fixed.slips <= max(1, chars.count / 3),
              fixed.words.count >= 2 || stem(of: fixed.words[0], model) != nil,
              fixed.score - own.score >= gain else { return nil }
        return fixed.words.joined()
    }

    /// 가장 그럴듯하게 쪼갠 길. 자리마다 점수 높은 `beamWidth` 개만 이어 간다
    private static func best(_ chars: [Character], before: String, fixing: Bool, model: KoreanModel,
                             score: (String, String) -> Double) -> Path? {
        var beams = [[String: Path]](repeating: [:], count: chars.count + 1)
        beams[0][before] = Path()
        for i in chars.indices {
            let states = beams[i].sorted { $0.value.score != $1.value.score ? $0.value.score > $1.value.score : $0.key < $1.key }.prefix(beamWidth)
            guard !states.isEmpty else { continue }
            for j in (i + 1)...min(chars.count, i + longestWord) {
                let piece = String(chars[i..<j])
                var options: [(word: String, cost: Double, slips: Int, unknown: Int)] = []
                if isWord(piece, model) {
                    options.append((word: piece, cost: 0, slips: 0, unknown: 0))
                } else if j - i <= 4 {
                    options.append((word: piece, cost: unknownSyllable * Double(j - i) + unknownPiece, slips: 0, unknown: 1))
                }
                if fixing, j - i > 1 { // 한 음절짜리는 이웃이 너무 많아 안 고친다
                    for (w, cost) in neighbors(of: piece) where isWord(w, model) {
                        options.append((word: w, cost: cost, slips: 1, unknown: 0))
                    }
                }
                for (previous, path) in states {
                    for o in options {
                        let total = path.score + o.cost + (o.unknown > 0 ? 0 : score(o.word, previous))
                        let key = o.unknown > 0 ? KoreanContext.start : o.word
                        if let held = beams[j][key], held.score >= total { continue }
                        beams[j][key] = Path(score: total, words: path.words + [o.word],
                                             slips: path.slips + o.slips, unknown: path.unknown + o.unknown)
                    }
                }
            }
        }
        return beams[chars.count].values.max { $0.score < $1.score }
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

    /// 한 군데 실수를 되돌린 말들과 그 값
    private static func neighbors(of piece: String) -> [String: Double] {
        guard let keys = DubeolsikLayout.keys(for: piece) else { return [:] }
        var out: [String: Double] = [:]
        func add(_ k: String, _ cost: Double) {
            guard let c = HangulComposer.compose(keys: k), c.strayJamo.isEmpty, c.text != piece, c.text.count == piece.count else { return }
            out[c.text] = max(out[c.text] ?? -.infinity, cost)
        }
        for k in Suggestions.oneSlip(keys) { add(k, slipCost) }
        let chars = Array(keys)
        for i in chars.indices where "qwertop".contains(chars[i].lowercased()) {
            var c = chars
            c[i] = Character(chars[i].isUppercase ? chars[i].lowercased() : chars[i].uppercased())
            add(String(c), shiftCost)
        }
        return out
    }
}
