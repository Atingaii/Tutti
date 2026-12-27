import KettuKit
import SwiftUI

/// What Search looks through, one chip each.
enum SearchScope: CaseIterable, Hashable {
  case all, bots, sessions, projects, library, settings

  /// The chips' order: what is found most first.
  static let chips: [SearchScope] = [.all, .sessions, .bots, .projects, .library, .settings]

  var title: LocalizedStringKey {
    switch self {
    case .all: "All"
    case .bots: "Bots"
    case .sessions: "Sessions"
    case .projects: "Projects"
    case .library: "Library"
    case .settings: "Settings"
    }
  }
}

/// The message a search found, and where in its thread it is, when its computer said so.
struct SaidHit {
  let snippet: String
  var target: (entryId: String, pos: Int)?
}

struct BotSearchHit: Identifiable {
  let host: HostModel
  let bot: BotView
  /// The chat that holds the words, and what it says; none when the name matched.
  var chatId: String?
  var said: SaidHit?

  var id: String { "\(host.id)/\(bot.id)" }
  var at: Double { bot.lastWorkAt ?? bot.updatedAt }
}

struct SessionSearchHit: Identifiable {
  let host: HostModel
  let summary: SessionSummary
  /// None when the title matched.
  var said: SaidHit?

  var id: String { "\(host.id)/\(summary.id)" }
}

struct ProjectSearchHit: Identifiable {
  let host: HostModel
  let project: Project

  var id: String { "\(host.id)/\(project.path)" }
}

enum LibrarySearchHit: Identifiable {
  case artifact(HostModel, ArtifactSummary)
  case routine(HostModel, Routine)

  var id: String {
    switch self {
    case .artifact(let host, let artifact): "a/\(host.id)/\(artifact.id)"
    case .routine(let host, let routine): "r/\(host.id)/\(routine.id)"
    }
  }
}

/// Everything a search found, worked out once for each change of the words or of what the
/// computers answered, not on every draw.
struct SearchResults {
  var bots: [BotSearchHit] = []
  var sessions: [SessionSearchHit] = []
  var projects: [ProjectSearchHit] = []
  var library: [LibrarySearchHit] = []
  var settings: [SettingsEntry] = []

  func count(_ scope: SearchScope) -> Int {
    switch scope {
    case .all: bots.count + sessions.count + projects.count + library.count + settings.count
    case .bots: bots.count
    case .sessions: sessions.count
    case .projects: projects.count
    case .library: library.count
    case .settings: settings.count
    }
  }
}

/// What Search reads from the computers: their lists once, and what was said for each search.
struct SearchSources {
  var artifacts: [(host: HostModel, artifact: ArtifactSummary)] = []
  var routines: [(host: HostModel, routine: Routine)] = []
  /// What each computer's own search found, by computer.
  var found: [String: ConversationSearch] = [:]
  /// What was found in the conversations this device kept of computers without a search.
  var saved: [ConversationMatch] = []
}

extension SearchResults {
  @MainActor init(_ words: [String], app: AppModel, sources: SearchSources) {
    guard !words.isEmpty else { return }
    let matches = { (text: String) in words.allSatisfy { text.localizedStandardContains($0) } }

    var said: [String: SaidHit] = [:]
    for (hostId, search) in sources.found {
      for hit in search.hits where said["\(hostId)/\(hit.sessionId)"] == nil {
        said["\(hostId)/\(hit.sessionId)"] = SaidHit(snippet: hit.snippet, target: (hit.entryId, hit.pos))
      }
    }
    for hit in sources.saved where said[hit.id] == nil { said[hit.id] = SaidHit(snippet: hit.snippet) }

    for host in app.hosts {
      for bot in host.bots {
        if matches(bot.name) || matches(bot.handle) {
          bots.append(BotSearchHit(host: host, bot: bot))
          continue
        }
        var chats: [(id: String, sessionId: String?)] = (bot.chats ?? []).map { ($0.id, $0.sessionId) }
        chats.append((id: "main", sessionId: bot.mainSessionId))
        for chat in chats {
          guard let sessionId = chat.sessionId, let hit = said["\(host.id)/\(sessionId)"] else { continue }
          bots.append(BotSearchHit(host: host, bot: bot, chatId: chat.id, said: hit))
          break
        }
      }
      for summary in host.userSessions {
        if matches(summary.shownTitle) {
          sessions.append(SessionSearchHit(host: host, summary: summary))
        } else if let hit = said["\(host.id)/\(summary.id)"] {
          sessions.append(SessionSearchHit(host: host, summary: summary, said: hit))
        }
      }
      projects += host.projects.filter { matches($0.name) }.map { ProjectSearchHit(host: host, project: $0) }
    }
    // A name that matches says more than a line in a conversation; the newest first in each.
    bots.sort { ($0.said == nil ? 1 : 0, $0.at) > ($1.said == nil ? 1 : 0, $1.at) }
    sessions.sort {
      ($0.said == nil ? 1 : 0, $0.summary.updatedAt) > ($1.said == nil ? 1 : 0, $1.summary.updatedAt)
    }
    library =
      sources.artifacts.filter { matches($0.artifact.title) }.map { .artifact($0.host, $0.artifact) }
      + sources.routines.filter { matches($0.routine.name) }.map { .routine($0.host, $0.routine) }
    settings = SettingsEntry.index(app).filter { matches($0.title) || matches($0.detail) }
  }
}

/// Something opened lately, as Search lists it before typing.
enum RecentItem: Identifiable {
  case session(HostModel, SessionSummary)
  case artifact(HostModel, ArtifactSummary)
  case routine(HostModel, Routine)

  var id: String {
    switch self {
    case .session(let host, let summary): "s/\(host.id)/\(summary.id)"
    case .artifact(let host, let artifact): "a/\(host.id)/\(artifact.id)"
    case .routine(let host, let routine): "r/\(host.id)/\(routine.id)"
    }
  }
}

/// What this device opened from Search, newest first.
enum RecentOpens {
  enum Kind: String, Codable { case session, artifact, routine }

  struct Item: Codable, Hashable {
    var kind: Kind
    var hostId: String
    var id: String
  }

  private static let key = "searchOpened"
  private static let limit = 12

  static func load() -> [Item] {
    UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Item].self, from: $0) } ?? []
  }

  static func add(_ item: Item) -> [Item] {
    let list = Array(([item] + load().filter { $0 != item }).prefix(limit))
    if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: key) }
    return list
  }
}

/// A conversation that says what was searched, with the words around it.
nonisolated struct ConversationMatch: Identifiable, Sendable {
  let hostId: String
  let sessionId: String
  let snippet: String
  /// Who said it: the user, or the agent's reply.
  var fromUser = false
  /// When the user sent it, in milliseconds; the host keeps no time for a reply.
  var at: Double?

  var id: String { "\(hostId)/\(sessionId)" }

  /// The first message that holds every word, cut to the words around the first.
  static func hit(in entries: [JSONObject], words: [String]) -> (snippet: String, fromUser: Bool, at: Double?)? {
    for entry in entries {
      let text: String
      switch entry["kind"]?.stringValue {
      case "agent": text = entry["markdown"]?.stringValue ?? ""
      case "user":
        guard case .array(let parts)? = entry["content"] else { continue }
        text = parts.compactMap { $0["text"]?.stringValue }.joined(separator: " ")
      default: continue
      }
      guard let first = words.first, words.allSatisfy({ text.localizedStandardContains($0) }),
        let range = text.range(of: first, options: [.caseInsensitive, .diacriticInsensitive])
      else { continue }
      let start = text.index(range.lowerBound, offsetBy: -40, limitedBy: text.startIndex) ?? text.startIndex
      let end = text.index(range.upperBound, offsetBy: 80, limitedBy: text.endIndex) ?? text.endIndex
      let cut = text[start..<end].replacingOccurrences(of: "\n", with: " ")
      let snippet = (start > text.startIndex ? "…" : "") + cut + (end < text.endIndex ? "…" : "")
      let fromUser = entry["kind"]?.stringValue == "user"
      return (snippet, fromUser, fromUser ? entry["at"]?.numberValue : nil)
    }
    return nil
  }
}

/// The searches kept on this device, newest first.
enum RecentSearches {
  private static let key = "recentSearches"
  private static let limit = 8

  static func load() -> [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

  static func add(_ text: String) -> [String] {
    let list = Array(([text] + load().filter { $0 != text }).prefix(limit))
    UserDefaults.standard.set(list, forKey: key)
    return list
  }

  static func remove(_ text: String) -> [String] {
    let list = load().filter { $0 != text }
    UserDefaults.standard.set(list, forKey: key)
    return list
  }

  static func clear() -> [String] {
    UserDefaults.standard.removeObject(forKey: key)
    return []
  }
}
