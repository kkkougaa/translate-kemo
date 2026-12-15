struct Revert: Hashable {
    var original: String
    var replacement: String
    var following: String?
    var typedFollowing: String?
    var trailing: String?
    var offered = false

    var offeredText: String { original + ((typedFollowing ?? following).map { " " + $0 } ?? "") }
    var suffix: String { following.map { " " + $0 } ?? "" }

    func isCommitted(before text: String?) -> Bool {
        guard let trailing, !offered else { return false }
        return text?.hasSuffix(replacement + suffix + trailing) == true
    }

    func isOffered(before text: String) -> Bool {
        offered && text.hasSuffix(replacement + suffix)
    }
}

/// A space tap that may have been a letter: the "." shortcut's second space, or a space typed where no word ended.
struct StraySpace: Hashable {
    var tap: Tap
    var swallowed: String
    var restored: String
    var counted: Bool
}

/// The taps of the word being typed, the taps backspace erased (by position), and erased taps labeled by the letter
/// retyped over them; and the taps before the word in the same run, when a key that's no part of a word was hit right
/// after a word's letters ("great@"): those letters' taps and that key's, which may have been the space.
struct WordTaps: Hashable {
    var letters: [Tap] = []
    var erased: [Int: Tap] = [:]
    var retyped: [TapSample] = []
    var before: [Tap] = []

    /// A key that's no part of a word: it goes on a run right after a word's letters, and ends one anywhere else.
    mutating func part(at tap: Tap) {
        before = letters.isEmpty ? [] : before + letters + [tap]
        letters = []
        erased = [:]
    }

    mutating func add(_ tap: Tap, for letter: String, on grid: KeyGrid?) {
        if let erased = erased.removeValue(forKey: letters.count), let grid,
            grid.reaches(grid.key(holding: letter) ?? letter, x: erased.x, y: erased.y)
        {
            retyped.append(TapSample(tap: erased, intended: letter))
        }
        letters.append(tap)
    }

    mutating func eraseLast() -> Bool {
        if letters.isEmpty, before.popLast() != nil {
            let word = before.lastIndex { !$0.key.allSatisfy(Words.isWordCharacter) }.map { $0 + 1 } ?? 0
            letters = Array(before[word...])
            before.removeSubrange(word...)
            return true
        }
        guard let tap = letters.popLast() else { return false }
        erased[letters.count] = tap
        return true
    }
}

/// A committed word whose taps become labels once you move on without changing it.
struct PendingWord {
    var word: String
    var typed: String
    var taps: [Tap]
    var retyped: [TapSample]
    var ending: Tap?

    var samples: [TapSample] {
        let letters = word.lowercased().map(String.init)
        let spelled = letters.count == taps.count ? zip(taps, letters).map { TapSample(tap: $0, intended: $1) } : []
        return spelled + retyped + (ending.map { [TapSample(tap: $0, intended: " ")] } ?? [])
    }
}

extension TypingEngine {
    var correcting: Bool { settings.autoCorrection && traits.allowsCorrection }

    /// A word the corrector wrote, with its apostrophes curled where punctuation is smart, as typed ones are. The
    /// corrector reads and writes them straight.
    func written(_ word: String) -> String {
        guard settings.smartPunctuation, traits.smartPunctuation else { return word }
        let apostrophe = settings.languages[0].quotes[3]
        return word.map { $0 == "'" ? apostrophe : String($0) }.joined()
    }

    /// Whether the bar shows suggestions: words where the field and Predictive Text allow them, a snippet's keywords
    /// after the prefix in any field.
    public var showsSuggestions: Bool { suggestions.first?.kind == .snippet || predicts }

    private var predicts: Bool {
        switch traits.kind {
        case .email, .url, .number, .decimal: false
        default: settings.predictiveText
        }
    }

    /// The key a touch means, from the key map made for the text as it is now; without a corrector, the key under it.
    public func key(atX x: Double, y: Double, in grid: KeyGrid) -> (row: Int, key: Int)? {
        keyMap?.key(atX: x, y: y, in: grid) ?? grid.index(atX: x, y: y)
    }

    /// The keys as they're laid out now. Taps are learned per layout, so a new layout first learns the last word you
    /// kept and drops the taps of the word in progress.
    public mutating func use(_ grid: KeyGrid) {
        guard let corrector, layer == .letters, !grid.isSame(as: corrector.grid) else { return }
        let logged = begins(.grid(grid))
        defer { if logged { ends() } }
        if grid.signature != corrector.grid.signature {
            learnPending()
            typing = WordTaps()
        }
        corrector.grid = grid
        keyMap = corrector.keyMap(after: wordForKeys)
    }

    /// The keys as the settings lay them out here; while a panel is open, as the keys type into it.
    public func layout(on device: DeviceClass, screen: Size, showsGlobe: Bool = false) -> LayoutContext {
        LayoutContext(
            device: device, layer: layer, kind: panel == nil ? traits.kind : .text, showsGlobe: showsGlobe,
            screen: screen, settings: settings, region: region)
    }

    /// While a panel is open, the keys are a plain text keyboard whose return closes it.
    public func faces(on device: DeviceClass) -> KeyFaceContext {
        if panel != nil {
            let returnKind: ReturnKind = fill.map { $0.isLast ? .go : .next } ?? .default
            return KeyFaceContext(
                device: device, layer: layer, kind: .text, shift: shift, returnKind: returnKind, returnEnabled: true)
        }
        let returnEnabled = !traits.returnRequiresText || !text.before.isEmpty || !(text.after ?? "").isEmpty
        var faces = KeyFaceContext(
            device: device, layer: layer, kind: traits.kind, shift: shift, returnKind: traits.returnKind,
            returnEnabled: returnEnabled)
        faces.canUndo = canUndo
        faces.canRedo = canRedo
        return faces
    }

    /// A suggestion takes the place of the word the bar is for, and the caret ends after it and one space.
    public mutating func accept(_ suggestion: Suggestion, in document: some TextDocument) {
        let logged = begins(.pick(suggestion))
        defer { if logged { ends() } }
        attach(document)
        if defersSuggestions && suggestion.kind != .literal {
            guard !suggestionsAreStale, suggestions.contains(suggestion) else { return }
        }
        if suggestion.kind == .snippet { return accept(snippet: suggestion.text, in: document) }
        if case .answer(let replacing) = suggestion.kind {
            return accept(answer: suggestion.text, replacing: replacing, in: document)
        }
        let text = self.text.before
        let (word, tail) = suggested
        guard text[..<word.startIndex] == suggestionsBefore else { return }
        var context = Words.context(before: word, in: text)
        let whole = suggestion.kind == .revert ? String(word) : reachEnd(of: word, tail: tail, in: document)
        var chosen = suggestion.text
        let undo = revert
        revert = nil
        switch suggestion.kind {
        case .revert:
            guard let undo, undo.isOffered(before: text),
                self.text.owned >= undo.replacement.count + undo.suffix.count
            else { return }
            write(undo.offeredText, replacing: undo.replacement.count + undo.suffix.count, in: document)
            if let following = undo.following {
                chosen = undo.typedFollowing ?? following
                let head = String(self.text.before.dropLast(chosen.count + 1))
                count(
                    undo.original, after: Words.context(before: Words.current(in: head), in: head),
                    trailing: chosen.count + 1)
                context = Words.context(before: Words.current(in: self.text.before), in: self.text.before)
                if let typed = undo.typedFollowing {
                    history.choose(typed, keeping: true, in: learner)
                }
            } else {
                chosen = undo.original
            }
            history.choose(undo.original, over: undo.replacement, keeping: true, in: learner)
            pending?.word = chosen
            tally.undone += 1
        case .literal, .answer, .correction, .candidate, .snippet:
            if !whole.isEmpty, history.word(endingAt: self.text.owned)?.text == whole {
                pending = nil
            }
            if suggestion.kind == .literal {
                chosen = whole
                history.choose(whole, keeping: true, in: learner)
            } else {
                write(chosen, replacing: whole.count, in: document)
                if whole.contains(where: Words.apostrophes.contains)
                    || chosen.contains(where: Words.apostrophes.contains)
                {
                    history.choose(chosen, over: whole, in: learner)
                }
                tally.picked += 1
                tally.characters += max(chosen.count - whole.count, 0) + 1
            }
            if let revised = reconsider(before: chosen, in: document) { context = revised }
            hold(chosen, typed: whole)
            tally.words += chosen.split(separator: " ").count
        }
        count(chosen, after: context)
        typing = WordTaps()
        spaceAfterPick(in: document)
        revert?.trailing = " "
        history.close()
        refreshShift()
        suggestionsChanged()
    }

    /// An emoji from the suggestion bar: it takes the place of the word the bar is for, or follows the word just typed.
    public mutating func accept(emoji: String, in document: some TextDocument) {
        let logged = begins(.pickEmoji(emoji))
        defer { if logged { ends() } }
        attach(document)
        guard !defersSuggestions || !suggestionsAreStale && emojiSuggestions.contains(emoji) else { return }
        let (word, tail) = suggested
        guard text.before[..<word.startIndex] == suggestionsBefore else { return }
        if !traits.isPrivate { emojiHistory.use(emoji) }
        tally.emoji += 1
        learnPending()
        revert = nil
        typing = WordTaps()
        write(emoji, replacing: reachEnd(of: word, tail: tail, in: document).count, in: document)
        spaceAfterPick(in: document)
        refreshShift()
        suggestionsChanged()
    }

    /// Steps over the space after a word picked from the bar, or types one.
    mutating func spaceAfterPick(in document: some TextDocument) {
        if text.after?.first == " " {
            moveCaret(by: 1, in: document)
            lastSpace = nil
        } else {
            write(" ", in: document)
            lastSpace = .picked
        }
    }

    /// Whether a selection is short words and spaces the bar can read again, if anything is selected.
    private func isWords(_ selected: String) -> Bool {
        selected.isEmpty
            || selected.count <= TextState.window && selected.contains(where: Words.isWordCharacter)
                && selected.allSatisfy { Words.isWordCharacter($0) || $0 == " " }
    }

    /// Whether the keyboard typed the word before the caret, or the space before it, rather than you went back there.
    var isTyping: Bool { text.owned >= max(Words.current(in: text.before).count, 1) }

    /// The word a tap on the bar replaces: the word before the caret, then the selection and the rest of its word, or the
    /// rest of a word you went back into, but not a word the caret is in front of or you're typing a new word in front of.
    var suggested: (word: Substring, tail: String) {
        let word = Words.current(in: text.before)
        guard !isTyping, !word.isEmpty || !text.selected.isEmpty else { return (word, "") }
        return (word, text.selected + (text.after ?? "").prefix(while: Words.isWordCharacter))
    }

    /// Puts the caret at the end of the word the bar is for, typing the selection over itself, and returns the word.
    private mutating func reachEnd(of word: Substring, tail: String, in document: some TextDocument) -> String {
        let selected = text.selected
        if !selected.isEmpty { write(selected, in: document) }
        if tail.count > selected.count { moveCaret(by: tail.count - selected.count, in: document) }
        return String(word) + tail
    }

    /// Marks the suggestions out of date: ranks them now, or leaves them for a `SuggestionJob`. The key map is made now
    /// either way, since the next touch reads it.
    public mutating func suggestionsChanged() {
        revision = SuggestionRevision()
        if traits.isPrivate { corrector?.forgetContext() }
        if defersSuggestions { suggestionsAreStale = true } else { refreshSuggestions() }
        keyMap = corrector?.keyMap(after: wordForKeys)
    }

    /// The word the next key goes on, or nil where words aren't expected.
    private var wordForKeys: String? {
        guard layer == .letters else { return nil }
        if panel != nil { return String(Words.current(in: query)) }
        let word = Words.current(in: text.before)
        return traits.allowsCorrection
            && (word.isEmpty || Words.isCorrectable(word, in: text.before) && !Words.isNumberLed(word))
            ? String(word) : nil
    }

    /// The ranking behind stale suggestions, packed to run on another thread. Only a lexicon ranks off the main thread.
    public func suggestionJob() -> SuggestionJob? {
        guard suggestionsAreStale, let corrector, corrector.lexicon != nil else { return nil }
        var copy = self
        copy.log = nil
        copy.corrector = corrector.snapshot()
        return SuggestionJob(engine: copy)
    }

    public mutating func finish(_ job: SuggestionJob) {
        guard job.engine.revision === revision, let snapshot = job.engine.corrector,
            corrector?.adopt(snapshot) == true
        else { return }
        let logged = begins(.ranked)
        defer { if logged { ends() } }
        suggestions = job.engine.suggestions
        emojiSuggestions = job.engine.emojiSuggestions
        suggestionsBefore = job.engine.suggestionsBefore
        suggestionsAreStale = false
    }

    mutating func commitWord(in document: some TextDocument, ending: Tap? = nil) {
        let stray = self.stray
        defer {
            typing = WordTaps()
            self.stray = nil
        }
        guard let corrector else { return }
        let text = self.text.before
        let word = Words.current(in: text)
        guard !word.isEmpty else { return }
        if let counted = history.word(endingAt: self.text.owned), text.hasSuffix(counted.text) {
            if pending == nil { hold(counted.text, typed: String(word), ending: ending) }
            return
        }
        if let run = typedRun(in: text),
            let words = corrector.spaced(run, context: String(text.dropLast(run.text.count)), correcting: correcting)
                .map(written)
        {
            let typed = String(text.suffix(run.text.count))
            write(words, replacing: typed.count, in: document)
            revert = Revert(original: typed, replacement: words)
            typing.letters = run.taps
            tally.corrected += 1
            return settle(words, typed: typed, after: (run.previous, nil), ending: ending)
        }
        var final = String(word)
        var typedText = final
        var context = Words.context(before: word, in: text)
        let owned = self.text.owned
        guard owned >= word.count, Words.isCorrectable(word, in: text), swipedWord == nil, calculation == nil else {
            return settle(final, typed: final, after: context, ending: ending)
        }
        let typed = TypedWord(final, taps: typing.letters, previous: context.previous)
        guard correcting else {
            if traits.allowsCorrection,
                let words = corrector.spacedOut(typed, context: String(text.dropLast(word.count))).map(written)
            {
                write(words, replacing: word.count, in: document)
                revert = Revert(original: final, replacement: words)
                final = words
                tally.corrected += 1
            }
            return settle(final, typed: typedText, after: context, ending: ending)
        }
        var beforeWord = String(text[..<word.startIndex])
        if let stray, owned >= word.count + stray.swallowed.count, text.dropLast(word.count).hasSuffix(stray.swallowed),
            case let head = String(text.dropLast(word.count + stray.swallowed.count)),
            case let before = Words.current(in: head).lowercased(),
            let joined = corrector.joined(
                nil, space: stray.tap, TypedWord(final.lowercased(), taps: typing.letters, previous: before)
            ).map(written)
        {
            write(stray.restored + joined, replacing: word.count + stray.swallowed.count, in: document)
            revert = Revert(original: stray.swallowed + final, replacement: stray.restored + joined)
            if stray.counted { learner?.changeMemory { $0.unrecordSpaceAfterSpace(keepingKey: true) } }
            typing.letters = [stray.tap] + typing.letters
            final = joined
            typedText = joined
            context = (before, Words.previous(before: Words.current(in: head), in: head))
            tally.corrected += 1
        } else if let pending, owned >= pending.word.count + 1 + word.count,
            let join = join(typed, after: pending, in: text)
        {
            write(join.word, replacing: pending.word.count + 1 + word.count, in: document)
            revert = Revert(original: "\(pending.word) \(final)", replacement: join.word)
            typing.letters = pending.taps + [join.space] + typing.letters
            self.pending = nil
            final = join.word
            typedText = join.word
            context = join.context
            tally.words -= 1
            tally.corrected += 1
        } else if let correction = corrector.correction(for: typed, context: beforeWord).map(written) {
            write(correction, replacing: word.count, in: document)
            revert = Revert(original: final, replacement: correction)
            final = correction
            tally.corrected += 1
        }
        if let revised = reconsider(before: final, in: document) {
            context = revised
            beforeWord = String(self.text.before.dropLast(final.count))
        }
        let apostrophe = corrector.apostrophe(for: typed.text, written: final, after: beforeWord)
        settle(final, typed: typedText, after: context, ending: ending, apostrophe: apostrophe)
    }

    private mutating func reconsider(before following: String, in document: some TextDocument)
        -> (previous: String?, earlier: String?)?
    {
        let trailing = following.count + 1
        guard correcting, var first = history.word(endingAt: text.owned - trailing),
            let apostrophe = first.apostrophe, apostrophe.network === corrector?.network,
            first.end >= first.text.count, text.before.hasSuffix(first.text + " " + following)
        else { return nil }
        let revised = written(apostrophe.reconsider(before: following))
        guard revised != first.text else { return nil }
        let original = first.text
        write(revised + " " + following, replacing: original.count + trailing, in: document)
        first.text = revised
        first.end = text.owned - trailing
        history.count(first, in: learner)
        pending?.word = revised
        revert = Revert(
            original: original, replacement: revised, following: following, typedFollowing: revert?.original)
        tally.corrected += 1
        return (Words.plain(revised).lowercased(), first.previous)
    }

    /// The word in progress with what its taps typed before it in the same run ("great@day"), when the keyboard typed
    /// all of it where a word can start and each tap typed its character. Which key a tap meant is read with
    /// Auto-Correction off too, as letters are.
    private func typedRun(in text: String) -> TypedWord? {
        let taps = typing.before + typing.letters
        guard traits.allowsCorrection, !typing.before.isEmpty, self.text.owned >= taps.count, text.count >= taps.count
        else {
            return nil
        }
        let run = text.suffix(taps.count)
        guard Words.isCorrectable(run, in: text),
            zip(run, taps).allSatisfy({ Words.plain(String($0)).lowercased() == $1.key.lowercased() })
        else { return nil }
        return TypedWord(String(run), taps: taps, previous: Words.previous(before: run, in: text))
    }

    /// You left the word in progress as it stands, by sending it or putting the keyboard away, so it's kept as typed.
    mutating func keepWord(in text: TextState) {
        let word = Words.current(in: text.before)
        if !word.isEmpty, text.owned >= word.count, history.word(endingAt: text.owned) == nil {
            settle(String(word), typed: String(word), after: Words.context(before: word, in: text.before), ending: nil)
        }
        learnPending()
    }

    private mutating func count(
        _ word: String, after context: (previous: String?, earlier: String?), trailing: Int = 0,
        apostrophe: Corrector.Apostrophe? = nil
    ) {
        guard let corrector, !word.contains(" ") else { return }
        history.count(
            EditHistory.Word(
                text: word, end: text.owned - trailing, previous: context.previous,
                earlier: context.earlier, app: corrector.app, apostrophe: apostrophe), in: learner)
    }

    private mutating func settle(
        _ word: String, typed: String, after context: (previous: String?, earlier: String?), ending: Tap?,
        apostrophe: Corrector.Apostrophe? = nil
    ) {
        count(word, after: context, apostrophe: apostrophe)
        tally.words += word.split(separator: " ").count
        hold(word, typed: typed, ending: ending)
    }

    /// Ranks what a space would check now, whether this word and the last were one ("a out" → "about"), so the
    /// rankings are cached by the time the space comes.
    func rankJoin() {
        guard correcting, let pending else { return }
        let text = self.text.before
        let word = Words.current(in: text)
        guard !word.isEmpty, Words.isCorrectable(word, in: text) else { return }
        _ = join(
            TypedWord(String(word), taps: typing.letters, previous: Words.previous(before: word, in: text)),
            after: pending, in: text)
    }

    /// Whether the space between the last word and this one was really a letter you missed ("a out" → "about").
    private func join(_ typed: TypedWord, after pending: PendingWord, in text: String) -> (
        word: String, space: Tap, context: (previous: String?, earlier: String?)
    )? {
        guard let corrector, let space = pending.ending, pending.taps.count == pending.typed.count else { return nil }
        let head = String(text.dropLast(typed.text.count))
        guard head.hasSuffix(pending.word + " ") else { return nil }
        let firstText = Words.current(in: String(head.dropLast()))
        guard firstText == pending.word[...] else { return nil }
        let context = Words.context(before: firstText, in: String(head.dropLast()))
        let first = TypedWord(pending.typed, taps: pending.taps, previous: context.previous)
        guard
            let joined = corrector.joined(
                first, space: space, TypedWord(typed.text, taps: typed.taps, previous: pending.word.lowercased()))
        else { return nil }
        return (written(Words.matchCase(joined, to: Substring(pending.typed))), space, context)
    }

    /// A second space right after a word: whether the first one was really the word's last letter ("jo" → "job").
    mutating func joinBack(space: Tap, in document: some TextDocument) -> Bool {
        guard correcting, let corrector, let pending, let end = pending.ending,
            pending.taps.count == pending.typed.count,
            self.text.owned >= pending.word.count + 1
        else { return false }
        let text = self.text.before
        let head = String(text.dropLast())
        guard text.hasSuffix(pending.word + " "), Words.current(in: head) == pending.word[...] else { return false }
        let context = Words.context(before: Words.current(in: head), in: head)
        guard
            let joined = corrector.joined(
                TypedWord(pending.typed, taps: pending.taps, previous: context.previous), space: end, nil)
        else { return false }
        let word = written(Words.matchCase(joined, to: Substring(pending.typed)))
        write(word + " ", replacing: pending.word.count + 1, in: document)
        let period = settings.periodShortcut && traits.smartPunctuation && Self.endsSentenceable(text)
        revert = Revert(original: pending.typed + (period ? "." : " "), replacement: word, trailing: " ")
        count(word, after: context, trailing: 1)
        learner?.changeMemory { $0.unrecordSpaceAfterSpace(keepingKey: false) }
        tally.corrected += 1
        self.pending = PendingWord(
            word: word, typed: word, taps: pending.taps + [end], retyped: pending.retyped, ending: space)
        return true
    }

    private mutating func hold(_ word: String, typed: String, ending: Tap? = nil) {
        learnPending()
        pending = PendingWord(word: word, typed: typed, taps: typing.letters, retyped: typing.retyped, ending: ending)
    }

    mutating func learnPending() {
        if let pending { learner?.learn(pending.samples) }
        pending = nil
    }

    mutating func recordTap(_ tap: Tap, for letter: String) {
        if let pending, text.before.hasSuffix(pending.word) { self.pending = nil }
        typing.add(tap, for: letter, on: corrector?.grid)
    }

    /// A delete that took no letter of the word in progress may have gone back into the word before it: that word is in
    /// progress again (its taps come back to be erased and retyped), or broken, and either way no longer kept.
    mutating func eraseTap() {
        guard !typing.eraseLast(), let pending else { return }
        let current = Words.current(in: text.before)
        let inProgress = current == pending.word[...]
        guard
            inProgress
                || !Substring(text.before).dropLast(while: { !Words.isWordCharacter($0) }).hasSuffix(pending.word)
        else { return }
        if inProgress, pending.taps.count == pending.word.count {
            typing.letters = pending.taps
            typing.retyped = pending.retyped
            if let ending = pending.ending { typing.erased[typing.letters.count] = ending }
        }
        self.pending = nil
    }

    /// The word suggestions, or the answer to a calculation the caret ends, alone; then the word ends as typed
    /// (`commitWord`), since the bar shows no correction.
    mutating func refreshSuggestions() {
        refreshWordSuggestions()
        guard panel == nil, showsSuggestions, text.selected.isEmpty, let calculation else { return }
        suggestions = [calculation]
        emojiSuggestions = []
    }

    private mutating func refreshWordSuggestions() {
        suggestionsAreStale = false
        emojiSuggestions = []
        guard panel == nil else {
            suggestions = []
            return
        }
        let text = self.text.before
        let (word, tail) = suggested
        suggestions = snippetSuggestions
        guard suggestions.isEmpty else { return }
        guard predicts, isWords(self.text.selected) else {
            suggestions = []
            return
        }
        suggestionsBefore = String(text[..<word.startIndex])
        let whole = word + (self.text.selected.isEmpty ? "" : tail)
        let named = whole.isEmpty && text.hasSuffix(" ") ? Words.current(in: String(text.dropLast())) : whole
        emojiSuggestions = emojiCatalog?.suggestions(for: String(named), history: emojiHistory, limit: 30) ?? []
        if let swiped = swipedWord {
            suggestions = swiped.alternatives
            return
        }
        guard let corrector else {
            suggestions = []
            return
        }
        let typed = TypedWord(
            String(whole), taps: tail.isEmpty ? typing.letters : [], previous: Words.previous(before: word, in: text))
        defer { suggestions = suggestions.map { Suggestion(written($0.text), $0.kind) } }
        if let revert, revert.isOffered(before: text) {
            let completions = corrector.suggestions(for: typed, correcting: false, guessing: false).dropFirst()
            suggestions = [Suggestion(revert.offeredText, .revert)] + completions
        } else if whole.isEmpty {
            let context = Words.context(before: word, in: text)
            suggestions = corrector.predictions(after: context.previous, earlier: context.earlier, context: text).map {
                prediction in
                var prediction = prediction
                switch shift {
                case .off: break
                case .on: prediction.text = prediction.text.prefix(1).uppercased() + prediction.text.dropFirst()
                case .locked: prediction.text = prediction.text.uppercased()
                }
                return prediction
            }
        } else {
            let line = suggestionsBefore + whole
            let correcting = traits.allowsCorrection && Words.isCorrectable(Words.current(in: line), in: line)
            suggestions = corrector.suggestions(
                for: typed, context: suggestionsBefore, correcting: correcting,
                applying: settings.autoCorrection && isTyping, guessing: true)
        }
    }
}

final class SuggestionRevision: Sendable {}

/// A copy of the engine with a corrector of its own: nothing else references it, so it may rank on any thread.
public struct SuggestionJob: @unchecked Sendable {
    fileprivate var engine: TypingEngine

    public mutating func run() {
        engine.refreshSuggestions()
        engine.rankJoin()
    }
}
