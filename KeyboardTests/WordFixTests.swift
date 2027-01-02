import SeamtypeCore
import SwiftUI
import UIKit
import XCTest

/// 앞뒤 글을 `window` 글자까지만 (문단 경계에서 끊어) 넘겨주고, 커서를 옮기면 조금 뒤에 알려 주는 입력칸
@MainActor
private final class ShyField: NSObject, UITextDocumentProxy {
    var text: [Character], start: Int, end: Int
    var window = 30, selectedLimit = 60
    private var seen: (Int, Int)
    init(_ text: String, from: Int? = nil, to: Int? = nil) {
        self.text = Array(text)
        start = from ?? self.text.count
        end = to ?? start
        seen = (start, end)
    }
    var full: String { String(text) }
    private func changed() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [self] in seen = (start, end) } }
    var documentContextBeforeInput: String? {
        let s = min(seen.0, text.count), part = text[max(0, s - window)..<s]
        return part.isEmpty ? nil : String(part.reversed().prefix { $0 != "\n" }.reversed())
    }
    var documentContextAfterInput: String? {
        let e = min(seen.1, text.count)
        return String(text[e..<min(text.count, e + window)].prefix { $0 != "\n" })
    }
    var selectedText: String? { seen.0 < seen.1 ? String(text[seen.0..<seen.1].prefix(selectedLimit)) : nil }
    func insertText(_ t: String) { text.replaceSubrange(start..<end, with: Array(t)); start += t.count; end = start; seen = (start, end) }
    func deleteBackward() {
        if start < end { text.removeSubrange(start..<end) } else if start > 0 { text.remove(at: start - 1); start -= 1 }
        end = start; seen = (start, end)
    }
    /// 실제처럼 UTF-16 단위로 센다
    func adjustTextPosition(byCharacterOffset offset: Int) {
        var at = offset < 0 ? start : end, left = abs(offset)
        while left > 0, offset < 0 ? at > 0 : at < text.count {
            left -= String(text[offset < 0 ? at - 1 : at]).utf16.count
            at += offset < 0 ? -1 : 1
        }
        (start, end) = (at, at)
        changed()
    }
    var documentInputMode: UITextInputMode? { nil }
    let documentIdentifier = UUID()
    var hasText: Bool { !text.isEmpty }
    func setMarkedText(_ markedText: String, selectedRange: NSRange) {}
    func unmarkText() {}
}

@MainActor
final class WordFixTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        ChatSendTests.useJapaneseDictionary()
    }

    private lazy var heuristic = KeyboardViewController.makeHeuristic(preferences: LanguagePreferences(order: [.korean, .english, .japanese]))

    private func fix(_ before: String, _ after: String) -> (String?, [String]) {
        guard let word = CaretFix.find(before: before, after: after) else { return (nil, []) }
        let start = CACurrentMediaTime()
        let out = CaretFix.fixes(for: word, korean: heuristic.korean, english: heuristic.english)
        print(String(format: "=====EVAL CARET %@|%@ → %@ %@ %.0fms", before, after, out.best ?? "nil", "\(out.others)", (CACurrentMediaTime() - start) * 1000))
        return out
    }

    func testFixes() {
        for (before, after, right) in [("이거 더비씨진", "것같디 어떡해", "더비싸진것같다"), ("나 안녕하세ㅛ", "", "안녕하세요"), ("너 머", "해 지금", "뭐해"),
                                       ("오늘 왜이렇", "개 추워", "왜이렇게"), ("진짜 고마어", " 형", "고마워"), ("나 dkssud", "", "안녕"), ("i want teh", " book", "the"),
                                       ("고쳐자긴", "하네요", "고쳐지긴하네요"), ("고쳐자긴하네요", "", "고쳐지긴하네요"), ("실ㅎ", "어", "싫어"), ("나 실ㅎ어", "", "싫어")] {
            let (best, others) = fix(before, after)
            XCTAssertTrue(best == right || others.contains(right), "\(before)|\(after) → \(best ?? "nil") \(others)")
        }
        XCTAssertEqual(fix("이거 더비씨진", "것같디 어떡해").0, "더비싸진것같다")
        XCTAssertEqual(fix("고쳐자긴하네요", "").0, "고쳐지긴하네요")
        XCTAssertEqual(fix("실ㅎ어", "").0, "싫어")
        for (before, after) in [("진짜 고마", "워 형"), ("새해", " 복 많이"), ("오늘 뭐", "해 지금"), ("내일 만나자", ""), ("나는 학교", "에 갔다")] {
            XCTAssertNil(fix(before, after).0, "멀쩡한 말: \(before)|\(after)")
        }
        XCTAssertNil(CaretFix.find(before: "집에 갔다.", after: ""))
        XCTAssertNil(CaretFix.find(before: "집에 ", after: ""))
        let word = CaretFix.find(before: "어제 \"머", after: "해\" 라고")
        XCTAssertEqual(word?.core, "머해"); XCTAssertEqual(word?.head, "\""); XCTAssertEqual(word?.tail, "\"")
    }

    /// 설정의 "위 여유" 를 바꾸면 키보드 높이와 막대 자리가 그만큼 바뀐다
    func testTopPad() throws {
        let defaults = try XCTUnwrap(LanguagePreferences.defaults)
        defer { defaults.removeObject(forKey: "kbTopPad") }
        func look(_ pad: Double?) throws -> (top: CGFloat, height: CGFloat) {
            if let pad { defaults.set(pad, forKey: "kbTopPad") } else { defaults.removeObject(forKey: "kbTopPad") }
            let keyboard = KeyboardViewController()
            keyboard.testProxy = ShyField("")
            let window = UIWindow(frame: CGRect(x: 0, y: 300, width: 402, height: 246))
            window.rootViewController = keyboard
            window.makeKeyAndVisible()
            keyboard.view.layoutIfNeeded()
            let face = try XCTUnwrap(keyboard.view.allSubviewsForShots.compactMap { $0 as? UIButton }.first { $0.accessibilityLabel == "번역" })
            let height = try XCTUnwrap(keyboard.view.constraints.first { $0.firstItem === keyboard.view && $0.firstAttribute == .height && $0.secondItem == nil && $0.priority.rawValue == 999 })
            return (face.convert(face.bounds, to: keyboard.view).minY, height.constant)
        }
        let none = try look(0), usual = try look(nil), most = try look(8)
        XCTAssertEqual(usual.top - none.top, 5, accuracy: 0.6)
        XCTAssertEqual(most.top - none.top, 8, accuracy: 0.6)
        XCTAssertEqual(usual.height - none.height, 5, accuracy: 0.1)
        XCTAssertEqual(most.height - none.height, 8, accuracy: 0.1)
    }

    /// 키캡 사진: 키마다 자기 자리만 보이고, 바탕은 그대로, 글자 색과 어둡기가 먹는다
    func testKeyPhoto() throws {
        let whole = KeyPhoto.part(of: CGRect(x: 0, y: 0, width: 200, height: 100), in: CGRect(x: 0, y: 0, width: 200, height: 100), image: CGSize(width: 400, height: 400))
        XCTAssertEqual(whole, CGRect(x: 0, y: 0.25, width: 1, height: 0.5))
        XCTAssertEqual(KeyPhoto.hex(KeyTheme.color(0x12AB9F)), 0x12AB9F)
        let defaults = try XCTUnwrap(LanguagePreferences.defaults)
        KeyPhoto.testImage = UIGraphicsImageRenderer(size: CGSize(width: 389, height: 204)).image { c in
            // 왼쪽 빨강, 오른쪽 파랑, 가운데 노란 동그라미
            UIColor.red.setFill(); c.fill(CGRect(x: 0, y: 0, width: 195, height: 204))
            UIColor.blue.setFill(); c.fill(CGRect(x: 195, y: 0, width: 194, height: 204))
            UIColor.yellow.setFill(); c.cgContext.fillEllipse(in: CGRect(x: 120, y: 27, width: 150, height: 150))
        }
        defer {
            KeyPhoto.testImage = nil
            [KeyPhoto.dimKey, KeyPhoto.textKey].forEach { defaults.removeObject(forKey: $0) }
        }
        func look(_ name: String, numbers: Bool = false) throws -> (UIImage, KeyboardViewController) {
            let keyboard = KeyboardViewController()
            keyboard.testProxy = ShyField("")
            let window = UIWindow(frame: CGRect(x: 0, y: 300, width: 402, height: 251))
            window.backgroundColor = .white
            window.rootViewController = keyboard
            window.makeKeyAndVisible()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            if numbers {
                let key = try XCTUnwrap(keyboard.view.allSubviewsForShots.compactMap { $0 as? UIButton }.first { $0.accessibilityLabel == "123" })
                key.sendActions(for: .touchDown); key.sendActions(for: .touchUpInside)
                RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            }
            keyboard.view.layoutIfNeeded()
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            if let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] {
                try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                try image.pngData()!.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
            }
            return (image, keyboard)
        }
        func pixel(_ image: UIImage, _ p: CGPoint) -> [Int] {
            var px = [UInt8](repeating: 0, count: 4)
            let c = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            let cg = image.cgImage!
            c.draw(cg, in: CGRect(x: -p.x * 2, y: p.y * 2 - CGFloat(cg.height) + 1, width: CGFloat(cg.width), height: CGFloat(cg.height)))
            return px.prefix(3).map(Int.init)
        }
        /// 키의 오른쪽 아래 (글자가 없는 자리)
        func corner(_ keyboard: KeyboardViewController, _ name: String) throws -> CGPoint {
            let key = try XCTUnwrap(keyboard.view.allSubviewsForShots.compactMap { $0 as? UIButton }.first { $0.accessibilityLabel == name }, name)
            let f = key.convert(key.bounds, to: nil)
            return CGPoint(x: f.maxX - 6, y: f.maxY - 5)
        }
        defaults.set(0.0, forKey: KeyPhoto.dimKey)
        let (bright, keyboard) = try look("23-photo")
        let left = try corner(keyboard, "a"), right = try corner(keyboard, "return")
        let red = pixel(bright, left), blue = pixel(bright, right)
        print("=====EVAL PHOTO red=\(red) blue=\(blue)")
        XCTAssertGreaterThan(red[0], 200); XCTAssertLessThan(red[2], 60)
        XCTAssertGreaterThan(blue[2], 200); XCTAssertLessThan(blue[0], 60)
        // 키 사이와 막대는 사진이 안 보인다
        let gap = pixel(bright, CGPoint(x: left.x + 9, y: left.y))
        XCTAssertLessThan((gap.max() ?? 0) - (gap.min() ?? 0), 30, "틈은 바탕색 \(gap)")
        defaults.set(0.5, forKey: KeyPhoto.dimKey)
        KeyPhoto.textHex = 0xFFE000
        let (dark, _) = try look("24-photo-dim")
        XCTAssertLessThan(pixel(dark, left)[0], red[0] - 70, "어둡게")
        _ = try look("25-photo-numbers", numbers: true)
        KeyPhoto.testImage = nil
        KeyPhoto.textHex = 0xE0218A
        _ = try look("26-text-color")
    }

    /// 사진 자르기: 처음엔 틀이 꽉 차고, 옮긴 자리 그대로 잘린다
    func testKeyPhotoCrop() throws {
        let source = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 900), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).image { c in
            for (i, color) in [UIColor.red, .green, .blue].enumerated() { color.setFill(); c.fill(CGRect(x: 0, y: CGFloat(i) * 300, width: 600, height: 300)) }
        }
        let size = CGSize(width: 378, height: 189), box = TLCropBox()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = UIHostingController(rootView: TLCropScroll(image: source, size: size, box: box).frame(width: size.width, height: size.height))
        window.makeKeyAndVisible()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        func color(_ image: UIImage) -> [Int] {
            var px = [UInt8](repeating: 0, count: 4)
            let c = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.draw(image.cgImage!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return px.prefix(3).map(Int.init)
        }
        let middle = try XCTUnwrap(box.crop(source))
        XCTAssertEqual(middle.size.width / middle.size.height, 2, accuracy: 0.02)
        XCTAssertGreaterThan(color(middle)[1], 200, "가운데는 초록")
        box.scroll?.contentOffset = .zero
        XCTAssertGreaterThan(color(try XCTUnwrap(box.crop(source)))[0], 200, "맨 위는 빨강")
        func shot(_ name: String, _ view: some View) throws {
            window.rootViewController = UIHostingController(rootView: view)
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            try image.pngData()!.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        let aspect = KeyPhoto.aspect(KeyShape())
        XCTAssertEqual(aspect, 1.9, accuracy: 0.05)
        try shot("27-crop", TLKeyPhotoCrop(image: source, aspect: aspect) { _ in })
        KeyPhoto.testImage = middle
        defer { KeyPhoto.testImage = nil }
        try shot("28-photo-settings", Form { TLKeyPhotoSection(aspect: aspect) })
    }

    /// 피부색 입히기와, 목록의 이모지를 기계가 다 그릴 수 있는지
    func testEmojiList() {
        XCTAssertEqual(Emoji(text: "👍", tones: true).toned(3), "👍🏽")
        XCTAssertEqual(Emoji(text: "✌️", tones: true).toned(1), "✌🏻")
        XCTAssertEqual(Emoji(text: "👩‍❤️‍👨", tones: true).toned(5), "👩🏿‍❤️‍👨🏿")
        XCTAssertEqual(Emoji(text: "🧑‍🤝‍🧑", tones: true).toned(2), "🧑🏼‍🤝‍🧑🏼")
        XCTAssertEqual(Emoji(text: "😀", tones: false).toned(3), "😀")
        let all = Emoji.groups.flatMap(\.emojis)
        XCTAssertGreaterThan(all.count, 1800)
        XCTAssertTrue(all.allSatisfy { $0.text.count == 1 }, "한 칸에 이모지 하나")
        let missing = all.filter { !Emoji.drawable($0.text) }.map(\.text), toneless = all.filter { $0.tones && !Emoji.drawable($0.toned(1)) }.map(\.text)
        print("=====EVAL EMOJI \(all.count) missing=\(missing) toneless=\(toneless)")
        XCTAssertLessThan(missing.count, 10)
        XCTAssertLessThan(toneless.count, 20)
    }

    /// 숫자 자판에서만 이모지 키가 보이고, 누르면 같은 높이에 이모지 판이 뜬다
    func testEmojiPane() throws {
        let suite = "emoji-test"
        UserDefaults().removePersistentDomain(forName: suite)
        EmojiStore.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { EmojiStore.defaults = .standard }
        EmojiStore.note("🐺")
        let field = ShyField("안녕", from: 2)
        let keyboard = KeyboardViewController()
        keyboard.testProxy = field
        let window = UIWindow(frame: CGRect(x: 0, y: 300, width: 402, height: 246))
        window.rootViewController = keyboard
        window.makeKeyAndVisible()
        func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        func key(_ label: String) -> UIButton? {
            keyboard.view.allSubviewsForShots.compactMap { $0 as? UIButton }.first { $0.accessibilityLabel == label }
        }
        func press(_ label: String) throws {
            let button = try XCTUnwrap(key(label), label)
            button.sendActions(for: .touchDown)
            button.sendActions(for: .touchUpInside)
            wait(0.3)
        }
        func shot(_ name: String) throws {
            guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
            keyboard.view.layoutIfNeeded()
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { window.layer.render(in: $0.cgContext) }
            try image.pngData()!.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        wait(0.3)
        XCTAssertNil(key("이모지"), "글자 자판엔 없다")
        try press("123")
        try shot("19-numbers-emoji")
        let height = keyboard.view.bounds.height
        try press("이모지")
        XCTAssertEqual(keyboard.view.bounds.height, height, "높이는 그대로")
        let pane = try XCTUnwrap(keyboard.view.subviews.compactMap { $0 as? EmojiPane }.first)
        let grid = try XCTUnwrap(pane.subviews.compactMap { $0 as? UICollectionView }.first)
        try shot("20-emoji")
        pane.collectionView(grid, didSelectItemAt: IndexPath(item: 0, section: 0))
        pane.collectionView(grid, didSelectItemAt: IndexPath(item: 0, section: 1))
        XCTAssertEqual(field.full, "안녕🐺😀", "맨 앞은 최근에 쓴 것")
        XCTAssertEqual(EmojiStore.recent, ["😀", "🐺"], "방금 쓴 것부터")
        try press("이모지 지우기")
        XCTAssertEqual(field.full, "안녕🐺")
        // 꾹 누르면 피부색, 다음부터 그 색
        let hand = try XCTUnwrap(Emoji.groups[0].emojis.firstIndex { $0.text == "👋" })
        let path = IndexPath(item: hand, section: 1)
        grid.scrollToItem(at: path, at: .centeredHorizontally, animated: false)
        wait(0.3)
        pane.showTones(at: path)
        try shot("21-emoji-tones")
        try XCTUnwrap(key("피부색 2")).sendActions(for: .touchUpInside)
        wait(0.3)
        XCTAssertEqual(field.full, "안녕🐺👋🏼")
        pane.collectionView(grid, didSelectItemAt: path)
        XCTAssertEqual(field.full, "안녕🐺👋🏼👋🏼")
        // 검색: 글자는 검색칸으로 가고, 고른 이모지만 앱에 들어간다
        try press("이모지 검색")
        wait(0.3)
        let search = try XCTUnwrap(keyboard.view.subviews.compactMap { $0 as? EmojiSearchView }.first)
        window.frame.size.height = 246 + EmojiSearchView.height
        for c in "smreo" { try press(String(c)) } // 늑대
        XCTAssertEqual(search.results.map(\.text), ["🐺"])
        try shot("22-emoji-search")
        let found = try XCTUnwrap(search.subviews.compactMap { $0 as? UICollectionView }.first)
        search.collectionView(found, didSelectItemAt: IndexPath(item: 0, section: 0))
        try press("return")
        XCTAssertEqual(field.full, "안녕🐺👋🏼👋🏼🐺")
        window.frame.size.height = 246
        try press("이모지 검색 닫기")
        XCTAssertNotNil(keyboard.view.subviews.first { $0 is EmojiPane }, "취소하면 이모지 판으로")
        try press("글자 자판")
        XCTAssertNil(keyboard.view.subviews.first { $0 is EmojiPane })
        XCTAssertNil(key("이모지"))
        XCTAssertNotNil(key("switch language")?.configuration?.attributedTitle, "글자 자판에선 다시 언어 키")
        for c in "dk" { try press(String(c)) }
        XCTAssertEqual(field.full, "안녕🐺👋🏼👋🏼🐺아", "글자는 다시 앱으로")
    }

    /// 종류 탭에 쓸 만한 공개 SF 심볼이 있는지 적어 둔다
    func testSymbolNames() {
        let root = ProcessInfo.processInfo.environment["SIMULATOR_ROOT"] ?? ""
        for bundle in ["CoreGlyphs", "CoreGlyphsPrivate"] {
            let path = "\(root)/System/Library/CoreServices/\(bundle).bundle/name_availability.plist"
            let names = ((NSDictionary(contentsOfFile: path)?["symbols"] as? NSDictionary)?.allKeys as? [String] ?? []).sorted()
            let near = names.filter { n in ["dog", "apple", "emoji", "fruit", "smil", "grin", "paw", "car.side", "soccer"].contains { n.contains($0) } && !n.contains("applewatch") }
            print("=====EVAL SYMBOLS \(bundle) \(names.count) \(near.map { UIImage(systemName: $0) == nil ? "(" + $0 + ")" : $0 }.joined(separator: " "))")
        }
    }

    func testEmojiSearch() {
        func find(_ q: String) -> [String] { EmojiNames.find(q).map(\.text) }
        for (q, emoji) in [("웃음", "😂"), ("고양이", "🐱"), ("고야", "🐱"), ("하트", "❤️"), ("따봉", "👍"), ("ㅎㅎ", "😂"), ("ねこ", "🐱"), ("ねk", "🐱"), ("いぬ", "🐶"),
                           ("猫", "🐱"), ("わらう", "😂"), ("cat", "🐱"), ("Love", "❤️"), ("생일", "🎂"), ("한국", "🇰🇷"), ("새해", "🎊"), ("졸려", "😪")] {
            let found = find(q)
            print("=====EVAL FIND \(q) → \(found.prefix(12).joined())")
            XCTAssertTrue(found.contains(emoji), "\(q) → \(emoji)")
        }
        XCTAssertEqual(find("뷁뷁뷁"), [])
        XCTAssertEqual(find(""), [])
    }

    /// 스페이스에서 저절로 고칠 때: 멀쩡한 말을 망치지 않는다 (고쳐지긴하네요 → 고쳐자긴하네요 로 바꾸고 있었다)
    func testGoodWordsStay() throws {
        for word in ["고쳐지긴하네요", "고쳐지긴했어", "고쳐지기는하네", "없어지긴하지", "이뻐지긴했네", "느려지긴하네", "고쳐지던데", "배고프긴해",
                     "좋아지긴했네", "알려주긴했는데", "먹어보긴했어", "고쳐질까요", "물어봐야겠다"] {
            let keys = try XCTUnwrap(KoreanSentenceFix.keys(of: word))
            XCTAssertNil(KoreanSentenceFix.fix(keys: keys, model: heuristic.korean), word)
        }
    }

    private func read(_ field: ShyField) -> FieldReader.Found? {
        var out: FieldReader.Found?
        let done = expectation(description: "읽기")
        Task { @MainActor in out = await FieldReader(proxy: field).read(); done.fulfill() }
        wait(for: [done], timeout: 10)
        return out
    }

    /// 긴 글·여러 문단·이모지·잘려 오는 선택도 전부 읽는다
    func testReadsEverything() {
        func sentence(_ n: Int) -> String { (1...12).map { "가나\(n * 100 + $0)" }.joined(separator: " ") }
        let long = (1...6).map { "문단 \($0) 입니다 😀 " + sentence($0) }.joined(separator: "\n\n")
        for at in [0, 50, long.count] {
            let field = ShyField(long, from: at)
            let found = read(field)
            XCTAssertEqual(found?.text, long, "커서 \(at)")
            XCTAssertEqual(field.start, at, "커서는 제자리로")
        }
        for (from, to) in [(0, long.count), (5, 200), (70, 260), (3, 90)] {
            let field = ShyField(long, from: from, to: to)
            XCTAssertEqual(read(field)?.text, String(Array(long)[from..<to]), "고른 글 \(from)~\(to)")
            XCTAssertEqual(field.start, to, "커서는 고른 글 끝에")
        }
        // 같은 말이 되풀이돼도 커서 자리는 안다
        let same = String(repeating: "하하 호호\n", count: 20), field = ShyField(same, from: 50)
        XCTAssertEqual(read(field)?.text, same)
        XCTAssertEqual(field.start, 50)
        XCTAssertEqual(read(ShyField("짧은 글"))?.text, "짧은 글")
    }

    /// 실제 키보드: 어절 가운데 커서 → 연필 → 바뀌고, 막대의 원래 글을 누르면 되돌아온다
    func testButton() throws {
        let field = ShyField("이거 더비씨진것같디 어떡해", from: 6)
        let keyboard = KeyboardViewController()
        keyboard.testProxy = field
        let window = UIWindow(frame: CGRect(x: 0, y: 300, width: 402, height: 255))
        window.rootViewController = keyboard
        window.makeKeyAndVisible()
        func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        func shot(_ name: String) throws {
            guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
            keyboard.view.layoutIfNeeded()
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { window.layer.render(in: $0.cgContext) }
            try image.pngData()!.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        func press(_ title: String) throws {
            let button = try XCTUnwrap(keyboard.view.allSubviewsForShots.compactMap { $0 as? UIButton }
                .first { $0.configuration?.attributedTitle.map { String($0.characters) } == title }, title)
            button.sendActions(for: .touchUpInside)
            wait(0.8)
        }
        wait(0.3)
        keyboard.selectionDidChange(nil)
        let pencil = try XCTUnwrap(keyboard.view.allSubviewsForShots.compactMap { $0 as? UIButton }.first { $0.accessibilityLabel == "어절 고치기" })
        XCTAssertFalse(pencil.isHidden, "커서가 어절에 있으면 연필이 보인다")
        try shot("16-pencil")
        // 번역 버튼은 캐릭터 사진, 막대 위 여유는 조금만
        let face = try XCTUnwrap(keyboard.view.allSubviewsForShots.compactMap { $0 as? UIButton }.first { $0.accessibilityLabel == "번역" })
        XCTAssertLessThan(face.convert(face.bounds, to: keyboard.view).minY, 8, "막대 위에 빈 높이가 크지 않다")
        let logo = face.configuration?.image?.pngData()
        KeyboardViewController.testAvatar = UIGraphicsImageRenderer(size: CGSize(width: 96, height: 96)).image { c in
            UIColor.systemPink.setFill()
            c.fill(CGRect(x: 0, y: 0, width: 96, height: 96))
        }
        defer { KeyboardViewController.testAvatar = nil }
        keyboard.viewWillAppear(false)
        wait(0.3)
        XCTAssertNotNil(logo)
        XCTAssertNotEqual(face.configuration?.image?.pngData(), logo, "캐릭터 사진으로 바뀐다")
        try shot("18-avatar")
        keyboard.selectionDidChange(nil)
        pencil.sendActions(for: .touchUpInside)
        wait(0.8)
        XCTAssertTrue(pencil.isHidden, "고친 뒤엔 후보에 자리를 내준다")
        XCTAssertEqual(field.full, "이거 더비싸진것같다 어떡해")
        XCTAssertEqual(field.start, 10)
        try shot("14-caretfix")
        try press("“더비씨진것같디”")
        XCTAssertEqual(field.full, "이거 더비씨진것같디 어떡해")
        // 더 고치고 싶으면 "AI로": 처음 친 글과 앞뒤 글을 보내고, 답으로 그 어절만 바꾼다
        var asked: (marked: String, rejected: String?)?
        keyboard.testAI = { asked = ($0, $1); return "더비싸진거같아" }
        try press("더비싸진것같다")
        XCTAssertEqual(field.full, "이거 더비싸진것같다 어떡해")
        try press("AI로")
        XCTAssertEqual(asked?.marked, "이거 ⟦더비씨진것같디⟧ 어떡해")
        XCTAssertEqual(asked?.rejected, "더비싸진것같다")
        XCTAssertEqual(field.full, "이거 더비싸진거같아 어떡해")
        try shot("17-ai")
        try press("“더비씨진것같디”")
        XCTAssertEqual(field.full, "이거 더비씨진것같디 어떡해", "AI 로 고친 뒤에도 원래 글로")
    }
}
