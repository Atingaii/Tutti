import Foundation

// Remote port forwards (`forwards.*`), host file inbox (`inbox.status`), and E2EE Cloud Sync (`sync.*`)
// wire types & HostClient methods.

public struct RemoteInboxSettings: Codable, Hashable, Sendable {
  public var dir: String?
  public var requireConfirm: Bool
  public var minFreeBytes: Int

  public init(dir: String? = nil, requireConfirm: Bool = false, minFreeBytes: Int = 512 * 1024 * 1024) {
    self.dir = dir
    self.requireConfirm = requireConfirm
    self.minFreeBytes = minFreeBytes
  }
}

public struct ActiveUserForwardTunnel: Codable, Hashable, Sendable, Identifiable {
  public var tunnelId: String
  public var deviceId: String
  public var deviceName: String
  public var targetHost: String
  public var targetPort: Int
  public var openedAt: Double
  public var bytesIn: Int
  public var bytesOut: Int
  public var id: String { tunnelId }
}

public struct UserForwardsStatus: Codable, Hashable, Sendable {
  public var allowed: Bool
  public var allowLan: Bool?
  public var activeTunnels: [ActiveUserForwardTunnel]
}

public struct DiscoveredLoopbackPort: Codable, Hashable, Sendable, Identifiable {
  public var port: Int
  public var address: String
  public var process: String?
  public var label: String?
  public var id: String { "\(address):\(port)" }
}

public struct InboxRecentItem: Codable, Hashable, Sendable, Identifiable {
  public var transferId: String
  public var fileName: String
  public var sizeBytes: Int
  public var savedPath: String
  public var fromDeviceId: String
  public var fromDeviceName: String
  public var completedAt: Double
  public var id: String { transferId }
}

public struct HostInboxStatus: Codable, Hashable, Sendable {
  public var dir: String
  public var isDefaultDir: Bool
  public var requireConfirm: Bool
  public var minFreeBytes: Int
  public var availableBytes: Int?
  public var activeTransfers: Int
  public var recent: [InboxRecentItem]
}

// MARK: Host E2EE Cloud Sync (`sync.*`)

public struct HostSyncBackendOption: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var name: String
  public var kind: String
  public var pluginId: String?
  public var description: String?
  public var requiresPro: Bool
}

public struct HostSyncOnlinePeer: Codable, Hashable, Sendable, Identifiable {
  public var hostId: String
  public var name: String
  public var platform: String
  public var id: String { hostId }
}

public struct HostSyncPendingApproval: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  /// `mcp_server`, `native_plugin`, `workflow`, or a future kind string.
  public var kind: String
  public var domain: String
  public var itemId: String
  public var sourceDevice: String?
  public var summary: String
  public var command: String?
  public var args: [String]?
  public var permissions: [String]?
  public var checksum: String
  public var status: String
  public var createdAt: Double
  public var updatedAt: Double
  public var decidedAt: Double?

  public init(
    id: String, kind: String, domain: String, itemId: String, sourceDevice: String? = nil, summary: String,
    command: String? = nil, args: [String]? = nil, permissions: [String]? = nil, checksum: String = "",
    status: String = "pending", createdAt: Double = 0, updatedAt: Double = 0, decidedAt: Double? = nil
  ) {
    self.id = id
    self.kind = kind
    self.domain = domain
    self.itemId = itemId
    self.sourceDevice = sourceDevice
    self.summary = summary
    self.command = command
    self.args = args
    self.permissions = permissions
    self.checksum = checksum
    self.status = status
    self.createdAt = createdAt
    self.updatedAt = updatedAt
    self.decidedAt = decidedAt
  }

  public var fullCommandLine: String? {
    guard let command, !command.isEmpty else { return nil }
    if let args, !args.isEmpty { return ([command] + args).joined(separator: " ") }
    return command
  }
}

public struct HostSyncConflict: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var domain: String
  public var itemId: String
  public var title: String
  public var detectedAt: Double
  public var localUpdatedAt: Double
  public var remoteUpdatedAt: Double
  public var localDeviceName: String
  public var remoteDeviceName: String
  public var localPreview: String
  public var remotePreview: String

  public init(
    id: String, domain: String, itemId: String, title: String, detectedAt: Double = 0, localUpdatedAt: Double = 0,
    remoteUpdatedAt: Double = 0, localDeviceName: String = "", remoteDeviceName: String = "",
    localPreview: String = "", remotePreview: String = ""
  ) {
    self.id = id
    self.domain = domain
    self.itemId = itemId
    self.title = title
    self.detectedAt = detectedAt
    self.localUpdatedAt = localUpdatedAt
    self.remoteUpdatedAt = remoteUpdatedAt
    self.localDeviceName = localDeviceName
    self.remoteDeviceName = remoteDeviceName
    self.localPreview = localPreview
    self.remotePreview = remotePreview
  }
}

public struct HostSyncKeyHandoffRequest: Codable, Hashable, Sendable, Identifiable {
  public var requestId: String
  /// `incoming` or `outgoing`.
  public var direction: String
  public var peerDeviceId: String
  public var peerDeviceName: String
  public var viaLabel: String
  public var sasCode: String
  public var createdAt: Double
  public var expiresAt: Double
  /// `pending`, `approved`, `rejected`, `expired`, `completed`, or `failed`.
  public var status: String
  public var error: String?

  public var id: String { requestId }

  public init(
    requestId: String, direction: String, peerDeviceId: String, peerDeviceName: String, viaLabel: String,
    sasCode: String, createdAt: Double = 0, expiresAt: Double = 0, status: String = "pending", error: String? = nil
  ) {
    self.requestId = requestId
    self.direction = direction
    self.peerDeviceId = peerDeviceId
    self.peerDeviceName = peerDeviceName
    self.viaLabel = viaLabel
    self.sasCode = sasCode
    self.createdAt = createdAt
    self.expiresAt = expiresAt
    self.status = status
    self.error = error
  }
}

public struct HostConfigSyncState: Codable, Hashable, Sendable {
  public var enabled: Bool
  public var status: String
  public var plan: String
  public var cloudOff: Bool
  public var keyInitialized: Bool
  public var keyFingerprint: String?
  public var lastSyncAt: Double?
  public var vaultGeneration: Int
  public var objectCount: Int
  public var syncedDomainCount: Int
  public var usedBytes: Int
  public var quotaBytes: Int?
  public var coreDomains: [String: Bool]
  public var optionalDomains: [String: Bool]
  public var backendId: String
  public var availableBackends: [HostSyncBackendOption]
  public var relayPushEnabled: Bool
  public var autoTrustPairedKeyHandoff: Bool?
  public var requireExecutableGate: Bool?
  public var pendingApprovals: [HostSyncPendingApproval]
  public var conflicts: [HostSyncConflict]
  public var handoff: HostSyncKeyHandoffRequest?
  public var onlinePeers: [HostSyncOnlinePeer]
  public var error: String?

  public var effectiveAutoTrustHandoff: Bool { autoTrustPairedKeyHandoff ?? true }
  public var effectiveRequireExecutableGate: Bool { requireExecutableGate ?? false }

  /// Pending approval items still awaiting a decision.
  public var activePendingApprovals: [HostSyncPendingApproval] {
    pendingApprovals.filter { $0.status == "pending" }
  }

  /// Active pending key handoff waiting for user confirmation.
  public var activeHandoff: HostSyncKeyHandoffRequest? {
    guard let handoff, handoff.status == "pending" else { return nil }
    return handoff
  }

  /// Total items waiting for local review on this computer.
  public var pendingAttentionCount: Int {
    activePendingApprovals.count + conflicts.count + (activeHandoff != nil ? 1 : 0)
  }

  private enum CodingKeys: String, CodingKey {
    case enabled, status, plan, cloudOff, keyInitialized, keyFingerprint, lastSyncAt, vaultGeneration
    case objectCount, syncedDomainCount, usedBytes, quotaBytes, coreDomains, optionalDomains
    case backendId, availableBackends, relayPushEnabled, autoTrustPairedKeyHandoff, requireExecutableGate
    case pendingApprovals, conflicts, handoff, onlinePeers, error
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    enabled = try c.decode(Bool.self, forKey: .enabled)
    status = try c.decode(String.self, forKey: .status)
    plan = try c.decode(String.self, forKey: .plan)
    cloudOff = try c.decode(Bool.self, forKey: .cloudOff)
    keyInitialized = try c.decode(Bool.self, forKey: .keyInitialized)
    keyFingerprint = try c.decodeIfPresent(String.self, forKey: .keyFingerprint)
    lastSyncAt = try c.decodeIfPresent(Double.self, forKey: .lastSyncAt)
    vaultGeneration = try c.decode(Int.self, forKey: .vaultGeneration)
    objectCount = try c.decode(Int.self, forKey: .objectCount)
    syncedDomainCount = try c.decode(Int.self, forKey: .syncedDomainCount)
    usedBytes = try c.decode(Int.self, forKey: .usedBytes)
    quotaBytes = try c.decodeIfPresent(Int.self, forKey: .quotaBytes)
    coreDomains = try c.decodeIfPresent([String: Bool].self, forKey: .coreDomains) ?? [:]
    optionalDomains = try c.decodeIfPresent([String: Bool].self, forKey: .optionalDomains) ?? [:]
    backendId = try c.decode(String.self, forKey: .backendId)
    availableBackends = try c.decodeIfPresent([HostSyncBackendOption].self, forKey: .availableBackends) ?? []
    relayPushEnabled = try c.decodeIfPresent(Bool.self, forKey: .relayPushEnabled) ?? false
    autoTrustPairedKeyHandoff = try c.decodeIfPresent(Bool.self, forKey: .autoTrustPairedKeyHandoff)
    requireExecutableGate = try c.decodeIfPresent(Bool.self, forKey: .requireExecutableGate)
    pendingApprovals = try c.decodeIfPresent([HostSyncPendingApproval].self, forKey: .pendingApprovals) ?? []
    conflicts = try c.decodeIfPresent([HostSyncConflict].self, forKey: .conflicts) ?? []
    handoff = try c.decodeIfPresent(HostSyncKeyHandoffRequest.self, forKey: .handoff)
    onlinePeers = try c.decodeIfPresent([HostSyncOnlinePeer].self, forKey: .onlinePeers) ?? []
    error = try c.decodeIfPresent(String.self, forKey: .error)
  }
}

extension HostClient {
  // MARK: Remote Port Forwards & Inbox

  public func forwardsStatus() async throws -> UserForwardsStatus {
    try await call("forwards.status")
  }

  public func disconnectAllForwards() async throws -> UserForwardsStatus {
    try await call("forwards.disconnectAll")
  }

  public func listLoopbackPorts() async throws -> [DiscoveredLoopbackPort] {
    try await call("forwards.listPorts")
  }

  public func inboxStatus() async throws -> HostInboxStatus {
    try await call("inbox.status")
  }

  // MARK: Remote Host Cloud Sync (`sync.*`)

  public func syncStatus() async throws -> HostConfigSyncState {
    try await call("sync.status")
  }

  public func syncNow() async throws -> HostConfigSyncState {
    try await call("sync.now")
  }

  public func setSyncEnabled(_ enabled: Bool) async throws -> HostConfigSyncState {
    try await call("sync.setEnabled", ["enabled": .bool(enabled)])
  }

  public func setSyncDomain(_ domain: String, enabled: Bool) async throws -> HostConfigSyncState {
    try await call("sync.setDomain", ["domain": .string(domain), "enabled": .bool(enabled)])
  }

  public func setSyncAutoTrustHandoff(_ enabled: Bool) async throws -> HostConfigSyncState {
    try await call("sync.setAutoTrustHandoff", ["enabled": .bool(enabled)])
  }

  public func setSyncRequireExecutableGate(_ enabled: Bool) async throws -> HostConfigSyncState {
    try await call("sync.setRequireExecutableGate", ["enabled": .bool(enabled)])
  }

  public func setSyncBackend(_ backendId: String) async throws -> HostConfigSyncState {
    try await call("sync.setBackend", ["backendId": .string(backendId)])
  }

  public func requestSyncKeyHandoff(targetHostId: String? = nil) async throws -> HostConfigSyncState {
    var params: JSONObject = [:]
    if let targetHostId { params["targetHostId"] = .string(targetHostId) }
    return try await call("sync.handoff", .object(params))
  }

  public func resolveSyncGateItems(approveIds: [String], rejectIds: [String]) async throws -> HostConfigSyncState {
    try await call(
      "sync.resolveGateItems",
      [
        "approveIds": .array(approveIds.map(JSONValue.string)),
        "rejectIds": .array(rejectIds.map(JSONValue.string)),
      ])
  }

  public func approveSyncKeyHandoff(requestId: String) async throws -> HostConfigSyncState {
    try await call("sync.approveKeyHandoff", ["requestId": .string(requestId)])
  }

  public func rejectSyncKeyHandoff(requestId: String) async throws -> HostConfigSyncState {
    try await call("sync.rejectKeyHandoff", ["requestId": .string(requestId)])
  }
}
