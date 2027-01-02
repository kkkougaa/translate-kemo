import Foundation
import SeamtypeCore

/// translate-kemo: 커서가 있는 어절 하나 고치기 (AI 버튼 왼쪽의 연필). 스페이스에서 저절로 고칠 때와 달리 사람이 틀렸다고
/// 짚어 준 것이라 과감하게 고치고, 앞말과 뒷말을 함께 본다. 키보드 안에서만 한다.
@MainActor
enum CaretFix {
    struct Word: Equatable {
        /// 커서 왼쪽·오른쪽에 있는 어절 조각 (문장부호 포함)
        var left: String, right: String
        /// 앞뒤 문장부호와 그 사이의 고칠 말
        var head: String, core: String, tail: String
        /// 바로 앞 단어와 뒤 단어 (없으면 nil)
        var before: String, after: String?
        var whole: String { left + right }
    }

    nonisolated static func find(before: String, after: String) -> Word? {
        let left = String(before.reversed().prefix { !$0.isWhitespace }.reversed())
        let right = String(after.prefix { !$0.isWhitespace })
        let whole = left + right
        guard (2...40).contains(whole.count) else { return nil }
        if right.isEmpty, left.last?.isLetter != true { return nil } // 방금 "갔다." 를 친 자리
        let inner = whole.drop { !$0.isLetter }
        let head = String(whole.prefix(whole.count - inner.count))
        let tail = String(inner.reversed().prefix { !$0.isLetter }.reversed())
        let core = String(inner.dropLast(tail.count))
        guard core.count >= 2, core.allSatisfy({ isHangul($0) }) || core.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == "'") }) else { return nil }
        let rest = after.dropFirst(right.count).drop { $0 == " " }
        let next = String(rest.prefix { ("가"..."힣").contains($0) })
        return Word(left: left, right: right, head: head, core: core, tail: tail,
                    before: head.isEmpty ? KoreanContext.lastWord(of: String(before.dropLast(left.count))) : KoreanContext.start,
                    after: tail.isEmpty && !next.isEmpty ? next : nil)
    }

    nonisolated private static func isHangul(_ c: Character) -> Bool { ("가"..."힣").contains(c) || ("ㄱ"..."ㅣ").contains(c) }

    /// 바로 넣을 것 (자신 없으면 nil) 과 그다음 후보들
    static func fixes(for word: Word, korean: KoreanModel, english: EnglishModel) -> (best: String?, others: [String]) {
        let core = word.core
        var best: String?, list: [String] = []
        func add(_ words: [String]) { for w in words where w != core && !list.contains(w) { list.append(w) } }
        if core.first.map(isHangul) == true {
            guard let keys = KoreanSentenceFix.keys(of: core) else { return (nil, []) }
            // 낱자가 떨어져 있는 말 (실ㅎ어): 다시 합치기만 하면 된다 (싫어)
            let joined = HangulComposer.compose(keys: keys).flatMap { $0.strayJamo.isEmpty ? $0.text : nil } ?? core
            if joined != core, korean.isVocabularyWord(joined) { best = joined }
            if let spell = KoreanSpellFix.fix(joined) { best = spell }
            // 영어를 한글로 친 것 (ㅗ디ㅣㅐ → hello)
            if HangulComposer.compose(keys: keys)?.isBroken == true, keys.count >= 3, english.isKnownWord(keys.lowercased()) { best = best ?? keys }
            let found = KoreanSentenceFix.suggest(keys: keys, before: word.before, after: word.after, model: korean)
            best = best ?? found.best ?? (joined != core ? joined : nil)
            add([joined])
            add(found.all)
        } else {
            // 한글을 영어로 친 것 (dkssud → 안녕)
            if !english.isKnownWord(core.lowercased()), let hangul = HangulComposer.compose(keys: core), hangul.strayJamo.isEmpty,
               korean.isVocabularyWord(hangul.text) { best = hangul.text }
            let found = Suggestions.english(word: core, model: english, complete: false)
            best = best ?? found.autocorrect ?? found.words.first
            add(found.words)
        }
        if best == core { best = nil }
        return (best, Array(list.filter { $0 != best }.prefix(3)))
    }
}

extension CaretFix.Word {
    /// 방금 넣은 글: 커서는 그 끝에 있다
    init(placed text: String) {
        self.init(left: text, right: "", head: "", core: text, tail: "", before: "", after: nil)
    }
}
