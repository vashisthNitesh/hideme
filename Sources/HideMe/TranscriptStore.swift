import AppKit
import AVFoundation
import Foundation
import Observation
import Speech
import UniformTypeIdentifiers

final class AudioPipelineRouter: @unchecked Sendable {
    private let lock = NSLock()
    private var sysTranscriber: SingleSourceTranscriber?
    private var micTranscriber: SingleSourceTranscriber?
    private var lastLevelReportTime: CFAbsoluteTime = 0
    private var lastReportedLevel: Float = 0
    var onLevelsUpdated: (@Sendable (AudioSourceKind, Float) -> Void)?

    func setTranscriber(_ transcriber: SingleSourceTranscriber?, for source: AudioSourceKind) {
        lock.lock()
        switch source {
        case .system: sysTranscriber = transcriber
        case .mic: micTranscriber = transcriber
        }
        lock.unlock()
    }

    func route(buffer: AVAudioPCMBuffer, source: AudioSourceKind, level: Float) {
        lock.lock()
        let transcriber = (source == .system) ? sysTranscriber : micTranscriber
        let now = CFAbsoluteTimeGetCurrent()
        let isSilent = level < 0.01 && lastReportedLevel < 0.01
        let shouldReportLevel = !isSilent && (now - lastLevelReportTime) >= 0.12
        if shouldReportLevel {
            lastLevelReportTime = now
            lastReportedLevel = level
        }
        let callback = onLevelsUpdated
        lock.unlock()

        transcriber?.enqueue(buffer: buffer)
        if shouldReportLevel {
            callback?(source, level)
        }
    }
}

@MainActor
@Observable
final class TranscriptStore: AudioCaptureDelegate {
    var isCapturing = false
    var isStarting = false
    var captureSystemAudio = true {
        didSet {
            if isCapturing && captureSystemAudio != oldValue {
                Task { await restartCapture() }
            }
        }
    }
    var captureMicrophone = false {
        didSet {
            if isCapturing && captureMicrophone != oldValue {
                Task { await restartCapture() }
            }
        }
    }
    var backend: SystemAudioBackend = .coreAudioTap {
        didSet {
            if isCapturing && backend != oldValue {
                Task { await restartCapture() }
            }
        }
    }

    var selectedLocaleID: String = UserDefaults.standard.string(forKey: "com.hideme.selectedLocaleID") ?? "en_US" {
        didSet {
            UserDefaults.standard.set(selectedLocaleID, forKey: "com.hideme.selectedLocaleID")
            if isCapturing && selectedLocaleID != oldValue {
                Task { await restartCapture() }
            }
        }
    }
    var availableLocaleIDs: [String] = ["en_US"]

    var segments: [TranscriptSegment] = []
    var volatileSystemText: String = ""
    var volatileMicText: String = ""
    var systemLevel: Float = 0
    var micLevel: Float = 0

    var statusMessage: String = "Ready — Hidden from screen share"
    var errorMessage: String?

    var glassTransparency: Double = 0.68
    var fontSize: Double = 16.5
    var neonTheme: NeonTheme = .cyan
    var teleprompterFlow: Bool = true
    var teleprompterSpeed: Double = 28.0
    var isExpanded: Bool = false
    var selectedAnswerIndex: Int = 0
    var isClickThrough: Bool = false {
        didSet { onClickThroughChanged?(isClickThrough) }
    }
    var isOverlayVisible: Bool = true
    var searchQuery: String = ""
    var stealthStatus = StealthStatus()

    // MARK: - Interview Copilot State
    var layoutMode: HUDLayoutMode = .split
    var useCase: SessionUseCase = .pmInterview {
        didSet { applyUseCase(useCase) }
    }
    var profile: InterviewProfile = InterviewProfile.load() {
        didSet { profile.save() }
    }
    var geminiAPIKey: String = KeychainStore.load(account: "gemini") {
        didSet { KeychainStore.save(key: geminiAPIKey, account: "gemini") }
    }
    var openAIAPIKey: String = KeychainStore.load(account: "openai") {
        didSet { KeychainStore.save(key: openAIAPIKey, account: "openai") }
    }
    var answers: [CopilotAnswer] = []
    var manualQuestionText: String = ""
    var isGeneratingAnswer: Bool = false

    @ObservationIgnored var onClickThroughChanged: ((Bool) -> Void)?
    @ObservationIgnored var onToggleVisibilityRequested: (() -> Void)?
    @ObservationIgnored var onVerifyStealthRequested: (() -> Void)?
    @ObservationIgnored var onQuitRequested: (() -> Void)?
    @ObservationIgnored var onToggleExpandRequested: (() -> Void)?

    @ObservationIgnored private var coreAudioTap: CoreAudioTapEngine?
    @ObservationIgnored private var sckAudio: ScreenCaptureKitAudioEngine?
    @ObservationIgnored private var micEngine: MicrophoneCaptureEngine?

    @ObservationIgnored private var systemTranscriber: SingleSourceTranscriber?
    @ObservationIgnored private var micTranscriber: SingleSourceTranscriber?
    @ObservationIgnored private let audioRouter = AudioPipelineRouter()
    @ObservationIgnored private let answerEngine = AnswerEngine()
    @ObservationIgnored private var activeAnswerTask: Task<Void, Never>?
    @ObservationIgnored private var activeAnswerID: UUID?
    @ObservationIgnored private var lastAutoAnsweredText: String = ""
    @ObservationIgnored private var lastAutoAnswerTime: Date = .distantPast
    @ObservationIgnored private var lastVolatileTranslationTime: Date = .distantPast
    @ObservationIgnored private var volatileTranslationTask: Task<Void, Never>?

    @ObservationIgnored private var levelDecayTimer: Timer?

    init() {
        audioRouter.onLevelsUpdated = { [weak self] source, level in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch source {
                case .system: self.systemLevel = max(self.systemLevel * 0.4, level)
                case .mic: self.micLevel = max(self.micLevel * 0.4, level)
                }
            }
        }
        Task { await loadLocales() }
    }

    var filteredSegments: [TranscriptSegment] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return segments }
        return segments.filter { $0.text.localizedCaseInsensitiveContains(q) }
    }

    func loadLocales() async {
        let speechInstalled = await SpeechTranscriber.installedLocales
        let speechSupported = await SpeechTranscriber.supportedLocales
        let dictationInstalled = await DictationTranscriber.installedLocales
        let dictationSupported = await DictationTranscriber.supportedLocales
        let combined = (speechInstalled + speechSupported + dictationInstalled + dictationSupported).map(\.identifier)
        var unique: [String] = []
        var seen = Set<String>()
        for id in combined where !seen.contains(id) {
            seen.insert(id)
            unique.append(id)
        }
        if !unique.isEmpty {
            availableLocaleIDs = unique.sorted()
            if !seen.contains(selectedLocaleID) {
                selectedLocaleID = speechInstalled.first?.identifier ?? unique.first ?? "en_US"
            }
        }
    }

    func toggleCapture() {
        if isCapturing || isStarting {
            Task { await stopCapture() }
        } else {
            Task { await startCapture() }
        }
    }

    func startCapture() async {
        guard !isCapturing && !isStarting else { return }
        guard captureSystemAudio || captureMicrophone else {
            errorMessage = "Enable System Audio or Microphone first."
            return
        }

        isStarting = true
        errorMessage = nil
        statusMessage = "Initializing on-device speech model…"

        let locale = Locale(identifier: selectedLocaleID)

        do {
            if captureSystemAudio {
                let sysTrans = SingleSourceTranscriber(
                    source: .system,
                    locale: locale,
                    onResult: { [weak self] source, text, isFinal in
                        Task { @MainActor [weak self] in
                            self?.handleTranscriptionResult(source: source, text: text, isFinal: isFinal)
                        }
                    },
                    onError: { [weak self] source, error in
                        Task { @MainActor [weak self] in
                            self?.handleCaptureError(error, source: source)
                        }
                    }
                )
                try await sysTrans.start()
                self.systemTranscriber = sysTrans
                self.audioRouter.setTranscriber(sysTrans, for: .system)

                switch backend {
                case .coreAudioTap:
                    let tap = CoreAudioTapEngine()
                    tap.delegate = self
                    try tap.start()
                    self.coreAudioTap = tap
                case .screenCaptureKit:
                    let sck = ScreenCaptureKitAudioEngine()
                    sck.delegate = self
                    try await sck.start()
                    self.sckAudio = sck
                }
            }

            if captureMicrophone {
                let micTrans = SingleSourceTranscriber(
                    source: .mic,
                    locale: locale,
                    onResult: { [weak self] source, text, isFinal in
                        Task { @MainActor [weak self] in
                            self?.handleTranscriptionResult(source: source, text: text, isFinal: isFinal)
                        }
                    },
                    onError: { [weak self] source, error in
                        Task { @MainActor [weak self] in
                            self?.handleCaptureError(error, source: source)
                        }
                    }
                )
                try await micTrans.start()
                self.micTranscriber = micTrans
                self.audioRouter.setTranscriber(micTrans, for: .mic)

                let mic = MicrophoneCaptureEngine()
                mic.delegate = self
                try await mic.start()
                self.micEngine = mic
            }

            isCapturing = true
            isStarting = false
            startLevelDecayTimer()
            updateLiveStatusMessage()
        } catch {
            await stopCapture()
            errorMessage = error.localizedDescription
            statusMessage = "Capture failed"
        }
    }

    func stopCapture() async {
        isStarting = false
        isCapturing = false
        stopLevelDecayTimer()

        coreAudioTap?.stop()
        coreAudioTap = nil

        await sckAudio?.stop()
        sckAudio = nil

        micEngine?.stop()
        micEngine = nil

        audioRouter.setTranscriber(nil, for: .system)
        audioRouter.setTranscriber(nil, for: .mic)

        await systemTranscriber?.stop()
        systemTranscriber = nil

        await micTranscriber?.stop()
        micTranscriber = nil

        // Commit any lingering volatile text cleanly if non-empty
        commitVolatileIfNeeded(.system)
        commitVolatileIfNeeded(.mic)

        systemLevel = 0
        micLevel = 0
        statusMessage = "Paused — Hidden from screen share"
    }

    func restartCapture() async {
        await stopCapture()
        await startCapture()
    }

    func clearTranscript() {
        segments.removeAll()
        volatileSystemText = ""
        volatileMicText = ""
    }

    // MARK: - Copilot Actions

    func answerLatestFromTranscript() {
        if let question = QuestionDetector.extractLatestQuestionContext(
            segments: segments,
            volatileSystemText: volatileSystemText,
            volatileMicText: volatileMicText
        ) {
            answerQuestion(question)
        } else {
            errorMessage = "No spoken question in transcript yet. Start listening or type a question."
        }
    }

    func submitManualQuestion() {
        let q = manualQuestionText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        manualQuestionText = ""
        answerQuestion(q)
    }

    func answerQuestion(_ rawQuestion: String, styleOverride: AnswerLengthStyle? = nil) {
        let question = rawQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }

        activeAnswerTask?.cancel()
        errorMessage = nil

        let style = styleOverride ?? (QuestionDetector.isCodingQuestion(question) ? .codeFirst : profile.answerStyle)
        let answerID = UUID()
        activeAnswerID = answerID
        let entry = CopilotAnswer(
            id: answerID,
            question: question,
            answerText: "",
            citations: [],
            providerLabel: profile.provider.rawValue,
            isStreaming: true,
            usedWebSearch: false
        )
        answers.insert(entry, at: 0)
        selectedAnswerIndex = 0
        if answers.count > 50 {
            answers.removeLast(answers.count - 50)
        }

        if layoutMode == .transcript {
            layoutMode = .split
        }

        isGeneratingAnswer = true
        let snapshotSegments = Array(segments.suffix(16))
        let previousQAs = answers
            .dropFirst() // exclude the newly inserted blank entry
            .filter { !$0.answerText.isEmpty && !$0.isStreaming }
            .prefix(4)
            .map { AnswerEngine.PreviousQA(question: $0.question, answer: $0.answerText) }
        let currentProfile = profile
        let gKey = geminiAPIKey
        let oKey = openAIAPIKey

        activeAnswerTask = Task { [weak self] in
            guard let self else { return }
            let req = AnswerEngine.Request(
                question: question,
                recentTranscript: snapshotSegments,
                previousAnswers: Array(previousQAs),
                profile: currentProfile,
                lengthStyle: style,
                geminiAPIKey: gKey,
                openAIAPIKey: oKey
            )

            do {
                try await self.answerEngine.generateAnswer(request: req) { [weak self] update in
                    Task { @MainActor in
                        self?.applyAnswerUpdate(answerID: answerID, update: update)
                    }
                }
                await MainActor.run {
                    self.finishAnswer(answerID: answerID)
                }
            } catch is CancellationError {
                await MainActor.run {
                    self.finishAnswer(answerID: answerID)
                }
            } catch {
                await MainActor.run {
                    self.failAnswer(answerID: answerID, error: error)
                }
            }
        }
    }

    func resetProfileToPMDefaults() {
        profile.role = InterviewProfile.defaultRole
        profile.resumeHighlights = InterviewProfile.defaultResumeHighlights
        profile.customMasterPrompt = InterviewProfile.defaultMasterPrompt
        profile.answerStyle = .spoken
        profile.focusMode = .auto
        useCase = .pmInterview
    }

    private func applyUseCase(_ selected: SessionUseCase) {
        switch selected {
        case .pmInterview:
            profile.focusMode = .auto
            profile.answerStyle = .spoken
            profile.autoAnswerQuestions = true
            if layoutMode == .transcript { layoutMode = .split }
        case .coding:
            profile.focusMode = .technical
            profile.answerStyle = .codeFirst
            profile.autoAnswerQuestions = true
            if layoutMode == .transcript { layoutMode = .split }
        case .systemDesign:
            profile.focusMode = .systemDesign
            profile.answerStyle = .detailed
            profile.autoAnswerQuestions = true
            if layoutMode == .transcript { layoutMode = .split }
        case .meeting:
            profile.focusMode = .general
            profile.answerStyle = .concise
            profile.autoAnswerQuestions = false
        }
    }

    func copyAnswer(_ answer: CopilotAnswer) {
        guard !answer.answerText.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(answer.answerText, forType: .string)
        statusMessage = "Copied answer to clipboard"
    }

    func clearAnswers() {
        activeAnswerTask?.cancel()
        activeAnswerID = nil
        selectedAnswerIndex = 0
        isGeneratingAnswer = false
        answers.removeAll()
    }

    func copyAllToClipboard() {
        let text = formattedTranscriptMarkdown(includeHeader: false)
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        statusMessage = "Copied transcript to clipboard"
    }

    func exportTranscript() {
        let content = formattedTranscriptMarkdown(includeHeader: true)
        guard !content.isEmpty else { return }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType.plainText]
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        panel.nameFieldStringValue = "HideMe-Transcript-\(formatter.string(from: Date())).txt"
        panel.level = .statusBar + 1

        if panel.runModal() == .OK, let url = panel.url {
            do {
                try content.write(to: url, atomically: true, encoding: .utf8)
                statusMessage = "Saved to \(url.lastPathComponent)"
            } catch {
                errorMessage = "Failed to save transcript: \(error.localizedDescription)"
            }
        }
    }

    func formattedTranscriptMarkdown(includeHeader: Bool) -> String {
        var lines: [String] = []
        if includeHeader {
            lines.append("HideMe Live Transcript — \(Date().formatted())")
            lines.append(String(repeating: "-", count: 48))
        }
        for seg in segments {
            lines.append("[\(seg.formattedTimestamp)] [\(seg.source.label)] \(seg.text)")
        }
        if !volatileSystemText.isEmpty {
            lines.append("[LIVE] [SYS] \(volatileSystemText)")
        }
        if !volatileMicText.isEmpty {
            lines.append("[LIVE] [MIC] \(volatileMicText)")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - AudioCaptureDelegate (called on audio threads)

    nonisolated func didReceiveAudioBuffer(_ buffer: AVAudioPCMBuffer, source: AudioSourceKind, level: Float) {
        audioRouter.route(buffer: buffer, source: source, level: level)
    }

    nonisolated func didEncounterCaptureError(_ error: Error, source: AudioSourceKind) {
        Task { @MainActor [weak self] in
            self?.handleCaptureError(error, source: source)
        }
    }

    // MARK: - Internal Helpers

    private func handleTranscriptionResult(source: AudioSourceKind, text: String, isFinal: Bool) {
        let activeLocale = selectedLocaleID
        let shouldTranslate = LiveTranslator.needsTranslation(localeID: activeLocale)

        if isFinal {
            switch source {
            case .system: volatileSystemText = ""
            case .mic: volatileMicText = ""
            }
            volatileTranslationTask?.cancel()

            guard !text.isEmpty else { return }

            if !shouldTranslate {
                appendFinalSegment(source: source, text: text)
            } else {
                let seg = TranscriptSegment(source: source, text: text)
                segments.append(seg)
                if segments.count > 5000 {
                    segments.removeFirst(segments.count - 5000)
                }
                let segID = seg.id
                Task { @MainActor [weak self] in
                    let english = await LiveTranslator.shared.translateToEnglish(text, sourceLocaleID: activeLocale)
                    guard let self else { return }
                    if let idx = self.segments.firstIndex(where: { $0.id == segID }) {
                        self.segments[idx] = TranscriptSegment(
                            id: segID,
                            source: source,
                            timestamp: self.segments[idx].timestamp,
                            text: english
                        )
                    }
                    if source == .system && self.profile.autoAnswerQuestions {
                        self.maybeAutoAnswer(newText: english)
                    }
                }
            }
        } else {
            if !shouldTranslate || text.isEmpty {
                switch source {
                case .system: volatileSystemText = text
                case .mic: volatileMicText = text
                }
                return
            }

            let now = Date()
            guard now.timeIntervalSince(lastVolatileTranslationTime) >= 0.45 else { return }
            lastVolatileTranslationTime = now
            volatileTranslationTask?.cancel()
            volatileTranslationTask = Task { @MainActor [weak self] in
                let english = await LiveTranslator.shared.translateToEnglish(text, sourceLocaleID: activeLocale)
                guard let self, !Task.isCancelled else { return }
                switch source {
                case .system:
                    if !self.volatileSystemText.isEmpty || !english.isEmpty {
                        self.volatileSystemText = english
                    }
                case .mic:
                    if !self.volatileMicText.isEmpty || !english.isEmpty {
                        self.volatileMicText = english
                    }
                }
            }
        }
    }

    private func appendFinalSegment(source: AudioSourceKind, text: String) {
        let seg = TranscriptSegment(source: source, text: text)
        segments.append(seg)
        if segments.count > 5000 {
            segments.removeFirst(segments.count - 5000)
        }
        if source == .system && profile.autoAnswerQuestions {
            maybeAutoAnswer(newText: text)
        }
    }

    private func maybeAutoAnswer(newText: String) {
        guard QuestionDetector.isInterviewQuestion(newText) else { return }
        let now = Date()
        if newText == lastAutoAnsweredText && now.timeIntervalSince(lastAutoAnswerTime) < 10 {
            return
        }
        // Avoid interrupting an in-flight answer within 3 seconds
        if isGeneratingAnswer && now.timeIntervalSince(lastAutoAnswerTime) < 3 {
            return
        }
        lastAutoAnsweredText = newText
        lastAutoAnswerTime = now

        let contextQuestion = QuestionDetector.extractLatestQuestionContext(
            segments: segments,
            volatileSystemText: ""
        ) ?? newText
        answerQuestion(contextQuestion)
    }

    private func applyAnswerUpdate(answerID: UUID, update: AnswerEngine.StreamUpdate) {
        guard let idx = answers.firstIndex(where: { $0.id == answerID }) else { return }
        if update.isFullReplacement {
            answers[idx].answerText = update.deltaOrFullText
        } else {
            answers[idx].answerText += update.deltaOrFullText
        }
        if !update.citations.isEmpty {
            answers[idx].citations = update.citations
        }
        if update.usedWebSearch {
            answers[idx].usedWebSearch = true
        }
    }

    private func finishAnswer(answerID: UUID) {
        if activeAnswerID == answerID {
            isGeneratingAnswer = false
        }
        if let idx = answers.firstIndex(where: { $0.id == answerID }) {
            answers[idx].isStreaming = false
            if answers[idx].answerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                answers[idx].answerText = "No answer returned. Try clicking Deeper or check your AI provider settings."
            }
        }
    }

    private func failAnswer(answerID: UUID, error: Error) {
        if activeAnswerID == answerID {
            isGeneratingAnswer = false
        }
        errorMessage = error.localizedDescription
        if let idx = answers.firstIndex(where: { $0.id == answerID }) {
            answers[idx].isStreaming = false
            if answers[idx].answerText.isEmpty {
                answers[idx].answerText = "Error: \(error.localizedDescription)"
            }
        }
    }

    private func commitVolatileIfNeeded(_ source: AudioSourceKind) {
        switch source {
        case .system:
            let trimmed = volatileSystemText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                segments.append(TranscriptSegment(source: .system, text: trimmed))
            }
            volatileSystemText = ""
        case .mic:
            let trimmed = volatileMicText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                segments.append(TranscriptSegment(source: .mic, text: trimmed))
            }
            volatileMicText = ""
        }
    }

    private func handleCaptureError(_ error: Error, source: AudioSourceKind) {
        errorMessage = "[\(source.label)] \(error.localizedDescription)"
        statusMessage = "Error on \(source.label)"
    }

    private func updateLiveStatusMessage() {
        var sources: [String] = []
        if captureSystemAudio { sources.append("System Audio") }
        if captureMicrophone { sources.append("Mic") }
        statusMessage = "Listening (\(sources.joined(separator: " + ")))"
    }

    private func startLevelDecayTimer() {
        levelDecayTimer?.invalidate()
        levelDecayTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.systemLevel > 0.01 {
                    let next = self.systemLevel * 0.65
                    self.systemLevel = next < 0.01 ? 0 : next
                }
                if self.micLevel > 0.01 {
                    let next = self.micLevel * 0.65
                    self.micLevel = next < 0.01 ? 0 : next
                }
            }
        }
    }

    private func stopLevelDecayTimer() {
        levelDecayTimer?.invalidate()
        levelDecayTimer = nil
    }
}
