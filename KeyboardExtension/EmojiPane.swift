import CoreText
import UIKit

/// 이모지 하나. `tones`: 꾹 누르면 피부색을 고른다
struct Emoji: Equatable {
    let text: String
    let tones: Bool

    static let modifiers = ["", "🏻", "🏼", "🏽", "🏾", "🏿"]

    /// 피부색을 입힌 것. 여럿이 있는 이모지는 모두 같은 색으로 (손잡은 사람들의 가운데 손은 그대로)
    func toned(_ tone: Int) -> String {
        guard tones, tone > 0, tone < Self.modifiers.count, let modifier = Self.modifiers[tone].unicodeScalars.first else { return text }
        let joined = text.unicodeScalars.contains("\u{200D}")
        var out = String.UnicodeScalarView()
        var justToned = false
        for scalar in text.unicodeScalars {
            if justToned, scalar == "\u{FE0F}" { justToned = false; continue }
            out.append(scalar)
            justToned = scalar.properties.isEmojiModifierBase && !(joined && scalar == "\u{1F91D}")
            if justToned { out.append(modifier) }
        }
        return String(out)
    }

    /// 종류별 목록 (폰이 못 그리는 새 이모지는 뺀다)
    static let groups: [(name: String, icon: String, emojis: [Emoji])] = EmojiData.groups.map { group in
        (group.name, group.icon, group.list.split(whereSeparator: \.isWhitespace).compactMap { item in
            let text = String(item.filter { $0 != "+" && $0 != "*" })
            if item.contains("*"), !drawable(text) { return nil }
            return Emoji(text: text, tones: item.contains("+"))
        })
    }

    /// 이 폰의 이모지 글꼴에 한 글자로 있나
    static func drawable(_ text: String) -> Bool {
        guard let font = UIFont(name: "AppleColorEmoji", size: 20) else { return true }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun], runs.count == 1, CTRunGetGlyphCount(runs[0]) == 1 else { return false }
        var glyph = CGGlyph()
        CTRunGetGlyphs(runs[0], CFRange(location: 0, length: 1), &glyph)
        let used = (CTRunGetAttributes(runs[0]) as NSDictionary)[kCTFontAttributeName as String] as? UIFont
        return glyph != 0 && used?.fontName == font.fontName
    }
}

/// 최근에 쓴 이모지와 이모지마다 고른 피부색. 키보드 안에만 둔다
enum EmojiStore {
    private static let recentKey = "emoji.recent", tonesKey = "emoji.tones"
    static var defaults = UserDefaults.standard
    static let limit = 40

    /// 방금 쓴 것부터
    static var recent: [String] { defaults.stringArray(forKey: recentKey) ?? [] }

    static func note(_ emoji: String) {
        defaults.set(Array(([emoji] + recent.filter { $0 != emoji }).prefix(limit)), forKey: recentKey)
    }

    static func tone(of emoji: Emoji) -> Int { (defaults.dictionary(forKey: tonesKey) as? [String: Int])?[emoji.text] ?? 0 }
    static func setTone(_ tone: Int, of emoji: Emoji) {
        var tones = defaults.dictionary(forKey: tonesKey) as? [String: Int] ?? [:]
        tones[emoji.text] = tone
        defaults.set(tones, forKey: tonesKey)
    }
}

/// 이모지 이름으로 찾기: 한국어·일본어·영어 (emoji-names.tsv, 유니코드 CLDR 이름표)
enum EmojiNames {
    private final class Here {}
    private static let rows: [(emoji: Emoji, names: [String], words: [String])] = {
        guard let url = Bundle(for: Here.self).url(forResource: "emoji-names", withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let shown = Dictionary(Emoji.groups.flatMap(\.emojis).map { ($0.text, $0) }, uniquingKeysWith: { a, _ in a })
        return text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count == 3, let emoji = shown[String(parts[0])] else { return nil }
            return (emoji, plain(String(parts[1])).split(separator: "|").map(String.init), plain(String(parts[2])).split(separator: "|").map(String.init))
        }
    }()

    /// 견주기 쉬운 꼴: 가타카나는 히라가나로, 한글은 자모로 풀어서 (고야 까지만 쳐도 고양이)
    private static func plain(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars {
            let kana = (0x30A1...0x30F6).contains(scalar.value) ? Unicode.Scalar(scalar.value - 0x60) : nil
            out.append(kana ?? scalar)
        }
        return String(out)
    }

    /// 이름이 그대로 맞는 것, 찾을 말이 맞는 것, 그 말로 시작하는 것, 들어 있는 것 순서
    static func find(_ text: String) -> [Emoji] {
        var query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // 일본어를 치는 중 (ねk): 덜 친 로마자는 빼고
        if query.contains(where: { !$0.isASCII }) { while let c = query.last, c.isASCII, c.isLetter { query.removeLast() } }
        guard !query.isEmpty else { return [] }
        var key = Array(plain(query).unicodeScalars)
        let found = look(key)
        if !found.isEmpty { return found }
        // 졸려 → 졸린: 끝을 바꿔 친 말은 앞부분으로
        for _ in 0..<2 where key.count > 3 {
            key.removeLast()
            let near = look(key)
            if !near.isEmpty { return near }
        }
        return []
    }

    private static func look(_ key: [Unicode.Scalar]) -> [Emoji] {
        // 자모로 푼 글은 글자가 아니라 낱낱의 코드로 견준다 (Character 로 견주면 고야 가 고양이 의 앞부분이 아니다)
        let text = String(String.UnicodeScalarView(key)), bytes = Array(text.utf8)
        func starts(_ word: String) -> Bool { word.utf8.starts(with: bytes) }
        var ranks: [[Emoji]] = [[], [], [], []]
        for row in rows {
            if row.names.contains(text) { ranks[0].append(row.emoji) }
            else if row.words.contains(text) { ranks[1].append(row.emoji) }
            else if row.names.contains(where: starts) || row.words.contains(where: starts) { ranks[2].append(row.emoji) }
            else if key.count > 2, row.names.contains(where: { $0.contains(text) }) || row.words.contains(where: { $0.contains(text) }) { ranks[3].append(row.emoji) }
        }
        return Array(ranks.joined().prefix(60))
    }
}

/// 종류 탭의 그림: 애플이 안 내주는 강아지 얼굴과 사과는 비슷하게 그린다 (24×24 칸)
enum EmojiIcon {
    private static let apple = "M 12 8.2 C 10.6 7.4 9.2 7 8 7 C 5.2 7 3.6 9.4 3.6 12.6 C 3.6 16.8 6.2 21 8.8 21 C 10 21 10.8 20.4 12 20.4 C 13.2 20.4 14 21 15.2 21 C 17.8 21 20.4 16.8 20.4 12.6 C 20.4 9.4 18.8 7 16 7 C 14.8 7 13.4 7.4 12 8.2 Z M 12 8 C 12 5.6 12.8 3.8 14.4 2.8"
    private static let dog = "M 7.6 6.4 C 8.8 5.4 10.4 5 12 5 C 13.6 5 15.2 5.4 16.4 6.4 C 17.8 8 18.2 10.4 18.2 13 C 18.2 17.6 15.8 20.6 12 20.6 C 8.2 20.6 5.8 17.6 5.8 13 C 5.8 10.4 6.2 8 7.6 6.4 Z M 7.6 6.4 C 5.6 4.8 3.4 5.6 2.6 8 C 1.8 10.6 2.2 13.6 3.6 14.4 C 4.6 14.9 5.4 14.2 5.9 12.6 M 16.4 6.4 C 18.4 4.8 20.6 5.6 21.4 8 C 22.2 10.6 21.8 13.6 20.4 14.4 C 19.4 14.9 18.6 14.2 18.1 12.6 M 12 15.6 L 12 17 M 9.8 17 C 10.4 18.2 11.6 18.2 12 17 C 12.4 18.2 13.6 18.2 14.2 17"

    static func image(_ name: String, size: CGFloat) -> UIImage? {
        switch name {
        case "apple": return draw(apple, size: size)
        case "dog": return draw(dog, size: size, dots: [CGRect(x: 8.4, y: 10.2, width: 2, height: 2), CGRect(x: 13.6, y: 10.2, width: 2, height: 2),
                                                        CGRect(x: 10.4, y: 13.4, width: 3.2, height: 2.4)])
        case "smile": return UIImage(systemName: "face.smiling", withConfiguration: UIImage.SymbolConfiguration(pointSize: size * 0.8))
        default: return UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: size * (name == "car.side" ? 0.68 : 0.8)))
        }
    }

    private static func draw(_ path: String, size: CGFloat, dots: [CGRect] = []) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { context in
            context.cgContext.scaleBy(x: size / 24, y: size / 24)
            let line = UIBezierPath()
            let words = path.split(separator: " ")
            var i = 0
            func point() -> CGPoint {
                defer { i += 2 }
                return CGPoint(x: Double(words[i]) ?? 0, y: Double(words[i + 1]) ?? 0)
            }
            while i < words.count {
                let command = words[i]
                i += 1
                switch command {
                case "M": line.move(to: point())
                case "L": line.addLine(to: point())
                case "C":
                    let a = point(), b = point()
                    line.addCurve(to: point(), controlPoint1: a, controlPoint2: b)
                default: line.close()
                }
            }
            line.lineWidth = 1.5
            line.lineCapStyle = .round
            line.lineJoinStyle = .round
            line.stroke()
            dots.forEach { UIBezierPath(ovalIn: $0).fill() }
        }.withRenderingMode(.alwaysTemplate)
    }
}

/// 이모지 한 칸
private final class EmojiCell: UICollectionViewCell {
    private let label = UILabel()
    private var pressed = UIColor.clear
    override init(frame: CGRect) {
        super.init(frame: frame)
        label.textAlignment = .center
        label.frame = contentView.bounds
        label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(label)
        contentView.layer.cornerRadius = 8
        isAccessibilityElement = true
        accessibilityTraits = .button
    }
    required init?(coder: NSCoder) { fatalError() }
    func show(_ text: String, size: CGFloat, tint: UIColor) {
        label.font = .systemFont(ofSize: size)
        label.text = text
        accessibilityLabel = text
        pressed = tint.withAlphaComponent(0.15)
    }
    override var isHighlighted: Bool { didSet { contentView.backgroundColor = isHighlighted ? pressed : .clear } }
}

/// 옆으로 넘기는 이모지 격자
private func makeEmojiGrid(_ owner: UICollectionViewDataSource & UICollectionViewDelegate) -> (UICollectionView, UICollectionViewFlowLayout) {
    let layout = UICollectionViewFlowLayout()
    layout.scrollDirection = .horizontal
    layout.minimumLineSpacing = 0
    layout.minimumInteritemSpacing = 0
    let grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
    grid.backgroundColor = .clear
    grid.showsHorizontalScrollIndicator = false
    grid.dataSource = owner
    grid.delegate = owner
    grid.register(EmojiCell.self, forCellWithReuseIdentifier: "emoji")
    if #available(iOS 26, *) { // 막대 옆 가장자리를 흐리게 만드는 것 끄기
        for edge in [grid.topEdgeEffect, grid.bottomEdgeEffect, grid.leftEdgeEffect, grid.rightEdgeEffect] { edge.isHidden = true }
    }
    return (grid, layout)
}

private func pressButton(_ config: UIButton.Configuration, _ action: @escaping () -> Void) -> UIButton {
    let button = UIButton(configuration: config)
    button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    return button
}

/// 검색칸 모양 (돋보기와 글)
private func makeSearchPill(_ text: String, font: UIFont, tint: UIColor, height: CGFloat, action: @escaping () -> Void) -> UIButton {
    var config = UIButton.Configuration.filled()
    config.baseBackgroundColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.12) : UIColor(white: 1, alpha: 0.6) }
    config.baseForegroundColor = tint.withAlphaComponent(0.55)
    config.cornerStyle = .capsule
    config.image = UIImage(systemName: "magnifyingglass", withConfiguration: UIImage.SymbolConfiguration(pointSize: height * 0.42))
    config.imagePadding = 7
    config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: height * 0.35, bottom: 0, trailing: height * 0.35)
    config.titleLineBreakMode = .byTruncatingHead
    config.attributedTitle = AttributedString(text, attributes: .init([.font: font]))
    let button = pressButton(config, action)
    button.contentHorizontalAlignment = .leading
    button.accessibilityLabel = "이모지 검색"
    return button
}

/// 키 자리에 뜨는 이모지 판. 아이폰 이모지 키보드와 같은 자리에: 위는 검색칸, 가운데는 8칸×4줄, 아래는 글자로·종류 탭·지우기
final class EmojiPane: UIView, UICollectionViewDataSource, UICollectionViewDelegate {
    private let sections: [(name: String, icon: String, emojis: [Emoji])]
    private let scale: CGFloat, tint: UIColor
    private let onPick: (String) -> Void
    private var tabs: [UIButton] = []
    private var current = -1
    private var tonePicker: UIView?
    private var grid: UICollectionView!
    private var layout: UICollectionViewFlowLayout!

    /// `onSearch` 가 nil 이면 검색칸이 없다 (번역·AI 창의 요청 칸에 쓰는 중)
    init(scale: CGFloat, font: UIFont, tint: UIColor, back: UIButton, delete: UIButton, onSearch: (() -> Void)?, onPick: @escaping (String) -> Void) {
        sections = [("최근에 쓴 이모지", "clock", EmojiStore.recent.map { Emoji(text: $0, tones: false) })] + Emoji.groups
        (self.scale, self.tint, self.onPick) = (scale, tint, onPick)
        super.init(frame: .zero)
        (grid, layout) = makeEmojiGrid(self)
        layout.sectionInset = UIEdgeInsets(top: 0, left: 6 * scale, bottom: 0, right: 6 * scale)
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.minimumPressDuration = 0.35
        grid.addGestureRecognizer(hold)

        tabs = sections.indices.map { i in
            var config = UIButton.Configuration.plain()
            config.contentInsets = .zero
            config.image = EmojiIcon.image(sections[i].icon, size: 21 * scale)
            config.baseForegroundColor = tint.withAlphaComponent(0.7)
            config.background.cornerRadius = 15 * scale
            let tab = pressButton(config) { [weak self] in self?.show(section: i) }
            tab.accessibilityLabel = sections[i].name
            return tab
        }
        let middle = UIStackView(arrangedSubviews: tabs)
        middle.distribution = .fillEqually
        let bar = UIStackView(arrangedSubviews: [back, middle, delete])
        bar.spacing = 4 * scale
        bar.alignment = .center

        let height = 34 * scale
        let search = makeSearchPill("이모지 검색", font: font, tint: tint, height: height) { onSearch?() }
        search.isHidden = onSearch == nil
        for v in [search, grid!, bar] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            search.topAnchor.constraint(equalTo: topAnchor, constant: 3 * scale),
            search.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9 * scale),
            search.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9 * scale),
            search.heightAnchor.constraint(equalToConstant: height),
            grid.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 3 * scale),
            grid.leadingAnchor.constraint(equalTo: leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: trailingAnchor),
            grid.bottomAnchor.constraint(equalTo: bar.topAnchor),
            bar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8 * scale),
            bar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8 * scale),
            bar.bottomAnchor.constraint(equalTo: bottomAnchor),
            bar.heightAnchor.constraint(equalToConstant: 38 * scale),
            back.widthAnchor.constraint(equalToConstant: 48 * scale),
            back.heightAnchor.constraint(equalTo: bar.heightAnchor),
            delete.widthAnchor.constraint(equalToConstant: 46 * scale),
            delete.heightAnchor.constraint(equalTo: bar.heightAnchor),
            middle.heightAnchor.constraint(equalToConstant: 30 * scale),
        ])
        mark(sections[0].emojis.isEmpty ? 1 : 0)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = CGSize(width: floor((grid.bounds.width - 12 * scale) / 8), height: floor(grid.bounds.height / 4))
        if size.width > 0, size.height > 0, layout.itemSize != size {
            layout.itemSize = size
            layout.invalidateLayout()
        }
    }

    // MARK: 종류

    private func show(section: Int) {
        closeTones()
        mark(section)
        guard !sections[section].emojis.isEmpty, let first = layout.layoutAttributesForItem(at: IndexPath(item: 0, section: section)) else { return }
        let end = max(layout.collectionViewContentSize.width - grid.bounds.width, 0)
        grid.setContentOffset(CGPoint(x: min(max(first.frame.minX - layout.sectionInset.left, 0), end), y: 0), animated: false)
        mark(section)
    }

    private func mark(_ section: Int) {
        guard section != current else { return }
        current = section
        for (i, tab) in tabs.enumerated() {
            tab.configuration?.background.backgroundColor = i == section ? tint.withAlphaComponent(0.13) : .clear
            tab.accessibilityTraits = i == section ? [.button, .selected] : .button
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        closeTones()
        guard scrollView.isTracking || scrollView.isDecelerating,
              let first = grid.indexPathsForVisibleItems.min() else { return }
        mark(first.section)
    }

    // MARK: 이모지

    func numberOfSections(in collectionView: UICollectionView) -> Int { sections.count }
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { sections[section].emojis.count }
    func collectionView(_ collectionView: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "emoji", for: path)
        let emoji = sections[path.section].emojis[path.item]
        (cell as? EmojiCell)?.show(emoji.toned(EmojiStore.tone(of: emoji)), size: 31 * scale, tint: tint)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt path: IndexPath) {
        collectionView.deselectItem(at: path, animated: false)
        if tonePicker != nil { closeTones(); return }
        let emoji = sections[path.section].emojis[path.item]
        onPick(emoji.toned(EmojiStore.tone(of: emoji)))
    }

    @objc private func held(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, let path = grid.indexPathForItem(at: gesture.location(in: grid)) else { return }
        showTones(at: path)
    }

    /// 피부색 여섯 가지 (폰이 그릴 수 있을 때만): 고르면 그 이모지를 넣고, 다음부터 그 색으로
    func showTones(at path: IndexPath) {
        closeTones()
        let emoji = sections[path.section].emojis[path.item]
        guard emoji.tones, Emoji.drawable(emoji.toned(1)), let cell = grid.cellForItem(at: path) else { return }
        let row = UIStackView(arrangedSubviews: Emoji.modifiers.indices.map { tone in
            var config = UIButton.Configuration.plain()
            config.contentInsets = .zero
            config.attributedTitle = AttributedString(emoji.toned(tone), attributes: .init([.font: UIFont.systemFont(ofSize: 29 * scale)]))
            let button = pressButton(config) { [weak self] in
                guard let self else { return }
                EmojiStore.setTone(tone, of: emoji)
                closeTones()
                grid.reloadItems(at: [path])
                onPick(emoji.toned(tone))
            }
            button.accessibilityLabel = "피부색 \(tone)"
            return button
        })
        row.distribution = .fillEqually
        row.backgroundColor = .secondarySystemBackground
        row.layer.cornerRadius = 12 * scale
        row.layer.shadowOpacity = 0.3
        row.layer.shadowRadius = 4
        row.layer.shadowOffset = CGSize(width: 0, height: 1)
        let from = cell.convert(cell.bounds, to: self), width = 44 * scale * 6, height = 46 * scale
        row.frame = CGRect(x: min(max(from.midX - width / 2, 6), max(bounds.width - width - 6, 6)),
                           y: max(from.minY - height - 2, 0), width: width, height: height)
        addSubview(row)
        tonePicker = row
    }

    private func closeTones() {
        tonePicker?.removeFromSuperview()
        tonePicker = nil
    }
}

/// 이모지 검색: 키 위에 결과 한 줄과 검색칸. 글자는 키보드 키로 친다 (PanelSink)
final class EmojiSearchView: UIView, UICollectionViewDataSource, UICollectionViewDelegate {
    static let height: CGFloat = 88
    private(set) var results: [Emoji] = []
    private let scale: CGFloat, font: UIFont, tint: UIColor
    private let onPick: (String) -> Void
    private var field: UIButton!
    private var grid: UICollectionView!
    private var layout: UICollectionViewFlowLayout!
    private let empty = UILabel()

    init(scale: CGFloat, font: UIFont, tint: UIColor, onClose: @escaping () -> Void, onPick: @escaping (String) -> Void) {
        (self.scale, self.font, self.tint, self.onPick) = (scale, font, tint, onPick)
        super.init(frame: .zero)
        (grid, layout) = makeEmojiGrid(self)
        layout.sectionInset = UIEdgeInsets(top: 0, left: 6 * scale, bottom: 0, right: 6 * scale)
        layout.itemSize = CGSize(width: 48 * scale, height: 44 * scale)
        field = makeSearchPill("", font: font, tint: tint, height: 34 * scale) {}
        field.isUserInteractionEnabled = false
        var config = UIButton.Configuration.plain()
        config.contentInsets = .zero
        config.baseForegroundColor = tint
        config.attributedTitle = AttributedString("취소", attributes: .init([.font: font]))
        let close = pressButton(config, onClose)
        close.accessibilityLabel = "이모지 검색 닫기"
        empty.font = font
        empty.textColor = tint.withAlphaComponent(0.55)
        empty.textAlignment = .center
        for v in [field!, close, grid!, empty] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: topAnchor, constant: 3 * scale),
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9 * scale),
            field.trailingAnchor.constraint(equalTo: close.leadingAnchor, constant: -4 * scale),
            field.heightAnchor.constraint(equalToConstant: 34 * scale),
            close.centerYAnchor.constraint(equalTo: field.centerYAnchor),
            close.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12 * scale),
            close.widthAnchor.constraint(equalToConstant: 48 * scale),
            close.heightAnchor.constraint(equalTo: field.heightAnchor),
            grid.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 3 * scale),
            grid.leadingAnchor.constraint(equalTo: leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: trailingAnchor),
            grid.heightAnchor.constraint(equalToConstant: 44 * scale),
            empty.centerXAnchor.constraint(equalTo: grid.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: grid.centerYAnchor),
        ])
        show("")
    }
    required init?(coder: NSCoder) { fatalError() }

    /// 검색칸의 글이 바뀔 때마다
    func show(_ text: String) {
        field.configuration?.attributedTitle = AttributedString(text.isEmpty ? "이모지 검색" : text + "|", attributes: .init([.font: font]))
        field.configuration?.baseForegroundColor = text.isEmpty ? tint.withAlphaComponent(0.55) : tint
        results = EmojiNames.find(text)
        empty.text = !results.isEmpty ? "" : text.isEmpty ? "웃음, 고양이, ねこ, heart 처럼 쳐 보세요" : "찾은 이모지가 없어요"
        grid.reloadData()
        grid.setContentOffset(.zero, animated: false)
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { results.count }
    func collectionView(_ collectionView: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "emoji", for: path)
        let emoji = results[path.item]
        (cell as? EmojiCell)?.show(emoji.toned(EmojiStore.tone(of: emoji)), size: 31 * scale, tint: tint)
        return cell
    }
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt path: IndexPath) {
        collectionView.deselectItem(at: path, animated: false)
        let emoji = results[path.item]
        onPick(emoji.toned(EmojiStore.tone(of: emoji)))
    }
}
