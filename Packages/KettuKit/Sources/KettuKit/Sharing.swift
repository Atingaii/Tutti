import Foundation

// Artifacts published as links: the host publishes them with its own Kettu account, and tells
// its owner's devices what it published. Field names match the host's JSON.

/// Who can open a page published to Kettu: its publisher signed in, whoever enters its access
/// code, or anyone with the link. Pages on Cloudflare are always public.
public enum ShareAccess: String, Codable, Hashable, Sendable, CaseIterable {
  case `private`, code, `public`

  public init(from decoder: any Decoder) throws {
    // A level this app does not know opens to more people than private, so it reads as public.
    self = ShareAccess(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .public
  }
}

/// Access code rules matching the host: 4 to 16 lowercase ASCII letters or digits.
public enum ShareAccessCode {
  public static let minLength = 4
  public static let maxLength = 16
  private static let randomAlphabet = Array("23456789abcdefghjkmnpqrstuvwxyz")

  /// Trims outer whitespace and lowercases ASCII letters.
  public static func normalize(_ raw: String) -> String {
    raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
  }

  /// Validates and normalizes an access code; returns nil when not 4–16 ASCII alphanumerics.
  public static func parse(_ raw: String) -> String? {
    let normalized = normalize(raw)
    guard (minLength...maxLength).contains(normalized.utf8.count) else { return nil }
    guard normalized.utf8.allSatisfy({ (0x30...0x39).contains($0) || (0x61...0x7A).contains($0) }) else {
      return nil
    }
    return normalized
  }

  /// Generates a 4-character random code without ambiguous characters (0/o/1/l/i).
  public static func random() -> String {
    String((0..<minLength).map { _ in randomAlphabet[Int.random(in: 0..<randomAlphabet.count)] })
  }
}

/// Where a page is published.
public enum SharingTarget: String, Codable, Hashable, Sendable {
  case kettu, cloudflare
  case other

  public init(from decoder: any Decoder) throws {
    self = SharingTarget(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
  }
}

public struct PublishedArtifact: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  /// Always the address the service gave.
  public var url: String
  /// The version the page shows.
  public var version: Int
  public var publishedAt: Double
  public var target: SharingTarget
  /// Published with another account than the one signed in, which cannot change it.
  public var otherAccount: Bool
  public var accountEmail: String?
  /// As the service last said.
  public var access: ShareAccess
  /// While the level is `code`.
  public var code: String?
  /// The service takes no access code for the page for now, after too many wrong ones.
  public var codeLocked: Bool

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    url = try c.decode(String.self, forKey: .url)
    version = try c.decode(Int.self, forKey: .version)
    publishedAt = try c.decode(Double.self, forKey: .publishedAt)
    target = try c.decodeIfPresent(SharingTarget.self, forKey: .target) ?? .kettu
    otherAccount = try c.decodeIfPresent(Bool.self, forKey: .otherAccount) ?? false
    accountEmail = try c.decodeIfPresent(String.self, forKey: .accountEmail)
    access = try c.decodeIfPresent(ShareAccess.self, forKey: .access) ?? .public
    code = try c.decodeIfPresent(String.self, forKey: .code)
    codeLocked = try c.decodeIfPresent(Bool.self, forKey: .codeLocked) ?? false
  }

  /// The address as the share sheet shows it: without the scheme and the last slash.
  public var shortURL: String {
    var text = url
    for scheme in ["https://", "http://"] where text.hasPrefix(scheme) { text.removeFirst(scheme.count) }
    if text.hasSuffix("/") { text.removeLast() }
    return text
  }
}

/// What the host says about publishing: its Kettu account and storage, and what it published.
public struct SharingStatus: Codable, Hashable, Sendable {
  public struct Kettu: Codable, Hashable, Sendable {
    public struct Account: Codable, Hashable, Sendable {
      public var email: String
    }

    public struct Storage: Codable, Hashable, Sendable {
      /// In bytes.
      public var used: Double
      public var limit: Double
    }

    /// Nil while the host is signed out.
    public var account: Account?
    public var storage: Storage?
  }

  public struct Cloudflare: Codable, Hashable, Sendable {
    public var accountId: String
    public var subdomain: String
    /// The host's system has no keyring, so the token is kept without its encryption.
    public var plainText: Bool

    public init(from decoder: any Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      accountId = try c.decode(String.self, forKey: .accountId)
      subdomain = try c.decode(String.self, forKey: .subdomain)
      plainText = try c.decodeIfPresent(Bool.self, forKey: .plainText) ?? false
    }
  }

  /// Publishing to Kettu on its own: new artifacts go up privately and every page on Kettu
  /// follows its artifact's latest version, while it is on.
  public struct Auto: Codable, Hashable, Sendable {
    public struct Blocked: Codable, Hashable, Sendable {
      public var id: String
      /// "storage_full" or "page_too_large".
      public var reason: String
    }

    public var enabled: Bool
    public var blocked: [Blocked]

    public init(from decoder: any Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
      blocked = try c.decodeIfPresent([Blocked].self, forKey: .blocked) ?? []
    }
  }

  public var kettu: Kettu
  public var cloudflare: Cloudflare?
  public var published: [PublishedArtifact]
  public var auto: Auto?

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    kettu = try c.decode(Kettu.self, forKey: .kettu)
    cloudflare = try c.decodeIfPresent(Cloudflare.self, forKey: .cloudflare)
    // A page this app cannot read is left out rather than losing the list.
    let pages = try c.decodeIfPresent([JSONValue].self, forKey: .published) ?? []
    published = pages.compactMap { try? $0.decode(as: PublishedArtifact.self) }
    auto = try c.decodeIfPresent(Auto.self, forKey: .auto)
  }

  public func page(_ artifactId: String) -> PublishedArtifact? { published.first { $0.id == artifactId } }
}

/// Why a sharing call failed, as the host names it; `message` is the service's own words.
public struct SharingFailure: Error, Hashable, Sendable {
  public var reason: String
  public var message: String?

  public init(reason: String, message: String?) {
    self.reason = reason
    self.message = message
  }
}

/// A Cloudflare account an API token reaches, for the user to choose from.
public struct CloudflareAccountChoice: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var name: String
  /// Its `workers.dev` subdomain; nil when it has none.
  public var subdomain: String?
}

/// What connecting a Cloudflare account answers: the account kept, or the accounts the token
/// reaches when there are several.
public enum CloudflareConnection: Hashable, Sendable {
  case connected(SharingStatus)
  case choose([CloudflareAccountChoice])
}

extension HostClient {
  /// Whether the host publishes artifacts: the desktop app does, the daemon does not.
  public func publishes() async throws -> Bool {
    let info = try await channel.request("host.info", .null)
    return info["sharing"] == .bool(true)
  }

  public func sharingStatus() async throws -> SharingStatus { try await call("sharing.status") }

  /// Publishes a version to Kettu at a level (optionally with a custom 4–16 char alphanumeric code),
  /// or to the host's Cloudflare account, where a page is always public.
  public func publish(
    _ id: String, version: Int, access: ShareAccess, target: SharingTarget = .kettu, code: String? = nil
  ) async throws -> SharingStatus {
    let cloudflare = target == .cloudflare
    var params: [String: JSONValue] = [
      "id": .string(id), "version": .int(version), "target": cloudflare ? "cloudflare" : "kettu",
      "access": .string(cloudflare ? ShareAccess.public.rawValue : access.rawValue),
    ]
    if !cloudflare, access == .code, let code {
      params["code"] = .string(code)
    }
    return try await sharing("sharing.publish", .object(params))
  }

  /// Puts another version on the page, at the same address.
  public func updatePublished(_ id: String, version: Int) async throws -> SharingStatus {
    try await sharing("sharing.update", ["id": .string(id), "version": .int(version)])
  }

  public func setShareAccess(_ id: String, _ access: ShareAccess, code: String? = nil) async throws -> SharingStatus {
    var params: [String: JSONValue] = ["id": .string(id), "access": .string(access.rawValue)]
    if access == .code, let code {
      params["code"] = .string(code)
    }
    return try await sharing("sharing.setAccess", .object(params))
  }

  /// Sets a custom 4–16 character alphanumeric access code; the old one stops working at once.
  public func setShareCode(_ id: String, code: String) async throws -> SharingStatus {
    try await sharing("sharing.setCode", ["id": .string(id), "code": .string(code)])
  }

  /// A new random access code; the old one stops working at once.
  public func newShareCode(_ id: String) async throws -> SharingStatus {
    try await sharing("sharing.newCode", ["id": .string(id)])
  }

  public func unpublish(_ id: String) async throws -> SharingStatus {
    try await sharing("sharing.unpublish", ["id": .string(id)])
  }

  /// Turns publishing to Kettu on its own on or off, for every artifact.
  public func setAutoPublish(_ enabled: Bool) async throws -> SharingStatus {
    try await sharing("sharing.setAuto", ["enabled": .bool(enabled)])
  }

  /// Reads the Kettu account's storage and pages again from the service.
  public func refreshSharing() async throws -> SharingStatus { try await call("sharing.refresh") }

  /// Checks an API token with Cloudflare and keeps it on the host, encrypted by its system. The
  /// token goes only in this request: nothing on this device keeps it.
  public func connectCloudflare(token: String, accountId: String? = nil) async throws -> CloudflareConnection {
    let result = try await channel.request(
      "sharing.connect", ["token": .string(token), "accountId": accountId.map(JSONValue.string) ?? .null])
    if case .array(let accounts) = result["accounts"] {
      return .choose(accounts.compactMap { try? $0.decode(as: CloudflareAccountChoice.self) })
    }
    if let status = result["status"] { return .connected(try status.decode()) }
    throw Self.sharingFailure(result)
  }

  /// The host forgets the token; pages published with it stay online.
  public func removeCloudflare() async throws -> SharingStatus { try await call("sharing.remove") }

  /// Whether a token is one Cloudflare could take at all, as the host checks it.
  public static func isCloudflareToken(_ token: String) -> Bool {
    (1...256).contains(token.utf8.count) && token.utf8.allSatisfy { (0x21...0x7E).contains($0) }
  }

  /// A one-time address that opens the publisher's own page without signing in or a code.
  public func openSharedLink(_ id: String) async throws -> URL {
    let result = try await channel.request("sharing.openLink", ["id": .string(id)])
    if let text = result["url"]?.stringValue, let url = URL(string: text) { return url }
    throw Self.sharingFailure(result)
  }

  /// How many people look at the page now; nil when nobody can say.
  public func shareVisitors(_ id: String) async throws -> Int? {
    try await channel.request("sharing.visitors", ["id": .string(id)]).intValue
  }

  private func sharing(_ method: String, _ params: JSONValue) async throws -> SharingStatus {
    let result = try await channel.request(method, params)
    if let status = result["status"] { return try status.decode() }
    throw Self.sharingFailure(result)
  }

  static func sharingFailure(_ result: JSONValue) -> SharingFailure {
    SharingFailure(reason: result["failed"]?.stringValue ?? "failed", message: result["message"]?.stringValue)
  }
}
