import Foundation

/// The languages the user types, most used first. Set in the app, read by the keyboard through
/// the shared App Group. English is always on: the layout's own letters.
///
/// Rank becomes a score bonus in the decision engine, so an ambiguous word (go = 해) goes to the
/// language that comes first. Leaving Japanese out also skips loading its model and dictionary.
struct LanguagePreferences: Equatable {
    enum Language: String, CaseIterable, Identifiable {
        case korean, japanese, english
        var id: String { rawValue }
        /// In the app's language (App/*.lproj).
        var name: String { NSLocalizedString(["korean": "한국어", "japanese": "일본어", "english": "영어"][rawValue]!, comment: "") }
        var mark: String { ["korean": "한", "japanese": "あ", "english": "A"][rawValue]! }
    }

    /// Enabled languages, first = most used. Always contains English.
    var order: [Language]

    /// Seamtype's input options (its settings.json keys and defaults), applied to the keyboard.
    /// Live conversion is off by default here: the bar shows the kanji candidates instead.
    /// 켜면 한국어·영어도 엔터가 치던 단어 확정만 한다 (일본어는 늘 그렇다). 기본은 꺼서 엔터 한 번에 보내기·검색
    var returnConfirmsOnly = false
    var fullWidthDigits = false
    var fullWidthSpace = false
    var liveConversion = false
    /// The keyboard's own helpers, each work on the main thread between keys; off = not computed
    /// at all (the spell checker isn't even loaded when suggestions and autocorrect are both off).
    var suggestions = true
    var autocorrect = true
    var touchCorrection = true
    var nextWords = true
    /// Kej's typing help: words a neighbor key would have made (offered, never put in), learning
    /// where each key is touched from the ones picked, and a swipe up on a letter for its symbol.
    var nearbyKeys = true
    var adaptToTouch = true
    var swipeSymbols = true
    /// translate-kemo 에서 더한 것: 키 왼쪽 위 영문, 누를 때 풍선, 스페이스 두 번 → 마침표, 추천 바의 번역 버튼
    var hints = true
    var popup = true
    var doubleSpacePeriod = true
    var translateButton = true
    /// 스페이스 옆 온점 키, 자주 틀리는 맞춤법 고치기, 빈 막대에 붙여넣기 칸
    var periodKey = true
    var spellFix = true
    var clipboardChip = true
    /// 추천 바 오른쪽 끝의 AI 버튼 (맞춤법)
    var aiButton = true
    /// 클립보드 기록 (키보드가 떠 있을 때 복사된 것)
    var clipHistory = true
    /// 번역·AI 패널: 켜면 키보드를 위로 늘려 키 위에 붙이고 (요청 칸도), 끄면 키를 덮어 띄운다
    var panelAbove = true
    /// 기본 테마에서도 키보드 바탕을 불투명하게 (앱마다 유리판 색이 비쳐 바뀌지 않게)
    var solidBackground = true
    /// 실험: 뜬 직후 높이를 1pt 바꿨다 되돌려 iOS 가 키보드 틀을 다시 재게 한다 (공식 키보드를 다녀오면
    /// 그 키보드의 윗줄 높이가 남아 위에 빈 여백이 생기는 iOS 버그 FB21449121 를 지워 보려고)
    var heightNudge = true
    /// 영어·일본어로 두 단어 넘게 이어 치면 키 가운데를 영문으로, 자모를 왼쪽 위로 바꾼다
    var latinFace = true
    private static let options: [(String, WritableKeyPath<Self, Bool>)] = [
        ("kbReturnConfirms", \.returnConfirmsOnly), ("fullWidthDigits", \.fullWidthDigits),
        ("fullWidthSpace", \.fullWidthSpace), ("liveConversion", \.liveConversion),
        ("suggestions", \.suggestions), ("autocorrect", \.autocorrect),
        ("touchCorrection", \.touchCorrection), ("nextWords", \.nextWords),
        ("nearbyKeys", \.nearbyKeys), ("adaptToTouch", \.adaptToTouch), ("swipeSymbols", \.swipeSymbols),
        ("kbHints", \.hints), ("kbPopup", \.popup), ("kbDoubleSpace", \.doubleSpacePeriod),
        ("kbTranslate", \.translateButton), ("kbPeriodKey", \.periodKey), ("kbSpellFix", \.spellFix),
        ("kbClipboard", \.clipboardChip), ("kbAI", \.aiButton), ("kbClipHistory", \.clipHistory), ("kbPanelAbove", \.panelAbove), ("kbSolidBg", \.solidBackground), ("kbHeightNudge", \.heightNudge), ("kbLatinFace", \.latinFace),
    ]

    /// The usual setups: who you talk to decides the pair.
    static var presets: [(title: String, order: [Language])] {
        [[.korean, .english], [.japanese, .english], [.korean, .japanese, .english], [.japanese, .korean, .english]]
            .map { order in (order.map(\.name).joined(separator: order.count == 2 ? " + " : " > "), order) }
    }

    /// Score per rank step (average log-probability per key, the engine's scale; its context
    /// bias for the previous word's language is 0.8).
    /// ponytail: hand-picked; tune on held-out mixed text once there is some.
    static let rankStep = 0.3

    static let defaults = UserDefaults(suiteName: "group.com.kouga.kemotranslate")
    private static let key = "languages"

    static var isConfigured: Bool { defaults?.array(forKey: key) != nil }

    static func load() -> Self {
        let saved = (defaults?.stringArray(forKey: key) ?? []).compactMap(Language.init(rawValue:))
        var order = saved.isEmpty ? [.korean, .english, .japanese] : saved
        if !order.contains(.english) { order.append(.english) }
        var preferences = Self(order: order)
        for (key, path) in options {
            if let value = defaults?.object(forKey: key) as? Bool { preferences[keyPath: path] = value }
        }
        return preferences
    }

    func save() {
        Self.defaults?.set(order.map(\.rawValue), forKey: Self.key)
        for (key, path) in Self.options { Self.defaults?.set(self[keyPath: path], forKey: key) }
    }

    var japanese: Bool { order.contains(.japanese) }

    private func bonus(_ language: Language) -> Double? {
        order.firstIndex(of: language).map { -Double($0) * Self.rankStep }
    }

    /// For HeuristicEngine.koreanOffset (relative to English, the engine's baseline).
    var koreanOffset: Double { (bonus(.korean) ?? -10) - bonus(.english)! }
    /// Added to HeuristicEngine.japaneseOffset.
    var japaneseOffsetDelta: Double { (bonus(.japanese) ?? 0) - bonus(.english)! }

    /// The switch key's label: the enabled languages in order (한あA, あA…).
    var switchLabel: String { order.map(\.mark).joined() }
}

/// Key click sound and haptic tap, set in the app (on by default, like the system keyboard's sound).
enum KeyFeedback {
    static let soundKey = "keySound", hapticsKey = "keyHaptics"
    static var sound: Bool { LanguagePreferences.defaults?.object(forKey: soundKey) as? Bool ?? true }
    static var haptics: Bool { LanguagePreferences.defaults?.object(forKey: hapticsKey) as? Bool ?? true }
    static let hapticStrengthKey = "kbHapticStrength"
    /// 햅틱 세기 배수 (0.5 ~ 1.5, 기본 1)
    static var hapticStrength: Double { LanguagePreferences.defaults?.object(forKey: hapticStrengthKey) as? Double ?? 1 }
    /// 키 왼쪽 위 영문 글자: 0 흐리게(예전), 1 진하게(기본), 2 진하게 + 굵게
    static let hintStyleKey = "kbHintStyle"
    /// 가장자리 터치 보정 세기: 0 약하게, 1 보통(기본), 2 강하게
    static let correctionKey = "kbCorrection"
    static var correction: Int { LanguagePreferences.defaults?.object(forKey: correctionKey) as? Int ?? 1 }
    static var hintStyle: Int { LanguagePreferences.defaults?.object(forKey: hintStyleKey) as? Int ?? 1 }
}
