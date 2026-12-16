import SwiftUI
import UniformTypeIdentifiers
import UIKit

// 서랍과 서랍에서 여는 페이지들 (기록 · 용어집 · 설정 · 말투 관리 · 피드백 칩)

// MARK: 서랍

struct TLDrawer: View {
    @Binding var open: Bool
    @ObservedObject var store = TLStore.shared
    let go: (TLRoute) -> Void

    private var version: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
    }

    var body: some View {
        // 하단 바 메뉴 버튼이 오른쪽에 있어서 서랍도 오른쪽에서 나온다
        ZStack(alignment: .trailing) {
            if open {
                Color.black.opacity(0.32)
                    .ignoresSafeArea()
                    .onTapGesture { open = false }
                    .transition(.opacity)
                panel
                    .transition(.move(edge: .trailing))
                    .gesture(DragGesture(minimumDistance: 20).onEnded { v in
                        if v.translation.width > 60 { open = false }
                    })
            }
        }
        .animation(.spring(duration: 0.34, bounce: 0.08), value: open)
    }

    private func pick(_ r: TLRoute) {
        Haptics.light()
        open = false
        // 서랍이 물러난 뒤에 페이지가 들어와야 둘이 겹치지 않는다
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { go(r) }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { pick(.settings) } label: {
                HStack(spacing: 12) {
                    TLAvatarView(size: 46)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("반가워요!").font(.tl(size: 13)).foregroundStyle(Color.tlText2)
                        HStack(spacing: 4) {
                            Text(!store.hasKey ? "API 설정 해주세요" : store.charName.trimmed.isEmpty ? "번역기" : store.charName)
                                .font(.tl(size: 19, weight: .bold))
                                .tracking(-0.5)
                                .foregroundStyle(.primary)
                            Image(systemName: "chevron.right")
                                .font(.tl(size: 14, weight: .semibold))
                                .foregroundStyle(Color.tlText3)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.bottom, 20)

            Divider().padding(.bottom, 6)

            item("clock.arrow.circlepath", "번역 기록") { pick(.history) }
            item("checkmark.circle", "공부") { pick(.study) }
            item("note.text", "표현 노트") { pick(.words) }
            item("character.book.closed", "용어집") { pick(.glossary) }
            item("gearshape", "설정") { pick(.settings) }

            Spacer()

            VStack(alignment: .leading, spacing: 2) {
                Text("v" + version).font(.tl(size: 12, weight: .medium)).foregroundStyle(Color.tlText3)
                Text("© 空間").font(.tl(size: 12)).foregroundStyle(Color.tlText3)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 12)
        .frame(width: 300)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.tlCard.ignoresSafeArea())
        .shadow(color: .black.opacity(0.18), radius: 20, x: -4)
    }

    private func quick(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.tl(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .liquidGlassRect(cornerRadius: 12)
        }
        .buttonStyle(.plain)
    }

    private func item(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.tl(size: 18, weight: .regular))
                    .foregroundStyle(Color.tlText2)
                    .frame(width: 26)
                Text(title).font(.tl(size: 17)).foregroundStyle(.primary)
                Spacer()
            }
            .frame(height: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: 짝 편집 시트 (용어 · 말투 · 칩)

struct TLPairEditor: View {
    let title: String
    let firstPlaceholder: String
    let secondPlaceholder: String
    var secondMultiline = false
    var secondRequired = true
    @State var first: String
    @State var second: String
    let onSave: (String, String) -> Void
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationStack {
            Form {
                TextField(firstPlaceholder, text: $first)
                if secondMultiline {
                    TextField(secondPlaceholder, text: $second, axis: .vertical).lineLimit(3...12)
                } else {
                    TextField(secondPlaceholder, text: $second)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") {
                        Haptics.light()
                        onSave(first.trimmed, second.trimmed)
                        dismiss()
                    }
                    .disabled(first.trimmed.isEmpty || (secondRequired && second.trimmed.isEmpty))
                }
            }
        }
        .presentationDetents(secondMultiline ? [.large] : [.medium])
        .tint(.tlAccent)
    }
}

/// 시트를 띄울 때 넘기는 편집 대상. index 가 nil 이면 새로 추가.
struct TLEditTarget: Identifiable {
    let id = UUID()
    var index: Int?
    var first: String
    var second: String
}

// MARK: 번역 기록

struct TLHistoryPage: View {
    @ObservedObject var store = TLStore.shared
    let onPick: (HistoryItem) -> Void
    @State private var askClear = false
    @State private var query = ""
    @State private var filter = Filter.all

    enum Filter: String, CaseIterable, Identifiable {
        case all = "전체", fromKo = "한국어에서", toKo = "한국어로", pinned = "고정"
        var id: String { rawValue }
    }

    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.dateFormat = "a h:mm"
        return f
    }()

    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.dateFormat = "M월 d일"
        return f
    }()

    private var shown: [HistoryItem] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return store.history.filter { h in
            switch filter {
            case .all: break
            case .fromKo: if h.srcName != "한국어" { return false }
            case .toKo: if h.tgtName != "한국어" { return false }
            case .pinned: if h.pin != true { return false }
            }
            return q.isEmpty || h.src.lowercased().contains(q) || h.tgt.lowercased().contains(q)
        }
    }

    /// 고정 / 오늘 / 어제 / 이번 주 / N월 — 웹 판과 같은 묶음
    private var groups: [(title: String, items: [HistoryItem])] {
        let cal = Calendar.current
        let now = Date()
        var order: [String] = []
        var by: [String: [HistoryItem]] = [:]
        for h in shown {
            let d = Date(timeIntervalSince1970: h.ts / 1000)
            let key: String
            if h.pin == true && filter != .pinned { key = "고정" }
            else if cal.isDateInToday(d) { key = "오늘" }
            else if cal.isDateInYesterday(d) { key = "어제" }
            else if let days = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: now)).day, days < 7 { key = "이번 주" }
            else if cal.isDate(d, equalTo: now, toGranularity: .year) { key = "\(cal.component(.month, from: d))월" }
            else { key = "\(cal.component(.year, from: d))년 \(cal.component(.month, from: d))월" }
            if by[key] == nil { order.append(key) }
            by[key, default: []].append(h)
        }
        // 고정은 늘 맨 위
        if let i = order.firstIndex(of: "고정"), i > 0 { order.insert(order.remove(at: i), at: 0) }
        return order.map { ($0, by[$0] ?? []) }
    }

    var body: some View {
        List {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Filter.allCases) { f in
                            Button {
                                Haptics.light()
                                withAnimation(.easeOut(duration: 0.18)) { filter = f }
                            } label: {
                                Text(f.rawValue)
                                    .font(.tl(size: 14, weight: .semibold))
                                    .foregroundStyle(filter == f ? Color.tlOnAccent : Color.primary)
                                    .padding(.horizontal, 14)
                                    .frame(height: 34)
                                    .background(filter == f ? Color.tlAccent : Color.tlFill, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                .listRowBackground(Color.clear)
            }

            if shown.isEmpty {
                Text(emptyText)
                    .foregroundStyle(Color.tlText3)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                    .listRowBackground(Color.clear)
            }

            ForEach(groups, id: \.title) { g in
                Section(g.title) {
                    ForEach(g.items) { h in row(h) }
                }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "기록 검색")
        .navigationTitle("번역 기록")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("전체 삭제", role: .destructive) { askClear = true }
                    .foregroundStyle(Color.tlRed)
                    .disabled(store.history.isEmpty)
            }
        }
        .confirmationDialog("번역 기록을 모두 지울까요?", isPresented: $askClear, titleVisibility: .visible) {
            Button("전체 삭제", role: .destructive) { store.clearHistory() }
        }
        .onAppear { query = ""; filter = .all }
    }

    private var emptyText: String {
        if store.history.isEmpty { return "아직 번역 기록이 없어요" }
        if !query.trimmingCharacters(in: .whitespaces).isEmpty { return "찾는 기록이 없어요" }
        switch filter {
        case .pinned: return "고정한 기록이 없어요. 기록을 왼쪽으로 밀면 고정할 수 있어요"
        default: return "이 조건에 맞는 기록이 없어요"
        }
    }

    private func row(_ h: HistoryItem) -> some View {
        Button { Haptics.light(); onPick(h) } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Text("\(h.srcName) → \(h.tgtName)")
                        .font(.tl(size: 12, weight: .semibold))
                        .foregroundStyle(Color.tlAccentDark)
                    Text(stamp(h))
                        .font(.tl(size: 12))
                        .foregroundStyle(Color.tlText3)
                    Spacer(minLength: 0)
                    if h.pin == true {
                        Image(systemName: "pin.fill")
                            .font(.tl(size: 11))
                            .foregroundStyle(Color.tlAccent)
                            .accessibilityLabel("고정됨")
                    }
                }
                Text(h.src).font(.tl(size: 15)).foregroundStyle(.primary).lineLimit(3)
                Text(h.tgt).font(.tl(size: 15)).foregroundStyle(Color.tlText2).lineLimit(3)
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                Haptics.light()
                withAnimation { store.togglePin(h.id) }
            } label: {
                Label(h.pin == true ? "고정 풀기" : "고정", systemImage: h.pin == true ? "pin.slash" : "pin")
            }
            .tint(Color.tlAccent)
        }
        .contextMenu {
            Button {
                withAnimation { store.togglePin(h.id) }
            } label: {
                Label(h.pin == true ? "고정 풀기" : "고정", systemImage: h.pin == true ? "pin.slash" : "pin")
            }
        }
    }

    /// 오늘·어제·이번 주는 시각만, 그보다 오래된 건 날짜까지
    private func stamp(_ h: HistoryItem) -> String {
        let d = Date(timeIntervalSince1970: h.ts / 1000)
        let cal = Calendar.current
        let recent = (cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: Date())).day ?? 99) < 7
        return recent ? Self.time.string(from: d) : "\(Self.day.string(from: d)) \(Self.time.string(from: d))"
    }
}

// MARK: 용어집

struct TLGlossaryPage: View {
    let lang: String
    @ObservedObject var store = TLStore.shared
    @State private var editing: TLEditTarget?

    private var list: [GlossaryPair] { store.glossary(lang) }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            List {
                Section {
                    if list.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "character.book.closed")
                                .font(.tl(size: 32, weight: .light))
                            Text("아직 등록한 용어가 없어요")
                        }
                        .foregroundStyle(Color.tlText3)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                        .listRowBackground(Color.clear)
                    }
                    ForEach(Array(list.enumerated()), id: \.offset) { i, p in
                        Button { editing = TLEditTarget(index: i, first: p.from, second: p.to) } label: {
                            HStack(spacing: 10) {
                                Text(p.from).foregroundStyle(.primary)
                                Image(systemName: "arrow.right")
                                    .font(.tl(size: 12, weight: .semibold))
                                    .foregroundStyle(Color.tlText3)
                                Text(p.to).foregroundStyle(Color.tlAccentDark)
                                Spacer()
                            }
                            .font(.tl(size: 16))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { idx in
                        var l = list
                        l.remove(atOffsets: idx)
                        store.setGlossary(l, lang: lang)
                    }
                } header: {
                    Text("한국어 → " + TLLang.cfg(lang).label)
                }
            }

            Button { editing = TLEditTarget(index: nil, first: "", second: "") } label: {
                Image(systemName: "plus")
                    .font(.tl(size: 24, weight: .semibold))
                    .foregroundStyle(Color.tlOnAccent)
                    .frame(width: 58, height: 58)
                    .tlAccentGlass()
            }
            .buttonStyle(.plain)
            .tapHaptic()
            .padding(.trailing, 20)
            .padding(.bottom, 24)
            .accessibilityLabel("용어 추가")
        }
        .navigationTitle("용어집")
        .sheet(item: $editing) { t in
            TLPairEditor(title: t.index == nil ? "용어 추가" : "용어 편집",
                         firstPlaceholder: "원문", secondPlaceholder: "번역",
                         first: t.first, second: t.second) { from, to in
                var l = list
                let pair = GlossaryPair(from: from, to: to)
                if let i = t.index, i < l.count { l[i] = pair } else { l.append(pair) }
                store.setGlossary(l, lang: lang)
            }
        }
    }
}

// MARK: 설정

struct TLSettingsPage: View {
    let tgtLang: String
    @ObservedObject var store = TLStore.shared
    @AppStorage("tl.result_size") private var rsize = TLResultSize.md.rawValue
    @State private var banned = ""
    @State private var loaded = false
    @State private var keyVisible = false
    /// 키 확인 결과 — (성공, 문구)
    @State private var geminiCheck: (ok: Bool, message: String)?
    @State private var sonioxCheck: (ok: Bool, message: String)?
    @State private var checking = ""
    @ObservedObject private var audio = TLAudio.shared
    @State private var previewLoading = false
    @ObservedObject private var plamo = TLPlamo.shared
    @State private var plamoPicking = false
    @State private var plamoConfirmDelete = false

    /// 고른 목소리·스타일로 짧은 문장을 들려준다
    private func previewVoice() {
        if audio.playing == "preview" { audio.stop(); return }
        guard store.hasKey, !previewLoading else { return }
        previewLoading = true
        let text = TLTTS.samples[tgtLang] ?? TLTTS.samples["ja"]!
        Task {
            do {
                let wav = try await TLTTS.synthesize(text, voice: store.ttsVoice)
                try audio.play(wav, tag: "preview")
            } catch {}
            previewLoading = false
        }
    }

    // MARK: 첫 화면 — 종류별 줄

    var body: some View {
        List {
            Section {
                row("연결", "key.fill", Color(red: 0.19, green: 0.51, blue: 0.96),
                    trailing: store.hasKey ? "" : "키 없음", warn: !store.hasKey) { connectionPage }
                row("번역", "character.bubble.fill", Color.tlAccent) { translatePage }
                row("음성", "waveform", Color(red: 0.94, green: 0.54, blue: 0.14)) { voicePage }
                row("이미지", "photo.fill", Color(red: 0.49, green: 0.36, blue: 0.9)) { imagePage }
            }
            Section {
                row("캐릭터", "person.crop.circle.fill", Color(red: 0.91, green: 0.36, blue: 0.6)) { characterPage }
                row("모양", "paintpalette.fill", Color(tlHex: TLStore.defaultBarTint) ?? .red) { lookPage }
                row("키보드", "keyboard.fill", Color(red: 0.2, green: 0.6, blue: 0.86)) { TLKeyboardPage() }
            }
            Section {
                row("데이터", "externaldrive.fill", Color(white: 0.55)) { dataPage }
            }
        }
        .tint(.tlAccent)
        .navigationTitle("설정")
    }

    /// iOS 설정 앱처럼 색 네모 아이콘 + 이름
    private func row<D: View>(_ title: String, _ symbol: String, _ color: Color, trailing: String = "", warn: Bool = false,
                              @ViewBuilder _ dest: @escaping () -> D) -> some View {
        NavigationLink {
            dest().tlBarSpace()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.tl(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(title)
                Spacer()
                if !trailing.isEmpty {
                    Text(trailing).font(.tl(size: 15)).foregroundStyle(warn ? Color.tlRed : Color.tlText2)
                }
            }
        }
    }

    // MARK: 연결

    private var connectionPage: some View {
        Form {
            Section("Gemini API 키") {
                HStack {
                    Group {
                        if keyVisible { TextField("AIzaSy...", text: $store.apiKey) }
                        else { SecureField("AIzaSy...", text: $store.apiKey) }
                    }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.tl(size: 16, design: .monospaced))
                    Button { keyVisible.toggle() } label: {
                        Image(systemName: keyVisible ? "eye.slash" : "eye").foregroundStyle(Color.tlText3)
                    }
                    .buttonStyle(.plain)
                }
                .onChange(of: store.apiKey) { _, _ in geminiCheck = nil }
                checkRow("키 확인", busy: checking == "gemini", result: geminiCheck) {
                    checking = "gemini"
                    Task {
                        geminiCheck = await Gemini.checkKey(store.apiKey)
                        checking = ""
                        if geminiCheck?.ok == true { TLHaptic.done() } else { TLHaptic.error() }
                    }
                }
                Link(destination: URL(string: "https://aistudio.google.com/apikey")!) {
                    Label("키 발급·관리 (Google AI Studio)", systemImage: "arrow.up.right.square")
                }
            }
            Section("Soniox API 키") {
                SecureField("대화 모드·말로 입력", text: $store.sonioxKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.tl(size: 16, design: .monospaced))
                    .onChange(of: store.sonioxKey) { _, _ in sonioxCheck = nil }
                checkRow("키 확인", busy: checking == "soniox", result: sonioxCheck) {
                    checking = "soniox"
                    Task {
                        sonioxCheck = await Self.checkSoniox(store.sonioxKey)
                        checking = ""
                        if sonioxCheck?.ok == true { TLHaptic.done() } else { TLHaptic.error() }
                    }
                }
                Link(destination: URL(string: "https://console.soniox.com")!) {
                    Label("키 발급·관리 (Soniox 콘솔)", systemImage: "arrow.up.right.square")
                }
            }
            Section {
                Link(destination: URL(string: "https://ai.google.dev/gemini-api/docs/models")!) {
                    Label("모델 목록 보기", systemImage: "arrow.up.right.square")
                }
            }
        }
        .tint(.tlAccent)
        .navigationTitle("연결")
    }

    /// 키 확인 줄 — 누르면 불러 보고 결과를 오른쪽에
    private func checkRow(_ title: String, busy: Bool, result: (ok: Bool, message: String)?,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title).foregroundStyle(Color.tlAccent)
                Spacer()
                if busy {
                    ProgressView().controlSize(.small)
                } else if let r = result {
                    Image(systemName: r.ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(r.ok ? Color.tlAccent : Color.tlRed)
                    Text(r.message)
                        .font(.tl(size: 13))
                        .foregroundStyle(r.ok ? Color.tlText2 : Color.tlRed)
                        .multilineTextAlignment(.trailing)
                        .lineLimit(2)
                }
            }
        }
        .disabled(busy)
    }

    /// Soniox 키 확인 — 모델 목록을 불러 본다
    static func checkSoniox(_ key: String) async -> (ok: Bool, message: String) {
        let k = key.trimmed
        if k.isEmpty { return (false, "키를 먼저 넣어 주세요.") }
        guard let u = URL(string: "https://api.soniox.com/v1/models") else { return (false, "") }
        var r = URLRequest(url: u, timeoutInterval: 15)
        r.setValue("Bearer " + k, forHTTPHeaderField: "Authorization")
        do {
            let (_, resp) = try await URLSession.shared.data(for: r)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            switch status {
            case 200: return (true, "사용할 수 있는 키예요.")
            case 401, 403: return (false, "키가 올바르지 않아요.")
            case 402: return (false, "Soniox 잔액이 없어요.")
            default: return (false, "확인하지 못했어요. (\(status))")
            }
        } catch {
            return (false, "연결이 안 돼요. 인터넷을 확인해 주세요.")
        }
    }

    // MARK: 번역

    private var translatePage: some View {
        Form {
            engineSection
            plamoSection
            Section {
                LabeledContent("Gemini 모델") {
                    TextField(TLStore.defaultModel, text: $store.model)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Toggle("Thinking 모드", isOn: $store.thinking)
                    .disabled(store.engine == "plamo")
                Toggle("우선 처리", isOn: $store.priority)
                    .disabled(store.engine == "plamo")
                Toggle("입력 언어 자동 감지", isOn: $store.autoDetect)
            } footer: {
                if store.engine == "plamo" {
                    Text("번역을 PLaMo(기기 안)로 하면 Thinking · 우선 처리는 꺼진 채로 가요 (코멘트·피드백·사진도).")
                }
            }
            Section {
                Picker("결과 글자 크기", selection: $rsize) {
                    ForEach(TLResultSize.allCases) { Text($0.label).tag($0.rawValue) }
                }
                NavigationLink("말투 관리", value: TLRoute.tones)
                NavigationLink("피드백 칩", value: TLRoute.chips)
            }
            Section {
                TextField("〜っす\n〜だぜ → 〜だよ", text: $banned, axis: .vertical)
                    .lineLimit(3...12)
                    .font(.tl(size: 16))
                    .onChange(of: banned) { _, v in if loaded { store.setBanned(v, lang: tgtLang) } }
            } header: {
                Text("금지 표현 · " + TLLang.cfg(tgtLang).label)
            }
        }
        .tint(.tlAccent)
        .navigationTitle("번역")
        .fileImporter(isPresented: $plamoPicking, allowedContentTypes: [.data]) { r in
            if case .success(let url) = r { plamo.importModel(from: url) }
        }
        .confirmationDialog("PLaMo 모델 파일을 지울까요?", isPresented: $plamoConfirmDelete, titleVisibility: .visible) {
            Button("지우기", role: .destructive) { plamo.removeModel() }
        }
        .onAppear {
            loaded = false
            banned = store.banned(tgtLang)
            DispatchQueue.main.async { loaded = true }
        }
    }

    // MARK: 번역 엔진

    /// 기능마다 어느 모델을 쓸지
    private var engineSection: some View {
        Section {
            enginePicker("번역", $store.engine, other: ("gemini", "Gemini"))
            enginePicker("역번역", $store.engineBack, other: ("gemini", "Gemini"))
            enginePicker("화면 소리 번역", $store.engineScreen, other: ("soniox", "Soniox"))
            LabeledContent("기본 번역 앱 · 공유 시트", value: "Gemini")
            LabeledContent("코멘트 · 피드백 · 사진 · 독음", value: "Gemini")
        } header: {
            Text("기능별 모델")
        } footer: {
            Text("PLaMo 는 기기 안에서 돌아서 빠르고 인터넷이 없어도 돼요. 모델 파일이 없으면 다른 쪽으로 돌아가요. "
                 + "화면 소리 번역을 PLaMo 로 하면 받아쓰기만 Soniox 가 하고 한국어 번역은 기기 안에서 해요. "
                 + "말투는 일본어 '정중하게'·'20대 남성'이 확실히 반영되고, 나머지 말투·캐릭터·추가 요청은 참고로만 넘겨요.")
        }
    }

    private func enginePicker(_ title: String, _ value: Binding<String>, other: (tag: String, label: String)) -> some View {
        Picker(title, selection: value) {
            Text(other.label).tag(other.tag)
            Text("PLaMo").tag("plamo")
        }
        .pickerStyle(.menu)
    }

    private var plamoSection: some View {
        Section {
            if !TLPlamoEngine.compiled {
                Text("이 빌드에는 기기 안 번역 엔진이 들어 있지 않아요.")
                    .foregroundStyle(Color.tlRed)
            }
            LabeledContent("모델 파일") {
                Text(plamo.installed ? (plamo.fileName.isEmpty ? "model.gguf" : plamo.fileName) : "없음")
                    .foregroundStyle(plamo.installed ? Color.primary : Color.tlRed)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if plamo.installed {
                LabeledContent("크기") {
                    Text(ByteCountFormatter.string(fromByteCount: plamo.fileSize, countStyle: .file)
                         + (plamo.sizeLabel.isEmpty ? "" : " · " + plamo.sizeLabel))
                }
            }
            if let file = plamo.downloading {
                VStack(alignment: .leading, spacing: 6) {
                    Text("받는 중 · \(file)").font(.tl(size: 14)).lineLimit(1).truncationMode(.middle)
                    ProgressView(value: plamo.progress)
                    Text("\(Int(plamo.progress * 100))% · 다 받을 때까지 앱을 켜 둬 주세요")
                        .font(.tl(size: 12)).foregroundStyle(Color.tlText2)
                }
                Button("받기 멈추기", role: .destructive) { plamo.cancelDownload() }
            } else {
                ForEach(TLPlamo.presets) { p in
                    Button {
                        plamo.download(p)
                    } label: {
                        HStack {
                            Image(systemName: "arrow.down.circle.fill")
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(p.size.uppercased()) 4비트 받기")
                                Text("\(ByteCountFormatter.string(fromByteCount: p.bytes, countStyle: .file)) · \(p.note)")
                                    .font(.tl(size: 12)).foregroundStyle(Color.tlText2)
                            }
                            Spacer()
                            if plamo.fileName == p.file && plamo.installed {
                                Image(systemName: "checkmark").foregroundStyle(Color.tlAccent)
                            }
                        }
                    }
                    .disabled(plamo.importing)
                }
            }
            Button {
                plamoPicking = true
            } label: {
                HStack {
                    Text(plamo.installed ? "다른 모델 파일 가져오기" : "모델 파일 가져오기")
                    Spacer()
                    if plamo.importing { ProgressView() }
                }
            }
            .disabled(plamo.importing || plamo.downloading != nil)
            if let msg = plamo.message {
                Text(msg).font(.tl(size: 14)).foregroundStyle(Color.tlText2)
            }
            if plamo.installed {
                Button("모델 지우기", role: .destructive) { plamoConfirmDelete = true }
                    .disabled(plamo.importing)
            }
        } header: {
            Text("PLaMo 3 Translate")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("4비트 받기는 pfnet 공식 GGUF(Q4_K_M)를 바로 받아 끼워요. 와이파이에서 받는 걸 추천해요.")
                Text("다른 양자화를 쓰려면 Hugging Face 에서 .gguf 를 받아 파일 앱에 저장한 뒤 가져오세요.")
                Link("Hugging Face 에서 받기", destination: TLPlamo.collectionURL)
                Text("PLaMo Community License — 개인·비상업 이용은 무료예요.")
            }
        }
    }

    // MARK: 음성

    private var voicePage: some View {
        Form {
            Section("말로 입력") {
                Picker("받아쓰기", selection: $store.dictationEngine) {
                    Text("기기 안").tag("device")
                    Text("Soniox").tag("soniox")
                }
                .pickerStyle(.segmented)
            }
            Section("읽어 주기") {
                LabeledContent("TTS 모델") {
                    TextField(TLStore.defaultTTSModel, text: $store.ttsModel)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                HStack {
                    Picker("목소리", selection: $store.ttsVoice) {
                        ForEach(TLTTS.voices, id: \.id) { v in Text(v.id + " — " + v.desc).tag(v.id) }
                    }
                    Button { previewVoice() } label: {
                        Group {
                            if previewLoading { ProgressView().controlSize(.small) }
                            else { Image(systemName: audio.playing == "preview" ? "stop.fill" : "play.fill") }
                        }
                        .frame(width: 30, height: 30)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("미리듣기")
                }
                Picker("읽기 스타일", selection: $store.ttsStyle) {
                    ForEach(TLTTS.styles, id: \.id) { s in Text(s.name).tag(s.id) }
                }
            }
        }
        .tint(.tlAccent)
        .navigationTitle("음성")
        .onDisappear { if audio.playing == "preview" { audio.stop() } }
    }

    // MARK: 이미지

    private var imagePage: some View {
        Form {
            Section {
                LabeledContent("이미지 번역 모델") {
                    TextField(TLStore.defaultImageModel, text: $store.imageModel)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Picker("출력 크기", selection: $store.imageSize) {
                    ForEach(TLStore.imageSizesAccepted, id: \.self) { Text($0).tag($0) }
                }
            }
        }
        .tint(.tlAccent)
        .navigationTitle("이미지")
    }

    // MARK: 캐릭터

    private var characterPage: some View {
        Form {
            Section {
                TLAvatarPicker()
                LabeledContent("이름") {
                    TextField("캐릭터 이름", text: $store.charName).multilineTextAlignment(.trailing)
                }
                LabeledContent("X 계정") {
                    TextField("@ 없이", text: $store.charX)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            Section("캐릭터 프롬프트") {
                TextField("말투 설명", text: $store.charPrompt, axis: .vertical)
                    .lineLimit(4...14)
                    .font(.tl(size: 15))
            }
        }
        .tint(.tlAccent)
        .navigationTitle("캐릭터")
    }

    // MARK: 모양

    private var lookPage: some View {
        Form {
            Section("하단 바") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("바 색")
                    TLSwatchRow(colors: TLPalette.bar, selection: $store.barTint)
                }
                TLStrengthSlider(value: $store.barStrength)
                VStack(alignment: .leading, spacing: 6) {
                    Text("아이콘 색")
                    TLSwatchRow(colors: TLPalette.icon, selection: $store.tabIconTint)
                }
                Toggle("메뉴 이름 보이기", isOn: $store.tabLabels)
            }
            Section("번역 버튼") {
                TLSwatchRow(colors: TLPalette.button, selection: $store.buttonTint)
                TLStrengthSlider(value: $store.buttonStrength)
            }
            Section("쓰기 버튼") {
                TLSwatchRow(colors: TLPalette.write, selection: $store.writeTint)
                TLStrengthSlider(value: $store.writeStrength)
            }
            TLFontSection()
            Section("글래스") {
                Picker("글래스", selection: $store.glassClear) {
                    Text("맑은").tag(true)
                    Text("일반").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
        }
        .tint(.tlAccent)
        .navigationTitle("모양")
    }

    // MARK: 데이터

    private var dataPage: some View {
        Form {
            TLBackupSection()
        }
        .tint(.tlAccent)
        .navigationTitle("데이터")
    }
}

// MARK: 말투 관리

struct TLTonesPage: View {
    @ObservedObject var store = TLStore.shared
    @State private var editing: TLEditTarget?
    @State private var askReset = false

    var body: some View {
        List {
            ForEach(Array(store.tones.enumerated()), id: \.element.id) { i, t in
                Button {
                    let p = t.id == "character" ? store.charPrompt : t.prompt
                    editing = TLEditTarget(index: i, first: t.name, second: p)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(t.name).font(.tl(size: 16)).foregroundStyle(.primary)
                        Text(t.id == "character" ? "캐릭터 프롬프트" : (t.prompt.isEmpty ? "기본 설정" : t.prompt))
                            .font(.tl(size: 12))
                            .foregroundStyle(Color.tlText3)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .onDelete { idx in
                var l = store.tones
                l.remove(atOffsets: idx)
                store.setTones(l)
            }
            .onMove { from, to in
                var l = store.tones
                l.move(fromOffsets: from, toOffset: to)
                store.setTones(l)
            }

            Button { editing = TLEditTarget(index: nil, first: "", second: "") } label: {
                Label("새 말투 추가", systemImage: "plus")
            }
        }
        .navigationTitle("말투 관리")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("초기화") { askReset = true } }
        }
        .confirmationDialog("말투를 처음 상태로 돌릴까요?", isPresented: $askReset, titleVisibility: .visible) {
            Button("초기화", role: .destructive) { store.resetTones() }
        }
        .sheet(item: $editing) { t in
            TLPairEditor(title: t.index == nil ? "새 말투" : "말투 편집",
                         firstPlaceholder: "말투 이름 (예: 츤데레)",
                         secondPlaceholder: "프롬프트 (비워두면 기본 설정 사용)",
                         secondMultiline: true, secondRequired: false,
                         first: t.first, second: t.second) { name, prompt in
                var l = store.tones
                let id = t.index.flatMap { $0 < l.count ? l[$0].id : nil } ?? "custom_\(Int(Date().timeIntervalSince1970 * 1000))"
                if id == "character" { store.charPrompt = prompt }
                let tone = Tone(id: id, name: name, prompt: id == "character" ? "USE_CHAR_PROMPT" : prompt)
                if let i = t.index, i < l.count { l[i] = tone } else { l.append(tone) }
                store.setTones(l)
            }
        }
    }
}

// MARK: 피드백 칩

struct TLChipsPage: View {
    let outLang: String
    @ObservedObject var store = TLStore.shared
    @State private var editing: TLEditTarget?

    private var langName: String { outLang == "ko" ? "한국어" : TLLang.cfg(outLang).label }

    var body: some View {
        List {
            Section {
                ForEach(Array(store.chips(outLang).enumerated()), id: \.offset) { i, c in
                    Button { editing = TLEditTarget(index: i, first: c.label, second: c.prompt) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(c.label).font(.tl(size: 16)).foregroundStyle(.primary)
                            Text(c.prompt).font(.tl(size: 12)).foregroundStyle(Color.tlText3).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { idx in
                    var l = store.chips(outLang)
                    l.remove(atOffsets: idx)
                    store.setChips(l, outLang: outLang)
                }
                .onMove { from, to in
                    var l = store.chips(outLang)
                    l.move(fromOffsets: from, toOffset: to)
                    store.setChips(l, outLang: outLang)
                }
                Button { editing = TLEditTarget(index: nil, first: "", second: "") } label: {
                    Label("새 칩 추가", systemImage: "plus")
                }
            } header: {
                Text(langName + " 결과")
            }
        }
        .navigationTitle("피드백 칩")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("초기화") { store.resetChips(outLang) } }
        }
        .sheet(item: $editing) { t in
            TLPairEditor(title: t.index == nil ? "새 칩" : "칩 편집",
                         firstPlaceholder: "칩에 쓸 이름 (예: 더 짧게)",
                         secondPlaceholder: "누르면 보낼 요청 (예: 뜻은 그대로 두고 더 짧게 줄여줘)",
                         secondMultiline: true,
                         first: t.first, second: t.second) { label, prompt in
                var l = store.chips(outLang)
                let chip = FbChip(label: label, prompt: prompt)
                if let i = t.index, i < l.count { l[i] = chip } else { l.append(chip) }
                store.setChips(l, outLang: outLang)
            }
        }
    }
}
