import Foundation

/// 자주 틀리는 한국어 맞춤법 (translate-kemo). 오타 교정(한 키 실수)과 따로, 소리 나는 대로 쓴 말을 고친다.
/// 스페이스·문장부호에서 바꾸고, 바로 ⌫ 하면 되돌리며 다음부턴 안 바꾼다 (PersonalFixes.veto).
/// 문맥 없이는 정할 수 없는 것(되/돼 일반, 안/않 일반, 낫/났, 가르치다/가리키다, 바래/바라)은 넣지 않았다.
enum KoreanSpellFix {
    /// 단어 통째로
    static let words: [String: String] = [
        "몇일": "며칠", "몇일이": "며칠이", "몇일만에": "며칠 만에", "몇일째": "며칠째",
        "어떻해": "어떡해", "어떻게해": "어떡해", "어떻하지": "어떡하지", "어떻해요": "어떡해요",
        "금새": "금세", "오랫만에": "오랜만에", "오랫만": "오랜만",
        "왠만하면": "웬만하면", "왠만한": "웬만한", "왠만큼": "웬만큼", "왠일": "웬일", "왠일이야": "웬일이야",
        "웬지": "왠지", "구지": "굳이", "궂이": "굳이", "어짜피": "어차피", "일부로": "일부러",
        "희안하다": "희한하다", "희안한": "희한한", "희안하네": "희한하네", "역활": "역할", "역활을": "역할을",
        "설겆이": "설거지", "설겆이를": "설거지를", "설레임": "설렘", "하마트면": "하마터면", "짜집기": "짜깁기",
        "깨끗히": "깨끗이", "틈틈히": "틈틈이", "일일히": "일일이", "곰곰히": "곰곰이", "번번히": "번번이",
        "따뜻히": "따뜻이", "버젓히": "버젓이", "느긋히": "느긋이", "꼼꼼이": "꼼꼼히", "솔직이": "솔직히",
        "조용이": "조용히", "가만이": "가만히", "어의없다": "어이없다", "어의없네": "어이없네", "어의없어": "어이없어",
        "어의가": "어이가", "뵈요": "봬요", "뵜어요": "뵀어요", "뵈요!": "봬요!",
        "아니예요": "아니에요", "아니였다": "아니었다", "아니였어": "아니었어", "아니였는데": "아니었는데",
        "째째하다": "쩨쩨하다", "넓직한": "널찍한", "넓다랗다": "널따랗다", "얇다랗다": "얄따랗다",
        "무릎쓰고": "무릅쓰고", "들어나다": "드러나다", "들어났다": "드러났다", "들어나는": "드러나는",
        "되요": "돼요", "되서": "돼서", "안되요": "안 돼요", "안되서": "안 돼서", "됬다": "됐다",
        "내꺼": "내 거", "제꺼": "제 거", "우리꺼": "우리 거",
        "몇번": "몇 번", "할수있어": "할 수 있어", "할수없어": "할 수 없어", "할수있다": "할 수 있다",
        "문안하다": "무난하다", "문안한": "무난한", "건내다": "건네다", "건내줘": "건네줘", "건냈다": "건넸다",
        "곱배기": "곱빼기", "육계장": "육개장", "찌게": "찌개", "김치찌게": "김치찌개", "된장찌게": "된장찌개",
        "떡볶기": "떡볶이", "삼가하다": "삼가다", "삼가해": "삼가",
        "눈쌀": "눈살", "잠궜다": "잠갔다", "잠궈": "잠가", "담궜다": "담갔다", "담궈": "담가",
        "치뤘다": "치렀다", "치뤄": "치러", "바꼈다": "바뀌었다", "바꼈어": "바뀌었어",
    ]

    /// 신조어·채팅 말 (자막 단어 목록에 없어서 오타로 고쳐지던 것). 바른 말 쪽도 같이 넣는다.
    static let newWords: Set<String> = Set("""
        갑분싸 킹받네 킹받아 킹받는다 킹정 존맛 존맛탱 핵꿀잼 꿀잼 노잼 개꿀 개웃겨 개웃기네 레게노 레전드 점메추 저메추
        뇌절 억까 억텐 찐텐 찐친 인싸 아싸 핵인싸 생파 엄근진 롬곡 댕댕이 냥이 집사 혼밥 혼술 소확행 워라밸 케미 썸 썸남 썸녀
        플렉스 국룰 내돈내산 오운완 갓생 갓벽 중꺾마 스불재 알잘딱깔센 어쩔티비 저쩔티비 웃프다 웃프네 헐 대박 짱 쩐다 쩔어
        극혐 꿀팁 꿀템 득템 현타 멘붕 빡세 빡세다 빡치네 빡쳐 넘사벽 금사빠 사바사 케바케 복세편살 낄끼빠빠 얼죽아 아아 뜨아
        스벅 맥날 버카충 갑툭튀 듣보잡 안물안궁 할많하않 반모 쿨거 택포 당근 존잘 존예 훈남 훈녀 여친 남친 베프 절친
        ㄱㅊ은데 ㄱㅊ아 ㄱㅊ음 ㅇㅋ요 ㅇㅇ요 ㄱㅅ합니다 ㅈㅅ합니다
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    static var knownWords: Set<String> { newWords.union(words.values) }

    /// 단어 안 어디든 (그 자체로 틀린 글자 묶음)
    private static let anywhere: [(String, String)] = [
        ("됬", "됐"), ("몇일", "며칠"), ("어떻해", "어떡해"), ("오랫만", "오랜만"), ("왠일", "웬일"), ("왠만", "웬만"),
        ("희안", "희한"), ("역활", "역할"), ("설겆이", "설거지"),
    ]

    /// 끝말 (단어가 이걸로 끝날 때)
    private static let endings: [(String, String)] = [
        ("이였다", "이었다"), ("이였어", "이었어"), ("이였는데", "이었는데"), ("이였지", "이었지"), ("이였고", "이었고"),
        ("이였어요", "이었어요"), ("이예요", "이에요"),
    ]

    /// 고칠 게 있으면 고친 단어, 없으면 nil. `word` 는 막 친 한 덩어리 (스페이스 전).
    static func fix(_ word: String) -> String? {
        guard word.count >= 2, word.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) }) else { return nil }
        if let w = words[word], w != word { return w }
        var out = word
        for (a, b) in anywhere where out.contains(a) { out = out.replacingOccurrences(of: a, with: b) }
        for (a, b) in endings where out.hasSuffix(a) && out.count > a.count { out = String(out.dropLast(a.count)) + b; break }
        out = fixGge(out)
        out = fixAnh(out)
        return out == word ? nil : out
    }

    /// 할께 → 할게, 먹을께요 → 먹을게요: 'ㄹ' 받침 뒤의 '께'(요)는 '게' (선생님께 처럼 다른 받침 뒤는 그대로)
    private static func fixGge(_ w: String) -> String {
        var chars = Array(w)
        let tail = chars.last == "요" ? 2 : 1
        guard chars.count > tail, chars[chars.count - tail] == "께",
              let prev = chars[chars.count - tail - 1].unicodeScalars.first, (0xAC00...0xD7A3).contains(prev.value),
              (prev.value - 0xAC00) % 28 == 8 else { return w } // 8: ㄹ 받침
        chars[chars.count - tail] = "게"
        return String(chars)
    }

    /// 않해 → 안 해: 맨 앞 '않' 뒤에 동사가 바로 붙은 것 (않다·않고·않아 같은 건 그대로)
    private static func fixAnh(_ w: String) -> String {
        guard w.hasPrefix("않"), w.count >= 2 else { return w }
        let next = w[w.index(after: w.startIndex)]
        guard "하해했할함돼됐되가갔와왔먹봐봤줘줬먹갈올봤".contains(next) else { return w }
        return "안 " + w.dropFirst()
    }
}
