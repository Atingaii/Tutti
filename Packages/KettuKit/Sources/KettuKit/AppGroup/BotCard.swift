import Foundation

/// A Bot as the widgets, the Live Activities and Siri draw it: its face, how it is and what it has
/// out. The app writes it; nothing here reaches a host.
public struct BotCard: Codable, Hashable, Sendable, Identifiable {
  /// How a Bot is, the first that holds: a request comes before a failure, a failure before work.
  public enum State: String, Codable, Hashable, Sendable {
    case needsYou, stopped, working, done, paused, free, offline
  }

  public var hostId: String
  public var botId: String
  public var name: String
  public var state: State
  /// One line on what the state is about: the request, the job, what it last said.
  public var line: String?
  /// What it last said, for the card with room for it.
  public var said: String?
  /// When the state began, in milliseconds.
  public var since: Double?
  /// How many jobs are running for it.
  public var working: Int
  /// Its sessions that wait or run, at most `mostJobs`, the waiting ones first.
  public var jobs: [SessionsSnapshot.Row]
  public var mainSessionId: String?
  public var hostName: String?
  public var platform: String?

  public static let mostJobs = 4

  public init(
    hostId: String, botId: String, name: String, state: State, line: String? = nil, said: String? = nil,
    since: Double? = nil, working: Int = 0, jobs: [SessionsSnapshot.Row] = [], mainSessionId: String? = nil,
    hostName: String? = nil, platform: String? = nil
  ) {
    self.hostId = hostId
    self.botId = botId
    self.name = name
    self.state = state
    self.line = line
    self.said = said
    self.since = since
    self.working = working
    self.jobs = Array(jobs.prefix(Self.mostJobs))
    self.mainSessionId = mainSessionId
    self.hostName = hostName
    self.platform = platform
  }

  public static func key(hostId: String, botId: String) -> String { "\(hostId)/\(botId)" }

  public var id: String { Self.key(hostId: hostId, botId: botId) }

  /// The request it waits with, when there is one.
  public var request: SessionsSnapshot.Row? { jobs.first(where: \.waits) }

  /// The face the state wears.
  public var mood: BotMood {
    switch state {
    case .needsYou, .stopped: .needs
    case .working: .working
    case .done: .done
    case .paused, .offline: .paused
    case .free: .idle
    }
  }

  private var rank: Int {
    switch state {
    case .needsYou: 0
    case .stopped: 1
    case .done: 2
    case .working: 3
    case .free: 4
    case .paused: 5
    case .offline: 6
    }
  }

  /// Whoever needs the user first, then who has something to read, then who works.
  public static func ordered(_ bots: [BotCard]) -> [BotCard] {
    bots.enumerated().sorted { a, b in
      if a.element.rank != b.element.rank { return a.element.rank < b.element.rank }
      let (left, right) = (a.element.since ?? 0, b.element.since ?? 0)
      return left != right ? left > right : a.offset < b.offset
    }.map(\.element)
  }
}

/// A project as the widgets and the Live Activities draw it: its folder and what its sessions do.
public struct ProjectCard: Codable, Hashable, Sendable, Identifiable {
  public var hostId: String
  public var path: String
  public var name: String
  /// Its folder is a Git repository; nil when it is not.
  public var isRepo: Bool?
  public var needs: Int
  public var working: Int
  public var unread: Int
  /// Its sessions at most `mostRows`: what waits, what runs, then what ended.
  public var rows: [SessionsSnapshot.Row]
  /// What its running and unread sessions changed.
  public var files: Int?
  public var added: Int?
  public var removed: Int?
  /// The latest pull request that is open for a session of it.
  public var pullRequest: Int?
  /// When something last happened in it, in milliseconds.
  public var updatedAt: Double?
  public var hostName: String?
  public var platform: String?

  public static let mostRows = 5

  public init(
    hostId: String, path: String, name: String, isRepo: Bool? = nil, needs: Int = 0, working: Int = 0, unread: Int = 0,
    rows: [SessionsSnapshot.Row] = [], files: Int? = nil, added: Int? = nil, removed: Int? = nil,
    pullRequest: Int? = nil, updatedAt: Double? = nil, hostName: String? = nil, platform: String? = nil
  ) {
    self.hostId = hostId
    self.path = path
    self.name = name
    self.isRepo = isRepo
    self.needs = needs
    self.working = working
    self.unread = unread
    self.rows = Array(rows.prefix(Self.mostRows))
    self.files = files
    self.added = added
    self.removed = removed
    self.pullRequest = pullRequest
    self.updatedAt = updatedAt
    self.hostName = hostName
    self.platform = platform
  }

  public static func key(hostId: String, path: String) -> String { "\(hostId)\n\(path)" }

  public var id: String { Self.key(hostId: hostId, path: path) }

  /// The busiest first: what needs the user, then what runs, then what is to read, then the latest.
  public static func ordered(_ projects: [ProjectCard]) -> [ProjectCard] {
    projects.sorted { a, b in
      if (a.needs > 0) != (b.needs > 0) { return a.needs > 0 }
      if a.working != b.working { return a.working > b.working }
      if (a.unread > 0) != (b.unread > 0) { return a.unread > 0 }
      return (a.updatedAt ?? 0) > (b.updatedAt ?? 0)
    }
  }
}
