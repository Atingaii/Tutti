import CryptoKit
import Foundation

/// The Kettu account this app signs in to for the project's cloud services: the relay now, push
/// and sharing later. Signing in is optional; without it the app reaches hosts directly alone.
public enum AccountStatus: Hashable, Sendable {
  /// `reason` says why the service ended a sign-in nobody ended here; `failure` why the last
  /// sign-in did not finish. Both nil after signing out here or cancelling.
  case signedOut(reason: SignedOutReason?, failure: SignInFailure?)
  /// The website's sign-in is open, and the app waits for it to hand back.
  case signingIn
  case signedIn(SignedInAccount)

  public static let signedOut = AccountStatus.signedOut(reason: nil, failure: nil)

  public var account: SignedInAccount? {
    if case .signedIn(let account) = self { account } else { nil }
  }
}

/// The signed-in account as the service last described it.
public struct SignedInAccount: Codable, Hashable, Sendable {
  public var profile: AccountProfile
  /// The subscription's status as the service names it: `none` without one.
  public var subscription: String
  /// Nil from a service that does not report them.
  public var plan: AccountPlan?
  public var usage: AccountUsage?
  /// Entitled cloud relay groups reported by `/api/v1/me` (omitted on older servers -> `[.community]`).
  public var relayGroups: [RelayGroup]?

  public init(
    profile: AccountProfile,
    subscription: String,
    plan: AccountPlan?,
    usage: AccountUsage?,
    relayGroups: [RelayGroup]? = nil
  ) {
    self.profile = profile
    self.subscription = subscription
    self.plan = plan
    self.usage = usage
    self.relayGroups = relayGroups
  }

  /// Effective cloud relay groups this account may connect through (defaults to `[.community]`).
  public var effectiveRelayGroups: [RelayGroup] {
    if let relayGroups, !relayGroups.isEmpty { return relayGroups }
    if subscription == "active" || subscription == "trialing" {
      return [.official, .community]
    }
    return [.community]
  }

  /// Whether this account is entitled to the paid Official Relay tier.
  public var hasOfficialRelayEntitlement: Bool {
    effectiveRelayGroups.contains(.official)
  }
}

public struct AccountProfile: Codable, Hashable, Sendable {
  public var id: String
  public var email: String
  /// Nil once the user cleared it, when the email stands in.
  public var name: String?
  /// The picture on the website's origin; nil when there is none.
  public var avatarURL: URL?

  public init(id: String, email: String, name: String?, avatarURL: URL?) {
    self.id = id
    self.email = email
    self.name = name
    self.avatarURL = avatarURL
  }

  /// The name, or the email where it is cleared.
  public var displayName: String { name ?? email }
}

/// The account's plan, with the limits the service checks.
public struct AccountPlan: Codable, Hashable, Sendable {
  public var id: String
  /// In the language the app asked in.
  public var name: String
  /// How many clients may be signed in at once; nil when unlimited.
  public var maxDevices: Int?
  public var storageBytes: Int64
}

/// What the account uses of its plan.
public struct AccountUsage: Codable, Hashable, Sendable {
  /// Clients signed in now, this one included.
  public var devices: Int
  public var storageBytes: Int64
}

/// Why the app is signed out although nobody signed it out here.
public enum SignedOutReason: String, Hashable, Sendable {
  /// This device was signed out from the account page.
  case accountPage = "account-page"
  /// Kettu's support team ended this device's sign-in.
  case admin
  /// The account was disabled.
  case disabled
  /// A token was used twice, so the service signed the app out to protect the account.
  case reused
  case expired
  /// The service no longer knows the sign-in, as after the account was deleted.
  case invalid

  /// The reason behind the `reason` of the service's `invalid_grant`.
  init(serviceReason: String?) {
    switch serviceReason {
    case "signed_out_from_account_page": self = .accountPage
    case "signed_out_by_admin": self = .admin
    case "account_disabled": self = .disabled
    case "refresh_token_reused", "authorization_code_reused": self = .reused
    case "expired": self = .expired
    default: self = .invalid
    }
  }
}

/// Why a sign-in did not finish.
public enum SignInFailure: String, Hashable, Sendable {
  /// The account service could not be reached.
  case network
  /// The account service refused the sign-in or answered with an error.
  case service
  case disabled
  /// The account already has as many clients signed in as its plan allows; the website's devices
  /// page can sign one out.
  case deviceLimit = "device-limit"
  /// The system's web sign-in could not open.
  case local

  init(_ error: any Error) {
    if error is AccountNetworkError {
      self = .network
    } else if let error = error as? AccountServiceError {
      if error.code == "device_limit" {
        self = .deviceLimit
      } else if error.code == "account_disabled" || error.reason == "account_disabled" {
        self = .disabled
      } else {
        self = .service
      }
    } else {
      self = .local
    }
  }
}

/// What the service says of the account: `GET /api/v1/me`.
public struct AccountReading: Hashable, Sendable {
  public var account: SignedInAccount

  init?(json: JSONValue, base: URL) {
    guard let account = json["account"], let id = account["id"]?.stringValue, !id.isEmpty,
      let email = account["email"]?.stringValue, !email.isEmpty,
      let subscription = json["subscription"]?["status"]?.stringValue, !subscription.isEmpty
    else { return nil }
    let name = account["name"]
    let avatar = account["avatarUrl"]
    guard name == .null || name?.stringValue != nil, avatar == .null || avatar?.stringValue != nil else { return nil }
    let avatarURL = avatar?.stringValue.flatMap { $0.isEmpty ? nil : URL(string: $0, relativeTo: base)?.absoluteURL }
    let parsedRelayGroups =
      Relay.parseRelayGroups(json["relayGroups"])
      ?? Relay.parseRelayGroups(json["relay_groups"])
      ?? Relay.parseRelayGroups(account["relayGroups"])
      ?? Relay.parseRelayGroups(account["relay_groups"])
    let normalizedRelayGroups = parsedRelayGroups.flatMap { $0.isEmpty ? nil : $0 }
    self.account = SignedInAccount(
      profile: AccountProfile(
        id: id, email: email, name: name?.stringValue.flatMap { $0.isEmpty ? nil : $0 }, avatarURL: avatarURL),
      subscription: subscription, plan: Self.plan(json["plan"]), usage: Self.usage(json["usage"]),
      relayGroups: normalizedRelayGroups)
  }

  private static func count(_ value: JSONValue?) -> Int64? {
    guard let count = value?.intValue, count >= 0 else { return nil }
    return Int64(count)
  }

  private static func plan(_ value: JSONValue?) -> AccountPlan? {
    guard let id = value?["id"]?.stringValue, !id.isEmpty, let name = value?["name"]?.stringValue, !name.isEmpty,
      let rawDevices = value?["maxDevices"], let storage = count(value?["storageBytes"])
    else { return nil }
    let maxDevices: Int?
    if rawDevices == .null {
      maxDevices = nil
    } else if let devices = count(rawDevices) {
      maxDevices = Int(devices)
    } else {
      return nil
    }
    return AccountPlan(id: id, name: name, maxDevices: maxDevices, storageBytes: storage)
  }

  private static func usage(_ value: JSONValue?) -> AccountUsage? {
    guard let devices = count(value?["devices"]), let storage = count(value?["storageBytes"]) else { return nil }
    return AccountUsage(devices: Int(devices), storageBytes: storage)
  }
}

/// A client signed in to the account: a device as the account counts them.
public struct AccountClient: Hashable, Sendable, Identifiable {
  public enum Kind: String, Hashable, Sendable {
    case desktop, daemon, ios, android, harmonyos, web
  }

  public var id: String
  /// Nil for a kind this app does not know yet.
  public var kind: Kind?
  /// What the client calls itself: a computer's name for the desktop app and the daemon.
  public var name: String
  public var os: String
  public var version: String?
  public var lastUsedAt: Date?
  /// The client asking, this app on this device.
  public var current: Bool

  public init(
    id: String, kind: Kind?, name: String, os: String, version: String?, lastUsedAt: Date?, current: Bool
  ) {
    self.id = id
    self.kind = kind
    self.name = name
    self.os = os
    self.version = version
    self.lastUsedAt = lastUsedAt
    self.current = current
  }

  /// A computer, which runs the desktop app or the daemon and can be paired with.
  public var isComputer: Bool { kind == .desktop || kind == .daemon }

  init?(json: JSONValue) {
    guard let id = json["id"]?.stringValue, !id.isEmpty, let name = json["name"]?.stringValue else { return nil }
    self.init(
      id: id, kind: json["kind"]?.stringValue.flatMap(Kind.init(rawValue:)), name: name,
      os: json["os"]?.stringValue ?? "", version: json["version"]?.stringValue,
      lastUsedAt: json["lastUsedAt"]?.stringValue.flatMap(Self.date), current: json["current"] == .bool(true))
  }

  /// An ISO 8601 time as the service writes it, with milliseconds.
  private static func date(_ text: String) -> Date? {
    (try? Date(text, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)))
      ?? (try? Date(text, strategy: .iso8601))
  }
}

/// 为未登录 daemon 代签发账号凭证的模式：新加设备严格校验额度，存量重连走平滑补登。
public enum DaemonDelegationMode: String, Hashable, Sendable {
  case new
  case existing
}

/// daemon 在 `welcome.daemon.clientInfo` 中上报的客户端元数据。
public struct DaemonClientInfo: Hashable, Sendable {
  public var name: String
  public var os: String
  public var arch: String
  public var version: String
  public var user: String?

  public init(name: String, os: String, arch: String, version: String, user: String? = nil) {
    self.name = name
    self.os = os
    self.arch = arch
    self.version = version
    self.user = user
  }

  /// 序列化为 `POST /api/v1/me/clients/daemon` 所需的 `client_info` 对象。
  var jsonObject: JSONValue {
    var dict: [String: JSONValue] = [
      "kind": .string("daemon"),
      "name": .string(name),
      "os": .string(os),
      "arch": .string(arch),
      "version": .string(version),
    ]
    if let user, !user.isEmpty {
      dict["user"] = .string(user)
    }
    return .object(dict)
  }
}

/// 账号服务为目标 daemon 签发的独立凭证与账号快照。
public struct DelegatedDaemon: Hashable, Sendable {
  public var familyId: String
  public var refreshToken: String
  public var account: AccountProfile
  /// 订阅状态字符串（如 `"none"`、`"active"`），与 `account.attach` 参数一致。
  public var subscription: String

  public init(familyId: String, refreshToken: String, account: AccountProfile, subscription: String) {
    self.familyId = familyId
    self.refreshToken = refreshToken
    self.account = account
    self.subscription = subscription
  }
}

/// A code verifier of 43 characters and its S256 challenge (RFC 7636).
public struct PKCE: Hashable, Sendable {
  public let verifier: String
  public let challenge: String

  public init() {
    self.init(verifier: randomToken(bytes: 32))
  }

  init(verifier: String) {
    self.verifier = verifier
    challenge = base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
  }
}

/// `bytes` random bytes in base64url, as a sign-in's state.
func randomToken(bytes count: Int) -> String {
  var generator = SystemRandomNumberGenerator()
  return base64URL(Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) }))
}

func base64URL(_ data: Data) -> String {
  data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    .replacingOccurrences(of: "=", with: "")
}
