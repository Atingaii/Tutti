import AuthenticationServices
import KettuKit
import Observation
import SwiftUI
import UIKit
import Synchronization
import os

/// The signed-in account's id, which every connection's hello names, readable off the main thread.
nonisolated final class SignedInAccountId: Sendable {
  private let id: Mutex<String?>

  init(_ id: String?) { self.id = Mutex(id) }

  var value: String? { id.withLock { $0 } }
  func set(_ value: String?) { id.withLock { $0 = value } }
  var read: @Sendable () -> String? { { [self] in self.value } }
}

/// The Kettu account as the screens show it. `status` is all a screen draws from: signed out
/// (with why, after a sign-in that did not finish or one the service ended), signing in, or signed
/// in with the account's name, email, avatar, plan and what it uses. The actions run the website's
/// sign-in in the system's web sign-in, read the account again, and sign out.
@Observable
final class AccountModel {
  private(set) var status: AccountStatus

  /// The signed-in account, nil while signed out or signing in.
  var account: SignedInAccount? { status.account }
  var isSignedIn: Bool { account != nil }
  var isSigningIn: Bool { status == .signingIn }

  /// Cloud relay groups authorized for this account (from active `kr1.` relay token or `/api/v1/me`).
  var entitledRelayGroups: [RelayGroup] {
    if let tokenGroups = regionStatus.snapshot.relayTokenGroups, !tokenGroups.isEmpty {
      return tokenGroups
    }
    return account?.effectiveRelayGroups ?? []
  }

  /// Whether this signed-in account is entitled to the paid Official Relay (Pro) tier.
  var hasOfficialRelayEntitlement: Bool {
    entitledRelayGroups.contains(.official)
  }

  /// The account's page on the website, where the profile, sign-in methods, devices, subscription
  /// and deleting the account are managed.
  var manageURL: URL { URL(string:"https://tutti.sparkon.cn/?manage=1")! }
  var devicesURL: URL { manageURL }
  var privacyURL: URL { URL(string:"https://tutti.sparkon.cn/workspace/privacy.html")! }
  var downloadURL: URL { changelogURL }
  func submitReport(bundle: Data, description: String) async throws -> String {
    throw URLError(.unsupportedURL)
  }
  var websiteURL: URL { TuttiWorkspace.site }
  var docsURL: URL { URL(string:"https://github.com/Atingaii/Tutti")! }
  var changelogURL: URL { URL(string:"https://github.com/Atingaii/Tutti/releases/latest")! }

  /// How hosts are reached through the Kettu relay with this account's relay token.
  let relayAccess: RemoteChannel.RelayAccess
  nonisolated static let relayKey = "relayOn"
  nonisolated static let preferredRelayKey = "preferredRelay"
  /// Whether this iPhone uses the Kettu relay, kept on it; off, only its own network, VPN, or
  /// owner-hosted relays reach the computers.
  var relayOn = UserDefaults.standard.object(forKey: AccountModel.relayKey) as? Bool ?? true {
    didSet { UserDefaults.standard.set(relayOn, forKey: Self.relayKey) }
  }
  /// User-selected relay preference across automatic, official regions, and owner-hosted relays.
  var preferredRelay = RelayPreference(
    rawValue: UserDefaults.standard.string(forKey: AccountModel.preferredRelayKey)
  ) {
    didSet {
      UserDefaults.standard.set(preferredRelay.rawValue, forKey: Self.preferredRelayKey)
      let choice = preferredRelay
      Task { await regions.setPreference(choice) }
    }
  }
  /// The relay regions: the signed list, this device's round trips, the relay token and the
  /// day's report.
  let regions: RelayRegionService
  /// What Settings shows of the regions.
  let regionStatus: RelayRegionStatus
  /// The account's id for each hello, from the sign-in kept on this device until the account is read.
  let signedInId: SignedInAccountId

  @ObservationIgnored let services: CloudServices
  @ObservationIgnored let core: TuttiWorkspace
  @ObservationIgnored private var watching: Task<Void, Never>?

  init(services: CloudServices = .current) {
    self.services = services
    let core = TuttiWorkspace()
    self.core = core
    // The kept sign-in at once, so the hosts of another account are folded from the first frame.
    status = core.launchStatus
    signedInId = SignedInAccountId(core.launchStatus.account?.profile.id)
    let initialPreference = RelayPreference(
      rawValue: UserDefaults.standard.string(forKey: AccountModel.preferredRelayKey))
    let regions = RelayRegionService(
      main: services.relay, keys: services.regionKeys,
      file: (AppGroup.container ?? URL.applicationSupportDirectory).appending(path: "relay-regions.json"),
      accessToken: { _ in nil }, exchange: { try await core.relayToken() },
      preference: initialPreference)
    self.regions = regions
    regionStatus = RelayRegionStatus(regions)
    relayAccess = RemoteChannel.RelayAccess(
      main: services.relay, token: { await regions.token(refused: $0) }, regions: regions,
      allowed: { UserDefaults.standard.object(forKey: AccountModel.relayKey) as? Bool ?? true })
    watching = Task { [weak self] in
      for await status in core.statuses() {
        #if DEBUG
          if self?.gallery != nil { continue }
        #endif
        self?.signedInId.set(status.account?.profile.id)
        self?.status = status
      }
    }
  }

  /// The status now, then each change, for what follows the account beside the screens.
  func statuses() -> AsyncStream<AccountStatus> { core.statuses() }

  @ObservationIgnored private weak var loginController: UIViewController?
  @ObservationIgnored private var pending: CheckedContinuation<AccountStatus,Never>?

  @discardableResult
  func signIn(using session: WebAuthenticationSession) async -> AccountStatus {
    guard pending == nil, !isSignedIn else { return status }
    let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .filter { $0.activationState == .foregroundActive }.flatMap { $0.windows }
    guard var presenter = windows.first(where: { $0.isKeyWindow })?.rootViewController else {
      return .signedOut(reason:nil,failure:.local)
    }
    while let next = presenter.presentedViewController { presenter = next }
    return await withCheckedContinuation { continuation in
      pending = continuation
      let controller = UIHostingController(rootView:TuttiSignIn(core:core) { [weak self] result in
        self?.complete(result)
      })
      controller.isModalInPresentation = true
      loginController = controller
      presenter.present(controller,animated:true)
    }
  }

  private func complete(_ result:AccountStatus) {
    guard let reply = pending else { return }
    pending = nil
    signedInId.set(result.account?.profile.id)
    status = result
    if let controller = loginController {
      controller.dismiss(animated:true) { reply.resume(returning:result) }
    } else {
      reply.resume(returning:result)
    }
  }

  func cancelSignIn() { complete(.signedOut) }

  /// Reads the account again, as when a screen showing it opens or the app comes back to the
  /// front; a sign-in the service ended turns signed out with its reason.
  func refresh() async {
    #if DEBUG
      if gallery != nil { return }
    #endif
    await core.check()
  }

  /// The clients signed in to the account, this device's marked as `current`.
  func clients() async throws -> [AccountClient] {
    #if DEBUG
      if let gallery { return gallery }
    #endif
    return []
  }

  /// 为当前登录账号的未登录 daemon 代签发独立设备凭证。
  func delegateDaemon(
    clientInfo: DaemonClientInfo,
    mode: DaemonDelegationMode = .new
  ) async throws -> DelegatedDaemon {
    throw URLError(.unsupportedURL)
  }

  /// 回收已代签发但未成功挂载到 daemon 的 refresh token（后台非取消任务执行，不阻塞调用方）。
  func revokeDaemonInBackground(_ refreshToken: String) {
    return
  }

  #if DEBUG
    /// A gallery's account and the apps signed in to it, in place of the service's; nothing is
    /// asked of the service while it shows.
    @ObservationIgnored private var gallery: [AccountClient]?

    func showGallery(_ account: SignedInAccount?, clients: [AccountClient]) {
      gallery = clients
      signedInId.set(account?.profile.id)
      status = account.map { .signedIn($0) } ?? .signedOut(reason: nil, failure: nil)
    }
  #endif

  /// Signs one of the account's clients out; a computer keeps its pairings and its own network.
  func signOutClient(_ id: String) async throws {
    throw URLError(.unsupportedURL)
  }

  /// Signs out at the service and here; hosts added directly stay on this device.
  func signOut() async {
    await core.signOut()
  }

  /// Stable installation identifier persisted in UserDefaults so re-sign-ins replace this device's entry.
  nonisolated private static let deviceIdKey = "accountDeviceId"

  private static var deviceId: String {
    if let existing = AccountClientInfo.normalizedDeviceId(UserDefaults.standard.string(forKey: deviceIdKey)) {
      return existing
    }
    let created = UUID().uuidString.lowercased()
    UserDefaults.standard.set(created, forKey: deviceIdKey)
    return created
  }

  /// How the account page lists this device.
  private static var client: AccountClientInfo {
    let device = UIDevice.current
    #if arch(arm64)
      let arch = "arm64"
    #else
      let arch = "x86_64"
    #endif
    return AccountClientInfo(
      name: device.model, os: device.canonicalPlatform, arch: arch,
      version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
      deviceId: deviceId)
  }

  /// The language the website's pages and the plan's name come in, as the app shows its own.
  nonisolated private static var language: String {
    (ShownLanguage.code ?? Bundle.main.preferredLocalizations.first)?.hasPrefix("zh") == true ? "zh-CN" : "en"
  }
}

/// Where the app finds Kettu's services: the project's own, or in a Debug build the copies run
/// locally, named by a launch argument (`-KettuAccountURL http://localhost:47870`,
/// `-KettuRelayURL http://localhost:47871`) or the environment (`KETTU_ACCOUNT_URL`,
/// `KETTU_RELAY_URL`), with the keys of the local relay's region list
/// (`-KettuRegionKeys id=key` or `KETTU_REGION_KEYS`), which the project's relay never takes.
struct CloudServices: Sendable {
  /// The website and its API.
  var account: URL
  /// The main relay's origin.
  var relay: String
  /// The keys the relay's region list may be signed with.
  var regionKeys = RelayRegions.keys

  static let production = CloudServices(account: TuttiWorkspace.site, relay: TuttiWorkspace.origin, regionKeys: [:])

  static var current: CloudServices {
    #if DEBUG
      let given = { (argument: String, variable: String) in
        UserDefaults.standard.string(forKey: argument) ?? ProcessInfo.processInfo.environment[variable]
      }
      var services = production
      if let text = given("KettuAccountURL", "KETTU_ACCOUNT_URL") {
        if let url = AccountService.base(from: text) { services.account = url } else { invalid(text) }
      }
      if let text = given("KettuRelayURL", "KETTU_RELAY_URL") {
        if let origin = Relay.origin(of: text) { services.relay = origin } else { invalid(text) }
      }
      services.regionKeys = RelayRegions.keys(
        main: services.relay, extra: given("KettuRegionKeys", "KETTU_REGION_KEYS"))
      return services
    #else
      return production
    #endif
  }

  private static func invalid(_ text: String) {
    Logger(subsystem: "cn.sparkon.tutti.ios", category: "account").error(
      "\(text, privacy: .public) is no http or https URL; using the project's service")
  }
}
