import KettuKit
import Observation
import SwiftUI

/// What the owner manages on one host, as the host last said it: its settings, remote access and
/// devices, its facts and its updates. It is read at each connection and kept current by the
/// host's events, so a change made on any device of the owner's shows here at once.
@Observable
final class HostAdminModel {
  private(set) var settings: HostSettings? {
    didSet {
      if let settings { host?.setCloudEnabled(settings.cloudEnabled) }
    }
  }
  private(set) var remote: RemoteAccessStatus?
  private(set) var details: HostDetails?
  /// 追踪远程更新的全生命周期状态、点击瞬时态以及重启安装期间的断连重连和解。
  private(set) var updateTracker = HostUpdateTracker()
  /// 主机当前最新的更新状态快照。
  var updates: HostUpdateStatus? { updateTracker.status }
  /// 正在提交中的远程更新动作，用于点击后立即提供视觉反馈。
  var pendingUpdateAction: HostUpdateTracker.PendingAction? { updateTracker.pendingAction }
  /// 主机因安装更新重启期间的跨断连会话。
  var updateRestartSession: HostUpdateTracker.RestartSession? { updateTracker.restartSession }
  /// 重启升级成功后的一次性完成提示。
  var completedUpdate: HostUpdateTracker.CompletedUpdate? { updateTracker.completedUpdate }
  /// 当前是否正处于更新重启安装与重连等待期。
  var isRestartingForUpdate: Bool { updateTracker.isRestarting }
  /// 主机是否支持新版远程更新生命周期与时机确认协议（旧版主机回退本地兼容逻辑）。
  var supportsRemoteUpdateFlow: Bool {
    details?.remoteUpdateFlow == true || updates?.phase != nil
  }
  /// What the host publishes and with which accounts; nil until read, and on a host that
  /// publishes nothing.
  private(set) var sharing: SharingStatus?
  /// Read-only computer use runtime status of the host; nil until read, when unsupported, or on failure.
  private(set) var computerStatus: ComputerUseStatus?
  /// Whether the last `computer.status` read failed on a host that supports computer use.
  private(set) var computerStatusFailed = false
  /// Whether the host supports reading computer use state (`host.info.computerUse`).
  var computerUseSupport: ComputerUseSupport { ComputerUseSupport(details: details) }
  /// Live diagnostics state (recording, debug mode ports, and supported actions); nil until read
  /// and on hosts older than remote diagnostics support.
  private(set) var diagnostics: HostDiagnosticsStatus?
  /// Whether this host exposes remote diagnostics RPCs and `diagnostics.verboseUntil`.
  var supportsDiagnostics: Bool { details?.diagnostics == true }
  /// Remote port forwarding status & active tunnels (`forwards.*`).
  private(set) var forwards: UserForwardsStatus?
  /// Built-in streaming file inbox status & recent items (`inbox.status`).
  private(set) var inbox: HostInboxStatus?
  /// Host E2EE Cloud Sync state (`sync.*`).
  private(set) var syncState: HostConfigSyncState?
  /// Whether the host allows paired devices to manage port forwards & file inbox remotely.
  var supportsRemoteDataControl: Bool { details?.remoteDataControl == true }
  /// Whether the host supports remote Cloud Sync management (`sync.*`).
  var supportsConfigSync: Bool { details?.configSync == true }
  /// Whether the host hands its agents memory; nil until read, and from hosts without memory.
  private(set) var memoryOn: Bool?
  /// Total entries in the host's memory store, when reported.
  private(set) var memoryEntryCount: Int?
  /// Configured model providers on this host (`providers.list`); nil until read or unsupported.
  private(set) var providers: [HostModelProvider]?
  /// Managed SSH vault snapshot on this host (`sshVault.get`); nil until read or unsupported.
  private(set) var sshVault: SshVaultFullSnapshot?
  /// Active SSH session leases on this host (`ssh.listLeases`).
  private(set) var sshLeases: [SshAccessLease] = []
  /// Why the last read failed, as when the host is older than these requests.
  private(set) var readError: String?
  /// The code this device opened under Add device.
  private(set) var pairingCode: Int?
  /// How that code is going; nil until the host first says.
  private(set) var pairing: HostPairing?

  /// Callback notified whenever the host reports a new update status, used by fleet orchestration.
  @ObservationIgnored var onUpdateStatusChanged: ((HostUpdateStatus) -> Void)?

  @ObservationIgnored private weak var host: HostModel?
  @ObservationIgnored private var following: Task<Void, Never>?
  @ObservationIgnored private var reading: Task<Void, Never>?
  /// A code's progress may come before the answer that names the code.
  @ObservationIgnored private var heard: [Int: HostPairing] = [:]

  init(host: HostModel) {
    self.host = host
  }

  private var client: HostClient? { host?.client }

  /// Starts reading and following the host, once.
  func start() {
    guard following == nil, let host else { return }
    let updates = host.updates()
    following = Task { [weak self] in
      for await update in updates {
        guard let self else { return }
        switch update {
        case .connected: self.read()
        case .foreground:
          self.refreshRemote()
          self.refreshUpdatesIfNeeded()
          self.refreshComputerStatusIfNeeded()
          self.refreshDiagnosticsIfNeeded()
        case .resumed:
          self.refreshUpdatesIfNeeded()
          self.refreshComputerStatusIfNeeded()
          self.refreshDiagnosticsIfNeeded()
        case .event(let json):
          if let event = HostAdminEvent(json: json) { self.apply(event) }
          switch json["type"]?.stringValue {
          case "memory.changed": self.readMemory()
          case "providers.changed": Task { await self.refreshProviders() }
          case "sshVault.changed": Task { await self.refreshSshVault() }
          default: break
          }
        }
      }
    }
    if host.state.isConnected { read() }
  }

  /// 连接状态变更时同步给更新跟踪器，确保重启断连期间保留状态并标记预期断开。
  func connectionChanged(connected: Bool) {
    updateTracker.connectionChanged(connected: connected)
  }

  /// Reads everything again, as at a connection.
  func read() {
    guard let client else { return }
    reading?.cancel()
    reading = Task {
      do {
        async let settings = client.hostSettings()
        async let remote = client.remoteStatus()
        async let details = client.hostDetails()
        let (readSettings, readRemote, readDetails) = try await (settings, remote, details)
        self.settings = readSettings
        self.remote = readRemote
        self.details = readDetails
        readError = nil
        if readDetails.updates {
          let latest = try? await client.updateStatus()
          updateTracker.reconciledAfterReconnect(detailsVersion: readDetails.version, status: latest)
          if let latest { onUpdateStatusChanged?(latest) }
        } else {
          updateTracker.reconciledAfterReconnect(detailsVersion: readDetails.version, status: nil)
        }
        if readDetails.sharing { self.sharing = try? await client.sharingStatus() }
        if readDetails.computerUse == true {
          do {
            self.computerStatus = try await client.computerStatus()
            self.computerStatusFailed = false
          } catch is CancellationError {
            throw CancellationError()
          } catch {
            self.computerStatus = nil
            self.computerStatusFailed = true
          }
        } else {
          self.computerStatus = nil
          self.computerStatusFailed = false
        }
        if readDetails.diagnostics == true {
          self.diagnostics = try? await client.diagnosticsStatus()
        } else {
          self.diagnostics = nil
        }
        if readDetails.remoteDataControl == true {
          async let fw = client.forwardsStatus()
          async let ib = client.inboxStatus()
          self.forwards = try? await fw
          self.inbox = try? await ib
        } else {
          self.forwards = nil
          self.inbox = nil
        }
        if readDetails.configSync == true {
          self.syncState = try? await client.syncStatus()
        } else {
          self.syncState = nil
        }
        if let overview = try? await client.memoryOverview() {
          self.memoryOn = overview.enabled
          self.memoryEntryCount = overview.global.count + overview.projects.reduce(0) { $0 + $1.count }
        }
        await self.refreshProviders()
        await self.refreshSshVault()
      } catch is CancellationError {
      } catch {
        readError = error.localizedDescription
      }
    }
  }

  private func readMemory() {
    guard let client else { return }
    Task {
      if let overview = try? await client.memoryOverview() {
        memoryOn = overview.enabled
        memoryEntryCount = overview.global.count + overview.projects.reduce(0) { $0 + $1.count }
      }
    }
  }

  func refreshProviders() async {
    guard let client, host?.state.isConnected == true else { return }
    do {
      providers = try await client.listProviders()
    } catch let error as HostRequestError where error.isUnsupportedMethod {
      providers = nil
    } catch {
      // Preserve last known value on transient failures.
    }
  }

  func refreshSshVault() async {
    guard let client, host?.state.isConnected == true else { return }
    do {
      async let snap = client.sshVaultDetails()
      async let leases = client.listSshLeases()
      sshVault = try await snap
      sshLeases = (try? await leases) ?? []
    } catch let error as HostRequestError where error.isUnsupportedMethod {
      sshVault = nil
      sshLeases = []
    } catch {
      // Preserve last known value on transient failures.
    }
  }

  private func refreshRemote() {
    guard let client, host?.state.isConnected == true else { return }
    Task { if let status = try? await client.remoteStatus() { remote = status } }
  }

  private func refreshUpdatesIfNeeded() {
    guard let client, host?.state.isConnected == true, details?.updates != false else { return }
    Task {
      if let latest = try? await client.updateStatus() {
        updateTracker.apply(status: latest)
        onUpdateStatusChanged?(latest)
      }
    }
  }

  /// Refreshes the host's read-only computer use runtime status when the host supports it.
  func refreshComputerStatus() async {
    guard let client, host?.state.isConnected == true, details?.computerUse == true else { return }
    do {
      computerStatus = try await client.computerStatus()
      computerStatusFailed = false
    } catch is CancellationError {
    } catch {
      computerStatus = nil
      computerStatusFailed = true
    }
  }

  /// Reloads host settings, details, and computer use runtime status, e.g. on pull-to-refresh.
  func refreshComputerUse() async {
    guard let client, host?.state.isConnected == true else { return }
    do {
      async let readSettings = client.hostSettings()
      async let readDetails = client.hostDetails()
      let (nextSettings, nextDetails) = try await (readSettings, readDetails)
      settings = nextSettings
      details = nextDetails
      readError = nil
      if nextDetails.computerUse == true {
        await refreshComputerStatus()
      } else {
        computerStatus = nil
        computerStatusFailed = false
      }
    } catch is CancellationError {
    } catch {
      if details?.computerUse == true {
        computerStatus = nil
        computerStatusFailed = true
      }
    }
  }

  private func refreshComputerStatusIfNeeded() {
    guard host?.state.isConnected == true, details?.computerUse == true else { return }
    Task { await refreshComputerStatus() }
  }

  private func refreshDiagnosticsIfNeeded() {
    guard let client, host?.state.isConnected == true, details?.diagnostics == true else { return }
    Task {
      if let latest = try? await client.diagnosticsStatus() {
        diagnostics = latest
      }
    }
  }
  private func apply(_ event: HostAdminEvent) {
    switch event {
    case .settingsChanged(let settings):
      self.settings = settings
      refreshComputerStatusIfNeeded()
    case .remoteChanged(let status): remote = status
    case .sharingChanged(let status): sharing = status
    case .updatesChanged(let status):
      updateTracker.apply(status: status)
      onUpdateStatusChanged?(status)
    case .diagnosticsChanged(let status):
      diagnostics = status
    case .forwardsChanged(let status):
      forwards = status
    case .inboxChanged(let status):
      inbox = status
    case .syncChanged(let state):
      syncState = state
    case .themesChanged(let hostThemes):
      if let host {
        ThemeStore.shared.receive(hostThemes, from: host)
      }
    case .pairing(let codeId, let state):
      heard[codeId] = state
      if pairingCode == codeId { pairing = state }
    // The app's pairing requests answer these, wherever the user is.
    case .discovery, .deviceJoined: break
    }
  }

  // MARK: 远程更新控制

  func refreshForwardsAndInbox() async {
    guard let client, host?.state.isConnected == true, details?.remoteDataControl == true else { return }
    async let fw = client.forwardsStatus()
    async let ib = client.inboxStatus()
    if let nextFw = try? await fw { forwards = nextFw }
    if let nextIb = try? await ib { inbox = nextIb }
  }

  func disconnectAllForwards() async throws {
    guard let client else { return }
    forwards = try await client.disconnectAllForwards()
  }

  func listLoopbackPorts() async throws -> [DiscoveredLoopbackPort] {
    guard let client else { return [] }
    return try await client.listLoopbackPorts()
  }

  func refreshSync() async {
    guard let client, host?.state.isConnected == true else { return }
    if let next = try? await client.syncStatus() { syncState = next }
  }

  func syncNow() async throws {
    guard let client else { return }
    syncState = try await client.syncNow()
  }

  func setSyncEnabled(_ enabled: Bool) async throws {
    guard let client else { return }
    syncState = try await client.setSyncEnabled(enabled)
  }

  func setSyncDomain(_ domain: String, enabled: Bool) async throws {
    guard let client else { return }
    syncState = try await client.setSyncDomain(domain, enabled: enabled)
  }

  func setSyncAutoTrustHandoff(_ enabled: Bool) async throws {
    guard let client else { return }
    syncState = try await client.setSyncAutoTrustHandoff(enabled)
  }

  func setSyncRequireExecutableGate(_ enabled: Bool) async throws {
    guard let client else { return }
    syncState = try await client.setSyncRequireExecutableGate(enabled)
  }

  func setSyncBackend(_ backendId: String) async throws {
    guard let client else { return }
    syncState = try await client.setSyncBackend(backendId)
  }

  func requestSyncKeyHandoff(targetHostId: String? = nil) async throws {
    guard let client else { return }
    syncState = try await client.requestSyncKeyHandoff(targetHostId: targetHostId)
  }

  func resolveSyncGateItems(approveIds: [String], rejectIds: [String]) async throws {
    guard let client else { return }
    syncState = try await client.resolveSyncGateItems(approveIds: approveIds, rejectIds: rejectIds)
  }

  func approveSyncKeyHandoff(requestId: String) async throws {
    guard let client else { return }
    syncState = try await client.approveSyncKeyHandoff(requestId: requestId)
  }

  func rejectSyncKeyHandoff(requestId: String) async throws {
    guard let client else { return }
    syncState = try await client.rejectSyncKeyHandoff(requestId: requestId)
  }

  /// 主动检查 Kettu 新版本并同步最新状态。
  @discardableResult
  func checkForUpdate() async throws -> HostUpdateStatus? {
    guard let client else { return nil }
    updateTracker.dismissCompletedUpdate()
    let status = try await client.checkForUpdate()
    updateTracker.apply(status: status)
    return status
  }

  /// 触发下载更新，立即进入提交反馈态并在返回时同步主机最新状态（兼容旧版主机返回 nil）。
  func downloadUpdate() async throws {
    guard let client else { return }
    updateTracker.beginAction(.downloading)
    do {
      let returned = try await client.downloadUpdate()
      updateTracker.finishAction(returnedStatus: returned)
    } catch {
      updateTracker.failAction()
      throw error
    }
  }

  /// 触发重启安装更新；若主机在应答前直接退出以安装更新，自动转入重启重连等待而非报错。
  func restartToUpdate() async throws {
    guard let client else { return }
    let expectLegacyRestart = !supportsRemoteUpdateFlow
    updateTracker.beginAction(.restarting)
    do {
      let returned = try await client.restartToUpdate()
      updateTracker.finishAction(returnedStatus: returned, expectedRestart: expectLegacyRestart)
    } catch let error as HostRequestError where Self.isExpectedRestartDisconnect(error) {
      updateTracker.finishAction(returnedStatus: nil, expectedRestart: true)
      updateTracker.connectionChanged(connected: false)
    } catch {
      updateTracker.failAction()
      throw error
    }
  }

  /// 回答主机的更新时机确认（立即重启 / 空闲后重启 / 取消），并在并发冲突时自动拉取最新状态同步。
  func confirmUpdate(requestId: String, action: UpdateConfirmationAction) async throws {
    guard let client else { return }
    updateTracker.beginAction(.confirming(action))
    do {
      let returned = try await client.confirmUpdate(requestId: requestId, action: action)
      updateTracker.finishAction(returnedStatus: returned, expectedRestart: action == .now)
    } catch let error as HostRequestError where error.code == "conflict" {
      // 另一端（如桌面弹窗）刚先回答了同一条确认请求：静默刷新状态以与主机对齐，不卡在过期卡片上。
      updateTracker.failAction()
      if let latest = try? await client.updateStatus() {
        updateTracker.apply(status: latest)
      }
    } catch let error as HostRequestError where action == .now && Self.isExpectedRestartDisconnect(error) {
      updateTracker.finishAction(returnedStatus: nil, expectedRestart: true)
      updateTracker.connectionChanged(connected: false)
    } catch {
      updateTracker.failAction()
      throw error
    }
  }

  /// 取消当前下载、待确认请求或空闲等待重启，并同步返回的最新状态。
  func cancelUpdate() async throws {
    guard let client else { return }
    updateTracker.beginAction(.cancelling)
    do {
      let returned = try await client.cancelUpdate()
      updateTracker.finishAction(returnedStatus: returned)
    } catch {
      updateTracker.failAction()
      throw error
    }
  }

  /// 推迟当前版本的更新提醒。
  func dismissUpdate() async throws {
    guard let client else { return }
    try await client.dismissUpdate()
  }

  /// 关闭升级成功的一次性提示横幅。
  func dismissCompletedUpdate() {
    updateTracker.dismissCompletedUpdate()
  }

  /// 手动刷新一次主机更新状态。
  func refreshUpdateStatus() async {
    guard let client, host?.state.isConnected == true else { return }
    if let latest = try? await client.updateStatus() {
      updateTracker.apply(status: latest)
    }
  }

  private static func isExpectedRestartDisconnect(_ error: HostRequestError) -> Bool {
    ["offline", "host_restarted"].contains(error.code)
  }

  // MARK: Diagnostics

  /// Starts recording steps to reproduce on the host and syncs the returned diagnostics status.
  @discardableResult
  func startDiagnosticsRecording() async throws -> HostDiagnosticsStatus? {
    guard let client else { return nil }
    let status = try await client.startDiagnosticsRecording()
    diagnostics = status
    return status
  }

  /// Stops recording steps to reproduce on the host, syncs the returned status, and returns the recorded span.
  func stopDiagnosticsRecording() async throws -> DiagnosticsStopRecordingResult? {
    guard let client else { return nil }
    let result = try await client.stopDiagnosticsRecording()
    diagnostics = result.status
    return result
  }

  /// Deletes detailed record log files on the host; refused while detailed records are on.
  func clearVerboseRecords() async throws {
    guard let client else { return }
    try await client.clearVerboseRecords()
  }

  /// Restarts the desktop app normally (leaving debug mode); treats an expected restart disconnect as success.
  func restartNormally() async throws {
    guard let client else { return }
    do {
      try await client.restartNormally()
    } catch let error as HostRequestError where Self.isExpectedRestartDisconnect(error) {
      // The host exited to restart before the RPC acknowledgement returned.
    }
  }

  // MARK: Changes, each checked on the host

  /// Writes the host's settings; the host's answer is what is shown.
  func update(_ patch: HostSettingsPatch) async throws {
    guard let client else { return }
    settings = try await client.updateHostSettings(patch)
  }

  /// Hands the owner's own relay to the host, which checks it and switches to it once it passes;
  /// the key goes to the host alone. The settings and status are read again after a pass.
  func useOwnRelay(url: String, key: String?, pin: String?) async throws -> OwnRelayCheck {
    guard let client else { return .failed(.other) }
    let check = try await client.useOwnRelay(url: url, key: key, pin: pin)
    if case .ok = check {
      await refreshRemoteAndSettings()
    }
    return check
  }

  /// Adds a new self-hosted relay entry on a multi-relay host and refreshes settings & status on pass.
  func addOwnRelay(url: String, key: String?, pin: String?, name: String? = nil) async throws -> OwnRelayCheck {
    guard let client else { return .failed(.other) }
    let check = try await client.addOwnRelay(url: url, key: key, pin: pin, name: name)
    if case .ok = check {
      await refreshRemoteAndSettings()
    }
    return check
  }

  /// Updates an existing self-hosted relay entry by ID on a multi-relay host.
  func updateOwnRelay(
    id: String,
    name: String?? = nil,
    url: String? = nil,
    key: String?? = nil,
    pin: String?? = nil,
    enabled: Bool? = nil
  ) async throws -> OwnRelayCheck {
    guard let client else { return .failed(.other) }
    let check = try await client.updateOwnRelay(
      id: id, name: name, url: url, key: key, pin: pin, enabled: enabled)
    if case .ok = check {
      await refreshRemoteAndSettings()
    }
    return check
  }

  /// Removes a saved self-hosted relay entry by ID on a multi-relay host.
  func removeOwnRelay(id: String) async throws {
    guard let client else { return }
    try await client.removeOwnRelay(id: id)
    await refreshRemoteAndSettings()
  }

  /// Persists the host's updated relay priority order (`"official"`, `"community"`, `"own:<id>"`).
  func reorderRelays(order: [String]) async throws {
    guard let client else { return }
    try await client.reorderRelays(order: order)
    await refreshRemoteAndSettings()
  }

  /// Switches the host's routing mode between `.priority` and `.auto`.
  func setRelayMode(_ mode: RelayRoutingMode) async throws {
    guard let client else { return }
    try await client.setRelayMode(mode)
    await refreshRemoteAndSettings()
  }

  private func refreshRemoteAndSettings() async {
    guard let client else { return }
    if let read = try? await client.hostSettings() { settings = read }
    if let status = try? await client.remoteStatus() { remote = status }
  }

  func setAgentBinary(harnessId: String, path: String) async throws {
    guard let client else { return }
    settings = try await client.setAgentBinary(harnessId: harnessId, path: path)
  }

  func setShellPath(_ path: String) async throws {
    guard let client else { return }
    settings = try await client.setShellPath(path)
  }

  func setAutoPublish(_ enabled: Bool) async throws {
    guard let client else { return }
    sharing = try await client.setAutoPublish(enabled)
  }

  /// Reads the Kettu account's storage and pages again.
  func refreshSharing() async {
    guard let client, details?.sharing == true, let status = try? await client.refreshSharing() else { return }
    sharing = status
  }

  /// The accounts to choose from when the token reaches several; nil once one is connected.
  func connectCloudflare(token: String, accountId: String?) async throws -> [CloudflareAccountChoice]? {
    guard let client else { return nil }
    switch try await client.connectCloudflare(token: token, accountId: accountId) {
    case .connected(let status):
      sharing = status
      return nil
    case .choose(let accounts):
      return accounts
    }
  }

  func removeCloudflare() async throws {
    guard let client else { return }
    sharing = try await client.removeCloudflare()
  }

  func unpublish(_ artifactId: String) async throws {
    guard let client else { return }
    sharing = try await client.unpublish(artifactId)
  }

  // MARK: Pairing a device from here

  /// Opens a code for one device, which voids the one opened before; false while remote access
  /// is off.
  func openPairing() async throws -> Bool {
    guard let client else { return false }
    pairingCode = nil
    pairing = nil
    guard let codeId = try await client.openPairing() else { return false }
    pairingCode = codeId
    pairing = heard[codeId]
    return true
  }

  func answerPairing(add: Bool, name: String) async throws {
    guard let client, let codeId = pairingCode else { return }
    try await client.answerPairing(codeId, add: add, name: name)
  }

  /// Leaving Add device voids its code.
  func closePairing() {
    guard let client, let codeId = pairingCode else { return }
    pairingCode = nil
    pairing = nil
    heard = [:]
    Task { try? await client.closePairing(codeId) }
  }
}
