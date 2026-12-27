import Foundation

/// A terminal on the host, as the terminal host reports it.
public struct TerminalInfo: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var projectPath: String
  /// The program name, such as "zsh" or "pwsh".
  public var shell: String
  /// What it runs or last ran: the foreground program's command line, kept once the program
  /// ends; the shell's name until a program ran.
  public var title: String
  /// A process other than the shell is in the foreground.
  public var busy: Bool
  /// Set once the shell has exited.
  public var exitCode: Int?
  public var createdAt: Double
  /// The session it belongs to; nil from older hosts and for a project's New session.
  public var sessionId: String?
  /// The agent that started it, or whose reply's code block the user ran; nil for one the user
  /// opened.
  public var owner: TerminalOwner?
  /// Who uses it in the owner's running turn; nil from older hosts.
  public var control: SurfaceControl?
  /// `password` while its program waits for the user to type one.
  public var waiting: String?
  /// The name the user or the agent gave the tab, shown in place of the title; nil for none and
  /// from hosts before 0.1.14.
  public var givenName: String?
  /// `user` or `agent`, for a given name.
  public var namedBy: String?
  /// The user let the session's agent use this terminal they opened; false for one an agent
  /// opened, which needs no allow; nil from hosts before 0.1.14.
  public var agentAllowed: Bool?
  /// A card asks the user whether the session's agent may use it.
  public var agentAsks: Bool?

  enum CodingKeys: String, CodingKey {
    case id, projectPath, shell, title, busy, exitCode, createdAt, sessionId, owner, control, waiting
    case givenName = "name"
    case namedBy, agentAllowed, agentAsks
  }

  public init(
    id: String, projectPath: String, shell: String, title: String, busy: Bool, exitCode: Int?, createdAt: Double,
    sessionId: String? = nil, owner: TerminalOwner? = nil, control: SurfaceControl? = nil, waiting: String? = nil,
    givenName: String? = nil, namedBy: String? = nil, agentAllowed: Bool? = nil, agentAsks: Bool? = nil
  ) {
    self.id = id
    self.projectPath = projectPath
    self.shell = shell
    self.title = title
    self.busy = busy
    self.exitCode = exitCode
    self.createdAt = createdAt
    self.sessionId = sessionId
    self.owner = owner
    self.control = control
    self.waiting = waiting
    self.givenName = givenName
    self.namedBy = namedBy
    self.agentAllowed = agentAllowed
    self.agentAsks = agentAsks
  }

  /// What its tab shows: the name given it, else what it runs, else the shell.
  public var name: String {
    if let givenName, !givenName.isEmpty { return givenName }
    return title.isEmpty ? shell : title
  }

  /// One the user opened, which the session's agent uses only once allowed.
  public var openedByUser: Bool { owner == nil }
}

/// Text typed into a new terminal once its shell is ready, without pressing Enter unless `run` is
/// set; the host accepts `run` only for a sign-in command it built.
public struct TerminalCommand: Codable, Hashable, Sendable {
  public var text: String
  public var run: Bool

  public init(text: String, run: Bool) {
    self.text = text
    self.run = run
  }
}

/// An event from the terminal host. Events this version does not know are kept by type only.
public enum TerminalEvent: Hashable, Sendable {
  case data(id: String, data: String)
  /// The last of the terminal's output after this device fell behind: the screen starts again
  /// from it, and it is never acknowledged.
  case replay(id: String, replay: String)
  case info(TerminalInfo)
  case removed(id: String)
  case other(type: String)

  public init(json: JSONValue) throws {
    let type = json["type"]?.stringValue ?? ""
    switch type {
    case "terminal.data":
      self = .data(id: json["id"]?.stringValue ?? "", data: json["data"]?.stringValue ?? "")
    case "terminal.replay":
      self = .replay(id: json["id"]?.stringValue ?? "", replay: json["replay"]?.stringValue ?? "")
    case "terminal.info": self = .info(try (json["info"] ?? .null).decode())
    case "terminal.removed": self = .removed(id: json["id"]?.stringValue ?? "")
    default: self = .other(type: type)
    }
  }
}

/// A host's terminals as the device's tabs show them: the host's list, and the terminals that
/// ended under the device, which keep their output with Restart until closed.
public struct TerminalTabs: Sendable {
  /// Every terminal, oldest first.
  public private(set) var terminals: [TerminalInfo] = []
  /// Terminals that ended under the device: the host lost them, or its terminal host restarted.
  public private(set) var stale: Set<String> = []

  public init() {}

  /// The host's list as just read; a terminal the device knew that the host lost is kept as stale,
  /// and a stale terminal that is back in the list is running again and returned so its screen can
  /// reattach.
  @discardableResult
  public mutating func listed(_ list: [TerminalInfo]) -> Set<String> {
    let known = Set(list.map(\.id))
    let recovered = stale.intersection(known)
    stale.subtract(recovered)
    for info in terminals where !known.contains(info.id) { stale.insert(info.id) }
    let kept = terminals.filter { !known.contains($0.id) }
    terminals = (kept + list).sorted { $0.createdAt < $1.createdAt }
    return recovered
  }

  /// A terminal as the host reports it, running.
  public mutating func upsert(_ info: TerminalInfo) {
    if let index = terminals.firstIndex(where: { $0.id == info.id }) {
      terminals[index] = info
    } else {
      terminals.append(info)
      terminals.sort { $0.createdAt < $1.createdAt }
    }
    stale.remove(info.id)
  }

  public mutating func remove(_ id: String) {
    terminals.removeAll { $0.id == id }
    stale.remove(id)
  }

  public mutating func markStale(_ id: String) { stale.insert(id) }

  /// The device's port to the terminal host ended under it: the tabs of `ids` stream no more and
  /// are kept as stale; the other tabs are left as they are.
  public mutating func restarted(_ ids: [String]) {
    let shown = Set(terminals.map(\.id))
    stale.formUnion(ids.filter(shown.contains))
  }
}

/// Classifies a failed terminal request so transient drops do not mark a running terminal stopped.
public enum TerminalFailure: Equatable, Sendable {
  /// The host explicitly reported that this terminal does not exist (`not_found`).
  case missing
  /// A connection, offline, port-restart, or timeout failure; the terminal may still be running.
  case connection
  /// Any other failure: keep the terminal running locally and surface the error to the user.
  case other

  public static func classify(_ error: any Error) -> TerminalFailure {
    switch error {
    case let error as HostRequestError:
      guard error.reply == nil else { return .other }
      switch error.code {
      case "not_found":
        return .missing
      case "offline", "host_restarted", "host_offline", "timeout":
        return .connection
      default:
        return .other
      }
    case let error as URLError:
      switch error.code {
      case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost,
        .cannotConnectToHost, .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff:
        return .connection
      default:
        return .other
      }
    case TransportError.closed:
      return .connection
    default:
      return .other
    }
  }
}

/// Flow control, as the desktop's terminal host counts it: the screen acknowledges what it has
/// drawn, and the host holds a terminal's output back while too much is unacknowledged.
public enum TerminalFlow {
  /// The screen acknowledges after drawing this many characters.
  public static let ackChars = 5_000
  /// The host pauses a terminal's output once this many characters wait for an acknowledgement.
  public static let highWatermark = 100_000
  /// And resumes it once fewer than this many do.
  public static let lowWatermark = 5_000
  /// The host keeps this much of each terminal's output for a screen that attaches later.
  public static let replayBytes = 1024 * 1024
  public static let scrollback = 10_000

  /// Characters as the host counts them: UTF-16 units, like a JavaScript string's length.
  public static func count(_ data: String) -> Int { data.utf16.count }
}
