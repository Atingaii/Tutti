import Foundation

// Format-1 plugin views matching `src/shared/plugin-views.ts`: plugins declare views in their
// manifest and their script responds with declarative list, detail, form, or action content that
// Kettu renders natively.

public enum PluginViewTone: String, Codable, Hashable, Sendable {
  case neutral, info, success, warning, danger

  public init(rawOrNeutral raw: String?) {
    self = raw.flatMap(PluginViewTone.init(rawValue:)) ?? .neutral
  }

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = PluginViewTone(rawValue: raw) ?? .neutral
  }
}

extension PluginViewBadge {
  public var parsedTone: PluginViewTone { PluginViewTone(rawOrNeutral: tone) }
}

extension PluginViewError {
  public static func make(code: String, detail: String? = nil) -> PluginViewError {
    PluginViewError(code: code, detail: detail)
  }

  public var parsedCode: PluginViewErrorCode { PluginViewErrorCode(rawValue: code) ?? .other }
}

public struct PluginViewOpenTarget: Codable, Hashable, Sendable {
  public var view: String
  public var params: [String: String]?

  public init(view: String, params: [String: String]? = nil) {
    self.view = view
    self.params = params
  }
}

public struct PluginViewAction: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var label: String
  public var icon: String?
  public var description: String?
  public var primary: Bool?
  public var destructive: Bool?
  public var confirm: String?
  public var disabled: Bool?
  public var open: PluginViewOpenTarget?

  public init(
    id: String, label: String, icon: String? = nil, description: String? = nil, primary: Bool? = nil,
    destructive: Bool? = nil, confirm: String? = nil, disabled: Bool? = nil, open: PluginViewOpenTarget? = nil
  ) {
    self.id = id
    self.label = label
    self.icon = icon
    self.description = description
    self.primary = primary
    self.destructive = destructive
    self.confirm = confirm
    self.disabled = disabled
    self.open = open
  }
}

public struct PluginViewRow: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var title: String
  public var subtitle: String?
  public var mono: Bool?
  public var icon: String?
  public var badges: [PluginViewBadge]?
  public var end: String?
  public var actions: [PluginViewAction]?

  public init(
    id: String, title: String, subtitle: String? = nil, mono: Bool? = nil, icon: String? = nil,
    badges: [PluginViewBadge]? = nil, end: String? = nil, actions: [PluginViewAction]? = nil
  ) {
    self.id = id
    self.title = title
    self.subtitle = subtitle
    self.mono = mono
    self.icon = icon
    self.badges = badges
    self.end = end
    self.actions = actions
  }
}

public struct PluginViewEmptyState: Codable, Hashable, Sendable {
  public var title: String
  public var description: String?

  public init(title: String, description: String? = nil) {
    self.title = title
    self.description = description
  }
}

public struct PluginListContent: Codable, Hashable, Sendable {
  public var scope: [String]?
  public var actions: [PluginViewAction]?
  public var rows: [PluginViewRow]
  public var truncated: Bool?
  public var empty: PluginViewEmptyState?

  public init(
    scope: [String]? = nil, actions: [PluginViewAction]? = nil, rows: [PluginViewRow],
    truncated: Bool? = nil, empty: PluginViewEmptyState? = nil
  ) {
    self.scope = scope
    self.actions = actions
    self.rows = rows
    self.truncated = truncated
    self.empty = empty
  }
}

public struct PluginDetailContent: Codable, Hashable, Sendable {
  public var scope: [String]?
  public var actions: [PluginViewAction]?
  public var title: String?
  public var subtitle: String?
  public var icon: String?
  public var badges: [PluginViewBadge]?
  public var fields: [PluginViewField]?
  public var body: String?

  public init(
    scope: [String]? = nil, actions: [PluginViewAction]? = nil, title: String? = nil, subtitle: String? = nil,
    icon: String? = nil, badges: [PluginViewBadge]? = nil, fields: [PluginViewField]? = nil, body: String? = nil
  ) {
    self.scope = scope
    self.actions = actions
    self.title = title
    self.subtitle = subtitle
    self.icon = icon
    self.badges = badges
    self.fields = fields
    self.body = body
  }
}

public enum PluginFormValue: Hashable, Sendable, Codable {
  case bool(Bool)
  case string(String)

  public var json: JSONValue {
    switch self {
    case .bool(let v): .bool(v)
    case .string(let v): .string(v)
    }
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.singleValueContainer()
    if let b = try? c.decode(Bool.self) {
      self = .bool(b)
    } else {
      self = .string(try c.decode(String.self))
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.singleValueContainer()
    switch self {
    case .bool(let v): try c.encode(v)
    case .string(let v): try c.encode(v)
    }
  }
}

public struct PluginFormChoiceOption: Codable, Hashable, Sendable {
  public var value: String
  public var label: String

  public init(value: String, label: String) {
    self.value = value
    self.label = label
  }
}

public enum PluginFormField: Hashable, Sendable, Identifiable, Codable {
  case toggle(key: String, label: String, description: String?, value: Bool)
  case choice(key: String, label: String, description: String?, options: [PluginFormChoiceOption], value: String)
  case text(
    key: String, label: String, description: String?, value: String, placeholder: String?, maxLength: Int,
    required: Bool)

  public var id: String { key }

  public var key: String {
    switch self {
    case .toggle(let k, _, _, _), .choice(let k, _, _, _, _), .text(let k, _, _, _, _, _, _): k
    }
  }

  public var defaultValue: PluginFormValue {
    switch self {
    case .toggle(_, _, _, let v): .bool(v)
    case .choice(_, _, _, _, let v): .string(v)
    case .text(_, _, _, let v, _, _, _): .string(v)
    }
  }

  private enum Keys: String, CodingKey {
    case type, key, label, description, value, options, placeholder, maxLength, required
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    let type = try c.decode(String.self, forKey: .type)
    let key = try c.decode(String.self, forKey: .key)
    let label = try c.decode(String.self, forKey: .label)
    let description = try c.decodeIfPresent(String.self, forKey: .description)
    switch type {
    case "switch":
      self = .toggle(key: key, label: label, description: description, value: try c.decode(Bool.self, forKey: .value))
    case "choice":
      self = .choice(
        key: key, label: label, description: description,
        options: try c.decode([PluginFormChoiceOption].self, forKey: .options),
        value: try c.decode(String.self, forKey: .value))
    default:
      self = .text(
        key: key, label: label, description: description,
        value: try c.decodeIfPresent(String.self, forKey: .value) ?? "",
        placeholder: try c.decodeIfPresent(String.self, forKey: .placeholder),
        maxLength: try c.decodeIfPresent(Int.self, forKey: .maxLength) ?? 500,
        required: try c.decodeIfPresent(Bool.self, forKey: .required) ?? false)
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: Keys.self)
    switch self {
    case .toggle(let key, let label, let description, let value):
      try c.encode("switch", forKey: .type)
      try c.encode(key, forKey: .key)
      try c.encode(label, forKey: .label)
      try c.encodeIfPresent(description, forKey: .description)
      try c.encode(value, forKey: .value)
    case .choice(let key, let label, let description, let options, let value):
      try c.encode("choice", forKey: .type)
      try c.encode(key, forKey: .key)
      try c.encode(label, forKey: .label)
      try c.encodeIfPresent(description, forKey: .description)
      try c.encode(options, forKey: .options)
      try c.encode(value, forKey: .value)
    case .text(let key, let label, let description, let value, let placeholder, let maxLength, let required):
      try c.encode("text", forKey: .type)
      try c.encode(key, forKey: .key)
      try c.encode(label, forKey: .label)
      try c.encodeIfPresent(description, forKey: .description)
      try c.encode(value, forKey: .value)
      try c.encodeIfPresent(placeholder, forKey: .placeholder)
      try c.encode(maxLength, forKey: .maxLength)
      try c.encode(required, forKey: .required)
    }
  }
}

public struct PluginFormContent: Codable, Hashable, Sendable {
  public var scope: [String]?
  public var actions: [PluginViewAction]?
  public var fields: [PluginFormField]
  public var submit: PluginViewAction

  public init(
    scope: [String]? = nil, actions: [PluginViewAction]? = nil, fields: [PluginFormField], submit: PluginViewAction
  ) {
    self.scope = scope
    self.actions = actions
    self.fields = fields
    self.submit = submit
  }
}

public struct PluginActionsContent: Codable, Hashable, Sendable {
  public var scope: [String]?
  public var text: String?
  public var actions: [PluginViewAction]

  public init(scope: [String]? = nil, text: String? = nil, actions: [PluginViewAction]) {
    self.scope = scope
    self.text = text
    self.actions = actions
  }
}

public enum PluginViewContent: Codable, Hashable, Sendable {
  case list(PluginListContent)
  case detail(PluginDetailContent)
  case form(PluginFormContent)
  case actions(PluginActionsContent)
  case unsupported(kind: String)

  public var scope: [String] {
    switch self {
    case .list(let c): c.scope ?? []
    case .detail(let c): c.scope ?? []
    case .form(let c): c.scope ?? []
    case .actions(let c): c.scope ?? []
    case .unsupported: []
    }
  }

  private enum Keys: String, CodingKey { case kind }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    let kind = try c.decode(String.self, forKey: .kind)
    switch kind {
    case "list": self = .list(try PluginListContent(from: decoder))
    case "detail": self = .detail(try PluginDetailContent(from: decoder))
    case "form": self = .form(try PluginFormContent(from: decoder))
    case "actions": self = .actions(try PluginActionsContent(from: decoder))
    default: self = .unsupported(kind: kind)
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: Keys.self)
    switch self {
    case .list(let content):
      try c.encode("list", forKey: .kind)
      try content.encode(to: encoder)
    case .detail(let content):
      try c.encode("detail", forKey: .kind)
      try content.encode(to: encoder)
    case .form(let content):
      try c.encode("form", forKey: .kind)
      try content.encode(to: encoder)
    case .actions(let content):
      try c.encode("actions", forKey: .kind)
      try content.encode(to: encoder)
    case .unsupported(let kind):
      try c.encode(kind, forKey: .kind)
    }
  }
}

public enum PluginViewErrorCode: String, Codable, Hashable, Sendable {
  case notFound = "not_found"
  case disabled
  case crashed
  case timeout
  case unavailable
  case failed
  case invalid
  case requestFailed = "request_failed"
  case other

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = PluginViewErrorCode(rawValue: raw) ?? .other
  }
}

public struct PluginViewResult: Codable, Hashable, Sendable {
  public var ok: Bool
  public var view: PluginViewContent?
  public var error: PluginViewError?

  public init(ok: Bool, view: PluginViewContent? = nil, error: PluginViewError? = nil) {
    self.ok = ok
    self.view = view
    self.error = error
  }
}

public struct PluginViewActionResult: Codable, Hashable, Sendable {
  public var ok: Bool
  public var notice: String?
  public var open: PluginViewOpenTarget?
  public var error: PluginViewError?

  public init(ok: Bool, notice: String? = nil, open: PluginViewOpenTarget? = nil, error: PluginViewError? = nil) {
    self.ok = ok
    self.notice = notice
    self.open = open
    self.error = error
  }
}

/// Identifies a plugin's session panel view by `"<pluginId>/<viewId>"`.
public struct PluginPanelID: Hashable, Sendable {
  public var pluginId: String
  public var viewId: String

  public var rawValue: String { "\(pluginId)/\(viewId)" }

  public init(pluginId: String, viewId: String) {
    self.pluginId = pluginId
    self.viewId = viewId
  }

  public init?(rawValue: String) {
    guard let slash = rawValue.firstIndex(of: "/"), slash > rawValue.startIndex else { return nil }
    let plugin = String(rawValue[..<slash])
    let view = String(rawValue[rawValue.index(after: slash)...])
    guard !plugin.isEmpty, !view.isEmpty else { return nil }
    self.pluginId = plugin
    self.viewId = view
  }
}
