import Foundation

// Sessions the agents kept outside Kettu, found across the whole host at once, from hosts that say
// `sessionImportV2` in their details.

/// A session an agent has on the host that may not be in Kettu yet.
public struct FoundSession: Codable, Hashable, Sendable, Identifiable {
  public var dedupeKey: String
  public var harnessId: String
  /// The agent it belongs to; nil while its config folder is not one of the host's agents.
  public var agentId: String?
  public var acpSessionId: String
  public var remoteSessionId: String?
  public var title: String?
  public var firstPrompt: String?
  /// An ISO 8601 date, as the agent wrote it.
  public var updatedAt: String?
  public var messageCount: Int?
  /// The folder it worked in.
  public var cwd: String?
  /// Its project's folder, which is not `cwd` for a session in a worktree.
  public var attributedProjectPath: String?
  public var configDir: String?
  /// How the host brings it in: with its history to go on, or as a copy to read.
  public var tier: String?
  /// A process outside Kettu, such as a terminal, still has it open.
  public var held: Bool?
  public var imported: Bool
  /// A newer version of the same conversation is there too.
  public var earlierVersion: Bool?

  public var id: String { dedupeKey }

  public var updated: Date? {
    guard let updatedAt else { return nil }
    let full = ISO8601DateFormatter()
    full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return full.date(from: updatedAt) ?? ISO8601DateFormatter().date(from: updatedAt)
  }
}

/// A folder the found sessions belong to.
public struct FoundProject: Codable, Hashable, Sendable {
  public var path: String
  /// It is one of the host's projects already.
  public var registered: Bool
}

public struct FoundSessions: Codable, Hashable, Sendable {
  public var sessions: [FoundSession]
  public var projects: [FoundProject]
  public var total: Int
  public var nextCursor: String?
}

/// How bringing in several sessions went.
public struct SessionImportOutcome: Codable, Hashable, Sendable {
  public var importedCount: Int
  public var failedCount: Int
}

extension HostClient {
  /// A page of the sessions not in Kettu yet, newest first.
  public func findSessions(cursor: String? = nil) async throws -> FoundSessions {
    var params: JSONObject = ["hideEmpty": .bool(true), "hideImported": .bool(true), "limit": .int(200)]
    if let cursor { params["cursor"] = .string(cursor) }
    return try await call("sessions.discoverImportable", .object(params))
  }

  /// Brings the sessions into Kettu, each in its own project, which is added when it is missing.
  /// One a terminal still holds comes in as a copy.
  public func importSessions(_ sessions: [FoundSession]) async throws -> SessionImportOutcome {
    let items = sessions.map { session -> JSONValue in
      var item: JSONObject = [
        "clientKey": .string(session.dedupeKey), "harnessId": .string(session.harnessId),
        "acpSessionId": .string(session.acpSessionId),
      ]
      if let agentId = session.agentId { item["agentId"] = .string(agentId) }
      if let path = session.attributedProjectPath ?? session.cwd { item["projectPath"] = .string(path) }
      if let configDir = session.configDir { item["configDir"] = .string(configDir) }
      if let remote = session.remoteSessionId { item["remoteSessionId"] = .string(remote) }
      if let tier = session.tier { item["tier"] = .string(tier) }
      if session.held == true { item["fork"] = .bool(true) }
      return .object(item)
    }
    return try await call("sessions.importBatch", ["items": .array(items), "autoAddProject": .bool(true)])
  }
}
