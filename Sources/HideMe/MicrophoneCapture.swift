import AVFoundation
import Foundation

enum MicrophoneCaptureError: LocalizedError {
    case permissionDenied
    case invalidInputFormat

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Microphone permission denied. Enable it in System Settings > Privacy & Security > Microphone."
        case .invalidInputFormat:
            return "No valid microphone input format available."
        }
    }
}

final class MicrophoneCaptureEngine: @unchecked Sendable {
    private var engine: AVAudioEngine?
    weak var delegate: AudioCaptureDelegate?

    func start() async throws {
        let granted = await requestPermission()
        guard granted else {
            throw MicrophoneCaptureError.permissionDenied
        }

        stop()

        let audioEngine = AVAudioEngine()
        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            throw MicrophoneCaptureError.invalidInputFormat
        }

        inputNode.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            let level = AudioLevelMeter.computeRMS(buffer: buffer)
            self.delegate?.didReceiveAudioBuffer(buffer, source: .mic, level: level)
        }

        audioEngine.prepare()
        try audioEngine.start()
        self.engine = audioEngine
    }

    func stop() {
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
    }

    private func requestPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        default:
            return false
        }
    }

    deinit {
        stop()
    }
}
