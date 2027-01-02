import AudioToolbox
import CoreText
import SeamtypeCore
import Combine
import UIKit

/// One QWERTY layout for Korean (2-set), English and Japanese (romaji): SeamtypeCore decides
/// per word, the 한/あ/A key cycles a word that came out in the wrong language.
/// Japanese converts to kanji with Space (AzooKey); the bar above the keys shows the candidates.
final class KeyboardViewController: UIInputViewController {
    private lazy var client = ProxyClient(proxy: textDocumentProxy)
    /// 테스트용: 앱의 입력칸 흉내
    var testProxy: UITextDocumentProxy?
    /// 테스트가 실패했을 때 까닭을 보려고: 치던 단어와 막대의 상태
    var testState: String {
        "keys=\(session.keys) marked=\(client.marked) forced=\(String(describing: session.lastTrace?.decision.language)) typing=\(session.typingCandidates.count) converter=\(converter != nil) dictionary=\(Self.converter != nil) check=\(check != nil) pending=\(pendingCandidates != nil) sensitive=\(sensitive) entries=\(entries.map(\.text).prefix(8))"
    }
    override var textDocumentProxy: UITextDocumentProxy { testProxy ?? super.textDocumentProxy }
    /// The engine is shared by every controller: iOS keeps old keyboard controllers alive (each
    /// coming up of the keyboard made a new one, +1-2 MB each on device), so a controller holds
    /// only its keys, and drops them when it goes off screen (azooKey keeps all but the controller
    /// static too). `preferences` is what the engine was built for; the app may have changed it.
    private static var preferences: LanguagePreferences?
    private static var session: InputSession!
    private static var heuristic: HeuristicEngine!
    private var session: InputSession { Self.session }
    private var heuristic: HeuristicEngine { Self.heuristic }
    private var converter: JapaneseConverter? { Self.preferences?.japanese == true ? Self.converter : nil }
    private var keyStack: KeyStack?
    private weak var switchKey: UIButton?
    private var shifted = false
    /// 영어·일본어로 이어 친 단어 수, 그리고 지금 키 가운데에 영문을 크게 그리는지
    private var latinRun = 0
    private var latinFace = false
    /// 영어·일본어로 이어 치는 중에 일본어가 있었는지, 그리고 가운데 줄을 일본어 자판처럼 (왼쪽 끝부터, ー 키 보이게) 둔 지
    private var japaneseInRun = false
    private var japaneseLayout = false
    /// 가운데 줄 두 모양: 한국어 (왼쪽 반 칸 띄우고 오른쪽 ー 는 안 보이는 반 칸) / 일본어 (띄움 없이 ー 가 한 칸)
    private var middleKorean: [NSLayoutConstraint] = []
    private var middleJapanese: [NSLayoutConstraint] = []
    private weak var dashKey: UIButton?
    private weak var middleSpacer: UIView?
    /// 셋째 줄: 글자 자판 폭 / 기호 자판 폭 (넓은 5칸), 기호 자판에서 숨는 키 (n m)
    /// 셋째 줄: 글자 줄(z~m 7칸)과 기호 줄(넓은 5칸)을 같은 자리에 겹쳐 두고 하나만 보인다
    private weak var thirdLetters: UIStackView?
    private weak var thirdSymbols: UIStackView?
    private var symbolKeys: [(button: UIButton, letter: Character)] = []
    /// 지금 걸려 있는 줄 모양 (가운데 10칸인지, 셋째 줄이 넓은 5칸인지)
    private var appliedShape: (ten: Bool, wide: Bool)?
    /// 시프트를 두 번 빠르게 누르면 계속 대문자(쌍자음)
    private var capsLock = false
    private var lastShiftAt: CFTimeInterval = 0
    /// 123 mode: the letter keys type digits and symbols.
    private var numbers = false
    /// 123 에서 기호를 친 뒤인지 (그 뒤 스페이스면 글자 자판으로)
    private var typedSymbol = false
    private var backFromNumbers = false
    /// Within 123 mode, the second symbol page (#+=) is showing.
    private var secondSymbols = false
    /// 키보드가 방금 고친 단어와 그 앞 글, 시각: 지우고 원래대로 똑같이 다시 치면 고치지 않고 다음부터도 둔다.
    /// `suppress` marks the ones we stop offering then (not a text replacement the person set up).
    private var lastFix: (word: String, fix: String, suppress: Bool, prefix: String, at: CFTimeInterval)?
    /// 스페이스 직후 추천 막대에 띄우는 "바로 앞 단어 바꾸기" (고친 단어의 원래 글, 다시 친 단어의 다른 언어).
    /// 눌러야만 바뀐다. 다음 키를 치면 사라진다.
    private var offer: (label: String, action: () -> Void)?
    /// 바로 앞에 끝낸 단어: 키, 나온 언어, 그 앞 글, 시각 (지우고 똑같이 다시 쳤는지 보려고)
    private var lastTyped: (keys: String, language: Language?, prefix: String, at: CFTimeInterval)?
    /// 마지막으로 ⌫ 를 누른 때 (칸이 빈 게 보내서인지 우리가 지워서인지 가린다)
    private var lastDeleteAt: CFTimeInterval = 0
    /// 칸이 빈 것 같은데 방금 글을 넣어서 확실치 않다: 조금 뒤 (또는 다음 키에서) 다시 본다
    private var emptyRecheck: DispatchWorkItem?
    /// 앱이 글을 바꿨다 (우리 입력 말고): 다음 키 전에 칸을 다시 본다
    private var externalChange = false
    private weak var numbersKey: UIButton?
    /// The shift key, which becomes the #+=/123 page switch while in 123 mode.
    private weak var shiftKey: UIButton?
    private var letterKeys: [(button: UIButton, letter: Character)] = []
    private let candidateRow = UIStackView()
    /// 추천이 세 개 이하일 때 막대 폭을 세 칸으로 고르게 나눈다 (일본어 한자 후보처럼 많으면 옆으로 넘김)
    private var candidateRowFills: NSLayoutConstraint?
    /// Key sizes, activated once the keys are in the view (they're relative to its width).
    private var keyConstraints: [NSLayoutConstraint] = []
    private var keyButtons: [UIButton] = []

    /// 2-set (두벌식) jamo on each QWERTY key: lower case, then shifted where it differs.
    static let jamo: [Character: (String, String?)] = [
        "q": ("ㅂ", "ㅃ"), "w": ("ㅈ", "ㅉ"), "e": ("ㄷ", "ㄸ"), "r": ("ㄱ", "ㄲ"), "t": ("ㅅ", "ㅆ"),
        "y": ("ㅛ", nil), "u": ("ㅕ", nil), "i": ("ㅑ", nil), "o": ("ㅐ", "ㅒ"), "p": ("ㅔ", "ㅖ"),
        "a": ("ㅁ", nil), "s": ("ㄴ", nil), "d": ("ㅇ", nil), "f": ("ㄹ", nil), "g": ("ㅎ", nil),
        "h": ("ㅗ", nil), "j": ("ㅓ", nil), "k": ("ㅏ", nil), "l": ("ㅣ", nil),
        "z": ("ㅋ", nil), "x": ("ㅌ", nil), "c": ("ㅊ", nil), "v": ("ㅍ", nil), "b": ("ㅠ", nil),
        "n": ("ㅜ", nil), "m": ("ㅡ", nil),
    ]

    /// Keys, like the system keyboard in light and dark (iOS 26: every key the same), and a
    /// function key while pressed (a character key shows its popup instead).
    /// Tinted by the app's color setting (KeyShape.colors), set as the keyboard comes up.
    static var keyColor = KeyShape().colors().key
    static var pressedKeyColor = KeyShape().colors().pressed
    /// 테마의 글자 색 (기본: 시스템 글자 색)
    static var textColor: UIColor = .label
    /// 키 위의 글자 색과 누른 글자 풍선의 바탕: 직접 고른 색 → 사진이 있으면 흰색 → 테마
    static var keyTextColor: UIColor = .label
    private static var popupColor: UIColor = .white
    /// 키캡에 까는 사진 (KeyPhoto)
    private var photo: UIImage?
    static var hintColor: UIColor = .secondaryLabel
    static var hintStyle = 1
    /// 막대 아이콘 (✦ AI·붙여넣기·기록): 검정 말고 짙은 회색, 다크 모드에선 밝은 회색
    static var iconColor: UIColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.80, alpha: 1) : UIColor(white: 0.30, alpha: 1) }
    private var theme: KeyTheme?
    /// The shape set in the app, read as the keyboard comes up.
    private var shape = KeyShape()

    /// Immutable syllable tables shared by every controller and splitter.
    private static let korean = KoreanModel()

    /// Same engine stack as Seamtype's macOS Runtime: learned corrections, then mixed words
    /// (github에, githubで), then the heuristic. The user's language order weights the heuristic.
    static func makeHeuristic(preferences: LanguagePreferences) -> HeuristicEngine {
        // 신조어·채팅 말과 맞춤법 사전의 바른 말은 맞는 단어로 (오타로 고치지 않게)
        KoreanModel.extraWords = KoreanSpellFix.knownWords
        let heuristic = HeuristicEngine(korean: korean, japanese: preferences.japanese ? JapaneseModel.shared : nil)
        heuristic.koreanOffset = preferences.koreanOffset
        heuristic.japaneseOffset += preferences.japaneseOffsetDelta
        return heuristic
    }

    static func makeSession(converter: JapaneseConverter?, preferences: LanguagePreferences,
                            heuristic: HeuristicEngine? = nil) -> InputSession {
        let heuristic = heuristic ?? makeHeuristic(preferences: preferences)
        let japanese = heuristic.japanese
        let engine = DictionaryEngine(base: SplittingEngine(base: heuristic, english: heuristic.english,
                                                            korean: heuristic.korean, japanese: heuristic.segmenter),
                                      english: heuristic.english, korean: heuristic.korean,
                                      japaneseParticles: heuristic.segmenter != nil)
        // Kana while typing, candidates in the bar above, as on the system's Japanese keyboard
        // (live conversion off by default: it guessed whole phrases wrong, はなしま → 話魔).
        let session = InputSession(engine: engine, converter: converter, japaneseEnabled: japanese != nil,
                                   liveConversion: preferences.liveConversion,
                                   returnConfirmsOnly: preferences.returnConfirmsOnly)
        session.fullWidthDigits = preferences.fullWidthDigits
        session.fullWidthSpace = preferences.fullWidthSpace
        return session
    }

    private static var converter: JapaneseConverter?

    // MARK: - Layout

    /// Measured on the system keyboards (Korean, English, Japanese) on an iPhone 17 Pro, in a
    /// screen recording: 42⅓pt keys 6pt apart, 6⅔pt from the screen edge, 54pt from row to row,
    /// a 36pt candidate bar. The system's last row reaches 3⅔pt lower than iOS lets a third-party
    /// keyboard draw (it clips there), so our last row is that much shorter (`clipped`).
    /// Every key is a multiple of one key pitch (a tenth of the width inside the margins).
    /// 추천 막대와 첫 줄 키 사이: 막대 위에 빈 여백이 보이면 아래도 그만큼 (막대가 가운데),
    /// 위가 딱 붙어 있으면 0. 여백을 잴 수 없으면 iOS 26 은 12pt (유리판 여백이 늘 있었다).
    /// 추천 막대와 첫 줄 키 사이: 설정의 "막대 아래 간격" (KeyShape.barGap). iOS 26 전엔 0.
    private var barGap: CGFloat {
        if #available(iOS 26, *) { return shape.barGap * Self.scale }
        return 0
    }
    private weak var barView: UIStackView?

    private static let margin: CGFloat = 20 / 3, keyHeight: CGFloat = 127 / 3
    /// iOS 26 애플 자판과 같게 (기기 화면을 재서 맞춤): 맨 아랫줄도 다른 줄과 같은 높이이고 그 아래 6.5pt 여백.
    /// 그 전 iOS 는 맨 아랫줄이 11/3pt 잘려 바닥에 붙었다. 막대는 32pt (번역 버튼 30pt 그대로) 로 얇게.
    private static var clipped: CGFloat { if #available(iOS 26, *) { return 0 }; return 11 / 3 }
    private static var systemBottom: CGFloat { if #available(iOS 26, *) { return 6.5 }; return 0 }
    /// 아이폰 기본 키보드처럼 위 모서리를 둥글게 (iOS 26). 막대 위는 설정의 "위 여유" 만큼 (KeyShape.topPad)
    private var topPad: CGFloat { if #available(iOS 26, *) { return shape.topPad * Self.scale }; return 0 }
    private static let topRadius: CGFloat = 26
    /// 위가 둥근 바탕판 (뷰 자체는 터치를 받을 만큼만 칠한다)
    private var plate: TopRoundPlate?
    private func setBackground(_ color: UIColor?) {
        let touchable = UIColor(white: 0, alpha: 0.002)
        guard #available(iOS 26, *), let color else {
            plate?.removeFromSuperview()
            plate = nil
            view.backgroundColor = color ?? touchable
            return
        }
        view.backgroundColor = touchable
        let plate = self.plate ?? TopRoundPlate(frame: view.bounds)
        plate.color = color
        plate.isUserInteractionEnabled = false
        plate.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        plate.radius = Self.topRadius * Self.scale
        plate.frame = view.bounds
        view.insertSubview(plate, at: 0)
        self.plate = plate
    }
    private static var barHeight: CGFloat { if #available(iOS 26, *) { return 32 }; return 36 }
    /// On a full-width iPad keyboard, heights, margins and type are this much bigger (widths follow
    /// the screen already); 1 on iPhone and the iPad's floating (compact) keyboard.
    /// ponytail: one factor for every iPad size, per-model numbers if one looks off.
    private static var scale: CGFloat = 1
    /// translate-kemo: 키 글씨는 앱 설정에서 고른 글꼴 (기본 Pretendard, Shared/TLFont.swift).
    /// Pretendard 파일은 확장 번들(테스트에선 테스트 번들)의 Fonts/ 에 있다.
    private static func font(_ size: CGFloat) -> UIFont {
        TLFont.uiFont(size * scale * fontScale, bundle: Bundle(for: KeyboardViewController.self))
    }
    /// 설정의 키 글자 크기 (KeyShape.fontScale)
    private static var fontScale: CGFloat = 1
    private var currentScale: CGFloat {
        traitCollection.userInterfaceIdiom == .pad && traitCollection.horizontalSizeClass == .regular ? 1.3 : 1
    }

    /// What the letter keys type in 123 mode, like the system keyboard's first symbol page.
    /// 앱의 "기호 자리 바꾸기" 에서 바꿀 수 있다 (SymbolLayout, 기본값은 위와 같다)
    static var symbols: [Character: Character] = SymbolLayout.map(0)
    /// The second symbol page (#+=), reached from 123 by the key in the shift position, like the
    /// system keyboard: brackets and math up top, then more symbols; the punctuation row is the
    /// same as the first page.
    static var symbols2: [Character: Character] = SymbolLayout.map(1)
    /// The symbol a letter types now: the second page when it is showing, else the first.
    private func symbol(_ letter: Character) -> Character? { (secondSymbols ? Self.symbols2 : Self.symbols)[letter] }

    private static var keyCount = 0 // memory goes in the trace every 100 keys
    /// Keyboards alive in this process (in the trace on APPEAR): iOS should free closed ones.
    nonisolated(unsafe) private static var alive = 0
    nonisolated(unsafe) private var counted = false
    deinit { if counted { Self.alive -= 1 } }
    private static let bottomRow: Set = ["123", "🌐", "한あA", "space", ".", "return", "@", ".com", "/"]

    /// 입력칸 종류에 맞춘 맨 아래 줄: 이메일 칸은 @ 와 . , 주소 칸은 / . .com (아이폰 기본 키보드처럼)
    /// 숫자만 받는 칸은 3×4 숫자판, 숫자·기호 칸은 123 자판부터
    enum FieldMode { case normal, email, url, symbols, number, decimal }
    private var isPad: Bool { builtMode == .number || builtMode == .decimal }
    /// 이메일 칸·숫자판: 언어 판단 없이 누른 글자 그대로 앱에 넣는다 (패널 요청 칸에 쓰는 중엔 아니다)
    private var typesRaw: Bool { (builtMode == .email || isPad) && client.sink == nil }
    private var builtMode = FieldMode.normal
    /// 화면 캡처 테스트용: 입력칸 종류를 정해 둔다
    var shotsMode: FieldMode?
    private var fieldMode: FieldMode {
        if let shotsMode { return shotsMode }
        let p = textDocumentProxy
        if p.keyboardType == .numberPad || p.keyboardType == .asciiCapableNumberPad { return .number }
        if p.keyboardType == .decimalPad { return .decimal }
        if p.keyboardType == .numbersAndPunctuation { return .symbols }
        if p.keyboardType == .emailAddress || p.textContentType == .emailAddress { return .email }
        if p.keyboardType == .URL || p.keyboardType == .webSearch || p.textContentType == .URL { return .url }
        return .normal
    }

    private func buildKeys() {
        let globe = needsInputModeSwitchKey
        let mode = fieldMode
        builtMode = mode
        typealias Key = (String, CGFloat)
        var bottom: [Key] = [("123", 1.25)]
        if globe { bottom.append(("🌐", 1.25)) }
        bottom.append(("한あA", 1.25))
        switch mode {
        case .email:
            bottom += [("space", globe ? 2.25 : 3.5), ("@", 1), (".", 1)]
        case .url:
            if !globe { bottom.append(("/", 1)) }
            bottom += [("space", 2.25), (".", 1), (".com", 1.25)]
        case .normal, .symbols, .number, .decimal:
            if Self.preferences?.periodKey == false {
                bottom.append(("space", globe ? 4.25 : 5.5)) // 온점 키를 빼면 그 자리를 스페이스가 쓴다
            } else {
                bottom += [("space", globe ? 3.25 : 4.5), (".", 1)]
            }
        }
        bottom.append(("return", 2))
        let letterRow: (String) -> [Key] = { $0.map { (String($0), 1) } }
        let rows: [[Key]] = [letterRow("qwertyuiop"), letterRow("asdfghjkl"), letterRow("zxcvbnm"), bottom]
        let rowGap = shape.rowGap * Self.scale
        candidateRow.spacing = 4
        let candidates = UIScrollView()
        candidates.showsHorizontalScrollIndicator = false
        if #available(iOS 26, *) {
            // iOS 26 blurs scroll view edges next to bars; in a keyboard that blurred the whole bar.
            for edge in [candidates.topEdgeEffect, candidates.bottomEdgeEffect, candidates.leftEdgeEffect, candidates.rightEdgeEffect] {
                edge.isHidden = true
            }
        }
        candidates.addSubview(candidateRow)
        candidateRow.translatesAutoresizingMaskIntoConstraints = false

        #if NOTYPE
        // NoType (voice dictation) shares this keyboard: its mic and translate keys sit at the bar's end.
        let bar = UIStackView(arrangedSubviews: [candidates, VoiceBar(controller: self)])
        bar.spacing = 6
        #else
        // translate-kemo: 추천 바 왼쪽 끝에 번역 버튼
        let translate = makeTranslateButton()
        let ai = makeAIButton()
        let fix = makeFixButton()
        let bar = UIStackView(arrangedSubviews: [translate, candidates, fix, ai])
        bar.spacing = 6
        bar.alignment = .center
        // 빈 막대를 오른쪽으로 밀면 붙여넣기·기록 아이콘, 왼쪽으로 밀면 닫기
        for direction in [UISwipeGestureRecognizer.Direction.right, .left] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(barSwiped(_:)))
            swipe.direction = direction
            candidates.addGestureRecognizer(swipe)
        }
        // 번역 아이콘·✦ 가 화면 가장자리에 너무 붙지 않게 양옆으로 조금 안쪽
        bar.isLayoutMarginsRelativeArrangement = true
        bar.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 6 * Self.scale, bottom: 0, trailing: 6 * Self.scale)
        NSLayoutConstraint.activate([
            translate.widthAnchor.constraint(equalToConstant: 30 * Self.scale),
            translate.heightAnchor.constraint(equalToConstant: 30 * Self.scale),
            fix.widthAnchor.constraint(equalToConstant: 30 * Self.scale),
            fix.heightAnchor.constraint(equalToConstant: 30 * Self.scale),
            ai.widthAnchor.constraint(equalToConstant: 30 * Self.scale),
            ai.heightAnchor.constraint(equalToConstant: 30 * Self.scale),
            candidates.heightAnchor.constraint(equalTo: bar.heightAnchor),
        ])
        #endif
        let views = isPad ? [bar] + makePadRows(globe: globe) : [bar] + makeLetterRows(rows)
        finishKeys(views, bar: bar, candidates: candidates, rowGap: rowGap)
    }

    /// 3×4 숫자판: 1~9, 맨 아래는 온점(소수 칸)·🌐, 0, ⌫
    private func makePadRows(globe: Bool) -> [UIView] {
        let third: CGFloat = 10 / 3
        var rows = ["123", "456", "789"].map { makeRow($0.map { (String($0), third) }) }
        var left: [String] = globe ? ["🌐"] : []
        if builtMode == .decimal { left.append(Locale.current.decimalSeparator == "," ? "," : ".") }
        let last = makeRow(left.map { ($0, third / CGFloat(left.count)) } + [("0", third), ("⌫", third)], bottom: true)
        if left.isEmpty { // 왼쪽 아래는 빈칸 (0 이 가운데 오게)
            let blank = UIView()
            blank.isUserInteractionEnabled = false
            last.insertArrangedSubview(blank, at: 0)
            if let zero = last.arrangedSubviews.dropFirst().first { keyConstraints.append(blank.widthAnchor.constraint(equalTo: zero.widthAnchor)) }
        }
        rows.append(last)
        return rows
    }

    private func makeLetterRows(_ rows: [[(String, CGFloat)]]) -> [UIView] {
        // The third row's letters line up under the others; shift and delete take what's left.
        // 일본어를 쓰면 L 오른쪽 빈칸을 누르면 장음 ー (보이는 키는 없다: 빈칸 그대로, 누르는 자리만).
        // 왼쪽에 같은 폭의 빈칸을 둬서 a~l 자리는 그대로. - 를 보내고, 일본어 단어에선 ー 가 된다.
        // 가운데 줄: 왼쪽 반 칸 띄움 + a~l + 오른쪽 반 칸 키. 글자 자판에선 아이폰 한국어 자판 자리 그대로 (오른쪽 반 칸은
        // 일본어를 쓰면 안 보이는 장음 ー, 안 쓰면 아무것도 아닌 빈칸). 일본어로 이어 칠 땐 iOS 일본어 자판처럼 띄움 0 +
        // ー 한 칸, 123·#+= 에선 애플 기호 자판처럼 기호 10칸 (그 반 칸 키가 10번째 기호).
        let middle = makeRow(rows[1] + [("-", 0.5)])
        let spacer = UIView()
        spacer.isUserInteractionEnabled = false
        middle.insertArrangedSubview(spacer, at: 0)
        let unit = { (u: CGFloat) in (self.shape.gap - 2 * Self.margin * Self.scale) * u / 10 - self.shape.gap }
        let spacerHalf = spacer.widthAnchor.constraint(equalTo: view.widthAnchor, multiplier: 0.05, constant: unit(0.5))
        keyConstraints.append(spacerHalf)
        middleKorean = [spacerHalf]
        middleSpacer = spacer
        middleJapanese = [spacer.widthAnchor.constraint(equalToConstant: 0)]
        if let dash = middle.arrangedSubviews.last as? UIButton {
            dashKey = dash
            dash.accessibilityLabel = "장음"
            if let half = keyConstraints.first(where: { $0.firstItem === dash && $0.firstAttribute == .width }) {
                middleKorean.append(half)
                middleJapanese.append(dash.widthAnchor.constraint(equalTo: view.widthAnchor, multiplier: 0.1, constant: unit(1)))
            }
            styleDash()
        }
        var views: [UIView] = [makeRow(rows[0]), middle]
        let side = shape.sideKeys
        let lettersRow3 = makeRow(rows[2])
        // 기호 자판 셋째 줄: 애플처럼 같은 폭 5칸 (z~m 7칸 폭 = 1.4칸씩). 글자 키 폭을 바꿔 끼우던 방식은
        // 스택 정렬이 꼬여 키가 겹쳤다: 따로 만든 줄을 같은 자리에 겹쳐 두고 번갈아 보인다.
        let symbolsRow3 = makeRow(SymbolLayout.rows[2].map { (String($0), 1.4) })
        symbolKeys = []
        for case let key as UIButton in symbolsRow3.arrangedSubviews {
            guard let i = letterKeys.firstIndex(where: { $0.button === key }) else { continue }
            symbolKeys.append(letterKeys.remove(at: i)) // 글자 키 목록(오타 고침·터치 학습)에선 뺀다
            key.viewWithTag(Self.hintTag)?.removeFromSuperview()
        }
        let slot = UIView()
        for row in [lettersRow3, symbolsRow3] {
            row.translatesAutoresizingMaskIntoConstraints = false
            slot.addSubview(row)
        }
        NSLayoutConstraint.activate([
            lettersRow3.leadingAnchor.constraint(equalTo: slot.leadingAnchor),
            lettersRow3.trailingAnchor.constraint(equalTo: slot.trailingAnchor),
            lettersRow3.topAnchor.constraint(equalTo: slot.topAnchor),
            lettersRow3.bottomAnchor.constraint(equalTo: slot.bottomAnchor),
            symbolsRow3.leadingAnchor.constraint(equalTo: slot.leadingAnchor),
            symbolsRow3.topAnchor.constraint(equalTo: slot.topAnchor),
            symbolsRow3.bottomAnchor.constraint(equalTo: slot.bottomAnchor),
        ])
        symbolsRow3.isHidden = true
        let thirdRow = UIStackView(arrangedSubviews: [makeKey("⇧", units: side), slot, makeKey("⌫", units: side)])
        thirdRow.distribution = .equalSpacing
        thirdLetters = lettersRow3
        thirdSymbols = symbolsRow3
        keyConstraints.append(thirdRow.widthAnchor.constraint(equalTo: view.widthAnchor, constant: -Self.margin * Self.scale * 2))
        views += [thirdRow, makeRow(rows[3])]
        return views
    }

    private func finishKeys(_ views: [UIView], bar: UIStackView, candidates: UIScrollView, rowGap: CGFloat) {
        let stack = KeyStack(arrangedSubviews: views)
        // 일본어를 안 쓰면 오른쪽 반 칸은 누를 수 없는 빈칸: 가까운 키 찾기에서도 뺀다 (그 자리는 ㅣ 로)
        stack.keys = keyButtons.filter { $0.superview?.isHidden != true && ($0 !== dashKey || dashKey?.isUserInteractionEnabled == true) }
        stack.reach = 12 * Self.scale
        stack.prior = { [weak self] in self?.nextLetterScore($0) }
        stack.sensitive = sensitive
        keyStack = stack
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = rowGap
        // 막대 아래 간격: iOS 26 키보드는 막대 위에 유리판 여백(약 17pt)이 늘 있어서, 아이콘이 키에
        // 붙어 보였다 (위 20pt, 아래 3pt). 아래에도 그만큼 비워 막대가 가운데 오게 한다.
        stack.setCustomSpacing(barGap, after: bar)
        barView = bar
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        // 번역·AI 패널이 열리면 키를 그만큼 아래로 (패널은 키보드 위에 붙는다)
        let stackTop = stack.topAnchor.constraint(equalTo: view.topAnchor, constant: translationHost == nil ? topPad : panelHeight)
        self.stackTop = stackTop
        NSLayoutConstraint.activate(keyConstraints + [
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stackTop,
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -shape.bottom - Self.systemBottom * Self.scale),
            bar.widthAnchor.constraint(equalTo: view.widthAnchor, constant: -Self.margin * Self.scale * 2),
            bar.heightAnchor.constraint(equalToConstant: Self.barHeight * Self.scale),
            candidateRow.leadingAnchor.constraint(equalTo: candidates.contentLayoutGuide.leadingAnchor),
            candidateRow.trailingAnchor.constraint(equalTo: candidates.contentLayoutGuide.trailingAnchor),
            candidateRow.topAnchor.constraint(equalTo: candidates.contentLayoutGuide.topAnchor),
            candidateRow.bottomAnchor.constraint(equalTo: candidates.contentLayoutGuide.bottomAnchor),
            candidateRow.heightAnchor.constraint(equalTo: candidates.frameLayoutGuide.heightAnchor),
        ])
        candidateRowFills = candidateRow.widthAnchor.constraint(equalTo: candidates.frameLayoutGuide.widthAnchor)
        // 키보드 높이를 딱 이만큼으로 iOS 에 알린다. 안 그러면 iOS 가 가끔 더 큰 높이를 줘서
        // (번역 카드를 닫은 뒤, 다시 그린 뒤, 다른 키보드에서 넘어올 때) 막대 위에 빈칸이 생겼다.
        let keyHeight = Self.keyHeight * shape.height
        let total = topPad + (Self.barHeight + keyHeight * 4 - Self.clipped) * Self.scale + barGap + rowGap * 3 + shape.bottom + Self.systemBottom * Self.scale
        contentHeight?.isActive = false
        keysHeight = total
        let height = view.heightAnchor.constraint(equalToConstant: total + (translationHost == nil ? 0 : panelHeight - topPad))
        height.priority = UILayoutPriority(999)
        height.isActive = true
        contentHeight = height
        view.setNeedsLayout()
    }

    /// 키만 있을 때의 키보드 높이 (번역 카드가 떠 있는 동안엔 꺼 둔다)
    private var contentHeight: NSLayoutConstraint?

    /// 키보드 높이를 우리가 정한 키 높이로만: iOS 26 이 가끔 더 큰 높이를 줘서 막대 위에 빈칸이 생겼다
    /// (형 화면: 번역 아이콘 위로 약 20pt 비고 키와는 3pt 붙음). 자체 크기 맞추기를 켜면 iOS 가
    /// 키 높이 제약을 따른다.
    override func viewDidLoad() {
        super.viewDidLoad()
        inputView?.allowsSelfSizing = true
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        latinRun = 0; latinFace = false; japaneseInRun = false
        setJapaneseLayout(false)
        KeyboardSaved.note()
        // 앱에서 글꼴을 바꿨을 수 있으니 다시 읽고, 앱 그룹이 통하는지 앱에 알린다
        TLFont.reset()
        TLFont.markKeyboardSeen()
        let current = LanguagePreferences.load()
        if current != Self.preferences {
            Self.preferences = current
            Self.converter?.save()
            if current.japanese, Self.converter == nil { Self.converter = AzooKeyConverter() }
            Self.heuristic = Self.makeHeuristic(preferences: current)
            Self.session = Self.makeSession(converter: converter, preferences: current, heuristic: heuristic)
            applySensitive()
            DispatchQueue.global(qos: .userInitiated).async { KoreanModel.warmUp() }
        }
        for keys in LearnLog.takeForget() { session.engine.forget(keys) } // 키보드가 없는 동안 앱에서 지운 단어
        buildIfNeeded()
        Self.shortcuts = Dictionary(Shortcuts.load().map { ($0.keys, $0.phrase) }, uniquingKeysWith: { a, _ in a })
        TouchCalibration.resetIfShiftChanged(KeyStack.touchShift.dy) // old samples were residuals of a different shift
        calibration = TouchCalibration()
        checkSensitive()
        forgetTouches()
        if Self.lexicon == nil { requestSupplementaryLexicon { Self.lexicon = $0.entries } }
        switchKey?.configuration?.attributedTitle = Self.functionTitle(current.switchLabel)
        updateSymbolKeys() // 영문 보조 글자 켜고 끄기
        translateButton?.isHidden = !current.translateButton
        if let icon = Self.translateIcon() { translateButton?.configuration?.image = icon } // 앱에서 사진을 바꿨을 수 있다
        aiButton?.isHidden = !current.aiButton
        closeTranslation()
        afterAppear(current)
    }

    private func buildIfNeeded() {
        if keyStack == nil {
            Self.scale = currentScale
            shape = KeyShape.load()
            Self.fontScale = shape.fontScale
            let colors = shape.colors()
            (Self.keyColor, Self.pressedKeyColor) = (colors.key, colors.pressed)
            theme = KeyTheme.current
            Self.textColor = theme.map { KeyTheme.color($0.text) } ?? .label
            // 영문 글자: 흐리게 / 진하게 / 진하게 + 굵게 (설정)
            Self.hintStyle = KeyFeedback.hintStyle
            Self.loadCorrection()
            (Self.symbols, Self.symbols2) = (SymbolLayout.map(0), SymbolLayout.map(1))
            Self.iconColor = theme == nil
                ? UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.80, alpha: 1) : UIColor(white: 0.30, alpha: 1) }
                : Self.textColor.withAlphaComponent(0.75)
            photo = KeyPhoto.image
            let keyText = KeyPhoto.textHex ?? (photo == nil ? nil : 0xFFFFFF)
            Self.keyTextColor = keyText.map(KeyTheme.color) ?? Self.textColor
            Self.popupColor = keyText.map { KeyPhoto.isLight($0) ? UIColor(white: 0.2, alpha: 1) : .white } ?? Self.keyColor
            Self.hintColor = Self.keyTextColor.withAlphaComponent([theme == nil ? 0.6 : 0.55, 0.8, 0.92][min(max(Self.hintStyle, 0), 2)])
            applyAppearance()
            // 완전히 투명하면 iOS 가 그 픽셀의 터치를 키보드에 안 넘긴다: 키 사이 틈을 누르면 아무 일도 없었다.
            // 눈에 안 보일 만큼만 칠해 두면 틈의 터치도 KeyStack.hitTest 로 와서 가까운 키로 간다.
            // 기본 테마: 바탕을 칠하지 않으면 iOS 26 유리판이 비쳐서 앱마다 색이 달라졌다 (어두운 키 + 밝은 바탕)
            let solid = Self.preferences?.solidBackground != false
            setBackground(colors.background ?? (solid ? Self.solidBackground : nil))
            buildKeys()
            if builtMode == .symbols { setNumbers(true) }
        }
    }

    private func afterAppear(_ current: LanguagePreferences) {
        updateReturnKey()
        sound = KeyFeedback.sound
        haptics = KeyFeedback.haptics
        Self.haptic.set(style: KeyHaptics.savedStyle)
        Self.haptic.set(strength: KeyFeedback.hapticStrength)
        if !counted { counted = true; Self.alive += 1 }
        TraceLog.write("APPEAR \(TraceLog.footprint) alive=\(Self.alive) \(current.order.map(\.rawValue)) host=\(textDocumentProxy.documentContextBeforeInput ?? "nil")")
        // A word left composing when the last host went away without our disappear (the app was
        // killed) would carry into this field: "안녕하세요" then "The" came out 쏱.
        session.commitForNewContext(client: nil)
        session.activate(app: nil) // iOS doesn't tell a keyboard which app it's in
        applyAppearance()
    }

    /// 밝게/어둡게: 테마가 정해 두면 그대로, 아니면 앱이 어두운 키보드를 원할 때 (비밀번호 칸, 어두운 화면)
    private func applyAppearance() {
        if let theme { view.overrideUserInterfaceStyle = theme.dark ? .dark : .light; return }
        // iOS 26 은 앱이 어두운 키보드를 달라고 해도 유리판은 밝게 그려서, 그걸 따르면 밝은 바탕에 어두운 키가 됐다.
        // 26 부터는 폰의 밝게/어둡게 설정만 따른다.
        if #available(iOS 26, *) { view.overrideUserInterfaceStyle = .unspecified; return }
        view.overrideUserInterfaceStyle = textDocumentProxy.keyboardAppearance == .dark ? .dark : .unspecified
    }

    /// 기본 테마의 고정 바탕 (아이폰 키보드 유리판의 밝은/어두운 색과 비슷하게).
    /// 실제 기기 스샷에서 잰 iOS 유리판 색: 라이트 (226,227,231) — 우리 것과 같다, 다크 (33~34 회색) —
    /// 예전 값 (43,43,46) 은 위아래 iOS 여백보다 밝아서 띠가 져 보였다.
    static let solidBackground = UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.133, green: 0.133, blue: 0.137, alpha: 1)
        : UIColor(red: 0.886, green: 0.89, blue: 0.91, alpha: 1) }

    private static func functionTitle(_ title: String, size: CGFloat = 16) -> AttributedString {
        AttributedString(title, attributes: .init([.font: font(size)]))
    }

    /// The system holds touches near the screen's left and right edges (for its edge gestures)
    /// before passing them on: q, a, p, l came late or were lost. Hamster turns it off the same way.
    /// 첫 글자가 늘 230~280ms 걸렸다 (오타 기록 SLOW letter, 다음 글자부턴 60ms): 처음 쓰는 것들을
    /// 키보드가 뜬 바로 뒤에 한 번 써 둔다. 걸린 시간은 오타 기록에 WARM 으로.
    /// 앱의 "내가 고친 단어" 에 키 대신 글로 보이게: 예전에 배운 것엔 글이 없어서 짐작해 채운다
    /// (고친 쪽이 영어 낱말이면 영어 그대로, 아니면 두벌식으로 조합해 다 온전한 글자가 되면 한글)
    private static func fillFixTexts() {
        let texts = PersonalFixes.loadTexts()
        for f in PersonalFixes.load() where texts[f.wrong] == nil {
            let english = Suggestions.isRealWord(f.right, korean: nil)
            let hangul = { (keys: String) in HangulComposer.compose(keys: keys)?.text }
            let right = english ? nil : hangul(f.right)
            if let right, right.unicodeScalars.allSatisfy({ (0xAC00...0xD7A3).contains($0.value) }) {
                PersonalFixes.setText(wrong: f.wrong, (hangul(f.wrong) ?? f.wrong, right))
            } else {
                PersonalFixes.setText(wrong: f.wrong, (f.wrong, f.right))
            }
        }
    }

    private func warmUp() {
        DispatchQueue.main.async { [weak self] in
            guard let self, Self.session != nil, Self.heuristic != nil else { return }
            let started = CACurrentMediaTime()
            _ = popup
            Suggestions.warmUp()
            for keys in ["dkssud", "hello", "konnichiha"] { _ = Self.plausibility(keys, heuristic) }
            Self.fillFixTexts()
            let ms = (CACurrentMediaTime() - started) * 1000
            if ms >= 20 { SlipLog.write(String(format: "WARM %.0fms", ms)) }
        }
    }

    /// 실험 (설정에서 끌 수 있다): 공식 키보드에서 넘어오면 iOS 가 그 키보드의 윗줄 높이를 남겨 둬서
    /// 위에 빈 여백이 생긴다 (우리 쪽에선 안 보인다). 뜬 직후 높이를 1pt 바꿨다 되돌려 iOS 가 키보드 틀을
    /// 다시 계산하게 해 본다.
    private func nudgeHeight() {
        guard LanguagePreferences.load().heightNudge, let h = contentHeight else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, h.isActive else { return }
            h.constant += 1
            view.setNeedsLayout()
            view.layoutIfNeeded()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                guard let self, h.isActive else { return }
                h.constant -= 1
                view.setNeedsLayout()
                view.layoutIfNeeded()
            }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Their hold on touch ends too: space types on release, and came only with the next key.
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false; $0.delaysTouchesEnded = false }
        // 나타난 뒤 한 번 더 높이를 알린다 (붙기 전에 정한 제약을 iOS 가 무시할 때가 있다)
        if let h = contentHeight, abs(view.bounds.height - h.constant) > 1 {
            TraceLog.write("HEIGHT view=\(view.bounds.height) want=\(h.constant)")
            h.isActive = false
            h.isActive = true
            view.setNeedsLayout()
        }
        if haptics, hasFullAccess { Self.haptic.prepare() }
        warmUp()
        nudgeHeight()
        // 앱의 키보드 설정 화면에서 바꾸는 걸 바로 보여 준다 (설정이 바뀔 때 앱이 KeyboardLive 를 올린다)
        liveStamp = KeyboardLive.stamp
        loadCalibration()
        liveTimer?.invalidate()
        liveTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in self?.checkLive(); self?.checkClipboard() }
    }

    /// 문장으로 맞추기: 칠 키 순서와 지금 몇 번째인지
    private var calibTarget: [Character] = []
    private var calibIndex = 0

    private func loadCalibration() {
        let t = Array(TouchCalibrationRun.target)
        if t != calibTarget { calibTarget = t; calibIndex = 0 }
    }

    /// 맞추기 중이면, 글자 키 터치를 '이번 차례 키'의 샘플로 더한다 (그 키에서 너무 멀면 버린다)
    private func calibrate(_ title: String, touch: CGPoint?) {
        guard !calibTarget.isEmpty, calibIndex <= calibTarget.count else { return }
        switch title {
        case "⌫":
            calibIndex = max(0, calibIndex - 1)
        case "space":
            if calibIndex < calibTarget.count, calibTarget[calibIndex] == " " { calibIndex += 1 }
        default:
            guard let touch, title.count == 1, title.first!.isLetter else { return }
            while calibIndex < calibTarget.count, calibTarget[calibIndex] == " " { calibIndex += 1 } // 띄어쓰기를 건너뛰었으면
            guard calibIndex < calibTarget.count else { return }
            let expected = calibTarget[calibIndex]
            calibIndex += 1
            guard let center = keyCenter(expected),
                  hypot(touch.x - center.x, touch.y - center.y) < Self.neighborReach * Self.scale else { return }
            calibration.add(expected, dx: touch.x - center.x, dy: touch.y - center.y)
            updateOffsets()
        }
    }

    private var liveTimer: Timer?
    private var liveStamp: Double = 0

    private func checkLive() {
        let stamp = KeyboardLive.stamp
        guard stamp != liveStamp, translationHost == nil else { return }
        liveStamp = stamp
        loadCalibration()
        calibration = TouchCalibration() // 앱에서 학습을 지웠을 수 있다
        for keys in LearnLog.takeForget() { session.engine.forget(keys) } // 앱의 학습 기록에서 지운 단어
        if var p = Self.preferences {
            let n = LanguagePreferences.load()
            (p.hints, p.popup, p.doubleSpacePeriod, p.translateButton) = (n.hints, n.popup, n.doubleSpacePeriod, n.translateButton)
            (p.periodKey, p.spellFix, p.clipboardChip, p.autocorrect) = (n.periodKey, n.spellFix, n.clipboardChip, n.autocorrect)
            (p.aiButton, p.clipHistory, p.panelAbove, p.solidBackground) = (n.aiButton, n.clipHistory, n.panelAbove, n.solidBackground)
            Self.preferences = p
        }
        sound = KeyFeedback.sound
        haptics = KeyFeedback.haptics
        Self.haptic.set(style: KeyHaptics.savedStyle)
        Self.haptic.set(strength: KeyFeedback.hapticStrength)
        rebuildKeys()
    }

    /// 123 ↔ 글자 자판
    private func setNumbers(_ on: Bool) {
        numbers = on
        typedSymbol = false
        secondSymbols = false // 123 always opens the first page
        if shifted { shifted = false }
        UIView.performWithoutAnimation { numbersKey?.configuration?.attributedTitle = Self.functionTitle(numbers ? "ABC" : "123"); numbersKey?.layoutIfNeeded() }
        updateSymbolKeys()
    }

    private func rebuildKeys() {
        settleCheck(.now)
        session.commit(client: client)
        dropKeys()
        buildIfNeeded()
        updateReturnKeyLabel()
        if let p = Self.preferences {
            switchKey?.configuration?.attributedTitle = Self.functionTitle(p.switchLabel)
            translateButton?.isHidden = !p.translateButton
            aiButton?.isHidden = !p.aiButton
        }
        updateSymbolKeys()
        updateOffsets()
        refreshCandidates()
    }

    /// No nearby keys or learning where what's typed is private (passwords, codes, cards); a
    /// new field can come with the keyboard still up.
    private func checkSensitive() {
        let type = textDocumentProxy.textContentType ?? nil
        let now = [.password, .newPassword, .oneTimeCode, .creditCardNumber].contains(type)
        let changed = now != sensitive
        sensitive = now
        applySensitive() // every time: the session and converter are shared by every keyboard instance
        guard changed else { return }
        forgetTouches()
        updateOffsets()
    }

    /// The engine and the kanji converter learn nothing from a sensitive field (also after the
    /// session is rebuilt), and KeyStack keeps its touches out of the slip log.
    private func applySensitive() {
        keyStack?.sensitive = sensitive
        // textDidChange and selectionDidChange can come before viewWillAppear has built the session
        // (1.0.8 crashed here on every launch); viewWillAppear applies this once it has.
        guard Self.session != nil else { return }
        session.engine.learning = !sensitive
        (Self.converter as? AzooKeyConverter)?.learning = !sensitive
    }

    override func textDidChange(_ textInput: UITextInput?) {
        if readingField { return } // 글을 읽느라 우리가 커서를 옮기는 중
        defer { caretChanged() }
        if check != nil { check?.echoed = true; return } // 확인 중: pollCheck 가 본다 (여기서 바로 쓰면 뒤따르는 알림이 옛 글로 단어를 끊는다)
        // 글을 쓴 직후 (0.5초 안) 라도 메아리치곤 늦은 알림: 치자마자 보냈을 수 있다 → 다음 글자는 확인하고 합친다
        if !client.marked.isEmpty, client.sink == nil, CACurrentMediaTime() - client.lastWriteAt > 0.15 { suspectAt = CACurrentMediaTime() }
        // 우리가 쓴 게 아닌 변화 (앱이 보내고 칸을 비움 등). 라인은 보낸 뒤에도 앞 글을 그대로 알려 줘서 (옛 글)
        // 화면을 다시 읽어서는 못 알아봤다 → 알림 자체를 믿고, 치던 단어와 앞 문장 흐름을 끝낸다.
        // 그래야 다음 글자가 보낸 메시지 끝 글자와 합쳐지지 않는다 (했다 → 보냄 → ㄹ 이 "달" 로).
        // 우리가 방금 쓴 직후 (0.5초) 의 알림은 우리 글의 메아리일 수 있어 뺀다 (자모 갈라짐).
        if Self.session != nil, client.sink == nil, CACurrentMediaTime() - client.lastWriteAt > 0.5 {
            externalChange = true
            // 화면이 버벅이면 우리 글의 메아리도 0.5초를 넘겨 온다: 알림만으로 끊으면 치던 단어가 갈라졌다 (ㅎお).
            // 화면 끝에 그 단어가 있다고 하면 끊지 않고, 다음 글자를 따로 넣어 확인한다 (holdLetter)
            let there = !client.marked.isEmpty && textDocumentProxy.documentContextBeforeInput?.hasSuffix(client.marked) == true
            if there, session.conversion == nil {
                pendingCandidates?.cancel()
                pendingCandidates = nil
                entries = [] // 보낸 단어의 추천을 눌러 다시 써넣지 않게
                showEntries()
            } else if !client.marked.isEmpty || !session.keys.isEmpty {
                endWordForNewText()
            }
        }
        checkSensitive()
        updateReturnKey()
        TraceLog.write("textDidChange ctx=[\(textDocumentProxy.documentContextBeforeInput ?? "nil")] client.marked=[\(client.marked)]")
        documentChanged()
    }

    /// 앱이 글을 바꿨다 (보냄 등): 화면은 두고 치던 단어와 앞 문장 흐름만 끝낸다
    private func endWordForNewText() {
        if !sensitive { SlipLog.write("EXT 앱이 글을 바꿔 치던 단어 끝냄") }
        client.forgetMarked()
        session.commitForNewContext(client: nil)
        forgetTouches()
        lastInput = nil
        lastTyped = nil
        latinRun = 0; japaneseInRun = false
        setLatinFace(false); setJapaneseLayout(false)
        refreshCandidates()
    }

    override func selectionDidChange(_ textInput: UITextInput?) {
        if readingField { return }
        defer { caretChanged() }
        checkSensitive()
        if check == nil { documentChanged() }
    }

    /// The cursor moved away from the word being composed: it stays as typed, the next key
    /// starts a new word there (like azooKey, which ends the composition on a cursor jump).
    private func documentChanged() {
        // 칸이 비었다 (채팅 앱에서 보냄): 방금 친 단어 기억 (재입력 학습·되돌리기) 도 끝.
        // 우리 ⌫ 로 비운 건 빼고: 칸에 그 단어 하나뿐이면 지우는 순간 비어서, 다시 쳐도 재입력으로 못 알아봤다
        // 방금 우리가 글을 넣은 직후 (0.6초) 는 앱이 못 따라와 비어 보일 수 있어서 빼고 (자모 갈라짐).
        if client.sink == nil, CACurrentMediaTime() - lastDeleteAt > 1.5, CACurrentMediaTime() - client.lastWriteAt > 0.6,
           !textDocumentProxy.hasText, (textDocumentProxy.documentContextBeforeInput ?? "").isEmpty {
            lastTyped = nil
            (offer, lastFix, review) = (nil, nil, nil)
            // 보낸 뒤 새 메시지: 앞 메시지의 언어 흐름도 끊는다. 안 끊으면 영어로 끝난 메시지 다음 메시지가
            // 계속 영어 쪽으로 기울어 "대화가 영어로 쳐졌다" (치던 단어가 없으면 아래 resetIfMovedAway 가 안 돌아서)
            if Self.session != nil {
                session.commitForNewContext(client: nil)
                forgetTouches()
                lastInput = nil
                latinRun = 0; japaneseInRun = false
                setLatinFace(false); setJapaneseLayout(false)
                emptyRecheck?.cancel(); emptyRecheck = nil
                refreshCandidates()
                return
            }
        }
        // 채팅 앱에서 마지막 글자를 치자마자 보냄: 넣은 직후라 칸이 비었는지 아직 모른다 (자모 갈라짐 막는 0.6초).
        // 그때 넘어가면 보낸 단어가 남아 다음에 이어 쳐졌다 → 0.7초 뒤에 한 번 더 본다
        if client.sink == nil, !client.marked.isEmpty, textDocumentProxy.documentContextBeforeInput == nil, !textDocumentProxy.hasText {
            emptyRecheck?.cancel()
            let item = DispatchWorkItem { [weak self] in self?.emptyRecheck = nil; self?.documentChanged() }
            emptyRecheck = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: item)
        }
        guard Self.session != nil, client.resetIfMovedAway() else { return }
        emptyRecheck?.cancel()
        emptyRecheck = nil
        session.commitForNewContext(client: nil)
        forgetTouches()
        lastInput = nil
        refreshCandidates()
    }

    #if NOTYPE
    /// NoType: a finished dictation goes in after the word being composed, which is committed first.
    func insertDictation(_ text: String) {
        session.commitForNewContext(client: client)
        textDocumentProxy.insertText(text)
        forgetTouches()
        lastInput = nil
        refreshCandidates()
    }
    #endif

    override func viewWillDisappear(_ animated: Bool) {
        liveTimer?.invalidate()
        liveTimer = nil
        repeating?.cancel()
        repeating = nil
        popup.isHidden = true
        settleCheck(.now)
        session.commit(client: client)
        forgetTouches()
        converter?.save()
        refreshCandidates()
        Self.haptic.stop()
        TraceLog.write("DISAPPEAR \(TraceLog.footprint)")
        super.viewWillDisappear(animated)
    }

    /// Off screen: drop the keys (iOS may keep this controller); they're rebuilt if it comes back.
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        dropKeys()
    }

    private func dropKeys() {
        emojiPane = nil // 아래에서 화면의 것을 모두 뗀다
        closeEmojiSearch()
        view.subviews.forEach { $0.removeFromSuperview() }
        candidateRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        keyStack = nil
        keyButtons = []
        letterKeys = []
        keyConstraints = []
        (middleKorean, middleJapanese, japaneseLayout) = ([], [], false)
        (symbolKeys, appliedShape) = ([], nil)
        contentHeight?.isActive = false
        contentHeight = nil
        (downAt, keysBefore, gestured, lastInput) = ([:], [:], [], nil)
        shifted = false
        numbers = false
        typedSymbol = false
        secondSymbols = false
    }

    private func makeRow(_ keys: [(String, CGFloat)], bottom: Bool = false) -> UIStackView {
        let row = UIStackView(arrangedSubviews: keys.map { makeKey($0.0, units: $0.1, bottom: bottom) })
        row.spacing = shape.gap
        return row
    }

    /// 키캡 바탕: 사진이 있으면 사진 (누르면 더 어둡게), 없으면 키 색
    private static func paint(_ button: UIButton, pressed: Bool, visible: Bool = true) {
        let photo = (button as? KeyButton)?.showPhoto(visible, pressed: pressed) == true
        button.configuration?.background.backgroundColor = photo || !visible ? .clear : pressed ? pressedKeyColor : keyColor
    }

    /// 키마다 사진에서 자기 자리만큼을 보인다
    private func updatePhoto() {
        guard let photo, let keyStack else { return }
        let keys = keyButtons.compactMap { $0 as? KeyButton }.filter { $0.superview?.isHidden != true }
        let frames = keys.map { $0.convert($0.bounds, to: keyStack) }
        let area = frames.reduce(CGRect.null) { $0.union($1) }
        for (key, frame) in zip(keys, frames) { key.setPhotoPart(KeyPhoto.part(of: frame, in: area, image: photo.size)) }
    }

    private func makeKey(_ title: String, units: CGFloat, bottom: Bool = false) -> UIButton {
        let letter = title.count == 1 ? title.first! : nil
        let isCharacter = letter.map { !"⇧⌫".contains($0) } ?? false
        var config = UIButton.Configuration.filled()
        config.baseForegroundColor = Self.keyTextColor
        config.background.cornerRadius = shape.radius
        config.contentInsets = .zero
        config.titleAlignment = .center
        let button = KeyButton(configuration: config, primaryAction: nil)
        button.isMultipleTouchEnabled = true
        if let photo { button.setPhoto(photo, radius: shape.radius, dim: KeyPhoto.dim) }
        button.configurationUpdateHandler = { Self.paint($0, pressed: $0.isHighlighted && !isCharacter) }
        keyButtons.append(button)
        button.accessibilityLabel = ["⇧": "shift", "⌫": "delete", "🌐": "next keyboard", "한あA": "switch language"][title] ?? title
        keyConstraints += [
            // units of a pitch, minus one gap: a row of 10 units spans the width inside the margins
            button.widthAnchor.constraint(equalTo: view.widthAnchor, multiplier: units / 10,
                                          constant: (shape.gap - 2 * Self.margin * Self.scale) * units / 10 - shape.gap),
            button.heightAnchor.constraint(equalToConstant: (Self.keyHeight * shape.height - (bottom || Self.bottomRow.contains(title) ? Self.clipped : 0)) * Self.scale),
        ]
        if let letter, letter.isLetter {
            letterKeys.append((button, letter))
            // translate-kemo: 모서리엔 영문 글자 (영어·일본어 로마자도 이 자판으로 친다). 가운데는 자모 (label)
            let hint = UILabel()
            hint.tag = Self.hintTag
            hint.font = Self.hintStyle >= 2
                ? TLFont.uiFont(10.5 * Self.scale * Self.fontScale, weight: .bold, bundle: Bundle(for: KeyboardViewController.self))
                : Self.hintStyle == 1
                ? TLFont.uiFont(10 * Self.scale * Self.fontScale, weight: .medium, bundle: Bundle(for: KeyboardViewController.self))
                : Self.font(10)
            hint.textColor = Self.hintColor
            hint.isUserInteractionEnabled = false
            hint.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(hint)
            NSLayoutConstraint.activate([hint.topAnchor.constraint(equalTo: button.topAnchor, constant: 2),
                                         hint.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 4)])
            label(button, letter)
        } else {
            button.configuration?.attributedTitle = Self.functionTitle(Self.faces[title] ?? title, size: isCharacter ? 22 : title == "한あA" ? 14 : 16)
            if let symbol = Self.symbolNames[title] { setSymbol(button, symbol) }
        }
        if title == "한あA" { switchKey = button }
        if title == "⇧" { shiftKey = button }
        if title == "123" { numbersKey = button }
        if title == "space" { spaceKey = button }
        if title == "return" { returnKey = button }
        if title == "🌐" {
            button.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        } else {
            // On touch-down, in the order keys are pressed: on release, fast typing (the next key
            // down before this one is up) dropped and reordered keys (안되었다 came in as 안뇠다).
            // ponytail: no slide-off to cancel.
            let down: () -> Void = { [unowned self, unowned button] in
                feedback(title) // 진동이 먼저 (기록 쓰기가 늦어도 진동은 바로)
                if let o = keyStack?.offset(of: button) { TraceLog.write(String(format: "TOUCH %@ %.1f %.1f lag=%.0fms", title, o.dx, o.dy,
                                                                                        (ProcessInfo.processInfo.systemUptime - (keyStack?.lastTouchTime ?? 0)) * 1000)) }
                let id = ObjectIdentifier(button)
                downAt[id] = keyStack?.lastTouch ?? .zero
                if title == "space" { cursorFrom = nil; return } // acts on release: dragged sideways, it moves the cursor
                // another key while a space is held: that space goes first, as pressed
                if let space = spaceKey, downAt[ObjectIdentifier(space)] != nil, gestured.insert(ObjectIdentifier(space)).inserted {
                    tap("space")
                    lastInput = nil
                }
                if isCharacter, !isPad, Self.preferences?.popup != false, button.tag != Self.invisibleTag { showPopup(over: button) }
                let touch = letter?.isLetter == true && !numbers ? keyStack?.lastTouch : nil
                if letter?.isLetter == true { keysBefore[id] = session.keys }
                tap(title, touch: touch)
                lastInput = id
            }
            button.addAction(UIAction { _ in down() }, for: .touchDown)
            // 같은 키를 두 손가락으로 빠르게 (앞 손가락이 아직 안 뗀 채): UIButton 은 두 번째 터치를 버렸다
            button.onExtraTouch = { [unowned self] in
                if title == "space" { feedback(title); tap("space"); lastInput = nil } else { down() }
            }
            button.addTarget(self, action: #selector(dragged(_:event:)), for: [.touchDragInside, .touchDragOutside])
            button.addAction(UIAction { [unowned self, unowned button] action in
                let id = ObjectIdentifier(button)
                if title == "space" {
                    if downAt[id] != nil, !gestured.contains(id) { tap("space"); lastInput = nil }
                    cursorFrom = nil
                }
                downAt[id] = nil
                gestured.remove(id)
                keysBefore[id] = nil
            }, for: [.touchUpInside, .touchUpOutside])
            button.addAction(UIAction { [unowned self, unowned button] _ in
                let id = ObjectIdentifier(button)
                (downAt[id], keysBefore[id]) = (nil, nil)
                gestured.remove(id)
                if title == "space" { cursorFrom = nil }
            }, for: .touchCancel)
            if isCharacter {
                button.addAction(UIAction { [unowned self, unowned button] _ in
                    if popupKey === button { popup.isHidden = true }
                }, for: [.touchUpInside, .touchUpOutside, .touchCancel])
            }
            if title == "⇧" { button.addAction(UIAction { [unowned self] _ in shiftReleased() }, for: [.touchUpInside, .touchUpOutside, .touchCancel]) }
            if title == "⌫" { repeatWhileHeld(button) }
            // 글자 키를 꾹 누르면 연속 입력 (ㅋㅋㅋㅋ). 위로 밀었으면 (영어) 반복 안 함
            if let letter, letter.isLetter { repeatLetterWhileHeld(button, title: title) }
        }
        return button
    }

    /// The pressed character, enlarged above the key, as on the system keyboard.
    private weak var popupKey: UIButton?
    private lazy var popup: UILabel = {
        let label = UILabel()
        label.textAlignment = .center
        label.layer.backgroundColor = Self.keyColor.resolvedColor(with: traitCollection).cgColor
        label.layer.cornerRadius = 8
        label.layer.shadowOpacity = 0.3
        label.layer.shadowRadius = 1
        label.layer.shadowOffset = CGSize(width: 0, height: 1)
        label.isHidden = true
        view.addSubview(label)
        return label
    }()

    private func showPopup(over key: UIButton) {
        popupKey = key
        popup.font = Self.font(32)
        popup.textColor = Self.keyTextColor
        let frame = key.convert(key.bounds, to: view)
        let width = frame.width + 16
        popup.text = key.configuration?.attributedTitle.map { String($0.characters) }
        popup.layer.backgroundColor = Self.popupColor.resolvedColor(with: view.traitCollection).cgColor
        popup.frame = CGRect(x: min(max(frame.midX - width / 2, 2), view.bounds.width - width - 2),
                             y: max(frame.minY - 52 * Self.scale, 0), width: width, height: 48 * Self.scale)
        if popup.superview == nil { view.addSubview(popup) }
        popup.isHidden = false
    }

    /// The system keyboard's click sounds (as azooKey found them: 1104 letters, 1155 delete, 1156
    /// other keys) and a light tap, on touch-down. Sound follows the silent switch; haptics need
    /// Full Access. Both can be turned off in the app.
    // ponytail: .medium at full intensity — testers found .light/0.7 weaker than other keyboards;
    // dial the style/intensity here if it's now too strong.
    private static let haptic = KeyHaptics()
    private var sound = true, haptics = true

    private func feedback(_ title: String) {
        if sound {
            let id: SystemSoundID = title == "⌫" ? 1155 : title.count == 1 && title != "⇧" || title == "space" ? 1104 : 1156
            // played off the main thread: azooKey found it sometimes came out very loud otherwise
            Task.detached { AudioServicesPlaySystemSound(id) }
        }
        if haptics, hasFullAccess {
            let kind: KeyHaptics.Kind = title == "번역" ? .accent
                : title.count == 1 && title != "⇧" && title != "⌫" ? .letter : .function
            Self.haptic.play(kind)
        }
    }

    /// ⌫ 길게 누를 때 반복: 소리는 그대로, 진동은 가볍게
    private func repeatFeedback() {
        if sound { Task.detached { AudioServicesPlaySystemSound(1155) } }
        if haptics, hasFullAccess { Self.haptic.play(.repeatDelete) }
    }

    /// Delete repeats while held: after 0.4s, every 0.1s (azooKey's timing), 1초쯤 뒤 두 배, 2초쯤 뒤 세 배 빠르게.
    private var repeating: Task<Void, Never>?
    /// 지금 반복 중인 키: 다른 키에서 손을 떼는 것으로 멈추지 않게
    private var repeatingKey: ObjectIdentifier?
    private func stopRepeating(_ key: ObjectIdentifier) {
        guard repeatingKey == key else { return }
        repeating?.cancel()
        (repeating, repeatingKey) = (nil, nil)
    }

    /// ⌫ 밀기로 이번에 지운 단어 수
    private var wordsDeleted = 0

    /// 커서 앞 단어 하나 (그 앞 띄어쓰기까지)
    private func deletePreviousWord() {
        let before = client.sink.map(\.text) ?? textDocumentProxy.documentContextBeforeInput ?? ""
        guard !before.isEmpty else { return }
        var n = 0
        var chars = Array(before)
        while let c = chars.last, c.isWhitespace { chars.removeLast(); n += 1 }
        if let c = chars.last, !c.isLetter, !c.isNumber { n += 1 } // 문장부호 하나
        else { while let c = chars.last, c.isLetter || c.isNumber { chars.removeLast(); n += 1 } }
        for _ in 0..<max(n, 1) { passToApp(.delete) }
    }

    private func repeatWhileHeld(_ button: UIButton) {
        let id = ObjectIdentifier(button)
        button.addAction(UIAction { [unowned self] _ in
            repeatingKey = id
            wordsDeleted = 0
            repeating?.cancel()
            repeating = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 400_000_000)
                var count = 0
                while !Task.isCancelled {
                    guard self != nil else { return }
                    self?.repeatFeedback()
                    self?.lastInput = nil
                    self?.tap("⌫")
                    count += 1
                    try? await Task.sleep(nanoseconds: count < 10 ? 100_000_000 : count < 30 ? 50_000_000 : 33_000_000)
                }
            }
        }, for: .touchDown)
        button.addAction(UIAction { [unowned self] _ in stopRepeating(id) }, for: [.touchUpInside, .touchUpOutside, .touchCancel])
    }

    /// 글자 키 꾹: 0.45초 뒤부터 0.09초마다 같은 글자 (ㅋ 를 누르고 있으면 ㅋㅋㅋㅋ)
    private func repeatLetterWhileHeld(_ button: UIButton, title: String) {
        let id = ObjectIdentifier(button)
        button.addAction(UIAction { [unowned self] _ in
            repeating?.cancel()
            repeatingKey = id
            repeating = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 450_000_000)
                while !Task.isCancelled {
                    guard let self, downAt[id] != nil, !gestured.contains(id), !numbers else { return }
                    feedback(title)
                    tap(title, touch: nil)
                    lastInput = nil
                    try? await Task.sleep(nanoseconds: 90_000_000)
                }
            }
        }, for: .touchDown)
        button.addAction(UIAction { [unowned self] _ in stopRepeating(id) },
                         for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
    }

    // MARK: - Swipes

    private static let hintTag = 77
    /// 보이지 않는 키 (L 오른쪽 빈칸의 장음): 풍선도 안 띄운다
    private static let invisibleTag = 78
    private var lastSpaceAt: CFTimeInterval = 0
    /// A swipe up this far (pt) types the letter's symbol; space dragged this far sideways starts
    /// moving the cursor, one character per `cursorStep` (Android's values).
    private static let swipeUp: CGFloat = 18, cursorStart: CGFloat = 14, cursorStep: CGFloat = 9
    private weak var spaceKey: UIButton?
    private weak var returnKey: UIButton?

    /// 리턴 키에 입력칸이 원하는 이름 (검색·보내기·이동…), 아이폰 기본 키보드처럼
    private func updateReturnKey() {
        // 이메일·주소 칸으로 옮겨 오면 맨 아래 줄을 그 칸에 맞게 다시 그린다
        if keyStack != nil, translationHost == nil, fieldMode != builtMode { rebuildKeys() }
        updateReturnKeyLabel()
    }

    private func updateReturnKeyLabel() {
        let name: String
        switch textDocumentProxy.returnKeyType ?? .default {
        case .search, .google, .yahoo: name = "검색"
        case .send: name = "보내기"
        case .go, .route: name = "이동"
        case .done: name = "완료"
        case .next: name = "다음"
        case .join: name = "참가"
        case .continue: name = "계속"
        case .emergencyCall: name = "긴급"
        default: name = "return"
        }
        returnKey?.configuration?.attributedTitle = Self.functionTitle(name)
    }
    /// Per key held: where it went down (KeyStack's coordinates), the word's keys before its
    /// letter (for a swipe up to replace it), and whether it became a gesture (no tap on release).
    private var downAt: [ObjectIdentifier: CGPoint] = [:]
    private var keysBefore: [ObjectIdentifier: String] = [:]
    private var gestured: Set<ObjectIdentifier> = []
    /// The key that typed last (nil: a repeat delete, a space): a swipe up replaces only its own letter.
    private var lastInput: ObjectIdentifier?
    private var cursorFrom: CGFloat?

    /// A finger moving on a key: up from a letter types its symbol once; sideways on space moves
    /// the cursor. Anything else stays the key pressed.
    @objc private func dragged(_ button: UIButton, event: UIEvent) {
        let id = ObjectIdentifier(button)
        guard let keyStack, let start = downAt[id], let point = event.touches(for: button)?.first?.location(in: keyStack) else { return }
        if button.accessibilityLabel == "delete" {
            // ⌫ 를 누른 채 왼쪽으로 밀면 한 단어씩 (40pt 마다) 지운다
            let words = Int((start.x - point.x) / 40)
            guard words > wordsDeleted else { return }
            repeating?.cancel()
            repeating = nil
            gestured.insert(id)
            if !session.keys.isEmpty || session.conversion != nil { session.commit(client: client) }
            forgetTouches()
            lastInput = nil
            for _ in wordsDeleted..<words { deletePreviousWord() }
            wordsDeleted = words
            refreshCandidates()
            return
        }
        if button === spaceKey {
            if cursorFrom == nil {
                guard abs(point.x - start.x) >= Self.cursorStart else { return }
                gestured.insert(id) // no space on release
                cursorFrom = start.x
                settleCheck(.now)
                lastInput = nil
                if !session.keys.isEmpty || session.conversion != nil {
                    session.commit(client: client) // the word goes in as it is
                    forgetTouches()
                    refreshCandidates()
                }
            }
            let from = cursorFrom ?? start.x
            let steps = Int((point.x - from) / Self.cursorStep)
            if steps != 0 {
                if client.sink == nil { textDocumentProxy.adjustTextPosition(byCharacterOffset: steps) } // 요청 칸엔 커서가 없다 (늘 끝)
                cursorFrom = from + CGFloat(steps) * Self.cursorStep
            }
            return
        }
        guard Self.preferences?.swipeSymbols != false, !numbers, !gestured.contains(id), start.y - point.y > Self.swipeUp,
              let letter = letterKeys.first(where: { $0.button === button })?.letter else { return }
        gestured.insert(id)
        // only while its letter is the last thing typed (no other finger, no repeat delete since)
        // 위로 밀면 그 키의 영문 글자 (ㅂ → q, Shift 면 Q) 가 그대로 들어간다 (예전엔 숫자·기호)
        let english = Character(shifted ? letter.uppercased() : String(letter))
        guard lastInput == id, let before = keysBefore[id] else { return }
        let symbol = english
        repeating?.cancel(); repeating = nil
        settleCheck(.now)
        replaceLastKey(before: keysBefore[id] ?? before, symbol: symbol)
        if popupKey === button { popup.text = String(symbol) }
    }

    /// A letter swiped up becomes `symbol`: Delete takes it back; where Delete took more (a kana:
    /// か for its a), the keys before it are typed again first.
    private func replaceLastKey(before: String, symbol: Character) {
        (lastLetter, deletedLetter) = (nil, nil) // the letter became a symbol: no retype to learn from
        send(.delete)
        let now = session.keys
        if before.hasPrefix(now) { for c in before.dropFirst(now.count) { send(c.isLetter ? .letter(c) : .printable(c)) } }
        send(.printable(symbol))
    }

    /// translate-kemo: 아이폰 기본 두벌식 자판처럼 가운데에 자모 하나(시프트면 ㅃ·ㅒ), 왼쪽 위에 작은 영문
    /// (영어·일본어 로마자도 같은 키로 친다). 123 모드에선 기호. 누를 때 풍선도 자모가 뜬다.
    private func label(_ button: UIButton, _ letter: Character) {
        let hint = button.viewWithTag(Self.hintTag) as? UILabel
        hint?.isHidden = numbers || Self.preferences?.hints == false
        hint?.text = shifted ? letter.uppercased() : String(letter)
        button.configuration?.attributedSubtitle = nil
        if numbers {
            button.configuration?.contentInsets = .zero
            button.configuration?.attributedTitle = Self.functionTitle(symbol(letter).map(String.init) ?? "", size: 22)
            return
        }
        let jamo = Self.jamo[letter].map { shifted ? ($0.1 ?? $0.0) : $0.0 } ?? String(letter)
        let english = shifted ? letter.uppercased() : String(letter)
        // 영어·일본어로 이어 치는 중: 가운데 영문, 왼쪽 위 자모 (보조 글자를 꺼 뒀어도 자모는 보인다)
        let latin = latinFace || builtMode == .email
        if latin { hint?.text = jamo; hint?.isHidden = builtMode == .email }
        button.configuration?.attributedTitle = AttributedString(latin ? english : jamo, attributes: .init([.font: Self.font(23)]))
        // 왼쪽 위 영문과 겹치지 않게 자모를 조금 아래로 (가운데에서 4pt)
        button.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 8 * Self.scale, leading: 0, bottom: 0, trailing: 0)
    }

    /// 기본 키보드에 쓰인 글자 (영문 키 이름 → 보이는 글)
    private static let faces = ["space": "", "⇧": "", "⌫": "", "-": "ー"]
    /// 기본 키보드처럼 SF Symbols 로 그리는 키
    private static let symbolNames = ["⇧": "shift", "⌫": "delete.left"]

    private func setSymbol(_ button: UIButton, _ name: String) {
        button.configuration?.attributedTitle = nil
        button.configuration?.image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18 * Self.scale, weight: .regular))
    }

    /// Relabel the letter keys and the shift key after the symbol mode or page changed. In 123 mode
    /// the shift key is the page switch: #+= on the first page, 123 on the second; a letter otherwise.
    private func updateSymbolKeys() {
        // 글자가 바뀔 때 스르륵(페이드) 말고 바로 바뀌게
        UIView.performWithoutAnimation {
            relabelKeys()
            applyRowShapes(animated: false)
            keyStack?.layoutIfNeeded()
        }
    }

    private func relabelKeys() {
        if let switchKey {
            if numbers {
                switchKey.configuration?.attributedTitle = nil
                switchKey.configuration?.image = Self.emojiKeyIcon()
            } else {
                switchKey.configuration?.image = nil
                switchKey.configuration?.attributedTitle = Self.functionTitle(Self.preferences?.switchLabel ?? "한Aあ")
            }
            switchKey.accessibilityLabel = numbers ? "이모지" : "switch language"
        }
        letterKeys.forEach { label($0.button, $0.letter) }
        for (button, letter) in symbolKeys {
            button.configuration?.attributedTitle = Self.functionTitle(numbers ? symbol(letter).map(String.init) ?? "" : "", size: 22)
        }
        if let shiftKey {
            if numbers {
                shiftKey.configuration?.image = nil
                shiftKey.configuration?.attributedTitle = Self.functionTitle(secondSymbols ? "123" : "#+=", size: 16)
            } else {
                setSymbol(shiftKey, capsLock ? "capslock.fill" : shifted ? "shift.fill" : "shift")
            }
        }
    }

    /// 단어를 마칠 때: 영어·일본어로 두 단어를 이어 쳤으면 키 가운데를 영문으로, 한국어 단어가 나오면 다시 자모로
    private func noteWordLanguage(_ language: Language?) {
        switch language {
        case .english?: latinRun += 1
        // 일본어는 띄어쓰기가 없어서 "두 단어" 가 거의 안 나온다: 한 구절을 확정하면 바로 (짧은 영어처럼 헷갈릴 일도 적다)
        case .japanese?: latinRun = max(latinRun + 1, 2); japaneseInRun = true
        case .korean?, .mixed?: latinRun = 0; japaneseInRun = false
        case nil: return
        }
        setLatinFace(latinRun >= 2 && Self.preferences?.latinFace != false)
        // 일본어 자판 배치 (ー 키)는 지금 일본어를 치고 있을 때만: 영어 단어가 나오면 영어 자판 자리로,
        // 한국어가 나오면 한국어 자리로 돌아온다
        setJapaneseLayout(latinFace && language == .japanese)
    }

    /// 가운데 줄 오른쪽 반 칸 키: 기호 자판에선 10번째 기호, 일본어 배치에선 보이는 ー, 아니면 안 보이는 칸
    /// (일본어를 쓰면 누르는 자리는 장음, 안 쓰면 누를 수 없는 빈칸)
    private func styleDash() {
        guard let dash = dashKey else { return }
        let symbol = numbers ? symbol("-").map(String.init) : nil
        let visible = numbers || japaneseLayout
        dash.tag = visible ? 0 : Self.invisibleTag
        dash.configuration?.attributedTitle = symbol.map { Self.functionTitle($0, size: 22) }
            ?? (japaneseLayout ? Self.functionTitle("ー", size: 20) : nil)
        dash.configurationUpdateHandler = visible
            ? { Self.paint($0, pressed: $0.isHighlighted) }
            : { Self.paint($0, pressed: false, visible: false) }
        dash.isUserInteractionEnabled = visible || Self.preferences?.japanese == true
        dash.setNeedsUpdateConfiguration()
    }

    private func setLatinFace(_ on: Bool) {
        guard on != latinFace else { return }
        latinFace = on
        guard !numbers, keyStack != nil else { return }
        // 키마다 글자만 스르륵 (줄 전체를 사진 찍어 바꾸면 배치가 움직이는 애니메이션과 부딪혔다)
        for (button, letter) in letterKeys {
            UIView.transition(with: button, duration: 0.28, options: [.transitionCrossDissolve, .allowUserInteraction, .beginFromCurrentState]) {
                self.label(button, letter)
            }
        }
    }

    private func setJapaneseLayout(_ on: Bool) {
        guard on != japaneseLayout else { return }
        japaneseLayout = on
        applyRowShapes(animated: !numbers)
    }

    /// 줄 모양을 지금 상태에 맞춘다: 가운데 줄 10칸 (기호 자판·일본어 배치), 셋째 줄 넓은 5칸 (기호 자판).
    /// 일본어 배치로 바뀔 땐 부드럽게, 123 을 누를 땐 애플처럼 바로.
    private func applyRowShapes(animated: Bool) {
        guard let keyStack, !middleJapanese.isEmpty else { return }
        let ten = numbers || japaneseLayout, wide = numbers
        let changed = appliedShape.map { $0.ten != ten || $0.wide != wide } ?? true
        if changed {
            if appliedShape?.ten != ten {
                NSLayoutConstraint.deactivate(ten ? middleKorean : middleJapanese)
                NSLayoutConstraint.activate(ten ? middleJapanese : middleKorean)
            }
            appliedShape = (ten, wide)
        }
        let apply = {
            // 가운데 줄 왼쪽 빈칸은 숨기지 않고 폭 0 + 간격 0 으로 접는다 (스택 안 숨기기는 제약 바꾸기와 겹치면 꼬였다)
            if let spacer = self.middleSpacer, let row = spacer.superview as? UIStackView {
                row.setCustomSpacing(ten ? 0 : self.shape.gap, after: spacer)
            }
            self.thirdLetters?.isHidden = wide
            self.thirdSymbols?.isHidden = !wide
            keyStack.layoutIfNeeded()
            self.updatePhoto()
        }
        if let dash = dashKey, animated {
            UIView.transition(with: dash, duration: 0.28, options: [.transitionCrossDissolve, .allowUserInteraction]) { self.styleDash() }
        } else {
            styleDash()
        }
        // 숨은 키·누를 수 없는 칸은 가까운 키 찾기에서 뺀다
        // (줄 숨기기는 아래 apply 에서 하므로 지금 숨김 상태가 아니라 wide 로 고른다: 전엔 숨은 글자 줄이 눌렸다)
        let hiddenRow = wide ? thirdLetters : thirdSymbols
        keyStack.keys = keyButtons.filter { $0.superview !== hiddenRow && ($0 !== dashKey || dashKey?.isUserInteractionEnabled == true) }
        guard changed else { return }
        if animated {
            UIView.animate(withDuration: 0.32, delay: 0, usingSpringWithDamping: 0.92, initialSpringVelocity: 0,
                           options: [.allowUserInteraction, .beginFromCurrentState], animations: apply)
        } else {
            UIView.performWithoutAnimation(apply)
        }
    }

    // MARK: - Keys

    /// 시프트를 누르고 있는 동안 글자를 쳤는지 (떼면 소문자로)
    private var shiftUsed = false

    private func shiftReleased() {
        guard shiftUsed else { return }
        shiftUsed = false
        guard shifted, !capsLock, !numbers else { return }
        shifted = false
        updateSymbolKeys()
    }

    func tap(_ title: String, touch: CGPoint? = nil) {
        // 확인 중에 글자를 더 치면 확인은 그대로 이어 간다 (빨리 치면 확인을 포기해서 앞 글자가 딸려 왔다)
        let isLetter = !numbers && title.count == 1 && title.first?.isLetter == true
        settleCheck(isLetter || title == "⇧" || check?.separate == true ? .timer : .now)
        // 아직 모르는데 띄어쓰기·지우기 등을 쳤다: 짐작으로 끝내지 않고, 확인이 끝나면 (길어야 0.3초쯤) 친 순서대로 넣는다
        if check?.separate == true, !held.isEmpty || !(isLetter || title == "⇧") {
            held.append((title, touch))
            return
        }
        // 다시 보기를 기다리는 중에 바로 쳤다: 지금 본다 (보내고 곧장 다음 말을 칠 때)
        // 이어 치던 단어가 있는데 손을 잠깐 멈췄다가 (0.6초 넘게) 다시 친다: 그 사이 보내기·커서 이동이 있었을 수 있으니
        // 화면을 다시 본다. 화면 끝에 그 단어가 없으면 새로 시작 (안 그러면 보낸 메시지 끝 단어를 다시 써넣었다).
        // 빠르게 치는 중엔 안 본다: 앱이 아직 못 따라와 비어 보여 자모가 갈라졌다.
        let paused = !client.marked.isEmpty && CACurrentMediaTime() - client.lastWriteAt > 0.6
        if check == nil, emptyRecheck != nil || externalChange || paused {
            // 글자는 holdLetter 가 확인한다. 띄어쓰기·지우기 등은 확인할 수 없으니 보낸 단어를 다시 건드리지 않게 끝낸다
            if externalChange, !isLetter, title != "⇧", !client.marked.isEmpty { endWordForNewText() }
            emptyRecheck?.cancel(); emptyRecheck = nil; externalChange = false
            documentChanged()
        }
        // 쉰 시간은 누른 때부터 잰다: 확인이 끝나며 글을 다시 쓰면 '마지막으로 쓴 때' 가 늦어져 쉰 걸 놓쳤다
        let pause = CACurrentMediaTime() - lastKeyAt
        if title != "⇧" { lastKeyAt = CACurrentMediaTime() }
        calibrate(title, touch: touch)
        clipTools = false
        if title == "⌫" { lastDeleteAt = CACurrentMediaTime() }
        // Field timing: the whole key path (touch correction, autocorrect, compose, host writes),
        // logged to the slip log when it stalls on the main thread — only the key kind, never the
        // character, like the rest of the log. Covers every exit, the Japanese-return one included.
        (ProxyClient.xpcTime, ProxyClient.xpcCalls) = (0, 0)
        let startedAt = CACurrentMediaTime()
        defer {
            let ms = (CACurrentMediaTime() - startedAt) * 1000
            if ms >= Self.slowKeyMs, !sensitive {
                let kind = title == "⌫" ? "del" : title == "space" ? "space" : title == "return" ? "return"
                    : (title.count == 1 && (title.first?.isLetter ?? false)) ? "letter" : "key"
                SlipLog.write(String(format: "SLOW %@ %.0fms xpc=%.0fms/%d", kind, ms, ProxyClient.xpcTime * 1000, ProxyClient.xpcCalls))
            }
        }
        offer = nil
        (caretChoices, caretNote, caretGuesses) = (nil, nil, nil)
        endCaretAI()
        let earlier = review
        let key: InputSession.Key
        switch title {
        case "⇧":
            if numbers { secondSymbols.toggle() } // in 123 mode the shift key switches symbol pages
            else if capsLock { capsLock = false; shifted = false }
            else if shifted, CACurrentMediaTime() - lastShiftAt < 0.35 { capsLock = true } // 두 번 빠르게: 고정
            else { shifted.toggle() }
            lastShiftAt = CACurrentMediaTime()
            shiftUsed = false
            updateSymbolKeys()
            return
        case "123":
            setNumbers(!numbers)
            return
        case "⌫":
            key = .delete
        case "한あA" where numbers: // 숫자 자판에선 이 자리가 이모지
            openEmoji()
            return
        case "한あA": key = .cycle // always a switch key, unlike Esc (AppPolicy.standardSwitchKeys)
        case ".com":
            session.commit(client: client)
            forgetTouches()
            put(".com")
            lastInput = nil
            refreshCandidates()
            return
        case "space" where client.sink != nil:
            key = .printable(" ")
        case "return" where emojiSearch != nil: // 찾은 것은 그대로 두고 치던 글자만 확정
            session.commit(client: client)
            refreshCandidates()
            return
        case "return" where client.sink != nil:
            panelSink?.submit() // 요청 칸: 엔터로 보내기
            refreshCandidates()
            return
        case "space":
            // 스페이스 두 번: 단어 뒤 공백을 ". " 으로 (아이폰 기본 키보드처럼)
            let now = CACurrentMediaTime()
            defer { lastSpaceAt = now }
            if Self.preferences?.doubleSpacePeriod != false, now - lastSpaceAt < 0.45, session.keys.isEmpty,
               let before = textDocumentProxy.documentContextBeforeInput, before.hasSuffix(" "),
               let prev = before.dropLast().last, prev.isLetter || prev.isNumber {
                send(.delete)
                send(.printable("."))
                lastSpaceAt = 0
                key = .printable(" ")
                break
            }
            autocorrect()
            key = .printable(" ")
            backFromNumbers = numbers && typedSymbol // 기호 치고 띄어쓰기: 글자 자판으로 (아이폰 기본 키보드처럼, 숫자만 쳤으면 그대로)
        case "return":
            // 일본어를 치는 중: 엔터는 친 히라가나 그대로 확정 (맨 앞 추천이 히라가나라서)
            if !session.typingCandidates.isEmpty {
                TraceLog.write("KEY return → kana \(client.marked)")
                noteWordLanguage(.japanese) // 엔터로 확정한 일본어도 센다
                session.commitKana(client: client)
                forgetTouches()
                refreshCandidates()
                return
            }
            key = .enter
        case _ where numbers && title.count == 1 && symbol(title.first!) != nil:
            let symbol = symbol(title.first!)!
            if Self.wordEnds.contains(String(symbol)) { autocorrect() }
            if !symbol.isNumber { typedSymbol = true }
            key = .printable(symbol)
        default:
            if Self.wordEnds.contains(title) { autocorrect() } // as Space does: "dont." is "don't."
            let letter = Character(title) // 옆 키 보정은 누를 때 KeyStack 이 다음 글자 점수로 미리 한다
            // 시프트를 누른 채면 뗄 때까지 계속 대문자. 단 막 누른 직후 (0.3초) 의 두 번째 글자는 빠르게 치다
            // 손가락이 겹친 것이라 한 글자만 (예전처럼)
            let held = shiftKey.map { downAt[ObjectIdentifier($0)] != nil } ?? false
            let rolled = held && shiftUsed && !capsLock && CACurrentMediaTime() - lastShiftAt < 0.3
            let c = Character(shifted && !rolled ? letter.uppercased() : String(letter))
            if held { shiftUsed = true }
            key = c.isLetter ? .letter(c) : .printable(c)
            // one-shot shift, inline so it doesn't clear a correction this same tap just made (VETO)
            if shifted, !capsLock, !held { shifted = false; letterKeys.forEach { label($0.button, $0.letter) }; updateSymbolKeys() }
        }
        if case .letter(let c) = key, holdLetter(c, touch: touch, after: pause) { return }
        let before = session.keys
        send(key, touch: touch)
        if case .printable = key, let earlier {
            if review?.at == earlier.at { review = nil }
            reviewEarlier(earlier)
        }
        // 변환 버튼으로 바꾼 게 학습됐으면 (rladPwns → 김예준) 학습 기록에도
        if case .cycle = key, let learned = session.learned, !sensitive {
            let keys = before.isEmpty ? (lastTyped?.keys ?? "") : before
            SlipLog.write("LEARN \(keys) → \(learned.text)")
            LearnLog.add(keys: keys, text: learned.text, language: "\(learned.language)")
        }
        if backFromNumbers {
            backFromNumbers = false
            setNumbers(false)
        }
        learnFromBackspace(key, touch: touch, keysBefore: before)
    }

    // MARK: - 보낸 메시지 끝이 딸려 오지 않게

    /// 라인처럼 보낸 뒤에도 옛 글을 알려 주는 앱에선, 치던 단어가 화면에 아직 있는지 읽어서는 알 수 없다. 우리가 글을
    /// 넣으면 그제야 앱이 진짜 글을 알려 준다. 그래서 보냈을 수도 있을 때 (`separate`) 는 새 글자들을 앞 단어와 합치지
    /// 않고 따로 보여 주다가 ("왜" + "나"), 앱이 알려 준 글에 앞 단어가 있으면 합치고, 없으면 새 단어로 둔다.
    /// 그 사이 글자를 더 쳐도 계속 모은다. 보냈을 것 같지 않지만 아주 빠르게 보냈을 수도 있을 때는 평소처럼 합쳐
    /// 놓고 지켜보다가, 단어 앞에 있던 글이 사라졌으면 그 뒤에 친 글자만으로 다시 쓴다.
    private struct SendCheck {
        var letters: [(letter: Character, touch: CGPoint?)]
        let word: String // 치던 단어
        let old: String? // 확인을 시작할 때 앱이 알려 준 글
        let prefix: String // 그중 단어 앞의 글
        let separate: Bool
        let suspect: Bool // 앱이 글을 바꾼 낌새가 있었다
        let korean: Bool
        let at: CFTimeInterval
        /// 마지막 글자 뒤로 다시 본 횟수 (0.05초마다). 시계로 재면 버벅인 동안 앱의 알림을 못 받고도 다 기다린 줄 안다
        var looks = 0
        /// 마지막 글자 뒤로 앱이 글이 바뀌었다고 알려 왔다
        var echoed = false

        /// 따로 보여 주는 글
        var shown: String {
            let keys = String(letters.map(\.letter))
            return korean ? HangulComposer.compose(keys: keys)?.text ?? keys : keys
        }
    }
    private var check: SendCheck?
    /// 쓴 직후인데 앱이 글을 바꾼 낌새가 있던 때
    private var suspectAt: CFTimeInterval = 0
    private var lastKeyAt: CFTimeInterval = 0
    /// 넣은 글자가 아직 앞 단어와 따로 있다
    var isChecking: Bool { check?.separate == true }
    private enum Settle { case timer, now }
    /// 확인이 끝나기를 기다리는 키 (띄어쓰기 등과 그 뒤에 친 것)
    private var held: [(title: String, touch: CGPoint?)] = []

    /// 글자 하나를 확인하며 넣는다. true: 따로 넣었으니 세션에 보내지 않는다.
    private func holdLetter(_ letter: Character, touch: CGPoint?, after gap: CFTimeInterval) -> Bool {
        // 확인이 안 끝났는데 또 쉬었다 쳤다: 그 사이 보냈을 수 있으니 여기까지 끝내고 새로 확인한다
        // (지켜보던 것도: 보내기 전에 친 글자가 새 메시지에 섞여 들어갔다)
        if let c = check, gap > (c.separate ? 0.3 : 0.15) { settleCheck(.now) }
        if var c = check {
            let before = c.shown
            c.letters.append((letter, touch))
            (c.looks, c.echoed) = (0, false)
            check = c
            if c.separate { client.showPending(before, c.shown) }
            return c.separate
        }
        guard gap > 0.15, client.sink == nil, !typesRaw, !client.marked.isEmpty, !session.keys.isEmpty, session.conversion == nil else { return false }
        let word = client.marked, old = textDocumentProxy.documentContextBeforeInput
        let there = old?.hasSuffix(word) == true
        let prefix = there ? String(old!.dropLast(word.count)) : ""
        let suspect = suspectAt > client.lastWriteAt || !there
        // 한 단어뿐인 칸은 합친 뒤엔 알아볼 길이 없어 (앞의 글이 없다) 조금만 쉬어도 따로 넣는다
        let separate = suspect || gap > 0.5 || (prefix.isEmpty && gap > 0.3)
        guard separate || !prefix.isEmpty else { return false }
        let c = SendCheck(letters: [(letter, touch)], word: word, old: old, prefix: prefix, separate: separate, suspect: suspect,
                          korean: session.lastTrace?.decision.language == .korean, at: CACurrentMediaTime())
        check = c
        if separate { client.showPending("", c.shown) }
        pollCheck()
        return separate
    }

    private func pollCheck() {
        guard let started = check?.at else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self, check?.at == started else { return }
            check?.looks += 1
            settleCheck(.timer)
            pollCheck()
        }
    }

    /// 확인을 끝낸다: 잠깐씩 다시 볼 때, 또는 글자가 아닌 일이 바로 이어질 때 (`now`).
    private func settleCheck(_ how: Settle) {
        guard let c = check else { return }
        // 앱은 우리가 마지막으로 쓴 뒤에야 진짜 글을 알려 준다: 첫 글자가 아니라 마지막에 쓴 때부터 잰다
        // (빨리 이어 치면 진짜 글이 오기 전에 결론을 냈다). 쉬지 않고 쳐도 1.5초면 끝낸다
        let waited = CACurrentMediaTime() - c.at > 1.5 ? 1.5 : Double(c.looks) * 0.05
        let now = textDocumentProxy.documentContextBeforeInput
        guard c.separate else { // 합쳐 놓고 지켜보는 중
            let gone = ProxyClient.prefixGone(c.prefix, word: client.marked, now: now) == true
            if gone || how == .now || waited > 0.4 { check = nil }
            if gone { retype(c, screen: client.marked, base: "", word: "") }
            return
        }
        let shown = c.shown
        let gone = ProxyClient.wordGone(c.word, probe: shown, old: c.old, now: now, settled: waited > 0.3)
        // 앞 단어가 있다고 나와도 조금 기다린다: 앱이 알려 준 글이 아니라 iOS 의 짐작일 수 있다 (앱의 알림이 왔으면 짧게)
        if how == .timer, gone != true, waited < (gone == false ? (c.echoed ? 0.09 : 0.2) : 0.3) { return }
        check = nil
        if gone ?? c.suspect {
            retype(c, screen: shown, base: "", word: "")
        } else {
            retype(c, screen: c.prefix + c.word + shown, base: c.prefix, word: c.word)
        }
        let keys = held
        held = []
        for key in keys { tap(key.title, touch: key.touch) }
    }

    /// 확인하며 모은 글자들을 세션에 친다: 치던 단어 `word` 에 이어서, 비었으면 새 단어로.
    private func retype(_ c: SendCheck, screen: String, base: String, word: String) {
        if word.isEmpty {
            if !sensitive { SlipLog.write("SENT 보낸 뒤라 새 단어로") }
            client.forgetMarked()
            session.commitForNewContext(client: nil)
            forgetTouches()
            (lastTyped, lastFix, offer, review) = (nil, nil, nil, nil)
            latinRun = 0; japaneseInRun = false
            setLatinFace(false); setJapaneseLayout(false)
            keysBefore = keysBefore.mapValues { _ in "" }
        }
        client.replay(screen: screen, base: base, word: word) {
            for l in c.letters {
                let before = session.keys
                send(.letter(l.letter), touch: l.touch)
                learnFromBackspace(.letter(l.letter), touch: l.touch, keysBefore: before)
            }
        }
    }

    /// The letter last typed, where it was touched and the keys before it; after ⌫ took it back,
    /// the same for the letter it may be retyped as.
    private var lastLetter: (letter: Character, touch: CGPoint, keysBefore: String)?
    private var deletedLetter: (letter: Character, touch: CGPoint, keysBefore: String)?

    /// A letter taken back with ⌫ and retyped as a neighbor key (ㅏ, ⌫, ㅣ) is a fix like a picked
    /// nearby-key suggestion: they meant the neighbor where they first touched, a sample for it,
    /// when that touch lay at least a quarter of the way toward the neighbor (a change of mind,
    /// cat → car, touches t in the middle). Most people fix typos this way and never touch the bar.
    private func learnFromBackspace(_ key: InputSession.Key, touch: CGPoint?, keysBefore: String) {
        defer { if case .delete = key {} else { deletedLetter = nil } }
        switch key {
        case .letter(let c):
            let typed = Character(c.lowercased())
            if let d = deletedLetter, d.letter != typed, d.keysBefore == keysBefore,
               let center = keyCenter(typed), let wrong = keyCenter(d.letter),
               case let (vx, vy) = (center.x - wrong.x, center.y - wrong.y), hypot(vx, vy) < Self.neighborReach * Self.scale {
                let toward = ((d.touch.x - wrong.x) * vx + (d.touch.y - wrong.y) * vy) / (vx * vx + vy * vy)
                let learned = adaptToTouch && toward >= 0.25
                if learned {
                    calibration.add(typed, dx: d.touch.x - center.x, dy: d.touch.y - center.y)
                    updateOffsets()
                }
                TraceLog.write("LEARN-BS \(d.letter)→\(typed) \(d.touch.x - center.x) \(d.touch.y - center.y) toward=\(toward)")
                if !sensitive { SlipLog.write(String(format: "SLIP %@→%@ %.0f %.0f toward=%.2f%@", String(d.letter), String(typed),
                                                     d.touch.x - wrong.x, d.touch.y - wrong.y, toward, learned ? " learned" : "")) }
            }
            lastLetter = touch.map { (typed, $0, keysBefore) }
        case .delete:
            // ⌫ took back exactly the last letter: a retype of it may follow
            deletedLetter = lastLetter.flatMap { $0.keysBefore == session.keys ? $0 : nil }
            lastLetter = nil
        default:
            lastLetter = nil
        }
    }

    /// How far apart (centers, pt at scale 1) two keys can be and still be a slip of the thumb:
    /// one key pitch sideways or one row down with half a pitch sideways (k→m, l→m), not across.
    static let neighborReach: CGFloat = 60

    /// A key that took longer than this on the main thread gets a SLOW line in the slip log, to
    /// find where real-device lag comes from. ponytail: drop the SLOW logging once it's pinned.
    private static let slowKeyMs = 30.0, slowBarMs = 60.0

    /// A key to the session (or the app), the touches following the session's keys.
    private func send(_ key: InputSession.Key, touch: CGPoint? = nil) {
        if typesRaw { // 언어 전환 키는 할 일이 없다
            passToApp(key)
            scheduleCandidates()
            return
        }
        let before = touchKeys
        Self.keyCount += 1
        TraceLog.write("KEY \(key)" + (Self.keyCount % 100 == 0 ? " #\(Self.keyCount) \(TraceLog.footprint)" : ""))
        (converter as? AzooKeyConverter)?.forgetNextWords() // a commit by this key brings new ones
        if !session.handle(key, client: client) {
            TraceLog.write("  passToApp")
            passToApp(key)
        }
        if let trace = session.lastTrace { TraceLog.write("  decided \(trace.decision.language) [\(trace.keys)] \(trace.decision.explanation)") }
        switch key {
        case .letter(let c), .printable(let c): follow(before: before, typed: c, touch: touch)
        default: follow(before: before, typed: nil, touch: nil)
        }
        scheduleCandidates()
    }

    /// The bar waits for a pause in typing: building it (kanji conversion, the spell checker, up
    /// to 30 buttons) took up to 0.5s a key in Japanese and held up the next touch. The marked
    /// text still changes on each key. HeliBoard waits 100ms the same way.
    /// ponytail: a fixed delay; move the conversion off the main thread if pauses still stutter.
    private var pendingCandidates: DispatchWorkItem?
    private static let candidateDelay = 0.08

    private func scheduleCandidates() {
        pendingCandidates?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.flushCandidates() }
        pendingCandidates = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.candidateDelay, execute: work)
    }

    /// The bar for the keys typed so far, now (Space autocorrects from it).
    private func flushCandidates() {
        guard let work = pendingCandidates else { return }
        work.cancel()
        pendingCandidates = nil
        let start = CACurrentMediaTime()
        refreshCandidates()
        let ms = (CACurrentMediaTime() - start) * 1000
        TraceLog.write(String(format: "  bar %.1fms %d", ms, candidateRow.arrangedSubviews.count))
        if ms >= Self.slowBarMs, !sensitive { SlipLog.write(String(format: "SLOW bar %.0fms %d", ms, candidateRow.arrangedSubviews.count)) }
    }

    /// 글을 지금 쓰는 칸에: 앱, 또는 패널의 요청 칸
    private func put(_ text: String) {
        if let sink = client.sink { sink.text += text } else { textDocumentProxy.insertText(text) }
    }

    /// What the app would do with a key the session didn't take.
    private func passToApp(_ key: InputSession.Key) {
        if let sink = client.sink { // 패널 요청 칸에 쓰는 중
            switch key {
            case .letter(let c), .printable(let c): sink.text.append(c)
            case .delete: if !sink.text.isEmpty { sink.text.removeLast() }
            default: break
            }
            return
        }
        switch key {
        case .letter(let c), .printable(let c): ProxyClient.timed { textDocumentProxy.insertText(String(c)) }
        case .delete: ProxyClient.timed { textDocumentProxy.deleteBackward() }
        case .enter: ProxyClient.timed { textDocumentProxy.insertText("\n") }
        default: break
        }
    }

    // MARK: - Typing correction

    /// Keys after a word that correct it, as the system keyboard does.
    private static let wordEnds: Set<String> = [".", ",", "?", "!"]

    /// 바로 앞에 넣은 단어 (뒤에 붙은 띄어쓰기·문장부호 하나까지는 그대로 두고) 를 `text` 로 바꾼다.
    /// 그 단어가 커서 앞에 그대로 있을 때만.
    private func swapLast(_ word: String, with text: String) -> Bool {
        guard let ctx = textDocumentProxy.documentContextBeforeInput else { return false }
        var tail = ""
        if !ctx.hasSuffix(word) {
            guard let last = ctx.last, last == " " || Self.wordEnds.contains(String(last)), ctx.dropLast().hasSuffix(word) else { return false }
            tail = String(last)
        }
        return swap(word + tail, with: text + tail)
    }

    /// 단어를 고쳐 넣고, 막대에 원래 글을 띄운다 (누르면 되돌리고 다음부턴 안 고친다).
    private func applyFix(_ word: String, _ fix: String, suppress: Bool, prefix: String) {
        guard replaceWord(with: fix) else { return }
        lastFix = (word, fix, suppress, prefix, CACurrentMediaTime())
        offer = ("“\(word)”", { [unowned self] in
            guard swapLast(fix, with: word) else { return }
            if suppress { PersonalFixes.veto(wrong: word, fix: fix) }
            SlipLog.write("VETO \(word) → \(fix)")
            lastFix = nil
        })
    }

    /// The user's lexicon (Settings › General › Keyboard › Text Replacement, and contacts' names),
    /// asked for once a launch.
    private static var lexicon: [UILexiconEntry]?

    /// The word being typed, fixed before Space or punctuation: a text replacement shortcut first
    /// (omw → On my way!), then the typo fix, never for a name in the lexicon.
    private func autocorrect() {
        flushCandidates()
        let word = client.marked
        if !word.isEmpty, client.sink == nil { noteWordLanguage(session.lastTrace?.decision.language) }
        guard !word.isEmpty, !sensitive, client.sink == nil else { return } // a password is what it is
        // A word straight after . / @ : (README.md, a URL, an address) isn't one to correct.
        let attached = textDocumentProxy.documentContextBeforeInput?.dropLast(word.count).last
            .map { $0.isPunctuation || $0.isSymbol } ?? false
        guard !attached else { return }
        let keys = session.keys, language = session.lastTrace?.decision.language
        let prefix = String((textDocumentProxy.documentContextBeforeInput ?? "").dropLast(word.count))
        // 고친 걸 지우고 원래대로 똑같이 다시 쳤다: 그게 맞는 말이다. 두고, 다음부터도 안 고친다
        if let f = lastFix, f.word == word, f.prefix == prefix, CACurrentMediaTime() - f.at < 120 {
            if f.suppress { PersonalFixes.veto(wrong: f.word, fix: f.fix) }
            SlipLog.write("VETO \(f.word) → \(f.fix)")
            lastFix = nil
            return
        }
        let last = lastTyped
        lastTyped = (keys, language, prefix, CACurrentMediaTime())
        // 지우고 같은 키를 다시 쳤다: 언어가 틀렸을 수 있으니 다른 언어를 막대에 띄운다 (저절로 바꾸진 않는다:
        // 그냥 지웠다 다시 쓴 "진짜" 가 로마자로 바뀌고 그대로 기억됐다)
        if let last, last.keys == keys, last.language == language, last.prefix == prefix,
           CACurrentMediaTime() - last.at < 120 { offerOtherLanguage(word: word, keys: keys, from: language) }
        // 지우고 같은 키를 한あA 로 언어를 바꿔 다시 쳤다 (dkssud → 지우고 → 한국어로 안녕): 그 키는 이 언어로 기억
        if let last, last.keys == keys, last.prefix == prefix, CACurrentMediaTime() - last.at < 120,
           let language, let before = last.language, before != language, Self.preferences?.autocorrect != false,
           keys.count >= 2, keys.allSatisfy({ $0.isASCII && $0.isLetter }) {
            session.engine.learn(keys, as: language, engineChoice: before)
            session.engine.learn(keys, as: language, engineChoice: before)
            SlipLog.write("LANG-LEARN \(keys) → \(word)")
            LearnLog.add(keys: keys, text: word, language: "\(language)")
        }
        // Taken back and retyped with a key or two different: this person's correction, remembered.
        if personalFixable, PersonalFixes.isCorrection(longest: retypedFrom, final: session.keys) {
            let n = PersonalFixes.record(wrong: retypedFrom, right: session.keys)
            let korean = session.lastTrace?.decision.language == .korean
            PersonalFixes.setText(wrong: retypedFrom, (korean ? HangulComposer.compose(keys: retypedFrom)?.text ?? retypedFrom : retypedFrom, word))
            SlipLog.write("RETYPE \(retypedFrom) → \(session.keys) ×\(n)")
        }
        let entry = Self.lexicon?.first { $0.userInput.caseInsensitiveCompare(word) == .orderedSame }
        if let entry, entry.documentText != entry.userInput {
            TraceLog.write("REPLACE \(word) → \(entry.documentText)")
            if !sensitive { SlipLog.write("PICK \(word) → \(entry.documentText)") }
            applyFix(word, entry.documentText, suppress: false, prefix: prefix)
            return
        }
        guard entry == nil else { return }
        guard Self.preferences?.autocorrect != false else { return }
        // 자주 틀리는 맞춤법 (몇일 → 며칠, 할께 → 할게): 한 키 실수 교정보다 먼저
        if Self.preferences?.spellFix != false, let fix = KoreanSpellFix.fix(word), !PersonalFixes.isVetoed(wrong: word, fix: fix) {
            TraceLog.write("SPELL \(word) → \(fix)")
            if !sensitive { SlipLog.write("SPELL \(word) → \(fix)") }
            applyFix(word, fix, suppress: true, prefix: prefix)
            return
        }
        // Kana with romaji left over (てh) goes in as English: its typo fix too.
        let leftover = session.lastTrace?.decision.language == .japanese && word.contains(where: \.isASCII)
        // With the bar's suggestions off, the fix is looked up only here, on Space.
        let current = Self.preferences?.suggestions == false ? wordSuggestions()?.suggestions : suggestions
        // 자주 쓰는 단어로 못 고친 한국어는 드문 단어·붙여 쓴 말, 이어 친 문장, 두 군데 실수 순으로
        // (스페이스에서만 찾아서 치는 동안엔 안 느려진다)
        let twoSlips = Self.preferences?.autocorrect != false && session.lastTrace?.decision.language == .korean
            && current?.autocorrect == nil && personalFix() == nil
            ? Suggestions.koreanWide(word: HangulComposer.compose(keys: session.keys)?.text ?? word, keys: session.keys, model: heuristic.korean)
                ?? KoreanSentenceFix.fix(keys: session.keys,
                                         before: KoreanContext.lastWord(of: prefix), model: heuristic.korean)
                ?? Suggestions.koreanTwoSlips(word: HangulComposer.compose(keys: session.keys)?.text ?? word, keys: session.keys, model: heuristic.korean,
                                              before: KoreanContext.lastWord(of: prefix))
            : nil
        // 깨진 한글을 엔진이 영어로 본 것 (영어 단어도 아니고 영어다운 글자도 아닐 때만)
        let misread = language == .english && current?.autocorrect == nil && KoreanSentenceFix.isMisreadKorean(keys, english: heuristic.english)
            ? KoreanSentenceFix.fix(keys: keys, before: KoreanContext.lastWord(of: prefix), model: heuristic.korean) : nil
        // 배운 고침이라도 친 게 사전에 있는 말이면 스페이스로는 안 바꾼다 (후보 줄 맨 앞에만)
        let learned = personalFix().flatMap { Suggestions.isRealWord(word, korean: heuristic.korean) ? nil : $0 }
        if let fix = learned ?? current?.autocorrect ?? twoSlips ?? misread ?? (leftover ? Suggestions.english(word: session.keys, model: heuristic.english).autocorrect : nil),
           !PersonalFixes.isVetoed(wrong: word, fix: fix) {
            TraceLog.write("AUTOCORRECT \(word) → \(fix)")
            if !sensitive { SlipLog.write("FIX \(word) → \(fix)") }
            applyFix(word, fix, suppress: true, prefix: prefix)
            if learned == nil, let fixes = current?.fixes, fixes.count > 1, fixes.contains(fix) {
                review = (word, fix, fixes, KoreanContext.lastWord(of: prefix), CACurrentMediaTime())
            }
        }
    }

    /// 방금 오타를 고친 한국어 단어: 다음 단어까지 치면 뒷말도 보고 한 번 더 고른다
    private var review: (typed: String, fix: String, fixes: [String], before: String, at: CFTimeInterval)?

    /// 다음 단어를 막 끝냈다: 앞 단어의 고침이 뒷말과 안 어울리고 훨씬 나은 후보가 있으면 바꾼다.
    /// 커서 앞이 정확히 "고친 단어 + 띄어쓰기 + 다음 단어 + 띄어쓰기·문장부호" 일 때만.
    private func reviewEarlier(_ r: (typed: String, fix: String, fixes: [String], before: String, at: CFTimeInterval)) {
        guard client.sink == nil, session.keys.isEmpty, !sensitive, CACurrentMediaTime() - r.at < 30,
              let ctx = textDocumentProxy.documentContextBeforeInput, let end = ctx.last,
              end == " " || Self.wordEnds.contains(String(end)) else { return }
        let next = KoreanContext.lastWord(of: String(ctx.dropLast()))
        guard next != KoreanContext.start, ctx.hasSuffix(r.fix + " " + next + String(end)),
              let better = Suggestions.better(than: r.fix, among: r.fixes, before: r.before, after: next, model: heuristic.korean),
              !PersonalFixes.isVetoed(wrong: r.typed, fix: better) else { return }
        let tail = " " + next + String(end)
        guard swap(r.fix + tail, with: better + tail) else { return }
        SlipLog.write("REVIEW \(r.typed) → \(r.fix) → \(better)")
        if offer == nil {
            offer = ("“\(r.fix)”", { [unowned self] in
                guard swap(better + tail, with: r.fix + tail) else { return }
                PersonalFixes.veto(wrong: r.typed, fix: better)
            })
        }
        refreshCandidates()
    }

    /// 커서 바로 앞의 `old` 를 `new` 로
    private func swap(_ old: String, with new: String) -> Bool {
        guard client.sink == nil, session.keys.isEmpty,
              textDocumentProxy.documentContextBeforeInput?.hasSuffix(old) == true else { return false }
        session.commitForNewContext(client: nil) // 엔진이 기억하는 앞 단어와 달라진다
        for _ in 0..<old.count { textDocumentProxy.deleteBackward() }
        textDocumentProxy.insertText(new)
        return true
    }

    /// 지우고 똑같이 다시 친 단어의 다른 언어 (영어 ↔ 한국어) 를 막대에 띄운다. 누르면 바꾸고 엔진에 기억시킨다
    /// (두 번 알려 줘서 바로 "확실히": 다음부터 그 키는 처음부터 그 언어).
    private func offerOtherLanguage(word: String, keys: String, from: Language?) {
        guard Self.preferences?.autocorrect != false, keys.count >= 2, keys.count <= 20,
              keys.allSatisfy({ $0.isASCII && $0.isLetter }) else { return }
        let to: Language, text: String
        switch from {
        case .english?:
            // 한글로 깨끗이 맞아야 (모음만 남거나 이상한 낱자 없이): ㄱㅊ은데처럼 앞 자음은 괜찮다
            guard let composed = HangulComposer.compose(keys: keys) else { return }
            let chars = Array(composed.text)
            let firstSyllable = chars.firstIndex { ("가"..."힣").contains($0) } ?? chars.count
            let leading = chars[..<firstSyllable], rest = chars[firstSyllable...]
            guard !rest.isEmpty || leading.count >= 2,
                  leading.allSatisfy({ ("ㄱ"..."ㅎ").contains($0) }),
                  rest.allSatisfy({ ("가"..."힣").contains($0) }) else { return }
            (to, text) = (.korean, composed.text)
        case .korean?, .mixed?:
            guard heuristic.english.isKnownWord(keys.lowercased()) else { return } // 진짜 → 로마자 같은 건 안 띄운다
            (to, text) = (.english, keys)
        default:
            return
        }
        guard text != word else { return }
        offer = (text, { [unowned self] in
            guard swapLast(word, with: text) else { return }
            let engine = session.engine
            engine.learn(keys, as: to, engineChoice: from)
            engine.learn(keys, as: to, engineChoice: from)
            SlipLog.write("LANG \(word) → \(text)")
            LearnLog.add(keys: keys, text: text, language: "\(to)")
            lastTyped = nil
        })
    }

    /// 누를 때 키 고르기에 쓰는 다음 글자 점수: 지금까지 친 키에 이 글자를 붙인 말이 얼마나 그럴듯한지
    /// (단어 전체의 로그 확률). 같은 키들에선 한 번 센 걸 다시 쓴다 (iOS 가 한 터치에 hitTest 를 두 번 부른다).
    /// 단어 첫 글자·비밀번호 칸·기호 자판·보정 끔에선 nil: 위치로만 고른다.
    private var letterScores: (keys: String, shifted: Bool, scores: [Character: Double]) = ("", false, [:])
    private func nextLetterScore(_ letter: Character) -> Double? {
        let keys = check.flatMap { $0.separate ? String($0.letters.map(\.letter)) : nil } ?? session.keys
        guard !sensitive, !numbers, Self.preferences?.touchCorrection != false, !keys.isEmpty, Self.heuristic != nil else { return nil }
        if letterScores.keys != keys || letterScores.shifted != shifted { letterScores = (keys, shifted, [:]) }
        if let known = letterScores.scores[letter] { return known }
        let typed = shifted ? letter.uppercased() : String(letter)
        let score = Self.plausibility(keys + typed, heuristic) * Double(keys.count + 1)
        letterScores.scores[letter] = score
        return score
    }

    /// 설정의 보정 세기: 약하게 / 보통 / 강하게 = 다음 글자 점수를 믿는 정도 (KeyStack.predictionWeight).
    /// 키 사이 경계를 약 2 / 3 / 5pt 까지 옮긴다 (아이폰 기본 키보드는 2~8pt).
    static func loadCorrection() {
        let level = min(max(KeyFeedback.correction, 0), 2)
        KeyStack.predictionWeight = [0.08, 0.14, 0.24][level]
        KeyStack.coreInset = [0.12, 0.15, 0.18][level]
    }

    /// How likely the keys are as a word in any enabled language (average log-probability per key).
    static func plausibility(_ keys: String, _ heuristic: HeuristicEngine) -> Double {
        [heuristic.english.averageLogProbability(keys.lowercased()),
         heuristic.korean.score(keys: keys, partial: true)?.averageLogProbability,
         heuristic.japanese?.score(keys: keys, partial: true)?.averageLogProbability]
            .compactMap { $0 }.max() ?? -.infinity
    }

    // MARK: - Nearby keys and touch learning

    /// Where each key of the word being typed was touched (KeyStack's coordinates), for nearby-key
    /// suggestions and touch learning; nil for a key not touched (the engine's, a candidate's).
    private var touches: [CGPoint?] = []
    /// The keys `touches` are for (the session's keys when they were last matched).
    private var touchKeys = ""
    private(set) var calibration = TouchCalibration()
    private var sensitive = false
    private static var shortcuts: [String: String] = [:]
    /// How far toward a neighbor key (0 the typed key's center, 1 the neighbor's) a touch must lie
    /// for the neighbor's word to be offered when the typed word is fine (Android's value).
    private static let near: CGFloat = 0.33

    private var nearbyKeys: Bool { Self.preferences?.nearbyKeys != false && !sensitive }
    private var adaptToTouch: Bool { Self.preferences?.adaptToTouch != false && !sensitive }

    /// Matches `touches` to the session's keys after a key: a letter added keeps them and adds its
    /// touch; the engine keeping only the end (a Japanese prefix committed) keeps the end's;
    /// anything else keeps the touches of the keys still in front and knows no others.
    private func follow(before: String, typed: Character?, touch: CGPoint?) {
        let after = session.keys
        let withKey = typed.map { before + String($0) } ?? before
        if after.isEmpty {
            touches = []
            retypedFrom = ""
        } else if typed != nil, after == withKey {
            touches.append(touch)
        } else if typed != nil, withKey.hasSuffix(after) {
            touches = Array((touches + [touch]).suffix(after.count))
            retypedFrom = "" // a prefix committed (Japanese): a new word from here
        } else {
            let same = before.commonPrefix(with: after).count
            touches = Array(touches.prefix(same)) + Array(repeating: nil, count: max(after.count - same, 0))
            // the first ⌫ in a word keeps what it was (for PersonalFixes); the engine replacing or
            // committing the word starts over
            if before.hasPrefix(after), typed == nil { if retypedFrom.isEmpty { retypedFrom = before } } else { retypedFrom = "" }
        }
        touchKeys = after
    }

    /// The word ended (committed, replaced, the cursor moved): its touches go with it.
    private func forgetTouches() { touches = []; touchKeys = ""; lastLetter = nil; deletedLetter = nil; retypedFrom = "" }

    /// The word's keys just before the first ⌫ in it (`follow`), to see on commit whether it was
    /// taken back and retyped differently (PersonalFixes); empty while nothing was taken back.
    private var retypedFrom = ""

    /// Korean and English words only: Japanese is kana and kanji from the converter, not keys.
    private var personalFixable: Bool {
        guard let language = session.lastTrace?.decision.language, language != .japanese, !sensitive else { return false }
        // a name from the contacts (the lexicon) is what Space keeps
        return !(Self.lexicon?.contains { $0.userInput.caseInsensitiveCompare(client.marked) == .orderedSame } ?? false)
    }

    /// The personal fix for the word being typed, as text: Korean keys composed, others as keys.
    private func personalFix() -> String? {
        guard Self.preferences?.autocorrect != false, personalFixable, let fix = PersonalFixes.fix(for: session.keys) else { return nil }
        let text = session.lastTrace?.decision.language == .korean ? HangulComposer.compose(keys: fix)?.text ?? fix : fix
        return PersonalFixes.isVetoed(wrong: client.marked, fix: text) ? nil : text
    }

    private func keyCenter(_ letter: Character) -> CGPoint? {
        guard let keyStack, let key = letterKeys.first(where: { $0.letter == letter })?.button else { return nil }
        let frame = key.convert(key.bounds, to: keyStack)
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    /// How far (0 at key t's center, 1 at n's) the touch for the key at `i` lay toward n.
    private func toward(_ i: Int, _ n: Character, _ keys: String) -> CGFloat? {
        let chars = Array(keys)
        guard i < touches.count, i < chars.count, let p = touches[i],
              let t = keyCenter(Character(chars[i].lowercased())), let c = keyCenter(Character(n.lowercased())) else { return nil }
        let (vx, vy) = (c.x - t.x, c.y - t.y)
        return ((p.x - t.x) * vx + (p.y - t.y) * vy) / (vx * vx + vy * vy)
    }

    /// The key a fix swapped (its index and new key), if it swapped exactly one.
    private static func swapped(_ typed: String, _ fix: String) -> (Int, Character)? {
        let (a, b) = (Array(typed), Array(fix))
        guard a.count == b.count else { return nil }
        let diff = a.indices.filter { a[$0] != b[$0] }
        return diff.count == 1 ? (diff[0], b[diff[0]]) : nil
    }

    /// A picked fix that swapped one key: that key was meant where it was touched.
    private func learn(_ typed: String, _ fixKeys: String?, _ touchesThen: [CGPoint?]) {
        guard adaptToTouch, nearbyKeys, let fixKeys, let (i, n) = Self.swapped(typed, fixKeys),
              i < touchesThen.count, let p = touchesThen[i] else { return }
        let key = Character(n.lowercased())
        guard let c = keyCenter(key) else { return }
        calibration.add(key, dx: p.x - c.x, dy: p.y - c.y)
        TraceLog.write("LEARN \(key) \(p.x - c.x) \(p.y - c.y)")
        SlipLog.write(String(format: "LEARN %@ %.0f %.0f", String(key), p.x - c.x, p.y - c.y))
        updateOffsets()
    }

    /// The learned touch areas, for KeyStack (none where learning is off).
    private func updateOffsets() {
        guard let keyStack else { return }
        keyStack.offsets = [:]
        guard adaptToTouch else { return }
        for (button, letter) in letterKeys {
            if let o = calibration.offset(letter, size: button.bounds.size) { keyStack.offsets[ObjectIdentifier(button)] = o }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // The iPad keyboard went floating or docked while up: keys at the other size.
        if keyStack != nil, currentScale != Self.scale {
            dropKeys()
            Self.scale = currentScale
            buildKeys()
            return
        }
        updateOffsets()
        if photo != nil {
            keyStack?.layoutIfNeeded()
            updatePhoto()
        }
    }

    // MARK: - Candidates

    /// Kanji candidates: while typing Japanese (tap one to pick it), after Space (the selected
    /// one highlighted; Space moves on), and after a commit what usually comes next (東京 → で).
    private func refreshCandidates() {
        pendingCandidates?.cancel()
        pendingCandidates = nil
        entries = []
        let conversion = session.conversion
        var candidates = conversion?.candidates ?? Array(session.typingCandidates.prefix(30))
        // 일본어를 치는 중: 맨 앞은 친 히라가나 그대로 (고른 칸), 한자 후보는 그 뒤에
        // (ちゅっt 의 t 는 っ 를 만들려고 두 번 친 것이라 뗀다: 누르면 ちゅっ)
        let kana = conversion == nil && !candidates.isEmpty ? String(client.marked.dropLast(session.sokuonLetter.count)) : ""
        if !kana.isEmpty {
            candidates.removeAll { $0.text == kana }
            addCandidate(kana, selected: true) { [unowned self] in
                noteWordLanguage(.japanese) // 후보 줄로 확정한 일본어도 센다 (스페이스를 안 거친다)
                session.commitKana(client: client)
                forgetTouches()
                refreshCandidates()
            }
        }
        for (index, candidate) in candidates.enumerated() {
            addCandidate(candidate.text, selected: kana.isEmpty && index == (conversion?.selected ?? 0)) { [unowned self] in
                noteWordLanguage(.japanese)
                if conversion != nil {
                    session.choose(index, client: client)
                } else {
                    session.choose(typing: candidate, client: client)
                }
            }
        }
        // a text shortcut typed (brb): its phrase first, put in with a space when picked
        if let phrase = Self.shortcuts[session.keys.lowercased()] {
            entries.insert((phrase, false, { [unowned self] in
                replaceWord(with: phrase)
                put(" ")
            }), at: 0)
        }
        suggestions = Suggestions()
        if candidates.isEmpty, Self.preferences?.suggestions != false, let (typed, found) = wordSuggestions() {
            suggestions = found
            if let fix = personalFix() { // what this person retyped it as before, first
                suggestions.autocorrect = fix
                if !suggestions.words.contains(fix) { suggestions.words.insert(fix, at: 0) }
            }
            // a fix they undid the instant it landed isn't pre-selected again
            if let a = suggestions.autocorrect, PersonalFixes.isVetoed(wrong: client.marked, fix: a) { suggestions.autocorrect = nil }
            let keys = session.keys
            if found.autocorrect == nil, nearbyKeys, let language = session.lastTrace?.decision.language {
                // a fine word, but a touch near a neighbor key: what that key would have made
                let near: (Int, Character) -> Bool = { [unowned self] i, n in (toward(i, n, keys) ?? 0) >= Self.near }
                let nearby: Suggestions = switch language {
                case .korean: .nearby(keys: keys, korean: heuristic.korean, english: nil, near: near)
                case .english: .nearby(keys: keys, korean: nil, english: heuristic.english, near: near)
                default: Suggestions()
                }
                suggestions.words += nearby.words.filter { !suggestions.words.contains($0) && $0 != typed }
                suggestions.keys.merge(nearby.keys) { a, _ in a }
            }
            if !suggestions.words.isEmpty {
                // The word as typed, then the fix Space puts in, then the others by how close the
                // touch was to the key they swap in; a tap puts the word in with a space.
                addCandidate("“\(typed)”", selected: false) { [unowned self] in
                    replaceWord(with: typed)
                    put(" ")
                }
                let auto = suggestions.autocorrect
                let keysOf = suggestions.keys
                let closeness = { [unowned self] (word: String) -> CGFloat in
                    Self.swapped(keys, keysOf[word] ?? word).flatMap { toward($0.0, $0.1, keys) } ?? -1
                }
                let others = suggestions.words.filter { $0 != auto }.enumerated()
                    .sorted { (closeness($0.element), -$0.offset) > (closeness($1.element), -$1.offset) }.map(\.element)
                let touchesNow = touches
                for suggestion in (auto.map { [$0] } ?? []) + others {
                    addCandidate(suggestion, selected: suggestion == auto) { [unowned self] in
                        learn(keys, keysOf[suggestion] ?? suggestion, touchesNow)
                        replaceWord(with: suggestion)
                        put(" ")
                    }
                }
            }
        }
        // 로마자 오타 (arigstou → ありがとう): 친 것 바로 뒤에 띄운다. 누르면 로마자가 고쳐지고 한자 후보가 이어서 뜬다
        for (offset, fix) in japaneseTypoFixes().enumerated() where !entries.contains(where: { $0.0 == fix.kana }) {
            entries.insert((fix.kana, false, { [unowned self] in
                session.retypeJapanese(fix.keys, client: client)
                forgetTouches()
                refreshCandidates()
            }), at: min(1 + offset, entries.count))
        }
        // 붙여넣기·클립보드 기록: 늘 띄우지 않고, 번역 아이콘을 꾹 누르거나 빈 막대를 오른쪽으로 밀면 아이콘 두 개
        if !session.keys.isEmpty { clipTools = false }
        if clipTools, entries.isEmpty, hasFullAccess || shotsClipTools, client.sink == nil {
            if Self.preferences?.clipboardChip != false {
                addCandidate(Self.iconPrefix + "doc.on.clipboard|붙여넣기", selected: false) { [unowned self] in
                    clipTools = false
                    if let text = UIPasteboard.general.string { textDocumentProxy.insertText(text) }
                    refreshCandidates()
                }
            }
            if Self.preferences?.clipHistory != false {
                addCandidate(Self.iconPrefix + "clock.arrow.circlepath|기록", selected: false) { [unowned self] in
                    clipTools = false
                    openClipHistory()
                }
            }
        }
        if candidates.isEmpty { addCaretFix() }
        if let offer, candidates.isEmpty, session.keys.isEmpty, client.sink == nil {
            addCandidate(offer.label, selected: false) { [unowned self] in
                self.offer = nil
                offer.action()
            }
        }
        if candidates.isEmpty, session.keys.isEmpty, Self.preferences?.nextWords != false,
           let azooKey = converter as? AzooKeyConverter {
            // ponytail: one step; azooKey chains predictions (learning each pick with the last).
            for word in azooKey.nextWords().prefix(30) {
                addCandidate(word, selected: false) { [unowned self] in
                    put(word)
                    azooKey.forgetNextWords()
                }
            }
        }
        showEntries()
        updateFixButton()
    }

    /** The bar's buttons: (text, selected, what a tap does), and what they show now. */
    private var entries: [(text: String, selected: Bool, action: () -> Void)] = []
    private var shown: [String] = []
    private var actions: [() -> Void] = []

    /// Rebuilds the bar's buttons only when what they show changed (most keys leave it as is:
    /// up to 30 buttons with their text and layout were made again after every key).
    private func showEntries() {
        actions = entries.map(\.action)
        let now = entries.map { ($0.selected ? "1" : "0") + $0.text }
        guard now != shown || candidateRow.arrangedSubviews.count < now.count else { return } // 빈 칸이 붙어 있어 "작다"로 본다
        shown = now
        candidateRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let slots = entries.count <= 3
        candidateRow.distribution = slots ? .fillEqually : .fill
        candidateRow.spacing = slots ? 0 : 4
        candidateRowFills?.isActive = slots && !entries.isEmpty
        for (index, entry) in entries.enumerated() { addButton(entry.text, selected: entry.selected, index: index, divider: slots && index > 0) }
        // 기본 키보드처럼 늘 세 칸: 모자라면 빈 칸 (선은 그대로)
        if slots, !entries.isEmpty {
            for index in entries.count..<3 {
                let empty = UIView()
                empty.isUserInteractionEnabled = false
                let line = UIView()
                line.backgroundColor = .separator
                line.translatesAutoresizingMaskIntoConstraints = false
                empty.addSubview(line)
                NSLayoutConstraint.activate([
                    line.leadingAnchor.constraint(equalTo: empty.leadingAnchor),
                    line.widthAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale),
                    line.centerYAnchor.constraint(equalTo: empty.centerYAnchor),
                    line.heightAnchor.constraint(equalTo: empty.heightAnchor, multiplier: 0.5),
                ])
                line.isHidden = index == 0
                candidateRow.addArrangedSubview(empty)
            }
        }
        (candidateRow.superview as? UIScrollView)?.contentOffset = .zero
    }

    private var suggestions = Suggestions()

    /// Fixes and completions for the word being typed, in the language decided (the preview may
    /// still show another: てh for teh), with the word as typed in that language.
    private func wordSuggestions() -> (typed: String, suggestions: Suggestions)? {
        let word = client.marked
        guard !word.isEmpty, !sensitive, let trace = session.lastTrace, trace.keys == session.keys else { return nil }
        switch trace.decision.language {
        case .korean:
            let typed = HangulComposer.compose(keys: session.keys)?.text ?? word
            return (typed, .korean(word: typed, keys: session.keys, model: heuristic.korean, before: { [unowned self] in
                KoreanContext.lastWord(of: String((client.sink?.text ?? textDocumentProxy.documentContextBeforeInput ?? "").dropLast(word.count)))
            }))
        case .english:
            return (session.keys, .english(word: session.keys, model: heuristic.english,
                                           complete: Self.preferences?.suggestions != false,
                                           correct: Self.preferences?.autocorrect != false))
        default: return nil
        }
    }

    /// 치는 말이 일본어 로마자를 한 군데 잘못 친 것 같으면 그 읽기들. 영어 단어나 온전한 한글이면 없다.
    private func japaneseTypoFixes() -> [JapaneseModel.TypoFix] {
        guard Self.preferences?.autocorrect != false, !sensitive, session.conversion == nil,
              let japanese = heuristic.japanese, let trace = session.lastTrace, trace.keys == session.keys else { return [] }
        let keys = session.keys
        if trace.decision.language != .japanese {
            guard Self.preferences?.suggestions != false, !heuristic.english.isKnownWord(keys),
                  HangulComposer.compose(keys: keys)?.isBroken != false else { return [] }
        }
        return japanese.typoFixes(for: keys, slips: Suggestions.oneSlip(keys))
    }

    /// Finish the session, replacing only the differing end of the displayed word.
    @discardableResult
    private func replaceWord(with text: String) -> Bool {
        guard !client.marked.isEmpty,
              (client.sink?.text ?? textDocumentProxy.documentContextBeforeInput)?.hasSuffix(client.marked) == true else { return false }
        forgetTouches()
        session.commit(client: nil) // finish without replacing the displayed word with a new decision
        session.commit(client: nil) // and close the 한あA window on the word as typed
        client.insertText(text, replacing: nil)
        return true
    }

    private func addCandidate(_ text: String, selected: Bool, action: @escaping () -> Void) {
        entries.append((text, selected, action))
    }

    private func addButton(_ text: String, selected: Bool, index: Int, divider: Bool = false) {
        // 기본 키보드: 17pt, 가운데 정렬, 고른 칸은 키 색 둥근 바탕 (검은 바탕 아님)
        var config = selected ? UIButton.Configuration.filled() : UIButton.Configuration.plain()
        if text.hasPrefix(Self.iconPrefix) {
            // 아이콘 + 작은 글 (붙여넣기·기록)
            let parts = text.dropFirst(Self.iconPrefix.count).split(separator: "|", maxSplits: 1).map(String.init)
            config.image = UIImage(systemName: parts[0],
                                   withConfiguration: UIImage.SymbolConfiguration(pointSize: 15 * Self.scale, weight: .regular))
            config.imagePadding = 6
            config.attributedTitle = AttributedString(parts.count > 1 ? parts[1] : "", attributes: .init([.font: Self.font(15)]))
        } else {
        config.attributedTitle = AttributedString(text, attributes: .init([.font: Self.font(17)]))
        }
        config.baseForegroundColor = text.hasPrefix(Self.iconPrefix) ? Self.iconColor : Self.textColor
        config.baseBackgroundColor = Self.keyColor
        config.background.cornerRadius = 8
        config.titleLineBreakMode = .byTruncatingMiddle
        config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6)
        let button = UIButton(configuration: config)
        if divider {
            let line = UIView()
            line.backgroundColor = .separator
            line.isUserInteractionEnabled = false
            line.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(line)
            NSLayoutConstraint.activate([
                line.leadingAnchor.constraint(equalTo: button.leadingAnchor),
                line.widthAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale),
                line.centerYAnchor.constraint(equalTo: button.centerYAnchor),
                line.heightAnchor.constraint(equalTo: button.heightAnchor, multiplier: 0.5),
            ])
        }
        button.addAction(UIAction { [unowned self] _ in
            settleCheck(.now)
            var index = index
            if pendingCandidates != nil {
                // 글자를 치자마자 눌렀다: 막대를 지금 글로 다시 만들고, 누른 말이 그대로 있으면 넣는다 (예전엔 터치가 씹혔다)
                flushCandidates()
                guard let now = entries.firstIndex(where: { $0.text == text }) else { return }
                index = now
            }
            actions[index]()
            lastInput = nil
            follow(before: touchKeys, typed: nil, touch: nil) // a candidate may have committed the word, or kept some of it
            refreshCandidates()
        }, for: .touchUpInside)
        candidateRow.addArrangedSubview(button)
    }

    // MARK: - 번역 (translate-kemo)

    private weak var translateButton: UIButton?
    /// 막대에 붙여넣기·기록 아이콘을 보이는 중 (번역 아이콘 꾹 / 빈 막대 오른쪽으로 밀기)
    private var clipTools = false
    /// 화면 캡처 테스트용: 전체 접근 없이도 아이콘을 띄운다
    var shotsClipTools = false {
        didSet { clipTools = shotsClipTools; refreshCandidates() }
    }
    private static let iconPrefix = "\u{1}sf:"
    private func showClipTools() {
        guard hasFullAccess, session.keys.isEmpty, client.sink == nil,
              Self.preferences?.clipboardChip != false || Self.preferences?.clipHistory != false else { return }
        feedback("번역")
        clipTools.toggle()
        refreshCandidates()
    }
    private var translationHost: UIViewController?

    /// 번역기 액센트 (앱의 tlAccent 와 같은 값)
    private static let accent = UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0x3E / 255, green: 0xCB / 255, blue: 0xA8 / 255, alpha: 1)
        : UIColor(red: 0x0E / 255, green: 0x8A / 255, blue: 0x6F / 255, alpha: 1) }

    /// 추천 바 왼쪽 끝의 번역 버튼 — 앱 아이콘(logo). 그림자를 깔고 누르면 살짝 눌려 들어가서 누를 수 있는 게 보인다
    /// 테스트용: 앱 그룹 대신 쓸 캐릭터 사진
    static var testAvatar: UIImage?

    /// 번역 버튼 그림: 앱 설정의 캐릭터 사진을 동그랗게, 없으면 앱 아이콘
    private static func translateIcon() -> UIImage? {
        let avatar = testAvatar ?? TLKeyboardTone.avatar()
        guard let image = avatar ?? UIImage(named: "logo", in: Bundle(for: KeyboardViewController.self), with: nil) else { return nil }
        let side = 30 * scale, rect = CGRect(x: 0, y: 0, width: side, height: side)
        return UIGraphicsImageRenderer(size: rect.size).image { _ in
            (avatar == nil ? UIBezierPath(roundedRect: rect, cornerRadius: side * 0.24) : UIBezierPath(ovalIn: rect)).addClip()
            image.draw(in: rect)
        }.withRenderingMode(.alwaysOriginal)
    }

    /// 숫자 자판의 이모지 키 그림 (캐릭터 얼굴)
    private static func emojiKeyIcon() -> UIImage? {
        guard let face = UIImage(named: "emoji-key", in: Bundle(for: KeyboardViewController.self), with: nil) else {
            return UIImage(systemName: "face.smiling")
        }
        let size = CGSize(width: 32 * scale, height: 32 * scale)
        return UIGraphicsImageRenderer(size: size).image { _ in face.draw(in: CGRect(origin: .zero, size: size)) }.withRenderingMode(.alwaysOriginal)
    }

    private func makeTranslateButton() -> UIButton {
        var config = UIButton.Configuration.plain()
        config.contentInsets = .zero
        config.image = Self.translateIcon()
        if config.image == nil { config.title = "번역" }
        let button = UIButton(configuration: config)
        button.configurationUpdateHandler = { button in
            button.alpha = button.isHighlighted ? 0.6 : 1
            button.transform = button.isHighlighted ? CGAffineTransform(scaleX: 0.9, y: 0.9) : .identity
        }
        button.layer.shadowColor = UIColor.black.cgColor
        button.layer.shadowOpacity = 0.25
        button.layer.shadowRadius = 1.5
        button.layer.shadowOffset = CGSize(width: 0, height: 1)
        button.accessibilityLabel = "번역"
        button.addAction(UIAction { [unowned self] _ in
            feedback("번역")
            openTranslation()
        }, for: .touchUpInside)
        // 꾹 누르면 붙여넣기·기록 아이콘
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(translateHeld(_:)))
        hold.minimumPressDuration = 0.4
        button.addGestureRecognizer(hold)
        button.isHidden = Self.preferences?.translateButton == false
        translateButton = button
        return button
    }

    @objc private func translateHeld(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began else { return }
        g.view.flatMap { $0 as? UIButton }?.cancelTracking(with: nil) // 손을 떼도 번역 창은 안 열리게
        showClipTools()
    }
    @objc private func barSwiped(_ g: UISwipeGestureRecognizer) {
        if g.direction == .right { if !clipTools { showClipTools() } } else if clipTools { showClipTools() }
    }

    /// 번역·AI 패널이 읽을 글: 고른 글이 있으면 그것만, 없으면 입력칸 글 전체
    private enum PanelTarget {
        case selection                     // 고른 채로 있다: 그 자리에 넣으면 바뀐다
        case text(String, toEnd: Int)      // 커서에서 `toEnd` 만큼 가면 그 글의 끝
        case lost                          // 끝까지 못 읽었다: 바꿔 넣지 않고 복사해 준다
    }
    /// 글을 읽거나 어절을 바꾸느라 커서를 옮기는 중 (그동안의 알림과 터치는 무시한다)
    private var readingField = false

    private func whileMoving(_ work: @escaping @MainActor () async -> Void) {
        guard !readingField else { return }
        readingField = true
        view.isUserInteractionEnabled = false
        Task { @MainActor [weak self] in
            await work()
            self?.readingField = false
            self?.view.isUserInteractionEnabled = true
            self?.refreshCandidates()
        }
    }

    /// `preview`: 끝까지 읽는 동안 먼저 보여 줄, 지금 보이는 글
    private func readPanelTarget(preview: @escaping @MainActor (String) -> Void, _ done: @escaping @MainActor (String, PanelTarget) -> Void) {
        let proxy = textDocumentProxy
        // 짧은 한 줄 선택은 잘리지 않는다: 고른 채로 둔다
        if let selected = proxy.selectedText, !selected.trimmed.isEmpty, selected.count < 80, !selected.contains(where: \.isNewline) {
            return done(selected, .selection)
        }
        let seen = proxy.selectedText.flatMap { $0.trimmed.isEmpty ? nil : $0 }
            ?? (proxy.documentContextBeforeInput ?? "") + (proxy.documentContextAfterInput ?? "")
        guard !seen.trimmed.isEmpty || proxy.hasText else { return done("", .lost) }
        preview(seen)
        whileMoving {
            if let found = await FieldReader(proxy: proxy).read() { done(found.text, .text(found.text, toEnd: found.toEnd)) }
            else { done(seen, .lost) }
        }
    }

    private func settleForPanel() {
        settleCheck(.now)
        session.commitForNewContext(client: client) // 치던 글자를 먼저 확정
        forgetTouches()
        lastInput = nil
        refreshCandidates()
    }

    /// 번역 카드: 공유 시트와 같은 카드를 키보드 위에 붙여 띄운다 (키는 그대로 아래에).
    private func openTranslation() {
        closeTranslation()
        settleForPanel()
        let model = TLActionModel()
        var target = PanelTarget.lost
        showPanel(TLKeyboardCard.host(model, sink: panelAbove ? makeSink() : nil,
                                      onClose: { [weak self] in self?.closeTranslation() },
                                      onReplace: { [weak self] text in self?.replaceTranslated(text, target) }))
        readPanelTarget(preview: { [weak model] in model?.setReading($0) }) { [weak self] original, found in
            target = found
            if original.trimmed.isEmpty {
                model.setEmpty()
            } else if self?.hasFullAccess != true {
                model.setNotice(original, "번역하려면 인터넷이 필요해요. 설정 → 일반 → 키보드 → 키보드 → translate-kemo 에서 '전체 접근 허용'을 켜 주세요.")
            } else {
                model.setText(original)
            }
        }
    }

    /// AI 맞춤법: 같은 자리에 고친 글을 보여 주고 바꿔 넣는다. 커서가 어절에 있으면 그 어절만 고칠 수도 있다.
    private func openSpell() {
        closeTranslation()
        settleForPanel()
        let word = caretWord()
        let near = word.map { w in
            String((textDocumentProxy.documentContextBeforeInput ?? "").dropLast(w.left.count).suffix(300)) + "⟦" + w.whole + "⟧"
                + String((textDocumentProxy.documentContextAfterInput ?? "").dropFirst(w.right.count).prefix(300))
        }
        let model = TLSpellModel()
        var target = PanelTarget.lost
        showPanel(TLKeyboardCard.spell(model, sink: panelAbove ? makeSink() : nil,
                                       onClose: { [weak self] in self?.closeTranslation() },
                                       onReplace: { [weak self, weak model] text in
                                           guard let self else { return }
                                           if model?.wordOnly == true, let word {
                                               closeTranslation()
                                               replaceCaretWord(word, with: text.trimmed, others: [])
                                           } else {
                                               replaceTranslated(text, target)
                                           }
                                       }))
        readPanelTarget(preview: { [weak model] in model?.setReading($0) }) { [weak self] original, found in
            target = found
            if original.trimmed.isEmpty {
                model.fail("고칠 글이 없어요. 글을 쓰거나 고를 부분을 선택한 뒤 눌러 주세요.")
            } else if self?.hasFullAccess != true {
                model.fail("AI 맞춤법은 인터넷이 필요해요. 설정 → 일반 → 키보드 → 키보드 → translate-kemo 에서 '전체 접근 허용'을 켜 주세요.")
            } else {
                model.start(original, word: word?.whole, marked: near ?? "")
            }
        }
    }

    // MARK: - 커서가 있는 어절 고치기

    /// 고친 뒤 막대에 띄우는 것: 지금 들어가 있는 글과 바꿀 수 있는 글들 (원래 글 포함)
    private var caretChoices: (current: String, options: [(label: String, text: String)], at: CFTimeInterval)?
    private var caretNote: String?
    /// 틀린 것 같긴 한데 자신이 없을 때: 안 바꾸고 고를 후보만 띄운다
    private var caretGuesses: (word: CaretFix.Word, texts: [String])?
    private var shownCaretWord: CaretFix.Word?
    /// 연필을 누른 어절을 AI 에게 더 맡길 수 있다: 처음 친 글과, 지금 그 자리에 있는 글
    private var caretAI: (original: String, word: CaretFix.Word)?
    private var caretAITask: Task<Void, Never>?
    /// 테스트용: AI 대신 답하는 것
    var testAI: ((_ marked: String, _ rejected: String?) async throws -> String)?

    private func endCaretAI() {
        caretAITask?.cancel()
        (caretAI, caretAITask) = (nil, nil)
    }

    /// 막대의 "AI로": 그 어절만 앞뒤 글과 함께 물어보고 바꿔 넣는다
    private func askCaretAI() {
        guard let (original, word) = caretAI, caretAITask == nil else { return }
        guard hasFullAccess || testAI != nil else {
            caretNote = "AI 는 '전체 접근 허용'을 켜야 해요"
            return
        }
        let proxy = textDocumentProxy
        let marked = String((proxy.documentContextBeforeInput ?? "").dropLast(word.left.count).suffix(300)) + "⟦" + original + "⟧"
            + String((proxy.documentContextAfterInput ?? "").dropFirst(word.right.count).prefix(300))
        let rejected = word.whole == original ? nil : word.whole
        caretNote = nil
        caretAITask = Task { @MainActor [weak self] in
            var answer: String?, problem = "AI 가 답을 못 했어요"
            do {
                if let test = self?.testAI { answer = try await test(marked, rejected) }
                else { answer = try await TLSpellModel.fixWord(marked: marked, rejected: rejected) }
            } catch is TLSpellModel.NoKey {
                problem = "앱에서 API 키를 넣어 주세요"
            } catch {}
            guard let self, !Task.isCancelled, caretAI?.word == word else { return } // 그새 글을 치거나 커서를 옮겼다
            caretAITask = nil
            if let text = answer, !text.isEmpty, text.count <= original.count * 2 + 10, !text.contains(where: \.isNewline) {
                if text == word.whole {
                    caretNote = "AI 도 이게 맞대요"
                } else {
                    caretGuesses = nil
                    replaceCaretWord(word, with: text, others: rejected.map { [$0] } ?? [], original: original)
                    return
                }
            } else {
                caretNote = problem
            }
            refreshCandidates()
        }
    }

    private func caretWord() -> CaretFix.Word? {
        guard Self.session != nil, session.keys.isEmpty, client.marked.isEmpty, client.sink == nil, !sensitive, !typesRaw,
              (textDocumentProxy.selectedText ?? "").isEmpty else { return nil }
        return CaretFix.find(before: textDocumentProxy.documentContextBeforeInput ?? "", after: textDocumentProxy.documentContextAfterInput ?? "")
    }

    /// 커서가 다른 어절로 갔으면 막대의 연필을 켜고 끈다
    private func caretChanged() {
        guard Self.session != nil, keyStack != nil, session.keys.isEmpty, session.conversion == nil, check == nil else { return }
        // 바꾸는 도중의 알림엔 앱이 아직 덜 따라온 글이 보인다: 그걸로 후보를 지우지 않는다
        if let c = caretChoices, CACurrentMediaTime() - c.at > 0.6, textDocumentProxy.documentContextBeforeInput?.hasSuffix(c.current) != true { caretChoices = nil; endCaretAI() }
        let word = caretWord()
        guard word != shownCaretWord else { return }
        (caretNote, caretGuesses) = (nil, nil)
        if caretChoices == nil { endCaretAI() }
        refreshCandidates()
    }

    private func addCaretFix() {
        let word = caretWord()
        shownCaretWord = word
        if caretAITask != nil { // 묻는 중: 답이 오면 바뀐다
            addCandidate("AI 가 고치는 중… (누르면 취소)", selected: false) { [unowned self] in
                caretAITask?.cancel()
                caretAITask = nil
            }
            return
        }
        if let caretNote { addCandidate(caretNote, selected: false) {} }
        // 원래 글 바로 다음에: 막대 밖으로 밀리지 않게
        let addAI = { [unowned self] in
            if caretAI != nil { addCandidate(Self.iconPrefix + "sparkle|AI로", selected: false) { [unowned self] in askCaretAI() } }
        }
        if caretGuesses == nil, caretChoices == nil { addAI() }
        if let (guessed, texts) = caretGuesses, guessed == word {
            addCandidate("“\(guessed.whole)”", selected: false) { [unowned self] in caretGuesses = nil; endCaretAI() }
            addAI()
            for text in texts {
                addCandidate(text, selected: false) { [unowned self] in
                    caretGuesses = nil
                    replaceCaretWord(guessed, with: text, others: texts.filter { $0 != text })
                }
            }
        }
        if let c = caretChoices {
            for (index, option) in c.options.filter({ $0.text != c.current }).enumerated() {
                if index == 1 { addAI() }
                addCandidate(option.label, selected: false) { [unowned self] in
                    guard swap(c.current, with: option.text) else { caretChoices = nil; endCaretAI(); return }
                    caretNote = nil
                    caretChoices = (option.text, c.options, CACurrentMediaTime())
                    if let original = caretAI?.original { caretAI = (original, CaretFix.Word(placed: option.text)) }
                }
            }
            if c.options.filter({ $0.text != c.current }).count < 2 { addAI() }
        }
    }

    /// 연필은 커서가 고칠 만한 어절에 있을 때만 보인다
    private func updateFixButton() {
        guard Self.session != nil else { return }
        fixButton?.isHidden = shownCaretWord == nil || caretChoices != nil || caretNote != nil || caretGuesses != nil || caretAI != nil || translationHost != nil
            || !session.keys.isEmpty || session.conversion != nil
    }

    private func fixCaretWord(_ word: CaretFix.Word) {
        let (best, others) = CaretFix.fixes(for: word, korean: heuristic.korean, english: heuristic.english)
        guard let best else {
            caretAI = (word.whole, word)
            if others.isEmpty { caretNote = "고칠 게 없어요" } else { caretGuesses = (word, others.map { word.head + $0 + word.tail }) }
            return
        }
        if !sensitive { SlipLog.write("CARET \(word.core) → \(best)") }
        replaceCaretWord(word, with: word.head + best + word.tail, others: others.map { word.head + $0 + word.tail })
    }

    /// 커서를 어절 끝으로 옮겨 통째로 바꾼다. 앱이 커서를 제대로 안 옮겼으면 손대지 않는다
    private func replaceCaretWord(_ word: CaretFix.Word, with text: String, others: [String], original: String? = nil) {
        guard !text.isEmpty else { return }
        whileMoving { [weak self] in
            guard let self else { return }
            let proxy = textDocumentProxy, distance = word.right.utf16.count
            await FieldReader(proxy: proxy, patience: 40).move(distance)
            guard proxy.documentContextBeforeInput?.hasSuffix(word.whole) == true else {
                proxy.adjustTextPosition(byCharacterOffset: -distance)
                caretNote = "이 앱에선 어절 끝에 커서를 두고 눌러 주세요"
                return
            }
            guard swap(word.whole, with: text) else { return }
            forgetTouches()
            lastInput = nil
            (offer, lastFix, review, lastTyped) = (nil, nil, nil, nil)
            let first = original ?? word.whole
            caretNote = nil
            caretChoices = (text, [(text, text)] + (first == text ? [] : [("“\(first)”", first)]) + others.filter { $0 != text && $0 != first }.map { ($0, $0) },
                            CACurrentMediaTime())
            caretAI = (first, CaretFix.Word(placed: text))
        }
    }

    /// 키보드가 떠 있는 동안 복사된 글을 기록에 담는다 (0.3초마다 바뀐 번호만 본다)
    private func checkClipboard() {
        guard hasFullAccess, Self.preferences?.clipHistory != false, !sensitive else { return }
        if ClipHistory.capture(), session.keys.isEmpty, translationHost == nil { refreshCandidates() }
    }

    /// 클립보드 기록 패널: 누르면 넣고, 핀으로 고정, 밀어서 지우기
    private func openClipHistory() {
        closeTranslation()
        settleCheck(.now)
        session.commitForNewContext(client: client)
        forgetTouches()
        showPanel(TLKeyboardCard.clips(onClose: { [weak self] in self?.closeTranslation() },
                                       onPick: { [weak self] text in
                                           self?.closeTranslation()
                                           self?.textDocumentProxy.insertText(text)
                                           self?.refreshCandidates()
                                       }))
    }

    /// 패널 높이: 키보드 위에 이만큼 붙는다 (아래쪽 요청 칸 포함)
    private var panelHeight: CGFloat { 276 * Self.scale }

    /// 패널의 요청 칸: 켜면 키가 앱 대신 그 칸으로 (ProxyClient.sink)
    private var panelSink: PanelSink?
    private func makeSink() -> PanelSink {
        let sink = PanelSink()
        sink.onActive = { [weak self, weak sink] on in
            guard let self else { return }
            settleCheck(.now)
            session.commit(client: client) // 치던 글자를 지금 자리에 확정하고
            forgetTouches()
            lastInput = nil
            client.sink = on ? sink : nil // 통로를 바꾼다
            refreshCandidates()
        }
        panelSink = sink
        return sink
    }
    private var stackTop: NSLayoutConstraint?
    /// 패널이 키를 덮고 있나 (2번 방식)
    private var panelOverlay = false
    private var panelAbove: Bool { Self.preferences?.panelAbove != false }
    private var keysHeight: CGFloat = 0

    private func showPanel(_ host: UIViewController) {
        guard let panel = host.view else { return }
        panel.backgroundColor = .clear
        addChild(host)
        panel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(panel)
        let above = panelAbove
        panelOverlay = !above
        NSLayoutConstraint.activate([
            panel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            panel.topAnchor.constraint(equalTo: view.topAnchor),
            above ? panel.heightAnchor.constraint(equalToConstant: panelHeight)
                  : panel.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
        popup.isHidden = true
        translationHost = host
        if above {
            // 1) 키보드를 위로 늘려 키 위에 붙인다 (키는 그대로 보이고 요청 칸에 칠 수 있다)
            stackTop?.constant = panelHeight
            contentHeight?.constant = keysHeight - topPad + panelHeight
        } else {
            // 2) 키 위에 덮어 띄운다 (예전 방식)
            panel.backgroundColor = UIColor(white: 0, alpha: 0.002) // 패널 밖 터치가 키로 안 새게
            keyStack?.isHidden = true
            contentHeight?.constant = max(keysHeight, 330 * Self.scale)
        }
        // 키보드 위로 스르륵 올라오는 느낌
        panel.alpha = 0
        panel.transform = CGAffineTransform(translationX: 0, y: 28)
        UIView.animate(withDuration: 0.34, delay: 0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0.2) {
            panel.alpha = 1
            panel.transform = .identity
        }
    }

    private func closeTranslation() {
        closeEmojiSearch()
        guard let host = translationHost else { return }
        closeEmoji()
        panelSink?.setActive(false)
        panelSink = nil
        client.sink = nil
        host.willMove(toParent: nil)
        host.view.removeFromSuperview()
        host.removeFromParent()
        translationHost = nil
        stackTop?.constant = topPad
        contentHeight?.constant = keysHeight
        keyStack?.isHidden = false
        panelOverlay = false
        updateFixButton()
        view.setNeedsLayout()
    }

    // MARK: - 이모지

    private var emojiPane: EmojiPane?
    private var emojiSearch: EmojiSearchView?
    private var emojiQuery: AnyCancellable?

    /// 숫자 자판의 웃는 얼굴 키: 키 자리에 이모지 판을 띄운다 (높이는 그대로)
    private func openEmoji() {
        guard emojiPane == nil, emojiSearch == nil, let keyStack else { return }
        settleCheck(.now)
        session.commit(client: client)
        forgetTouches()
        // 이모지 뒤에서 앞 단어를 다시 고치지 않게
        (lastInput, lastTyped, lastFix, offer, review) = (nil, nil, nil, nil, nil)
        popup.isHidden = true
        let back = emojiKey(Self.preferences?.switchLabel ?? "한Aあ", label: "글자 자판") { [unowned self] in closeEmoji() }
        let delete = emojiKey(symbol: "delete.left", label: "이모지 지우기") { [unowned self] in tap("⌫") }
        repeatWhileHeld(delete)
        let pane = EmojiPane(scale: Self.scale, font: Self.font(16), tint: Self.textColor, back: back, delete: delete,
                             onSearch: translationHost == nil ? { [unowned self] in openEmojiSearch() } : nil) { [unowned self] emoji in
            feedback("space")
            put(emoji)
            if !sensitive { EmojiStore.note(emoji) }
        }
        pane.backgroundColor = UIColor(white: 0, alpha: 0.002) // 완전히 투명하면 틈의 터치가 안 온다
        pane.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(pane)
        NSLayoutConstraint.activate([
            pane.topAnchor.constraint(equalTo: keyStack.topAnchor),
            pane.bottomAnchor.constraint(equalTo: keyStack.bottomAnchor),
            pane.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            pane.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        keyStack.isHidden = true
        emojiPane = pane
    }

    /// 글자 자판으로 돌아간다
    private func closeEmoji() {
        guard let pane = emojiPane else { return }
        repeating?.cancel()
        (repeating, repeatingKey) = (nil, nil)
        pane.removeFromSuperview()
        emojiPane = nil
        keyStack?.isHidden = false
        setNumbers(false)
        refreshCandidates()
    }

    /// 이모지 검색: 글자 자판을 다시 보이고 그 위에 검색칸과 결과를 붙인다. 친 글자는 앱이 아니라 검색칸으로 간다
    private func openEmojiSearch() {
        feedback("123")
        closeEmoji()
        let search = EmojiSearchView(scale: Self.scale, font: Self.font(16), tint: Self.textColor,
                                     onClose: { [unowned self] in
                                         feedback("123")
                                         closeEmojiSearch()
                                         openEmoji()
                                     },
                                     onPick: { [unowned self] emoji in
                                         feedback("space")
                                         textDocumentProxy.insertText(emoji) // 검색칸이 아니라 앱에
                                         if !sensitive { EmojiStore.note(emoji) }
                                     })
        search.backgroundColor = UIColor(white: 0, alpha: 0.002)
        search.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(search)
        let height = EmojiSearchView.height * Self.scale
        NSLayoutConstraint.activate([
            search.topAnchor.constraint(equalTo: view.topAnchor, constant: topPad),
            search.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            search.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            search.heightAnchor.constraint(equalToConstant: height),
        ])
        stackTop?.constant = topPad + height
        contentHeight?.constant = keysHeight + height
        emojiSearch = search
        let sink = makeSink()
        emojiQuery = sink.$text.removeDuplicates().sink { [weak search] in search?.show($0) }
        sink.setActive(true)
        view.setNeedsLayout()
    }

    private func closeEmojiSearch() {
        guard let search = emojiSearch else { return }
        emojiQuery = nil
        emojiSearch = nil
        panelSink?.setActive(false)
        panelSink = nil
        client.sink = nil
        search.removeFromSuperview()
        stackTop?.constant = topPad
        contentHeight?.constant = keysHeight
        refreshCandidates()
        view.setNeedsLayout()
    }

    /// 이모지 판 아래의 글자로·지우기 (아이폰처럼 바탕 없이)
    private func emojiKey(_ title: String = "", symbol: String? = nil, label: String, action: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = Self.textColor
        config.contentInsets = .zero
        let button = UIButton(configuration: config)
        if let symbol { setSymbol(button, symbol) } else { button.configuration?.attributedTitle = Self.functionTitle(title) }
        button.configurationUpdateHandler = { $0.alpha = $0.isHighlighted ? 0.4 : 1 }
        button.accessibilityLabel = label
        button.addAction(UIAction { [unowned self] _ in
            feedback(symbol == nil ? "123" : "⌫")
            action()
        }, for: .touchDown)
        return button
    }

    /// 커서가 있는 어절 고치기: AI 버튼 왼쪽의 연필
    private func makeFixButton() -> UIButton {
        let button = makeBarIcon("pencil", label: "어절 고치기") { [unowned self] in
            guard let word = caretWord() else { return }
            fixCaretWord(word)
            refreshCandidates()
        }
        button.isHidden = true
        fixButton = button
        return button
    }
    private weak var fixButton: UIButton?

    private func makeAIButton() -> UIButton {
        let button = makeBarIcon("sparkle", label: "AI 맞춤법") { [unowned self] in openSpell() }
        button.isHidden = Self.preferences?.aiButton == false
        aiButton = button
        return button
    }
    private weak var aiButton: UIButton?

    private func makeBarIcon(_ symbol: String, label: String, action: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.contentInsets = .zero
        config.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18 * Self.scale, weight: .medium))
        config.baseForegroundColor = Self.iconColor // 짙은 회색 (테마면 글자 색을 조금 옅게)
        let button = UIButton(configuration: config)
        button.configurationUpdateHandler = { button in
            button.alpha = button.isHighlighted ? 0.5 : 1
            button.transform = button.isHighlighted ? CGAffineTransform(scaleX: 0.88, y: 0.88) : .identity
        }
        button.accessibilityLabel = label
        button.addAction(UIAction { [unowned self] _ in
            feedback("번역")
            action()
        }, for: .touchUpInside)
        return button
    }

    private func replaceTranslated(_ text: String, _ target: PanelTarget) {
        closeTranslation()
        let proxy = textDocumentProxy
        switch target {
        case .selection:
            proxy.insertText(text) // 고른 글 자리에 들어간다
        case .lost:
            giveCopy(text)
        case .text(let original, let toEnd):
            // 읽은 글 끝으로 가서, 정말 그 글이 앞에 있을 때만 지우고 넣는다
            whileMoving { [weak self] in
                await FieldReader(proxy: proxy, patience: 40).move(toEnd)
                let before = proxy.documentContextBeforeInput ?? ""
                guard before.isEmpty ? original.last?.isNewline == true : before.hasSuffix(original.suffix(8)) || original.hasSuffix(before) else {
                    self?.giveCopy(text)
                    return
                }
                for _ in 0..<original.count { proxy.deleteBackward() }
                proxy.insertText(text)
            }
        }
        forgetTouches()
        lastInput = nil
        refreshCandidates()
    }

    /// 글을 안전하게 바꿔 넣을 수 없을 때: 복사해 두고 알린다
    private func giveCopy(_ text: String) {
        UIPasteboard.general.string = text
        caretNote = "복사해 뒀어요. 붙여 넣어 주세요"
    }

}

/// 위 두 모서리만 둥근 바탕판
private final class TopRoundPlate: UIView {
    var color = UIColor.clear { didSet { setNeedsLayout() } }
    var radius: CGFloat = 0 { didSet { setNeedsLayout() } }
    override class var layerClass: AnyClass { CAShapeLayer.self }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let shape = layer as? CAShapeLayer else { return }
        shape.path = UIBezierPath(roundedRect: bounds, byRoundingCorners: [.topLeft, .topRight],
                                  cornerRadii: CGSize(width: radius, height: radius)).cgPath
        shape.fillColor = color.resolvedColor(with: traitCollection).cgColor
    }

    /// 어두운 모드로 바뀌면 색도 다시
    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        setNeedsLayout()
    }
}

/// The keys with no dead space: a touch in a gap between keys goes to the nearest key, as on
/// the system keyboard (the gaps are a fifth of the keyboard's area; touches there were lost).
/// 키 하나: 앞 터치를 아직 안 뗐는데 같은 키에 새 터치가 오면 (빠른 연타, 두 엄지) 그것도 한 번 누른 것으로.
/// UIControl 은 한 번에 터치 하나만 따라가서 두 번째는 그냥 사라졌다.
final class KeyButton: UIButton {
    var onExtraTouch: (() -> Void)?
    private var extra = Set<UITouch>()
    private var photo: UIView?, shade: UIView?, dim = 0.0

    func setPhoto(_ image: UIImage, radius: CGFloat, dim: Double) {
        let photo = UIView(frame: bounds), shade = UIView(frame: bounds)
        photo.layer.contents = image.cgImage
        photo.layer.cornerRadius = radius
        photo.layer.zPosition = -1 // 글자보다 늘 뒤
        photo.clipsToBounds = true
        photo.isUserInteractionEnabled = false
        for v in [photo, shade] { v.autoresizingMask = [.flexibleWidth, .flexibleHeight] }
        photo.addSubview(shade)
        insertSubview(photo, at: 0)
        (self.photo, self.shade, self.dim) = (photo, shade, dim)
    }

    func setPhotoPart(_ part: CGRect) { photo?.layer.contentsRect = part }

    /// 사진이 깔린 키인지 알려 준다
    func showPhoto(_ visible: Bool, pressed: Bool) -> Bool {
        photo?.isHidden = !visible
        shade?.backgroundColor = UIColor(white: 0, alpha: pressed ? min(dim + 0.25, 0.9) : dim)
        return photo != nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if isTracking, let onExtraTouch {
            for touch in touches { extra.insert(touch); onExtraTouch() }
            return
        }
        super.touchesBegan(touches, with: event)
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        let own = touches.subtracting(extra)
        if !own.isEmpty { super.touchesMoved(own, with: event) }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let own = touches.subtracting(extra)
        extra.subtract(touches)
        if !own.isEmpty { super.touchesEnded(own, with: event) }
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        let own = touches.subtracting(extra)
        extra.subtract(touches)
        if !own.isEmpty { super.touchesCancelled(own, with: event) }
    }
}

final class KeyStack: UIStackView {
    private static var lastNear: (line: String, at: CFTimeInterval) = ("", 0)
    var keys: [UIButton] = []
    /// How far from a key a touch in a gap still goes to it (bigger with the iPad's spacing).
    var reach: CGFloat = 12
    /// Learned touch areas: each key's shift (TouchCalibration). 키 고르기엔 반만 쓴다 (아래 choose).
    var offsets: [ObjectIdentifier: CGVector] = [:]
    /// 다음 글자 점수 (지금까지 친 키 + 이 글자가 말이 되는 정도, 로그 확률). nil 이면 위치로만 고른다
    /// (단어 첫 글자, 비밀번호 칸, 기호 자판, 보정 끔).
    var prior: ((Character) -> Double?)?
    /// 다음 글자 점수를 얼마나 믿을지 (설정의 보정 세기). 키 사이 경계를 약 2 / 3 / 5pt 까지 옮긴다
    /// (아이폰 기본 키보드는 2~8pt). TouchPredictionTests 에서 흔들린 터치로 재 보니 0.14 가 제일 좋았고
    /// (단어 96.8% → 98.6%), 0.38 은 옛 방식보다 나빴다.
    static var predictionWeight = 0.14
    /// A password or one-time-code field: nothing about its keys goes in the slip log.
    var sensitive = false
    /// Where the latest touch went down, for typing correction.
    private(set) var lastTouch: CGPoint?
    /// When the latest touch happened (system uptime), to trace how long it waited for us.
    private(set) var lastTouchTime: TimeInterval?

    /// Where touches are counted from, relative to where they land. Kept at zero: replaying the
    /// user's own 6-day slip log (20 corrected misses) through this hit-test, no vertical shift
    /// (−2…−12) corrects a single one — the misses are the finger landing inside an adjacent key
    /// (mostly a horizontal neighbour; the few vertical ones split both ways), which only per-key
    /// TouchCalibration can move. The apparent 8pt-low bias was in the successful hits, not the
    /// misses, so a global lift only shifts the row boundary with no win and makes the few
    /// under-reached lower-row taps (t aimed at f) slightly worse.
    /// ponytail: per-key TouchCalibration carries it; no global shift until a miss log shows a
    /// consistent boundary error (then record candidate distances and undo, not just the pair).
    static let touchShift = CGVector(dx: 0, dy: 0)

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        // On a key or in a gap between keys (a row), not the candidate bar: the key nearest the
        // shifted point.
        guard hit is UIButton || hit is UIStackView, let bar = arrangedSubviews.first,
              hit?.isDescendant(of: bar) == false else { return hit }
        let shifted = CGPoint(x: point.x + Self.touchShift.dx, y: point.y + Self.touchShift.dy)
        lastTouch = shifted
        lastTouchTime = event?.timestamp
        // 애플·지보드처럼: 키 가운데는 늘 그 키, 가장자리와 틈은 "누른 위치 점수 + 다음 글자 점수" 가 높은 키.
        // (전엔 배운 터치 영역이 옆 키 위로 넘어오면 그 키 안을 눌러도 옆 키가 이겼다: 옆으로 조금만 빠지면 옆 타자)
        func frame(_ key: UIView) -> CGRect { key.convert(key.bounds, to: self) }
        let frames = keys.map(frame)
        let inside = frames.contains { $0.contains(shifted) }
        let targets = keys.indices.map { i in
            Target(frame: frames[i], letter: Self.letter(keys[i]), offset: offsets[ObjectIdentifier(keys[i])])
        }
        // 뒤집힌 터치 뒤 3초 안에 키 반 폭쯤 안을 다시 누르면 위치로만 (그 사이 지우기는 눌러도 된다).
        // iOS 는 한 터치에 hitTest 를 두 번 부른다: 같은 터치 (같은 시각) 는 다시 누른 게 아니다
        let now = event?.timestamp ?? CACurrentMediaTime()
        let keyWidth = frames.first?.width ?? 30
        let sameTouch = lastFlip.map { $0.at == now } ?? false
        let retap = sameTouch ? lastFlip!.retap : lastFlip.map {
            now - $0.at < 3 && hypot(shifted.x - $0.point.x, shifted.y - $0.point.y) < keyWidth * 0.6 } == true
        let choice = Self.choose(shifted, targets, reach: reach, weight: Self.predictionWeight, prior: retap ? nil : prior)
        let onDelete = choice.map { keys[$0.index].accessibilityLabel == "delete" } ?? false
        if choice?.flipped == true { lastFlip = (shifted, now, false) }
        else if retap { lastFlip = (lastFlip!.point, now, true) } // 계속 같은 자리를 누르면 계속 누른 대로
        else if !onDelete, !sameTouch { lastFlip = nil }
        if retap, !sensitive { TraceLog.write("RETAP 위치대로") }
        guard let nearest = (inside ? nil : endLetterOwning(shifted)) ?? choice.map({ keys[$0.index] }) else { return hit }
        if let choice, choice.flipped, nearest === keys[choice.index], !sensitive {
            let line = "PREDICT \(nearest.accessibilityLabel ?? "") (위치로는 \(keys[choice.byPlace].accessibilityLabel ?? ""))"
            if line != Self.lastNear.line || CACurrentMediaTime() - Self.lastNear.at > 0.05 { SlipLog.write(line) }
            Self.lastNear = (line, CACurrentMediaTime())
        }
        if nearest !== hit {
            TraceLog.write("NEAR \(nearest.accessibilityLabel ?? "") (was \((hit as? UIButton)?.accessibilityLabel ?? "gap"))")
            // iOS 가 한 터치에 hitTest 를 두 번 불러서 같은 줄이 두 번 찍혔다: 한 번만
            let line = "NEAR \(nearest.accessibilityLabel ?? "") (was \((hit as? UIButton)?.accessibilityLabel ?? "gap"))"
            if !sensitive, line != Self.lastNear.line || CACurrentMediaTime() - Self.lastNear.at > 0.05 { SlipLog.write(line) }
            Self.lastNear = (line, CACurrentMediaTime())
        }
        return nearest
    }

    /// The letter at the end of its row owns the space beside it: the half-key margins beside a (ㅁ)
    /// and l (ㅣ) to the keyboard's edge, as on the system keyboard (UITests/HitAreas edges; they were
    /// dead past `reach`, and ㅣ and ㅏ are typed at the right edge with the thumb), and the gaps
    /// between shift and z and between m and delete, which went to the side key when nearer. Only at
    /// the row's own height (plus half the gap to the rows beside it); a touch on, or beyond, a side
    /// key (shift, delete, the bottom row) at that key's height stays the side key's. With the rows
    /// bending or the iPad's spacing, the row whose end key is nearest.
    func endLetterOwning(_ point: CGPoint) -> UIButton? {
        func frame(_ key: UIView) -> CGRect { key.convert(key.bounds, to: self) }
        func isLetter(_ key: UIButton) -> Bool { key.accessibilityLabel.map { $0.count == 1 && $0.first!.isLetter } ?? false }
        func band(_ f: CGRect) -> ClosedRange<CGFloat> {
            // half of the gap to the nearest row above and below (the keyboard's edges: `reach`)
            let frames = keys.map(frame)
            let above = frames.filter { $0.maxY <= f.minY + 1 && abs($0.midY - f.midY) > 1 }.map { f.minY - $0.maxY }.min() ?? reach * 2
            let below = frames.filter { $0.minY >= f.maxY - 1 && abs($0.midY - f.midY) > 1 }.map { $0.minY - f.maxY }.min() ?? reach * 2
            return (f.minY - above / 2)...(f.maxY + below / 2)
        }
        let sides = keys.filter { !isLetter($0) }.map(frame)
        var best: UIButton?, bestDy = CGFloat.infinity
        for key in keys where isLetter(key) {
            let f = frame(key)
            guard band(f).contains(point.y) else { continue }
            let letters = keys.filter { isLetter($0) && abs(frame($0).midY - f.midY) < 1 }
            let left = point.x < f.minX && !letters.contains { frame($0).minX < f.minX }
            let right = point.x > f.maxX && !letters.contains { frame($0).maxX > f.maxX }
            guard left || right else { continue }
            let blocked = sides.contains { b in
                band(b).contains(point.y) && (left ? b.minX < f.minX && point.x < b.maxX : b.maxX > f.maxX && point.x > b.minX)
            }
            if blocked { continue }
            let dy = abs(point.y - f.midY)
            if dy < bestDy { best = key; bestDy = dy }
        }
        return best
    }

    /// Where the touch was from the key's center, for calibrating `touchShift`.
    func offset(of key: UIView) -> CGVector? {
        guard let lastTouch else { return nil }
        let frame = key.convert(key.bounds, to: self)
        return CGVector(dx: lastTouch.x - Self.touchShift.dx - frame.midX, dy: lastTouch.y - Self.touchShift.dy - frame.midY)
    }

    func distance(_ point: CGPoint, _ key: UIView) -> CGFloat {
        let frame = key.convert(key.bounds, to: self)
        return hypot(max(frame.minX - point.x, 0, point.x - frame.maxX), max(frame.minY - point.y, 0, point.y - frame.maxY))
    }

    struct Target {
        var frame: CGRect
        /// 글자 키의 글자 (소문자), 아니면 nil (시프트, 지우기, 맨 아랫줄)
        var letter: Character?
        var offset: CGVector?
    }

    static func letter(_ key: UIButton) -> Character? {
        guard let label = key.accessibilityLabel, label.count == 1, let c = label.first, c.isASCII, c.isLetter else { return nil }
        return Character(c.lowercased())
    }

    /// 키 가운데 이만큼 (가장자리에서 키 크기의 몫) 안은 늘 그 키: 다음 글자 점수가 아무리 커도 안 뺏긴다.
    /// 보통 0.15 (키의 70%), 약하게 0.12 (76%), 강하게 0.18 (64%): 보정 세기를 따른다 (loadCorrection)
    static var coreInset: CGFloat = 0.15
    /// 다음 글자 점수가 위치를 뒤집은 마지막 터치. 그 뒤 지우기만 누르고 (또는 바로) 같은 자리를 다시 누르면
    /// 그땐 누른 대로: 키보드가 우긴 글자를 지우고 다시 누른 건 그 키를 원한 것 (애플 키보드도 그렇다)
    private var lastFlip: (point: CGPoint, at: TimeInterval, retap: Bool)?

    /// 누른 자리의 키 (애플 특허 US 8,232,973 · 지보드의 공간 모델 × 언어 모델):
    /// 1. 글자 아닌 키 위 → 그 키. 2. 글자 키의 가운데 → 그 키. 3. 둘레에서 제일 가까운 키가 글자 아닌 키 → 그 키.
    /// 4. 나머지 (글자 키 가장자리·틈) → 가까운 글자 키들 중 "누른 위치 점수 + weight × 다음 글자 점수" 가 높은 키.
    /// 누른 위치 점수는 키 가운데 (배운 위치는 반만 옮겨서) 에서 키 크기 반을 폭으로 한 종 모양.
    /// 다음 글자 점수는 제일 그럴듯한 글자보다 얼마나 덜한지 (최대 3 까지만 깎는다).
    /// flipped: 다음 글자 점수가 없었으면 다른 키였다. byPlace: 위치로만 고른 키.
    static func choose(_ p: CGPoint, _ targets: [Target], reach: CGFloat, weight: Double,
                       prior: ((Character) -> Double?)?) -> (index: Int, flipped: Bool, byPlace: Int)? {
        func distance(_ f: CGRect) -> CGFloat { hypot(max(f.minX - p.x, 0, p.x - f.maxX), max(f.minY - p.y, 0, p.y - f.maxY)) }
        if let i = targets.indices.first(where: { targets[$0].letter == nil && targets[$0].frame.contains(p) }) { return (i, false, i) }
        if let i = targets.indices.first(where: {
            let f = targets[$0].frame
            return targets[$0].letter != nil && f.insetBy(dx: f.width * coreInset, dy: f.height * coreInset).contains(p)
        }) { return (i, false, i) }
        guard let closest = targets.indices.min(by: { distance(targets[$0].frame) < distance(targets[$1].frame) }),
              distance(targets[closest].frame) < reach else { return nil }
        if targets[closest].letter == nil { return (closest, false, closest) }
        let near = targets.indices.filter { targets[$0].letter != nil && distance(targets[$0].frame) < reach }
        func place(_ i: Int) -> Double {
            let t = targets[i], f = t.frame
            let x = Double(p.x - f.midX - (t.offset?.dx ?? 0) / 2) / Double(f.width / 2)
            let y = Double(p.y - f.midY - (t.offset?.dy ?? 0) / 2) / Double(f.height / 2)
            return -0.5 * (x * x + y * y)
        }
        let byPlace = near.max { place($0) < place($1) } ?? closest
        var scores: [Int: Double] = [:]
        if let prior, near.count > 1 {
            for i in near { if let v = prior(targets[i].letter!), v.isFinite { scores[i] = v } }
        }
        guard let best = scores.values.max() else { return (byPlace, false, byPlace) }
        func total(_ i: Int) -> Double { place(i) + weight * max((scores[i] ?? -.infinity) - best, -3) }
        let chosen = near.max { total($0) < total($1) } ?? byPlace
        return (chosen, chosen != byPlace, byPlace)
    }
}
