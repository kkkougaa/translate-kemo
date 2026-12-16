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
                Text("바꾸는 동안 위에 키보드 미리보기가 같이 바뀌어요. 글꼴은 설정 → 모양 → 글꼴에서 바꿔요.")
            }

            Section {
                Toggle("추천 바에 번역 버튼", isOn: $preferences.translateButton)
                Toggle("키 왼쪽 위에 영문 글자", isOn: $preferences.hints)
                Toggle("누른 글자 크게 보기", isOn: $preferences.popup)
                Toggle("스페이스 두 번으로 마침표", isOn: $preferences.doubleSpacePeriod)
            } header: {
                Text("키보드")
            } footer: {
                Text("번역 버튼: 글을 골라서 누르면 고른 글만, 그냥 누르면 입력칸 글 전체를 번역해요. 바꿔 넣은 바로 뒤에 ⌫ 를 누르면 원래 글로 돌아와요.")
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
                Toggle("가장자리 터치 보정", isOn: $preferences.touchCorrection)
                Toggle("다음 단어 예측 (일본어)", isOn: $preferences.nextWords)
            } header: {
                Text("추천과 교정")
            } footer: {
                Text("키를 칠 때마다 계산해요. 입력이 느리게 느껴지면 꺼 보세요.")
            }

            Section {
                Toggle("주변 키 후보", isOn: $preferences.nearbyKeys)
                Toggle("내 터치에 맞추기", isOn: $preferences.adaptToTouch)
                Toggle("위로 쓸어 기호 입력", isOn: $preferences.swipeSymbols)
                Button("터치 학습 지우기", role: .destructive) { TouchCalibration.clear() }
                NavigationLink("오타 기록") { TLSlipLogView() }
            } header: {
                Text("오타 도움")
            } footer: {
                Text("주변 키 후보: 옆 키 쪽을 누른 단어에 그 키로 만든 단어를 후보로 보여 줘요. 내 터치에 맞추기: 고른 후보로 키마다 내가 누르는 위치를 배워요. 스페이스를 누른 채 좌우로 밀면 커서가 움직여요.")
            }

            Section {
                Toggle("Return은 입력 중인 단어만 확정", isOn: $preferences.returnConfirmsOnly)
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
            } header: {
                Text("키 피드백")
            } footer: {
                Text("소리는 무음 모드에서 안 나요. 햅틱은 전체 접근 허용이 필요해요.")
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
        .onChange(of: preferences) { $0.save() }
        .onAppear { keyboardStale = KeyboardSaved.isStale }
        .onChange(of: scenePhase) { if $0 == .active { keyboardStale = KeyboardSaved.isStale } }
    }

    private static let licenses = ["LICENSE-KoEnJa", "THIRD_PARTY_NOTICES"]
        .compactMap { Bundle.main.url(forResource: $0, withExtension: "txt") }
        .compactMap { try? String(contentsOf: $0, encoding: .utf8) }
        .joined(separator: "\n\n")
}

// MARK: 모양 (미리보기)

/// 슬라이더를 움직이면 위의 키보드 그림이 바로 따라 바뀐다. 그림은 키보드와 같은 치수 계산을 쓴다.
struct TLKeyboardShapePage: View {
    @State private var shape = KeyShape.load()
    @State private var hints = LanguagePreferences.load().hints
    @State private var translate = LanguagePreferences.load().translateButton

    var body: some View {
        VStack(spacing: 0) {
            TLKeyboardPreview(shape: shape, hints: hints, translateButton: translate)
                .padding(.vertical, 10)
                .background(Color(UIColor.systemGroupedBackground))
            Form {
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
                        }), in: 0...36, step: 1)
                    }
                    Button("모양 기본값으로") { KeyShape.reset(); shape = KeyShape() }
                } footer: {
                    Text("키보드를 다음에 열 때 바뀌어요.")
                }
            }
        }
        .tint(.tlAccent)
        .navigationTitle("키보드 모양")
        .navigationBarTitleDisplayMode(.inline)
    }

    private static let names = ["kbHeight": "키 높이", "kbBottom": "아래 여백", "kbGap": "키 간격", "kbRowGap": "줄 간격",
                                "kbRadius": "모서리", "kbSideKeys": "Shift·삭제 키 폭", "kbFontScale": "글자 크기"]
    private static let ratio: Set = ["kbHeight", "kbSideKeys", "kbFontScale"]
}

/// 키보드 그림. 치수는 KeyboardViewController 와 같다 (키 높이 127/3, 여백 20/3, 아래 줄은 11/3 짧게, 막대 36).
struct TLKeyboardPreview: View {
    let shape: KeyShape
    var hints = true
    var translateButton = true

    private let margin: CGFloat = 20 / 3, keyHeight: CGFloat = 127 / 3, clipped: CGFloat = 11 / 3, bar: CGFloat = 36
    private static let jamo: [Character: String] = [
        "q": "ㅂ", "w": "ㅈ", "e": "ㄷ", "r": "ㄱ", "t": "ㅅ", "y": "ㅛ", "u": "ㅕ", "i": "ㅑ", "o": "ㅐ", "p": "ㅔ",
        "a": "ㅁ", "s": "ㄴ", "d": "ㅇ", "f": "ㄹ", "g": "ㅎ", "h": "ㅗ", "j": "ㅓ", "k": "ㅏ", "l": "ㅣ",
        "z": "ㅋ", "x": "ㅌ", "c": "ㅊ", "v": "ㅍ", "b": "ㅠ", "n": "ㅜ", "m": "ㅡ",
    ]

    private var kh: CGFloat { keyHeight * shape.height }
    private var totalHeight: CGFloat { bar + kh * 4 - clipped + shape.rowGap * 3 + shape.bottom }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let colors = shape.colors()
            VStack(spacing: 0) {
                barRow
                    .frame(height: bar)
                    .padding(.horizontal, margin)
                VStack(spacing: shape.rowGap) {
                    letters("qwertyuiop", w, colors.key)
                    letters("asdfghjkl", w, colors.key)
                    HStack(spacing: 0) {
                        function("shift", units: shape.sideKeys, w, colors.key)
                        Spacer(minLength: 0)
                        letters("zxcvbnm", w, colors.key)
                        Spacer(minLength: 0)
                        function("delete.left", units: shape.sideKeys, w, colors.key)
                    }
                    .padding(.horizontal, margin)
                    HStack(spacing: shape.gap) {
                        key(units: 1.25, w, colors.key, height: kh - clipped) { Text("123").font(font(16)) }
                        key(units: 1.25, w, colors.key, height: kh - clipped) { Text("한あA").font(font(14)) }
                        key(units: 4.5, w, colors.key, height: kh - clipped) { EmptyView() }
                        key(units: 1, w, colors.key, height: kh - clipped) { Text(".").font(font(22)) }
                        key(units: 2, w, colors.key, height: kh - clipped) { Text("return").font(font(16)) }
                    }
                }
                .padding(.bottom, shape.bottom)
            }
            .frame(width: w, height: totalHeight)
            .background(Color(uiColor: colors.background ?? Self.systemKeyboard))
        }
        .frame(height: totalHeight)
        .animation(.snappy(duration: 0.2), value: shape)
    }

    private static let systemKeyboard = UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(white: 0.17, alpha: 1) : UIColor(red: 0.82, green: 0.83, blue: 0.86, alpha: 1) }

    private func font(_ size: CGFloat) -> Font { .tl(size: size * shape.fontScale) }

    private var barRow: some View {
        HStack(spacing: 6) {
            if translateButton {
                Image(systemName: "translate")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.tlAccent)
                    .frame(width: 40, height: 30)
                    .background(Color(uiColor: shape.colors().key), in: RoundedRectangle(cornerRadius: 8))
                    .shadow(color: .black.opacity(0.18), radius: 0, y: 1)
            }
            ForEach(["안녕", "안녕하세요", "안녕히"], id: \.self) { word in
                Text(word).font(.tl(size: 17)).frame(maxWidth: .infinity)
            }
        }
    }

    /// units 칸짜리 키의 폭: 열 칸이 여백 안쪽을 꽉 채운다
    private func width(_ units: CGFloat, _ w: CGFloat) -> CGFloat {
        (w - 2 * margin + shape.gap) * units / 10 - shape.gap
    }

    private func letters(_ row: String, _ w: CGFloat, _ color: UIColor) -> some View {
        HStack(spacing: shape.gap) {
            ForEach(Array(row), id: \.self) { letter in
                key(units: 1, w, color, height: kh) {
                    ZStack(alignment: .topLeading) {
                        Text(Self.jamo[letter] ?? String(letter))
                            .font(font(23))
                            .padding(.top, 8)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        if hints {
                            Text(String(letter)).font(font(10)).foregroundStyle(.secondary)
                                .padding(.top, 2).padding(.leading, 4)
                        }
                    }
                }
            }
        }
    }

    private func function(_ symbol: String, units: CGFloat, _ w: CGFloat, _ color: UIColor) -> some View {
        key(units: units, w, color, height: kh) { Image(systemName: symbol).font(.system(size: 18)) }
    }

    private func key<C: View>(units: CGFloat, _ w: CGFloat, _ color: UIColor, height: CGFloat,
                              @ViewBuilder _ content: () -> C) -> some View {
        content()
            .foregroundStyle(.primary)
            .frame(width: max(width(units, w), 1), height: max(height, 1))
            .background(Color(uiColor: color), in: RoundedRectangle(cornerRadius: shape.radius, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 0, y: 1)
    }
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

    var body: some View {
        List {
            if !fixes.isEmpty {
                Section {
                    ForEach(fixes, id: \.wrong) { f in
                        HStack {
                            Text("\(f.wrong) → \(f.right)").monospaced()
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
                    Text("지우고 다시 친 단어를 기억해요. 세 번째부터는 스페이스가 그 단어로 바꿔요. 왼쪽으로 밀어 지울 수 있어요.")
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
                    Text(text.split(separator: "\n").suffix(300).joined(separator: "\n"))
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
