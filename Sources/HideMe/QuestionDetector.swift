import Foundation

enum QuestionDetector {
    private static let smallTalkPatterns: [String] = [
        "can you hear me",
        "can you see my screen",
        "are you able to see",
        "how are you",
        "how's it going",
        "nice to meet you",
        "thank you for joining",
        "thanks for joining",
        "let me share my screen",
        "one second",
        "hold on"
    ]

    private static let questionStarters: [String] = [
        "what ", "what's ", "whats ",
        "how ", "how's ", "hows ",
        "why ", "when ", "where ", "which ", "who ",
        "explain ", "describe ", "tell me ", "walk me through ",
        "design ", "architect ", "implement ", "write ", "build ",
        "compare ", "contrast ", "difference between ",
        "could you ", "would you ", "can you ", "do you know ",
        "have you ever ", "give me an example", "suppose ", "imagine "
    ]

    static func isInterviewQuestion(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 16 else { return false }

        let words = trimmed.split(whereSeparator: { $0.isWhitespace })
        guard words.count >= 4 else { return false }

        let lower = trimmed.lowercased()
        for phrase in smallTalkPatterns where lower.contains(phrase) && words.count < 12 {
            return false
        }

        if trimmed.hasSuffix("?") {
            return true
        }

        for starter in questionStarters where lower.hasPrefix(starter) || lower.contains(". \(starter)") || lower.contains(", \(starter)") {
            return true
        }

        return isCodingQuestion(trimmed)
    }

    static func isCodingQuestion(_ text: String) -> Bool {
        let lower = text.lowercased()
        let codingKeywords = [
            "write a ", "write code", "write the code", "write an ",
            "show me the code", "give me the code", "code for", "coding ",
            "implement ", "algorithm", "leetcode", "pseudocode",
            "sql query", "write a query", "select ", "join ",
            "python", "javascript", "typescript", "swift", "golang", "java ", "c++", "react",
            "function ", "method ", "class ", "api endpoint", "regex",
            "debug ", "fix this code", "refactor ", "time complexity", "space complexity",
            "linked list", "binary tree", "binary search", "hash map", "hashmap",
            "dynamic programming", "two pointers", "sliding window", "dfs", "bfs",
            "invert a tree", "reverse a ", "palindrome", "fibonacci", "sort "
        ]
        return codingKeywords.contains(where: { lower.contains($0) })
    }

    static func extractLatestQuestionContext(
        segments: [TranscriptSegment],
        volatileSystemText: String,
        volatileMicText: String = ""
    ) -> String? {
        let sysSegments = segments.filter { $0.source == .system }
        var pieces: [String] = []

        if let last = sysSegments.last {
            // Merge up to 2 recent system turns within 14 seconds so multi-sentence questions stay intact
            let recent = sysSegments.suffix(2).filter { last.timestamp.timeIntervalSince($0.timestamp) <= 14 }
            pieces.append(contentsOf: recent.map(\.text))
        }

        let liveSys = volatileSystemText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !liveSys.isEmpty {
            pieces.append(liveSys)
        }

        let combinedSys = pieces.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if !combinedSys.isEmpty {
            return combinedSys
        }

        // Fallback to mic transcript (useful when testing solo or asking aloud)
        var micPieces: [String] = []
        if let lastAny = segments.last {
            micPieces.append(lastAny.text)
        }
        let liveMic = volatileMicText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !liveMic.isEmpty {
            micPieces.append(liveMic)
        }
        let combinedMic = micPieces.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return combinedMic.isEmpty ? nil : combinedMic
    }
}
