import SeamtypeCore
import UIKit

/// SeamtypeCore's `TextClient` on top of iOS's `UITextDocumentProxy`.
///
/// The word being composed goes in as ordinary text, not marked text: web forms drop marked
/// text when the focus moves to the next field (a name typed in Safari vanished), and the
/// keyboard only hears about it afterwards. Each change deletes the end of the word that
/// differs and types the new end, like the system's Korean keyboard does.
///
/// A keyboard extension can't address the document by absolute position, so ranges are
/// measured in the text before the cursor that the proxy shares (UTF-16, like NSString).
/// InputSession only ever replaces ranges that end at the cursor (the digits before a phrase,
/// the word committed just before), and those are deleted back from the cursor.
/// ponytail: a range that doesn't end at the cursor is treated as if it did; move the cursor
/// with adjustTextPosition if the session ever starts using one.
@MainActor
final class ProxyClient: TextClient {
    let proxy: UITextDocumentProxy
    /// The word being composed, already in the document before the cursor.
    private(set) var marked = ""
    /// 앱이 글을 바꿔 치던 단어가 화면에서 사라졌다: 화면은 건드리지 않고 "치던 단어" 만 잊는다
    func forgetMarked() {
        if !marked.isEmpty { TraceLog.write("forget marked [\(marked)]") }
        marked = ""
    }

    /// 치던 단어와 합치지 않고 화면에만 넣는다 (KeyboardViewController 의 "보낸 메시지 끝" 확인 중)
    func showPending(_ old: String, _ new: String) { rewrite(old, new) }

    /// 화면은 그대로 두고 머릿속에서 다시 친 다음, 달라진 끝부분만 한 번에 화면에 쓴다.
    /// `screen`: 지금 커서 앞에 있는 글, `base` + `word`: 다시 치기 전의 글과 그중 치던 단어.
    func replay(screen: String, base: String, word: String, _ type: () -> Void) {
        virtual = base + word
        marked = word
        type()
        let result = virtual ?? ""
        virtual = nil
        rewrite(screen, result)
        trusted = true // 앱이 아직 못 따라왔을 수 있어 다음 쓰기는 다시 읽지 않는다
    }
    private var virtual: String?

    private func rewrite(_ old: String, _ new: String) {
        let same = zip(old, new).prefix { $0 == $1 }.count
        for _ in 0..<(old.count - same) { deleteOne() }
        if same < new.count { insert(String(new.dropFirst(same))) }
    }

    private var trusted = false

    /// `word` 뒤에 `probe` 를 따로 넣은 뒤 앱이 알려 준 글 `now` 로 본, 앞 단어가 사라졌는지. nil: 아직 모른다
    /// (넣기 전 글 `old` 그대로다). `settled`: 앱이 따라올 만큼 기다렸다.
    nonisolated static func wordGone(_ word: String, probe: String, old: String?, now: String?, settled: Bool) -> Bool? {
        guard let now, now.hasSuffix(probe) else { return nil }
        if now.hasSuffix(word + probe), now != old { return false }
        return now == old && !settled ? nil : true
    }

    /// 그냥 이어 친 (합친) 뒤: 단어 앞에 있던 글 `prefix` 가 없어지고 단어만 남았으면 보낸 것이다
    nonisolated static func prefixGone(_ prefix: String, word: String, now: String?) -> Bool? {
        guard !prefix.isEmpty, !word.isEmpty, let now, now.hasSuffix(word) else { return nil }
        return !now.hasSuffix(prefix.suffix(2) + word)
    }

    init(proxy: UITextDocumentProxy) { self.proxy = proxy }

    /// translate-kemo: 패널의 요청 칸에 쓰는 동안엔 글자가 앱 대신 여기로 간다
    weak var sink: PanelSink?

    /// Field diagnostics (1.0.17): time spent waiting on the host app over XPC (context reads,
    /// inserts, deletes) and how many such calls, per key. The controller resets these before a
    /// key and logs a SLOW line when the key stalls, to tell host round-trips from engine compute.
    /// ponytail: remove once the lag source is pinned.
    static var xpcTime: Double = 0
    static var xpcCalls = 0
    /// Times one host round-trip into the per-key totals (also used by the controller's own
    /// passToApp, so a key the session passes straight through is counted the same way).
    @inline(__always) static func timed<T>(_ body: () -> T) -> T {
        let t = CACurrentMediaTime()
        defer { xpcTime += CACurrentMediaTime() - t; xpcCalls += 1 }
        return body()
    }
    @inline(__always) private func xpc<T>(_ body: () -> T) -> T { Self.timed(body) }
    /// 채팅 앱이 보내고 칸을 비우면 iOS 는 앞 글을 "" 가 아니라 nil 로 준다: 글이 하나도 없으면 "" 로 본다
    /// (nil 이면 치던 단어가 아직 있는 줄 알고 이어 써서, 보낸 글이 다음 입력에 남았다).
    /// 단, 방금 글을 넣은 직후엔 아니다: 빈 칸에 첫 글자를 넣은 바로 뒤엔 앱이 아직 못 따라와 nil·글 없음으로
    /// 답할 때가 있어서, 그걸 "칸이 비었다" 로 보면 치던 글자가 확정돼 자모가 갈라졌다 (ㅇㅏㄴ).
    private func contextBefore() -> String? {
        if let virtual { return virtual }
        if let sink { return sink.text }
        return xpc {
            if let before = proxy.documentContextBeforeInput { return before }
            return !proxy.hasText && CACurrentMediaTime() - lastWriteAt > 0.6 ? "" : nil
        }
    }
    /// 마지막으로 글을 넣거나 지운 때
    private(set) var lastWriteAt: CFTimeInterval = 0
    private func selected() -> String? { if sink != nil || virtual != nil { return nil }; return xpc { proxy.selectedText } }
    private func insert(_ text: String) { if virtual != nil { virtual? += text; return }; if let sink { sink.text += text; return }; lastWriteAt = CACurrentMediaTime(); xpc { proxy.insertText(text) } }
    private func deleteOne() { if virtual != nil { if virtual?.isEmpty == false { virtual?.removeLast() }; return }; if let sink { if !sink.text.isEmpty { sink.text.removeLast() }; return }; lastWriteAt = CACurrentMediaTime(); xpc { proxy.deleteBackward() } }

    /// Committed text before the cursor.
    private var committed: String {
        let before = contextBefore() ?? ""
        return !marked.isEmpty && before.hasSuffix(marked) ? String(before.dropLast(marked.count)) : before
    }

    /// The proxy's view of the text before the cursor, for the trace.
    private var context: String { "ctx=[\(proxy.documentContextBeforeInput ?? "nil")] marked=[\(marked)]" }

    func setMarkedText(_ text: String) {
        TraceLog.write("setMarked [\(text)] \(context)")
        replaceMarked(with: text, typingOn: true)
        marked = text
    }

    func setMarkedText(_ text: String, replacing range: NSRange) {
        TraceLog.write("setMarked [\(text)] replacing \(range) \(context)")
        deleteBack(range)
        setMarkedText(text)
    }

    func insertText(_ text: String, replacing range: NSRange?) {
        TraceLog.write("insert [\(text)] replacing \(range.map { "\($0)" } ?? "nil") \(context)")
        defer { TraceLog.write("  after \(context)") }
        if let range {
            deleteBack(range)
            insert(text)
        } else {
            replaceMarked(with: text) // the word turns into the committed text
        }
    }

    /// The proxy's text before the cursor ends where a selection starts; its length matters to
    /// the session, which leaves words alone (cycle, fixes) while text is selected.
    func selectedRange() -> NSRange {
        NSRange(location: (committed as NSString).length + (marked as NSString).length,
                length: ((selected() ?? "") as NSString).length)
    }

    func markedRange() -> NSRange {
        marked.isEmpty ? NSRange(location: NSNotFound, length: 0)
            : NSRange(location: (committed as NSString).length, length: (marked as NSString).length)
    }

    func text(in range: NSRange) -> String? {
        let all = (committed + marked) as NSString
        guard range.location >= 0, range.location <= all.length,
              range.length >= 0, range.length <= all.length - range.location else { return nil }
        return all.substring(with: range)
    }

    /// After the app says the text or selection changed: whether the word being composed is
    /// no longer right before the cursor (the user moved it, an undo, autofill). Then it's
    /// forgotten as typed, so the session can start afresh without deleting anything.
    /// Text selected (even right after the word) counts too: the next key replaces the selection,
    /// as the system keyboard does, instead of going on with the word and deleting the selection
    /// along with its end (가 composing, X after it selected, s gave 가간).
    /// ponytail: a suffix check, not azooKey's log of expected edits; the cursor moved to
    /// right after the same text again isn't noticed.
    func resetIfMovedAway() -> Bool {
        guard !marked.isEmpty else { return false }
        let before = contextBefore()
        guard selected()?.isEmpty == false || (before.map { !$0.hasSuffix(marked) } ?? false) else { return false }
        TraceLog.write("moved away from [\(marked)] \(context)")
        marked = ""
        return true
    }

    /// Turns the word on screen into `text`, touching only the end that differs (거 → 건: one
    /// delete, one insert). If the text before the cursor no longer ends with the word (the
    /// cursor moved, another field), the word is left alone; `text` is still typed if the user
    /// is typing on, but not for a commit (the keyboard closing after the focus moved).
    private func replaceMarked(with text: String, typingOn: Bool = false) {
        defer { marked = ""; trusted = false }
        guard !marked.isEmpty else {
            if !text.isEmpty { insert(text) }
            return
        }
        if !trusted, let before = contextBefore(), !before.hasSuffix(marked) {
            TraceLog.write("  stale marked [\(marked)] \(context)")
            if typingOn, !text.isEmpty { insert(text) }
            return
        }
        let same = zip(marked, text).prefix { $0 == $1 }.count
        for _ in 0..<(marked.count - same) { deleteOne() }
        let rest = String(text.dropFirst(same))
        if !rest.isEmpty { insert(rest) }
    }

    /// deleteBackward removes one character (grapheme) at a time.
    /// Deletes `range`, which ends at the cursor, the word being composed included (3じ before 3時):
    /// measured before the word goes, which shortens the text it's measured in (3ji gave 33時).
    private func deleteBack(_ range: NSRange) {
        let text = text(in: range)
        let word = marked.count
        replaceMarked(with: "")
        guard let text else { return TraceLog.write("  deleteBack \(range) NO TEXT \(context)") }
        TraceLog.write("  deleteBack \(text.count) [\(text)]")
        for _ in 0..<max(text.count - word, 0) { deleteOne() }
    }
}
