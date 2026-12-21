import Foundation

enum CorrectionMode: String, Codable, CaseIterable, Identifiable {
    case off, gentle, standard
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

enum ThemeName: String, Codable, CaseIterable, Identifiable {
    case glass, minimalLight, minimalDark, midnight, purple, sage, lagoon, rose, sand, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .glass: return "Soft Dark"
        case .minimalLight: return "Minimal Light"
        case .minimalDark: return "Minimal Dark"
        case .midnight: return "Midnight"
        case .purple: return "Purple"
        case .sage: return "Sage"
        case .lagoon: return "Deep Sea"
        case .rose: return "Rosewood"
        case .sand: return "Sandstone"
        case .custom: return "Custom"
        }
    }
}

struct KeyboardSettings: Codable, Equatable {
    var theme: ThemeName = .glass
    var numberRow = true
    var predictions = true
    var autocorrect: CorrectionMode = .gentle
    var autoCapitalization = true
    var doubleSpacePeriod = true
    var swipeTyping = false
    var keySounds = false
    var haptics = false
    var learning = true
    var keyboardHeight: Double = 310
    var customBackground = "17131F"
    var customKey = "30283F"
    var customText = "FFFFFF"
    var customAccent = "B9A0FF"
}

struct SavedClip: Codable, Identifiable, Equatable {
    var id = UUID()
    var text: String
    var pinned = false
    var created = Date()
}

struct PersonalSticker: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var fileName: String
    var typeIdentifier: String
}

struct GiphyItem: Identifiable, Equatable {
    let id: String
    let title: String
    let previewURL: URL
    let originalURL: URL
    let isSticker: Bool
    var attribution: String = ""
}

struct GiphyFavorite: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let isSticker: Bool
}

struct KeyboardState: Codable {
    var settings = KeyboardSettings()
    var learnedWords: [String: Int] = [:]
    var protectedWords: [String] = ["js", "yk", "idk", "bc", "btw"]
    var blockedWords: [String] = []
    var nextWords: [String: [String: Int]] = [:]
    var clips: [SavedClip] = []
    var recentEmoji: [String] = []
    // Save IDs, never provider media URLs or image bytes. Resolve IDs online when viewed.
    var favoriteMedia: [GiphyFavorite] = []
    var stickers: [PersonalSticker] = []
    var preferredForms: [String: String]?
    var recentMedia: [GiphyFavorite]?
    var migratedLocalStores: [String]?
    var initialKeyboardSettings: KeyboardSettings?
    var chosenCorrections: [String: String]?
    var exactCaseWords: [String]?

    mutating func keepSpelling(_ word: String, insteadOf input: String? = nil, rememberCase: Bool) {
        let key = TextTools.normalized(word)
        guard !key.isEmpty, key.count <= 40 else { return }
        if preferredForms == nil { preferredForms = [:] }
        if preferredForms?[key] != nil || (preferredForms?.count ?? 0) < 8_000 {
            // A normal tap at a sentence boundary must not overwrite a name the user explicitly saved.
            if rememberCase || exactCaseWords?.contains(key) != true { preferredForms?[key] = rememberCase ? word : key }
        }
        if rememberCase, exactCaseWords?.contains(key) != true, (exactCaseWords?.count ?? 0) < 8_000 {
            exactCaseWords = (exactCaseWords ?? []) + [key]
        }
        if !protectedWords.contains(key), protectedWords.count < 8_000 { protectedWords.append(key) }
        blockedWords.removeAll { $0 == key }
        chosenCorrections?.removeValue(forKey: key)
        if let input {
            let typo = TextTools.normalized(input)
            if typo.count >= 3, typo.count <= 30, typo != key, !key.hasPrefix(typo),
               !EnglishWords.common.contains(typo), !protectedWords.contains(typo),
               PredictionEngine.editDistance(typo, key) <= 2 {
                if chosenCorrections == nil { chosenCorrections = [:] }
                if chosenCorrections?[typo] != nil || (chosenCorrections?.count ?? 0) < 4_000 { chosenCorrections?[typo] = rememberCase ? word : key }
            }
        }
    }

    mutating func forgetProtection(_ word: String) {
        let key = TextTools.normalized(word)
        protectedWords.removeAll { $0 == key }; preferredForms?.removeValue(forKey: key)
        exactCaseWords?.removeAll { $0 == key }; chosenCorrections?.removeValue(forKey: key)
    }

    mutating func learn(_ raw: String, after previous: String?) {
        guard settings.learning else { return }
        let word = TextTools.normalized(raw)
        guard word.count >= 2, word.count <= 40,
              word.contains(where: { $0.isLetter }),
              word.allSatisfy({ $0.isLetter || $0 == "'" }),
              !blockedWords.contains(word) else { return }
        learnedWords[word] = min((learnedWords[word] ?? 0) + 1, 100_000)
        if let previous = previous.map(TextTools.normalized), !previous.isEmpty {
            var pairs = nextWords[previous] ?? [:]
            pairs[word] = min((pairs[word] ?? 0) + 1, 100_000)
            nextWords[previous] = Dictionary(uniqueKeysWithValues: pairs.sorted { $0.value > $1.value }.prefix(16).map { ($0.key, $0.value) })
        }
        if learnedWords.count > 8_000 {
            learnedWords = Dictionary(uniqueKeysWithValues: learnedWords.sorted { $0.value > $1.value }.prefix(7_000).map { ($0.key, $0.value) })
        }
        if nextWords.count > 1_000 {
            nextWords = Dictionary(uniqueKeysWithValues: nextWords.sorted { $0.value.values.reduce(0, +) > $1.value.values.reduce(0, +) }.prefix(800).map { ($0.key, $0.value) })
        }
    }

    func canSaveClip(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.count <= 20_000 && clips.count < 500 &&
            clips.reduce(0, { $0 + $1.text.utf8.count }) + text.utf8.count <= 2_000_000
    }
}

struct BackupDocument: Codable {
    static let supportedVersion = 1
    var format = "org.prismkeyboard.backup"
    var version = supportedVersion
    var created = Date()
    var state: KeyboardState
    // Only personal imported images are embedded. Provider GIFs remain URL references.
    var stickerFiles: [String: Data] = [:]

    func validated() throws -> BackupDocument {
        guard format == "org.prismkeyboard.backup", version == Self.supportedVersion else {
            throw BackupError.unsupported
        }
        guard state.clips.count <= 500, state.learnedWords.count <= 8_000,
              state.nextWords.count <= 1_000, state.stickers.count <= 100,
              state.favoriteMedia.count <= 200, (state.recentMedia?.count ?? 0) <= 40,
              (state.preferredForms?.count ?? 0) <= 8_000,
              (state.preferredForms ?? [:]).allSatisfy({ $0.key.count <= 40 && $0.value.count <= 40 }),
              (state.chosenCorrections?.count ?? 0) <= 4_000,
              (state.chosenCorrections ?? [:]).allSatisfy({ !$0.key.isEmpty && $0.key.count <= 40 && !$0.value.isEmpty && $0.value.count <= 40 }),
              (state.exactCaseWords?.count ?? 0) <= 8_000, (state.exactCaseWords ?? []).allSatisfy({ $0.count <= 40 }),
              state.recentEmoji.count <= 60,
              state.protectedWords.count <= 8_000, state.blockedWords.count <= 8_000,
              state.clips.allSatisfy({ $0.text.utf8.count <= 20_000 }),
              state.clips.reduce(0, { $0 + $1.text.utf8.count }) <= 2_000_000,
              state.nextWords.values.allSatisfy({ $0.count <= 16 }),
              state.learnedWords.allSatisfy({ $0.key.count <= 40 && $0.value >= 0 && $0.value <= 100_000 }),
              state.nextWords.allSatisfy({ $0.key.count <= 40 && $0.value.allSatisfy({ $0.key.count <= 40 && $0.value >= 0 && $0.value <= 100_000 }) }),
              (230...380).contains(state.settings.keyboardHeight),
              [state.settings.customBackground, state.settings.customKey, state.settings.customText, state.settings.customAccent].allSatisfy(TextTools.isHexColor),
              stickerFiles.count <= 100,
              stickerFiles.values.allSatisfy({ $0.count <= 5_000_000 }),
              stickerFiles.values.reduce(0, { $0 + $1.count }) <= 30_000_000 else { throw BackupError.tooLarge }
        for sticker in state.stickers {
            guard TextTools.safeFileName(sticker.fileName),
                  ["public.png", "public.jpeg", "com.compuserve.gif"].contains(sticker.typeIdentifier),
                  stickerFiles[sticker.fileName] != nil else { throw BackupError.invalidFile }
        }
        guard state.favoriteMedia.allSatisfy({ !$0.id.isEmpty && $0.id.count <= 100 && $0.id.allSatisfy({ $0.isLetter || $0.isNumber }) && $0.title.count <= 500 }),
              state.protectedWords.allSatisfy({ $0.count <= 40 }), state.blockedWords.allSatisfy({ $0.count <= 40 }) else {
            throw BackupError.invalidFile
        }
        return self
    }
}

enum BackupError: LocalizedError {
    case unsupported, tooLarge, invalidFile
    var errorDescription: String? {
        switch self {
        case .unsupported: return "This isn't a supported Prism backup. Your current data has not been changed."
        case .tooLarge: return "This backup exceeds Prism's supported limits. Your current data has not been changed."
        case .invalidFile: return "This backup contains an invalid or missing image. Your current data has not been changed."
        }
    }
}

enum TextTools {
    static func normalized(_ value: String) -> String {
        value.replacingOccurrences(of: "’", with: "'").lowercased()
    }
    static func currentWord(in context: String) -> String {
        String(context.reversed().prefix(while: { $0.isLetter || $0 == "'" || $0 == "’" }).reversed())
    }
    static func previousWord(in context: String) -> String? {
        let current = currentWord(in: context)
        let preceding = context.dropLast(current.count)
        let words = preceding.split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "’" })
        return words.last.map { normalized(String($0)) }
    }
    static func applyingCase(of original: String, to result: String) -> String {
        if original.count > 1 && original == original.uppercased() { return result.uppercased() }
        if original.first?.isUppercase == true { return result.prefix(1).uppercased() + result.dropFirst() }
        return result
    }
    static let abbreviations = ["std": "STD", "stds": "STDs", "sti": "STI", "stis": "STIs", "hiv": "HIV", "hpv": "HPV", "adhd": "ADHD", "rn": "RN", "ekg": "EKG", "ecg": "ECG", "icu": "ICU", "api": "API", "ios": "iOS", "pdf": "PDF", "gpa": "GPA"]
    static func hasIntentionalCapitals(_ word: String) -> Bool {
        word.filter { $0.isUppercase }.count >= 2 || word.dropFirst().contains(where: { $0.isUppercase })
    }
    static func shouldCapitalize(after context: String) -> Bool {
        if context.isEmpty || context.hasSuffix("\n") { return true }
        guard context.last?.isWhitespace == true else { return false }
        let trimmed = context.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty || [".", "!", "?", "\n"].contains { trimmed.hasSuffix($0) }
    }
    static func isHexColor(_ value: String) -> Bool {
        value.count == 6 && value.allSatisfy({ $0.isHexDigit })
    }
    static func safeFileName(_ value: String) -> Bool {
        !value.isEmpty && value.count < 100 && value == (value as NSString).lastPathComponent && !value.contains("..") && !value.contains("\\")
    }
    static func isGiphyURL(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return host == "giphy.com" || host.hasSuffix(".giphy.com")
    }
}

// Explicit clipboard transfer works when this installation has no App Groups entitlement.
// It transfers settings and the API key only when the user chooses Copy/Paste setup.
struct KeyboardSetupTransfer: Codable {
    static let prefix = "prism-setup-v1:"
    var settings: KeyboardSettings
    var apiKey: String
    func encoded() throws -> String {
        Self.prefix + (try JSONEncoder().encode(self)).base64EncodedString()
    }
    static func decode(_ text: String) throws -> Self {
        guard text.utf8.count < 16_000, text.hasPrefix(prefix),
              let data = Data(base64Encoded: String(text.dropFirst(prefix.count))) else { throw BackupError.invalidFile }
        let result = try JSONDecoder().decode(Self.self, from: data)
        var state = KeyboardState(); state.settings = result.settings
        _ = try BackupDocument(state: state).validated()
        guard result.apiKey.count <= 256 else { throw BackupError.tooLarge }
        return result
    }
}

/// The signer pool carries only these appearance preferences.
struct SharedPreferences: Codable, Equatable {
    var version = 1
    var theme: ThemeName
    var numberRow: Bool
    var customBackground: String
    var customKey: String
    var customText: String
    var customAccent: String

    init(_ settings: KeyboardSettings) {
        theme = settings.theme
        numberRow = settings.numberRow
        customBackground = settings.customBackground
        customKey = settings.customKey
        customText = settings.customText
        customAccent = settings.customAccent
    }

    var isValid: Bool {
        version == 1 && [customBackground, customKey, customText, customAccent].allSatisfy(TextTools.isHexColor)
    }

    func apply(to settings: inout KeyboardSettings) {
        settings.theme = theme
        settings.numberRow = numberRow
        settings.customBackground = customBackground
        settings.customKey = customKey
        settings.customText = customText
        settings.customAccent = customAccent
    }

    mutating func mergeChanges(from before: Self, to after: Self) {
        if before.theme != after.theme { theme = after.theme }
        if before.numberRow != after.numberRow { numberRow = after.numberRow }
        if before.customBackground != after.customBackground { customBackground = after.customBackground }
        if before.customKey != after.customKey { customKey = after.customKey }
        if before.customText != after.customText { customText = after.customText }
        if before.customAccent != after.customAccent { customAccent = after.customAccent }
    }
}
