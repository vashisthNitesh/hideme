import Foundation
import FoundationModels

enum AnswerEngineError: LocalizedError {
    case missingAPIKey(String)
    case appleModelUnavailable(String)
    case invalidEndpointURL
    case httpError(Int, String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey(let provider):
            return "\(provider) API key is empty. Add it in Copilot Settings or switch to Apple AI + Web Search (Built-in)."
        case .appleModelUnavailable(let reason):
            return "Apple On-Device AI is unavailable (\(reason)). Switch provider to Gemini or OpenAI/Ollama in Settings."
        case .invalidEndpointURL:
            return "Invalid API endpoint URL."
        case .httpError(let code, let body):
            return "API error (\(code)): \(body)"
        }
    }
}

// MARK: - FoundationModels Web Search Tool

struct InterviewWebSearchTool: Tool {
    let name = "web_search"
    let description = "Search the live web for technical facts, programming APIs, system design benchmarks, or company information."

    @Generable
    struct Arguments {
        @Guide(description: "Concise web search query")
        var query: String
    }

    let onCitationsFound: @Sendable ([WebSourceCitation]) -> Void

    func call(arguments: Arguments) async throws -> String {
        let citations = await WebSearchService.shared.search(query: arguments.query, maxResults: 3)
        if !citations.isEmpty {
            onCitationsFound(citations)
        }
        if citations.isEmpty {
            return "No web results found for '\(arguments.query)'."
        }
        return citations.enumerated().map { idx, c in
            "[\(idx + 1)] \(c.title)\nURL: \(c.url)\nSummary: \(c.snippet)"
        }.joined(separator: "\n\n")
    }
}

// MARK: - Multi-Provider Answer Engine

actor AnswerEngine {
    struct PreviousQA: Sendable {
        let question: String
        let answer: String
    }

    struct Request: Sendable {
        let question: String
        let recentTranscript: [TranscriptSegment]
        let previousAnswers: [PreviousQA]
        let profile: InterviewProfile
        let lengthStyle: AnswerLengthStyle
        let geminiAPIKey: String
        let openAIAPIKey: String
    }

    struct StreamUpdate: Sendable {
        let deltaOrFullText: String
        let isFullReplacement: Bool
        let citations: [WebSourceCitation]
        let usedWebSearch: Bool
    }

    func generateAnswer(
        request: Request,
        onUpdate: @Sendable @escaping (StreamUpdate) -> Void
    ) async throws {
        switch request.profile.provider {
        case .appleOnDevice:
            try await runAppleOnDevice(request: request, onUpdate: onUpdate)
        case .gemini:
            try await runGemini(request: request, onUpdate: onUpdate)
        case .openAICompatible:
            try await runOpenAICompatible(request: request, onUpdate: onUpdate)
        }
    }

    // MARK: - Prompt Builder

    private func buildInstructions(profile: InterviewProfile, style: AnswerLengthStyle, compact: Bool = false) -> String {
        var lines: [String] = []

        if style == .codeFirst {
            lines.append("""
            You are a senior software engineering & technical interview assistant.
            Focus primarily on clean, working, well-structured code.
            - Start with a brief 1-sentence summary of the approach in English.
            - Provide the complete solution inside a fenced markdown code block (for example: ```python ... ``` or ```sql ... ```).
            - Keep code clean, idiomatic, and readable with concise comments only on key lines.
            - After the code block, add 2-3 brief lines in English covering Time/Space complexity and edge cases.
            - Do NOT answer with prose-only paragraphs when code is requested.
            - Always write all explanations in English even if the prompt is in another language.
            """)
            if !profile.role.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append("Candidate Target Role: \(profile.role)")
            }
            return lines.joined(separator: "\n\n")
        }

        let customPrompt = profile.customMasterPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !customPrompt.isEmpty {
            lines.append(compact ? String(customPrompt.prefix(1500)) : customPrompt)
        }

        switch style {
        case .spoken:
            lines.append("Output Style: Natural spoken paragraph format ready to say aloud. No bullet points, no STAR labels, no preamble, and no alternative versions.")
        case .concise:
            lines.append("Output Style: Tight, scannable bullets (under 150 words) starting with a 1-sentence natural spoken hook. Never invent metrics.")
        case .detailed:
            lines.append("Output Style: Thorough senior-level explanation covering reasoning, trade-offs, edge cases, and execution. Keep tone natural and never invent metrics.")
        case .codeFirst:
            break
        }

        switch profile.focusMode {
        case .auto:
            break
        case .technical:
            lines.append("Focus: Technical precision, practical product use case, trade-offs, and complexity.")
        case .systemDesign:
            lines.append("Focus: Requirements, architecture, data flow, bottlenecks, and trade-offs.")
        case .behavioral:
            lines.append("Focus: Situation, problem, personal action/reasoning, and honest outcome without robotic STAR headings.")
        case .general:
            lines.append("Focus: Practical, clear, situation-aware answer.")
        }

        if !profile.role.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("Candidate Target Role: \(profile.role)")
        }
        if !profile.company.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("Company / Context: \(profile.company)")
        }
        if !profile.resumeHighlights.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let cap = compact ? 750 : 1600
            lines.append("Candidate Background (use accurately, never fabricate metrics):\n\(profile.resumeHighlights.prefix(cap))")
        }

        lines.append("Language Rule: ALWAYS write your entire response in natural English, even if the transcript or question is in another language.")

        return lines.joined(separator: "\n\n")
    }

    private func buildUserPrompt(
        question: String,
        recentTranscript: [TranscriptSegment],
        previousAnswers: [PreviousQA],
        webSnippets: [WebSourceCitation],
        maxTranscriptLines: Int = 10,
        maxPreviousQAs: Int = 3
    ) -> String {
        var sections: [String] = []

        if !previousAnswers.isEmpty {
            let prev = previousAnswers.prefix(maxPreviousQAs).reversed().map { qa in
                "Q: \(qa.question.prefix(160))\nA: \(qa.answer.prefix(260))"
            }.joined(separator: "\n---\n")
            sections.append("Earlier in this interview (build on this naturally without repeating):\n\(prev)")
        }

        let tail = recentTranscript.suffix(maxTranscriptLines)
        if !tail.isEmpty {
            let formatted = tail.map { "[\($0.source.label)] \($0.text)" }.joined(separator: "\n")
            sections.append("Recent conversation context:\n\(formatted)")
        }

        if !webSnippets.isEmpty {
            let formattedSnippets = webSnippets.enumerated().map { idx, item in
                "[\(idx + 1)] \(item.title): \(item.snippet)"
            }.joined(separator: "\n")
            sections.append("Live Web Search context (use if relevant):\n\(formattedSnippets)")
        }

        sections.append("Question / Prompt to answer:\n\(question)")
        return sections.joined(separator: "\n\n")
    }

    // MARK: - 1. Apple On-Device AI (FoundationModels + WebSearchTool)

    private func runAppleOnDevice(
        request: Request,
        onUpdate: @Sendable @escaping (StreamUpdate) -> Void
    ) async throws {
        let model = SystemLanguageModel.default
        guard case .available = model.availability else {
            throw AnswerEngineError.appleModelUnavailable(String(describing: model.availability))
        }

        var collectedCitations: [WebSourceCitation] = []
        var usedSearch = false

        // Pre-fetch fast live web snippets when enabled & question looks factual/technical
        if request.profile.webSearchEnabled && shouldPreSearchWeb(for: request.question, mode: request.profile.focusMode) {
            let searchQuery = makeSearchQuery(from: request.question, company: request.profile.company)
            let preResults = await WebSearchService.shared.search(query: searchQuery, maxResults: 3)
            if !preResults.isEmpty {
                collectedCitations = preResults
                usedSearch = true
            }
        }

        let citationCollector = CitationCollector(initial: collectedCitations)
        let webTool = InterviewWebSearchTool { newCitations in
            Task { await citationCollector.add(newCitations) }
        }

        let instructions = buildInstructions(profile: request.profile, style: request.lengthStyle, compact: true)
        // Only expose tool if pre-search yielded nothing; avoids extra round-trips & saves local context window
        let tools: [any Tool] = (request.profile.webSearchEnabled && collectedCitations.isEmpty) ? [webTool] : []
        let trimmedSnippets = collectedCitations.map {
            WebSourceCitation(title: $0.title, url: $0.url, snippet: String($0.snippet.prefix(160)))
        }
        let prompt = buildUserPrompt(
            question: request.question,
            recentTranscript: Array(request.recentTranscript.suffix(4)),
            previousAnswers: request.previousAnswers,
            webSnippets: trimmedSnippets,
            maxTranscriptLines: 4,
            maxPreviousQAs: 2
        )
        let options = GenerationOptions(temperature: 0.45)

        do {
            let session = LanguageModelSession(model: model, tools: tools, instructions: instructions)
            for try await snapshot in session.streamResponse(to: prompt, options: options) {
                if Task.isCancelled { break }
                let currentCitations = await citationCollector.all()
                let didSearch = usedSearch || !currentCitations.isEmpty
                onUpdate(StreamUpdate(
                    deltaOrFullText: snapshot.content,
                    isFullReplacement: true,
                    citations: currentCitations,
                    usedWebSearch: didSearch
                ))
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Retry with minimal prompt if local context window exceeded or tool call failed
            let fallbackInstructions: String
            if request.lengthStyle == .codeFirst {
                fallbackInstructions = "Give a 1-line approach in English, then the full working code inside a fenced markdown block (```), then Time/Space complexity in English."
            } else {
                fallbackInstructions = """
                You are a Product Management interview coach for a PM at FeroAI (AI products, BRDs/PRDs/POCs, client demos, UAT, logistics/TMS/supply chain, open-source LLMs).
                Always respond in natural first-person conversational English (paragraphs, contractions, no robotic bullets/STAR labels, never invent metrics), even if the question is in another language.
                """
            }
            let fallbackSession = LanguageModelSession(
                model: model,
                tools: [],
                instructions: fallbackInstructions
            )
            for try await snapshot in fallbackSession.streamResponse(to: request.question, options: options) {
                if Task.isCancelled { break }
                onUpdate(StreamUpdate(
                    deltaOrFullText: snapshot.content,
                    isFullReplacement: true,
                    citations: collectedCitations,
                    usedWebSearch: usedSearch
                ))
            }
        }
    }

    // MARK: - 2. Google Gemini API with Live Google Search Grounding

    private func runGemini(
        request: Request,
        onUpdate: @Sendable @escaping (StreamUpdate) -> Void
    ) async throws {
        let apiKey = request.geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            throw AnswerEngineError.missingAPIKey("Google Gemini")
        }

        let modelName = request.profile.geminiModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "gemini-2.5-flash"
            : request.profile.geminiModel.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(modelName):streamGenerateContent?alt=sse&key=\(apiKey)") else {
            throw AnswerEngineError.invalidEndpointURL
        }

        let instructions = buildInstructions(profile: request.profile, style: request.lengthStyle)
        let userPrompt = buildUserPrompt(
            question: request.question,
            recentTranscript: request.recentTranscript,
            previousAnswers: request.previousAnswers,
            webSnippets: [],
            maxTranscriptLines: 14,
            maxPreviousQAs: 4
        )

        var payload: [String: Any] = [
            "systemInstruction": [
                "parts": [["text": instructions]]
            ],
            "contents": [
                [
                    "role": "user",
                    "parts": [["text": userPrompt]]
                ]
            ],
            "generationConfig": [
                "temperature": 0.35
            ]
        ]

        if request.profile.webSearchEnabled {
            payload["tools"] = [
                ["google_search": [:]]
            ]
        }

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (bytes, response) = try await URLSession.shared.bytes(for: urlRequest)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let errorText = try await collectErrorBody(bytes: bytes)
            throw AnswerEngineError.httpError(http.statusCode, errorText)
        }

        var accumulated = ""
        var citations: [WebSourceCitation] = []
        var usedSearch = false

        for try await line in bytes.lines {
            if Task.isCancelled { break }
            guard line.hasPrefix("data: ") else { continue }
            let jsonString = String(line.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !jsonString.isEmpty, jsonString != "[DONE]",
                  let data = jsonString.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let candidates = obj["candidates"] as? [[String: Any]],
                  let first = candidates.first else {
                continue
            }

            if let content = first["content"] as? [String: Any],
               let parts = content["parts"] as? [[String: Any]] {
                for part in parts {
                    if let chunk = part["text"] as? String {
                        accumulated += chunk
                    }
                }
            }

            if let grounding = first["groundingMetadata"] as? [String: Any] {
                if let queries = grounding["webSearchQueries"] as? [String], !queries.isEmpty {
                    usedSearch = true
                }
                if let chunks = grounding["groundingChunks"] as? [[String: Any]] {
                    for chunk in chunks {
                        if let web = chunk["web"] as? [String: Any],
                           let title = web["title"] as? String,
                           let uri = web["uri"] as? String,
                           !citations.contains(where: { $0.url == uri }) {
                            citations.append(WebSourceCitation(title: title, url: uri))
                            usedSearch = true
                        }
                    }
                }
            }

            onUpdate(StreamUpdate(
                deltaOrFullText: accumulated,
                isFullReplacement: true,
                citations: citations,
                usedWebSearch: usedSearch
            ))
        }
    }

    // MARK: - 3. OpenAI / Groq / OpenRouter / Ollama SSE

    private func runOpenAICompatible(
        request: Request,
        onUpdate: @Sendable @escaping (StreamUpdate) -> Void
    ) async throws {
        let baseRaw = request.profile.openAIBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = baseRaw.isEmpty ? "https://api.openai.com/v1" : baseRaw.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let isLocal = base.contains("localhost") || base.contains("127.0.0.1")
        let apiKey = request.openAIAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)

        if !isLocal && apiKey.isEmpty {
            throw AnswerEngineError.missingAPIKey("OpenAI / Compatible")
        }

        guard let url = URL(string: "\(base)/chat/completions") else {
            throw AnswerEngineError.invalidEndpointURL
        }

        var webSnippets: [WebSourceCitation] = []
        var usedSearch = false
        if request.profile.webSearchEnabled && shouldPreSearchWeb(for: request.question, mode: request.profile.focusMode) {
            let query = makeSearchQuery(from: request.question, company: request.profile.company)
            webSnippets = await WebSearchService.shared.search(query: query, maxResults: 4)
            usedSearch = !webSnippets.isEmpty
        }

        let instructions = buildInstructions(profile: request.profile, style: request.lengthStyle)
        let userPrompt = buildUserPrompt(
            question: request.question,
            recentTranscript: request.recentTranscript,
            previousAnswers: request.previousAnswers,
            webSnippets: webSnippets,
            maxTranscriptLines: 14,
            maxPreviousQAs: 4
        )

        let modelName = request.profile.openAIModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "gpt-4o-mini"
            : request.profile.openAIModel.trimmingCharacters(in: .whitespacesAndNewlines)

        let payload: [String: Any] = [
            "model": modelName,
            "stream": true,
            "temperature": 0.35,
            "messages": [
                ["role": "system", "content": instructions],
                ["role": "user", "content": userPrompt]
            ]
        ]

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (bytes, response) = try await URLSession.shared.bytes(for: urlRequest)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let errorText = try await collectErrorBody(bytes: bytes)
            throw AnswerEngineError.httpError(http.statusCode, errorText)
        }

        var accumulated = ""
        for try await line in bytes.lines {
            if Task.isCancelled { break }
            guard line.hasPrefix("data: ") else { continue }
            let jsonString = String(line.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
            if jsonString == "[DONE]" { break }
            guard let data = jsonString.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = obj["choices"] as? [[String: Any]],
                  let delta = choices.first?["delta"] as? [String: Any],
                  let content = delta["content"] as? String else {
                continue
            }
            accumulated += content
            onUpdate(StreamUpdate(
                deltaOrFullText: accumulated,
                isFullReplacement: true,
                citations: webSnippets,
                usedWebSearch: usedSearch
            ))
        }
    }

    // MARK: - Helpers

    private func shouldPreSearchWeb(for question: String, mode: InterviewFocusMode) -> Bool {
        if mode == .behavioral { return false }
        let lower = question.lowercased()
        // Skip pure personal behavioral prompts like "tell me about a time you..."
        if lower.contains("tell me about a time") || lower.contains("biggest weakness") || lower.contains("why are you leaving") {
            return false
        }
        return true
    }

    private func makeSearchQuery(from question: String, company: String) -> String {
        let cleaned = question
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = String(cleaned.prefix(140))
        let trimmedCompany = company.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCompany.isEmpty && prefix.lowercased().contains("company") {
            return "\(trimmedCompany) \(prefix)"
        }
        return prefix
    }

    private func collectErrorBody(bytes: URLSession.AsyncBytes) async throws -> String {
        var collected = ""
        for try await line in bytes.lines {
            collected += line
            if collected.count > 400 { break }
        }
        return collected
    }
}

private actor CitationCollector {
    private var items: [WebSourceCitation]

    init(initial: [WebSourceCitation]) {
        self.items = initial
    }

    func add(_ newItems: [WebSourceCitation]) {
        for item in newItems where !items.contains(where: { $0.url == item.url }) {
            items.append(item)
        }
    }

    func all() -> [WebSourceCitation] {
        items
    }
}
