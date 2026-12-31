/// 자주 쓰는 일본어 인사·대화 문구: 앞부분만 쳐도 (ありがとうござ) 끝까지 (ありがとうございます) 추천한다.
/// azooKey 의 예측은 낱말 단위라 "ありがとうござい" 에서 끊긴다.
enum JapanesePhrases {
    /// 읽기와 적는 꼴. 같은 앞부분이면 먼저 적은 것이 먼저 나온다.
    static let all: [(reading: String, text: String)] = """
    ありがとうございます
    ありがとうございました
    おはようございます
    おめでとうございます
    あけましておめでとうございます/明けましておめでとうございます
    ことしもよろしくおねがいします/今年もよろしくお願いします
    よいおとしを/良いお年を
    おたんじょうびおめでとうございます/お誕生日おめでとうございます
    おたんじょうびおめでとう/お誕生日おめでとう
    おつかれさまです/お疲れ様です
    おつかれさまでした/お疲れ様でした
    よろしくおねがいします/よろしくお願いします
    よろしくおねがいいたします/よろしくお願いいたします
    おねがいします/お願いします
    おねがいいたします/お願いいたします
    おせわになっております/お世話になっております
    おせわになりました/お世話になりました
    すみませんでした
    もうしわけございません/申し訳ございません
    もうしわけありません/申し訳ありません
    ごめんなさい
    しつれいします/失礼します
    しつれいしました/失礼しました
    しょうちしました/承知しました
    かしこまりました
    りょうかいです/了解です
    りょうかいしました/了解しました
    わかりました/分かりました
    わかりません/分かりません
    いただきます
    いただきました
    ごちそうさまでした/ご馳走様でした
    いってきます/行ってきます
    いってらっしゃい/行ってらっしゃい
    ただいま
    おかえりなさい
    おやすみなさい
    こんにちは
    こんばんは
    はじめまして/初めまして
    おひさしぶりです/お久しぶりです
    ひさしぶりです/久しぶりです
    おまたせしました/お待たせしました
    おじゃまします/お邪魔します
    だいじょうぶです/大丈夫です
    だいじょうぶですか/大丈夫ですか
    どういたしまして
    とんでもないです
    がんばってください/頑張ってください
    がんばります/頑張ります
    きをつけてください/気をつけてください
    おきをつけて/お気をつけて
    おだいじに/お大事に
    たのしみにしています/楽しみにしています
    たのしみにしてます/楽しみにしてます
    うれしいです/嬉しいです
    たのしかったです/楽しかったです
    おいしかったです/美味しかったです
    かわいいです/可愛いです
    なるほどです
    そうなんですね
    そうですね
    おもしろいです/面白いです
    どうぞよろしくおねがいします/どうぞよろしくお願いします
    ごかくにんおねがいします/ご確認お願いします
    ごかくにんください/ご確認ください
    ごれんらくください/ご連絡ください
    """.split(separator: "\n").map { line in
        let parts = line.split(separator: "/")
        return (String(parts[0]), String(parts[parts.count - 1]))
    }

    static let readings = Set(all.map(\.reading))

    /// `kana` 를 끝까지 이은 문구 (많아야 `limit` 개). 문장 속에서 시작해도 (ほんとうにありがとうござ) 네 글자부터는 찾는다:
    /// `head` 가 그 앞부분이다.
    static func completions(of kana: String, limit: Int = 2) -> [(head: String, text: String)] {
        let kana = String(kana.reversed().drop { $0.isASCII && $0.isLetter }.reversed()) // ございm 처럼 치다 만 로마자는 뺀다
        guard kana.count >= 3 else { return [] }
        let chars = Array(kana)
        for start in 0...(chars.count - 3) where start == 0 || chars.count - start >= 4 {
            let tail = String(chars[start...])
            let found = all.filter { $0.reading.count > tail.count && $0.reading.hasPrefix(tail) }
            if !found.isEmpty { return found.prefix(limit).map { (String(chars[..<start]), $0.text) } }
        }
        return []
    }

    /// `text` 가 `phrase` 를 활용형 중간에서 끊은 것인가 (ありがとうござい, 失礼し, いただきまし): 추천할 말이 아니다.
    static func isCut(_ text: String, of phrase: String) -> Bool {
        text.hasSuffix("ござる") || phrase.hasPrefix(text) && ["す", "ます", "た", "ました", "ません"].contains(String(phrase.dropFirst(text.count)))
    }
}
