import KettuKit
import SwiftUI

/// 主机更新页面：
/// 完整展示 Kettu 自身的远程更新生命周期（检查、下载、时机确认、等待空闲、主机系统确认、重启重连、取消与失败重试），
/// 以及各 Harness 程序的更新队列与自动下载开关。
struct UpdatesPage: View {
  let host: HostModel
  @Environment(AppModel.self) private var app
  @State private var confirm: Confirmation?
  @State private var failure: String?
  @State private var busy = false
  @State private var checking = false
  @State private var log: String?
  @State private var showFleetUpdates = false

  private var admin: HostAdminModel { host.admin }
  private var queue: HarnessUpdates { HarnessUpdates.of(host) }
  private var currentDeviceId: String? { app.deviceId }
  private var actionBusy: Bool { busy || admin.pendingUpdateAction != nil }
  private var deviceModel: String { UIDevice.current.model }

  var body: some View {
    let fleetSummary = app.fleetUpdates.summary(for: app.hosts)
    Form {
      if fleetSummary.primaryHosts.count > 1 || fleetSummary.overallPhase != .idle {
        Section {
          FleetUpdateBanner(
            summary: fleetSummary,
            onOpen: { showFleetUpdates = true },
            onUpdateAll: {
              showFleetUpdates = true
              Task { await app.fleetUpdates.startUpdateAll(hosts: app.hosts) }
            })
        }
      }
      if admin.details?.updates == false {
        Section {
          VStack(alignment: .leading, spacing: 2) {
            Text("\(host.displayName) is updated from its terminal").fontWeight(.medium)
            Text(
              "Run \(Text(verbatim: "kettu update").font(Typography.code)) on \(host.displayName); the daemon restarts by itself."
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
          }
          .padding(.vertical, 2)
        } header: {
          ComputerHeader(info: host.info, name: host.displayName)
        }
      } else if admin.isRestartingForUpdate {
        Section {
          restartingCard.padding(.vertical, 4)
        } footer: {
          FormFootnoteMark {
            Text(
              "The connection drops briefly while \(host.displayName) installs the update. This \(deviceModel) reconnects automatically."
            )
          }
        }
      } else if let status = admin.updates {
        Section {
          if let completed = admin.completedUpdate {
            completedBanner(completed)
          }
          kettu(status).padding(.vertical, 4)
          if showsLocalRunningHint(for: status) {
            Label {
              VStack(alignment: .leading, spacing: 1) {
                running == 1 ? Text("1 turn is running") : Text("\(running) turns are running")
                Text("It resumes after the restart; the session keeps its place.")
                  .font(Typography.facts).foregroundStyle(Palette.ink3)
              }
            } icon: {
              Image(icon: .alert).foregroundStyle(Palette.attDot)
            }
          }
        } footer: {
          FormFootnoteMark {
            kettuFooter(status)
          }
        }
      } else {
        Section {
          LoadingRow(host: host)
        } header: {
          ComputerHeader(info: host.info, name: host.displayName)
        }
      }
      programs
      Section {
        LabeledContent {
          if let checked = checkedAt {
            Text(
              "Checked \(Date(timeIntervalSince1970: checked / 1000).formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))"
            )
          }
        } label: {
          if checking {
            HStack(spacing: 8) {
              ProgressView().controlSize(.small)
              Text("Checking for updates…")
            }
          } else {
            Button("Check for updates", action: check)
              .disabled(!host.state.isConnected || admin.isRestartingForUpdate || actionBusy)
          }
        }
      }
      if let settings = admin.settings, admin.details?.updates != false {
        Section {
          Toggle(
            "Download updates automatically",
            isOn: Binding(
              get: { ["download", "restart"].contains(settings.updates.automatic) },
              set: { on in
                run { try await admin.update(HostSettingsPatch().automaticUpdates(on ? "download" : "notify")) }
              })
          )
          .disabled(!host.state.isConnected || admin.isRestartingForUpdate)
        }
      }
    }
    .formPage(Text("Updates"), computer: host)
    .safeAreaInset(edge: .bottom) {
      let offered = programRows.rows.filter { if case .offered = $0.state { true } else { false } }
      if offered.count > 1 {
        Button {
          askUpdateAll(offered)
        } label: {
          Text("Update all").frame(maxWidth: .infinity)
        }
        .buttonStyle(.primary(.large, fill: true))
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .disabled(actionBusy || !host.state.isConnected)
      }
    }
    .ignoresSafeArea(.keyboard, edges: .bottom)
    .navigationDestination(item: $log) { agentId in
      HarnessLogPage(host: host, harnessId: agentId)
    }
    .sheet(isPresented: $showFleetUpdates) {
      FleetUpdateSheet()
    }
    .confirmation($confirm)
    .failureAlert($failure)
  }

  private var running: Int { host.visibleSessions.count { $0.status.isRunning } }

  /// 仅在普通就绪态（未进入主机侧确认/等待/系统确认/重启流）时显示轻量的本机运行会话提示。
  private func showsLocalRunningHint(for status: HostUpdateStatus) -> Bool {
    guard running > 0, case .ready = status.state else { return false }
    switch status.effectivePhase {
    case .ready, .cancelled, .failed: return true
    default: return false
    }
  }

  /// When Kettu or a harness last looked for a newer version, in ms.
  private var checkedAt: Double? {
    var times = host.harnessStatuses.compactMap(\.updateCheckedAt)
    if case .idle(let at?) = admin.updates?.state { times.append(at) }
    return times.max()
  }

  // MARK: Kettu 更新生命周期

  /// 重启并安装更新时的跨断连展示卡片，避免主机退出安装时误示离线报错。
  private var restartingCard: some View {
    TimelineView(.periodic(from: .now, by: 5)) { context in
      let session = admin.updateRestartSession
      let target = session?.targetVersion ?? admin.updates?.targetVersion
      let timedOut = admin.updateTracker.isRestartTimedOut(now: context.date)
      let disconnected = !host.state.isConnected || session?.sawDisconnect == true

      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 12) {
          head(
            target.map { Text("Updating to Kettu \($0)…") } ?? Text("Restarting Tutti…"),
            disconnected
              ? Text("\(host.displayName) is restarting to install the update. Reconnecting automatically…")
              : Text("Stopping services and starting the installer on \(host.displayName)…"))
          Spacer(minLength: 8)
          if !timedOut { ProgressView().controlSize(.small) }
        }
        if timedOut {
          Banner(tone: .warn, icon: .alert) {
            VStack(alignment: .leading, spacing: 8) {
              Text(
                "Restarting is taking longer than usual. Check \(host.displayName) in case a system prompt or installer window is waiting."
              )
              HStack(spacing: 8) {
                Button("Reconnect") { host.retry() }.buttonStyle(.secondary(.small))
              }
            }
          }
        }
      }
    }
  }

  /// 重启重连后确认版本号升级的一次性完成提示横幅。
  private func completedBanner(_ completed: HostUpdateTracker.CompletedUpdate) -> some View {
    Banner(tone: .ok, icon: .checkCircle) {
      HStack(spacing: 8) {
        VStack(alignment: .leading, spacing: 2) {
          Text("Updated to Kettu \(completed.toVersion)").fontWeight(.medium)
          Text("Upgraded from \(completed.fromVersion) on \(host.displayName).")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink2)
        }
        Spacer(minLength: 4)
        Button {
          admin.dismissCompletedUpdate()
        } label: {
          Image(icon: .close).font(Typography.icon(14)).foregroundStyle(Palette.ink3)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Dismiss")
      }
    }
    .padding(.vertical, 2)
  }

  @ViewBuilder private func kettu(_ status: HostUpdateStatus) -> some View {
    switch status.effectivePhase {
    case .accepted:
      acceptedView(status)
    case .awaitingConfirmation:
      if let confirmation = status.confirmation {
        confirmationView(status, confirmation: confirmation)
      } else {
        acceptedView(status)
      }
    case .waitingForIdle:
      waitingForIdleView(status)
    case .awaitingHostConfirmation:
      hostConfirmationView(status)
    case .restarting:
      restartingCard
    case .cancelled, .failed:
      VStack(alignment: .leading, spacing: 12) {
        if let outcome = status.outcome {
          outcomeBanner(outcome, status: status)
        }
        kettuBaseState(status)
      }
    default:
      kettuBaseState(status)
    }
  }

  /// 主机已受理更新或重启请求、尚未切换到下载/确认/重启前的瞬时过渡状态。
  private func acceptedView(_ status: HostUpdateStatus) -> some View {
    HStack(spacing: 12) {
      head(
        status.targetVersion.map { Text("Preparing Kettu \($0)…") } ?? Text("Preparing update…"),
        Text("\(host.displayName) accepted the request and is getting ready."))
      Spacer(minLength: 8)
      ProgressView().controlSize(.small)
    }
  }

  /// 等待用户决策更新时机：清晰展示运行中的会话、终端与未保存文件，并按主机允许的选项展示按钮。
  private func confirmationView(_ status: HostUpdateStatus, confirmation: HostUpdateStatus.ConfirmationRequest)
    -> some View
  {
    let version = confirmation.version ?? status.targetVersion
    let canAnswer = confirmation.canAnswer(deviceId: currentDeviceId)
    let busySummary = confirmation.busy
    let hasUnsaved = busySummary.unsavedFiles > 0
    let pending = admin.pendingUpdateAction

    return VStack(alignment: .leading, spacing: 12) {
      head(
        version.map { Text("Update to Kettu \($0)?") } ?? Text("Restart \(host.displayName) to update?"),
        Text(verbatim: busySummaryLine(busySummary)))
      Banner(tone: hasUnsaved ? .bad : .warn, icon: .alert) {
        confirmationExplanation(busy: busySummary, allowsWhenIdle: confirmation.allowsWhenIdle)
      }
      if canAnswer {
        VStack(alignment: .leading, spacing: 8) {
          if confirmation.allowsWhenIdle {
            confirmButton(
              action: .whenIdle, requestId: confirmation.requestId, pending: pending,
              title: Text("Wait until idle"),
              pendingTitle: Text("Scheduling restart…")
            )
            .buttonStyle(.primary(fill: true))
          }
          HStack(spacing: 8) {
            if confirmation.allowsNow {
              let nowButton = confirmButton(
                action: .now, requestId: confirmation.requestId, pending: pending,
                title: Text(hasUnsaved ? "Restart without saving" : "Restart now"),
                pendingTitle: Text("Restarting…")
              )
              if hasUnsaved {
                nowButton.buttonStyle(.danger(fill: true))
              } else if !confirmation.allowsWhenIdle {
                nowButton.buttonStyle(.primary(fill: true))
              } else {
                nowButton.buttonStyle(.secondary(fill: true))
              }
            }
            if confirmation.allowsCancel {
              confirmButton(
                action: .cancel, requestId: confirmation.requestId, pending: pending,
                title: Text("Cancel"),
                pendingTitle: Text("Cancelling…")
              )
              .buttonStyle(.secondary(fill: true))
            }
          }
        }
      } else {
        Banner(tone: .neutral, icon: .info) {
          otherInitiatorConfirmationNote(confirmation.initiator)
        }
      }
    }
  }

  /// 单个时机确认动作按钮，点击瞬间立即切换加载态并禁用重复操作。
  private func confirmButton(
    action: UpdateConfirmationAction, requestId: String, pending: HostUpdateTracker.PendingAction?,
    title: Text, pendingTitle: Text
  ) -> some View {
    let isCurrent = pending == .confirming(action)
    return Button {
      confirmUpdate(requestId: requestId, action: action)
    } label: {
      HStack(spacing: 6) {
        if isCurrent { ProgressView().controlSize(.small) }
        (isCurrent ? pendingTitle : title).fontWeight(.semibold)
      }
      .frame(maxWidth: .infinity)
    }
    .disabled(actionBusy || !host.state.isConnected)
  }

  /// 组合展示阻碍立即重启的运行中会话、终端与未保存文件计数。
  private func busySummaryLine(_ busy: HostUpdateStatus.BusySummary) -> String {
    var parts: [String] = []
    if busy.sessions > 0 {
      parts.append(Inflected.text("^[\(busy.sessions) running session](inflect: true)"))
    }
    if busy.terminals > 0 {
      parts.append(Inflected.text("^[\(busy.terminals) running terminal](inflect: true)"))
    }
    if busy.unsavedFiles > 0 {
      parts.append(Inflected.text("^[\(busy.unsavedFiles) unsaved file](inflect: true)"))
    }
    if parts.isEmpty {
      return String(localized: "Work is still running on \(host.displayName)")
    }
    return parts.joined(separator: " · ")
  }

  @ViewBuilder private func confirmationExplanation(
    busy: HostUpdateStatus.BusySummary, allowsWhenIdle: Bool
  ) -> some View {
    if busy.unsavedFiles > 0 {
      Text(
        "Unsaved changes on \(host.displayName) will be lost if you restart now. Save them on the computer first, or cancel."
      )
    } else if allowsWhenIdle {
      if busy.sessions > busy.waitableSessions {
        Text(
          "Wait until idle restarts automatically once active turns and terminals finish. Background tasks still stop when Tutti restarts."
        )
      } else {
        Text(
          "Wait until idle restarts automatically once running work finishes. Restarting now interrupts running tasks and resumes sessions afterwards."
        )
      }
    } else {
      Text(
        "Restarting now interrupts running work on \(host.displayName). Background tasks cannot be waited on automatically."
      )
    }
  }

  @ViewBuilder private func otherInitiatorConfirmationNote(_ initiator: HostUpdateStatus.Initiator) -> some View {
    if initiator.kind == .local {
      Text("Waiting for someone on \(host.displayName) to choose when to restart.")
    } else if let name = initiator.deviceName, !name.isEmpty {
      Text("Waiting for confirmation on \(name) or \(host.displayName).")
    } else {
      Text("Waiting for confirmation on the device that started this update.")
    }
  }

  /// 主机正在等待任务空闲后自动重启的展示卡片，允许随时改为立即重启或取消等待。
  private func waitingForIdleView(_ status: HostUpdateStatus) -> some View {
    let wait = status.restartWhenIdle
    let version = status.targetVersion
    let canCancel = status.canCancel(deviceId: currentDeviceId)
    let isRestarting = admin.pendingUpdateAction == .restarting
    let isCancelling = admin.pendingUpdateAction == .cancelling

    return VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 12) {
        head(
          version.map { Text("Waiting to update to Kettu \($0)") } ?? Text("Waiting to restart"),
          waitingDetailText(wait))
        Spacer(minLength: 8)
        ProgressView().controlSize(.small)
      }
      HStack(spacing: 8) {
        Button {
          restart()
        } label: {
          HStack(spacing: 6) {
            if isRestarting { ProgressView().controlSize(.small) }
            Text(isRestarting ? "Restarting…" : "Restart now")
          }
        }
        .buttonStyle(.secondary)
        .disabled(actionBusy || !host.state.isConnected)
        if canCancel {
          DangerCapsuleButton(title: isCancelling ? "Cancelling…" : "Cancel") {
            cancelUpdate()
          }
          .disabled(actionBusy || !host.state.isConnected)
        }
      }
    }
  }

  private func waitingDetailText(_ wait: HostUpdateStatus.RestartWhenIdle?) -> Text {
    guard let wait else { return Text("Restarts automatically once running work finishes.") }
    if wait.sessions > 0 && wait.terminals > 0 {
      return Text(
        "Restarts after ^[\(wait.sessions) session](inflect: true) and ^[\(wait.terminals) terminal](inflect: true) finish."
      )
    }
    if wait.sessions > 0 {
      return Text("Restarts automatically after ^[\(wait.sessions) session](inflect: true) finish.")
    }
    if wait.terminals > 0 {
      return Text("Restarts automatically after ^[\(wait.terminals) terminal](inflect: true) finish.")
    }
    return Text("Running work finished. Restarting soon…")
  }

  /// 等待主机端系统确认弹窗（Windows UAC / SmartScreen 或 macOS 移入应用程序文件夹授权）。
  private func hostConfirmationView(_ status: HostUpdateStatus) -> some View {
    let hostConfirm = status.hostConfirmation
    let version = hostConfirm?.version ?? status.targetVersion
    let confirmFamily = hostConfirm.flatMap { DevicePlatform.family($0.platform) }
    let isWindows = hostConfirm?.kind == .windowsSystem || confirmFamily == .windows
    let isMacOS = hostConfirm?.kind == .macosAuthorization || confirmFamily == .apple

    return VStack(alignment: .leading, spacing: 12) {
      head(
        Text("Confirm on \(host.displayName)"),
        version.map { Text("Kettu \($0) needs system confirmation on the computer") }
          ?? Text("Installer needs system confirmation on the computer"))
      Banner(tone: .fox, icon: .shield) {
        if isWindows {
          Text(
            "Windows is waiting for a security or administrator prompt (UAC / SmartScreen). Approve it on \(host.displayName) to install the update and restart."
          )
        } else if isMacOS {
          Text(
            "macOS is asking for administrator authorization to move Kettu into Applications. Approve it on \(host.displayName) to continue."
          )
        } else {
          Text(
            "The installer is waiting for a system confirmation prompt on \(host.displayName). Approve it on the computer to continue."
          )
        }
      }
      HStack(spacing: 8) {
        ProgressView().controlSize(.small)
        Text("Waiting for approval on \(host.displayName)…")
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
      }
    }
  }

  /// 取消或失败结果提示横幅，明确展示原因并由下方基础状态卡片提供重试入口。
  private func outcomeBanner(_ outcome: HostUpdateStatus.Outcome, status: HostUpdateStatus) -> some View {
    let isFailure = outcome.kind == .failed
    let detail = outcome.message.flatMap { $0.isEmpty ? nil : $0 }
    return Banner(tone: isFailure ? .bad : .neutral, icon: isFailure ? .alertCircle : .info) {
      VStack(alignment: .leading, spacing: 2) {
        outcomeHeadline(outcome).fontWeight(.medium)
        if case .error = status.state {
          // 底层已为 `.error` 卡片时会完整展示错误信息，此处避免重复两遍。
        } else if let detail {
          Text(verbatim: detail).font(Typography.facts).foregroundStyle(Palette.ink2)
        }
      }
    }
  }

  private func outcomeHeadline(_ outcome: HostUpdateStatus.Outcome) -> Text {
    switch outcome.code {
    case .userCancelled:
      return outcome.by == .local
        ? Text("Update was cancelled on \(host.displayName).")
        : Text("Update was cancelled.")
    case .initiatorDisconnected:
      return Text("Update was cancelled because the requesting device disconnected.")
    case .permissionRevoked:
      return Text("Update was cancelled because this device no longer has update permission.")
    case .hostConfirmationCancelled:
      return Text("System confirmation on \(host.displayName) was cancelled.")
    case .hostConfirmationFailed:
      return Text("System confirmation on \(host.displayName) failed.")
    case .downloadFailed:
      return Text("Couldn't download the update.")
    case .checkFailed:
      return Text("Couldn't check for updates.")
    case .moveFailed:
      return Text("Couldn't move Tutti to Applications.")
    case .installFailed:
      return Text("Couldn't install the update.")
    case .restartFailed:
      return Text("Couldn't restart to install the update.")
    case .unsupported:
      return Text("Remote updates aren't supported on \(host.displayName).")
    case .unknown:
      return outcome.kind == .failed ? Text("Update failed.") : Text("Update was cancelled.")
    }
  }

  /// 基础状态渲染：涵盖可更新、已就绪、下载中、移动中、检查中、最新、错误及关闭状态。
  @ViewBuilder private func kettuBaseState(_ status: HostUpdateStatus) -> some View {
    switch status.state {
    case .available(let version, let mode, _):
      let isStarting = admin.pendingUpdateAction == .downloading
      VStack(alignment: .leading, spacing: 12) {
        head(
          Text("Kettu \(version) is out"),
          mode == "install"
            ? (status.readOnly
              ? Text("\(host.displayName) has \(status.current). Moves to Applications, then updates.")
              : Text("\(host.displayName) has \(status.current). Downloads, then restarts."))
            : Text("Download it on \(host.displayName) from the release page."))
        actions(status, version: version) {
          if mode == "install" {
            primary(
              isStarting ? Text("Starting…") : Text("Update"),
              loading: isStarting
            ) {
              run { try await admin.downloadUpdate() }
            }
          }
        }
      }
    case .ready(let version, let notes):
      let isStartingRestart = admin.pendingUpdateAction == .restarting
      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 12) {
          head(Text("Kettu \(version) is ready"), Text("Your sessions come back"))
          Spacer(minLength: 8)
          Button(action: triggerRestart) {
            HStack(spacing: 6) {
              if isStartingRestart { ProgressView().controlSize(.small) }
              Text(isStartingRestart ? "Restarting…" : "Restart")
            }
          }
          .buttonStyle(.secondary)
          .disabled(actionBusy || !host.state.isConnected)
        }
        if let items = notes[noteLanguage] ?? notes["en"], !items.isEmpty {
          VStack(alignment: .leading, spacing: 3) {
            ForEach(items, id: \.self) { item in
              HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(verbatim: "•")
                Text(item)
              }
            }
          }
          .font(.subheadline)
          .foregroundStyle(.secondary)
        }
        if status.dismissed != version {
          Button("Not now") { run { try await admin.dismissUpdate() } }
            .buttonStyle(.ghost(.small))
            .disabled(actionBusy || !host.state.isConnected)
        }
      }
    case .downloading(let version, let percent):
      let isCancelling = admin.pendingUpdateAction == .cancelling
      VStack(alignment: .leading, spacing: 10) {
        let shown = Int((status.downloadPercent ?? min(max(percent, 0), 100)).rounded())
        head(
          Text("Downloading Kettu \(version)"),
          status.manual
            ? Text("\(shown)% · then \(host.displayName) restarts it")
            : Text(Double(shown) / 100, format: .percent))
        ProgressView(value: Double(shown), total: 100)
        DangerCapsuleButton(title: isCancelling ? "Cancelling…" : "Cancel update") { cancelUpdate() }
          .disabled(actionBusy || !host.state.isConnected)
      }
    case .moving(let version):
      HStack(spacing: 12) {
        head(Text("Getting Kettu \(version)…"), Text("On \(host.displayName) · now \(status.current)"))
        Spacer(minLength: 0)
        ProgressView().controlSize(.small)
      }
    case .checking:
      HStack(spacing: 12) {
        head(Text("Checking for updates…"), Text("On \(host.displayName) · now \(status.current)"))
        Spacer(minLength: 0)
        ProgressView().controlSize(.small)
      }
    case .idle(let checkedAt):
      head(
        Text("Kettu \(status.current) is up to date"),
        status.updatedFrom.map { Text("Updated from \($0)") }
          ?? checkedAt.map {
            Text("Checked \(Date(timeIntervalSince1970: $0 / 1000).formatted(.relative(presentation: .named)))")
          } ?? Text("Not checked yet"))
    case .error(let message):
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 12) {
          Image(icon: .alert).font(Typography.icon(26)).foregroundStyle(Palette.dangerStrong)
          VStack(alignment: .leading, spacing: 2) {
            Text(
              status.moveFailed
                ? "Couldn't move Tutti to Applications"
                : status.githubUnreachable ? "Couldn't reach GitHub" : "Couldn't update Tutti"
            )
            .fontWeight(.medium)
            if !message.isEmpty {
              Text(verbatim: message).font(Typography.facts).foregroundStyle(Palette.ink3)
            }
          }
        }
        Button("Try again", action: check)
          .buttonStyle(.secondary(.small))
          .disabled(checking || actionBusy || !host.state.isConnected)
      }
    case .off(let reason):
      head(
        Text("Kettu \(status.current)"),
        reason == "development"
          ? Text("Development builds aren't updated from Settings")
          : Text("This build of Tutti isn't updated from Settings"))
    }
  }

  /// The fox, then what this is and what happens.
  private func head(_ title: Text, _ note: Text) -> some View {
    HStack(spacing: 12) {
      FoxMark(size: 38, relativeTo: .body)
      VStack(alignment: .leading, spacing: 2) {
        title.font(Typography.scaled(16, .semibold, relativeTo: .callout))
        note.font(Typography.facts).foregroundStyle(Palette.ink3)
      }
    }
  }

  /// The row's own action first, then Not now until it was put off, and What's new at the end.
  private func actions(_ status: HostUpdateStatus, version: String, @ViewBuilder primary: () -> some View)
    -> some View
  {
    HStack(spacing: 8) {
      primary()
      if status.dismissed != version {
        Button {
          run { try await admin.dismissUpdate() }
        } label: {
          Text("Not now").padding(.horizontal, 6)
        }
        .buttonStyle(.secondary)
        .disabled(actionBusy || !host.state.isConnected)
      }
      Spacer(minLength: 0)
      if let notes = URL(string: "https://github.com/KettuAI/Kettu/releases/tag/v\(version)") {
        Link(destination: notes) {
          Text("What’s new").font(.subheadline)
        }
      }
    }
  }

  private func primary(_ title: Text, loading: Bool = false, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 6) {
        if loading { ProgressView().controlSize(.small) }
        title.fontWeight(.semibold)
      }
      .padding(.horizontal, 6)
    }
    .buttonStyle(.primary)
    .disabled(actionBusy || !host.state.isConnected)
  }

  @ViewBuilder private func kettuFooter(_ status: HostUpdateStatus) -> some View {
    switch status.effectivePhase {
    case .awaitingConfirmation:
      Text("You can also respond on \(host.displayName); both devices stay in sync.")
    case .waitingForIdle:
      Text("Cancelling keeps the downloaded update ready on \(host.displayName) for later.")
    case .awaitingHostConfirmation:
      Text("If you cancel the prompt on \(host.displayName), Kettu stays on \(status.current) and you can try again.")
    case .restarting:
      Text(
        "The connection drops briefly while \(host.displayName) installs the update. This \(deviceModel) reconnects automatically."
      )
    default:
      switch status.state {
      case .available(let version, "install", _) where status.dismissed != version:
        Text(
          "Not now hides the mark on \(host.displayName) until a newer version is out. Sessions come back after the restart."
        )
      case .ready(let version, _):
        Text(
          "\(host.displayName) runs \(status.current). Kettu restarts only when you tap Restart. [What’s new](https://github.com/KettuAI/Kettu/releases/tag/v\(version))"
        )
      case .downloading:
        Text("Cancel stops the download on \(host.displayName); the current version stays.")
      default:
        EmptyView()
      }
    }
  }

  private var noteLanguage: String {
    ShownLanguage.locale.language.languageCode?.identifier == "zh" ? "zh-CN" : "en"
  }

  /// 新版主机直接走主机端完整检查与确认流程；旧版主机保留本地会话确认提示。
  private func triggerRestart() {
    if admin.supportsRemoteUpdateFlow {
      restart()
    } else {
      askRestart()
    }
  }

  private func askRestart() {
    let running = host.visibleSessions.filter { $0.status.isRunning }
    guard !running.isEmpty else { return restart() }
    let titles = running.prefix(3).map { $0.title ?? String(localized: "New session") }.formatted(.list(type: .and))
    confirm = Confirmation(
      title: String(localized: "Restart \(host.displayName)'s Kettu?"),
      message: Inflected.text(
        "^[\(running.count) session](inflect: true) running will resume: \(titles). This \(deviceModel) reconnects by itself."
      ),
      action: String(localized: "Restart"), destructive: false, run: restart)
  }

  private func restart() {
    run { try await admin.restartToUpdate() }
  }

  private func confirmUpdate(requestId: String, action: UpdateConfirmationAction) {
    run { try await admin.confirmUpdate(requestId: requestId, action: action) }
  }

  private func cancelUpdate() {
    run { try await admin.cancelUpdate() }
  }

  // MARK: Agent programs

  /// One harness's update, in the state the desktop's list draws it.
  private enum ProgramState {
    case running
    case failed(String)
    case waiting(Int)
    case skipped
    case offered
  }

  private struct ProgramRow: Identifiable {
    let status: AgentStatus
    let offer: HarnessOffer?
    let state: ProgramState
    var id: String { status.id }
  }

  /// The harnesses' updates: the one under way first, then the others by how much the computer
  /// uses their harness; those queued behind it fold into one row.
  private var programRows: (rows: [ProgramRow], queued: [ProgramRow]) {
    let used = Dictionary(grouping: host.summaries.values, by: { AgentMark.harness($0.agentId) }).mapValues(\.count)
    let defaults = host.harnessStatuses.filter { $0.uninstalled != true }
      .enumerated()
      .sorted { a, b in
        let (x, y) = (used[a.element.harnessKey] ?? 0, used[b.element.harnessKey] ?? 0)
        return x != y ? x > y : a.offset < b.offset
      }
      .map(\.element)
    var rows: [ProgramRow] = []
    var queued: [ProgramRow] = []
    for status in defaults {
      let offer = HarnessOffer(status)
      let task = status.task?.kind == "update" ? status.task : nil
      if task?.state == "running" {
        rows.insert(ProgramRow(status: status, offer: offer, state: .running), at: 0)
      } else if let task, task.state == "failed" {
        rows.append(ProgramRow(status: status, offer: offer, state: .failed(task.error ?? task.command)))
      } else if status.task == nil, let error = queue.errors[status.id] {
        rows.append(ProgramRow(status: status, offer: offer, state: .failed(error)))
      } else if offer == nil {
        continue
      } else if queue.queued.contains(status.id) {
        queued.append(ProgramRow(status: status, offer: offer, state: .offered))
      } else if queue.waiting.contains(status.id) {
        rows.append(ProgramRow(status: status, offer: offer, state: .waiting(queue.running(status.id).count)))
      } else if status.updateSkipped == true {
        rows.append(ProgramRow(status: status, offer: offer, state: .skipped))
      } else {
        rows.append(ProgramRow(status: status, offer: offer, state: .offered))
      }
    }
    return (rows, queued)
  }

  @ViewBuilder private var programs: some View {
    let listed = programRows
    let rows = listed.rows
    let queued = listed.queued
    Section {
      if rows.isEmpty && queued.isEmpty {
        Text("Every harness is up to date.").font(Typography.facts).foregroundStyle(Palette.ink3)
      }
      ForEach(rows) { row in
        programRow(row)
          .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if canSkip(row) {
              Button {
                run { try await queue.skip(row.status.id) }
              } label: {
                Label("Skip", image: .skip)
              }
              .tint(Palette.iconInk)
            }
          }
      }
      if !queued.isEmpty {
        let names = queued.map { [$0.offer?.name, $0.offer?.to].compactMap { $0 }.joined(separator: " ") }
          .formatted(.list(type: .and))
        let after = rows.first { if case .running = $0.state { true } else { false } }
        VStack(alignment: .leading, spacing: 1) {
          Text("Then \(queued.count) more")
          Text(
            verbatim: after.map { String(localized: "\(names), after \($0.offer?.name ?? $0.status.name)") } ?? names
          )
          .font(Typography.facts).foregroundStyle(Palette.ink3)
        }
      }
    } header: {
      Text("Harness updates")
    } footer: {
      FormFootnoteMark {
        Text("Harness updates never restart Tutti. Swipe one to skip its version.")
      }
    }
  }

  private func canSkip(_ row: ProgramRow) -> Bool {
    switch row.state {
    case .offered, .waiting, .failed: row.offer != nil
    case .running, .skipped: false
    }
  }

  private func programRow(_ row: ProgramRow) -> some View {
    let name = row.offer?.name ?? row.status.harnessName ?? row.status.name
    let skipped = if case .skipped = row.state { true } else { false }
    return HStack(spacing: 12) {
      AgentMark(row.status.id, size: 22).opacity(skipped ? 0.45 : 1)
      VStack(alignment: .leading, spacing: 1) {
        title(row, name: name)
          .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
          .foregroundStyle(skipped ? Palette.ink3 : Palette.ink)
          .lineLimit(1)
        note(row).font(Typography.facts).monospacedDigit()
      }
      Spacer(minLength: 4)
      switch row.state {
      case .running:
        ProgressView().controlSize(.small)
        DangerCapsuleButton(title: "Stop") { run { try await queue.stop(row.status.id) } }
      case .failed:
        HStack(spacing: 6) {
          Button("Retry") { retry(row) }.rowCapsule()
          Button("View log") { log = row.status.id }.rowCapsule()
        }
      case .waiting(let count):
        Button("Now") { askNow(row, count: count) }.rowCapsule()
      case .skipped:
        Button("Undo") { run { try await host.client.unskipAgentUpdate(row.status.id) } }.rowCapsule()
      case .offered:
        Button("Update") { askUpdate(row) }.rowCapsule()
      }
    }
    // `.urow`: 11 points of padding and the kit's line heights, 21 and 18.
    .padding(.vertical, 4)
  }

  /// "Codex", "Claude Code 2.1.330 is waiting", "Pi update failed".
  private func title(_ row: ProgramRow, name: String) -> Text {
    switch row.state {
    case .waiting: Text("\(name) \(row.offer?.to ?? "") is waiting")
    case .failed: Text("\(name) update failed")
    default: Text(verbatim: name)
    }
  }

  /// "0.169.0 → 0.170.0", or what the update is doing.
  private func note(_ row: ProgramRow) -> Text {
    let versions = row.offer.map { offer in
      [offer.from.map { (offer.package.map { "\($0) " } ?? "") + $0 }, offer.to].compactMap { $0 }.joined(
        separator: " → ")
    }
    switch row.state {
    case .running:
      return Text(verbatim: [String(localized: "Updating…"), versions].compactMap { $0 }.joined(separator: " · "))
        .foregroundStyle(Palette.ink3)
    case .failed(let error):
      return Text(verbatim: [row.offer?.to, error].compactMap { $0 }.joined(separator: " · ")).foregroundStyle(
        Palette.danger)
    case .waiting(let count):
      return count == 1
        ? Text("After its running session ends").foregroundStyle(Palette.ink3)
        : Text("After its \(count) running sessions end").foregroundStyle(Palette.ink3)
    case .skipped:
      return Text(
        verbatim: [String(localized: "Skipped this version"), row.offer?.to].compactMap { $0 }.joined(separator: " · ")
      )
      .foregroundStyle(Palette.ink3)
    case .offered:
      return Text(verbatim: versions ?? "").foregroundStyle(Palette.ink3)
    }
  }

  /// Update shows the command first; the update then waits for the harness's running sessions.
  private func askUpdate(_ row: ProgramRow) {
    guard let offer = row.offer else { return }
    confirm = HarnessText.updateConfirmation(row.status, version: offer.to, command: offer.command, host: host) {
      queue.request([row.status.id])
    }
  }

  /// Every offered update, one after another; each still waits for its harness's running sessions.
  private func askUpdateAll(_ rows: [ProgramRow]) {
    let names = rows.compactMap { $0.offer.map { "\($0.name) \($0.to)" } }.formatted(.list(type: .and))
    confirm = Confirmation(
      title: String(localized: "Update \(rows.count) harnesses?"),
      message: String(
        localized:
          "\(host.displayName) updates \(names), one after another. Each waits for its running sessions to end."),
      action: String(localized: "Update all"), destructive: false
    ) {
      queue.request(rows.map(\.status.id))
    }
  }

  private func askNow(_ row: ProgramRow, count: Int) {
    let name = row.offer?.name ?? row.status.name
    confirm = Confirmation(
      title: Inflected.text("Stop \(name)’s ^[\(count) running session](inflect: true)?"),
      message: String(
        localized: "Kettu stops the turn, then updates \(name). The session stays, so you can continue it afterwards."),
      action: String(localized: "Stop and update")
    ) {
      Task { await queue.updateNow(row.status.id) }
    }
  }

  /// Runs a failed update again the way it ran: an update with a route is the program's own.
  private func retry(_ row: ProgramRow) {
    let program = row.status.task.map { $0.method != nil } ?? (row.offer?.updatesProgram ?? false)
    queue.retry(row.status.id, program: program)
  }

  /// Looks for a newer Kettu and newer harness programs at once.
  private func check() {
    checking = true
    Task {
      defer { checking = false }
      do {
        if admin.details?.updates != false { _ = try await admin.checkForUpdate() }
        _ = try await host.client.checkAgentUpdates()
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  private func run(_ action: @escaping () async throws -> Void) {
    busy = true
    Task {
      defer { busy = false }
      do { try await action() } catch { failure = error.localizedDescription }
    }
  }
}
