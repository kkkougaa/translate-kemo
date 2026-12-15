/// What the keyboard wrote, for an iPad's undo and redo keys: each step a word as it was typed, with what ended it (its
/// correction, its space), or whatever went in whole (a pick, an emoji, a dictation). A keyboard can't reach the app's own
/// undo, so these undo the keyboard's writing at the caret, and only while the text there is still what it wrote.
struct EditHistory: Sendable {
    struct Word: Sendable {
        var text: String
        var end: Int
        let previous: String?
        let earlier: String?
        let app: String?
        var apostrophe: Corrector.Apostrophe?

        func record(in corrector: Corrector?) {
            corrector?.record(text, after: previous, earlier: earlier, in: app)
        }

        func forget(in corrector: Corrector?) {
            corrector?.forget(text, after: previous, earlier: earlier, in: app)
        }
    }

    /// At the caret, `removed` became `inserted`.
    struct Step: Sendable {
        var removed = ""
        var inserted = ""
        var removedWords: [Word] = []
        var insertedWords: [Word] = []
        var choices: [TypingMemory.Choice] = []

        mutating func remove(_ word: Word, in corrector: Corrector?) {
            word.forget(in: corrector)
            if insertedWords.isEmpty {
                removedWords.append(word)
            } else {
                insertedWords.removeLast()
            }
        }
    }

    private var undos: [Step] = []
    private var redos: [Step] = []
    private var words: [Word] = []
    /// The last step takes the writes that follow it, until a space, a return or anything whole ends it.
    private var isOpen = false

    var canUndo: Bool { !undos.isEmpty }
    var canRedo: Bool { !redos.isEmpty }

    func word(endingAt end: Int) -> Word? {
        guard let word = words.last, word.end == end else { return nil }
        return word
    }

    mutating func count(_ word: Word, in corrector: Corrector?) {
        guard !undos.isEmpty else { return word.record(in: corrector) }
        if words.last?.end == word.end { undos[undos.count - 1].remove(words.removeLast(), in: corrector) }
        word.record(in: corrector)
        words.append(word)
        undos[undos.count - 1].insertedWords.append(word)
    }

    mutating func choose(_ word: String, over other: String? = nil, keeping: Bool = false, in corrector: Corrector?) {
        corrector?.changeMemory { memory in
            if let choice = memory.choose(word, over: other, keeping: keeping), !undos.isEmpty {
                undos[undos.count - 1].choices.append(choice)
            }
        }
    }

    /// A write at the end of `before`: its last `count` characters replaced by `string`. A write reaching past what the
    /// keyboard can see can't be undone, so it forgets every step.
    mutating func record(replacing count: Int, of text: TextState, with string: String, in corrector: Corrector?) {
        guard text.before.suffix(count).count == count else { return clear() }
        redos = []
        var step = isOpen ? undos.removeLast() : Step()
        let kept = text.owned - count
        while let word = words.last,
            word.end > kept || word.end == kept && string.first.map(Words.isWordCharacter) == true
        {
            step.remove(words.removeLast(), in: corrector)
        }
        let typed = step.inserted.count
        if count <= typed {
            step.inserted = String(step.inserted.dropLast(count)) + string
        } else {
            step.removed = String(text.before.dropLast(typed).suffix(count - typed)) + step.removed
            step.inserted = string
        }
        isOpen =
            step.removed != step.inserted || !step.removedWords.isEmpty || !step.insertedWords.isEmpty
            || !step.choices.isEmpty
        if isOpen { undos.append(step) }
    }

    /// The next write starts a step of its own.
    mutating func close() {
        isOpen = false
    }

    mutating func clear() {
        self = EditHistory()
    }

    private mutating func restore(_ step: Step, undo: Bool, in corrector: Corrector?) {
        isOpen = false
        let removed = undo ? step.insertedWords : step.removedWords
        for word in removed { word.forget(in: corrector) }
        words.removeLast(removed.count)
        let restored = undo ? Array(step.removedWords.reversed()) : step.insertedWords
        for word in restored { word.record(in: corrector) }
        words.append(contentsOf: restored)
        if !step.choices.isEmpty {
            corrector?.changeMemory { memory in
                for choice in step.choices { memory.apply(choice, undo: undo) }
            }
        }
    }

    /// The step to take back when `before` still ends with what it wrote, moved to the redos.
    mutating func undo(before: String, in corrector: Corrector?) -> Step? {
        guard let step = undos.last, before.hasSuffix(step.inserted) else {
            clear()
            return nil
        }
        undos.removeLast()
        redos.append(step)
        restore(step, undo: true, in: corrector)
        return step
    }

    /// The step to write again when `before` still ends where its undo left it, moved back to the undos.
    mutating func redo(before: String, in corrector: Corrector?) -> Step? {
        guard let step = redos.last, before.hasSuffix(step.removed) else {
            clear()
            return nil
        }
        redos.removeLast()
        undos.append(step)
        restore(step, undo: false, in: corrector)
        return step
    }
}
