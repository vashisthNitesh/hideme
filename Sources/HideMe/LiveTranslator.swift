import Foundation

actor LiveTranslator {
    static let shared = LiveTranslator()

    private var cache: [String: String] = [:]
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2.5
        config.timeoutIntervalForResource = 3.5
        return URLSession(configuration: config)
    }()

    static func needsTranslation(localeID: String) -> Bool {
        let lower = localeID.lowercased()
        return !lower.hasPrefix("en_") && !lower.hasPrefix("en-") && lower != "en"
    }

    func translateToEnglish(_ text: String, sourceLocaleID: String) async -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, Self.needsTranslation(localeID: sourceLocaleID) else {
            return trimmed
        }

        let sourceCode = mapLocaleToSourceCode(sourceLocaleID)
        let cacheKey = "\(sourceCode)::\(trimmed)"
        if let cached = cache[cacheKey] {
            return cached
        }

        guard var components = URLComponents(string: "https://translate.googleapis.com/translate_a/single") else {
            return trimmed
        }
        components.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: sourceCode),
            URLQueryItem(name: "tl", value: "en"),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "q", value: trimmed)
        ]

        guard let url = components.url else { return trimmed }

        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let root = try JSONSerialization.jsonObject(with: data) as? [Any],
                  let sentences = root.first as? [[Any]] else {
                return trimmed
            }

            let translated = sentences.compactMap { $0.first as? String }
                .joined()
                .trimmingCharacters(in: .whitespacesAndNewlines)

            guard !translated.isEmpty else { return trimmed }

            if cache.count > 400 {
                cache.removeAll(keepingCapacity: true)
            }
            cache[cacheKey] = translated
            return translated
        } catch {
            return trimmed
        }
    }

    private func mapLocaleToSourceCode(_ localeID: String) -> String {
        let normalized = localeID.replacingOccurrences(of: "_", with: "-")
        let lower = normalized.lowercased()
        if lower.hasPrefix("zh-tw") || lower.hasPrefix("zh-hk") || lower.hasPrefix("yue") {
            return "zh-TW"
        }
        if lower.hasPrefix("zh") {
            return "zh-CN"
        }
        return normalized.split(separator: "-").first.map(String.init) ?? "auto"
    }
}
