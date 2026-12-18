import Foundation

// A library MCP server's tools that changed since the user accepted them, as the agent host keeps
// them (`McpToolChanges`, `McpToolDiff` in its `mcp-insight`): what Kettu does about them, each
// change as accepted and as listed now, and accepting the ones the user checks.

/// How a server's tools differ from those the user accepted; the host sends none when they do not.
public struct McpToolChanges: Codable, Hashable, Sendable {
  /// What Kettu does about a change: holds it back until accepted, only notes it for a trusted
  /// source, or only notes it for a server each agent runs itself, which Kettu cannot hold back.
  public enum Guard: String, Codable, Hashable, Sendable {
    case hold, note
    case byAgent = "by-agent"
  }

  public var serverId: String
  public var guardKind: Guard
  public var added: [String]
  public var changed: [String]
  /// Gone from the server: shown with the rest, never waiting to be accepted.
  public var removed: [String]
  /// When the server first listed something not accepted, in the host's milliseconds.
  public var since: Double

  enum CodingKeys: String, CodingKey {
    case serverId, added, changed, removed, since
    case guardKind = "guard"
  }

  public init(
    serverId: String, guardKind: Guard, added: [String], changed: [String], removed: [String], since: Double
  ) {
    self.serverId = serverId
    self.guardKind = guardKind
    self.added = added
    self.changed = changed
    self.removed = removed
    self.since = since
  }

  /// How many tools wait to be accepted: the new ones and the changed ones.
  public var count: Int { added.count + changed.count }

  /// Tools wait to be accepted and agents do not get them until then.
  public var holds: Bool { guardKind == .hold && count > 0 }
}

/// A tool's description and parameters, as accepted or as the server lists it now.
public struct McpToolDefinition: Codable, Hashable, Sendable {
  public var name: String
  public var description: String?
  /// Its JSON schema, as the server gives it.
  public var inputSchema: JSONValue?

  public init(name: String, description: String? = nil, inputSchema: JSONValue? = nil) {
    self.name = name
    self.description = description
    self.inputSchema = inputSchema
  }
}

/// One tool's change for the review sheet: no `before` for a new tool, no `after` for a gone one.
public struct McpToolDiff: Codable, Hashable, Sendable, Identifiable {
  public enum Kind: String, Codable, Hashable, Sendable { case added, changed, removed }

  public var name: String
  public var kind: Kind
  public var before: McpToolDefinition?
  public var after: McpToolDefinition?

  public var id: String { name }

  public init(name: String, kind: Kind, before: McpToolDefinition?, after: McpToolDefinition?) {
    self.name = name
    self.kind = kind
    self.before = before
    self.after = after
  }

  /// One line of what changed: taken out, or put in.
  public struct Line: Hashable, Sendable {
    public var added: Bool
    public var text: String

    public init(added: Bool, text: String) {
      self.added = added
      self.text = text
    }
  }

  /// The description as it was and as it is, when it changed or the tool is new; empty otherwise.
  public var descriptionLines: [Line] {
    guard kind != .removed else { return [] }
    let old = before?.description ?? ""
    let new = after?.description ?? ""
    guard kind == .added || old != new else { return [] }
    var lines: [Line] = []
    if kind != .added, !old.isEmpty { lines.append(Line(added: false, text: old)) }
    if !new.isEmpty { lines.append(Line(added: true, text: new)) }
    return lines
  }

  /// The parameters that changed, each as `name: type`: a new tool's on one line, then for a
  /// changed tool each parameter taken out, put in or of another type, by name.
  public var parameterLines: [Line] {
    switch kind {
    case .removed: return []
    case .added:
      let now = Self.parameters(after?.inputSchema)
      guard !now.isEmpty else { return [] }
      return [Line(added: true, text: now.map { "\($0.name): \($0.type)" }.joined(separator: ", "))]
    case .changed:
      let was = Dictionary(
        Self.parameters(before?.inputSchema).map { ($0.name, $0.type) }, uniquingKeysWith: { a, _ in a })
      let now = Dictionary(
        Self.parameters(after?.inputSchema).map { ($0.name, $0.type) }, uniquingKeysWith: { a, _ in a })
      var lines: [Line] = []
      for name in Set(was.keys).union(now.keys).sorted() {
        let old = was[name]
        let new = now[name]
        guard old != new else { continue }
        if let old { lines.append(Line(added: false, text: "\(name): \(old)")) }
        if let new { lines.append(Line(added: true, text: "\(name): \(new)")) }
      }
      return lines
    }
  }

  /// A schema's top-level properties with their types, by name.
  static func parameters(_ schema: JSONValue?) -> [(name: String, type: String)] {
    guard let properties = schema?["properties"]?.objectValue else { return [] }
    return properties.keys.sorted().map { ($0, typeText(properties[$0])) }
  }

  /// A property's type as it reads: its enum's values, its type or types, an array's items, or
  /// the alternatives of `anyOf` and `oneOf`.
  static func typeText(_ schema: JSONValue?) -> String {
    guard let schema, schema.objectValue != nil else { return "any" }
    if case .array(let values)? = schema["enum"], !values.isEmpty {
      return values.map(literal).joined(separator: " | ")
    }
    if let value = schema["const"] { return literal(value) }
    for key in ["anyOf", "oneOf"] {
      if case .array(let options)? = schema[key], !options.isEmpty {
        return options.map { typeText($0) }.joined(separator: " | ")
      }
    }
    if let ref = schema["$ref"]?.stringValue { return ref.split(separator: "/").last.map(String.init) ?? ref }
    switch schema["type"] {
    case .string("array")?: return "\(typeText(schema["items"]))[]"
    case .string(let type)?: return type
    case .array(let types)?: return types.compactMap(\.stringValue).joined(separator: " | ")
    default: return schema["properties"] != nil ? "object" : "any"
    }
  }

  private static func literal(_ value: JSONValue) -> String {
    switch value {
    case .string(let text): "\"\(text)\""
    case .int(let number): String(number)
    case .double(let number): String(number)
    case .bool(let flag): String(flag)
    case .null: "null"
    default: "…"
    }
  }
}

/// A library server's tools changed or were accepted: the host's `market.mcpToolsChanged` event.
public struct McpToolsChange: Hashable, Sendable {
  public var serverId: String
  /// Nil once nothing differs from what the user accepted.
  public var changes: McpToolChanges?

  public init?(event: JSONValue) {
    guard event["type"]?.stringValue == "market.mcpToolsChanged", let id = event["serverId"]?.stringValue else {
      return nil
    }
    serverId = id
    if let raw = event["changes"], raw != .null {
      guard let changes = try? raw.decode(as: McpToolChanges.self) else { return nil }
      self.changes = changes
    } else {
      changes = nil
    }
  }
}

extension HostClient {
  /// How each library server's tools differ from those the user accepted, for those that do.
  public func mcpToolChanges() async throws -> [McpToolChanges] { try await call("market.mcpToolChanges") }

  /// One server's changed tools as accepted and as listed now.
  public func mcpToolDiff(serverId: String) async throws -> [McpToolDiff] {
    try await call("market.mcpToolDiff", ["serverId": .string(serverId)])
  }

  /// Accepts these tools as the server lists them now; the rest stay held back.
  public func acceptMcpTools(serverId: String, names: [String]) async throws {
    try await send(
      "market.acceptMcpTools", ["serverId": .string(serverId), "names": .array(names.map(JSONValue.string))])
  }
}
