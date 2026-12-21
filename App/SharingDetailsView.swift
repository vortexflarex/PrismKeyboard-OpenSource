import SwiftUI

struct SharingDetailsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var appGroups = "Checking…"
    @State private var keyboardGroups = "Checking…"
    @State private var keyboardExpected = "Checking…"
    @State private var challenge: UUID?
    @State private var result: String?
    private var expected: String { Bundle.main.object(forInfoDictionaryKey: "PrismAppGroup") as? String ?? "Not configured" }
    var body: some View {
        List {
            Section("Current storage") {
                Label(model.store.sharedContainerAvailable ? "Shared folder available" : "Private shared folder unavailable", systemImage: model.store.sharedContainerAvailable ? "checkmark.circle" : "exclamationmark.triangle")
                if let group = model.store.sharedGroup { LabeledContent("Folder in use", value: group) }
                if let group = model.store.preferenceGroup {
                    LabeledContent("Appearance sync group", value: group)
                    Text("Theme, colors and number row can sync through this group.")
                }
                Text("App history: \(model.state.clips.count) saved clips")
                Text(model.store.sharedContainerAvailable ? "The app can open its configured shared folder. Keyboard saves also need Allow Full Access." : "The app is using its own storage. It cannot read clips saved in the keyboard's separate storage.")
            }
            Section("Test automatic sharing") {
                Text("Checks whether the keyboard can reply through a shared folder using a random test value.")
                Button("Start sharing test") {
                    let id = UUID()
                    let count = SharedStore.startSharingCheck(id)
                    challenge = count > 0 ? id : nil
                    result = count > 0 ? "Tap the field below and switch to Prism with Allow Full Access enabled. Then tap Check result." : "The app could not write a test value to any group listed by both parts."
                }
                if let challenge {
                    TextField("Show the keyboard here", text: .constant(""))
                    Button("Check result") {
                        let groups = SharedStore.sharingCheckResults(challenge)
                        result = groups.isEmpty ? "No keyboard reply yet. Switch to Prism in the test field, then check again." : "Keyboard replied through: " + groups.joined(separator: ", ")
                    }
                }
                if let result { Text(result).foregroundStyle(.secondary) }
            }
            Section("App") {
                LabeledContent("Configured group", value: expected)
                LabeledContent("Groups in installed signature", value: appGroups)
            }
            Section("Keyboard") {
                LabeledContent("Configured group", value: keyboardExpected)
                LabeledContent("Groups in installed signature", value: keyboardGroups)
            }
            Section {
                Text("Matching group names are required, but do not by themselves prove that the provisioning profile authorizes access. An unreadable signature is not proof of a missing permission. This check reads group names only and does not upload data.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }.navigationTitle("App & Keyboard Sharing").navigationBarTitleDisplayMode(.inline)
        .textSelection(.enabled)
        .task {
            appGroups = inspect(Bundle.main)
            if let plugins = Bundle.main.builtInPlugInsURL,
               let url = (try? FileManager.default.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil))?.first(where: { $0.pathExtension == "appex" }),
               let keyboard = Bundle(url: url) {
                keyboardExpected = keyboard.object(forInfoDictionaryKey: "PrismAppGroup") as? String ?? "Not configured"
                keyboardGroups = inspect(keyboard)
            } else { keyboardExpected = "Not found"; keyboardGroups = "Extension not found" }
        }
    }
    private func inspect(_ bundle: Bundle) -> String {
        guard let url = bundle.executableURL,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let groups = try? SigningGroups.read(data) else { return "Could not inspect" }
        return groups.isEmpty ? "None listed" : groups.joined(separator: "\n")
    }
}
