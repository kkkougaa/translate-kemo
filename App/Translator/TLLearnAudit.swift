import Foundation
import UserNotifications

/// 키보드가 배운 단어를 AI 로 점검한다. 한 번 본 단어는 다시 보지 않고, 지난 점검 뒤에 새로 배운 것만 본다.
/// 앱을 열 때 지난 점검에서 7일이 지났고 새 단어가 있으면 알아서 점검하고, 이상한 게 있으면 알림을 띄운다.
/// 이상하다고 표시한 것은 지우거나 괜찮다고 할 때까지 남겨 둔다.
@MainActor
enum TLLearnAudit {
    private static let checkedKey = "tl.learn_checked", flaggedKey = "tl.learn_flagged"
    private static var d: UserDefaults { .standard }
    static let interval: TimeInterval = 7 * 24 * 3600
    private(set) static var running = false

    /// 마지막으로 점검한 때 (한 번도 안 했으면 nil)
    static var lastChecked: Date? {
        get { d.object(forKey: checkedKey) as? Date }
        set { d.set(newValue, forKey: checkedKey) }
    }

    /// 키 → AI 가 본 문제. 이제 기록에 없는 키는 뺀다
    static var flagged: [String: String] {
        get {
            let all = d.dictionary(forKey: flaggedKey) as? [String: String] ?? [:]
            let known = Set(LearnLog.load().map(\.keys))
            return all.filter { known.contains($0.key) }
        }
        set { d.set(newValue, forKey: flaggedKey) }
    }

    /// 아직 점검하지 않은 단어
    static func unchecked() -> [LearnedWord] {
        let words = LearnLog.load()
        guard let last = lastChecked else { return words }
        return words.filter { $0.at > last }
    }

    static func clear(_ keys: [String]) {
        var f = flagged
        keys.forEach { f[$0] = nil }
        flagged = f
    }

    enum Outcome { case nothingNew, noKey, done(found: Int), failed(String) }

    /// 새로 배운 것만 점검한다. 고른 것은 표시 목록에 더한다
    @discardableResult
    static func run() async -> Outcome {
        let store = TLStore.shared
        let key = store.apiKey.trimmed
        guard !key.isEmpty else { return .noKey }
        let words = Array(unchecked().prefix(200))
        guard !words.isEmpty else { return .nothingNew }
        guard !running else { return .nothingNew }
        running = true
        defer { running = false }
        let started = Date()
        let lines = words.map { "\($0.keys)\t\($0.text)\t\(TLLearnedPage.languageName($0.language))" }.joined(separator: "\n")
        let prompt = """
        한국어·영어·일본어를 섞어 쓰는 키보드가 사용자에게서 배운 단어 목록이다.
        각 줄: 친 키(영문 자판 그대로) [탭] 키보드가 넣게 된 글 [탭] 언어.
        사용자가 실수로 잘못 가르친 것 같은 줄만 골라라. 예: 흔한 영어 단어인데 한글로 배운 것, 뜻이 없는 글자 조합, 오타가 그대로 굳은 것.
        이름·신조어·줄임말·인터넷 말투는 정상으로 본다. 애매하면 고르지 마라.
        출력은 JSON 객체 하나만: {"친 키": "짧은 이유 (한국어)"}. 고를 게 없으면 {}.
        목록:
        \(lines)
        """
        var gen: [String: Any] = ["temperature": 0, "responseMimeType": "application/json"]
        if !store.thinking { gen["thinkingConfig"] = Gemini.thinkingOff(store.effectiveModel) }
        let body: [String: Any] = ["contents": [["parts": [["text": prompt]]]], "generationConfig": gen]
        do {
            let obj = try await Gemini.generate(model: store.effectiveModel, key: key, body: body, timeout: 40)
            let found = (try? JSONSerialization.jsonObject(with: Data(Gemini.texts(obj).utf8)) as? [String: String]) ?? [:]
            let sent = Set(words.map(\.keys))
            var f = flagged
            for (k, why) in found where sent.contains(k) { f[k] = why }
            flagged = f
            // 점검하는 동안 새로 배운 것은 다음에 보도록 시작한 때로 적는다
            lastChecked = started
            return .done(found: found.keys.filter { sent.contains($0) }.count)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// 앱을 열 때: 7일이 지났고 새 단어가 있으면 점검, 이상한 게 있으면 알림
    static func autoRunIfDue() async {
        if let last = lastChecked, Date().timeIntervalSince(last) < interval { return }
        guard !unchecked().isEmpty, !TLStore.shared.apiKey.trimmed.isEmpty else { return }
        if case .done(let n) = await run(), n > 0 { await notify(n) }
    }

    private static func notify(_ n: Int) async {
        let center = UNUserNotificationCenter.current()
        if center.delegate == nil { center.delegate = TLForegroundNotices.shared }
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        guard granted else { return }
        let content = UNMutableNotificationContent()
        content.title = "키보드 학습 점검"
        content.body = "이번 주에 배운 단어 중 \(n)개가 이상해 보여요. 설정 › 키보드 › 학습한 단어에서 확인해 주세요."
        content.sound = .default
        let request = UNNotificationRequest(identifier: "tl.learn_audit", content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false))
        try? await center.add(request)
    }
}

/// 앱이 열려 있을 때도 알림을 배너로 보여 준다
final class TLForegroundNotices: NSObject, UNUserNotificationCenterDelegate {
    static let shared = TLForegroundNotices()
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
