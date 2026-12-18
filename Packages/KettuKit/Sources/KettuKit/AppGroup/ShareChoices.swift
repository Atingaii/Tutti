import Foundation

/// Where the share extension can put what was shared: a recent session, or a new one in a host's
/// project, as the app last listed them.
public struct ShareChoices: Codable, Hashable, Sendable {
  public struct Host: Codable, Hashable, Sendable, Identifiable {
    public var info: HostInfo
    /// The latest opened first, without the folders that are gone.
    public var projects: [Project]
    /// The agents New session offers on it, in its order; absent in a file written before them.
    public var agents: [Agent]?
    /// The relay said the computer is not signed in when the app last heard from it, so the share
    /// does not offer it; absent in a file written before.
    public var offline: Bool?

    public var id: String { info.id }

    public init(info: HostInfo, projects: [Project], agents: [Agent]? = nil, offline: Bool = false) {
      self.info = info
      self.projects = projects.filter { !$0.missing }.sorted { $0.lastOpenedAt > $1.lastOpenedAt }
      self.agents = agents
      self.offline = offline
    }
  }

  public struct Agent: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
      self.id = id
      self.name = name
    }

    /// The agents of a host's list that New session offers.
    public static func offered(_ agents: [AgentStatus]) -> [Agent] {
      agents.menuAgents.map { Agent(id: $0.id, name: $0.name) }
    }
  }

  public struct Session: Codable, Hashable, Sendable, Identifiable {
    public var hostId: String
    public var id: String
    public var agentId: String
    public var title: String?
    public var projectName: String
    /// A permission request waits for the user.
    public var waiting: Bool
    public var updatedAt: Double

    public init(hostId: String, summary: SessionSummary, projectName: String) {
      self.hostId = hostId
      id = summary.id
      agentId = summary.agentId
      title = summary.title
      self.projectName = projectName
      waiting = summary.attention == .permission || summary.permissionCount > 0
      updatedAt = summary.updatedAt
    }
  }

  public var hosts: [Host]
  /// The latest updated first, at most `recent` of them.
  public var sessions: [Session]

  public static let recent = 10

  public init(hosts: [Host], sessions: [Session]) {
    self.hosts = hosts
    self.sessions = Array(sessions.sorted { $0.updatedAt > $1.updatedAt }.prefix(Self.recent))
  }

  /// The choices on `hosts`, in their order, each given with its lists, or with nil while they are
  /// not read since launch, when it keeps what `previous` had for it; `offline` as the app last
  /// heard.
  public init(
    hosts: [(info: HostInfo, lists: (projects: [Project], sessions: [Session], agents: [Agent])?, offline: Bool)],
    previous: ShareChoices?
  ) {
    var listed: [Host] = []
    var sessions: [Session] = []
    for (info, lists, offline) in hosts {
      if let lists {
        listed.append(Host(info: info, projects: lists.projects, agents: lists.agents, offline: offline))
        sessions += lists.sessions
      } else {
        let kept = previous?.host(info.id)
        var host = Host(info: info, projects: [], agents: kept?.agents, offline: offline)
        host.projects = kept?.projects ?? []
        listed.append(host)
        sessions += previous?.sessions.filter { $0.hostId == info.id } ?? []
      }
    }
    self.init(hosts: listed, sessions: sessions)
  }

  public func host(_ id: String) -> Host? { hosts.first { $0.id == id } }

  /// The hosts a share can go to, and the recent sessions on them.
  public var online: ShareChoices {
    let reachable = hosts.filter { $0.offline != true }
    let ids = Set(reachable.map(\.id))
    var choices = self
    choices.hosts = reachable
    choices.sessions = sessions.filter { ids.contains($0.hostId) }
    return choices
  }

  /// The hosts left out because they are offline.
  public var offlineHosts: [Host] { hosts.filter { $0.offline == true } }
}
