import AudioToolbox
import CoreHaptics
import UIKit

/// 키 햅틱. 기본 키보드의 진동 값은 애플이 공개하지 않아서, 후보 여러 개를 두고
/// 앱 설정에서 직접 느껴 보고 고른다 (키보드와 앱 미리 듣기가 같은 코드).
final class KeyHaptics {
    enum Kind { case letter, function, repeatDelete, accent }

    /// 고를 수 있는 진동 (앱 설정 › 키보드 › 키 피드백).
    enum Style: String, CaseIterable, Identifiable {
        case tap, rigid, light, medium, soft, system, tick
        var id: String { rawValue }
        var title: String {
            switch self {
            case .tap: "짧은 톡"
            case .rigid: "단단하게"
            case .light: "가볍게"
            case .medium: "보통"
            case .soft: "부드럽게"
            case .system: "시스템 톡"
            case .tick: "틱"
            }
        }
        var detail: String {
            switch self {
            case .tap: "아주 짧고 또렷하게. 키마다 조금씩 달라요"
            case .rigid: "딱딱하고 짧게"
            case .light: "약하고 가볍게"
            case .medium: "예전 기본값"
            case .soft: "둥글고 말랑하게"
            case .system: "iOS 시스템 진동 (세기 조절 안 돼요)"
            case .tick: "피커 돌릴 때 같은 틱 (세기 조절 안 돼요)"
            }
        }
        var adjustable: Bool { self != .system && self != .tick }
    }

    static let styleKey = "kbHapticStyle"
    static var savedStyle: Style {
        Style(rawValue: LanguagePreferences.defaults?.string(forKey: styleKey) ?? "") ?? .tap
    }

    private var engine: CHHapticEngine?
    private var players: [Kind: CHHapticPatternPlayer] = [:]
    private var impact: UIImpactFeedbackGenerator?
    private var selection: UISelectionFeedbackGenerator?
    private(set) var style: Style = .tap
    private var strength: Float = 1

    init(style: Style = KeyHaptics.savedStyle) { set(style: style) }

    func set(style: Style) {
        guard style != self.style || (engine == nil && impact == nil && selection == nil) else { return }
        self.style = style
        engine = nil; players = [:]; impact = nil; selection = nil
        switch style {
        case .tap:
            guard CHHapticEngine.capabilitiesForHardware().supportsHaptics, let e = try? CHHapticEngine() else {
                impact = UIImpactFeedbackGenerator(style: .rigid); return
            }
            e.isAutoShutdownEnabled = true
            e.playsHapticsOnly = true
            e.resetHandler = { [weak self] in try? self?.engine?.start(); self?.players = [:] }
            engine = e
        case .rigid: impact = UIImpactFeedbackGenerator(style: .rigid)
        case .light: impact = UIImpactFeedbackGenerator(style: .light)
        case .medium: impact = UIImpactFeedbackGenerator(style: .medium)
        case .soft: impact = UIImpactFeedbackGenerator(style: .soft)
        case .tick: selection = UISelectionFeedbackGenerator()
        case .system: break
        }
    }

    /// 세기 배수 (0.5 ~ 1.5).
    func set(strength: Double) {
        let s = Float(min(max(strength, 0.5), 1.5))
        if s != self.strength { self.strength = s; players = [:] }
    }

    func prepare() {
        try? engine?.start()
        impact?.prepare()
        selection?.prepare()
    }

    func play(_ kind: Kind) {
        if let engine {
            do {
                if players[kind] == nil { players[kind] = try engine.makePlayer(with: pattern(kind)) }
                try players[kind]?.start(atTime: CHHapticTimeImmediate)
            } catch {
                players[kind] = nil
                try? engine.start()
            }
        } else if let impact {
            let base: Float = kind == .repeatDelete ? 0.55 : kind == .accent ? 1 : kind == .function ? 0.9 : 0.8
            impact.impactOccurred(intensity: CGFloat(min(base * strength, 1)))
            impact.prepare()
        } else if let selection {
            selection.selectionChanged()
            selection.prepare()
        } else if style == .system {
            AudioServicesPlaySystemSound(1519)
        }
    }

    /// 짧은 톡: 세기(intensity)와 날카로움(sharpness). 임시 값이라 세기 슬라이더로 맞춘다.
    private func pattern(_ kind: Kind) throws -> CHHapticPattern {
        let (i, s): (Float, Float) = switch kind {
        case .letter: (0.62, 0.72)
        case .function: (0.72, 0.52)
        case .repeatDelete: (0.42, 0.80)
        case .accent: (0.85, 0.45)
        }
        let event = CHHapticEvent(eventType: .hapticTransient, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: min(i * strength, 1)),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: s),
        ], relativeTime: 0)
        return try CHHapticPattern(events: [event], parameters: [])
    }
}
