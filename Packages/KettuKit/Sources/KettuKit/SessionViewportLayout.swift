import Foundation

/// Horizontal edge currently hosting the system vertical bar on compact outer displays.
public enum SessionVerticalBarEdge: Equatable, Hashable, Sendable {
  case leading
  case trailing
}

/// Snapshot of a session screen's safe content width and surrounding horizontal safe-area insets.
public struct SessionViewportMeasurement: Equatable, Sendable {
  public var width: Double
  public var leadingSafeArea: Double
  public var trailingSafeArea: Double

  public static let unmeasured = SessionViewportMeasurement(width: 0, leadingSafeArea: 0, trailingSafeArea: 0)

  public init(width: Double, leadingSafeArea: Double, trailingSafeArea: Double) {
    self.width = width.isFinite ? max(0, width) : 0
    self.leadingSafeArea = leadingSafeArea.isFinite ? max(0, leadingSafeArea) : 0
    self.trailingSafeArea = trailingSafeArea.isFinite ? max(0, trailingSafeArea) : 0
  }

  /// Returns true when any measured dimension moved past `epsilon`, avoiding layout feedback churn.
  public func differsMeaningfully(from other: SessionViewportMeasurement, epsilon: Double = 0.5) -> Bool {
    let tolerance = epsilon.isFinite ? max(0, epsilon) : 0.5
    return abs(width - other.width) > tolerance
      || abs(leadingSafeArea - other.leadingSafeArea) > tolerance
      || abs(trailingSafeArea - other.trailingSafeArea) > tolerance
  }
}

/// Normalized width proposal for `PlainTextEditor` sizing so infinite or unspecified SwiftUI layout
/// probes never poison cached layout widths or delegate to unconstrained `UITextView` sizing.
public enum PlainTextWidthProposal: Equatable, Sendable {
  /// Explicit finite positive width proposed by the enclosing SwiftUI container.
  case exact(Double)
  /// Explicit zero (or negative) minimum-width probe.
  case zero
  /// Strictly finite fallback width used for `nil` or non-finite (`.infinity` / `.nan`) probes.
  case fallback(Double)
}

/// Pure geometry calculations for adapting `SessionScreen`, its toolbar title, outline scrubber,
/// floating cards, and composer sizing to compact/asymmetric outer displays (such as foldable
/// outer screens with a side vertical bar) as well as standard iPhone and iPad layouts.
public enum SessionViewportLayout {
  /// Minimum safe-area inset on one horizontal edge required to infer a side vertical bar when
  /// running a binary built with an earlier SDK that cannot query `toolbarVerticalEdge`.
  public static let asymmetricVerticalBarMinimumInset: Double = 40
  /// Minimum asymmetry between trailing and leading safe-area insets required to distinguish a
  /// single-sided vertical bar from symmetric landscape safe areas.
  public static let asymmetricVerticalBarMinimumDifference: Double = 32
  /// Default conservative title width used before container geometry settles.
  public static let fallbackTitleWidth: Double = 180
  /// Default leading inset for right-aligned user bubbles on standard iPhone/iPad widths.
  public static let standardUserBubbleLeadingInset: Double = 59
  /// Width threshold at or above which user bubbles keep their standard leading inset.
  public static let standardUserBubbleWidthThreshold: Double = 390
  /// Default fallback width for unspecified/infinite `PlainTextEditor` layout probes.
  public static let defaultPlainTextFallbackWidth: Double = 240

  /// Resolves the active vertical bar edge from the native system environment when available,
  /// falling back to strongly asymmetric horizontal safe-area insets on compact non-split displays.
  public static func resolveVerticalBarEdge(
    systemEdge: SessionVerticalBarEdge?,
    leadingSafeArea: Double,
    trailingSafeArea: Double,
    inSplitLayout: Bool
  ) -> SessionVerticalBarEdge? {
    if let systemEdge {
      return systemEdge
    }
    guard !inSplitLayout else { return nil }
    let leading = leadingSafeArea.isFinite ? max(0, leadingSafeArea) : 0
    let trailing = trailingSafeArea.isFinite ? max(0, trailingSafeArea) : 0
    if trailing >= asymmetricVerticalBarMinimumInset,
      trailing - leading >= asymmetricVerticalBarMinimumDifference
    {
      return .trailing
    }
    if leading >= asymmetricVerticalBarMinimumInset,
      leading - trailing >= asymmetricVerticalBarMinimumDifference
    {
      return .leading
    }
    return nil
  }

  /// 计算 `SessionScreen` 顶部 `.principal` 标题区域的最大可用宽度。
  ///
  /// 外部待处理计数角标现已附着于 44pt 正圆返回按钮右上角（方案 C），不再额外占用水平或竖向栏位宽度，
  /// 因此 `hasWaitingBadge` 仅保留参数签名兼容，不再扣减标题空间。
  public static func titleWidth(
    containerWidth: Double,
    hasBackButton: Bool,
    hasWaitingBadge: Bool,
    verticalBarEdge: SessionVerticalBarEdge?
  ) -> Double {
    guard containerWidth.isFinite, containerWidth > 0 else {
      return fallbackTitleWidth
    }
    let maxSafe = max(0, containerWidth - 24)
    let reserved: Double = verticalBarEdge != nil ? 40 : 150
    let minComfortable = min(120, maxSafe)
    return min(maxSafe, max(minComfortable, containerWidth - reserved))
  }

  /// Clamps a floating menu or card's preferred width inside `containerWidth` with symmetric
  /// horizontal margins so overlays never clip on narrow outer displays.
  public static func floatingCardWidth(
    preferred: Double,
    containerWidth: Double,
    horizontalMargin: Double = 16,
    minimum: Double = 180
  ) -> Double {
    let safePreferred = preferred.isFinite ? max(0, preferred) : 0
    guard containerWidth.isFinite, containerWidth > 0 else {
      return safePreferred
    }
    let safeMargin = horizontalMargin.isFinite ? max(0, horizontalMargin) : 0
    let available = max(0, containerWidth - safeMargin * 2)
    let safeMin = minimum.isFinite ? max(0, minimum) : 0
    let floorWidth = min(safeMin, available)
    return min(safePreferred, max(floorWidth, available))
  }

  /// Leading inset for the composer's mode menu card: aligns with the mode chip at `44 pt` when
  /// wide enough and smoothly tightens toward `trailingMargin` on compact outer screens so the card
  /// never overflows the trailing edge.
  public static func modeMenuLeadingPadding(
    containerWidth: Double,
    preferredLeading: Double = 44,
    trailingMargin: Double = 12,
    preferredCardWidth: Double = 330
  ) -> Double {
    let safePreferred = preferredLeading.isFinite ? max(0, preferredLeading) : 0
    let safeTrailing = trailingMargin.isFinite ? max(0, trailingMargin) : 0
    let safeCard = preferredCardWidth.isFinite ? max(0, preferredCardWidth) : 0
    guard containerWidth.isFinite, containerWidth > 0 else {
      return safePreferred
    }
    let excess = containerWidth - safeCard - safeTrailing
    if excess >= safePreferred {
      return safePreferred
    }
    return max(safeTrailing, min(safePreferred, excess))
  }

  /// Extra trailing clearance for the right-edge outline scrubber when a trailing vertical bar sits
  /// immediately beside the thread viewport.
  public static func outlineTrailingInset(verticalBarEdge: SessionVerticalBarEdge?) -> Double {
    verticalBarEdge == .trailing ? 8 : 0
  }

  /// Responsive width for the floating `OutlineList` card so it never overflows the leading edge on
  /// narrow outer displays while staying `300 pt` on standard screens.
  public static func outlineListWidth(
    containerWidth: Double,
    preferred: Double = 300,
    trailingInset: Double = 22,
    leadingMargin: Double = 16
  ) -> Double {
    let safePreferred = preferred.isFinite ? max(0, preferred) : 0
    guard containerWidth.isFinite, containerWidth > 0 else {
      return safePreferred
    }
    let safeTrailing = trailingInset.isFinite ? max(0, trailingInset) : 0
    let safeLeading = leadingMargin.isFinite ? max(0, leadingMargin) : 0
    let available = max(0, containerWidth - safeTrailing - safeLeading)
    return min(safePreferred, available)
  }

  /// Responsive width for the floating scrubber preview card beside the user's finger.
  public static func outlinePreviewCardWidth(
    containerWidth: Double,
    trailingInset: Double = 0,
    preferred: Double = 268,
    minimum: Double = 160,
    leadingMargin: Double = 12
  ) -> Double {
    let safePreferred = preferred.isFinite ? max(0, preferred) : 0
    guard containerWidth.isFinite, containerWidth > 0 else {
      return safePreferred
    }
    let safeTrailing = trailingInset.isFinite ? max(0, trailingInset) : 0
    let safeLeading = leadingMargin.isFinite ? max(0, leadingMargin) : 0
    let safeMin = minimum.isFinite ? max(0, minimum) : 0
    // Preview card right edge sits 50 pt inward from the shifted scrubber edge.
    let available = max(0, containerWidth - safeTrailing - 50 - safeLeading)
    let floorWidth = min(safeMin, available)
    return min(safePreferred, max(floorWidth, available))
  }

  /// Leading inset for right-aligned user message bubbles: keeps `59 pt` on standard widths and
  /// scales smoothly on narrower outer displays so bubbles remain comfortable to read.
  public static func userBubbleLeadingInset(containerWidth: Double) -> Double {
    guard containerWidth.isFinite, containerWidth > 0 else {
      return standardUserBubbleLeadingInset
    }
    if containerWidth >= standardUserBubbleWidthThreshold {
      return standardUserBubbleLeadingInset
    }
    return max(24, min(standardUserBubbleLeadingInset, (containerWidth * 0.14).rounded()))
  }

  /// Available horizontal width for right-aligned user bubbles and sent-attachment grids inside a
  /// conversation row after subtracting symmetric row margins and the bubble's leading inset.
  /// Returns `0` while `containerWidth` is unmeasured or non-finite.
  public static func userBubbleAvailableWidth(
    containerWidth: Double,
    horizontalInset: Double = 16
  ) -> Double {
    guard containerWidth.isFinite, containerWidth > 0 else {
      return 0
    }
    let safeInset = horizontalInset.isFinite ? max(0, horizontalInset) : 0
    let leading = userBubbleLeadingInset(containerWidth: containerWidth)
    return max(0, containerWidth - safeInset * 2 - leading)
  }

  /// Classifies a SwiftUI `ProposedViewSize.width` passed to `PlainTextView.sizeThatFits(_:uiView:context:)`.
  public static func plainTextWidth(
    proposedWidth: Double?,
    lastLayoutWidth: Double?,
    boundsWidth: Double,
    defaultWidth: Double = defaultPlainTextFallbackWidth
  ) -> PlainTextWidthProposal {
    if let proposedWidth, proposedWidth.isFinite {
      if proposedWidth > 0 {
        return .exact(proposedWidth)
      }
      return .zero
    }
    if let lastLayoutWidth, lastLayoutWidth.isFinite, lastLayoutWidth > 0 {
      return .fallback(lastLayoutWidth)
    }
    if boundsWidth.isFinite, boundsWidth > 0 {
      return .fallback(boundsWidth)
    }
    let safeDefault = defaultWidth.isFinite && defaultWidth > 0 ? defaultWidth : defaultPlainTextFallbackWidth
    return .fallback(safeDefault)
  }
}
