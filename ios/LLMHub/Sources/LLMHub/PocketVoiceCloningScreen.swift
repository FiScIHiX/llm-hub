import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

// Settings screen for Pocket TTS voice cloning (English, fully on-device), like Android's
// "Voice cloning · Pocket TTS": download the model, record or import a voice, then select,
// rename or delete cloned voices.
struct PocketVoiceCloningScreen: View {
    @EnvironmentObject var settings: AppSettings
    @StateObject private var store = PocketTtsStore.shared
    @StateObject private var tts = OnDeviceTtsManager.shared
    var onDismiss: () -> Void

    @State private var showRecorder = false
    @State private var showImporter = false
    @State private var renaming: PocketVoice?
    @State private var newName = ""
    @State private var errorMessage: String?
    @State private var confirmDeleteModel: PocketTtsLanguage?

    /// Preview in German when the app is German or only the German model is installed.
    private var previewLanguage: PocketTtsLanguage {
        let installed = store.installedLanguages
        if installed.contains(.german) && (!installed.contains(.english) || settings.selectedLanguage == .german || (settings.selectedLanguage == .systemDefault && (Locale.preferredLanguages.first ?? "").hasPrefix("de"))) {
            return .german
        }
        return installed.first ?? .english
    }

    var body: some View {
        NavigationView {
            ZStack {
                ApolloLiquidBackground()
                List {
                    Section {
                        Text(settings.localized("pocket_tts_intro"))
                            .font(.footnote)
                            .foregroundColor(.white.opacity(0.75))
                            .listRowBackground(Color.clear)
                    }

                    Section {
                        ForEach(PocketTtsLanguage.allCases) { language in
                            modelRow(language).listRowBackground(Color.white.opacity(0.06))
                        }
                    } header: {
                        SectionHeader(titleKey: "pocket_tts_model_section", icon: "shippingbox")
                    }

                    if !store.installedLanguages.isEmpty {
                        Section {
                            voiceRow(nil)
                            ForEach(store.voices) { voice in
                                voiceRow(voice)
                                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                        Button(role: .destructive) { store.delete(voice) } label: {
                                            Label(settings.localized("delete"), systemImage: "trash")
                                        }
                                        Button { newName = voice.name; renaming = voice } label: {
                                            Label(settings.localized("pocket_tts_rename"), systemImage: "pencil")
                                        }
                                    }
                            }
                            if store.voices.isEmpty {
                                Text(settings.localized("pocket_tts_no_voices"))
                                    .font(.footnote)
                                    .foregroundColor(.white.opacity(0.6))
                                    .listRowBackground(Color.white.opacity(0.06))
                            }
                        } header: {
                            SectionHeader(titleKey: "pocket_tts_voices_section", icon: "person.wave.2")
                        }

                        Section {
                            Button { showRecorder = true } label: {
                                Label(settings.localized("pocket_tts_record"), systemImage: "mic.fill")
                            }
                            .listRowBackground(Color.white.opacity(0.06))
                            Button { showImporter = true } label: {
                                Label(settings.localized("pocket_tts_import"), systemImage: "square.and.arrow.down")
                            }
                            .listRowBackground(Color.white.opacity(0.06))
                            if store.isCloning {
                                HStack(spacing: 10) {
                                    ProgressView()
                                    Text(settings.localized("pocket_tts_cloning")).foregroundColor(.white.opacity(0.8))
                                }
                                .listRowBackground(Color.white.opacity(0.06))
                            }
                        }
                        .disabled(store.isCloning)
                    }
                }
                .scrollContentBackground(.hidden)
                .foregroundColor(.white)
            }
            .navigationTitle(settings.localized("pocket_tts_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(settings.localized("done")) { onDismiss() }
                }
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.audio]) { result in
            guard case .success(let url) = result else { return }
            clone(from: url)
        }
        .sheet(isPresented: $showRecorder) {
            PocketVoiceRecorderSheet { url in
                showRecorder = false
                if let url { clone(from: url, deleteSource: true) }
            }
            .environmentObject(settings)
        }
        .alert(settings.localized("pocket_tts_rename"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(settings.localized("pocket_tts_voice_name"), text: $newName)
            Button(settings.localized("save")) {
                if let renaming { store.rename(renaming, to: newName) }
                renaming = nil
            }
            Button(settings.localized("cancel"), role: .cancel) { renaming = nil }
        }
        .alert(settings.localized("pocket_tts_title"), isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button(settings.localized("ok"), role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .confirmationDialog(settings.localized("pocket_tts_delete_model"),
                            isPresented: Binding(get: { confirmDeleteModel != nil }, set: { if !$0 { confirmDeleteModel = nil } }),
                            titleVisibility: .visible) {
            Button(settings.localized("delete"), role: .destructive) {
                if let language = confirmDeleteModel { store.deleteModel(language) }
                confirmDeleteModel = nil
            }
            Button(settings.localized("cancel"), role: .cancel) { confirmDeleteModel = nil }
        } message: {
            Text(confirmDeleteModel.map { settings.localized($0.nameKey) } ?? "")
        }
    }

    @ViewBuilder
    private func modelRow(_ language: PocketTtsLanguage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(settings.localized(language.nameKey)).font(.subheadline.weight(.semibold))
            switch store.state(of: language) {
            case .notInstalled, .failed:
                if case .failed(let message) = store.state(of: language) {
                    Text(message).font(.caption).foregroundColor(ApolloPalette.warning)
                }
                Button {
                    store.downloadModel(language)
                } label: {
                    Label(String(format: settings.localized("pocket_tts_download"),
                                 ByteCountFormatter.string(fromByteCount: language.totalBytes, countStyle: .file)),
                          systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(ApolloPalette.accentSoft)
                .disabled(store.isDownloading)
            case .downloading(let progress):
                ProgressView(value: progress)
                HStack {
                    Text(String(format: settings.localized("pocket_tts_downloading"), Int(progress * 100)))
                        .font(.caption).foregroundColor(.white.opacity(0.7))
                    Spacer()
                    Button(settings.localized("cancel")) { store.cancelDownload() }.font(.caption)
                }
            case .installed:
                HStack {
                    Label(settings.localized("pocket_tts_model_ready"), systemImage: "checkmark.circle.fill")
                        .font(.caption).foregroundColor(ApolloPalette.accentStrong)
                    Spacer()
                    Button(settings.localized("pocket_tts_delete_model"), role: .destructive) { confirmDeleteModel = language }
                        .font(.caption)
                }
            }
        }
        .padding(.vertical, 4)
        .buttonStyle(.borderless)
    }

    private func voiceRow(_ voice: PocketVoice?) -> some View {
        let isSelected = voice == nil ? store.selectedVoiceID == nil : store.selectedVoiceID == voice?.id
        return HStack(spacing: 12) {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .foregroundColor(isSelected ? ApolloPalette.accentStrong : .white.opacity(0.4))
            Text(voice?.name ?? settings.localized("pocket_tts_system_voice"))
            Spacer()
            if let voice {
                let key = "pocket-preview-\(voice.id)"
                Button {
                    if tts.isSpeaking(key: key) {
                        tts.stop()
                    } else {
                        store.select(voice)
                        tts.speak(previewLanguage.previewText, fallbackLanguage: previewLanguage == .german ? .german : .english, key: key)
                    }
                } label: {
                    Image(systemName: tts.isSpeaking(key: key) ? "stop.circle.fill" : "play.circle.fill")
                        .font(.title3)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(settings.localized("pocket_tts_preview"))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { store.select(voice) }
        .listRowBackground(Color.white.opacity(0.06))
    }

    private func clone(from url: URL, deleteSource: Bool = false) {
        let name = store.defaultName()
        Task {
            do {
                try await store.cloneVoice(from: url, name: name)
            } catch {
                errorMessage = PocketTtsError.message(for: error, settings: settings)
            }
            if deleteSource { try? FileManager.default.removeItem(at: url) }
        }
    }
}

// MARK: - Recorder

/// Records 3 to 30 seconds of mono 24 kHz PCM16 into a private temporary WAV. Dismissing the
/// sheet or leaving the app cancels the recording and discards the audio.
struct PocketVoiceRecorderSheet: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var recorder = PocketVoiceRecorder()
    /// Called with the recording, or nil when cancelled.
    var onFinish: (URL?) -> Void

    var body: some View {
        NavigationView {
            ZStack {
                ApolloLiquidBackground()
                VStack(spacing: 24) {
                    Text(settings.localized("pocket_tts_recording_hint"))
                        .font(.callout)
                        .multilineTextAlignment(.center)
                        .foregroundColor(.white.opacity(0.85))
                    Text(String(format: "%02d / %02d", Int(recorder.elapsed), Int(PocketReferenceAudio.maximumSeconds)))
                        .font(.system(size: 44, weight: .light, design: .monospaced))
                        .foregroundColor(.white)
                    ProgressView(value: min(recorder.elapsed / PocketReferenceAudio.maximumSeconds, 1))
                        .tint(ApolloPalette.accentStrong)
                    if recorder.permissionDenied {
                        Text(settings.localized("pocket_tts_mic_denied"))
                            .font(.footnote).foregroundColor(ApolloPalette.warning)
                            .multilineTextAlignment(.center)
                    }
                    Button {
                        onFinish(recorder.finish())
                    } label: {
                        Label(settings.localized("pocket_tts_stop_and_clone"), systemImage: "stop.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ApolloPalette.accentSoft)
                    .disabled(recorder.elapsed < PocketReferenceAudio.minimumSeconds)
                    Spacer()
                }
                .padding(24)
            }
            .navigationTitle(settings.localized("pocket_tts_record"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(settings.localized("cancel")) { recorder.cancel(); onFinish(nil) }
                }
            }
        }
        .interactiveDismissDisabled(false)
        .task { await recorder.start() }
        .onChange(of: recorder.reachedLimit) { _, reached in
            if reached { onFinish(recorder.finish()) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { recorder.cancel(); onFinish(nil) }
        }
        .onDisappear { recorder.cancel() }
    }
}

@MainActor
final class PocketVoiceRecorder: ObservableObject {
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var permissionDenied = false
    @Published private(set) var reachedLimit = false

    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private let url = FileManager.default.temporaryDirectory.appendingPathComponent("pocket-recording-\(UUID().uuidString).wav")

    func start() async {
        guard await AVAudioApplication.requestRecordPermission() else {
            permissionDenied = true
            return
        }
        OnDeviceTtsManager.shared.stop()
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 24_000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
            ]
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            guard recorder.record(forDuration: PocketReferenceAudio.maximumSeconds) else { return }
            self.recorder = recorder
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let recorder = self.recorder else { return }
                    if recorder.isRecording {
                        self.elapsed = recorder.currentTime
                    } else if self.elapsed > 0 {
                        self.elapsed = PocketReferenceAudio.maximumSeconds
                        self.reachedLimit = true
                    }
                }
            }
        } catch {
            NSLog("[LLMHub][PocketTTS] Recording failed: %@", error.localizedDescription)
        }
    }

    /// Stops and returns the recording, or nil if there is none.
    func finish() -> URL? {
        timer?.invalidate(); timer = nil
        guard let recorder else { return nil }
        recorder.stop()
        self.recorder = nil
        // Hand over a separate file: closing the sheet runs cancel(), which deletes `url`.
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent("pocket-reference-\(UUID().uuidString).wav")
        guard (try? FileManager.default.moveItem(at: url, to: kept)) != nil else { return nil }
        return kept
    }

    func cancel() {
        timer?.invalidate(); timer = nil
        recorder?.stop()
        recorder = nil
        try? FileManager.default.removeItem(at: url)
    }
}
