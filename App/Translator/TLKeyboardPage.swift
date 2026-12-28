import SwiftUI
import UIKit

// 설정 → 키보드. KoEnJa 앱의 설정 화면을 가져와 translate-kemo 에 맞춘 것.
// 값은 앱 그룹(LanguagePreferences.defaults)에 두고, 키보드가 다음에 뜰 때 읽는다.

struct TLKeyboardPage: View {
    @State private var preferences = LanguagePreferences.load()
    @State private var keyboardStale = false
    @State private var text = ""
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(KeyFeedback.soundKey, store: LanguagePreferences.defaults) private var sound = true
    @AppStorage(KeyFeedback.hapticsKey, store: LanguagePreferences.defaults) private var haptics = true
    @AppStorage(KeyFeedback.hapticStrengthKey, store: LanguagePreferences.defaults) private var hapticStrength = 1.0
    @AppStorage(KeyHaptics.styleKey, store: LanguagePreferences.defaults) private var hapticStyle = KeyHaptics.Style.tap.rawValue
    @AppStorage(KeyFeedback.hintStyleKey, store: LanguagePreferences.defaults) private var hintStyle = 1
    @AppStorage(KeyFeedback.correctionKey, store: LanguagePreferences.defaults) private var correction = 1
    @AppStorage(TouchCalibration.maxShiftKey, store: LanguagePreferences.defaults) private var touchShift = TouchCalibration.maxShiftDefault
    @AppStorage("kbSpellEngine", store: LanguagePreferences.defaults) private var spellEngine = "apple"
    @State private var hapticPreview = KeyHaptics()

    var body: some View {
        Form {
            Section {
                if keyboardStale {
                    Label("키보드가 최근 3일 동안 아무것도 저장하지 않았어요. 설정에서 translate-kemo 키보드의 전체 접근 허용을 껐다가 다시 켜 주세요.",
                          systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                Button("설정 앱 열기") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
                Text("설정 → 일반 → 키보드 → 키보드 → 새로운 키보드 추가 → translate-kemo, 그리고 '전체 접근 허용'을 켜요. 번역 버튼은 인터넷을 써서 전체 접근 허용이 있어야 해요.")
                    .font(.tl(size: 13)).foregroundStyle(.secondary)
            } header: {
                Text("키보드 켜기")
            }

            Section {
                NavigationLink {
                    TLKeyboardShapePage()
                } label: {
                    Label("높이·간격·색·글자 크기", systemImage: "rectangle.3.group")
                }
            } header: {
                Text("모양")
            } footer: {
                Text("진짜 키보드를 띄워 둔 채로 바꿔 볼 수 있어요. 글꼴은 설정 → 모양 → 글꼴에서 바꿔요.")
            }

            Section {
                Toggle("추천 바에 번역 버튼", isOn: $preferences.translateButton)
                Toggle("추천 바에 AI 버튼 (맞춤법)", isOn: $preferences.aiButton)
                if preferences.aiButton {
                    Picker("AI 맞춤법 엔진", selection: $spellEngine) {
                        Text("애플 (오프라인·무료)").tag("apple")
                        Text("제미나이").tag("gemini")
                    }
                }
                Toggle("번역·AI 창을 키 위로 올려 띄우기", isOn: $preferences.panelAbove)
                Toggle("키보드 바탕색 고정 (앱마다 안 바뀌게)", isOn: $preferences.solidBackground)
                Toggle("공식 키보드 다녀온 뒤 위 여백 줄이기 (실험)", isOn: $preferences.heightNudge)
                Toggle("영어·일본어를 두 단어 이어 치면 영문을 크게", isOn: $preferences.latinFace)
                Toggle("키 왼쪽 위에 영문 글자", isOn: $preferences.hints)
                if preferences.hints {
                    Picker("영문 글자 진하기", selection: $hintStyle) {
                        Text("흐리게").tag(0)
                        Text("진하게").tag(1)
                        Text("굵게").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: hintStyle) { _ in KeyboardLive.bump() }
                }
                Toggle("누른 글자 크게 보기", isOn: $preferences.popup)
                Toggle("스페이스 두 번으로 마침표", isOn: $preferences.doubleSpacePeriod)
                Toggle("스페이스 옆 온점(.) 키", isOn: $preferences.periodKey)
                Toggle("붙여넣기 아이콘", isOn: $preferences.clipboardChip)
                Toggle("클립보드 기록", isOn: $preferences.clipHistory)
                if preferences.clipHistory { NavigationLink("클립보드 기록 보기") { TLClipHistoryPage() } }
                NavigationLink("기호 자리 바꾸기") { TLSymbolLayoutPage() }
            } header: {
                Text("키보드")
            } footer: {
                Text("AI 맞춤법 엔진: 애플은 폰 안에서 돌아서 무료·오프라인이에요 (Apple Intelligence 를 켜야 해요). 안 되면 알아서 제미나이로 넘어가요.\n"
                     + "번역 버튼: 글을 골라서 누르면 고른 글만, 그냥 누르면 입력칸 글 전체를 번역해요. 바꿔 넣은 바로 뒤에 ⌫ 를 누르면 원래 글로 돌아와요.\n"
                     + "번역 아이콘을 꾹 누르거나 빈 추천 바를 오른쪽으로 밀면 붙여넣기·기록 아이콘이 나와요.\n"
                     + "온점 키를 끄면 그 자리만큼 스페이스가 넓어져요. 시프트를 두 번 빠르게 누르면 계속 대문자(쌍자음), ⌫ 를 누른 채 왼쪽으로 밀면 한 단어씩 지워요.")
            }

            Section {
                ForEach(Array(preferences.order.enumerated()), id: \.element) { rank, language in
                    HStack {
                        Text("\(rank + 1)").foregroundStyle(.secondary).monospacedDigit()
                        Text(language.name)
                    }
                    .deleteDisabled(language == .english)
                }
                .onMove { preferences.order.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { preferences.order.remove(atOffsets: $0) }
                ForEach(LanguagePreferences.Language.allCases.filter { !preferences.order.contains($0) }) { language in
                    Button("\(language.name) 추가", systemImage: "plus.circle") { preferences.order.append(language) }
                }
            } header: {
                Text("쓰는 언어")
            } footer: {
                Text("위에 있는 언어일수록 애매한 단어(go → 해)가 그 언어로 들어가요. 영어는 항상 켜져 있어요. 일본어를 빼면 키보드가 더 가벼워져요.")
            }
            .environment(\.editMode, .constant(.active))

            Section {
                Toggle("추천 단어", isOn: $preferences.suggestions)
                Toggle("자동 고침", isOn: $preferences.autocorrect)
                Toggle("자주 틀리는 맞춤법 고치기", isOn: $preferences.spellFix)
                Toggle("가장자리 터치 보정", isOn: $preferences.touchCorrection)
                if preferences.touchCorrection {
                    Picker("보정 세기", selection: $correction) {
                        Text("약하게").tag(0)
                        Text("보통").tag(1)
                        Text("강하게").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: correction) { _ in KeyboardLive.bump() }
                }
                Toggle("다음 단어 예측 (일본어)", isOn: $preferences.nextWords)
            } header: {
                Text("추천과 교정")
            } footer: {
                Text("가장자리 터치 보정: 아이폰 키보드처럼 다음에 올 글자를 미리 보고, 그 키의 가장자리를 몰래 조금 넓혀요. 키 가운데를 누르면 늘 그 키예요. 오타가 많으면 강하게, 엉뚱하게 바뀌면 약하게.\n"
                     + "맞춤법 고치기: 몇일 → 며칠, 할께 → 할게, 됬다 → 됐다, 어떻해 → 어떡해 처럼 소리 나는 대로 쓴 말을 스페이스에서 고쳐요. 고친 직후 추천 줄에 뜨는 원래 단어를 누르면 되돌리고, 다음부터 안 고쳐요.")
            }

            Section {
                Toggle("주변 키 후보", isOn: $preferences.nearbyKeys)
                Toggle("내 터치에 맞추기", isOn: $preferences.adaptToTouch)
                if preferences.adaptToTouch {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("터치 영역 이동 한도")
                            Spacer()
                            Text("\(Int((touchShift * 100).rounded()))%").foregroundStyle(.secondary).monospacedDigit()
                        }
                        Slider(value: $touchShift, in: TouchCalibration.maxShiftRange, step: 0.05) { editing in
                            if !editing { KeyboardLive.bump() }
                        }
                        .accessibilityLabel("터치 영역 이동 한도")
                    }
                }
                Toggle("위로 쓸어 영문 입력 (ㅂ → q)", isOn: $preferences.swipeSymbols)
                NavigationLink("엄지 터치 지도") { TLTouchMapView() }
                NavigationLink("문장 10개로 맞추기") { TLCalibrationPage() }
                NavigationLink("학습한 단어") { TLLearnedPage() }
                NavigationLink("오타 기록") { TLSlipLogView() }
            } header: {
                Text("오타 도움")
            } footer: {
                Text("주변 키 후보: 옆 키 쪽을 누른 단어에 그 키로 만든 단어를 후보로 보여 줘요. 내 터치에 맞추기: 고른 후보로 키마다 내가 누르는 위치를 배워요. 이동 한도: 배운 쪽으로 키 영역을 얼마나 옮길지예요 (기본 20%). 옆 키를 뺏기면 줄이세요. 스페이스를 누른 채 좌우로 밀면 커서가 움직여요.")
            }

            Section {
                Toggle("한국어·영어도 엔터는 단어 확정만 (두 번 눌러 보내기)", isOn: $preferences.returnConfirmsOnly)
                Toggle("일본어 뒤 숫자를 전각으로 (１２３)", isOn: $preferences.fullWidthDigits)
                Toggle("일본어 뒤 스페이스를 전각으로", isOn: $preferences.fullWidthSpace)
                Toggle("일본어 라이브 변환", isOn: $preferences.liveConversion)
            } header: {
                Text("일본어 입력")
            }

            TLShortcutSection()

            Section {
                Toggle("키 소리", isOn: $sound)
                Toggle("햅틱", isOn: $haptics)
                if haptics {
                    ForEach(KeyHaptics.Style.allCases) { style in
                        Button {
                            hapticStyle = style.rawValue
                            KeyboardLive.bump()
                            hapticPreview.set(style: style)
                            hapticPreview.set(strength: hapticStrength)
                            hapticPreview.prepare()
                            // 글자 키 세 번 + 스페이스 한 번처럼 느껴 보기
                            for (n, kind) in [KeyHaptics.Kind.letter, .letter, .letter, .function].enumerated() {
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12 * Double(n)) { hapticPreview.play(kind) }
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(style.title).foregroundStyle(.primary)
                                    Text(style.detail).font(.tl(size: 12)).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if hapticStyle == style.rawValue { Image(systemName: "checkmark").foregroundStyle(.tint) }
                            }
                        }
                    }
                    if KeyHaptics.Style(rawValue: hapticStyle)?.adjustable != false {
                    HStack {
                        Text("세기")
                        Slider(value: $hapticStrength, in: 0.5...1.5, step: 0.1) { editing in
                            if !editing {
                                KeyboardLive.bump()
                                hapticPreview.set(strength: hapticStrength)
                                hapticPreview.play(.letter)
                            }
                        }
                        Text(String(format: "%.1f", hapticStrength)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    }
                }
            } header: {
                Text("키 피드백")
            } footer: {
                Text("소리는 무음 모드에서 안 나요. 햅틱은 전체 접근 허용이 필요해요. 진동 종류를 누르면 바로 느껴 볼 수 있어요. 기본 키보드 진동 값은 공개된 게 없어서 직접 비교해서 골라 주세요.")
            }

            Section("써 보기") {
                TextField("dkssud / hello / kanjihenkan", text: $text, axis: .vertical)
            }

            Section {
                NavigationLink("오픈소스 라이선스") {
                    ScrollView {
                        Text(Self.licenses).font(.caption.monospaced()).textSelection(.enabled).padding()
                    }
                    .navigationTitle("오픈소스 라이선스")
                }
            } footer: {
                Text("키보드는 KoEnJa(MIT)를 가져와 고쳐 썼어요.")
            }
        }
        .tint(.tlAccent)
        .navigationTitle("키보드")
        .onChange(of: preferences) { $0.save(); KeyboardLive.bump() }
        .onAppear { keyboardStale = KeyboardSaved.isStale }
        .onChange(of: scenePhase) { if $0 == .active { keyboardStale = KeyboardSaved.isStale } }
    }

    private static let licenses = ["LICENSE-KoEnJa", "THIRD_PARTY_NOTICES"]
        .compactMap { Bundle.main.url(forResource: $0, withExtension: "txt") }
        .compactMap { try? String(contentsOf: $0, encoding: .utf8) }
        .joined(separator: "\n\n")
}

// MARK: 모양 (진짜 키보드로 미리보기)

/// 위 칸을 누르면 진짜 translate-kemo 키보드가 뜬다. 슬라이더를 움직이면 키보드가 0.3초 안에 다시 그려진다
/// (KeyboardLive). 설정 목록은 키보드에 가리지 않게 키보드 위까지 올려 볼 수 있다.
struct TLKeyboardShapePage: View {
    @State private var shape = KeyShape.load()
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                TextField("여기를 누르면 키보드가 떠요", text: $text, axis: .vertical)
                    .lineLimit(1...3)
                    .focused($focused)
                    .padding(.horizontal, 14).padding(.vertical, 11)
                    .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Text("다른 키보드가 뜨면 🌐 를 눌러 translate-kemo 로 바꿔요. 바꾸는 대로 키보드가 바로 바뀌어요.")
                    .font(.tl(size: 12)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(Color(UIColor.systemGroupedBackground))
            Form {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            themeSwatch(nil)
                            ForEach(KeyTheme.all) { themeSwatch($0) }
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    Text("테마")
                } footer: {
                    Text("기본은 아이폰 키보드 색이에요. 기본일 때만 아래 '키 색'으로 색을 입힐 수 있어요.")
                }
                Section {
                    ForEach(KeyShape.settings, id: \.key) { setting in
                        let (lo, hi, step) = setting.range
                        let value = shape[keyPath: setting.path]
                        VStack(alignment: .leading) {
                            HStack {
                                Text(Self.names[setting.key] ?? setting.key)
                                Spacer()
                                Text(Self.ratio.contains(setting.key) ? String(format: "×%.2f", value) : String(format: "%.0f pt", value))
                                    .foregroundStyle(.secondary).monospacedDigit()
                            }
                            Slider(value: Binding(get: { shape[keyPath: setting.path] }, set: {
                                shape[keyPath: setting.path] = $0
                                LanguagePreferences.defaults?.set($0, forKey: setting.key)
                                KeyboardLive.bump()
                            }), in: lo...hi, step: step)
                        }
                    }
                    VStack(alignment: .leading) {
                        HStack {
                            Text("키 색")
                            Spacer()
                            Text(shape.hue.map { "\(Int($0))°" } ?? "기본").foregroundStyle(.secondary)
                        }
                        // 0: 기본 회색, 그다음은 색상 10° 마다
                        Slider(value: Binding(get: { shape.hue.map { $0 / 10 + 1 } ?? 0 }, set: {
                            shape.hue = $0 < 0.5 ? nil : ($0.rounded() - 1) * 10
                            LanguagePreferences.defaults?.set(shape.hue ?? -1, forKey: KeyShape.hueKey)
                            KeyboardLive.bump()
                        }), in: 0...36, step: 1)
                    }
                    Button("모양 기본값으로") { KeyShape.reset(); shape = KeyShape(); KeyboardLive.bump() }
                }
            }
            // 키보드가 떠 있어도 목록을 끝까지 키보드 위로 올려 볼 수 있게, 스크롤해도 키보드는 안 내린다
            .scrollDismissesKeyboard(.never)
            .contentMargins(.bottom, 60, for: .scrollContent)
        }
        .tint(.tlAccent)
        .navigationTitle("키보드 모양")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { focused = true } }
    }

    @AppStorage(KeyTheme.key, store: LanguagePreferences.defaults) private var themeID = ""

    /// 테마 하나: 바탕 위에 키 세 개를 그린 작은 견본
    @ViewBuilder private func themeSwatch(_ theme: KeyTheme?) -> some View {
        let selected = themeID == (theme?.id ?? "")
        Button {
            themeID = theme?.id ?? ""
            KeyboardLive.bump()
            Haptics.light()
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(theme.map { Color(KeyTheme.color($0.background)) } ?? Color(UIColor.systemGray5))
                    HStack(spacing: 3) {
                        ForEach(["가", "A", "あ"], id: \.self) { ch in
                            Text(ch).font(.tl(size: 12, weight: .medium))
                                .foregroundStyle(theme.map { Color(KeyTheme.color($0.text)) } ?? .primary)
                                .frame(width: 18, height: 24)
                                .background(theme.map { Color(KeyTheme.color($0.key)) } ?? Color(UIColor.systemBackground),
                                            in: RoundedRectangle(cornerRadius: 4))
                        }
                    }
                }
                .frame(width: 76, height: 48)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(selected ? Color.tlAccent : Color.secondary.opacity(0.2), lineWidth: selected ? 2.5 : 1))
                Text(theme?.title ?? "기본").font(.tl(size: 12)).foregroundStyle(selected ? Color.tlAccent : .secondary)
            }
        }
        .buttonStyle(.plain)
    }

    private static let names = ["kbHeight": "키 높이", "kbBottom": "아래 여백", "kbGap": "키 간격", "kbRowGap": "줄 간격",
                                "kbRadius": "모서리", "kbSideKeys": "Shift·삭제 키 폭", "kbFontScale": "글자 크기", "kbBarGap": "막대 아래 간격"]
    private static let ratio: Set = ["kbHeight", "kbSideKeys", "kbFontScale"]
}

// MARK: 텍스트 단축어

struct TLShortcutSection: View {
    struct Shortcut: Hashable { var keys, phrase: String }
    @State private var shortcuts = Shortcuts.load().map { Shortcut(keys: $0.keys, phrase: $0.phrase) }
    @State private var newKeys = ""
    @State private var newPhrase = ""

    var body: some View {
        Section {
            ForEach(shortcuts, id: \.self) { s in
                HStack { Text(s.keys).monospaced(); Spacer(); Text(s.phrase).foregroundStyle(.secondary).lineLimit(1) }
            }
            .onDelete { shortcuts.remove(atOffsets: $0); save() }
            TextField("줄임말 (예: brb)", text: $newKeys)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField("문구 (예: Be right back)", text: $newPhrase)
            Button("추가") {
                let keys = newKeys.trimmingCharacters(in: .whitespaces).lowercased()
                shortcuts.removeAll { $0.keys == keys }
                shortcuts.append(Shortcut(keys: keys, phrase: newPhrase))
                save()
                (newKeys, newPhrase) = ("", "")
            }
            .disabled(!Shortcuts.isValid(newKeys.trimmingCharacters(in: .whitespaces).lowercased())
                      || newPhrase.trimmingCharacters(in: .whitespaces).isEmpty)
        } header: {
            Text("텍스트 단축어")
        } footer: {
            Text("줄임말을 치면 문구가 추천 바 맨 앞에 나와요. 줄임말은 영문 소문자 32자까지예요.")
        }
    }

    private func save() { Shortcuts.save(shortcuts.map { ($0.keys, $0.phrase) }) }
}

// MARK: 오타 기록

struct TLSlipLogView: View {
    @State private var text = SlipLog.read()
    @State private var fixes = PersonalFixes.load()
    @State private var fixTexts = PersonalFixes.loadTexts()

    var body: some View {
        List {
            if !fixes.isEmpty {
                Section {
                    ForEach(fixes, id: \.wrong) { f in
                        HStack {
                            if let t = fixTexts[f.wrong] {
                                // 화면에 나온 글로 (경간선 → 경각선), 친 키는 아래 작게
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(t.wrong) → \(t.right)").font(.tl(size: 17))
                                    Text("\(f.wrong) → \(f.right)").font(.caption.monospaced()).foregroundStyle(.secondary)
                                }
                            } else {
                                Text("\(f.wrong) → \(f.right)").monospaced()
                            }
                            Spacer()
                            Text(f.count >= PersonalFixes.minCount ? "\(f.count)" : "\(f.count)/\(PersonalFixes.minCount)")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { offsets in
                        offsets.map { fixes[$0].wrong }.forEach { PersonalFixes.remove(wrong: $0) }
                        fixes = PersonalFixes.load()
                    }
                } header: {
                    Text("내가 고친 단어")
                } footer: {
                    Text("지우고 다시 쳐서 고친 오타예요. 같은 고침이 세 번 쌓이면 (1/3 → 3) 그 오타는 스페이스에서 알아서 고쳐요. 엉뚱한 건 왼쪽으로 밀어 지우세요. 아래 작은 글은 실제로 친 키예요.")
                }
            }
            let summary = SlipLog.summary(text)
            if !summary.isEmpty {
                Section("자주 빗나간 키") {
                    ForEach(summary.prefix(12), id: \.pair) { row in
                        HStack { Text(row.pair).monospaced(); Spacer(); Text("\(row.count)").foregroundStyle(.secondary) }
                    }
                }
            }
            Section("기록") {
                if text.isEmpty {
                    Text("아직 기록이 없어요. 며칠 써도 비어 있으면 키보드의 전체 접근 허용을 껐다가 다시 켜 보세요.")
                        .foregroundStyle(.secondary)
                } else {
                    Text(text.split(separator: "\n").suffix(300).reversed().joined(separator: "\n")) // 위가 최신
                        .font(.caption.monospaced()).textSelection(.enabled)
                }
            }
        }
        .navigationTitle("오타 기록")
        .toolbar {
            Button("비우기", role: .destructive) { SlipLog.clear(); text = "" }
        }
        .refreshable { text = SlipLog.read(); fixes = PersonalFixes.load() }
    }
}

// MARK: 엄지 터치 지도

/// 키마다 내가 실제로 누르는 평균 위치. 점이 키 가운데에서 벗어난 만큼 키보드가 그 키의 터치 영역을 옮긴다.
struct TLTouchMapView: View {
    @State private var calibration = TouchCalibration()
    @State private var askClear = false
    private let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    /// 키보드의 실제 키 크기 (아이폰 폭 기준 대략값, pt) — 지도 위 점을 같은 비율로 옮긴다
    private let realKey = CGSize(width: 33.5, height: 127 / 3)

    var body: some View {
        List {
            Section {
                map
                    .listRowInsets(EdgeInsets(top: 12, leading: 8, bottom: 12, trailing: 8))
                HStack(spacing: 14) {
                    legend(Color.tlAccent, "반영 중 (\(Int(TouchCalibration.minSamples))번 이상)")
                    legend(Color.orange.opacity(0.7), "배우는 중")
                }
                .font(.tl(size: 12))
            } footer: {
                Text("점은 그 키를 누를 때 엄지가 평균적으로 닿는 곳이에요. 많이 누를수록 정확해지고, 키보드는 키 크기의 \(Int((TouchCalibration.maxShift * 100).rounded()))%까지만 터치 영역을 옮겨요.")
            }
            Section {
                NavigationLink("문장 10개로 맞추기") { TLCalibrationPage() }
                Button("터치 학습 지우기", role: .destructive) { askClear = true }
            }
        }
        .navigationTitle("엄지 터치 지도")
        .onAppear { calibration = TouchCalibration() }
        .refreshable { calibration = TouchCalibration() }
        .confirmationDialog("배운 터치 위치를 모두 지울까요?", isPresented: $askClear, titleVisibility: .visible) {
            Button("지우기", role: .destructive) {
                TouchCalibration.clear()
                KeyboardLive.bump()
                calibration = TouchCalibration()
            }
        }
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 9, height: 9)
            Text(text).foregroundStyle(.secondary)
        }
    }

    private var map: some View {
        GeometryReader { geo in
            let gap: CGFloat = 5
            let kw = (geo.size.width - gap * 9) / 10
            let kh = kw * realKey.height / realKey.width
            let scale = kw / realKey.width
            VStack(spacing: gap) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: gap) {
                        ForEach(Array(row), id: \.self) { letter in
                            keyCell(letter, kw: kw, kh: kh, scale: scale)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .aspectRatio(10 / 3.4 * realKey.width / realKey.height, contentMode: .fit)
    }

    private func keyCell(_ letter: Character, kw: CGFloat, kh: CGFloat, scale: CGFloat) -> some View {
        let avg = calibration.average(letter)
        let learned = (avg?.n ?? 0) >= Int(TouchCalibration.minSamples)
        return ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color(UIColor.secondarySystemGroupedBackground))
                .shadow(color: .black.opacity(0.15), radius: 0, y: 1)
            Text(TLKeyboardJamo.map[letter] ?? String(letter))
                .font(.tl(size: kw * 0.45))
                .foregroundStyle(.secondary)
            // 가운데 십자
            Rectangle().fill(Color.secondary.opacity(0.25)).frame(width: 1, height: kh * 0.3)
            Rectangle().fill(Color.secondary.opacity(0.25)).frame(width: kw * 0.3, height: 1)
            if let avg {
                Circle()
                    .fill(learned ? Color.tlAccent : Color.orange.opacity(0.7))
                    .frame(width: 9, height: 9)
                    .offset(x: max(min(avg.dx * scale, kw / 2), -kw / 2), y: max(min(avg.dy * scale, kh / 2), -kh / 2))
                Text("\(avg.n)")
                    .font(.tl(size: 9)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(3)
            }
        }
        .frame(width: kw, height: kh)
    }
}

enum TLKeyboardJamo {
    static let map: [Character: String] = [
        "q": "ㅂ", "w": "ㅈ", "e": "ㄷ", "r": "ㄱ", "t": "ㅅ", "y": "ㅛ", "u": "ㅕ", "i": "ㅑ", "o": "ㅐ", "p": "ㅔ",
        "a": "ㅁ", "s": "ㄴ", "d": "ㅇ", "f": "ㄹ", "g": "ㅎ", "h": "ㅗ", "j": "ㅓ", "k": "ㅏ", "l": "ㅣ",
        "z": "ㅋ", "x": "ㅌ", "c": "ㅊ", "v": "ㅍ", "b": "ㅠ", "n": "ㅜ", "m": "ㅡ",
    ]
}

// MARK: 문장 10개로 맞추기

/// 정해진 문장을 translate-kemo 키보드로 따라 치면, 키보드가 '그 차례에 누르려던 키' 기준으로 터치 위치를 배운다.
/// 틀려도 괜찮다 (틀린 터치가 바로 배울 거리). 다 치면 엄지 터치 지도에서 결과를 본다.
struct TLCalibrationPage: View {
    static let sentences = [
        "다람쥐 헌 쳇바퀴에 타고파",
        "키스의 고유 조건은 입술끼리 만나야 하고 특별한 기술은 필요치 않다",
        "오늘 날씨가 정말 좋네요",
        "내일 아침에 같이 밥 먹을래",
        "퀵서비스로 택배를 보냈어요",
        "번역기 키보드를 시험하는 중이에요",
        "그 영화 진짜 재밌었지",
        "휴대폰 배터리가 거의 없어",
        "주말에 바다 보러 갈까",
        "고맙습니다 잘 부탁드려요",
    ]

    @State private var index = 0
    @State private var text = ""
    @State private var finished = false
    @FocusState private var focused: Bool

    var body: some View {
        List {
            if finished {
                Section {
                    Label("다 쳤어요! 엄지 터치 지도에서 결과를 볼 수 있어요.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.tlAccent)
                    NavigationLink("엄지 터치 지도 보기") { TLTouchMapView() }
                    Button("처음부터 다시") { start(0) }
                }
            } else {
                Section {
                    ProgressView(value: Double(index), total: Double(Self.sentences.count))
                    Text(Self.sentences[index])
                        .font(.tl(size: 22, weight: .semibold))
                        .padding(.vertical, 6)
                    TextField("위 문장을 그대로 쳐 주세요", text: $text, axis: .vertical)
                        .focused($focused)
                        .autocorrectionDisabled()
                    HStack {
                        Button("다시 치기") { start(index) }
                        Spacer()
                        Button(index + 1 < Self.sentences.count ? "다음 문장" : "끝내기") { next() }
                            .fontWeight(.semibold)
                    }
                    .buttonStyle(.borderless)
                } header: {
                    Text("\(index + 1) / \(Self.sentences.count)")
                } footer: {
                    Text("translate-kemo 키보드로 쳐야 해요 (다른 키보드면 🌐). 평소처럼 엄지로 빠르게 치면 돼요. 틀려도 그대로 두고 계속 치는 게 더 잘 배워요.")
                }
            }
        }
        .scrollDismissesKeyboard(.never)
        .navigationTitle("문장으로 맞추기")
        .onAppear { start(0) }
        .onDisappear { TouchCalibrationRun.set(nil) }
        .onChange(of: text) { t in
            // 문장을 다 치면 잠깐 뒤 다음 문장으로
            if t.trimmingCharacters(in: .whitespacesAndNewlines) == Self.sentences[index] {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { if text.trimmingCharacters(in: .whitespacesAndNewlines) == Self.sentences[index] { next() } }
            }
        }
    }

    private func start(_ i: Int) {
        finished = false
        index = i
        text = ""
        TouchCalibrationRun.set(TouchCalibrationRun.keys(for: Self.sentences[i]))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { focused = true }
    }

    private func next() {
        if index + 1 < Self.sentences.count {
            start(index + 1)
        } else {
            finished = true
            focused = false
            TouchCalibrationRun.set(nil)
            Haptics.light()
        }
    }
}

/// 앱에서 보는 클립보드 기록: 고정·지우기 (키보드가 떠 있을 때 복사된 것만 모인다)
struct TLClipHistoryPage: View {
    @State private var items = ClipHistory.load()

    var body: some View {
        List {
            Section {
                ForEach(items) { item in
                    HStack(alignment: .top) {
                        Text(item.text).lineLimit(3)
                        Spacer()
                        Button {
                            ClipHistory.togglePin(item.text); items = ClipHistory.load()
                        } label: { Image(systemName: item.pinned ? "pin.fill" : "pin") }
                        .buttonStyle(.borderless)
                    }
                }
                .onDelete { idx in
                    for i in idx { ClipHistory.remove(items[i].text) }
                    items = ClipHistory.load()
                }
            } footer: {
                Text("iOS는 키보드가 화면에 떠 있을 때만 클립보드를 볼 수 있게 해서, 그때 복사한 글만 모여요. 비밀번호 관리자에서 복사한 건 담지 않아요. 최대 \(ClipHistory.maxItems)개, 고정한 건 지우기에서 남아요.")
            }
            if items.contains(where: { !$0.pinned }) {
                Button("고정 안 한 것 모두 지우기", role: .destructive) { ClipHistory.clear(); items = ClipHistory.load() }
            }
        }
        .navigationTitle("클립보드 기록")
        .onAppear { items = ClipHistory.load() }
    }
}

// MARK: 기호 자리 바꾸기

/// 123·#+= 자판의 기호 자리: 키 하나를 누르고 다른 키를 누르면 서로 바뀌고, 고른 키엔 아무 기호나 직접 넣을 수 있다.
struct TLSymbolLayoutPage: View {
    @State private var page = 0
    @State private var symbols: [[Character]] = [SymbolLayout.load(0), SymbolLayout.load(1)]
    @State private var picked: Int?
    @State private var typed = ""

    var body: some View {
        List {
            Section {
                Picker("자판", selection: $page) {
                    Text("123").tag(0)
                    Text("#+=").tag(1)
                }
                .pickerStyle(.segmented)
                .onChange(of: page) { _ in picked = nil }

                VStack(spacing: 8) {
                    ForEach(SymbolLayout.rows.indices, id: \.self) { r in
                        HStack(spacing: 5) {
                            ForEach(SymbolLayout.rows[r], id: \.self) { letter in
                                key(SymbolLayout.letters.firstIndex(of: letter)!)
                            }
                        }
                    }
                }
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
            } footer: {
                Text("키 하나를 누르고 다른 키를 누르면 두 기호 자리가 바뀌어요. 고른 키엔 아래 칸에 원하는 기호를 직접 넣을 수도 있어요. 키보드를 띄워 둔 채로 바꾸면 바로 반영돼요.")
            }

            if let picked {
                Section {
                    HStack {
                        Text("\(String(SymbolLayout.letters[picked]).uppercased()) 자리")
                        Spacer()
                        TextField(String(symbols[page][picked]), text: $typed)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                            .onChange(of: typed) { new in
                                guard let c = new.last else { return }
                                symbols[page][picked] = c
                                save()
                                typed = ""
                            }
                    }
                } header: {
                    Text("직접 넣기")
                }
            }

            Section {
                Button("기본 자리로 되돌리기", role: .destructive) {
                    SymbolLayout.reset()
                    symbols = [SymbolLayout.load(0), SymbolLayout.load(1)]
                    picked = nil
                    KeyboardLive.bump()
                }
            }
        }
        .navigationTitle("기호 자리 바꾸기")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func key(_ i: Int) -> some View {
        let selected = picked == i
        Button {
            if let p = picked, p != i {
                symbols[page].swapAt(p, i)
                save()
                picked = nil
                Haptics.light()
            } else {
                picked = selected ? nil : i
                typed = ""
            }
        } label: {
            Text(String(symbols[page][i]))
                .font(.system(size: 20))
                .frame(width: 30, height: 40)
                .background(selected ? Color.tlAccent.opacity(0.25) : Color(UIColor.secondarySystemBackground),
                            in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? Color.tlAccent : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
    }

    private func save() {
        SymbolLayout.save(page, symbols[page])
        KeyboardLive.bump()
    }
}

// MARK: 학습한 단어

/// 키보드가 언어를 배운 단어 (변환 버튼, 지우고 다시 치기). 잘못 배운 건 밀어서 지우고, AI 로 한 번에 점검한다.
struct TLLearnedPage: View {
    @State private var words = LearnLog.load()
    @State private var flagged = TLLearnAudit.flagged // 키 → AI 가 본 문제
    @State private var pendingCount = TLLearnAudit.unchecked().count
    @State private var checking = false
    @State private var message = ""

    var body: some View {
        List {
            Section {
                Button {
                    Task { await check() }
                } label: {
                    HStack {
                        Label(pendingCount > 0 ? "새로 배운 \(pendingCount)개 AI 로 점검하기" : "AI 로 점검하기", systemImage: "sparkle")
                        if checking { Spacer(); ProgressView() }
                    }
                }
                .disabled(checking || pendingCount == 0)
                if !flagged.isEmpty {
                    Button("이상한 것 \(flagged.count)개 모두 지우기", role: .destructive) {
                        LearnLog.remove(Array(flagged.keys))
                        TLLearnAudit.clear(Array(flagged.keys))
                        refresh()
                        KeyboardLive.bump()
                    }
                }
            } footer: {
                Text(message.isEmpty ? "점검은 지난 점검 뒤에 새로 배운 단어만 봐요. 잘못 배운 것 같은 단어 (영어 단어를 한글로 등) 를 표시만 하고, 지울지는 직접 정해요. 앱을 열 때 지난 점검에서 일주일이 지났으면 알아서 점검하고, 이상한 게 있으면 알림을 보내요." + lastText : message)
            }
            Section {
                if words.isEmpty {
                    Text("아직 배운 단어가 없어요. 영어로 바뀐 걸 변환 버튼으로 바꾸거나, 지우고 다시 치면 여기에 쌓여요.")
                        .foregroundStyle(.secondary)
                }
                ForEach(words) { w in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(w.text).font(.tl(size: 17, weight: .medium))
                            Spacer()
                            Text(Self.languageName(w.language)).font(.tl(size: 12)).foregroundStyle(.secondary)
                        }
                        Text(w.keys).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                        if let why = flagged[w.keys] {
                            HStack {
                                Label(why, systemImage: "exclamationmark.triangle.fill")
                                    .font(.tl(size: 12)).foregroundStyle(.orange)
                                Spacer()
                                Button("괜찮아요") { TLLearnAudit.clear([w.keys]); refresh() }
                                    .font(.tl(size: 12)).buttonStyle(.borderless)
                            }
                        }
                    }
                }
                .onDelete { idx in
                    let keys = idx.map { words[$0].keys }
                    LearnLog.remove(keys)
                    TLLearnAudit.clear(keys)
                    refresh()
                    KeyboardLive.bump()
                }
            } header: {
                Text("배운 단어 \(words.count)개")
            } footer: {
                Text("밀어서 지우면 키보드도 그 단어를 잊고 다시 알아서 정해요.")
            }
        }
        .navigationTitle("학습한 단어")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { refresh() }
    }

    private var lastText: String {
        guard let d = TLLearnAudit.lastChecked else { return "" }
        return "\n마지막 점검: " + d.formatted(date: .abbreviated, time: .shortened)
    }

    static func languageName(_ l: String) -> String {
        ["korean": "한국어", "english": "영어", "japanese": "일본어", "mixed": "영어+조사"][l] ?? l
    }

    /// 지난 점검 뒤에 새로 배운 것만 본다
    private func check() async {
        checking = true
        defer { checking = false }
        switch await TLLearnAudit.run() {
        case .noKey: message = "설정에서 Gemini API 키를 먼저 넣어 주세요."
        case .nothingNew: message = "지난 점검 뒤에 새로 배운 단어가 없어요."
        case .done(let n): message = n == 0 ? "새로 배운 \(pendingCount)개 모두 괜찮아 보여요 👍" : "새로 배운 것 중 \(n)개가 이상해 보여요."
        case .failed(let e): message = "점검 실패: " + e
        }
        refresh()
    }

    private func refresh() {
        words = LearnLog.load()
        flagged = TLLearnAudit.flagged
        pendingCount = TLLearnAudit.unchecked().count
    }
}
