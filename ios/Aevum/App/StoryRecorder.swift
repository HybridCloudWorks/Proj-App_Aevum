import AVFoundation
import Observation
import Speech

/// Records somebody telling a story, in one file, with pauses if they need them.
@MainActor
@Observable
final class StoryRecorder {
    enum Phase: Equatable { case ready, recording, paused, finished, refused, failed }

    /// Speech needs little: a quarter of an hour is about 7 MB.
    static let longest: TimeInterval = 15 * 60
    private static let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: 44_100,
        AVNumberOfChannelsKey: 1,
        AVEncoderBitRateKey: 64_000,
    ]

    private(set) var phase: Phase = .ready
    private(set) var seconds: TimeInterval = 0
    /// How loud it was, a few times a second, from 0 to 1.
    private(set) var levels: [Double] = []
    private(set) var data: Data?

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var meter: Task<Void, Never>?
    @ObservationIgnored private let file = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).m4a")

    func start() async {
        guard await AVAudioApplication.requestRecordPermission() else {
            phase = .refused
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker])
            try session.setActive(true)
            let recorder = try AVAudioRecorder(url: file, settings: Self.settings)
            recorder.isMeteringEnabled = true
            guard recorder.record() else { throw AevumError.unavailable }
            self.recorder = recorder
            phase = .recording
            watch()
        } catch {
            phase = .failed
        }
    }

    func pause() {
        guard phase == .recording else { return }
        recorder?.pause()
        phase = .paused
    }

    func resume() {
        guard phase == .paused else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        phase = recorder?.record() == true ? .recording : .failed
    }

    func finish() {
        guard let recorder, phase == .recording || phase == .paused else { return }
        seconds = recorder.currentTime
        recorder.stop()
        meter?.cancel()
        data = try? Data(contentsOf: file)
        phase = data == nil ? .failed : .finished
        clearUp()
    }

    /// Forgets the recording. Nothing was sent anywhere yet.
    func discard() {
        recorder?.stop()
        meter?.cancel()
        clearUp()
    }

    private func clearUp() {
        recorder = nil
        try? FileManager.default.removeItem(at: file)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Follows the recorder, and notices when a phone call stopped it.
    private func watch() {
        meter = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, let recorder = self.recorder else { return }
                guard self.phase == .recording else { continue }
                guard recorder.isRecording else {
                    self.phase = .paused
                    continue
                }
                recorder.updateMeters()
                self.seconds = recorder.currentTime
                self.levels.append(min(max(Double(recorder.averagePower(forChannel: 0)) / 50 + 1, 0), 1))
                self.levels = Array(self.levels.suffix(60))
                if self.seconds >= Self.longest { self.finish() }
            }
        }
    }
}

/// Plays one story.
@MainActor
@Observable
final class StoryPlayer {
    private(set) var isPlaying = false
    private(set) var position: TimeInterval = 0
    private(set) var length: TimeInterval = 0

    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var follow: Task<Void, Never>?

    var isLoaded: Bool { length > 0 }

    func load(_ data: Data) throws {
        let player = try AVAudioPlayer(data: data)
        self.player = player
        length = player.duration
    }

    func play() {
        guard let player else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        isPlaying = player.play()
        follow = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard let self, let player = self.player else { return }
                self.position = player.currentTime
                if !player.isPlaying {
                    self.isPlaying = false
                    return
                }
            }
        }
    }

    func pause() {
        player?.pause()
        follow?.cancel()
        isPlaying = false
    }

    func move(to position: TimeInterval) {
        player?.currentTime = position
        self.position = position
    }
}

/// Writes down what somebody says, on the device.
enum StoryWriter {
    /// Nil when this device can't do it for the person's language.
    static func text(of sound: Data) async -> String? {
        guard SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current) else {
            return nil
        }
        let file = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            try sound.write(to: file, options: [.atomic, .completeFileProtection])
            let writer = SpeechTranscriber(locale: locale, preset: .transcription)
            // Apple's language file, the first time somebody uses this.
            if let download = try await AssetInventory.assetInstallationRequest(supporting: [writer]) {
                try await download.downloadAndInstall()
            }
            let analyzer = SpeechAnalyzer(modules: [writer])
            let reading = Task {
                var text = ""
                for try await result in writer.results { text += String(result.text.characters) }
                return text
            }
            if let last = try await analyzer.analyzeSequence(from: AVAudioFile(forReading: file)) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            return try await reading.value.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }
}
