import CoreGraphics
import Foundation
import Testing

@testable import KettuKit

@Suite("SentAttachments multi-row grid layout, 2-row folding, and width isolation")
struct SentAttachmentsLayoutTests {
  @Test("Computes user bubble available width from viewport width and horizontal margins")
  func computesUserBubbleAvailableWidth() {
    // Standard 393 pt iPhone: 393 - 32 (row margins) - 59 (leading inset) = 302 pt -> 3 columns.
    #expect(SessionViewportLayout.userBubbleAvailableWidth(containerWidth: 393, horizontalInset: 16) == 302)
    // Large 430 pt iPhone: 430 - 32 - 59 = 339 pt -> 4 columns.
    #expect(SessionViewportLayout.userBubbleAvailableWidth(containerWidth: 430, horizontalInset: 16) == 339)
    // Compact 375 pt iPhone: leading inset = round(375 * 0.14) = 53 -> 375 - 32 - 53 = 290 pt -> 3 columns.
    #expect(SessionViewportLayout.userBubbleAvailableWidth(containerWidth: 375, horizontalInset: 16) == 290)
    // Narrow 280 pt outer screen: leading inset = round(280 * 0.14) = 39 -> 280 - 32 - 39 = 209 pt -> 2 columns.
    #expect(SessionViewportLayout.userBubbleAvailableWidth(containerWidth: 280, horizontalInset: 16) == 209)
    // Wide 1024 pt iPad (centered 740 pt column -> inset 142): 1024 - 284 - 59 = 681 pt -> 8 columns.
    #expect(SessionViewportLayout.userBubbleAvailableWidth(containerWidth: 1024, horizontalInset: 142) == 681)
    // Unmeasured or degenerate widths return 0.
    #expect(SessionViewportLayout.userBubbleAvailableWidth(containerWidth: 0) == 0)
    #expect(SessionViewportLayout.userBubbleAvailableWidth(containerWidth: -120) == 0)
    #expect(SessionViewportLayout.userBubbleAvailableWidth(containerWidth: .nan) == 0)
    #expect(SessionViewportLayout.userBubbleAvailableWidth(containerWidth: .infinity) == 0)
  }

  @Test("Resolves columns per row across phone, foldable, tablet, boundary, and unmeasured widths")
  func resolvesColumnsPerRow() {
    // 72 pt tiles + 6 pt gaps: 1=72, 2=150, 3=228, 4=306, 5=384, 8=618.
    #expect(SentAttachmentsLayout.columns(forAvailableWidth: 50) == 1)
    #expect(SentAttachmentsLayout.columns(forAvailableWidth: 72) == 1)
    #expect(SentAttachmentsLayout.columns(forAvailableWidth: 149) == 1)
    #expect(SentAttachmentsLayout.columns(forAvailableWidth: 150) == 2)
    #expect(SentAttachmentsLayout.columns(forAvailableWidth: 209) == 2)
    #expect(SentAttachmentsLayout.columns(forAvailableWidth: 227) == 2)
    #expect(SentAttachmentsLayout.columns(forAvailableWidth: 228) == 3)
    #expect(SentAttachmentsLayout.columns(forAvailableWidth: 302) == 3)
    #expect(SentAttachmentsLayout.columns(forAvailableWidth: 305.995) == 4)
    #expect(SentAttachmentsLayout.columns(forAvailableWidth: 306) == 4)
    #expect(SentAttachmentsLayout.columns(forAvailableWidth: 339) == 4)
    #expect(SentAttachmentsLayout.columns(forAvailableWidth: 681) == 8)

    // Unmeasured or non-finite widths fall back cleanly to 3 columns.
    #expect(SentAttachmentsLayout.columns(forAvailableWidth: nil) == SentAttachmentsLayout.defaultColumns)
    #expect(SentAttachmentsLayout.columns(forAvailableWidth: 0) == SentAttachmentsLayout.defaultColumns)
    #expect(SentAttachmentsLayout.columns(forAvailableWidth: -20) == SentAttachmentsLayout.defaultColumns)
    #expect(SentAttachmentsLayout.columns(forAvailableWidth: .nan) == SentAttachmentsLayout.defaultColumns)
    #expect(SentAttachmentsLayout.columns(forAvailableWidth: .infinity) == SentAttachmentsLayout.defaultColumns)
    // Huge finite widths stay bounded and never overflow Int.
    #expect(SentAttachmentsLayout.columns(forAvailableWidth: .greatestFiniteMagnitude) == 10_000)
  }

  @Test("Keeps 1-6 attachments unfolded on a 3-column phone and folds 7+ at row 2 trailing slot")
  func foldsOverflowBeyondTwoRowsOnStandardPhone() {
    let width: Double = 302  // 393 pt iPhone -> 3 columns, 2-row capacity = 6.

    #expect(
      SentAttachmentsLayout.plan(totalCount: 0, availableWidth: width, expanded: false)
        == SentAttachmentsPlan(columns: 3, visibleCount: 0, overflowCount: 0, rowCount: 0)
    )
    // 1-3 attachments stay on a single right-aligned row.
    for count in 1...3 {
      let plan = SentAttachmentsLayout.plan(totalCount: count, availableWidth: width, expanded: false)
      #expect(plan == SentAttachmentsPlan(columns: 3, visibleCount: count, overflowCount: 0, rowCount: 1))
    }
    // 4-6 attachments wrap onto 2 rows without a +N tile.
    for count in 4...6 {
      let plan = SentAttachmentsLayout.plan(totalCount: count, availableWidth: width, expanded: false)
      #expect(plan == SentAttachmentsPlan(columns: 3, visibleCount: count, overflowCount: 0, rowCount: 2))
    }
    // 7, 8, 12, and 17 attachments fold at 5 visible tiles + 1 trailing +N tile (= 2 full rows).
    for count in [7, 8, 12, 17] {
      let collapsed = SentAttachmentsLayout.plan(totalCount: count, availableWidth: width, expanded: false)
      #expect(collapsed.columns == 3)
      #expect(collapsed.visibleCount == 5)
      #expect(collapsed.overflowCount == count - 5)
      #expect(collapsed.slotCount == 6)
      #expect(collapsed.rowCount == 2)

      let expanded = SentAttachmentsLayout.plan(totalCount: count, availableWidth: width, expanded: true)
      #expect(expanded.columns == 3)
      #expect(expanded.visibleCount == count)
      #expect(expanded.overflowCount == 0)
      #expect(expanded.rowCount == (count + 2) / 3)
    }
  }

  @Test("Adapts 2-row folding capacity on 4-column large phones and 1-2 column narrow screens")
  func adaptsFoldingAcrossScreenWidths() {
    // 430 pt Pro Max -> 339 pt available -> 4 columns, capacity = 8.
    let eightOnProMax = SentAttachmentsLayout.plan(totalCount: 8, availableWidth: 339, expanded: false)
    #expect(eightOnProMax == SentAttachmentsPlan(columns: 4, visibleCount: 8, overflowCount: 0, rowCount: 2))

    let nineOnProMax = SentAttachmentsLayout.plan(totalCount: 9, availableWidth: 339, expanded: false)
    #expect(nineOnProMax == SentAttachmentsPlan(columns: 4, visibleCount: 7, overflowCount: 2, rowCount: 2))

    // 280 pt narrow outer screen -> 209 pt available -> 2 columns, capacity = 4.
    let fiveOnNarrow = SentAttachmentsLayout.plan(totalCount: 5, availableWidth: 209, expanded: false)
    #expect(fiveOnNarrow == SentAttachmentsPlan(columns: 2, visibleCount: 3, overflowCount: 2, rowCount: 2))

    // Ultra-narrow 100 pt container -> 1 column, capacity = 2.
    let threeOnTiny = SentAttachmentsLayout.plan(totalCount: 3, availableWidth: 100, expanded: false)
    #expect(threeOnTiny == SentAttachmentsPlan(columns: 1, visibleCount: 1, overflowCount: 2, rowCount: 2))
  }

  @Test("Trailing-aligned wrapped rows stay strictly within maxWidth and flush right even for 17 tiles")
  func laysOutTrailingRowsWithoutOverflow() {
    let tile = CGSize(width: 72, height: 72)

    // 5 tiles inside 302 pt: row 1 has [0, 1, 2] (228 pt), row 2 has [3, 4] (150 pt) flush right.
    let five = SentAttachmentsLayout.trailingRowFrames(
      itemSizes: Array(repeating: tile, count: 5),
      maxWidth: 302
    )
    #expect(five.size == CGSize(width: 228, height: 150))
    #expect(five.size.width <= 302)
    #expect(five.frames[0] == CGRect(x: 0, y: 0, width: 72, height: 72))
    #expect(five.frames[1] == CGRect(x: 78, y: 0, width: 72, height: 72))
    #expect(five.frames[2] == CGRect(x: 156, y: 0, width: 72, height: 72))
    #expect(five.frames[3] == CGRect(x: 78, y: 78, width: 72, height: 72))
    #expect(five.frames[4] == CGRect(x: 156, y: 78, width: 72, height: 72))

    // 17 expanded tiles (issue #303 repro) inside 302 pt: 6 rows, width stays 228 pt <= 302 pt.
    let seventeen = SentAttachmentsLayout.trailingRowFrames(
      itemSizes: Array(repeating: tile, count: 17),
      maxWidth: 302
    )
    #expect(seventeen.size == CGSize(width: 228, height: 6 * 72 + 5 * 6))
    #expect(seventeen.size.width <= 302)
    for frame in seventeen.frames {
      #expect(frame.minX >= 0)
      #expect(frame.maxX <= 302)
    }
    // Last row (indices 15, 16) is right-aligned under the trailing two columns.
    #expect(seventeen.frames[15].minX == 78)
    #expect(seventeen.frames[16].maxX == seventeen.size.width)

    // Pathological narrow width smaller than a single tile still never overflows maxWidth.
    let clipped = SentAttachmentsLayout.trailingRowFrames(
      itemSizes: [tile, tile],
      maxWidth: 50
    )
    #expect(clipped.size.width <= 50)
    #expect(clipped.frames.allSatisfy { $0.minX >= 0 && $0.maxX <= 50 })

    // Zero-width probe returns width 0 so SwiftUI never treats the grid as a wide minimum-size row.
    let zeroProbe = SentAttachmentsLayout.trailingRowFrames(
      itemSizes: Array(repeating: tile, count: 8),
      maxWidth: 0
    )
    #expect(zeroProbe.size.width == 0)
  }
}
