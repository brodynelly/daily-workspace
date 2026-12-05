import XCTest

@testable import DailyCore

final class RelatedMatchTests: XCTestCase {
    func testTermsAreDistinctLowercaseAndSkipCommonWords() {
        XCTAssertEqual(RelatedMatch.terms("Renew the passport and the Passport photo"), ["renew", "passport", "photo"])
        XCTAssertEqual(RelatedMatch.terms("do it"), [])
    }

    func testLongTasksNeedTwoSharedWordsAndRankByOverlapThenTitle() {
        let terms = RelatedMatch.terms("Draft the quarterly budget review for housing")
        let notes = [
            (path: "01-projects/housing/budget.md", text: "quarterly numbers"),
            (path: "02-areas/review.md", text: "budget review of the quarterly plan for housing"),
            (path: "00-inbox/one-word.md", text: "housing"),
        ]
        let hits = RelatedMatch.rank(notes, terms: terms, title: \.path, body: \.text)
        XCTAssertEqual(hits.map(\.value.path), ["02-areas/review.md", "01-projects/housing/budget.md"])
        XCTAssertEqual(hits.first?.shared, ["quarterly", "budget", "review", "housing"])
        XCTAssertEqual(hits.last?.inTitle, 2, "housing and budget are in the path")
    }

    func testAOneWordTaskMatchesOnThatWordAndAnEmptyTaskMatchesNothing() {
        let titles = ["Dentist appointment", "Call the plumber"]
        XCTAssertEqual(
            RelatedMatch.rank(titles, terms: RelatedMatch.terms("dentist"), title: { $0 }).map(\.value),
            ["Dentist appointment"])
        XCTAssertTrue(RelatedMatch.rank(titles, terms: [], title: { $0 }).isEmpty)
    }

    func testTheLimitKeepsTheBestFirst() {
        let titles = (0..<20).map { "budget review \($0)" }
        let hits = RelatedMatch.rank(titles, terms: ["budget", "review"], title: { $0 }, limit: 3)
        XCTAssertEqual(hits.map(\.value), ["budget review 0", "budget review 1", "budget review 2"])
    }
}
