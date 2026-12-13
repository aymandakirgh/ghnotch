import Foundation
import SwiftUI

/// One streamed chunk, located in the rendered (markdown already interpreted) text by
/// character offsets, with the time it arrived.
struct ChunkRun: Equatable, Identifiable {
    let index: Int
    let range: Range<Int>
    let arrival: TimeInterval

    var id: Int { index }
}

/// Segments a growing answer into the runs its chunks added, so the view animates one
/// layer per recent chunk instead of one view per character.
///
/// Boundaries are measured on the rendered text: markdown markers vanish when it is
/// interpreted, so raw offsets would drift. A boundary never moves backwards.
struct ChunkRuns: Equatable {
    /// Older runs are of no use (they faded long ago), so the list stays small.
    static let maxRuns = 64

    private(set) var runs: [ChunkRun] = []
    private(set) var length = 0
    private var nextIndex = 0

    /// Record a chunk whose arrival brought the rendered text to `renderedLength`.
    mutating func record(renderedLength: Int, at time: TimeInterval) {
        let end = max(renderedLength, length)
        runs.append(ChunkRun(index: nextIndex, range: length..<end, arrival: time))
        nextIndex += 1
        length = end
        if runs.count > Self.maxRuns { runs.removeFirst(runs.count - Self.maxRuns) }
    }

    /// Runs that arrived less than `window` seconds before `now`, clamped to a text of
    /// `total` characters, without the ones that ended up empty.
    func live(at now: TimeInterval, window: TimeInterval, total: Int) -> [ChunkRun] {
        runs.compactMap { run in
            // A run that arrives after `now` is not visible yet, so it is not fading in either.
            let age = now - run.arrival
            guard age >= 0, age < window else { return nil }
            let lower = min(run.range.lowerBound, total)
            let upper = min(run.range.upperBound, total)
            guard upper > lower else { return nil }
            return ChunkRun(index: run.index, range: lower..<upper, arrival: run.arrival)
        }
    }
}

/// Inline markdown for the answer, and the plain text derived from it.
enum AIAnswerText {

    static let fontSize: CGFloat = 12
    static let font = Font.system(size: fontSize)
    static let codeFont = Font.system(size: fontSize, design: .monospaced)

    /// Inline markdown only (bold, italic, code, links); line breaks are kept as typed.
    /// Code spans get the monospaced font explicitly. A half-streamed marker such as an
    /// unclosed `**` stays literal until its partner arrives.
    static func render(_ markdown: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        guard var text = try? AttributedString(markdown: markdown, options: options) else {
            return AttributedString(markdown)
        }
        let codeRanges = text.runs.compactMap { run in
            run.inlinePresentationIntent?.contains(.code) == true ? run.range : nil
        }
        for range in codeRanges { text[range].font = codeFont }
        return text
    }

    static func plain(_ text: AttributedString) -> String {
        String(text.characters)
    }

    /// The first non-empty line of the answer without its markdown markers, capped.
    static func firstLine(of markdown: String, limit: Int = 140) -> String {
        let plain = plain(render(markdown))
        let line = plain.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        return line.count > limit ? String(line.prefix(limit)) : line
    }

    /// Everything but `visible` is drawn clear; the layout stays identical, so layers
    /// built from the same text line up glyph for glyph.
    static func masked(_ text: AttributedString, visible: [Range<Int>], color: Color) -> AttributedString {
        var out = text
        out.foregroundColor = .clear
        let characters = text.characters
        for range in visible {
            guard range.upperBound <= characters.count, !range.isEmpty else { continue }
            let start = characters.index(characters.startIndex, offsetBy: range.lowerBound)
            let end = characters.index(start, offsetBy: range.count)
            out[start..<end].foregroundColor = color
        }
        return out
    }

    /// The text with `hidden` ranges drawn clear (they are drawn by their own layers).
    static func hiding(_ text: AttributedString, hidden: [Range<Int>], color: Color) -> AttributedString {
        var out = text
        out.foregroundColor = color
        let characters = text.characters
        for range in hidden {
            guard range.upperBound <= characters.count, !range.isEmpty else { continue }
            let start = characters.index(characters.startIndex, offsetBy: range.lowerBound)
            let end = characters.index(start, offsetBy: range.count)
            out[start..<end].foregroundColor = .clear
        }
        return out
    }
}
