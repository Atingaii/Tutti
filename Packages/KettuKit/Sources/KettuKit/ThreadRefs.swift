import Foundation

// References in a reply to a Kettu session or a Bot's work request: `kettu://session/<id>` and
// `kettu://request/<id>`, with the computer's id before the id for one on another computer
// (`kettu://session/<host>/<id>`), or the bare id as inline code. Rules match the hosts' own
// `thread-refs.ts`. The text is an agent's, so it is not trusted: a reference only ever names a
// record this device already lists, and nothing here asks a host.

/// What a `kettu://` link or an id in inline code names.
public struct ThreadRefTarget: Hashable, Sendable {
  public enum Kind: String, Hashable, Sendable {
    case session, request
  }

  public var kind: Kind
  public var id: String
  /// The computer as the thread's own host names it; nil when the link names none.
  public var hostId: String?

  public init(kind: Kind, id: String, hostId: String? = nil) {
    self.kind = kind
    self.id = id
    self.hostId = hostId
  }

  /// The link that names it, as the hosts write it.
  public var link: String { "kettu://\(kind.rawValue)/\(hostId.map { $0 + "/" } ?? "")\(id)" }
}

/// One computer's lists, as a reference is looked up in them.
public struct ThreadRefSource {
  /// How the app names the computer.
  public var id: String
  /// How the hosts name it; empty for one they cannot name.
  public var hostIds: Set<String>
  public var session: (String) -> SessionSummary?
  public var request: (String) -> BotRequest?
  /// The request a session worked on.
  public var work: (String) -> BotRequest?

  public init(
    id: String, hostIds: Set<String>, session: @escaping (String) -> SessionSummary?,
    request: @escaping (String) -> BotRequest?, work: @escaping (String) -> BotRequest?
  ) {
    self.id = id
    self.hostIds = hostIds
    self.session = session
    self.request = request
    self.work = work
  }
}

/// The records a reference names: a session, a request, or a request with the session it runs in.
public struct ThreadRefRecord: Hashable, Sendable {
  public var session: SessionSummary?
  public var request: BotRequest?
  /// The computer it runs on, as the app names it; nil for one this device is not paired with.
  public var hostId: String?
  /// The computer that keeps the request, as the app names it.
  public var homeId: String?

  public init(session: SessionSummary?, request: BotRequest?, hostId: String?, homeId: String?) {
    self.session = session
    self.request = request
    self.hostId = hostId
    self.homeId = homeId
  }

  public var mark: ThreadRefMark {
    if let request { return ThreadRefMark(request) }
    return session.map(ThreadRefMark.init) ?? .idle
  }

  public var archived: Bool { (session.map(\.archivedAt) ?? request?.archivedAt) != nil }
}

public enum ThreadRefs {
  /// The session or request a `kettu://` link names, else nil. Only the exact forms count: a
  /// query, a fragment, an escape or another path is no reference.
  public static func parse(link: String) -> ThreadRefTarget? {
    let scheme = "kettu://"
    guard link.utf8.count <= 400, link.hasPrefix(scheme) else { return nil }
    let parts = link.dropFirst(scheme.count).split(separator: "/", omittingEmptySubsequences: false)
    guard parts.count == 2 || parts.count == 3, let kind = ThreadRefTarget.Kind(rawValue: String(parts[0])),
      let id = parts.last, isId(id, max: 200)
    else { return nil }
    if kind == .request, !isRequestId(id) { return nil }
    guard parts.count == 3 else { return ThreadRefTarget(kind: kind, id: String(id)) }
    guard isId(parts[1], max: 128) else { return nil }
    return ThreadRefTarget(kind: kind, id: String(id), hostId: String(parts[1]))
  }

  /// What inline code names when it is exactly a request id or a full UUID, else nil.
  public static func parse(inlineCode code: String) -> ThreadRefTarget? {
    // An id is 16 or 36 characters; a long piece of code is not trimmed to find out.
    guard code.utf8.count <= 64 else { return nil }
    let id = code.trimmingCharacters(in: .whitespacesAndNewlines)
    if isRequestId(id[...]) { return ThreadRefTarget(kind: .request, id: id) }
    if isUUID(id) { return ThreadRefTarget(kind: .session, id: id.lowercased()) }
    return nil
  }

  /// Whether a link's text says nothing of its own, so the reference shows the live title.
  public static func isBare(label: String, of target: ThreadRefTarget) -> Bool {
    let text = label.trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty || text == target.id || parse(inlineCode: text) != nil || parse(link: text) != nil
  }

  /// The records a reference names among those the computers list, or nil. `sources` starts with
  /// the thread's own computer. A session off the list, as an archived one can be, is still known
  /// by the request it worked on. A link that names a computer is held to it.
  public static func find(_ target: ThreadRefTarget, in sources: [ThreadRefSource]) -> ThreadRefRecord? {
    func named(_ source: ThreadRefSource) -> Bool { target.hostId.map(source.hostIds.contains) ?? true }

    func record(_ request: BotRequest, home: ThreadRefSource) -> ThreadRefRecord? {
      let runs = request.targetHostId.map { id in sources.first { $0.hostIds.contains(id) } } ?? home
      if let hostId = target.hostId, !named(home), request.targetHostId != hostId { return nil }
      return ThreadRefRecord(
        session: request.sessionId.flatMap { runs?.session($0) }, request: request, hostId: runs?.id, homeId: home.id)
    }

    switch target.kind {
    case .request:
      for source in sources {
        if let request = source.request(target.id), let found = record(request, home: source) { return found }
      }
    case .session:
      for source in sources where named(source) {
        if let session = source.session(target.id) {
          return ThreadRefRecord(session: session, request: nil, hostId: source.id, homeId: nil)
        }
      }
      for source in sources {
        if let request = source.work(target.id), let found = record(request, home: source) { return found }
      }
    }
    return nil
  }

  /// Each work session's request: one that waits for the user before one still open, then the
  /// latest, with replaced and archived ones last.
  public static func workBySession(_ requests: some Sequence<BotRequest>) -> [String: BotRequest] {
    func rank(_ request: BotRequest) -> Int {
      guard request.archivedAt == nil else { return 0 }
      guard request.supersededBy?.isEmpty != false else { return 1 }
      let asks =
        request.status == .waitingUser
        || (request.status == .approvalTimeout && request.escalatedEntryId?.isEmpty == false)
      return asks ? 4 : request.status.isTerminal ? 2 : 3
    }
    var best: [String: (request: BotRequest, rank: Int)] = [:]
    for request in requests {
      guard let id = request.sessionId else { continue }
      let rank = rank(request)
      if let held = best[id], (held.rank, held.request.updatedAt) > (rank, request.updatedAt) { continue }
      best[id] = (request, rank)
    }
    return best.mapValues(\.request)
  }

  private static func isId(_ text: Substring, max: Int) -> Bool {
    let bytes = text.utf8
    return (1...max).contains(bytes.count)
      && bytes.allSatisfy {
        switch $0 {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
          UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"), UInt8(ascii: "-"):
          true
        default: false
        }
      }
  }

  /// `req-` and 12 lowercase hex digits.
  private static func isRequestId(_ text: Substring) -> Bool {
    text.utf8.count == 16 && text.hasPrefix("req-")
      && text.utf8.dropFirst(4).allSatisfy { isDigit($0) || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains($0) }
  }

  private static func isUUID(_ text: String) -> Bool {
    guard text.utf8.count == 36 else { return false }
    return text.utf8.enumerated().allSatisfy { index, byte in
      if [8, 13, 18, 23].contains(index) { return byte == UInt8(ascii: "-") }
      return isDigit(byte) || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains(byte | 0x20)
    }
  }

  private static func isDigit(_ byte: UInt8) -> Bool { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) }
}

/// The mark before a reference's title; each has a shape of its own beside its color.
public enum ThreadRefMark: String, Hashable, Sendable, CaseIterable {
  case waiting, queued, running, background, interrupted, failed, done, idle

  /// Where a request stands.
  public init(_ request: BotRequest) {
    switch request.status {
    case .waitingUser, .approvalTimeout: self = .waiting
    case .queued, .waitingHost: self = .queued
    case .received, .running: self = .running
    case .failed: self = .failed
    case .delivered: self = request.delivery?.waits == true ? .waiting : .done
    case .cancelled, .expired, .other: self = .idle
    }
  }

  /// Where a session stands, in the order of its row's one status.
  public init(_ session: SessionSummary) {
    let passive = session.phase == "waiting_background"
    if session.permissionCount > 0 || session.status == .awaitingPermission || session.status == .authRequired {
      self = .waiting
    } else if session.attention == .error || session.status == .failed {
      self = .failed
    } else if session.status == .starting || (session.status == .running && !passive) {
      self = .running
    } else if session.interrupted != nil {
      self = .interrupted
    } else if session.stillRunning?.isActive ?? (session.status == .running && passive) {
      self = .background
    } else {
      self = .idle
    }
  }
}

/// The work a session left running in the background, by kind.
public struct StillRunning: Codable, Hashable, Sendable {
  public var commands: Int?
  public var subagents: Int?
  public var monitors: Int?
  public var workflows: Int?
  public var scheduled: Int?
  /// Work with no listed command or sub-agent, such as a timer.
  public var unnamed: Bool?

  public init(
    commands: Int? = nil, subagents: Int? = nil, monitors: Int? = nil, workflows: Int? = nil, scheduled: Int? = nil,
    unnamed: Bool? = nil
  ) {
    self.commands = commands
    self.subagents = subagents
    self.monitors = monitors
    self.workflows = workflows
    self.scheduled = scheduled
    self.unnamed = unnamed
  }

  public var isActive: Bool {
    [commands, subagents, monitors, workflows, scheduled].contains { ($0 ?? 0) > 0 } || unnamed == true
  }
}

extension KeyedDecodingContainer {
  /// A host that says nothing runs sends null, which reads as no work; an older host leaves the
  /// key out, which stays nil. A summary's synthesized decoding calls this.
  func decodeIfPresent(_ type: StillRunning.Type, forKey key: Key) throws -> StillRunning? {
    guard contains(key) else { return nil }
    guard try !decodeNil(forKey: key) else { return StillRunning() }
    return try decode(type, forKey: key)
  }
}

/// Set on a session whose running turn a restart, an update or a crash cut off.
public struct SessionInterruption: Codable, Hashable, Sendable {
  public init() {}
  public init(from decoder: any Decoder) throws {}
}
