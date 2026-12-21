import SwiftUI
import UIKit

struct ClipboardHistoryView: View {
    @EnvironmentObject private var model: AppModel
    @State private var draft = ""
    @State private var query = ""
    @State private var selecting = false
    @State private var selected = Set<UUID>()
    @State private var pendingDeletion = Set<UUID>()
    @State private var confirmingDeletion = false
    @FocusState private var editingClip: Bool

    private var visible: [SavedClip] {
        model.state.clips.filter { query.isEmpty || $0.text.localizedCaseInsensitiveContains(query) }
            .sorted { $0.pinned == $1.pinned ? $0.created > $1.created : $0.pinned }
    }
    var body: some View {
        List {
            if !selecting {
                Section("Save a clip") {
                    TextField("Write a reusable clip…", text: $draft, axis: .vertical)
                        .lineLimit(1...5).textInputAutocapitalization(.never).autocorrectionDisabled().focused($editingClip).accessibilityIdentifier("prism.history.draft")
                    HStack {
                        Button("Save clip") { save(draft); draft = ""; editingClip = false }
                            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .accessibilityIdentifier("prism.history.save")
                        Spacer()
                        PasteButton(payloadType: String.self) { values in
                            if let text = values.first { save(text) }
                        }.accessibilityLabel("Save copied text")
                    }
                }
            }
            Section {
                if model.state.clips.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("No saved clips yet", systemImage: "clipboard")
                        Text("Save copied text or write a reusable clip above.").font(.subheadline).foregroundStyle(.secondary)
                        if !model.store.sharedContainerAvailable {
                            Text("Prism currently cannot read clips stored by the keyboard. Existing keyboard clips have not been deleted.").font(.footnote)
                            NavigationLink("Check app and keyboard sharing") { SharingDetailsView() }
                        }
                    }.padding(.vertical, 8)
                } else if visible.isEmpty {
                    Text("No clips match your search.").foregroundStyle(.secondary)
                }
                ForEach(visible) { clip in
                    Button {
                        if selecting { toggle(clip.id) }
                        else { UIPasteboard.general.string = clip.text }
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            if selecting {
                                Image(systemName: selected.contains(clip.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected.contains(clip.id) ? Color.purple : Color.secondary)
                            }
                            VStack(alignment: .leading, spacing: 6) {
                                Text(clip.text).lineLimit(selecting ? 3 : 6).foregroundStyle(.primary)
                                HStack {
                                    if clip.pinned { Image(systemName: "pin.fill") }
                                    Text(clip.created, style: .date)
                                }.font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }.padding(.vertical, 5).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .accessibilityIdentifier("prism.history.clip." + clip.text)
                    .accessibilityValue(selecting ? (selected.contains(clip.id) ? "Selected" : "Not selected") : "Tap to copy")
                    .contextMenu {
                        Button { UIPasteboard.general.string = clip.text } label: { Label("Copy", systemImage: "doc.on.doc") }
                        Button {
                            model.change { state in
                                if let index = state.clips.firstIndex(where: { $0.id == clip.id }) { state.clips[index].pinned.toggle() }
                            }
                        } label: { Label(clip.pinned ? "Unpin" : "Pin", systemImage: "pin") }
                        Button { selecting = true; selected.insert(clip.id) } label: { Label("Select", systemImage: "checkmark.circle") }
                        Button("Delete clip", role: .destructive) { delete([clip.id]) }
                    }
                    .swipeActions { Button("Delete", role: .destructive) { delete([clip.id]) } }
                }
            } header: {
                HStack {
                    Text("History (\(model.state.clips.count))")
                    Spacer()
                    if selecting { Text("\(selected.count) selected") }
                }
            } footer: {
                Text(selecting ? "Tap clips to select them, then choose Delete selected." : "Tap to copy. Hold a clip for Delete or Select. Saved clips refresh automatically when app and keyboard sharing is available.")
            }
        }
        .navigationTitle("Clipboard History")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search saved clips")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(selecting ? "Done" : "Select") {
                    selecting.toggle(); selected.removeAll(); editingClip = false
                }.disabled(model.state.clips.isEmpty && !selecting).accessibilityIdentifier("prism.history.select")
            }
            ToolbarItemGroup(placement: .bottomBar) {
                if selecting {
                    Button("Select all") { selected = Set(visible.map(\.id)) }
                        .disabled(visible.isEmpty).accessibilityIdentifier("prism.history.select-all")
                    Spacer()
                    Button("Delete selected (\(selected.count))", role: .destructive) { requestDelete(selected) }
                        .disabled(selected.isEmpty).accessibilityIdentifier("prism.history.delete-selected")
                } else {
                    Spacer()
                    Button("Delete All", role: .destructive) { requestDelete(Set(model.state.clips.map(\.id))) }
                        .disabled(model.state.clips.isEmpty).accessibilityIdentifier("prism.history.delete-all")
                }
            }
        }
        .confirmationDialog("Delete \(pendingDeletion.count) saved clips?", isPresented: $confirmingDeletion, titleVisibility: .visible) {
            Button("Delete clips", role: .destructive) { delete(pendingDeletion); pendingDeletion = [] }
            Button("Cancel", role: .cancel) { pendingDeletion = [] }
        } message: { Text("This removes the selected clips from this history. Other saved items are kept.") }
        .onChange(of: model.state.clips.map(\.id)) { ids in selected.formIntersection(Set(ids)) }
        .onAppear { model.reload() }
        .refreshable { model.reload() }
    }
    private func toggle(_ id: UUID) {
        if !selected.insert(id).inserted { selected.remove(id) }
    }
    private func requestDelete(_ ids: Set<UUID>) {
        pendingDeletion = ids; confirmingDeletion = true; editingClip = false
    }
    private func delete(_ ids: Set<UUID>) {
        model.change { $0.clips.removeAll { ids.contains($0.id) } }
        selected.subtract(ids)
    }
    private func save(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if model.state.clips.contains(where: { $0.text == text }) { return }
        guard model.state.canSaveClip(text) else { model.message = "This clip is too long, or history has reached its storage limit."; return }
        model.change { $0.clips.insert(SavedClip(text: text), at: 0) }
    }
}
