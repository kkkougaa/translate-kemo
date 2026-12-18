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
    private var running = false
    /// 종류마다 플레이어 몇 개를 돌려 쓴다: 한 플레이어를 끝나기 전에 또 틀면 진동이 빠질 때가 있었다 (연타)
    private var players: [Kind: [CHHapticPatternPlayer]] = [:]
    private var turn = 0
    private static let poolSize = 4
    /// 코어 햅틱이 실패할 때 이번 진동만이라도 내는 예비
    private lazy var backup = UIImpactFeedbackGenerator(style: .rigid)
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
            // 연타 중 진동이 빠지지 않게: 키보드가 떠 있는 동안은 엔진을 끄지 않는다 (자동 꺼짐이면
            // 쉬었다 친 첫 키의 진동이 엔진 켜는 사이 사라졌다). 멈췄으면 다음 재생 전에 다시 켠다.
            e.isAutoShutdownEnabled = false
            e.playsHapticsOnly = true
            e.stoppedHandler = { [weak self] reason in
                DispatchQueue.main.async {
                    self?.running = false
                    self?.players = [:]
                    SlipLog.write("HAPTIC stop \(reason.rawValue)")
                }
            }
            e.resetHandler = { [weak self] in
                DispatchQueue.main.async {
                    self?.players = [:]
                    self?.running = (try? self?.engine?.start()) != nil
                    SlipLog.write("HAPTIC reset")
                }
            }
            engine = e
        case .rigid: impact = UIImpactFeedbackGenerator(style: .rigid)
        case .light: impact = UIImpactFeedbackGenerator(style: .light)
        case .medium: impact = UIImpactFeedbackGenerator(style: .medium)
        case .soft: impact = UIImpactFeedbackGenerator(style: .soft)
        case .tick: selection = UISelectionFeedbackGenerator()
        case .system: break
        }
    }

    /// 키보드가 내려갈 때: 엔진을 쉬게 한다 (배터리)
    func stop() {
        engine?.stop(completionHandler: nil)
        running = false
    }

    /// 세기 배수 (0.5 ~ 1.5).
    func set(strength: Double) {
        let s = Float(min(max(strength, 0.5), 1.5))
        if s != self.strength { self.strength = s; players = [:] }
    }

    func prepare() {
        if let engine, !running { running = (try? engine.start()) != nil }
        if engine != nil { for kind in [Kind.letter, .function] { _ = pool(kind) } }
        backup.prepare()
        impact?.prepare()
        selection?.prepare()
    }

    /// 이 종류의 플레이어들 (없으면 만든다)
    private func pool(_ kind: Kind) -> [CHHapticPatternPlayer] {
        if let list = players[kind], !list.isEmpty { return list }
        guard let engine, let p = try? pattern(kind) else { return [] }
        let list = (0..<Self.poolSize).compactMap { _ in try? engine.makePlayer(with: p) }
        players[kind] = list
        return list
    }

    func play(_ kind: Kind) {
        if let engine {
            if !running { running = (try? engine.start()) != nil }
            turn &+= 1
            let list = pool(kind)
            do {
                guard !list.isEmpty else { throw CocoaError(.featureUnsupported) }
                try list[turn % list.count].start(atTime: CHHapticTimeImmediate)
            } catch {
                // 엔진이 몰래 멈췄으면 켜고 다시. 그래도 안 되면 이번 진동은 예비로 (빠지지 않게)
                players[kind] = nil
                running = (try? engine.start()) != nil
                if running, let player = pool(kind).first, (try? player.start(atTime: CHHapticTimeImmediate)) != nil { return }
                SlipLog.write("HAPTIC fail \(error.localizedDescription)")
                backup.impactOccurred(intensity: 0.7)
                backup.prepare()
            }
        } else if let impact {
            let base: Float = kind == .repeatDelete ? 0.75 : kind == .accent ? 1 : kind == .function ? 0.85 : 0.8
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
        // ⌫·스페이스도 글자 키와 같은 또렷한 톡 (예전엔 둔하고 약해서 "진동이 빠진다" 로 느껴졌다)
        case .letter: (0.62, 0.72)
        case .function: (0.66, 0.72)
        case .repeatDelete: (0.58, 0.75)
        case .accent: (0.85, 0.45)
        }
        let event = CHHapticEvent(eventType: .hapticTransient, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: min(i * strength, 1)),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: s),
        ], relativeTime: 0)
        return try CHHapticPattern(events: [event], parameters: [])
    }
}
