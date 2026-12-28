import SeamtypeCore
import UIKit
import XCTest

/// 누를 때 다음 글자로 키 고르기 (KeyStack.choose) 를 옛 방식과 견준다.
/// 자주 쓰는 말을 키로 풀고, 키 가운데에서 손가락이 흔들린 자리를 눌러 친다 (정해진 난수라 매번 같다).
/// 옛 방식: 누른 키 (없으면 가장 가까운 키) 를 고른 뒤 가장자리면 옆 키 말이 훨씬 그럴듯할 때만 바꾸기.
/// 결과는 CI 로그에 =====EVAL 로 남는다.
final class TouchPredictionTests: XCTestCase {
    private lazy var heuristic = KeyboardViewController.makeHeuristic(preferences: LanguagePreferences(order: [.korean, .english]))

    /// 아이폰 17 Pro (402pt) 의 글자 키 자리: 쿼티 세 줄 (가운데 줄 반 칸, 셋째 줄 한 칸 반 들여)
    private static let targets: [KeyStack.Target] = {
        let margin: CGFloat = 20 / 3, gap: CGFloat = 6, width: CGFloat = 402
        let pitch = (width - 2 * margin + gap) / 10, keyWidth = pitch - gap, keyHeight: CGFloat = 127 / 3, rowPitch: CGFloat = 54
        let rows: [(String, CGFloat)] = [("qwertyuiop", 0), ("asdfghjkl", 0.5), ("zxcvbnm", 1.5)]
        var targets: [KeyStack.Target] = []
        for (r, (letters, indent)) in rows.enumerated() {
            for (i, c) in letters.enumerated() {
                let x = margin + (indent + CGFloat(i)) * pitch
                targets.append(.init(frame: CGRect(x: x, y: CGFloat(r) * rowPitch, width: keyWidth, height: keyHeight), letter: c))
            }
        }
        return targets
    }()

    private static let phrases = """
    안녕하세요 감사합니다 고마워 괜찮아 오늘 내일 어제 지금 나중에 진짜 너무 정말 아니야 그래서 그런데 그러니까
    했어 할게 할까 하자 먹었어 먹을래 뭐해 어디야 언제 왜 어떻게 누구 친구 회사 집에 가는 중 도착했어 출발
    좋아 싫어 맛있다 배고파 졸려 피곤해 보고싶다 사랑해 미안해 축하해 수고했어 잘자 일어났어 연락해 전화해
    사진 보내줘 확인했어 알겠어 모르겠다 생각해 볼게 다음에 만나 주말에 시간 있어 약속 잡자 영화 보러 갈래
    커피 마실래 점심 저녁 메뉴 추천 날씨 춥다 덥다 비온다 눈온다 행사 준비 다들 수고 키보드 번역 오타 고쳐
    """.split(whereSeparator: \.isWhitespace).map(String.init)

    private struct Random {
        var state: UInt64
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
        mutating func gaussian() -> Double {
            let u = max(next(), 1e-12), v = next()
            return sqrt(-2 * log(u)) * cos(2 * .pi * v)
        }
    }

    private func distance(_ p: CGPoint, _ f: CGRect) -> CGFloat {
        hypot(max(f.minX - p.x, 0, p.x - f.maxX), max(f.minY - p.y, 0, p.y - f.maxY))
    }

    private func score(_ keys: String) -> Double {
        KeyboardViewController.plausibility(keys, heuristic)
    }

    /// 옛 방식 (보통 세기: 틈 반 + 6pt 안의 옆 키, 키당 로그 확률이 1 더 높을 때만)
    private func oldChoice(_ p: CGPoint, typed: String) -> Character {
        let t = Self.targets
        let hit = t.first { $0.frame.contains(p) } ?? t.min { distance(p, $0.frame) < distance(p, $1.frame) }!
        guard !typed.isEmpty else { return hit.letter! }
        let neighbor = t.filter { $0.letter != hit.letter }.min { distance(p, $0.frame) < distance(p, $1.frame) }!
        guard distance(p, neighbor.frame) < 3 + 6 else { return hit.letter! }
        return score(typed + String(neighbor.letter!)) > score(typed + String(hit.letter!)) + 1 ? neighbor.letter! : hit.letter!
    }

    private func newChoice(_ p: CGPoint, typed: String, weight: Double) -> Character {
        var cache: [Character: Double] = [:]
        let prior: ((Character) -> Double?)? = typed.isEmpty ? nil : { c in
            if let v = cache[c] { return v }
            let v = self.score(typed + String(c)) * Double(typed.count + 1)
            cache[c] = v
            return v
        }
        let i = KeyStack.choose(p, Self.targets, reach: 12, weight: weight, prior: prior)?.index
        return i.map { Self.targets[$0].letter! } ?? "?"
    }

    /// (σ pt 흔들림, 옆으로 치우침 pt) 마다: 맞게 친 키 비율과 단어 전체가 맞은 비율
    func testPredictionAgainstOld() {
        let words = Self.phrases.compactMap { DubeolsikLayout.keys(for: $0) }.filter { $0 == $0.lowercased() }
        XCTAssertGreaterThan(words.count, 60)
        let center = Dictionary(uniqueKeysWithValues: Self.targets.map { ($0.letter!, CGPoint(x: $0.frame.midX, y: $0.frame.midY)) })
        var timing: (calls: Int, seconds: Double) = (0, 0)
        for (sigma, drift) in [(5.0, 0.0), (7.0, 0.0), (6.0, 5.0)] {
            var results: [String: (keys: Int, words: Int)] = [:]
            var total = 0
            let ways: [(String, Double?)] = [("옛", nil), ("새0", 0), ("새.08", 0.08), ("새.14", 0.14), ("새.24", 0.24)]
            for round in 0..<4 {
                var random = Random(state: UInt64(round + 1) &* 0x9E3779B97F4A7C15)
                for word in words {
                    let touches = word.map { c -> CGPoint in
                        let o = center[c]!
                        return CGPoint(x: o.x + drift + random.gaussian() * sigma, y: o.y + random.gaussian() * sigma)
                    }
                    total += word.count
                    for (name, weight) in ways {
                        var typed = ""
                        var right = 0
                        for (c, p) in zip(word, touches) {
                            let start = CACurrentMediaTime()
                            let chosen = weight.map { newChoice(p, typed: typed, weight: $0) } ?? oldChoice(p, typed: typed)
                            if name == "새.14" { timing.calls += 1; timing.seconds += CACurrentMediaTime() - start }
                            if chosen == c { right += 1 }
                            typed.append(chosen)
                        }
                        let r = results[name] ?? (0, 0)
                        results[name] = (r.keys + right, r.words + (right == word.count ? 1 : 0))
                    }
                }
            }
            let line = ways.map { name, _ in
                let r = results[name]!
                return String(format: "%@ 키 %.1f%% 단어 %.1f%%", name, Double(r.keys) * 100 / Double(total), Double(r.words) * 100 / Double(words.count * 4))
            }.joined(separator: " | ")
            print("=====EVAL 흔들림 \(sigma)pt 치우침 \(drift)pt: \(line)")
            XCTAssertGreaterThanOrEqual(results["새.14"]!.keys, results["옛"]!.keys - total / 200, "새 방식이 옛 방식보다 0.5%p 넘게 나쁘면 안 된다")
        }
        print(String(format: "=====EVAL 키 하나 고르는 데 평균 %.2fms (%d번)", timing.seconds * 1000 / Double(max(timing.calls, 1)), timing.calls))
    }

    /// 키 가운데는 다음 글자 점수가 아무리 커도 그 키
    func testCenterAlwaysWins() {
        for t in Self.targets {
            let p = CGPoint(x: t.frame.midX, y: t.frame.midY)
            let i = KeyStack.choose(p, Self.targets, reach: 12, weight: 10, prior: { $0 == t.letter ? -100 : 0 })?.index
            XCTAssertEqual(i.flatMap { Self.targets[$0].letter }, t.letter)
        }
    }
}
