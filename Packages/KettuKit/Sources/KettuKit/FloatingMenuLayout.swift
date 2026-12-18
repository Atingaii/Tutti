import CoreGraphics

/// Resolved vertical sizing for a floating menu card against its maximum allowed height.
public struct FloatingMenuFit: Equatable, Sendable {
  /// The final card height, never exceeding the available space.
  public let height: CGFloat
  /// Whether the content exceeds the available space and requires scrolling.
  public let scrolls: Bool

  public init(height: CGFloat, scrolls: Bool) {
    self.height = height
    self.scrolls = scrolls
  }
}

/// Pure geometric sizing and placement rules for custom floating menu overlays.
///
/// Bottom-anchored menus expand upward from a trigger button and must stop below the page's top
/// safe area (status bar and navigation bar). Top-anchored menus expand downward and must stop
/// above the bottom safe area. When content is short, menus hug their natural height without extra
/// blank space; when content overflows, the list scrolls inside the bounded card.
public enum FloatingMenuLayout {
  /// Breathing room kept below the top safe area / navigation bar for upward menus.
  public static let defaultTopMargin: CGFloat = 8
  /// Breathing room kept above the bottom safe area for downward menus.
  public static let defaultBottomMargin: CGFloat = 16
  /// Conservative top chrome inset (status bar + navigation bar) used before geometry settles.
  public static let fallbackTopInset: CGFloat = 116
  /// Default cap used on the first layout pass before container coordinates are measured.
  public static let unmeasuredFallbackHeight: CGFloat = 320
  /// Vertical padding inside `MenuCard` (6 pt top + 6 pt bottom).
  public static let defaultCardVerticalPadding: CGFloat = 12
  /// Minimum list height required to keep fixed header/footer chrome pinned outside the scroll view.
  public static let minimumPinnedListHeight: CGFloat = 88

  /// Maximum height for a floating menu growing upward from `anchorY` in global coordinates.
  ///
  /// - Parameters:
  ///   - anchorY: Global Y coordinate of the menu's bottom edge (just above its trigger button).
  ///   - containerTop: Global Y coordinate of the enclosing page's top safe-area boundary, or `nil`
  ///     if not yet measured.
  ///   - topMargin: Extra clearance kept below `containerTop`.
  ///   - fallbackTopInset: Top boundary used when `containerTop` is `nil`.
  ///   - unmeasuredFallback: Safe height returned when `anchorY` has not been measured yet (`<= 0`).
  ///   - maxCap: Optional upper bound on the card's visual height.
  public static func maxHeightAbove(
    anchorY: CGFloat,
    containerTop: CGFloat?,
    topMargin: CGFloat = defaultTopMargin,
    fallbackTopInset: CGFloat = fallbackTopInset,
    unmeasuredFallback: CGFloat = unmeasuredFallbackHeight,
    maxCap: CGFloat? = nil
  ) -> CGFloat {
    let safeFallback = max(0, unmeasuredFallback.isFinite ? unmeasuredFallback : unmeasuredFallbackHeight)
    guard anchorY.isFinite, anchorY > 0 else {
      return applyCap(safeFallback, cap: maxCap)
    }
    let resolvedTop: CGFloat
    if let containerTop, containerTop.isFinite {
      resolvedTop = max(0, containerTop)
    } else {
      resolvedTop = max(0, fallbackTopInset.isFinite ? fallbackTopInset : Self.fallbackTopInset)
    }
    let safeMargin = max(0, topMargin.isFinite ? topMargin : 0)
    let room = max(0, anchorY - (resolvedTop + safeMargin))
    return applyCap(room, cap: maxCap)
  }

  /// Maximum height for a floating menu growing downward from `topOffset` within a container.
  ///
  /// - Parameters:
  ///   - containerHeight: Height of the container hosting the overlay.
  ///   - topOffset: Distance from the container's top edge to the menu's top edge.
  ///   - bottomInset: Additional bottom safe-area inset when the container ignores safe areas.
  ///   - bottomMargin: Extra clearance kept above the container's bottom boundary.
  ///   - unmeasuredFallback: Safe height returned before `containerHeight` is measured (`<= 0`).
  ///   - maxCap: Optional upper bound on the card's visual height.
  public static func maxHeightBelow(
    containerHeight: CGFloat,
    topOffset: CGFloat,
    bottomInset: CGFloat = 0,
    bottomMargin: CGFloat = defaultBottomMargin,
    unmeasuredFallback: CGFloat = unmeasuredFallbackHeight,
    maxCap: CGFloat? = nil
  ) -> CGFloat {
    let safeFallback = max(0, unmeasuredFallback.isFinite ? unmeasuredFallback : unmeasuredFallbackHeight)
    guard containerHeight.isFinite, containerHeight > 0 else {
      return applyCap(safeFallback, cap: maxCap)
    }
    let safeTopOffset = max(0, topOffset.isFinite ? topOffset : 0)
    let safeBottomInset = max(0, bottomInset.isFinite ? bottomInset : 0)
    let safeBottomMargin = max(0, bottomMargin.isFinite ? bottomMargin : 0)
    let room = max(0, containerHeight - safeTopOffset - safeBottomInset - safeBottomMargin)
    return applyCap(room, cap: maxCap)
  }

  /// Fits a menu's natural content height within `maxHeight`: hugs content when it fits and
  /// switches to scrolling only when it overflows.
  public static func fit(contentHeight: CGFloat, maxHeight: CGFloat) -> FloatingMenuFit {
    let safeContent = contentHeight.isFinite ? max(0, contentHeight) : 0
    let safeMax = maxHeight.isFinite ? max(0, maxHeight) : 0
    if safeContent <= safeMax {
      return FloatingMenuFit(height: safeContent, scrolls: false)
    }
    return FloatingMenuFit(height: safeMax, scrolls: true)
  }

  /// Available height for the scrollable body inside a bounded menu card after subtracting card
  /// padding and any pinned header/footer chrome.
  public static func scrollRegionMaxHeight(
    cardMaxHeight: CGFloat,
    verticalPadding: CGFloat = defaultCardVerticalPadding,
    fixedHeaderHeight: CGFloat = 0,
    fixedFooterHeight: CGFloat = 0
  ) -> CGFloat {
    guard cardMaxHeight.isFinite, cardMaxHeight > 0 else { return 0 }
    let padding = verticalPadding.isFinite ? max(0, verticalPadding) : 0
    let header = fixedHeaderHeight.isFinite ? max(0, fixedHeaderHeight) : 0
    let footer = fixedFooterHeight.isFinite ? max(0, fixedFooterHeight) : 0
    return max(0, cardMaxHeight - padding - header - footer)
  }

  /// Whether there is enough vertical room to keep header/footer rows pinned while leaving a usable
  /// scrolling list between them. Under extreme vertical compression (such as landscape with the
  /// keyboard open), scrolling the entire card keeps rows readable.
  public static func keepsPinnedChrome(
    cardMaxHeight: CGFloat,
    verticalPadding: CGFloat = defaultCardVerticalPadding,
    fixedChromeHeight: CGFloat,
    minimumListHeight: CGFloat = minimumPinnedListHeight
  ) -> Bool {
    let minList = minimumListHeight.isFinite ? max(0, minimumListHeight) : minimumPinnedListHeight
    return scrollRegionMaxHeight(
      cardMaxHeight: cardMaxHeight,
      verticalPadding: verticalPadding,
      fixedHeaderHeight: fixedChromeHeight
    ) >= minList
  }

  /// Clamps a floating menu's width between `minWidth` and `maxWidth` while staying inside the
  /// container's horizontal margins, handling an unmeasured (`<= 0`) container cleanly.
  public static func clampedWidth(
    naturalWidth: CGFloat,
    minWidth: CGFloat,
    maxWidth: CGFloat,
    containerWidth: CGFloat,
    horizontalMargin: CGFloat = 12
  ) -> CGFloat {
    let safeMin = minWidth.isFinite ? max(0, minWidth) : 0
    let safeMax = maxWidth.isFinite ? max(safeMin, maxWidth) : safeMin
    let safeNatural = naturalWidth.isFinite ? max(0, naturalWidth) : 0
    let target = min(safeMax, max(safeMin, safeNatural))
    guard containerWidth.isFinite, containerWidth > 0 else { return target }
    let margin = horizontalMargin.isFinite ? max(0, horizontalMargin) : 0
    let available = max(0, containerWidth - margin * 2)
    return min(target, available)
  }

  /// Computes a menu's leading padding so it stays near its anchor button without overflowing
  /// either horizontal margin of the container.
  public static func leadingOffset(
    anchorMinX: CGFloat,
    anchorLeadInset: CGFloat,
    menuWidth: CGFloat,
    containerWidth: CGFloat,
    horizontalMargin: CGFloat = 12
  ) -> CGFloat {
    let margin = horizontalMargin.isFinite ? max(0, horizontalMargin) : 0
    guard containerWidth.isFinite, containerWidth > 0 else { return margin }
    let safeAnchorX = anchorMinX.isFinite ? anchorMinX : margin
    let safeLeadInset = anchorLeadInset.isFinite ? anchorLeadInset : 0
    let safeWidth = menuWidth.isFinite ? max(0, menuWidth) : 0
    let maxLeading = max(margin, containerWidth - margin - safeWidth)
    return max(margin, min(safeAnchorX - safeLeadInset, maxLeading))
  }

  private static func applyCap(_ value: CGFloat, cap: CGFloat?) -> CGFloat {
    guard let cap, cap.isFinite else { return value }
    return min(value, max(0, cap))
  }
}
