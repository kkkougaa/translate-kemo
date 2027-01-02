import SwiftUI
import UIKit
#if canImport(FoundationModels)
import FoundationModels
#endif

/// 키보드 위에 붙는 패널 — 번역(공유 시트 카드 TLActionView 그대로)과 AI 맞춤법.
/// 창이 따로 뜨는 느낌이 아니라 키보드 윗면에서 올라와 붙은 느낌: 위쪽만 둥글고, 아래는 추천 바에 딱 붙는다.
enum TLKeyboardCard {
    @MainActor
    static func host(_ model: TLActionModel, sink: PanelSink?, onClose: @escaping () -> Void,
                     onReplace: @escaping (String) -> Void) -> UIViewController {
        sink?.onSubmit = { [weak model] in model?.refine($0) }
        return UIHostingController(rootView: TLKeyboardPanel {
            TLActionView(m: model, onClose: onClose, onReplace: onReplace, embedded: true, inKeyboard: true,
                         chips: AnyView(TLToneChips(m: model)))
            if let sink { TLRequestRow(sink: sink, placeholder: "추가 요청 (예: 더 공손하게, 반말로)") }
        })
    }

    @MainActor
    static func clips(onClose: @escaping () -> Void, onPick: @escaping (String) -> Void) -> UIViewController {
        UIHostingController(rootView: TLKeyboardPanel { TLClipPanel(onClose: onClose, onPick: onPick) })
    }

    @MainActor
    static func spell(_ model: TLSpellModel, sink: PanelSink?, onClose: @escaping () -> Void,
                      onReplace: @escaping (String) -> Void) -> UIViewController {
        sink?.onSubmit = { [weak model] in model?.refine($0) }
        return UIHostingController(rootView: TLKeyboardPanel {
            TLSpellView(m: model, onClose: onClose, onReplace: onReplace)
            if let sink { TLRequestRow(sink: sink, placeholder: "추가 요청 (예: 존댓말로, 더 짧게)") }
        })
    }
}

/// 키보드에 붙은 판: 위쪽 모서리만 둥글게, 손잡이, 위로 옅은 그림자
struct TLKeyboardPanel<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(Color(UIColor.tertiaryLabel)).frame(width: 36, height: 4).padding(.top, 6)
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(
            UnevenRoundedRectangle(topLeadingRadius: 20, topTrailingRadius: 20, style: .continuous)
                .fill(Color(UIColor.systemBackground))
                .shadow(color: .black.opacity(0.12), radius: 8, y: -2)
        )
        .padding(.horizontal, 4)
        .padding(.top, 4)
    }
}

// MARK: AI 맞춤법

@MainActor
final class TLSpellModel: ObservableObject {
    @Published private(set) var source = ""
    private var full = ""
    @Published private(set) var result = ""
    @Published private(set) var error = ""
    @Published private(set) var busy = false
    @Published private(set) var done = false
    @Published private(set) var needKey = false
    @Published var toast: String?
    private var task: Task<Void, Never>?
    private var settings = TLActionStore.load()
    /// 요청 칸에서 보낸 추가 요청 (다시 고칠 때 붙인다)
    private var request = ""
    /// 이번에 쓴 엔진 ("애플" / "제미나이"), 창 머리에 작게
    @Published private(set) var engineName = ""
    /// 커서가 있는 어절 하나 (있으면 "이 어절만" 을 고를 수 있다)와 그것만 고치는 중인지
    @Published private(set) var word: String?
    @Published private(set) var wordOnly = false
    private var context = ""

    func pick(wordOnly on: Bool) {
        guard on != wordOnly else { return }
        wordOnly = on
        run()
    }

    var unchanged: Bool { done && result.trimmed == source.trimmed }

    /// `word`: 커서가 있는 어절, `marked`: 그 어절에 ⟦ ⟧ 를 친 앞뒤 글
    func start(_ text: String, word: String? = nil, marked: String = "") {
        full = String(text.prefix(FieldReader.limit))
        (self.word, context) = (word, marked)
        run()
    }

    func fail(_ message: String) { (busy, error) = (false, message) }

    /// 글을 끝까지 읽는 중
    func setReading(_ text: String) { (source, busy) = (text, true) }

    /// 추가 요청을 반영해 다시: 이때는 맞춤법만이 아니라 요청대로 고쳐도 된다
    func refine(_ req: String) {
        request = req
        run()
    }

    func pasteKey() {
        guard let k = UIPasteboard.general.string?.trimmed, !k.isEmpty else { error = "복사해 둔 키가 없어요."; return }
        TLActionStore.saveOwnKey(k)
        settings = TLActionStore.load()
        run()
    }

    func run() {
        task?.cancel()
        source = wordOnly ? word ?? full : full
        let text = source
        guard !text.trimmed.isEmpty else { return }
        let apple = TLSpellEngine.useApple && TLSpellEngine.appleReady
        guard apple || settings.hasKey else { needKey = true; return }
        needKey = false
        busy = true; done = false; result = ""; error = ""
        let prompt = (wordOnly ? Self.wordPrompt(context) : """
        너는 맞춤법 교정기다. 아래 [글]의 맞춤법, 띄어쓰기, 오타, 문장부호만 고쳐라.
        - 말투(반말·존댓말), 신조어·줄임말·초성체(ㅋㅋ, ㄱㅊ 등), 이모지, 줄바꿈, 언어는 그대로 둔다.
        - 뜻을 바꾸거나 문장을 새로 쓰지 않는다. 고칠 게 없으면 그대로 돌려준다.
        - 설명, 따옴표, 머리말 없이 고친 글만 출력한다.
        [글]
        \(text)
        """) + (request.isEmpty ? "" : """

        [추가 요청] \(request)
        위 요청은 맞춤법 규칙보다 우선한다. 요청대로 [글]을 고쳐 쓰되, 고친 글만 출력한다.
        """)
        task = Task { [weak self, settings = self.settings] in
            do {
                let full = try await Self.ask(prompt, settings: settings, engine: { self?.engineName = $0; self?.result = "" },
                                              partial: { self?.result = $0.trimmedStart })
                guard let self, !Task.isCancelled else { return }
                // 원문 끝의 줄바꿈·공백은 그대로 살린다
                let tail = String(text.reversed().prefix { $0.isWhitespace }.reversed())
                self.result = full.trimmed + tail
                self.busy = false
                self.done = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch is CancellationError {
            } catch {
                guard let self else { return }
                self.busy = false
                self.error = "오류: " + error.localizedDescription
                if error.localizedDescription.contains("API 키") { self.needKey = true }
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }

    private static func wordPrompt(_ marked: String) -> String {
        """
        너는 오타 교정기다. 아래 [글]에서 ⟦ ⟧ 로 표시한 어절 하나의 오타와 맞춤법만 앞뒤 맥락에 맞게 고쳐라.
        - 휴대폰 두벌식 자판에서 옆 키를 누르거나, 키를 빠뜨리거나, 두 번 누른 오타가 많다.
        - 말투, 신조어·줄임말·초성체, 언어는 그대로 둔다. 고칠 게 없으면 그 어절을 그대로 돌려준다.
        - 나머지 글, ⟦ ⟧, 설명, 따옴표 없이 고친 어절만 출력한다.
        [글]
        \(marked)
        """
    }

    /// 어절 하나만 AI 로 (연필 다음의 "AI로"). `rejected`: 키보드가 먼저 고쳤는데 사용자가 더 고쳐 달라고 한 글
    static func fixWord(marked: String, rejected: String?) async throws -> String {
        var prompt = wordPrompt(marked)
        if let rejected { prompt += "\n\n[참고] 키보드가 먼저 \"\(rejected)\" 로 고쳤지만 사용자가 다시 봐 달라고 했다. 문맥에 더 맞는 말이 있으면 그것을 출력한다." }
        let out = try await ask(prompt, settings: TLActionStore.load(), engine: { _ in }, partial: { _ in })
        return out.replacingOccurrences(of: "⟦", with: "").replacingOccurrences(of: "⟧", with: "").trimmed
    }

    struct NoKey: LocalizedError { var errorDescription: String? { "API 키가 필요해요" } }

    /// 애플 AI 로 묻고, 안 되면 (모델 준비 중, 키보드에서 막힘 등) 제미나이로
    private static func ask(_ prompt: String, settings: TLActionSettings, engine: (String) -> Void,
                            partial: @escaping @MainActor (String) -> Void) async throws -> String {
        if TLSpellEngine.useApple && TLSpellEngine.appleReady {
            engine("애플")
            do {
                let full = try await TLSpellEngine.appleStream(prompt, temperature: 0.1, partial: { partial($0) })
                if !full.isEmpty { return full }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                guard settings.hasKey else { throw error }
            }
        }
        guard settings.hasKey else { throw NoKey() }
        engine("제미나이")
        var gen: [String: Any] = ["temperature": 0.1, "maxOutputTokens": 8192]
        if !settings.thinking { gen["thinkingConfig"] = Gemini.thinkingOff(settings.effectiveModel) }
        let body: [String: Any] = ["contents": [["parts": [["text": prompt]]]], "generationConfig": gen]
        let model = settings.effectiveModel, key = settings.apiKey.trimmed
        return try await Gemini.withRetry {
            try await Gemini.streamOnce(model: model, key: key, body: body, timeout: 25) { partial($0) }
        }
    }

    func cancel() { task?.cancel() }

    func copy() {
        UIPasteboard.general.string = result
        Haptics.light()
        withAnimation { toast = "복사했어요" }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            withAnimation { self?.toast = nil }
        }
    }

    /// 고친 낱말에 색을 칠한 글 (낱말 단위로 원문과 비교)
    static func marked(_ old: String, _ new: String, tint: Color) -> AttributedString {
        let a = old.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        let b = new.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        var inserted = Set<Int>()
        for change in b.difference(from: a) { if case .insert(let o, _, _) = change { inserted.insert(o) } }
        var out = AttributedString()
        for (i, word) in b.enumerated() {
            var piece = AttributedString(word)
            if inserted.contains(i), !word.isEmpty {
                piece.backgroundColor = tint.opacity(0.22)
                piece.foregroundColor = tint
            }
            out += piece
            if i < b.count - 1 { out += AttributedString(" ") }
        }
        return out
    }
}

struct TLSpellView: View {
    @ObservedObject var m: TLSpellModel
    let onClose: () -> Void
    let onReplace: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sparkle").font(.tl(size: 15, weight: .semibold))
                Text("AI 맞춤법").font(.tl(size: 15, weight: .semibold)).lineLimit(1)
                if !m.engineName.isEmpty {
                    Text(m.engineName).font(.tl(size: 11)).foregroundStyle(.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 2).background(Color.taFill, in: Capsule())
                }
                if m.busy { ProgressView().controlSize(.small).padding(.leading, 2) }
                Spacer()
                if let toast = m.toast { Text(toast).font(.tl(size: 13)).foregroundStyle(Color.taAccent) }
                Button { m.cancel(); onClose() } label: {
                    Image(systemName: "xmark").font(.tl(size: 13, weight: .bold))
                        .frame(width: 28, height: 28).background(Color.taFill, in: Circle())
                }
                .foregroundStyle(.secondary)
            }
            if let word = m.word {
                HStack(spacing: 6) {
                    TLChip(title: "글 전체", on: !m.wordOnly) { m.pick(wordOnly: false) }
                    TLChip(title: "이 어절만: \(word)", on: m.wordOnly) { m.pick(wordOnly: true) }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if m.needKey {
                        Text("Gemini API 키가 필요해요. 키를 복사해 두고 아래를 눌러 주세요.")
                            .font(.tl(size: 14)).foregroundStyle(.secondary)
                        Button("복사한 키 붙여 넣기") { m.pasteKey() }.buttonStyle(.bordered)
                    }
                    if !m.error.isEmpty {
                        Text(m.error).font(.tl(size: 14)).foregroundStyle(Color.taRed)
                    }
                    if m.unchanged {
                        Text("고칠 곳이 없어요 👍").font(.tl(size: 15, weight: .medium)).foregroundStyle(Color.taAccent)
                    }
                    if !m.result.isEmpty {
                        Text(m.done ? TLSpellModel.marked(m.source, m.result, tint: .taAccent) : AttributedString(m.result))
                            .font(.tl(size: 16))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            if m.done, !m.unchanged {
                HStack(spacing: 8) {
                    Button { m.run() } label: { Label("다시", systemImage: "arrow.clockwise") }
                        .buttonStyle(.bordered)
                    Button { m.copy() } label: { Label("복사", systemImage: "doc.on.doc") }
                        .buttonStyle(.bordered)
                    Spacer()
                    Button { onReplace(m.result) } label: { Text("바꿔 넣기").font(.tl(size: 15, weight: .semibold)) }
                        .buttonStyle(.borderedProminent).tint(Color.taAccent)
                }
                .font(.tl(size: 14))
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }
}

// MARK: 패널 안 요청 칸

/// 패널의 요청 칸: 누르면 키보드 키가 앱 대신 이 칸으로 들어간다 (ProxyClient.sink).
@MainActor
final class PanelSink: ObservableObject {
    @Published var text = ""
    @Published private(set) var active = false
    /// 켜고 끌 때 키보드가 치던 글자를 먼저 확정하고 통로를 바꾼다
    var onActive: ((Bool) -> Void)?
    var onSubmit: ((String) -> Void)?

    func setActive(_ on: Bool) {
        guard on != active else { return }
        if !on { onActive?(false) } // 치던 글자를 이 칸에 확정한 뒤 닫는다
        active = on
        if on { onActive?(true) }
    }

    func submit() {
        setActive(false)
        let t = text.trimmed
        guard !t.isEmpty else { return }
        text = ""
        onSubmit?(t)
    }
}

struct TLRequestRow: View {
    @ObservedObject var sink: PanelSink
    let placeholder: String
    @State private var blink = false

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 1) {
                if sink.text.isEmpty && !sink.active {
                    Text(placeholder).foregroundStyle(Color.taText3).lineLimit(1)
                } else {
                    Text(sink.text).lineLimit(1).truncationMode(.head)
                    if sink.active {
                        RoundedRectangle(cornerRadius: 1).fill(Color.taAccent).frame(width: 2, height: 18)
                            .opacity(blink ? 0 : 1)
                            .onAppear { withAnimation(.easeInOut(duration: 0.5).repeatForever()) { blink = true } }
                    }
                }
                Spacer(minLength: 0)
            }
            .font(.tl(size: 15))
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(Color.taFill, in: Capsule())
            .overlay(Capsule().stroke(sink.active ? Color.taAccent : .clear, lineWidth: 1.5))
            .contentShape(Capsule())
            .onTapGesture { sink.setActive(!sink.active) }
            Button { sink.submit() } label: {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 30))
            }
            .foregroundStyle(sink.text.trimmed.isEmpty ? Color.taText3 : Color.taAccent)
            .disabled(sink.text.trimmed.isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }
}

// MARK: 클립보드 기록

struct TLClipPanel: View {
    let onClose: () -> Void
    let onPick: (String) -> Void
    @State private var items = ClipHistory.load()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "list.clipboard").font(.tl(size: 15, weight: .semibold))
                Text("클립보드 기록").font(.tl(size: 15, weight: .semibold))
                Spacer()
                if items.contains(where: { !$0.pinned }) {
                    Button("지우기") { ClipHistory.clear(); items = ClipHistory.load() }
                        .font(.tl(size: 13)).foregroundStyle(.secondary)
                }
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.tl(size: 13, weight: .bold))
                        .frame(width: 28, height: 28).background(Color.taFill, in: Circle())
                }
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            if items.isEmpty {
                Text("아직 없어요. 키보드가 떠 있을 때 복사한 글이 여기 모여요.")
                    .font(.tl(size: 14)).foregroundStyle(.secondary).padding(14)
            }
            List {
                ForEach(items) { item in
                    Button { onPick(item.text) } label: {
                        HStack(alignment: .top, spacing: 8) {
                            Text(item.text).font(.tl(size: 15)).lineLimit(2).foregroundStyle(.primary)
                            Spacer(minLength: 0)
                            if item.pinned { Image(systemName: "pin.fill").font(.system(size: 11)).foregroundStyle(Color.taAccent) }
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) { ClipHistory.remove(item.text); items = ClipHistory.load() } label: { Label("지우기", systemImage: "trash") }
                    }
                    .swipeActions(edge: .leading) {
                        Button { ClipHistory.togglePin(item.text); items = ClipHistory.load() } label: {
                            Label(item.pinned ? "고정 풀기" : "고정", systemImage: item.pinned ? "pin.slash" : "pin")
                        }
                        .tint(.taAccent)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
        .padding(.top, 6)
    }
}

// MARK: 말투 칩

/// 둥근 선택 칩 (고른 것은 강조색)
struct TLChip<Icon: View>: View {
    let title: String
    let on: Bool
    @ViewBuilder var icon: Icon
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                icon
                Text(title).font(.tl(size: 13, weight: on ? .semibold : .regular)).lineLimit(1)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(on ? Color.taAccent.opacity(0.18) : Color.taFill, in: Capsule())
            .overlay(Capsule().stroke(on ? Color.taAccent : .clear, lineWidth: 1))
            .foregroundStyle(on ? Color.taAccent : .primary)
        }
        .buttonStyle(.plain)
    }
}

extension TLChip where Icon == EmptyView {
    init(title: String, on: Bool, action: @escaping () -> Void) {
        self.init(title: title, on: on, icon: { EmptyView() }, action: action)
    }
}

/// 번역 카드의 말투 칩: 앱에 등록한 말투로 번역한다 (캐릭터 말투는 얼굴과 함께). 다시 누르면 원래 말투로
struct TLToneChips: View {
    @ObservedObject var m: TLActionModel
    var tones = TLKeyboardTone.load()
    var avatar = TLKeyboardTone.avatar()

    var body: some View {
        if !tones.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(tones) { t in
                        TLChip(title: t.name, on: m.tone?.name == t.name, icon: {
                            if t.character {
                                if let avatar {
                                    Image(uiImage: avatar).resizable().scaledToFill().frame(width: 18, height: 18).clipShape(Circle())
                                } else {
                                    Image(systemName: "person.crop.circle").font(.tl(size: 14))
                                }
                            }
                        }, action: { m.pickTone(t.translation) })
                    }
                }
            }
        }
    }
}

/// 앱에 등록한 말투 하나 (TLShare 가 앱 그룹 "tl.kb_tones" 에 JSON 으로 써 둔다)
struct TLKeyboardTone: Identifiable, Hashable {
    let name: String
    let prompt: String
    let character: Bool
    var id: String { name }
    /// 번역 프롬프트에 넣는 꼴
    var translation: Tone { Tone(id: character ? "character" : "kb:" + name, name: name, prompt: prompt) }

    static let group = "group.com.kouga.kemotranslate"

    static func load() -> [TLKeyboardTone] {
        guard let json = UserDefaults(suiteName: group)?.string(forKey: "tl.kb_tones"),
              let list = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: String]] else { return [] }
        return list.compactMap { d in
            guard let name = d["name"], !name.isEmpty, let prompt = d["prompt"], !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return nil }
            return TLKeyboardTone(name: name, prompt: prompt, character: d["char"] == "1")
        }
    }

    static func avatar() -> UIImage? {
        guard let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("tl-avatar.png"), let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }
}

// MARK: 맞춤법 엔진

/// AI 창의 엔진: 애플 온디바이스 (무료·오프라인, Apple Intelligence 필요) 또는 제미나이.
/// 앱 설정 "kbSpellEngine" ("apple" 기본 / "gemini"). 애플이 안 되면 제미나이로 넘어간다.
enum TLSpellEngine {
    static let key = "kbSpellEngine"
    static var useApple: Bool { LanguagePreferences.defaults?.string(forKey: key) != "gemini" }

    static var appleReady: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26, *) { return SystemLanguageModel.default.isAvailable }
        #endif
        return false
    }

    /// 애플 모델로 한 번: 받는 대로 partial 에 넘기고 다 받은 글을 돌려준다
    @MainActor
    static func appleStream(_ prompt: String, temperature: Double, partial: @escaping (String) -> Void) async throws -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26, *) {
            let session = LanguageModelSession()
            var last = ""
            for try await snapshot in session.streamResponse(to: prompt, options: GenerationOptions(temperature: temperature)) {
                try Task.checkCancellation()
                last = snapshot.content
                partial(last)
            }
            return last
        }
        #endif
        throw NSError(domain: "TLSpellEngine", code: 1, userInfo: [NSLocalizedDescriptionKey: "이 기기에선 애플 AI 를 쓸 수 없어요"])
    }
}
