import Foundation

/// Swarm state resolved for a session (either as Coordinator or as a Worker member following its Coordinator).
public struct SessionSwarmState: Hashable, Sendable {
  public var snapshot: SwarmSnapshot?
  public var memberInfo: SwarmMemberInfo?
  public var coordinatorSessionId: String?

  public init(snapshot: SwarmSnapshot? = nil, memberInfo: SwarmMemberInfo? = nil, coordinatorSessionId: String? = nil) {
    self.snapshot = snapshot
    self.memberInfo = memberInfo
    self.coordinatorSessionId = coordinatorSessionId
  }

  public var hasSwarm: Bool { snapshot != nil || memberInfo != nil }
}

extension HostClient {
  /// Reads Swarm snapshot and member metadata attached to `sessionId` via `sessions.snapshot`.
  /// When `sessionId` is a Swarm Worker, also loads the root Coordinator's `SwarmSnapshot` so the
  /// Swarm panel stays live across member sessions.
  public func sessionSwarmState(_ sessionId: String) async throws -> SessionSwarmState {
    let raw = try await channel.request("sessions.snapshot", ["sessionId": .string(sessionId)])
    let session = raw["session"] ?? .null
    var snapshot = decodeSwarmSnapshot(from: session["swarm"])
    let memberInfo = decodeSwarmMemberInfo(from: session["subagent"]?["swarmMember"])
    let coordinatorId = memberInfo?.coordinatorSessionId ?? (snapshot != nil ? sessionId : nil)

    if snapshot == nil, let coordinatorId, coordinatorId != sessionId {
      if let coordRaw = try? await channel.request("sessions.snapshot", ["sessionId": .string(coordinatorId)]) {
        snapshot = decodeSwarmSnapshot(from: coordRaw["session"]?["swarm"])
      }
    }
    return SessionSwarmState(
      snapshot: snapshot,
      memberInfo: memberInfo,
      coordinatorSessionId: coordinatorId)
  }

  /// Fetches lightweight Swarm badges for all sessions from `sessions.list` keyed by session id.
  public func sessionSwarmBadges() async throws -> [String: SwarmBadgeSummary] {
    let raw = try await channel.request("sessions.list", [:])
    let list: [JSONValue]
    if case .array(let arr) = raw {
      list = arr
    } else if case .array(let arr) = raw["sessions"] {
      list = arr
    } else {
      return [:]
    }
    var badges: [String: SwarmBadgeSummary] = [:]
    for item in list {
      guard let id = item["id"]?.stringValue,
        let swarmJSON = item["swarm"],
        swarmJSON != .null,
        let badge = try? swarmJSON.decode(as: SwarmBadgeSummary.self)
      else { continue }
      badges[id] = badge
    }
    return badges
  }

  private func decodeSwarmSnapshot(from json: JSONValue?) -> SwarmSnapshot? {
    guard let json, json != .null else { return nil }
    return try? json.decode(as: SwarmSnapshot.self)
  }

  private func decodeSwarmMemberInfo(from json: JSONValue?) -> SwarmMemberInfo? {
    guard let json, json != .null else { return nil }
    return try? json.decode(as: SwarmMemberInfo.self)
  }
}
