import Foundation
import SwiftUI
import UIKit

// 기기 안 번역 — 모델 파일 관리. 엔진과 프롬프트는 Shared/TLPlamoEngine.swift (확장도 같이 쓴다).
// 모델(GGUF)은 앱에 넣지 않는다. 이용자가 Hugging Face 에서 받은 .gguf 를 설정에서 가져오면
// 앱 그룹 폴더의 PLaMo/model.gguf 로 복사해 두고 쓴다 (iCloud 백업 제외).

@MainActor
final class TLPlamo: ObservableObject {
    static let shared = TLPlamo()
    private let d = UserDefaults.standard

    /// 가져온 파일의 원래 이름 (예: plamo-3-translate-2b-Q4_K_M.gguf)
    @Published private(set) var fileName: String
    @Published private(set) var fileSize: Int64 = 0
    @Published private(set) var importing = false
    @Published var message: String?
    /// 받는 중인 파일 이름과 진행 (0…1)
    @Published private(set) var downloading: String?
    @Published private(set) var progress: Double = 0
    private var downloadTask: URLSessionDownloadTask?

    /// 바로 받기 — pfnet 공식 GGUF 저장소의 4비트(Q4_K_M). 크기는 Hugging Face 에 적힌 값
    struct Preset: Identifiable {
        let size: String, bytes: Int64, note: String
        var id: String { size }
        var file: String { "plamo-3-translate-\(size)-Q4_K_M.gguf" }
        var url: URL { URL(string: "https://huggingface.co/pfnet/plamo-3-translate-\(size)-GGUF/resolve/main/\(file)")! }
    }
    static let presets = [
        Preset(size: "2b", bytes: 1_810_000_000, note: "추천 · 번역이 더 좋아요"),
        Preset(size: "0.8b", bytes: 570_000_000, note: "가볍고 빨라요"),
    ]

    static let collectionURL = URL(string: "https://huggingface.co/collections/pfnet/plamo-3-translate")!

    var installed: Bool { TLPlamoFiles.installed }
    /// 엔진이 들어 있고 모델도 있나
    var ready: Bool { TLPlamoEngine.compiled && installed }
    /// 이름에서 크기를 읽는다 (0.8b · 2b · 8b · 31b)
    var sizeLabel: String {
        let n = fileName.lowercased()
        for s in ["0.8b", "31b", "8b", "2b"] where n.contains("-" + s) { return s.uppercased() }
        return ""
    }

    private init() {
        fileName = d.string(forKey: "tl.plamo_file") ?? ""
        Self.migrate()
        refreshSize()
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                               object: nil, queue: .main) { _ in
            TLPlamoEngine.shared.unload()
        }
    }

    /// 첫 버전은 앱 자신의 폴더에 뒀다 — 확장도 읽게 앱 그룹 폴더로 옮긴다 (같은 디스크라 금방)
    private static func migrate() {
        let fm = FileManager.default
        let old = TLPlamoFiles.legacyFolder.appendingPathComponent("model.gguf")
        let new = TLPlamoFiles.modelURL
        guard old != new, fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) else { return }
        try? fm.createDirectory(at: TLPlamoFiles.folder, withIntermediateDirectories: true)
        if (try? fm.moveItem(at: old, to: new)) != nil { excludeFromBackup(new) }
    }

    nonisolated private static func excludeFromBackup(_ url: URL) {
        var u = url
        var rv = URLResourceValues()
        rv.isExcludedFromBackup = true
        try? u.setResourceValues(rv)
    }

    private func refreshSize() {
        let a = try? FileManager.default.attributesOfItem(atPath: TLPlamoFiles.modelURL.path)
        fileSize = (a?[.size] as? NSNumber)?.int64Value ?? 0
        if !installed { fileName = "" }
        UserDefaults(suiteName: TLPlamoFiles.group)?.set(installed, forKey: "tl.plamo_ready")
    }

    /// 파일 앱에서 고른 .gguf 를 앱 안으로 복사한다. 1~2GB 라 백그라운드에서.
    func importModel(from url: URL) {
        guard !importing else { return }
        importing = true
        message = nil
        let name = url.lastPathComponent
        Task.detached(priority: .userInitiated) {
            let result: Result<Void, Error> = Result {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                // GGUF 파일은 'GGUF' 네 글자로 시작한다
                let h = try FileHandle(forReadingFrom: url)
                let magic = try h.read(upToCount: 4) ?? Data()
                try? h.close()
                guard magic == Data("GGUF".utf8) else {
                    throw GeminiError(message: "GGUF 파일이 아니에요. Hugging Face 의 …-GGUF 저장소에서 .gguf 파일을 받아 주세요.")
                }
                let fm = FileManager.default
                try fm.createDirectory(at: TLPlamoFiles.folder, withIntermediateDirectories: true)
                let tmp = TLPlamoFiles.folder.appendingPathComponent("incoming.gguf")
                try? fm.removeItem(at: tmp)
                try fm.copyItem(at: url, to: tmp)
                // 쓰던 모델을 내리고 바꿔 끼운다
                TLPlamoEngine.shared.cancelCurrent()
                TLPlamoEngine.shared.unload(wait: true)
                try? fm.removeItem(at: TLPlamoFiles.modelURL)
                try fm.moveItem(at: tmp, to: TLPlamoFiles.modelURL)
                TLPlamo.excludeFromBackup(TLPlamoFiles.modelURL)
            }
            await MainActor.run {
                let s = TLPlamo.shared
                s.importing = false
                switch result {
                case .success:
                    s.fileName = name
                    s.d.set(name, forKey: "tl.plamo_file")
                    s.message = "가져왔어요"
                    TLHaptic.done()
                case .failure(let e):
                    try? FileManager.default.removeItem(at: TLPlamoFiles.folder.appendingPathComponent("incoming.gguf"))
                    s.message = (e as? GeminiError)?.message ?? "가져오지 못했어요: " + e.localizedDescription
                    TLHaptic.error()
                }
                s.refreshSize()
            }
        }
    }

    /// 4비트 모델을 앱에서 바로 받는다. 다 받으면 쓰던 모델과 바꿔 끼운다.
    /// 일반 세션이라 받는 동안 앱을 켜 둬야 한다 (화면이 꺼지지 않게 해 둔다).
    func download(_ preset: Preset) {
        guard !importing, downloading == nil else { return }
        downloading = preset.file
        progress = 0
        message = nil
        UIApplication.shared.isIdleTimerDisabled = true
        let name = preset.file
        let delegate = TLPlamoDownload(
            progress: { p in Task { @MainActor in TLPlamo.shared.progress = p } },
            finished: { result in
                Task { @MainActor in
                    let s = TLPlamo.shared
                    s.downloading = nil
                    s.downloadTask = nil
                    UIApplication.shared.isIdleTimerDisabled = false
                    switch result {
                    case .success:
                        s.fileName = name
                        s.d.set(name, forKey: "tl.plamo_file")
                        s.message = "받았어요"
                        TLHaptic.done()
                    case .failure(let e as NSError) where e.code == NSURLErrorCancelled:
                        s.message = "받기를 멈췄어요"
                    case .failure(let e):
                        s.message = (e as? GeminiError)?.message ?? "받지 못했어요: " + e.localizedDescription
                        TLHaptic.error()
                    }
                    s.refreshSize()
                }
            })
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        let task = session.downloadTask(with: preset.url)
        downloadTask = task
        task.resume()
        session.finishTasksAndInvalidate()
    }

    func cancelDownload() { downloadTask?.cancel() }

    /// 받거나 가져온 임시 파일을 모델 자리에 끼운다 (GGUF 인지 먼저 본다). 백그라운드에서 부른다.
    nonisolated static func install(_ tmp: URL) throws {
        let h = try FileHandle(forReadingFrom: tmp)
        let magic = try h.read(upToCount: 4) ?? Data()
        try? h.close()
        guard magic == Data("GGUF".utf8) else {
            try? FileManager.default.removeItem(at: tmp)
            throw GeminiError(message: "받은 파일이 GGUF 가 아니에요. 잠시 뒤 다시 받아 주세요.")
        }
        let fm = FileManager.default
        TLPlamoEngine.shared.cancelCurrent()
        TLPlamoEngine.shared.unload(wait: true)
        try? fm.removeItem(at: TLPlamoFiles.modelURL)
        try fm.moveItem(at: tmp, to: TLPlamoFiles.modelURL)
        excludeFromBackup(TLPlamoFiles.modelURL)
    }

    func removeModel() {
        TLPlamoEngine.shared.cancelCurrent()
        TLPlamoEngine.shared.unload(wait: true)
        try? FileManager.default.removeItem(at: TLPlamoFiles.modelURL)
        fileName = ""
        d.removeObject(forKey: "tl.plamo_file")
        message = nil
        refreshSize()
    }
}

// MARK: 엔진 배지 (메인 화면 위 드롭다운)

/// 지금 번역 엔진 — 로고 + 이름
struct TLEngineBadge: View {
    let engine: String
    var height: CGFloat = 15

    var body: some View {
        if engine == "plamo" {
            HStack(spacing: 5) {
                Image("plamo")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(height: height - 5)
                Text("PLaMo")
                    .font(.tl(size: height, weight: .semibold))
                    .tracking(-0.3)
                    .foregroundStyle(Color.primary)
            }
            .accessibilityElement(children: .combine)
        } else {
            HStack(spacing: 4) {
                Image("gemini")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: height, height: height)
                Text("Gemini")
                    .font(.tl(size: height, weight: .semibold))
                    .tracking(-0.3)
                    .foregroundStyle(Color.primary)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// 모델 받기 진행 알림. 다 받은 파일은 이 함수 안에서 옮겨야 해서(끝나면 지워진다) 여기서 끼운다.
final class TLPlamoDownload: NSObject, URLSessionDownloadDelegate {
    private let progress: (Double) -> Void
    private let finished: (Result<Void, Error>) -> Void
    private var done = false
    private var lastSent = -1.0

    init(progress: @escaping (Double) -> Void, finished: @escaping (Result<Void, Error>) -> Void) {
        self.progress = progress
        self.finished = finished
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let p = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        if p - lastSent >= 0.005 { lastSent = p; progress(p) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        done = true
        if let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 200 {
            finished(.failure(GeminiError(message: "받지 못했어요 (HTTP \(http.statusCode))")))
            return
        }
        finished(Result {
            let fm = FileManager.default
            try fm.createDirectory(at: TLPlamoFiles.folder, withIntermediateDirectories: true)
            let tmp = TLPlamoFiles.folder.appendingPathComponent("incoming.gguf")
            try? fm.removeItem(at: tmp)
            try fm.moveItem(at: location, to: tmp)
            try TLPlamo.install(tmp)
        })
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error, !done { done = true; finished(.failure(error)) }
    }
}
