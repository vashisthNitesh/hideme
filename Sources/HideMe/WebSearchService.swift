import Foundation

actor WebSearchService {
    static let shared = WebSearchService()

    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 3.5
        config.timeoutIntervalForResource = 5.0
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        ]
        return URLSession(configuration: config)
    }()

    func search(query: String, maxResults: Int = 4) async -> [WebSourceCitation] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        async let ddgResults = searchDuckDuckGo(query: trimmed)
        async let wikiResults = searchWikipedia(query: trimmed)

        let ddg = await ddgResults
        let wiki = await wikiResults

        var combined: [WebSourceCitation] = []
        var seenURLs = Set<String>()

        for item in (ddg + wiki) {
            if seenURLs.insert(item.url).inserted {
                combined.append(item)
            }
            if combined.count >= maxResults { break }
        }
        return combined
    }

    private func searchDuckDuckGo(query: String) async -> [WebSourceCitation] {
        guard var components = URLComponents(string: "https://html.duckduckgo.com/html/") else {
            return []
        }
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = components.url else { return [] }

        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let html = String(data: data, encoding: .utf8) else {
                return []
            }
            return parseDuckDuckGoHTML(html)
        } catch {
            return []
        }
    }

    private func parseDuckDuckGoHTML(_ html: String) -> [WebSourceCitation] {
        // Match result title links and snippets cleanly
        let linkPattern = #"<a[^>]*class="result__a"[^>]*href="([^"]+)"[^>]*>(.*?)</a>"#
        let snippetPattern = #"<a[^>]*class="result__snippet"[^>]*>(.*?)</a>|<div[^>]*class="result__snippet"[^>]*>(.*?)</div>"#

        let links = matches(pattern: linkPattern, in: html)
        let snippets = matches(pattern: snippetPattern, in: html)

        var results: [WebSourceCitation] = []
        for (idx, linkMatch) in links.prefix(4).enumerated() {
            guard linkMatch.count >= 3 else { continue }
            let rawHref = decodeEntities(linkMatch[1])
            let resolvedURL = extractDuckDuckGoRedirectURL(rawHref)
            let title = stripHTML(linkMatch[2])

            var snippet = ""
            if idx < snippets.count {
                let sMatch = snippets[idx]
                let rawSnippet = sMatch.dropFirst().first(where: { !$0.isEmpty }) ?? ""
                snippet = stripHTML(rawSnippet)
            }

            if !title.isEmpty && !resolvedURL.isEmpty {
                results.append(WebSourceCitation(title: title, url: resolvedURL, snippet: snippet))
            }
        }
        return results
    }

    private func extractDuckDuckGoRedirectURL(_ href: String) -> String {
        if let comps = URLComponents(string: href.hasPrefix("//") ? "https:" + href : href),
           let uddg = comps.queryItems?.first(where: { $0.name == "uddg" })?.value,
           !uddg.isEmpty {
            return uddg
        }
        if href.hasPrefix("http") { return href }
        if href.hasPrefix("//") { return "https:" + href }
        return href
    }

    private func searchWikipedia(query: String) async -> [WebSourceCitation] {
        guard var components = URLComponents(string: "https://en.wikipedia.org/w/api.php") else {
            return []
        }
        components.queryItems = [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "list", value: "search"),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "srlimit", value: "2"),
            URLQueryItem(name: "srsearch", value: query)
        ]
        guard let url = components.url else { return [] }

        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let queryObj = json["query"] as? [String: Any],
                  let items = queryObj["search"] as? [[String: Any]] else {
                return []
            }
            return items.compactMap { item in
                guard let title = item["title"] as? String else { return nil }
                let snippetRaw = item["snippet"] as? String ?? ""
                let snippet = stripHTML(snippetRaw)
                let slug = title.replacingOccurrences(of: " ", with: "_")
                    .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? title
                return WebSourceCitation(
                    title: "Wikipedia: \(title)",
                    url: "https://en.wikipedia.org/wiki/\(slug)",
                    snippet: snippet
                )
            }
        } catch {
            return []
        }
    }

    private func matches(pattern: String, in text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators, .caseInsensitive]) else {
            return []
        }
        let nsText = text as NSString
        let range = NSRange(location: 0, length: nsText.length)
        return regex.matches(in: text, options: [], range: range).map { match in
            (0..<match.numberOfRanges).map { idx in
                let r = match.range(at: idx)
                return r.location != NSNotFound ? nsText.substring(with: r) : ""
            }
        }
    }

    private func stripHTML(_ raw: String) -> String {
        let withoutTags = raw.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        return decodeEntities(withoutTags)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func decodeEntities(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }
}
