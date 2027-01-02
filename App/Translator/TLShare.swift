import Foundation
import UIKit

// 공유 시트·기본 번역 확장에 설정을 넘긴다. 확장은 앱의 UserDefaults 를 못 읽어서
// 앱 그룹(같은 팀만 보는 공용 저장소)에 같이 써 둔다. 확장은 여기서 못 찾으면 키를 직접 받는다.

@MainActor
enum TLShare {
    static let group = "group.com.kouga.kemotranslate"
    private static var pending = false

    /// 설정이 바뀔 때마다 부른다. 0.5초 묶어서 한 번만 쓴다.
    static func publish() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            pending = false
            write()
        }
    }

    /// 캐릭터 얼굴을 키보드도 쓰게 앱 그룹에 작은 PNG 로 (없으면 지운다)
    @MainActor static func writeAvatar() {
        guard let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("tl-avatar.png") else { return }
        TLAvatar.shared.refresh() // 앱을 막 켜서 아직 안 읽었으면 먼저 읽는다 (없는 줄 알고 키보드 사진을 지웠다)
        guard let im = TLAvatar.shared.image else { try? FileManager.default.removeItem(at: url); return }
        let side: CGFloat = 96
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        let small = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: fmt).image { _ in
            im.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        try? small.pngData()?.write(to: url)
    }

    static func setLastTarget(_ lang: String) {
        UserDefaults.standard.set(lang, forKey: "tl.last_tgt")
        publish()
    }

    private static func write() {
        let s = TLStore.shared
        var dict: [String: String] = [
            "gemini_api_key": s.apiKey.trimmed,
            "gemini_model": s.model.trimmed,
            "thinking": s.thinking ? "1" : "0",
            "char_prompt_default": s.charPrompt,
            "last_tgt": UserDefaults.standard.string(forKey: "tl.last_tgt") ?? "ja"
        ]
        for l in TLLang.order {
            dict["glossary_" + l] = Glossary.serialize(s.glossary(l))
            dict["banned_" + l] = s.banned(l)
        }
        // 키보드 AI 창의 말투 칩: 앱에 등록한 말투 (캐릭터 말투는 이름과 캐릭터 프롬프트로)
        let tones: [[String: String]] = s.tones.map { t in
            t.id == "character" || t.prompt == "USE_CHAR_PROMPT"
                ? ["name": TLPrompt.characterToneName(s.charName), "prompt": s.charPrompt, "char": "1"]
                : ["name": t.name, "prompt": t.prompt]
        }
        if let data = try? JSONSerialization.data(withJSONObject: tones) { dict["kb_tones"] = String(data: data, encoding: .utf8) }
        writeAvatar()
        if let g = UserDefaults(suiteName: group) {
            for (k, v) in dict {
                if k == "thinking" { g.set(v == "1", forKey: "tl.thinking") } else { g.set(v, forKey: "tl." + k) }
            }
        }
    }
}
