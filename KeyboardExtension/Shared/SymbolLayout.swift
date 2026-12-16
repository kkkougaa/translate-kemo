import Foundation

/// 123·#+= 자판의 기호 자리 (앱에서 바꾼다). 글자 키 26개 (qwertyuiop asdfghjkl zxcvbnm) 순서대로
/// 한 글자씩. 앱 그룹에 "kbSymbols1", "kbSymbols2" 로, 없거나 길이가 틀리면 기본값.
enum SymbolLayout {
    static let letters = Array("qwertyuiopasdfghjklzxcvbnm")
    static let rows = [Array("qwertyuiop"), Array("asdfghjkl"), Array("zxcvbnm")]
    static let defaults = ["1234567890-/:;()₩&@.,?!'\"~", "[]{}#%^*+=_\\|~<>$€£.,?!'\"~"]
    static let keys = ["kbSymbols1", "kbSymbols2"]

    /// page 0: 123, 1: #+=
    static func load(_ page: Int) -> [Character] {
        if let saved = LanguagePreferences.defaults?.string(forKey: keys[page]), saved.count == letters.count {
            return Array(saved)
        }
        return Array(defaults[page])
    }

    static func save(_ page: Int, _ symbols: [Character]) {
        guard symbols.count == letters.count else { return }
        LanguagePreferences.defaults?.set(String(symbols), forKey: keys[page])
    }

    static func reset() { keys.forEach { LanguagePreferences.defaults?.removeObject(forKey: $0) } }

    static func map(_ page: Int) -> [Character: Character] {
        Dictionary(uniqueKeysWithValues: zip(letters, load(page)))
    }
}
