import CoreGraphics
import XCTest
@testable import PrismCore

final class PrismCoreTests: XCTestCase {
    func testRemappedPrismGroupMustBelongToBothBinaries() {
        let expected = "group.org.prismkeyboard.personal"
        let mapped = expected + ".teamA"
        let unrelated = "group.another.app", misleading = expected + "typo"
        let candidates = SigningGroups.prismCandidates(configured: expected, hostID: "org.prismkeyboard.personal",
            app: [mapped, unrelated, misleading, "group.app.only"], keyboard: [unrelated, misleading, mapped])
        XCTAssertEqual(candidates, [mapped])
        XCTAssertTrue(SigningGroups.prismCandidates(configured: expected, hostID: "", app: [mapped], keyboard: []).isEmpty)
    }

    func testLocalHistoriesMigrateInEitherOrderAndDeletedClipsStayDeleted() throws {
        for keyboardFirst in [true, false] {
            let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let shared = base.appendingPathComponent("shared")
            let oldApp = base.appendingPathComponent("app"), oldKeys = base.appendingPathComponent("keyboard")
            for dir in [oldApp, oldKeys, shared] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
            defer { try? FileManager.default.removeItem(at: base) }
            let a = SharedStore(testRoot: oldApp), k = SharedStore(testRoot: oldKeys)
            XCTAssertTrue(a.update { $0.settings.theme = .purple; $0.clips = [SavedClip(text: "desk")] })
            XCTAssertTrue(k.update { $0.settings.theme = .midnight; $0.clips = [SavedClip(text: "on my keyboard")]; $0.recentEmoji = ["👍🏽"] })
            k.apiKey = "fixture"
            let app = SharedStore(testRoot: shared, legacyRoot: oldApp, origin: "app")
            let keyboard = SharedStore(testRoot: shared, legacyRoot: oldKeys, origin: "keyboard")
            for client in keyboardFirst ? [keyboard, app] : [app, keyboard] { try client.migrateLocalDataIfNeeded() }
            XCTAssertEqual(Set(app.load().clips.map(\.text)), Set(["desk", "on my keyboard"]))
            XCTAssertEqual(keyboard.load().settings.theme, .purple)
            XCTAssertEqual(app.load().recentEmoji, ["👍🏽"]); XCTAssertEqual(app.apiKey, "fixture")
            XCTAssertTrue(keyboard.update { $0.clips.removeAll() }); app.apiKey = ""
            try app.migrateLocalDataIfNeeded(); try keyboard.migrateLocalDataIfNeeded()
            XCTAssertTrue(app.load().clips.isEmpty); XCTAssertEqual(keyboard.apiKey, "")
            XCTAssertEqual(k.load().clips.first?.text, "on my keyboard")
        }
    }

    func testAppearanceSyncKeepsPrivateDataLocalAndPreservesOtherChanges() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let pool = folder.appendingPathComponent("group")
        let app = SharedStore(testRoot: folder.appendingPathComponent("app"), preferenceRoot: pool)
        let keyboard = SharedStore(testRoot: folder.appendingPathComponent("keyboard"), origin: "keyboard", preferenceRoot: pool)

        XCTAssertTrue(app.update { $0.settings.theme = .purple })
        XCTAssertEqual(keyboard.load().settings.theme, .purple)
        XCTAssertTrue(keyboard.update { $0.settings.numberRow = false })
        XCTAssertFalse(app.load().settings.numberRow)
        XCTAssertTrue(app.update { $0.settings.learning = false })
        XCTAssertFalse(keyboard.load().settings.numberRow)
        XCTAssertTrue(keyboard.load().settings.learning)
        app.apiKey = "test-key"
        XCTAssertEqual(keyboard.apiKey, "")
        XCTAssertFalse(app.sharedContainerAvailable)

        let names = try FileManager.default.subpathsOfDirectory(atPath: pool.path)
        XCTAssertEqual(Set(names), ["org.prismkeyboard.personal", "org.prismkeyboard.personal/preferences.json"])
        let preferences = pool.appendingPathComponent("org.prismkeyboard.personal/preferences.json")
        try Data(repeating: 65, count: 4097).write(to: preferences)
        XCTAssertEqual(keyboard.load().settings.theme, .purple)
        var invalid = SharedPreferences(KeyboardSettings())
        invalid.customAccent = "ZZZZZZ"
        try JSONEncoder().encode(invalid).write(to: preferences)
        XCTAssertEqual(keyboard.load().settings.theme, .purple)
    }

    func testReplacementKeyAndExplicitSyncUseSharedStorage() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = SharedStore(testRoot: folder), keyboard = SharedStore(testRoot: folder)
        app.apiKey = "fixture-one"
        XCTAssertEqual(keyboard.apiKey, "fixture-one")
        app.apiKey = "fixture-two"
        XCTAssertEqual(keyboard.apiKey, "fixture-two")
        let before = keyboard.revision
        try app.requestSync()
        XCTAssertNotEqual(keyboard.revision, before)
        app.apiKey = ""
        XCTAssertTrue(keyboard.apiKey.isEmpty)
    }

    func testHorizontalEmojiSectionsAndThirtyRecents() {
        let symbols = EmojiCatalog.baseEntries.prefix(35).map(\.symbol)
        XCTAssertEqual(EmojiCatalog.sections["Travel & Places"]?.first?.category, "Travel & Places")
        XCTAssertEqual(EmojiCatalog.rows, 6)
        XCTAssertEqual(EmojiCatalog.visibleRecents([symbols[0]] + symbols).map(\.symbol), Array(symbols.prefix(30)))
        XCTAssertEqual(EmojiCatalog.visibleRecents(symbols).count, 30)
        XCTAssertTrue(EmojiCatalog.hasVariants("👋")); XCTAssertFalse(EmojiCatalog.hasVariants("🚗"))
    }

    func testPreferredCasingTyposAndContextWhileTyping() {
        let engine = PredictionEngine()
        var state = KeyboardState()
        state.keepSpelling("STDs", rememberCase: true)
        XCTAssertEqual(engine.correction(for: "stds", state: state, spellingGuesses: ["studs"], isMisspelled: true), "STDs")
        XCTAssertNil(engine.correction(for: "STDs", state: state, spellingGuesses: ["studs"], isMisspelled: true))
        state.preferredForms?["from"] = "From"
        XCTAssertNil(engine.correction(for: "from", state: state, spellingGuesses: ["From"], isMisspelled: false))
        XCTAssertEqual(engine.correction(for: "frmo", state: state, spellingGuesses: [], isMisspelled: false), "from")
        state.keepSpelling("Steve", insteadOf: "stevr", rememberCase: true)
        XCTAssertEqual(engine.correction(for: "stevr", state: state, spellingGuesses: [], isMisspelled: true), "Steve")
        state.keepSpelling("stevr", rememberCase: false)
        XCTAssertNil(engine.correction(for: "stevr", state: state, spellingGuesses: ["Steve"], isMisspelled: true))
        XCTAssertTrue(engine.suggestions(prefix: "shoud", previous: "you", state: state).contains("should"))
        state.learn("work", after: "after")
        XCTAssertEqual(engine.suggestions(prefix: "wo", previous: "after", state: state).first, "work")
    }

    func testIndependentStoresAutomaticallyReadEachOthersChanges() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = SharedStore(testRoot: root)
        let keyboard = SharedStore(testRoot: root)
        let initialRevision = keyboard.revision
        XCTAssertTrue(app.update { $0.settings.theme = .purple })
        XCTAssertNotEqual(initialRevision, keyboard.revision)
        XCTAssertEqual(keyboard.load().settings.theme, .purple)
        let clip = SavedClip(text: "Shared fixture")
        XCTAssertTrue(keyboard.update { $0.clips.append(clip) })
        XCTAssertEqual(app.load().clips, [clip])
        XCTAssertEqual(app.load().settings.theme, .purple)
        XCTAssertTrue(app.update { $0.settings.customKey = "102030" })
        XCTAssertEqual(keyboard.load().clips, [clip], "An app settings change must preserve keyboard clips")
        XCTAssertTrue(keyboard.update { $0.clips.removeAll { $0.id == clip.id } })
        XCTAssertTrue(app.load().clips.isEmpty, "Deletion must be visible to the other store")
        XCTAssertEqual(app.load().settings.customKey, "102030")
    }
    func testSharedAPIKeyUpdatesWithoutClipboardTransfer() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = SharedStore(testRoot: root)
        let keyboard = SharedStore(testRoot: root)
        let initialRevision = keyboard.revision
        app.apiKey = "fixture-api-key"
        XCTAssertNotEqual(initialRevision, keyboard.revision)
        XCTAssertEqual(keyboard.apiKey, "fixture-api-key")
        app.apiKey = "replacement-fixture-key"
        XCTAssertEqual(keyboard.apiKey, "replacement-fixture-key")
        let backup = try app.makeBackup()
        XCTAssertFalse(String(decoding: backup, as: UTF8.self).contains("replacement-fixture-key"))
    }
    func testSigningAuditReadsDeclaredGroups() throws {
        let data = try signatureFixture(["com.apple.security.application-groups": ["group.fixture.keyboard"]])
        XCTAssertEqual(try SigningGroups.read(data), ["group.fixture.keyboard"])
    }
    func testSigningAuditDistinguishesEmptyGroupsFromUnreadable() throws {
        XCTAssertEqual(try SigningGroups.read(signatureFixture([:])), [])
        XCTAssertThrowsError(try SigningGroups.read(Data()))
        XCTAssertThrowsError(try SigningGroups.read(Data(repeating: 0, count: 100)))
    }
    func testSigningAuditRejectsMalformedAndTruncatedBlobs() throws {
        let data = try signatureFixture(["com.apple.security.application-groups": ["group.fixture.keyboard"]])
        for count in [1, 31, 40, 60, data.count - 1] {
            XCTAssertThrowsError(try SigningGroups.read(Data(data.prefix(count))))
        }
        var invalidOffset = data
        invalidOffset.replaceSubrange(64..<68, with: [255, 255, 255, 255])
        XCTAssertThrowsError(try SigningGroups.read(invalidOffset))
    }
    private func signatureFixture(_ entitlement: [String: Any]) throws -> Data {
        let xml = try PropertyListSerialization.data(fromPropertyList: entitlement, format: .xml, options: 0)
        let total = 28 + xml.count
        var data = Data(repeating: 0, count: 48 + total)
        func put(_ value: Int, at offset: Int, big: Bool = false) {
            let shifts = big ? [24, 16, 8, 0] : [0, 8, 16, 24]
            for (index, shift) in shifts.enumerated() { data[offset + index] = UInt8((value >> shift) & 255) }
        }
        put(0xfeedfacf, at: 0); put(1, at: 16); put(16, at: 20)
        put(0x1d, at: 32); put(16, at: 36); put(48, at: 40); put(total, at: 44)
        put(0xfade0cc0, at: 48, big: true); put(total, at: 52, big: true); put(1, at: 56, big: true)
        put(5, at: 60, big: true); put(20, at: 64, big: true)
        put(0xfade7171, at: 68, big: true); put(8 + xml.count, at: 72, big: true)
        data.replaceSubrange(76..<data.count, with: xml)
        return data
    }
    func testDefaultsMatchTheRequestedKeyboard() {
        let settings = KeyboardSettings()
        XCTAssertTrue(settings.numberRow)
        XCTAssertTrue(settings.predictions)
        XCTAssertEqual(settings.autocorrect, .gentle)
        XCTAssertEqual(settings.theme, .glass)
        XCTAssertEqual(ThemeName.allCases, [.glass, .minimalLight, .minimalDark, .midnight, .purple,
                                            .sage, .lagoon, .rose, .sand, .custom])
    }
    func testAbbreviationsAndExplicitCaseStayIntact() {
        let engine = PredictionEngine()
        var state = KeyboardState()
        XCTAssertNil(engine.correction(for: "STDs", state: state, spellingGuesses: ["studs"], isMisspelled: true))
        XCTAssertEqual(engine.correction(for: "stds", state: state, spellingGuesses: ["studs"], isMisspelled: true), "STDs")
        XCTAssertTrue(engine.suggestions(prefix: "stds", previous: nil, state: state, spellingGuesses: ["studs"]).contains("STDs"))
        state.preferredForms = ["from": "from", "prism": "Prism"]
        state.protectedWords.append("from")
        XCTAssertNil(engine.correction(for: "from", state: state, spellingGuesses: ["From"], isMisspelled: false))
        XCTAssertTrue(engine.suggestions(prefix: "fro", previous: nil, state: state).contains("from"))
    }
    func testCapitalizationUsesTextAfterInsertion() {
        XCTAssertTrue(TextTools.shouldCapitalize(after: ""))
        XCTAssertTrue(TextTools.shouldCapitalize(after: "A sentence. "))
        XCTAssertTrue(TextTools.shouldCapitalize(after: "next\n"))
        XCTAssertFalse(TextTools.shouldCapitalize(after: "I typed from "))
        XCTAssertFalse(TextTools.shouldCapitalize(after: "From"))
        XCTAssertFalse(TextTools.shouldCapitalize(after: "STDs "))
    }
    func testKeyboardSetupTransferPreservesColorsAndKeyWithoutClips() throws {
        var settings = KeyboardSettings(); settings.theme = .custom; settings.customBackground = "132A45"
        let encoded = try KeyboardSetupTransfer(settings: settings, apiKey: "fixture-key").encoded()
        let decoded = try KeyboardSetupTransfer.decode(encoded)
        XCTAssertEqual(decoded.settings, settings); XCTAssertEqual(decoded.apiKey, "fixture-key")
        XCTAssertThrowsError(try KeyboardSetupTransfer.decode("not a setup"))
        let old = try JSONEncoder().encode(KeyboardState())
        let restored = try JSONDecoder().decode(KeyboardState.self, from: old)
        XCTAssertNil(restored.recentMedia); XCTAssertNil(restored.preferredForms)
    }
    func testCompleteEmojiCatalogueAndVariants() {
        XCTAssertEqual(EmojiCatalog.entries.count, 3944)
        XCTAssertEqual(Set(EmojiCatalog.entries.map(\.symbol)).count, 3944)
        let accessible = Set(EmojiCatalog.baseEntries.flatMap { [$0.symbol] + EmojiCatalog.skinVariants(for: $0.symbol) })
        XCTAssertEqual(accessible, Set(EmojiCatalog.entries.map(\.symbol)))
        for symbol in ["🩷", "🫩", "🫨", "🇰🇪", "🏳️‍🌈", "🧑‍🦽‍➡️", "🧑🏿‍⚕️", "🫱🏽‍🫲🏻"] {
            XCTAssertNotNil(EmojiCatalog.bySymbol[symbol], "Missing \(symbol)")
        }
        XCTAssertTrue(EmojiCatalog.matching("pink heart").contains { $0.symbol == "🩷" })
        XCTAssertTrue(EmojiCatalog.matching("flag kenya").contains { $0.symbol == "🇰🇪" })
        XCTAssertTrue(EmojiCatalog.skinVariants(for: "🧑‍⚕️").contains("🧑🏿‍⚕️"))
    }
    func testPreviewStaysAboveEveryKeyboardRow() {
        let bounds = CGRect(x: 0, y: 0, width: 390, height: 310)
        for y in [75.0, 116, 170, 224] {
            for x in [0.0, 175, 351] {
                let key = CGRect(x: x, y: y, width: 39, height: 50)
                let preview = KeyPreviewLayout.frame(key: key, bounds: bounds, width: 55)
                XCTAssertLessThan(preview.maxY, key.minY)
                XCTAssertTrue(bounds.contains(preview))
            }
        }
    }
    func testGiphyChoosesMovingPreviewBeforeStill() throws {
        let json = #"{"data":[{"id":"motion","images":{"fixed_width_small":{"url":"https://media.giphy.com/100w.gif"},"fixed_width_small_still":{"url":"https://media.giphy.com/100w_s.gif"},"original":{"url":"https://media.giphy.com/original.gif"}}}]}"#
        for sticker in [false, true] {
            let item = try XCTUnwrap(GiphyPayload.decode(Data(json.utf8), stickers: sticker).first)
            XCTAssertEqual(item.previewURL.lastPathComponent, "100w.gif")
            XCTAssertEqual(item.originalURL.lastPathComponent, "original.gif")
        }
    }
    func testGiphyPayloadParsesSearchAndStickerFixtures() throws {
        let json = #"{"data":[{"id":"fixture123","title":"Hello","username":"creator","images":{"fixed_width_small_still":{"url":"https://media.giphy.com/media/fixture123/100_s.gif"},"downsized":{"url":"https://media.giphy.com/media/fixture123/giphy.gif"}}}]}"#
        let items = try GiphyPayload.decode(Data(json.utf8), stickers: true)
        XCTAssertEqual(items.count, 1); XCTAssertTrue(items[0].isSticker)
        XCTAssertEqual(items[0].attribution, "@creator")
        XCTAssertEqual(try GiphyPayload.decode(Data(#"{"data":[]}"#.utf8), stickers: false), [])
    }
    func testCurrentAndPreviousWords() {
        XCTAssertEqual(TextTools.currentWord(in: "I don't kn"), "kn")
        XCTAssertEqual(TextTools.previousWord(in: "I don't kn"), "don't")
        XCTAssertEqual(TextTools.currentWord(in: "Hello 👋 "), "")
        XCTAssertEqual(TextTools.previousWord(in: "hello "), "hello")
        XCTAssertNil(TextTools.previousWord(in: "hello"))
    }
    func testCaseAndApostrophes() {
        XCTAssertEqual(TextTools.normalized("DON’T"), "don't")
        XCTAssertEqual(TextTools.applyingCase(of: "Helo", to: "hello"), "Hello")
        XCTAssertEqual(TextTools.applyingCase(of: "HELLO", to: "hello"), "HELLO")
    }
    func testAdjacentTranspositionIsOneEdit() {
        XCTAssertEqual(PredictionEngine.editDistance("teh", "the"), 1)
        XCTAssertEqual(PredictionEngine.editDistance("", "hello"), 5)
        XCTAssertEqual(PredictionEngine.editDistance("hello", "hello"), 0)
        XCTAssertEqual(PredictionEngine.editDistance("cat", "cats"), 1)
    }
    func testGentleCorrectionOfAnObviousTypo() {
        let result = PredictionEngine().correction(for: "teh", state: KeyboardState(), spellingGuesses: ["the"], isMisspelled: true)
        XCTAssertEqual(result, "the")
    }
    func testCorrectionDoesNotChangeKnownWords() {
        XCTAssertNil(PredictionEngine().correction(for: "cat", state: KeyboardState(), spellingGuesses: ["car"], isMisspelled: false))
        XCTAssertNil(PredictionEngine().correction(for: "cat", state: KeyboardState(), spellingGuesses: ["car"], isMisspelled: true))
    }
    func testCorrectionKeepsProtectedSlangAndLearnedWords() {
        var state = KeyboardState()
        state.protectedWords.append("helloo")
        state.learnedWords["heyyy"] = 1
        let engine = PredictionEngine()
        XCTAssertNil(engine.correction(for: "helloo", state: state, spellingGuesses: ["hello"], isMisspelled: true))
        XCTAssertNil(engine.correction(for: "heyyy", state: state, spellingGuesses: ["hey"], isMisspelled: true))
    }
    func testCorrectionSwitchAndUppercaseAbbreviations() {
        var state = KeyboardState(); state.settings.autocorrect = .off
        XCTAssertNil(PredictionEngine().correction(for: "teh", state: state, spellingGuesses: ["the"], isMisspelled: true))
        state.settings.autocorrect = .standard
        XCTAssertNil(PredictionEngine().correction(for: "TEH", state: state, spellingGuesses: ["the"], isMisspelled: true))
    }
    func testStandardAllowsTwoEditsInLongWords() {
        var state = KeyboardState()
        let engine = PredictionEngine()
        XCTAssertNil(engine.correction(for: "keybrd", state: state, spellingGuesses: ["keyboard"], isMisspelled: true))
        state.settings.autocorrect = .standard
        XCTAssertEqual(engine.correction(for: "keybrd", state: state, spellingGuesses: ["keyboard"], isMisspelled: true), "keyboard")
    }
    func testCorrectionUsesCloseSecondGuessAndOfflineFallback() {
        let engine = PredictionEngine()
        let state = KeyboardState()
        XCTAssertEqual(engine.correction(for: "teh", state: state, spellingGuesses: ["technology", "the"], isMisspelled: true), "the")
        XCTAssertEqual(engine.correction(for: "teh", state: state, spellingGuesses: [], isMisspelled: true), "the")
        XCTAssertEqual(engine.correction(for: "wj at".replacingOccurrences(of: " ", with: ""), state: state, spellingGuesses: ["what"], isMisspelled: true), "what")
    }

    func testLearningAndNextWordPrediction() {
        var state = KeyboardState()
        state.learn("purple", after: "favorite")
        state.learn("purple", after: "favorite")
        XCTAssertEqual(state.learnedWords["purple"], 2)
        XCTAssertEqual(state.nextWords["favorite"]?["purple"], 2)
        XCTAssertEqual(PredictionEngine().suggestions(prefix: "", previous: "favorite", state: state).first, "purple")
    }
    func testEnglishPronounAndContractionsRespectProtection() {
        let engine = PredictionEngine()
        var state = KeyboardState()
        XCTAssertEqual(engine.correction(for: "i", state: state, spellingGuesses: [], isMisspelled: false), "I")
        XCTAssertEqual(engine.correction(for: "dont", state: state, spellingGuesses: [], isMisspelled: true), "don't")
        state.protectedWords.append("dont")
        XCTAssertNil(engine.correction(for: "dont", state: state, spellingGuesses: [], isMisspelled: true))
    }
    func testClipboardTotalLimitAndUnicodeByteCount() {
        var state = KeyboardState()
        XCTAssertFalse(state.canSaveClip(""))
        XCTAssertFalse(state.canSaveClip(String(repeating: "💜", count: 6_000)))
        for _ in 0..<100 { state.clips.append(SavedClip(text: String(repeating: "a", count: 20_000))) }
        XCTAssertFalse(state.canSaveClip("x"))
        state.clips.removeLast()
        XCTAssertTrue(state.canSaveClip("hello"))
    }
    func testNoLearningWhenDisabledAndNoLearningOfNumericIDs() {
        var state = KeyboardState(); state.settings.learning = false
        state.learn("hello", after: "say")
        XCTAssertTrue(state.learnedWords.isEmpty)
        state.settings.learning = true
        state.learn("pass1234", after: nil)
        state.learn("user@example.com", after: nil)
        XCTAssertTrue(state.learnedWords.isEmpty)
    }
    func testBlockedWordsStayOutOfSuggestions() {
        var state = KeyboardState(); state.blockedWords = ["hello"]
        XCTAssertFalse(PredictionEngine().suggestions(prefix: "hel", previous: nil, state: state, completions: ["hello"], spellingGuesses: ["hello"]).contains("hello"))
    }
    func testBackupRoundTripPreservesAllUserData() throws {
        var state = KeyboardState()
        state.settings.theme = .purple; state.settings.numberRow = false
        state.learn("prism", after: "hello")
        state.clips = [SavedClip(text: "Reusable text", pinned: true)]
        state.recentEmoji = ["💜"]
        let backup = BackupDocument(state: state)
        let encoded = try JSONEncoder().encode(backup)
        let restored = try JSONDecoder().decode(BackupDocument.self, from: encoded).validated()
        XCTAssertEqual(restored.state.settings, state.settings)
        XCTAssertEqual(restored.state.learnedWords, state.learnedWords)
        XCTAssertEqual(restored.state.clips, state.clips)
        XCTAssertEqual(restored.state.recentEmoji, state.recentEmoji)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("apiKey"))
    }
    func testBackupRejectsNewerVersions() {
        var backup = BackupDocument(state: KeyboardState()); backup.version = 999
        XCTAssertThrowsError(try backup.validated())
    }
    func testBackupRejectsOutOfBoundsSettingsAndColors() {
        var backup = BackupDocument(state: KeyboardState())
        backup.state.settings.keyboardHeight = 10_000
        XCTAssertThrowsError(try backup.validated())
        backup.state.settings.keyboardHeight = 290
        backup.state.settings.customText = "not-a-color"
        XCTAssertThrowsError(try backup.validated())
    }
    func testBackupRejectsPathTraversalAndMissingSticker() {
        var state = KeyboardState()
        state.stickers = [PersonalSticker(name: "bad", fileName: "../state.json", typeIdentifier: "public.png")]
        XCTAssertThrowsError(try BackupDocument(state: state, stickerFiles: ["../state.json": Data([1])]).validated())
        state.stickers = [PersonalSticker(name: "missing", fileName: "image.png", typeIdentifier: "public.png")]
        XCTAssertThrowsError(try BackupDocument(state: state).validated())
    }
    func testBackupsStoreFavoriteIDsWithoutMediaURLs() throws {
        var state = KeyboardState()
        state.favoriteMedia = [GiphyFavorite(id: "abc123", title: "Example", isSticker: false)]
        let data = try JSONEncoder().encode(BackupDocument(state: state).validated())
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("previewURL"))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("originalURL"))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("https://"))
        XCTAssertFalse(TextTools.isGiphyURL(URL(string: "https://giphy.com.example.org/x")!))
        XCTAssertFalse(TextTools.isGiphyURL(URL(string: "http://media.giphy.com/x")!))
        XCTAssertTrue(TextTools.isGiphyURL(URL(string: "https://media2.giphy.com/x.gif")!))
    }
    func testBackupRejectsOversizedClipboard() {
        var state = KeyboardState(); state.clips = [SavedClip(text: String(repeating: "x", count: 20_001))]
        XCTAssertThrowsError(try BackupDocument(state: state).validated())
    }
    func testSwipeDecodesARecognizablePath() {
        let centers: [Character: GesturePoint] = ["c": .init(x: 0.2, y: 0.3), "a": .init(x: 0.1, y: 0.2), "t": .init(x: 0.5, y: 0.1), "r": .init(x: 0.4, y: 0.1)]
        let path = [centers["c"]!, centers["a"]!, centers["t"]!]
        XCTAssertEqual(SwipeDecoder().candidates(path: path, centers: centers, words: ["cat", "car"]).first, "cat")
        XCTAssertTrue(SwipeDecoder().candidates(path: [], centers: centers, words: ["cat"]).isEmpty)
    }
    func testCommonDictionaryHasNoDuplicateWords() {
        XCTAssertGreaterThan(EnglishWords.common.count, 1_000)
        XCTAssertEqual(Set(EnglishWords.common).count, EnglishWords.common.count)
    }
}
