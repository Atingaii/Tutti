import KettuKit
import SwiftUI

/// Native read-only SwiftUI spreadsheet viewer for `sheet` (`workbook.json`) artifacts.
/// Supports multi-sheet tabs, a formula/cell inspector bar, custom column widths & row heights,
/// merged cells, range + cell styles, number formatting, and bidirectional scrolling.
struct SheetArtifactView: View {
  let workbook: Workbook
  /// Top inset reserved for the viewer's glass navigation bar.
  let top: CGFloat
  /// Whether the window lies on its side, for the button that turns it; nil where none is needed.
  var rotated: Bool?

  @State private var activeSheetIndex = 0
  @State private var selectedCell: CellAt?

  private var safeIndex: Int {
    guard !workbook.sheets.isEmpty else { return 0 }
    return min(max(0, activeSheetIndex), workbook.sheets.count - 1)
  }

  private var currentSheet: WorkbookSheet? {
    guard workbook.sheets.indices.contains(safeIndex) else { return nil }
    return workbook.sheets[safeIndex]
  }

  var body: some View {
    VStack(spacing: 0) {
      if let sheet = currentSheet {
        let grid = SheetGridData(workbook: workbook, sheet: sheet)
        inspectorBar(grid: grid)
        SheetGridView(grid: grid, selectedCell: $selectedCell)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ContentUnavailableView {
          Label("Empty workbook", image: .table)
        } description: {
          Text("This spreadsheet has no sheets yet.")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }

      if workbook.sheets.count > 1 {
        sheetTabs
      }
    }
    .padding(.top, GeometrySafety.nonNegativeFinite(top))
    .background(Palette.desk)
    .onChange(of: activeSheetIndex) { _, _ in
      selectedCell = nil
    }
  }

  @ViewBuilder
  private func inspectorBar(grid: SheetGridData) -> some View {
    let target = selectedCell ?? grid.firstPopulatedCell
    let cell = target.flatMap { grid.cell(row: $0.row, col: $0.col) }
    let address = target.map(Workbook.cellName) ?? "A1"
    let displayText = cell?.displayText ?? ""
    let formula = cell?.formula

    HStack(spacing: 8) {
      Text(verbatim: address)
        .font(Typography.mono(12, relativeTo: .caption).weight(.semibold))
        .foregroundStyle(Palette.ink2)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .strokeBorder(Palette.lineSubtle, lineWidth: 0.5)
        )
        .fixedSize()

      VStack(alignment: .leading, spacing: 1) {
        if let formula, !formula.isEmpty {
          Text(verbatim: formula)
            .font(Typography.mono(12.5, relativeTo: .footnote))
            .foregroundStyle(Palette.primaryInk)
            .lineLimit(2)
            .textSelection(.enabled)
          if !displayText.isEmpty && displayText != formula {
            Text(verbatim: "= \(displayText)")
              .font(Typography.scaled(11.5, relativeTo: .caption2))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
        } else if !displayText.isEmpty {
          Text(verbatim: displayText)
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink)
            .lineLimit(2)
            .textSelection(.enabled)
        } else {
          Text("Tap a cell to inspect")
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      if !displayText.isEmpty || (formula?.isEmpty == false) {
        Button {
          UIPasteboard.general.string = formula ?? displayText
        } label: {
          Image(icon: .copy)
            .font(Typography.icon(14))
            .foregroundStyle(Palette.ink2)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Copy"))
      }

      if let rotated {
        Button {
          OrientationLock.toggleOrientation()
        } label: {
          Image(icon: .screenRotate)
            .font(Typography.icon(16))
            .foregroundStyle(rotated ? Palette.control : Palette.ink2)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(rotated ? Text("Portrait view") : Text("Landscape view"))
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 7)
    .background(Palette.card)
    .overlay(alignment: .bottom) {
      Rectangle().fill(Palette.line).frame(height: 0.5)
    }
  }

  private var sheetTabs: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 6) {
        ForEach(Array(workbook.sheets.enumerated()), id: \.offset) { idx, sheet in
          let active = idx == safeIndex
          Button {
            activeSheetIndex = idx
          } label: {
            Text(verbatim: sheet.name)
              .font(Typography.scaled(13, active ? .semibold : .regular, relativeTo: .footnote))
              .foregroundStyle(active ? Palette.ink : Palette.ink2)
              .padding(.horizontal, 12)
              .padding(.vertical, 7)
              .background(
                active ? Palette.card : Palette.subtle,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
              )
              .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                  .strokeBorder(active ? Palette.control.opacity(0.6) : Palette.lineSubtle, lineWidth: active ? 1 : 0.5)
              )
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(active ? .isSelected : [])
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
    }
    .background(Palette.desk)
    .overlay(alignment: .top) {
      Rectangle().fill(Palette.line).frame(height: 0.5)
    }
  }
}

/// Precomputed grid geometry, resolved cell lookup, and merge span map for one `WorkbookSheet`.
struct SheetGridData {
  struct MergeSpan {
    let rows: Int
    let cols: Int
  }

  let rowCount: Int
  let colCount: Int
  let colWidths: [CGFloat]
  let rowHeights: [CGFloat]
  let cellsByAt: [CellAt: ResolvedCell]
  let mergeOrigins: [CellAt: MergeSpan]
  let coveredByMerge: Set<CellAt>
  let firstPopulatedCell: CellAt?

  /// Caps rendered dimensions to keep SwiftUI grid layout responsive on very large workbooks.
  static let maxRenderRows = 500
  static let maxRenderCols = 64

  init(workbook: Workbook, sheet: WorkbookSheet, maxRows: Int = maxRenderRows, maxCols: Int = maxRenderCols) {
    let resolved = workbook.resolveCells(in: sheet)
    var lookup: [CellAt: ResolvedCell] = [:]
    lookup.reserveCapacity(resolved.count)
    for cell in resolved {
      lookup[CellAt(row: cell.row, col: cell.col)] = cell
    }
    cellsByAt = lookup
    firstPopulatedCell = resolved.first { !$0.value.isEmpty || $0.formula != nil }.map {
      CellAt(row: $0.row, col: $0.col)
    }

    let range = Workbook.usedRange(of: resolved, merges: sheet.merges)
    let rawRows = (range?.r2 ?? 0) + 1
    let rawCols = (range?.c2 ?? 0) + 1
    rowCount = min(maxRows, max(rawRows, range == nil ? 8 : rawRows))
    colCount = min(maxCols, max(rawCols, range == nil ? 4 : rawCols))

    var widths: [CGFloat] = []
    widths.reserveCapacity(colCount)
    for c in 0..<colCount {
      let colName = Workbook.columnName(c)
      let explicit = sheet.columns?[colName]
      let base = explicit ?? Workbook.defaultColumnWidth
      widths.append(CGFloat(min(max(base, 56), 320)))
    }
    colWidths = widths

    var heights: [CGFloat] = []
    heights.reserveCapacity(rowCount)
    for r in 0..<rowCount {
      let explicit = sheet.rows?["\(r + 1)"]
      let base = explicit ?? Workbook.defaultRowHeight
      heights.append(CGFloat(min(max(base, 28), 160)))
    }
    rowHeights = heights

    var origins: [CellAt: MergeSpan] = [:]
    var covered: Set<CellAt> = []
    for merge in sheet.merges ?? [] {
      guard let parsed = Workbook.parseRange(merge) else { continue }
      let r1 = parsed.r1
      let c1 = parsed.c1
      let r2 = min(parsed.r2, rowCount - 1)
      let c2 = min(parsed.c2, colCount - 1)
      guard r1 <= r2, c1 <= c2 else { continue }
      origins[CellAt(row: r1, col: c1)] = MergeSpan(rows: r2 - r1 + 1, cols: c2 - c1 + 1)
      for r in r1...r2 {
        for c in c1...c2 where !(r == r1 && c == c1) {
          covered.insert(CellAt(row: r, col: c))
        }
      }
    }
    mergeOrigins = origins
    coveredByMerge = covered
  }

  func cell(row: Int, col: Int) -> ResolvedCell? {
    cellsByAt[CellAt(row: row, col: col)]
  }

  func mergedWidth(col: Int, span: Int) -> CGFloat {
    let end = min(col + span, colWidths.count)
    return (col..<end).reduce(0) { $0 + colWidths[$1] }
  }

  func mergedHeight(row: Int, span: Int) -> CGFloat {
    let end = min(row + span, rowHeights.count)
    return (row..<end).reduce(0) { $0 + rowHeights[$1] }
  }
}

/// Bidirectional scrollable grid with column letters, row numbers, cell styling, and merge overlays.
private struct SheetGridView: View {
  let grid: SheetGridData
  @Binding var selectedCell: CellAt?

  private let rowHeaderWidth: CGFloat = 42
  private let colHeaderHeight: CGFloat = 28

  var body: some View {
    ScrollView([.horizontal, .vertical]) {
      VStack(alignment: .leading, spacing: 0) {
        headerRow
        LazyVStack(alignment: .leading, spacing: 0) {
          ForEach(0..<grid.rowCount, id: \.self) { row in
            gridRow(row)
          }
        }
      }
      .background(Palette.card)
    }
  }

  private var headerRow: some View {
    HStack(spacing: 0) {
      Rectangle()
        .fill(Palette.subtle)
        .frame(width: rowHeaderWidth, height: colHeaderHeight)
        .overlay(alignment: .trailing) { Rectangle().fill(Palette.line).frame(width: 0.5) }
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 0.5) }

      ForEach(0..<grid.colCount, id: \.self) { col in
        let isColSelected = selectedCell?.col == col
        Text(verbatim: Workbook.columnName(col))
          .font(Typography.mono(11.5, relativeTo: .caption2).weight(isColSelected ? .semibold : .medium))
          .foregroundStyle(isColSelected ? Palette.primaryInk : Palette.ink3)
          .frame(width: grid.colWidths[col], height: colHeaderHeight)
          .background(isColSelected ? Palette.primaryBg.opacity(0.6) : Palette.subtle)
          .overlay(alignment: .trailing) { Rectangle().fill(Palette.line).frame(width: 0.5) }
          .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 0.5) }
      }
    }
  }

  private func gridRow(_ row: Int) -> some View {
    let height = grid.rowHeights[row]
    let isRowSelected = selectedCell?.row == row
    return HStack(alignment: .top, spacing: 0) {
      Text(verbatim: "\(row + 1)")
        .font(Typography.mono(11, relativeTo: .caption2).weight(isRowSelected ? .semibold : .regular))
        .foregroundStyle(isRowSelected ? Palette.primaryInk : Palette.ink3)
        .frame(width: rowHeaderWidth, height: height)
        .background(isRowSelected ? Palette.primaryBg.opacity(0.6) : Palette.subtle)
        .overlay(alignment: .trailing) { Rectangle().fill(Palette.line).frame(width: 0.5) }
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.lineSubtle).frame(height: 0.5) }

      ForEach(0..<grid.colCount, id: \.self) { col in
        let at = CellAt(row: row, col: col)
        if grid.coveredByMerge.contains(at) {
          Color.clear.frame(width: grid.colWidths[col], height: height)
        } else if let span = grid.mergeOrigins[at] {
          let w = grid.mergedWidth(col: col, span: span.cols)
          let h = grid.mergedHeight(row: row, span: span.rows)
          Color.clear
            .frame(width: grid.colWidths[col], height: height)
            .overlay(alignment: .topLeading) {
              cellBox(at: at, width: w, height: h)
            }
            .zIndex(1)
        } else {
          cellBox(at: at, width: grid.colWidths[col], height: height)
        }
      }
    }
  }

  private func cellBox(at: CellAt, width: CGFloat, height: CGFloat) -> some View {
    let resolved = grid.cell(row: at.row, col: at.col)
    let style = resolved?.style ?? CellStyle()
    let isSelected = selectedCell == at
    let fillColor = style.fill.flatMap(Color.fromHexString)
    let textColor: Color = {
      if let hex = style.color, let explicit = Color.fromHexString(hex) { return explicit }
      if let hex = style.fill, Color.isLightHex(hex) { return Color(hex: 0x1B1E23) }
      return Palette.ink
    }()
    let hAlign: HorizontalAlignment = {
      switch style.align {
      case .left: .leading
      case .center: .center
      case .right: .trailing
      case nil: (resolved?.value.isNumeric == true) ? .trailing : .leading
      }
    }()
    let vAlign: VerticalAlignment = {
      switch style.valign {
      case .top: .top
      case .bottom: .bottom
      case .middle, nil: .center
      }
    }()
    let alignment = Alignment(horizontal: hAlign, vertical: vAlign)
    let fontSize = CGFloat(min(max(style.size ?? 13, 10), 28))
    let textAlignment: TextAlignment =
      switch hAlign {
      case .center: .center
      case .trailing: .trailing
      default: .leading
      }
    let displayText = resolved?.displayText ?? ""

    return Button {
      selectedCell = at
    } label: {
      ZStack(alignment: alignment) {
        (fillColor ?? Palette.card)
        if !displayText.isEmpty {
          let base = Text(verbatim: displayText)
            .font(.system(size: fontSize, weight: style.bold == true ? .semibold : .regular))
            .italic(style.italic == true)
            .underline(style.underline == true)
            .strikethrough(style.strike == true)
            .foregroundStyle(textColor)
            .multilineTextAlignment(textAlignment)
            .lineLimit(style.wrap == true ? nil : 1)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
          base
        }
      }
      .frame(width: width, height: height, alignment: alignment)
      .clipped()
      .overlay(alignment: .topTrailing) {
        if resolved?.formula != nil {
          Circle()
            .fill(Palette.control)
            .frame(width: 4.5, height: 4.5)
            .padding(3)
        }
      }
      .overlay(alignment: .trailing) {
        borderEdge(style.border?.right, fallback: Palette.lineSubtle, horizontal: false)
      }
      .overlay(alignment: .bottom) {
        borderEdge(style.border?.bottom, fallback: Palette.lineSubtle, horizontal: true)
      }
      .overlay(alignment: .top) {
        if let top = style.border?.top {
          borderEdge(top, fallback: .clear, horizontal: true)
        }
      }
      .overlay(alignment: .leading) {
        if let left = style.border?.left {
          borderEdge(left, fallback: .clear, horizontal: false)
        }
      }
      .overlay {
        if isSelected {
          Rectangle()
            .strokeBorder(Palette.control, lineWidth: 1.5)
        }
      }
    }
    .buttonStyle(.plain)
  }

  @ViewBuilder
  private func borderEdge(_ side: CellBorderSide?, fallback: Color, horizontal: Bool) -> some View {
    if let side {
      let color = side.color.flatMap(Color.fromHexString) ?? Palette.ink
      let thickness: CGFloat =
        switch side.style {
        case .thick: 2.0
        case .medium, .double: 1.5
        case .thin, .dashed, .dotted: 0.75
        }
      Rectangle()
        .fill(color)
        .frame(width: horizontal ? nil : thickness, height: horizontal ? thickness : nil)
    } else {
      Rectangle()
        .fill(fallback)
        .frame(width: horizontal ? nil : 0.5, height: horizontal ? 0.5 : nil)
    }
  }
}

/// Compact mini spreadsheet preview rendered inside Artifact library cards (`TypedThumbnail`).
struct SheetMiniPreview: View {
  let workbook: Workbook

  var body: some View {
    if let sheet = workbook.sheets.first {
      let grid = SheetGridData(workbook: workbook, sheet: sheet, maxRows: 8, maxCols: 5)
      let rows = min(grid.rowCount, 7)
      let cols = min(grid.colCount, 4)
      VStack(alignment: .leading, spacing: 0) {
        // Mini column header bar
        HStack(spacing: 0) {
          ForEach(0..<cols, id: \.self) { c in
            Text(verbatim: Workbook.columnName(c))
              .font(.system(size: 7, weight: .semibold, design: .monospaced))
              .foregroundStyle(Palette.ink3)
              .frame(maxWidth: .infinity, minHeight: 11)
              .background(Palette.subtle)
              .overlay(alignment: .trailing) { Rectangle().fill(Palette.lineSubtle).frame(width: 0.5) }
          }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 0.5) }

        ForEach(0..<rows, id: \.self) { r in
          HStack(spacing: 0) {
            ForEach(0..<cols, id: \.self) { c in
              let cell = grid.cell(row: r, col: c)
              let fill = cell?.style.fill.flatMap(Color.fromHexString)
              Text(verbatim: cell?.displayText ?? "")
                .font(.system(size: 7.5, weight: cell?.style.bold == true ? .semibold : .regular))
                .foregroundStyle(fill != nil ? Color(hex: 0x1B1E23) : Palette.ink)
                .lineLimit(1)
                .padding(.horizontal, 3)
                .frame(
                  maxWidth: .infinity, minHeight: 13, alignment: cell?.value.isNumeric == true ? .trailing : .leading
                )
                .background(fill ?? Palette.card)
                .overlay(alignment: .trailing) { Rectangle().fill(Palette.lineSubtle).frame(width: 0.5) }
            }
          }
          .overlay(alignment: .bottom) { Rectangle().fill(Palette.lineSubtle).frame(height: 0.5) }
        }
        Spacer(minLength: 0)
      }
      .background(Palette.card)
    } else {
      Palette.card
    }
  }
}

extension Color {
  /// Parses `#rgb` or `#rrggbb` hex strings into a SwiftUI `Color`.
  static func fromHexString(_ raw: String) -> Color? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.hasPrefix("#") else { return nil }
    let hex = String(trimmed.dropFirst())
    let expanded: String
    if hex.count == 3 {
      expanded = hex.map { "\($0)\($0)" }.joined()
    } else if hex.count == 6 {
      expanded = hex
    } else {
      return nil
    }
    guard let value = UInt32(expanded, radix: 16) else { return nil }
    return Color(hex: value)
  }

  /// True when a hex color has high relative luminance (so dark ink stays legible over it in dark mode).
  static func isLightHex(_ raw: String) -> Bool {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.hasPrefix("#") else { return false }
    let hex = String(trimmed.dropFirst())
    let expanded = hex.count == 3 ? hex.map { "\($0)\($0)" }.joined() : hex
    guard expanded.count == 6, let value = UInt32(expanded, radix: 16) else { return false }
    let r = Double((value >> 16) & 0xFF) / 255.0
    let g = Double((value >> 8) & 0xFF) / 255.0
    let b = Double(value & 0xFF) / 255.0
    let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
    return luminance > 0.62
  }
}
