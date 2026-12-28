import Foundation

/// A session the user referenced in a message, as the message's closing block names it.
public struct SessionMention: Hashable, Sendable {
  public var sessionId: String
  /// The computer as the message's own host names it; nil for that host itself.
  public var hostId: String?
  public var hostName: String?
  /// Empty for a session outside any project.
  public var projectPath: String
  public var projectName: String
  public var title: String

  public init(
    sessionId: String, hostId: String? = nil, hostName: String? = nil, projectPath: String, projectName: String,
    title: String
  ) {
    self.sessionId = sessionId
    self.hostId = hostId
    self.hostName = hostName
    self.projectPath = projectPath
    self.projectName = projectName
    self.title = title
  }

  public var target: ThreadRefTarget { ThreadRefTarget(kind: .session, id: sessionId, hostId: hostId) }

  /// Its quoted title, which stands for it in the message's text.
  var marker: String { "\"\(title)\"" }
}

/// A sent message whose sessions the user picked in the composer: the hosts put each one's quoted
/// title in the text and close the message with a block for the agent, "Referenced sessions …",
/// with a line for each. Rules match the hosts' own `bot-session-mentions.ts`.
public struct SessionMentions: Hashable, Sendable {
  /// The message as the user wrote it, each session's title in quotes.
  public var text: String
  public var sessions: [SessionMention]

  /// The line a message closes with today, over the sessions it names.
  static let header =
    "Referenced sessions (the user picked these; read them with get_session / read_session_history and message them with send_message, using the exact id):"
  /// Bot chats wrote the last two before every composer could reference sessions.
  private static let headers: Set<String> = [
    header,
    "Referenced sessions (the user picked these; read them with `get_session` / `read_session_history` and message them with `send_message`, using the exact id):",
    "Referenced project session (use `get_session`, `read_session_history`, or `send_message` with exact `id`):",
    "Referenced project sessions (use `get_session`, `read_session_history`, or `send_message` with exact `id`):",
  ]

  /// Nil for a message with no such block, or with one that is not whole, which stays text.
  public init?(_ message: String) {
    guard message.contains("Referenced ") else { return nil }
    var lines = message.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
    while let last = lines.last, last.allSatisfy(\.isWhitespace) { lines.removeLast() }
    guard let header = lines.lastIndex(where: Self.headers.contains), header + 1 < lines.count,
      header == 0 || lines[header - 1].isEmpty
    else { return nil }
    var sessions: [SessionMention] = []
    for (index, line) in lines[(header + 1)...].enumerated() {
      guard let session = Self.session(index == lines.count - header - 2 ? Self.trimmedEnd(line) : line) else {
        return nil
      }
      if !sessions.contains(where: { $0.sessionId == session.sessionId }) { sessions.append(session) }
    }
    self.sessions = sessions
    text = Self.trimmedEnd(lines[..<header].joined(separator: "\n"))
  }

  /// The message as it reads without its trailing reference blocks, for an outline, a queue row or
  /// a copy.
  public static func visibleText(_ message: String) -> String {
    let afterSessions = SessionMentions(message)?.text ?? message
    return HostMentionPrompt.readableText(afterSessions)
  }

  private static func trimmedEnd(_ text: String) -> String {
    var text = text[...]
    while text.last?.isWhitespace == true { text.removeLast() }
    return String(text)
  }

  /// `- [title](kettu://session/<id>) (`sessionId`: `<id>`, `project`: `<path>`, …)`, where the
  /// host, its name and a status may follow.
  private static func session(_ line: String) -> SessionMention? {
    guard line.hasPrefix("- ["), line.hasSuffix(")"),
      // The title's own brackets are escaped, but the last match is the one a title cannot fake.
      let link = line.range(of: "](kettu://session/", options: .backwards),
      let facts = line.range(of: ") (`sessionId`: `", range: link.upperBound..<line.endIndex)
    else { return nil }
    let rawTitle = line[line.index(line.startIndex, offsetBy: 3)..<link.lowerBound]
    guard !rawTitle.isEmpty, let linked = String(line[link.upperBound..<facts.lowerBound]).removingPercentEncoding
    else { return nil }

    var rest = line[facts.upperBound...]
    func value() -> String? {
      guard let end = rest.firstIndex(of: "`"), end > rest.startIndex else { return nil }
      defer { rest = rest[rest.index(after: end)...] }
      return String(rest[..<end])
    }
    func value(named name: String) -> String?? {
      let key = ", `\(name)`: `"
      guard rest.hasPrefix(key) else { return .some(nil) }
      rest = rest.dropFirst(key.count)
      return value().map { .some($0) }
    }
    guard let id = value(), id == linked, case let target = ThreadRefTarget(kind: .session, id: id),
      ThreadRefs.parse(link: target.link) == target, case .some(.some(let project)) = value(named: "project"),
      let hostId = value(named: "host"), let hostName = value(named: "hostName"), value(named: "status") != nil,
      rest == ")"
    else { return nil }
    if let hostId, ThreadRefs.parse(link: ThreadRefTarget(kind: .session, id: id, hostId: hostId).link) == nil {
      return nil
    }
    let title = rawTitle.replacing(#/\\([\[\]\\])/#) { $0.output.1 }
    let outside = project == "none"
    return SessionMention(
      sessionId: id, hostId: hostId, hostName: hostName, projectPath: outside ? "" : project,
      projectName: outside ? "" : SessionLocationInfo.lastPathComponent(project), title: String(title))
  }
}

// MARK: - Places in the text

extension SessionMentions {
  // A session's place while the text goes through the Markdown parser, which would read a title's
  // own marks: its index between two private characters.
  private static let opens: Character = "\u{F8F0}"
  private static let closes: Character = "\u{F8F1}"

  /// The text with a place for each session where its quoted title stands, longest title first, and
  /// after the text for one whose title is not there. Sessions of one title take its occurrences in
  /// order, and a further occurrence stays text.
  public var placed: String {
    guard !text.contains(Self.opens) else { return text }
    var waiting: [String: [Int]] = [:]
    for (index, session) in sessions.enumerated() { waiting[session.marker, default: []].append(index) }
    let markers = waiting.keys.sorted { $0.count > $1.count }
    var out = ""
    var rest = text[...]
    while let quote = rest.firstIndex(of: "\"") {
      out += rest[..<quote]
      rest = rest[quote...]
      if let marker = markers.first(where: { rest.hasPrefix($0) }) {
        if let index = waiting[marker]?.first {
          waiting[marker]?.removeFirst()
          out += Self.place(index)
        } else {
          out += marker
        }
        rest = rest.dropFirst(marker.count)
      } else {
        out.append(rest.removeFirst())
      }
    }
    out += rest
    let left = waiting.values.flatMap { $0 }.sorted().map(Self.place).joined(separator: " ")
    if left.isEmpty { return out }
    return out.isEmpty ? left : out + "\n\n" + left
  }

  private static func place(_ index: Int) -> String { "\(opens)\(index)\(closes)" }

  /// A stretch of the parsed text: words, or the session placed there.
  public enum Piece: Equatable, Sendable {
    case words(String)
    case session(Int)
  }

  /// The parsed text cut at its places, nil when it has none.
  public func pieces(of text: String) -> [Piece]? {
    guard text.contains(Self.opens) else { return nil }
    var pieces: [Piece] = []
    var words = ""
    var rest = text[...]
    while let open = rest.firstIndex(of: Self.opens) {
      words += rest[..<open]
      let after = rest.index(after: open)
      if let close = rest[after...].firstIndex(of: Self.closes), let index = Int(rest[after..<close]),
        sessions.indices.contains(index)
      {
        if !words.isEmpty { pieces.append(.words(words)) }
        words = ""
        pieces.append(.session(index))
        rest = rest[rest.index(after: close)...]
      } else {
        words.append(Self.opens)
        rest = rest[after...]
      }
    }
    words += rest
    if !words.isEmpty { pieces.append(.words(words)) }
    return pieces
  }

  /// The quoted titles back in their places, for code and other text that draws no reference.
  public func restored(_ text: String) -> String {
    guard let pieces = pieces(of: text) else { return text }
    return pieces.map {
      switch $0 {
      case .words(let words): words
      case .session(let index): sessions[index].marker
      }
    }.joined()
  }
}
