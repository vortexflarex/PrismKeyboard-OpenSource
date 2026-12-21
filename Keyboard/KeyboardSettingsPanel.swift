import SwiftUI
import UIKit

struct KeyboardSettingsPanel: View {
    @State private var draft: KeyboardSettings
    let fullAccess: Bool
    let shared: Bool
    let appearanceSync: Bool
    @State private var keyPresent: Bool
    let save: (KeyboardSettings) -> Bool
    let pasteKey: (String) -> String
    let testKey: () async -> String
    @State private var status = ""
    @State private var checking = false
    private var palette: KeyboardPalette { KeyboardPalette(draft) }

    init(settings: KeyboardSettings, fullAccess: Bool, shared: Bool, appearanceSync: Bool, keyPresent: Bool,
         save: @escaping (KeyboardSettings) -> Bool, pasteKey: @escaping (String) -> String,
         testKey: @escaping () async -> String) {
        _draft = State(initialValue: settings); self.fullAccess = fullAccess; self.shared = shared; self.appearanceSync = appearanceSync
        _keyPresent = State(initialValue: keyPresent)
        self.save = save; self.pasteKey = pasteKey; self.testKey = testKey
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Keyboard settings").font(.headline)
                Text("Change themes and colors in the Prism app.").font(.caption)
                if !fullAccess { Text("Enable Allow Full Access in iOS keyboard settings to save changes.").font(.caption) }
                Toggle("Number row", isOn: Binding(get: { draft.numberRow }, set: { draft.numberRow = $0; _ = save(draft) }))
                Divider()
                Label(shared ? "Automatic app sync available" : (appearanceSync ? "Appearance sync available" : "App sync unavailable"), systemImage: shared ? "checkmark.icloud" : "exclamationmark.triangle")
                    .font(.caption.bold()).accessibilityIdentifier("prism.sync.status")
                if appearanceSync {
                    Text("Theme, colors and number row sync with Prism. Paste your GIPHY key here to use GIFs.").font(.caption)
                } else if !shared {
                    Text("Prism is saving on this keyboard. Open Prism → Settings → Check app and keyboard sharing to see which shared folder this installation can use.").font(.caption)
                }
                HStack {
                    Text(keyPresent ? "GIPHY key saved" : "GIPHY key missing").font(.caption)
                    Spacer()
                    if !shared {
                        PasteButton(payloadType: String.self) { values in
                            if let text = values.first {
                                status = pasteKey(text)
                                keyPresent = status.hasPrefix("GIPHY key saved")
                            }
                        }.accessibilityLabel("Paste GIPHY key").accessibilityIdentifier("prism.settings.paste-key")
                    }
                }
                Button(checking ? "Checking GIPHY…" : "Test GIPHY connection") {
                    checking = true
                    Task { status = await testKey(); checking = false }
                }.disabled(checking).accessibilityIdentifier("prism.settings.test-key")
                if !status.isEmpty { Text(status).font(.caption).accessibilityIdentifier("prism.settings.status") }
            }.padding(8)
        }
        .font(.system(size: 13))
        .foregroundStyle(Color(palette.text)).tint(Color(palette.accent))
    }
}
