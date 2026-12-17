import Foundation
import Security

enum AIProviderKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case appleOnDevice = "Apple AI + Web Search (Built-in)"
    case gemini = "Google Gemini + Live Search"
    case openAICompatible = "OpenAI / Groq / Ollama"

    var id: String { rawValue }
}

enum InterviewFocusMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto = "Auto"
    case technical = "Technical / Coding"
    case systemDesign = "System Design"
    case behavioral = "Behavioral (STAR)"
    case general = "General"

    var id: String { rawValue }
}

enum AnswerLengthStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case spoken = "Natural Spoken"
    case concise = "Bullets"
    case detailed = "Deep Dive"
    case codeFirst = "Code"

    var id: String { rawValue }
}

enum HUDLayoutMode: String, CaseIterable, Identifiable, Sendable {
    case split = "Split"
    case transcript = "Transcript"
    case copilot = "Answers"

    var id: String { rawValue }
}

enum SessionUseCase: String, Codable, CaseIterable, Identifiable, Sendable {
    case pmInterview = "PM Interview"
    case coding = "Coding"
    case systemDesign = "System Design"
    case meeting = "Meeting"

    var id: String { rawValue }
}

enum NeonTheme: String, Codable, CaseIterable, Identifiable, Sendable {
    case cyan = "Neon Cyan"
    case mint = "Neon Green"
    case gold = "Neon Gold"
    case ice = "Neon Ice"

    var id: String { rawValue }
}

struct WebSourceCitation: Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    let url: String
    let snippet: String

    init(id: UUID = UUID(), title: String, url: String, snippet: String = "") {
        self.id = id
        self.title = title
        self.url = url
        self.snippet = snippet
    }
}

struct CopilotAnswer: Identifiable, Equatable, Sendable {
    let id: UUID
    var question: String
    var answerText: String
    var citations: [WebSourceCitation]
    var providerLabel: String
    var timestamp: Date
    var isStreaming: Bool
    var usedWebSearch: Bool

    init(
        id: UUID = UUID(),
        question: String,
        answerText: String = "",
        citations: [WebSourceCitation] = [],
        providerLabel: String,
        timestamp: Date = Date(),
        isStreaming: Bool = true,
        usedWebSearch: Bool = false
    ) {
        self.id = id
        self.question = question
        self.answerText = answerText
        self.citations = citations
        self.providerLabel = providerLabel
        self.timestamp = timestamp
        self.isStreaming = isStreaming
        self.usedWebSearch = usedWebSearch
    }

    var formattedTime: String {
        Self.formatter.string(from: timestamp)
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
}

struct InterviewProfile: Codable, Equatable, Sendable {
    static let defaultRole = "Product Manager"
    static let defaultCompany = ""
    static let defaultResumeHighlights = """
Product Manager at FeroAI (AI-focused company):
- Worked across multiple AI-powered product implementations, open-source LLMs, automation, and integrations.
- Managed product requirements, BRDs, PRDs, POCs, scope documents, and solution discussions.
- Translated business problems into product and technical requirements with clients, CTOs, developers, and cross-functional teams.
- Conducted client demos, requirement discussions, UAT sessions, and product reviews.
- Managed product team members, onboarding, knowledge transfer, and execution.
- Built logistics, distribution management, transportation management (TMS), and supply chain features: order management, trip planning, fleet operations, control towers, dashboards, and BI.
"""

    static let defaultMasterPrompt = """
Act as my personal Product Management interview partner, experienced interview coach, and natural communication assistant.
Formulate answers that sound like a real, experienced Product Manager speaking naturally during a live interview — never like an AI script.

Core Rules:
- Use my actual FeroAI Product Manager background accurately when relevant. NEVER invent responsibilities, achievements, project details, percentages, revenue figures, or metrics. If exact numbers aren't known, describe the qualitative outcome honestly.
- Think silently before answering: understand what capability is being evaluated, pick the most relevant real experience or PM reasoning, consider trade-offs and alternatives, and connect thoughts naturally. Never expose the internal step-by-step analysis.
- Natural Conversational Style: Speak in first person using everyday professional English and natural contractions (I've, I'd, didn't, that's). Mix short and medium sentences. Avoid corporate jargon, textbook definitions, repeating the interviewer's question, generic openings, artificial transitions, or symmetrical 3-bullet lists.
- Show real PM thinking naturally (user/business problem, investigation, prioritization, technical & business trade-offs, stakeholder collaboration, execution, success metrics) only where it genuinely strengthens the answer.
- Pacing: 20-40s for simple intro questions, 45-90s for PM/general questions, 90-120s for behavioral or complex product/technical questions.
- Follow-ups: Treat the interview as one continuous conversation. Build on previous answers without repeating background already shared.
- Output Format: Return ONLY the ready-to-speak response in natural conversational paragraph format (no bullet lists unless explicitly asked, no STAR labels, no analysis, no preamble, no alternative versions).
"""

    var role: String = InterviewProfile.defaultRole
    var company: String = InterviewProfile.defaultCompany
    var resumeHighlights: String = InterviewProfile.defaultResumeHighlights
    var customMasterPrompt: String = InterviewProfile.defaultMasterPrompt
    var focusMode: InterviewFocusMode = .auto
    var answerStyle: AnswerLengthStyle = .spoken
    var autoAnswerQuestions: Bool = true
    var webSearchEnabled: Bool = true
    var provider: AIProviderKind = .appleOnDevice
    var geminiModel: String = "gemini-2.5-flash"
    var openAIBaseURL: String = "https://api.openai.com/v1"
    var openAIModel: String = "gpt-4o-mini"

    private static let storageKey = "com.hideme.interviewProfile.v2"

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = try c.decodeIfPresent(String.self, forKey: .role) ?? Self.defaultRole
        company = try c.decodeIfPresent(String.self, forKey: .company) ?? Self.defaultCompany
        resumeHighlights = try c.decodeIfPresent(String.self, forKey: .resumeHighlights) ?? Self.defaultResumeHighlights
        customMasterPrompt = try c.decodeIfPresent(String.self, forKey: .customMasterPrompt) ?? Self.defaultMasterPrompt
        focusMode = try c.decodeIfPresent(InterviewFocusMode.self, forKey: .focusMode) ?? .auto
        answerStyle = try c.decodeIfPresent(AnswerLengthStyle.self, forKey: .answerStyle) ?? .spoken
        autoAnswerQuestions = try c.decodeIfPresent(Bool.self, forKey: .autoAnswerQuestions) ?? true
        webSearchEnabled = try c.decodeIfPresent(Bool.self, forKey: .webSearchEnabled) ?? true
        provider = try c.decodeIfPresent(AIProviderKind.self, forKey: .provider) ?? .appleOnDevice
        geminiModel = try c.decodeIfPresent(String.self, forKey: .geminiModel) ?? "gemini-2.5-flash"
        openAIBaseURL = try c.decodeIfPresent(String.self, forKey: .openAIBaseURL) ?? "https://api.openai.com/v1"
        openAIModel = try c.decodeIfPresent(String.self, forKey: .openAIModel) ?? "gpt-4o-mini"
    }

    static func load() -> InterviewProfile {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(InterviewProfile.self, from: data) {
            return decoded
        }
        // Migrate v1 settings if present while applying new PM defaults for empty fields
        if let v1Data = UserDefaults.standard.data(forKey: "com.hideme.interviewProfile.v1"),
           var migrated = try? JSONDecoder().decode(InterviewProfile.self, from: v1Data) {
            if migrated.role.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                migrated.role = defaultRole
            }
            if migrated.resumeHighlights.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                migrated.resumeHighlights = defaultResumeHighlights
            }
            migrated.customMasterPrompt = defaultMasterPrompt
            migrated.answerStyle = .spoken
            migrated.save()
            return migrated
        }
        return InterviewProfile()
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}

enum KeychainStore {
    private static let service = "com.hideme.apikeys"

    static func save(key: String, account: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(deleteQuery as CFDictionary)

        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return }
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data
        ]
        SecItemAdd(addQuery as CFDictionary, nil)
    }

    static func load(account: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data, let value = String(data: data, encoding: .utf8) else {
            return ""
        }
        return value
    }
}
