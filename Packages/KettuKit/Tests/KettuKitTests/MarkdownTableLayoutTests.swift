import Foundation
import Testing

@testable import KettuKit

@Suite("Markdown table column alignment, width allocation, and scroll edges")
struct MarkdownTableLayoutTests {
  @Test("Parses GFM table column alignment separator cells and rows")
  func parsesSeparatorAlignments() {
    #expect(MarkdownTableColumnAlignment.parseSeparatorCell("---") == .leading)
    #expect(MarkdownTableColumnAlignment.parseSeparatorCell(":---") == .leading)
    #expect(MarkdownTableColumnAlignment.parseSeparatorCell(":---:") == .center)
    #expect(MarkdownTableColumnAlignment.parseSeparatorCell("---:") == .trailing)
    #expect(MarkdownTableColumnAlignment.parseSeparatorCell("  :-----:  ") == .center)
    #expect(MarkdownTableColumnAlignment.parseSeparatorCell("") == nil)
    #expect(MarkdownTableColumnAlignment.parseSeparatorCell("::") == nil)
    #expect(MarkdownTableColumnAlignment.parseSeparatorCell("abc") == nil)

    let parsed = MarkdownTableColumnAlignment.parseSeparatorRow("| :--- | :---: | ---: | --- |")
    #expect(parsed == [.leading, .center, .trailing, .leading])
    #expect(parsed?.map(\.markdownSeparator) == ["---", ":---:", "---:", "---"])

    let withoutOuterPipes = MarkdownTableColumnAlignment.parseSeparatorRow("--- | :---: | ---:")
    #expect(withoutOuterPipes == [.leading, .center, .trailing])
    #expect(MarkdownTableColumnAlignment.parseSeparatorRow("| header | text |") == nil)
  }

  @Test("Extracts left/center/right column alignments from Foundation Markdown PresentationIntent")
  func convertsFoundationTableAlignments() throws {
    let markdown = """
      | Left | Center | Right | Default |
      | :--- | :---: | ---: | --- |
      | a | b | 42 | d |
      """
    let parsed = try AttributedString(
      markdown: markdown,
      options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .full)
    )
    var extracted: [MarkdownTableColumnAlignment] = []
    for (intent, _) in parsed.runs[\.presentationIntent] {
      for component in intent?.components ?? [] {
        if case .table(let columns) = component.kind {
          extracted = columns.map { MarkdownTableColumnAlignment($0.alignment) }
          break
        }
      }
      if !extracted.isEmpty { break }
    }
    #expect(extracted == [.leading, .center, .trailing, .leading])
    #expect(
      MarkdownTableColumnAlignment.normalized([.center], columnCount: 3) == [.center, .leading, .leading]
    )
  }

  @Test("Keeps narrow tables compact within natural widths and minimum column floor")
  func allocatesCompactTableWidths() {
    let widths = MarkdownTableLayout.columnWidths(
      naturalWidths: [20, 92, 64],
      availableWidth: 358,
      columnSpacing: 16
    )
    #expect(widths == [44, 92, 64])
  }

  @Test("Gently shrinks wide columns so a slightly overflowing table fits mobile viewport cleanly")
  func shrinksModeratelyWideColumnsToFit() {
    let widths = MarkdownTableLayout.columnWidths(
      naturalWidths: [100, 260],
      availableWidth: 358,
      columnSpacing: 16
    )
    // Budget = 358 - 16 = 342. Clamped natural widths = [100, 243] -> sum 343 (1pt over budget).
    // Col 0 stays 100, Col 1 shrinks 1pt to 242 so the table fits without pointless horizontal scroll.
    #expect(widths == [100, 242])
    #expect(widths.reduce(0, +) + 16 <= 358)
  }

  @Test("Preserves readable mobile column widths and caps prose columns on wide multi-column tables")
  func capsProseColumnOnWideReleaseTable() {
    // Reproduces the 3-column release notes table from KettuAI/ios#53 on a ~358pt phone width.
    let widths = MarkdownTableLayout.columnWidths(
      naturalWidths: [165, 155, 920],
      availableWidth: 358,
      columnSpacing: 16
    )
    // Max column cap on 358pt = floor(358 * 0.68) = 243pt.
    // Total floor (116 * 3 = 348) exceeds budget (358 - 32 = 326), so columns stay readable and scroll horizontally.
    #expect(widths == [165, 155, 243])
  }

  @Test("Handles single-column, empty, NaN, and unknown-container edge cases safely")
  func handlesEdgeCasesSafely() {
    #expect(MarkdownTableLayout.columnWidths(naturalWidths: [], availableWidth: 358).isEmpty)

    let single = MarkdownTableLayout.columnWidths(naturalWidths: [500], availableWidth: 358)
    #expect(single == [358])

    let sanitized = MarkdownTableLayout.columnWidths(
      naturalWidths: [.nan, -12, .infinity, 80],
      availableWidth: nil
    )
    #expect(sanitized == [44, 44, 44, 80])

    let tablet = MarkdownTableLayout.columnWidths(
      naturalWidths: [120, 600],
      availableWidth: 640,
      columnSpacing: 16
    )
    // On tablet, max cap is 280pt; [120, 280] fits easily inside 640pt.
    #expect(tablet == [120, 280])
  }

  @Test("Resolves horizontal scroll edge fade states accurately")
  func resolvesScrollEdgeFades() {
    // Fits without overflow -> neither edge fades.
    #expect(
      MarkdownTableScrollEdgeState.resolve(offsetX: 0, contentWidth: 320, containerWidth: 358)
        == MarkdownTableScrollEdgeState(canScrollLeft: false, canScrollRight: false)
    )

    // Wide table at start -> fade right only.
    let atStart = MarkdownTableScrollEdgeState.resolve(offsetX: 0, contentWidth: 600, containerWidth: 358)
    #expect(atStart == MarkdownTableScrollEdgeState(canScrollLeft: false, canScrollRight: true))
    #expect(atStart.isScrollable)

    // Wide table scrolled midway -> fade both edges.
    let midway = MarkdownTableScrollEdgeState.resolve(offsetX: 120, contentWidth: 600, containerWidth: 358)
    #expect(midway == MarkdownTableScrollEdgeState(canScrollLeft: true, canScrollRight: true))

    // Wide table scrolled to trailing end -> fade left only.
    let atEnd = MarkdownTableScrollEdgeState.resolve(offsetX: 242, contentWidth: 600, containerWidth: 358)
    #expect(atEnd == MarkdownTableScrollEdgeState(canScrollLeft: true, canScrollRight: false))
  }
}
