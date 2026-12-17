import AppKit
import AVFoundation
import Foundation
import Testing
@testable import HideMe

@Suite("HideMe Core & Stealth Tests", .serialized)
struct HideMeTests {
    @Test("StealthPanel enforces screen-share invisibility and non-activating focus")
    @MainActor
    func stealthPanelAttributes() {
        _ = NSApplication.shared
        let panel = StealthPanel(contentRect: NSRect(x: 100, y: 100, width: 420, height: 280))
        #expect(panel.sharingType == .none)
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.canBecomeMain == false)
        #expect(panel.canBecomeKey == false)

        panel.allowsKeyFocus = true
        #expect(panel.canBecomeKey == true)
    }

    @Test("SingleSourceTranscriber transcribes spoken audio buffers on-device")
    func speechTranscriberEndToEnd() async throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("hideme_test_\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        // Synthesize a clean speech sample using macOS `say`
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        process.arguments = ["-o", tempURL.path, "--data-format=aac", "Hello team, welcome to the live meeting transcript test."]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)

        let audioFile = try AVAudioFile(forReading: tempURL)
        let format = audioFile.processingFormat
        let totalFrames = AVAudioFrameCount(audioFile.length)
        guard let fullBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: totalFrames) else {
            Issue.record("Failed to allocate PCM buffer")
            return
        }
        try audioFile.read(into: fullBuffer)

        actor ResultCollector {
            var texts: [String] = []
            func append(_ t: String) {
                if !t.isEmpty { texts.append(t) }
            }
            func combined() -> String { texts.joined(separator: " ") }
        }
        let collector = ResultCollector()

        let transcriber = SingleSourceTranscriber(
            source: .system,
            locale: Locale(identifier: "en_US"),
            onResult: { _, text, _ in
                Task { await collector.append(text) }
            },
            onError: { _, error in
                Issue.record("Transcriber error: \(error)")
            }
        )

        try await transcriber.start()

        // Feed audio in realistic 2048-frame chunks + 1.5s of trailing silence to flush finalization
        let chunkSize: AVAudioFrameCount = 2048
        var offset: AVAudioFrameCount = 0
        while offset < fullBuffer.frameLength {
            let remaining = fullBuffer.frameLength - offset
            let count = min(chunkSize, remaining)
            if let chunk = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) {
                chunk.frameLength = count
                if let src = fullBuffer.floatChannelData, let dst = chunk.floatChannelData {
                    for ch in 0..<Int(format.channelCount) {
                        dst[ch].update(from: src[ch].advanced(by: Int(offset)), count: Int(count))
                    }
                }
                transcriber.enqueue(buffer: chunk)
            }
            offset += count
            try await Task.sleep(for: .milliseconds(15))
        }

        // Feed brief silence so the endpoint detector finalizes
        if let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize) {
            silence.frameLength = chunkSize
            for _ in 0..<20 {
                transcriber.enqueue(buffer: silence)
                try await Task.sleep(for: .milliseconds(25))
            }
        }

        for _ in 0..<25 {
            let current = await collector.combined().lowercased()
            if current.contains("hello") || current.contains("meeting") || current.contains("transcript") {
                break
            }
            try await Task.sleep(for: .milliseconds(150))
        }
        await transcriber.stop()

        let transcript = await collector.combined().lowercased()
        #expect(!transcript.isEmpty)
        #expect(transcript.contains("hello") || transcript.contains("meeting") || transcript.contains("transcript"))
    }

    @Test("QuestionDetector distinguishes interview questions from small talk")
    func questionDetection() {
        #expect(QuestionDetector.isInterviewQuestion("How would you design a distributed rate limiter for 100k RPS?"))
        #expect(QuestionDetector.isInterviewQuestion("Tell me about a time you resolved a production outage."))
        #expect(QuestionDetector.isInterviewQuestion("Explain the difference between optimistic and pessimistic locking"))
        #expect(!QuestionDetector.isInterviewQuestion("Can you hear me?"))
        #expect(!QuestionDetector.isInterviewQuestion("Okay sounds good"))
        #expect(!QuestionDetector.isInterviewQuestion("Yeah"))
        #expect(QuestionDetector.isCodingQuestion("Write a Python function to reverse a linked list"))
        #expect(QuestionDetector.isCodingQuestion("Can you write a SQL query to find duplicate emails?"))
        #expect(!QuestionDetector.isCodingQuestion("Tell me about a time you resolved a conflict with engineering."))
    }

    @Test("WebSearchService returns live citations for technical queries")
    func liveWebSearch() async {
        let results = await WebSearchService.shared.search(query: "Consistent hashing distributed systems", maxResults: 3)
        #expect(!results.isEmpty)
    }

    @Test("AnswerEngine streams an interview answer using Apple On-Device AI")
    func appleOnDeviceAnswerEngine() async throws {
        let engine = AnswerEngine()
        var profile = InterviewProfile()
        profile.provider = .appleOnDevice
        profile.role = "Senior Backend Engineer"
        profile.focusMode = .systemDesign
        profile.webSearchEnabled = false

        actor TextBox {
            var value = ""
            func set(_ v: String) { value = v }
            func get() -> String { value }
        }
        let box = TextBox()

        let req = AnswerEngine.Request(
            question: "How does consistent hashing reduce cache misses when scaling nodes?",
            recentTranscript: [],
            previousAnswers: [],
            profile: profile,
            lengthStyle: .concise,
            geminiAPIKey: "",
            openAIAPIKey: ""
        )

        try await engine.generateAnswer(request: req) { update in
            Task { await box.set(update.deltaOrFullText) }
        }

        try await Task.sleep(for: .milliseconds(150))
        let answer = await box.get().lowercased()
        #expect(!answer.isEmpty)
        #expect(answer.contains("hash") || answer.contains("ring") || answer.contains("node"))
    }

    @Test("AnswerEngine applies FeroAI PM Master Prompt in Natural Spoken mode")
    func pmMasterPromptSpokenAnswer() async throws {
        let engine = AnswerEngine()
        var profile = InterviewProfile()
        profile.provider = .appleOnDevice
        profile.answerStyle = .spoken
        profile.webSearchEnabled = false

        #expect(profile.role == "Product Manager")
        #expect(profile.resumeHighlights.contains("FeroAI"))
        #expect(profile.customMasterPrompt.contains("natural conversational"))

        actor TextBox {
            var value = ""
            func set(_ v: String) { value = v }
            func get() -> String { value }
        }
        let box = TextBox()

        let req = AnswerEngine.Request(
            question: "How do you prioritize features when clients and engineering want different things?",
            recentTranscript: [],
            previousAnswers: [],
            profile: profile,
            lengthStyle: .spoken,
            geminiAPIKey: "",
            openAIAPIKey: ""
        )

        try await engine.generateAnswer(request: req) { update in
            Task { await box.set(update.deltaOrFullText) }
        }

        try await Task.sleep(for: .milliseconds(200))
        let answer = await box.get()
        #expect(!answer.isEmpty)
    }

    @Test("TranscriptStore loads Hindi (hi_IN) in supported languages")
    @MainActor
    func hindiLocaleAvailable() async {
        let store = TranscriptStore()
        await store.loadLocales()
        #expect(store.availableLocaleIDs.contains("hi_IN"))
    }

    @Test("SingleSourceTranscriber starts cleanly with Hindi (hi_IN)")
    func hindiTranscriberStarts() async throws {
        let transcriber = SingleSourceTranscriber(
            source: .system,
            locale: Locale(identifier: "hi_IN"),
            onResult: { _, _, _ in },
            onError: { _, error in
                Issue.record("Hindi transcriber error: \(error)")
            }
        )
        try await transcriber.start()
        await transcriber.stop()
    }

    @Test("LiveTranslator converts Hindi speech text into English")
    func liveTranslatorHindiToEnglish() async {
        let english = await LiveTranslator.shared.translateToEnglish(
            "आप प्रोजेक्ट कैसे मैनेज करते हैं?",
            sourceLocaleID: "hi_IN"
        )
        let lower = english.lowercased()
        #expect(lower.contains("project") || lower.contains("manage"))
    }

    @Test("TranscriptStore handles repeated Answer clicks cleanly")
    @MainActor
    func repeatedAnswerTriggers() async throws {
        let store = TranscriptStore()
        store.profile.provider = .appleOnDevice
        store.profile.webSearchEnabled = false

        store.segments.append(TranscriptSegment(source: .system, text: "What is CAP theorem in distributed systems?"))
        store.answerLatestFromTranscript()
        #expect(store.answers.count == 1)

        // Click Answer a second time immediately while first may still be in-flight
        store.segments.append(TranscriptSegment(source: .system, text: "What is Raft consensus?"))
        store.answerLatestFromTranscript()
        #expect(store.answers.count == 2)
        #expect(store.answers[0].question.contains("Raft"))

        // Wait up to 12s for the second answer to start streaming or complete
        for _ in 0..<60 {
            if !store.answers[0].isStreaming && !store.answers[0].answerText.isEmpty {
                break
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        #expect(!store.answers[0].answerText.isEmpty)
    }
}
