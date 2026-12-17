import AVFoundation
import Foundation
import Speech

enum TranscriberError: LocalizedError {
    case speechTranscriberUnavailable
    case unsupportedLocale(String)
    case missingAudioFormat

    var errorDescription: String? {
        switch self {
        case .speechTranscriberUnavailable:
            return "On-device SpeechTranscriber is not available on this Mac."
        case .unsupportedLocale(let id):
            return "Speech recognition locale '\(id)' is not supported on this device."
        case .missingAudioFormat:
            return "Could not determine a compatible audio format for SpeechTranscriber."
        }
    }
}

final class SingleSourceTranscriber: @unchecked Sendable {
    typealias ResultHandler = @Sendable (_ source: AudioSourceKind, _ text: String, _ isFinal: Bool) -> Void
    typealias ErrorHandler = @Sendable (_ source: AudioSourceKind, _ error: Error) -> Void

    let source: AudioSourceKind
    private let locale: Locale
    private let onResult: ResultHandler
    private let onError: ErrorHandler

    private let lock = NSLock()
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var targetFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var lastInputFormat: AVAudioFormat?
    private var analyzer: SpeechAnalyzer?
    private var resultTask: Task<Void, Never>?
    private var analyzerTask: Task<Void, Never>?
    private var isStopped = false

    init(
        source: AudioSourceKind,
        locale: Locale,
        onResult: @escaping ResultHandler,
        onError: @escaping ErrorHandler
    ) {
        self.source = source
        self.locale = locale
        self.onResult = onResult
        self.onError = onError
    }

    func start() async throws {
        let speechLocales = await SpeechTranscriber.supportedLocales
        let speechLocale = await SpeechTranscriber.supportedLocale(equivalentTo: locale)
        let speechExactMatch = speechLocale.flatMap { candidate in
            speechLocales.contains(where: { $0.identifier == candidate.identifier }) ? candidate : nil
        }

        var selectedModule: (any SpeechModule)?
        var selectedStatus: AssetInventory.Status = .unsupported

        if let speechExactMatch, SpeechTranscriber.isAvailable {
            let candidate = SpeechTranscriber(
                locale: speechExactMatch,
                transcriptionOptions: [],
                reportingOptions: [.volatileResults, .fastResults],
                attributeOptions: [.audioTimeRange]
            )
            let status = await AssetInventory.status(forModules: [candidate])
            if status != .unsupported {
                selectedModule = candidate
                selectedStatus = status
            }
        }

        if selectedModule == nil, let dictationLocale = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
            let candidate = DictationTranscriber(
                locale: dictationLocale,
                contentHints: [],
                transcriptionOptions: [.punctuation],
                reportingOptions: [.volatileResults, .frequentFinalization],
                attributeOptions: [.audioTimeRange]
            )
            let status = await AssetInventory.status(forModules: [candidate])
            if status != .unsupported {
                selectedModule = candidate
                selectedStatus = status
            }
        }

        guard let activeModule = selectedModule else {
            throw TranscriberError.unsupportedLocale(locale.identifier)
        }

        switch selectedStatus {
        case .unsupported:
            throw TranscriberError.unsupportedLocale(locale.identifier)
        case .supported, .downloading:
            _ = try? await AssetInventory.reserve(locale: locale)
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [activeModule]) {
                try await request.downloadAndInstall()
            }
        case .installed:
            break
        @unknown default:
            break
        }

        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [activeModule]) else {
            throw TranscriberError.missingAudioFormat
        }

        let options = SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .whileInUse)
        let speechAnalyzer = SpeechAnalyzer(modules: [activeModule], options: options)
        try await speechAnalyzer.prepareToAnalyze(in: format)

        let (stream, cont) = AsyncStream.makeStream(
            of: AnalyzerInput.self,
            bufferingPolicy: .bufferingNewest(64)
        )

        activate(format: format, continuation: cont, analyzer: speechAnalyzer)

        let src = self.source
        let resultCb = self.onResult
        let errorCb = self.onError

        resultTask = Task {
            do {
                if let st = activeModule as? SpeechTranscriber {
                    for try await result in st.results {
                        if Task.isCancelled { break }
                        let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                        resultCb(src, text, result.isFinal)
                    }
                } else if let dt = activeModule as? DictationTranscriber {
                    for try await result in dt.results {
                        if Task.isCancelled { break }
                        let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                        resultCb(src, text, result.isFinal)
                    }
                }
            } catch is CancellationError {
                // Normal shutdown
            } catch {
                errorCb(src, error)
            }
        }

        analyzerTask = Task {
            do {
                _ = try await speechAnalyzer.analyzeSequence(stream)
            } catch is CancellationError {
                // Normal shutdown
            } catch {
                errorCb(src, error)
            }
        }
    }

    func enqueue(buffer: AVAudioPCMBuffer) {
        lock.lock()
        let stopped = isStopped
        let cont = continuation
        let outFormat = targetFormat
        lock.unlock()

        guard !stopped, let cont, let outFormat else { return }

        let convertedBuffer: AVAudioPCMBuffer?
        if buffer.format == outFormat {
            convertedBuffer = buffer
        } else {
            convertedBuffer = convertBuffer(buffer, to: outFormat)
        }

        guard let finalBuffer = convertedBuffer, finalBuffer.frameLength > 0 else { return }
        cont.yield(AnalyzerInput(buffer: finalBuffer))
    }

    func stop() async {
        guard let state = deactivate() else { return }

        state.continuation?.finish()
        await state.analyzer?.cancelAndFinishNow()
        analyzerTask?.cancel()
        resultTask?.cancel()
        analyzerTask = nil
        resultTask = nil
    }

    private func activate(
        format: AVAudioFormat,
        continuation: AsyncStream<AnalyzerInput>.Continuation,
        analyzer: SpeechAnalyzer
    ) {
        lock.withLock {
            self.targetFormat = format
            self.continuation = continuation
            self.analyzer = analyzer
            self.isStopped = false
        }
    }

    private func deactivate() -> (continuation: AsyncStream<AnalyzerInput>.Continuation?, analyzer: SpeechAnalyzer?)? {
        lock.withLock {
            if isStopped {
                return nil
            }
            isStopped = true
            let cont = continuation
            let speechAnalyzer = analyzer
            continuation = nil
            analyzer = nil
            converter = nil
            lastInputFormat = nil
            targetFormat = nil
            return (cont, speechAnalyzer)
        }
    }

    private func convertBuffer(_ input: AVAudioPCMBuffer, to outputFormat: AVAudioFormat) -> AVAudioPCMBuffer? {
        lock.lock()
        let needsNewConverter = (converter == nil || lastInputFormat != input.format)
        if needsNewConverter {
            converter = AVAudioConverter(from: input.format, to: outputFormat)
            lastInputFormat = input.format
        }
        let activeConverter = converter
        lock.unlock()

        guard let activeConverter else { return nil }

        let ratio = outputFormat.sampleRate / max(input.format.sampleRate, 1)
        let capacity = AVAudioFrameCount(ceil(Double(input.frameLength) * ratio)) + 32
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else {
            return nil
        }

        var error: NSError?
        var hasConsumedInput = false
        let status = activeConverter.convert(to: outputBuffer, error: &error) { _, outStatus in
            if hasConsumedInput {
                outStatus.pointee = .noDataNow
                return nil
            }
            hasConsumedInput = true
            outStatus.pointee = .haveData
            return input
        }

        if status == .error || error != nil {
            return nil
        }
        return outputBuffer.frameLength > 0 ? outputBuffer : nil
    }
}
