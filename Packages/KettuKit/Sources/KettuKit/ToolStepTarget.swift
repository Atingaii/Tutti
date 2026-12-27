import Foundation

/// Resolves human-readable single-line step targets for `ToolEntry`, preventing raw JSON
/// `rawInput` payloads from leaking as `{...` in compact timeline and permission rows.
public enum ToolStepTarget {
  private static let searchKeys = [
    "query", "pattern", "q", "regex", "search_query", "searchQuery",
    "search_term", "searchTerm", "keyword", "keywords", "queries", "text", "glob",
  ]
  private static let fetchKeys = ["url", "uri", "href", "link", "query"]
  private static let thinkKeys = ["summary", "title", "thought", "reasoning", "text"]
  private static let executeKeys = ["command", "cmd"]

  /// Single-line target text for a tool step row or answered-permission summary.
  ///
  /// - Parameters:
  ///   - tool: The tool call entry to summarize.
  ///   - verb: The localized base verb for file operations (used to skip redundant titles like "Read File").
  /// - Returns: A trimmed single-line target, or an empty string when the verb alone suffices.
  public static func target(for tool: ToolEntry, verb: String = "") -> String {
    switch tool.toolKind {
    case .read, .edit, .delete, .move:
      if let path = tool.locations.first?.path, !path.isEmpty {
        return (path as NSString).lastPathComponent
      }
      let trimmedTitle = singleLine(tool.title)
      if !verb.isEmpty, trimmedTitle.lowercased().hasPrefix(verb.lowercased()) {
        return ""
      }
      return trimmedTitle
    case .execute:
      if let command = resolveExecuteInput(tool.rawInput) {
        return command
      }
      return singleLine(stripLeadingRun(tool.title))
    case .search:
      return resolveSemanticTarget(rawInput: tool.rawInput, title: tool.title, keys: searchKeys)
    case .fetch:
      return resolveSemanticTarget(rawInput: tool.rawInput, title: tool.title, keys: fetchKeys)
    case .think:
      return resolveSemanticTarget(rawInput: tool.rawInput, title: tool.title, keys: thinkKeys)
    case .switchMode, .other:
      return ""
    }
  }

  /// Resolves a semantic single-line subject from `rawInput` or falls back to `title`.
  public static func semanticInputOrTitle(for tool: ToolEntry) -> String {
    switch tool.toolKind {
    case .search:
      return resolveSemanticTarget(rawInput: tool.rawInput, title: tool.title, keys: searchKeys)
    case .fetch:
      return resolveSemanticTarget(rawInput: tool.rawInput, title: tool.title, keys: fetchKeys)
    case .think:
      return resolveSemanticTarget(rawInput: tool.rawInput, title: tool.title, keys: thinkKeys)
    case .execute:
      if let command = resolveExecuteInput(tool.rawInput) {
        return command
      }
      return singleLine(stripLeadingRun(tool.title))
    case .read, .edit, .delete, .move, .switchMode, .other:
      return singleLine(tool.title)
    }
  }

  /// The query, address or thought a call's input names; nil when its input names none.
  static func semanticInput(for tool: ToolEntry) -> String? {
    switch tool.toolKind {
    case .search: resolveSemanticInput(tool.rawInput, keys: searchKeys)
    case .fetch: resolveSemanticInput(tool.rawInput, keys: fetchKeys)
    case .think: resolveSemanticInput(tool.rawInput, keys: thinkKeys)
    default: nil
    }
  }

  private static func resolveExecuteInput(_ rawInput: String?) -> String? {
    guard let raw = rawInput else { return nil }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    // Only unwrap valid JSON objects so shell command groups like `{ echo a; echo b; }` stay intact.
    if trimmed.hasPrefix("{"), let object = parseJSONObject(trimmed) {
      return extractField(from: object, keys: executeKeys, arraySeparator: " ")
    }
    let line = singleLine(raw)
    return line.isEmpty ? nil : line
  }

  private static func resolveSemanticTarget(rawInput: String?, title: String, keys: [String]) -> String {
    if let resolved = resolveSemanticInput(rawInput, keys: keys) {
      return resolved
    }
    return fallbackTitle(title, keys: keys)
  }

  private static func resolveSemanticInput(_ rawInput: String?, keys: [String]) -> String? {
    guard let raw = rawInput else { return nil }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }

    if trimmed.hasPrefix("{") {
      guard let object = parseJSONObject(trimmed) else {
        // Malformed or truncated JSON object: never expose raw `{...` in single-line step headers.
        return nil
      }
      return extractField(from: object, keys: keys, arraySeparator: ", ")
    }

    if trimmed.hasPrefix("[") {
      // Valid JSON arrays or truncated JSON object arrays fall back to `title`, while plain
      // non-JSON patterns such as `[a-z]+`, `["']`, or `[Error]` remain intact.
      if parseJSONArray(trimmed) != nil || looksLikeTruncatedJSONArray(trimmed) {
        return nil
      }
    }

    let line = singleLine(trimmed)
    return line.isEmpty ? nil : line
  }

  private static func fallbackTitle(_ title: String, keys: [String]) -> String {
    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return "" }
    if trimmed.hasPrefix("{") {
      if let object = parseJSONObject(trimmed) {
        return extractField(from: object, keys: keys, arraySeparator: ", ") ?? ""
      }
      if looksLikeTruncatedJSONObject(trimmed) {
        return ""
      }
    }
    if trimmed.hasPrefix("[") {
      if parseJSONArray(trimmed) != nil || looksLikeTruncatedJSONArray(trimmed) {
        return ""
      }
    }
    return singleLine(trimmed)
  }

  private static func parseJSONObject(_ text: String) -> [String: Any]? {
    guard let data = text.data(using: .utf8),
      let parsed = try? JSONValue.object(parsing: data) as? [String: Any]
    else { return nil }
    return parsed
  }

  private static func parseJSONArray(_ text: String) -> [Any]? {
    guard let data = text.data(using: .utf8),
      let parsed = try? JSONValue.object(parsing: data) as? [Any]
    else { return nil }
    return parsed
  }

  private static func looksLikeTruncatedJSONObject(_ trimmed: String) -> Bool {
    guard trimmed.hasPrefix("{") else { return false }
    let rest = trimmed.dropFirst().drop(while: { $0 == " " || $0 == "\t" })
    guard let first = rest.first else { return true }
    return first == "\"" || first == "\n" || first == "\r"
  }

  private static func looksLikeTruncatedJSONArray(_ trimmed: String) -> Bool {
    guard trimmed.hasPrefix("[") else { return false }
    let rest = trimmed.dropFirst().drop(while: { $0 == " " || $0 == "\t" })
    guard let first = rest.first else { return true }
    return first == "{" || first == "\n" || first == "\r"
  }

  private static func extractField(
    from object: [String: Any], keys: [String], arraySeparator: String
  ) -> String? {
    for key in keys {
      if let value = stringValue(of: object[key], arraySeparator: arraySeparator) {
        return value
      }
    }
    var normalizedMap: [String: (key: String, value: String)] = [:]
    normalizedMap.reserveCapacity(object.count)
    for (rawKey, rawValue) in object {
      guard let value = stringValue(of: rawValue, arraySeparator: arraySeparator) else { continue }
      let normalized = normalizeKey(rawKey)
      if let existing = normalizedMap[normalized] {
        if rawKey < existing.key {
          normalizedMap[normalized] = (rawKey, value)
        }
      } else {
        normalizedMap[normalized] = (rawKey, value)
      }
    }
    for key in keys {
      if let entry = normalizedMap[normalizeKey(key)] {
        return entry.value
      }
    }
    return nil
  }

  private static func normalizeKey(_ key: String) -> String {
    key.lowercased().filter { $0 != "_" && $0 != "-" }
  }

  private static func stringValue(of value: Any?, arraySeparator: String) -> String? {
    guard let value else { return nil }
    if let text = value as? String {
      let line = singleLine(text)
      return line.isEmpty ? nil : line
    }
    if let array = value as? [Any] {
      let parts = array.compactMap { item -> String? in
        guard let text = item as? String else { return nil }
        let line = singleLine(text)
        return line.isEmpty ? nil : line
      }
      return parts.isEmpty ? nil : parts.joined(separator: arraySeparator)
    }
    return nil
  }

  private static func stripLeadingRun(_ title: String) -> String {
    guard title.prefix(3).lowercased() == "run" else { return title }
    let afterRun = title.index(title.startIndex, offsetBy: 3)
    guard afterRun < title.endIndex, title[afterRun].isWhitespace else { return title }
    var rest = afterRun
    while rest < title.endIndex, title[rest].isWhitespace {
      rest = title.index(after: rest)
    }
    return String(title[rest...])
  }

  private static func singleLine(_ text: String) -> String {
    let normalized =
      text
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
    return SafeTextParsers.collapseNewlines(normalized)
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

extension ToolEntry {
  /// What the step acted on, formatted as a single line without exposing raw JSON payloads.
  public func stepTarget(verb: String = "") -> String {
    ToolStepTarget.target(for: self, verb: verb)
  }

  /// Semantic single-line subject extracted from `rawInput`, or `title` when no semantic field applies.
  public var semanticSubject: String {
    ToolStepTarget.semanticInputOrTitle(for: self)
  }
}
