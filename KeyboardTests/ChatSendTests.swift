import SeamtypeCore
import UIKit
import XCTest

/// 라인처럼 보낸 뒤에도 옛 글을 알려 주는 입력칸: 우리가 쓰면 잠깐은 iOS 의 짐작 (옛 글 + 쓴 글) 을, 조금 뒤에 진짜 글을 준다.
private final class LineField: NSObject, UITextDocumentProxy {
    var real = "", shown = "", lag = 0.08
    var notify: () -> Void = {}
    private var writes = 0

    private func wrote() {
        writes += 1
        let n = writes
        DispatchQueue.main.asyncAfter(deadline: .now() + lag) { [self] in
            guard n == writes else { return }
            shown = real
            notify()
        }
    }
    func insertText(_ text: String) { real += text; shown += text; wrote() }
    func deleteBackward() {
        if !real.isEmpty { real.removeLast() }
        if !shown.isEmpty { shown.removeLast() }
        wrote()
    }
    /// 보내기: 칸은 비지만 키보드가 보는 글은 그대로다
    func send(notifies: Bool) {
        writes += 1
        real = ""
        if notifies { notify() }
    }
    var documentContextBeforeInput: String? { shown }
    var documentContextAfterInput: String? { nil }
    var selectedText: String? { nil }
    var documentInputMode: UITextInputMode? { nil }
    let documentIdentifier = UUID()
    var hasText: Bool { !shown.isEmpty }
    func adjustTextPosition(byCharacterOffset offset: Int) {}
    func setMarkedText(_ markedText: String, selectedRange: NSRange) {}
    func unmarkText() {}
}

/// 채팅: 보낸 메시지의 끝 글자가 다음 메시지 앞에 딸려 오지 않고, 그냥 쉬었다 쳐도 글자가 갈라지지 않는다.
@MainActor
final class ChatSendTests: XCTestCase {
    /// 앱처럼 일본어 사전도 쓴다 (테스트 번들엔 없어서, 빌드가 받아 둔 것을 가리킨다)
    override class func setUp() {
        super.setUp()
        useJapaneseDictionary()
    }

    /// 변환기는 처음 뜬 키보드가 한 번만 만든다: 키보드를 띄우는 테스트는 모두 먼저 불러야 한다
    nonisolated static func useJapaneseDictionary() {
        Resources.directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/SourcePackages/checkouts/AzooKeyKanaKanjiConverter/Sources/KanaKanjiConverterModuleWithDefaultDictionary/azooKey_dictionary_storage")
    }

    private func wait(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    /// `first` 를 치고, (보내고), 마지막 글자에서 `gap` 초 뒤에 `next` 를 친 칸의 글. 대문자는 시프트를 누른다.
    private func chat(_ first: String, _ next: String, gap: Double, send: Bool, notifies: Bool = false, lag: Double = 0.08, speed: Double = 0.1, stall: Double = 0) -> String {
        let field = LineField(), keyboard = KeyboardViewController()
        field.lag = lag
        keyboard.testProxy = field
        field.notify = { [weak keyboard] in keyboard?.textDidChange(nil) }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 247))
        window.rootViewController = keyboard
        window.makeKeyAndVisible()
        keyboard.view.layoutIfNeeded()
        wait(0.3)
        func type(_ keys: String) {
            for (i, c) in keys.enumerated() {
                if i > 0 { wait(speed) }
                if c.isUppercase { keyboard.tap("⇧") }
                keyboard.tap(c == " " ? "space" : c.lowercased())
                if stall > 0 { Thread.sleep(forTimeInterval: stall) } // 화면이 버벅인다: 알림이 밀린다
            }
        }
        type(first)
        wait(gap * 0.7)
        // 느린 시뮬레이터에선 치던 중의 확인이 안 끝난 채일 수 있다: 보내는 사람은 글이 다 써진 걸 보고 누른다
        for _ in 0..<20 where send && keyboard.isChecking { wait(0.02) }
        if send { field.send(notifies: notifies) }
        wait(gap * 0.3)
        type(next)
        wait(0.7)
        window.isHidden = true
        window.rootViewController = nil
        return field.real
    }

    func testSentWordDoesNotComeBack() {
        for gap in [0.34, 0.45, 0.7] {
            for notifies in [false, true] {
                XCTAssertEqual(chat("dho", "sk", gap: gap, send: true, notifies: notifies), "나", "한 단어, \(gap)초, 알림 \(notifies)")
                XCTAssertEqual(chat("dj dho", "sk", gap: gap, send: true, notifies: notifies), "나", "두 단어, \(gap)초, 알림 \(notifies)")
            }
        }
        XCTAssertEqual(chat("dj dho", "sk", gap: 0.2, send: true), "나", "아주 빠르게")
        XCTAssertEqual(chat("dho", "sksms", gap: 0.4, send: true, speed: 0.05), "나는", "보내고 아주 빠르게 이어 치기")
        XCTAssertEqual(chat("dho", "sksms", gap: 0.4, send: true, lag: 0.15, speed: 0.05), "나는", "느린 앱")
        XCTAssertEqual(chat("dj dho", "sk", gap: 0.4, send: true, stall: 0.3), "나", "버벅일 때")
        XCTAssertEqual(chat("zz", "zz", gap: 0.4, send: true), "ㅋㅋ")
    }

    /// 일본어 앞부분만 쳐도 끝까지 이은 말이 추천에 뜨고, 누르면 그 말만 들어간다
    func testJapaneseCompletion() throws {
        let field = LineField(), keyboard = KeyboardViewController()
        keyboard.testProxy = field
        XCTAssertNotNil(Resources.japaneseDictionary, "일본어 사전")
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 247))
        window.rootViewController = keyboard
        window.makeKeyAndVisible()
        wait(0.3)
        for c in "arigatougoza" { keyboard.tap(String(c)); wait(0.05) }
        wait(1)
        // 사전을 처음 읽느라 기계가 멈추면 마지막 글자가 아직 확인 중이다 (30초까지 기다린다)
        let typed = Date()
        while field.real != "ありがとうござ" || keyboard.isChecking, Date().timeIntervalSince(typed) < 30 { wait(0.2) }
        XCTAssertEqual(field.real, "ありがとうござ")
        // 막대는 친 뒤 잠깐 쉬면 만들어진다. CI 기계가 느리면 1초로 모자라서 뜰 때까지 (30초까지) 기다린다
        let start = Date()
        while !keyboard.testState.contains("ありがとうございます"), Date().timeIntervalSince(start) < 30 { wait(0.2) }
        print(String(format: "=====EVAL JABAR %.1fs %@", Date().timeIntervalSince(start), keyboard.testState))
        let titles = keyboard.view.allSubviewsForShots.compactMap { $0 as? UIButton }.map { b in
            (b, b.configuration?.attributedTitle.map { String($0.characters) } ?? b.configuration?.title ?? b.currentTitle ?? "")
        }
        let button = try XCTUnwrap(titles.first { $0.1 == "ありがとうございます" }?.0, "추천: \(titles.map(\.1).filter { $0.count > 1 }) \(keyboard.testState)")
        button.sendActions(for: .touchDown)
        button.sendActions(for: .touchUpInside)
        wait(0.3)
        XCTAssertEqual(field.real, "ありがとうございます")
    }

    /// 새해 (= togo = とご) 를 실제 키보드에 일본어 사전까지 붙여 쳐도 한자로 바뀌지 않는다
    func testNewYearStaysKorean() {
        for (first, next, right) in [("togo", " qhr aksgdl", "새해 복 많이"), ("togo", "qhr aksgdl", "새해복 많이"),
                                     ("dkssud togo", " qhr", "안녕 새해 복")] {
            let out = chat(first, next, gap: 0.2, send: false)
            print("=====EVAL NEWYEAR \(first)\(next) → \(out)")
            XCTAssertEqual(out, right)
        }
    }

    func testPauseKeepsWordTogether() {
        for gap in [0.2, 0.4, 0.7] {
            XCTAssertEqual(chat("go", "Tek", gap: gap, send: false), "했다", "\(gap)초 쉬고")
            XCTAssertEqual(chat("dj go", "Tek", gap: gap, send: false), "어 했다", "\(gap)초 쉬고")
        }
        XCTAssertEqual(chat("go", "Tek", gap: 0.2, send: false, stall: 0.6), "했다", "버벅일 때")
        XCTAssertEqual(chat("dj go", "Tek", gap: 0.2, send: false, stall: 0.6), "어 했다", "버벅일 때")
        XCTAssertEqual(chat("dkssud", "g dj", gap: 0.7, send: false, speed: 0.05), "안녕ㅎ 어", "쉬고 한 글자 치고 바로 띄어쓰기")
        XCTAssertEqual(chat("go", "Tek dj", gap: 0.4, send: false, lag: 0.15, speed: 0.05), "했다 어", "느린 앱")
    }
}
