import Foundation

/// The corrections this person makes, learned from their own retyping: a word taken back and
/// retyped as a slip of it (`isCorrection`), then committed (rkstk, ⌫⌫⌫, atk, Space → rkatk: 감사) is a
/// pair wrong→right. From the third time, the right form is the fix Space puts in and the bar
/// shows first, as a learned autocorrection (two could be a change of mind: cat → car). Keys (2-set for Korean), not text, so the fix
/// follows the language. In the App Group ("personalFixes": lines wrong TAB right TAB count).
/// A fix undone from the bar, or deleted and retyped as it was, is vetoed: autocorrect() and the bar
/// stop offering that exact word→fix. Keyed by the applied text, so it covers a learned personal
/// fix and a built-in autocorrect alike. In the App Group ("vetoedFixes": lines wrong TAB fix).
enum PersonalFixes {
    static let key = "personalFixes", minCount = 3, maxPairs = 500
    static let vetoKey = "vetoedFixes", maxVetoes = 300

    static func load() -> [(wrong: String, right: String, count: Int)] {
        (LanguagePreferences.defaults?.string(forKey: key) ?? "").split(separator: "\n").compactMap { line in
            let p = line.split(separator: "\t")
            return p.count == 3 ? Int(p[2]).map { (String(p[0]), String(p[1]), $0) } : nil
        }
    }

    static func save(_ list: [(wrong: String, right: String, count: Int)]) {
        LanguagePreferences.defaults?.set(list.map { "\($0.wrong)\t\($0.right)\t\($0.count)" }.joined(separator: "\n"), forKey: key)
    }

    /// One more time `wrong` was retyped as `right`. Returns the pair's count.
    @discardableResult
    static func record(wrong: String, right: String) -> Int {
        var list = load()
        if let i = list.firstIndex(where: { $0.wrong == wrong }) {
            list[i] = (wrong, right, right == list[i].right ? list[i].count + 1 : 1)
        } else {
            list.append((wrong, right, 1))
            if list.count > maxPairs { list.removeFirst(list.count - maxPairs) }
        }
        save(list)
        return list.first { $0.wrong == wrong }?.count ?? 0
    }

    /// The keys to put in for `keys`, once the pair has been seen `minCount` times.
    static func fix(for keys: String) -> String? {
        load().first { $0.wrong == keys && $0.count >= minCount }?.right
    }

    static func remove(wrong: String) { save(load().filter { $0.wrong != wrong }); setText(wrong: wrong, nil) }

    /// 앱에서 읽기 좋게: 키 (rudrkstjs) 대신 화면에 나온 글 (경간선 → 경각선). 키보드가 적는다
    /// ("personalFixesText": 줄마다 틀린 키 TAB 틀린 글 TAB 고친 글). 앱은 한글을 조합할 엔진이 없어서.
    static let textKey = "personalFixesText"

    static func loadTexts() -> [String: (wrong: String, right: String)] {
        var map: [String: (wrong: String, right: String)] = [:]
        for line in (LanguagePreferences.defaults?.string(forKey: textKey) ?? "").split(separator: "\n") {
            let p = line.split(separator: "\t", omittingEmptySubsequences: false)
            if p.count == 3 { map[String(p[0])] = (wrong: String(p[1]), right: String(p[2])) }
        }
        return map
    }

    static func setText(wrong: String, _ text: (wrong: String, right: String)?) {
        var map = loadTexts()
        map[wrong] = text
        let known = Set(load().map(\.wrong))
        let lines = map.filter { known.contains($0.key) }.map { "\($0.key)\t\($0.value.wrong)\t\($0.value.right)" }
        LanguagePreferences.defaults?.set(lines.joined(separator: "\n"), forKey: textKey)
    }

    static func loadVetoes() -> [String] {
        (LanguagePreferences.defaults?.string(forKey: vetoKey) ?? "").split(separator: "\n").map(String.init)
    }

    /// The person undid word→fix (the bar's original, or retyped as it was): don't offer it again.
    /// ponytail: one veto suppresses the exact pair for good (record() does not clear it); to bring
    /// it back, clear the keyboard's data. Add app-side list management if it proves too sticky.
    static func veto(wrong: String, fix: String) {
        let k = "\(wrong)\t\(fix)"
        var list = loadVetoes().filter { $0 != k }
        list.append(k)
        if list.count > maxVetoes { list.removeFirst(list.count - maxVetoes) }
        LanguagePreferences.defaults?.set(list.joined(separator: "\n"), forKey: vetoKey)
    }

    static func isVetoed(wrong: String, fix: String) -> Bool { loadVetoes().contains("\(wrong)\t\(fix)") }

    static func clearVetoes() { LanguagePreferences.defaults?.removeObject(forKey: vetoKey) }

    /// Whether going from the longest form typed to the committed one is a slip fixed, not a change
    /// of mind (그거 → 저거, cat → car): both at least 3 keys, neither a prefix of the other (typing
    /// on, or an overshoot taken back), starting alike (the same key, a neighbor, or the first key
    /// missed or one typed before it), and at most one slip for every four keys, where a neighbor
    /// key, two keys swapped and a key doubled count half (keys, so 2-set Korean too: rkstk → rkatk, 감ㄴ사 → 감사).
    static func isCorrection(longest: String, final: String) -> Bool {
        guard longest.count >= 3, final.count >= 3, longest != final,
              !final.hasPrefix(longest), !longest.hasPrefix(final) else { return false }
        let a = Array(longest.lowercased()), b = Array(final.lowercased())
        let startsAlike = a[0] == b[0] || isNeighbor(a[0], b[0]) || a[1] == b[0] || a[0] == b[1]
        guard startsAlike else { return false }
        return slipCost(a, b) <= Double(max(a.count, b.count)) / 4
    }

    /// QWERTY rows: the keys for both English and 2-set Korean.
    private static let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"].map(Array.init)
    private static let place: [Character: (row: Int, col: Double)] = {
        var p: [Character: (Int, Double)] = [:]
        for (r, row) in rows.enumerated() { for (c, k) in row.enumerated() { p[k] = (r, Double(c) + [0, 0.5, 1.5][r]) } }
        return p
    }()

    /// Keys that touch on the keyboard (same row next to it, or the row above or below within a key).
    static func isNeighbor(_ x: Character, _ y: Character) -> Bool {
        guard x != y, let p = place[Character(x.lowercased())], let q = place[Character(y.lowercased())] else { return false }
        return abs(p.row - q.row) <= 1 && abs(p.col - q.col) <= 1
    }

    /// Edit distance where a neighbor key, a swap of two next to each other and a doubled key cost
    /// half, everything else one.
    static func slipCost(_ a: [Character], _ b: [Character]) -> Double {
        var d = [[Double]](repeating: [Double](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { d[i][0] = Double(i) }
        for j in 0...b.count { d[0][j] = Double(j) }
        guard !a.isEmpty, !b.isEmpty else { return d[a.count][b.count] }
        for i in 1...a.count {
            for j in 1...b.count {
                let sub = a[i - 1] == b[j - 1] ? 0 : isNeighbor(a[i - 1], b[j - 1]) ? 0.5 : 1
                // a key too many: half if it doubles the one before it (rlla vs rlllla)
                let extra = i >= 2 && a[i - 1] == a[i - 2] ? 0.5 : 1.0
                let missing = j >= 2 && b[j - 1] == b[j - 2] ? 0.5 : 1.0
                var v = min(d[i - 1][j] + extra, d[i][j - 1] + missing, d[i - 1][j - 1] + sub)
                if i >= 2, j >= 2, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { v = min(v, d[i - 2][j - 2] + 0.5) }
                d[i][j] = v
            }
        }
        return d[a.count][b.count]
    }

    static func editDistance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var prev = Array(0...b.count), cur = [Int](repeating: 0, count: b.count + 1)
        for i in 1...max(a.count, 1) where i <= a.count {
            cur[0] = i
            for j in 1...max(b.count, 1) where j <= b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return prev[b.count]
    }
}
