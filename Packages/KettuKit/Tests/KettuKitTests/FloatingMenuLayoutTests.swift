import CoreGraphics
import Testing

@testable import KettuKit

@Suite("FloatingMenuLayout sheet vs floating-card sizing rules")
struct FloatingMenuLayoutTests {
  @Test("Sheet mode leaves secondary level height unconstrained so medium-to-large detent drags expand the list")
  func sheetModeDoesNotPinSecondaryLevelHeight() {
    #expect(
      FloatingMenuLayout.secondaryLevelHeight(
        fillsContainer: true,
        mainHeight: 410,
        maxHeight: 640
      ) == nil
    )
    #expect(
      FloatingMenuLayout.secondaryLevelHeight(
        fillsContainer: true,
        mainHeight: 0,
        maxHeight: 320
      ) == nil
    )
    #expect(
      FloatingMenuLayout.secondaryLevelHeight(
        fillsContainer: true,
        mainHeight: .nan,
        maxHeight: .infinity
      ) == nil
    )
  }

  @Test("Floating card mode anchors secondary level to mainHeight with minimum floor and maxHeight clamp")
  func floatingCardSecondaryLevelHeightClampsCleanly() {
    // Short main level respects the 360 pt floor so the card stays usable for searching models.
    #expect(
      FloatingMenuLayout.secondaryLevelHeight(
        fillsContainer: false,
        mainHeight: 240,
        maxHeight: 640
      ) == 360
    )
    // Medium main level matches mainHeight so pushing to More models does not jump.
    #expect(
      FloatingMenuLayout.secondaryLevelHeight(
        fillsContainer: false,
        mainHeight: 472,
        maxHeight: 640
      ) == 472
    )
    // Tall main level or compressed room (e.g. keyboard open) clamps to maxHeight.
    #expect(
      FloatingMenuLayout.secondaryLevelHeight(
        fillsContainer: false,
        mainHeight: 540,
        maxHeight: 300
      ) == 300
    )
    // Custom minimumHeight is honored and non-finite/negative values degrade safely to 0.
    #expect(
      FloatingMenuLayout.secondaryLevelHeight(
        fillsContainer: false,
        mainHeight: 200,
        maxHeight: 500,
        minimumHeight: 280
      ) == 280
    )
    #expect(
      FloatingMenuLayout.secondaryLevelHeight(
        fillsContainer: false,
        mainHeight: -50,
        maxHeight: 500
      ) == 360
    )
    #expect(
      FloatingMenuLayout.secondaryLevelHeight(
        fillsContainer: false,
        mainHeight: .nan,
        maxHeight: .nan
      ) == 0
    )
    #expect(
      FloatingMenuLayout.secondaryLevelHeight(
        fillsContainer: false,
        mainHeight: 420,
        maxHeight: -10
      ) == 0
    )
  }

  @Test("Sheet mode lifts levelMaxHeight cap while floating cards preserve their vertical cap")
  func levelMaxHeightRespectsPresentationContainer() {
    #expect(FloatingMenuLayout.levelMaxHeight(fillsContainer: true, maxHeight: 640) == nil)
    #expect(FloatingMenuLayout.levelMaxHeight(fillsContainer: true, maxHeight: 300) == nil)
    #expect(FloatingMenuLayout.levelMaxHeight(fillsContainer: false, maxHeight: 640) == 640)
    #expect(FloatingMenuLayout.levelMaxHeight(fillsContainer: false, maxHeight: 520) == 520)
    #expect(FloatingMenuLayout.levelMaxHeight(fillsContainer: false, maxHeight: -20) == 0)
    #expect(FloatingMenuLayout.levelMaxHeight(fillsContainer: false, maxHeight: .nan) == 0)
    #expect(FloatingMenuLayout.levelMaxHeight(fillsContainer: false, maxHeight: .infinity) == 0)
  }

  @Test("Scroll region height grows linearly with sheet detent expansion")
  func scrollRegionGrowsWithDetentHeight() {
    let mediumScroll = FloatingMenuLayout.scrollRegionMaxHeight(
      cardMaxHeight: 420,
      verticalPadding: 18,
      fixedHeaderHeight: 82,
      fixedFooterHeight: 34
    )
    let largeScroll = FloatingMenuLayout.scrollRegionMaxHeight(
      cardMaxHeight: 780,
      verticalPadding: 18,
      fixedHeaderHeight: 82,
      fixedFooterHeight: 34
    )
    #expect(mediumScroll == 286)
    #expect(largeScroll == 646)
    #expect(largeScroll - mediumScroll == 360)
  }

  @Test("A row's value stays whole while its long title is cut short")
  func rowKeepsItsValue() {
    // Both fit: neither changes.
    #expect(FloatingMenuLayout.rowWidths(title: 90, value: 60, room: 150) == (90, 60))
    #expect(FloatingMenuLayout.rowWidths(title: 90, value: 60, room: 400) == (90, 60))
    // A long title gives way to a time.
    #expect(FloatingMenuLayout.rowWidths(title: 900, value: 60, room: 270) == (210, 60))
    // Without a value the title has all the room.
    #expect(FloatingMenuLayout.rowWidths(title: 900, value: 0, room: 270) == (270, 0))
    // A long value leaves the title a third, or all it needs when that is less.
    #expect(FloatingMenuLayout.rowWidths(title: 900, value: 900, room: 270) == (90, 180))
    #expect(FloatingMenuLayout.rowWidths(title: 40, value: 900, room: 270) == (40, 230))
    #expect(FloatingMenuLayout.rowWidths(title: 900, value: 60, room: -5) == (0, 0))
  }

  @Test("A card as wide as the margins allow stays inside them from either end")
  func wideCardStaysInside() {
    func leading(_ x: CGFloat, _ width: CGFloat) -> CGFloat {
      FloatingMenuLayout.leadingOffset(
        anchorMinX: x, anchorLeadInset: 0, menuWidth: width, containerWidth: 390, horizontalMargin: 10)
    }
    // From a button at the right, at the left, and in the middle.
    #expect(leading(380 - 370, 370) == 10)
    #expect(leading(8, 370) == 10)
    #expect(leading(230 - 370, 370) == 10)
    // A narrow card stays at its button.
    #expect(leading(380 - 236, 236) == 144)
    #expect(leading(100, 236) == 100)
  }
}
