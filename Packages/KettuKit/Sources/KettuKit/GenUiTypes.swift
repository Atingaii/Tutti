import Foundation

/// Current wire format version for in-session Generative Interactive UI (GenUI).
public let genUiFormatVersion = 1

/// Scalar or string-array state value stored by a GenUI card and evaluated in expressions.
public enum GenUiValue: Hashable, Sendable {
  case string(String)
  case number(Double)
  case bool(Bool)
  case null
  case stringArray([String])

  public var stringValue: String? {
    if case .string(let value) = self { return value }
    return nil
  }

  public var numberValue: Double? {
    if case .number(let value) = self { return value }
    return nil
  }

  public var boolValue: Bool? {
    if case .bool(let value) = self { return value }
    return nil
  }

  public var stringArrayValue: [String]? {
    if case .stringArray(let value) = self { return value }
    return nil
  }

  /// Truthiness matching the desktop/host evaluator (`string[]` is truthy iff non-empty).
  public var isTruthy: Bool {
    switch self {
    case .null: false
    case .bool(let value): value
    case .number(let value): value != 0 && value.isFinite
    case .string(let value): !value.isEmpty
    case .stringArray(let values): !values.isEmpty
    }
  }

  /// Coerces the value into a finite number, matching the host evaluator's `toNum`.
  public var numericCoercion: Double {
    switch self {
    case .number(let value):
      return value.isFinite ? value : 0
    case .bool(let value):
      return value ? 1 : 0
    case .string(let value):
      let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty, let parsed = Double(trimmed), parsed.isFinite else { return 0 }
      return parsed
    case .null, .stringArray:
      return 0
    }
  }

  /// Renders the value as a JavaScript-compatible display string.
  public var displayString: String {
    switch self {
    case .null: ""
    case .bool(let value): value ? "true" : "false"
    case .number(let value): Self.formatNumber(value)
    case .string(let value): value
    case .stringArray(let values): values.joined(separator: ", ")
    }
  }

  /// Formats a double without trailing `.0` for whole numbers, matching JS `String(n)`.
  public static func formatNumber(_ value: Double) -> String {
    guard value.isFinite else { return "0" }
    let normalized = value == 0 ? 0.0 : value
    if normalized.rounded(.towardZero) == normalized, abs(normalized) < 1e15,
      let intVal = Int64(exactly: normalized)
    {
      return String(intVal)
    }
    return String(normalized)
  }

  /// Converts into `JSONValue` for RPC payloads.
  public var jsonValue: JSONValue {
    switch self {
    case .null: .null
    case .bool(let value): .bool(value)
    case .number(let value):
      if value.isFinite, let intValue = Int(exactly: value) {
        .int(intValue)
      } else {
        .double(value.isFinite ? value : 0)
      }
    case .string(let value): .string(value)
    case .stringArray(let values): .array(values.map(JSONValue.string))
    }
  }

  /// Creates a `GenUiValue` from a `JSONValue`, returning `nil` for unsupported structures.
  public init?(jsonValue: JSONValue) {
    switch jsonValue {
    case .null: self = .null
    case .bool(let value): self = .bool(value)
    case .int(let value): self = .number(Double(value))
    case .double(let value):
      guard value.isFinite else { return nil }
      self = .number(value)
    case .string(let value): self = .string(value)
    case .array(let items):
      var strings: [String] = []
      strings.reserveCapacity(items.count)
      for item in items {
        guard case .string(let text) = item else { return nil }
        strings.append(text)
      }
      self = .stringArray(strings)
    case .object, .bytes:
      return nil
    }
  }
}

extension GenUiValue: Codable {
  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    if container.decodeNil() {
      self = .null
    } else if let value = try? container.decode(Bool.self) {
      self = .bool(value)
    } else if let value = try? container.decode(Int.self) {
      self = .number(Double(value))
    } else if let value = try? container.decode(Double.self) {
      self = .number(value.isFinite ? value : 0)
    } else if let value = try? container.decode(String.self) {
      self = .string(value)
    } else if let value = try? container.decode([String].self) {
      self = .stringArray(value)
    } else {
      throw DecodingError.typeMismatch(
        GenUiValue.self,
        .init(codingPath: decoder.codingPath, debugDescription: "Unsupported GenUI value type"))
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .null:
      try container.encodeNil()
    case .bool(let value):
      try container.encode(value)
    case .number(let value):
      if value.isFinite, let intValue = Int(exactly: value) {
        try container.encode(intValue)
      } else {
        try container.encode(value.isFinite ? value : 0)
      }
    case .string(let value):
      try container.encode(value)
    case .stringArray(let values):
      try container.encode(values)
    }
  }
}

/// Key-value state dictionary owned by a GenUI card.
public typealias GenUiState = [String: GenUiValue]

extension Dictionary where Key == String, Value == GenUiValue {
  /// Encodes the GenUI state dictionary into a `JSONValue.object` for host RPCs.
  public var jsonObject: JSONObject {
    mapValues(\.jsonValue)
  }

  /// Decodes a `GenUiState` from a `JSONObject`, ignoring any unsupported nested values.
  public init(genUiJSONObject object: JSONObject) {
    var result: GenUiState = [:]
    result.reserveCapacity(object.count)
    for (key, value) in object {
      if let converted = GenUiValue(jsonValue: value) {
        result[key] = converted
      }
    }
    self = result
  }
}

/// Rendering mode of a GenUI card: Tier-1 declarative spec or Tier-2 sandboxed HTML micro-app.
public enum GenUiMode: String, Codable, Hashable, Sendable {
  case spec
  case html
  case unknown

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = GenUiMode(rawValue: raw) ?? .unknown
  }
}

/// Interaction lifecycle of a GenUI card.
public enum GenUiInteraction: String, Codable, Hashable, Sendable {
  case passive
  case blocking

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = GenUiInteraction(rawValue: raw) ?? .passive
  }
}

/// Current lifecycle status of a GenUI card.
public enum GenUiStatus: String, Codable, Hashable, Sendable {
  case active
  case waiting
  case submitted
  case dismissed
  case error

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = GenUiStatus(rawValue: raw) ?? .active
  }
}

/// Semantic color tone used by GenUI display, badge, progress, callout, and chart nodes.
public enum GenUiTone: String, Codable, Hashable, Sendable {
  case neutral
  case accent
  case ok
  case warn
  case danger
  case fox

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = GenUiTone(rawValue: raw) ?? .neutral
  }
}

/// Declarative visibility or disabled predicate evaluated against card state.
public struct GenUiVisibleWhen: Codable, Hashable, Sendable {
  public var key: String
  public var eq: GenUiValue?
  public var neq: GenUiValue?
  public var truthy: Bool?
  public var inValues: [GenUiValue]?

  enum CodingKeys: String, CodingKey {
    case key, eq, neq, truthy
    case inValues = "in"
  }

  public init(
    key: String, eq: GenUiValue? = nil, neq: GenUiValue? = nil, truthy: Bool? = nil,
    inValues: [GenUiValue]? = nil
  ) {
    self.key = key
    self.eq = eq
    self.neq = neq
    self.truthy = truthy
    self.inValues = inValues
  }
}

/// Option item shared by segmented, select, radio_group, and checkbox_group inputs.
public struct GenUiOption: Codable, Hashable, Sendable {
  public var value: String
  public var label: String
  public var description: String?

  public init(value: String, label: String, description: String? = nil) {
    self.value = value
    self.label = label
    self.description = description
  }
}

// MARK: - Tier-1 Node Definitions

public struct GenUiStackNode: Codable, Hashable, Sendable {
  public enum Direction: String, Codable, Hashable, Sendable {
    case vertical, horizontal
  }
  public enum Gap: String, Codable, Hashable, Sendable {
    case sm, md, lg
  }

  public var id: String?
  public var visibleWhen: GenUiVisibleWhen?
  public var direction: Direction?
  public var gap: Gap?
  public var children: [GenUiNode]

  public init(
    id: String? = nil, visibleWhen: GenUiVisibleWhen? = nil, direction: Direction? = nil,
    gap: Gap? = nil, children: [GenUiNode]
  ) {
    self.id = id
    self.visibleWhen = visibleWhen
    self.direction = direction
    self.gap = gap
    self.children = children
  }
}

public struct GenUiGridNode: Codable, Hashable, Sendable {
  public var id: String?
  public var visibleWhen: GenUiVisibleWhen?
  public var columns: Int?
  public var children: [GenUiNode]

  public init(
    id: String? = nil, visibleWhen: GenUiVisibleWhen? = nil, columns: Int? = nil,
    children: [GenUiNode]
  ) {
    self.id = id
    self.visibleWhen = visibleWhen
    self.columns = columns
    self.children = children
  }
}

public struct GenUiTabsNode: Codable, Hashable, Sendable {
  public struct TabItem: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var label: String
    public var children: [GenUiNode]

    public init(id: String, label: String, children: [GenUiNode]) {
      self.id = id
      self.label = label
      self.children = children
    }
  }

  public var id: String?
  public var visibleWhen: GenUiVisibleWhen?
  public var defaultTab: String?
  public var tabs: [TabItem]

  public init(
    id: String? = nil, visibleWhen: GenUiVisibleWhen? = nil, defaultTab: String? = nil,
    tabs: [TabItem]
  ) {
    self.id = id
    self.visibleWhen = visibleWhen
    self.defaultTab = defaultTab
    self.tabs = tabs
  }
}

public struct GenUiSectionNode: Codable, Hashable, Sendable {
  public var id: String?
  public var visibleWhen: GenUiVisibleWhen?
  public var title: String
  public var subtitle: String?
  public var collapsible: Bool?
  public var defaultOpen: Bool?
  public var children: [GenUiNode]

  public init(
    id: String? = nil, visibleWhen: GenUiVisibleWhen? = nil, title: String,
    subtitle: String? = nil, collapsible: Bool? = nil, defaultOpen: Bool? = nil,
    children: [GenUiNode]
  ) {
    self.id = id
    self.visibleWhen = visibleWhen
    self.title = title
    self.subtitle = subtitle
    self.collapsible = collapsible
    self.defaultOpen = defaultOpen
    self.children = children
  }
}

public struct GenUiDividerNode: Codable, Hashable, Sendable {
  public var id: String?
  public var visibleWhen: GenUiVisibleWhen?

  public init(id: String? = nil, visibleWhen: GenUiVisibleWhen? = nil) {
    self.id = id
    self.visibleWhen = visibleWhen
  }
}

public struct GenUiTextNode: Codable, Hashable, Sendable {
  public enum Size: String, Codable, Hashable, Sendable {
    case sm, md, lg
  }

  public var id: String?
  public var visibleWhen: GenUiVisibleWhen?
  public var content: String
  public var size: Size?
  public var tone: GenUiTone?
  public var mono: Bool?

  public init(
    id: String? = nil, visibleWhen: GenUiVisibleWhen? = nil, content: String, size: Size? = nil,
    tone: GenUiTone? = nil, mono: Bool? = nil
  ) {
    self.id = id
    self.visibleWhen = visibleWhen
    self.content = content
    self.size = size
    self.tone = tone
    self.mono = mono
  }
}

public struct GenUiMetricNode: Codable, Hashable, Sendable {
  public var id: String?
  public var visibleWhen: GenUiVisibleWhen?
  public var label: String
  public var value: GenUiValue?
  public var expr: String?
  public var prefix: String?
  public var suffix: String?
  public var precision: Int?
  public var delta: String?
  public var deltaExpr: String?
  public var deltaTone: GenUiTone?

  public init(
    id: String? = nil, visibleWhen: GenUiVisibleWhen? = nil, label: String,
    value: GenUiValue? = nil, expr: String? = nil, prefix: String? = nil, suffix: String? = nil,
    precision: Int? = nil, delta: String? = nil, deltaExpr: String? = nil,
    deltaTone: GenUiTone? = nil
  ) {
    self.id = id
    self.visibleWhen = visibleWhen
    self.label = label
    self.value = value
    self.expr = expr
    self.prefix = prefix
    self.suffix = suffix
    self.precision = precision
    self.delta = delta
    self.deltaExpr = deltaExpr
    self.deltaTone = deltaTone
  }
}

public struct GenUiBadgeNode: Codable, Hashable, Sendable {
  public var id: String?
  public var visibleWhen: GenUiVisibleWhen?
  public var text: String
  public var tone: GenUiTone?

  public init(
    id: String? = nil, visibleWhen: GenUiVisibleWhen? = nil, text: String, tone: GenUiTone? = nil
  ) {
    self.id = id
    self.visibleWhen = visibleWhen
    self.text = text
    self.tone = tone
  }
}

public struct GenUiProgressNode: Codable, Hashable, Sendable {
  public var id: String?
  public var visibleWhen: GenUiVisibleWhen?
  public var label: String?
  public var value: Double?
  public var expr: String?
  public var max: Double?
  public var tone: GenUiTone?

  public init(
    id: String? = nil, visibleWhen: GenUiVisibleWhen? = nil, label: String? = nil,
    value: Double? = nil, expr: String? = nil, max: Double? = nil, tone: GenUiTone? = nil
  ) {
    self.id = id
    self.visibleWhen = visibleWhen
    self.label = label
    self.value = value
    self.expr = expr
    self.max = max
    self.tone = tone
  }
}

public struct GenUiKvNode: Codable, Hashable, Sendable {
  public struct Item: Codable, Hashable, Sendable {
    public var label: String
    public var value: GenUiValue?
    public var expr: String?
    public var mono: Bool?

    public init(label: String, value: GenUiValue? = nil, expr: String? = nil, mono: Bool? = nil) {
      self.label = label
      self.value = value
      self.expr = expr
      self.mono = mono
    }
  }

  public var id: String?
  public var visibleWhen: GenUiVisibleWhen?
  public var items: [Item]

  public init(id: String? = nil, visibleWhen: GenUiVisibleWhen? = nil, items: [Item]) {
    self.id = id
    self.visibleWhen = visibleWhen
    self.items = items
  }
}

public struct GenUiCalloutNode: Codable, Hashable, Sendable {
  public var id: String?
  public var visibleWhen: GenUiVisibleWhen?
  public var title: String?
  public var content: String
  public var tone: GenUiTone?

  public init(
    id: String? = nil, visibleWhen: GenUiVisibleWhen? = nil, title: String? = nil, content: String,
    tone: GenUiTone? = nil
  ) {
    self.id = id
    self.visibleWhen = visibleWhen
    self.title = title
    self.content = content
    self.tone = tone
  }
}

public struct GenUiTableNode: Codable, Hashable, Sendable {
  public struct Column: Codable, Hashable, Sendable, Identifiable {
    public var key: String
    public var label: String
    public var numeric: Bool?
    public var sortable: Bool?
    public var mono: Bool?

    public var id: String { key }

    public init(
      key: String, label: String, numeric: Bool? = nil, sortable: Bool? = nil, mono: Bool? = nil
    ) {
      self.key = key
      self.label = label
      self.numeric = numeric
      self.sortable = sortable
      self.mono = mono
    }
  }

  public struct Filter: Codable, Hashable, Sendable {
    public var label: String
    public var key: String
    public var value: GenUiValue

    public init(label: String, key: String, value: GenUiValue) {
      self.label = label
      self.key = key
      self.value = value
    }
  }

  public struct SortSpec: Codable, Hashable, Sendable {
    public var key: String
    public var desc: Bool?

    public init(key: String, desc: Bool? = nil) {
      self.key = key
      self.desc = desc
    }
  }

  public enum Selectable: String, Codable, Hashable, Sendable {
    case none, single, multi
  }

  /// Dynamic table row storing its required `id` plus arbitrary scalar cell values by column key.
  public struct Row: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var cells: [String: GenUiValue]

    public init(id: String, cells: [String: GenUiValue] = [:]) {
      self.id = id
      self.cells = cells
    }

    public init(from decoder: any Decoder) throws {
      let raw = try decoder.singleValueContainer().decode(JSONObject.self)
      self.id = raw["id"]?.stringValue ?? ""
      var parsed: [String: GenUiValue] = [:]
      parsed.reserveCapacity(raw.count)
      for (key, value) in raw where key != "id" {
        if let cell = GenUiValue(jsonValue: value) {
          parsed[key] = cell
        }
      }
      self.cells = parsed
    }

    public func encode(to encoder: any Encoder) throws {
      var object: JSONObject = cells.jsonObject
      object["id"] = .string(id)
      var container = encoder.singleValueContainer()
      try container.encode(object)
    }
  }

  public var id: String?
  public var visibleWhen: GenUiVisibleWhen?
  public var columns: [Column]
  public var rows: [Row]
  public var searchable: Bool?
  public var searchPlaceholder: String?
  public var filters: [Filter]?
  public var selectable: Selectable?
  public var bindSelection: String?
  public var defaultSort: SortSpec?

  enum CodingKeys: String, CodingKey {
    case id, visibleWhen, columns, rows, searchable, searchPlaceholder, filters, selectable
    case bindSelection, defaultSort
  }

  public init(
    id: String? = nil, visibleWhen: GenUiVisibleWhen? = nil, columns: [Column], rows: [Row],
    searchable: Bool? = nil, searchPlaceholder: String? = nil, filters: [Filter]? = nil,
    selectable: Selectable? = nil, bindSelection: String? = nil, defaultSort: SortSpec? = nil
  ) {
    self.id = id
    self.visibleWhen = visibleWhen
    self.columns = columns
    self.rows = rows
    self.searchable = searchable
    self.searchPlaceholder = searchPlaceholder
    self.filters = filters
    self.selectable = selectable
    self.bindSelection = bindSelection
    self.defaultSort = defaultSort
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decodeIfPresent(String.self, forKey: .id)
    visibleWhen = try c.decodeIfPresent(GenUiVisibleWhen.self, forKey: .visibleWhen)
    columns = try c.decode([Column].self, forKey: .columns)
    let rawRows = try c.decode([Row].self, forKey: .rows)
    // Match host normalization by synthesizing a stable id when a row omits one.
    rows = rawRows.enumerated().map { index, row in
      row.id.isEmpty ? Row(id: "row_\(index)", cells: row.cells) : row
    }
    searchable = try c.decodeIfPresent(Bool.self, forKey: .searchable)
    searchPlaceholder = try c.decodeIfPresent(String.self, forKey: .searchPlaceholder)
    filters = try c.decodeIfPresent([Filter].self, forKey: .filters)
    selectable = try c.decodeIfPresent(Selectable.self, forKey: .selectable)
    bindSelection = try c.decodeIfPresent(String.self, forKey: .bindSelection)
    defaultSort = try c.decodeIfPresent(SortSpec.self, forKey: .defaultSort)
  }
}

public struct GenUiChartNode: Codable, Hashable, Sendable {
  public enum ChartType: String, Codable, Hashable, Sendable {
    case bar, line, donut
  }

  public struct Point: Codable, Hashable, Sendable {
    public var label: String
    public var value: Double
    public var tone: GenUiTone?
    public var note: String?

    public init(label: String, value: Double, tone: GenUiTone? = nil, note: String? = nil) {
      self.label = label
      self.value = value
      self.tone = tone
      self.note = note
    }
  }

  public var id: String?
  public var visibleWhen: GenUiVisibleWhen?
  public var chartType: ChartType
  public var data: [Point]
  public var unit: String?
  public var bindSelected: String?
  public var height: Int?

  public init(
    id: String? = nil, visibleWhen: GenUiVisibleWhen? = nil, chartType: ChartType, data: [Point],
    unit: String? = nil, bindSelected: String? = nil, height: Int? = nil
  ) {
    self.id = id
    self.visibleWhen = visibleWhen
    self.chartType = chartType
    self.data = data
    self.unit = unit
    self.bindSelected = bindSelected
    self.height = height
  }
}

public struct GenUiSliderNode: Codable, Hashable, Sendable {
  public struct Mark: Codable, Hashable, Sendable {
    public var value: Double
    public var label: String

    public init(value: Double, label: String) {
      self.value = value
      self.label = label
    }
  }

  public var id: String?
  public var visibleWhen: GenUiVisibleWhen?
  public var bind: String
  public var label: String
  public var min: Double
  public var max: Double
  public var step: Double?
  public var unit: String?
  public var marks: [Mark]?

  public init(
    id: String? = nil, visibleWhen: GenUiVisibleWhen? = nil, bind: String, label: String,
    min: Double, max: Double, step: Double? = nil, unit: String? = nil, marks: [Mark]? = nil
  ) {
    self.id = id
    self.visibleWhen = visibleWhen
    self.bind = bind
    self.label = label
    self.min = min
    self.max = max
    self.step = step
    self.unit = unit
    self.marks = marks
  }
}

public struct GenUiNumberInputNode: Codable, Hashable, Sendable {
  public var id: String?
  public var visibleWhen: GenUiVisibleWhen?
  public var bind: String
  public var label: String
  public var min: Double?
  public var max: Double?
  public var step: Double?
  public var unit: String?
  public var placeholder: String?

  public init(
    id: String? = nil, visibleWhen: GenUiVisibleWhen? = nil, bind: String, label: String,
    min: Double? = nil, max: Double? = nil, step: Double? = nil, unit: String? = nil,
    placeholder: String? = nil
  ) {
    self.id = id
    self.visibleWhen = visibleWhen
    self.bind = bind
    self.label = label
    self.min = min
    self.max = max
    self.step = step
    self.unit = unit
    self.placeholder = placeholder
  }
}

public struct GenUiTextInputNode: Codable, Hashable, Sendable {
  public var id: String?
  public var visibleWhen: GenUiVisibleWhen?
  public var bind: String
  public var label: String
  public var placeholder: String?
  public var multiline: Bool?
  public var maxLength: Int?

  public init(
    id: String? = nil, visibleWhen: GenUiVisibleWhen? = nil, bind: String, label: String,
    placeholder: String? = nil, multiline: Bool? = nil, maxLength: Int? = nil
  ) {
    self.id = id
    self.visibleWhen = visibleWhen
    self.bind = bind
    self.label = label
    self.placeholder = placeholder
    self.multiline = multiline
    self.maxLength = maxLength
  }
}

public struct GenUiSwitchNode: Codable, Hashable, Sendable {
  public var id: String?
  public var visibleWhen: GenUiVisibleWhen?
  public var bind: String
  public var label: String
  public var description: String?

  public init(
    id: String? = nil, visibleWhen: GenUiVisibleWhen? = nil, bind: String, label: String,
    description: String? = nil
  ) {
    self.id = id
    self.visibleWhen = visibleWhen
    self.bind = bind
    self.label = label
    self.description = description
  }
}

public struct GenUiSegmentedNode: Codable, Hashable, Sendable {
  public var id: String?
  public var visibleWhen: GenUiVisibleWhen?
  public var bind: String
  public var label: String?
  public var options: [GenUiOption]

  public init(
    id: String? = nil, visibleWhen: GenUiVisibleWhen? = nil, bind: String, label: String? = nil,
    options: [GenUiOption]
  ) {
    self.id = id
    self.visibleWhen = visibleWhen
    self.bind = bind
    self.label = label
    self.options = options
  }
}

public struct GenUiSelectNode: Codable, Hashable, Sendable {
  public var id: String?
  public var visibleWhen: GenUiVisibleWhen?
  public var bind: String
  public var label: String
  public var options: [GenUiOption]

  public init(
    id: String? = nil, visibleWhen: GenUiVisibleWhen? = nil, bind: String, label: String,
    options: [GenUiOption]
  ) {
    self.id = id
    self.visibleWhen = visibleWhen
    self.bind = bind
    self.label = label
    self.options = options
  }
}

public struct GenUiRadioGroupNode: Codable, Hashable, Sendable {
  public var id: String?
  public var visibleWhen: GenUiVisibleWhen?
  public var bind: String
  public var label: String?
  public var options: [GenUiOption]
  public var columns: Int?

  public init(
    id: String? = nil, visibleWhen: GenUiVisibleWhen? = nil, bind: String, label: String? = nil,
    options: [GenUiOption], columns: Int? = nil
  ) {
    self.id = id
    self.visibleWhen = visibleWhen
    self.bind = bind
    self.label = label
    self.options = options
    self.columns = columns
  }
}

public struct GenUiCheckboxGroupNode: Codable, Hashable, Sendable {
  public var id: String?
  public var visibleWhen: GenUiVisibleWhen?
  public var bind: String
  public var label: String?
  public var options: [GenUiOption]

  public init(
    id: String? = nil, visibleWhen: GenUiVisibleWhen? = nil, bind: String, label: String? = nil,
    options: [GenUiOption]
  ) {
    self.id = id
    self.visibleWhen = visibleWhen
    self.bind = bind
    self.label = label
    self.options = options
  }
}

public struct GenUiDatePickerNode: Codable, Hashable, Sendable {
  public var id: String?
  public var visibleWhen: GenUiVisibleWhen?
  public var bind: String
  public var label: String
  public var min: String?
  public var max: String?

  public init(
    id: String? = nil, visibleWhen: GenUiVisibleWhen? = nil, bind: String, label: String,
    min: String? = nil, max: String? = nil
  ) {
    self.id = id
    self.visibleWhen = visibleWhen
    self.bind = bind
    self.label = label
    self.min = min
    self.max = max
  }
}

public struct GenUiButtonNode: Codable, Hashable, Sendable {
  public enum Variant: String, Codable, Hashable, Sendable {
    case primary, subtle, ghost, danger
  }
  public enum Behavior: String, Codable, Hashable, Sendable {
    case submit, reset, copy
  }

  public var id: String?
  public var visibleWhen: GenUiVisibleWhen?
  public var actionId: String
  public var label: String
  public var variant: Variant?
  public var behavior: Behavior?
  public var copyText: String?
  public var copyExpr: String?
  public var summaryTemplate: String?
  public var disabledWhen: GenUiVisibleWhen?

  public init(
    id: String? = nil, visibleWhen: GenUiVisibleWhen? = nil, actionId: String, label: String,
    variant: Variant? = nil, behavior: Behavior? = nil, copyText: String? = nil,
    copyExpr: String? = nil, summaryTemplate: String? = nil, disabledWhen: GenUiVisibleWhen? = nil
  ) {
    self.id = id
    self.visibleWhen = visibleWhen
    self.actionId = actionId
    self.label = label
    self.variant = variant
    self.behavior = behavior
    self.copyText = copyText
    self.copyExpr = copyExpr
    self.summaryTemplate = summaryTemplate
    self.disabledWhen = disabledWhen
  }
}

/// Discriminated union of all 23 Tier-1 GenUI declarative nodes plus graceful degradation for
/// unknown future node types.
public indirect enum GenUiNode: Codable, Hashable, Sendable {
  case stack(GenUiStackNode)
  case grid(GenUiGridNode)
  case tabs(GenUiTabsNode)
  case section(GenUiSectionNode)
  case divider(GenUiDividerNode)
  case text(GenUiTextNode)
  case metric(GenUiMetricNode)
  case badge(GenUiBadgeNode)
  case progress(GenUiProgressNode)
  case kv(GenUiKvNode)
  case callout(GenUiCalloutNode)
  case table(GenUiTableNode)
  case chart(GenUiChartNode)
  case slider(GenUiSliderNode)
  case numberInput(GenUiNumberInputNode)
  case textInput(GenUiTextInputNode)
  case toggle(GenUiSwitchNode)
  case segmented(GenUiSegmentedNode)
  case select(GenUiSelectNode)
  case radioGroup(GenUiRadioGroupNode)
  case checkboxGroup(GenUiCheckboxGroupNode)
  case datePicker(GenUiDatePickerNode)
  case button(GenUiButtonNode)
  /// Graceful fallback for unknown future node types so decoding never drops the whole card.
  case unknown(type: String, id: String?, visibleWhen: GenUiVisibleWhen?)

  public var id: String? {
    switch self {
    case .stack(let n): n.id
    case .grid(let n): n.id
    case .tabs(let n): n.id
    case .section(let n): n.id
    case .divider(let n): n.id
    case .text(let n): n.id
    case .metric(let n): n.id
    case .badge(let n): n.id
    case .progress(let n): n.id
    case .kv(let n): n.id
    case .callout(let n): n.id
    case .table(let n): n.id
    case .chart(let n): n.id
    case .slider(let n): n.id
    case .numberInput(let n): n.id
    case .textInput(let n): n.id
    case .toggle(let n): n.id
    case .segmented(let n): n.id
    case .select(let n): n.id
    case .radioGroup(let n): n.id
    case .checkboxGroup(let n): n.id
    case .datePicker(let n): n.id
    case .button(let n): n.id
    case .unknown(_, let id, _): id
    }
  }

  public var visibleWhen: GenUiVisibleWhen? {
    switch self {
    case .stack(let n): n.visibleWhen
    case .grid(let n): n.visibleWhen
    case .tabs(let n): n.visibleWhen
    case .section(let n): n.visibleWhen
    case .divider(let n): n.visibleWhen
    case .text(let n): n.visibleWhen
    case .metric(let n): n.visibleWhen
    case .badge(let n): n.visibleWhen
    case .progress(let n): n.visibleWhen
    case .kv(let n): n.visibleWhen
    case .callout(let n): n.visibleWhen
    case .table(let n): n.visibleWhen
    case .chart(let n): n.visibleWhen
    case .slider(let n): n.visibleWhen
    case .numberInput(let n): n.visibleWhen
    case .textInput(let n): n.visibleWhen
    case .toggle(let n): n.visibleWhen
    case .segmented(let n): n.visibleWhen
    case .select(let n): n.visibleWhen
    case .radioGroup(let n): n.visibleWhen
    case .checkboxGroup(let n): n.visibleWhen
    case .datePicker(let n): n.visibleWhen
    case .button(let n): n.visibleWhen
    case .unknown(_, _, let visibleWhen): visibleWhen
    }
  }

  public var typeName: String {
    switch self {
    case .stack: "stack"
    case .grid: "grid"
    case .tabs: "tabs"
    case .section: "section"
    case .divider: "divider"
    case .text: "text"
    case .metric: "metric"
    case .badge: "badge"
    case .progress: "progress"
    case .kv: "kv"
    case .callout: "callout"
    case .table: "table"
    case .chart: "chart"
    case .slider: "slider"
    case .numberInput: "number_input"
    case .textInput: "text_input"
    case .toggle: "switch"
    case .segmented: "segmented"
    case .select: "select"
    case .radioGroup: "radio_group"
    case .checkboxGroup: "checkbox_group"
    case .datePicker: "date_picker"
    case .button: "button"
    case .unknown(let type, _, _): type
    }
  }

  enum CodingKeys: String, CodingKey {
    case type, id, visibleWhen
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let type = (try? container.decode(String.self, forKey: .type)) ?? ""
    let id = try? container.decodeIfPresent(String.self, forKey: .id)
    let visibleWhen = try? container.decodeIfPresent(GenUiVisibleWhen.self, forKey: .visibleWhen)

    func decodeNode<T: Decodable>(_ wrap: (T) -> GenUiNode) -> GenUiNode {
      (try? T(from: decoder)).map(wrap) ?? .unknown(type: type, id: id, visibleWhen: visibleWhen)
    }

    switch type {
    case "stack": self = decodeNode(GenUiNode.stack)
    case "grid": self = decodeNode(GenUiNode.grid)
    case "tabs": self = decodeNode(GenUiNode.tabs)
    case "section": self = decodeNode(GenUiNode.section)
    case "divider": self = decodeNode(GenUiNode.divider)
    case "text": self = decodeNode(GenUiNode.text)
    case "metric": self = decodeNode(GenUiNode.metric)
    case "badge": self = decodeNode(GenUiNode.badge)
    case "progress": self = decodeNode(GenUiNode.progress)
    case "kv": self = decodeNode(GenUiNode.kv)
    case "callout": self = decodeNode(GenUiNode.callout)
    case "table": self = decodeNode(GenUiNode.table)
    case "chart": self = decodeNode(GenUiNode.chart)
    case "slider": self = decodeNode(GenUiNode.slider)
    case "number_input": self = decodeNode(GenUiNode.numberInput)
    case "text_input": self = decodeNode(GenUiNode.textInput)
    case "switch": self = decodeNode(GenUiNode.toggle)
    case "segmented": self = decodeNode(GenUiNode.segmented)
    case "select": self = decodeNode(GenUiNode.select)
    case "radio_group": self = decodeNode(GenUiNode.radioGroup)
    case "checkbox_group": self = decodeNode(GenUiNode.checkboxGroup)
    case "date_picker": self = decodeNode(GenUiNode.datePicker)
    case "button": self = decodeNode(GenUiNode.button)
    default: self = .unknown(type: type, id: id, visibleWhen: visibleWhen)
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(typeName, forKey: .type)
    switch self {
    case .stack(let n): try n.encode(to: encoder)
    case .grid(let n): try n.encode(to: encoder)
    case .tabs(let n): try n.encode(to: encoder)
    case .section(let n): try n.encode(to: encoder)
    case .divider(let n): try n.encode(to: encoder)
    case .text(let n): try n.encode(to: encoder)
    case .metric(let n): try n.encode(to: encoder)
    case .badge(let n): try n.encode(to: encoder)
    case .progress(let n): try n.encode(to: encoder)
    case .kv(let n): try n.encode(to: encoder)
    case .callout(let n): try n.encode(to: encoder)
    case .table(let n): try n.encode(to: encoder)
    case .chart(let n): try n.encode(to: encoder)
    case .slider(let n): try n.encode(to: encoder)
    case .numberInput(let n): try n.encode(to: encoder)
    case .textInput(let n): try n.encode(to: encoder)
    case .toggle(let n): try n.encode(to: encoder)
    case .segmented(let n): try n.encode(to: encoder)
    case .select(let n): try n.encode(to: encoder)
    case .radioGroup(let n): try n.encode(to: encoder)
    case .checkboxGroup(let n): try n.encode(to: encoder)
    case .datePicker(let n): try n.encode(to: encoder)
    case .button(let n): try n.encode(to: encoder)
    case .unknown(_, let id, let visibleWhen):
      try container.encodeIfPresent(id, forKey: .id)
      try container.encodeIfPresent(visibleWhen, forKey: .visibleWhen)
    }
  }
}

// MARK: - Spec, Submission, Entry, and RPC Results

public struct GenUiFooter: Codable, Hashable, Sendable {
  public var summaryTemplate: String?
  public var actions: [GenUiButtonNode]?

  public init(summaryTemplate: String? = nil, actions: [GenUiButtonNode]? = nil) {
    self.summaryTemplate = summaryTemplate
    self.actions = actions
  }
}

public struct GenUiSpec: Codable, Hashable, Sendable {
  public var format: Int?
  public var subtitle: String?
  public var body: [GenUiNode]
  public var footer: GenUiFooter?

  public init(
    format: Int? = genUiFormatVersion, subtitle: String? = nil, body: [GenUiNode],
    footer: GenUiFooter? = nil
  ) {
    self.format = format
    self.subtitle = subtitle
    self.body = body
    self.footer = footer
  }
}

public struct GenUiSubmission: Codable, Hashable, Sendable {
  public var action: String
  public var label: String?
  public var summary: String?
  public var state: GenUiState
  public var payload: GenUiState?
  public var submittedAt: Double

  enum CodingKeys: String, CodingKey {
    case action, label, summary, state, payload, submittedAt
  }

  public init(
    action: String, label: String? = nil, summary: String? = nil, state: GenUiState = [:],
    payload: GenUiState? = nil, submittedAt: Double
  ) {
    self.action = action
    self.label = label
    self.summary = summary
    self.state = state
    self.payload = payload
    self.submittedAt = submittedAt
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    action = try c.decode(String.self, forKey: .action)
    label = try c.decodeIfPresent(String.self, forKey: .label)
    summary = try c.decodeIfPresent(String.self, forKey: .summary)
    state = (try? c.decodeIfPresent(GenUiState.self, forKey: .state)) ?? [:]
    payload = try? c.decodeIfPresent(GenUiState.self, forKey: .payload)
    submittedAt = (try? c.decode(Double.self, forKey: .submittedAt)) ?? 0
  }
}

/// An in-session Generative Interactive UI (GenUI) card created or updated by `render_ui`.
public struct GenUiEntry: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var format: Int
  public var mode: GenUiMode
  public var title: String
  public var interaction: GenUiInteraction
  public var status: GenUiStatus
  /// Declarative Tier-1 spec when `mode == .spec`.
  public var spec: GenUiSpec?
  /// Sandboxed Tier-2 inline HTML micro-app when `mode == .html`.
  public var html: String?
  /// Optional initial viewport height in points/pixels (160..680) for `mode == .html`.
  public var height: Int?
  /// Versioned artifact id once promoted via `genui.promote`.
  public var artifactId: String?
  public var state: GenUiState
  public var initialState: GenUiState?
  public var submission: GenUiSubmission?
  public var fallbackMarkdown: String?
  public var device: FromDevice?
  public var after: String?
  public var at: Double?

  enum CodingKeys: String, CodingKey {
    case id, format, mode, title, interaction, status, spec, html, height, artifactId
    case state, initialState, submission, fallbackMarkdown, device, after, at
  }

  public init(
    id: String, format: Int = genUiFormatVersion, mode: GenUiMode = .spec, title: String,
    interaction: GenUiInteraction = .passive, status: GenUiStatus = .active,
    spec: GenUiSpec? = nil, html: String? = nil, height: Int? = nil, artifactId: String? = nil,
    state: GenUiState = [:], initialState: GenUiState? = nil, submission: GenUiSubmission? = nil,
    fallbackMarkdown: String? = nil, device: FromDevice? = nil, after: String? = nil,
    at: Double? = nil
  ) {
    self.id = id
    self.format = format
    self.mode = mode
    self.title = title
    self.interaction = interaction
    self.status = status
    self.spec = spec
    self.html = html
    self.height = height
    self.artifactId = artifactId
    self.state = state
    self.initialState = initialState
    self.submission = submission
    self.fallbackMarkdown = fallbackMarkdown
    self.device = device
    self.after = after
    self.at = at
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    format = (try? c.decodeIfPresent(Int.self, forKey: .format)) ?? genUiFormatVersion
    mode = (try? c.decodeIfPresent(GenUiMode.self, forKey: .mode)) ?? .spec
    title = try c.decode(String.self, forKey: .title)
    interaction = (try? c.decodeIfPresent(GenUiInteraction.self, forKey: .interaction)) ?? .passive
    status = (try? c.decodeIfPresent(GenUiStatus.self, forKey: .status)) ?? .active
    spec = try c.decodeIfPresent(GenUiSpec.self, forKey: .spec)
    html = try c.decodeIfPresent(String.self, forKey: .html)
    if let intHeight = try? c.decodeIfPresent(Int.self, forKey: .height) {
      height = intHeight
    } else if let doubleHeight = try? c.decodeIfPresent(Double.self, forKey: .height) {
      height = GeometrySafety.finiteInt(doubleHeight, rounding: .toNearestOrAwayFromZero)
    } else {
      height = nil
    }
    artifactId = try c.decodeIfPresent(String.self, forKey: .artifactId)
    state = (try? c.decodeIfPresent(GenUiState.self, forKey: .state)) ?? [:]
    initialState = try? c.decodeIfPresent(GenUiState.self, forKey: .initialState)
    submission = try? c.decodeIfPresent(GenUiSubmission.self, forKey: .submission)
    fallbackMarkdown = try c.decodeIfPresent(String.self, forKey: .fallbackMarkdown)
    device = try? c.decodeIfPresent(FromDevice.self, forKey: .device)
    after = try c.decodeIfPresent(String.self, forKey: .after)
    at = try c.decodeIfPresent(Double.self, forKey: .at)
  }

  /// Whether the card is in a terminal settled state (submitted or dismissed).
  public var isSettled: Bool {
    status == .submitted || status == .dismissed
  }
}

/// Response returned by `genui.promote` after saving an inline GenUI card as a versioned artifact.
public struct GenUiPromoteResult: Codable, Hashable, Sendable {
  public var artifactId: String
  public var version: Int

  public init(artifactId: String, version: Int) {
    self.artifactId = artifactId
    self.version = version
  }
}
