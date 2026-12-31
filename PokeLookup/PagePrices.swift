import Foundation

nonisolated enum PagePrices {
    // Read only the labelled price on the exact product. Never pick the first
    // dollar value on the page, which can be an offer, a grade or a change.
    private static func usd(_ value: String) -> Money? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(?:US|USD\s*)?\$\s*((?:[0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(?:\.[0-9]{2})?)(?:\s+USD)?$"#
        guard let raw = capture(pattern, in: text),
              let amount = Decimal(string: raw.replacingOccurrences(of: ",", with: ""),
                                   locale: Locale(identifier: "en_US_POSIX")),
              amount > 0 else { return nil }
        return Money(amount: amount, currency: "USD")
    }

    private static func capture(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    static func collectr(_ markdown: String, card: CardMatch, productID: Int) -> Money? {
        let lines = markdown.prefix(4096).split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        func field(_ prefix: String) -> String? {
            lines.first { $0.hasPrefix(prefix) }.map {
                String($0.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        guard let source = field("Source: "), let url = URL(string: source),
              url.host == "app.getcollectr.com",
              Array(url.pathComponents.prefix(4)) == ["/", "explore", "product", String(productID)],
              let heading = field("# "), let set = field("- Set: "),
              let fraction = field("- Card number: "),
              let expected = CardRead(name: card.name, printed: card.printed),
              CardRead(name: card.name, printed: fraction) == expected,
              let end = heading.range(of: fraction),
              CardRead.key(String(heading[..<end.lowerBound])) == CardRead.key(card.name),
              let price = field("- Market price (USD): ") else { return nil }
        // Collectr prefixes some set names, for example "SV: 151".
        let stripped = set.replacingOccurrences(of: #"^(?:SV|SWSH|SM|XY|BW|ME)\d*(?:\.\d+)?:\s*"#,
                                                with: "", options: [.regularExpression, .caseInsensitive])
        let names = [CardRead.key(card.set), CardRead.key(card.chartSet)]
        guard names.contains(CardRead.key(set)) || names.contains(CardRead.key(stripped)) else { return nil }
        return usd(price)
    }

    private static func plain(_ html: String) -> String {
        html.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&eacute;", with: "é")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func priceCharting(_ html: String, card: CardMatch) -> Money? {
        let page = String(html.prefix(500_000))
        guard let rawTitle = capture(#"<title\b[^>]*>(.*?)</title>"#, in: page),
              let read = CardRead(name: card.name, printed: card.printed) else { return nil }
        let parts = plain(rawTitle).components(separatedBy: "|")
        guard parts.count >= 2,
              CardRead.key(parts[0]) == CardRead.key("\(card.name) #\(read.number) Prices"),
              CardRead.key(parts[1]) == CardRead.key("Pokemon \(card.chartSet)") else { return nil }
        let cell: String
        if let marked = capture(#"<td\b[^>]*\bid\s*=\s*['"]loose_price['"][^>]*>(.*?)</td>"#, in: page) {
            cell = marked
        } else {
            // Only the column immediately below a first-column Ungraded
            // heading is eligible. Don't advance to Grade 7 on a blank value.
            let table = #"<tr\b[^>]*>\s*<th\b[^>]*>(?:(?!</th>).)*?\bUngraded\b(?:(?!</th>).)*?</th>(?:(?!</tr>).)*?</tr>\s*(?:</thead>\s*)?(?:<tbody\b[^>]*>\s*)?<tr\b[^>]*>\s*<td\b[^>]*>(.*?)</td>"#
            guard let first = capture(table, in: page) else { return nil }
            cell = first
        }
        let value = capture(#"<span\b[^>]*class\s*=\s*['"][^'"]*\bprice\b[^'"]*['"][^>]*>(.*?)</span>"#, in: cell)
        return usd(plain(value ?? cell))
    }
}

// One in-flight request per site. Use a fresh, signed-out session and never
// follow a redirect to a login, search result or alternate product.
actor PageReader {
    static let collectr = PageReader()
    static let chart = PageReader()
    private var busy = false
    private var nextStart = Date.distantPast
    private var blockedUntil = Date.distantPast
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 12
        return URLSession(configuration: config, delegate: NoPageRedirects(), delegateQueue: nil)
    }()

    func read(_ url: URL) async throws -> String {
        while busy || nextStart > Date() {
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        try Task.checkCancellation()
        guard blockedUntil <= Date() else { throw URLError(.resourceUnavailable) }
        busy = true
        defer { busy = false }
        nextStart = Date().addingTimeInterval(1.2)
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue("en-US", forHTTPHeaderField: "Accept-Language")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if [401, 403, 429].contains(http.statusCode) {
            let delay = Double(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 0
            blockedUntil = Date().addingTimeInterval(max(delay, 900))
            throw URLError(.resourceUnavailable)
        }
        guard http.statusCode == 200, http.url == url, data.count <= 4_000_000,
              let body = String(data: data, encoding: .utf8) else { throw URLError(.badServerResponse) }
        return body
    }

    func collectrPrice(_ card: CardMatch, productID: Int) async throws -> Money? {
        let url = MarketLinks.collectr(card.query, productID: productID).appendingPathComponent("md")
        let page = try await read(url)
        return PagePrices.collectr(page, card: card, productID: productID)
    }

    func chartPrice(_ card: CardMatch) async throws -> Money? {
        guard let url = MarketLinks.chartPage(for: card) else { return nil }
        let page = try await read(url)
        return PagePrices.priceCharting(page, card: card)
    }
}

nonisolated private final class NoPageRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
