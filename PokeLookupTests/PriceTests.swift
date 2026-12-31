import XCTest
@testable import PokeLookup

final class PriceTests: XCTestCase {
    private let card = CardMatch(id: "sv03.5-199", name: "Charizard ex", set: "151",
                                 printed: "199/165", image: nil)
    private let markdown = """
    # Charizard ex 199/165 - SV: 151
    Source: https://app.getcollectr.com/explore/product/517045/pokemon-charizard-ex
    - Game: Pokemon
    - Set: SV: 151
    - Card number: 199/165
    - Market price (USD): $1,204.50
    ## Current prices
    | Holofoil PSA 10 | $5,999.99 |
    """
    private let html = """
    <title>Charizard ex #199 Prices | Pokemon Scarlet &amp; Violet 151 | Pokemon Cards</title>
    <p>Offer $950.00</p>
    <table><thead><tr><th>Ungraded</th><th>Grade 7</th></tr></thead>
    <tbody><tr><td id="loose_price"><span class="price js-price">$123.45</span></td>
    <td>$300.00</td></tr></tbody></table>
    """

    func testCollectrUsesOnlyTheMarketField() {
        let price = PagePrices.collectr(markdown, card: card, productID: 517045)
        XCTAssertEqual(price, Money(amount: Decimal(120450) / 100, currency: "USD"))
        XCTAssertNil(PagePrices.collectr(markdown, card: card, productID: 999))
        for field in ["# Charizard ex", "199/165", "- Set: SV: 151", "Market price (USD)", "$1,204.50"] {
            let changed = markdown.replacingOccurrences(of: field, with: "unknown")
            XCTAssertNil(PagePrices.collectr(changed, card: card, productID: 517045), field)
        }
    }

    func testPriceChartingChecksThePrintAndIgnoresAskingPrices() {
        let expected = Money(amount: Decimal(12345) / 100, currency: "USD")
        XCTAssertEqual(PagePrices.priceCharting(html, card: card), expected)
        let unnamed = html.replacingOccurrences(of: "loose_price", with: "other")
        XCTAssertEqual(PagePrices.priceCharting(unnamed, card: card), expected)
        for text in ["#199", "Charizard ex", "Violet 151", "$123.45"] {
            XCTAssertNil(PagePrices.priceCharting(html.replacingOccurrences(of: text, with: "unknown"), card: card))
        }
        XCTAssertNil(PagePrices.priceCharting("<title>Login</title>$100.00", card: card))
        XCTAssertNil(PagePrices.priceCharting(unnamed.replacingOccurrences(of: "Ungraded", with: "PSA 10"), card: card))
    }

    func testRejectsAmbiguousOrNonUSDPrices() {
        for value in ["$0.00", "AUD $20.00", "€20.00", "$1.00 – $9.00", "$1,23.00", "N/A"] {
            let page = html.replacingOccurrences(of: "$123.45", with: value)
            XCTAssertNil(PagePrices.priceCharting(page, card: card), value)
        }
    }

    func testReferenceRatesAndCrossConversion() throws {
        let data = Data(#"""
        [{"date":"2026-01-01","base":"USD","quote":"AUD","rate":1.50},
         {"date":"2026-01-01","base":"USD","quote":"EUR","rate":0.80},
         {"date":"2026-01-01","base":"USD","quote":"JPY","rate":150},
         {"date":"2026-01-01","base":"USD","quote":"CHF","rate":0},
         {"date":"2025-01-01","base":"USD","quote":"NZD","rate":1.80}]
        """#.utf8)
        let now = Date(timeIntervalSince1970: 1767225600)
        let rates = try ExchangeRates(data: data, now: now)
        let euros = Money(amount: 8, currency: "EUR")
        let dollars = Money(amount: 10, currency: "USD")
        XCTAssertEqual(rates.converted(euros, to: .AUD), Money(amount: 15, currency: "AUD"))
        XCTAssertEqual(rates.converted(dollars, to: .JPY), Money(amount: 1500, currency: "JPY"))
        XCTAssertEqual(rates.converted(euros, to: .USD), dollars)
        XCTAssertEqual(rates.converted(euros, to: .original), euros)
        XCTAssertEqual(rates.converted(euros, to: .EUR), euros)
        XCTAssertNil(rates.converted(dollars, to: .CHF))
        XCTAssertNil(rates.converted(dollars, to: .NZD))
        XCTAssertNil(rates.converted(dollars, to: .GBP))
        XCTAssertTrue(try JSONDecoder().decode(ExchangeRates.self, from: JSONEncoder().encode(rates)).rows.count == 3)
    }

    @MainActor
    func testOverlayAlwaysNamesTheSelectedSource() throws {
        var report = MarketReport()
        XCTAssertNil(report.overlay)
        report.guide = try Guide(json: Data(#"{"pricing":{"cardmarket":{"unit":"EUR","trend":3}}}"#.utf8))
        XCTAssertEqual(report.overlay?.source, "Cardmarket")
        report.chartPagePrice = Money(amount: 5, currency: "USD")
        XCTAssertEqual(report.overlay?.source, "PriceCharting")
        report.collectrPrice = Money(amount: 6, currency: "USD")
        XCTAssertEqual(report.overlay?.source, "Collectr")
        XCTAssertEqual(report.overlay?.price.amount, 6)
    }
}
