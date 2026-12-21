import UIKit

private let emojiGroups = [
    ("Recent", "clock"), ("Smileys & Emotion", "face.smiling"), ("People & Body", "hand.wave"),
    ("Animals & Nature", "leaf"), ("Food & Drink", "fork.knife"), ("Travel & Places", "airplane"),
    ("Activities", "sportscourt"), ("Objects", "lightbulb"), ("Symbols", "number"), ("Flags", "flag")
]

// Only make attributes for the columns that intersect the viewport. Even long
// searches and the Flags section have the same small set of reusable views.
private final class EmojiGridLayout: UICollectionViewLayout {
    var recentFirst = true
    private(set) var starts: [CGFloat] = []
    private(set) var rows = 1
    private var counts: [Int] = []
    private var width: CGFloat = 44
    private var height: CGFloat = 40
    private var length: CGFloat = 0

    override func prepare() {
        super.prepare()
        guard let grid = collectionView, grid.bounds.width > 0, grid.bounds.height > 0 else { return }
        rows = EmojiCatalog.rows
        let visibleColumns = max(1, Int(grid.bounds.width / 42))
        width = floor(grid.bounds.width / CGFloat(visibleColumns))
        height = floor(grid.bounds.height / CGFloat(rows))
        starts = []; counts = []; length = 0
        for section in 0..<grid.numberOfSections {
            let count = grid.numberOfItems(inSection: section)
            starts.append(length); counts.append(count)
            guard count > 0 else { continue }
            let columns = recentFirst && section == 0 ? EmojiCatalog.recentColumns : (count + rows - 1) / rows
            length += CGFloat(columns) * width + 8
        }
    }

    override var collectionViewContentSize: CGSize {
        CGSize(width: max(0, length - 8), height: collectionView?.bounds.height ?? 0)
    }
    override func shouldInvalidateLayout(forBoundsChange bounds: CGRect) -> Bool {
        collectionView?.bounds.size != bounds.size
    }
    override func layoutAttributesForItem(at path: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard starts.indices.contains(path.section), path.item < counts[path.section] else { return nil }
        let recent = recentFirst && path.section == 0
        let column = recent ? path.item % EmojiCatalog.recentColumns : path.item / rows
        let row = recent ? path.item / EmojiCatalog.recentColumns : path.item % rows
        let result = UICollectionViewLayoutAttributes(forCellWith: path)
        result.frame = CGRect(x: starts[path.section] + CGFloat(column) * width, y: CGFloat(row) * height,
                              width: width, height: height)
        return result
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        var result: [UICollectionViewLayoutAttributes] = []
        for section in starts.indices where counts[section] > 0 {
            let recent = recentFirst && section == 0
            let columns = recent ? EmojiCatalog.recentColumns : (counts[section] + rows - 1) / rows
            let first = max(0, Int(floor((rect.minX - starts[section]) / width)))
            let last = min(columns - 1, Int(floor((rect.maxX - starts[section]) / width)))
            guard first <= last else { continue }
            for column in first...last {
                for row in 0..<rows {
                    let item = recent ? row * EmojiCatalog.recentColumns + column : column * rows + row
                    if let attr = layoutAttributesForItem(at: IndexPath(item: item, section: section)) {
                        result.append(attr)
                    }
                }
            }
        }
        return result
    }
}

private final class ToneCorner: UIView {
    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let w = rect.width, h = rect.height
        let shape = UIBezierPath()
        shape.move(to: .zero)
        shape.addLine(to: CGPoint(x: w, y: 0))
        shape.addLine(to: CGPoint(x: w, y: h))
        shape.addLine(to: CGPoint(x: w - 1.5, y: 1.5))
        shape.close()
        shape.addClip()
        let colors = [tintColor.withAlphaComponent(0.4).cgColor, tintColor.withAlphaComponent(1).cgColor] as CFArray
        if let fade = CGGradient(colorsSpace: nil, colors: colors, locations: [0, 1]) {
            context.drawLinearGradient(fade, start: CGPoint(x: w/2, y: h/2), end: CGPoint(x: w,y: 0), options: [.drawsBeforeStartLocation,.drawsAfterEndLocation])
        }
    }
    override func tintColorDidChange() { super.tintColorDidChange(); setNeedsDisplay() }
}

private final class EmojiCell: UICollectionViewCell {
    let glyph = UILabel()
    let toneMark = ToneCorner()
    override init(frame: CGRect) {
        super.init(frame: frame)
        glyph.textAlignment = .center
        glyph.font = .systemFont(ofSize: 28)
        glyph.adjustsFontSizeToFitWidth = true
        glyph.minimumScaleFactor = 0.65
        contentView.addSubview(glyph); contentView.addSubview(toneMark)
        toneMark.backgroundColor = .clear; toneMark.isOpaque = false
        isAccessibilityElement = true; accessibilityTraits = .button
        contentView.layer.cornerRadius = 9
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        glyph.frame = contentView.bounds.insetBy(dx: 2, dy: 1)
        toneMark.frame = CGRect(x: bounds.maxX - 12, y: 2, width: 10, height: 10)
    }
    override var isHighlighted: Bool {
        didSet { contentView.backgroundColor = isHighlighted ? tintColor.withAlphaComponent(0.22) : .clear }
    }
}

final class EmojiBrowser: UIView, UICollectionViewDataSource, UICollectionViewDelegate {
    private let layout = EmojiGridLayout()
    private lazy var grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private let categories = UIStackView()
    private let root = UIStackView()
    private let searchButton = UIButton(type: .system)
    private let clearButton = UIButton(type: .system)
    private let tones = UIStackView()
    private let empty = UILabel()
    private let search: () -> Void
    private let insert: (String) -> Void
    private var query: String
    private var recent: [String]
    private var sections: [[EmojiEntry]] = []
    private var palette: KeyboardPalette
    private let backspace = UIButton(type: .system)
    private var repeatTimer: Timer?
    var onDelete: (() -> Void)?
    private let toneHighlight = OptionHighlight()
    private var toneButtons: [UIButton] = []
    private var request = UUID()
    private var selectedGroup = -1
    private var displayedWidth: CGFloat = 0
    private static let catalogQueue = DispatchQueue(label: "org.prismkeyboard.emoji", qos: .userInitiated)

    init(query: String, recent: [String], palette: KeyboardPalette, search: @escaping () -> Void, insert: @escaping (String) -> Void) {
        self.query = query; self.recent = recent; self.palette = palette
        self.search = search; self.insert = insert
        super.init(frame: .zero)
        root.axis = .vertical; root.spacing = 3; root.translatesAutoresizingMaskIntoConstraints = false
        addSubview(root)
        NSLayoutConstraint.activate([root.topAnchor.constraint(equalTo: topAnchor), root.bottomAnchor.constraint(equalTo: bottomAnchor),
                                     root.leadingAnchor.constraint(equalTo: leadingAnchor), root.trailingAnchor.constraint(equalTo: trailingAnchor)])
        let searchRow = UIStackView(arrangedSubviews: [searchButton, clearButton])
        searchRow.layer.cornerRadius = 10; searchRow.backgroundColor = palette.key
        searchButton.contentHorizontalAlignment = .leading
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: "magnifyingglass"); config.imagePadding = 8
        config.title = query.isEmpty ? "Search emoji" : query
        config.contentInsets = NSDirectionalEdgeInsets(top: 1, leading: 10, bottom: 1, trailing: 5)
        searchButton.configuration = config; searchButton.tintColor = palette.text
        searchButton.accessibilityIdentifier = "prism.emoji.search"
        searchButton.addAction(UIAction { [weak self] _ in self?.search() }, for: .touchUpInside)
        clearButton.tintColor = palette.text; clearButton.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        clearButton.accessibilityLabel = "Clear emoji search"
        clearButton.isHidden = query.isEmpty
        clearButton.addAction(UIAction { [weak self] _ in self?.onClearSearch?() }, for: .touchUpInside)
        root.addArrangedSubview(searchRow); searchRow.heightAnchor.constraint(equalToConstant: 32).isActive = true
        grid.accessibilityIdentifier = "prism.emoji.grid"
        grid.backgroundColor = .clear; grid.dataSource = self; grid.delegate = self
        grid.alwaysBounceHorizontal = true; grid.showsHorizontalScrollIndicator = false
        grid.contentInsetAdjustmentBehavior = .never
        grid.register(EmojiCell.self, forCellWithReuseIdentifier: "emoji")
        grid.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(hold(_:))))
        empty.textAlignment = .center; empty.textColor = palette.text
        empty.font = .systemFont(ofSize: 14); empty.text = "No matching emoji"
        tones.axis = .horizontal; tones.spacing = 4; tones.isHidden = true
        root.addArrangedSubview(grid)
        addSubview(tones)
        tones.backgroundColor = palette.key
        tones.layer.cornerRadius = 12
        tones.layer.shadowOpacity = 0.3
        tones.layer.shadowRadius = 4
        tones.layer.shadowOffset = CGSize(width: 0, height: 2)
        tones.isLayoutMarginsRelativeArrangement = true
        tones.layoutMargins = UIEdgeInsets(top: 2, left: 4, bottom: 2, right: 4)
        categories.distribution = .fillEqually; categories.spacing = 2
        for (i, group) in emojiGroups.enumerated() {
            let button = UIButton(type: .system)
            button.setImage(UIImage(systemName: group.1), for: .normal)
            button.setPreferredSymbolConfiguration(UIImage.SymbolConfiguration(pointSize: 15, weight: .medium), forImageIn: .normal)
            button.accessibilityLabel = group.0; button.accessibilityIdentifier = "prism.emoji.category." + String(i)
            button.layer.cornerRadius = 9
            button.addAction(UIAction { [weak self] _ in self?.jump(to: i) }, for: .touchUpInside)
            categories.addArrangedSubview(button)
        }
        backspace.setImage(UIImage(systemName: "delete.left"), for: .normal)
        backspace.accessibilityLabel = "Delete backward"
        backspace.accessibilityIdentifier = "prism.emoji.backspace"
        backspace.addAction(UIAction { [weak self] _ in self?.onDelete?() }, for: .touchUpInside)
        backspace.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(repeatDelete(_:))))
        let footer = UIStackView(arrangedSubviews: [categories, backspace])
        footer.spacing = 3
        backspace.widthAnchor.constraint(equalToConstant: 38).isActive = true
        root.addArrangedSubview(footer); footer.heightAnchor.constraint(equalToConstant: 34).isActive = true
        categories.isHidden = !query.isEmpty
        applyPalette(palette); loadCatalog()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    var onClearSearch: (() -> Void)?

    func applyPalette(_ newPalette: KeyboardPalette) {
        palette = newPalette; tintColor = palette.accent
        searchButton.superview?.backgroundColor = palette.key; searchButton.tintColor = palette.text; clearButton.tintColor = palette.text
        empty.textColor = palette.text; selectedGroup = -1; showActiveCategory()
        for case let cell as EmojiCell in grid.visibleCells { cell.toneMark.tintColor = palette.accent }
    }

    private func loadCatalog() {
        let token = UUID(); request = token
        let term = query
        Self.catalogQueue.async { [weak self] in
            let groups = term.isEmpty ? emojiGroups.dropFirst().map { EmojiCatalog.sections[$0.0] ?? [] } : [EmojiCatalog.matching(term)]
            DispatchQueue.main.async { [weak self] in
                guard let self, self.request == token else { return }
                self.layout.recentFirst = term.isEmpty
                self.sections = term.isEmpty ? [self.recentEntries()] + groups : groups
                self.grid.backgroundView = (!term.isEmpty && groups.first?.isEmpty == true) ? self.empty : nil
                self.grid.reloadData(); self.grid.layoutIfNeeded(); self.showActiveCategory()
            }
        }
    }
    private func recentEntries() -> [EmojiEntry] {
        EmojiCatalog.visibleRecents(recent)
    }
    // Keep the currently browsed category in place as the recent section grows.
    func updateRecent(_ values: [String]) {
        guard recent != values else { return }
        recent = values
        categories.arrangedSubviews.first?.isUserInteractionEnabled = !values.isEmpty
        (categories.arrangedSubviews.first as? UIButton)?.isEnabled = !values.isEmpty
        // Publish the new order on an explicit visit to Recent or next time the
        // picker opens. Reordering live changes the meaning of a repeated tap.
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        if grid.bounds.width != displayedWidth { displayedWidth = grid.bounds.width; showActiveCategory() }
    }
    func numberOfSections(in collectionView: UICollectionView) -> Int { sections.count }
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { sections[section].count }
    func collectionView(_ collectionView: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "emoji", for: path) as! EmojiCell
        let item = sections[path.section][path.item]
        cell.glyph.text = item.symbol; cell.tintColor = palette.accent
        cell.toneMark.tintColor = palette.accent
        let variants = EmojiCatalog.hasVariants(item.symbol)
        cell.toneMark.isHidden = !variants
        cell.accessibilityLabel = item.keywords
        cell.accessibilityIdentifier = "prism.emoji." + (query.isEmpty && path.section == 0 ? "recent." : "item.") + item.symbol
        cell.accessibilityHint = variants ? "Touch and hold for skin tones" : nil
        cell.accessibilityCustomActions = variants ? [UIAccessibilityCustomAction(name: "Show skin tones") { [weak self] _ in
            guard let self, let anchor = self.grid.cellForItem(at: path) else { return false }; self.showTones(item.symbol, at: anchor); return true
        }] : nil
        return cell
    }
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt path: IndexPath) {
        let symbol = sections[path.section][path.item].symbol
        collectionView.deselectItem(at: path, animated: false)
        if !tones.isHidden { dismissTones(); return }; insert(symbol)
    }
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { dismissTones() }
    func scrollViewDidScroll(_ scrollView: UIScrollView) { showActiveCategory() }
    private func showActiveCategory() {
        guard query.isEmpty else { return }
        let leading = grid.contentOffset.x + 3
        let active = (layout.starts.indices.last { layout.starts[$0] <= leading && sections.indices.contains($0) && !sections[$0].isEmpty }) ?? (recent.isEmpty ? 1 : 0)
        guard selectedGroup != active else { return }
        selectedGroup = active
        for (index, view) in categories.arrangedSubviews.enumerated() {
            guard let button = view as? UIButton else { continue }
            button.isEnabled = index != 0 || !recent.isEmpty
            button.tintColor = index == active ? palette.accent : palette.text.withAlphaComponent(0.72)
            button.backgroundColor = index == active ? palette.key : .clear
            button.accessibilityTraits = index == active ? [.button, .selected] : .button
        }
    }
    private func jump(to index: Int) {
        if index == 0, query.isEmpty, !sections.isEmpty {
            sections[0] = recentEntries()
            grid.reloadData(); grid.layoutIfNeeded()
        }
        guard sections.indices.contains(index), !sections[index].isEmpty, layout.starts.indices.contains(index) else { return }
        dismissTones()
        let x = min(layout.starts[index], max(0, grid.contentSize.width - grid.bounds.width))
        grid.setContentOffset(CGPoint(x: x, y: 0), animated: !UIAccessibility.isReduceMotionEnabled)
    }
    @objc private func hold(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:
            guard let path = grid.indexPathForItem(at: gesture.location(in: grid)),
                  let anchor = grid.cellForItem(at: path) else { return }
            showTones(sections[path.section][path.item].symbol, at: anchor)
        case .changed, .ended:
            guard !tones.isHidden else { return }
            for button in toneButtons {
                let inside = button.bounds.contains(gesture.location(in: button)) && tones.bounds.contains(gesture.location(in: tones))
                if inside, let strip = button.superview {
                    toneHighlight.move(to: button.frame.insetBy(dx: 2, dy: 2), color: palette.accent)
                    strip.sendSubviewToBack(toneHighlight)
                }
                if inside && gesture.state == .ended { button.sendActions(for: .touchUpInside); break }
            }
        case .cancelled: dismissTones()
        default: break
        }
    }
    @objc private func repeatDelete(_ gesture: UILongPressGestureRecognizer) {
        repeatTimer?.invalidate(); repeatTimer = nil
        if gesture.state == .began || gesture.state == .changed {
            if gesture.state == .began { onDelete?() }
            repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.11, repeats: true) { [weak self] _ in self?.onDelete?() }
        }
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { repeatTimer?.invalidate(); repeatTimer = nil; dismissTones() }
    }
    private func showTones(_ symbol: String, at anchor: UIView) {
        let variants = EmojiCatalog.skinVariants(for: symbol)
        guard !variants.isEmpty else { return }
        dismissTones()
        let scroll = UIScrollView(); scroll.showsHorizontalScrollIndicator = false
        let strip = UIStackView(); strip.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(strip)
        NSLayoutConstraint.activate([strip.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            strip.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor), strip.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor), strip.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)])
        for value in variants {
            let button = UIButton(type: .system); button.setTitle(value, for: .normal); button.titleLabel?.font = .systemFont(ofSize: 25)
            button.accessibilityLabel = EmojiCatalog.bySymbol[value]?.keywords ?? value
            button.accessibilityIdentifier = "prism.emoji.tone." + value
            button.widthAnchor.constraint(equalToConstant: 43).isActive = true
            button.addAction(UIAction { [weak self] _ in self?.dismissTones(); self?.insert(value) }, for: .touchUpInside)
            toneButtons.append(button); strip.addArrangedSubview(button)
        }
        toneHighlight.isHidden = true
        strip.addSubview(toneHighlight)
        strip.sendSubviewToBack(toneHighlight)
        tones.addArrangedSubview(scroll)
        let location = anchor.convert(anchor.bounds, to: self)
        let w = min(bounds.width - 8, CGFloat(variants.count) * 43 + 8)
        let h: CGFloat = 44
        let x = max(4, min(bounds.width - w - 4, location.midX - w / 2))
        let y = location.minY >= h + 3 ? location.minY - h - 3 : location.maxY + 3
        tones.frame = CGRect(x: x, y: min(y, bounds.height - h), width: w, height: h)
        bringSubviewToFront(tones)
        tones.isHidden = false
        UIAccessibility.post(notification: .layoutChanged, argument: strip.arrangedSubviews.first)
    }
    private func dismissTones() {
        tones.isHidden = true; toneButtons.removeAll(); toneHighlight.removeFromSuperview()
        for view in tones.arrangedSubviews { tones.removeArrangedSubview(view); view.removeFromSuperview() }
    }
}
