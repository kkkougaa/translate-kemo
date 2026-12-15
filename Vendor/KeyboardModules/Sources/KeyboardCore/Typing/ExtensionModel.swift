/// An in-process keyboard feature built on `KeyboardSurface`, enabled in settings and shared by App/Settings and
/// Android.
public enum ExtensionID: String, CaseIterable, Codable, Hashable, Sendable {
    case voice
    case chats
    case clipboard
    case gifs
    case snippets

    public static let all: Set<ExtensionID> = Set(allCases)

    public var title: String {
        switch self {
        case .voice: "Voice"
        case .chats: "Chats"
        case .clipboard: "Clipboard"
        case .gifs: "GIFs"
        case .snippets: "Snippets"
        }
    }
}

/// The narrow text-writing surface an extension uses to insert into the active document (the host field or an open
/// panel's document). `TypingEngine` strips a dictation's transcript `id` in private fields itself.
public enum Write: Equatable, Hashable, Sendable {
    case text(String)
    case dictated(String, plain: String? = nil, id: String? = nil)
}

/// Live state reported by an extension's input control (such as voice) for the bar and record key to draw.
public struct InputStatus: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case off
        case on
        case starting
        case listening
        case writing
    }

    public var phase: Phase
    public var recorded: Double
    public var writing: [Double]
    public var waiting: String?

    public init(phase: Phase = .off, recorded: Double = 0, writing: [Double] = [], waiting: String? = nil) {
        self.phase = phase
        self.recorded = recorded
        self.writing = writing
        self.waiting = waiting
    }
}

/// Pure state machine for voice input decisions (tap, arm, disarm, cancel, app-status updates, and start fallback),
/// mirroring `KeyboardDictation` so all decisions stay unit-testable in `KeyboardCore`.
public struct VoiceInput: Equatable, Sendable {
    public struct AppStatus: Equatable, Sendable {
        public var listening: Bool
        public var writing: [Double]
        public var waiting: String?

        public init(listening: Bool = false, writing: [Double] = [], waiting: String? = nil) {
            self.listening = listening
            self.writing = writing
            self.waiting = waiting
        }
    }

    public struct LocalStatus: Equatable, Sendable {
        public var isRecording: Bool
        public var hears: Bool
        public var writing: [Double]
        public var waiting: String?

        public init(isRecording: Bool = false, hears: Bool = false, writing: [Double] = [], waiting: String? = nil) {
            self.isRecording = isRecording
            self.hears = hears
            self.writing = writing
            self.waiting = waiting
        }
    }

    public enum Action: Equatable, Sendable {
        case say(String?)
        case closeMenu
        case setDictationHost
        case stopLocal
        case finishApp
        case disarmLocal
        case startApp
        case startLocal
        case armLocal
        case cancelLocal
        case cancelApp
        case openApp
        case redraw
    }

    public var micIsOn = false
    public var app = AppStatus()
    public var local = LocalStatus()
    public var recorded: Double = 0
    private var destination: String?

    public init() {}

    public mutating func move(to field: String?) -> Bool {
        defer { destination = field }
        return destination != nil && destination != field
    }

    public var status: InputStatus {
        let phase: InputStatus.Phase =
            if local.isRecording {
                local.hears ? .listening : .starting
            } else if app.listening {
                .listening
            } else if !local.writing.isEmpty || !app.writing.isEmpty {
                .writing
            } else {
                micIsOn ? .on : .off
            }
        return InputStatus(
            phase: phase, recorded: recorded, writing: app.writing + local.writing,
            waiting: app.waiting ?? local.waiting
        )
    }

    public var hasActiveDictation: Bool {
        app.listening || !app.writing.isEmpty || local.isRecording || !local.writing.isEmpty
    }

    public mutating func tap(fullAccess: Bool, micIsOn: Bool) -> [Action] {
        guard fullAccess else {
            return [.say("Voice needs Allow Full Access in Settings › Apps › iikb › Keyboards"), .redraw]
        }
        var actions: [Action] = [.closeMenu, .setDictationHost]
        if local.isRecording {
            actions.append(.stopLocal)
            return actions
        }
        if app.listening {
            actions.append(.finishApp)
            return actions
        }
        self.micIsOn = micIsOn
        actions.append(.say(nil))
        if micIsOn {
            actions += [.disarmLocal, .startApp]
        } else {
            actions += [.startLocal, .redraw]
        }
        return actions
    }

    public func arm(fullAccess: Bool, micIsOn: Bool) -> [Action] {
        guard fullAccess, !local.isRecording, !app.listening, !micIsOn else { return [] }
        return [.armLocal]
    }

    public func disarm() -> [Action] {
        [.disarmLocal]
    }

    public func cancel() -> [Action] {
        [local.isRecording ? .cancelLocal : .cancelApp]
    }

    public mutating func appUpdated(micIsOn: Bool, status: AppStatus, recorded: Double) {
        self.micIsOn = micIsOn
        app = micIsOn ? status : AppStatus()
        self.recorded = recorded
    }

    public mutating func localUpdated(_ status: LocalStatus) {
        local = status
    }

    public mutating func heard(recorded: Double) {
        self.recorded = recorded
    }

    public func startFailed(canReturn: Bool) -> [Action] {
        guard canReturn else {
            return [.say("Turn on the mic in iikb first"), .redraw]
        }
        return [.redraw, .openApp]
    }
}
