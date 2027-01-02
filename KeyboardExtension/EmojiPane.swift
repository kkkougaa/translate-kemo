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

/// 자주 쓴 이모지와 이모지마다 고른 피부색. 키보드 안에만 둔다
enum EmojiStore {
    private static let usesKey = "emoji.uses", tonesKey = "emoji.tones"
    static var defaults = UserDefaults.standard
    static let limit = 32

    /// 많이, 최근에 쓴 순서
    static var frequent: [String] {
        let uses = defaults.dictionary(forKey: usesKey) as? [String: Double] ?? [:]
        return uses.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(limit).map(\.key)
    }

    /// 쓸 때마다 전에 쓴 것들은 조금씩 잊는다
    static func note(_ emoji: String) {
        var uses = (defaults.dictionary(forKey: usesKey) as? [String: Double] ?? [:]).mapValues { $0 * 0.95 }
        uses[emoji, default: 0] += 1
        if uses.count > limit * 2 {
            uses = Dictionary(uniqueKeysWithValues: uses.sorted { $0.value > $1.value }.prefix(limit).map { ($0.key, $0.value) })
        }
        defaults.set(uses, forKey: usesKey)
    }

    static func tone(of emoji: Emoji) -> Int { (defaults.dictionary(forKey: tonesKey) as? [String: Int])?[emoji.text] ?? 0 }
    static func setTone(_ tone: Int, of emoji: Emoji) {
        var tones = defaults.dictionary(forKey: tonesKey) as? [String: Int] ?? [:]
        tones[emoji.text] = tone
        defaults.set(tones, forKey: tonesKey)
    }
}

/// 키 자리에 뜨는 이모지 판: 위는 종류, 가운데는 옆으로 넘기는 이모지, 아래는 글자로·스페이스·지우기·엔터
final class EmojiPane: UIView, UICollectionViewDataSource, UICollectionViewDelegate {
    private let sections: [(name: String, icon: String, emojis: [Emoji])]
    private let scale: CGFloat, tint: UIColor
    private let onPick: (String) -> Void
    private var tabs: [UIButton] = []
    private var current = -1
    private var tonePicker: UIView?
    private let grid: UICollectionView
    private let layout: UICollectionViewFlowLayout
    private static let rows: CGFloat = 4

    init(scale: CGFloat, margin: CGFloat, barHeight: CGFloat, bottomHeight: CGFloat, gap: CGFloat, tint: UIColor, bottom: UIView,
         onPick: @escaping (String) -> Void) {
        let recent = EmojiStore.frequent.map { Emoji(text: $0, tones: false) }
        sections = (recent.isEmpty ? [] : [("자주 쓴 이모지", "clock", recent)]) + Emoji.groups
        (self.scale, self.tint, self.onPick) = (scale, tint, onPick)
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
        self.layout = layout
        super.init(frame: .zero)

        tabs = sections.indices.map { i in
            var config = UIButton.Configuration.plain()
            config.contentInsets = .zero
            config.image = UIImage(systemName: sections[i].icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15 * scale, weight: .medium))
            config.baseForegroundColor = tint
            let tab = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.show(section: i) })
            tab.accessibilityLabel = sections[i].name
            return tab
        }
        let bar = UIStackView(arrangedSubviews: tabs)
        bar.distribution = .fillEqually

        grid.backgroundColor = .clear
        grid.showsHorizontalScrollIndicator = false
        grid.dataSource = self
        grid.delegate = self
        grid.register(Cell.self, forCellWithReuseIdentifier: "emoji")
        if #available(iOS 26, *) { // 막대 옆 가장자리를 흐리게 만드는 것 끄기
            for edge in [grid.topEdgeEffect, grid.bottomEdgeEffect, grid.leftEdgeEffect, grid.rightEdgeEffect] { edge.isHidden = true }
        }
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.minimumPressDuration = 0.35
        grid.addGestureRecognizer(hold)

        for v in [bar, grid, bottom] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: topAnchor),
            bar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: margin + 10 * scale), // 둥근 모서리에 안 걸리게
            bar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -margin - 10 * scale),
            bar.heightAnchor.constraint(equalToConstant: barHeight),
            grid.topAnchor.constraint(equalTo: bar.bottomAnchor),
            grid.leadingAnchor.constraint(equalTo: leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: trailingAnchor),
            grid.bottomAnchor.constraint(equalTo: bottom.topAnchor, constant: -gap),
            bottom.leadingAnchor.constraint(equalTo: leadingAnchor, constant: margin),
            bottom.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -margin),
            bottom.bottomAnchor.constraint(equalTo: bottomAnchor),
            bottom.heightAnchor.constraint(equalToConstant: bottomHeight),
        ])
        layout.sectionInset = UIEdgeInsets(top: 0, left: margin, bottom: 0, right: margin)
        mark(0)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        // 화면 폭에 여덟 칸 반: 잘린 칸이 보여야 옆으로 넘길 수 있는 줄 안다
        let size = CGSize(width: floor(grid.bounds.width / 8.5), height: floor(grid.bounds.height / Self.rows))
        if size.width > 0, size.height > 0, layout.itemSize != size {
            layout.itemSize = size
            layout.invalidateLayout()
        }
    }

    // MARK: 종류

    private func show(section: Int) {
        closeTones()
        mark(section)
        guard let first = layout.layoutAttributesForItem(at: IndexPath(item: 0, section: section)) else { return }
        let end = max(layout.collectionViewContentSize.width - grid.bounds.width, 0)
        grid.setContentOffset(CGPoint(x: min(max(first.frame.minX - layout.sectionInset.left, 0), end), y: 0), animated: false)
        mark(section)
    }

    private func mark(_ section: Int) {
        guard section != current else { return }
        current = section
        for (i, tab) in tabs.enumerated() {
            tab.alpha = i == section ? 1 : 0.4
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
        (cell as? Cell)?.show(emoji.toned(EmojiStore.tone(of: emoji)), size: 29 * scale, tint: tint)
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
            let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
                guard let self else { return }
                EmojiStore.setTone(tone, of: emoji)
                closeTones()
                grid.reloadItems(at: [path])
                onPick(emoji.toned(tone))
            })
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

    private final class Cell: UICollectionViewCell {
        private let label = UILabel()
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
        private var pressed = UIColor.clear
        override var isHighlighted: Bool { didSet { contentView.backgroundColor = isHighlighted ? pressed : .clear } }
    }
}
