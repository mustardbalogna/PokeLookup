import Foundation

nonisolated struct CardMatch: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let set: String
    let printed: String
    let image: URL?
    var query: String { "\(name) \(printed)" }
    var chartSet: String { self.set == "151" ? "Scarlet & Violet 151" : self.set }
    var guideQuery: String { "Pokemon \(chartSet) \(name) #\(Int(printed.prefix { $0.isNumber }) ?? 0)" }
}

nonisolated struct Money: Equatable, Sendable {
    let amount: Decimal
    let currency: String
    var label: String {
        amount.formatted(.currency(code: currency).presentation(.isoCode).locale(Locale(identifier: "en_AU")))
    }
}

nonisolated struct Guide: Sendable {
    var prices: [(String, Money)] = []
    var productID: Int?
    var updated: String?

    init(json: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: json) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        let variants = root["variants_detailed"] as? [[String: Any]] ?? []
        let ids = Set(variants.compactMap { variant -> Int? in
            let value = (variant["thirdParty"] as? [String: Any])?["tcgplayer"]
            let id = (value as? Int) ?? (value as? String).flatMap { Int($0) }
            guard let id, id > 0 else { return nil }
            return id
        })
        if ids.count == 1 { productID = ids.first }
        let pricing = root["pricing"] as? [String: Any]
        if let tcg = pricing?["tcgplayer"] as? [String: Any], tcg["unit"] as? String == "USD" {
            updated = tcg["updated"] as? String
            let finishes = ["normal", "holofoil", "unlimited", "unlimited-holofoil",
                            "reverse-holofoil", "1st-edition", "1st-edition-holofoil"]
            for finish in finishes {
                if let variant = tcg[finish] as? [String: Any],
                   let value = variant["marketPrice"] as? NSNumber, value.decimalValue > 0 {
                    prices.append(("TCGplayer · " + finish.replacingOccurrences(of: "-", with: " ").capitalized,
                                   Money(amount: value.decimalValue, currency: "USD")))
                }
            }
        }
        if let market = pricing?["cardmarket"] as? [String: Any], market["unit"] as? String == "EUR",
           let trend = market["trend"] as? NSNumber, trend.decimalValue > 0 {
            prices.append(("Cardmarket · Trend", Money(amount: trend.decimalValue, currency: "EUR")))
        }
    }
}

nonisolated enum Network {
    // Use an ephemeral session so authenticated responses never enter the shared disk cache.
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 14
        config.httpMaximumConnectionsPerHost = 4
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    static func fetch(_ url: URL) async throws -> Data {
        let request = URLRequest(url: url)
        let (data, response) = try await session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode
        switch code {
        case 200: return data
        case 401, 403: throw URLError(.userAuthenticationRequired)
        case 429: throw URLError(.resourceUnavailable)
        default: throw URLError(.badServerResponse)
        }
    }

    static func url(_ base: String, _ params: [String: String]) -> URL {
        var parts = URLComponents(string: base)!
        parts.queryItems = params.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url!
    }
}

actor CardCatalogue {
    static let shared = CardCatalogue()
    private struct SetBrief: Decodable {
        struct Count: Decodable { let official: Int? }
        let id: String
        let name: String
        let cardCount: Count
    }
    private struct Contents: Decodable {
        struct Card: Decodable {
            let id: String
            let localId: String
            let name: String
            let image: URL?
        }
        let cards: [Card]
    }
    private var sets: Task<[SetBrief], Error>?
    private var contents = [String: Task<Contents, Error>]()
    private var nameIndex: Task<[String: [Contents.Card]], Error>?

    private static func get<T: Decodable & Sendable>(_ path: String) async throws -> T {
        let url = URL(string: "https://api.tcgdex.net/v2/en/")!.appendingPathComponent(path)
        let data = try await Network.fetch(url)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func setList() async throws -> [SetBrief] {
        if let sets { return try await sets.value }
        let job = Task<[SetBrief], Error> { try await Self.get("sets") }
        sets = job
        do { return try await job.value }
        catch { sets = nil; throw error }
    }

    private func cards(in set: String) async throws -> Contents {
        if let job = contents[set] { return try await job.value }
        let job = Task<Contents, Error> { try await Self.get("sets/" + set) }
        contents[set] = job
        do { return try await job.value }
        catch { contents[set] = nil; throw error }
    }

    private func byName(_ read: CardRead) async throws -> [CardMatch] {
        // Keep camera text local. Only request the public English card list once.
        let sets = try await setList()
        if nameIndex == nil {
            nameIndex = Task {
                let cards: [Contents.Card] = try await Self.get("cards")
                return Dictionary(grouping: cards) { CardRead.key($0.name) }
            }
        }
        guard let index = nameIndex else { return [] }
        let cards: [Contents.Card]
        do {
            let entries = try await index.value
            cards = entries[CardRead.key(read.name)] ?? []
        }
        catch { nameIndex = nil; throw error }
        return cards.compactMap { card in
            guard Int(card.localId) != nil, let dash = card.id.lastIndex(of: "-"),
                  let set = sets.first(where: { $0.id == String(card.id[..<dash]) }),
                  let total = set.cardCount.official, total > 0 else { return nil }
            return CardMatch(id: card.id, name: card.name, set: set.name,
                             printed: "\(card.localId)/\(total)",
                             image: card.image?.appendingPathComponent("low.png"))
        }
    }

    func matches(for read: CardRead) async throws -> [CardMatch] {
        try await candidates(for: read).filter { read.matches(name: $0.name) }
    }

    func candidates(for read: CardRead) async throws -> [CardMatch] {
        if !read.hasNumber { return try await byName(read) }
        let candidates = try await setList().filter { $0.cardCount.official == read.total }
        return try await withThrowingTaskGroup(of: CardMatch?.self) { group in
            for set in candidates {
                group.addTask {
                    let details = try await self.cards(in: set.id)
                    guard let card = details.cards.first(where: {
                        Int($0.localId) == read.number
                    }) else { return nil }
                    return CardMatch(id: card.id, name: card.name, set: set.name,
                                     printed: "\(card.localId)/\(read.total)",
                                     image: card.image?.appendingPathComponent("low.png"))
                }
            }
            var result = [CardMatch]()
            for try await match in group {
                if let match { result.append(match) }
            }
            return result.sorted { $0.set < $1.set }
        }
    }

    func guide(for match: CardMatch) async throws -> Guide {
        let base = URL(string: "https://api.tcgdex.net/v2/en/cards/")!
        return try Guide(json: await Network.fetch(base.appendingPathComponent(match.id)))
    }
}
