import Foundation
import os

/// What this device keeps of its sign-in: the refresh token, and the account as last read so the
/// app shows it at once. One item in the keychain, readable only on this device after it was
/// first unlocked, never in a backup.
public final class AccountStore: Sendable {
  struct Stored: Codable, Hashable, Sendable {
    var refreshToken: String
    var account: SignedInAccount
  }

  private static let item = "kettu-account"
  private let store: any SecretStore

  public init(store: any SecretStore = KeychainStore(service: "sh.kettu.ios")) {
    self.store = store
  }

  func read() throws -> Stored? {
    guard let data = try store.read(account: Self.item) else { return nil }
    return try JSONDecoder().decode(Stored.self, from: data)
  }

  func write(_ stored: Stored) throws {
    try store.write(try JSONEncoder().encode(stored), account: Self.item)
  }

  func remove() throws {
    try store.delete(account: Self.item)
  }

  /// Stable process-local key identifying the backing Keychain item or secret store so concurrent
  /// `KettuAccount` instances serialize single-use refresh-token rotations.
  var coordinatorKey: String {
    if let keychain = store as? KeychainStore {
      return "keychain:\(keychain.service):\(keychain.accessGroup ?? ""):\(keychain.sharedAccessGroupSuffix ?? "")"
    }
    if type(of: store) is AnyClass {
      return "object:\(ObjectIdentifier(store as AnyObject))"
    }
    return "store:\(ObjectIdentifier(self))"
  }
}

/// Serializes single-use refresh-token rotations across all `KettuAccount` instances backed by
/// the same `AccountStore` in this process so overlapping background wakes and foreground launches
/// never spend the same refresh token twice.
private actor AccountRefreshCoordinator {
  static let shared = AccountRefreshCoordinator()

  struct RefreshResult: Sendable {
    let tokens: TokenSet
    let usedRefreshToken: String
    let stored: AccountStore.Stored
  }

  private struct InFlight {
    let id: UInt64
    let task: Task<RefreshResult, any Error>
  }

  private var nextId: UInt64 = 0
  private var inFlight: [String: InFlight] = [:]

  func waitIfRefreshing(key: String) async {
    guard let existing = inFlight[key] else { return }
    _ = try? await existing.task.value
  }

  func refresh(
    key: String,
    perform: @escaping @Sendable () async throws -> RefreshResult
  ) async throws -> RefreshResult {
    if let existing = inFlight[key] {
      return try await existing.task.value
    }
    nextId &+= 1
    let id = nextId
    let task = Task<RefreshResult, any Error> {
      try await perform()
    }
    inFlight[key] = InFlight(id: id, task: task)
    defer {
      if inFlight[key]?.id == id {
        inFlight[key] = nil
      }
    }
    return try await task.value
  }
}

/// The app's Kettu account: signing in through the website with PKCE, the system's web sign-in
/// handing the code back at `AccountService.redirectURI`; refreshing the access token when needed,
/// one refresh at a time since every use replaces the refresh token; and signing out at the
/// service. The access token is kept only in memory.
public actor KettuAccount {
  /// Opens the website's sign-in at a URL and returns the URL it hands back with the app's scheme;
  /// throws `SignInCancelled` when the user closed it.
  public typealias WebSignIn = @Sendable (URL) async throws -> URL

  public private(set) var status: AccountStatus
  /// The status the sign-in kept on this device gave at launch, readable at once.
  public nonisolated let launchStatus: AccountStatus

  private let service: AccountService
  private let store: AccountStore
  private var client: AccountClientInfo
  private let language: @Sendable () -> String
  private var stored: AccountStore.Stored?
  /// The kept sign-in could not be read, as before the first unlock, so whether there is one is not
  /// known yet; `readStored` asks again.
  private var unread = false
  private var access: (token: String, expiresAt: Date)?
  private var refreshing: Task<String, any Error>?
  /// Refresh tokens already spent by this actor, preventing fallback to a stale Keychain value
  /// if a previous Keychain write failed.
  private var consumedRefreshTokens: Set<String> = []
  /// Changes whenever the sign-in is replaced or forgotten, so late answers are dropped.
  private var generation = 0
  private var syncedMetadataGeneration: Int?
  private var metadataSyncUnsupportedGeneration: Int?
  private var watchers: [UUID: AsyncStream<AccountStatus>.Continuation] = [:]
  private let now: @Sendable () -> Date

  /// The sign-in went while a request was out, as by Sign out.
  private struct SignedOut: Error {}

  /// - Parameters:
  ///   - client: how the account page lists this device.
  ///   - language: `en` or `zh-CN`, for the website's pages and the plan's name.
  public init(
    service: AccountService, store: AccountStore = AccountStore(), client: AccountClientInfo,
    language: @escaping @Sendable () -> String, now: @escaping @Sendable () -> Date = Date.init
  ) {
    self.service = service
    self.store = store
    self.client = client
    self.language = language
    self.now = now
    do {
      stored = try store.read()
    } catch {
      Logger.account.error("Could not read the sign-in: \(error.localizedDescription)")
      stored = nil
      unread = true
    }
    status = stored.map { .signedIn($0.account) } ?? .signedOut
    launchStatus = status
  }

  /// Reads the sign-in again when it could not be read before; true when this call brought it back.
  /// A sign-in made meanwhile is left as it is.
  @discardableResult
  public func readStored() -> Bool {
    guard unread, case .signedOut = status else { return false }
    do {
      stored = try store.read()
    } catch {
      Logger.account.error("Could not read the sign-in: \(error.localizedDescription)")
      return false
    }
    unread = false
    guard let stored else { return false }
    set(.signedIn(stored.account))
    return true
  }

  /// Takes this device's description anew, since not all of it can be read before the first unlock.
  public func describe(_ client: AccountClientInfo) { self.client = client }

  /// The status now, then each change.
  public nonisolated func statuses() -> AsyncStream<AccountStatus> {
    let (stream, continuation) = AsyncStream<AccountStatus>.makeStream()
    let id = UUID()
    Task { await self.watch(id, continuation) }
    continuation.onTermination = { _ in Task { await self.unwatch(id) } }
    return stream
  }

  private func watch(_ id: UUID, _ continuation: AsyncStream<AccountStatus>.Continuation) {
    watchers[id] = continuation
    continuation.yield(status)
  }

  private func unwatch(_ id: UUID) { watchers[id] = nil }

  /// A page of the website in the app's language, as `/account/` or `/account/devices/`.
  public nonisolated func page(_ path: String) -> URL { service.page(path, language: language()) }

  /// Signs in through the website, opened with `web`, and returns how it ended. Cancelling the
  /// task, or the user closing the page, leaves the app signed out without a failure.
  public func signIn(with web: WebSignIn) async -> AccountStatus {
    // A kept sign-in that can be read by now is taken up rather than replaced.
    readStored()
    guard case .signedOut = status else { return status }
    let pkce = PKCE()
    let state = randomToken(bytes: 24)
    generation += 1
    let signing = generation
    set(.signingIn)
    let url = service.signInURL(challenge: pkce.challenge, state: state, client: client, language: language())
    let callback: URL
    do {
      callback = try await web(url)
    } catch {
      guard generation == signing else { return status }
      if error is SignInCancelled || error is CancellationError { return set(.signedOut) }
      Logger.account.error("The web sign-in did not open: \(error.localizedDescription)")
      return set(.signedOut(reason: nil, failure: .local))
    }
    guard generation == signing else { return status }
    let query = Dictionary(
      (URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value) },
      uniquingKeysWith: { first, _ in first })
    guard query["state"] == state else {
      Logger.account.error("The sign-in came back with another state")
      return set(.signedOut(reason: nil, failure: .service))
    }
    switch query["error"] ?? nil {
    case nil: break
    case "access_denied": return set(.signedOut)
    // The website hands this back when the user leaves its full-devices step.
    case "device_limit": return set(.signedOut(reason: nil, failure: .deviceLimit))
    case let error?:
      Logger.account.error("The sign-in came back with \(error)")
      return set(.signedOut(reason: nil, failure: .service))
    }
    guard let code = query["code"] ?? nil, !code.isEmpty else {
      return set(.signedOut(reason: nil, failure: .service))
    }
    var tokens: TokenSet?
    do {
      let exchanged = try await service.exchangeCode(code, verifier: pkce.verifier)
      tokens = exchanged
      let reading = try await service.me(exchanged.accessToken, language: language())
      // Cancelled while the code was exchanged: the new sign-in is ended at once.
      guard generation == signing, !Task.isCancelled else { throw SignedOut() }
      try keep(exchanged, reading.account)
    } catch {
      if let refresh = tokens?.refreshToken {
        let service = service
        Task { try? await service.revoke(refresh) }
      }
      guard generation == signing else { return status }
      if error is SignedOut || error is CancellationError { return set(.signedOut) }
      Logger.account.error("Could not finish signing in: \(error.localizedDescription)")
      return set(.signedOut(reason: nil, failure: SignInFailure(error)))
    }
    return status
  }

  /// Gives up a sign-in in progress; what it hands back later is dropped.
  public func cancelSignIn() {
    guard case .signingIn = status else { return }
    generation += 1
    set(.signedOut)
  }

  /// Signs out at the service, then forgets the sign-in here, even when the service is away.
  public func signOut() async {
    if case .signingIn = status { return cancelSignIn() }
    // After a refresh in flight, so the token revoked is the newest.
    _ = try? await refreshing?.value
    await AccountRefreshCoordinator.shared.waitIfRefreshing(key: store.coordinatorKey)
    if let persisted = try? store.read() {
      stored = persisted
    }
    guard let token = stored?.refreshToken else { return }
    do {
      try await service.revoke(token)
    } catch {
      Logger.account.warning("Signed out here, but not at the account service: \(error.localizedDescription)")
    }
    if stored?.refreshToken == token || stored == nil { forget(nil) }
  }

  /// Reads the account again, refreshing the access token when needed, as the account's page does
  /// when it shows. A sign-in the service ended signs out here and says why.
  @discardableResult
  public func check() async -> AccountStatus {
    guard stored != nil, case .signedIn = status else { return status }
    let checking = generation
    do {
      var token = try await accessToken(refusing: nil)
      let reading: AccountReading
      do {
        reading = try await service.me(token, language: language())
      } catch let error as AccountServiceError where error.code == "invalid_token" {
        token = try await accessToken(refusing: token)
        reading = try await service.me(token, language: language())
      }
      guard checking == generation, var kept = stored else { return status }
      if kept.account != reading.account {
        kept.account = reading.account
        stored = kept
        set(.signedIn(reading.account))
        do { try store.write(kept) } catch {
          Logger.account.error("Could not keep the account: \(error.localizedDescription)")
        }
      }
      await syncClientMetadata(using: token, generation: checking)
    } catch {
      failed(error)
    }
    return status
  }

  /// Syncs this app's current version, OS, arch, and installation deviceId to the account service
  /// once per sign-in generation, degrading quietly on older services or transient failures.
  public func syncClientMetadata() async {
    guard stored != nil, case .signedIn = status else { return }
    let currentGeneration = generation
    guard syncedMetadataGeneration != currentGeneration,
      metadataSyncUnsupportedGeneration != currentGeneration
    else { return }
    do {
      let token = try await accessToken(refusing: nil)
      await syncClientMetadata(using: token, generation: currentGeneration)
    } catch {
      // Metadata sync is best-effort and never signs the user out on transient errors.
    }
  }

  private func syncClientMetadata(using token: String, generation expected: Int) async {
    guard stored != nil,
      self.generation == expected,
      syncedMetadataGeneration != expected,
      metadataSyncUnsupportedGeneration != expected
    else { return }
    do {
      try await service.updateCurrentClient(token, client: client)
      if self.generation == expected { syncedMetadataGeneration = expected }
    } catch let error as AccountServiceError where error.status == 404 || error.status == 405 {
      if self.generation == expected { metadataSyncUnsupportedGeneration = expected }
    } catch {
      Logger.account.debug("Could not sync client metadata: \(error.localizedDescription)")
    }
  }

  /// The clients signed in to the account, this one marked as `current`. Throws
  /// `AccountNotSignedIn` while signed out, and what the service answered otherwise; a sign-in the
  /// service ended signs out here, which `status` says.
  public func clients() async throws -> [AccountClient] {
    let service = service
    return try await authorized { try await service.clients($0) }
  }

  /// Signs one of the account's clients out at the service.
  public func signOutClient(_ id: String) async throws {
    let service = service
    try await authorized { try await service.signOutClient(id, accessToken: $0) }
  }

  /// 为当前已登录账号代签发一台未登录 daemon 的独立凭证。
  public func delegateDaemon(
    clientInfo: DaemonClientInfo,
    mode: DaemonDelegationMode = .new
  ) async throws -> DelegatedDaemon {
    let service = service
    return try await authorized {
      try await service.delegateDaemon($0, clientInfo: clientInfo, mode: mode)
    }
  }

  /// 回收已代签发但未成功挂载的 daemon refresh token，归还设备额度。
  public func revokeDaemon(_ refreshToken: String) async throws {
    try await service.revokeDaemon(refreshToken)
  }

  /// A relay token of the account, which only the relays take, for about an hour. Throws
  /// `AccountNotSignedIn` while signed out, and what the service answered otherwise.
  public func relayToken() async throws -> RelayToken {
    let service = service
    return try await authorized { try await service.relayToken($0) }
  }

  /// Sends a problem report of this device with the account; its id. Throws `AccountNotSignedIn`
  /// while signed out, and what the service answered otherwise.
  public func submitReport(bundle: Data, description: String, version: String, platform: String) async throws
    -> String
  {
    let service = service
    return try await authorized {
      try await service.submitReport(
        $0, bundle: bundle, description: description, version: version, platform: platform)
    }
  }

  /// Runs a request with the access token, once more with a new one when the service refused it.
  private func authorized<T: Sendable>(_ request: @Sendable (String) async throws -> T) async throws -> T {
    guard stored != nil, case .signedIn = status else { throw AccountNotSignedIn() }
    do {
      let token = try await accessToken(refusing: nil)
      do {
        return try await request(token)
      } catch let error as AccountServiceError where error.code == "invalid_token" {
        return try await request(try await accessToken(refusing: token))
      }
    } catch is SignedOut {
      throw AccountNotSignedIn()
    } catch {
      failed(error)
      throw error
    }
  }

  /// An access token for Kettu's services, refreshed when it expired or is `refused`, the one a
  /// service just refused; nil while signed out, or when none can be had now, as without the
  /// network. A sign-in the service ended signs out here, which `status` says.
  public func accessToken(refused: String? = nil) async -> String? {
    guard stored != nil, case .signedIn = status else { return nil }
    do {
      return try await accessToken(refusing: refused)
    } catch {
      failed(error)
      return nil
    }
  }

  private func accessToken(refusing refused: String?) async throws -> String {
    if let access, access.token != refused, access.expiresAt > now() { return access.token }
    // One refresh at a time: each use of the refresh token replaces it, and a second use of the
    // old one makes the service sign this device out.
    if let refreshing { return try await refreshing.value }
    let task = Task { try await refresh() }
    refreshing = task
    defer { refreshing = nil }
    return try await task.value
  }

  private func refresh() async throws -> String {
    guard let initialStored = stored else { throw SignedOut() }
    let refreshingGeneration = generation
    let store = self.store
    let service = self.service
    let consumed = self.consumedRefreshTokens
    let result: AccountRefreshCoordinator.RefreshResult
    do {
      result = try await AccountRefreshCoordinator.shared.refresh(key: store.coordinatorKey) {
        let currentStored: AccountStore.Stored
        do {
          if let persisted = try store.read() {
            if persisted.refreshToken == initialStored.refreshToken || !consumed.contains(persisted.refreshToken) {
              currentStored = persisted
            } else {
              currentStored = initialStored
            }
          } else {
            throw SignedOut()
          }
        } catch is SignedOut {
          throw SignedOut()
        } catch {
          Logger.account.error("Could not re-read the sign-in before refresh: \(error.localizedDescription)")
          currentStored = initialStored
        }
        let tokens = try await service.refresh(currentStored.refreshToken)
        var updated = currentStored
        updated.refreshToken = tokens.refreshToken
        let shouldWrite: Bool
        do {
          if let persisted = try store.read() {
            shouldWrite =
              persisted.refreshToken == currentStored.refreshToken
              || consumed.contains(persisted.refreshToken)
          } else {
            shouldWrite = false
          }
        } catch {
          shouldWrite = true
        }
        guard shouldWrite else {
          Task { try? await service.revoke(tokens.refreshToken) }
          throw SignedOut()
        }
        // Persist the rotated refresh token before releasing waiters so no concurrent or
        // subsequent caller can read the spent token from Keychain.
        do {
          try store.write(updated)
        } catch {
          Logger.account.error("Could not keep the new refresh token: \(error.localizedDescription)")
        }
        return AccountRefreshCoordinator.RefreshResult(
          tokens: tokens, usedRefreshToken: currentStored.refreshToken, stored: updated)
      }
    } catch is SignedOut {
      if refreshingGeneration == generation, case .signedIn = status {
        do {
          if try store.read() == nil { forget(nil) }
        } catch {}
      }
      throw SignedOut()
    }
    consumedRefreshTokens.insert(result.usedRefreshToken)
    guard refreshingGeneration == generation, stored != nil else {
      if (try? store.read())?.refreshToken != result.tokens.refreshToken {
        Task { try? await service.revoke(result.tokens.refreshToken) }
      }
      throw SignedOut()
    }
    stored = result.stored
    access = (result.tokens.accessToken, result.tokens.accessExpiresAt)
    return result.tokens.accessToken
  }

  private func keep(_ tokens: TokenSet, _ account: SignedInAccount) throws {
    let kept = AccountStore.Stored(refreshToken: tokens.refreshToken, account: account)
    try store.write(kept)
    unread = false
    generation += 1
    syncedMetadataGeneration = nil
    metadataSyncUnsupportedGeneration = nil
    consumedRefreshTokens.removeAll()
    stored = kept
    access = (tokens.accessToken, tokens.accessExpiresAt)
    set(.signedIn(account))
  }

  /// A refused refresh or token signs out, with the service's reason; anything else, as no
  /// network, keeps the sign-in.
  private func failed(_ error: any Error) {
    guard let error = error as? AccountServiceError else { return }
    switch error.code {
    case "invalid_grant":
      Logger.account.warning("The account service ended the sign-in: \(error.message)")
      forget(SignedOutReason(serviceReason: error.reason))
    case "account_disabled": forget(.disabled)
    // Refused right after a refresh: the service no longer knows this sign-in.
    case "invalid_token": forget(.invalid)
    default: Logger.account.warning("Could not read the account: \(error.message)")
    }
  }

  private func forget(_ reason: SignedOutReason?) {
    generation += 1
    syncedMetadataGeneration = nil
    metadataSyncUnsupportedGeneration = nil
    consumedRefreshTokens.removeAll()
    stored = nil
    access = nil
    set(.signedOut(reason: reason, failure: nil))
    do { try store.remove() } catch {
      Logger.account.error("Could not forget the sign-in: \(error.localizedDescription)")
    }
  }

  @discardableResult
  private func set(_ next: AccountStatus) -> AccountStatus {
    if next != status {
      status = next
      for watcher in watchers.values { watcher.yield(next) }
    }
    return status
  }
}

/// The app is not signed in to Kettu, or stopped being so while a request was out.
public struct AccountNotSignedIn: Error, Hashable, Sendable {
  public init() {}
}

/// The user closed the website's sign-in before it handed back.
public struct SignInCancelled: Error, Hashable, Sendable {
  public init() {}
}

extension Logger {
  static let account = Logger(subsystem: "sh.kettu.ios", category: "account")
}
