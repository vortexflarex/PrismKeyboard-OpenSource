import SwiftUI
import UIKit
import ImageIO

struct ClipsPanel: View {
    let clips: [SavedClip]
    let fullAccess: Bool
    let sharedStorage: Bool
    let insert: (String) -> Void
    let saveCopied: (String) -> Void
    let delete: (UUID) -> Void
    let clear: () -> Void
    @State private var confirmingClear = false
    let palette: KeyboardPalette
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Clipboard").font(.headline)
                Spacer()
                if !clips.isEmpty {
                    Button { confirmingClear = true } label: { Image(systemName: "trash") }
                        .accessibilityLabel("Clear saved clips").disabled(!fullAccess)
                }
                PasteButton(payloadType: String.self) { strings in
                    if let text = strings.first { saveCopied(text) }
                }
                .accessibilityIdentifier("prism.clipboard.paste")
                .disabled(!fullAccess)
            }
            Text("Tap a clip to insert. Hold a clip to delete.").font(.caption)
            if fullAccess && !sharedStorage { Text("Clips are saved on this keyboard. You can check shared storage in Prism Settings.").font(.caption2) }
            if !fullAccess { Text("Enable Allow Full Access to save copied text.").font(.footnote) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 7) {
                    ForEach(clips.sorted { $0.pinned && !$1.pinned }) { clip in
                        Button { insert(clip.text) } label: {
                            HStack(alignment: .top) {
                                if clip.pinned { Image(systemName: "pin.fill").font(.caption) }
                                Text(clip.text).lineLimit(3).font(.system(size: 14)); Spacer(minLength: 0)
                            }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(Color(palette.key), in: RoundedRectangle(cornerRadius: 9))
                        }.buttonStyle(.plain)
                        .accessibilityIdentifier("prism.clip." + clip.id.uuidString)
                        .contextMenu {
                            Button("Delete clip", role: .destructive) { delete(clip.id) }
                                .disabled(!fullAccess)
                        }
                    }
                    if clips.isEmpty { Text("Copy text in any app, then return here and tap Paste. The button is available when text can be pasted.").font(.footnote).padding(.vertical, 16) }
                }
            }
        }.foregroundStyle(Color(palette.text))
        .confirmationDialog("Delete all saved clips?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Delete all clips", role: .destructive, action: clear)
        }
    }
}

struct MediaPanel: View {
    let stickers: Bool
    let selectKind: (Bool) -> Void
    let query: String
    let apiKey: String
    let fullAccess: Bool
    let recent: [GiphyFavorite]
    let personal: [PersonalSticker]
    let stickerDirectory: URL
    let palette: KeyboardPalette
    let search: () -> Void
    let copy: (GiphyItem) -> Void
    let copyPersonal: (PersonalSticker) -> Void
    @State private var results: [GiphyItem] = []
    @State private var recentItems: [GiphyItem] = []
    @State private var loading = false
    @State private var error: String?
    @State private var nextOffset = 0
    @State private var more = true
    @State private var requestID = UUID()

    var body: some View {
        VStack(spacing: 4) {
            Picker("Media type", selection: Binding(get: { stickers }, set: selectKind)) {
                Text("GIFs").tag(false); Text("Stickers").tag(true)
            }.pickerStyle(.segmented).accessibilityIdentifier("prism.media.kind")
            Button(action: search) {
                Label(query.isEmpty ? "Search" : query, systemImage: "magnifyingglass")
                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).padding(7)
            }.background(Color(palette.key), in: RoundedRectangle(cornerRadius: 8))
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                GeometryReader { geometry in
                    HStack(alignment: .top, spacing: 6) {
                        VStack(spacing: 3) {
                            Text("Recent").font(.caption2.bold()).frame(maxWidth: .infinity, alignment: .leading)
                            ScrollView {
                                LazyVGrid(columns: [GridItem(.flexible())], spacing: 5) {
                                    ForEach(recentItems) { item in tile(item) }
                                    if stickers {
                                        ForEach(personal) { sticker in
                                            Button { copyPersonal(sticker) } label: {
                                                VStack {
                                                    if let image = MediaThumbnail.local(stickerDirectory.appendingPathComponent(sticker.fileName)) {
                                                        Image(uiImage: image).resizable().scaledToFit().frame(height: 58)
                                                    }
                                                    Text(sticker.name).font(.caption2).lineLimit(1)
                                                }
                                            }.buttonStyle(.plain)
                                        }
                                    }
                                }
                                if recentItems.isEmpty && (!stickers || personal.isEmpty) {
                                    Text(stickers ? "Recent stickers appear here." : "Recent GIFs appear here.").font(.caption2).padding(.vertical, 12)
                                }
                            }.accessibilityIdentifier("prism.media.recent")
                        }.frame(width: max(0, (geometry.size.width - 18) / 4))
                        resultGrid
                    }
                }
            } else {
                resultGrid
            }
            HStack {
                Text("Tap to copy, then paste.").font(.system(size: 9))
                Spacer()
                if let logo = UIImage(named: "PoweredByGIPHY") {
                    Image(uiImage: logo).resizable().scaledToFit().frame(width: 82, height: 15).accessibilityLabel("Powered by GIPHY")
                }
            }
        }.foregroundStyle(Color(palette.text))
        .task(id: query + String(stickers) + apiKey + String(fullAccess)) {
            await load(reset: true)
            if query.isEmpty { await loadRecent() }
        }
    }
    private var resultGrid: some View {
        VStack(spacing: 3) {
            Text(query.isEmpty ? "Trending" : "Results").font(.caption2.bold()).frame(maxWidth: .infinity, alignment: .leading)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 6), count: 3), spacing: 6) {
                    ForEach(results) { item in tile(item) }
                }
                if let error { Text(error).font(.caption2).padding(5) }
                if loading { ProgressView().tint(Color(palette.accent)) }
                if more && !results.isEmpty {
                    Button("Load more") { Task { await load(reset: false) } }
                        .font(.caption2).disabled(loading)
                        .onAppear { Task { await load(reset: false) } }
                }
            }.accessibilityIdentifier("prism.media.results")
        }.frame(maxWidth: .infinity)
    }
    private func tile(_ item: GiphyItem) -> some View {
        Button { copy(item) } label: {
            GeometryReader { box in
                let inset: CGFloat = stickers ? 6 : 2
                RemoteThumbnail(url: item.previewURL)
                    .frame(width: max(0, box.size.width - 2 * inset), height: max(0, box.size.height - 2 * inset))
                    .position(x: box.size.width / 2, y: box.size.height / 2)
            }
            .frame(height: 70)
            .background(Color(palette.key))
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color(palette.text).opacity(0.16), lineWidth: 0.75))

        }.buttonStyle(.plain).accessibilityLabel("Copy " + item.title)
        .contextMenu {
            if !item.attribution.isEmpty {
                Text("Created by " + item.attribution)
            }
            Button("Copy GIF or sticker") { copy(item) }
        }
    }
    @MainActor private func load(reset: Bool) async {
        guard fullAccess else { error = "Enable Full Access to search online."; return }
        guard reset || !loading else { return }
        let token = UUID(); requestID = token
        loading = true; error = nil
        defer { if requestID == token { loading = false } }
        if reset { results = []; nextOffset = 0; more = true }
        do {
            let items = try await GiphyClient(apiKey: apiKey).search(query, stickers: stickers, offset: nextOffset)
            try Task.checkCancellation()
            guard requestID == token else { return }
            if reset { results = items } else { results.append(contentsOf: items) }
            nextOffset += 18; more = items.count == 18 && results.count < 90
            if results.isEmpty { error = "No results. Try another search." }
        } catch is CancellationError { }
        catch { if requestID == token && !Task.isCancelled { self.error = error.localizedDescription } }
    }
    @MainActor private func loadRecent() async {
        guard fullAccess, !apiKey.isEmpty else { recentItems = []; return }
        do {
            let fetched = try await GiphyClient(apiKey: apiKey).favorites(recent, stickers: stickers)
            let byID = Dictionary(fetched.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            recentItems = recent.filter { $0.isSticker == stickers }.compactMap { byID[$0.id] }
        } catch { recentItems = [] }
    }
}


enum MediaThumbnail {
    static func local(_ url: URL) -> UIImage? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return image(data)
    }
    static func image(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 240, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        return UIImage(cgImage: thumbnail)
    }
}
