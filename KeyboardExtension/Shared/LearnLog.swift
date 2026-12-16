import Foundation

/// 키보드가 언어를 배운 단어 기록 (변환 버튼, 지우고 다시 치기, 한あA 로 다시 치기).
/// 키보드의 사전 파일은 키보드 안에만 있어서, 앱이 보여 주고 지울 수 있게 앱 그룹에 따로 적는다.
/// 앱에서 지우면 "잊을 키" 줄에 넣고, 키보드가 다음에 설정을 읽을 때 사전에서도 잊는다.
struct LearnedWord: Codable, Identifiable, Hashable {
    var keys: String
    var text: String
    var language: String
    var at: Date
    var id: String { keys }
}

enum LearnLog {
    static let key = "kbLearnLog", forgetKey = "kbLearnForget", max = 300
    private static var d: UserDefaults? { LanguagePreferences.defaults }

    static func load() -> [LearnedWord] {
        guard let data = d?.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([LearnedWord].self, from: data)) ?? []
    }

    private static func save(_ list: [LearnedWord]) {
        if let data = try? JSONEncoder().encode(Array(list.prefix(max))) { d?.set(data, forKey: key) }
    }

    /// 새로 배운 것 (같은 키는 새 것으로 바꿔 맨 위에)
    static func add(keys: String, text: String, language: String) {
        guard !keys.isEmpty, !text.isEmpty, keys != text else { return }
        var list = load().filter { $0.keys != keys }
        list.insert(LearnedWord(keys: keys, text: text, language: language, at: Date()), at: 0)
        save(list)
    }

    /// 키보드가 스스로 취소한 것 (⌫ 로 되돌림): 기록에서만 뺀다
    static func drop(_ keys: String) { save(load().filter { $0.keys != keys }) }

    /// 앱에서 지움: 기록에서 빼고 키보드에 잊으라고 남긴다
    static func remove(_ keys: [String]) {
        let set = Set(keys)
        save(load().filter { !set.contains($0.keys) })
        let queue = (d?.stringArray(forKey: forgetKey) ?? []) + keys
        d?.set(queue, forKey: forgetKey)
    }

    /// 키보드: 잊을 키를 꺼낸다 (꺼내면 비운다)
    static func takeForget() -> [String] {
        let queue = d?.stringArray(forKey: forgetKey) ?? []
        if !queue.isEmpty { d?.removeObject(forKey: forgetKey) }
        return queue
    }
}
