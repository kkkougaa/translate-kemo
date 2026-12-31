import Foundation

/// translate-kemo: 로마자를 잘못 친 일본어의 바른 읽기 (arigstou → ありがとう). 후보로만 띄우고 저절로 바꾸지 않는다.
extension JapaneseModel {
    public struct TypoFix: Equatable, Sendable {
        public let keys: String
        public let kana: String
    }

    /// 읽기가 얼마나 일본어다운지 (로그 확률): 가나가 이어지는 모양, 아는 단어면 그 빈도, 자주 쓰는 문구면 높은 값 중 큰 것
    private func plausibility(_ kana: String) -> Double {
        var score = logProbability(kana: kana, partial: false)
        if let word = wordLogProbability(kana) { score = max(score, word) }
        if JapanesePhrases.readings.contains(kana) { score = max(score, -6) }
        return score
    }

    /// `slips` (친 키를 한 군데씩 바꾼 것들) 중 가장 그럴듯한 읽기, 많아야 둘. 친 그대로 아는 말이거나
    /// 바꿔도 훨씬 (e^5 배) 나아지지 않으면 없다. 읽기가 깨졌으면 (arigsとう) 조금 낯선 말까지 받는다.
    public func typoFixes(for keys: String, slips: [String]) -> [TypoFix] {
        guard (5...24).contains(keys.count), keys.allSatisfy({ ("a"..."z").contains($0) }) else { return [] }
        // 아직 모음을 기다리는 글자는 오타가 아니다 (arigat): n 으로 끝난 건 ん 으로 본다
        let typing = RomajiComposer.compose(keys, partial: true)
        guard typing.pending.isEmpty || typing.pending == "n" || typing.strayLetters > 0 else { return [] }
        let own = RomajiComposer.compose(keys)
        if own.isClean, isKnownWord(own.text) || JapanesePhrases.readings.contains(own.text) { return [] }
        var best: [String: (keys: String, score: Double)] = [:]
        for slip in slips {
            let c = RomajiComposer.compose(slip)
            guard c.isClean, c.text.count >= 2, c.text != own.text, best[c.text] == nil else { continue }
            best[c.text] = (slip, plausibility(c.text))
        }
        let ranked = best.sorted { $0.value.score != $1.value.score ? $0.value.score > $1.value.score : $0.key < $1.key }
        guard let top = ranked.first,
              top.value.score / Double(top.key.count) >= (own.isClean ? -3.2 : -3.8),
              !own.isClean || top.value.score - plausibility(own.text) >= 5 else { return [] }
        return ranked.prefix(2).filter { $0.value.score > top.value.score - 3 }.map { TypoFix(keys: $0.value.keys, kana: $0.key) }
    }
}
