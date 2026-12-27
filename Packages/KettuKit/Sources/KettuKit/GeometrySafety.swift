import CoreGraphics
import Foundation

/// Pure finite-geometry and conversion helpers for SwiftUI layout passes, geometry observers,
/// dynamic sheet detents, and compact/regular split-layout transitions.
///
/// Swift's `min`/`max` propagate `NaN`, and `Int(Double)` traps with `EXC_BREAKPOINT` on
/// non-finite or out-of-range values (such as `CGRect.null.minY == .infinity` emitted while a
/// view detaches or transitions between compact and regular layouts). Every helper here rejects
/// or clamps degenerate geometry so layout updates remain total and crash-free.
public enum GeometrySafety {
  /// Default point threshold for ignoring sub-pixel layout jitter in geometry observers.
  public static let defaultEpsilon: CGFloat = 0.5

  /// Vertical bounds for a bottom-anchored composer overlay card layer.
  public struct OverlayVerticalBounds: Equatable, Sendable {
    public let above: CGFloat
    public let bottom: CGFloat
    public let totalHeight: CGFloat
    public let anchorY: CGFloat

    public init(above: CGFloat, bottom: CGFloat, totalHeight: CGFloat, anchorY: CGFloat) {
      self.above = above
      self.bottom = bottom
      self.totalHeight = totalHeight
      self.anchorY = anchorY
    }
  }

  /// Returns `value` if finite, otherwise `fallback` (or `0` if `fallback` is also non-finite).
  public static func finite(_ value: Double, fallback: Double = 0) -> Double {
    if value.isFinite { return value }
    return fallback.isFinite ? fallback : 0
  }

  /// Returns `value` if finite, otherwise `fallback` (or `0` if `fallback` is also non-finite).
  public static func finite(_ value: CGFloat, fallback: CGFloat = 0) -> CGFloat {
    if value.isFinite { return value }
    return fallback.isFinite ? fallback : 0
  }

  /// Returns a finite non-negative number, clamping negative finite values to `0` and replacing
  /// non-finite values with a sanitized `fallback`.
  public static func nonNegativeFinite(_ value: Double, fallback: Double = 0) -> Double {
    if value.isFinite { return Swift.max(0, value) }
    return fallback.isFinite ? Swift.max(0, fallback) : 0
  }

  /// Returns a finite non-negative number, clamping negative finite values to `0` and replacing
  /// non-finite values with a sanitized `fallback`.
  public static func nonNegativeFinite(_ value: CGFloat, fallback: CGFloat = 0) -> CGFloat {
    if value.isFinite { return Swift.max(0, value) }
    return fallback.isFinite ? Swift.max(0, fallback) : 0
  }

  /// Clamps `value` into `[lower, upper]` safely even when `value` is `NaN` or infinite.
  public static func clamped(_ value: Double, min lower: Double, max upper: Double) -> Double {
    let safeLower = finite(lower)
    let safeUpper = Swift.max(safeLower, finite(upper, fallback: safeLower))
    guard !value.isNaN else { return safeLower }
    if value == .infinity { return safeUpper }
    if value == -.infinity { return safeLower }
    return Swift.min(safeUpper, Swift.max(safeLower, value))
  }

  /// Clamps `value` into `[lower, upper]` safely even when `value` is `NaN` or infinite.
  public static func clamped(_ value: CGFloat, min lower: CGFloat, max upper: CGFloat) -> CGFloat {
    CGFloat(clamped(Double(value), min: Double(lower), max: Double(upper)))
  }

  /// Normalizes a SwiftUI `ProposedViewSize` width into a finite non-negative value, or `nil`
  /// when unspecified or non-finite (`.infinity` / `.nan`).
  public static func proposalWidth(_ proposed: CGFloat?) -> CGFloat? {
    guard let proposed, proposed.isFinite else { return nil }
    return Swift.max(0, proposed)
  }

  /// Clamps an optional SwiftUI proposed dimension against a finite non-negative upper cap.
  /// Unspecified or non-finite proposals fall back to `cap`.
  public static func cappedDimension(_ proposed: CGFloat?, max cap: CGFloat) -> CGFloat {
    let safeCap = nonNegativeFinite(cap)
    guard let proposed, proposed.isFinite else { return safeCap }
    return Swift.min(Swift.max(0, proposed), safeCap)
  }

  /// Quantizes a finite coordinate onto a grid of `step` points, returning `nil` for non-finite
  /// coordinates (such as `CGRect.null.minY == .infinity`) or extreme out-of-range magnitudes.
  public static func quantizedBucket(_ value: Double, step: Double) -> Int? {
    guard value.isFinite, step.isFinite, step > 0 else { return nil }
    let scaled = (value / step).rounded()
    let maxSafeMagnitude = 1e15
    guard scaled.isFinite, abs(scaled) <= maxSafeMagnitude else { return nil }
    return Int(scaled)
  }

  /// Quantizes a finite coordinate onto a grid of `step` points, returning `nil` for non-finite
  /// coordinates or extreme out-of-range magnitudes.
  public static func quantizedBucket(_ value: CGFloat, step: CGFloat) -> Int? {
    quantizedBucket(Double(value), step: Double(step))
  }

  /// Safely converts a floating-point value to an `Int` within `range` without ever trapping on
  /// `NaN`, infinity, or integer overflow.
  public static func safeInt(
    _ value: Double,
    rounding rule: FloatingPointRoundingRule = .toNearestOrAwayFromZero,
    in range: ClosedRange<Int>
  ) -> Int {
    guard !value.isNaN else { return range.lowerBound }
    if value == .infinity { return range.upperBound }
    if value == -.infinity { return range.lowerBound }
    let rounded = value.rounded(rule)
    if rounded <= Double(range.lowerBound) { return range.lowerBound }
    if rounded >= Double(range.upperBound) { return range.upperBound }
    let result = Int(rounded)
    return Swift.min(range.upperBound, Swift.max(range.lowerBound, result))
  }

  /// Safely converts a `CGFloat` to an `Int` within `range` without ever trapping on `NaN`,
  /// infinity, or integer overflow.
  public static func safeInt(
    _ value: CGFloat,
    rounding rule: FloatingPointRoundingRule = .toNearestOrAwayFromZero,
    in range: ClosedRange<Int>
  ) -> Int {
    safeInt(Double(value), rounding: rule, in: range)
  }

  /// Converts a finite floating-point number to `Int` if it fits within `Int.min...Int.max` after
  /// rounding, returning `nil` for `NaN`, infinity, or out-of-range magnitudes instead of trapping.
  public static func finiteInt(
    _ value: Double,
    rounding rule: FloatingPointRoundingRule = .towardZero
  ) -> Int? {
    guard value.isFinite else { return nil }
    let rounded = value.rounded(rule)
    // `Double(Int.max)` rounds up to 2^63, so strictly less than `Double(Int.max)` guarantees
    // `Int(rounded)` never traps while `Double(Int.min)` (-2^63) is represented exactly.
    guard rounded >= Double(Int.min), rounded < Double(Int.max) else { return nil }
    return Int(rounded)
  }

  /// Converts a finite floating-point number to `Int64` if it fits within `Int64.min...Int64.max`
  /// after rounding, returning `nil` for `NaN`, infinity, or out-of-range magnitudes.
  public static func finiteInt64(
    _ value: Double,
    rounding rule: FloatingPointRoundingRule = .towardZero
  ) -> Int64? {
    guard value.isFinite else { return nil }
    let rounded = value.rounded(rule)
    guard rounded >= Double(Int64.min), rounded < Double(Int64.max) else { return nil }
    return Int64(rounded)
  }

  /// Returns `true` when `rect` is non-null, non-infinite, has finite components, and has
  /// non-negative width and height.
  public static func isValidRect(_ rect: CGRect) -> Bool {
    !rect.isNull
      && !rect.isInfinite
      && rect.origin.x.isFinite
      && rect.origin.y.isFinite
      && rect.size.width.isFinite
      && rect.size.height.isFinite
      && rect.size.width >= 0
      && rect.size.height >= 0
  }

  /// Returns `true` when both `size.width` and `size.height` are finite and non-negative.
  public static func isValidSize(_ size: CGSize) -> Bool {
    size.width.isFinite && size.height.isFinite && size.width >= 0 && size.height >= 0
  }

  /// Returns `true` when `next` is a valid finite rect that differs from `current` by more than
  /// `epsilon` in any component. Invalid or null `next` rects always return `false`.
  public static func rectChangedMeaningfully(
    from current: CGRect,
    to next: CGRect,
    epsilon: CGFloat = defaultEpsilon
  ) -> Bool {
    guard isValidRect(next) else { return false }
    guard isValidRect(current) else { return true }
    let tolerance = nonNegativeFinite(epsilon, fallback: defaultEpsilon)
    return abs(current.origin.x - next.origin.x) > tolerance
      || abs(current.origin.y - next.origin.y) > tolerance
      || abs(current.size.width - next.size.width) > tolerance
      || abs(current.size.height - next.size.height) > tolerance
  }

  /// Returns `true` when `next` is finite and differs from `current` by more than `epsilon`.
  public static func valueChangedMeaningfully(
    from current: CGFloat,
    to next: CGFloat,
    epsilon: CGFloat = defaultEpsilon
  ) -> Bool {
    guard next.isFinite else { return false }
    guard current.isFinite else { return true }
    let tolerance = nonNegativeFinite(epsilon, fallback: defaultEpsilon)
    return abs(current - next) > tolerance
  }

  /// Determines whether the sidebar column intersects the visible split container, returning `nil`
  /// when either geometry measurement is still unmeasured, null, or non-finite.
  public static func splitSidebarIsVisible(sidebarFrame: CGRect, containerFrame: CGRect) -> Bool? {
    guard isValidRect(containerFrame), containerFrame.width > 0, containerFrame.height > 0 else {
      return nil
    }
    guard isValidRect(sidebarFrame) else { return nil }
    let overlap = sidebarFrame.intersection(containerFrame)
    return sidebarFrame.width > 1 && isValidRect(overlap) && overlap.width > 1
  }

  /// Resolves a strictly positive, finite presentation detent height so SwiftUI/UIKit sheet
  /// detents never receive `0`, negative, `NaN`, or `.infinity`.
  public static func detentHeight(
    _ measured: CGFloat,
    minimum: CGFloat = 1,
    fallback: CGFloat
  ) -> CGFloat {
    let safeMinimum = Swift.max(1, nonNegativeFinite(minimum, fallback: 1))
    let safeFallback = Swift.max(safeMinimum, nonNegativeFinite(fallback, fallback: safeMinimum))
    guard measured.isFinite, measured > 0 else { return safeFallback }
    return Swift.max(safeMinimum, measured)
  }

  /// Computes a finite positive sheet height from measured header/content/footer parts, returning
  /// `nil` when any part is non-finite or the combined content height is non-positive.
  public static func fittedDetentHeight(
    content: CGFloat,
    extras: [CGFloat] = [],
    padding: CGFloat = 8,
    minimum: CGFloat = 1
  ) -> CGFloat? {
    guard content.isFinite, content > 0 else { return nil }
    var sum = content
    for part in extras {
      guard part.isFinite, part >= 0 else { return nil }
      sum += part
    }
    let safePadding = nonNegativeFinite(padding)
    let total = sum + safePadding
    guard total.isFinite, total > 0 else { return nil }
    let safeMinimum = Swift.max(1, nonNegativeFinite(minimum, fallback: 1))
    return Swift.max(safeMinimum, total)
  }

  /// Aspect-fit scale factor for fitting content into a container, returning `1` when either size
  /// is non-positive or non-finite.
  public static func fitScale(
    contentWidth: CGFloat,
    contentHeight: CGFloat,
    containerWidth: CGFloat,
    containerHeight: CGFloat
  ) -> CGFloat {
    guard contentWidth.isFinite, contentHeight.isFinite, contentWidth > 0, contentHeight > 0,
      containerWidth.isFinite, containerHeight.isFinite, containerWidth > 0, containerHeight > 0
    else { return 1 }
    let scale = Swift.min(containerWidth / contentWidth, containerHeight / contentHeight)
    return scale.isFinite && scale > 0 ? scale : 1
  }

  /// Computes finite non-negative vertical bounds for a composer's floating overlay card layer.
  public static func overlayVerticalBounds(
    area: CGRect,
    controlTop: CGFloat,
    extraBottom: CGFloat = 7
  ) -> OverlayVerticalBounds {
    let safeArea = isValidRect(area) ? area : .zero
    let areaHeight = nonNegativeFinite(safeArea.height)
    let above = nonNegativeFinite(safeArea.minY)
    let safeControlTop = finite(controlTop)
    let safeExtra = nonNegativeFinite(extraBottom)
    let bottom = nonNegativeFinite(areaHeight - safeControlTop + safeExtra)
    let totalHeight = nonNegativeFinite(areaHeight + above)
    let anchorY = nonNegativeFinite(above + areaHeight - bottom)
    return OverlayVerticalBounds(above: above, bottom: bottom, totalHeight: totalHeight, anchorY: anchorY)
  }
}
