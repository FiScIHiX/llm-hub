import AVFoundation
import Foundation
import NaturalLanguage
import PocketTTSCore
import UIKit

// Pocket TTS on iOS: English and German speech with fully local voice cloning through
// PocketTTS.cpp, mirroring the Android integration (android/docs/pocket-tts.md). Reference
// audio, voice caches and labels are private app files; nothing is uploaded.

// MARK: - Model files

/// A Pocket TTS language bundle from KevinAHM/pocket-tts-onnx. English is the original root
/// layout the Android app uses; German is the `onnx/german` bundle (same graphs, plus
/// `bundle.json` and the BOS embedding inserted before the voice).
enum PocketTtsLanguage: String, CaseIterable, Identifiable, Sendable {
    case english
    case german

    static let revision = "58a6d00cf13d239b6748cb0769f35c580a8f606c"

    var id: String { rawValue }

    /// Remote path, local file name and exact size in bytes.
    var files: [(remote: String, local: String, bytes: Int64)] {
        switch self {
        case .english:
            return [
                ("onnx/flow_lm_main_int8.onnx", "flow_lm_main_int8.onnx", 76_341_627),
                ("onnx/flow_lm_flow_int8.onnx", "flow_lm_flow_int8.onnx", 9_962_530),
                ("onnx/mimi_decoder_int8.onnx", "mimi_decoder_int8.onnx", 22_684_077),
                ("onnx/mimi_encoder.onnx", "mimi_encoder.onnx", 73_165_554),
                ("onnx/text_conditioner.onnx", "text_conditioner.onnx", 16_388_363),
                ("tokenizer.model", "tokenizer.model", 59_339),
                ("onnx/LICENSE", "LICENSE", 18_655),
            ]
        case .german:
            return [
                ("onnx/german/flow_lm_main_int8.onnx", "flow_lm_main_int8.onnx", 76_341_079),
                ("onnx/german/flow_lm_flow_int8.onnx", "flow_lm_flow_int8.onnx", 9_962_530),
                ("onnx/german/mimi_decoder_int8.onnx", "mimi_decoder_int8.onnx", 22_684_077),
                ("onnx/german/mimi_encoder.onnx", "mimi_encoder.onnx", 39_768_446),
                ("onnx/german/text_conditioner.onnx", "text_conditioner.onnx", 16_388_344),
                ("onnx/german/tokenizer.model", "tokenizer.model", 59_837),
                ("onnx/german/bundle.json", "bundle.json", 24_362),
                ("onnx/german/bos_before_voice.npy", "bos_before_voice.npy", 4_224),
                ("onnx/LICENSE", "LICENSE", 18_655),
            ]
        }
    }

    var totalBytes: Int64 { files.reduce(0) { $0 + $1.bytes } }

    func url(for remote: String) -> URL {
        URL(string: "https://huggingface.co/KevinAHM/pocket-tts-onnx/resolve/\(Self.revision)/\(remote)")!
    }

    var modelsDirectory: URL {
        switch self {
        case .english: return PocketTtsModel.rootDirectory.appendingPathComponent("models", isDirectory: true)
        case .german: return PocketTtsModel.rootDirectory.appendingPathComponent("models-german", isDirectory: true)
        }
    }

    /// Where the engine keeps its voice caches (`.cache/<voice>.emb|kv`); one per language
    /// because each bundle encodes voices with its own graphs.
    var cacheRoot: URL {
        switch self {
        case .english: return PocketTtsModel.voicesDirectory
        case .german: return PocketTtsModel.voicesDirectory.appendingPathComponent("german", isDirectory: true)
        }
    }

    var nameKey: String { self == .english ? "pocket_tts_model_name" : "pocket_tts_model_name_de" }
    var naturalLanguage: NLLanguage { self == .english ? .english : .german }
    var previewText: String {
        self == .english ? "Hello! This is how my cloned voice sounds." : "Hallo! So klingt meine geklonte Stimme."
    }

    var isInstalled: Bool {
        files.allSatisfy { file in
            let path = modelsDirectory.appendingPathComponent(file.local).path
            let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value
            return size == file.bytes
        }
    }
}

enum PocketTtsModel {
    static var rootDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("PocketTTS", isDirectory: true)
    }
    static var voicesDirectory: URL { rootDirectory.appendingPathComponent("voices", isDirectory: true) }
    static var installedLanguages: [PocketTtsLanguage] { PocketTtsLanguage.allCases.filter(\.isInstalled) }
}

enum PocketTtsError: LocalizedError {
    case native(String)
    /// A Localizable.strings key, shown through `PocketTtsError.message(for:settings:)`.
    case localized(String)

    static let tooShort = PocketTtsError.localized("pocket_tts_error_short")
    static let silent = PocketTtsError.localized("pocket_tts_error_silent")
    static let unreadable = PocketTtsError.localized("pocket_tts_error_unreadable")

    var errorDescription: String? {
        switch self {
        case .native(let message): return message
        case .localized(let key): return key
        }
    }

    @MainActor
    static func message(for error: Error, settings: AppSettings) -> String {
        if case .localized(let key)? = error as? PocketTtsError { return settings.localized(key) }
        return error.localizedDescription
    }
}

// MARK: - Native engine

/// Owns the PocketTTS.cpp engine. All native calls run on one serial queue; one language
/// bundle is loaded at a time, on first real use, and released after a few idle minutes, on a
/// memory warning or when another language is needed.
final class PocketTtsEngine: @unchecked Sendable {
    static let shared = PocketTtsEngine()

    private let queue = DispatchQueue(label: "llmhub.pocket-tts", qos: .userInitiated)
    private var handle: UnsafeMutableRawPointer?
    private var loadedLanguage: PocketTtsLanguage?
    private var idleWork: DispatchWorkItem?
    private static let idleSeconds: Double = 180

    private init() {
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { [weak self] _ in
            self?.unload()
        }
    }

    /// Runs `body` with the engine for `language` loaded, on the engine queue.
    private func withEngine<T>(_ language: PocketTtsLanguage, _ body: (UnsafeMutableRawPointer) throws -> T) throws -> T {
        idleWork?.cancel()
        defer { scheduleIdleUnload() }
        if loadedLanguage != language { closeHandle() }
        if handle == nil {
            guard language.isInstalled else { throw PocketTtsError.localized("pocket_tts_model_missing") }
            try? FileManager.default.createDirectory(at: language.cacheRoot, withIntermediateDirectories: true)
            var error = [CChar](repeating: 0, count: 512)
            let threads = Int32(max(2, min(4, ProcessInfo.processInfo.activeProcessorCount - 2)))
            handle = llmhub_pocket_create(language.modelsDirectory.path, language.cacheRoot.path, threads, &error, Int32(error.count))
            guard handle != nil else { throw PocketTtsError.native(String(cString: error)) }
            loadedLanguage = language
        }
        return try body(handle!)
    }

    private func scheduleIdleUnload() {
        let work = DispatchWorkItem { [weak self] in self?.closeHandle() }
        idleWork = work
        queue.asyncAfter(deadline: .now() + Self.idleSeconds, execute: work)
    }

    private func closeHandle() {
        if let handle { llmhub_pocket_close(handle) }
        handle = nil
        loadedLanguage = nil
    }

    func unload() {
        queue.async { [weak self] in
            self?.idleWork?.cancel()
            self?.closeHandle()
        }
    }

    /// Encodes a reference recording with `language`'s encoder and caches its voice state.
    func encode(voicePath: String, language: PocketTtsLanguage) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    try self.withEngine(language) { engine in
                        var error = [CChar](repeating: 0, count: 512)
                        if llmhub_pocket_encode(engine, voicePath, &error, Int32(error.count)) != 0 {
                            throw PocketTtsError.native(String(cString: error))
                        }
                    }
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private final class ChunkSink {
        let onChunk: @Sendable (UnsafeBufferPointer<Float>) -> Bool
        init(_ onChunk: @escaping @Sendable (UnsafeBufferPointer<Float>) -> Bool) { self.onChunk = onChunk }
    }

    /// Speaks `text` in the voice of `voicePath` on the engine queue. `onChunk` receives 24 kHz mono
    /// samples and returns false to cancel. `completion` gets nil when done or cancelled.
    func stream(text: String, voicePath: String, language: PocketTtsLanguage,
                onChunk: @escaping @Sendable (UnsafeBufferPointer<Float>) -> Bool,
                completion: @escaping @Sendable (Error?) -> Void) {
        queue.async {
            do {
                try self.withEngine(language) { engine in
                    let sink = Unmanaged.passRetained(ChunkSink(onChunk))
                    defer { sink.release() }
                    var error = [CChar](repeating: 0, count: 512)
                    let result = llmhub_pocket_stream(engine, text, voicePath, { context, samples, count in
                        guard let context, let samples, count > 0 else { return 1 }
                        let sink = Unmanaged<ChunkSink>.fromOpaque(context).takeUnretainedValue()
                        return sink.onChunk(UnsafeBufferPointer(start: samples, count: Int(count))) ? 1 : 0
                    }, sink.toOpaque(), &error, Int32(error.count))
                    if result < 0 { throw PocketTtsError.native(String(cString: error)) }
                }
                completion(nil)
            } catch {
                completion(error)
            }
        }
    }
}

// MARK: - Playback

/// Synthesizes queued sentences one after another and plays them as audio arrives.
final class PocketSpeechPlayer: @unchecked Sendable {
    static let sampleRate: Double = 24_000

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: PocketSpeechPlayer.sampleRate, channels: 1)!
    private let lock = NSLock()
    private var generation = 0
    private var pending: [(text: String, voicePath: String, language: PocketTtsLanguage, done: @Sendable () -> Void)] = []
    private var isSynthesizing = false

    init() {
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
    }

    private var currentGeneration: Int {
        lock.lock(); defer { lock.unlock() }
        return generation
    }

    /// Queues a sentence. `done` runs once its audio has played back, failed or was stopped.
    func enqueue(_ text: String, voicePath: String, language: PocketTtsLanguage, done: @escaping @Sendable () -> Void) {
        lock.lock()
        pending.append((text, voicePath, language, done))
        let start = !isSynthesizing
        if start { isSynthesizing = true }
        lock.unlock()
        if start { next() }
    }

    func stop() {
        lock.lock()
        generation += 1
        let dropped = pending
        pending.removeAll()
        isSynthesizing = false
        lock.unlock()
        node.stop()
        dropped.forEach { $0.done() }
    }

    private func next() {
        lock.lock()
        guard !pending.isEmpty else { isSynthesizing = false; lock.unlock(); return }
        let item = pending.removeFirst()
        let myGeneration = generation
        lock.unlock()

        do {
            if !engine.isRunning { try engine.start() }
            if !node.isPlaying { node.play() }
        } catch {
            NSLog("[LLMHub][PocketTTS] Audio engine failed: %@", error.localizedDescription)
            item.done()
            next()
            return
        }

        PocketTtsEngine.shared.stream(text: item.text, voicePath: item.voicePath, language: item.language, onChunk: { [weak self] samples in
            guard let self, self.currentGeneration == myGeneration else { return false }
            guard let buffer = AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: AVAudioFrameCount(samples.count)) else { return true }
            buffer.frameLength = AVAudioFrameCount(samples.count)
            if let base = samples.baseAddress { buffer.floatChannelData![0].update(from: base, count: samples.count) }
            self.node.scheduleBuffer(buffer, completionHandler: nil)
            OnDeviceTtsManager.wordPulse.mark(length: 6)
            return true
        }, completion: { [weak self] error in
            if let error { NSLog("[LLMHub][PocketTTS] Speech failed: %@", error.localizedDescription) }
            guard let self, self.currentGeneration == myGeneration else { item.done(); return }
            // A short silent tail marks the end of this sentence's audio.
            let tail = AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: 1_200)!
            tail.frameLength = 1_200
            tail.floatChannelData![0].update(repeating: 0, count: 1_200)
            self.node.scheduleBuffer(tail, completionCallbackType: .dataPlayedBack) { _ in item.done() }
            self.next()
        })
    }
}

// MARK: - Voices

struct PocketVoice: Identifiable, Codable, Equatable {
    let id: String
    var name: String
    let created: Date
    var fileName: String { "\(id).wav" }
    var audioURL: URL { PocketTtsModel.voicesDirectory.appendingPathComponent(fileName) }
}

@MainActor
final class PocketTtsStore: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static let shared = PocketTtsStore()

    enum ModelState: Equatable {
        case notInstalled
        case downloading(Double)
        case installed
        case failed(String)
    }

    @Published private(set) var modelStates: [PocketTtsLanguage: ModelState] = [:]
    @Published private(set) var voices: [PocketVoice] = []
    @Published private(set) var selectedVoiceID: String?
    @Published private(set) var isCloning = false

    private static let selectedKey = "pocket_tts_selected_voice"
    private var indexURL: URL { PocketTtsModel.voicesDirectory.appendingPathComponent("voices.json") }
    private var session: URLSession?
    private var downloadContinuation: CheckedContinuation<URL, Error>?
    private var downloadedBefore: Int64 = 0
    private var downloadingLanguage: PocketTtsLanguage?
    private var downloadTask: Task<Void, Never>?

    private override init() {
        super.init()
        for language in PocketTtsLanguage.allCases {
            modelStates[language] = language.isInstalled ? .installed : .notInstalled
        }
        loadVoices()
        selectedVoiceID = UserDefaults.standard.string(forKey: Self.selectedKey)
        if let id = selectedVoiceID, !voices.contains(where: { $0.id == id }) { select(nil) }
    }

    func state(of language: PocketTtsLanguage) -> ModelState { modelStates[language] ?? .notInstalled }
    var installedLanguages: [PocketTtsLanguage] { PocketTtsLanguage.allCases.filter { state(of: $0) == .installed } }
    var isDownloading: Bool { downloadTask != nil }

    var selectedVoice: PocketVoice? {
        guard !installedLanguages.isEmpty, let selectedVoiceID else { return nil }
        return voices.first { $0.id == selectedVoiceID }
    }

    /// The cloned voice and language model to read `text` with, or nil to use the system voice:
    /// Pocket TTS speaks English and German, other languages keep the iOS voice.
    func voiceForSpeech(_ text: String) -> (voice: PocketVoice, language: PocketTtsLanguage)? {
        guard let voice = selectedVoice else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.english, .german, .dutch, .french, .spanish, .italian, .portuguese]
        recognizer.processString(text)
        guard let dominant = recognizer.dominantLanguage,
              let language = installedLanguages.first(where: { $0.naturalLanguage == dominant }) else { return nil }
        return (voice, language)
    }

    func select(_ voice: PocketVoice?) {
        selectedVoiceID = voice?.id
        UserDefaults.standard.set(voice?.id, forKey: Self.selectedKey)
    }

    // MARK: Model download

    func downloadModel(_ language: PocketTtsLanguage) {
        guard downloadTask == nil else { return }
        downloadTask = Task { [weak self] in
            await self?.runDownload(language)
            self?.downloadTask = nil
        }
    }

    func cancelDownload() {
        downloadTask?.cancel()
        session?.invalidateAndCancel()
        session = nil
    }

    private func runDownload(_ language: PocketTtsLanguage) async {
        let fm = FileManager.default
        try? fm.createDirectory(at: language.modelsDirectory, withIntermediateDirectories: true)
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
        self.session = session
        defer { session.finishTasksAndInvalidate(); self.session = nil; downloadingLanguage = nil }
        downloadingLanguage = language
        modelStates[language] = .downloading(0)
        downloadedBefore = 0
        do {
            for file in language.files {
                try Task.checkCancellation()
                let target = language.modelsDirectory.appendingPathComponent(file.local)
                let existing = (try? fm.attributesOfItem(atPath: target.path)[.size] as? NSNumber)?.int64Value
                if existing != file.bytes {
                    let temp = try await withCheckedThrowingContinuation { continuation in
                        downloadContinuation = continuation
                        session.downloadTask(with: language.url(for: file.remote)).resume()
                    }
                    let size = (try? fm.attributesOfItem(atPath: temp.path)[.size] as? NSNumber)?.int64Value
                    guard size == file.bytes else {
                        try? fm.removeItem(at: temp)
                        throw PocketTtsError.localized("pocket_tts_download_failed")
                    }
                    try? fm.removeItem(at: target)
                    try fm.moveItem(at: temp, to: target)
                }
                downloadedBefore += file.bytes
                modelStates[language] = .downloading(Double(downloadedBefore) / Double(language.totalBytes))
            }
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var root = PocketTtsModel.rootDirectory
            try? root.setResourceValues(values)
            modelStates[language] = .installed
        } catch {
            modelStates[language] = Task.isCancelled || (error as? URLError)?.code == .cancelled
                ? (language.isInstalled ? .installed : .notInstalled)
                : .failed(PocketTtsError.message(for: error, settings: AppSettings.shared))
        }
    }

    func deleteModel(_ language: PocketTtsLanguage) {
        OnDeviceTtsManager.shared.stop()
        PocketTtsEngine.shared.unload()
        try? FileManager.default.removeItem(at: language.modelsDirectory)
        try? FileManager.default.removeItem(at: language.cacheRoot.appendingPathComponent(".cache", isDirectory: true))
        modelStates[language] = .notInstalled
    }

    private func settingsText(_ key: String) -> String { AppSettings.shared.localized(key) }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The system deletes `location` when this returns, so keep the file first.
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        let moved = (try? FileManager.default.moveItem(at: location, to: kept)) != nil
        MainActor.assumeIsolated {
            if moved && (200..<300).contains(status) {
                downloadContinuation?.resume(returning: kept)
            } else {
                try? FileManager.default.removeItem(at: kept)
                downloadContinuation?.resume(throwing: PocketTtsError.localized("pocket_tts_download_failed"))
            }
            downloadContinuation = nil
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        MainActor.assumeIsolated {
            guard let language = downloadingLanguage else { return }
            let done = Double(downloadedBefore + totalBytesWritten) / Double(language.totalBytes)
            modelStates[language] = .downloading(min(1, done))
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        MainActor.assumeIsolated {
            downloadContinuation?.resume(throwing: error)
            downloadContinuation = nil
        }
    }

    // MARK: Voice library

    private func loadVoices() {
        guard let data = try? Data(contentsOf: indexURL),
              let list = try? JSONDecoder().decode([PocketVoice].self, from: data) else { voices = []; return }
        voices = list.filter { FileManager.default.fileExists(atPath: $0.audioURL.path) }
    }

    private func saveVoices() {
        try? FileManager.default.createDirectory(at: PocketTtsModel.voicesDirectory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(voices) { try? data.write(to: indexURL, options: .atomic) }
    }

    /// Converts `source` (any audio format iOS can read) to a 24 kHz mono 16-bit WAV of at most
    /// 30 seconds, encodes it with every installed language model and adds it to the library.
    func cloneVoice(from source: URL, name: String) async throws {
        let languages = installedLanguages
        guard !languages.isEmpty else { throw PocketTtsError.localized("pocket_tts_model_missing") }
        isCloning = true
        defer { isCloning = false }
        let id = UUID().uuidString
        let target = PocketTtsModel.voicesDirectory.appendingPathComponent("\(id).wav")
        try FileManager.default.createDirectory(at: PocketTtsModel.voicesDirectory, withIntermediateDirectories: true)
        try await Task.detached(priority: .userInitiated) {
            try PocketReferenceAudio.convert(source, to: target)
        }.value
        do {
            for language in languages {
                try await PocketTtsEngine.shared.encode(voicePath: target.path, language: language)
            }
        } catch {
            removeVoiceFiles(id: id)
            throw error
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let voice = PocketVoice(id: id, name: String((trimmed.isEmpty ? defaultName() : trimmed).prefix(80)), created: Date())
        voices.append(voice)
        saveVoices()
        select(voice)
    }

    func defaultName() -> String {
        String(format: settingsText("pocket_tts_voice_default_name"), voices.count + 1)
    }

    func rename(_ voice: PocketVoice, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = voices.firstIndex(of: voice) else { return }
        voices[index].name = String(trimmed.prefix(80))
        saveVoices()
    }

    func delete(_ voice: PocketVoice) {
        OnDeviceTtsManager.shared.stop()
        voices.removeAll { $0.id == voice.id }
        saveVoices()
        removeVoiceFiles(id: voice.id)
        if selectedVoiceID == voice.id { select(nil) }
    }

    private func removeVoiceFiles(id: String) {
        let fm = FileManager.default
        try? fm.removeItem(at: PocketTtsModel.voicesDirectory.appendingPathComponent("\(id).wav"))
        for language in PocketTtsLanguage.allCases {
            try? fm.removeItem(at: language.cacheRoot.appendingPathComponent(".cache/\(id).emb"))
            try? fm.removeItem(at: language.cacheRoot.appendingPathComponent(".cache/\(id).kv"))
        }
    }
}

// MARK: - Reference audio

enum PocketReferenceAudio {
    static let minimumSeconds: Double = 3
    static let maximumSeconds: Double = 30

    /// Reads any audio file iOS supports, mixes it to mono, resamples to 24 kHz, keeps the first
    /// 30 seconds and writes PCM16 WAV. Rejects short, silent and unreadable input.
    static func convert(_ source: URL, to target: URL) throws {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let input: AVAudioFile
        do { input = try AVAudioFile(forReading: source) } catch { throw PocketTtsError.unreadable }
        let inFormat = input.processingFormat
        guard let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: PocketSpeechPlayer.sampleRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inFormat, to: outFormat) else { throw PocketTtsError.unreadable }

        let maxFrames = AVAudioFrameCount(maximumSeconds * PocketSpeechPlayer.sampleRate)
        guard let output = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: maxFrames) else { throw PocketTtsError.unreadable }
        let chunk: AVAudioFrameCount = 8_192
        var finished = false
        while output.frameLength < maxFrames && !finished {
            guard let piece = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: min(chunk, maxFrames - output.frameLength)) else { break }
            var conversionError: NSError?
            let status = converter.convert(to: piece, error: &conversionError) { packets, inputStatus in
                guard let buffer = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: packets),
                      (try? input.read(into: buffer, frameCount: packets)) != nil, buffer.frameLength > 0 else {
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                inputStatus.pointee = .haveData
                return buffer
            }
            if status == .error { throw PocketTtsError.unreadable }
            if piece.frameLength > 0 {
                output.floatChannelData![0].advanced(by: Int(output.frameLength))
                    .update(from: piece.floatChannelData![0], count: Int(piece.frameLength))
                output.frameLength += piece.frameLength
            }
            if status == .endOfStream || piece.frameLength == 0 { finished = true }
        }

        let frames = Int(output.frameLength)
        guard Double(frames) >= minimumSeconds * PocketSpeechPlayer.sampleRate else { throw PocketTtsError.tooShort }
        let samples = UnsafeBufferPointer(start: output.floatChannelData![0], count: frames)
        let rms = sqrt(samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(frames))
        guard rms > 0.003 else { throw PocketTtsError.silent }

        var pcm = Data(capacity: frames * 2)
        for sample in samples {
            var value = Int16(max(-1, min(1, sample)) * Float(Int16.max)).littleEndian
            withUnsafeBytes(of: &value) { pcm.append(contentsOf: $0) }
        }
        var wav = Data()
        func append<T>(_ value: T) { var v = value; withUnsafeBytes(of: &v) { wav.append(contentsOf: $0) } }
        wav.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + pcm.count).littleEndian)
        wav.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16).littleEndian)
        append(UInt16(1).littleEndian); append(UInt16(1).littleEndian)
        append(UInt32(24_000).littleEndian); append(UInt32(48_000).littleEndian)
        append(UInt16(2).littleEndian); append(UInt16(16).littleEndian)
        wav.append(contentsOf: Array("data".utf8)); append(UInt32(pcm.count).littleEndian)
        wav.append(pcm)
        try wav.write(to: target, options: .atomic)
    }
}
