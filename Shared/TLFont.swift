import CoreText
import SwiftUI
import UIKit

/// 앱 화면과 키보드가 같이 쓰는 글꼴.
/// 기본은 Pretendard(번들, OFL). 설정 → 모양 → 글꼴에서 시스템 글꼴이나 내 폰트 파일(ttf·otf)로 바꾼다.
/// 고른 것은 앱 그룹에 둔다 — UserDefaults "font.choice", 파일은 그룹 폴더 Fonts/custom.<확장자>.
/// 앱 그룹이 안 되는 설치(키보드가 그룹을 못 봄)면 키보드는 기본(Pretendard)으로 남는다.
enum TLFont {
    static let group = "group.com.kouga.kemotranslate"

    enum Choice: String, CaseIterable {
        case pretendard, system, custom
    }

    /// 앱 그룹 설정. 그룹이 안 잡힌 설치면 앱 자기 설정에 둔다 (그땐 키보드와 못 나눈다)
    static var defaults: UserDefaults {
        groupFolder != nil ? (UserDefaults(suiteName: group) ?? .standard) : .standard
    }

    static var choice: Choice {
        get { Choice(rawValue: defaults.string(forKey: "font.choice") ?? "") ?? .pretendard }
        set { defaults.set(newValue.rawValue, forKey: "font.choice"); reset() }
    }

    /// 앱 그룹 폴더 안의 글꼴 폴더 (그룹이 없으면 nil)
    static var groupFolder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("Fonts", isDirectory: true)
    }

    /// 가져온 내 폰트 파일. 그룹이 없으면 앱 안(Documents)에 둔다 — 그땐 앱만 쓴다.
    static var folder: URL {
        groupFolder ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Fonts", isDirectory: true)
    }

    static var customFile: URL? {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))?
            .first { $0.lastPathComponent.hasPrefix("custom.") }
    }

    /// 내 폰트의 보이는 이름 (가족 이름)
    static var customDisplayName: String? {
        guard let file = customFile, let d = descriptor(file) else { return nil }
        return CTFontDescriptorCopyAttribute(d, kCTFontFamilyNameAttribute) as? String
            ?? CTFontDescriptorCopyAttribute(d, kCTFontNameAttribute) as? String
    }

    // MARK: 등록과 이름 찾기

    private static var registered: Set<String> = []
    /// 굵기마다 고른 글꼴의 PostScript 이름 (nil: 시스템 글꼴). 설정이 바뀌면 reset()
    private static var cache: [Int: String?] = [:]

    static func reset() { cache = [:] }

    private static func descriptor(_ url: URL) -> CTFontDescriptor? {
        (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first
    }

    /// 파일을 이 프로세스에 등록하고 PostScript 이름을 돌려준다. 글꼴 파일이 아니면 nil
    @discardableResult
    static func register(_ url: URL) -> String? {
        guard let d = descriptor(url), let name = CTFontDescriptorCopyAttribute(d, kCTFontNameAttribute) as? String else { return nil }
        if !registered.contains(url.path) {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            registered.insert(url.path)
        }
        return name
    }

    /// Pretendard 굵기별 파일. 키보드엔 Regular 만 들어 있어서 없는 굵기는 Regular 로.
    private static func pretendardFile(_ weight: UIFont.Weight) -> String {
        switch weight {
        case ..<UIFont.Weight.medium: return "Pretendard-Regular"
        case ..<UIFont.Weight.semibold: return "Pretendard-Medium"
        case ..<UIFont.Weight.bold: return "Pretendard-SemiBold"
        default: return "Pretendard-Bold"
        }
    }

    /// 지금 쓸 글꼴 이름. bundle 은 Pretendard 파일이 든 번들 (앱: .main, 키보드: 확장 번들)
    static func name(_ weight: UIFont.Weight, bundle: Bundle = .main) -> String? {
        let key = Int(weight.rawValue * 100)
        if let hit = cache[key] { return hit }
        var found: String?
        switch choice {
        case .system: found = nil
        case .custom:
            found = customFile.flatMap(register)
            if found == nil { fallthrough }
        case .pretendard:
            let url = bundle.url(forResource: pretendardFile(weight), withExtension: "otf")
                ?? bundle.url(forResource: "Pretendard-Regular", withExtension: "otf")
            found = url.flatMap(register)
        }
        cache[key] = found
        return found
    }

    static func uiFont(_ size: CGFloat, weight: UIFont.Weight = .regular, bundle: Bundle = .main) -> UIFont {
        name(weight, bundle: bundle).flatMap { UIFont(name: $0, size: size) } ?? .systemFont(ofSize: size, weight: weight)
    }

    // MARK: 키보드가 앱 그룹을 읽는지

    /// 키보드가 뜰 때 남긴다. 앱 설정에서 "키보드 연결됨"으로 보인다.
    static func markKeyboardSeen() { defaults.set(Date(), forKey: "font.keyboard_seen") }
    static var keyboardSeen: Date? { defaults.object(forKey: "font.keyboard_seen") as? Date }
}

extension Font {
    /// .system(size:weight:design:) 자리에 쓴다: 설정에서 고른 글꼴로. 고정폭 등 다른 design 은 시스템 글꼴 그대로.
    static func tl(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        guard design == .default, let name = TLFont.name(weight.uiWeight) else {
            return .system(size: size, weight: weight, design: design)
        }
        let font = Font.custom(name, fixedSize: size)
        // 내 폰트는 파일 하나라 굵기를 글꼴 쪽에 맡긴다 (Pretendard 는 굵기별 파일이 이미 골라졌다)
        return TLFont.choice == .custom ? font.weight(weight) : font
    }
}

extension Font.Weight {
    var uiWeight: UIFont.Weight {
        switch self {
        case .ultraLight: return .ultraLight
        case .thin: return .thin
        case .light: return .light
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        case .black: return .black
        default: return .regular
        }
    }
}
