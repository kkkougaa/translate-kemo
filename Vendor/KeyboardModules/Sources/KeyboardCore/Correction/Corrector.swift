public final class Corrector {
    public let source: any CandidateSource
    public let network: Network?
    public var replacements: [String: String] = [:] {
        didSet { version += 1 }
    }
    public var names: [String: String] = [:] {
        didSet { version += 1 }
    }
    public private(set) var version = 0
    /// What you've taught it, changed only through `record`, `forget` and `changeMemory`, which change it in place: a
    /// property observer here would copy all of it on every change.
    public private(set) var memory = TypingMemory()
    public var app: String? {
        didSet { if app != oldValue { forgetRankings() } }
    }
    public var grid = KeyGrid.standard {
        didSet {
            if !grid.isSame(as: oldValue) {
                letterKeys = nil
                forgetRankings()
            }
        }
    }

    let lexicon: Lexicon?
    /// How many of the words in `memory` the lexicon doesn't know, counted once and then kept up to date.
    private var novel: Int?
    private var typedIndex: Vocabulary.TypedIndex?
    /// The words you've typed that the lexicon lacks, as a lexicon of their own, so taps search them as they search it.
    private var ownWords: Lexicon?
    private var rankings: [Ranking: [Candidate]] = [:]
    private var keyShares: [String: [Double]] = [:]
    private var generation = SuggestionRevision()
    /// The network's last reading: the tokens before the text, the one it began reading at, and what it read.
    private var reading: (tokens: [Int], start: Int, state: Network.State, next: Network.Next)?
    private var unknown: Double?
    private var letterKeys: LetterKeys?

    /// A word as typed, or as one you're still typing, each ranked on its own.
    private struct Reading: Hashable {
        var word: String
        var isCompletion: Bool
    }

    private struct Ranking: Hashable {
        var typed: TypedWord
        var alone: Bool
        var inRun: Bool
    }

    /// With a `Lexicon` as its source, the corrector decodes your taps against your own touch model and words;
    /// any other source (like `UITextChecker`) only corrects spelling. The `Network` tells it what words come next.
    public init(source: any CandidateSource, network: Network? = nil) {
        self.source = source
        self.network = network
        self.lexicon = source as? Lexicon
    }

    /// A corrector with the same words, touches and grid, and caches of its own.
    func snapshot() -> Corrector {
        let copy = Corrector(source: source, network: network)
        copy.reading = reading
        copy.unknown = unknown
        copy.letterKeys = letterKeys
        copy.replacements = replacements
        copy.names = names
        copy.version = version
        copy.memory = memory
        copy.app = app
        copy.grid = grid
        copy.novel = novel
        copy.ownWords = ownWords
        copy.rankings = rankings
        copy.keyShares = keyShares
        copy.generation = generation
        return copy
    }

    /// Keeps what a snapshot ranked, if this corrector's words, touches and grid haven't changed since.
    func adopt(_ snapshot: Corrector) -> Bool {
        guard snapshot.generation === generation, snapshot.version == version else { return false }
        reading = snapshot.reading ?? reading
        unknown = unknown ?? snapshot.unknown
        rankings.merge(snapshot.rankings) { mine, _ in mine }
        keyShares.merge(snapshot.keyShares) { mine, _ in mine }
        if novel == nil { novel = snapshot.novel }
        if ownWords == nil { ownWords = snapshot.ownWords }
        return true
    }

    func forgetContext() {
        reading = nil
        forgetRankings()
    }

    /// Counts a word you kept, after the one before it.
    public func record(_ word: String, after previous: String?, earlier: String? = nil) {
        record(word, after: previous, earlier: earlier, in: app)
    }

    func record(_ word: String, after previous: String?, earlier: String?, in app: String?) {
        let total = memory.total
        memory.record(word, after: previous, earlier: earlier)
        if let app {
            if memory.apps == nil { memory.apps = [:] }
            memory.apps?[app, default: AppWords()].record(Words.plain(word), after: previous.map(Words.plain))
        }
        recount(word, by: 1, since: total)
        if memory.total == total + 1 {
            typedIndex?.record(word, after: previous, count: memory.counts[Words.plain(word), default: 0])
        } else {
            typedIndex = nil
        }
    }

    /// Takes back one count of a word you didn't keep after all.
    public func forget(_ word: String, after previous: String?, earlier: String? = nil) {
        forget(word, after: previous, earlier: earlier, in: app)
    }

    func forget(_ word: String, after previous: String?, earlier: String?, in app: String?) {
        let total = memory.total
        memory.forget(word, after: previous, earlier: earlier)
        if let app { memory.apps?[app]?.forget(Words.plain(word), after: previous.map(Words.plain)) }
        recount(word, by: -1, since: total)
        typedIndex = nil
    }

    /// Any other change to what's learned, or a memory in its place.
    public func changeMemory(_ change: (inout TypingMemory) -> Void) {
        let counts = memory.counts
        let kept = memory.kept
        version += 1
        change(&memory)
        if memory.counts != counts {
            novel = nil
            ownWords = nil
        } else if memory.kept != kept {
            ownWords = nil
        }
        typedIndex = nil
        forgetRankings()
    }

    /// The words you type that a dictation may become (`Vocabulary.TypedIndex`), read from `memory` once and then kept up
    /// to date as you type.
    public var typedWords: Vocabulary.Typed {
        guard let lexicon else { return Vocabulary.Typed() }
        if typedIndex == nil { typedIndex = Vocabulary.TypedIndex(memory, lexicon: lexicon) }
        return typedIndex!.typed
    }

    private func recount(_ word: String, by step: Int, since total: Int) {
        let own = lexicon?.logProbability(of: Words.plain(word)) == nil
        if memory.total == total + step, let count = novel {
            novel = own ? count + step : count
        } else if memory.total != total {
            novel = nil
        }
        if own || memory.total != total + step { ownWords = nil }
        forgetRankings()
    }

    private func forgetRankings() {
        rankings = [:]
        keyShares = [:]
        generation = SuggestionRevision()
    }

    public func setReplacements(_ pairs: [(shortcut: String, phrase: String)]) {
        replacements = Dictionary(pairs.map { ($0.shortcut.lowercased(), $0.phrase) }) { first, _ in first }
    }

    /// Contact names from `UILexicon` include everyday words ("A", "My", "The"). Typed lowercase, those mean the word,
    /// so a name the lexicon spells lowercase is left out.
    public func setNames(_ words: [String]) {
        let names = words.filter { lexicon?.canonical($0) != $0.lowercased() }
        self.names = Dictionary(names.map { ($0.lowercased(), $0) }) { first, _ in first }
    }

    public func learn(_ samples: [TapSample]) {
        memory.touches.learn(samples, on: grid)
        version += 1
        forgetRankings()
    }

    /// `context` is the text before the word, when known.
    public func correction(for word: TypedWord, context: String? = nil, guessing: Bool = true) -> String? {
        let text = Substring(word.text)
        let lower = word.text.lowercased()
        if let phrase = replacements[lower] { return phrase == word.text ? nil : phrase }
        if memory.isKept(lower) {
            guard guessing, let lexicon, names[lower] == nil, Words.ambiguousContractions[lower] != nil else {
                return nil
            }
            return contraction(of: word, in: lexicon, context: context).map { Words.matchCase($0, to: text) }
        }
        if let name = names[lower] {
            return word.text == name || word.text == word.text.uppercased() ? nil : name
        }
        guard guessing else { return nil }
        if let (head, rest) = elided(word) {
            return correction(for: rest, context: context, guessing: guessing).map { head + $0 }
        }
        if let restored = elision(missing: word) { return Words.matchCase(restored, to: text) }
        let named = word.text.contains(where: \.isUppercase) && word.previous != ""
        if memory.count(of: lower) == 0, !named, let split = missedSpaces(word, context: context),
            split.odds >= Self.splitLogOdds
        {
            return split.words
        }
        guard !Words.isNumberLed(word.text) else { return nil }
        if let lexicon {
            let ranked = inContext(ranked(word), word, context: context, lexicon)
            guard let best = ranked.first(where: { !$0.isCompletion }) else { return nil }
            if best.isLiteral || best.word.lowercased().filter({ $0 != "'" }) == lower {
                if let contraction = contraction(of: word, in: lexicon, context: context) {
                    return Words.matchCase(contraction, to: text)
                }
                if !best.isLiteral,
                    Words.ambiguousContractions[lower] != nil
                        || network?.personal == true && memory.count(of: lower) > 1
                {
                    return nil
                }
            }
            guard best.word != word.text else { return nil }
            if best.isLiteral { return lexicon.canonical(lower) == best.word && best.word != lower ? best.word : nil }
            if isKnown(word), let literal = ranked.first(where: \.isLiteral),
                literal.logLikelihood >= best.logLikelihood,
                literal.logLikelihood >= best.logLikelihood + Self.nearTouchLogOdds
                    || best.logPosterior - literal.logPosterior < Self.contextLogOdds
            {
                return nil
            }
            return Words.matchCase(best.word, to: text)
        }
        guard !source.isWord(word.text), let guess = source.guesses(for: word).first else { return nil }
        return Words.matchCase(guess, to: text)
    }

    /// `context` is the text before the word, when known.
    func suggestions(
        for word: TypedWord, context: String? = nil, correcting: Bool, applying: Bool = true, guessing: Bool
    ) -> [Suggestion] {
        let typed = Substring(word.text)
        var seen: Set<String> = [word.text.lowercased()]
        var alternatives: [Suggestion] = []
        if word.text.contains(" ") {
            let words = correcting && guessing ? split(word, context: context) : nil
            return [Suggestion(word.text, .literal)] + (words.map { [Suggestion($0, .candidate)] } ?? [])
        }
        if correcting, let correction = correction(for: word, context: context, guessing: guessing),
            correction.lowercased() == word.text.lowercased()
                ? correction != word.text : seen.insert(correction.lowercased()).inserted
        {
            alternatives.append(Suggestion(correction, applying ? .correction : .candidate))
        }
        func add(_ candidates: some Sequence<String>, as kind: Suggestion.Kind) {
            for candidate in candidates where alternatives.count < 2 {
                let text = Words.matchCase(candidate, to: typed)
                if seen.insert(text.lowercased()).inserted { alternatives.append(Suggestion(text, kind)) }
            }
        }
        if correcting, guessing, let split = split(word, context: context) { add([split], as: .candidate) }
        if Words.isNumberLed(word.text) { return [Suggestion(word.text, .literal)] + alternatives }
        if lexicon != nil {
            add(completions(for: word, context: context), as: .candidate)
        } else {
            add(names(startingWith: word.text).sorted(), as: .candidate)
            add(memory.completions(for: word.text), as: .candidate)
            add(source.completions(for: word.text), as: .candidate)
            if guessing, alternatives.count < 2 { add(source.guesses(for: word), as: .candidate) }
        }
        return [Suggestion(word.text, .literal)] + alternatives
    }

    func predictions(after previous: String?, earlier: String?, context: String) -> [Suggestion] {
        var seen: Set<String> = []
        var words =
            TypingMemory.contexts(previous, earlier).reversed().flatMap(memory.predictions(after:))
            + source.predictions(after: context)
        if let lexicon {
            let expected = expected(after: context)
            let predict = languageModel(lexicon).predictor(after: previous, earlier: earlier, expected: expected)
            let likeliest = (expected?.likeliest(12) ?? []).map { lexicon.canonical($0) ?? $0 }
            words = (words + likeliest + lexicon.mostFrequent(count: 6))
                .map { ($0, predict($0)) }
                .sorted { $0.1 > $1.1 }
                .map(\.0)
        }
        return
            words
            .filter { seen.insert($0.lowercased()).inserted }
            .prefix(3)
            .map { Suggestion($0, .candidate) }
    }

    private func names(startingWith prefix: String) -> [String] {
        let lower = prefix.lowercased()
        return names.filter { $0.key.count > lower.count && $0.key.hasPrefix(lower) }.map(\.value)
    }

    /// What the word you're typing may become, likeliest first: the decoder's readings of your taps, the words likely
    /// to come next and your contacts' names, each scored by your taps, by the next-word model and, once a letter is
    /// typed over the bundled network, by a tenth of its own log frequency, since Apple's bar leans on how common a word
    /// is. A network fine-tuned on your typing leaves that out: it knows how common words are for you, and the lexicon's
    /// counts only pull against it (on one person's held-out typing the bar's two completions after one letter held the
    /// word 68.7% of the time without them, 67.8% with, where "good n" offered "not" over "night"). A name the model
    /// knows no better counts as one word of the lexicon's, so "m" offers "my" before a contact called "M3". `context` is
    /// the text before the word.
    func completions(for typed: TypedWord, context: String?) -> [String] {
        guard let lexicon else { return [] }
        let earlier = context.flatMap { Words.context(before: $0[$0.endIndex...], in: $0).earlier }
        let expected = context.flatMap(expected(after:))
        let model = languageModel(lexicon)
        let predict = model.predictor(after: typed.previous, earlier: earlier, expected: expected)
        let taps = evidence(for: typed, touches: memory.touches)
        let literal = typed.text.lowercased()
        var fits = Dictionary(ranked(typed).filter { !$0.isLiteral }.map { ($0.word, $0.logLikelihood) }) { first, _ in
            first
        }
        let following =
            TypingMemory.contexts(typed.previous, earlier).flatMap(memory.predictions(after:))
            .filter { $0.lowercased().hasPrefix(literal) }
            + (expected?.likeliest(24, startingWith: typed.text) ?? []).map { lexicon.canonical($0) ?? $0 }
            + names(startingWith: typed.text)
        for word in following where fits[word] == nil && word.lowercased() != literal {
            fits[word] = Decoder.logLikelihood(
                of: word, given: taps, touches: memory.touches, on: letters(lexicon), completing: true)
        }
        let name = -Math.log(Double(lexicon.wordCount))
        let frequency = literal.isEmpty || network?.personal == true ? 0 : 0.1
        func score(_ word: String, _ fit: Double) -> Double {
            fit + max(predict(word), names[word.lowercased()] == word ? name : -.infinity) + frequency
                * Math.log(model.lexical(word))
        }
        return fits.filter { $0.value > -.infinity }
            .map { ($0.key, score($0.key, $0.value)) }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
            .map(\.0)
    }

    /// What the network expects after `text`. It goes on from what it read for the text before when this text only adds
    /// to it, while it has read at most twice `Network.window` tokens since it began, as long as the windows it learned
    /// from, and otherwise begins again at the last `Network.window` tokens, so a long text costs a fresh reading once
    /// every `Network.window` words rather than at every word.
    func expected(after text: String) -> Network.Next? {
        guard let network, let lexicon else { return nil }
        let tokens = network.tokens(before: text)
        if let reading, reading.tokens == tokens { return reading.next }
        let (start, state) =
            if let reading, tokens.count - reading.start <= 2 * Network.window, tokens.starts(with: reading.tokens) {
                (reading.start, network.read(tokens[reading.tokens.count...], from: reading.state))
            } else {
                (
                    max(tokens.count - Network.window, 0),
                    network.read(tokens.suffix(Network.window), from: network.start)
                )
            }
        let next = next(at: state, network, lexicon)
        reading = (tokens, start, state, next)
        return next
    }

    private func next(at state: Network.State, _ network: Network, _ lexicon: Lexicon) -> Network.Next {
        let unknown =
            unknown ?? 1
            - (Network.specials.count..<network.words).reduce(0) {
                $0 + (lexicon.logProbability(of: network.spelling(of: $1)).map(Math.exp) ?? 0)
            }
        self.unknown = unknown
        return Network.Next(
            network: network, logProbabilities: network.logProbabilities(at: state), unknown: max(unknown, .ulpOfOne))
    }

    /// The words Check Spelling underlines: words with no digits that aren't in the lexicon (nor its possessive),
    /// a name, a text replacement or a word you've kept.
    public func misspellings(in text: String) -> [Range<String.Index>] {
        text.split { !Words.isWordCharacter($0) }
            .map { $0.drop(while: Words.apostrophes.contains).dropLast(while: Words.apostrophes.contains) }
            .filter {
                !$0.isEmpty && !$0.contains(where: \.isNumber) && !isSpelled(String($0.map { $0 == "’" ? "'" : $0 }))
            }
            .map { $0.startIndex..<$0.endIndex }
    }

    private func isSpelled(_ word: String) -> Bool {
        let lower = word.lowercased()
        if source.isWord(word) || memory.isKept(lower) || names[lower] != nil || replacements[lower] != nil {
            return true
        }
        return lower.hasSuffix("'s") && source.isWord(String(word.dropLast(2)))
    }
}

extension Corrector {
    struct Candidate {
        var word: String
        var logLikelihood: Double
        var logPosterior: Double
        var isCompletion: Bool
        var isLiteral: Bool
    }

    /// Candidates for what you meant, likeliest first. `alone` leaves out the words you've typed, so only the lexicon
    /// and your touches speak; `inRun` reads a word out of a longer run (`split`), which needs whole words, not
    /// completions.
    func ranked(_ typed: TypedWord, alone: Bool = false, inRun: Bool = false) -> [Candidate] {
        let key = Ranking(typed: typed, alone: alone, inRun: inRun)
        if let cached = rankings[key] { return cached }
        let candidates = rank(typed, alone: alone, inRun: inRun)
        rankings[key] = candidates
        return candidates
    }

    private func rank(_ typed: TypedWord, alone: Bool, inRun: Bool) -> [Candidate] {
        guard let lexicon, !typed.text.isEmpty else { return [] }
        let words = alone ? TypingMemory() : memory
        let model =
            alone
            ? LanguageModel(lexicon: lexicon, memory: words, letters: letters(lexicon).letters)
            : languageModel(lexicon)
        let taps = evidence(for: typed, touches: memory.touches)
        let literal = typed.text.lowercased()
        var candidates: [Reading: Candidate] = [:]
        func consider(_ word: String, logLikelihood: Double, isCompletion: Bool) {
            let lower = word.lowercased()
            let isLiteral = lower == literal
            let reading = Reading(word: lower, isCompletion: isCompletion && !isLiteral)
            let score = logLikelihood + model.logProbability(word, after: typed.previous)
            guard score > -.infinity, score > candidates[reading]?.logPosterior ?? -.infinity else { return }
            candidates[reading] = Candidate(
                word: word, logLikelihood: logLikelihood, logPosterior: score, isCompletion: reading.isCompletion,
                isLiteral: isLiteral)
        }
        let keys = letters(lexicon)
        func likelihood(_ word: String, completing: Bool = false) -> Double {
            Decoder.logLikelihood(of: word, given: taps, touches: memory.touches, on: keys, completing: completing)
        }
        for result in Decoder(lexicon: lexicon).decode(taps, budget: inRun ? Decoder.wordBudget : Decoder.budget) {
            consider(
                result.word, logLikelihood: likelihood(result.word, completing: result.isCompletion),
                isCompletion: result.isCompletion)
        }
        let literalWord = lexicon.canonical(literal) ?? typed.text
        consider(literalWord, logLikelihood: likelihood(literalWord), isCompletion: false)
        for result in alone ? [] : Decoder(lexicon: ownWords(lexicon)).decode(taps, budget: Decoder.wordBudget) {
            if inRun {
                if !result.isCompletion {
                    consider(result.word, logLikelihood: likelihood(result.word), isCompletion: false)
                }
                continue
            }
            consider(result.word, logLikelihood: likelihood(result.word), isCompletion: false)
            consider(result.word, logLikelihood: likelihood(result.word, completing: true), isCompletion: true)
        }
        return candidates.values.sorted { $0.logPosterior > $1.logPosterior }
    }

    /// Candidates weighed on what the network expects after `context` too, as completions are, so "down to eart" reads
    /// "earth" where the word alone reads "heart". The touches' part of each score stays as it was.
    private func inContext(_ candidates: [Candidate], _ typed: TypedWord, context: String?, _ lexicon: Lexicon)
        -> [Candidate]
    {
        guard let context, let expected = expected(after: context) else { return candidates }
        let earlier = Words.context(before: context[context.endIndex...], in: context).earlier
        let predict = languageModel(lexicon).predictor(after: typed.previous, earlier: earlier, expected: expected)
        return candidates.map { candidate in
            var weighed = candidate
            weighed.logPosterior = candidate.logLikelihood + predict(candidate.word)
            return weighed
        }
        .sorted { $0.logPosterior > $1.logPosterior }
    }

    private func contraction(of word: TypedWord, in lexicon: Lexicon, context: String?) -> String? {
        let plain = word.text.lowercased()
        let letters = Array(plain)
        let ambiguous = Words.ambiguousContractions[plain] != nil
        if ambiguous && word.text.dropFirst().contains(where: \.isUppercase) { return nil }
        guard !letters.contains("'"),
            letters.indices.dropFirst().contains(where: {
                lexicon.isWord(String(letters[..<$0] + ["'"] + letters[$0...]))
            })
        else { return nil }
        let alone = ranked(word, alone: true)
        guard let literal = alone.first(where: \.isLiteral),
            let added = alone.first(where: {
                !$0.isCompletion && !$0.isLiteral && $0.word.lowercased().filter { $0 != "'" } == plain
            })
        else { return nil }
        var odds = added.logPosterior - literal.logPosterior
        if let context, let expected = expected(after: context) {
            let earlier = Words.context(before: context[context.endIndex...], in: context).earlier
            let model = LanguageModel(lexicon: lexicon, memory: TypingMemory(), letters: self.letters(lexicon).letters)
            let predict = model.predictor(after: word.previous, earlier: earlier, expected: expected)
            let contextual = added.logLikelihood + predict(added.word) - literal.logLikelihood - predict(literal.word)
            let personal =
                expected.network.personal && memory.count(of: plain) > 1
                && expected.network.id(of: plain) != nil && expected.network.id(of: added.word.lowercased()) != nil
            odds = ambiguous || personal ? contextual : max(odds, contextual)
        }
        guard odds + memory.apostropheLogOdds(for: plain) >= Self.apostropheLogOdds else { return nil }
        return added.word
    }

    struct Apostrophe: Sendable {
        let typed: String
        let initial: String
        let network: Network
        let state: Network.State
        let plain: Int
        let added: Int
        let spelling: String
        let logOdds: Double

        func reconsider(before following: String) -> String {
            guard let next = network.id(of: Words.plain(following).lowercased()) else { return initial }
            func score(_ word: Int) -> Double {
                Double(network.logProbabilities(at: network.read([word], from: state))[next])
            }
            let odds = logOdds + score(added) - score(plain)
            let margin = network.personal ? Corrector.apostropheLogOdds : Math.log(4)
            if odds >= margin { return Words.matchCase(spelling, to: typed[...]) }
            return odds <= -margin ? typed : initial
        }
    }

    func apostrophe(for typed: String, written: String, after context: String) -> Apostrophe? {
        let plain = typed.lowercased()
        guard let added = Words.ambiguousContractions[plain], !typed.dropFirst().contains(where: \.isUppercase),
            names[plain] == nil, replacements[plain] == nil,
            written == typed || Words.plain(written).lowercased() == added,
            let network, let spelling = lexicon?.canonical(added), let literal = network.id(of: plain),
            let contraction = network.id(of: added), let expected = expected(after: context), let state = reading?.state
        else { return nil }
        let odds =
            Double(expected.logProbabilities[contraction] - expected.logProbabilities[literal])
            + Decoder.apostropheLogProbability + memory.apostropheLogOdds(for: plain)
        return Apostrophe(
            typed: typed, initial: written, network: network, state: state, plain: literal, added: contraction,
            spelling: spelling, logOdds: odds)
    }

    /// A word whose part up to an apostrophe is a word of its own, French's "c'" in "c'est" and Italian's "dell'" in
    /// "dell'anno", split there, so the rest is read as the word it is. The lexicon lists the elided part, not every
    /// word it goes before.
    func elided(_ word: TypedWord) -> (head: String, rest: TypedWord)? {
        guard let lexicon, let cut = word.text.firstIndex(of: "'"), !lexicon.isWord(word.text) else { return nil }
        let head = String(word.text[...cut])
        let rest = String(word.text[word.text.index(after: cut)...])
        guard !rest.isEmpty, lexicon.isWord(head.lowercased()) else { return nil }
        return (
            head,
            TypedWord(
                rest, taps: word.taps.count >= rest.count ? word.taps.suffix(rest.count) : [], previous: word.previous)
        )
    }

    /// A word that stands on its own, which autocorrect replaces only when your touches fit the other word better: one
    /// you've kept, or a real word that, typed dead center on its keys, still reads as itself. Reading it with an
    /// apostrophe added ("its" → "it's"), or with a letter the same key holds ("schon" → "schön"), doesn't count
    /// against it, since the touches can't tell those apart.
    /// A word typed without its elision's apostrophe, as Italian's letters have no key for it: "dellinformazione"
    /// read as "dell'informazione", when that beats every reading of it as one word, as "dont" is read as "don't". An
    /// elision only comes before a vowel or h, so the word after it starts with one.
    func elision(missing word: TypedWord) -> String? {
        let letters = Array(word.text)
        guard let lexicon, letters.count >= 3, !letters.contains("'") else { return nil }
        let cuts = (1..<(letters.count - 1)).filter { lexicon.isWord(String(letters[..<$0]).lowercased() + "'") }
        guard !cuts.isEmpty, !isKnown(word), let whole = ranked(word).first(where: { !$0.isCompletion }) else {
            return nil
        }
        let taps = word.taps.count == letters.count ? word.taps : []
        let readings = cuts.compactMap { cut -> (word: String, logPosterior: Double)? in
            let head = String(letters[..<cut]) + "'"
            guard let prior = lexicon.logProbability(of: head.lowercased()) else { return nil }
            let rest = TypedWord(
                String(letters[cut...]), taps: taps.isEmpty ? [] : Array(taps[cut...]), previous: word.previous)
            guard
                let read = ranked(rest).first(where: {
                    !$0.isCompletion && lexicon.isWord($0.word.lowercased()) && Self.takesElision($0.word)
                })
            else { return nil }
            return (head + read.word, prior + read.logPosterior)
        }
        guard let best = readings.max(by: { $0.logPosterior < $1.logPosterior }), best.logPosterior > whole.logPosterior
        else { return nil }
        return best.word
    }

    /// Whether a word starts with a vowel or h, accented or not (é, œ), read off its first letter's Unicode name.
    static func takesElision(_ word: String) -> Bool {
        guard let name = word.lowercased().unicodeScalars.first?.properties.name else { return false }
        let letter = name.split(separator: " ").dropFirst(3).first
        return name.hasPrefix("LATIN SMALL L")
            && letter.map { ["A", "E", "I", "O", "U", "Y", "H", "OE", "AE"].contains($0) } == true
    }

    func isKnown(_ word: TypedWord) -> Bool {
        if memory.isKept(word.text) { return true }
        if let (_, rest) = elided(word) { return isKnown(rest) }
        guard lexicon?.isWord(word.text) == true || memory.count(of: word.text) > 1 else { return false }
        guard let lexicon else { return true }
        let keys = letters(lexicon)
        let centers = word.text.map { character in
            let label = keys.key(of: character) ?? String(character).lowercased()
            let frame = grid.frame(of: label)
            return Tap(x: frame?.midX ?? 0, y: frame?.midY ?? 0, key: label)
        }
        guard let perfect = ranked(TypedWord(word.text, taps: centers), alone: true).first(where: { !$0.isCompletion }),
            !perfect.isLiteral
        else { return true }
        return perfect.word.contains("'") || perfect.word.map(keys.key(of:)) == word.text.map(keys.key(of:))
    }

    /// What each tap says about the letter it meant: where it landed, or for a word typed without its taps (one you went
    /// back to), only the key it hit (`shares`). A space tap may have meant a letter too. Each letter is read on the key
    /// that holds it (`LetterKeys`).
    func evidence(for typed: TypedWord, touches: TouchModel) -> [TapEvidence] {
        guard let lexicon else { return [] }
        let letters = Array(typed.text)
        let tapped = typed.taps.count == letters.count
        let bounds = grid.bounds
        let stray = -Math.log(bounds.width * bounds.height)
        let keys = touches.layout(grid)
        let held = self.letters(lexicon)
        return letters.indices.map { index in
            guard let label = held.key(of: letters[index]), grid.frame(of: label) != nil else {
                return .exact(held.place(of: letters[index]), of: held.letters.count)
            }
            guard tapped else {
                return TapEvidence(letters: Array(shares(of: label).prefix(held.letters.count)), stray: stray)
            }
            let tap = typed.taps[index]
            let likelihoods = held.keys.map { key in
                key.flatMap { keys.logLikelihood(x: tap.x, y: tap.y, for: $0) } ?? -.infinity
            }
            return TapEvidence(letters: likelihoods, stray: stray, point: Tap(x: tap.x, y: tap.y, key: label))
        }
    }

    /// The lexicon's letters on the grid as it is now.
    func letters(_ lexicon: Lexicon) -> LetterKeys {
        if let letterKeys { return letterKeys }
        let keys = LetterKeys(lexicon, on: grid)
        letterKeys = keys
        return keys
    }

    /// How well a tap known only by the key it hit fits each of the lexicon's letters' keys, then the space bar: it may
    /// have landed anywhere on that key, so each key counts by its share of the taps landing there against the hit key's
    /// own, at the hit key's center.
    func shares(of hit: String) -> [Double] {
        if let cached = keyShares[hit] { return cached }
        guard let frame = grid.frame(of: hit) else { return [] }
        let keys = memory.touches.layout(grid)
        let cell = grid.cell(of: frame)
        let steps = 5
        let points = (0..<(steps * steps)).map { step -> (Double, Double) in
            let column = Double(step / steps) + 0.5
            let row = Double(step % steps) + 0.5
            return (cell.x + column * cell.width / Double(steps), cell.y + row * cell.height / Double(steps))
        }
        func mass(_ label: String) -> Double {
            points.reduce(-Double.infinity) {
                Math.logSumExp($0, keys.logLikelihood(x: $1.0, y: $1.1, for: label) ?? -.infinity)
            }
        }
        let center = keys.logLikelihood(x: frame.midX, y: frame.midY, for: hit) ?? 0
        let own = mass(hit)
        let labels = lexicon.map { letters($0).keys } ?? []
        let result = (labels + [" "]).map { $0.map { center + mass($0) - own } ?? -.infinity }
        keyShares[hit] = result
        return result
    }

    private func ownWords(_ lexicon: Lexicon) -> Lexicon {
        if let ownWords { return ownWords }
        let words = Lexicon(
            counts: memory.familiar.filter { lexicon.logProbability(of: $0) == nil }.map {
                (word: $0, count: Double(max(memory.count(of: $0), 1)))
            },
            letters: lexicon.letters)
        ownWords = words
        return words
    }

    func languageModel(_ lexicon: Lexicon) -> LanguageModel {
        let novel = novel ?? LanguageModel.novel(in: memory, lexicon: lexicon)
        self.novel = novel
        return LanguageModel(
            lexicon: lexicon, memory: memory, novel: novel, app: app.flatMap { memory.apps?[$0] },
            letters: letters(lexicon).letters)
    }
}

extension Corrector {
    /// The word a space tap spelled if it meant a letter: between two words ("a out" → "about"), or with one side
    /// missing when it was a stray space before a word ("ut" → "but") or after one ("jo" → "job").
    func joined(_ first: TypedWord?, space: Tap, _ second: TypedWord?) -> String? {
        let parts = [first, second].compactMap { $0 }
        guard let lexicon, !parts.isEmpty, parts.allSatisfy({ !$0.text.isEmpty && $0.taps.count == $0.text.count }),
            case let keys = memory.touches.layout(grid),
            let asSpace = keys.logLikelihood(x: space.x, y: space.y, for: " "),
            let letter = letters(lexicon).keys.compactMap({ $0 }).filter({ $0 != "'" }).max(by: {
                keys.logLikelihood(x: space.x, y: space.y, for: $0) ?? -.infinity < keys.logLikelihood(
                    x: space.x, y: space.y, for: $1) ?? -.infinity
            })
        else { return nil }
        let together = TypedWord(
            (first?.text ?? "") + letter + (second?.text ?? ""),
            taps: (first?.taps ?? []) + [space] + (second?.taps ?? []),
            previous: first?.previous ?? second?.previous)
        guard
            let word = ranked(together).first(where: {
                !$0.isCompletion && (lexicon.isWord($0.word) || memory.count(of: $0.word) > 1)
            })
        else { return nil }
        var apart = 0.0
        var apartLikelihood = asSpace
        for (index, part) in parts.enumerated() {
            let previous = index == 0 && first == nil ? "" : part.previous
            guard
                let best = ranked(TypedWord(part.text, taps: part.taps, previous: previous)).first(where: {
                    !$0.isCompletion
                })
            else { return nil }
            apart += best.logPosterior
            apartLikelihood += best.logLikelihood
        }
        apart += asSpace
        if parts.count == 1 {
            let secondSpace = languageModel(lexicon).next(after: "")[" "] ?? 0.5
            apart += Math.log(secondSpace)
            if word.logPosterior + Math.log(1 - secondSpace) <= apart { return nil }
        } else if word.logPosterior <= apart {
            return nil
        }
        if parts.allSatisfy(isKnown), word.logLikelihood <= apartLikelihood { return nil }
        return word.word
    }
}

extension Corrector {
    /// The words a run of taps spells when its spaces went astray ("freatvday" → "great day", "iloveyou" → "I love you",
    /// "ab out" → "about", "1hrbut" → "1hr but"), each word read from its own taps after the word before it, with any typo
    /// of its own. Between two words the space may have been typed, missed, or hit as a letter whose key touches the
    /// space bar, as likely as the tap fits where your space taps land; a space tap inside a word may have meant a
    /// letter. A run led by a number
    /// starts with it, with any letters after it a word read as typed ("1hr", "2pm"). Only the likeliest words up to each
    /// point go on, so each word is read once and stays cached as the taps after it come in. A single word is read as
    /// several only when that's likelier than every reading of its taps as one known word.
    func split(_ typed: TypedWord, context: String? = nil) -> String? {
        missedSpaces(typed, context: context)?.words
    }

    /// The words a run spells when a tap on a key touching the space bar meant the space ("winnfirst" → "win first"),
    /// each spelled out as typed, as the space applies them: which key a tap meant is read with Auto-Correction off too.
    func spacedOut(_ typed: TypedWord, context: String) -> String? {
        let named = typed.text.contains(where: \.isUppercase) && typed.previous != ""
        guard memory.count(of: typed.text.lowercased()) == 0, !memory.isKept(typed.text.lowercased()), !named,
            let split = missedSpaces(typed, context: context), split.odds >= Self.splitLogOdds,
            split.words.count(where: { $0 != " " }) < typed.text.count
        else { return nil }
        return split.words
    }

    /// The split and its log odds over the likeliest reading of the run as one word, a word nobody has typed included;
    /// none when it reads a typo, since only a run of words each spelled out is clearly a missed space, whether the space
    /// was missed or hit as a key touching the space bar.
    func missedSpaces(_ typed: TypedWord, context: String? = nil) -> (words: String, odds: Double)? {
        let letters = Array(typed.text)
        let spaced = letters.contains(" ")
        guard let lexicon, letters.count >= 3, grid.index(of: " ") != nil, spaced || !isKnown(typed),
            elided(typed) == nil
        else { return nil }
        let taps = aligned(typed.taps, to: letters)
        let keys = memory.touches.layout(grid)
        let model = languageModel(lexicon)
        let numbered = letters[0].isNumber
        let afterNumber =
            numbered
            ? context.flatMap { expected(after: $0) == nil ? nil : reading?.state }
                .flatMap { state in network.map { next(at: $0.read([Network.number], from: state), $0, lexicon) } }
            : nil
        let predictUnit = model.predictor(after: nil, earlier: nil, expected: afterNumber)
        func unitPrior(_ unit: String) -> Double { unit.isEmpty ? 0 : predictUnit(unit) }
        func isWord(_ word: String) -> Bool {
            lexicon.isWord(word) || memory.count(of: word) > 1 || memory.isKept(word)
        }
        /// A number and the word typed right after it, if any: a unit ("hr", "pm") or the start of a missed space.
        func number(_ range: Range<Int>) -> Candidate? {
            let text = String(letters[range])
            let unit = String(text.drop(while: \.isNumber))
            guard range.lowerBound == 0, text.first?.isNumber == true, unit.allSatisfy(\.isLetter) else { return nil }
            if unit.isEmpty {
                return Candidate(word: text, logLikelihood: 0, logPosterior: 0, isCompletion: false, isLiteral: true)
            }
            let word = TypedWord(
                unit, taps: taps.isEmpty ? [] : Array(taps[(range.upperBound - unit.count)..<range.upperBound]))
            let likelihood = Decoder.logLikelihood(
                of: unit, given: evidence(for: word, touches: memory.touches), touches: memory.touches,
                on: self.letters(lexicon))
            guard isWord(unit) else { return nil }
            return Candidate(
                word: text, logLikelihood: likelihood, logPosterior: likelihood + unitPrior(unit), isCompletion: false,
                isLiteral: true)
        }
        func meant(_ range: Range<Int>, after previous: String?) -> Candidate? {
            guard letters[range.lowerBound] != " ", letters[range.upperBound - 1] != " " else { return nil }
            if letters[range].contains(where: \.isNumber) { return number(range) }
            let word = TypedWord(
                String(letters[range]), taps: taps.isEmpty ? [] : Array(taps[range]), previous: previous)
            let ranked = ranked(word, inRun: true)
            guard let best = ranked.first(where: { !$0.isCompletion && isWord($0.word) }) else { return nil }
            let typedAlone =
                spaced && (range.lowerBound == 0 || letters[range.lowerBound - 1] == " ")
                && (range.upperBound == letters.count || letters[range.upperBound] == " ")
            guard typedAlone, !best.isLiteral, isKnown(word), let literal = ranked.first(where: \.isLiteral),
                literal.logLikelihood >= best.logLikelihood
            else { return best }
            return literal
        }
        /// A tap on the space bar or a key touching it, where a thumb that misses it lands, may have been the space
        /// between two words: this is how well it fits where your space taps land.
        func asSpace(_ index: Int) -> Double? {
            let label = self.letters(lexicon).key(of: letters[index]) ?? String(letters[index]).lowercased()
            guard grid.touches(label, " ") else { return nil }
            guard !taps.isEmpty else { return shares(of: label).last }
            return keys.logLikelihood(x: taps[index].x, y: taps[index].y, for: " ")
        }
        var runs: [Int: [Run]] = [0: [Run(words: [], likelihood: 0, score: 0)]]
        var finished: [Run] = []
        for start in letters.indices {
            for run in runs[start] ?? [] {
                for end in (start + 1)...min(letters.count, start + Self.longestWord) {
                    guard let word = meant(start..<end, after: run.words.last?.lowercased() ?? typed.previous) else {
                        continue
                    }
                    func extended(by logLikelihood: Double) -> Run {
                        Run(
                            words: run.words + [word.word],
                            likelihood: run.likelihood + word.logLikelihood + logLikelihood,
                            score: run.score + word.logPosterior + logLikelihood)
                    }
                    if end == letters.count {
                        if spaced || !run.words.isEmpty { Run.keep(extended(by: 0), in: &finished) }
                    } else {
                        Run.keep(extended(by: Decoder.editLogProbability), in: &runs[end, default: []])
                        if end + 1 < letters.count, let space = asSpace(end) {
                            Run.keep(extended(by: space), in: &runs[end + 1, default: []])
                        }
                    }
                }
            }
        }
        let alone = spaced ? nil : numbered ? number(letters.indices) : ranked(typed).first { !$0.isCompletion }
        let whole = spaced ? nil : numbered ? alone : ranked(typed).first { isWord($0.word) }
        func scored(_ run: Run) -> Double { inContext(run, typed, context, unit: unitPrior) }
        func scored(_ word: Candidate) -> Double {
            scored(Run(words: [word.word], likelihood: word.logLikelihood, score: word.logPosterior))
        }
        let likely = finished.filter { $0.score > (whole?.logPosterior ?? -.infinity) - Self.wordsAroundLogOdds }
        let wholeScore = likely.isEmpty ? -.infinity : whole.map(scored) ?? -.infinity
        guard
            let (best, score) = likely.map({ ($0, scored($0)) }).filter({ $0.1 > wholeScore }).max(by: { $0.1 < $1.1 })
        else { return nil }
        let words = best.words.joined(separator: " ")
        guard words.lowercased() != typed.text.lowercased() else { return nil }
        let plain = letters.indices.filter { letters[$0] != "'" }
        func spells(_ word: String, at position: Int) -> Bool {
            let spelling = Array(word.lowercased().filter { $0 != "'" })
            return position + spelling.count <= plain.count
                && zip(plain[position...], spelling).allSatisfy { String(letters[$0]).lowercased() == String($1) }
        }
        func spelledOut(_ words: ArraySlice<String>, at position: Int) -> Bool {
            guard let word = words.first else { return position == plain.count }
            guard spells(word, at: position) else { return false }
            let next = position + word.filter { $0 != "'" }.count
            return spelledOut(words.dropFirst(), at: next)
                || words.count > 1 && next < plain.count && asSpace(plain[next]) != nil
                    && spelledOut(words.dropFirst(), at: next + 1)
        }
        guard spelledOut(best.words[...], at: 0) else {
            return (Words.matchCase(words, to: Substring(typed.text)), -.infinity)
        }
        let one = alone.map(scored) ?? -.infinity
        return (Words.matchCase(words, to: Substring(typed.text)), score - one)
    }

    /// The words of a run with a key that's no part of a word where a space belonged ("great@day", "teh#best"), each
    /// read as if the space had been typed, when each such key touches the space bar and for its tap that's likelier
    /// than as typed. As typed, the tap meant the key it hit rather than the space bar, and the key runs two words into
    /// one the lexicon doesn't know, which you type as seldom as you've kept one (`LanguageModel.novelty`). None when
    /// what's between the keys is neither a word nor a typo of one, as in a handle, or you've kept the run. Without
    /// `correcting` (Auto-Correction off), each word stays as typed.
    func spaced(_ run: TypedWord, context: String, correcting: Bool) -> String? {
        let letters = Array(run.text)
        guard let lexicon, run.taps.count == letters.count, !memory.isKept(run.text) else { return nil }
        let keys = memory.touches.layout(grid)
        let novelty = languageModel(lexicon).novelty
        var words: [String] = []
        let parts = letters.indices.split(omittingEmptySubsequences: false) { !Words.isWordCharacter(letters[$0]) }
        for part in parts {
            if part.lowerBound > 0 {
                let tap = run.taps[part.lowerBound - 1]
                let stray = String(letters[part.lowerBound - 1])
                guard grid.touches(stray, " "), let space = keys.logLikelihood(x: tap.x, y: tap.y, for: " "),
                    let key = keys.logLikelihood(x: tap.x, y: tap.y, for: stray),
                    space + Math.log(1 - novelty) > key + Math.log(novelty)
                else { return nil }
            }
            let word = TypedWord(
                String(letters[part]), taps: Array(run.taps[part]),
                previous: words.last?.split(separator: " ").last?.lowercased() ?? run.previous)
            let known = isSpelled(word.text) || memory.count(of: word.text.lowercased()) > 1
            guard Words.isCorrectable(Substring(word.text), in: word.text) else { return nil }
            let corrected = correction(for: word, context: context + words.map { $0 + " " }.joined())
            guard known || corrected != nil else { return nil }
            words.append(correcting ? corrected ?? word.text : word.text)
        }
        return words.joined(separator: " ")
    }

    /// A run's taps, one per character, when its number was typed with taps or without (each digit stands in its own
    /// place, never read, since a number is read as typed), or none.
    private func aligned(_ taps: [Tap], to letters: [Character]) -> [Tap] {
        if taps.count == letters.count { return taps }
        guard taps.count == letters.count(where: { !$0.isNumber }) else { return [] }
        var rest = taps[...]
        return letters.map { $0.isNumber ? Tap(x: 0, y: 0, key: String($0)) : rest.removeFirst() }
    }

    /// A reading of a run so far: its words, how well they fit their taps, and that with each word's likelihood after the one before.
    struct Run {
        var words: [String]
        var likelihood: Double
        var score: Double

        static let kept = 3

        static func keep(_ run: Run, in runs: inout [Run]) {
            runs.insert(run, at: runs.firstIndex { $0.score < run.score } ?? runs.count)
            if runs.count > kept { runs.removeLast() }
        }
    }

    /// How well a reading fits its taps and the words before it, each word scored after the words before it, with the
    /// network's say when there is `context`, the text before the run.
    /// A number leading the run counts as its unit's `unit` (every reading of the run starts with the number, so the
    /// number's own odds cancel).
    func inContext(_ run: Run, _ typed: TypedWord, _ context: String?, unit: (String) -> Double) -> Double {
        guard let lexicon else { return run.score }
        let model = languageModel(lexicon)
        var previous = typed.previous
        var earlier = context.flatMap { Words.context(before: $0[$0.endIndex...], in: $0).earlier }
        var state = context.flatMap { expected(after: $0) == nil ? nil : reading?.state }
        var total = run.likelihood
        for word in run.words {
            let number = Words.isNumberLed(word)
            if number {
                total += unit(String(word.drop(while: \.isNumber)))
            } else {
                let next = state.flatMap { state in network.map { self.next(at: state, $0, lexicon) } }
                total += model.predictor(after: previous, earlier: earlier, expected: next)(word)
            }
            (earlier, previous) = (previous, word.lowercased())
            state = state.flatMap { state in
                network.map {
                    $0.read(
                        [number ? Network.number : $0.id(of: Words.plain(word).lowercased()) ?? Network.unknown],
                        from: state)
                }
            }
        }
        return total
    }

    static let longestWord = 20
    /// How much likelier a split must be than the run read as one word for the space to apply it, rather than only offer it.
    static let splitLogOdds = Math.log(100)
    /// How much less likely than the run as one word its split may be, after the word before, for the network to weigh
    /// both on the text before ("theres astrange" → "there's a strange"); reading every split with it costs a key 40 ms.
    static let wordsAroundLogOdds = Math.log(10)
    /// How much less likely the touches may find a word than the word typed as itself, for it to replace that word when
    /// the words around make it `contextLogOdds` likelier in all ("not food between" → "not good between").
    static let nearTouchLogOdds = Math.log(20)
    static let contextLogOdds = Math.log(150)
    /// How much likelier a word with an apostrophe ("don't") must be than a known word without it ("dont") for the space to add it.
    static let apostropheLogOdds = Math.log(10)
}
