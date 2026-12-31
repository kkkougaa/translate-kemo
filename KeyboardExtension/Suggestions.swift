import SeamtypeCore
import UIKit

/// Korean and English suggestions for the bar, like the system keyboard's: corrections for a
/// typo, else completions. A typo with a fix found by one slip (a neighbor key, two keys swapped,
/// in English also a key too many or missing) is corrected on Space and punctuation, as are
/// English's dropped apostrophes (dont, im) and a lone i; that fix comes first.
/// Korean: iOS's spell checker has no Korean (it only completes), so a typo is a word missing
/// from SeamtypeCore's word lists, and fixes come from re-typing its keys with one slip.
/// English: UITextChecker's guesses and completions.
/// ponytail: one slip per word, no learning of words the user keeps; add a user dictionary
/// when names get "corrected".
@MainActor
struct Suggestions: Equatable {
    var words: [String] = []
    var autocorrect: String?
    /// 한국어 오타의 고칠 후보 전부, 앞말로 보아 그럴듯한 순 (뒷말까지 보고 다시 고를 때 쓴다)
    var fixes: [String] = []
    /// Each word's keys (a Korean word's 2-set keys), to tell which key a pick swapped.
    var keys: [String: String] = [:]

    private static let checker = UITextChecker()

    /// 키보드가 뜰 때 미리 한 번: 맞춤법 검사기는 처음 부를 때 사전을 읽느라 느려서, 첫 글자가 250ms 쯤 걸렸다
    static func warmUp() {
        for (word, language) in [("안녕", "ko_KR"), ("hel", "en_US")] {
            _ = checker.completions(forPartialWordRange: NSRange(location: 0, length: (word as NSString).length),
                                    in: word, language: language)
        }
        _ = checker.rangeOfMisspelledWord(in: "helo", range: NSRange(location: 0, length: 4), startingAt: 0, wrap: false, language: "en_US")
    }

    /// Keys next to each key on QWERTY (same row and the rows above and below).
    static let neighbors: [Character: String] = {
        let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"].map(Array.init)
        let offset: [Double] = [0, 0.5, 1.5] // each row's left edge, in keys
        var map: [Character: String] = [:]
        for (r, row) in rows.enumerated() {
            for (i, key) in row.enumerated() {
                let x = Double(i) + offset[r]
                map[key] = String(rows.indices.flatMap { r2 in
                    rows[r2].enumerated().filter { j, other in
                        other != key && abs(r2 - r) <= 1 && abs(Double(j) + offset[r2] - x) <= (r2 == r ? 1 : 0.5)
                    }.map(\.element)
                })
            }
        }
        return map
    }()

    /// The keys with one slip: each key swapped for a neighbor, two keys in the wrong order, or a
    /// key too many (pressed twice, or brushed on the way); `missing`: also each letter left out.
    static func oneSlip(_ keys: String, missing: Bool = false) -> [String] {
        // Avoid quadratic work for long tokens (URLs, identifiers, or a missing space).
        guard keys.count <= 64 else { return [] }
        let chars = Array(keys)
        var out: [String] = []
        for i in chars.indices {
            let lower = Character(chars[i].lowercased())
            for n in neighbors[lower] ?? "" {
                var c = chars
                c[i] = chars[i].isUppercase ? Character(n.uppercased()) : n
                out.append(String(c))
            }
            if i + 1 < chars.count, chars[i] != chars[i + 1] {
                var c = chars
                c.swapAt(i, i + 1)
                out.append(String(c))
            }
            if chars.count > 1 {
                var c = chars
                c.remove(at: i)
                out.append(String(c))
            }
        }
        if missing {
            for i in 0...chars.count {
                for letter in "abcdefghijklmnopqrstuvwxyz" {
                    var c = chars
                    c.insert(letter, at: i)
                    out.append(String(c))
                }
            }
        }
        return out
    }

    /// `before`: 바로 앞 단어 (KoreanContext.lastWord). 오타일 때만 묻는다.
    static func korean(word: String, keys: String, model: KoreanModel, before: () -> String = { KoreanContext.start }) -> Suggestions {
        // iOS's lexicon knows words our lists miss (눌려 was "fixed" to 물려, 버그를 to 버스를):
        // a word it can complete, or completes to itself, is a word, not a typo.
        let range = NSRange(location: 0, length: (word as NSString).length)
        let known = checker.completions(forPartialWordRange: range, in: word, language: "ko_KR") ?? []
        let completions = Array(known.filter { $0 != word }.prefix(2))
        guard word.count >= 2, !model.isVocabularyWord(word), known.isEmpty, !hasKnownStem(word, model),
              HangulComposer.compose(keys: keys)?.isBroken == false else { return Suggestions(words: completions) }
        // 앞말에 어울리고 자주 쓰는 말부터 (자료 파일이 없으면 예전처럼 음절이 흔한 순)
        var keysOf: [String: String] = [:]
        for k in oneSlip(keys) { if let w = HangulComposer.compose(keys: k)?.text, keysOf[w] == nil { keysOf[w] = k } }
        let words = keysOf.keys.filter { $0.count == word.count && model.isVocabularyWord($0) }
        let context = KoreanContext.shared, previous = words.count > 1 && context.isAvailable ? before() : ""
        let score = previous.isEmpty ? [:] : Dictionary(uniqueKeysWithValues: words.map { ($0, context.score($0, before: previous, model: model)) })
        let fixes = words
            .sorted { a, b in
                if let sa = score[a], let sb = score[b], sa != sb { return sa > sb }
                let (ka, kb) = (model.isKnownWord(a), model.isKnownWord(b))
                if ka != kb { return ka }
                let (sa, sb) = (syllableScore(a, model), syllableScore(b, model))
                return sa != sb ? sa > sb : a < b
            }
        return Suggestions(words: Array(fixes.prefix(2)), autocorrect: fixes.first, fixes: fixes, keys: keysOf)
    }

    /// 뒷말까지 보니 앞서 고른 `current` 보다 훨씬 어울리는 후보 (이미 써 넣은 글을 바꾸는 것이라 차이가 클 때만)
    static func better(than current: String, among fixes: [String], before: String, after: String, model: KoreanModel) -> String? {
        let context = KoreanContext.shared
        guard context.isAvailable else { return nil }
        let score = { (word: String) in context.score(word, before: before, after: after, model: model) }
        guard let best = fixes.map({ ($0, score($0)) }).max(by: { $0.1 < $1.1 }), best.0 != current,
              best.1 - score(current) > reviewMargin else { return nil }
        return best.0
    }
    static let reviewMargin = 0.5 // 채점: 맞게 바꾼 것 10 대 틀리게 바꾼 것 1

    /// translate-kemo: 두 군데 틀린 한국어 (스페이스에서만, 한 군데 실수로 못 찾았을 때).
    /// 옆 키·순서 바뀜·한 번 더 눌림을 두 번 겹쳐 만든 단어 중 앞말에 어울리고 많이 쓰는 것 하나.
    /// 너무 드문 단어(30번 미만)로는 안 바꾼다. 키 3~10개만 (길면 경우가 너무 많아 느려진다).
    /// 너무 고쳐서(장음 → 방금, 오타가 → 노아가) 조건을 세게: 친 글자에 실제로 거의 안 쓰는 음절이
    /// 있을 때만 (장·음·오·타·가처럼 흔한 음절로만 된 건 사전에 없어도 안 고친다), 조사·어미를 떼면
    /// 아는 낱말이면 안 고친다, iOS 사전이 아는 낱말도 안 고친다.
    static func koreanTwoSlips(word: String, keys: String, model: KoreanModel, before: String = KoreanContext.start) -> String? {
        guard (3...10).contains(keys.count), word.count >= 2, !model.isVocabularyWord(word),
              word.contains(where: { isOdd($0, model) }), !hasKnownStem(word, model),
              HangulComposer.compose(keys: keys)?.isBroken == false else { return nil }
        let range = NSRange(location: 0, length: (word as NSString).length)
        guard (checker.completions(forPartialWordRange: range, in: word, language: "ko_KR") ?? []).isEmpty else { return nil }
        var seen = Set<String>([keys])
        var best: (word: String, score: Double)?
        let context = KoreanContext.shared
        var tried = Set<String>()
        for k1 in oneSlip(keys) where seen.insert(k1).inserted {
            for k2 in oneSlip(k1) where seen.insert(k2).inserted {
                guard let w = HangulComposer.compose(keys: k2), w.strayJamo.isEmpty, w.text.count == word.count else { continue }
                let n = model.vocabularyCount(w.text)
                guard n >= 30, tried.insert(w.text).inserted else { continue }
                let score = context.isAvailable ? context.score(w.text, before: before, model: model) : log(Double(n))
                if score > (best?.score ?? -.infinity) { best = (w.text, score) }
            }
        }
        return best?.word
    }

    /// translate-kemo: 자주 쓰는 단어로는 못 고친 한국어 (스페이스에서만). 두 가지로 찾는다:
    /// 드문 단어 (고챠준다고 → 고쳐준다고), 그리고 앞말과 뒷말을 따로 고쳐 붙인 것 (쓰거싳은데 → 쓰고 + 싶은데,
    /// 고챠주냐 → 고쳐 + 주냐). 드문 단어 목록엔 사투리·오타도 있어서, 친 글에 이상한 음절이나 처음 보는 음절 짝이
    /// 있을 때만, 1등이 2등보다 세 배 넘게 그럴듯할 때만 고친다. 두 군데 틀린 건 이상한 음절이 있을 때만.
    static func koreanWide(word: String, keys: String, model: KoreanModel) -> String? {
        guard (2...12).contains(word.count), !model.isVocabularyWord(word), model.vocabularyCount(word) < 3,
              !hasKnownStem(word, model), HangulComposer.compose(keys: keys)?.isBroken == false else { return nil }
        let odd = word.contains { isOdd($0, model) }
        guard odd || model.hasUnseenPair(word) else { return nil }
        let count = { (w: String) in max(model.vocabularyCount(w), model.isVocabularyWord(w) ? 10 : 0) }
        let chars = Array(word)
        let splits = chars.count < 3 ? [] : (1..<chars.count).map { (String(chars[..<$0]), String(chars[$0...])) }
        // 그대로도 아는 말 둘을 붙인 것이면 (올라와버려) 오타가 아니다
        guard !splits.contains(where: { joins($0.0, $0.1) && count($0.0) >= 10 && count($0.1) >= 10 }) else { return nil }
        let range = NSRange(location: 0, length: (word as NSString).length)
        guard (checker.completions(forPartialWordRange: range, in: word, language: "ko_KR") ?? []).isEmpty else { return nil }

        // 실수 하나마다 3 을 뺀 로그 빈도
        var scores: [String: Double] = [:]
        func add(_ w: String, _ score: Double) { if w != word { scores[w] = max(scores[w] ?? -.infinity, score) } }
        for w in oneSlipWords(keys, length: word.count) {
            let n = model.vocabularyCount(w)
            if n >= 2 { add(w, log(Double(n)) - 3) }
        }
        for (head, tail) in splits {
            guard let headKeys = DubeolsikLayout.keys(for: head), let tailKeys = DubeolsikLayout.keys(for: tail) else { continue }
            func known(_ part: String, _ partKeys: String) -> [(word: String, slips: Int, count: Int)] {
                var out: [(word: String, slips: Int, count: Int)] = []
                let own = count(part)
                if own >= 10 { out.append((word: part, slips: 0, count: own)) }
                for w in oneSlipWords(partKeys, length: part.count) where w != part {
                    let n = count(w)
                    if n >= 10 { out.append((word: w, slips: 1, count: n)) }
                }
                return out
            }
            let heads = known(head, headKeys)
            guard !heads.isEmpty else { continue }
            let tails = known(tail, tailKeys)
            for h in heads {
                for t in tails where h.slips + t.slips <= (odd ? 2 : 1) && joins(h.word, t.word) {
                    add(h.word + t.word, log(Double(min(h.count, t.count)) * 0.05) - 3 * Double(h.slips + t.slips))
                }
            }
        }
        let best = scores.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(2)
        guard let first = best.first else { return nil }
        if let second = best.dropFirst().first, first.value - second.value < log(3) { return nil }
        return first.key
    }

    /// `keys` 에서 한 군데만 바꿔 나오는, 낱자가 안 남고 음절 수가 같은 말
    private static func oneSlipWords(_ keys: String, length: Int) -> Set<String> {
        Set(oneSlip(keys).compactMap { k in
            guard let c = HangulComposer.compose(keys: k), c.strayJamo.isEmpty, c.text.count == length else { return nil }
            return c.text
        })
    }

    /// 흔히 붙여 쓰는 앞말 + 뒷말인가: ~고 + 싶/있 (쓰고싶은데), ~아/어 + 주다·보다·버리다·놓다·두다·지다 (고쳐주냐)
    static func joins(_ head: String, _ tail: String) -> Bool {
        guard let last = head.last, let first = tail.first else { return false }
        if last == "고" { return "싶있".contains(first) }
        guard let value = last.unicodeScalars.first?.value, (0xAC00...0xD7A3).contains(value), (value - 0xAC00) % 28 == 0,
              [0, 1, 4, 5, 6, 9, 10, 14].contains((value - 0xAC00) % 588 / 28) else { return false } // ㅏㅐㅓㅔㅕㅘㅙㅝ
        return "주줘줬준줄줍줌봐봤보본볼봅놔놨놓뒀둬두둔둘버졌져지진질".contains(first)
    }

    /// Words one neighbor key away from a word that is itself fine, where `near` says the touch at
    /// that key lay close to the neighbor (Kej's nearby-key suggestions): offered, never put in.
    static func nearby(keys: String, korean: KoreanModel?, english: EnglishModel?, near: (Int, Character) -> Bool) -> Suggestions {
        guard (2...32).contains(keys.count) else { return Suggestions() }
        let chars = Array(keys)
        var words: [String] = [], keysOf: [String: String] = [:]
        for i in chars.indices {
            for n in neighbors[Character(chars[i].lowercased())] ?? "" where near(i, n) {
                var c = chars
                c[i] = chars[i].isUppercase ? Character(n.uppercased()) : n
                let k = String(c)
                let word: String?
                if let korean {
                    word = HangulComposer.compose(keys: k).map(\.text).flatMap { korean.isVocabularyWord($0) ? $0 : nil }
                } else {
                    word = english?.isCommonWord(k) == true ? k : nil
                }
                if let word, keysOf[word] == nil { keysOf[word] = k; words.append(word) }
            }
        }
        return Suggestions(words: Array(words.prefix(3)), keys: keysOf)
    }

    /// 거의 안 쓰는 음절 (자막·말뭉치에 없다시피 한 것: 쟝, 뭥, 녀ㄹ 같은 손가락 실수에서 나오는 것)
    /// 사전에 있는 낱말인가: 배운 고침도 이런 말이면 스페이스로 바꾸지 않고 후보로만 (예전 → 여전 처럼 둘 다 말인 것)
    static func isRealWord(_ word: String, korean: KoreanModel?) -> Bool {
        guard word.count >= 2 else { return false }
        if word.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) }) {
            guard let korean else { return false }
            return korean.isVocabularyWord(word) || korean.vocabularyCount(word) > 0 || hasKnownStem(word, korean)
        }
        let range = NSRange(location: 0, length: (word as NSString).length)
        return checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0, wrap: false, language: "en_US").location == NSNotFound
    }

    static func isOdd(_ syllable: Character, _ model: KoreanModel) -> Bool {
        !model.knowsSyllable(syllable) || model.syllableLogProbability(syllable) <= -10.5
    }

    /// 뒤에 붙은 조사·어미를 떼면 아는 낱말인가 (오타가 → 오타, 장음은 → 장음)
    static func hasKnownStem(_ word: String, _ model: KoreanModel) -> Bool {
        let endings = ["으로써", "에서는", "으로", "에서", "한테", "까지", "부터", "처럼", "보다", "이랑", "라고", "이라",
                       "가", "이", "는", "은", "를", "을", "에", "도", "로", "와", "과", "의", "만", "랑", "요", "야", "고", "지", "다", "께"]
        for e in endings where word.count > e.count && word.hasSuffix(e) {
            let stem = String(word.dropLast(e.count))
            if model.isVocabularyWord(stem) || model.vocabularyCount(stem) > 0 { return true }
        }
        return false
    }

    private static func syllableScore(_ word: String, _ model: KoreanModel) -> Double {
        word.reduce(0) { $0 + model.syllableLogProbability($1) }
    }

    /// The system keyboard's fixes that aren't spelling: an apostrophe left out, a lone i.
    /// Words that are also words without it (well, its, wont, ill, lets, wed, id) are left alone.
    static let apostrophes: [String: String] = [
        "i": "I", "im": "I'm", "ive": "I've",
        "dont": "don't", "doesnt": "doesn't", "didnt": "didn't", "isnt": "isn't", "arent": "aren't",
        "wasnt": "wasn't", "werent": "weren't", "cant": "can't", "couldnt": "couldn't",
        "shouldnt": "shouldn't", "wouldnt": "wouldn't", "havent": "haven't", "hasnt": "hasn't",
        "hadnt": "hadn't", "youre": "you're", "youve": "you've", "youll": "you'll", "theyre": "they're",
        "theyve": "they've", "thats": "that's", "whats": "what's", "theres": "there's",
        "shes": "she's", "hes": "he's", "itll": "it'll", "weve": "we've",
    ]

    /// `complete`: offer completions of a correct word; `correct`: look for the autocorrect fix.
    static func english(word: String, model: EnglishModel, complete: Bool = true, correct: Bool = true) -> Suggestions {
        if let fix = apostrophes[word.lowercased()], word != fix {
            // Capitalized as typed (Dont → Don't); I stays I.
            let cased = word.first?.isUppercase == true ? fix.prefix(1).uppercased() + fix.dropFirst() : fix
            return Suggestions(words: [cased], autocorrect: cased)
        }
        let range = NSRange(location: 0, length: (word as NSString).length)
        let typo = word.count >= 2 && !model.isKnownWord(word.lowercased())
            && checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0, wrap: false, language: "en_US").location != NSNotFound
        guard typo else { return Suggestions(words: complete ? completions(word, language: "en_US") : []) }
        let guesses = (checker.guesses(forWordRange: range, in: word, language: "en_US") ?? [])
            .filter { !$0.contains(" ") && !$0.contains("-") }
        guard correct else { return Suggestions(words: Array(guesses.prefix(2))) }
        // Only a guess one slip away is trusted for autocorrect; others are just offered.
        let slips = Set(oneSlip(word.lowercased(), missing: true))
        // Among those the most common word (SCOWL's level; teh is the, not tech), then one that
        // keeps every key typed (helo is hello, not help), then the spell checker's order.
        let typed = word.lowercased()
        let fix = guesses.enumerated().filter { slips.contains($0.element.lowercased()) }.min { a, b in
            func rank(_ g: String) -> (Int, Int) {
                (model.level(g.lowercased()) ?? 99, isSubsequence(typed, of: g.lowercased()) ? 0 : 1)
            }
            let (ra, rb) = (rank(a.element), rank(b.element))
            return ra != rb ? ra < rb : a.offset < b.offset
        }?.element
        let words = fix.map { fix in [fix] + guesses.filter { $0 != fix } } ?? guesses
        return Suggestions(words: Array(words.prefix(2)), autocorrect: fix)
    }

    nonisolated private static func isSubsequence(_ short: String, of long: String) -> Bool {
        var rest = Substring(long)
        for c in short {
            guard let i = rest.firstIndex(of: c) else { return false }
            rest = rest[rest.index(after: i)...]
        }
        return true
    }

    private static func completions(_ word: String, language: String) -> [String] {
        let range = NSRange(location: 0, length: (word as NSString).length)
        return (checker.completions(forPartialWordRange: range, in: word, language: language) ?? [])
            .filter { $0 != word }.prefix(2).map { $0 }
    }
}
