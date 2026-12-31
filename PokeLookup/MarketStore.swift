import Foundation
import Combine
import Security

enum ProviderKey: String {
    case chart

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "PokeLookup") + ".prices",
         kSecAttrAccount as String: rawValue]
    }

    func read() -> String {
        var search = query
        search[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    func save(_ text: String) -> Bool {
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if token.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let attributes: [String: Any] = [
            kSecValueData as String: Data(token.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            return SecItemAdd(query.merging(attributes) { $1 } as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }
}

enum MatchState {
    case searching, failed, found([CardMatch])

    var unique: CardMatch? {
        if case .found(let cards) = self, cards.count == 1 { return cards.first }
        return nil
    }
}

struct MarketReport {
    var guide: Guide?
    var product: ChartProduct?
    var chartPagePrice: Money?
    var collectrPrice: Money?
    var chartPrice: Money? { product?.ungraded ?? chartPagePrice }
    var loading = Set<Feed>()
    var errors: [Feed: String] = [:]
    var checked: [Feed: Date] = [:]

    var overlay: (source: String, price: Money)? {
        if let price = collectrPrice { return ("Collectr", price) }
        if let price = chartPrice { return ("PriceCharting", price) }
        if let (source, price) = guide?.prices.first {
            return (source.hasPrefix("TCG") ? "TCGplayer" : "Cardmarket", price)
        }
        return nil
    }
}

enum Feed: String {
    case guide = "TCGdex"
    case collectr = "Collectr"
    case chart = "PriceCharting"
}

@MainActor
final class MarketStore: ObservableObject {
    @Published private(set) var matches = [CardRead: MatchState]()
    @Published private(set) var reports = [String: MarketReport]()
    @Published private(set) var hasChart = !ProviderKey.chart.read().isEmpty
    @Published private(set) var revision = 0
    @Published private(set) var currency = DisplayCurrency.saved
    @Published private(set) var rates = ExchangeRates.cached()
    @Published private(set) var fetchingRates = false
    @Published private(set) var useCollectr = UserDefaults.standard.object(forKey: "useCollectr") as? Bool ?? true
    @Published private(set) var useChart = UserDefaults.standard.object(forKey: "useChart") as? Bool ?? true
    private var attemptedRates = Date.distantPast
    private var jobs = [String: [Feed: Task<Void, Never>]]()

    func configure(currency: DisplayCurrency, collectr: Bool, chart: Bool, keyChanged: Bool) {
        self.currency = currency
        UserDefaults.standard.set(currency.rawValue, forKey: "displayCurrency")
        requestRates()
        guard keyChanged || collectr != useCollectr || chart != useChart else { return }
        useCollectr = collectr
        useChart = chart
        UserDefaults.standard.set(collectr, forKey: "useCollectr")
        UserDefaults.standard.set(chart, forKey: "useChart")
        cancelPending()
        reports.removeAll()
        hasChart = !ProviderKey.chart.read().isEmpty
        revision += 1
    }

    func requestRates(force: Bool = false) {
        guard !fetchingRates, force || currency != .original else { return }
        if !force, let rates, rates.isUsable, Date().timeIntervalSince(rates.fetched) < 21600 { return }
        guard force || Date().timeIntervalSince(attemptedRates) > 60 else { return }
        fetchingRates = true
        attemptedRates = Date()
        Task {
            defer { fetchingRates = false }
            do { rates = try await ExchangeRates.latest() }
            catch { if rates?.isUsable != true { rates = nil } }
        }
    }

    func display(_ money: Money) -> Money {
        guard let rates, rates.isUsable else { return money }
        return rates.converted(money, to: currency) ?? money
    }

    func rateNote(for choice: DisplayCurrency) -> String {
        if choice == .original { return "Showing the currency supplied by each price guide." }
        if fetchingRates { return "Updating exchange rates…" }
        guard let rates, rates.isUsable,
              choice == .USD || rates.rows[choice.rawValue] != nil else {
            return "Rates unavailable. Prices stay in their original currency."
        }
        let dates = Set([choice.rawValue, "EUR"].compactMap { rates.rows[$0]?.date }).sorted()
        return "Frankfurter reference rates · \(dates.joined(separator: " / ")). Missing rates keep the original currency."
    }

    func cancelPending(except visible: Set<String> = []) {
        for id in Array(jobs.keys) where !visible.contains(id) {
            for (feed, job) in jobs.removeValue(forKey: id) ?? [:] {
                job.cancel()
                reports[id]?.loading.remove(feed)
            }
        }
    }

    func resolve(_ read: CardRead, retry: Bool = false) async {
        if case .searching = matches[read] { return }
        if !retry, matches[read] != nil { return }
        matches[read] = .searching
        do {
            let cards = try await CardCatalogue.shared.matches(for: read)
            matches[read] = .found(cards)
        } catch {
            matches[read] = .failed
        }
    }

    func load(_ card: CardMatch, refresh: Bool = false) {
        requestRates()
        // Collectr needs the product ID supplied by the same guide request.
        for feed in [Feed.guide, .chart, .collectr] {
            if feed == .chart && !useChart { continue }
            if feed == .collectr && !useCollectr { continue }
            if jobs[card.id]?[feed] != nil { continue }
            if !refresh, let checked = reports[card.id]?.checked[feed],
               Date().timeIntervalSince(checked) < 300,
               !(feed == .collectr && jobs[card.id]?[.guide] != nil) { continue }

            let id = card.id
            let guideJob = jobs[id]?[.guide]
            reports[id, default: MarketReport()].loading.insert(feed)
            reports[id]?.errors[feed] = nil
            jobs[id, default: [:]][feed] = Task { [weak self] in
                var unavailable: String?
                do {
                    try Task.checkCancellation()
                    switch feed {
                    case .guide:
                        let guide = try await CardCatalogue.shared.guide(for: card)
                        try Task.checkCancellation()
                        self?.reports[id]?.guide = guide
                    case .chart:
                        if self?.hasChart == true {
                            let product = try await MarketAPI.shared.chart(card, token: ProviderKey.chart.read())
                            try Task.checkCancellation()
                            self?.reports[id]?.product = product
                        } else {
                            let price = try await PageReader.chart.chartPrice(card)
                            try Task.checkCancellation()
                            self?.reports[id]?.chartPagePrice = price
                        }
                        if self?.reports[id]?.chartPrice == nil { unavailable = "No verified ungraded price." }
                    case .collectr:
                        await guideJob?.value
                        try Task.checkCancellation()
                        guard let productID = self?.reports[id]?.guide?.productID else {
                            unavailable = "No unique product link."
                            break
                        }
                        let price = try await PageReader.collectr.collectrPrice(card, productID: productID)
                        try Task.checkCancellation()
                        self?.reports[id]?.collectrPrice = price
                        if price == nil { unavailable = "No verified market price." }
                    }
                } catch {
                    if Task.isCancelled { return }
                    let message: String
                    switch (error as? URLError)?.code {
                    case .resourceUnavailable: message = "Request limit reached."
                    case .userAuthenticationRequired: message = "Check your API key."
                    default: message = "Couldn’t update. Try refreshing."
                    }
                    unavailable = message
                }
                guard !Task.isCancelled else { return }
                if let unavailable {
                    self?.reports[id]?.errors[feed] = unavailable
                    switch feed {
                    case .chart:
                        self?.reports[id]?.product = nil
                        self?.reports[id]?.chartPagePrice = nil
                    case .collectr: self?.reports[id]?.collectrPrice = nil
                    case .guide: self?.reports[id]?.guide = nil
                    }
                }
                self?.reports[id]?.checked[feed] = Date()
                self?.reports[id]?.loading.remove(feed)
                self?.jobs[id]?[feed] = nil
            }
        }
    }
}
