import Foundation

/// Sessions named in a message being written. A draft holds `@session:<id>` for each, which the
/// composer draws as a chip; the message that goes has its quoted title there and closes with the
/// block `SessionMentions` reads.
public enum SessionMentionDraft {
  /// How many different sessions one message names.
  public static let limit = 12

  public static func token(_ sessionId: String) -> String { "@session:\(sessionId)" }

  /// The words of a draft that name sessions, in order, each once.
  public static func tokens(in text: String) -> [String] {
    guard text.contains("@session:") else { return [] }
    var seen = Set<String>()
    return text.matches(of: /@session:[A-Za-z0-9_-]+/).map { String($0.output) }.filter { seen.insert($0).inserted }
  }

  /// A draft as it goes: titles for its words, and the block under it with each session's status. A
  /// session `find` no longer knows leaves nothing behind.
  public static func write(
    _ text: String, find: (String) -> (session: SessionMention, status: String)?
  ) -> String {
    guard text.contains("@session:") else { return text }
    var named: [(session: SessionMention, status: String)] = []
    let body = text.replacing(/@session:([A-Za-z0-9_-]+)/) { match in
      guard let found = find(String(match.output.1)) else { return "" }
      let known = named.contains { $0.session.sessionId == found.session.sessionId }
      if !known, named.count < limit { named.append(found) }
      return "\"\(line(found.session.title))\""
    }
    let trimmed = body.replacing(/[ \t]{2,}/, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !named.isEmpty else { return trimmed }
    let block = ([SessionMentions.header] + named.map(item)).joined(separator: "\n")
    return trimmed.isEmpty ? block : trimmed + "\n\n" + block
  }

  /// A sent message as a draft again, its titles back to words the composer draws as chips.
  public static func draft(from text: String) -> String {
    guard let sent = SessionMentions(text) else { return text }
    return sent.sessions.reduce(sent.text) { body, mention in
      body.replacingOccurrences(of: "\"\(mention.title)\"", with: token(mention.sessionId))
    }
  }

  private static func item(_ found: (session: SessionMention, status: String)) -> String {
    let mention = found.session
    let title = line(mention.title).replacing(/[\[\]\\]/) { "\\\($0.output)" }
    let id = code(mention.sessionId)
    let link = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-_.~"))) ?? id
    let project = mention.projectPath.isEmpty ? "none" : code(mention.projectPath)
    let host = mention.hostId.map { ", `host`: `\(code($0))`" } ?? ""
    let name = mention.hostName.map { ", `hostName`: `\(code($0))`" } ?? ""
    return
      "- [\(title)](kettu://session/\(link)) (`sessionId`: `\(id)`, `project`: `\(project)`\(host)\(name), `status`: `\(code(found.status))`)"
  }

  private static func line(_ text: String) -> String {
    let clean = text.replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces)
    return clean.isEmpty ? "Untitled session" : clean
  }

  private static func code(_ text: String) -> String { line(text).replacing("`", with: "'") }
}
