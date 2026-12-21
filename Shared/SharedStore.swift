import Foundation

final class SharedStore {
    static let stateFileName = "keyboard-state.json"
    let root: URL
    let sharedContainerAvailable: Bool
    var canWrite = true
    private(set) var lastError: String?
    private let manager = FileManager.default

    let sharedGroup: String?
    let preferenceGroup: String?
    private let preferencesURL: URL?
    let legacyRoot: URL
    let origin: String
    private static let configured = Bundle.main.object(forInfoDictionaryKey: "PrismAppGroup") as? String ?? "group.org.prismkeyboard.personal"
    private static let installedGroups: (hostID: String, app: [String], keyboard: [String]) = {
        let main = Bundle.main
        let isKeyboard = main.bundleURL.pathExtension == "appex"
        let host = isKeyboard ? Bundle(url: main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()) : main
        guard let host, let plugins = host.builtInPlugInsURL else { return ("", [], []) }
        let keyboard = isKeyboard ? main : ((try? FileManager.default.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil)) ?? [])
            .compactMap { Bundle(url: $0) }.first { ($0.infoDictionary?["NSExtension"] as? [String: Any])?["NSExtensionPointIdentifier"] as? String == "com.apple.keyboard-service" }
        func groups(_ bundle: Bundle?) -> [String] {
            guard let bundle else { return [] }
            if let url = bundle.executableURL, let data = try? Data(contentsOf: url, options: .mappedIfSafe),
               let signed = try? SigningGroups.read(data) { return signed }
            // A profile is only a hint when the signature format is unreadable.
            // The container URL lookup below is always the actual OS access check.
            guard let data = try? Data(contentsOf: bundle.bundleURL.appendingPathComponent("embedded.mobileprovision"), options: .mappedIfSafe) else { return [] }
            return SigningGroups.profileHints(data)
        }
        return (host.bundleIdentifier ?? "", groups(host), groups(keyboard))
    }()

    private static let installedCandidates: [String] = {
        let (hostID, appGroups, keyboardGroups) = installedGroups
        let remapped = SigningGroups.prismCandidates(configured: configured, hostID: hostID,
                                                    app: appGroups, keyboard: keyboardGroups)
        if appGroups.contains(configured) && keyboardGroups.contains(configured) { return [configured] + remapped }
        return remapped + [configured]
    }()

    // This handshake only copies a random UUID. It never selects a data store.
    private static let probeFolders: [(String, URL)] = {
        let groups = Set(installedGroups.app).intersection(installedGroups.keyboard).sorted()
        return groups.compactMap { group in
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group).map { (group, $0) }
        }
    }()
    private static let probeName = "org.prismkeyboard.personal.sharing-check"
    static func startSharingCheck(_ challenge: UUID) -> Int {
        probeFolders.filter { _, root in
            let request = root.appendingPathComponent(probeName + ".request")
            return (try? Data(challenge.uuidString.utf8).write(to: request, options: .atomic)) != nil
        }.count
    }
    static func answerSharingCheck() {
        for (_, root) in probeFolders {
            let request = root.appendingPathComponent(probeName + ".request")
            let reply = root.appendingPathComponent(probeName + ".reply")
            guard let challenge = readChallenge(request), readChallenge(reply) != challenge else { continue }
            try? Data(challenge.uuidString.utf8).write(to: reply, options: .atomic)
        }
    }
    static func sharingCheckResults(_ challenge: UUID) -> [String] {
        probeFolders.compactMap { group, root in
            readChallenge(root.appendingPathComponent(probeName + ".reply")) == challenge ? group : nil
        }
    }
    private static func readChallenge(_ url: URL) -> UUID? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let bytes = try? file.read(upToCount: 37), bytes.count == 36,
              let value = String(data: bytes, encoding: .utf8) else { return nil }
        return UUID(uuidString: value)
    }

    init() {
        let manager = FileManager.default
        legacyRoot = manager.urls(for: .documentDirectory, in: .userDomainMask).first ?? manager.temporaryDirectory
        origin = Bundle.main.bundleURL.pathExtension == "appex" ? "keyboard" : "app"
        var accepted: (String, URL)?
        #if !PRISM_TEST_LOCAL_STORAGE
        for group in Self.installedCandidates {
            if let url = manager.containerURL(forSecurityApplicationGroupIdentifier: group) { accepted = (group, url); break }
        }
        #endif
        sharedGroup = accepted?.0
        root = accepted?.1 ?? legacyRoot
        sharedContainerAvailable = accepted != nil
        #if PRISM_TEST_LOCAL_STORAGE
        preferenceGroup = nil
        preferencesURL = nil
        #else
        let preferenceContainer = accepted == nil ? Self.probeFolders.first : nil
        preferenceGroup = preferenceContainer?.0
        preferencesURL = preferenceContainer.map { Self.preferenceFile(in: $0.1) }
        #endif
    }

    // Atomic replacement changes these stamps. Poll only metadata, then read a
    // snapshot when another component has actually saved something.
    func requestSync() throws {
        if let preferencesURL, canWrite {
            try seedPreferences(at: preferencesURL)
            return
        }
        guard sharedContainerAvailable, canWrite else { throw StoreError.message("Shared storage and Full Access are required.") }
        try Data(UUID().uuidString.utf8).write(to: root.appendingPathComponent("sync-request"), options: .atomic)
    }
    var revision: String {
        var urls = [Self.stateFileName, "sync-request", "giphy-key.txt"].map { root.appendingPathComponent($0) }
        if let preferencesURL { urls.append(preferencesURL) }
        return urls.map { url in
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return "\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0):\(values?.fileSize ?? 0)"
        }.joined(separator: "|")
    }

    #if DEBUG
    // Isolated roots let persistence tests exercise two independent store clients.
    init(testRoot: URL, legacyRoot: URL? = nil, origin: String = "app", preferenceRoot: URL? = nil) {
        self.legacyRoot = legacyRoot ?? testRoot
        self.origin = origin
        sharedGroup = preferenceRoot == nil ? "group.test.prism" : nil
        root = testRoot
        sharedContainerAvailable = preferenceRoot == nil
        preferenceGroup = preferenceRoot == nil ? nil : "group.test.signer"
        preferencesURL = preferenceRoot.map(Self.preferenceFile(in:))
    }
    #endif

    private static func preferenceFile(in group: URL) -> URL {
        group.appendingPathComponent("org.prismkeyboard.personal", isDirectory: true).appendingPathComponent("preferences.json")
    }

    private func readPreferences(at url: URL) -> SharedPreferences? {
        let limit = 4096
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let bytes = try? file.read(upToCount: limit + 1), bytes.count <= limit,
              let preferences = try? JSONDecoder().decode(SharedPreferences.self, from: bytes),
              preferences.isValid else { return nil }
        return preferences
    }

    private func writePreferences(at url: URL, _ transform: (SharedPreferences?) -> SharedPreferences?) throws {
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forMerging, error: &coordinationError) { coordinated in
            guard let result = transform(readPreferences(at: coordinated)) else { return }
            do {
                guard result.isValid else { throw BackupError.invalidFile }
                try JSONEncoder().encode(result).write(to: coordinated, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } catch { writeError = error }
        }
        if let error = writeError ?? coordinationError { throw error }
    }

    func initializePreferenceSync() throws {
        guard let preferencesURL, canWrite, readPreferences(at: preferencesURL) == nil else { return }
        try seedPreferences(at: preferencesURL)
    }

    private func seedPreferences(at url: URL) throws {
        let settings = load().settings
        if let lastError { throw StoreError.message(lastError) }
        try writePreferences(at: url) { current in current == nil ? SharedPreferences(settings) : nil }
    }

    private var stateURL: URL { root.appendingPathComponent(Self.stateFileName) }
    var stickerDirectory: URL { root.appendingPathComponent("PersonalStickers", isDirectory: true) }

    func load() -> KeyboardState {
        // All writers below use atomic replacement. A reader can open one complete
        // snapshot without waiting on the coordination service during keyboard launch.
        do {
            guard manager.fileExists(atPath: stateURL.path) else {
                var state = KeyboardState()
                if let preferencesURL { readPreferences(at: preferencesURL)?.apply(to: &state.settings) }
                lastError = nil
                return state
            }
            let size = try stateURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 8_000_000 else { throw StoreError.message("Saved keyboard data exceeds the supported size.") }
            let data = try Data(contentsOf: stateURL, options: .mappedIfSafe)
            guard data.count <= 8_000_000 else { throw StoreError.message("Saved keyboard data exceeds the supported size.") }
            var state = try JSONDecoder().decode(KeyboardState.self, from: data)
            if let preferencesURL { readPreferences(at: preferencesURL)?.apply(to: &state.settings) }
            lastError = nil
            return state
        } catch {
            lastError = "Your saved data could not be read. It has been kept so it can be recovered. \(error.localizedDescription)"
            return KeyboardState()
        }
    }

    @discardableResult
    func update(_ change: (inout KeyboardState) throws -> Void) -> Bool {
        guard canWrite else { lastError = "Allow Full Access to save keyboard changes."; return false }
        var success = false
        var preferencesChange: (before: SharedPreferences, after: SharedPreferences)?
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: stateURL, options: .forMerging, error: &coordinationError) { url in
            do {
                // Read again under the same coordination to preserve writes made by the other process.
                var state = manager.fileExists(atPath: url.path)
                    ? try JSONDecoder().decode(KeyboardState.self, from: Data(contentsOf: url)) : KeyboardState()
                if let preferencesURL { readPreferences(at: preferencesURL)?.apply(to: &state.settings) }
                let before = SharedPreferences(state.settings)
                try change(&state)
                let after = SharedPreferences(state.settings)
                let data = try JSONEncoder().encode(state)
                try manager.createDirectory(at: root, withIntermediateDirectories: true)
                try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                lastError = nil
                success = true
                if before != after { preferencesChange = (before, after) }
            } catch { lastError = error.localizedDescription }
        }
        if let coordinationError { lastError = coordinationError.localizedDescription }
        if success, let preferencesURL, let change = preferencesChange {
            do {
                try writePreferences(at: preferencesURL) { current in
                    var merged = current ?? change.before
                    merged.mergeChanges(from: change.before, to: change.after)
                    return merged
                }
            } catch {
                lastError = "Saved locally. Preference sync failed: " + error.localizedDescription
            }
        }
        return success
    }

    var apiKey: String {
        get {
            let url = root.appendingPathComponent("giphy-key.txt")
            return (try? String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)) ?? ""
        }
        set {
            guard canWrite else { return }
            do {
                try manager.createDirectory(at: root, withIntermediateDirectories: true)
                try Data(newValue.trimmingCharacters(in: .whitespacesAndNewlines).utf8).write(to: root.appendingPathComponent("giphy-key.txt"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                lastError = nil
            } catch { lastError = error.localizedDescription }
        }
    }

    func makeBackup() throws -> Data {
        var state = load()
        state.migratedLocalStores = nil; state.initialKeyboardSettings = nil
        if let lastError { throw StoreError.message(lastError) }
        var files: [String: Data] = [:]
        for item in state.stickers {
            guard TextTools.safeFileName(item.fileName) else { throw BackupError.invalidFile }
            files[item.fileName] = try Data(contentsOf: stickerDirectory.appendingPathComponent(item.fileName))
        }
        let backup = try BackupDocument(state: state, stickerFiles: files).validated()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        // API credentials and voice recordings are never included.
        return try encoder.encode(backup)
    }

    func restoreBackup(_ data: Data) throws {
        guard data.count <= 45_000_000 else { throw BackupError.tooLarge }
        let backup = try JSONDecoder().decode(BackupDocument.self, from: data).validated()
        guard canWrite else { throw StoreError.message("Allow Full Access before restoring.") }
        // New filenames keep existing sticker bytes intact until the state swap succeeds.
        var restored = backup.state
        var written: [URL] = []
        try manager.createDirectory(at: stickerDirectory, withIntermediateDirectories: true)
        do {
            for index in restored.stickers.indices {
                let originalName = restored.stickers[index].fileName
                guard let image = backup.stickerFiles[originalName] else { throw BackupError.invalidFile }
                let freshName = UUID().uuidString + "." + (originalName as NSString).pathExtension
                let destination = stickerDirectory.appendingPathComponent(freshName)
                try image.write(to: destination, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                written.append(destination)
                restored.stickers[index].fileName = freshName
            }
            guard update({ state in restored.migratedLocalStores = state.migratedLocalStores; restored.initialKeyboardSettings = nil; state = restored }) else { throw StoreError.message(lastError ?? "Restore failed.") }
        } catch {
            for file in written { try? manager.removeItem(at: file) }
            throw error
        }
        let keep = Set(restored.stickers.map(\.fileName))
        for file in (try? manager.contentsOfDirectory(at: stickerDirectory, includingPropertiesForKeys: nil)) ?? [] where !keep.contains(file.lastPathComponent) {
            try? manager.removeItem(at: file)
        }
    }

    func saveSticker(data: Data, name: String, type: String, fileExtension: String) throws {
        guard canWrite else { throw StoreError.message("Allow Full Access before saving stickers.") }
        guard data.count <= 5_000_000, ["public.png", "public.jpeg", "com.compuserve.gif"].contains(type) else { throw BackupError.invalidFile }
        let current = load()
        guard lastError == nil else { throw StoreError.message(lastError!) }
        let total = current.stickers.reduce(0) { partial, sticker in
            partial + (((try? manager.attributesOfItem(atPath: stickerDirectory.appendingPathComponent(sticker.fileName).path)[.size]) as? NSNumber)?.intValue ?? 0)
        }
        guard current.stickers.count < 100, total + data.count <= 30_000_000 else { throw StoreError.message("Personal stickers are limited to 100 images and 30 MB total.") }
        let fileName = UUID().uuidString + "." + fileExtension
        try manager.createDirectory(at: stickerDirectory, withIntermediateDirectories: true)
        let destination = stickerDirectory.appendingPathComponent(fileName)
        try data.write(to: destination, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        guard update({ $0.stickers.append(PersonalSticker(name: String(name.prefix(100)), fileName: fileName, typeIdentifier: type)) }) else {
            try? manager.removeItem(at: destination)
            throw StoreError.message(lastError ?? "Sticker could not be saved.")
        }
    }
}

enum StoreError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let message) = self { return message }; return nil }
}
