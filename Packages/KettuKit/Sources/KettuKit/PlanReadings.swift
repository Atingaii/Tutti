import Foundation

extension AgentStatus {
  /// When its plan limits were read last; nil while it has none.
  public var limitsReadAt: Double? { limits.map(\.observedAt).max() }
}

/// The newest plan limits read of each account on any of the hosts. Limits belong to the account,
/// so an account signed in on several computers shows one reading everywhere.
public struct PlanReadings: Sendable {
  public struct Reading: Sendable, Hashable {
    /// The host and agent that read it.
    public var hostId: String
    public var agentId: String
    public var limits: [PlanLimit]
    public var readAt: Double
  }

  /// The accounts' keys, told over every host given.
  public let accounts: AccountKeys
  private var byAccount: [String: Reading] = [:]

  /// The readings of `hosts`, each given with its agents. A reading is kept whole: windows of two
  /// readings are never mixed, so a window only an older one has does not come back.
  public init(hosts: [(id: String, agents: [AgentStatus])]) {
    accounts = AccountKeys(hosts.lazy.flatMap(\.agents).map(\.accountIdentity))
    for host in hosts {
      for agent in host.agents {
        guard let key = accounts.key(of: agent.accountIdentity), let readAt = agent.limitsReadAt else { continue }
        if let kept = byAccount[key], kept.readAt >= readAt { continue }
        byAccount[key] = Reading(hostId: host.id, agentId: agent.id, limits: agent.limits, readAt: readAt)
      }
    }
  }

  /// The key of the agent's account; nil when it cannot be told.
  public func accountKey(of agent: AgentStatus) -> String? { accounts.key(of: agent.accountIdentity) }

  public func reading(_ accountKey: String) -> Reading? { byAccount[accountKey] }

  /// The agent's limits as last read of its account on any host, or its own when its account
  /// cannot be told.
  public func limits(of agent: AgentStatus) -> [PlanLimit] {
    accountKey(of: agent).flatMap { byAccount[$0]?.limits } ?? agent.limits
  }
}
