import KeyboardCore
import UIKit

/// The host's field, through the keyboard's `textDocumentProxy`, as the `TextDocument` that `TypingEngine` edits.
public final class ProxyDocument: TextDocument {
    private let proxy: () -> UITextDocumentProxy

    public init(_ proxy: @escaping () -> UITextDocumentProxy) {
        self.proxy = proxy
    }

    public var textBeforeInput: String? { proxy().documentContextBeforeInput }

    public var textAfterInput: String? { proxy().documentContextAfterInput }

    public var selectedText: String? { proxy().selectedText }

    public func insert(_ text: String) { proxy().insertText(text) }

    public func deleteBackward(_ count: Int) {
        for _ in 0..<count { proxy().deleteBackward() }
    }

    /// The engine counts characters, but the host moves the caret by UTF-16 units, two for an emoji or a styled letter
    /// (iOS 27.2 simulator, Nov 16: a move of 13 over "😀 hi 𝐛𝐨𝐥𝐝 end" stopped after 𝐝), so the offset is measured on
    /// the text it crosses, as far as the host shows it.
    public func moveCursor(by offset: Int) {
        let proxy = proxy()
        let crossed =
            offset > 0
            ? (proxy.documentContextAfterInput ?? "").prefix(offset)
            : (proxy.documentContextBeforeInput ?? "").suffix(-offset)
        let units = crossed.utf16.count + abs(offset) - crossed.count
        proxy.adjustTextPosition(byCharacterOffset: offset < 0 ? -units : units)
    }
}

extension InputTraits {
    /// What the host's field asks for: its keyboard, return key, capitals, and whether it takes corrections.
    public init(_ proxy: UITextDocumentProxy) {
        let kind = InputKind(proxy.keyboardType ?? .default)
        let returnKind = ReturnKind(proxy.returnKeyType ?? .default)
        let type: UITextContentType? = proxy.textContentType ?? nil
        let autocorrection = proxy.autocorrectionType ?? .default
        let content = InputContent(
            type.map(InputContent.init) ?? .other, kind: kind, setsAutocorrection: autocorrection != .default)
        self.init(
            kind: kind,
            content: content,
            returnKind: kind == .webSearch && returnKind == .default ? .go : returnKind,
            autocapitalization: Autocapitalization(proxy.autocapitalizationType ?? .sentences),
            smartPunctuation: proxy.smartQuotesType != .no,
            returnRequiresText: proxy.enablesReturnKeyAutomatically ?? false,
            autocorrection: autocorrection != .no && !(type.map(Self.literalContent.contains) ?? false),
            isPrivate: proxy.isSecureTextEntry == true || (type.map(Self.privateContent.contains) ?? false)
        )
    }

    private static let privateContent: Set<UITextContentType> = [
        .password, .newPassword, .oneTimeCode, .creditCardNumber, .creditCardSecurityCode,
    ]

    private static let literalContent: Set<UITextContentType> = [
        .URL, .emailAddress, .username, .password, .newPassword, .telephoneNumber, .postalCode, .creditCardNumber,
    ]
}

extension InputContent {
    init(_ type: UITextContentType) {
        self =
            switch type {
            case .emailAddress: .emailAddress
            case .URL: .url
            case .username: .username
            case .telephoneNumber: .telephoneNumber
            case .oneTimeCode: .oneTimeCode
            case .postalCode: .postalCode
            case .creditCardNumber: .creditCardNumber
            default: .other
            }
    }
}

extension InputKind {
    init(_ type: UIKeyboardType) {
        self =
            switch type {
            case .emailAddress: .email
            case .URL: .url
            case .numberPad, .asciiCapableNumberPad, .phonePad, .namePhonePad, .numbersAndPunctuation: .number
            case .decimalPad: .decimal
            case .twitter: .twitter
            case .webSearch: .webSearch
            default: .text
            }
    }
}

extension ReturnKind {
    init(_ type: UIReturnKeyType) {
        self =
            switch type {
            case .go: .go
            case .google: .google
            case .join: .join
            case .next: .next
            case .route: .route
            case .search: .search
            case .send: .send
            case .yahoo: .yahoo
            case .done: .done
            case .emergencyCall: .emergencyCall
            case .continue: .continue
            default: .default
            }
    }
}

extension Autocapitalization {
    init(_ type: UITextAutocapitalizationType) {
        self =
            switch type {
            case .none: .none
            case .words: .words
            case .allCharacters: .allCharacters
            default: .sentences
            }
    }
}

extension Corrector {
    /// Takes the person's Text Replacements and contact names, from the keyboard's `requestSupplementaryLexicon()`.
    public func learn(_ lexicon: UILexicon) {
        let entries = lexicon.entries
        setReplacements(entries.filter { $0.userInput != $0.documentText }.map { ($0.userInput, $0.documentText) })
        setNames(entries.filter { $0.userInput == $0.documentText }.map(\.documentText))
    }
}
