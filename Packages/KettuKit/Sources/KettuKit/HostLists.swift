import Foundation

/// The host's lists Home is made of, each read by a request of its own.
public enum HostList: String, Codable, CaseIterable, Hashable, Sendable {
  case sessions, projects, agents, agentOptions, tasks, bots
}

/// How much of a list the device could not read.
public enum HostListGap: Hashable, Sendable {
  /// All of it: what the device had of it before stays.
  case whole
  /// Some of its items; the others were taken.
  case part
}

/// A list as a host sent it, read an item at a time, so one that does not fit leaves the others.
public struct HostItems<Item: Decodable & Sendable>: Sendable {
  /// An item, or the id of one that could not be read, nil when even that is missing.
  private enum Slot: Sendable {
    case read(Item)
    case unread(id: String?)
  }

  private let slots: [Slot]
  /// Why the first item that could not be read did not fit; nil when all of them did.
  public let failure: ReplyFailure?

  /// - Parameter id: the name of the field that tells the items apart.
  init(_ json: JSONValue, id: String) throws {
    // What is no list fails as one, as a list of which nothing fits does.
    let items = try json.decode(as: [JSONValue].self)
    var first: (any Error)?
    slots = items.map { item in
      do {
        return .read(try item.decode())
      } catch {
        first = first ?? error
        return .unread(id: item[id]?.stringValue)
      }
    }
    failure = first.flatMap(ReplyFailure.init)
    if let first, slots.allSatisfy({ if case .unread = $0 { true } else { false } }) { throw first }
  }

  /// The items that were read, in the host's order.
  public var read: [Item] { filled { _ in nil } }

  /// The ids of the items that were not.
  public var unread: [String] { slots.compactMap { if case .unread(let id?) = $0 { id } else { nil } } }

  /// The items in the host's order, with what `known` gives by id for each that was not read.
  public func filled(_ known: (String) -> Item?) -> [Item] {
    slots.compactMap { slot in
      switch slot {
      case .read(let item): item
      case .unread(let id): id.flatMap(known)
      }
    }
  }
}

/// The lists a connection starts from, each as it was read or as it failed.
public struct HostListsReply: Sendable {
  public var sessions: Result<SessionListSync, any Error>
  public var projects: Result<HostItems<Project>, any Error>
  public var agents: Result<HostItems<AgentStatus>, any Error>
  public var agentOptions: Result<HostItems<AgentOptions>, any Error>

  /// What is missing of each list; empty when all were read whole.
  public var gaps: [HostList: HostListGap] {
    var gaps: [HostList: HostListGap] = [:]
    gaps[.sessions] = sessions.gap(\.failure)
    gaps[.projects] = projects.gap(\.failure)
    gaps[.agents] = agents.gap(\.failure)
    gaps[.agentOptions] = agentOptions.gap(\.failure)
    return gaps
  }

  /// The connection went while the lists were read, so they are read again on the next one.
  public var isInterrupted: Bool {
    sessions.isInterrupted || projects.isInterrupted || agents.isInterrupted || agentOptions.isInterrupted
  }
}

/// The tasks and the Bots, which older hosts have none of.
public struct HostWorkReply: Sendable {
  public var tasks: Result<HostItems<TaskSummary>, any Error>
  public var bots: Result<BotList, any Error>

  /// What is missing of each list; nothing of one the host has not, or keeps from this device.
  public var gaps: [HostList: HostListGap] {
    var gaps: [HostList: HostListGap] = [:]
    gaps[.tasks] = tasks.isWithheld ? nil : tasks.gap(\.failure)
    gaps[.bots] = bots.isWithheld ? nil : bots.gap { _ in nil }
    return gaps
  }

  /// The connection went while the lists were read, so they are read again on the next one.
  public var isInterrupted: Bool { tasks.isInterrupted || bots.isInterrupted }
}

extension Result where Failure == any Error {
  /// What the device lacks of a list, given why some of its items were not read.
  fileprivate func gap(_ failure: (Success) -> ReplyFailure?) -> HostListGap? {
    switch self {
    case .failure: .whole
    case .success(let list): failure(list) == nil ? nil : .part
    }
  }

  fileprivate var isInterrupted: Bool {
    if case .failure(let error as HostRequestError) = self { error.isConnectionLost } else { false }
  }

  /// The host has no such list, or does not give it to this device.
  fileprivate var isWithheld: Bool {
    guard case .failure(let error as HostRequestError) = self else { return false }
    return error.isMethodUnavailable || error.code == "forbidden"
  }
}

extension HostClient {
  /// Reads the lists a connection starts from side by side. One that fails leaves the others.
  public func lists(since: Int?) async -> HostListsReply {
    async let sessions = settled { try await sessionsSync(since: since) }
    async let projects = settled { try await items("projects.list", id: "path", of: Project.self) }
    async let agents = settled { try await items("agents.list", id: "id", of: AgentStatus.self) }
    async let options = settled { try await items("agents.options", id: "agentId", of: AgentOptions.self) }
    return await HostListsReply(sessions: sessions, projects: projects, agents: agents, agentOptions: options)
  }

  /// Reads the tasks and the Bots side by side, each for itself too.
  public func work() async -> HostWorkReply {
    async let tasks = settled { try await items("tasks.list", id: "id", of: TaskSummary.self) }
    async let bots = settled { try await self.bots() }
    return await HostWorkReply(tasks: tasks, bots: bots)
  }

  private func settled<T: Sendable>(_ read: () async throws -> T) async -> Result<T, any Error> {
    do { return .success(try await read()) } catch { return .failure(error) }
  }

  private func items<Item: Decodable & Sendable>(_ method: String, id: String, of type: Item.Type) async throws
    -> HostItems<Item>
  {
    let asked = ContinuousClock.now
    let answer = try await channel.request(method, .null)
    return try Self.reading(method, since: asked, partly: \.failure) { try HostItems(answer, id: id) }
  }
}
