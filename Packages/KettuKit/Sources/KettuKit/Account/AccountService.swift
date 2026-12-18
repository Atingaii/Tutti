import Foundation

/// The HTTP interface of the Kettu account service as the app speaks it: the OAuth 2.0 endpoints
/// of its public client `kettu-ios` (RFC 6749, 7009, 7636, 8252) and the account, as the hosts'
/// `account-api.ts` speaks them. The website and its API share one origin, `base`.
public struct AccountService: Sendable {
  /// The project's website and its API.
  public static let production = URL(string: "https://www.kettu.sh")!
  public static let clientId = "kettu-ios"
  /// 独立 daemon 凭证对应的 OAuth client_id。
  public static let daemonClientId = "kettu-daemon"
  /// Where the website hands the sign-in back, which the system gives the app.
  public static let callbackScheme = "sh.kettu.ios"
  public static let redirectURI = "sh.kettu.ios:/signin/callback"

  /// How long a request may take.
  static let timeout: TimeInterval = 15
  /// An access token is treated as expired this long before the service says, for clock drift.
  static let expiryMargin: TimeInterval = 60

  public typealias Fetch = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

  public let base: URL
  private let fetch: Fetch
  private let now: @Sendable () -> Date

  /// - Parameter fetch: sends a request; URLSession by default, refusing redirects.
  public init(base: URL = production, fetch: Fetch? = nil, now: @escaping @Sendable () -> Date = Date.init) {
    self.base = base
    self.fetch = fetch ?? AccountService.urlSession
    self.now = now
  }

  /// An address given for a development run: an http or https URL without a query, as the hosts'
  /// `KETTU_ACCOUNT_URL` takes it; nil for anything else.
  public static func base(from text: String) -> URL? {
    guard let parts = URLComponents(string: text.trimmingCharacters(in: .whitespaces)),
      parts.scheme == "https" || parts.scheme == "http", parts.host?.isEmpty == false, parts.query == nil,
      parts.fragment == nil
    else { return nil }
    var trimmed = parts
    while trimmed.path.hasSuffix("/") { trimmed.path.removeLast() }
    return trimmed.url
  }

  /// A page of the website, in `language` (`en` or `zh-CN`).
  public func page(_ path: String, language: String) -> URL {
    let prefix = language == "zh-CN" ? "/zh-CN" : ""
    return URL(string: base.absoluteString + prefix + path)!
  }

  /// The website's page that signs the app in: the authorization request with PKCE.
  public func signInURL(challenge: String, state: String, client: AccountClientInfo, language: String) -> URL {
    var parts = URLComponents(url: page("/signin/app/", language: language), resolvingAgainstBaseURL: false)!
    parts.queryItems = [
      URLQueryItem(name: "client_id", value: Self.clientId),
      URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
      URLQueryItem(name: "code_challenge", value: challenge),
      URLQueryItem(name: "code_challenge_method", value: "S256"),
      URLQueryItem(name: "state", value: state),
      URLQueryItem(name: "client_info", value: client.json),
    ]
    // URLComponents leaves `+` as it is, which a form reads as a space.
    parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
    return parts.url!
  }

  public func exchangeCode(_ code: String, verifier: String) async throws -> TokenSet {
    try await token([
      "grant_type": "authorization_code", "client_id": Self.clientId, "code": code,
      "redirect_uri": Self.redirectURI, "code_verifier": verifier,
    ])
  }

  public func refresh(_ refreshToken: String) async throws -> TokenSet {
    try await token(["grant_type": "refresh_token", "client_id": Self.clientId, "refresh_token": refreshToken])
  }

  /// Signs the app out at the service, revoking the token's whole family (RFC 7009).
  public func revoke(_ refreshToken: String) async throws {
    _ = try await request(
      "/api/oauth/revoke",
      form: ["token": refreshToken, "token_type_hint": "refresh_token", "client_id": Self.clientId])
  }

  /// 回收已代签发但未成功挂载到 daemon 的 refresh token，释放设备额度。
  public func revokeDaemon(_ refreshToken: String) async throws {
    _ = try await request(
      "/api/oauth/revoke",
      form: ["token": refreshToken, "token_type_hint": "refresh_token", "client_id": Self.daemonClientId])
  }

  /// 使用当前已登录账号为目标未登录 daemon 代签发独立凭证。
  public func delegateDaemon(
    _ accessToken: String,
    clientInfo: DaemonClientInfo,
    mode: DaemonDelegationMode = .new
  ) async throws -> DelegatedDaemon {
    var request = URLRequest(url: base.appending(path: "api/v1/me/clients/daemon"))
    request.httpMethod = "POST"
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    let payload: JSONValue = .object([
      "client_info": clientInfo.jsonObject,
      "mode": .string(mode.rawValue),
    ])
    request.httpBody = try JSONEncoder().encode(payload)
    guard let body = try await send(request, path: "/api/v1/me/clients/daemon"),
      let familyId = body["familyId"]?.stringValue, !familyId.isEmpty,
      let refreshToken = body["refresh_token"]?.stringValue, !refreshToken.isEmpty,
      let accountObj = body["account"],
      let accountId = accountObj["id"]?.stringValue, !accountId.isEmpty,
      let email = accountObj["email"]?.stringValue, !email.isEmpty,
      let subscription = body["subscription"]?["status"]?.stringValue, !subscription.isEmpty
    else { throw unexpected("/api/v1/me/clients/daemon") }
    let nameVal = accountObj["name"]
    let avatarVal = accountObj["avatarUrl"]
    let name = nameVal?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    let avatarURL = avatarVal?.stringValue.flatMap { $0.isEmpty ? nil : URL(string: $0, relativeTo: base)?.absoluteURL }
    return DelegatedDaemon(
      familyId: familyId,
      refreshToken: refreshToken,
      account: AccountProfile(id: accountId, email: email, name: name, avatarURL: avatarURL),
      subscription: subscription
    )
  }

  /// The account the access token belongs to, its plan and what it uses, the plan's name in
  /// `language`.
  public func me(_ accessToken: String, language: String) async throws -> AccountReading {
    var request = URLRequest(url: base.appending(path: "api/v1/me"))
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    request.setValue(language, forHTTPHeaderField: "Accept-Language")
    guard let body = try await send(request, path: "/api/v1/me") else { throw unexpected("/api/v1/me") }
    guard let reading = AccountReading(json: body, base: base) else { throw unexpected("/api/v1/me") }
    return reading
  }

  /// The clients signed in to the account, the caller's own marked, most recently used first.
  public func clients(_ accessToken: String) async throws -> [AccountClient] {
    var request = URLRequest(url: base.appending(path: "api/v1/me/clients"))
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    guard case .array(let list)? = try await send(request, path: "/api/v1/me/clients")?["clients"] else {
      throw unexpected("/api/v1/me/clients")
    }
    return list.compactMap(AccountClient.init(json:))
  }

  /// Signs one of the account's clients out; its next refresh fails as signed out from the account
  /// page.
  public func signOutClient(_ id: String, accessToken: String) async throws {
    var request = URLRequest(url: base.appending(path: "api/v1/me/clients").appending(component: id))
    request.httpMethod = "DELETE"
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    _ = try await send(request, path: "/api/v1/me/clients")
  }

  /// Updates the current signed-in client's metadata (name, version, os, arch, deviceId) in place.
  public func updateCurrentClient(_ accessToken: String, client: AccountClientInfo) async throws {
    var request = URLRequest(url: base.appending(path: "api/v1/me/clients/current"))
    request.httpMethod = "PATCH"
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONEncoder().encode(client.patchObject)
    _ = try await send(request, path: "/api/v1/me/clients/current")
  }

  /// A relay token for the access token: only the relays take it, and only for about an hour, so
  /// the relays never hold anything that can act on the account.
  public func relayToken(_ accessToken: String) async throws -> RelayToken {
    var request = URLRequest(url: base.appending(path: "api/v1/relay/token"))
    request.httpMethod = "POST"
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    let body = try await send(request, path: "/api/v1/relay/token")
    guard let token = body?["token"]?.stringValue, (1...Relay.maxAccessToken).contains(token.utf8.count),
      let expiresAt = body?["expiresAt"]?.intValue, expiresAt >= 0
    else { throw unexpected("/api/v1/relay/token") }
    let parsedGroups =
      Relay.parseRelayGroups(body?["relayGroups"])
      ?? Relay.parseRelayGroups(body?["relay_groups"])
      ?? Relay.relayTokenGroups(token)
    let groups = parsedGroups.flatMap { $0.isEmpty ? nil : $0 }
    return RelayToken(
      token: token,
      expiresAt: Date(timeIntervalSince1970: Double(expiresAt) / 1000),
      relayGroups: groups)
  }

  /// Sends a problem report of this device: the zip it packed, what the user wrote and the app's
  /// version and platform. The report's id, as `KR-` and six characters.
  public func submitReport(
    _ accessToken: String, bundle: Data, description: String, version: String, platform: String
  ) async throws -> String {
    let boundary = "kettu-\(UUID().uuidString)"
    var request = URLRequest(url: base.appending(path: "api/v1/reports"))
    request.httpMethod = "POST"
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
    request.httpBody = Self.multipart(
      boundary: boundary, fields: [("description", description), ("version", version), ("platform", platform)],
      file: (name: "bundle", filename: "report.zip", type: "application/zip", data: bundle))
    let body = try await send(request, path: "/api/v1/reports")
    guard let id = body?["id"]?.stringValue, id.wholeMatch(of: /KR-[0-9A-HJKMNP-TV-Z]{6}/) != nil else {
      throw unexpected("/api/v1/reports")
    }
    return id
  }

  /// `multipart/form-data` (RFC 7578) with text fields and one file.
  static func multipart(
    boundary: String, fields: [(String, String)], file: (name: String, filename: String, type: String, data: Data)
  ) -> Data {
    var body = Data()
    for (name, value) in fields {
      body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
      body.append(Data(value.utf8))
      body.append(Data("\r\n".utf8))
    }
    body.append(
      Data(
        "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(file.name)\"; filename=\"\(file.filename)\"\r\nContent-Type: \(file.type)\r\n\r\n"
          .utf8))
    body.append(file.data)
    body.append(Data("\r\n--\(boundary)--\r\n".utf8))
    return body
  }

  private func token(_ fields: [String: String]) async throws -> TokenSet {
    let body = try await request("/api/oauth/token", form: fields)
    guard let access = body?["access_token"]?.stringValue, !access.isEmpty,
      let refresh = body?["refresh_token"]?.stringValue, !refresh.isEmpty,
      let expiresIn = body?["expires_in"]?.numberValue
    else { throw unexpected("/api/oauth/token") }
    return TokenSet(
      accessToken: access, refreshToken: refresh,
      accessExpiresAt: now().addingTimeInterval(max(0, expiresIn - Self.expiryMargin)))
  }

  private func request(_ path: String, form: [String: String]) async throws -> JSONValue? {
    var request = URLRequest(url: base.appending(path: String(path.dropFirst())))
    request.httpMethod = "POST"
    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    request.httpBody = Self.formBody(form)
    return try await send(request, path: path)
  }

  /// The answer's JSON, nil for an empty one; any error the service gives as
  /// `AccountServiceError`, and no answer as `AccountNetworkError`.
  private func send(_ request: URLRequest, path: String) async throws -> JSONValue? {
    var request = request
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.timeoutInterval = Self.timeout
    request.cachePolicy = .reloadIgnoringLocalCacheData
    let data: Data
    let response: HTTPURLResponse
    do {
      (data, response) = try await fetch(request)
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      throw AccountNetworkError(message: "Could not reach \(base.absoluteString): \(error.localizedDescription)")
    }
    let body: JSONValue? = data.isEmpty ? nil : try? JSONDecoder().decode(JSONValue.self, from: data)
    if (200..<300).contains(response.statusCode) {
      if !data.isEmpty && body?.objectValue == nil { throw unexpected(path) }
      return body
    }
    guard let code = body?["error"]?.stringValue, !code.isEmpty else {
      throw AccountServiceError(
        code: "server_error", message: "\(path) answered \(response.statusCode)", status: response.statusCode)
    }
    let message = body?["error_description"]?.stringValue ?? body?["message"]?.stringValue ?? code
    throw AccountServiceError(
      code: code, message: message, status: response.statusCode,
      reason: body?["reason"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 },
      devices: body?["devices"]?.intValue,
      maxDevices: body?["maxDevices"]?.intValue)
  }

  private func unexpected(_ path: String) -> AccountServiceError {
    AccountServiceError(code: "server_error", message: "\(path) gave an answer Kettu cannot read", status: 200)
  }

  /// `application/x-www-form-urlencoded`, as URLSearchParams writes it.
  static func formBody(_ fields: [String: String]) -> Data {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "*-._")
    let encode = { (text: String) in
      (text.addingPercentEncoding(withAllowedCharacters: allowed) ?? "").replacingOccurrences(of: "%20", with: "+")
    }
    let pairs = fields.sorted { $0.key < $1.key }.map { "\(encode($0.key))=\(encode($0.value))" }
    return Data(pairs.joined(separator: "&").utf8)
  }

  /// URLSession's shared session, refusing redirects, which a sign-in's answers never take.
  static let urlSession: Fetch = { request in
    let (data, response) = try await URLSession.shared.data(for: request, delegate: NoRedirects())
    guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    return (data, http)
  }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
  func urlSession(
    _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest
  ) async -> URLRequest? {
    nil
  }
}

/// A token only the relays take, in place of the access token, until `expiresAt`.
public struct RelayToken: Hashable, Sendable {
  var workspace: [WorkspaceGrant] = []
  public var token: String
  public var expiresAt: Date
  /// Cloud relay groups authorized for this token (from response `relayGroups` or `kr1.` `g` claim).
  public var relayGroups: [RelayGroup]?

  public init(token: String, expiresAt: Date, relayGroups: [RelayGroup]? = nil) {
    self.token = token
    self.expiresAt = expiresAt
    self.relayGroups = relayGroups
  }

  /// Effective cloud relay groups authorized by this token (defaults to `[.community]` when omitted).
  public var effectiveRelayGroups: [RelayGroup] {
    if let relayGroups, !relayGroups.isEmpty { return relayGroups }
    return Relay.effectiveRelayTokenGroups(token)
  }
}

/// The tokens of a sign-in: the access token until `accessExpiresAt`, and the refresh token,
/// which every use replaces.
public struct TokenSet: Hashable, Sendable {
  public var accessToken: String
  public var refreshToken: String
  public var accessExpiresAt: Date
}

/// An answer the service gave, by its stable code.
public struct AccountServiceError: Error, Hashable, Sendable, LocalizedError {
  public var code: String
  public var message: String
  public var status: Int
  /// Why `invalid_grant` signed the client out, when the service says.
  public var reason: String?
  /// 当返回 `device_limit` 时附带的当前已用设备数。
  public var devices: Int?
  /// 当返回 `device_limit` 时附带的套餐允许上限。
  public var maxDevices: Int?

  public init(
    code: String, message: String, status: Int, reason: String? = nil, devices: Int? = nil, maxDevices: Int? = nil
  ) {
    self.code = code
    self.message = message
    self.status = status
    self.reason = reason
    self.devices = devices
    self.maxDevices = maxDevices
  }

  public var errorDescription: String? { message }
}

/// The service could not be reached, or did not answer in time.
public struct AccountNetworkError: Error, Hashable, Sendable, LocalizedError {
  public var message: String
  public var errorDescription: String? { message }
}

/// How the account page lists this app, cut to what the service takes.
public struct AccountClientInfo: Hashable, Sendable {
  public var name: String
  public var os: String
  public var arch: String
  public var version: String?
  /// Optional stable installation identifier used to deduplicate re-sign-ins from this device.
  public var deviceId: String?

  public init(name: String, os: String, arch: String, version: String?, deviceId: String? = nil) {
    let cut = { (text: String, max: Int) in
      let trimmed = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(max))
      return trimmed.isEmpty ? "unknown" : trimmed
    }
    self.name = cut(name, 100)
    self.os = cut(os, 40)
    self.arch = cut(arch, 40)
    self.version = version.map { String($0.prefix(40)) }
    self.deviceId = Self.normalizedDeviceId(deviceId)
  }

  /// Validates the installation identifier format accepted by the account service.
  public static func normalizedDeviceId(_ value: String?) -> String? {
    guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
      (16...64).contains(trimmed.utf8.count),
      trimmed.utf8.allSatisfy({
        $0 == 0x2d || $0 == 0x5f || (0x30...0x39).contains($0) || (0x41...0x5a).contains($0)
          || (0x61...0x7a).contains($0)
      })
    else { return nil }
    return trimmed
  }

  /// `client_info` as the website and the service read it, of the kind `ios`.
  var json: String {
    var object: JSONObject = [
      "kind": "ios", "name": .string(name), "os": .string(os), "arch": .string(arch),
      "version": version.map(JSONValue.string) ?? .null,
    ]
    if let deviceId { object["device_id"] = .string(deviceId) }
    return (try? String(decoding: JSONEncoder().encode(JSONValue.object(object)), as: UTF8.self)) ?? "{}"
  }

  /// JSON body for `PATCH /api/v1/me/clients/current`.
  var patchObject: JSONValue {
    var object: JSONObject = [
      "name": .string(String(name.prefix(64))),
      "os": .string(os),
      "arch": .string(arch),
    ]
    if let version, !version.isEmpty { object["version"] = .string(version) }
    if let deviceId { object["deviceId"] = .string(deviceId) }
    return .object(object)
  }
}
