import Foundation

/// A Tutti session stays in this app's keychain. Only short-lived relay grants leave the origin.
public actor TuttiWorkspace {
  public static let origin = "https://tutti.sparkon.cn"
  public static let site = URL(string: origin)!
  static let cookie = "__Host-tutti-workspace"
  public nonisolated let launchStatus: AccountStatus
  private let store: AccountStore
  private let fetch: AccountService.Fetch
  private let publicKey: @Sendable () throws -> Data
  private var current: AccountStore.Stored?
  private var readers: [UUID: AsyncStream<AccountStatus>.Continuation] = [:]
  private var hosts: [KnownHost]?
  private var generation = 0
  private var unread = false
  private var checkNumber = 0
  private var lastAppliedCheck = 0

  public init(
    store: AccountStore = AccountStore(store: KeychainStore(service: "cn.sparkon.tutti.workspace")),
    fetch: AccountService.Fetch? = nil,
    publicKey: @escaping @Sendable () throws -> Data = { try DeviceKeyStore.shared.key().publicKey }
  ) {
    self.store = store
    self.fetch = fetch ?? AccountService.urlSession
    self.publicKey = publicKey
    let saved: AccountStore.Stored?
    do {
      saved = try store.read()
    } catch {
      saved = nil
      unread = true
    }
    current = saved
    launchStatus = saved.map { .signedIn($0.account) } ?? .signedOut
  }

  public var status: AccountStatus { current.map { .signedIn($0.account) } ?? .signedOut }
  public nonisolated func statuses() -> AsyncStream<AccountStatus> {
    let (stream, writer) = AsyncStream<AccountStatus>.makeStream()
    let id = UUID()
    Task { await self.add(id, writer) }
    writer.onTermination = { _ in Task { await self.drop(id) } }
    return stream
  }
  private func add(_ id: UUID, _ writer: AsyncStream<AccountStatus>.Continuation) {
    readers[id] = writer
    writer.yield(status)
  }
  private func drop(_ id: UUID) { readers[id] = nil }
  private func publish() { for writer in readers.values { writer.yield(status) } }
  /// Retry only the read that failed at launch. A subsequent login or sign-out takes precedence.
  public func readStored() -> SignedInAccount? {
    guard unread, current == nil else { return nil }
    do { current = try store.read() } catch { return nil }
    unread = false
    publish()
    return current?.account
  }

  /// Only a confirmed sign-out or a successful directory response may prune cached computers.
  public func directory(for owner: String?) -> [KnownHost]? {
    guard !unread, current?.account.profile.id == owner else { return nil }
    return owner == nil ? [] : hosts
  }

  public func machines(owner: String) -> [KnownHost]? {
    current?.account.profile.id == owner ? hosts : nil
  }

  struct Directory: Decodable {
    struct Member: Decodable {
      let id: String
      let email: String
      let name: String?
      let username: String?
    }
    struct Computer: Decodable {
      let name: String
      let relayId: String
      let hostKey: String
    }
    let account: Member
    let sessionId: String
    let machines: [Computer]

    func known() throws -> [KnownHost] {
      try machines.map { machine in
        guard let key = Data(base64URL: machine.hostKey), key.count == 32, Relay.isHostId(machine.relayId)
        else { throw URLError(.cannotParseResponse) }
        var host = KnownHost(
          name: machine.name, publicKey: key, addresses: [], platform: "linux",
          relay: HostRelay(id: machine.relayId, urls: [TuttiWorkspace.origin]))
        host.account = account.id
        return host
      }
    }
  }

  static func request(_ path: String, session: String? = nil, body: [String: String]? = nil) throws -> URLRequest {
    guard ["", "/login", "/logout", "/relay-token", "/oauth/start", "/oauth/finish"].contains(path),
      let url = URL(string: origin + "/api/workspace" + path)
    else { throw URLError(.badURL) }
    var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
    req.httpShouldHandleCookies = false
    req.setValue(origin, forHTTPHeaderField: "Origin")
    req.setValue("application/json", forHTTPHeaderField: "Accept")
    req.setValue("ios", forHTTPHeaderField: "X-Tutti-Client")
    req.setValue(
      Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
      forHTTPHeaderField: "X-Tutti-Version")
    if let session {
      let pair = session.split(separator: ":", omittingEmptySubsequences: false)
      guard pair.count == 2, !pair[0].isEmpty, pair[0].count <= 64, pair[1].count == 43,
        pair.allSatisfy({ $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") } })
      else { throw AccountNotSignedIn() }
      req.setValue(cookie + "=" + pair[1], forHTTPHeaderField: "Cookie")
      req.setValue(String(pair[0]), forHTTPHeaderField: "X-Tutti-Session")
    }
    if let body {
      req.httpMethod = "POST"
      req.setValue("application/json", forHTTPHeaderField: "Content-Type")
      req.httpBody = try JSONEncoder().encode(body)
    }
    return req
  }

  private func send(_ path: String, session: String? = nil, body: [String: String]? = nil) async throws -> (
    Data, HTTPURLResponse
  ) {
    let req = try Self.request(path, session: session, body: body)
    let (data, response) = try await fetch(req)
    guard response.url == req.url else { throw URLError(.badServerResponse) }
    if response.statusCode == 401, let session, current?.refreshToken == session { try clear() }
    guard (200..<300).contains(response.statusCode) else {
      throw AccountServiceError(code: "workspace", message: "Tutti", status: response.statusCode)
    }
    return (data, response)
  }

  public struct Authorization: Sendable {
    public let url: URL
    fileprivate let verifier: String
  }

  public func authorize(_ provider: String) async throws -> Authorization {
    struct Result: Decodable { let url: URL; let state: String }
    guard ["github", "google"].contains(provider) else { throw URLError(.badURL) }
    let pkce = PKCE()
    let (data, _) = try await send(
      "/oauth/start", body: ["client": "app", "provider": provider, "action": "login", "challenge": pkce.challenge])
    let answer = try JSONDecoder().decode(Result.self, from: data)
    let expected =
      provider == "github"
      ? "https://github.com/login/oauth/authorize?" : "https://accounts.google.com/o/oauth2/v2/auth?"
    guard answer.url.absoluteString.hasPrefix(expected),
      let query = URLComponents(url: answer.url, resolvingAgainstBaseURL: false)?.queryItems,
      query.contains(URLQueryItem(name: "state", value: answer.state)),
      query.contains(URLQueryItem(name: "code_challenge", value: pkce.challenge))
    else { throw URLError(.badURL) }
    return Authorization(url: answer.url, verifier: pkce.verifier)
  }

  public func login(identifier: String, password: String, authorization: Authorization? = nil, ticket: String = "")
    async throws -> SignedInAccount
  {
    generation += 1
    let attempt = generation
    var fields = ["deviceKey": base64URL(try publicKey())]
    if let authorization {
      fields["verifier"] = authorization.verifier
      fields["ticket"] = ticket.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    } else {
      fields["identifier"] = identifier
      fields["password"] = password
    }
    let (data, response) = try await send(authorization == nil ? "/login" : "/oauth/finish", body: fields)
    let result = try JSONDecoder().decode(Directory.self, from: data)
    guard let value = response.value(forHTTPHeaderField: "Set-Cookie"),
      let cookie = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": value], for: Self.site).first(where: {
        $0.name == Self.cookie && $0.isSecure && $0.isHTTPOnly && $0.domain == Self.site.host && $0.path == "/"
      })
    else { throw URLError(.badServerResponse) }
    let session = result.sessionId + ":" + cookie.value
    _ = try Self.request("", session: session)
    guard generation == attempt, !Task.isCancelled else { throw CancellationError() }
    return try apply(result, session: session)
  }

  private func apply(_ result: Directory, session: String) throws -> SignedInAccount {
    let known = try result.known()
    let member = result.account
    let account = SignedInAccount(
      profile: AccountProfile(id: member.id, email: member.email, name: member.name ?? member.username, avatarURL: nil),
      subscription: "none", plan: nil, usage: nil, relayGroups: [.official])
    let entry = AccountStore.Stored(refreshToken: session, account: account)
    if current != entry { try store.write(entry) }
    unread = false
    current = entry
    hosts = known
    publish()
    return account
  }

  public func check() async {
    guard let entry = current else { return }
    checkNumber += 1
    let request = checkNumber
    let started = generation
    do {
      let (data, _) = try await send("", session: entry.refreshToken)
      let result = try JSONDecoder().decode(Directory.self, from: data)
      guard started == generation, request > lastAppliedCheck, current == entry,
        entry.account.profile.id == result.account.id,
        entry.refreshToken.hasPrefix(result.sessionId + ":")
      else { return }
      _ = try apply(result, session: entry.refreshToken)
      lastAppliedCheck = request
    } catch { return }
  }

  private func clear() throws {
    generation += 1
    unread = false
    current = nil
    hosts = nil
    publish()
    try store.remove()
  }
  public func signOut() async {
    let session = current?.refreshToken
    try? clear()
    if let session { _ = try? await send("/logout", session: session, body: [:]) }
  }

  public func relayToken() async throws -> RelayToken {
    guard let entry = current else { throw AccountNotSignedIn() }
    let (data, _) = try await send("/relay-token", session: entry.refreshToken, body: [:])
    guard entry.refreshToken == current?.refreshToken else { throw AccountNotSignedIn() }
    return try Self.grant(data)
  }
}

struct WorkspaceGrant: Hashable, Sendable, Decodable {
  let id: String?
  let url: String
  let name: String
  let token: String
  let hosts: [String: Int]
  let priority: Int
  let online: Bool
  let penaltyMs: Int?

  var regionID: String? {
    guard let id, UUID(uuidString: id) != nil else { return nil }
    return id
  }

  static func eligible(_ url: String) -> Bool {
    guard url.hasPrefix("https://"), url == Relay.origin(of: url) else { return false }
    let host = String(url.dropFirst(8))
    if host.range(of: #"^[a-z0-9](?:[a-z0-9-]{0,45}[a-z0-9])?\.relay\.sparkon\.cn$"#, options: .regularExpression)
      != nil
    {
      return true
    }
    let fields = host.split(separator: ".", omittingEmptySubsequences: false)
    let octets = fields.compactMap { UInt8($0) }
    guard octets.count == 4, fields.count == 4, octets.map({ String($0) }).joined(separator: ".") == host else {
      return false
    }
    let a = octets[0], b = octets[1], c = octets[2]
    return a > 0 && a < 224 && a != 10 && a != 127
      && !(a == 100 && (64...127).contains(b))
      && !(a == 169 && b == 254) && !(a == 172 && (16...31).contains(b))
      && !(a == 192 && (b == 168 || (b == 0 && (c == 0 || c == 2)) || (b == 88 && c == 99)))
      && !(a == 198 && (b == 18 || b == 19 || (b == 51 && c == 100)))
      && !(a == 203 && b == 0 && c == 113)
  }
}

extension TuttiWorkspace {
  static func grant(_ data: Data) throws -> RelayToken {
    struct Grant: Decodable {
      let token: String
      let expiresAt: Double
      let relays: [WorkspaceGrant]?
      let mainLegs: [String: Int]?
    }
    let result = try JSONDecoder().decode(Grant.self, from: data)
    guard result.token.hasPrefix("kr1."), result.token.count <= 2048 else { throw URLError(.cannotParseResponse) }
    var token = RelayToken(
      token: result.token, expiresAt: Date(timeIntervalSince1970: result.expiresAt / 1000), relayGroups: [.official])
    token.workspace = (result.relays ?? []).prefix(7).filter { node in
      WorkspaceGrant.eligible(node.url) && node.token != result.token && node.token.hasPrefix("kr1.")
        && node.token.count <= 2048 && (0...100).contains(node.priority)
    }
    return token
  }
}
