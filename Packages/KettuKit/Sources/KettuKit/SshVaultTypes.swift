import Foundation

// Full Managed SSH vault, credentials, host-key probe, port forwards, and audit log wire types
// matching desktop `src/shared/ssh-vault.ts`. Reuses `SshServerTier`, `SshAccessLevel`, and
// `SshAccessLease` from `SshSessionTypes.swift`.

public enum SshAuthType: String, Codable, Hashable, Sendable, CaseIterable {
  case managedKey = "managed_key"
  case managedPassword = "managed_password"
  case keyFile = "key_file"
  case sshAgent = "ssh_agent"

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = SshAuthType(rawValue: raw) ?? .managedKey
  }
}

public enum SshAgentProvider: String, Codable, Hashable, Sendable, CaseIterable {
  case onePassword = "1password"
  case system
  case custom

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = SshAgentProvider(rawValue: raw) ?? .onePassword
  }
}

public struct SshHostKey: Codable, Hashable, Sendable {
  public var algorithm: String
  public var fingerprint: String
  public var verifiedAt: Double

  public init(algorithm: String, fingerprint: String, verifiedAt: Double = 0) {
    self.algorithm = algorithm
    self.fingerprint = fingerprint
    self.verifiedAt = verifiedAt
  }
}

public struct SshCredentialMeta: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var name: String
  public var authType: SshAuthType
  public var keyAlgorithm: String?
  public var keyFingerprint: String?
  public var hasPassphrase: Bool?
  public var keyFilePath: String?
  public var agentProvider: SshAgentProvider?
  public var agentSocketPath: String?
  public var agentPublicKey: String?
  public var updatedAt: Double
  public var deletedAt: Double?

  public init(
    id: String, name: String, authType: SshAuthType = .managedKey, keyAlgorithm: String? = nil,
    keyFingerprint: String? = nil, hasPassphrase: Bool? = nil, keyFilePath: String? = nil,
    agentProvider: SshAgentProvider? = nil, agentSocketPath: String? = nil,
    agentPublicKey: String? = nil, updatedAt: Double = 0, deletedAt: Double? = nil
  ) {
    self.id = id
    self.name = name
    self.authType = authType
    self.keyAlgorithm = keyAlgorithm
    self.keyFingerprint = keyFingerprint
    self.hasPassphrase = hasPassphrase
    self.keyFilePath = keyFilePath
    self.agentProvider = agentProvider
    self.agentSocketPath = agentSocketPath
    self.agentPublicKey = agentPublicKey
    self.updatedAt = updatedAt
    self.deletedAt = deletedAt
  }

  private enum CodingKeys: String, CodingKey {
    case id, name, authType, keyAlgorithm, keyFingerprint, hasPassphrase, keyFilePath
    case agentProvider, agentSocketPath, agentPublicKey, updatedAt, deletedAt
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
    authType = try c.decodeIfPresent(SshAuthType.self, forKey: .authType) ?? .managedKey
    keyAlgorithm = try c.decodeIfPresent(String.self, forKey: .keyAlgorithm)
    keyFingerprint = try c.decodeIfPresent(String.self, forKey: .keyFingerprint)
    hasPassphrase = try c.decodeIfPresent(Bool.self, forKey: .hasPassphrase)
    keyFilePath = try c.decodeIfPresent(String.self, forKey: .keyFilePath)
    agentProvider = try c.decodeIfPresent(SshAgentProvider.self, forKey: .agentProvider)
    agentSocketPath = try c.decodeIfPresent(String.self, forKey: .agentSocketPath)
    agentPublicKey = try c.decodeIfPresent(String.self, forKey: .agentPublicKey)
    updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
    deletedAt = try c.decodeIfPresent(Double.self, forKey: .deletedAt)
  }
}

public struct SshVaultServer: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var alias: String
  /// What the owner calls it; nil shows the alias.
  public var name: String?
  public var host: String
  public var port: Int
  public var username: String
  public var groups: [String]
  public var tier: SshServerTier
  public var note: String
  public var jumpServerId: String?
  public var credentialId: String?
  public var hostKey: SshHostKey?
  /// What the host's last check of it found.
  public var lastCheck: SshServerCheck?
  /// `ssh_config` when it signs in the way the host's own SSH does.
  public var signIn: String?
  public var updatedAt: Double
  public var deletedAt: Double?

  /// Its name, or its alias without one.
  public var title: String { name.flatMap { $0.isEmpty ? nil : $0 } ?? alias }

  public var endpoint: String {
    port == 22 ? "\(username)@\(host)" : "\(username)@\(host):\(port)"
  }

  public init(
    id: String, alias: String, host: String, port: Int = 22, username: String = "",
    groups: [String] = [], tier: SshServerTier = .standard, note: String = "",
    jumpServerId: String? = nil, credentialId: String? = nil, hostKey: SshHostKey? = nil,
    updatedAt: Double = 0, deletedAt: Double? = nil
  ) {
    self.id = id
    self.alias = alias
    self.host = host
    self.port = port
    self.username = username
    self.groups = groups
    self.tier = tier
    self.note = note
    self.jumpServerId = jumpServerId
    self.credentialId = credentialId
    self.hostKey = hostKey
    self.updatedAt = updatedAt
    self.deletedAt = deletedAt
  }

  private enum CodingKeys: String, CodingKey {
    case id, alias, host, port, username, groups, tier, note
    case jumpServerId, credentialId, hostKey, updatedAt, deletedAt, name, lastCheck, signIn
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    alias = try c.decodeIfPresent(String.self, forKey: .alias) ?? ""
    host = try c.decodeIfPresent(String.self, forKey: .host) ?? ""
    port = try c.decodeIfPresent(Int.self, forKey: .port) ?? 22
    username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
    groups = try c.decodeIfPresent([String].self, forKey: .groups) ?? []
    tier = try c.decodeIfPresent(SshServerTier.self, forKey: .tier) ?? .standard
    note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
    jumpServerId = try c.decodeIfPresent(String.self, forKey: .jumpServerId)
    credentialId = try c.decodeIfPresent(String.self, forKey: .credentialId)
    hostKey = try c.decodeIfPresent(SshHostKey.self, forKey: .hostKey)
    name = try c.decodeIfPresent(String.self, forKey: .name)
    lastCheck = try? c.decodeIfPresent(SshServerCheck.self, forKey: .lastCheck)
    signIn = try c.decodeIfPresent(String.self, forKey: .signIn)
    updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
    deletedAt = try c.decodeIfPresent(Double.self, forKey: .deletedAt)
  }
}

/// How a server answered the last time the host tried it.
public struct SshServerCheck: Codable, Hashable, Sendable {
  public struct Key: Codable, Hashable, Sendable {
    public var algorithm: String
    public var fingerprint: String
  }

  /// `ready`, `signin_failed`, `new_host_key`, `host_key_changed`, `unreachable` or `git_only`.
  public var status: String
  /// Unix milliseconds.
  public var checkedAt: Double
  public var latencyMs: Double?
  public var error: String?
  public var offeredKey: Key?
  public var expectedKey: Key?
}

/// A host the computer's own SSH configuration names, which can join the servers.
public struct SshConfigCandidate: Hashable, Sendable, Identifiable {
  public var alias: String
  public var host: String
  public var port: Int
  public var username: String
  public var jumpAlias: String?
  /// It only serves Git, so agents have nothing to run on it.
  public var gitOnly: Bool
  public var alreadyAdded: Bool
  /// The candidate as the host sent it, which it takes back whole.
  public var json: JSONValue

  public var id: String { alias }

  public init?(json: JSONValue) {
    guard let alias = json["alias"]?.stringValue, !alias.isEmpty else { return nil }
    self.alias = alias
    host = json["host"]?.stringValue ?? alias
    port = json["port"]?.intValue ?? 22
    username = json["username"]?.stringValue ?? ""
    jumpAlias = json["jumpAlias"]?.stringValue
    gitOnly = json["gitOnly"]?.boolValue ?? false
    alreadyAdded = json["alreadyAdded"]?.boolValue ?? false
    self.json = json
  }
}

public struct SshVaultFullSnapshot: Codable, Hashable, Sendable {
  public var enabled: Bool
  public var servers: [SshVaultServer]
  public var credentials: [SshCredentialMeta]
  public var plainTextSecrets: Bool

  public static let empty = SshVaultFullSnapshot(
    enabled: false, servers: [], credentials: [], plainTextSecrets: false)

  public var activeServers: [SshVaultServer] {
    servers.filter { $0.deletedAt == nil }
  }

  public var activeCredentials: [SshCredentialMeta] {
    credentials.filter { $0.deletedAt == nil }
  }

  public init(
    enabled: Bool = false, servers: [SshVaultServer] = [], credentials: [SshCredentialMeta] = [],
    plainTextSecrets: Bool = false
  ) {
    self.enabled = enabled
    self.servers = servers
    self.credentials = credentials
    self.plainTextSecrets = plainTextSecrets
  }

  private enum CodingKeys: String, CodingKey {
    case enabled, servers, credentials, plainTextSecrets
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
    servers = try c.decodeIfPresent([SshVaultServer].self, forKey: .servers) ?? []
    credentials = try c.decodeIfPresent([SshCredentialMeta].self, forKey: .credentials) ?? []
    plainTextSecrets = try c.decodeIfPresent(Bool.self, forKey: .plainTextSecrets) ?? false
  }
}

public struct SshServerUpsertInput: Hashable, Sendable {
  public var id: String?
  public var alias: String
  public var host: String
  public var port: Int
  public var username: String
  public var groups: [String]
  public var tier: SshServerTier
  public var note: String
  public var jumpServerId: String?
  public var credentialId: String?
  /// What the owner calls it, when that differs from the alias; empty clears it.
  public var name: String?

  public init(
    id: String? = nil, alias: String, host: String, port: Int = 22, username: String,
    groups: [String] = [], tier: SshServerTier = .standard, note: String = "",
    jumpServerId: String? = nil, credentialId: String? = nil, name: String? = nil
  ) {
    self.name = name
    self.id = id
    self.alias = alias
    self.host = host
    self.port = port
    self.username = username
    self.groups = groups
    self.tier = tier
    self.note = note
    self.jumpServerId = jumpServerId
    self.credentialId = credentialId
  }

  public var json: JSONValue {
    var obj: JSONObject = [
      "alias": .string(alias),
      "host": .string(host),
      "port": .int(port),
      "username": .string(username),
      "groups": .array(groups.map(JSONValue.string)),
      "tier": .string(tier.rawValue),
      "note": .string(note),
      "jumpServerId": jumpServerId.map(JSONValue.string) ?? .null,
      "credentialId": credentialId.map(JSONValue.string) ?? .null,
    ]
    if let id { obj["id"] = .string(id) }
    if let name { obj["name"] = name.isEmpty ? .null : .string(name) }
    return .object(obj)
  }
}

public struct SshCredentialUpsertInput: Hashable, Sendable {
  public var id: String?
  public var name: String
  public var authType: SshAuthType
  public var privateKey: String?
  public var passphrase: String?
  public var password: String?
  public var keyFilePath: String?
  public var agentProvider: SshAgentProvider?
  public var agentSocketPath: String?
  public var agentPublicKey: String?

  public init(
    id: String? = nil, name: String, authType: SshAuthType = .managedKey,
    privateKey: String? = nil, passphrase: String? = nil, password: String? = nil,
    keyFilePath: String? = nil, agentProvider: SshAgentProvider? = nil,
    agentSocketPath: String? = nil, agentPublicKey: String? = nil
  ) {
    self.id = id
    self.name = name
    self.authType = authType
    self.privateKey = privateKey
    self.passphrase = passphrase
    self.password = password
    self.keyFilePath = keyFilePath
    self.agentProvider = agentProvider
    self.agentSocketPath = agentSocketPath
    self.agentPublicKey = agentPublicKey
  }

  public var json: JSONValue {
    var obj: JSONObject = [
      "name": .string(name),
      "authType": .string(authType.rawValue),
    ]
    if let id { obj["id"] = .string(id) }
    if let privateKey, !privateKey.isEmpty { obj["privateKey"] = .string(privateKey) }
    if let passphrase, !passphrase.isEmpty { obj["passphrase"] = .string(passphrase) }
    if let password, !password.isEmpty { obj["password"] = .string(password) }
    if let keyFilePath, !keyFilePath.isEmpty { obj["keyFilePath"] = .string(keyFilePath) }
    if let agentProvider { obj["agentProvider"] = .string(agentProvider.rawValue) }
    if let agentSocketPath, !agentSocketPath.isEmpty { obj["agentSocketPath"] = .string(agentSocketPath) }
    if let agentPublicKey, !agentPublicKey.isEmpty { obj["agentPublicKey"] = .string(agentPublicKey) }
    return .object(obj)
  }
}

public struct SshTrustHostKeyEntry: Codable, Hashable, Sendable {
  public var serverId: String
  public var algorithm: String
  public var fingerprint: String
  // A server that signs in as the host's own SSH does needs the key itself.
  public var publicKeyBase64: String?
  public var hostPattern: String?
  /// It takes the place of the key trusted before.
  public var replace: Bool?

  public init(
    serverId: String, algorithm: String, fingerprint: String, publicKeyBase64: String? = nil,
    hostPattern: String? = nil, replace: Bool? = nil
  ) {
    self.serverId = serverId
    self.algorithm = algorithm
    self.fingerprint = fingerprint
    self.publicKeyBase64 = publicKeyBase64
    self.hostPattern = hostPattern
    self.replace = replace
  }
}

public enum SshAuditAction: String, Codable, Hashable, Sendable, CaseIterable {
  case grant
  case revoke
  case readFile = "read_file"
  case exec
  case listPorts = "list_ports"
  case portForward = "port_forward"
  case blocked

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = SshAuditAction(rawValue: raw) ?? .exec
  }
}

public struct SshAuditRecord: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var timestamp: Double
  public var hostName: String
  public var sessionId: String
  public var agentName: String
  public var action: SshAuditAction
  public var servers: [String]
  public var tier: SshServerTier?
  public var command: String?
  public var path: String?
  public var summary: String
  public var exitCodes: [String: Int?]?
  public var approvedByDevice: String?
  public var ok: Bool

  public init(
    id: String, timestamp: Double, hostName: String = "", sessionId: String = "", agentName: String = "",
    action: SshAuditAction, servers: [String] = [], tier: SshServerTier? = nil, command: String? = nil,
    path: String? = nil, summary: String = "", exitCodes: [String: Int?]? = nil,
    approvedByDevice: String? = nil, ok: Bool = true
  ) {
    self.id = id
    self.timestamp = timestamp
    self.hostName = hostName
    self.sessionId = sessionId
    self.agentName = agentName
    self.action = action
    self.servers = servers
    self.tier = tier
    self.command = command
    self.path = path
    self.summary = summary
    self.exitCodes = exitCodes
    self.approvedByDevice = approvedByDevice
    self.ok = ok
  }

  private enum CodingKeys: String, CodingKey {
    case id, timestamp, hostName, sessionId, agentName, action, servers
    case tier, command, path, summary, exitCodes, approvedByDevice, ok
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    timestamp = try c.decodeIfPresent(Double.self, forKey: .timestamp) ?? 0
    hostName = try c.decodeIfPresent(String.self, forKey: .hostName) ?? ""
    sessionId = try c.decodeIfPresent(String.self, forKey: .sessionId) ?? ""
    agentName = try c.decodeIfPresent(String.self, forKey: .agentName) ?? ""
    action = try c.decodeIfPresent(SshAuditAction.self, forKey: .action) ?? .exec
    servers = try c.decodeIfPresent([String].self, forKey: .servers) ?? []
    tier = try c.decodeIfPresent(SshServerTier.self, forKey: .tier)
    command = try c.decodeIfPresent(String.self, forKey: .command)
    path = try c.decodeIfPresent(String.self, forKey: .path)
    summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
    exitCodes = try? c.decodeIfPresent([String: Int?].self, forKey: .exitCodes)
    approvedByDevice = try c.decodeIfPresent(String.self, forKey: .approvedByDevice)
    ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? true
  }
}

public struct SshAuditQuery: Hashable, Sendable {
  public var action: SshAuditAction?
  public var query: String?
  public var limit: Int?

  public init(action: SshAuditAction? = nil, query: String? = nil, limit: Int? = nil) {
    self.action = action
    self.query = query
    self.limit = limit
  }

  public var json: JSONValue {
    var obj: JSONObject = [:]
    if let action { obj["action"] = .string(action.rawValue) }
    if let query, !query.isEmpty { obj["query"] = .string(query) }
    if let limit { obj["limit"] = .int(limit) }
    return .object(obj)
  }
}

public enum SshProbeStatus: String, Codable, Hashable, Sendable {
  case verified
  case newFingerprint = "new_fingerprint"
  case mismatch
  case authFailed = "auth_failed"
  case gitOnly = "git_only"
  case unreachable
  case error

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = SshProbeStatus(rawValue: raw) ?? .error
  }
}

public struct SshProbeResult: Codable, Hashable, Sendable, Identifiable {
  public var serverId: String
  public var alias: String
  public var host: String
  public var port: Int
  public var username: String
  public var jumpAlias: String?
  public var status: SshProbeStatus
  public var algorithm: String?
  public var fingerprint: String?
  public var expectedAlgorithm: String?
  public var expectedFingerprint: String?
  public var latencyMs: Int?
  public var error: String?
  public var publicKeyBase64: String?
  public var hostPattern: String?

  public var id: String { serverId }

  public init(
    serverId: String, alias: String, host: String, port: Int = 22, username: String = "",
    jumpAlias: String? = nil, status: SshProbeStatus, algorithm: String? = nil,
    fingerprint: String? = nil, expectedAlgorithm: String? = nil, expectedFingerprint: String? = nil,
    latencyMs: Int? = nil, error: String? = nil
  ) {
    self.serverId = serverId
    self.alias = alias
    self.host = host
    self.port = port
    self.username = username
    self.jumpAlias = jumpAlias
    self.status = status
    self.algorithm = algorithm
    self.fingerprint = fingerprint
    self.expectedAlgorithm = expectedAlgorithm
    self.expectedFingerprint = expectedFingerprint
    self.latencyMs = latencyMs
    self.error = error
  }

  private enum CodingKeys: String, CodingKey {
    case serverId, alias, host, port, username, jumpAlias, status
    case algorithm, fingerprint, expectedAlgorithm, expectedFingerprint, latencyMs, error
    case publicKeyBase64, hostPattern
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    serverId = try c.decode(String.self, forKey: .serverId)
    alias = try c.decodeIfPresent(String.self, forKey: .alias) ?? ""
    host = try c.decodeIfPresent(String.self, forKey: .host) ?? ""
    port = try c.decodeIfPresent(Int.self, forKey: .port) ?? 22
    username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
    jumpAlias = try c.decodeIfPresent(String.self, forKey: .jumpAlias)
    status = try c.decodeIfPresent(SshProbeStatus.self, forKey: .status) ?? .error
    algorithm = try c.decodeIfPresent(String.self, forKey: .algorithm)
    fingerprint = try c.decodeIfPresent(String.self, forKey: .fingerprint)
    expectedAlgorithm = try c.decodeIfPresent(String.self, forKey: .expectedAlgorithm)
    expectedFingerprint = try c.decodeIfPresent(String.self, forKey: .expectedFingerprint)
    if let ms = try? c.decodeIfPresent(Double.self, forKey: .latencyMs) {
      latencyMs = Int(ms.rounded())
    } else {
      latencyMs = try c.decodeIfPresent(Int.self, forKey: .latencyMs)
    }
    error = try c.decodeIfPresent(String.self, forKey: .error)
    publicKeyBase64 = try c.decodeIfPresent(String.self, forKey: .publicKeyBase64)
    hostPattern = try c.decodeIfPresent(String.self, forKey: .hostPattern)
  }
}

public struct SshPortForward: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var sessionId: String
  public var serverId: String
  public var serverAlias: String
  public var remoteHost: String
  public var remotePort: Int
  public var localHost: String
  public var localPort: Int
  public var previewUrl: String
  public var createdAt: Double

  public init(
    id: String, sessionId: String = "", serverId: String = "", serverAlias: String = "",
    remoteHost: String = "127.0.0.1", remotePort: Int = 0, localHost: String = "127.0.0.1",
    localPort: Int = 0, previewUrl: String = "", createdAt: Double = 0
  ) {
    self.id = id
    self.sessionId = sessionId
    self.serverId = serverId
    self.serverAlias = serverAlias
    self.remoteHost = remoteHost
    self.remotePort = remotePort
    self.localHost = localHost
    self.localPort = localPort
    self.previewUrl = previewUrl
    self.createdAt = createdAt
  }
}
