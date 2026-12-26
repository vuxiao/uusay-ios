import AVFoundation
import Foundation
import Speech

/// Nonisolated bridge keeping AVAudioEngine tap closure off @MainActor for Swift 6 strict safety.
private final class AudioTapBridge: @unchecked Sendable {
    let request: SFSpeechAudioBufferRecognitionRequest
    let onLevel: @Sendable (Float) -> Void

    init(request: SFSpeechAudioBufferRecognitionRequest, onLevel: @escaping @Sendable (Float) -> Void) {
        self.request = request
        self.onLevel = onLevel
    }

    func install(on inputNode: AVAudioInputNode, format: AVAudioFormat) {
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            self.request.append(buffer)
            guard let channelData = buffer.floatChannelData?[0] else { return }
            let frameLength = Int(buffer.frameLength)
            guard frameLength > 0 else { return }
            var sum: Float = 0
            var i = 0
            while i < frameLength {
                let s = channelData[i]
                sum += s * s
                i += 1
            }
            let rms = sqrt(sum / Float(frameLength))
            let normalized = min(1.0, max(0.08, rms * 14.0))
            self.onLevel(normalized)
        }
    }
}

@MainActor
@Observable
public final class VoiceDictationEngine {
    public var isRecording = false
    public var transcript = ""
    public var errorMessage: String?
    public var audioLevels: [Float] = Array(repeating: 0.14, count: 16)

    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var tapBridge: AudioTapBridge?

    public init() {}

    public func start(localeIdentifier: String = "zh-CN") async -> Bool {
        guard !isRecording else { return true }
        errorMessage = nil
        transcript = ""

        let speechStatus = await Self.requestSpeechPermission()
        guard speechStatus == .authorized else {
            errorMessage = "请在系统设置中允许语音识别权限"
            return false
        }

        let micAllowed = await Self.requestMicPermission()
        guard micAllowed else {
            errorMessage = "请在系统设置中允许麦克风权限"
            return false
        }

        let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier))
            ?? SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
            ?? SFSpeechRecognizer()
        guard let recognizer, recognizer.isAvailable else {
            errorMessage = "当前设备的语音识别服务暂不可用"
            return false
        }

        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.record, mode: .measurement, options: [.duckOthers])
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)

            let engine = AVAudioEngine()
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            if recognizer.supportsOnDeviceRecognition {
                request.requiresOnDeviceRecognition = false
            }

            let bridge = AudioTapBridge(request: request) { [weak self] level in
                Task { @MainActor [weak self] in
                    guard let self, self.isRecording else { return }
                    self.audioLevels.removeFirst()
                    self.audioLevels.append(level)
                }
            }

            let inputNode = engine.inputNode
            let format = inputNode.outputFormat(forBus: 0)
            bridge.install(on: inputNode, format: format)

            engine.prepare()
            try engine.start()

            self.audioEngine = engine
            self.recognitionRequest = request
            self.tapBridge = bridge
            self.isRecording = true

            recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
                let text = result?.bestTranscription.formattedString
                let isFinal = result?.isFinal ?? false
                let errText = error?.localizedDescription
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let text, !text.isEmpty {
                        self.transcript = text
                    }
                    if isFinal || errText != nil {
                        if let errText, self.transcript.isEmpty, self.isRecording {
                            self.errorMessage = errText
                        }
                        self.cleanup()
                    }
                }
            }
            return true
        } catch {
            errorMessage = "无法启动麦克风：\(error.localizedDescription)"
            cleanup()
            return false
        }
    }

    public func stop() -> String {
        let final = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        recognitionRequest?.endAudio()
        cleanup()
        return final
    }

    public func cancel() {
        transcript = ""
        recognitionTask?.cancel()
        cleanup()
    }

    private func cleanup() {
        isRecording = false
        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            if engine.isRunning {
                engine.stop()
            }
        }
        recognitionRequest = nil
        recognitionTask = nil
        tapBridge = nil
        audioEngine = nil
        audioLevels = Array(repeating: 0.14, count: 16)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private static func requestSpeechPermission() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    private static func requestMicPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }
}
