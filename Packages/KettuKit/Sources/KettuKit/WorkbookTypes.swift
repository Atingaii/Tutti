import Foundation

// Sheet artifact model (`workbook.json`): workbooks, sheets, cells, styles, merges, frozen panes,
// range formats, address helpers, and cell display formatting.

/// A cell's scalar value: text, number, boolean, or empty (`null`).
public enum CellValue: Hashable, Sendable, Codable {
  case string(String)
  case number(Double)
  case bool(Bool)
  case empty

  public init(from decoder: any Decoder) throws {
    let single = try decoder.singleValueContainer()
    if single.decodeNil() {
      self = .empty
    } else if let b = try? single.decode(Bool.self) {
      self = .bool(b)
    } else if let n = try? single.decode(Double.self) {
      self = .number(n)
    } else if let s = try? single.decode(String.self) {
      self = .string(s)
    } else {
      self = .empty
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var single = encoder.singleValueContainer()
    switch self {
    case .string(let s): try single.encode(s)
    case .number(let n): try single.encode(n)
    case .bool(let b): try single.encode(b)
    case .empty: try single.encodeNil()
    }
  }

  public var isEmpty: Bool {
    if case .empty = self { return true }
    return false
  }

  /// True when the value is numeric (default right-aligned in spreadsheets).
  public var isNumeric: Bool {
    if case .number = self { return true }
    return false
  }
}

/// Border line weight/style for one edge of a cell.
public enum CellBorderStyle: String, Codable, Hashable, Sendable {
  case thin, medium, thick, dashed, dotted, double

  public init(from decoder: any Decoder) throws {
    try self.init(lenient: decoder, or: .thin)
  }
}

public struct CellBorderSide: Codable, Hashable, Sendable {
  public var style: CellBorderStyle
  public var color: String?

  public init(style: CellBorderStyle, color: String? = nil) {
    self.style = style
    self.color = color
  }
}

public struct CellBorder: Codable, Hashable, Sendable {
  public var top: CellBorderSide?
  public var right: CellBorderSide?
  public var bottom: CellBorderSide?
  public var left: CellBorderSide?

  public init(
    top: CellBorderSide? = nil,
    right: CellBorderSide? = nil,
    bottom: CellBorderSide? = nil,
    left: CellBorderSide? = nil
  ) {
    self.top = top
    self.right = right
    self.bottom = bottom
    self.left = left
  }

  public var isEmpty: Bool { top == nil && right == nil && bottom == nil && left == nil }

  public func merging(_ over: CellBorder?) -> CellBorder {
    guard let over else { return self }
    return CellBorder(
      top: over.top ?? top,
      right: over.right ?? right,
      bottom: over.bottom ?? bottom,
      left: over.left ?? left)
  }
}

public enum CellAlign: String, Codable, Hashable, Sendable {
  case left, center, right

  public init(from decoder: any Decoder) throws {
    try self.init(lenient: decoder, or: .left)
  }
}

public enum CellValign: String, Codable, Hashable, Sendable {
  case top, middle, bottom

  public init(from decoder: any Decoder) throws {
    try self.init(lenient: decoder, or: .middle)
  }
}

/// Visual and number formatting style applied to a cell or range.
public struct CellStyle: Codable, Hashable, Sendable {
  public var bold: Bool?
  public var italic: Bool?
  public var underline: Bool?
  public var strike: Bool?
  public var color: String?
  public var fill: String?
  public var size: Double?
  public var font: String?
  public var align: CellAlign?
  public var valign: CellValign?
  public var wrap: Bool?
  public var format: String?
  public var border: CellBorder?

  public init(
    bold: Bool? = nil,
    italic: Bool? = nil,
    underline: Bool? = nil,
    strike: Bool? = nil,
    color: String? = nil,
    fill: String? = nil,
    size: Double? = nil,
    font: String? = nil,
    align: CellAlign? = nil,
    valign: CellValign? = nil,
    wrap: Bool? = nil,
    format: String? = nil,
    border: CellBorder? = nil
  ) {
    self.bold = bold
    self.italic = italic
    self.underline = underline
    self.strike = strike
    self.color = color
    self.fill = fill
    self.size = size
    self.font = font
    self.align = align
    self.valign = valign
    self.wrap = wrap
    self.format = format
    self.border = border
  }

  public var isEmpty: Bool {
    bold == nil && italic == nil && underline == nil && strike == nil && color == nil && fill == nil
      && size == nil && font == nil && align == nil && valign == nil && wrap == nil && format == nil
      && (border == nil || border?.isEmpty == true)
  }

  /// Overlays `over` onto `self`, matching desktop `mergeStyle`.
  public func merging(_ over: CellStyle) -> CellStyle {
    let mergedBorder: CellBorder?
    if let base = border {
      mergedBorder = base.merging(over.border)
    } else {
      mergedBorder = over.border
    }
    return CellStyle(
      bold: over.bold ?? bold,
      italic: over.italic ?? italic,
      underline: over.underline ?? underline,
      strike: over.strike ?? strike,
      color: over.color ?? color,
      fill: over.fill ?? fill,
      size: over.size ?? size,
      font: over.font ?? font,
      align: over.align ?? align,
      valign: over.valign ?? valign,
      wrap: over.wrap ?? wrap,
      format: over.format ?? format,
      border: mergedBorder)
  }
}

/// Style reference: either a named style key in `Workbook.styles` or an inline `CellStyle`.
public enum CellStyleRef: Hashable, Sendable, Codable {
  case named(String)
  case inline(CellStyle)

  public init(from decoder: any Decoder) throws {
    if let name = try? decoder.singleValueContainer().decode(String.self) {
      self = .named(name)
    } else {
      self = .inline(try CellStyle(from: decoder))
    }
  }

  public func encode(to encoder: any Encoder) throws {
    switch self {
    case .named(let name):
      var single = encoder.singleValueContainer()
      try single.encode(name)
    case .inline(let style):
      try style.encode(to: encoder)
    }
  }

  public func resolve(in workbook: Workbook) -> CellStyle {
    switch self {
    case .named(let name): workbook.styles?[name] ?? CellStyle()
    case .inline(let style): style
    }
  }
}

/// Raw cell input inside `WorkbookSheet.cells`: either a scalar value/formula or a `{ v, f, s }` object.
public enum CellInput: Hashable, Sendable, Codable {
  case scalar(CellValue)
  case object(value: CellValue?, formula: String?, style: CellStyleRef?)

  private enum CodingKeys: String, CodingKey { case v, f, s }

  public init(from decoder: any Decoder) throws {
    if let container = try? decoder.container(keyedBy: CodingKeys.self) {
      let hasAnyKey = container.contains(.v) || container.contains(.f) || container.contains(.s)
      if hasAnyKey {
        let value = try container.decodeIfPresent(CellValue.self, forKey: .v)
        let formula = try container.decodeIfPresent(String.self, forKey: .f)
        let style = try? container.decodeIfPresent(CellStyleRef.self, forKey: .s)
        self = .object(value: value, formula: formula, style: style)
        return
      }
      // An empty object `{}` represents an empty cell.
      self = .object(value: nil, formula: nil, style: nil)
      return
    }
    self = .scalar(try CellValue(from: decoder))
  }

  public func encode(to encoder: any Encoder) throws {
    switch self {
    case .scalar(let value):
      try value.encode(to: encoder)
    case .object(let value, let formula, let style):
      var c = encoder.container(keyedBy: CodingKeys.self)
      try c.encodeIfPresent(value, forKey: .v)
      try c.encodeIfPresent(formula, forKey: .f)
      try c.encodeIfPresent(style, forKey: .s)
    }
  }
}

public struct SheetFormat: Codable, Hashable, Sendable {
  public var range: String
  public var style: CellStyleRef

  public init(range: String, style: CellStyleRef) {
    self.range = range
    self.style = style
  }
}

public struct SheetFreeze: Codable, Hashable, Sendable {
  public var rows: Int?
  public var columns: Int?

  public init(rows: Int? = nil, columns: Int? = nil) {
    self.rows = rows
    self.columns = columns
  }
}

public struct SheetFilter: Codable, Hashable, Sendable {
  public var range: String
  public var columns: [String: JSONValue]?

  public init(range: String, columns: [String: JSONValue]? = nil) {
    self.range = range
    self.columns = columns
  }
}

public struct SheetChart: Codable, Hashable, Sendable {
  public var type: String
  public var data: String
  public var by: String?
  public var title: String?
  public var at: String
  public var width: Double?
  public var height: Double?
  public var legend: Bool?

  public init(
    type: String, data: String, by: String? = nil, title: String? = nil, at: String,
    width: Double? = nil, height: Double? = nil, legend: Bool? = nil
  ) {
    self.type = type
    self.data = data
    self.by = by
    self.title = title
    self.at = at
    self.width = width
    self.height = height
    self.legend = legend
  }
}

/// One worksheet inside a `Workbook`.
public struct WorkbookSheet: Codable, Hashable, Sendable {
  public var name: String
  public var cells: [String: CellInput]
  public var columns: [String: Double]?
  public var rows: [String: Double]?
  public var merges: [String]?
  public var freeze: SheetFreeze?
  public var formats: [SheetFormat]?
  public var filter: SheetFilter?
  public var charts: [SheetChart]?

  public init(
    name: String,
    cells: [String: CellInput] = [:],
    columns: [String: Double]? = nil,
    rows: [String: Double]? = nil,
    merges: [String]? = nil,
    freeze: SheetFreeze? = nil,
    formats: [SheetFormat]? = nil,
    filter: SheetFilter? = nil,
    charts: [SheetChart]? = nil
  ) {
    self.name = name
    self.cells = cells
    self.columns = columns
    self.rows = rows
    self.merges = merges
    self.freeze = freeze
    self.formats = formats
    self.filter = filter
    self.charts = charts
  }

  private enum CodingKeys: String, CodingKey {
    case name, cells, columns, rows, merges, freeze, formats, filter, charts
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    name = try c.decode(String.self, forKey: .name)
    cells = try c.decodeIfPresent([String: CellInput].self, forKey: .cells) ?? [:]
    columns = try c.decodeIfPresent([String: Double].self, forKey: .columns)
    rows = try c.decodeIfPresent([String: Double].self, forKey: .rows)
    merges = try c.decodeIfPresent([String].self, forKey: .merges)
    freeze = try c.decodeIfPresent(SheetFreeze.self, forKey: .freeze)
    formats = try c.decodeIfPresent([SheetFormat].self, forKey: .formats)
    filter = try? c.decodeIfPresent(SheetFilter.self, forKey: .filter)
    charts = try? c.decodeIfPresent([SheetChart].self, forKey: .charts)
  }
}

/// 0-based cell coordinate.
public struct CellAt: Hashable, Sendable {
  public var row: Int
  public var col: Int

  public init(row: Int, col: Int) {
    self.row = row
    self.col = col
  }
}

/// 0-based inclusive rectangular cell range.
public struct CellRange: Hashable, Sendable {
  public var r1: Int
  public var c1: Int
  public var r2: Int
  public var c2: Int

  public init(r1: Int, c1: Int, r2: Int, c2: Int) {
    self.r1 = r1
    self.c1 = c1
    self.r2 = r2
    self.c2 = c2
  }

  public func contains(row: Int, col: Int) -> Bool {
    row >= r1 && row <= r2 && col >= c1 && col <= c2
  }
}

/// A resolved worksheet cell with merged range + cell styles, value, and optional formula.
public struct ResolvedCell: Hashable, Sendable {
  public var row: Int
  public var col: Int
  public var value: CellValue
  public var formula: String?
  public var style: CellStyle

  public init(row: Int, col: Int, value: CellValue = .empty, formula: String? = nil, style: CellStyle = CellStyle()) {
    self.row = row
    self.col = col
    self.value = value
    self.formula = formula
    self.style = style
  }

  /// Text displayed inside the cell grid (evaluates value with optional number format, falling back to formula).
  public var displayText: String {
    if !value.isEmpty {
      return Workbook.formatCellValue(value, format: style.format)
    }
    return formula ?? ""
  }
}

/// A spreadsheet workbook parsed from `workbook.json`.
public struct Workbook: Codable, Hashable, Sendable {
  public static let defaultColumnWidth: Double = 92
  public static let defaultRowHeight: Double = 30

  public var title: String?
  public var styles: [String: CellStyle]?
  public var sheets: [WorkbookSheet]

  public init(title: String? = nil, styles: [String: CellStyle]? = nil, sheets: [WorkbookSheet]) {
    self.title = title
    self.styles = styles
    self.sheets = sheets
  }

  public static func parse(_ data: Data) throws -> Workbook {
    try JSONDecoder().decode(Workbook.self, from: data)
  }

  /// Column letters for a 0-based column index (`0 -> "A"`, `25 -> "Z"`, `26 -> "AA"`).
  public static func columnName(_ col: Int) -> String {
    var name = ""
    var n = col + 1
    while n > 0 {
      let rest = (n - 1) % 26
      if let scalar = UnicodeScalar(65 + rest) {
        name.insert(Character(scalar), at: name.startIndex)
      }
      n = (n - 1) / 26
    }
    return name
  }

  /// 0-based column index for uppercase A1 column letters (`"A" -> 0`, `"AA" -> 26`), or nil if invalid.
  public static func columnIndex(_ letters: String) -> Int? {
    guard !letters.isEmpty && letters.count <= 3 else { return nil }
    var n = 0
    for scalar in letters.unicodeScalars {
      guard scalar.value >= 65 && scalar.value <= 90 else { return nil }
      n = n * 26 + Int(scalar.value - 64)
    }
    return n - 1
  }

  /// Parses an A1 cell address (allowing `$` anchors), returning 0-based coordinates or nil.
  public static func parseCell(_ address: String) -> CellAt? {
    let upper = address.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    guard !upper.isEmpty else { return nil }
    var idx = upper.startIndex
    if idx < upper.endIndex, upper[idx] == "$" { idx = upper.index(after: idx) }
    let letterStart = idx
    while idx < upper.endIndex, upper[idx].asciiValue.map({ $0 >= 65 && $0 <= 90 }) == true {
      idx = upper.index(after: idx)
    }
    let letters = String(upper[letterStart..<idx])
    guard let col = columnIndex(letters) else { return nil }
    if idx < upper.endIndex, upper[idx] == "$" { idx = upper.index(after: idx) }
    let digits = String(upper[idx...])
    guard !digits.isEmpty && digits.count <= 7, digits.first != "0",
      digits.allSatisfy({ $0.isASCII && $0.isNumber }),
      let rowNumber = Int(digits), rowNumber >= 1
    else { return nil }
    return CellAt(row: rowNumber - 1, col: col)
  }

  /// Formats a 0-based cell coordinate as an A1 address.
  public static func cellName(_ at: CellAt) -> String {
    "\(columnName(at.col))\(at.row + 1)"
  }

  /// Parses an A1 range (`"A1:C3"` or single `"B2"`) into ordered inclusive corners.
  public static func parseRange(_ text: String) -> CellRange? {
    let parts = text.split(separator: ":", omittingEmptySubsequences: false)
    guard parts.count == 1 || parts.count == 2 else { return nil }
    guard let a = parseCell(String(parts[0])) else { return nil }
    let b = parts.count == 2 ? parseCell(String(parts[1])) : a
    guard let b else { return nil }
    return CellRange(
      r1: min(a.row, b.row),
      c1: min(a.col, b.col),
      r2: max(a.row, b.row),
      c2: max(a.col, b.col))
  }

  /// Formats a range as `"B2"` for one cell or `"B2:D4"` for multiple cells.
  public static func rangeName(_ range: CellRange) -> String {
    let from = cellName(CellAt(row: range.r1, col: range.c1))
    if range.r1 == range.r2 && range.c1 == range.c2 { return from }
    return "\(from):\(cellName(CellAt(row: range.r2, col: range.c2)))"
  }

  /// Ensures a formula starts with a single `=`.
  public static func normalFormula(_ formula: String) -> String {
    let stripped = formula.hasPrefix("=") ? String(formula.dropFirst()) : formula
    return "=\(stripped)"
  }

  /// Resolves every populated or styled cell of `sheet`, overlaying cell styles atop range `formats`.
  public func resolveCells(in sheet: WorkbookSheet) -> [ResolvedCell] {
    var map: [CellAt: ResolvedCell] = [:]

    func cellAt(_ row: Int, _ col: Int) -> ResolvedCell {
      let key = CellAt(row: row, col: col)
      return map[key] ?? ResolvedCell(row: row, col: col)
    }

    for format in sheet.formats ?? [] {
      guard let range = Self.parseRange(format.range) else { continue }
      let style = format.style.resolve(in: self)
      guard !style.isEmpty else { continue }
      // Bound expansion to avoid pathological gigantic format ranges.
      let maxRow = min(range.r2, range.r1 + 10_000)
      let maxCol = min(range.c2, range.c1 + 256)
      for row in range.r1...maxRow {
        for col in range.c1...maxCol {
          var cell = cellAt(row, col)
          cell.style = cell.style.merging(style)
          map[CellAt(row: row, col: col)] = cell
        }
      }
    }

    for (address, input) in sheet.cells {
      guard let place = Self.parseCell(address) else { continue }
      var cell = cellAt(place.row, place.col)
      switch input {
      case .scalar(let value):
        if case .string(let s) = value, s.hasPrefix("=") {
          cell.formula = Self.normalFormula(s)
        } else {
          cell.value = value
        }
      case .object(let value, let formula, let styleRef):
        if let formula { cell.formula = Self.normalFormula(formula) }
        if let value { cell.value = value }
        if let styleRef { cell.style = cell.style.merging(styleRef.resolve(in: self)) }
      }
      map[place] = cell
    }

    return map.values
      .filter { !$0.value.isEmpty || $0.formula != nil || !$0.style.isEmpty }
      .sorted { $0.row != $1.row ? $0.row < $1.row : $0.col < $1.col }
  }

  /// Computes the bounding range covering populated cells (and optional merges), or nil when empty.
  public static func usedRange(of cells: [ResolvedCell], merges: [String]? = nil) -> CellRange? {
    let filled = cells.filter { !$0.value.isEmpty || $0.formula != nil }
    var maxRow = -1
    var maxCol = -1
    for cell in filled {
      if cell.row > maxRow { maxRow = cell.row }
      if cell.col > maxCol { maxCol = cell.col }
    }
    for merge in merges ?? [] {
      if let range = parseRange(merge) {
        if range.r2 > maxRow { maxRow = range.r2 }
        if range.c2 > maxCol { maxCol = range.c2 }
      }
    }
    guard maxRow >= 0 && maxCol >= 0 else { return nil }
    return CellRange(r1: 0, c1: 0, r2: maxRow, c2: maxCol)
  }

  /// Formats a `CellValue` for display using common Excel-style number formats (currency, percent, grouping, decimals).
  public static func formatCellValue(_ value: CellValue, format: String?) -> String {
    switch value {
    case .empty:
      return ""
    case .string(let s):
      return s
    case .bool(let b):
      return b ? "TRUE" : "FALSE"
    case .number(let n):
      guard n.isFinite else { return "\(n)" }
      if let format, !format.isEmpty {
        return formatNumber(n, format: format)
      }
      if n.rounded() == n && abs(n) < 1e15 {
        return String(Int64(n))
      }
      return String(n)
    }
  }

  private static func formatNumber(_ value: Double, format: String) -> String {
    // Use the positive section of multi-section Excel formats (e.g. `$#,##0;($#,##0);"-"`).
    let section = format.split(separator: ";", maxSplits: 1).first.map(String.init) ?? format
    let isPercent = section.contains("%")
    let scaled = isPercent ? value * 100.0 : value
    let usesGrouping = section.contains(",")

    // Extract leading/trailing literal currency prefix (e.g. "$", "¥", "€", "£", "USD ").
    let currencyPrefix: String
    if section.hasPrefix("$") || section.hasPrefix("¥") || section.hasPrefix("€") || section.hasPrefix("£") {
      currencyPrefix = String(section.prefix(1))
    } else if let quoted = section.firstMatch(of: /^"([^"]+)"/) {
      currencyPrefix = String(quoted.1)
    } else {
      currencyPrefix = ""
    }

    // Count required decimal places after `.`.
    var fractionDigits: Int?
    if let dotIdx = section.firstIndex(of: ".") {
      let afterDot = section[section.index(after: dotIdx)...]
      var count = 0
      for ch in afterDot {
        if ch == "0" || ch == "#" {
          count += 1
        } else {
          break
        }
      }
      fractionDigits = count
    }

    let formatter = NumberFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.numberStyle = .decimal
    formatter.usesGroupingSeparator = usesGrouping
    formatter.groupingSeparator = ","
    formatter.decimalSeparator = "."
    if let fractionDigits {
      formatter.minimumFractionDigits = fractionDigits
      formatter.maximumFractionDigits = fractionDigits
    } else if isPercent {
      formatter.minimumFractionDigits = 0
      formatter.maximumFractionDigits = 2
    } else if scaled.rounded() == scaled && abs(scaled) < 1e15 {
      formatter.minimumFractionDigits = 0
      formatter.maximumFractionDigits = 0
    } else {
      formatter.minimumFractionDigits = 0
      formatter.maximumFractionDigits = 4
    }

    let negative = scaled < 0
    let absFormatted = formatter.string(from: NSNumber(value: abs(scaled))) ?? String(abs(scaled))
    let sign = negative ? "-" : ""
    let suffix = isPercent ? "%" : ""
    return "\(sign)\(currencyPrefix)\(absFormatted)\(suffix)"
  }
}
