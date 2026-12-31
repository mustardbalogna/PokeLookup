import Foundation

nonisolated enum DisplayCurrency: String, CaseIterable, Sendable {
    case AUD, USD, EUR, GBP, CAD, NZD, JPY, SGD, HKD, CNY, KRW, TWD, INR, MYR, PHP, THB, IDR, CHF, SEK, NOK, BRL, MXN, ZAR
    case original

    var label: String {
        if self == .original { return "Original currency" }
        let name = Locale.current.localizedString(forCurrencyCode: rawValue) ?? rawValue
        return "\(rawValue) · \(name)"
    }

    static var saved: Self {
        Self(rawValue: UserDefaults.standard.string(forKey: "displayCurrency") ?? "") ?? .AUD
    }
}

nonisolated struct ExchangeRates: Codable, Sendable {
    struct Row: Codable, Sendable {
        let base: String
        let quote: String
        let date: String
        let rate: Decimal
    }

    let rows: [String: Row]
    let fetched: Date
    private static let cacheKey = "exchangeRates.v1"

    init(data: Data, now: Date = Date()) throws {
        let values = try JSONDecoder().decode([Row].self, from: data)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        var valid: [String: Row] = [:]
        for row in values where row.base == "USD" && row.rate > 0 {
            guard let date = formatter.date(from: row.date),
                  (-86400.0...604800.0).contains(now.timeIntervalSince(date)) else { continue }
            valid[row.quote] = row
        }
        guard !valid.isEmpty else { throw URLError(.cannotParseResponse) }
        rows = valid
        fetched = now
    }

    static func latest() async throws -> Self {
        let codes = DisplayCurrency.allCases.filter { $0 != .USD && $0 != .original }.map(\.rawValue)
        let url = Network.url("https://api.frankfurter.dev/v2/rates",
                              ["base": "USD", "quotes": codes.joined(separator: ",")])
        let data = try await Network.fetch(url)
        let rates = try Self(data: data)
        UserDefaults.standard.set(try JSONEncoder().encode(rates), forKey: cacheKey)
        return rates
    }

    static func cached() -> Self? {
        guard let data = UserDefaults.standard.data(forKey: cacheKey),
              let result = try? JSONDecoder().decode(Self.self, from: data),
              result.isUsable else { return nil }
        return result
    }

    var isUsable: Bool { (0.0...86400.0).contains(Date().timeIntervalSince(fetched)) }

    func converted(_ money: Money, to choice: DisplayCurrency) -> Money? {
        let target = choice.rawValue
        if choice == .original || money.currency == target { return money }
        func rate(_ code: String) -> Decimal? { code == "USD" ? 1 : rows[code]?.rate }
        guard let from = rate(money.currency), let to = rate(target), from > 0, to > 0 else { return nil }
        return Money(amount: money.amount * to / from, currency: target)
    }
}
