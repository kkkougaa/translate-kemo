import SwiftUI
import UniformTypeIdentifiers

/// 설정 → 모양 → 글꼴. 앱 화면과 키보드 글씨를 같이 바꾼다 (Shared/TLFont.swift).
struct TLFontSection: View {
    @AppStorage("font.choice", store: TLFont.defaults) private var choiceRaw = TLFont.Choice.pretendard.rawValue
    @AppStorage("font.version", store: TLFont.defaults) private var version = 0
    @State private var importing = false
    @State private var problem: String?

    private var customName: String? { TLFont.customDisplayName }

    var body: some View {
        Section {
            Picker("글꼴", selection: Binding(
                get: { choiceRaw },
                set: { pick($0) }
            )) {
                Text("Pretendard (기본)").tag(TLFont.Choice.pretendard.rawValue)
                Text("시스템 글꼴").tag(TLFont.Choice.system.rawValue)
                Text(customName.map { "내 폰트 · \($0)" } ?? "내 폰트").tag(TLFont.Choice.custom.rawValue)
            }
            Button(customName == nil ? "폰트 파일 가져오기 (ttf·otf)" : "다른 폰트 파일로 바꾸기") { importing = true }
            Text("가나다 あいう ABC 123")
                .font(.tl(size: 20))
                .id(version)
            if let problem {
                Text(problem).font(.tl(size: 13)).foregroundStyle(.red)
            }
            keyboardStatus
        } header: {
            Text("글꼴")
        } footer: {
            Text("앱 화면과 translate-kemo 키보드에 같이 적용돼요. 키보드는 다음에 뜰 때 바뀌어요.")
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.font]) { result in
            switch result {
            case .success(let url): take(url)
            case .failure(let error): problem = error.localizedDescription
            }
        }
    }

    @ViewBuilder private var keyboardStatus: some View {
        if TLFont.groupFolder == nil {
            Label("앱 그룹이 안 잡혀서 키보드는 기본 글꼴로 남아요", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        } else if let seen = TLFont.keyboardSeen {
            Label("키보드 연결됨 · \(seen.formatted(.relative(presentation: .named)))", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        } else {
            Label("키보드가 아직 안 보였어요 — 키보드를 한 번 띄워 보세요", systemImage: "keyboard")
                .foregroundStyle(.secondary)
        }
    }

    private func pick(_ raw: String) {
        problem = nil
        if raw == TLFont.Choice.custom.rawValue, TLFont.customFile == nil {
            importing = true
            return
        }
        TLFont.choice = TLFont.Choice(rawValue: raw) ?? .pretendard
        choiceRaw = raw
        version += 1
    }

    /// 고른 파일을 글꼴 폴더에 custom.<확장자> 로 복사하고 쓸 수 있는지 확인한다
    private func take(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        let folder = TLFont.folder
        let ext = url.pathExtension.isEmpty ? "ttf" : url.pathExtension.lowercased()
        // 같은 이름으로 다시 등록하면 iOS 가 옛 글꼴을 붙잡고 있어서, 매번 새 이름으로 둔다
        let target = folder.appendingPathComponent("custom.\(Int(Date().timeIntervalSince1970)).\(ext)")
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try fm.copyItem(at: url, to: target)
        } catch {
            problem = "가져오지 못했어요: \(error.localizedDescription)"
            return
        }
        guard TLFont.register(target) != nil else {
            try? fm.removeItem(at: target)
            problem = "글꼴 파일이 아닌 것 같아요"
            return
        }
        for old in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where old.lastPathComponent.hasPrefix("custom.") && old != target {
            try? fm.removeItem(at: old)
        }
        TLFont.choice = .custom
        choiceRaw = TLFont.Choice.custom.rawValue
        version += 1
    }
}
