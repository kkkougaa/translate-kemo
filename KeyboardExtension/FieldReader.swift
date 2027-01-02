import UIKit

/// translate-kemo: 입력칸 글을 끝까지 읽는다. iOS 는 커서 앞뒤의 글을 일부만 넘겨주고 (긴 글·여러 문단), 긴 선택도
/// 잘려 올 수 있어서, 번역·맞춤법이 글의 일부만 가져가곤 했다. 커서를 처음으로 보낸 뒤 끝까지 옮기며 이어 붙인다.
@MainActor
final class FieldReader {
    let proxy: UITextDocumentProxy
    static let limit = 12_000
    /// 앱이 커서 옮긴 걸 알려 주기를 몇 번이나 (0.01초마다) 들여다볼지. 그래도 안 바뀌면 더 갈 데가 없는 것.
    /// 시계가 아니라 횟수로: 키보드가 잠깐 멈췄다 깨면 한 번도 못 보고 끝으로 잘못 알아 글이 잘렸다
    private let patience: Int
    /// 이 앱이 가장 늦게 알려 준 때: 느린 앱에선 더 기다린다
    private var slowest = 0

    init(proxy: UITextDocumentProxy, patience: Int = 25) { (self.proxy, self.patience) = (proxy, patience) }

    struct Found: Equatable {
        /// 번역·맞춤법에 쓸 글: 고른 글이 있으면 그것, 없으면 칸 전체
        var text: String
        /// 커서를 옮겨 둔 곳에서 `text` 끝까지의 거리 (UTF-16)
        var toEnd: Int
    }

    private struct Around: Equatable { var before: String, after: String }
    private var around: Around { Around(before: proxy.documentContextBeforeInput ?? "", after: proxy.documentContextAfterInput ?? "") }

    /// 커서를 옮기고 앱이 따라올 때까지 기다린다. 안 움직였으면 false
    @discardableResult
    func move(_ offset: Int) async -> Bool {
        guard offset != 0 else { return true }
        let old = around
        proxy.adjustTextPosition(byCharacterOffset: offset)
        for look in 0..<max(patience, slowest * 4) {
            if around != old {
                slowest = max(slowest, look)
                try? await Task.sleep(nanoseconds: 10_000_000) // 앞뒤 글이 따로 바뀌는 앱이 있다
                return true
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return around != old
    }

    /// 칸 전체나 고른 글 전체. 못 읽으면 nil (그땐 커서가 옮겨졌을 수 있다)
    func read() async -> Found? {
        let selected = proxy.selectedText ?? "", first = around
        let deadline = CACurrentMediaTime() + 10
        // 맨 앞으로: 한 번에 보이는 만큼씩, 안 보이면 한 글자 (문단 경계에선 앞 글이 비어 보인다)
        var back = 0
        while true {
            guard CACurrentMediaTime() < deadline, back <= Self.limit * 2 else { return nil }
            let step = max(1, around.before.utf16.count)
            guard await move(-step) else {
                if step == 1 { break }
                guard await move(-1) else { break }
                back += 1
                continue
            }
            back += step
        }
        guard around.before.isEmpty else { return nil }
        // 끝까지 읽기
        var all = ""
        while true {
            guard CACurrentMediaTime() < deadline, all.count <= Self.limit else { return nil }
            let piece = around.after
            if piece.isEmpty {
                // 문단 경계일 수 있다: 한 칸 가 보고, 움직였으면 지나온 글자를 더한다
                guard await move(1) else { break }
                all += around.before.last.map(String.init) ?? "\n"
                continue
            }
            guard await move(piece.utf16.count) else { return nil }
            let now = around.before
            guard now.isEmpty || piece.hasSuffix(now) || now.hasSuffix(piece.suffix(8)) else { return nil }
            all += piece
        }
        guard let range = Self.locate(in: all, moved: back, before: first.before, after: first.after, selected: selected) else { return nil }
        let picked = String(all[range])
        // 고른 글이 있었으면 그 끝에, 없었으면 원래 커서 자리에 둔다
        let tail = all[range.upperBound...].utf16.count
        if tail > 0 { await move(-tail) }
        return picked.isEmpty ? Found(text: all, toEnd: tail) : Found(text: picked, toEnd: 0)
    }

    /// 읽은 글에서 처음의 커서 자리 (빈 범위) 나 고른 글의 범위. `moved`: 맨 앞까지 커서를 옮긴 거리 (커서 자리, 고른 글이
    /// 있었으면 그 한쪽 끝): 같은 말이 되풀이되는 글에서도 자리를 안다. `selected` 는 잘려 왔을 수 있어 앞부분만 견준다
    nonisolated static func locate(in all: String, moved: Int, before: String, after: String, selected: String) -> Range<String.Index>? {
        func offset(_ i: String.Index) -> Int { all[..<i].utf16.count }
        if selected.isEmpty {
            guard let at = all.utf16.index(all.startIndex, offsetBy: moved, limitedBy: all.endIndex),
                  all[..<at].hasSuffix(before), all[at...].hasPrefix(after) else { return nil }
            return at..<at
        }
        let head = selected.prefix(12)
        var starts: [String.Index] = [], from = all.startIndex
        while from < all.endIndex, let r = all.range(of: head, options: .literal, range: from..<all.endIndex) {
            if all[..<r.lowerBound].hasSuffix(before) { starts.append(r.lowerBound) }
            from = all.index(after: r.lowerBound)
        }
        var found: [Range<String.Index>] = []
        for start in starts {
            guard let least = all.index(start, offsetBy: selected.count, limitedBy: all.endIndex) else { continue }
            let rest = all[least...]
            if after.isEmpty {
                // 뒤 글은 글 끝이나 문단 끝에서만 비어 온다. 거기가 아니면 고른 글이 잘려 온 것: 글 끝까지로 본다
                found.append(start..<(rest.isEmpty || rest.first?.isNewline == true ? least : all.endIndex))
            } else if let r = all.range(of: after, options: .literal, range: least..<all.endIndex) {
                found.append(start..<r.lowerBound)
            }
        }
        return found.first { offset($0.lowerBound) == moved } ?? found.first { offset($0.upperBound) == moved }
            ?? found.min { all[$0].count < all[$1].count }
    }
}
