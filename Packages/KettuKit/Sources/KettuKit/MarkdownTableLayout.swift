import Foundation

/// Horizontal text alignment of a Markdown table column (GFM `---`, `:---`, `:---:`, `---:`).
public enum MarkdownTableColumnAlignment: Equatable, Hashable, Sendable {
  case leading
  case center
  case trailing

  /// Maps Foundation's parsed `PresentationIntent.TableColumn.Alignment` to a column alignment.
  public init(_ alignment: PresentationIntent.TableColumn.Alignment) {
    switch alignment {
    case .left: self = .leading
    case .center: self = .center
    case .right: self = .trailing
    @unknown default: self = .leading
    }
  }

  /// Parses a single GFM separator cell (`---`, `:---`, `:---:`, `---:`), returning `nil` if invalid.
  public static func parseSeparatorCell(_ raw: String) -> MarkdownTableColumnAlignment? {
    let trimmed = raw.trimmingCharacters(in: .whitespaces)
    guard !trimmed.isEmpty else { return nil }
    let leadingColon = trimmed.hasPrefix(":")
    let trailingColon = trimmed.hasSuffix(":")
    var core = Substring(trimmed)
    if leadingColon { core = core.dropFirst() }
    if trailingColon, !core.isEmpty { core = core.dropLast() }
    guard !core.isEmpty, core.allSatisfy({ $0 == "-" }) else { return nil }
    switch (leadingColon, trailingColon) {
    case (true, true): return .center
    case (false, true): return .trailing
    default: return .leading
    }
  }

  /// Parses a GFM separator row (`| :--- | :---: | ---: |`) into per-column alignments.
  public static func parseSeparatorRow(_ line: String) -> [MarkdownTableColumnAlignment]? {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    guard trimmed.contains("-") else { return nil }
    var inner = Substring(trimmed)
    if inner.hasPrefix("|") { inner = inner.dropFirst() }
    if inner.hasSuffix("|") { inner = inner.dropLast() }
    let parts = inner.split(separator: "|", omittingEmptySubsequences: false)
    guard !parts.isEmpty else { return nil }
    var result: [MarkdownTableColumnAlignment] = []
    result.reserveCapacity(parts.count)
    for part in parts {
      guard let alignment = parseSeparatorCell(String(part)) else { return nil }
      result.append(alignment)
    }
    return result
  }

  /// Normalizes a column alignment list to match `columnCount`, padding missing columns with `.leading`.
  public static func normalized(_ alignments: [MarkdownTableColumnAlignment], columnCount: Int)
    -> [MarkdownTableColumnAlignment]
  {
    guard columnCount > 0 else { return [] }
    if alignments.count == columnCount { return alignments }
    if alignments.count > columnCount { return Array(alignments.prefix(columnCount)) }
    return alignments + Array(repeating: .leading, count: columnCount - alignments.count)
  }

  /// GFM separator token used when copying a table back to Markdown.
  public var markdownSeparator: String {
    switch self {
    case .leading: "---"
    case .center: ":---:"
    case .trailing: "---:"
    }
  }
}

/// Pure column width allocation and horizontal scroll overflow math for mobile Markdown tables.
public enum MarkdownTableLayout {
  /// Minimum column width so narrow numeric/status columns stay legible and tappable.
  public static let defaultMinColumnWidth: Double = 44
  /// Fallback maximum column width when container width is not yet known.
  public static let defaultMaxColumnWidth: Double = 240
  /// Lower floor for mobile max column width on narrow viewports.
  public static let minCapColumnWidth: Double = 180
  /// Upper cap for mobile/tablet max column width so prose columns remain easy to scan.
  public static let maxCapColumnWidth: Double = 280
  /// Fraction of available container width a single column may occupy before wrapping.
  public static let maxColumnWidthRatio: Double = 0.68
  /// Soft floor when gently shrinking wide columns to fit the viewport without horizontal scroll.
  public static let comfortableWrapWidth: Double = 116

  /// Computes the maximum column width for a table in `availableWidth`.
  public static func maxColumnWidth(for availableWidth: Double?, columnCount: Int) -> Double {
    guard let availableWidth, availableWidth.isFinite, availableWidth > 0 else {
      return defaultMaxColumnWidth
    }
    if columnCount <= 1 {
      return max(defaultMinColumnWidth, availableWidth)
    }
    let proportional = floor(availableWidth * maxColumnWidthRatio)
    let clamped = min(maxCapColumnWidth, max(minCapColumnWidth, proportional))
    return min(clamped, max(defaultMinColumnWidth, availableWidth))
  }

  /// Allocates concrete column widths from each column's natural (single-line) width, bounded to
  /// mobile-friendly min/max limits.
  ///
  /// - Short tables stay compact at their natural widths (clamped to `minColumnWidth`).
  /// - Tables that only slightly exceed `availableWidth` gently shrink columns wider than
  ///   `comfortableWrapWidth` proportionally so they fit cleanly without unnecessary horizontal
  ///   scrolling.
  /// - Truly wide multi-column tables keep comfortable readable column widths and scroll smoothly
  ///   horizontally rather than crushing columns into unreadable narrow strips.
  public static func columnWidths(
    naturalWidths: [Double],
    availableWidth: Double?,
    columnSpacing: Double = 16,
    minColumnWidth: Double = defaultMinColumnWidth,
    comfortableWrapWidth: Double = comfortableWrapWidth
  ) -> [Double] {
    guard !naturalWidths.isEmpty else { return [] }

    let safeMin = (minColumnWidth.isFinite && minColumnWidth > 0) ? minColumnWidth : defaultMinColumnWidth
    let safeSpacing = (columnSpacing.isFinite && columnSpacing >= 0) ? columnSpacing : 0
    let maxCol = max(safeMin, maxColumnWidth(for: availableWidth, columnCount: naturalWidths.count))

    var widths = naturalWidths.map { raw -> Double in
      let clean = (raw.isFinite && raw > 0) ? ceil(raw) : 0
      return min(maxCol, max(safeMin, clean))
    }

    guard let availableWidth, availableWidth.isFinite, availableWidth > 0 else {
      return widths
    }

    let totalSpacing = Double(max(0, widths.count - 1)) * safeSpacing
    let budget = availableWidth - totalSpacing
    guard budget > 0 else { return widths }

    let totalWidth = widths.reduce(0, +)
    guard totalWidth > budget else { return widths }

    // If gently narrowing columns above `comfortableWrapWidth` fits the entire table inside
    // `budget`, shrink only those wide columns proportionally to avoid pointless overflow.
    let safeWrapFloor = max(safeMin, comfortableWrapWidth)
    let floors = widths.map { min($0, safeWrapFloor) }
    let totalFloor = floors.reduce(0, +)
    guard totalFloor <= budget else {
      // Table cannot fit comfortably without cramping; preserve readable widths for horizontal scroll.
      return widths
    }

    let excess = totalWidth - budget
    let shrinkable = zip(widths, floors).map { max(0, $0 - $1) }
    let totalShrinkable = shrinkable.reduce(0, +)
    guard totalShrinkable > 0 else { return widths }

    var remaining = excess
    for index in widths.indices {
      guard shrinkable[index] > 0 else { continue }
      let share = min(shrinkable[index], floor(excess * (shrinkable[index] / totalShrinkable)))
      widths[index] -= share
      remaining -= share
    }

    // Distribute any sub-pixel rounding remainder from widest shrinkable column first.
    if remaining > 0 {
      let order = widths.indices.sorted { (widths[$0] - floors[$0]) > (widths[$1] - floors[$1]) }
      for index in order where remaining > 0 {
        let room = widths[index] - floors[index]
        guard room > 0 else { continue }
        let take = min(room, remaining)
        widths[index] -= take
        remaining -= take
      }
    }

    return widths
  }
}

/// Left/right horizontal overflow visibility for Markdown table scroll edge fades and swipe cues.
public struct MarkdownTableScrollEdgeState: Equatable, Sendable {
  public var canScrollLeft: Bool
  public var canScrollRight: Bool

  public var isScrollable: Bool { canScrollLeft || canScrollRight }

  public init(canScrollLeft: Bool = false, canScrollRight: Bool = false) {
    self.canScrollLeft = canScrollLeft
    self.canScrollRight = canScrollRight
  }

  /// Resolves fade visibility from `ScrollGeometry` metrics, ignoring sub-pixel bounce jitter.
  public static func resolve(
    offsetX: Double,
    contentWidth: Double,
    containerWidth: Double,
    leadingInset: Double = 0,
    tolerance: Double = 2
  ) -> MarkdownTableScrollEdgeState {
    guard offsetX.isFinite, contentWidth.isFinite, containerWidth.isFinite, leadingInset.isFinite,
      containerWidth > 0, contentWidth > containerWidth + tolerance
    else {
      return MarkdownTableScrollEdgeState()
    }
    let normalizedOffset = offsetX + leadingInset
    let maxOffset = max(0, contentWidth - containerWidth)
    return MarkdownTableScrollEdgeState(
      canScrollLeft: normalizedOffset > tolerance,
      canScrollRight: normalizedOffset < maxOffset - tolerance
    )
  }
}
