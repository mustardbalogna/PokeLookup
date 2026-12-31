import Foundation

nonisolated enum MarketLinks {
    static func ebay(_ query: String, sold: Bool) -> URL {
        var params = ["_nkw": query.trimmingCharacters(in: .whitespacesAndNewlines)]
        if sold { params.merge(["LH_Sold": "1", "LH_Complete": "1", "_sop": "13"]) { $1 } }
        return Network.url("https://www.ebay.com.au/sch/i.html", params)
    }

    static func collectr(_ query: String, productID: Int?) -> URL {
        if let productID, productID > 0 {
            return URL(string: "https://app.getcollectr.com/explore/product/\(productID)")!
        }
        return Network.url("https://app.getcollectr.com/", ["query": query])
    }

    static func chart(_ query: String, productID: String?) -> URL {
        if let productID, let id = Int(productID), id > 0 {
            return URL(string: "https://www.pricecharting.com/game/\(id)")!
        }
        return Network.url("https://www.pricecharting.com/search-products",
                           ["q": query, "type": "prices", "category": "pokemon-cards"])
    }

    // PriceCharting uses the set, card title and the unpadded collector number.
    // Its set titles sometimes differ from the catalogue. Check the route on tap.
    static func chartPage(for card: CardMatch) -> URL? {
        func slug(_ text: String) -> String {
            text.folding(options: [.diacriticInsensitive, .caseInsensitive],
                         locale: Locale(identifier: "en_US_POSIX"))
                .lowercased()
                .replacingOccurrences(of: #"['’.]"#, with: "", options: .regularExpression)
                .split { !$0.isLetter && !$0.isNumber && $0 != "&" }
                .joined(separator: "-")
                .replacingOccurrences(of: "&", with: "%26")
        }
        let set = slug(card.chartSet), name = slug(card.name)
        guard !set.isEmpty, !name.isEmpty,
              let number = CardRead(name: card.name, printed: card.printed)?.number else { return nil }
        return URL(string: "https://www.pricecharting.com/game/pokemon-\(set)/\(name)-\(number)")
    }

    static func resolveChart(for card: CardMatch, productID: String?) async -> URL {
        let fallback = chart(card.guideQuery, productID: productID)
        guard productID == nil, let page = chartPage(for: card) else { return fallback }
        var request = URLRequest(url: page, timeoutInterval: 4)
        request.httpMethod = "HEAD"
        guard let (_, response) = try? await Network.session.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.host == page.host, http.url?.path == page.path else { return fallback }
        return page
    }
}

nonisolated struct ChartProduct: Decodable, Sendable {
    let id: String?
    let title: String?
    let set: String?
    let cents: Int?
    let status: String

    enum CodingKeys: String, CodingKey {
        case id, status
        case title = "product-name", set = "console-name", cents = "loose-price"
    }

    var ungraded: Money? {
        guard let cents, cents > 0 else { return nil }
        return Money(amount: Decimal(cents) / 100, currency: "USD")
    }

    func matches(_ card: CardMatch) -> Bool {
        guard status == "success", let title, let set, let id, Int(id) != nil,
              let number = CardRead(name: card.name, printed: card.printed)?.number,
              let separator = title.lastIndex(of: "#"),
              Int(title[title.index(after: separator)...]) == number else { return false }
        let name = String(title[..<separator])
        return CardRead.key(name) == CardRead.key(card.name)
            && [card.set, card.chartSet].contains { CardRead.key(set) == CardRead.key("Pokemon " + $0) }
    }
}

// Space PriceCharting requests when several cards become visible together.
actor MarketAPI {
    static let shared = MarketAPI()
    private var lastChart: Date?

    private func waitForSlot() async throws {
        while let lastChart, Date().timeIntervalSince(lastChart) < 1.1 {
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        try Task.checkCancellation()
        lastChart = Date()
    }

    func chart(_ card: CardMatch, token: String) async throws -> ChartProduct? {
        let url = Network.url("https://www.pricecharting.com/api/product", ["t": token, "q": card.guideQuery])
        try await waitForSlot()
        let data = try await Network.fetch(url)
        let product = try JSONDecoder().decode(ChartProduct.self, from: data)
        guard product.status == "success" else { throw URLError(.badServerResponse) }
        return product.matches(card) ? product : nil
    }
}
