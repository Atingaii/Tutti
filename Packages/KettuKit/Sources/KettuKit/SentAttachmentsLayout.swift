import CoreGraphics
import Foundation

/// Resolved tile visibility and folding plan for a sent user message's attachment grid.
public struct SentAttachmentsPlan: Equatable, Sendable {
  /// Number of attachment tiles that fit on a single row for the current available width.
  public let columns: Int
  /// Number of leading attachment items rendered directly as tiles.
  public let visibleCount: Int
  /// Remaining attachment count collapsed into the trailing `+N` tile (`0` when all are shown).
  public let overflowCount: Int
  /// Total number of grid rows occupied by visible attachment tiles plus any `+N` tile.
  public let rowCount: Int

  public init(columns: Int, visibleCount: Int, overflowCount: Int, rowCount: Int) {
    self.columns = columns
    self.visibleCount = visibleCount
    self.overflowCount = overflowCount
    self.rowCount = rowCount
  }

  /// Total tile slots rendered (visible attachments plus the `+N` tile when collapsed).
  public var slotCount: Int {
    visibleCount + (overflowCount > 0 ? 1 : 0)
  }
}

/// Pure geometry and folding rules for right-aligned multi-row `SentAttachments` grids.
///
/// Keeps attachment rows strictly within the user bubble's available width so multi-attachment
/// messages never widen `UserMessage` or clip the text bubble beneath them. When collapsed, at
/// most `maxCollapsedRows` (2) rows are shown; any excess collapses into a trailing `+N` tile
/// occupying the final slot of the second row.
public enum SentAttachmentsLayout {
  /// Fixed square dimension of each sent-attachment tile and the `+N` expand tile, in points.
  public static let tileSize: Double = 72
  /// Horizontal and vertical spacing between tiles, in points.
  public static let tileSpacing: Double = 6
  /// Maximum number of rows shown before collapsing overflow into the trailing `+N` tile.
  public static let maxCollapsedRows: Int = 2
  /// Conservative column count used before container geometry settles (matches standard iPhone width).
  public static let defaultColumns: Int = 3
  /// Sub-pixel tolerance shared by column counting and SwiftUI row wrapping so floating-point
  /// rounding on exact boundary widths (such as `306.0 pt` for 4 tiles) never disagrees by a column.
  public static let widthTolerance: Double = 0.01

  private static let maxColumnsCap = 10_000
  private static let maxCollapsedRowsCap = 10_000

  /// Number of `tileSize` tiles separated by `spacing` that fit within `availableWidth`.
  /// Falls back to `defaultColumns` when `availableWidth` is `nil`, non-finite, or `<= 0`.
  public static func columns(
    forAvailableWidth availableWidth: Double?,
    tileSize: Double = Self.tileSize,
    spacing: Double = Self.tileSpacing
  ) -> Int {
    guard let availableWidth, availableWidth.isFinite, availableWidth > 0 else {
      return defaultColumns
    }
    let safeTile = tileSize.isFinite && tileSize > 0 ? tileSize : Self.tileSize
    let safeSpacing = spacing.isFinite ? max(0, spacing) : Self.tileSpacing
    let step = safeTile + safeSpacing
    guard step > 0 else { return defaultColumns }
    let raw = (availableWidth + safeSpacing + widthTolerance) / step
    return GeometrySafety.safeInt(raw, rounding: .down, in: 1...maxColumnsCap)
  }

  /// Width occupied by `columns` tiles in a single row.
  public static func rowWidth(
    columns: Int,
    tileSize: Double = Self.tileSize,
    spacing: Double = Self.tileSpacing
  ) -> Double {
    guard columns > 0 else { return 0 }
    let safeColumns = min(columns, maxColumnsCap)
    let safeTile = tileSize.isFinite && tileSize > 0 ? tileSize : Self.tileSize
    let safeSpacing = spacing.isFinite ? max(0, spacing) : Self.tileSpacing
    return Double(safeColumns) * safeTile + Double(safeColumns - 1) * safeSpacing
  }

  /// Resolves how many attachments to display directly and whether to fold excess items into `+N`.
  public static func plan(
    totalCount: Int,
    availableWidth: Double?,
    expanded: Bool,
    tileSize: Double = Self.tileSize,
    spacing: Double = Self.tileSpacing,
    maxCollapsedRows: Int = Self.maxCollapsedRows
  ) -> SentAttachmentsPlan {
    let safeColumns = columns(forAvailableWidth: availableWidth, tileSize: tileSize, spacing: spacing)
    guard totalCount > 0 else {
      return SentAttachmentsPlan(columns: safeColumns, visibleCount: 0, overflowCount: 0, rowCount: 0)
    }
    let safeMaxRows = max(1, min(maxCollapsedRows, maxCollapsedRowsCap))
    let capacity = safeColumns * safeMaxRows
    let visibleCount: Int
    let overflowCount: Int
    if !expanded && totalCount > capacity {
      visibleCount = max(0, capacity - 1)
      overflowCount = totalCount - visibleCount
    } else {
      visibleCount = totalCount
      overflowCount = 0
    }
    let slots = visibleCount + (overflowCount > 0 ? 1 : 0)
    let rowCount = (slots + safeColumns - 1) / safeColumns
    return SentAttachmentsPlan(
      columns: safeColumns,
      visibleCount: visibleCount,
      overflowCount: overflowCount,
      rowCount: rowCount
    )
  }

  /// Computes trailing-aligned wrapped row frames for `itemSizes` constrained within `maxWidth`.
  ///
  /// Each row packs items left-to-right in reading order and flushes the row's right edge to the
  /// container's trailing edge. The returned bounding width never exceeds a finite `maxWidth`.
  public static func trailingRowFrames(
    itemSizes: [CGSize],
    maxWidth: CGFloat,
    spacing: CGFloat = CGFloat(Self.tileSpacing),
    lineSpacing: CGFloat = CGFloat(Self.tileSpacing)
  ) -> (size: CGSize, frames: [CGRect]) {
    guard !itemSizes.isEmpty else { return (.zero, []) }
    let limit = maxWidth.isFinite ? max(0, maxWidth) : CGFloat.infinity
    let gap = GeometrySafety.nonNegativeFinite(spacing)
    let rowGap = GeometrySafety.nonNegativeFinite(lineSpacing)
    let tolerance = CGFloat(widthTolerance)

    struct Row {
      var indices: [Int]
      var sizes: [CGSize]
      var width: CGFloat
      var height: CGFloat
    }

    var rows: [Row] = []
    var currentIndices: [Int] = []
    var currentSizes: [CGSize] = []
    var currentWidth: CGFloat = 0
    var currentHeight: CGFloat = 0

    for (index, raw) in itemSizes.enumerated() {
      let safeWidth = GeometrySafety.nonNegativeFinite(raw.width)
      let safeHeight = GeometrySafety.nonNegativeFinite(raw.height)
      let itemWidth = limit.isFinite ? min(safeWidth, limit) : safeWidth
      let size = CGSize(width: itemWidth, height: safeHeight)
      let nextWidth = currentIndices.isEmpty ? size.width : currentWidth + gap + size.width
      if !currentIndices.isEmpty && nextWidth > limit + tolerance {
        rows.append(Row(indices: currentIndices, sizes: currentSizes, width: currentWidth, height: currentHeight))
        currentIndices = [index]
        currentSizes = [size]
        currentWidth = size.width
        currentHeight = size.height
      } else {
        currentIndices.append(index)
        currentSizes.append(size)
        currentWidth = nextWidth
        currentHeight = max(currentHeight, size.height)
      }
    }
    if !currentIndices.isEmpty {
      rows.append(Row(indices: currentIndices, sizes: currentSizes, width: currentWidth, height: currentHeight))
    }

    let widest = rows.map(\.width).max() ?? 0
    let totalWidth = limit.isFinite ? min(widest, limit) : widest
    let totalHeight =
      rows.reduce(CGFloat(0)) { $0 + $1.height }
      + CGFloat(max(0, rows.count - 1)) * rowGap

    var frames = Array(repeating: CGRect.zero, count: itemSizes.count)
    var y: CGFloat = 0
    for row in rows {
      var x = max(0, totalWidth - row.width)
      for (index, size) in zip(row.indices, row.sizes) {
        let itemY = y + (row.height - size.height) / 2
        frames[index] = CGRect(x: x, y: itemY, width: size.width, height: size.height)
        x += size.width + gap
      }
      y += row.height + rowGap
    }
    return (
      CGSize(
        width: GeometrySafety.nonNegativeFinite(totalWidth),
        height: GeometrySafety.nonNegativeFinite(totalHeight)
      ),
      frames
    )
  }
}
