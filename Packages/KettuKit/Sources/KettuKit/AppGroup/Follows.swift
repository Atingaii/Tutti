import Foundation

#if os(iOS)
  import ActivityKit
#endif

/// A Bot, a project or a session whose work the user follows on the Lock Screen and in the Dynamic
/// Island.
public struct Follow: Codable, Hashable, Sendable, Identifiable {
  public enum Subject: Codable, Hashable, Sendable {
    case bot(hostId: String, botId: String)
    case project(hostId: String, path: String)
    case session(hostId: String, sessionId: String)
    case task(hostId: String, taskId: String)

    public var hostId: String {
      switch self {
      case .bot(let hostId, _), .project(let hostId, _), .session(let hostId, _), .task(let hostId, _): hostId
      }
    }

    /// Whether the card of what is followed shows this session's work already: it is the session, or
    /// the session works for the followed Bot, project or workflow task.
    public func covers(_ session: SessionSummary, on host: String) -> Bool {
      switch self {
      case .bot(let hostId, let botId):
        session.bot.map { $0.botId == botId && ($0.homeHostId ?? host) == hostId } ?? false
      case .project(let hostId, let path):
        hostId == host && session.projectPath == path && !session.scratch && !session.isBotMain
      case .session(let hostId, let sessionId):
        hostId == host && (session.id == sessionId || session.parentId == sessionId)
      case .task(let hostId, let taskId):
        hostId == host && session.task?.taskId == taskId
      }
    }
  }

  public var subject: Subject
  public var startedAt: Date

  public init(_ subject: Subject, startedAt: Date = .now) {
    self.subject = subject
    self.startedAt = startedAt
  }

  public var id: Subject { subject }
}

/// What is followed, the oldest first.
public struct Follows: Codable, Hashable, Sendable {
  /// The Lock Screen shows about this many cards before they fold into a stack.
  public static let most = 3

  public private(set) var list: [Follow]

  public init(_ list: [Follow] = []) { self.list = Array(list.suffix(Self.most)) }

  public func contains(_ subject: Follow.Subject) -> Bool { list.contains { $0.subject == subject } }

  /// Follows one more; past `most` the one followed longest makes room.
  public mutating func add(_ subject: Follow.Subject, at date: Date = .now) {
    guard !contains(subject) else { return }
    list = Array((list + [Follow(subject, startedAt: date)]).suffix(Self.most))
  }

  public mutating func remove(_ subject: Follow.Subject) { list.removeAll { $0.subject == subject } }
}

extension AppGroupFile {
  public static func follows(in folder: URL) -> Self where Value == Follows {
    Self(url: folder.appending(path: "follows.json"), protection: .completeFileProtectionUntilFirstUserAuthentication)
  }
}

/// What a followed Bot, project or session is doing, as its Live Activity shows it.
public struct FollowState: Codable, Hashable, Sendable {
  public enum Phase: String, Codable, Hashable, Sendable {
    case working, needsYou, background, done, failed, resting, quiet
  }

  /// One session under a followed Bot or project.
  public struct Line: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var detail: String?
    public var agentId: String?
    public var faceKey: String?
    public var steps: [StepState]?
    public var done: Int?
    public var total: Int?
    public var waits: Bool

    public init(
      id: String, title: String, detail: String? = nil, agentId: String? = nil, faceKey: String? = nil,
      steps: [StepState]? = nil, done: Int? = nil, total: Int? = nil, waits: Bool = false
    ) {
      self.id = id
      self.title = title
      self.detail = detail
      self.agentId = agentId
      self.faceKey = faceKey
      self.steps = steps
      self.done = done
      self.total = total
      self.waits = waits
    }
  }

  public static let mostLines = 3

  public var phase: Phase
  /// The step or the job at work, or what came of it.
  public var line: String?
  /// How many run, or wait, in all; in the background, 0 when nobody can count them.
  public var count: Int
  /// When the work began, for the running clock.
  public var since: Date?
  public var lines: [Line]
  /// A followed session's plan.
  public var done: Int?
  public var total: Int?
  public var steps: [StepState]?
  public var files: Int?
  public var added: Int?
  public var removed: Int?
  public var pullRequest: Int?

  public init(
    phase: Phase, line: String? = nil, count: Int = 0, since: Date? = nil, lines: [Line] = [], done: Int? = nil,
    total: Int? = nil, steps: [StepState]? = nil, files: Int? = nil, added: Int? = nil, removed: Int? = nil,
    pullRequest: Int? = nil
  ) {
    self.phase = phase
    self.line = line.map { String($0.prefix(160)) }
    self.count = count
    self.since = since
    self.lines = Array(lines.prefix(Self.mostLines))
    self.done = done
    self.total = total
    self.steps = steps
    self.files = files
    self.added = added
    self.removed = removed
    self.pullRequest = pullRequest
  }
}

#if os(iOS)
  /// The Live Activity of something followed. The app keeps it current while it runs; its state goes
  /// stale when the app was away too long.
  public struct FollowAttributes: ActivityAttributes {
    public typealias ContentState = FollowState

    public var subject: Follow.Subject
    public var name: String
    public var agentId: String?
    public var projectName: String?
    public var isRepo: Bool?
    public var hostName: String?
    public var platform: String?

    public init(
      subject: Follow.Subject, name: String, agentId: String? = nil, projectName: String? = nil, isRepo: Bool? = nil,
      hostName: String? = nil, platform: String? = nil
    ) {
      self.subject = subject
      self.name = name
      self.agentId = agentId
      self.projectName = projectName
      self.isRepo = isRepo
      self.hostName = hostName
      self.platform = platform
    }
  }
#endif
