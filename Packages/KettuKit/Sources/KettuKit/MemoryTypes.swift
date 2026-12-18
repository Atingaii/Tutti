import Foundation

// Kettu's memory as a host keeps it (`src/shared/memory.ts`): what agents learned about the user
// and each project, in two layers, kept per host. Field names match the host's JSON.

/// 记忆条目所在的层级：全局（所有会话共享）、单个项目路径或单个 Bot 专属记忆。
public enum MemoryScope: Hashable, Sendable {
  case global
  case project(String)
  case bot(String)

  /// 项目路径；全局或 Bot 记忆时为 nil。
  public var project: String? {
    if case .project(let path) = self { path } else { nil }
  }

  /// Bot ID；仅 Bot 专属记忆层有效。
  public var botId: String? {
    if case .bot(let id) = self { id } else { nil }
  }

  var json: JSONValue {
    switch self {
    case .global: ["layer": "global"]
    case .project(let path): ["layer": "project", "project": .string(path)]
    case .bot(let botId): ["layer": "bot", "botId": .string(botId)]
    }
  }
}

/// Who last wrote an entry: an agent in a session, or the user when both are nil.
public struct MemorySource: Codable, Hashable, Sendable {
  public var agentId: String?
  public var sessionId: String?

  public init(agentId: String? = nil, sessionId: String? = nil) {
    self.agentId = agentId
    self.sessionId = sessionId
  }
}

public struct MemoryEntry: Codable, Hashable, Sendable, Identifiable {
  /// Unique in its layer.
  public var id: String
  public var title: String
  /// One line, the entry's line in the index every session is handed.
  public var description: String
  /// Markdown.
  public var body: String
  public var createdAt: Double
  public var updatedAt: Double
  public var source: MemorySource

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    title = try c.decode(String.self, forKey: .title)
    description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
    body = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
    updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
    createdAt = try c.decodeIfPresent(Double.self, forKey: .createdAt) ?? updatedAt
    source = try c.decodeIfPresent(MemorySource.self, forKey: .source) ?? MemorySource()
  }

  /// Changed after it was first saved: an entry saved once has both times a moment apart.
  public var changedSinceWritten: Bool { updatedAt - createdAt > 60_000 }
}

/// What a write gives the host: the user's form.
public struct MemoryDraft: Hashable, Sendable {
  public var title: String
  public var description: String
  public var body: String

  public init(title: String, description: String, body: String) {
    self.title = title
    self.description = description
    self.body = body
  }

  /// The host's limits, which it refuses a write beyond.
  public static let titleChars = 80
  public static let descriptionChars = 200
  public static let bodyChars = 8_000

  var json: JSONValue {
    ["title": .string(title), "description": .string(description), "body": .string(body)]
  }
}

/// A project Settings › Memory lists, with how many entries its memory holds.
public struct MemoryProject: Codable, Hashable, Sendable, Identifiable {
  public var path: String
  public var name: String
  public var count: Int

  public var id: String { path }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    path = try c.decode(String.self, forKey: .path)
    name = try c.decodeIfPresent(String.self, forKey: .name) ?? (path as NSString).lastPathComponent
    count = try c.decodeIfPresent(Int.self, forKey: .count) ?? 0
  }
}

/// What Settings › Memory shows first.
public struct MemoryOverview: Decodable, Hashable, Sendable {
  /// Off: no index and no memory tools, and each harness keeps its own memory as it had it.
  public var enabled: Bool
  /// Global memory's entries, newest updated first.
  public var global: [MemoryEntry]
  public var projects: [MemoryProject]
  /// Entries in the agents' own memories, for projects Kettu knows, not imported yet.
  public var importable: Int

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    enabled = try c.decode(Bool.self, forKey: .enabled)
    global = try c.decodeIfPresent([MemoryEntry].self, forKey: .global) ?? []
    projects = try c.decodeIfPresent([MemoryProject].self, forKey: .projects) ?? []
    importable = try c.decodeIfPresent(Int.self, forKey: .importable) ?? 0
  }

  private enum CodingKeys: String, CodingKey { case enabled, global, projects, importable }
}

/// An entry an agent's own memory holds, as the import sheet lists it.
public struct MemoryImportEntry: Decodable, Hashable, Sendable, Identifiable {
  /// Names the entry in `memory.import`; opaque to clients.
  public var key: String
  public var title: String
  public var description: String
  /// The harness filed it as being about the user, a candidate for global memory.
  public var aboutUser: Bool

  public var id: String { key }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    key = try c.decode(String.self, forKey: .key)
    title = try c.decode(String.self, forKey: .title)
    description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
    aboutUser = try c.decodeIfPresent(Bool.self, forKey: .aboutUser) ?? false
  }

  private enum CodingKeys: String, CodingKey { case key, title, description, aboutUser }
}

/// One agent's own memory of one project.
public struct MemoryImportSource: Decodable, Hashable, Sendable, Identifiable {
  public var agentId: String
  public var agentName: String
  public var project: String
  public var projectName: String
  public var entries: [MemoryImportEntry]

  public var id: String { "\(agentId)\n\(project)" }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    agentId = try c.decode(String.self, forKey: .agentId)
    agentName = try c.decodeIfPresent(String.self, forKey: .agentName) ?? agentId
    project = try c.decode(String.self, forKey: .project)
    projectName = try c.decodeIfPresent(String.self, forKey: .projectName) ?? (project as NSString).lastPathComponent
    entries = try c.decodeIfPresent([MemoryImportEntry].self, forKey: .entries) ?? []
  }

  private enum CodingKeys: String, CodingKey { case agentId, agentName, project, projectName, entries }
}

public struct MemoryImportScan: Decodable, Hashable, Sendable {
  public var sources: [MemoryImportSource]

  /// How many entries the sources hold in all.
  public var count: Int { sources.reduce(0) { $0 + $1.entries.count } }
}

public struct MemoryImportResult: Decodable, Hashable, Sendable {
  public var imported: Int
  /// Entries already in Kettu's memory with the same title and body.
  public var skipped: Int
  /// Of `imported`, those put in global memory.
  public var global: Int

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    imported = try c.decodeIfPresent(Int.self, forKey: .imported) ?? 0
    skipped = try c.decodeIfPresent(Int.self, forKey: .skipped) ?? 0
    global = try c.decodeIfPresent(Int.self, forKey: .global) ?? 0
  }

  private enum CodingKeys: String, CodingKey { case imported, skipped, global }
}

/// Why the host refused a memory request, as its `data.reason` says.
public enum MemoryRefusal: String, Sendable {
  /// The write looks like it holds a key, a token or a password.
  case secret = "memory_secret"
  /// The layer holds as many entries as it may.
  case full = "memory_full"
  /// The entry changed again after the write being undone.
  case changed = "memory_changed"
  /// The write can no longer be undone.
  case gone = "memory_gone"
  case off = "memory_off"
  case notFound = "memory_not_found"
  /// Another entry in the layer has the same title.
  case conflict = "memory_conflict"
  case invalid = "memory_invalid"

  public init?(_ error: any Error) {
    guard let reason = (error as? HostRequestError)?.reason else { return nil }
    self.init(rawValue: reason)
  }
}
