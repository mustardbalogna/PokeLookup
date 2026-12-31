import XCTest
@testable import PokeLookup

final class BinderTests: XCTestCase {
    private let card = CardMatch(id: "sv03.5-199", name: "Charizard ex", set: "151",
                                 printed: "199/165", image: nil)

    func testChartSetAndGuideQuery() {
        XCTAssertEqual(card.chartSet, "Scarlet & Violet 151")
        XCTAssertEqual(card.guideQuery, "Pokemon Scarlet & Violet 151 Charizard ex #199")
        XCTAssertEqual(card.set, "151")
        let pika = CardMatch(id: "base1-58", name: "Pikachu", set: "Base Set", printed: "058/102", image: nil)
        XCTAssertEqual(pika.chartSet, "Base Set")
        XCTAssertEqual(pika.guideQuery, "Pokemon Base Set Pikachu #58")
    }

    func testArtworkRejectsBlankCardsAndToleratesExposureChange() throws {
        let count = Artwork.width * Artwork.height * 4
        let pixels = (0..<count).map { UInt8(($0 / 4) % 150 + 10) }
        let source = try XCTUnwrap(Artwork(rgba: pixels))
        let brighter = try XCTUnwrap(Artwork(rgba: pixels.map { $0 + 30 }))
        let different = try XCTUnwrap(Artwork(rgba: pixels.map { 255 - $0 }))
        XCTAssertGreaterThan(source.similarity(to: brighter), 0.99)
        XCTAssertLessThan(source.similarity(to: different), 0)
        XCTAssertNil(Artwork(rgba: Array(repeating: 96, count: count)))
    }

    func testVisualRecoveryWhenNameIsWrongOrMissing() throws {
        let other = CardMatch(id: "other", name: "Mew", set: "Another set", printed: card.printed, image: nil)
        for headers in [[], ["Charizord"]] {
            let read = try XCTUnwrap(CardRead.recognize(headers: headers, footers: [card.printed]))
            let decision = Identification(read: read, cards: [other, card], scores: [other.id: 0.30, card.id: 0.92])
            XCTAssertEqual(decision.automatic, card)
            XCTAssertEqual(decision.candidates.first, card)
            XCTAssertNil(Identification(read: read, cards: [card], scores: [:]).automatic)
        }
    }

    func testNameAloneCannotPriceIdenticalReprints() throws {
        let read = try XCTUnwrap(CardRead.recognize(headers: [card.name], footers: []))
        XCTAssertFalse(read.hasNumber)
        let reprint = CardMatch(id: "other", name: card.name, set: "Another set", printed: "42/100", image: nil)
        let both = [card, reprint]
        XCTAssertNil(Identification(read: read, cards: both, scores: [card.id: 0.94, reprint.id: 0.93]).automatic)
        XCTAssertNil(Identification(read: read, cards: both, scores: [card.id: 0.97]).automatic)
        XCTAssertEqual(Identification(read: read, cards: both, scores: [card.id: 0.95, reprint.id: 0.33]).automatic, card)
    }

    func testVisualConflictRequiresReviewEvenWithExactText() throws {
        let read = try XCTUnwrap(CardRead(name: card.name, printed: card.printed))
        XCTAssertNil(Identification(read: read, cards: [card], scores: [card.id: 0.16]).automatic)
        XCTAssertEqual(Identification(read: read, cards: [card], scores: [:]).automatic, card)
    }

    func testOCRKeepsSecretRaresAndRejectsHealthAndPromoCodes() throws {
        let read = try XCTUnwrap(CardRead.recognize(headers: ["STAGE 2 Charizard ex HP 330"],
                                                    footers: ["MEW EN 199 / 165 ★★"]))
        XCTAssertEqual(read.query, "Charizard ex 199/165")
        XCTAssertTrue(read.matches(name: "Charizard ex"))
        XCTAssertFalse(read.matches(name: "Dark Charizard"))
        XCTAssertNil(CardRead(name: "Charizard", printed: "HP 330"))
        XCTAssertNil(CardRead(name: "Charizard", printed: "TG03/TG30"))
        XCTAssertNil(CardRead(name: "", printed: "199/165"))
        XCTAssertNil(CardRead(name: "Charizard", printed: "199/0"))
        XCTAssertEqual(CardRead(name: "Pikachu", printed: "058/102")?.number, 58)
    }

    func testStabilizationDuplicatesAndPageChange() throws {
        let a = CGRect(x: 0, y: 0, width: 90, height: 130)
        let b = a.offsetBy(dx: 100, dy: 0)
        var tracker = PocketTracker()
        let read = try XCTUnwrap(CardRead(name: "Charizard ex", printed: "199/165"))
        tracker.update([(a, read), (b, read)])
        XCTAssertNil(tracker.pockets[0].stable)
        let first = tracker.pockets[0].id
        tracker.update([(b, read), (a.offsetBy(dx: 2, dy: 2), read)])
        XCTAssertEqual(tracker.pockets.map(\.stable), [read, read])
        XCTAssertEqual(tracker.pockets[1].id, first)
        XCTAssertNotEqual(tracker.pockets[0].id, first)
        tracker.update([(a, nil)])
        XCTAssertEqual(tracker.pockets.first?.stable, read)
        tracker.update([(a, nil)])
        XCTAssertNil(tracker.pockets.first?.stable)
        tracker.update([])
        XCTAssertTrue(tracker.pockets.isEmpty)
    }

    func testPageAndOverlappingSleevesDoNotHideCards() {
        let outer = CGRect(x: 0, y: 0, width: 300, height: 420)
        let left = CGRect(x: 5, y: 5, width: 90, height: 126)
        let right = left.offsetBy(dx: 100, dy: 0)
        let boxes = BinderVision.cardBoxes([outer, left, left.insetBy(dx: 2, dy: 2), right])
        XCTAssertEqual(boxes.count, 2)
        XCTAssertTrue(boxes.contains(left))
        XCTAssertTrue(boxes.contains(right))
    }

    func testVisibleCropAndGuides() {
        let crop = BinderVision.visibleArea(image: CGSize(width: 1080, height: 1920),
                                            view: CGSize(width: 360, height: 480))
        XCTAssertEqual(crop, CGRect(x: 0, y: 240, width: 1080, height: 1440))
        for (layout, count) in [(BinderLayout.nine, 9), (.four, 4), (.single, 1)] {
            let boxes = layout.guides(in: crop.size)
            XCTAssertEqual(boxes.count, count)
            XCTAssertTrue(boxes.allSatisfy { CGRect(origin: .zero, size: crop.size).contains($0) })
        }
    }

    func testEbaySearchUsesPrintedNameAndFraction() throws {
        let url = MarketLinks.ebay(card.query, sold: false)
        XCTAssertEqual(url.host, "www.ebay.com.au")
        XCTAssertEqual(url.path, "/sch/i.html")
        let params = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(params, [URLQueryItem(name: "_nkw", value: "Charizard ex 199/165")])
    }

    func testCollectrFallbackSearch() throws {
        let url = MarketLinks.collectr(card.query, productID: nil)
        XCTAssertEqual(url.host, "app.getcollectr.com")
        let params = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(params, [URLQueryItem(name: "query", value: card.query)])
    }

    func testPriceChartingPagesWithoutAPIToken() {
        XCTAssertEqual(MarketLinks.chartPage(for: card)?.absoluteString,
                       "https://www.pricecharting.com/game/pokemon-scarlet-%26-violet-151/charizard-ex-199")
        let mime = CardMatch(id: "sv03.5-122", name: "Mr. Mime", set: "151", printed: "122/165", image: nil)
        XCTAssertEqual(MarketLinks.chartPage(for: mime)?.absoluteString,
                       "https://www.pricecharting.com/game/pokemon-scarlet-%26-violet-151/mr-mime-122")
        let pika = CardMatch(id: "base1-58", name: "Pikachu", set: "Base Set", printed: "058/102", image: nil)
        XCTAssertEqual(MarketLinks.chartPage(for: pika)?.absoluteString,
                       "https://www.pricecharting.com/game/pokemon-base-set/pikachu-58")
    }

    func testCollectrOnlyOpensUnambiguousProductIDs() throws {
        let same = Data(#"{"variants_detailed":[{"thirdParty":{"tcgplayer":"517045"}},{"thirdParty":{"tcgplayer":517045}}]}"#.utf8)
        let different = Data(#"{"variants_detailed":[{"thirdParty":{"tcgplayer":123}},{"thirdParty":{"tcgplayer":456}}]}"#.utf8)
        let id = try Guide(json: same).productID
        XCTAssertEqual(MarketLinks.collectr(card.query, productID: id).absoluteString,
                       "https://app.getcollectr.com/explore/product/517045")
        XCTAssertNil(try Guide(json: different).productID)
    }

    func testPriceChartingSearchPreservesNameSetAndNumber() throws {
        let url = MarketLinks.chart(card.guideQuery, productID: nil)
        let params = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(params.first { $0.name == "q" }?.value, "Pokemon Scarlet & Violet 151 Charizard ex #199")
        XCTAssertNil(url.fragment)
    }

    func testGuideVariantsAndDestination() throws {
        let data = Data(#"""
        {"variants_detailed":[{"thirdParty":{"tcgplayer":517045}}],
         "pricing":{"tcgplayer":{"unit":"USD","normal":{"marketPrice":2.25},
         "reverse-holofoil":{"marketPrice":4}},"cardmarket":{"unit":"EUR","trend":3}}}
        """#.utf8)
        let guide = try Guide(json: data)
        XCTAssertEqual(guide.prices.map { $0.1.currency }, ["USD", "USD", "EUR"])
        XCTAssertEqual(MarketLinks.collectr(card.query, productID: guide.productID).path, "/explore/product/517045")
    }

    func testEbaySoldSearchAndSpecialCharacters() {
        let url = MarketLinks.ebay("Mr. Mime + Mew & Co", sold: true)
        XCTAssertTrue(url.absoluteString.contains("%2B"))
        let params = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(params?.first { $0.name == "_nkw" }?.value, "Mr. Mime + Mew & Co")
        XCTAssertEqual(params?.first { $0.name == "LH_Sold" }?.value, "1")
        XCTAssertEqual(params?.first { $0.name == "LH_Complete" }?.value, "1")
    }

    func testChartRequiresCorrectSetAndNumber() throws {
        let data = Data(#"{"status":"success","id":"10","product-name":"Charizard ex #199","console-name":"Pokemon 151","loose-price":1234}"#.utf8)
        let product = try JSONDecoder().decode(ChartProduct.self, from: data)
        XCTAssertTrue(product.matches(card))
        XCTAssertEqual(product.ungraded?.amount, Decimal(1234) / 100)
        XCTAssertFalse(product.matches(CardMatch(id: "other", name: card.name, set: "Base Set",
                                                 printed: "199/165", image: nil)))
    }
}
