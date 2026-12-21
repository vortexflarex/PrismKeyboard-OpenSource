import UIKit
import SwiftUI
import UniformTypeIdentifiers
import AudioToolbox
import ImageIO

private final class SuggestionButton: UIButton {
    var offeredWord = ""
    private var pressedWord: String?
    var choose: ((String) -> Void)?
    override init(frame: CGRect) {
        super.init(frame: frame)
        addTarget(self, action: #selector(startPress), for: .touchDown)
        addTarget(self, action: #selector(commitPress), for: .touchUpInside)
        addTarget(self, action: #selector(cancelPress), for: [.touchCancel, .touchUpOutside])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func startPress() { pressedWord = offeredWord }
    @objc private func commitPress() { let word = pressedWord ?? offeredWord; pressedWord = nil; choose?(word) }
    @objc private func cancelPress() { pressedWord = nil }
    func offer(_ word: String) {
        guard !isTracking else { return }
        offeredWord = word; setTitle(word, for: .normal)
        accessibilityLabel = word
    }
}

final class KeyboardViewController: UIInputViewController {
    private enum Panel { case letters, emoji, media, clips, settings }
    private enum Shift { case off, once, locked }
    private struct UndoCorrection {
        let original: String
        let replacement: String
        let suffix: String
        let document: UUID
    }
    private lazy var store = SharedStore()
    private var state = KeyboardState()
    private lazy var engine = PredictionEngine()
    private lazy var checker = UITextChecker()
    private var panel = Panel.letters
    private var shift = Shift.off
    private var symbols = 0
    private var lastShiftTap = Date.distantPast
    private var root = UIStackView()
    private let glassBackground = UIView()
    private let glassSheen = CAGradientLayer()
    private var toolbar = UIStackView()
    private var predictionBar = UIStackView()
    private var content = UIView()
    private var emojiBrowser: EmojiBrowser?
    private var board: KeyBoardView?
    private var heightConstraint: NSLayoutConstraint?
    private var hosting: UIHostingController<AnyView>?
    private var undoCorrection: UndoCorrection?
    private var suggestionWords: [String] = []
    private var query = ""
    private var searching = false
    private var mediaStickers = false
    private var suggestionToken = UUID()
    private var suggestionWork: DispatchWorkItem?
    private let suggestionQueue = DispatchQueue(label: "org.prismkeyboard.suggestions", qos: .userInitiated)
    private var lastSwipe: (word: String, document: UUID)?
    private var swipeAlternatives: [String] = []
    private let storageQueue = DispatchQueue(label: "org.prismkeyboard.storage", qos: .userInitiated)
    private struct StateEdit {
        let sequence: Int
        let apply: (inout KeyboardState) -> Void
    }
    private var pendingEdits: [StateEdit] = []
    private var lastEdit = 0
    private var submittedEdit = 0
    private var saveWork: DispatchWorkItem?
    private var mediaTask: Task<Void, Never>?
    private var toastText: String?
    private var supplementary: [String: String] = [:]
    private var lastDocument: UUID?
    private let feedback = UISelectionFeedbackGenerator()
    private var startupToken = UUID()
    private var keyboardVisible = false
    private var didRequestLexicon = false
    private var refreshingSuggestions = false
    private var syncTimer: Timer?
    private var syncReading = false
    private var observedKey: String?
    private var storageRevision = ""

    private func refreshSharedData(force: Bool = false, migrate: Bool = false) {
        guard keyboardVisible, force || !syncReading else { return }
        syncReading = true
        let token = startupToken, previousRevision = storageRevision, through = submittedEdit
        let previousKey = observedKey
        let writable = hasFullAccess
        storageQueue.async { [weak self] in
            let reader = SharedStore()
            reader.canWrite = writable
            if writable { SharedStore.answerSharingCheck() }
            var migrationError: String?
            if migrate { do { try reader.migrateLocalDataIfNeeded() } catch { migrationError = error.localizedDescription } }
            let revision = reader.revision
            let key = reader.apiKey
            let loaded = (force || revision != previousRevision || key != previousKey) ? reader.load() : nil
            let error = reader.lastError ?? migrationError
            DispatchQueue.main.async { [weak self] in
                guard let self, self.keyboardVisible, self.startupToken == token else { return }
                self.syncReading = false
                guard var snapshot = loaded, self.board?.hasActiveTouch != true else { return }
                for edit in self.pendingEdits where edit.sequence > through { edit.apply(&snapshot) }
                let old = self.state
                let keyChanged = self.observedKey != key
                self.observedKey = key
                let requested = self.storageRevision.components(separatedBy: "|").dropFirst().first != revision.components(separatedBy: "|").dropFirst().first
                self.state = snapshot
                self.storageRevision = revision
                if self.panel == .emoji, !self.searching {
                    self.emojiBrowser?.updateRecent(snapshot.recentEmoji)
                    if old.settings != snapshot.settings { self.rebuild() }
                } else if requested || old.settings != snapshot.settings ||
                          (self.panel == .clips && old.clips != snapshot.clips) ||
                          (self.panel == .media && (keyChanged || old.stickers != snapshot.stickers || old.recentMedia != snapshot.recentMedia)) ||
                          (self.panel == .settings && keyChanged) {
                    self.rebuild()
                } else if self.panel == .letters { self.refreshSuggestions() }
                if let error { self.toast(error) }
            }
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        primaryLanguage = "en-US"
        // Let iOS provide its own dictation key when supported.
        hasDictationKey = false
        createRoot()
        rebuild()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        keyboardVisible = true
        lastDocument = textDocumentProxy.documentIdentifier
        updateAutoShift()
        refreshSuggestions()
        startupToken = UUID()
        syncTimer?.invalidate()
        syncTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refreshSharedData() }
        refreshSharedData(force: true, migrate: true)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        glassSheen.frame = glassBackground.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        keyboardVisible = false
        syncTimer?.invalidate(); syncTimer = nil
        startupToken = UUID()
        board?.cancelRepeatingDelete()
        saveWork?.cancel(); suggestionWork?.cancel(); suggestionToken = UUID(); flushLearning(); mediaTask?.cancel()
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        mediaTask?.cancel()
        suggestionWork?.cancel()

    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        let document = textDocumentProxy.documentIdentifier
        if lastDocument != document {
            undoCorrection = nil; lastSwipe = nil; swipeAlternatives = []
            lastDocument = document; updateAutoShift()
        }
        if let undo = undoCorrection, !canUndo(undo) { undoCorrection = nil }
        if let last = lastSwipe, last.document != document || !(textDocumentProxy.documentContextBeforeInput?.hasSuffix(last.word + " ") ?? false) {
            lastSwipe = nil; swipeAlternatives = []
        }
        refreshSuggestions()
    }

    private var palette: KeyboardPalette { KeyboardPalette(state.settings) }
    private var context: String { textDocumentProxy.documentContextBeforeInput ?? "" }
    private lazy var language = UITextChecker.availableLanguages.contains("en_US") ? "en_US" : "en"
    private var correctionAllowed: Bool {
        guard textDocumentProxy.autocorrectionType != .no, textDocumentProxy.selectedText == nil else { return false }
        if let type = textDocumentProxy.keyboardType, [.emailAddress, .URL, .numberPad, .phonePad, .decimalPad, .asciiCapableNumberPad].contains(type) { return false }
        let token = context.split(whereSeparator: { $0.isWhitespace }).last.map(String.init) ?? ""
        return !token.contains("@") && !token.contains("://") && !token.contains("/") && !token.contains(where: { $0.isNumber })
    }

    private func createRoot() {
        glassBackground.isUserInteractionEnabled = false
        glassBackground.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(glassBackground)
        glassSheen.colors = [UIColor.white.withAlphaComponent(0.09).cgColor, UIColor.clear.cgColor]
        glassSheen.startPoint = CGPoint(x: 0, y: 0)
        glassSheen.endPoint = CGPoint(x: 1, y: 1)
        glassBackground.layer.addSublayer(glassSheen)
        NSLayoutConstraint.activate([glassBackground.topAnchor.constraint(equalTo: view.topAnchor), glassBackground.bottomAnchor.constraint(equalTo: view.bottomAnchor), glassBackground.leadingAnchor.constraint(equalTo: view.leadingAnchor), glassBackground.trailingAnchor.constraint(equalTo: view.trailingAnchor)])
        root.axis = .vertical; root.spacing = 5
        root.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
            root.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 5),
            root.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -5),
            root.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -5)
        ])
        toolbar.axis = .horizontal; toolbar.distribution = .fillEqually; toolbar.spacing = 3
        toolbar.heightAnchor.constraint(equalToConstant: 31).isActive = true
        predictionBar.axis = .horizontal; predictionBar.distribution = .fillEqually; predictionBar.spacing = 3
        let predictionHeight = predictionBar.heightAnchor.constraint(equalToConstant: 30)
        predictionHeight.priority = UILayoutPriority(999); predictionHeight.isActive = true
        root.addArrangedSubview(toolbar); root.addArrangedSubview(predictionBar); root.addArrangedSubview(content)
        content.setContentHuggingPriority(.defaultLow, for: .vertical)
        heightConstraint = view.heightAnchor.constraint(equalToConstant: max(state.settings.keyboardHeight, state.settings.numberRow ? 310 : 270))
        heightConstraint?.priority = UILayoutPriority(999)
        heightConstraint?.isActive = true
    }

    private func rebuild() {
        guard isViewLoaded else { return }
        heightConstraint?.constant = max(state.settings.keyboardHeight, state.settings.numberRow ? 310 : 270)
        view.backgroundColor = palette.background
        glassBackground.isHidden = !palette.glass
        toolbar.arrangedSubviews.forEach { toolbar.removeArrangedSubview($0); $0.removeFromSuperview() }
        addTool("keyboard", "Letters", selected: panel == .letters) { [weak self] in self?.selectPanel(.letters) }
        addTool("face.smiling", "Emoji", selected: panel == .emoji) { [weak self] in self?.selectPanel(.emoji) }
        addTool("GIF", "GIFs and stickers", selected: panel == .media) { [weak self] in self?.selectPanel(.media) }
        addTool("doc.on.clipboard", "Saved clipboard", selected: panel == .clips) { [weak self] in self?.selectPanel(.clips) }
        addTool("gearshape", "Keyboard settings", selected: panel == .settings) { [weak self] in self?.selectPanel(.settings) }
        if panel == .letters || searching {
            let toggle = addTool("number", "Toggle symbols", selected: symbols != 0) { [weak self] in
                guard let self else { return }
                self.symbols = self.symbols == 0 ? 1 : 0
                self.rebuild()
            }
            toggle.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(heldSymbols(_:))))
        }
        addTool("chevron.down", "Hide keyboard") { [weak self] in self?.dismissKeyboard() }
        board?.cancelRepeatingDelete(); board?.removeFromSuperview(); board = nil
        if let hosting { hosting.willMove(toParent: nil); hosting.view.removeFromSuperview(); hosting.removeFromParent(); self.hosting = nil }
        if panel == .emoji && !searching {
            if let emojiBrowser { emojiBrowser.applyPalette(palette); emojiBrowser.updateRecent(state.recentEmoji) }
            else { showEmojiBrowser() }
        } else {
            emojiBrowser?.removeFromSuperview(); emojiBrowser = nil
            if panel == .letters || searching { showBoard() } else { showPanel() }
        }
        refreshSuggestions()
    }

    @discardableResult private func addTool(_ symbol: String, _ label: String, selected: Bool = false, action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        if symbol == "GIF" { button.setTitle("GIF", for: .normal); button.titleLabel?.font = .systemFont(ofSize: 12, weight: .bold) }
        else { button.setImage(UIImage(systemName: symbol), for: .normal) }
        button.tintColor = selected ? palette.accent : palette.text.withAlphaComponent(0.75)
        button.setTitleColor(selected ? palette.accent : palette.text, for: .normal)
        button.accessibilityLabel = label
        button.accessibilityIdentifier = "prism.tool." + label
        if label == "Letters" {
            button.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(switchKeyboard(_:))))
            button.accessibilityCustomActions = [UIAccessibilityCustomAction(name: "Next keyboard", target: self, selector: #selector(nextKeyboardAction))]
        }
        button.backgroundColor = selected ? palette.key : .clear
        button.layer.cornerRadius = 7
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        toolbar.addArrangedSubview(button)
        return button
    }

    @objc private func switchKeyboard(_ gesture: UILongPressGestureRecognizer) {
        if gesture.state == .began { flushLearning(); advanceToNextInputMode() }
    }
    @objc private func nextKeyboardAction() -> Bool { flushLearning(); advanceToNextInputMode(); return true }

    private func selectPanel(_ value: Panel) {
        flushLearning(); mediaTask?.cancel()
        if !query.isEmpty { emojiBrowser?.removeFromSuperview(); emojiBrowser = nil }
        panel = value; searching = false; query = ""; symbols = 0
        toastText = nil
        rebuild()
    }

    private func showBoard() {
        let board = KeyBoardView()
        board.previewContainer = view
        board.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(board)
        NSLayoutConstraint.activate([board.topAnchor.constraint(equalTo: content.topAnchor), board.bottomAnchor.constraint(equalTo: content.bottomAnchor), board.leadingAnchor.constraint(equalTo: content.leadingAnchor), board.trailingAnchor.constraint(equalTo: content.trailingAnchor)])
        board.onKey = { [weak self] key in self?.keyPressed(key) }
        board.onCursorMove = { [weak self] offset in
            guard let self, !self.searching else { return }
            self.textDocumentProxy.adjustTextPosition(byCharacterOffset: offset)
            self.undoCorrection = nil; self.lastSwipe = nil; self.swipeAlternatives = []; self.refreshSuggestions()
        }
        board.onSwipe = { [weak self] path, centers in self?.swiped(path, centers: centers) }
        board.configure(rows: keyRows(), palette: palette, uppercase: shift != .off, swipe: state.settings.swipeTyping && symbols == 0 && !searching)
        self.board = board
    }

    private func keyRows() -> [[KeySpec]] {
        func textRow(_ text: String, letters: Bool = false) -> [KeySpec] { Array(text).map { KeySpec(value: String($0), kind: letters ? .letter : .text) } }
        let enter: String
        switch textDocumentProxy.returnKeyType {
        case .some(.send): enter = "send"
        case .some(.search): enter = "search"
        case .some(.go): enter = "go"
        case .some(.done): enter = "done"
        case .some(.next): enter = "next"
        default: enter = "return"
        }
        var rows: [[KeySpec]] = []
        if symbols == 0 {
            if state.settings.numberRow { rows.append(textRow("1234567890")) }
            rows.append(textRow("qwertyuiop", letters: true))
            rows.append(textRow("asdfghjkl", letters: true))
            rows.append([KeySpec(value: shift == .locked ? "⇪" : "⇧", kind: .shift, weight: 1.5)] + textRow("zxcvbnm", letters: true) + [KeySpec(value: "⌫", kind: .backspace, weight: 1.5)])
        } else {
            rows.append(textRow("1234567890"))
            rows.append(textRow(symbols == 1 ? "-/:;()$&@\"" : "[]{}#%^*+="))
            rows.append([KeySpec(value: symbols == 1 ? "#+=" : "123", kind: .symbolPage, weight: 1.5)] + textRow(symbols == 1 ? ".,?!'" : "_\\|~<>") + [KeySpec(value: "⌫", kind: .backspace, weight: 1.5)])
        }
        rows.append([
            KeySpec(value: symbols == 0 ? "123" : "ABC", kind: symbols == 0 ? .symbols : .letters, weight: 1.25),
            KeySpec(value: "☺", kind: .emoji, weight: 1),
            KeySpec(value: "space", kind: .space, weight: 5.2),
            KeySpec(value: ".", kind: .text, weight: 0.9),
            KeySpec(value: searching ? "search" : enter, kind: .enter, weight: 1.7)
        ])
        return rows
    }

    @objc private func heldSymbols(_ gesture: UILongPressGestureRecognizer) {
        board?.handleOptions(gesture, values: [".", ",", "?", "!", ":", ";", "@", "#", "–"])
    }

    private func keyPressed(_ key: KeySpec) {
        if state.settings.keySounds { AudioServicesPlaySystemSound(1104) }
        if state.settings.haptics { feedback.selectionChanged() }
        toastText = nil
        switch key.kind {
        case .shift:
            if Date().timeIntervalSince(lastShiftTap) < 0.3 { shift = .locked }
            else { shift = shift == .off ? .once : .off }
            lastShiftTap = Date(); board?.updateCase(shift != .off)
        case .symbols: symbols = 1; rebuild()
        case .symbolPage: symbols = symbols == 1 ? 2 : 1; rebuild()
        case .letters: symbols = 0; rebuild()
        case .emoji: selectPanel(.emoji)
        case .globe: flushLearning(); advanceToNextInputMode()
        case .backspace:
            if searching { if !query.isEmpty { query.removeLast() } }
            else if let undo = undoCorrection, canUndo(undo) { undoLastCorrection() }
            else {
                let before = context
                textDocumentProxy.deleteBackward(); undoCorrection = nil; lastSwipe = nil; swipeAlternatives = []
                updateAutoShift(after: String(before.dropLast()))
            }
        case .space:
            if searching { query += " " } else { commitBoundary(" ") }
        case .enter:
            if searching { searching = false; rebuild() } else { commitBoundary("\n") }
        case .text, .letter:
            let value = key.kind == .letter && shift != .off ? key.value.uppercased() : key.value
            if searching { query += value }
            else if ".,!?;:".contains(value), key.kind == .text { commitBoundary(value) }
            else { textDocumentProxy.insertText(value); undoCorrection = nil; lastSwipe = nil; swipeAlternatives = [] }
            if shift == .once { shift = .off; board?.updateCase(false) }
        }
        if key.kind == .letter, !searching, TextTools.currentWord(in: context).count >= 2 { requestLexiconIfNeeded() }
        refreshSuggestions()
    }

    private func requestLexiconIfNeeded() {
        guard !didRequestLexicon else { return }
        didRequestLexicon = true
        requestSupplementaryLexicon { [weak self] lexicon in
            let entries = lexicon.entries.prefix(1_024).compactMap { entry -> (String, String)? in
                guard entry.userInput.count <= 40, entry.documentText.count <= 200 else { return nil }
                return (TextTools.normalized(entry.userInput), entry.documentText)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                for (input, text) in entries { self.supplementary[input] = text }
                if self.keyboardVisible { self.refreshSuggestions() }
            }
        }
    }

    private func commitBoundary(_ boundary: String) {
        let before = context
        let word = TextTools.currentWord(in: before)
        let previous = TextTools.previousWord(in: before)
        let allowCorrection = correctionAllowed
        undoCorrection = nil; lastSwipe = nil; swipeAlternatives = []
        var replacement: String?
        var wasMisspelled = false
        if allowCorrection, !word.isEmpty, !TextTools.hasIntentionalCapitals(word) {
            if state.settings.autocorrect != .off, !state.protectedWords.contains(TextTools.normalized(word)), let expanded = supplementary[TextTools.normalized(word)], TextTools.normalized(expanded) != TextTools.normalized(word) {
                replacement = expanded
            } else {
                let check = spelling(word)
                wasMisspelled = check.misspelled
                replacement = engine.correction(for: word, state: state, spellingGuesses: check.guesses, isMisspelled: check.misspelled, previous: previous)
            }
        }
        var after = before + boundary
        if let replacement, replacement != word {
            deleteCharacters(word.count)
            textDocumentProxy.insertText(replacement + boundary)
            after = String(before.dropLast(word.count)) + replacement + boundary
            undoCorrection = UndoCorrection(original: word, replacement: replacement, suffix: boundary, document: textDocumentProxy.documentIdentifier)
            learn(replacement, previous: previous)
        } else if boundary == " ", state.settings.doubleSpacePeriod, before.hasSuffix(" "),
                  let preceding = before.dropLast().last, preceding.isLetter || preceding.isNumber {
            textDocumentProxy.deleteBackward(); textDocumentProxy.insertText(". ")
            after = String(before.dropLast()) + ". "
        } else {
            textDocumentProxy.insertText(boundary)
            if allowCorrection, !word.isEmpty, !wasMisspelled || state.protectedWords.contains(TextTools.normalized(word)) { learn(word, previous: previous) }
        }
        updateAutoShift(after: after)
    }

    private func spelling(_ word: String) -> (misspelled: Bool, guesses: [String]) {
        guard !word.isEmpty else { return (false, []) }
        let range = NSRange(location: 0, length: (word as NSString).length)
        let wrong = checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0, wrap: false, language: language).location != NSNotFound
        return (wrong, wrong ? Array((checker.guesses(forWordRange: range, in: word, language: language) ?? []).prefix(5)) : [])
    }

    private func refreshSuggestions() {
        guard isViewLoaded, keyboardVisible, !refreshingSuggestions else { return }
        refreshingSuggestions = true
        defer { refreshingSuggestions = false }
        suggestionWork?.cancel(); suggestionToken = UUID()
        if panel != .letters || searching || toastText != nil || lastSwipe != nil || !predictionBar.arrangedSubviews.allSatisfy({ $0 is SuggestionButton }) {
            predictionBar.arrangedSubviews.forEach { predictionBar.removeArrangedSubview($0); $0.removeFromSuperview() }
        }
        predictionBar.isHidden = (!searching && panel != .letters && toastText == nil) || (!searching && !state.settings.predictions && toastText == nil)
        if let toastText {
            let label = UILabel(); label.text = toastText; label.font = .systemFont(ofSize: 11); label.textColor = palette.accent; label.numberOfLines = 2; label.textAlignment = .center
            predictionBar.addArrangedSubview(label); return
        }
        if searching {
            let label = UILabel(); label.text = query.isEmpty ? "Type a search…" : query; label.textColor = palette.text; label.font = .systemFont(ofSize: 14); label.lineBreakMode = .byTruncatingHead
            predictionBar.addArrangedSubview(label)
            addSuggestion("Search") { [weak self] in self?.searching = false; self?.rebuild() }
            return
        }

        if panel != .letters { return }
        if lastSwipe != nil, !swipeAlternatives.isEmpty {
            for word in swipeAlternatives { addSuggestion(word) { [weak self] in self?.chooseSwipe(word) } }
            return
        }
        let prefix = TextTools.currentWord(in: context)
        guard prefix.utf16.count <= 80 else {
            addSuggestion(String(prefix.prefix(30))) { }
            return
        }
        let previous = TextTools.previousWord(in: context)
        let snapshot = state
        let token = suggestionToken
        // Populate immediately from local data, then debounce the more expensive spelling work.
        guard state.settings.predictions else { return }
        displaySuggestions(engine.suggestions(prefix: prefix, previous: previous, state: snapshot, includeFuzzy: false), prefix: prefix)
        guard prefix.count >= 2 else { return }
        let language = self.language
        let work = DispatchWorkItem { [weak self] in
            let checker = UITextChecker()
            let range = NSRange(location: 0, length: (prefix as NSString).length)
            let completions = Array((checker.completions(forPartialWordRange: range, in: prefix, language: language) ?? []).prefix(6))
            let misspelled = checker.rangeOfMisspelledWord(in: prefix, range: range, startingAt: 0, wrap: false, language: language).location != NSNotFound
            let guesses = misspelled ? Array((checker.guesses(forWordRange: range, in: prefix, language: language) ?? []).prefix(8)) : []
            let suggestions = PredictionEngine().suggestions(prefix: prefix, previous: previous, state: snapshot, completions: completions, spellingGuesses: guesses)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.keyboardVisible, self.suggestionToken == token, self.panel == .letters, !self.searching else { return }
                self.displaySuggestions(suggestions, prefix: prefix)
            }
        }
        suggestionWork = work
        suggestionQueue.asyncAfter(deadline: .now() + 0.07, execute: work)
    }

    private func displaySuggestions(_ words: [String], prefix: String) {
        suggestionWords = words
        let next = shift == .off ? words : words.map { TextTools.hasIntentionalCapitals($0) ? $0 : $0.prefix(1).uppercased() + $0.dropFirst() }
        var candidates = prefix.isEmpty ? next : [prefix] + words.filter { $0 != prefix }.prefix(2)
        candidates = Array(candidates.prefix(3))
        while candidates.count < 3 { candidates.append("") }
        if predictionBar.arrangedSubviews.count != 3 || !predictionBar.arrangedSubviews.allSatisfy({ $0 is SuggestionButton }) {
            predictionBar.arrangedSubviews.forEach { predictionBar.removeArrangedSubview($0); $0.removeFromSuperview() }
            for index in 0..<3 {
                let button = SuggestionButton(frame: .zero)
                button.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
                button.titleLabel?.adjustsFontSizeToFitWidth = true
                button.choose = { [weak self] word in if !word.isEmpty { self?.chooseSuggestion(word) } }
                button.accessibilityIdentifier = "prism.suggestion." + String(index)
                button.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(hideSuggestion(_:))))
                predictionBar.addArrangedSubview(button)
            }
        }
        for (index, view) in predictionBar.arrangedSubviews.enumerated() {
            guard let button = view as? SuggestionButton else { continue }
            button.setTitleColor(palette.text, for: .normal)
            button.offer(candidates[index]); button.isEnabled = !candidates[index].isEmpty
        }
    }

    @discardableResult private func addSuggestion(_ word: String, action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system); button.setTitle(word, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium); button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.setTitleColor(palette.text, for: .normal)
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        predictionBar.addArrangedSubview(button); return button
    }

    @objc private func hideSuggestion(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, let word = (gesture.view as? UIButton)?.title(for: .normal) else { return }
        let key = TextTools.normalized(word)
        state.learnedWords.removeValue(forKey: key)
        if !state.blockedWords.contains(key) { state.blockedWords.append(key) }
        saveMutation { state in
            state.learnedWords.removeValue(forKey: key)
            if !state.blockedWords.contains(key), state.blockedWords.count < 8_000 { state.blockedWords.append(key) }
            for previous in Array(state.nextWords.keys) { state.nextWords[previous]?.removeValue(forKey: key) }
        }
        toast("Suggestion hidden. Manage words in Prism Settings.")
    }

    private func chooseSuggestion(_ word: String) {
        let before = context
        let prefix = TextTools.currentWord(in: before)
        let previous = TextTools.previousWord(in: before)
        let allowLearning = correctionAllowed
        deleteCharacters(prefix.count); textDocumentProxy.insertText(word + " ")
        undoCorrection = nil; lastSwipe = nil; swipeAlternatives = []
        if allowLearning {
            learn(word, previous: previous)
            let sentenceInitial = TextTools.shouldCapitalize(after: String(before.dropLast(prefix.count)))
            let keepCase = TextTools.hasIntentionalCapitals(word) || (word.first?.isUppercase == true && !sentenceInitial) || word == "I"
            saveMutation { $0.keepSpelling(word, insteadOf: prefix, rememberCase: keepCase) }
        }
        updateAutoShift(after: String(before.dropLast(prefix.count)) + word + " "); refreshSuggestions()
    }

    private func canUndo(_ value: UndoCorrection) -> Bool {
        value.document == textDocumentProxy.documentIdentifier && textDocumentProxy.selectedText == nil &&
            (textDocumentProxy.documentContextBeforeInput?.hasSuffix(value.replacement + value.suffix) ?? false)
    }
    private func undoLastCorrection() {
        guard let correction = undoCorrection, canUndo(correction) else { undoCorrection = nil; refreshSuggestions(); return }
        deleteCharacters((correction.replacement + correction.suffix).count)
        textDocumentProxy.insertText(correction.original + correction.suffix)
        saveMutation { $0.keepSpelling(correction.original, rememberCase: TextTools.hasIntentionalCapitals(correction.original)) }
        undoCorrection = nil; refreshSuggestions()
    }
    private func deleteCharacters(_ count: Int) { for _ in 0..<count { textDocumentProxy.deleteBackward() } }
    private func insertDirect(_ text: String) {
        if searching { query += text } else { textDocumentProxy.insertText(text) }
        undoCorrection = nil; lastSwipe = nil; swipeAlternatives = []; refreshSuggestions()
    }

    private func updateAutoShift(after insertedContext: String? = nil) {
        guard shift != .locked else { return }
        if textDocumentProxy.autocapitalizationType == .allCharacters { shift = .locked }
        else if state.settings.autoCapitalization, textDocumentProxy.autocapitalizationType != .some(.none) {
            shift = TextTools.shouldCapitalize(after: insertedContext ?? context) ? .once : .off
        } else { shift = .off }
        board?.updateCase(shift != .off)
    }

    private func learn(_ word: String, previous: String?) {
        guard state.settings.learning else { return }
        queueEdit { $0.learn(word, after: previous) }
        saveWork?.cancel()
        if pendingEdits.count >= 20 { flushLearning(); return }
        let item = DispatchWorkItem { [weak self] in self?.flushLearning() }
        saveWork = item; DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: item)
    }

    private func queueEdit(_ edit: @escaping (inout KeyboardState) -> Void) {
        edit(&state)
        guard hasFullAccess else { return }
        lastEdit += 1; pendingEdits.append(StateEdit(sequence: lastEdit, apply: edit))
    }
    private func flushLearning() {
        saveWork?.cancel(); saveWork = nil
        let batch = pendingEdits.filter { $0.sequence > submittedEdit }
        guard let last = batch.last else { return }
        submittedEdit = last.sequence
        storageQueue.async { [weak self] in
            let writer = SharedStore()
            let saved = writer.update { current in for edit in batch { edit.apply(&current) } }
            let error = writer.lastError
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.pendingEdits.removeAll { $0.sequence <= last.sequence }
                if !saved {
                    self.storageRevision = ""
                    self.refreshSharedData(force: true)
                    self.toast(error ?? "This change could not be saved.")
                }
            }
        }
    }
    @discardableResult private func saveMutation(_ change: @escaping (inout KeyboardState) -> Void) -> Bool {
        guard hasFullAccess else { toast("Allow Full Access to save changes."); return false }
        queueEdit(change); flushLearning(); return true
    }

    private func showEmojiBrowser() {
        let picker = EmojiBrowser(query: query, recent: state.recentEmoji, palette: palette, search: { [weak self] in
            self?.searching = true; self?.symbols = 0; self?.shift = .off; self?.rebuild()
        }, insert: { [weak self] symbol in
            guard let self else { return }
            self.insertDirect(symbol)
            self.queueEdit { state in
                state.recentEmoji.removeAll { $0 == symbol }
                state.recentEmoji.insert(symbol, at: 0)
                state.recentEmoji = Array(state.recentEmoji.prefix(30))
            }
            self.emojiBrowser?.updateRecent(self.state.recentEmoji)
            self.flushLearning()
        })
        picker.onDelete = { [weak self] in self?.keyPressed(KeySpec(value: "⌫", kind: .backspace)) }
        picker.onClearSearch = { [weak self] in
            guard let self else { return }
            self.query = ""; self.emojiBrowser?.removeFromSuperview(); self.emojiBrowser = nil; self.rebuild()
        }
        emojiBrowser = picker
        picker.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(picker)
        NSLayoutConstraint.activate([picker.topAnchor.constraint(equalTo: content.topAnchor), picker.bottomAnchor.constraint(equalTo: content.bottomAnchor),
                                     picker.leadingAnchor.constraint(equalTo: content.leadingAnchor), picker.trailingAnchor.constraint(equalTo: content.trailingAnchor)])
    }

    private func swiped(_ path: [GesturePoint], centers: [Character: GesturePoint]) {
        guard !searching else { return }
        let dictionary = Array(state.learnedWords.sorted { $0.value > $1.value }.map(\.key).prefix(200)) + EnglishWords.common
        var seen = Set<String>()
        let candidates = SwipeDecoder().candidates(path: path, centers: centers, words: dictionary.filter { seen.insert($0).inserted && !state.blockedWords.contains($0) })
        guard let first = candidates.first else { toast("No swipe match. Try tapping this word."); return }
        let word = shift == .off ? first : first.prefix(1).uppercased() + first.dropFirst()
        let preceding = context.last.map { $0.isLetter || $0.isNumber } == true ? " " : ""
        textDocumentProxy.insertText(preceding + word + " ")
        lastSwipe = (word, textDocumentProxy.documentIdentifier); undoCorrection = nil
        swipeAlternatives = candidates.map { TextTools.applyingCase(of: word, to: $0) }
        shift = shift == .locked ? .locked : .off; board?.updateCase(shift != .off)
        refreshSuggestions()
    }
    private func chooseSwipe(_ word: String) {
        guard let lastSwipe, lastSwipe.document == textDocumentProxy.documentIdentifier,
              context.hasSuffix(lastSwipe.word + " ") else { self.lastSwipe = nil; refreshSuggestions(); return }
        deleteCharacters(lastSwipe.word.count + 1); textDocumentProxy.insertText(word + " ")
        self.lastSwipe = (word, textDocumentProxy.documentIdentifier); refreshSuggestions()
    }

    private func showPanel() {
        let palette = self.palette
        let startSearch = { [weak self] in self?.searching = true; self?.symbols = 0; self?.shift = .off; self?.rebuild() }
        let panelView: AnyView
        switch panel {
        case .emoji: return
        case .clips:
            panelView = AnyView(ClipsPanel(clips: state.clips, fullAccess: hasFullAccess, sharedStorage: store.sharedContainerAvailable, insert: { [weak self] in self?.insertDirect($0) }, saveCopied: { [weak self] in self?.saveCopiedText($0) }, delete: { [weak self] id in
                guard let self, self.saveMutation({ $0.clips.removeAll { $0.id == id } }) else { return }
                self.rebuild()
            }, clear: { [weak self] in
                guard let self, self.saveMutation({ $0.clips.removeAll() }) else { return }
                self.rebuild()
            }, palette: palette))
        case .media:
            panelView = AnyView(MediaPanel(stickers: mediaStickers, selectKind: { [weak self] stickers in
                guard let self else { return }; self.mediaStickers = stickers; self.query = ""; self.rebuild()
            }, query: query, apiKey: store.apiKey, fullAccess: hasFullAccess, recent: state.recentMedia ?? [], personal: state.stickers, stickerDirectory: store.stickerDirectory, palette: palette, search: startSearch,
                copy: { [weak self] in self?.copyMedia($0) }, copyPersonal: { [weak self] in self?.copyPersonal($0) }))
        case .settings:
            panelView = AnyView(KeyboardSettingsPanel(settings: state.settings, fullAccess: hasFullAccess,
                shared: store.sharedContainerAvailable, appearanceSync: store.preferenceGroup != nil, keyPresent: !store.apiKey.isEmpty,
                save: { [weak self] settings in self?.saveKeyboardSettings(settings) ?? false },
                pasteKey: { [weak self] text in self?.saveKeyboardKey(text) ?? "Keyboard unavailable." },
                testKey: { [weak self] in
                    guard let self else { return "Keyboard unavailable." }
                    do { _ = try await GiphyClient(apiKey: self.store.apiKey).search("", stickers: false); return "GIPHY connected." }
                    catch { return error.localizedDescription }
                }))
        case .letters: panelView = AnyView(EmptyView())
        }
        let controller = UIHostingController(rootView: panelView)
        controller.view.backgroundColor = .clear
        controller.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(controller); content.addSubview(controller.view)
        NSLayoutConstraint.activate([controller.view.topAnchor.constraint(equalTo: content.topAnchor), controller.view.bottomAnchor.constraint(equalTo: content.bottomAnchor), controller.view.leadingAnchor.constraint(equalTo: content.leadingAnchor), controller.view.trailingAnchor.constraint(equalTo: content.trailingAnchor)])
        controller.didMove(toParent: self); hosting = controller
    }

    private func saveKeyboardSettings(_ settings: KeyboardSettings) -> Bool {
        guard saveMutation({ $0.settings.numberRow = settings.numberRow }) else { return false }
        view.backgroundColor = palette.background
        return true
    }
    private func saveKeyboardKey(_ raw: String) -> String {
        guard hasFullAccess else { return "Enable Allow Full Access to save your key." }
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.count <= 256, !key.contains(where: { $0.isWhitespace }) else { return "Copy only the GIPHY API key, then paste it here." }
        store.canWrite = true; store.apiKey = key
        return store.lastError ?? "GIPHY key saved on this keyboard."
    }
    private func saveCopiedText(_ text: String) {
        guard hasFullAccess else { toast("Enable Allow Full Access to save copied text."); return }
        guard !text.isEmpty else { toast("There isn't any copied text to save."); return }
        if state.clips.contains(where: { $0.text == text }) { toast("This text is already saved."); return }
        guard state.canSaveClip(text) else { toast("This clip is too long, or saved clips reached their 2 MB limit."); return }
        let clip = SavedClip(text: text)
        guard saveMutation({ state in
            if !state.clips.contains(where: { $0.text == text }), state.canSaveClip(text) { state.clips.insert(clip, at: 0) }
        }) else { return }
        rebuild(); toast(store.sharedContainerAvailable ? "Clip saved. Tap it to insert." : "Saved on this keyboard. Shared storage is currently unavailable.")
    }
    private func copyMedia(_ item: GiphyItem) {
        guard hasFullAccess else { toast("Enable Allow Full Access to copy GIFs."); return }
        mediaTask?.cancel(); toast("Copying…")
        mediaTask = Task { [weak self] in
            do {
                let data = try await GiphyClient.download(item.originalURL, maximumBytes: 8_000_000)
                try Task.checkCancellation()
                guard let self else { return }
                guard let source = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(source) else { throw GiphyError.invalidResponse }
                UIPasteboard.general.setData(data, forPasteboardType: type as String)
                self.saveMutation { state in
                    var recent = state.recentMedia ?? []
                    recent.removeAll { $0.id == item.id }
                    recent.insert(GiphyFavorite(id: item.id, title: item.title, isSticker: item.isSticker), at: 0)
                    state.recentMedia = Array(recent.prefix(40))
                }
                self.toast("Copied. Paste into your conversation.")
            } catch is CancellationError { }
            catch { self?.toast(error.localizedDescription) }
        }
    }
    private func copyPersonal(_ item: PersonalSticker) {
        guard hasFullAccess else { toast("Enable Allow Full Access to copy stickers."); return }
        do {
            let data = try Data(contentsOf: store.stickerDirectory.appendingPathComponent(item.fileName), options: .mappedIfSafe)
            UIPasteboard.general.setData(data, forPasteboardType: item.typeIdentifier)
            toast("Sticker copied. Paste into your conversation.")
        } catch { toast("This sticker couldn't be read. Reimport it in Prism.") }
    }
    private func toast(_ text: String) {
        toastText = text; refreshSuggestions()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard self?.toastText == text else { return }
            self?.toastText = nil; self?.refreshSuggestions()
        }
    }
}
