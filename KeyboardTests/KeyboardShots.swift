import XCTest
import UIKit

/// 키보드 화면을 PNG 로 남긴다 (아이폰 17 Pro 폭, 라이트·다크, 치는 중 추천 막대).
/// CI 의 screens 잡이 TEST_RUNNER_SHOTS_DIR 로 폴더를 주고, 그림을 로그에 base64 로 찍는다.
/// 사이 공간 터치도 여기서 확인한다: 실제 기기에선 투명한 픽셀의 터치가 키보드에 안 온다.
final class KeyboardShots: XCTestCase {
    private func render(_ name: String, dark: Bool = false, typing: String? = nil, translate: Bool = false, panel: String = "번역", clipTools: Bool = false, press: [String] = [], mode: KeyboardViewController.FieldMode? = nil) throws -> KeyboardViewController {
        let keyboard = KeyboardViewController()
        keyboard.shotsMode = mode
        let window = UIWindow(frame: CGRect(x: 0, y: 300, width: 402, height: translate ? 523 : 255)) // 키보드 높이 그대로 (남는 칸이 있으면 줄 하나가 늘어나 보였다)
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        window.backgroundColor = dark ? UIColor(white: 0.1, alpha: 1) : UIColor(white: 0.82, alpha: 1)
        window.rootViewController = keyboard
        window.makeKeyAndVisible()
        keyboard.view.layoutIfNeeded()
        if let typing {
            for c in typing {
                let key = keyboard.view.allSubviewsForShots.compactMap { $0 as? UIButton }.first { $0.accessibilityLabel == String(c) }
                key?.sendActions(for: .touchDown)
                key?.sendActions(for: .touchUpInside)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            keyboard.view.layoutIfNeeded()
        }
        // 123 · #+= 같은 키를 차례로 눌러 본 화면 (accessibilityLabel 로 찾는다: 123, shift)
        for label in press {
            let key = keyboard.view.allSubviewsForShots.compactMap { $0 as? UIButton }.first { $0.accessibilityLabel == label }
            XCTAssertNotNil(key, "\(label) 키가 있어야 한다")
            key?.sendActions(for: .touchDown)
            key?.sendActions(for: .touchUpInside)
            keyboard.view.layoutIfNeeded()
        }
        if !press.isEmpty {
            // 셋째 줄 키 자리 기록 (기호 자판 배치 확인용)
            for b in keyboard.view.allSubviewsForShots.compactMap({ $0 as? UIButton }) where !b.isHidden {
                let f = b.convert(b.bounds, to: keyboard.view)
                if f.minY > 120 && f.minY < 200 { print("=====FRAME \(b.accessibilityLabel ?? "?") \(b.configuration?.attributedTitle.map { String($0.characters) } ?? "") x=\(Int(f.minX)) w=\(Int(f.width)) y=\(Int(f.minY))") }
            }
        }
        if clipTools {
            keyboard.shotsClipTools = true // 번역 아이콘 꾹 / 막대 오른쪽 밀기 뒤
            keyboard.view.layoutIfNeeded()
        }
        if translate {
            // 추천 바 왼쪽 번역 버튼 → 키보드 자리에 번역 카드 (테스트엔 전체 접근이 없어 안내가 뜬다)
            let button = keyboard.view.allSubviewsForShots.compactMap { $0 as? UIButton }.first { $0.accessibilityLabel == panel }
            XCTAssertNotNil(button, "추천 바에 번역 버튼이 있어야 한다")
            button?.sendActions(for: .touchUpInside)
            RunLoop.main.run(until: Date().addingTimeInterval(0.8))
            keyboard.view.layoutIfNeeded()
        }
        if let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ = $0; window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try image.pngData()!.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        return keyboard
    }

    func testShots() throws {
        _ = try render("1-light")
        _ = try render("2-dark", dark: true)
        _ = try render("3-typing", typing: "dkssud")
        _ = try render("4-typing-dark", dark: true, typing: "rkatkgkqslek")
        // 말투 칩은 번역 카드에만
        let group = UserDefaults(suiteName: TLKeyboardTone.group)
        group?.set(#"[{"name":"친구 말투","prompt":"반말로"},{"name":"공손하게","prompt":"존댓말로"}]"#, forKey: "tl.kb_tones")
        defer { group?.removeObject(forKey: "tl.kb_tones") }
        _ = try render("5-translate", typing: "dkssud", translate: true)
        _ = try render("15-spell", typing: "dkssud", translate: true, panel: "AI 맞춤법")
        _ = try render("6-translate-dark", dark: true, translate: true)
        _ = try render("7-cliptools", clipTools: true)
        _ = try render("8-cliptools-dark", dark: true, clipTools: true)
        _ = try render("9-numbers", press: ["123"])
        _ = try render("10-symbols", press: ["123", "shift"])
        _ = try render("11-email", mode: .email)
        _ = try render("12-numberpad", mode: .number)
        _ = try render("13-decimalpad", dark: true, mode: .decimal)
    }

    /// 칸 종류마다 맞는 키가 있다: 숫자판엔 글자 키가 없고, 숫자·기호 칸은 123 자판부터
    func testFieldModes() throws {
        func labels(_ k: KeyboardViewController) -> [String] { k.view.allSubviewsForShots.compactMap { ($0 as? UIButton)?.accessibilityLabel } }
        let pad = labels(try render("0-pad", mode: .number))
        for d in "0123456789" { XCTAssertTrue(pad.contains(String(d)), "\(d)") }
        XCTAssertTrue(pad.contains("delete"))
        XCTAssertFalse(pad.contains("q"))
        XCTAssertFalse(pad.contains("."))
        XCTAssertTrue(labels(try render("0-decimal", mode: .decimal)).contains { $0 == "." || $0 == "," })
        let symbols = try render("0-symbols", mode: .symbols)
        let q = symbols.view.allSubviewsForShots.compactMap { $0 as? UIButton }.first { $0.accessibilityLabel == "q" }
        XCTAssertEqual(q?.configuration?.attributedTitle.map { String($0.characters) }, "1")
    }

    /// 키 사이 틈을 눌러도 어느 키든 눌린다 (배경이 완전히 투명하면 기기에서 터치가 사라진다).
    func testGapsAreNotTransparent() throws {
        let keyboard = try render("0-gaps")
        var alpha: CGFloat = 0
        (keyboard.view.backgroundColor ?? .clear).getWhite(nil, alpha: &alpha)
        XCTAssertGreaterThan(alpha, 0, "완전히 투명한 배경은 iOS 가 터치를 키보드에 넘기지 않는다")
    }
}

extension UIView {
    var allSubviewsForShots: [UIView] { subviews + subviews.flatMap(\.allSubviewsForShots) }
}
