import AVFoundation
import Speech
import SwiftUI

/// Speech to text for a new task. Listens until a pause, a tap, or the sheet closes.
@MainActor
@Observable
final class Dictation {
    private(set) var listening = false
    /// Everything so far: what was typed before, and what was said.
    private(set) var text: String?
    private(set) var hint: String?

    private var before = ""
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var engine: AVAudioEngine?
    private var silence: Task<Void, Never>?
    /// Answers of an earlier recording are ignored.
    private var run = 0

    func start(language: String, after typed: String) {
        guard !listening else { return }
        run += 1
        let run = run
        before = typed.isEmpty ? "" : typed + " "
        text = nil
        listening = true
        hint = "Listening"
        Task {
            guard await Self.allowed() else { return fail(run, "Allow the microphone and speech recognition for Momentum in the phone's Settings.") }
            guard run == self.run, listening else { return }
            do { try listen(language, run) } catch { fail(run, "The microphone isn't available right now.") }
        }
    }

    func stop() {
        guard listening || engine != nil else { return }
        listening = false
        hint = nil
        silence?.cancel()
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        request?.endAudio()
        request = nil
        // The last words may still come in for a moment.
        task?.finish()
        task = nil
        let run = run
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            // After that, what is typed is not replaced by late words.
            if let self, run == self.run, !listening { self.run += 1 }
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func fail(_ run: Int, _ message: String) {
        guard run == self.run else { return }
        stop()
        listening = false
        hint = message
    }

    private nonisolated static func allowed() async -> Bool {
        let speech = await withCheckedContinuation { done in
            SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0 == .authorized) }
        }
        guard speech else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    private func listen(_ language: String, _ run: Int) throws {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)), recognizer.isAvailable else {
            return fail(run, "Speech in this language isn't available right now.")
        }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try session.setActive(true, options: .notifyOthersOnDeactivation)
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        let engine = AVAudioEngine()
        try Self.feed(request, from: engine)
        self.recognizer = recognizer
        self.request = request
        self.engine = engine
        task = Self.recognize(request, with: recognizer) { [weak self] words, ended in
            Task { @MainActor in self?.heard(words, ended: ended, run) }
        }
        waitForSilence(run, seconds: 8)
    }

    /// The audio thread calls the tap, so neither closure may belong to the main actor.
    private nonisolated static func feed(_ request: SFSpeechAudioBufferRecognitionRequest, from engine: AVAudioEngine) throws {
        let input = engine.inputNode
        nonisolated(unsafe) let sink = request
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in sink.append(buffer) }
        engine.prepare()
        try engine.start()
    }

    private nonisolated static func recognize(_ request: SFSpeechAudioBufferRecognitionRequest, with recognizer: SFSpeechRecognizer,
                                              _ report: @escaping @Sendable (String?, Bool) -> Void) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            report(result?.bestTranscription.formattedString, error != nil || (result?.isFinal ?? false))
        }
    }

    private func heard(_ words: String?, ended: Bool, _ run: Int) {
        guard run == self.run else { return }
        if let words, !words.isEmpty {
            text = before + words
            if listening { waitForSilence(run, seconds: 2.5) }
        }
        guard ended, listening else { return }
        let nothing = text == nil
        stop()
        if nothing { hint = "Nothing heard. Tap the microphone to try again." }
    }

    private func waitForSilence(_ run: Int, seconds: Double) {
        silence?.cancel()
        silence = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, run == self.run, listening else { return }
            let nothing = text == nil
            stop()
            if nothing { hint = "Nothing heard. Tap the microphone to try again." }
        }
    }
}
