import SwiftUI
import UniformTypeIdentifiers
import UIKit
import ImageIO

@MainActor
final class AppModel: ObservableObject {
    let store = SharedStore()
    @Published var state = KeyboardState()
    @Published var message: String?
    @Published var apiKey = ""

    private var revision = ""
    private var lastSavedKey = ""
    init() {
        reload()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let reader = SharedStore()
            do {
                try reader.migrateLocalDataIfNeeded()
                try reader.initializePreferenceSync()
                DispatchQueue.main.async { [weak self] in self?.refreshIfChanged() }
            } catch {
                let detail = error.localizedDescription
                DispatchQueue.main.async { [weak self] in self?.message = detail }
            }
        }
    }
    func refreshIfChanged() {
        guard store.revision != revision else { return }
        reload()
    }
    func reload() {
        let incomingRevision = store.revision
        state = store.load()
        let saved = store.apiKey
        if apiKey == lastSavedKey { apiKey = saved }
        lastSavedKey = saved
        revision = incomingRevision
        if let error = store.lastError { message = error }
    }
    func editKey(_ value: String) {
        apiKey = value
        store.apiKey = value
        if let error = store.lastError { message = error; return }
        lastSavedKey = store.apiKey
    }
    func syncAll() {
        guard store.sharedContainerAvailable || store.preferenceGroup != nil else {
            message = "Saved on this device. Prism needs a common App Group for the app and keyboard. Check app and keyboard sharing below."
            return
        }
        do {
            try store.migrateLocalDataIfNeeded()
            try store.requestSync()
            reload()
            message = store.lastError ?? (store.sharedContainerAvailable ? "Shared data refreshed." : "Theme, colors and number row refreshed.")
        } catch { message = error.localizedDescription }
    }
    func change(_ action: (inout KeyboardState) -> Void) {
        if !store.update(action) { message = store.lastError ?? "Your change couldn't be saved." }
        let saveError = store.lastError
        reload()
        if let saveError { message = saveError }
    }
    func setting<T>(_ path: WritableKeyPath<KeyboardSettings, T>) -> Binding<T> {
        Binding(get: { self.state.settings[keyPath: path] }, set: { value in self.change { $0.settings[keyPath: path] = value } })
    }
}

@main
struct PrismKeyboardApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var phase
    private let refresh = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("PRISM_ANIMATION_FIXTURE") {
                AnimationPreviewFixture()
            } else {
                appContent
            }
            #else
            appContent
            #endif
        }
    }
    private var appContent: some View {
            TabView {
                SetupView().tabItem { Label("Keyboard", systemImage: "keyboard") }
                ThemesView().tabItem { Label("Themes", systemImage: "paintpalette") }
                LibraryView().tabItem { Label("Saved", systemImage: "tray") }
                SettingsView().tabItem { Label("Settings", systemImage: "slider.horizontal.3") }
            }
            .tint(Color(UIColor(hex: "8D62D9")))
            .environmentObject(model)
            .alert("Prism", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
                Button("OK", role: .cancel) { model.message = nil }
            } message: { Text(model.message ?? "") }
            .onReceive(refresh) { _ in if phase == .active { model.refreshIfChanged() } }
            .onChange(of: phase) { value in if value == .active { model.reload() } }
    }
}

struct SetupView: View {
    @EnvironmentObject private var model: AppModel
    @State private var sample = ""
    @FocusState private var typing: Bool
    var body: some View {
        NavigationStack {
            List {
                Section("Try it here") {
                    TextField("Tap here to type…", text: $sample, axis: .vertical)
                        .lineLimit(2...5).focused($typing)
                        .frame(maxWidth: .infinity, minHeight: 56, alignment: .topLeading)
                        .contentShape(Rectangle())
                        .simultaneousGesture(TapGesture().onEnded { typing = true })
                        .accessibilityIdentifier("prism.typing-test")
                }
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Image(systemName: "square.stack.3d.up.fill").font(.system(size: 38)).foregroundStyle(.purple)
                        Text("Your words. Your keyboard.").font(.title2.bold())
                        Text("A personal English keyboard with themes, saved clips and portable backups.").foregroundStyle(.secondary)
                    }.padding(.vertical, 12)
                    Button { typing = true } label: {
                        KeyboardPreview(settings: model.state.settings).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).listRowBackground(Color.clear)
                    .accessibilityLabel("Try the keyboard").accessibilityIdentifier("prism.typing-preview")
                }
                Section("What stays on your phone") {
                    Text("Typing suggestions and learned words are processed locally. GIPHY receives only the GIF or sticker searches you choose to make. Prism doesn't upload your conversations.")
                    Text("Apple's keyboard still appears for secure fields, and some apps choose to allow only Apple's keyboard.").foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Prism")
        }
    }
}

struct ThemesView: View {
    @EnvironmentObject private var model: AppModel
    @State private var preview: ThemeName = .glass
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    KeyboardPreview(settings: previewSettings)
                    HStack {
                        VStack(alignment: .leading) {
                            Text(preview.title).font(.title2.bold())
                            Text("Solid keys with clear press feedback").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(model.state.settings.theme == preview ? "Applied" : "Apply") { model.change { $0.settings.theme = preview } }
                            .buttonStyle(.borderedProminent).disabled(model.state.settings.theme == preview)
                    }
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        ForEach(ThemeName.allCases) { theme in
                            Button { preview = theme; model.change { $0.settings.theme = theme } } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    KeyboardPreview(settings: settings(for: theme)).frame(height: 165).clipped()
                                    HStack { Text(theme.title).font(.subheadline.weight(.semibold)); Spacer(); if preview == theme { Image(systemName: "checkmark.circle.fill") } }
                                }.padding(8).background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
                            }.buttonStyle(.plain)
                                .accessibilityIdentifier("prism.app-theme." + theme.rawValue)
                                .accessibilityValue(model.state.settings.theme == theme ? "Selected" : "")
                        }
                    }
                    if preview == .custom {
                        VStack(spacing: 14) {
                            colorPicker("Background", path: \.customBackground)
                            colorPicker("Keys", path: \.customKey)
                            colorPicker("Letters", path: \.customText)
                            colorPicker("Accent", path: \.customAccent)
                        }.padding().background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
                    }
                    Toggle("Show number row", isOn: model.setting(\.numberRow))
                    if model.store.preferenceGroup != nil {
                        Text("Theme, colors and number row sync when Prism has Full Access.").font(.caption).foregroundStyle(.secondary)
                    } else if !model.store.sharedContainerAvailable {
                        Text("Saved in Prism. To apply these colors to the keyboard, your installer must sign both with matching App Group permissions. Check Settings → Automatic sync.").font(.caption).foregroundStyle(.secondary)
                    }
                }.padding()
            }
            .navigationTitle("Themes")
            .onAppear { preview = model.state.settings.theme }
        }
    }
    private var previewSettings: KeyboardSettings { settings(for: preview) }
    private func settings(for theme: ThemeName) -> KeyboardSettings {
        var settings = model.state.settings; settings.theme = theme; return settings
    }
    private func colorPicker(_ title: String, path: WritableKeyPath<KeyboardSettings, String>) -> some View {
        ColorPicker(title, selection: Binding(get: {
            Color(UIColor(hex: model.state.settings[keyPath: path]))
        }, set: { color in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
            let hex = String(format: "%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
            model.change { $0.settings[keyPath: path] = hex; $0.settings.theme = .custom }
        }), supportsOpacity: false)
    }
}

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var newWord = ""
    @State private var showReset = false
    var body: some View {
        NavigationStack {
            Form {
                Section("Enable Prism") {
                    Label("Open Settings → General → Keyboard → Keyboards.", systemImage: "1.circle")
                    Label("Tap Add New Keyboard, then choose Prism.", systemImage: "2.circle")
                    Label("Select Prism and enable Allow Full Access for saved data and GIF search.", systemImage: "3.circle")
                    Label("Hold the globe key while typing and choose Prism.", systemImage: "4.circle")
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
                Section("Automatic sync") {
                    Label(model.store.sharedContainerAvailable ? "Shared storage available" : (model.store.preferenceGroup != nil ? "Theme and number row sync available" : "Shared storage unavailable"), systemImage: model.store.sharedContainerAvailable ? "checkmark.circle" : "exclamationmark.triangle")
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("prism.app-sync.status")
                    Text(model.store.sharedContainerAvailable
                         ? "Settings and saved items refresh automatically between Prism and its keyboard. Enable Allow Full Access for keyboard saves."
                         : model.store.preferenceGroup != nil ? "Theme, colors and number row sync with the keyboard. Saved clips and your GIPHY key use private storage." : "The app cannot currently open the shared folder used for keyboard data. This can be a configuration or signing issue. Existing app and keyboard data is kept. Use the sharing check below to inspect this installation.")
                        .font(.footnote)
                    Button { model.syncAll() } label: { Label(model.store.preferenceGroup != nil ? "Refresh keyboard appearance" : "Sync All", systemImage: "arrow.triangle.2.circlepath") }
                        .accessibilityIdentifier("prism.sync.all")
                    NavigationLink("Check app and keyboard sharing") { SharingDetailsView() }
                }
                Section {
                    Toggle("Show number row", isOn: model.setting(\.numberRow))
                    Toggle("Show predictions", isOn: model.setting(\.predictions))
                    Picker("Autocorrect", selection: model.setting(\.autocorrect)) { ForEach(CorrectionMode.allCases) { Text($0.title).tag($0) } }
                    Toggle("Automatic capitals", isOn: model.setting(\.autoCapitalization))
                    Toggle("Double-space for a period", isOn: model.setting(\.doubleSpacePeriod))
                    Toggle("Learn from my typing", isOn: model.setting(\.learning))
                    Toggle("Swipe typing (experimental)", isOn: model.setting(\.swipeTyping))
                } header: { Text("Typing") } footer: {
                    Text("Gentle fixes close spelling mistakes. Standard allows larger corrections in longer words. Swipe typing uses a small offline dictionary and needs device testing.")
                }
                Section("Size & feedback") {
                    Text("Keyboard height: \(Int(model.state.settings.keyboardHeight))")
                    Slider(value: model.setting(\.keyboardHeight), in: 270...380, step: 10)
                    Text("The number row uses a minimum height of 310 to keep letter keys comfortable.").font(.caption).foregroundStyle(.secondary)
                    Toggle("Key sounds", isOn: model.setting(\.keySounds))
                    Toggle("Haptic feedback", isOn: model.setting(\.haptics))
                }
                Section {
                    HStack {
                        TextField("Slang, nickname or abbreviation", text: $newWord).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Add") { addWord() }.disabled(newWord.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    ForEach(model.state.protectedWords, id: \.self) { word in
                        HStack { Text(model.state.preferredForms?[word] ?? word); Spacer(); Button { model.change { $0.forgetProtection(word) } } label: { Image(systemName: "minus.circle").foregroundStyle(.red) } }
                    }
                } header: { Text("Words to keep exactly as typed") } footer: { Text("Prism won't autocorrect these words. Long-press a typing suggestion to remove it from future predictions.") }
                Section("GIFs & stickers") {
                    SecureField("GIPHY API key", text: Binding(get: { model.apiKey }, set: { model.editKey($0) })).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Text(model.apiKey.isEmpty ? "Paste your key to save it." : (model.store.sharedContainerAvailable ? "Saved to shared storage." : "Saved in this app. Check Automatic sync for keyboard access."))
                        .font(.caption).foregroundStyle(.secondary)
                    Link("Get a GIPHY API key", destination: URL(string: "https://developers.giphy.com/dashboard/")!)
                    Text("GIPHY powers GIF and sticker search. A personal beta key has request limits. Your key is excluded from exported backups.").font(.footnote).foregroundStyle(.secondary)
                }
                NavigationLink("Learned words (\(model.state.learnedWords.count))") { LearnedWordsView() }
                Section {
                    Button("Reset learned words…", role: .destructive) { showReset = true }
                } footer: { Text("Saved clips, protected words and themes are kept.") }
            }
            .navigationTitle("Settings")
            .confirmationDialog("Reset your learned words and next-word history?", isPresented: $showReset, titleVisibility: .visible) {
                Button("Reset learned words", role: .destructive) { model.change { $0.learnedWords = [:]; $0.nextWords = [:]; $0.chosenCorrections = nil } }
            }
        }
    }
    private func addWord() {
        let word = TextTools.normalized(newWord.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !word.isEmpty, word.count <= 40, word.allSatisfy({ $0.isLetter || $0 == "'" }) else {
            model.message = "Use a word of up to 40 letters, with optional apostrophes."; return
        }
        let entered = newWord.trimmingCharacters(in: .whitespacesAndNewlines)
        model.change { $0.keepSpelling(entered, rememberCase: true) }
        newWord = ""
    }
}

struct LearnedWordsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var query = ""
    private var words: [String] { model.state.learnedWords.keys.sorted().filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) } }
    var body: some View {
        List {
            ForEach(words, id: \.self) { word in
                HStack {
                    Text(word); Spacer()
                    Button("Keep spelling") { model.change { if !$0.protectedWords.contains(word) { $0.protectedWords.append(word) } } }.font(.caption)
                }
            }.onDelete { offsets in
                let removed = offsets.map { words[$0] }
                model.change { state in for word in removed { state.learnedWords.removeValue(forKey: word) } }
            }
            if !model.state.blockedWords.isEmpty {
                Section("Hidden suggestions") {
                    ForEach(model.state.blockedWords, id: \.self) { word in
                        HStack { Text(word); Spacer(); Button("Allow") { model.change { $0.blockedWords.removeAll { $0 == word } } } }
                    }
                }
            }
        }.searchable(text: $query).navigationTitle("Learned words")
    }
}

struct BackupFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data = Data()) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct LibraryView: View {
    @EnvironmentObject private var model: AppModel
    @State private var backupFile = BackupFile()
    @State private var exporting = false
    @State private var importingBackup = false
    @State private var importingImage = false
    @State private var pendingBackup: Data?
    @State private var confirmingRestore = false
    var body: some View {
        NavigationStack {
            List {
                Section("Clipboard History") {
                    NavigationLink {
                        ClipboardHistoryView()
                    } label: {
                        Label {
                            HStack {
                                Text("Clipboard History")
                                Spacer()
                                Text("\(model.state.clips.count)").foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "clipboard") }
                    }.accessibilityIdentifier("prism.history.open")
                    Text("View saved clips, select several to delete, or clear your history.").font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    Button("Import a PNG, JPEG or GIF") { importingImage = true }
                    ForEach(model.state.stickers) { sticker in
                        HStack {
                            if let image = UIImage(contentsOfFile: model.store.stickerDirectory.appendingPathComponent(sticker.fileName).path) {
                                Image(uiImage: image).resizable().scaledToFit().frame(width: 46, height: 46)
                            }
                            Text(sticker.name).lineLimit(1)
                            Spacer()
                            Button(role: .destructive) {
                                model.change { $0.stickers.removeAll { $0.id == sticker.id } }
                                if !model.state.stickers.contains(where: { $0.id == sticker.id }) {
                                    try? FileManager.default.removeItem(at: model.store.stickerDirectory.appendingPathComponent(sticker.fileName))
                                }
                            } label: { Image(systemName: "trash") }
                        }
                    }
                } header: { Text("My stickers") } footer: { Text("Up to 100 personal stickers, 5 MB each and 30 MB total. Images are copied from the keyboard, then pasted into apps that accept them.") }
                Section("Backup & restore") {
                    Button("Export backup to Files") {
                        do { backupFile = BackupFile(data: try model.store.makeBackup()); exporting = true }
                        catch { model.message = error.localizedDescription }
                    }
                    Button("Import a Prism backup") { importingBackup = true }
                    Text("Includes learned words, protected words, clips, themes, recent emoji, favorite GIF references and your imported stickers. Keep a copy outside Prism's own folder so it survives deleting Prism.").font(.footnote).foregroundStyle(.secondary)
                    Text("The backup is a readable JSON file containing your saved items. Store it somewhere private. Voice recordings and the GIPHY API key are excluded.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Saved")
            .fileExporter(isPresented: $exporting, document: backupFile, contentType: .json, defaultFilename: "Prism-Backup-\(Date().formatted(.iso8601.year().month().day().dateSeparator(.dash)))") { result in
                switch result {
                case .success: model.message = "Backup exported. You can restore it after reinstalling Prism."
                case .failure(let error): model.message = error.localizedDescription
                }
            }
            .fileImporter(isPresented: $importingBackup, allowedContentTypes: [.json]) { result in
                do {
                    let url = try result.get()
                    let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size <= 45_000_000 else { throw BackupError.tooLarge }
                    let data = try Data(contentsOf: url)
                    let backup = try JSONDecoder().decode(BackupDocument.self, from: data).validated()
                    for image in backup.stickerFiles.values { try validateImage(image) }
                    pendingBackup = data; confirmingRestore = true
                } catch { model.message = error.localizedDescription }
            }
            .fileImporter(isPresented: $importingImage, allowedContentTypes: [.png, .jpeg, .gif]) { result in
                do {
                    let url = try result.get()
                    let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size <= 5_000_000 else { throw GiphyError.tooLarge }
                    let data = try Data(contentsOf: url); try validateImage(data)
                    guard let type = CGImageSourceCreateWithData(data as CFData, nil).flatMap({ CGImageSourceGetType($0) }) else { throw BackupError.invalidFile }
                    let typeString = type as String
                    let suffix = typeString == UTType.gif.identifier ? "gif" : (typeString == UTType.png.identifier ? "png" : "jpg")
                    try model.store.saveSticker(data: data, name: url.deletingPathExtension().lastPathComponent, type: typeString, fileExtension: suffix)
                    model.reload()
                } catch { model.message = error.localizedDescription }
            }
            .confirmationDialog("Replace your current Prism data with this backup?", isPresented: $confirmingRestore, titleVisibility: .visible) {
                Button("Restore backup", role: .destructive) {
                    defer { pendingBackup = nil }
                    do { if let data = pendingBackup { try model.store.restoreBackup(data); model.reload(); model.message = "Your Prism backup was restored." } }
                    catch { model.message = error.localizedDescription }
                }
                Button("Cancel", role: .cancel) { pendingBackup = nil }
            } message: { Text("Export your current data first if you want to keep it.") }
        }
    }
    private func validateImage(_ data: Data) throws {
        guard data.count <= 5_000_000, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 4096, height <= 4096,
              let sourceType = CGImageSourceGetType(source),
              [UTType.png.identifier, UTType.jpeg.identifier, UTType.gif.identifier].contains(sourceType as String) else { throw BackupError.invalidFile }
    }
}
