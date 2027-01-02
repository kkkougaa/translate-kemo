import UIKit

/// The keyboard's shape and color, set in the app (Android's KeyShape, same keys and ranges):
/// key height (× the system's), space under the keys, the gaps, corner radius, shift/delete width
/// and a hue for the keys (nil: the system keyboard's grays).
/// ponytail: no curved rows (Android's kbArc); add with a manual layout if asked for.
struct KeyShape: Equatable {
    var height = 1.0, bottom = 0.0, gap = 6.0, rowGap = 54 - 127 / 3.0, radius = 6.0, sideKeys = 1.3, fontScale = 1.0
    /// 추천 막대와 첫 줄 키 사이. iOS 26 이 키보드 위에 두는 여백은 키보드 안에서 잴 수 없어서
    /// (TOPGAP none: 위쪽 칸이 전부 화면 맨 위·전체 높이) 손으로 맞춘다.
    var barGap = 4.0 // 애플 자판 높이에 가깝게: 막대를 위로 붙인다
    /// 추천 막대 위의 여유. iOS 가 그 위에 더 비우는 높이 (0 이나 17pt 쯤) 는 키보드에서 알 수 없어서 이것도 손으로 맞춘다
    var topPad = 5.0
    var hue: Double?

    /// Settings key, (min, max, step), its path, in the order the app lists them.
    static let settings: [(key: String, range: (Double, Double, Double), path: WritableKeyPath<Self, Double>)] = [
        ("kbHeight", (0.8, 1.3, 0.05), \.height), ("kbBottom", (0, 48, 2), \.bottom),
        ("kbGap", (2, 12, 1), \.gap), ("kbRowGap", (4, 20, 1), \.rowGap),
        ("kbRadius", (0, 20, 1), \.radius), ("kbSideKeys", (1, 1.5, 0.05), \.sideKeys),
        ("kbFontScale", (0.8, 1.3, 0.05), \.fontScale), ("kbBarGap", (0, 24, 1), \.barGap),
        ("kbTopPad", (0, 8, 1), \.topPad),
    ]
    static let hueKey = "kbHue"

    static func load() -> Self {
        let d = LanguagePreferences.defaults
        var shape = Self()
        for s in settings {
            if let v = d?.object(forKey: s.key) as? Double { shape[keyPath: s.path] = min(max(v, s.range.0), s.range.1) }
        }
        if let h = d?.object(forKey: hueKey) as? Double, h >= 0 { shape.hue = min(h, 360) }
        return shape
    }

    static func reset() {
        for s in settings { LanguagePreferences.defaults?.removeObject(forKey: s.key) }
        LanguagePreferences.defaults?.removeObject(forKey: hueKey)
    }

    /// Keys, pressed function keys and the keyboard behind them, tinted by `hue` (Android's values).
    func colors() -> (key: UIColor, pressed: UIColor, background: UIColor?) {
        if let t = KeyTheme.current { return (KeyTheme.color(t.key), KeyTheme.color(t.pressed), KeyTheme.color(t.background)) }
        guard let hue else {
            return (UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.42, alpha: 1) : .white },
                    UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.27, alpha: 1) : UIColor(red: 0.67, green: 0.69, blue: 0.73, alpha: 1) },
                    nil)
        }
        let h = hue / 360
        func hsb(_ s: Double, _ light: Double, _ dark: Double) -> UIColor {
            UIColor { UIColor(hue: h, saturation: s, brightness: $0.userInterfaceStyle == .dark ? dark : light, alpha: 1) }
        }
        return (hsb(0.08, 1, 0.38), hsb(0.2, 0.74, 0.26), hsb(0.2, 0.86, 0.18))
    }
}

/// Where this person touches each key, learned from the nearby-key fixes they pick (Android's
/// TouchCalibration): a fix that swapped key t for its neighbor n means they meant n where they
/// touched, a sample for n relative to its center. After `minSamples`, n's touch area moves by
/// their average, at most `maxShift` of the key's size each way (KeyStack.hitTest).
/// In the App Group ("touchCalibration": "key:count:sumX:sumY;…", in pt).
final class TouchCalibration {
    // ponytail: minSamples 6, not 8 — six days of the user's slips gave a key 1–2 samples, so the
    // per-key splay (k hit +37pt right, f/r −36 left) would take a month to kick in at 8; maxShift
    // caps a bad average, so a lower bar is bounded-safe.
    static let key = "touchCalibration", minSamples = 6.0
    /// 터치 영역을 옮기는 한도 (키 크기의 배수): 설정의 터치 보정 세기 하나로 정한다
    /// (약하게 15% / 보통 20% / 강하게 25%). 키 사이 틈까지는 쓰고 옆 키는 거의 안 침범한다
    static var maxShift: Double { [0.15, 0.2, 0.25][min(max(KeyFeedback.correction, 0), 2)] }
    private var samples: [Character: (n: Double, x: Double, y: Double)] = [:]

    init() {
        for entry in (LanguagePreferences.defaults?.string(forKey: Self.key) ?? "").split(separator: ";") {
            let p = entry.split(separator: ":")
            guard p.count == 4, p[0].count == 1, let n = Double(p[1]), let x = Double(p[2]), let y = Double(p[3]) else { continue }
            samples[p[0].first!] = (n, x, y)
        }
    }

    func add(_ key: Character, dx: Double, dy: Double) {
        var s = samples[key] ?? (0, 0, 0)
        if s.n >= 200 { s = (s.n / 2, s.x / 2, s.y / 2) } // recent touches count more, and it can't grow without end
        samples[key] = (s.n + 1, s.x + dx, s.y + dy)
        LanguagePreferences.defaults?.set(samples.map { "\($0.key):\($0.value.n):\($0.value.x):\($0.value.y)" }.joined(separator: ";"), forKey: Self.key)
    }

    /// The learned shift of `key`, for a key `size` big.
    func offset(_ key: Character, size: CGSize) -> CGVector? {
        guard let s = samples[key], s.n >= Self.minSamples else { return nil }
        let limit = Self.maxShift
        func clamp(_ v: Double, _ side: CGFloat) -> CGFloat { CGFloat(min(max(v, -side * limit), side * limit)) }
        return CGVector(dx: clamp(s.x / s.n, size.width), dy: clamp(s.y / s.n, size.height))
    }

    /// 지도용: 이 키의 평균 터치 위치 (키 가운데에서 pt), 샘플 수
    func average(_ key: Character) -> (n: Int, dx: Double, dy: Double)? {
        guard let s = samples[key], s.n > 0 else { return nil }
        return (Int(s.n), s.x / s.n, s.y / s.n)
    }

    /// How many samples `key` has (for tests).
    func samples(_ key: Character) -> Int { Int(samples[key]?.n ?? 0) }

    static func clear() { LanguagePreferences.defaults?.removeObject(forKey: key) }

    /// Each sample is a residual after the global KeyStack.touchShift, so samples learned under a
    /// different shift measure from a different zero. When the shift changes, the stored sums are
    /// cleared once (keyed on the shift's dy); fresh samples then build up consistently.
    static func resetIfShiftChanged(_ shiftY: Double) {
        let d = LanguagePreferences.defaults
        if d?.object(forKey: shiftKey) as? Double != shiftY {
            d?.removeObject(forKey: key)
            d?.set(shiftY, forKey: shiftKey)
        }
    }
    static let shiftKey = "touchCalibrationShift"
}

/// Text shortcuts ("brb" → "Be right back"), in the order added: lines of keys TAB phrase
/// (Android's Prefs.shortcuts). The phrase comes first in the bar when its keys are typed.
enum Shortcuts {
    static let key = "shortcuts"

    static func load() -> [(keys: String, phrase: String)] {
        (LanguagePreferences.defaults?.string(forKey: key) ?? "").split(separator: "\n").compactMap { line in
            let p = line.split(separator: "\t", maxSplits: 1)
            return p.count == 2 && !p[0].isEmpty ? (String(p[0]), String(p[1])) : nil
        }
    }

    static func save(_ list: [(keys: String, phrase: String)]) {
        LanguagePreferences.defaults?.set(list.map { "\($0.keys)\t\($0.phrase.replacingOccurrences(of: "\n", with: " "))" }
            .joined(separator: "\n"), forKey: key)
    }

    /// Keys a shortcut can have: letters a–z, up to 32 (what the keyboard's letter keys type).
    static func isValid(_ keys: String) -> Bool { (1...32).contains(keys.count) && keys.allSatisfy { ("a"..."z").contains($0) } }
}

/// When the keyboard last wrote to the App Group ("kbSaved", seconds since 1970; at most once an
/// hour, as it appears). On the user's iPhone (1.0.8) Full Access showed as on and nothing the
/// keyboard wrote arrived for a week, until it was turned off and on: touch learning, personal
/// fixes and the slip log were lost without a sign. The app warns when this is `staleDays` old
/// though the keyboard was set up (it has saved before, or the app's settings were).
enum KeyboardSaved {
    static let key = "kbSaved", staleDays = 3.0

    static func note(now: Date = Date()) {
        guard let defaults = LanguagePreferences.defaults, now.timeIntervalSince1970 - defaults.double(forKey: key) > 3600 else { return }
        defaults.set(now.timeIntervalSince1970, forKey: key)
    }

    /// Never saved counts from the first time the app asked ("kbSavedAsked"), so a new install
    /// isn't warned before three days.
    static var isStale: Bool {
        guard let defaults = LanguagePreferences.defaults else { return false }
        let now = Date().timeIntervalSince1970, asked = defaults.double(forKey: "kbSavedAsked")
        if asked == 0 { defaults.set(now, forKey: "kbSavedAsked") }
        return isStale(saved: defaults.double(forKey: key), asked: asked, now: now)
    }

    /// `saved`, `asked`: seconds since 1970, 0 for never.
    static func isStale(saved: Double, asked: Double, now: Double) -> Bool {
        let since = saved > 0 ? saved : asked
        return since > 0 && now - since > staleDays * 86400
    }
}

/// 앱의 키보드 설정이 바뀐 때 (앱 그룹 "kbLiveStamp"). 떠 있는 키보드가 0.3초마다 보고 다시 그린다:
/// 설정 화면에서 진짜 키보드를 띄워 둔 채 슬라이더를 움직이면 바로 바뀐다.
enum KeyboardLive {
    static let key = "kbLiveStamp"
    static var stamp: Double { LanguagePreferences.defaults?.double(forKey: key) ?? 0 }
    static func bump() { LanguagePreferences.defaults?.set(Date().timeIntervalSince1970, forKey: key) }
}

/// 문장으로 터치 맞추기 (앱 설정 → 키보드 → 문장으로 맞추기). 앱이 지금 칠 문장을 두벌식 키 순서로
/// 앱 그룹에 둔다 ("kbCalib", 띄어쓰기는 " "). 키보드는 글자 키를 누를 때마다 그 차례의 키를 기준으로
/// 터치 위치를 TouchCalibration 에 더한다 — 틀린 키를 눌러도 '원래 누르려던 키'의 샘플이 된다.
enum TouchCalibrationRun {
    static let key = "kbCalib"
    static var target: String { LanguagePreferences.defaults?.string(forKey: key) ?? "" }
    static func set(_ keys: String?) {
        if let keys { LanguagePreferences.defaults?.set(keys, forKey: key) } else { LanguagePreferences.defaults?.removeObject(forKey: key) }
        KeyboardLive.bump()
    }

    /// 한글 문장 → 두벌식 키 (소문자 a–z 와 " "). 쌍자음·ㅒ·ㅖ 는 같은 자리라 소문자로.
    static func keys(for sentence: String) -> String {
        let cho = ["r","R","s","e","E","f","a","q","Q","t","T","d","w","W","c","z","x","v","g"]
        let jung = ["k","o","i","O","j","p","u","P","h","hk","ho","hl","y","n","nj","np","nl","b","m","ml","l"]
        let jong = ["","r","R","rt","s","sw","sg","e","f","fr","fa","fq","ft","fx","fv","fg","a","q","qt","t","T","d","w","c","z","x","v","g"]
        var out = ""
        for ch in sentence.unicodeScalars {
            let v = Int(ch.value)
            if (0xAC00...0xD7A3).contains(v) {
                let i = v - 0xAC00
                out += cho[i / 588] + jung[(i % 588) / 28] + jong[i % 28]
            } else if ch == " " {
                if !out.hasSuffix(" ") { out += " " }
            } else if let c = Character(String(ch)).lowercased().first, ("a"..."z").contains(c) {
                out.append(c)
            }
        }
        return out.lowercased()
    }
}

/// 키보드 테마: 바탕, 키, 눌린 키, 글자 색 묶음. "기본"은 시스템 키보드 색 (+ 키 색 슬라이더).
/// 앱 그룹 "kbTheme" (id). 테마마다 밝은/어두운 모양이 정해져 있어서 패널·풍선도 그에 맞춘다.
struct KeyTheme: Identifiable, Equatable {
    let id: String, title: String
    let background: UInt32, key: UInt32, pressed: UInt32, text: UInt32
    let dark: Bool

    static let key = "kbTheme"

    static let all: [KeyTheme] = [
        KeyTheme(id: "night", title: "밤하늘", background: 0x12172B, key: 0x2B3254, pressed: 0x1C2238, text: 0xFFFFFF, dark: true),
        KeyTheme(id: "graphite", title: "먹색", background: 0x1A1A1C, key: 0x3A3A3D, pressed: 0x2A2A2D, text: 0xF2F2F2, dark: true),
        KeyTheme(id: "kemo", title: "번역기", background: 0x0B3D33, key: 0x145A4B, pressed: 0x0E463B, text: 0xE8FFF8, dark: true),
        KeyTheme(id: "wine", title: "와인", background: 0x2A0F1A, key: 0x4A1E2F, pressed: 0x361522, text: 0xFFE9F0, dark: true),
        KeyTheme(id: "mint", title: "민트", background: 0xD9F2EA, key: 0xFFFFFF, pressed: 0xA6DBC9, text: 0x134E40, dark: false),
        KeyTheme(id: "sakura", title: "벚꽃", background: 0xFBE1E9, key: 0xFFFFFF, pressed: 0xF2B3C6, text: 0x6B2440, dark: false),
        KeyTheme(id: "lavender", title: "라벤더", background: 0xE7E1F7, key: 0xFFFFFF, pressed: 0xC8BAEB, text: 0x3D2C6B, dark: false),
        KeyTheme(id: "lemon", title: "레몬", background: 0xFFF3C4, key: 0xFFFFFF, pressed: 0xF2DA78, text: 0x5A4A00, dark: false),
        KeyTheme(id: "sky", title: "하늘", background: 0xDAEAFA, key: 0xFFFFFF, pressed: 0xA6C6EE, text: 0x173B66, dark: false),
        KeyTheme(id: "coral", title: "코랄", background: 0xFFDFD3, key: 0xFFFFFF, pressed: 0xFFB197, text: 0x6B2A12, dark: false),
        KeyTheme(id: "paper", title: "종이", background: 0xEFEAE0, key: 0xFBF8F2, pressed: 0xD8CFBD, text: 0x3B342A, dark: false),
    ]

    /// 고른 테마 (nil: 기본)
    static var current: KeyTheme? {
        let id = LanguagePreferences.defaults?.string(forKey: key)
        return all.first { $0.id == id }
    }

    static func color(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// 키캡에 까는 사진 한 장 (앱에서 골라 자른 것, 앱 그룹의 파일)과 어둡기, 키 글자 색.
/// 자판 전체에 한 장을 깔고 키캡 자리만 보인다. 바탕은 그대로.
enum KeyPhoto {
    static let dimKey = "kbPhotoDim", textKey = "kbTextColor", maxDim = 0.8
    static var testImage: UIImage?
    private static var cached: (date: Date, image: UIImage)?

    private static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.kouga.kemotranslate")?
            .appendingPathComponent("kb-photo.jpg")
    }

    static var image: UIImage? {
        if let testImage { return testImage }
        guard let url, let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else {
            cached = nil
            return nil
        }
        if let cached, cached.date == date { return cached.image }
        guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else { return nil }
        let ready = image.preparingForDisplay() ?? image
        cached = (date, ready)
        return ready
    }

    /// nil 이면 지운다. 저장했는지 알려 준다
    @discardableResult static func save(_ image: UIImage?) -> Bool {
        guard let url else { return false }
        cached = nil
        guard let image else { try? FileManager.default.removeItem(at: url); return true }
        guard let data = image.jpegData(compressionQuality: 0.9) else { return false }
        return (try? data.write(to: url, options: .atomic)) != nil
    }

    /// 0 (그대로) ... maxDim
    static var dim: Double { min(max(LanguagePreferences.defaults?.object(forKey: dimKey) as? Double ?? 0.3, 0), maxDim) }

    /// 직접 고른 키 글자 색 (nil: 안 골랐다)
    static var textHex: UInt32? {
        get { (LanguagePreferences.defaults?.object(forKey: textKey) as? Int).map { UInt32(clamping: $0) } }
        set {
            if let newValue { LanguagePreferences.defaults?.set(Int(newValue), forKey: textKey) }
            else { LanguagePreferences.defaults?.removeObject(forKey: textKey) }
        }
    }

    static func hex(_ color: UIColor) -> UInt32 {
        var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> UInt32 { UInt32((min(max(v, 0), 1) * 255).rounded()) }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }

    /// 밝은 색인가 (누른 글자 풍선의 바탕을 반대로 고른다)
    static func isLight(_ hex: UInt32) -> Bool {
        0.299 * Double(hex >> 16 & 0xFF) + 0.587 * Double(hex >> 8 & 0xFF) + 0.114 * Double(hex & 0xFF) > 140
    }

    /// 사진을 area 에 꽉 차게 (넘치는 쪽은 가운데만) 깔 때 key 자리에 보이는 부분 (0...1)
    static func part(of key: CGRect, in area: CGRect, image: CGSize) -> CGRect {
        guard area.width > 0, area.height > 0, image.width > 0, image.height > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        let s = max(area.width / image.width, area.height / image.height)
        let w = image.width * s, h = image.height * s
        return CGRect(x: (key.minX - area.minX + (w - area.width) / 2) / w, y: (key.minY - area.minY + (h - area.height) / 2) / h,
                      width: key.width / w, height: key.height / h)
    }

    /// 키들이 차지하는 칸의 가로÷세로 (앱에서 자르는 틀)
    static func aspect(_ shape: KeyShape) -> CGFloat { 389 / (4 * 127 / 3 * shape.height + 3 * shape.rowGap) }
}
