//
//  PokeLookupTests.swift
//  PokeLookupTests
//
//  Created by luke wang on 13/2/2026.
//

import XCTest
@testable import PokeLookup

final class PokeLookupTests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    func testExample() throws {
        // This is an example of a functional test case.
        // Use XCTAssert and related functions to verify your tests produce the correct results.
        // Any test you write for XCTest can be annotated as throws and async.
        // Mark your test throws to produce an unexpected failure when your test encounters an uncaught error.
        // Mark your test async to allow awaiting for asynchronous code to complete. Check the results with assertions afterwards.
    }

    func testPerformanceExample() throws {
        // This is an example of a performance test case.
        self.measure {
            // Put the code you want to measure the time of here.
        }
    }

    func testSavedScanCodableRoundTrip() throws {
        let id = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let scan = SavedScan(
            id: id,
            createdAt: Date(timeIntervalSince1970: 0),
            imageFilename: "scan.jpg",
            name: "Pikachu",
            setNumber: "MEG 018/192"
        )
        let data = try JSONEncoder().encode([scan])
        let decoded = try JSONDecoder().decode([SavedScan].self, from: data)
        XCTAssertEqual(decoded.first?.id, id)
        XCTAssertEqual(decoded.first?.imageFilename, "scan.jpg")
        XCTAssertEqual(decoded.first?.name, "Pikachu")
        XCTAssertEqual(decoded.first?.setNumber, "MEG 018/192")
    }

}
