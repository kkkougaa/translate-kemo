public struct DictationFix: Equatable, Sendable {
    public let source: String
    public let spelling: String
    public let count: Int

    private struct Evidence {
        var spelling: String
        var count = 0
    }

    static func learned(from outcomes: some Sequence<DictationDraft.Outcome>) -> [Self] {
        var seen: Set<String> = []
        var candidates: [String: [String: Evidence]] = [:]
        var kept: Set<String> = []
        var conflictingCase: Set<String> = []
        for outcome in outcomes {
            guard !outcome.uncertain, outcome.content == nil || outcome.content == .other,
                outcome.kind == nil || outcome.kind == .text,
                !outcome.id.isEmpty, seen.insert(outcome.id).inserted,
                outcome.typed != outcome.final, !outcome.final.isEmpty
            else { continue }
            let typed = Text(outcome.typed)
            let final = Text(outcome.final)
            guard !typed.words.isEmpty, !final.words.isEmpty, typed.words.count <= 400, final.words.count <= 800
            else { continue }
            let edits = Self.changes(from: typed.words, to: final.words)
            let changed = edits.reduce(0) { $0 + max($1.old.count, $1.new.count) }
            guard changed > 0, changed <= max(1, typed.words.count / 2) else { continue }

            var counted: Set<String> = []
            var start = 0
            for edit in edits {
                typed.keep(start..<edit.old.lowerBound, in: &kept)
                start = edit.old.upperBound
                guard let source = typed.phrase(edit.old), let target = final.phrase(edit.new) else { continue }
                let key = source.lowercased()
                let spelling = final.spelling(in: edit.new)
                let targetKey = Words.plain(spelling).lowercased()
                guard source != spelling, Self.plausible(key, targetKey) else { continue }
                if key == targetKey && target == key {
                    conflictingCase.insert(key)
                    continue
                }
                var candidate = candidates[key]?[targetKey] ?? Evidence(spelling: spelling)
                if Words.plain(candidate.spelling) != Words.plain(spelling), spelling.contains(where: \.isUppercase) {
                    if candidate.spelling.contains(where: \.isUppercase) { conflictingCase.insert(key) }
                    candidate.spelling = spelling
                }
                if counted.insert(key).inserted { candidate.count += 1 }
                candidates[key, default: [:]][targetKey] = candidate
            }
            typed.keep(start..<typed.words.count, in: &kept)
        }
        var fixes: [Self] = []
        for (key, meanings) in candidates where meanings.count == 1 {
            guard let (target, candidate) = meanings.first, candidate.count >= 2 else { continue }
            guard !conflictingCase.contains(key) else { continue }
            if key != target, kept.contains(key) || candidates[target]?[key] != nil { continue }
            fixes.append(Self(source: key, spelling: candidate.spelling, count: candidate.count))
        }
        return fixes.sorted { $0.count != $1.count ? $0.count > $1.count : $0.source < $1.source }
    }

    private struct Text {
        let characters: [Character]
        let ranges: [Range<Int>]
        let words: [String]

        init(_ text: String) {
            let characters = Array(text)
            self.characters = characters
            ranges = Words.ranges(in: characters)
            words = ranges.map { Words.plain(String(characters[$0])) }
        }

        func phrase(_ span: Range<Int>) -> String? {
            guard (1...3).contains(span.count) else { return nil }
            let start = ranges[span.lowerBound].lowerBound
            let end = ranges[span.upperBound - 1].upperBound
            guard start == 0 || Words.startsWord(after: characters[start - 1]) else { return nil }
            if end < characters.count {
                let next = characters[end]
                guard
                    next.isWhitespace || ",!?;…)]}”\"".contains(next)
                        || (next == "." || next == ":")
                            && (end + 1 == characters.count || characters[end + 1].isWhitespace
                                || ".\"”)]".contains(characters[end + 1]))
                else { return nil }
            }
            for index in span {
                let word = words[index]
                guard word.count <= 40, word.first?.isLetter == true, word.last?.isLetter == true,
                    !word.contains(where: \.isNumber)
                else { return nil }
                if index > span.lowerBound {
                    let gap = characters[ranges[index - 1].upperBound..<ranges[index].lowerBound]
                    guard gap.allSatisfy({ $0 == " " || $0 == "\t" }) else { return nil }
                }
            }
            return words[span].joined(separator: " ")
        }

        func spelling(in span: Range<Int>) -> String {
            let index = span.lowerBound
            let phrase = ranges[span].map { String(characters[$0]) }.joined(separator: " ")
            guard phrase.first?.isUppercase == true, !phrase.dropFirst().contains(where: \.isUppercase),
                words[index] != "I", !words[index].hasPrefix("I'")
            else { return phrase }
            let before = characters[..<ranges[index].lowerBound].last { !$0.isWhitespace || $0.isNewline }
            if let before, !before.isNewline, !".!?…".contains(before) { return phrase }
            return phrase.prefix(1).lowercased() + phrase.dropFirst()
        }

        func keep(_ span: Range<Int>, in kept: inout Set<String>) {
            for i in span {
                for end in (i + 1)...min(i + 3, span.upperBound) {
                    if let phrase = phrase(i..<end) { kept.insert(phrase.lowercased()) }
                }
            }
        }
    }

    private static func plausible(_ source: String, _ target: String) -> Bool {
        let a = source.filter(\.isLetter)
        let b = target.filter(\.isLetter)
        return Vocabulary.distance(Array(a), Array(b)) <= max(2, max(a.count, b.count) / 2)
    }

    private static func changes(from old: [String], to new: [String]) -> [(old: Range<Int>, new: Range<Int>)] {
        var removed: Set<Int> = []
        var added: Set<Int> = []
        for change in new.difference(from: old) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): added.insert(offset)
            }
        }
        var changes: [(Range<Int>, Range<Int>)] = []
        var (i, j) = (0, 0)
        while i < old.count || j < new.count {
            let (a, b) = (i, j)
            while removed.contains(i) { i += 1 }
            while added.contains(j) { j += 1 }
            if i > a || j > b { changes.append((a..<i, b..<j)) }
            i += 1
            j += 1
        }
        return changes
    }
}
