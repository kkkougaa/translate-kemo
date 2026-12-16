import CoreHaptics
import UIKit

/// 키 햅틱: 아이폰 기본 키보드처럼 짧고 또렷한 "톡" (Core Haptics 순간 진동 하나).
/// 글자 키는 단단하고 짧게, 스페이스·⌫·엔터 같은 큰 키는 조금 더 묵직하고 둥글게,
/// ⌫ 길게 누르기 반복은 가볍게. Core Haptics가 안 되면 UIImpactFeedbackGenerator로.
final class KeyHaptics {
    enum Kind { case letter, function, repeatDelete, accent }

    private var engine: CHHapticEngine?
    private var players: [Kind: CHHapticPatternPlayer] = [:]
    private let fallback = UIImpactFeedbackGenerator(style: .rigid)
    private var strength: Float = 1

    init() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        engine = try? CHHapticEngine()
        engine?.isAutoShutdownEnabled = true
        engine?.playsHapticsOnly = true
        engine?.resetHandler = { [weak self] in try? self?.engine?.start(); self?.players = [:] }
    }

    /// 앱에서 고른 세기 (0.5 ~ 1.5배).
    func set(strength: Double) {
        let s = Float(min(max(strength, 0.5), 1.5))
        if s != self.strength { self.strength = s; players = [:] }
    }

    func prepare() {
        if engine != nil { try? engine?.start() } else { fallback.prepare() }
    }

    func play(_ kind: Kind) {
        guard let engine else {
            let i: CGFloat = kind == .repeatDelete ? 0.5 : kind == .function ? 0.85 : 0.75
            fallback.impactOccurred(intensity: min(i * CGFloat(strength), 1))
            fallback.prepare()
            return
        }
        do {
            if players[kind] == nil { players[kind] = try engine.makePlayer(with: pattern(kind)) }
            try players[kind]?.start(atTime: CHHapticTimeImmediate)
        } catch {
            players[kind] = nil
            try? engine.start()
        }
    }

    /// 세기(intensity)와 날카로움(sharpness): 기본 키보드는 아주 짧고 꽤 날카로운 톡.
    private func pattern(_ kind: Kind) throws -> CHHapticPattern {
        let (i, s): (Float, Float) = switch kind {
        case .letter: (0.62, 0.72)       // 단단하고 짧게
        case .function: (0.72, 0.52)     // 조금 더 묵직하게
        case .repeatDelete: (0.42, 0.80) // 반복은 가볍게 따다닥
        case .accent: (0.85, 0.45)       // 번역 버튼 같은 특별한 키
        }
        let event = CHHapticEvent(eventType: .hapticTransient, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: min(i * strength, 1)),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: s),
        ], relativeTime: 0)
        return try CHHapticPattern(events: [event], parameters: [])
    }
}
