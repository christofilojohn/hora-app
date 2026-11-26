import AVFoundation
import Foundation
import Observation
import Speech

/// Short-burst, hold-to-talk dictation using on-device recognition only.
/// If on-device recognition isn't supported for the user's language, or permission is
/// denied, it reports why and the UI falls back to the keyboard. Audio never leaves the device.
@Observable
final class SpeechService {
    enum Status: Equatable {
        case idle
        case listening
        case unavailable(String)
    }

    private(set) var status: Status = .idle
    /// Live transcript of the current burst.
    private(set) var transcript = ""
    /// Which mic button started the current burst, so only it receives the text.
    private(set) var ownerID: UUID?

    @ObservationIgnored private var session: DictationSession?
    @ObservationIgnored private var autoStop: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    static let maxBurst: Duration = .seconds(20)

    var speechAuthorization: SFSpeechRecognizerAuthorizationStatus { SFSpeechRecognizer.authorizationStatus() }
    var micPermission: AVAudioApplication.recordPermission { AVAudioApplication.shared.recordPermission }

    var isListening: Bool { status == .listening }

    /// Whether on-device recognition exists for the current language on this device.
    var supportsOnDevice: Bool { Self.makeRecognizer()?.supportsOnDeviceRecognition ?? false }

    private static func makeRecognizer() -> SFSpeechRecognizer? {
        SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    }

    func start(owner: UUID) async {
        guard session == nil else { return }
        ownerID = owner
        transcript = ""
        status = .idle

        let speech = await Self.requestSpeechAuthorization()
        guard speech == .authorized else {
            status = .unavailable("Dictation needs Speech Recognition permission. You can type instead, or allow it in Settings.")
            return
        }
        let mic = await AVAudioApplication.requestRecordPermission()
        guard mic else {
            status = .unavailable("Dictation needs microphone access. You can type instead, or allow it in Settings.")
            return
        }
        guard let recognizer = Self.makeRecognizer(), recognizer.isAvailable else {
            status = .unavailable("Dictation isn't available right now. Type instead.")
            return
        }
        guard recognizer.supportsOnDeviceRecognition else {
            status = .unavailable("On-device dictation isn't available for your language on this device, and Hora never sends audio off it. Type instead.")
            return
        }

        generation += 1
        let gen = generation
        let dictation = DictationSession()
        do {
            try dictation.start(recognizer: recognizer) { [weak self] text, isFinal in
                Task { @MainActor in
                    guard let self, self.generation == gen else { return }
                    if let text { self.transcript = text }
                    if isFinal, self.session == nil { self.status = .idle }
                }
            }
        } catch {
            status = .unavailable("Couldn't start the microphone. Type instead.")
            return
        }
        session = dictation
        status = .listening
        autoStop?.cancel()
        autoStop = Task { [weak self] in
            try? await Task.sleep(for: Self.maxBurst)
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    func stop() {
        autoStop?.cancel()
        autoStop = nil
        session?.stop()
        session = nil
        if status == .listening { status = .idle }
    }

    func clearError() {
        if case .unavailable = status { status = .idle }
    }

    nonisolated private static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        let current = SFSpeechRecognizer.authorizationStatus()
        guard current == .notDetermined else { return current }
        return await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
        }
    }
}

/// Owns the audio engine and recognition request for one burst. Runs its callbacks on
/// audio / recognition threads, so it is deliberately nonisolated.
nonisolated private final class DictationSession: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let request = SFSpeechAudioBufferRecognitionRequest()
    private var task: SFSpeechRecognitionTask?

    func start(recognizer: SFSpeechRecognizer, onResult: @escaping @Sendable (String?, Bool) -> Void) throws {
        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.record, mode: .measurement, options: .duckOthers)
        try audio.setActive(true, options: .notifyOthersOnDeactivation)

        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.addsPunctuation = false

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        let request = self.request
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
        engine.prepare()
        try engine.start()

        task = recognizer.recognitionTask(with: request) { result, error in
            let text = result?.bestTranscription.formattedString
            onResult(text, result?.isFinal ?? (error != nil))
        }
    }

    func stop() {
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request.endAudio()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
