import SwiftUI
import UIKit

/// 키보드 자리에 띄우는 번역 카드 — 공유 시트 카드(ShareExtension/TLActionView)를 그대로 쓴다.
/// 키보드 안의 글 칸엔 글자를 칠 수 없어서 답장 쓰기는 숨기고, API 키는 복사해 둔 걸 붙여 넣는다.
enum TLKeyboardCard {
    @MainActor
    static func host(_ model: TLActionModel, onClose: @escaping () -> Void,
                     onReplace: @escaping (String) -> Void) -> UIViewController {
        let card = TLActionView(m: model, onClose: onClose, onReplace: onReplace, embedded: true, inKeyboard: true)
            .background(Color(UIColor.systemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(6)
        return UIHostingController(rootView: card)
    }
}
