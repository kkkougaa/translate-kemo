import SwiftUI
import UIKit

// 공유 시트 → "translate-kemo". 앱을 열지 않고 호스트 앱 위에 작은 카드로 번역을 띄운다.
// 번역 규칙(프롬프트·뒷정리·용어집)은 본 앱과 같은 TLPrompt · TLText 를 그대로 쓴다.

extension Color {
    /// 번역기 액센트 — 본 앱 Color.tlAccent 와 같은 값
    static let taAccent = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0x3E / 255, green: 0xCB / 255, blue: 0xA8 / 255, alpha: 1)
        : UIColor(red: 0x0E / 255, green: 0x8A / 255, blue: 0x6F / 255, alpha: 1) })
    static let taAccentDark = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0x6F / 255, green: 0xE0 / 255, blue: 0xC4 / 255, alpha: 1)
        : UIColor(red: 0x0B / 255, green: 0x6E / 255, blue: 0x58 / 255, alpha: 1) })
    static let taRed = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 1, green: 0x7A / 255, blue: 0x5C / 255, alpha: 1)
        : UIColor(red: 0xC1 / 255, green: 0x45 / 255, blue: 0x2A / 255, alpha: 1) })
    static let taFill = Color(UIColor.tertiarySystemFill)
    static let taText2 = Color(UIColor.secondaryLabel)
    static let taText3 = Color(UIColor.tertiaryLabel)
    static let taCard = Color(UIColor.systemBackground)
}

// MARK: 모델

@MainActor
final class TLActionModel: ObservableObject {
    @Published private(set) var source = ""
    @Published private(set) var srcLang = "ko"
    @Published private(set) var tgtLang = "ja"
    @Published private(set) var result = ""
    @Published private(set) var comment = ""
    @Published private(set) var error = ""
    @Published private(set) var busy = false
    @Published private(set) var streaming = false
    @Published private(set) var done = false
    @Published private(set) var empty = false
    @Published private(set) var needKey = false
    @Published var keyInput = ""
    @Published var toast: String?
    /// 받은 글에 바로 답장 — 한국어로 쓰면 상대 언어로 옮긴다
    @Published var replyInput = ""
    @Published private(set) var reply = ""
    @Published private(set) var replyBusy = false
    @Published private(set) var replyError = ""

    private var settings = TLActionStore.load()
    private var task: Task<Void, Never>?
    private var seq = 0
    private var replyTask: Task<Void, Never>?
    private var replySeq = 0

    var toKO: Bool { srcLang != "ko" }
    /// 답장을 쓸 수 있나 — 상대 글(외국어)을 한국어로 읽고 난 뒤
    var canReply: Bool { toKO && done && !result.isEmpty }
    var replyName: String { TLLang.cfg(srcLang).label }
    var outLang: String { toKO ? "ko" : tgtLang }
    var srcName: String { srcLang == "ko" ? "한국어" : TLLang.cfg(srcLang).label }
    var tgtName: String { toKO ? "한국어" : TLLang.cfg(tgtLang).label }

    func setText(_ t: String) {
        source = String(t.trimmed.prefix(12_000))
        empty = source.isEmpty
        guard !empty else { return }
        detect()
        translate()
    }

    func setEmpty() { (empty, busy) = (true, false) }

    /// 키보드가 입력칸 글을 끝까지 읽는 중: 지금 보이는 글을 먼저 보여 준다
    func setReading(_ t: String) {
        source = t.trimmed
        detect()
        busy = true
    }

    /// 번역은 못 하지만 글과 함께 알릴 것 (키보드에 전체 접근 허용이 없을 때)
    func setNotice(_ t: String, _ msg: String) {
        source = String(t.trimmed.prefix(12_000))
        empty = false
        detect()
        busy = false
        error = msg
    }

    /// 본 앱의 자동 감지와 같다. 한국어면 마지막에 고른 언어로, 외국어면 한국어로.
    private func detect() {
        switch TLText.detectInputLang(source) {
        case "ja": srcLang = "ja"; tgtLang = "ja"
        case "en": srcLang = "en"; tgtLang = "en"
        case "foreign": srcLang = settings.lastTgt; tgtLang = settings.lastTgt
        default: srcLang = "ko"; tgtLang = settings.lastTgt
        }
    }

    /// 자동 감지가 틀렸을 때 원문 언어를 손으로 고친다.
    /// 한국어로 고르면 마지막에 고른 언어로, 외국어로 고르면 그 언어 → 한국어로 다시 번역한다.
    func pickSource(_ l: String) {
        guard l != srcLang else { return }
        if l == "ko" {
            srcLang = "ko"
            tgtLang = settings.lastTgt
        } else {
            srcLang = l
            tgtLang = l
        }
        translate()
    }

    /// 키보드 번역 카드의 말투 칩: 같은 칩을 다시 누르면 원래 말투로
    @Published private(set) var tone: Tone?
    func pickTone(_ t: Tone) {
        tone = tone?.id == t.id ? nil : t
        translate()
    }

    func pickTarget(_ l: String) {
        guard !toKO, l != tgtLang else { return }
        tgtLang = l
        translate()
    }

    func saveKey() {
        let k = keyInput.trimmed
        guard !k.isEmpty else { return }
        TLActionStore.saveOwnKey(k)
        settings.apiKey = k
        keyInput = ""
        translate()
    }

    /// 키보드 패널의 요청 칸: 요청을 붙여 다시 번역한다
    private var request = ""
    func refine(_ req: String) {
        request = "[추가 요청] " + req + "\n이 요청을 반영해 번역하세요."
            + (result.isEmpty ? "" : "\n[직전 번역]\n" + String(result.prefix(1500)))
        translate()
    }

    func translate() {
        task?.cancel()
        seq += 1
        let my = seq
        let text = source.trimmed
        guard !text.isEmpty else { return }
        guard settings.hasKey else { needKey = true; return }
        needKey = false
        busy = true; streaming = false; done = false
        result = ""; comment = ""; error = ""

        let sLang = srcLang, tLang = tgtLang
        let draw: @MainActor (String) -> Void = { [weak self] full in
            guard let self, my == self.seq else { return }
            self.streaming = true
            self.result = TLText.splitComment(full).body.trimmedStart
        }

        task = Task { [weak self] in
            guard let self else { return }
            do {
                let out = try await self.run(text, srcLang: sLang, tgtLang: tLang, strict: request.isEmpty,
                                             extra: request, tone: tone, draw: draw)
                guard my == self.seq else { return }
                self.result = out.text
                self.comment = out.comment
                self.busy = false
                self.streaming = false
                self.done = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch is CancellationError {
            } catch {
                guard my == self.seq else { return }
                self.busy = false
                self.streaming = false
                self.error = "오류: " + error.localizedDescription
                // 키가 틀렸으면 바로 다시 넣을 수 있게 칸을 연다
                if error.localizedDescription.contains("API 키") { self.needKey = true }
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }

    /// 한국어 답장을 상대 글의 언어로. 상대 글은 가리키는 말·낱말을 맞추는 참고로만 넘긴다.
    func translateReply() {
        replyTask?.cancel()
        replySeq += 1
        let my = replySeq
        let text = replyInput.trimmed
        guard !text.isEmpty, toKO else { return }
        guard settings.hasKey else { needKey = true; return }
        replyBusy = true
        reply = ""; replyError = ""

        let extra = "[원문]은 상대가 보낸 아래 글에 대한 답장입니다. 상대 글은 무엇을 가리키는지, "
            + "상대가 쓴 낱말과 호칭이 무엇인지 알아보는 데만 쓰고, 상대 글을 번역하거나 결과에 넣지 마세요.\n"
            + "[상대 글]\n" + String(source.prefix(1500))
        let tLang = srcLang
        let draw: @MainActor (String) -> Void = { [weak self] full in
            guard let self, my == self.replySeq else { return }
            self.reply = TLText.splitComment(full).body.trimmedStart
        }

        replyTask = Task { [weak self] in
            guard let self else { return }
            do {
                let out = try await self.run(text, srcLang: "ko", tgtLang: tLang, strict: false, extra: extra, draw: draw)
                guard my == self.replySeq else { return }
                self.reply = out.text
                self.replyBusy = false
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch is CancellationError {
            } catch {
                guard my == self.replySeq else { return }
                self.replyBusy = false
                self.replyError = "오류: " + error.localizedDescription
                if error.localizedDescription.contains("API 키") { self.needKey = true }
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }

    func copyReply() {
        guard !reply.isEmpty, !replyBusy else { return }
        UIPasteboard.general.string = reply
        Haptics.light()
        show("답장을 복사했어요")
    }

    /// 번역 요청 하나 — 프롬프트를 만들고 흘려 받은 뒤 본 앱과 같은 규칙으로 다듬는다
    private func run(_ text: String, srcLang sLang: String, tgtLang tLang: String, strict: Bool, extra: String, tone: Tone? = nil,
                     draw: @escaping @MainActor (String) -> Void) async throws -> (text: String, comment: String) {
        let s = settings
        let outL = sLang == "ko" ? tLang : "ko", toKO = sLang != "ko"
        let glossary = Glossary.parse(s.glossary[tLang] ?? "")
        let ctx = TLPrompt.Context(srcLang: sLang, tgtLang: tLang, tone: tone?.id ?? "none", strict: strict,
                                   extraOn: !extra.isEmpty, extraText: extra, charPrompt: tone?.id == "character" ? tone?.prompt ?? "" : s.charPrompt,
                                   tones: TLPrompt.defaultTones + (tone.map { [$0] } ?? []), glossary: glossary, bannedRaw: s.banned[tLang] ?? "")
        let prompt = TLPrompt.build(text, ctx)
        let parsed = TLText.parseInput(text)
        var gen: [String: Any] = ["temperature": 0.3, "maxOutputTokens": 8192]
        if !s.thinking { gen["thinkingConfig"] = Gemini.thinkingOff(s.effectiveModel) }
        let body: [String: Any] = ["contents": [["parts": [["text": prompt]]]], "generationConfig": gen]
        let timeout: TimeInterval = s.thinking ? 90 : 25
        let model = s.effectiveModel, key = s.apiKey.trimmed

        let full = try await Gemini.withRetry {
            try await Gemini.streamOnce(model: model, key: key, body: body, timeout: timeout, onText: draw)
        }
        // 본문만 다듬는다 — 읽는 법 꼬리 떼기, 전각 숫자·영문 반각, 용어집 강제. 코멘트는 그대로.
        var cs = full.trimmed.components(separatedBy: TLText.commentSep)
        cs[0] = Glossary.enforce(TLText.tidyOut(cs[0], tgtLang: outL), srcText: parsed.body,
                                 outLang: outL, pairs: glossary, toKO: toKO)
        let split = TLText.splitComment(cs.joined(separator: TLText.commentSep))
        let clean = TLText.cleanForCopy(split.body)
        if clean.isEmpty { throw GeminiError(message: "번역 결과를 받지 못했습니다.") }
        return (clean, (split.comment ?? "").trimmed)
    }

    func copy(both: Bool) {
        guard !result.isEmpty else { return }
        UIPasteboard.general.string = both ? source + "\n\n" + result : result
        Haptics.light()
        show("복사했어요")
    }

    func show(_ msg: String) {
        withAnimation(.spring(duration: 0.35, bounce: 0.2)) { toast = msg }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            withAnimation(.easeOut(duration: 0.25)) { if self?.toast == msg { self?.toast = nil } }
        }
    }

    func cancel() { task?.cancel(); seq += 1; replyTask?.cancel(); replySeq += 1 }
}

// MARK: 카드

struct TLActionView: View {
    @ObservedObject var m: TLActionModel
    let onClose: () -> Void
    let onReplace: (String) -> Void
    /// 기본 번역 앱(시스템 시트) 안에 들어갈 때 — 막·바깥 그림자 없이 카드 내용만
    var embedded = false
    /// 원문 자리에 바꿔 넣을 수 있나 (시스템 시트가 알려 준다)
    var canReplace = true
    /// 키보드 안에 띄울 때 — 글 칸에 칠 수 없으니 답장을 숨기고 키는 붙여 넣기로
    var inKeyboard = false
    /// 언어 줄 아래에 더 보일 것 (키보드의 말투 칩)
    var chips: AnyView?
    @State private var shown = false
    @State private var srcOpen = false
    @State private var replyOpen = false
    @FocusState private var replyFocus: Bool

    var body: some View {
        if embedded {
            ScrollView { cardContent.padding(.horizontal, 18).padding(.vertical, inKeyboard ? 8 : 18) }
                .onAppear { shown = true }
        } else {
            overlayBody
        }
    }

    private var overlayBody: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(shown ? 0.28 : 0)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { close() }
            if shown {
                card
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onAppear { withAnimation(.spring(duration: 0.4, bounce: 0.14)) { shown = true } }
    }

    private func close() {
        m.cancel()
        if embedded { onClose(); return }
        withAnimation(.easeIn(duration: 0.18)) { shown = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { onClose() }
    }

    private var card: some View {
        cardContent
            .padding(18)
            .background(Color.taCard, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 24, y: 6)
            .overlay(alignment: .top) { toastView }
    }

    @ViewBuilder
    private var toastView: some View {
        if let t = m.toast {
            Text(t)
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 14).padding(.vertical, 8)
                .liquidGlass()
                .offset(y: -44)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
        }
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if inKeyboard, !m.empty {
                // 키보드에선 자리가 좁다: 이름 대신 언어를 닫기 버튼과 한 줄에
                HStack { langPill; Spacer(); closeButton }
            } else {
                header
            }
            if m.empty {
                Text("번역할 글이 없어요")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.taText2)
                    .padding(.vertical, 8)
            } else {
                if !inKeyboard { langPill }
                if let chips { chips }
                sourceText
                Divider()
                resultArea
                if !m.comment.isEmpty { commentBox }
                if !m.error.isEmpty {
                    Text(m.error)
                        .font(.system(size: 13.5))
                        .foregroundStyle(Color.taRed)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if m.needKey { if inKeyboard { pasteKey } else { keyField } }
                if replyOpen {
                    replyArea
                } else {
                    footer
                    if m.canReply && !inKeyboard { replyStart }
                }
                if embedded, let t = m.toast {
                    Text(t).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.taText2)
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 9) {
            Image("logo")
                .resizable()
                .frame(width: 22, height: 22)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text("translate-kemo")
                .font(.system(size: 16, weight: .bold))
                .tracking(-0.4)
            Spacer()
            closeButton
        }
    }

    private var closeButton: some View {
        Button(action: close) {
            Image(systemName: "xmark")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.primary)
                .frame(width: 32, height: 32)
                .liquidGlass()
        }
        .buttonStyle(.plain)
        .tapHaptic()
        .accessibilityLabel("닫기")
    }

    private var langPill: some View {
        HStack(spacing: 8) {
            // 원문 언어 — 자동 감지가 틀릴 때가 있어서 고를 수 있게 한다
            langMenu(name: m.srcName, current: m.srcLang, options: ["ko"] + TLLang.order,
                     secondary: true) { m.pickSource($0) }
            Image(systemName: "arrow.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color.taText3)
            if m.toKO {
                Text(m.tgtName)
            } else {
                langMenu(name: m.tgtName, current: m.tgtLang, options: TLLang.order) { m.pickTarget($0) }
            }
        }
        .font(.system(size: 14, weight: .semibold))
        .padding(.horizontal, 14)
        .frame(height: 34)
        .liquidGlass()
    }

    private func langLabel(_ l: String) -> String { l == "ko" ? "한국어" : TLLang.cfg(l).label }

    private func langMenu(name: String, current: String, options: [String], secondary: Bool = false,
                          pick: @escaping (String) -> Void) -> some View {
        Menu {
            ForEach(options, id: \.self) { l in
                Button {
                    Haptics.light()
                    pick(l)
                } label: {
                    if l == current { Label(langLabel(l), systemImage: "checkmark") }
                    else { Text(langLabel(l)) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(name).foregroundStyle(secondary ? Color.taText2 : Color.primary)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.taText3)
            }
        }
        .buttonStyle(.plain)
    }

    private var sourceText: some View {
        Text(m.source)
            .font(.system(size: 14))
            .foregroundStyle(Color.taText2)
            .lineLimit(srcOpen ? nil : 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.snappy(duration: 0.22)) { srcOpen.toggle() } }
    }

    @ViewBuilder
    private var resultArea: some View {
        if m.busy && !m.streaming {
            TADots().padding(.vertical, 6)
        } else if !m.result.isEmpty {
            ScrollView {
                Text(m.result)
                    .font(.system(size: 17))
                    .lineSpacing(6)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            // 답장을 쓰는 동안엔 키보드 자리를 남기려고 낮춘다
            .frame(maxHeight: replyOpen ? 120 : 300)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: 답장

    /// 읽고 나면 바로 아래에 — 앱을 오가지 않고 이 카드에서 답장까지 끝낸다
    private var replyStart: some View {
        Button {
            Haptics.light()
            withAnimation(.snappy(duration: 0.25)) { replyOpen = true; srcOpen = false }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { replyFocus = true }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrowshape.turn.up.left.fill")
                Text("\(m.replyName)로 답장 쓰기")
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Color.taAccentDark)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(Color.taAccent.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var replyArea: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "arrowshape.turn.up.left.fill")
                    .font(.system(size: 12, weight: .bold))
                Text("답장 · 한국어 → \(m.replyName)")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button {
                    replyFocus = false
                    withAnimation(.snappy(duration: 0.25)) { replyOpen = false }
                } label: {
                    Text("접기").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.taText2)
                }
                .buttonStyle(.plain)
            }
            .foregroundStyle(Color.taAccentDark)

            HStack(alignment: .bottom, spacing: 8) {
                TextField("한국어로 답장을 써 주세요", text: $m.replyInput, axis: .vertical)
                    .lineLimit(1...4)
                    .font(.system(size: 15))
                    .focused($replyFocus)
                    .submitLabel(.send)
                    .onSubmit { send() }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.taFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                let off = m.replyInput.trimmed.isEmpty || m.replyBusy
                Button(action: send) {
                    Image(systemName: m.replyBusy ? "ellipsis" : "arrow.up")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(Color.taAccent, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(off)
                .opacity(off ? 0.5 : 1)
                .accessibilityLabel("답장 번역")
            }

            if m.replyBusy && m.reply.isEmpty {
                TADots().padding(.vertical, 4)
            } else if !m.reply.isEmpty {
                Text(m.reply)
                    .font(.system(size: 17))
                    .lineSpacing(5)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !m.replyError.isEmpty {
                Text(m.replyError)
                    .font(.system(size: 13.5))
                    .foregroundStyle(Color.taRed)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            let off = m.reply.isEmpty || m.replyBusy
            HStack(spacing: 8) {
                GlassPillButton(title: "답장 복사", systemImage: "doc.on.doc", tint: .taAccent, prominent: true) {
                    m.copyReply()
                }
                GlassPillButton(title: "복사하고 닫기") {
                    m.copyReply()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { close() }
                }
            }
            .disabled(off)
            .opacity(off ? 0.5 : 1)
        }
    }

    private func send() {
        guard !m.replyInput.trimmed.isEmpty, !m.replyBusy else { return }
        Haptics.light()
        replyFocus = false
        m.translateReply()
    }

    private var commentBox: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("번역 코멘트").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.taAccentDark)
            Text(m.comment).font(.system(size: 13)).lineSpacing(3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 13).padding(.vertical, 10)
        .background(Color.taAccent.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var keyField: some View {
        HStack(spacing: 8) {
            SecureField("Gemini API 키", text: $m.keyInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(size: 15, design: .monospaced))
                .submitLabel(.done)
                .onSubmit { m.saveKey() }
                .padding(.horizontal, 14)
                .frame(height: 42)
                .background(Color.taFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Button { m.saveKey() } label: {
                Image(systemName: "arrow.right")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .background(Color.taAccent, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(m.keyInput.trimmed.isEmpty)
            .opacity(m.keyInput.trimmed.isEmpty ? 0.5 : 1)
        }
    }

    /// 키보드에선 SecureField 에 칠 수 없다: 복사해 둔 키를 붙여 넣는다
    private var pasteKey: some View {
        Button {
            m.keyInput = UIPasteboard.general.string ?? ""
            m.saveKey()
        } label: {
            Label("복사해 둔 Gemini API 키 붙여 넣기", systemImage: "doc.on.clipboard")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 42)
                .background(Color.taAccent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var footer: some View {
        let off = m.result.isEmpty || m.busy
        return HStack(spacing: 8) {
            GlassPillButton(title: "번역 복사") { m.copy(both: false) }
            GlassPillButton(title: "원문+번역") { m.copy(both: true) }
            if canReplace {
                GlassPillButton(title: "바꿔 넣기", tint: .taAccent, prominent: true) {
                    Haptics.light()
                    let t = m.result
                    if embedded { onReplace(t); return }
                    withAnimation(.easeIn(duration: 0.18)) { shown = false }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { onReplace(t) }
                }
            }
        }
        .disabled(off)
        .opacity(off ? 0.5 : 1)
    }
}

/// 통통 튀는 점 셋 (본 앱 TLLoadingDots 와 같은 모양)
struct TADots: View {
    @State private var on = false

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(Color.taAccent)
                    .frame(width: 7, height: 7)
                    .offset(y: on ? -4 : 2)
                    .opacity(on ? 1 : 0.45)
                    .animation(.easeInOut(duration: 0.5).repeatForever(autoreverses: true).delay(Double(i) * 0.15), value: on)
            }
        }
        .frame(height: 17)
        .onAppear { on = true }
    }
}
