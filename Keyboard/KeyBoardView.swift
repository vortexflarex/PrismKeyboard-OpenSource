import UIKit

struct KeySpec {
    enum Kind: Equatable { case letter, text, shift, backspace, symbols, letters, emoji, globe, space, enter, symbolPage }
    let value: String
    let kind: Kind
    var weight: CGFloat = 1
}

// The button fills its entire cell. Only its painted surface is inset, so the
// visible gaps belong to a single, predictable key instead of dropping taps.
private final class KeyButton: UIButton {
    let surface = UIView()
    var restingColor: UIColor = .clear
    var restingText: UIColor = .white
    var pressedColor: UIColor = .gray
    var pressedText: UIColor = .white
    override init(frame: CGRect) {
        super.init(frame: frame)
        surface.isUserInteractionEnabled = false
        insertSubview(surface, at: 0)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        surface.frame = bounds.insetBy(dx: 2, dy: 3)
        sendSubviewToBack(surface)
    }
    override var isHighlighted: Bool {
        didSet {
            surface.backgroundColor = isHighlighted ? pressedColor : restingColor
            setTitleColor(isHighlighted ? pressedText : restingText, for: .normal)
            tintColor = isHighlighted ? pressedText : restingText
        }
    }
}

final class KeyBoardView: UIView, UIGestureRecognizerDelegate {
    var hasActiveTouch: Bool { buttons.joined().contains { $0.isTracking } }
    weak var previewContainer: UIView?
    var onKey: ((KeySpec) -> Void)?
    var onSwipe: (([GesturePoint], [Character: GesturePoint]) -> Void)?
    var onCursorMove: ((Int) -> Void)?
    private var rows: [[KeySpec]] = []
    private var buttons: [[UIButton]] = []
    private var palette: KeyboardPalette!
    private var uppercased = false
    private var swipeEnabled = false
    private var path: [CGPoint] = []
    private var repeatTimer: Timer?
    private var repeatDelay: Timer?
    private var cursorSteps = 0
    private var swipeRecognizer: UIPanGestureRecognizer!
    private let trail = CAShapeLayer()
    private let preview = UILabel()
    private let options = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let optionHighlight = OptionHighlight()
    private var optionValues: [String] = []
    private var optionWidth: CGFloat = 0
    private var optionKind: KeySpec.Kind = .letter
    private var previewDismissal: DispatchWorkItem?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        swipeRecognizer = UIPanGestureRecognizer(target: self, action: #selector(swiped(_:)))
        swipeRecognizer.maximumNumberOfTouches = 1
        swipeRecognizer.delegate = self
        addGestureRecognizer(swipeRecognizer)
        trail.lineWidth = 3; trail.lineCap = .round; trail.fillColor = UIColor.clear.cgColor
        layer.addSublayer(trail)
        preview.font = .systemFont(ofSize: 39, weight: .medium)
        preview.textAlignment = .center
        preview.layer.cornerRadius = 10
        preview.layer.masksToBounds = true
        preview.isUserInteractionEnabled = false
        preview.isAccessibilityElement = true
        preview.accessibilityIdentifier = "prism.key-preview"
        preview.isHidden = true
        addSubview(preview)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(rows: [[KeySpec]], palette: KeyboardPalette, uppercase: Bool, swipe: Bool) {
        cancelRepeatingDelete(); hidePreview(); options.removeFromSuperview()
        self.rows = rows; self.palette = palette; self.uppercased = uppercase; self.swipeEnabled = swipe
        buttons.flatMap { $0 }.forEach { $0.removeFromSuperview() }
        buttons = rows.map { row in row.map { makeButton($0) } }
        trail.strokeColor = palette.accent.withAlphaComponent(0.7).cgColor
        bringSubviewToFront(preview)
        setNeedsLayout()
    }

    func updateCase(_ uppercase: Bool) {
        uppercased = uppercase
        for (rowIndex, row) in rows.enumerated() {
            for (index, key) in row.enumerated() where key.kind == .letter {
                buttons[rowIndex][index].setTitle(uppercase ? key.value.uppercased() : key.value, for: .normal)
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !rows.isEmpty, bounds.width > 0, bounds.height > 0, buttons.count == rows.count else { return }
        let weights = rows.enumerated().map { index, row -> CGFloat in
            if index == 0, rows.count == 5 { return 0.76 }
            return index == rows.count - 1 ? 1.06 : 1
        }
        let unitHeight = bounds.height / weights.reduce(0, +)
        var y: CGFloat = 0
        for (rowIndex, row) in rows.enumerated() {
            // All alphabet rows use the same key pitch and the familiar half-key home-row offset.
            let homeRow = row.count == 9 && row.allSatisfy { $0.kind == .letter }
            let indent = homeRow ? bounds.width / 20 : 0
            let totalWeight = row.reduce(CGFloat(0)) { $0 + $1.weight }
            let unit = (bounds.width - indent * 2) / max(1, totalWeight)
            var x = indent
            for (index, key) in row.enumerated() {
                let width = unit * key.weight
                buttons[rowIndex][index].frame = CGRect(x: x, y: y, width: width, height: unitHeight * weights[rowIndex])
                x += width
            }
            y += unitHeight * weights[rowIndex]
        }
        trail.frame = bounds
    }

    // Route the home-row edge space to its end key, without overlapping neighbours.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard bounds.contains(point), !isHidden, alpha > 0.01, isUserInteractionEnabled else { return nil }
        if let hit = super.hitTest(point, with: event), hit !== self { return hit }
        for row in buttons {
            if let first = row.first, let last = row.last, point.y >= first.frame.minY, point.y < first.frame.maxY {
                if point.x < first.frame.minX { return first }
                if point.x >= last.frame.maxX { return last }
            }
        }
        return self
    }

    private func makeButton(_ key: KeySpec) -> UIButton {
        let button = KeyButton(frame: .zero)
        button.isMultipleTouchEnabled = false
        button.titleLabel?.font = .systemFont(ofSize: key.kind == .letter ? 24 : (key.kind == .space ? 15 : 17))
        if key.kind == .emoji {
            button.setImage(UIImage(systemName: "face.smiling"), for: .normal)
            button.tintColor = palette.text
        } else {
            button.setTitle(key.kind == .letter && uppercased ? key.value.uppercased() : key.value, for: .normal)
        }
        button.setTitleColor(palette.text, for: .normal)
        button.restingColor = [.letter, .text, .space].contains(key.kind) ? palette.key : palette.secondaryKey
        button.restingText = palette.text
        button.pressedColor = palette.pressedKey
        button.pressedText = palette.pressedText
        button.surface.backgroundColor = button.restingColor
        button.surface.layer.cornerRadius = palette.glass ? 9 : 6
        button.surface.layer.borderWidth = palette.glass ? 0.6 : 0
        button.surface.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
        button.surface.layer.shadowColor = UIColor.black.cgColor
        button.surface.layer.shadowOpacity = 0.13
        button.surface.layer.shadowOffset = CGSize(width: 0, height: 1)
        button.surface.layer.shadowRadius = 0.5
        button.accessibilityLabel = accessibilityName(key)
        button.accessibilityIdentifier = "prism.key." + key.value
        if key.kind == .backspace {
            button.addAction(UIAction { [weak self] _ in
                self?.cancelRepeatingDelete()
                self?.onKey?(key)
                self?.repeatDelay = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
                    self?.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.075, repeats: true) { [weak self] _ in self?.onKey?(key) }
                }
            }, for: .touchDown)
            button.addAction(UIAction { [weak self] _ in self?.cancelRepeatingDelete() }, for: [.touchUpInside, .touchUpOutside, .touchCancel])
        } else {
            button.addAction(UIAction { [weak self] _ in self?.onKey?(key) }, for: .touchUpInside)
        }
        if key.kind == .letter || key.kind == .text {
            button.addAction(UIAction { [weak self, weak button] _ in
                guard let button else { return }; self?.showPreview(for: button)
            }, for: .touchDown)
            button.addAction(UIAction { [weak self] _ in self?.schedulePreviewDismissal() }, for: [.touchUpInside, .touchUpOutside, .touchCancel])
        }
        if key.kind == .letter {
            let press = UILongPressGestureRecognizer(target: self, action: #selector(heldLetter(_:)))
            press.minimumPressDuration = 0.5
            button.addGestureRecognizer(press)
        }
        if key.kind == .space {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(movedCursor(_:)))
            button.addGestureRecognizer(pan)
        }
        addSubview(button)
        return button
    }

    private func showPreview(for button: UIButton) {
        previewDismissal?.cancel()
        preview.text = button.title(for: .normal)
        preview.accessibilityLabel = preview.text
        preview.backgroundColor = palette.previewKey
        preview.textColor = palette.pressedText
        preview.layer.borderWidth = 0.5
        preview.layer.borderColor = palette.text.withAlphaComponent(0.3).cgColor
        let width = max(52, button.bounds.width + 16)
        // Use the extension's full view, including its toolbar/prediction space.
        // This gives even the number row room for a preview fully above the key.
        let container = previewContainer ?? self
        if preview.superview !== container { container.addSubview(preview) }
        let keyFrame = button.convert(button.bounds, to: container)
        preview.frame = KeyPreviewLayout.frame(key: keyFrame, bounds: container.bounds, width: width)
        preview.isHidden = false
        container.bringSubviewToFront(preview)
    }
    private func schedulePreviewDismissal() {
        previewDismissal?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.preview.isHidden = true }
        previewDismissal = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09, execute: work)
    }
    private func hidePreview() { previewDismissal?.cancel(); preview.isHidden = true }
    func cancelRepeatingDelete() { repeatDelay?.invalidate(); repeatTimer?.invalidate(); repeatDelay = nil; repeatTimer = nil }
    deinit { repeatDelay?.invalidate(); repeatTimer?.invalidate(); previewDismissal?.cancel(); preview.removeFromSuperview(); options.removeFromSuperview() }

    private func accessibilityName(_ key: KeySpec) -> String {
        switch key.kind {
        case .backspace: return "Delete"
        case .shift: return "Shift"
        case .symbols: return "Numbers and symbols"
        case .letters: return "Letters"
        case .emoji: return "Emoji"
        case .globe: return "Next keyboard"
        case .enter: return "Return"
        case .space: return "Space. Drag sideways to move the cursor."
        default: return key.value
        }
    }

    private static let accents = ["a": "àáâäæãåā", "e": "èéêëēėę", "i": "ìíîïīį", "o": "òóôöœõøō", "u": "ùúûüū", "c": "çćč", "n": "ñń", "s": "ßśš", "y": "ÿý", "z": "žźż", "l": "ł", "d": "ďđ", "r": "ř", "t": "ťþ", "g": "ğ", "h": "ħ"]
    @objc private func heldLetter(_ gesture: UILongPressGestureRecognizer) {
        guard let button = gesture.view as? UIButton, let letter = button.title(for: .normal) else { return }
        let alternatives = (Self.accents[letter.lowercased()] ?? "").map(String.init)
        let variants = letter == letter.uppercased() ? alternatives.map { $0.uppercased() } : alternatives
        handleOptions(gesture, values: [letter] + variants, kind: .letter)
    }

    func handleOptions(_ gesture: UILongPressGestureRecognizer, values: [String], kind: KeySpec.Kind = .text) {
        switch gesture.state {
        case .began:
            guard let anchor = gesture.view else { return }
            hidePreview()
            let container = previewContainer ?? self
            let rect = anchor.convert(anchor.bounds, to: container)
            let width = min(container.bounds.width - 8, CGFloat(values.count) * 42 + 8)
            guard width > 8 else { return }
            optionValues = values
            optionWidth = (width - 8) / CGFloat(values.count)
            optionKind = kind
            let x = max(4, min(rect.midX - optionWidth / 2 - 4, container.bounds.width - width - 4))
            let y = rect.minY >= 46 ? rect.minY - 46 : rect.maxY + 2
            options.frame = CGRect(x: x, y: y, width: width, height: 44)
            options.layer.cornerRadius = 14
            options.clipsToBounds = true
            options.isUserInteractionEnabled = false
            options.contentView.subviews.forEach { $0.removeFromSuperview() }
            options.contentView.addSubview(optionHighlight)
            for (index, value) in values.enumerated() {
                let label = UILabel(frame: CGRect(x: 4 + CGFloat(index) * optionWidth, y: 0, width: optionWidth, height: 44))
                label.text = value; label.textAlignment = .center
                label.textColor = palette.text
                label.font = .systemFont(ofSize: 22, weight: .medium)
                options.contentView.addSubview(label)
            }
            if kind == .letter { optionHighlight.move(to: optionFrame(0), color: palette.accent, animated: false) }
            else { optionHighlight.isHidden = true }
            container.addSubview(options)
        case .changed, .ended:
            guard options.superview != nil else { return }
            let point = gesture.location(in: options)
            let index = max(0, min(optionValues.count - 1, Int((point.x - 4) / optionWidth)))
            let reached = options.bounds.insetBy(dx: -8, dy: -6).contains(point)
            if gesture.state == .changed {
                if reached { optionHighlight.move(to: optionFrame(index), color: palette.accent) }
            } else {
                options.removeFromSuperview()
                if reached || optionKind == .letter {
                    onKey?(KeySpec(value: optionValues[reached ? index : 0], kind: optionKind))
                }
            }
        case .cancelled, .failed:
            options.removeFromSuperview()
        default: break
        }
    }
    private func optionFrame(_ index: Int) -> CGRect {
        CGRect(x: 4 + CGFloat(index) * optionWidth, y: 4, width: optionWidth, height: 36)
    }

    @objc private func movedCursor(_ gesture: UIPanGestureRecognizer) {
        if gesture.state == .began { cursorSteps = 0 }
        let steps = Int(gesture.translation(in: self).x / 12)
        let delta = steps - cursorSteps
        if delta != 0 { onCursorMove?(delta); cursorSteps = steps }
    }
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === swipeRecognizer else { return super.gestureRecognizerShouldBegin(gestureRecognizer) }
        guard swipeEnabled else { return false }
        let current = swipeRecognizer.location(in: self), translation = swipeRecognizer.translation(in: self)
        return letter(at: CGPoint(x: current.x - translation.x, y: current.y - translation.y)) != nil
    }
    private func letter(at point: CGPoint) -> String? {
        for (rowIndex, row) in rows.enumerated() {
            for (index, key) in row.enumerated() where key.kind == .letter {
                if buttons[rowIndex][index].frame.contains(point) { return key.value }
            }
        }
        return nil
    }
    @objc private func swiped(_ gesture: UIPanGestureRecognizer) {
        let point = gesture.location(in: self)
        if gesture.state == .began {
            hidePreview()
            let translation = gesture.translation(in: self)
            path = [CGPoint(x: point.x - translation.x, y: point.y - translation.y), point]
        } else if gesture.state == .changed, path.count < 300 { path.append(point) }
        if gesture.state == .ended {
            path.append(point)
            if let start = path.first, let letter = letter(at: start),
               (path.map({ hypot($0.x - start.x, $0.y - start.y) }).max() ?? 0) < max(32, bounds.width / 10) {
                // A drifting tap still inserts the original key, never a guessed swipe word.
                onKey?(KeySpec(value: letter, kind: .letter))
            } else {
                var centers: [Character: GesturePoint] = [:]
                for (rowIndex, row) in rows.enumerated() {
                    for (index, key) in row.enumerated() where key.kind == .letter {
                        if let letter = key.value.first {
                            let center = buttons[rowIndex][index].center
                            centers[letter] = GesturePoint(x: center.x / max(bounds.width, 1), y: center.y / max(bounds.width, 1))
                        }
                    }
                }
                onSwipe?(path.map { GesturePoint(x: $0.x / max(bounds.width, 1), y: $0.y / max(bounds.width, 1)) }, centers)
            }
        }
        if gesture.state == .ended || gesture.state == .cancelled || gesture.state == .failed { path = []; trail.path = nil }
        else {
            let drawing = UIBezierPath()
            if let first = path.first { drawing.move(to: first); for point in path.dropFirst() { drawing.addLine(to: point) } }
            trail.path = drawing.cgPath
        }
    }
}


final class OptionHighlight: UIView {
    func move(to rect: CGRect, color: UIColor, animated: Bool = true) {
        let animate = animated && !isHidden && !UIAccessibility.isReduceMotionEnabled
        isHidden = false
        isUserInteractionEnabled = false
        backgroundColor = color.withAlphaComponent(0.32)
        layer.cornerRadius = 10
        layer.borderWidth = 1
        layer.borderColor = color.withAlphaComponent(0.68).cgColor
        if animate {
            UIView.animate(withDuration: 0.16, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) { self.frame = rect }
        } else { frame = rect }
    }
}
