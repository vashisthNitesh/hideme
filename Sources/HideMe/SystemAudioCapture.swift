import AVFoundation
import CoreAudio
import CoreMedia
import Foundation
@preconcurrency import ScreenCaptureKit

protocol AudioCaptureDelegate: AnyObject, Sendable {
    func didReceiveAudioBuffer(_ buffer: AVAudioPCMBuffer, source: AudioSourceKind, level: Float)
    func didEncounterCaptureError(_ error: Error, source: AudioSourceKind)
}

enum SystemAudioCaptureError: LocalizedError {
    case failedToCreateTap(String)
    case failedToCreateAggregateDevice(String)
    case invalidTapFormat
    case failedToStartIOProc(OSStatus)
    case noDisplayFound
    case screenCaptureFailed(String)

    var errorDescription: String? {
        switch self {
        case .failedToCreateTap(let msg):
            return "Could not create system audio tap: \(msg)"
        case .failedToCreateAggregateDevice(let msg):
            return "Could not create aggregate audio device: \(msg)"
        case .invalidTapFormat:
            return "System audio tap returned an unsupported audio format."
        case .failedToStartIOProc(let status):
            return "Failed to start audio capture (OSStatus \(status)). Check System Settings > Privacy & Security > System Audio Recording Only."
        case .noDisplayFound:
            return "No display found for ScreenCaptureKit audio capture."
        case .screenCaptureFailed(let msg):
            return "ScreenCaptureKit audio failed: \(msg)"
        }
    }
}

// MARK: - CoreAudio Process Tap Engine (No Screen Recording permission needed)

final class CoreAudioTapEngine: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.hideme.coreaudio.tap", qos: .userInitiated)
    private var tap: AudioHardwareTap?
    private var aggregateDevice: AudioHardwareAggregateDevice?
    private var ioProcID: AudioDeviceIOProcID?
    private var tapFormat: AVAudioFormat?
    private var isRunning = false

    weak var delegate: AudioCaptureDelegate?

    func start() throws {
        stop()

        var excludedProcesses: [AudioObjectID] = []
        let currentPID = ProcessInfo.processInfo.processIdentifier
        if let selfProcess = try? AudioHardwareSystem.shared.process(for: currentPID) {
            excludedProcesses.append(selfProcess.id)
        }

        let tapDescription = CATapDescription(stereoGlobalTapButExcludeProcesses: excludedProcesses)
        tapDescription.name = "HideMe System Audio Tap"
        tapDescription.uuid = UUID()
        tapDescription.isPrivate = true
        tapDescription.muteBehavior = .unmuted

        guard let createdTap = try? AudioHardwareSystem.shared.makeProcessTap(description: tapDescription) else {
            throw SystemAudioCaptureError.failedToCreateTap("AudioHardwareSystem.makeProcessTap returned nil.")
        }
        self.tap = createdTap

        let tapUID: String
        var asbd: AudioStreamBasicDescription
        do {
            tapUID = try createdTap.uid
            asbd = try createdTap.format
        } catch {
            cleanupResources()
            throw SystemAudioCaptureError.failedToCreateTap(error.localizedDescription)
        }

        guard let avFormat = AVAudioFormat(streamDescription: &asbd) else {
            cleanupResources()
            throw SystemAudioCaptureError.invalidTapFormat
        }
        self.tapFormat = avFormat

        let aggregateUID = UUID().uuidString
        let aggregateDescription: [String: Any] = [
            kAudioAggregateDeviceNameKey: "HideMe-SystemTap",
            kAudioAggregateDeviceUIDKey: aggregateUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapDriftCompensationKey: true,
                    kAudioSubTapUIDKey: tapUID
                ]
            ]
        ]

        guard let aggDevice = try? AudioHardwareSystem.shared.makeAggregateDevice(description: aggregateDescription) else {
            cleanupResources()
            throw SystemAudioCaptureError.failedToCreateAggregateDevice("makeAggregateDevice returned nil.")
        }
        self.aggregateDevice = aggDevice

        let deviceID = aggDevice.id
        var procID: AudioDeviceIOProcID?
        let capturedFormat = avFormat

        let createStatus = AudioDeviceCreateIOProcIDWithBlock(&procID, deviceID, queue) { [weak self] _, inInputData, _, _, _ in
            guard let self, self.isRunning else { return }
            self.handleInputAudioBufferList(inInputData, format: capturedFormat)
        }

        guard createStatus == noErr, let validProcID = procID else {
            cleanupResources()
            throw SystemAudioCaptureError.failedToStartIOProc(createStatus)
        }
        self.ioProcID = validProcID

        let startStatus = AudioDeviceStart(deviceID, validProcID)
        guard startStatus == noErr else {
            cleanupResources()
            throw SystemAudioCaptureError.failedToStartIOProc(startStatus)
        }

        self.isRunning = true
    }

    func stop() {
        isRunning = false
        cleanupResources()
    }

    private func cleanupResources() {
        if let agg = aggregateDevice, let procID = ioProcID {
            AudioDeviceStop(agg.id, procID)
            AudioDeviceDestroyIOProcID(agg.id, procID)
        }
        ioProcID = nil

        if let agg = aggregateDevice {
            try? AudioHardwareSystem.shared.destroyAggregateDevice(agg)
        }
        aggregateDevice = nil

        if let createdTap = tap {
            try? AudioHardwareSystem.shared.destroyProcessTap(createdTap)
        }
        tap = nil
        tapFormat = nil
    }

    private func handleInputAudioBufferList(_ inputData: UnsafePointer<AudioBufferList>, format: AVAudioFormat) {
        let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
        guard let firstBuffer = abl.first, firstBuffer.mDataByteSize > 0 else { return }

        let bytesPerFrame = Int(format.streamDescription.pointee.mBytesPerFrame)
        guard bytesPerFrame > 0 else { return }

        let frameCount = AVAudioFrameCount(Int(firstBuffer.mDataByteSize) / bytesPerFrame)
        guard frameCount > 0, let pcmBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            return
        }
        pcmBuffer.frameLength = frameCount

        let dstList = UnsafeMutableAudioBufferListPointer(pcmBuffer.mutableAudioBufferList)
        let bufferCount = min(abl.count, dstList.count)
        for i in 0..<bufferCount {
            let src = abl[i]
            guard let srcData = src.mData, let dstData = dstList[i].mData else { continue }
            let copyBytes = min(Int(src.mDataByteSize), Int(dstList[i].mDataByteSize))
            memcpy(dstData, srcData, copyBytes)
            dstList[i].mDataByteSize = UInt32(copyBytes)
        }

        let level = AudioLevelMeter.computeRMS(buffer: pcmBuffer)
        delegate?.didReceiveAudioBuffer(pcmBuffer, source: .system, level: level)
    }

    deinit {
        stop()
    }
}

// MARK: - ScreenCaptureKit Audio Engine (Fallback / Alternative)

final class ScreenCaptureKitAudioEngine: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private var stream: SCStream?
    private let audioQueue = DispatchQueue(label: "com.hideme.sck.audio", qos: .userInitiated)
    weak var delegate: AudioCaptureDelegate?

    func start() async throws {
        await stop()

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first else {
            throw SystemAudioCaptureError.noDisplayFound
        }

        let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2
        // Minimal video footprint since we only consume audio.
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        config.showsCursor = false

        let scStream = SCStream(filter: filter, configuration: config, delegate: self)
        try scStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        try await scStream.startCapture()
        self.stream = scStream
    }

    func stop() async {
        if let stream {
            try? await stream.stopCapture()
        }
        stream = nil
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid else { return }
        guard let pcmBuffer = sampleBuffer.toAVAudioPCMBuffer() else { return }
        let level = AudioLevelMeter.computeRMS(buffer: pcmBuffer)
        delegate?.didReceiveAudioBuffer(pcmBuffer, source: .system, level: level)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        delegate?.didEncounterCaptureError(error, source: .system)
    }
}

// MARK: - Helpers

enum AudioLevelMeter {
    static func computeRMS(buffer: AVAudioPCMBuffer) -> Float {
        guard let channelData = buffer.floatChannelData else { return 0 }
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return 0 }

        let samples = channelData[0]
        var sumSquares: Float = 0
        for i in 0..<frames {
            let s = samples[i]
            sumSquares += s * s
        }
        let rms = sqrt(sumSquares / Float(frames))
        // Normalize gently for UI meter (0.0 ... 1.0)
        return min(max(rms * 5.0, 0), 1.0)
    }
}

private extension CMSampleBuffer {
    func toAVAudioPCMBuffer() -> AVAudioPCMBuffer? {
        guard let formatDesc = CMSampleBufferGetFormatDescription(self),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else {
            return nil
        }
        var asbd = asbdPtr.pointee
        guard let format = AVAudioFormat(streamDescription: &asbd) else {
            return nil
        }

        let numSamples = CMSampleBufferGetNumSamples(self)
        guard numSamples > 0,
              let pcmBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(numSamples)) else {
            return nil
        }
        pcmBuffer.frameLength = AVAudioFrameCount(numSamples)

        var blockBuffer: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            self,
            bufferListSizeNeededOut: nil,
            bufferListOut: pcmBuffer.mutableAudioBufferList,
            bufferListSize: MemoryLayout<AudioBufferList>.size + MemoryLayout<AudioBuffer>.size * max(0, Int(format.channelCount) - 1),
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &blockBuffer
        )

        guard status == noErr else { return nil }
        return pcmBuffer
    }
}
