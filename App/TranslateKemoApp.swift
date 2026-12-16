import SwiftUI

// translate-kemo — 한국어 ↔ 일본어·영어·중국어 번역기.
// 원래 kemometro 안에 같이 있다가 따로 떨어져 나왔다. 화면은 TranslatorView 하나가 전부다.

@main
struct TranslateKemoApp: App {
    /// 설정에서 글꼴을 바꾸면 올라간다 — 화면을 새로 그려 새 글꼴이 들어가게
    @AppStorage("font.version", store: TLFont.defaults) private var fontVersion = 0

    var body: some Scene {
        WindowGroup {
            TranslatorView()
                .environment(\.font, .tl(size: 17))
                .id(fontVersion)
        }
    }
}
