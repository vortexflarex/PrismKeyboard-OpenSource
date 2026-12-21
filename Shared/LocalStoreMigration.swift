import Foundation

extension SharedStore {
    // Each sandbox imports its own old documents once. The receipt and merged
    // state are one atomic write, so restarting cannot bring deleted clips back.
    func migrateLocalDataIfNeeded() throws {
        guard sharedContainerAvailable, canWrite, legacyRoot.standardizedFileURL != root.standardizedFileURL else { return }
        let manager = FileManager.default
        let stateFile = legacyRoot.appendingPathComponent(Self.stateFileName)
        let keyFile = legacyRoot.appendingPathComponent("giphy-key.txt")
        guard manager.fileExists(atPath: stateFile.path) || manager.fileExists(atPath: keyFile.path) else { return }
        let current = load()
        if let lastError { throw StoreError.message(lastError) }
        guard current.migratedLocalStores?.contains(origin) != true else { return }
        var local = KeyboardState()
        if manager.fileExists(atPath: stateFile.path) {
            let size = try stateFile.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 8_000_000 else { throw BackupError.tooLarge }
            local = try JSONDecoder().decode(KeyboardState.self, from: Data(contentsOf: stateFile))
        }
        let key = manager.fileExists(atPath: keyFile.path) ? try Data(contentsOf: keyFile) : nil
        let saved = update { state in
            guard state.migratedLocalStores?.contains(origin) != true else { return }
            // Prefer explicit app settings. Either import order gives the app
            // choice priority over an old keyboard-only theme.
            if state.settings == KeyboardSettings() || (origin == "app" && local.settings != KeyboardSettings() && state.initialKeyboardSettings == state.settings) {
                state.settings = local.settings
                if origin == "keyboard" { state.initialKeyboardSettings = state.settings }
            }
            if origin == "app" { state.initialKeyboardSettings = nil }
            state.clips = mergedClips(state.clips, local.clips)
            state.protectedWords = Self.union(state.protectedWords, local.protectedWords)
            state.blockedWords = Self.union(state.blockedWords, local.blockedWords)
            state.learnedWords.merge(local.learnedWords, uniquingKeysWith: max)
            for (word, followers) in local.nextWords {
                var combined = state.nextWords[word] ?? [:]
                combined.merge(followers, uniquingKeysWith: max)
                state.nextWords[word] = Dictionary(uniqueKeysWithValues: combined.sorted {
                    $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
                }.prefix(16).map { ($0.key, $0.value) })
            }
            var forms = state.preferredForms ?? [:]
            forms.merge(local.preferredForms ?? [:]) { current, imported in origin == "app" ? imported : current }
            state.preferredForms = forms
            var chosen = state.chosenCorrections ?? [:]
            chosen.merge(local.chosenCorrections ?? [:]) { current, _ in current }
            state.chosenCorrections = chosen
            state.exactCaseWords = Self.union(state.exactCaseWords ?? [], local.exactCaseWords ?? [])
            state.recentEmoji = Array(Self.union(state.recentEmoji, local.recentEmoji).prefix(40))
            func mergeMedia(_ first: [GiphyFavorite], _ second: [GiphyFavorite]) -> [GiphyFavorite] {
                var seen = Set<String>()
                return (first + second).filter { seen.insert($0.id).inserted }
            }
            state.recentMedia = Array(mergeMedia(state.recentMedia ?? [], local.recentMedia ?? []).prefix(40))
            state.favoriteMedia = mergeMedia(state.favoriteMedia, local.favoriteMedia)
            let known = Set(state.stickers.map(\.id))
            let additions = local.stickers.filter { !known.contains($0.id) }
            guard state.clips.count <= 500, state.clips.reduce(0, { $0 + $1.text.utf8.count }) <= 2_000_000,
                  state.stickers.count + additions.count <= 100, state.favoriteMedia.count <= 200,
                  state.learnedWords.count <= 8_000, state.nextWords.count <= 1_000, forms.count <= 8_000, chosen.count <= 4_000, (state.exactCaseWords?.count ?? 0) <= 8_000,
                  state.protectedWords.count <= 8_000, state.blockedWords.count <= 8_000 else {
                throw StoreError.message("The combined histories exceed Prism's storage limit. Your original items are still saved.")
            }
            if !additions.isEmpty { try manager.createDirectory(at: stickerDirectory, withIntermediateDirectories: true) }
            for var sticker in additions {
                guard TextTools.safeFileName(sticker.fileName) else { throw BackupError.invalidFile }
                let source = legacyRoot.appendingPathComponent("PersonalStickers").appendingPathComponent(sticker.fileName)
                let ext = source.pathExtension
                let name = "import-" + sticker.id.uuidString + "." + ext
                let target = stickerDirectory.appendingPathComponent(name)
                if !manager.fileExists(atPath: target.path) { try manager.copyItem(at: source, to: target) }
                sticker.fileName = name
                state.stickers.append(sticker)
            }
            if let key, !key.isEmpty {
                // Linking a complete temporary file fills a missing key without
                // overwriting one that either process has since saved or cleared.
                let target = root.appendingPathComponent("giphy-key.txt")
                if !manager.fileExists(atPath: target.path) {
                    let temp = root.appendingPathComponent(UUID().uuidString)
                    try key.write(to: temp, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                    defer { try? manager.removeItem(at: temp) }
                    do { try manager.linkItem(at: temp, to: target) }
                    catch { if !manager.fileExists(atPath: target.path) { throw error } }
                }
            }
            state.migratedLocalStores = (state.migratedLocalStores ?? []) + [origin]
        }
        if !saved { throw StoreError.message(lastError ?? "Could not import local keyboard history.") }
    }

    private static func union(_ first: [String], _ second: [String]) -> [String] {
        var seen = Set<String>()
        return (first + second).filter { seen.insert($0).inserted }
    }

    private func mergedClips(_ first: [SavedClip], _ second: [SavedClip]) -> [SavedClip] {
        var clips = first
        var ids = Set(first.map(\.id))
        for clip in second where ids.insert(clip.id).inserted {
            if let i = clips.firstIndex(where: { $0.text == clip.text }) { clips[i].pinned = clips[i].pinned || clip.pinned }
            else { clips.append(clip) }
        }
        return clips.sorted { $0.created > $1.created }
    }
}
