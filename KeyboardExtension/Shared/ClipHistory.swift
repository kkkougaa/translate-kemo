import Foundation
import UIKit

/// 클립보드 기록: 키보드가 떠 있는 동안 복사된 글을 모아 둔다 (iOS 는 키보드가 안 떠 있을 땐
/// 클립보드를 못 보게 해서, 키보드가 보일 때 바뀐 것만 잡힌다). 고정한 건 지우기에서 남는다.
/// 앱 그룹 "kbClipHistory": JSON [{text, pinned, at}]. 비밀번호 관리자가 숨김 표시한 건 안 담는다.
enum ClipHistory {
    struct Item: Codable, Equatable, Identifiable {
        var text: String
        var pinned = false
        var at = Date()
        var id: String { text }
    }

    static let key = "kbClipHistory", changeKey = "kbClipChange", maxItems = 40, maxLength = 4000

    static func load() -> [Item] {
        guard let data = LanguagePreferences.defaults?.data(forKey: key),
              let items = try? JSONDecoder().decode([Item].self, from: data) else { return [] }
        return items
    }

    static func save(_ items: [Item]) {
        LanguagePreferences.defaults?.set(try? JSONEncoder().encode(items), forKey: key)
    }

    /// 새로 복사된 글: 맨 위로 (이미 있으면 그걸 올린다). 고정 안 한 것만 오래된 순으로 넘친 걸 버린다.
    static func add(_ text: String) {
        let t = String(text.prefix(maxLength))
        guard !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        var items = load()
        let pinned = items.first { $0.text == t }?.pinned ?? false
        items.removeAll { $0.text == t }
        items.insert(Item(text: t, pinned: pinned), at: 0)
        while items.count > maxItems, let i = items.lastIndex(where: { !$0.pinned }) { items.remove(at: i) }
        save(items)
    }

    static func togglePin(_ text: String) {
        var items = load()
        if let i = items.firstIndex(where: { $0.text == text }) { items[i].pinned.toggle() }
        save(items)
    }

    static func remove(_ text: String) { save(load().filter { $0.text != text }) }

    /// 고정한 것만 남기고 지운다
    static func clear() { save(load().filter(\.pinned)) }

    /// 키보드: 클립보드가 바뀌었으면 담는다 (바뀐 번호만 먼저 보고, 바뀌었을 때만 글을 읽는다)
    @MainActor @discardableResult
    static func capture() -> Bool {
        let board = UIPasteboard.general
        let change = board.changeCount
        let d = LanguagePreferences.defaults
        guard d?.integer(forKey: changeKey) != change else { return false }
        d?.set(change, forKey: changeKey)
        // 비밀번호 관리자(1Password 등)가 숨김으로 표시한 건 담지 않는다
        guard board.hasStrings, !board.types.contains("org.nspasteboard.ConcealedType"),
              let text = board.string else { return false }
        add(text)
        return true
    }
}
