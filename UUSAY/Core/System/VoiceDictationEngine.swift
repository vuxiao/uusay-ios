import AVFoundation
import Foundation
import Speech

/// Nonisolated bridge keeping all AVFoundation / Speech framework closures completely off @MainActor
/// so Swift 6 strict concurrency never traps with EXC_BREAKPOINT on background audio/auth queues.
private final class VoiceSessionBridge: @unchecked Sendable {
    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let lock = NSLock()

    static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    static func requestMicAuthorization() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    func startAudioAndRecognition(
        recognizer: SFSpeechRecognizer,
        onLevel: @escaping @Sendable (Float) -> Void,
        onText: @escaping @Sendable (String?, Bool, String?) -> Void
    ) throws {
        stop(endAudio: false)

        let audioSession = AVAudioSession.sharedInstance()
        try audioSession.setCategory(.record, mode: .measurement, options: [.duckOthers])
        try audioSession.setActive(true, options: .notifyOthersOnDeactivation)

        let engine = AVAudioEngine()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        // 不强制端侧识别：部分 zh-CN 机型/地区尚未下载离线识别资源时，
        // requiresOnDeviceRecognition = true 会让任务立即以 kAFAssistantError 失败，
        // 表现为录音条一闪而过甚至完全没有语音输入。让系统自行选择端侧或在线路径。
        request.requiresOnDeviceRecognition = false
        request.addsPunctuation = true

        let inputNode = engine.inputNode
        let rawFormat = inputNode.outputFormat(forBus: 0)
        // Guard against invalid/zero audio format routes (e.g. simulator or route transition) to avoid NSException!
        let safeFormat: AVAudioFormat? = (rawFormat.sampleRate > 0 && rawFormat.channelCount > 0) ? rawFormat : nil

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: safeFormat) { buffer, _ in
            request.append(buffer)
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
            // dB mapping gives quiet speech visible movement while leaving a
            // small floor for room tone; the waveform maps this to amplitude.
            let db = 20 * log10(max(rms, 1e-5))
            let normalized = min(1.0, max(0.06, (db + 55) / 45))
            onLevel(normalized)
        }

        engine.prepare()
        try engine.start()

        let task = recognizer.recognitionTask(with: request) { result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let errText = error?.localizedDescription
            onText(text, isFinal, errText)
        }

        lock.lock()
        self.audioEngine = engine
        self.recognitionRequest = request
        self.recognitionTask = task
        lock.unlock()
    }

    /// 结束音频输入但保留识别任务与音频会话，等待系统把最终识别结果回调完。
    func endInput() {
        lock.lock()
        let engine = audioEngine
        let request = recognitionRequest
        audioEngine = nil
        recognitionRequest = nil
        lock.unlock()

        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            if engine.isRunning {
                engine.stop()
            }
        }
        request?.endAudio()
    }

    func stop(endAudio: Bool) {
        lock.lock()
        let engine = audioEngine
        let request = recognitionRequest
        let task = recognitionTask
        audioEngine = nil
        recognitionRequest = nil
        recognitionTask = nil
        lock.unlock()

        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            if engine.isRunning {
                engine.stop()
            }
        }
        if endAudio {
            request?.endAudio()
        } else {
            task?.cancel()
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        // 录音结束后恢复播放类目，避免后续朗读/视频等系统语音因为残留的 .record 类目而异常。
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.duckOthers])
    }
}

@MainActor
@Observable
public final class VoiceDictationEngine {
    public var isRecording = false
    public var isHoldMode = false
    public var isCancelingHold = false
    public var transcript = ""
    public var errorMessage: String?
    public var audioLevels: [Float] = Array(repeating: 0.10, count: 24)
    /// 系统识别在用户未点「完成」时自行收尾（例如长时间听写触达识别上限或路由变化），
    /// 这里把已经识别出的文字交出去，由输入岛自动填回输入框，避免录音条消失、文字被吞。
    public var autoCommittedText: String?

    private let bridge = VoiceSessionBridge()
    private var startGeneration: UInt64 = 0
    private var isUserEnding = false
    private var receivedFinal = false

    public init() {}

    public func start(localeIdentifier: String = "zh-CN", holdMode: Bool = false) async -> Bool {
        if isRecording {
            isHoldMode = holdMode
            return true
        }
        startGeneration &+= 1
        let gen = startGeneration
        errorMessage = nil
        transcript = ""
        autoCommittedText = nil
        isCancelingHold = false
        isHoldMode = holdMode
        isUserEnding = false
        receivedFinal = false

        let speechStatus = await VoiceSessionBridge.requestSpeechAuthorization()
        guard gen == startGeneration else { return false }
        guard speechStatus == .authorized else {
            errorMessage = "请在系统设置中允许语音识别权限"
            return false
        }

        let micAllowed = await VoiceSessionBridge.requestMicAuthorization()
        guard gen == startGeneration else { return false }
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
            try bridge.startAudioAndRecognition(
                recognizer: recognizer,
                onLevel: { [weak self] level in
                    Task { @MainActor [weak self] in
                        guard let self, self.isRecording else { return }
                        if !self.audioLevels.isEmpty {
                            self.audioLevels.removeFirst()
                        }
                        self.audioLevels.append(level)
                    }
                },
                onText: { [weak self] text, isFinal, errText in
                    Task { @MainActor [weak self] in
                        guard let self, gen == self.startGeneration else { return }
                        if let text, !text.isEmpty {
                            self.transcript = text
                        }
                        if isFinal || errText != nil {
                            if let errText, self.transcript.isEmpty {
                                self.errorMessage = errText
                            }
                            if self.isUserEnding {
                                // 用户已松手，这里等最后几个字收尾，由 stopAndCollect 统一交回。
                                self.receivedFinal = true
                                return
                            }
                            // 能走到这里说明不是用户主动 stop()/cancel()（那会推进 startGeneration，
                            // 上面 guard 已拦掉旧回调），属于识别服务自行收尾：把已有文字自动交回输入框。
                            let finalized = self.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !finalized.isEmpty {
                                self.autoCommittedText = finalized
                            }
                            self.resetState(endAudio: false)
                        }
                    }
                }
            )
            self.isRecording = true
            return true
        } catch {
            errorMessage = "无法启动麦克风：\(error.localizedDescription)"
            resetState(endAudio: false)
            return false
        }
    }

    public func stop() -> String {
        startGeneration &+= 1
        isUserEnding = false
        receivedFinal = false
        let final = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        resetState(endAudio: true)
        return final
    }

    /// 松开手/点完成时使用：先结束音频输入，但**不立刻取消识别任务**，
    /// 等系统把最后几个字的结果回调回来（或最多 650ms），再统一收尾。
    /// 旧实现同步 stop 会抢先推进 generation，把最后一段识别结果直接丢弃，
    /// 导致长按说完松手时经常没有文字、像是没反应。
    public func stopAndCollect() async -> String {
        guard isRecording else {
            let final = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            startGeneration &+= 1
            isUserEnding = false
            receivedFinal = false
            autoCommittedText = nil
            resetState(endAudio: false)
            return final
        }
        isUserEnding = true
        receivedFinal = false
        let gen = startGeneration
        // End input only: keep the recognition task and audio session alive long
        // enough to flush the final result, then resetState deactivates cleanly.
        bridge.endInput()

        let deadline = ContinuousClock.now.advanced(by: .milliseconds(650))
        var lastText = transcript
        var stableTicks = 0
        while ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(45))
            guard gen == startGeneration else { return "" }
            if receivedFinal { break }
            if transcript != lastText {
                lastText = transcript
                stableTicks = 0
            } else if !transcript.isEmpty {
                stableTicks += 1
                if stableTicks >= 4 { break }
            }
        }
        guard gen == startGeneration else { return "" }
        let final = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        startGeneration &+= 1
        isUserEnding = false
        receivedFinal = false
        autoCommittedText = nil
        resetState(endAudio: false)
        return final
    }

    public func cancel() {
        startGeneration &+= 1
        isUserEnding = false
        receivedFinal = false
        transcript = ""
        autoCommittedText = nil
        errorMessage = nil
        resetState(endAudio: false)
    }

    private func resetState(endAudio: Bool) {
        isRecording = false
        isHoldMode = false
        isCancelingHold = false
        audioLevels = Array(repeating: 0.10, count: 24)
        bridge.stop(endAudio: endAudio)
    }
}
