public struct KeyboardSettings: Codable, Hashable, Sendable {
    /// The languages being typed, in the order picked, each once and never none: a word of any of them is a word. The
    /// keys are laid out for the first until `layout` picks another's.
    public var languages = [Language.english] {
        didSet {
            let picked = languages.uniqued
            if picked != languages || picked.isEmpty { languages = picked.isEmpty ? [.english] : picked }
        }
    }
    /// The `LetterLayout.id` picked among `layouts`; nil, or one none of them offers, is the first language's own.
    public var layout: String?
    public var autoCapitalization = true
    public var autoCorrection = true
    public var capsLock = true
    public var smartPunctuation = true
    public var periodShortcut = true
    public var predictiveText = true
    public var sessionLog = false
    /// Swiping over the letters types a word.
    public var slideToType = true
    public var characterPreview = CharacterPreview.attached
    public var haptics = HapticFeedback.standard
    public var sound = true
    /// The emoji key in the bottom row; without it, the bar's emoji for a word are the way to emoji.
    public var emojiKey = true
    /// The globe key at the far left of an iPhone's bottom row, where iOS wants a way to the next keyboard.
    public var globeKey = GlobeKey.spacer
    /// The mic, at the bar's right or as the Record Key (`micKey`); without it the keyboard has no way to dictate.
    public var dictationButton = true
    /// The record button at the far left of an iPhone's bottom row, in the globe's place, instead of at the bar's right.
    public var micKey = false
    /// The keys beside the space bar in their order, space among them (`BottomKey`).
    public var aroundSpace = BottomKey.standard
    /// A period key in the bottom row of plain fields, its long press offering more punctuation.
    public var periodKey = false
    /// The snippet key in the bottom row of an iPhone's letters, typing the snippet prefix.
    public var snippetKey = false
    /// Your actions as buttons at the bar's left, beside the suggestions, on every screen (`showsActions`).
    public var actionsInBar = false
    /// The tools the bar offers as your actions, in their order.
    public var actions = Panel.standardActions
    /// The emoji and GIF panels as one row that scrolls sideways on every screen, as they are in landscape.
    public var compactPanels = false
    /// What a clipboard item's length is counted in, beside its age in the keyboard's clipboard and the app's.
    public var clipboardLength = ClipboardLength.characters
    public var oneHanded = OneHanded.off
    /// The open Duo's keys in two halves in landscape, as Apple's More button's Split picks.
    public var split = false
    public var keySpacing = KeySpacing.standard
    public var keyRoundness = KeyRoundness.standard
    /// The More button at the bar's left, or nothing there.
    public var leadingButton = LeadingButton.menu
    public var theme = ThemeName.standard
    public var themeAppearance = ThemeAppearance.automatic
    public var stopAnimation = StopAnimation.squeeze
    /// A row of digits above an iPhone's letters, which grows the keyboard upward.
    public var numberRow = false
    /// A digit in the corner of each of an iPhone's top letters, which holding the key types, where the Number Row is off.
    public var numberHints = false
    /// The sign on the number layer's currency key.
    public var currency = Currency.automatic
    /// The tone emoji take until you pick another for one; nil keeps them yellow.
    public var skinTone: SkinTone?
    /// What holding the emoji key offers above the keyboard's menu: the emoji you use most, or `customEmoji`.
    public var emojiGrid = EmojiGrid.recents
    /// The emoji you set for the emoji key's hold, up to `EmojiGrid.most`, kept while it shows your recents instead.
    public var customEmoji: [String] = []
    /// How the app writes what you dictate (`DictationWriting`).
    public var dictationStyle = DictationStyle.standard
    /// A style picked for an app, by its bundle ID, in place of `dictationStyle` there.
    public var appDictationStyles: [String: DictationStyle] = [:]
    public var dictationEditing = DictationEditing.standard
    public var dictationLists = DictationLists.standard
    /// Text Mode's words where no style types them with `dictationStyle`, as Excited! with Abbreviated, kept so
    /// dictations type as they did until another style is picked (`fold`).
    public var dictationWords: DictationTextMode?
    /// How a snippet's keyword you type becomes its text.
    public var snippetExpansion = SnippetExpansion.immediately
    /// What starts a snippet's keyword ("!addr"): after it the bar offers your keywords, and the snippet key types it.
    public var snippetPrefix = "!"
    private var enabledExtensions: Set<ExtensionID>?
    /// Which in-process keyboard extensions are enabled. Stored optionally so older encoded settings default to all.
    public var extensions: Set<ExtensionID> {
        get { enabledExtensions ?? ExtensionID.all }
        set { enabledExtensions = newValue == ExtensionID.all ? nil : newValue }
    }

    public init() {}

    /// Every layout the languages offer, the first language's first, each once.
    public var layouts: [LetterLayout] {
        languages.flatMap(\.layouts).uniqued
    }

    /// The letters the languages are typed on.
    public var letters: LetterLayout { layouts.first { $0.id == layout } ?? languages[0].layouts[0] }

    /// What iikb starts with before you change anything: Apple's keyboard, except that auto-capitalization and
    /// auto-correction are opt in.
    public static let initial: KeyboardSettings = {
        var settings = KeyboardSettings()
        settings.autoCapitalization = false
        settings.autoCorrection = false
        return settings
    }()
}

/// What holding the emoji key offers above the keyboard's menu: the emoji you pick most, or a set of your own.
public enum EmojiGrid: String, CaseIterable, Hashable, Sendable {
    case recents, custom

    /// As many as it holds, in two rows.
    public static let most = 8

    public var title: String {
        switch self {
        case .recents: "Recents"
        case .custom: "Custom"
        }
    }
}

/// What the globe at the far left of an iPhone's bottom row does: switch keyboards, or sit there as a spacer that does
/// nothing when tapped, or not be there. Spacer and Hidden put Next Keyboard in the keyboard's menu.
public enum GlobeKey: String, CaseIterable, Hashable, Sendable {
    case switches, spacer, hidden

    public var title: String {
        switch self {
        case .switches: "Switches Keyboards"
        case .spacer: "Spacer"
        case .hidden: "Hidden"
        }
    }
}

public enum ClipboardLength: String, CaseIterable, Hashable, Sendable {
    case characters, words

    public var title: String {
        switch self {
        case .characters: "Characters"
        case .words: "Words"
        }
    }
}

/// What pressing a key shows above it: nothing, the letter in a bubble of its own, or Apple's, the key grown upward.
public enum CharacterPreview: String, CaseIterable, Hashable, Sendable {
    case none, detached, attached

    public var title: String {
        switch self {
        case .none: "None"
        case .detached: "Detached"
        case .attached: "Attached"
        }
    }
}

/// How hard each key taps back: Standard, in the middle, is Apple's keyboard's own tap, with three steps softer and
/// three stronger.
public enum HapticFeedback: String, CaseIterable, Hashable, Sendable {
    case off, lightest, lighter, light, standard, strong, stronger, strongest

    public static let levels = allCases.filter { $0 != .off }

    public var title: String {
        switch self {
        case .off: "Off"
        case .lightest: "Lightest"
        case .lighter: "Lighter"
        case .light: "Light"
        case .standard: "Standard"
        case .strong: "Strong"
        case .stronger: "Stronger"
        case .strongest: "Strongest"
        }
    }

    /// A share of Apple's intensity. Strongest doubles Apple's key tap, the most Core Haptics plays.
    public var strength: Double {
        switch self {
        case .off: 0
        case .lightest: 0.5
        case .lighter: 0.65
        case .light: 0.8
        case .standard: 1
        case .strong: 1.3
        case .stronger: 1.6
        case .strongest: 2
        }
    }
}

/// The space between the keys, which sets the keycaps' size: the keyboard and each key's place stay as they are, and
/// the keycaps take what the gaps give up. Standard, in the middle, is iikb's own, with two steps tighter and two
/// roomier.
public enum KeySpacing: String, CaseIterable, Hashable, Sendable {
    case tighter, tight, standard, roomy, roomier

    public var title: String {
        switch self {
        case .tighter: "Tighter"
        case .tight: "Tight"
        case .standard: "Standard"
        case .roomy: "Roomy"
        case .roomier: "Roomier"
        }
    }

    /// A share of the standard gaps: half of them at Tighter, three halves at Roomier.
    public var share: Double {
        Double(Self.allCases.firstIndex(of: self)! + 2) / 4
    }
}

/// How round the keys' corners are, as a share of the theme's own: Standard, in the middle, keeps them, Sharper has none
/// and Rounder doubles them.
public enum KeyRoundness: String, CaseIterable, Hashable, Sendable {
    case sharper, sharp, standard, round, rounder

    public var title: String {
        switch self {
        case .sharper: "Sharper"
        case .sharp: "Sharp"
        case .standard: "Standard"
        case .round: "Round"
        case .rounder: "Rounder"
        }
    }

    public var share: Double {
        Double(Self.allCases.firstIndex(of: self)!) / 2
    }
}

/// Unicode's five skin tones, in the order every toned emoji lists them.
public enum SkinTone: String, CaseIterable, Hashable, Sendable {
    case light, mediumLight, medium, mediumDark, dark

    public var title: String {
        switch self {
        case .light: "Light"
        case .mediumLight: "Medium Light"
        case .medium: "Medium"
        case .mediumDark: "Medium Dark"
        case .dark: "Dark"
        }
    }

    /// The tone's modifier, U+1F3FB to U+1F3FF.
    public var modifier: Character {
        ["\u{1F3FB}", "\u{1F3FC}", "\u{1F3FD}", "\u{1F3FE}", "\u{1F3FF}"][SkinTone.allCases.firstIndex(of: self)!]
    }
}
