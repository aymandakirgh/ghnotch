@testable import gh_notch
import XCTest

final class ChunkRunsTests: XCTestCase {

    func testEachChunkBecomesARunOverTheTextItAdded() {
        var runs = ChunkRuns()
        runs.record(renderedLength: 4, at: 0)
        runs.record(renderedLength: 9, at: 0.05)
        runs.record(renderedLength: 12, at: 0.10)
        XCTAssertEqual(runs.runs.map(\.range), [0..<4, 4..<9, 9..<12])
        XCTAssertEqual(runs.length, 12)
    }

    func testBoundariesNeverMoveBackwardsWhenMarkdownShrinksTheText() {
        var runs = ChunkRuns()
        runs.record(renderedLength: 6, at: 0)
        // A closing marker made the rendered text shorter than before.
        runs.record(renderedLength: 4, at: 0.05)
        XCTAssertEqual(runs.runs.map(\.range), [0..<6, 6..<6])
        XCTAssertEqual(runs.length, 6)
    }

    func testLiveKeepsOnlyRunsInsideTheWindowAndDropsEmptyOnes() {
        var runs = ChunkRuns()
        runs.record(renderedLength: 5, at: 0)
        runs.record(renderedLength: 5, at: 0.05) // empty
        runs.record(renderedLength: 9, at: 0.10)
        let live = runs.live(at: 0.15, window: 0.12, total: 9)
        XCTAssertEqual(live.map(\.index), [2], "the first chunk is older than the window")
        XCTAssertEqual(live.first?.range, 5..<9)
        XCTAssertEqual(runs.live(at: 0.05, window: 0.12, total: 9).map(\.index), [0])
    }

    func testLiveClampsToTheCurrentTextLength() {
        var runs = ChunkRuns()
        runs.record(renderedLength: 10, at: 0)
        XCTAssertEqual(runs.live(at: 0.01, window: 0.12, total: 6).first?.range, 0..<6)
        XCTAssertTrue(runs.live(at: 0.01, window: 0.12, total: 0).isEmpty)
    }

    func testTheRunListStaysBoundedForALongAnswer() {
        var runs = ChunkRuns()
        for index in 1...500 { runs.record(renderedLength: index * 4, at: Double(index)) }
        XCTAssertEqual(runs.runs.count, ChunkRuns.maxRuns)
        XCTAssertEqual(runs.runs.last?.index, 499)
        XCTAssertEqual(runs.length, 2000)
    }
}

final class AIAnswerTextTests: XCTestCase {

    func testInlineMarkdownIsInterpretedAndMarkersDisappear() {
        let text = AIAnswerText.plain(AIAnswerText.render("**bold** and *soft* and `code`"))
        XCTAssertEqual(text, "bold and soft and code")
    }

    func testCodeSpansAreMarkedAsCode() {
        let rendered = AIAnswerText.render("run `ls` now")
        let code = rendered.runs.filter { $0.inlinePresentationIntent?.contains(.code) == true }
        XCTAssertEqual(code.map { String(rendered[$0.range].characters) }, ["ls"])
    }

    func testNewlinesAreKept() {
        XCTAssertEqual(AIAnswerText.plain(AIAnswerText.render("one\n\ntwo")), "one\n\ntwo")
    }

    func testAnUnclosedMarkerStaysLiteralUntilItsPartnerArrives() {
        XCTAssertEqual(AIAnswerText.plain(AIAnswerText.render("**half")), "**half")
        XCTAssertEqual(AIAnswerText.plain(AIAnswerText.render("**half**")), "half")
    }

    func testFirstLineSkipsBlankLinesAndMarkdown() {
        XCTAssertEqual(AIAnswerText.firstLine(of: "\n  **Title.**\nbody"), "Title.")
        XCTAssertEqual(AIAnswerText.firstLine(of: ""), "")
        XCTAssertEqual(AIAnswerText.firstLine(of: String(repeating: "a", count: 300)).count, 140)
    }

    func testMaskingKeepsTheTextAndOnlyColoursTheRequestedRange() {
        let source = AIAnswerText.render("abcdef")
        let masked = AIAnswerText.masked(source, visible: [2..<4], color: .white)
        XCTAssertEqual(AIAnswerText.plain(masked), "abcdef")
        let colours = masked.runs.map { String(masked[$0.range].characters) }
        XCTAssertEqual(colours, ["ab", "cd", "ef"])
        let hidden = AIAnswerText.hiding(source, hidden: [2..<4], color: .white)
        XCTAssertEqual(hidden.runs.map { String(hidden[$0.range].characters) }, ["ab", "cd", "ef"])
    }

    func testMaskingIgnoresRangesPastTheEnd() {
        let masked = AIAnswerText.masked(AIAnswerText.render("abc"), visible: [2..<9], color: .white)
        XCTAssertEqual(AIAnswerText.plain(masked), "abc")
    }
}
