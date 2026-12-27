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

  private enum CodingKeys: String, CodingKey {
    case dir, requireConfirm, minFreeBytes
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    dir = try c.decodeIfPresent(String.self, forKey: .dir)
    requireConfirm = try c.decodeIfPresent(Bool.self, forKey: .requireConfirm) ?? false
    minFreeBytes = try c.decodeIfPresent(Int.self, forKey: .minFreeBytes) ?? (512 * 1024 * 1024)
  }
}

public struct ActiveUserForwardTunnel: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var deviceId: String
  public var deviceName: String
  public var host: String
  public var port: Int
  public var via: String?
  public var relayLabel: String?
  public var openedAt: Double

  public init(
    id: String,
    deviceId: String = "",
    deviceName: String = "",
    host: String = "",
    port: Int = 0,
    via: String? = nil,
    relayLabel: String? = nil,
    openedAt: Double = 0
  ) {
    self.id = id
    self.deviceId = deviceId
    self.deviceName = deviceName
    self.host = host
    self.port = port
    self.via = via
    self.relayLabel = relayLabel
    self.openedAt = openedAt
  }

  private enum CodingKeys: String, CodingKey {
    case id, deviceId, deviceName, host, port, via, relayLabel, openedAt
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
    deviceId = try c.decodeIfPresent(String.self, forKey: .deviceId) ?? ""
    deviceName = try c.decodeIfPresent(String.self, forKey: .deviceName) ?? ""
    host = try c.decodeIfPresent(String.self, forKey: .host) ?? ""
    port = try c.decodeIfPresent(Int.self, forKey: .port) ?? 0
    via = try c.decodeIfPresent(String.self, forKey: .via)
    relayLabel = try c.decodeIfPresent(String.self, forKey: .relayLabel)
    openedAt = try c.decodeIfPresent(Double.self, forKey: .openedAt) ?? 0
  }
}

public struct UserForwardsStatus: Codable, Hashable, Sendable {
  public var enabled: Bool
  public var activeTunnels: [ActiveUserForwardTunnel]

  public init(enabled: Bool, activeTunnels: [ActiveUserForwardTunnel] = []) {
    self.enabled = enabled
    self.activeTunnels = activeTunnels
  }

  private enum CodingKeys: String, CodingKey {
    case enabled, activeTunnels
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
    activeTunnels = try c.decodeIfPresent([ActiveUserForwardTunnel].self, forKey: .activeTunnels) ?? []
  }
}

public struct DiscoveredLoopbackPort: Codable, Hashable, Sendable, Identifiable {
  public var host: String
  public var port: Int
  public var process: String?
  public var id: String { "\(host):\(port)" }

  public init(host: String, port: Int, process: String? = nil) {
    self.host = host
    self.port = port
    self.process = process
  }

  private enum CodingKeys: String, CodingKey {
    case host, port, process
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    host = try c.decodeIfPresent(String.self, forKey: .host) ?? ""
    port = try c.decodeIfPresent(Int.self, forKey: .port) ?? 0
    process = try c.decodeIfPresent(String.self, forKey: .process)
  }
}

public struct InboxRecentItem: Codable, Hashable, Sendable, Identifiable {
  public var transferId: String
  public var filename: String
  public var savedPath: String
  public var sizeBytes: Int
  public var deviceId: String
  public var deviceName: String
  public var receivedAt: Double
  public var sha256Verified: Bool?
  public var id: String { transferId }

  public init(
    transferId: String,
    filename: String = "",
    savedPath: String = "",
    sizeBytes: Int = 0,
    deviceId: String = "",
    deviceName: String = "",
    receivedAt: Double = 0,
    sha256Verified: Bool? = nil
  ) {
    self.transferId = transferId
    self.filename = filename
    self.savedPath = savedPath
    self.sizeBytes = sizeBytes
    self.deviceId = deviceId
    self.deviceName = deviceName
    self.receivedAt = receivedAt
    self.sha256Verified = sha256Verified
  }

  private enum CodingKeys: String, CodingKey {
    case transferId, filename, savedPath, sizeBytes, deviceId, deviceName, receivedAt, sha256Verified
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    transferId = try c.decodeIfPresent(String.self, forKey: .transferId) ?? ""
    filename = try c.decodeIfPresent(String.self, forKey: .filename) ?? ""
    savedPath = try c.decodeIfPresent(String.self, forKey: .savedPath) ?? ""
    sizeBytes = try c.decodeIfPresent(Int.self, forKey: .sizeBytes) ?? 0
    deviceId = try c.decodeIfPresent(String.self, forKey: .deviceId) ?? ""
    deviceName = try c.decodeIfPresent(String.self, forKey: .deviceName) ?? ""
    receivedAt = try c.decodeIfPresent(Double.self, forKey: .receivedAt) ?? 0
    sha256Verified = try c.decodeIfPresent(Bool.self, forKey: .sha256Verified)
  }
}

public struct HostInboxStatus: Codable, Hashable, Sendable {
  public var resolvedDir: String
  public var defaultDir: String?
  public var isCustomDir: Bool
  public var freeBytes: Int?
  public var requireConfirm: Bool
  public var canAsk: Bool?
  public var minFreeBytes: Int
  public var activeTransfers: Int
  public var recent: [InboxRecentItem]

  public init(
    resolvedDir: String = "",
    defaultDir: String? = nil,
    isCustomDir: Bool = false,
    freeBytes: Int? = nil,
    requireConfirm: Bool = false,
    canAsk: Bool? = nil,
    minFreeBytes: Int = 0,
    activeTransfers: Int = 0,
    recent: [InboxRecentItem] = []
  ) {
    self.resolvedDir = resolvedDir
    self.defaultDir = defaultDir
    self.isCustomDir = isCustomDir
    self.freeBytes = freeBytes
    self.requireConfirm = requireConfirm
    self.canAsk = canAsk
    self.minFreeBytes = minFreeBytes
    self.activeTransfers = activeTransfers
    self.recent = recent
  }

  private enum CodingKeys: String, CodingKey {
    case resolvedDir, defaultDir, isCustomDir, freeBytes, requireConfirm, canAsk, minFreeBytes, activeTransfers, recent
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    resolvedDir = try c.decodeIfPresent(String.self, forKey: .resolvedDir) ?? ""
    defaultDir = try c.decodeIfPresent(String.self, forKey: .defaultDir)
    isCustomDir = try c.decodeIfPresent(Bool.self, forKey: .isCustomDir) ?? false
    freeBytes = try c.decodeIfPresent(Int.self, forKey: .freeBytes)
    requireConfirm = try c.decodeIfPresent(Bool.self, forKey: .requireConfirm) ?? false
    canAsk = try c.decodeIfPresent(Bool.self, forKey: .canAsk)
    minFreeBytes = try c.decodeIfPresent(Int.self, forKey: .minFreeBytes) ?? 0
    activeTransfers = try c.decodeIfPresent(Int.self, forKey: .activeTransfers) ?? 0
    recent = try c.decodeIfPresent([InboxRecentItem].self, forKey: .recent) ?? []
  }
}

// MARK: Host E2EE Cloud Sync (`sync.*`)

public struct HostSyncBackendOption: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var name: String
  public var kind: String
  public var pluginId: String?
  public var description: String?
  public var requiresPro: Bool

  public init(
    id: String, name: String, kind: String = "", pluginId: String? = nil, description: String? = nil,
    requiresPro: Bool = false
  ) {
    self.id = id
    self.name = name
    self.kind = kind
    self.pluginId = pluginId
    self.description = description
    self.requiresPro = requiresPro
  }

  private enum CodingKeys: String, CodingKey {
    case id, name, kind, pluginId, description, requiresPro
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
    kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? ""
    pluginId = try c.decodeIfPresent(String.self, forKey: .pluginId)
    description = try c.decodeIfPresent(String.self, forKey: .description)
    requiresPro = try c.decodeIfPresent(Bool.self, forKey: .requiresPro) ?? false
  }
}

public struct HostSyncOnlinePeer: Codable, Hashable, Sendable, Identifiable {
  public var hostId: String
  public var name: String
  public var platform: String
  public var id: String { hostId }

  public init(hostId: String, name: String = "", platform: String = "") {
    self.hostId = hostId
    self.name = name
    self.platform = platform
  }

  private enum CodingKeys: String, CodingKey {
    case hostId, name, platform
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    hostId = try c.decode(String.self, forKey: .hostId)
    name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
    platform = try c.decodeIfPresent(String.self, forKey: .platform) ?? ""
  }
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
    id: String, kind: String, domain: String, itemId: String, sourceDevice: String? = nil, summary: String = "",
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

  private enum CodingKeys: String, CodingKey {
    case id, kind, domain, itemId, sourceDevice, summary, command, args, permissions, checksum, status
    case createdAt, updatedAt, decidedAt
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    kind = try c.decode(String.self, forKey: .kind)
    domain = try c.decode(String.self, forKey: .domain)
    itemId = try c.decode(String.self, forKey: .itemId)
    sourceDevice = try c.decodeIfPresent(String.self, forKey: .sourceDevice)
    summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
    command = try c.decodeIfPresent(String.self, forKey: .command)
    args = try c.decodeIfPresent([String].self, forKey: .args)
    permissions = try c.decodeIfPresent([String].self, forKey: .permissions)
    checksum = try c.decodeIfPresent(String.self, forKey: .checksum) ?? ""
    status = try c.decodeIfPresent(String.self, forKey: .status) ?? "pending"
    createdAt = try c.decodeIfPresent(Double.self, forKey: .createdAt) ?? 0
    updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
    decidedAt = try c.decodeIfPresent(Double.self, forKey: .decidedAt)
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

  private enum CodingKeys: String, CodingKey {
    case id, domain, itemId, title, detectedAt, localUpdatedAt, remoteUpdatedAt
    case localDeviceName, remoteDeviceName, localPreview, remotePreview
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    domain = try c.decode(String.self, forKey: .domain)
    itemId = try c.decode(String.self, forKey: .itemId)
    title = try c.decode(String.self, forKey: .title)
    detectedAt = try c.decodeIfPresent(Double.self, forKey: .detectedAt) ?? 0
    localUpdatedAt = try c.decodeIfPresent(Double.self, forKey: .localUpdatedAt) ?? 0
    remoteUpdatedAt = try c.decodeIfPresent(Double.self, forKey: .remoteUpdatedAt) ?? 0
    localDeviceName = try c.decodeIfPresent(String.self, forKey: .localDeviceName) ?? ""
    remoteDeviceName = try c.decodeIfPresent(String.self, forKey: .remoteDeviceName) ?? ""
    localPreview = try c.decodeIfPresent(String.self, forKey: .localPreview) ?? ""
    remotePreview = try c.decodeIfPresent(String.self, forKey: .remotePreview) ?? ""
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
    requestId: String, direction: String, peerDeviceId: String, peerDeviceName: String = "", viaLabel: String = "",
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

  private enum CodingKeys: String, CodingKey {
    case requestId, direction, peerDeviceId, peerDeviceName, viaLabel, sasCode, createdAt, expiresAt, status, error
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    requestId = try c.decode(String.self, forKey: .requestId)
    direction = try c.decode(String.self, forKey: .direction)
    peerDeviceId = try c.decode(String.self, forKey: .peerDeviceId)
    peerDeviceName = try c.decodeIfPresent(String.self, forKey: .peerDeviceName) ?? ""
    viaLabel = try c.decodeIfPresent(String.self, forKey: .viaLabel) ?? ""
    sasCode = try c.decode(String.self, forKey: .sasCode)
    createdAt = try c.decodeIfPresent(Double.self, forKey: .createdAt) ?? 0
    expiresAt = try c.decodeIfPresent(Double.self, forKey: .expiresAt) ?? 0
    status = try c.decodeIfPresent(String.self, forKey: .status) ?? "pending"
    error = try c.decodeIfPresent(String.self, forKey: .error)
  }
}

/// A copy of the synced parts a host kept before a sync changed them.
public struct HostSyncSnapshot: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  /// Unix milliseconds.
  public var createdAt: Double
  public var itemCount: Int
  public var sizeBytes: Int

  public init(id: String, createdAt: Double, itemCount: Int = 0, sizeBytes: Int = 0) {
    self.id = id
    self.createdAt = createdAt
    self.itemCount = itemCount
    self.sizeBytes = sizeBytes
  }

  private enum CodingKeys: String, CodingKey {
    case id, createdAt, itemCount, sizeBytes
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    createdAt = try c.decode(Double.self, forKey: .createdAt)
    itemCount = try c.decodeIfPresent(Int.self, forKey: .itemCount) ?? 0
    sizeBytes = try c.decodeIfPresent(Int.self, forKey: .sizeBytes) ?? 0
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
  /// The copies kept there, the newest first; nil from hosts that do not say.
  public var snapshots: [HostSyncSnapshot]?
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
    case pendingApprovals, conflicts, snapshots, handoff, onlinePeers, error
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
    status = try c.decodeIfPresent(String.self, forKey: .status) ?? "idle"
    plan = try c.decodeIfPresent(String.self, forKey: .plan) ?? "free"
    cloudOff = try c.decodeIfPresent(Bool.self, forKey: .cloudOff) ?? false
    keyInitialized = try c.decodeIfPresent(Bool.self, forKey: .keyInitialized) ?? false
    keyFingerprint = try c.decodeIfPresent(String.self, forKey: .keyFingerprint)
    lastSyncAt = try c.decodeIfPresent(Double.self, forKey: .lastSyncAt)
    vaultGeneration = try c.decodeIfPresent(Int.self, forKey: .vaultGeneration) ?? 0
    objectCount = try c.decodeIfPresent(Int.self, forKey: .objectCount) ?? 0
    syncedDomainCount = try c.decodeIfPresent(Int.self, forKey: .syncedDomainCount) ?? 0
    usedBytes = try c.decodeIfPresent(Int.self, forKey: .usedBytes) ?? 0
    quotaBytes = try c.decodeIfPresent(Int.self, forKey: .quotaBytes)
    coreDomains = try c.decodeIfPresent([String: Bool].self, forKey: .coreDomains) ?? [:]
    optionalDomains = try c.decodeIfPresent([String: Bool].self, forKey: .optionalDomains) ?? [:]
    backendId = try c.decodeIfPresent(String.self, forKey: .backendId) ?? ""
    availableBackends = try c.decodeIfPresent([HostSyncBackendOption].self, forKey: .availableBackends) ?? []
    relayPushEnabled = try c.decodeIfPresent(Bool.self, forKey: .relayPushEnabled) ?? false
    autoTrustPairedKeyHandoff = try c.decodeIfPresent(Bool.self, forKey: .autoTrustPairedKeyHandoff)
    requireExecutableGate = try c.decodeIfPresent(Bool.self, forKey: .requireExecutableGate)
    pendingApprovals = try c.decodeIfPresent([HostSyncPendingApproval].self, forKey: .pendingApprovals) ?? []
    conflicts = try c.decodeIfPresent([HostSyncConflict].self, forKey: .conflicts) ?? []
    // One that does not read leaves the rest of the state.
    snapshots = try? c.decodeIfPresent([HostSyncSnapshot].self, forKey: .snapshots)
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
}
