import SwiftUI
import Speech
import AVFoundation

@MainActor
final class DictationModel: ObservableObject {
    @Published var transcript = ""
    @Published var recording = false
    @Published var requesting = false
    @Published var error: String?
    @Published var onDeviceOnly = true
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var tapInstalled = false
    private var generation = UUID()
    private var sessionActive = false

    func start() async {
        guard !recording, !requesting else { return }
        requesting = true
        let attempt = UUID(); generation = attempt
        error = nil
        let speech = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
        let microphone = await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { continuation.resume(returning: $0) }
        }
        guard generation == attempt else { return }
        requesting = false
        guard speech, microphone else { error = "Allow microphone and speech recognition in Settings to use voice typing."; return }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), recognizer.isAvailable else { error = "English speech recognition isn't available right now."; return }
        guard !onDeviceOnly || recognizer.supportsOnDeviceRecognition else { error = "On-device English recognition isn't available here. You can disable On-device only to use Apple's online recognition."; return }
        stop()
        transcript = ""
        let currentGeneration = UUID(); generation = currentGeneration
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
            try session.setActive(true)
            sessionActive = true
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.requiresOnDeviceRecognition = onDeviceOnly
            self.request = request
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw StoreError.message("The microphone isn't available. Check whether another app is recording.") }
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
            tapInstalled = true
            task = recognizer.recognitionTask(with: request) { [weak self] result, failure in
                Task { @MainActor in
                    guard let self, self.generation == currentGeneration else { return }
                    if let result { self.transcript = result.bestTranscription.formattedString }
                    if result?.isFinal == true { self.stop() }
                    else if let failure, self.recording { self.error = failure.localizedDescription; self.stop() }
                }
            }
            engine.prepare(); try engine.start(); recording = true
        } catch { self.error = error.localizedDescription; stop() }
    }

    func stop() {
        generation = UUID(); requesting = false
        engine.stop()
        if tapInstalled { engine.inputNode.removeTap(onBus: 0); tapInstalled = false }
        request?.endAudio(); task?.cancel(); task = nil; request = nil; recording = false
        if sessionActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            sessionActive = false
        }
    }
}

struct DictationView: View {
    @StateObject private var voice = DictationModel()
    @Environment(\.scenePhase) private var phase
    @State private var copied = false
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("Voice typing", systemImage: "waveform").font(.title2.bold())
                    Text("Record here, then copy the text and return to your conversation. Custom iPhone keyboards cannot record directly from the keyboard.")
                }
                Section {
                    Toggle("On-device only", isOn: $voice.onDeviceOnly).disabled(voice.recording)
                } footer: { Text(voice.onDeviceOnly ? "Audio stays on your device. Availability depends on Apple's installed English speech support." : "Apple may process audio online. Prism does not run its own speech server.") }
                Section("Transcript") {
                    TextEditor(text: $voice.transcript).frame(minHeight: 180)
                    HStack {
                        Button {
                            if voice.recording { voice.stop() } else { copied = false; Task { await voice.start() } }
                        } label: { Label(voice.requesting ? "Requesting access…" : (voice.recording ? "Stop" : "Start recording"), systemImage: voice.recording ? "stop.circle.fill" : "mic.fill") }.disabled(voice.requesting)
                        Spacer()
                        Button(copied ? "Copied" : "Copy text") { UIPasteboard.general.string = voice.transcript; copied = true }.disabled(voice.transcript.isEmpty)
                    }.buttonStyle(.borderless)
                }
                if let error = voice.error { Section { Text(error).foregroundStyle(.red) } }
                Section { Text("Recording stops when you leave this screen or the app goes into the background. Audio is not saved in your backups.").font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle("Voice")
            .onDisappear { voice.stop() }
            .onChange(of: phase) { if $0 != .active { voice.stop() } }
        }
    }
}
