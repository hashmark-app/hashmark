import XCTest
@testable import HashmarkCore

final class TokenEstimateTests: XCTestCase {

    func testEmptyString() {
        let est = TokenEstimate("")
        XCTAssertEqual(est.characters, 0)
        XCTAssertEqual(est.approximateTokens, 0)
    }

    func testEnglishProse() {
        let text = String(repeating: "Hello world. ", count: 100)
        let est = TokenEstimate(text)
        XCTAssertEqual(est.characters, text.count)
        XCTAssertGreaterThan(est.approximateTokens, 0)
        let ratio = Double(est.characters) / Double(est.approximateTokens)
        XCTAssertGreaterThan(ratio, 2.5, "English should be roughly 4 chars/token")
        XCTAssertLessThan(ratio, 5.5)
    }

    func testCJKText() {
        let text = "これはテストです。漢字を含むテキスト。"
        let est = TokenEstimate(text)
        XCTAssertEqual(est.characters, text.count)
        let ratio = Double(est.approximateTokens) / Double(est.characters)
        XCTAssertGreaterThan(ratio, 0.8, "CJK should produce more tokens per character")
    }

    func testCodeFencedBlock() {
        let text = """
        Some intro text.

        ```swift
        let x = 1
        let y = 2
        let z = x + y
        ```

        Some outro text.
        """
        let est = TokenEstimate(text)
        XCTAssertGreaterThan(est.approximateTokens, 0)
        XCTAssertGreaterThan(est.characters, 0)
    }

    func testTableContent() {
        let text = """
        | Name  | Score |
        | ----- | ----- |
        | Alice | 95    |
        | Bob   | 87    |
        """
        let est = TokenEstimate(text)
        XCTAssertGreaterThan(est.approximateTokens, 0)
    }

    func testMixedContent() {
        let text = """
        # Report

        English text with **bold** and `code`.

        ```python
        def hello():
            print("こんにちは")
        ```

        | Name | 点数 |
        | ---- | ---- |
        | 田中 | 95   |
        """
        let est = TokenEstimate(text)
        XCTAssertGreaterThan(est.characters, 0)
        XCTAssertGreaterThan(est.approximateTokens, 0)
    }

    func testNeverNegative() {
        XCTAssertGreaterThanOrEqual(TokenEstimate("").approximateTokens, 0)
        XCTAssertGreaterThanOrEqual(TokenEstimate("").characters, 0)
        XCTAssertGreaterThanOrEqual(TokenEstimate("x").approximateTokens, 0)
    }

    func testRoundingToTwoSignificantFigures() {
        XCTAssertEqual(TokenEstimate.roundToTwoSignificantFigures(0), 0)
        XCTAssertEqual(TokenEstimate.roundToTwoSignificantFigures(5), 5)
        XCTAssertEqual(TokenEstimate.roundToTwoSignificantFigures(9), 9)
        XCTAssertEqual(TokenEstimate.roundToTwoSignificantFigures(12), 12)
        XCTAssertEqual(TokenEstimate.roundToTwoSignificantFigures(99), 99)
        XCTAssertEqual(TokenEstimate.roundToTwoSignificantFigures(123), 120)
        XCTAssertEqual(TokenEstimate.roundToTwoSignificantFigures(156), 160)
        XCTAssertEqual(TokenEstimate.roundToTwoSignificantFigures(1049), 1000)
        XCTAssertEqual(TokenEstimate.roundToTwoSignificantFigures(1050), 1100)
        XCTAssertEqual(TokenEstimate.roundToTwoSignificantFigures(9999), 10000)
        XCTAssertEqual(TokenEstimate.roundToTwoSignificantFigures(12345), 12000)
        XCTAssertEqual(TokenEstimate.roundToTwoSignificantFigures(99500), 100000)
    }

    func testKoreanText() {
        let text = "안녕하세요. 이것은 한국어 테스트입니다."
        let est = TokenEstimate(text)
        XCTAssertGreaterThan(est.approximateTokens, 0)
        let ratio = Double(est.approximateTokens) / Double(est.characters)
        XCTAssertGreaterThan(ratio, 0.5, "Korean should produce more tokens per character")
    }

    func testLargeEnglishDocument() {
        let text = String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 1000)
        let est = TokenEstimate(text)
        XCTAssertEqual(est.characters, text.count)
        let tokenStr = "\(est.approximateTokens)"
        XCTAssertLessThanOrEqual(tokenStr.filter { $0 != "0" }.count, 2, "Should be rounded to 2 significant figures")
    }
}
