import Foundation

/// A computer reference parsed from a sent user message's trailing `Referenced computer(s)` block.
public struct HostMentionRef: Equatable, Hashable, Sendable {
  /// Draft-local token id referenced by `[[host:<id>]]` in the restored display text.
  public let id: String
  /// Target host id from the sending session's perspective, or `nil` when `host` is `local`.
  public let hostId: String?
  /// Display name shown on the inline computer chip.
  public let name: String
  /// Raw Node `process.platform` string (e.g. `"darwin"`, `"win32"`, `"linux"`).
  public let platform: String
  /// Original reported hostname when distinct from `name`.
  public let hostName: String?
  /// Connection state captured when referenced (`online`, `standby`, `offline`, `connecting`).
  public let status: String?

  public init(
    id: String,
    hostId: String?,
    name: String,
    platform: String,
    hostName: String? = nil,
    status: String? = nil
  ) {
    self.id = id
    self.hostId = hostId
    self.name = name
    self.platform = platform
    self.hostName = hostName
    self.status = status
  }
}

/// Result of splitting a sent prompt containing a `Referenced computer(s)` block.
public struct ParsedHostMentionsPrompt: Equatable, Sendable {
  /// Message text with inline `[@Name]` markers restored to `[[host:<id>]]` tokens and the
  /// trailing computer-reference block removed.
  public let text: String
  /// Structured computer references in order of appearance.
  public let hosts: [HostMentionRef]

  public var hostsById: [String: HostMentionRef] {
    Dictionary(uniqueKeysWithValues: hosts.map { ($0.id, $0) })
  }

  public init(text: String, hosts: [HostMentionRef]) {
    self.text = text
    self.hosts = hosts
  }
}

/// One resolved `[[host:<id>]]` token span inside display text.
public struct MatchedHostMentionToken: Equatable, Sendable {
  public let range: Range<String.Index>
  public let host: HostMentionRef

  public init(range: Range<String.Index>, host: HostMentionRef) {
    self.range = range
    self.host = host
  }
}

/// Parses and formats serialized inline `@` computer mentions emitted by desktop/web composers so
/// sent user messages render native computer chips instead of raw trailing prompt blocks.
public enum HostMentionPrompt {
  public static let singleHeader =
    "Referenced computer (pass the exact `host` value to `start_session`, `list_agents`, `list_sessions`, `send_message`, or `computer_*` tools; omit `host` for local):"
  public static let pluralHeader =
    "Referenced computers (pass the exact `host` value to `start_session`, `list_agents`, `list_sessions`, `send_message`, or `computer_*` tools; omit `host` for local):"

  private static let knownPlatforms: Set<String> = [
    "aix", "android", "cygwin", "darwin", "freebsd",
    "haiku", "linux", "netbsd", "openbsd", "sunos", "win32",
  ]

  private static let knownStatuses: Set<String> = [
    "online", "standby", "offline", "connecting",
  ]

  /// Recognized Kettu trailing metadata block prefixes that may legitimately follow the computer
  /// block in canonical serialization order (sessions, workspace resources, browser elements,
  /// attached artifacts).
  private static let trailingMetadataHeaderPrefixes: [String] = [
    "Referenced session",
    "Referenced sessions",
    "Referenced project session",
    "Referenced project sessions",
    "Referenced workspace resource:",
    "Referenced workspace resources:",
    "Referenced browser element (",
    "Referenced browser elements (",
    "Attached artifact (",
    "Attached artifacts (",
  ]

  private static func isTrailingMetadataHeader(_ line: Substring) -> Bool {
    trailingMetadataHeaderPrefixes.contains { line.hasPrefix($0) }
  }

  /// Encodes a local computer-reference id as its inline display token.
  public static func token(_ id: String) -> String {
    "[[host:\(id)]]"
  }

  /// Splits a serialized prompt containing a `Referenced computer(s)` block into display text
  /// (with `[@marker]` restored to `[[host:<id>]]` tokens) and parsed `HostMentionRef` items.
  /// Returns `nil` when the prompt does not contain a valid computer-reference block.
  public static func split(_ raw: String, idPrefix: String = "h") -> ParsedHostMentionsPrompt? {
    guard raw.contains("Referenced computer") else { return nil }
    let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
    let trimmedEnd = trimTrailingNewlinesAndSpaces(normalized)
    let lines = trimmedEnd.split(separator: "\n", omittingEmptySubsequences: false)
    guard !lines.isEmpty else { return nil }

    // Partition into blank-line-separated blocks so a computer block followed by other canonical
    // Kettu trailing blocks (e.g. sessions or attached artifacts) is still extracted cleanly.
    var blocks: [Range<Int>] = []
    var idx = 0
    while idx < lines.count {
      while idx < lines.count, lines[idx].isEmpty { idx += 1 }
      guard idx < lines.count else { break }
      let start = idx
      while idx < lines.count, !lines[idx].isEmpty { idx += 1 }
      blocks.append(start..<idx)
    }
    guard !blocks.isEmpty else { return nil }

    var hostBlockIndex: Int?
    for b in stride(from: blocks.count - 1, through: 0, by: -1) {
      let firstLine = lines[blocks[b].lowerBound]
      if firstLine == singleHeader || firstLine == pluralHeader {
        hostBlockIndex = b
        break
      }
      if !isTrailingMetadataHeader(firstLine) {
        return nil
      }
    }
    guard let hostBlockIndex else { return nil }

    let hostRange = blocks[hostBlockIndex]
    let bulletStart = hostRange.lowerBound + 1
    guard bulletStart < hostRange.upperBound else { return nil }

    var parsed: [(marker: String, ref: HostMentionRef)] = []
    parsed.reserveCapacity(hostRange.upperBound - bulletStart)
    for (offset, lineIdx) in (bulletStart..<hostRange.upperBound).enumerated() {
      guard let entry = parseBulletLine(lines[lineIdx], id: "\(idPrefix)\(offset + 1)") else {
        return nil
      }
      parsed.append(entry)
    }
    guard !parsed.isEmpty else { return nil }

    // Reconstruct the text before the computer block, replace markers longest-first, and preserve
    // any trailing non-host blocks verbatim so downstream parsers remain unaffected.
    var body: String
    if hostRange.lowerBound == 0 {
      body = ""
    } else {
      body = trimTrailingNewlinesAndSpaces(lines[0..<hostRange.lowerBound].joined(separator: "\n"))
    }
    if !body.isEmpty {
      body = replaceMarkers(in: body, entries: parsed)
    }

    let trailingStartBlock = hostBlockIndex + 1
    if trailingStartBlock < blocks.count {
      let tailStartLine = blocks[trailingStartBlock].lowerBound
      let tail = lines[tailStartLine..<lines.count].joined(separator: "\n")
      if !tail.isEmpty {
        body = body.isEmpty ? tail : "\(body)\n\n\(tail)"
      }
    }

    return ParsedHostMentionsPrompt(text: body, hosts: parsed.map(\.ref))
  }

  /// Finds every resolved `[[host:<id>]]` token in `text` in a single linear O(N) pass.
  public static func findTokens(
    in text: String,
    resolve: (String) -> HostMentionRef?
  ) -> [MatchedHostMentionToken] {
    guard text.contains("[[host:") else { return [] }
    var out: [MatchedHostMentionToken] = []
    var i = text.startIndex
    let end = text.endIndex
    let prefix = "[[host:"

    while i < end {
      guard let match = text.range(of: prefix, range: i..<end) else { break }
      let idStart = match.upperBound
      var scan = idStart
      var idValid = false
      while scan < end {
        let ch = text[scan]
        if isTokenIdChar(ch) {
          idValid = true
          scan = text.index(after: scan)
        } else {
          break
        }
      }
      if idValid,
        let closeEnd = text.index(scan, offsetBy: 2, limitedBy: end),
        text[scan..<closeEnd] == "]]"
      {
        let id = String(text[idStart..<scan])
        if let host = resolve(id) {
          out.append(MatchedHostMentionToken(range: match.lowerBound..<closeEnd, host: host))
          i = closeEnd
          continue
        }
      }
      i = match.upperBound
    }
    return out
  }

  /// Replaces every resolved `[[host:<id>]]` token in `text` with readable `@Name` text.
  public static func expandTokens(in text: String, hostsById: [String: HostMentionRef]) -> String {
    guard !hostsById.isEmpty else { return text }
    let tokens = findTokens(in: text) { hostsById[$0] }
    guard !tokens.isEmpty else { return text }
    var out = ""
    out.reserveCapacity(text.count)
    var cursor = text.startIndex
    for token in tokens {
      out.append(contentsOf: text[cursor..<token.range.lowerBound])
      out.append("@")
      out.append(token.host.name)
      cursor = token.range.upperBound
    }
    out.append(contentsOf: text[cursor..<text.endIndex])
    return out
  }

  /// Strips the trailing `Referenced computer(s)` block and expands computer tokens into readable
  /// `@Name` text for copy actions, queue snippets, and plain-text summaries.
  public static func readableText(_ raw: String) -> String {
    guard let parsed = split(raw) else { return raw }
    return expandTokens(in: parsed.text, hostsById: parsed.hostsById)
  }

  private static func isTokenIdChar(_ ch: Character) -> Bool {
    guard let ascii = ch.asciiValue else { return false }
    return (ascii >= 48 && ascii <= 57)  // 0-9
      || (ascii >= 65 && ascii <= 90)  // A-Z
      || (ascii >= 97 && ascii <= 122)  // a-z
      || ascii == 95  // _
      || ascii == 45  // -
  }

  private static func trimTrailingNewlinesAndSpaces(_ s: String) -> String {
    var end = s.endIndex
    while end > s.startIndex {
      let prev = s.index(before: end)
      let ch = s[prev]
      if ch == " " || ch == "\t" || ch == "\n" || ch == "\r" {
        end = prev
      } else {
        break
      }
    }
    return String(s[..<end])
  }

  private static func parseBulletLine(
    _ line: Substring,
    id: String
  ) -> (marker: String, ref: HostMentionRef)? {
    // Expected: `- [@Marker] (`host`: `...`, `name`: `...`, `platform`: `...`[, ...])`
    guard line.hasPrefix("- [@"), line.hasSuffix(")") else { return nil }
    let markerStart = line.index(line.startIndex, offsetBy: 2)
    guard let markerClose = line[markerStart...].firstIndex(of: "]") else { return nil }
    let afterMarker = line.index(after: markerClose)
    let marker = String(line[markerStart..<afterMarker])
    guard marker.count >= 4 else { return nil }  // `[@x]`
    guard line[afterMarker...].hasPrefix(" (") else { return nil }

    let bodyStart = line.index(afterMarker, offsetBy: 2)
    let bodyEnd = line.index(before: line.endIndex)
    guard bodyStart < bodyEnd else { return nil }
    let body = line[bodyStart..<bodyEnd]

    guard let fields = parseFieldList(body) else { return nil }
    guard
      let rawHost = fields["host"], !rawHost.isEmpty,
      let name = fields["name"], !name.isEmpty,
      let platform = fields["platform"], knownPlatforms.contains(platform)
    else {
      return nil
    }

    let hostId: String? = rawHost == "local" ? nil : rawHost
    let hostName = fields["hostName"].flatMap { $0.isEmpty ? nil : $0 }
    let status = fields["status"].flatMap { knownStatuses.contains($0) ? $0 : nil }

    return (
      marker: marker,
      ref: HostMentionRef(
        id: id,
        hostId: hostId,
        name: name,
        platform: platform,
        hostName: hostName,
        status: status
      )
    )
  }

  private static func parseFieldList(_ body: Substring) -> [String: String]? {
    var fields: [String: String] = [:]
    var cursor = body.startIndex
    let end = body.endIndex
    var isFirst = true

    while cursor < end {
      if !isFirst {
        guard body[cursor...].hasPrefix(", ") else { return nil }
        cursor = body.index(cursor, offsetBy: 2)
      }
      isFirst = false

      guard cursor < end, body[cursor] == "`" else { return nil }
      let keyStart = body.index(after: cursor)
      guard let keyClose = body[keyStart...].firstIndex(of: "`") else { return nil }
      let key = String(body[keyStart..<keyClose])
      guard !key.isEmpty, key.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }

      cursor = body.index(after: keyClose)
      guard cursor < end, body[cursor] == ":" else { return nil }
      cursor = body.index(after: cursor)
      while cursor < end, body[cursor] == " " || body[cursor] == "\t" {
        cursor = body.index(after: cursor)
      }

      guard cursor < end, body[cursor] == "`" else { return nil }
      let valStart = body.index(after: cursor)
      guard let valClose = body[valStart...].firstIndex(of: "`") else { return nil }
      let value = String(body[valStart..<valClose])
      fields[key] = value
      cursor = body.index(after: valClose)
    }

    return fields.isEmpty ? nil : fields
  }

  /// Replaces all `[@marker]` strings in `body` in a single left-to-right pass, preferring longer
  /// markers when two markers share a prefix (e.g. `[@Mac #2]` vs `[@Mac]`).
  private static func replaceMarkers(
    in body: String,
    entries: [(marker: String, ref: HostMentionRef)]
  ) -> String {
    let ordered = entries.sorted { $0.marker.count > $1.marker.count }
    var out = ""
    out.reserveCapacity(body.count)
    var i = body.startIndex
    let end = body.endIndex

    while i < end {
      if body[i] == "[" {
        var matched: (marker: String, ref: HostMentionRef)?
        for entry in ordered {
          if body[i...].hasPrefix(entry.marker) {
            matched = entry
            break
          }
        }
        if let matched {
          out.append(token(matched.ref.id))
          i = body.index(i, offsetBy: matched.marker.count)
          continue
        }
      }
      out.append(body[i])
      i = body.index(after: i)
    }
    return out
  }
}
