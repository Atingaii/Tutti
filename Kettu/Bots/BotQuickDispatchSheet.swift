import KettuKit
import SwiftUI

/// Native quick-dispatch sheet for launching a scoped Bot work session on the Home Host
/// or any authorized paired remote computer directly from a Bot conversation or workbench.
struct BotQuickDispatchSheet: View {
  private enum AgentChoice: Hashable {
    case botDefault
    case custom(agentId: String, model: String?)
  }

  let host: HostModel
  let bot: BotView
  /// Optional callback invoked when a request starts running or queues in concurrency slots.
  var onDispatched: ((BotRequest) -> Void)? = nil

  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss

  @State private var selectedHostKey: String = "__self__"
  @State private var selectedProjectPath: String = ""
  @State private var taskTitle: String = ""
  @State private var taskPrompt: String = ""
  @State private var agentChoice: AgentChoice = .botDefault
  @State private var useWorktree: Bool = false

  @State private var refreshingTargets = false
  @State private var projectsSheetOpen = false
  @State private var editorSheetOpen = false
  @State private var submitting = false
  @State private var retrying = false
  @State private var errorMessage: String?
  @State private var failedRequest: BotRequest?
  @State private var queuedOfflineRequest: BotRequest?

  private var liveBot: BotView { host.bot(bot.id) ?? bot }

  private var capInfo: BotPermissionCapInfo { BotPermissionCapInfo(bot: liveBot) }

  private var allTargets: [BotHostTarget] {
    BotDisplay.allDiscoveredTargets(for: host, app: app)
  }

  private var authorizedTargets: [BotHostTarget] {
    BotTargetAuthorization.authorizedTargets(for: liveBot, from: allTargets, homeHostId: host.id)
  }

  private var unassignedRemoteHosts: [BotHostTarget] {
    BotTargetAuthorization.unassignedRemoteHosts(for: liveBot, from: allTargets, homeHostId: host.id)
  }

  private var authorizedRemoteHosts: [BotHostTarget] {
    authorizedTargets.filter { !$0.isSelf }
  }

  private var selectedHost: BotHostTarget? {
    authorizedTargets.first { $0.id == selectedHostKey } ?? authorizedTargets.first
  }

  private var availableProjects: [BotHostProject] {
    selectedHost?.projects ?? []
  }

  private var selectedProject: BotHostProject? {
    availableProjects.first { $0.path == selectedProjectPath } ?? availableProjects.first
  }

  private var hasAnyAuthorizedProject: Bool {
    authorizedTargets.contains { !$0.projects.isEmpty }
  }

  private var targetIsOffline: Bool {
    guard let selectedHost else { return false }
    return !selectedHost.isSelf && !selectedHost.online
  }

  private var trimmedPrompt: String {
    taskPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var effectiveTitle: String {
    BotTargetAuthorization.derivedTaskTitle(title: taskTitle, prompt: taskPrompt)
  }

  private var canSubmit: Bool {
    host.state.isConnected
      && capInfo.canDispatch
      && selectedHost != nil
      && selectedProject != nil
      && !trimmedPrompt.isEmpty
      && !effectiveTitle.isEmpty
      && !submitting
      && !retrying
  }

  private var targetAgents: [BotHostAgent] {
    guard let selectedHost else { return [] }
    if !selectedHost.agents.isEmpty {
      let ready = selectedHost.agents.filter(\.ready)
      return ready.isEmpty ? selectedHost.agents : ready
    }
    if selectedHost.isSelf {
      return host.agents.menuAgents.map { BotHostAgent(id: $0.id, name: $0.name, ready: true, mcp: true) }
    }
    if let peerId = selectedHost.hostId, let peer = app.host(peerId) {
      return peer.agents.menuAgents.map { BotHostAgent(id: $0.id, name: $0.name, ready: true, mcp: true) }
    }
    return []
  }

  private var resolvedHostForModelChoices: HostModel? {
    guard let selectedHost else { return nil }
    if selectedHost.isSelf { return host }
    if let peerId = selectedHost.hostId { return app.host(peerId) }
    return nil
  }

  private var agentSelectionLabel: String {
    switch agentChoice {
    case .botDefault:
      let agentName = host.agentName(liveBot.agentId)
      if let model = liveBot.model, !model.isEmpty {
        let modelLabel = resolvedModelName(agentId: liveBot.agentId, model: model, on: host)
        return String(localized: "Bot default (\(modelLabel))")
      }
      return String(localized: "Bot default (\(agentName))")
    case .custom(let agentId, let model):
      let agentName =
        targetAgents.first(where: { $0.id == agentId })?.name
        ?? resolvedHostForModelChoices?.agentName(agentId)
        ?? host.agentName(agentId)
      if let model, !model.isEmpty {
        let modelLabel = resolvedModelName(agentId: agentId, model: model, on: resolvedHostForModelChoices)
        return "\(agentName) · \(modelLabel)"
      }
      return agentName
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      header
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          if let blocker = capInfo.dispatchBlocker {
            blockerBanner(blocker)
              .padding(.horizontal, 16)
              .padding(.top, 4)
          }

          if let queued = queuedOfflineRequest {
            queuedOfflineResultCard(queued)
              .padding(.horizontal, 16)
              .padding(.top, 10)
          }

          targetSection
          permissionCeilingSection
          taskSection
          optionsSection

          if let errorMessage {
            dispatchErrorCard(message: errorMessage)
              .padding(.horizontal, 16)
              .padding(.top, 14)
          }
        }
        .padding(.bottom, 24)
      }
      .scrollIndicators(.hidden)
      .scrollDismissesKeyboard(.interactively)

      SheetFooter(line: true) {
        if queuedOfflineRequest != nil {
          Button("Done") { dismiss() }
            .buttonStyle(.primary(.large, fill: true))
        } else {
          Button(action: submit) {
            if submitting {
              ProgressView().controlSize(.small)
            } else if targetIsOffline {
              Label("Queue offline", image: .clock)
            } else {
              Label("Dispatch work session", image: .bolt)
            }
          }
          .buttonStyle(.primary(.large, fill: true))
          .disabled(!canSubmit)
        }
      }
    }
    .kettuSheet(desk: true)
    .presentationDetents([.large])
    .sheet(
      isPresented: $projectsSheetOpen,
      onDismiss: {
        Task {
          if host.state.isConnected { await host.refreshBotTargets() }
          syncDefaultSelection(preserveCurrent: true)
        }
      }
    ) {
      BotProjectsSheet(host: host, bot: liveBot)
    }
    .sheet(isPresented: $editorSheetOpen) {
      BotEditorSheet(host: host, editingBot: liveBot)
    }
    .task {
      syncDefaultSelection(preserveCurrent: false)
      guard host.state.isConnected else { return }
      refreshingTargets = true
      await host.refreshBotTargets()
      refreshingTargets = false
      syncDefaultSelection(preserveCurrent: true)
    }
    .onChange(of: selectedHostKey) { _, _ in
      syncProjectSelectionForCurrentHost()
      agentChoice = .botDefault
      errorMessage = nil
      failedRequest = nil
    }
  }

  // MARK: - Header

  private var header: some View {
    let handlePart = liveBot.handle.isEmpty ? nil : "@\(liveBot.handle)"
    let subtitle = [handlePart, host.displayName].compactMap { $0 }.joined(separator: " · ")

    return HStack(spacing: 11) {
      BotAvatarView(
        avatar: liveBot.avatar,
        size: 38,
        status: nil,
        host: host,
        botId: liveBot.id,
        fallbackName: liveBot.name,
        ground: Palette.desk
      )

      VStack(alignment: .leading, spacing: 1.5) {
        Text("Quick dispatch")
          .font(Typography.navTitle)
          .foregroundStyle(Palette.ink)
        Text(verbatim: subtitle.isEmpty ? liveBot.name : "\(liveBot.name) · \(subtitle)")
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      SheetCloseButton()
    }
    .padding(.leading, 20)
    .padding(.trailing, 16)
    .padding(.top, 16)
    .padding(.bottom, 12)
  }

  // MARK: - Blocker & feedback banners

  @ViewBuilder
  private func blockerBanner(_ blocker: BotPermissionCapInfo.DispatchBlocker) -> some View {
    HStack(alignment: .center, spacing: 10) {
      Image(icon: blocker == .paused ? .pause : .alertCircle)
        .font(Typography.icon(15))
        .foregroundStyle(Palette.warning)

      VStack(alignment: .leading, spacing: 2) {
        switch blocker {
        case .paused:
          Text("Bot is paused")
            .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
            .foregroundStyle(Palette.ink)
          Text("Resume this Bot before dispatching a new work session.")
            .font(Typography.scaled(12, relativeTo: .caption))
            .foregroundStyle(Palette.ink2)
        case .dailyLimitReached(let limit):
          Text("Daily dispatch limit reached")
            .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
            .foregroundStyle(Palette.ink)
          Text("This Bot has already used \(capInfo.todayCount)/\(limit) dispatches today.")
            .font(Typography.scaled(12, relativeTo: .caption))
            .foregroundStyle(Palette.ink2)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      if blocker == .paused {
        Button("Resume") {
          host.setBotPaused(liveBot.id, paused: false)
        }
        .buttonStyle(.primary(.small))
        .disabled(!host.state.isConnected)
      }
    }
    .padding(.horizontal, 13)
    .padding(.vertical, 11)
    .background(Palette.warningTint, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 15, style: .continuous)
        .strokeBorder(Palette.warning.opacity(0.32), lineWidth: 0.5)
    )
  }

  private func queuedOfflineResultCard(_ request: BotRequest) -> some View {
    let targetName = request.targetHostName.isEmpty ? (selectedHost?.name ?? host.displayName) : request.targetHostName
    let note =
      (request.summary?.isEmpty == false)
      ? request.summary!
      : String(
        localized: "Saved locally on \(host.displayName). Confirm or dispatch once \(targetName) is back online.")

    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 7) {
        Image(icon: .wifiOff)
          .font(Typography.icon(14))
          .foregroundStyle(Palette.warning)
        Text("Queued until \(targetName) is online")
          .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
          .foregroundStyle(Palette.warning)
      }
      Text(verbatim: note)
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(Palette.ink2)
        .fixedSize(horizontal: false, vertical: true)

      HStack(spacing: 8) {
        Button {
          retryRequest(request)
        } label: {
          if retrying {
            ProgressView().controlSize(.mini)
          } else {
            Label("Retry now", image: .refresh)
          }
        }
        .buttonStyle(.secondary(.small))
        .disabled(!host.state.isConnected || retrying)

        Button("Done") { dismiss() }
          .buttonStyle(.quiet(.small))
      }
    }
    .padding(.horizontal, 13)
    .padding(.vertical, 11)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Palette.warningTint, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 15, style: .continuous)
        .strokeBorder(Palette.warning.opacity(0.35), lineWidth: 0.75)
    )
  }

  private func dispatchErrorCard(message: String) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .top, spacing: 7) {
        Image(icon: .alertCircle)
          .font(Typography.icon(14))
          .foregroundStyle(Palette.dangerStrong)
          .padding(.top, 1)
        Text(verbatim: message)
          .font(Typography.scaled(12.5, relativeTo: .footnote))
          .foregroundStyle(Palette.danger)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
      }

      HStack(spacing: 8) {
        Button {
          if let failedRequest {
            retryRequest(failedRequest)
          } else {
            submit()
          }
        } label: {
          if retrying || submitting {
            ProgressView().controlSize(.mini)
          } else {
            Label("Retry", image: .refresh)
          }
        }
        .buttonStyle(.secondary(.small))
        .disabled(!host.state.isConnected || retrying || submitting || (failedRequest == nil && !canSubmit))
      }
    }
    .padding(.horizontal, 13)
    .padding(.vertical, 11)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Palette.dangerTint, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 15, style: .continuous)
        .strokeBorder(Palette.dangerBorder, lineWidth: 0.75)
    )
  }

  // MARK: - Section 1: Target computer & project

  private var targetSection: some View {
    VStack(alignment: .leading, spacing: 0) {
      sectionHeader("Target computer & project") {
        Button("Manage") { projectsSheetOpen = true }
          .font(Typography.scaled(12.5, .medium, relativeTo: .footnote))
          .foregroundStyle(Palette.primaryInk)
          .buttonStyle(.plain)
      }

      if !hasAnyAuthorizedProject {
        emptyTargetsCard
          .padding(.horizontal, 16)
      } else {
        VStack(spacing: 0) {
          computerPickerRow
          projectPickerRow
        }
        .hairlineCard(radius: 18)
        .padding(.horizontal, 16)

        if targetIsOffline, let selectedHost {
          HStack(alignment: .top, spacing: 8) {
            Image(icon: .wifiOff)
              .font(Typography.icon(13.5))
              .foregroundStyle(Palette.warning)
              .padding(.top, 1)
            Text(
              "\(selectedHost.name) is offline. This dispatch will queue locally on \(host.displayName) until it comes back online."
            )
            .font(Typography.scaled(12, relativeTo: .caption))
            .foregroundStyle(Palette.warning)
            .fixedSize(horizontal: false, vertical: true)
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 9)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(Palette.warningTint, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
          .padding(.horizontal, 16)
          .padding(.top, 8)
        }

        if authorizedRemoteHosts.isEmpty {
          remoteAuthorizationHint
            .padding(.horizontal, 20)
            .padding(.top, 8)
        }
      }
    }
  }

  private var emptyTargetsCard: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Image(icon: .folder)
          .font(Typography.icon(16))
          .foregroundStyle(Palette.ink3)
        Text(
          refreshingTargets
            ? "Loading authorized projects…"
            : "No authorized projects available"
        )
        .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
        .foregroundStyle(Palette.ink)
      }
      Text(
        "Authorize at least one project on this computer or a paired remote computer before dispatching a work session."
      )
      .font(Typography.scaled(12.5, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .fixedSize(horizontal: false, vertical: true)

      Button {
        projectsSheetOpen = true
      } label: {
        Label("Manage authorized projects", image: .folder)
      }
      .buttonStyle(.secondary(.small))
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .hairlineCard(radius: 18)
  }

  private var computerPickerRow: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Text("Computer")
          .font(Typography.scaled(12, .medium, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
        Spacer(minLength: 4)
        if let selectedHost {
          HStack(spacing: 5) {
            Circle()
              .fill(selectedHost.online ? Palette.online : Palette.warning)
              .frame(width: 6, height: 6)
            Text(selectedHost.online ? "Online" : "Offline · Queues locally")
              .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
              .foregroundStyle(selectedHost.online ? Palette.success : Palette.warning)
          }
        }
      }

      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          ForEach(authorizedTargets) { target in
            let isSelected = target.id == selectedHost?.id
            Button {
              selectedHostKey = target.id
            } label: {
              HStack(spacing: 7) {
                Image(icon: DevicePlatform.family(target.platform) == .linux ? .server : .laptop)
                  .font(Typography.icon(13.5))
                  .foregroundStyle(isSelected ? Palette.primaryInk : Palette.ink2)
                VStack(alignment: .leading, spacing: 1) {
                  HStack(spacing: 4) {
                    Text(verbatim: target.name)
                      .font(Typography.scaled(13, .medium, relativeTo: .footnote))
                      .foregroundStyle(isSelected ? Palette.primaryInk : Palette.ink)
                      .lineLimit(1)
                    if target.isSelf {
                      BotMiniTag("Home")
                    }
                  }
                  HStack(spacing: 4) {
                    Circle()
                      .fill(target.online ? Palette.online : Palette.warning)
                      .frame(width: 5.5, height: 5.5)
                    Text(computerChipSubtitle(target))
                      .font(Typography.scaled(11, relativeTo: .caption2))
                      .foregroundStyle(target.online ? Palette.ink3 : Palette.warning)
                      .lineLimit(1)
                  }
                }
              }
              .padding(.horizontal, 11)
              .padding(.vertical, 8)
              .background(
                isSelected ? Palette.controlTint : Palette.subtle,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
              )
              .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                  .strokeBorder(
                    isSelected ? Palette.control : Palette.line,
                    lineWidth: isSelected ? 1.5 : 0.5
                  )
              )
            }
            .buttonStyle(.plain)
          }
        }
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
  }

  private var projectPickerRow: some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text("Project")
          .font(Typography.scaled(12, .medium, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
        if let selectedProject {
          Text(verbatim: selectedProject.name)
            .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          Text(verbatim: BotDisplay.compactPath(selectedProject.path))
            .font(Typography.mono(11.5, relativeTo: .caption2))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
            .truncationMode(.middle)
        } else {
          Text("No projects authorized on this computer")
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      if availableProjects.count > 1 {
        Menu {
          ForEach(availableProjects) { project in
            Button {
              selectedProjectPath = project.path
            } label: {
              HStack {
                Text(verbatim: project.name)
                if project.path == selectedProject?.path {
                  Image(icon: .check)
                }
              }
            }
          }
        } label: {
          HStack(spacing: 4) {
            Text("Change")
              .font(Typography.scaled(13, .medium, relativeTo: .footnote))
              .foregroundStyle(Palette.primaryInk)
            Image(icon: .upDown)
              .font(Typography.icon(11))
              .foregroundStyle(Palette.primaryInk)
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
          .background(Palette.primaryBg, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 11)
    .overlay(alignment: .top) {
      Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, 14)
    }
  }

  @ViewBuilder
  private var remoteAuthorizationHint: some View {
    HStack(alignment: .center, spacing: 8) {
      if !unassignedRemoteHosts.isEmpty {
        let names = unassignedRemoteHosts.prefix(2).map(\.name).joined(separator: ", ")
        let suffix = unassignedRemoteHosts.count > 2 ? " +\(unassignedRemoteHosts.count - 2)" : ""
        Text("Paired remote computers not authorized yet: \(names)\(suffix)")
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        Text("No remote computers are authorized for this Bot yet.")
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      Button("Authorize") { projectsSheetOpen = true }
        .font(Typography.scaled(12, .medium, relativeTo: .caption))
        .foregroundStyle(Palette.primaryInk)
        .buttonStyle(.plain)
    }
  }

  private func computerChipSubtitle(_ target: BotHostTarget) -> String {
    if !target.online {
      return String(localized: "Offline")
    }
    if let working = target.load?.workingSessions, working > 0 {
      return String(localized: "\(working) working")
    }
    return BotDisplay.pluralized(target.projects.count, singular: "project", plural: "projects")
  }

  // MARK: - Section 2: Permission ceiling

  private var permissionCeilingSection: some View {
    VStack(alignment: .leading, spacing: 0) {
      sectionHeader("Permission ceiling") {
        Button("Edit Bot") { editorSheetOpen = true }
          .font(Typography.scaled(12.5, .medium, relativeTo: .footnote))
          .foregroundStyle(Palette.primaryInk)
          .buttonStyle(.plain)
          .disabled(!host.state.isConnected)
      }

      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 8) {
          Image(icon: .shieldCheck)
            .font(Typography.icon(15))
            .foregroundStyle(ceilingTintColor)
            .frame(width: 28, height: 28)
            .background(ceilingTintBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

          VStack(alignment: .leading, spacing: 1.5) {
            Text(verbatim: BotDisplay.permissionCeilingTitle(capInfo.level))
              .font(Typography.scaled(14, .semibold, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
            Text(verbatim: BotDisplay.permissionCeilingDetail(capInfo.level))
              .font(Typography.scaled(12, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .fixedSize(horizontal: false, vertical: true)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }

        BotChipFlow(spacing: 6) {
          BotMiniTag(capInfo.webAllowed ? "Web access on" : "Web access off")
          // 仅当用户主动设置了可选防跑飞限额时才展示对应标签
          if let maxConcurrent = capInfo.maxConcurrent {
            BotMiniTag(verbatim: String(localized: "Max \(maxConcurrent) concurrent"))
          }
          if let maxDaily = capInfo.maxDaily {
            BotMiniTag(verbatim: String(localized: "\(capInfo.todayCount)/\(maxDaily) today"))
          }
          if let timeLimitMinutes = capInfo.timeLimitMinutes {
            BotMiniTag(verbatim: String(localized: "\(timeLimitMinutes)m limit"))
          }
        }

        Text("Approvals always stay inside Tutti.")
          .font(Typography.scaled(11.5, relativeTo: .caption2))
          .foregroundStyle(Palette.faint)
      }
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .hairlineCard(radius: 18)
      .padding(.horizontal, 16)
    }
  }

  private var ceilingTintColor: Color {
    switch capInfo.level {
    case .read: Palette.info
    case .edit: Palette.primaryInk
    case .commands: Palette.att
    }
  }

  private var ceilingTintBg: Color {
    switch capInfo.level {
    case .read: Palette.infoTint
    case .edit: Palette.primaryBg
    case .commands: Palette.attTint
    }
  }

  // MARK: - Section 3: Task & instructions

  private var taskSection: some View {
    VStack(alignment: .leading, spacing: 0) {
      sectionHeader("Task")
      VStack(spacing: 0) {
        VStack(alignment: .leading, spacing: 4) {
          Text("Task title (optional)")
            .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
            .foregroundStyle(Palette.ink3)
          TextField("Defaults to first line of instructions", text: $taskTitle)
            .font(Typography.scaled(14.5, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .textInputAutocapitalization(.sentences)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)

        VStack(alignment: .leading, spacing: 4) {
          Text("Instructions")
            .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
            .foregroundStyle(Palette.ink3)
          TextField(
            "Describe what this work session should do…",
            text: $taskPrompt,
            axis: .vertical
          )
          .font(Typography.scaled(14.5, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .lineLimit(3...8)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .overlay(alignment: .top) {
          Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, 14)
        }
      }
      .hairlineCard(radius: 18)
      .padding(.horizontal, 16)
    }
  }

  // MARK: - Section 4: Execution options

  private var optionsSection: some View {
    VStack(alignment: .leading, spacing: 0) {
      sectionHeader("Options")
      VStack(spacing: 0) {
        HStack(spacing: 12) {
          Text("Agent & model")
            .font(Typography.scaled(14.5, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
          Spacer(minLength: 8)
          agentPickerMenu
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(minHeight: 48)

        HStack(spacing: 12) {
          VStack(alignment: .leading, spacing: 2) {
            Text("Isolate in git worktree")
              .font(Typography.scaled(14.5, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
            Text("Run changes on a separate branch without touching the main checkout")
              .font(Typography.scaled(11.5, relativeTo: .caption2))
              .foregroundStyle(Palette.ink3)
              .fixedSize(horizontal: false, vertical: true)
          }
          .frame(maxWidth: .infinity, alignment: .leading)

          Toggle("Isolate in git worktree", isOn: $useWorktree)
            .labelsHidden()
            .toggleStyle(.soft)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .overlay(alignment: .top) {
          Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, 14)
        }
      }
      .hairlineCard(radius: 18)
      .padding(.horizontal, 16)
    }
  }

  private var agentPickerMenu: some View {
    let modelHost = resolvedHostForModelChoices
    return Menu {
      Button {
        agentChoice = .botDefault
      } label: {
        HStack {
          Text("Use Bot default")
          if agentChoice == .botDefault { Image(icon: .check) }
        }
      }

      if !targetAgents.isEmpty {
        Divider()
        ForEach(targetAgents) { agent in
          let choices = modelChoices(for: agent.id, on: modelHost)
          if choices.isEmpty {
            Button {
              agentChoice = .custom(agentId: agent.id, model: nil)
            } label: {
              HStack {
                Text(verbatim: agent.name)
                if agentChoice == .custom(agentId: agent.id, model: nil) { Image(icon: .check) }
              }
            }
          } else {
            Menu(agent.name) {
              Button {
                agentChoice = .custom(agentId: agent.id, model: nil)
              } label: {
                HStack {
                  Text("Agent default")
                  if agentChoice == .custom(agentId: agent.id, model: nil) { Image(icon: .check) }
                }
              }
              ForEach(choices, id: \.value) { choice in
                Button {
                  agentChoice = .custom(agentId: agent.id, model: choice.value)
                } label: {
                  HStack {
                    Text(verbatim: choice.name)
                    if agentChoice == .custom(agentId: agent.id, model: choice.value) { Image(icon: .check) }
                  }
                }
              }
            }
          }
        }
      }
    } label: {
      HStack(spacing: 4) {
        Text(verbatim: agentSelectionLabel)
          .font(Typography.scaled(13.5, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink2)
          .lineLimit(1)
        Image(icon: .chevronRight)
          .font(Typography.icon(12))
          .foregroundStyle(Palette.faint)
      }
    }
  }

  private func modelChoices(for agentId: String, on targetHost: HostModel?) -> [ConfigOption.Choice] {
    guard let targetHost,
      let options = targetHost.agentOptions.first(where: { $0.agentId == agentId }),
      let modelOption = options.config.first(where: { $0.category == .model && !$0.isBoolean })
    else { return [] }
    return modelOption.choices ?? []
  }

  private func resolvedModelName(agentId: String, model: String, on targetHost: HostModel?) -> String {
    if let choice = modelChoices(for: agentId, on: targetHost).first(where: { $0.value == model }) {
      return choice.name
    }
    return model
  }

  // MARK: - Section Header

  private func sectionHeader(_ title: LocalizedStringKey) -> some View {
    sectionHeader(title) { EmptyView() }
  }

  private func sectionHeader<Trail: View>(_ title: LocalizedStringKey, @ViewBuilder trail: () -> Trail) -> some View {
    HStack(spacing: 6) {
      Text(title)
        .font(Typography.scaled(12.5, .semibold, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
      Spacer(minLength: 4)
      trail()
    }
    .padding(.horizontal, 20)
    .padding(.top, 14)
    .padding(.bottom, 6)
  }

  // MARK: - Selection & Submit Actions

  private func syncDefaultSelection(preserveCurrent: Bool) {
    guard !authorizedTargets.isEmpty else {
      selectedHostKey = "__self__"
      selectedProjectPath = ""
      return
    }
    if preserveCurrent, let currentHost = authorizedTargets.first(where: { $0.id == selectedHostKey }) {
      if !currentHost.projects.contains(where: { $0.path == selectedProjectPath }) {
        selectedProjectPath = currentHost.projects.first?.path ?? ""
      }
      return
    }
    // Prefer the first explicit legacy target if it is currently authorized; otherwise pick the first host with projects.
    if let firstRef = liveBot.targets.first {
      let refHostKey = BotTargetAuthorization.normalizeHostId(firstRef.hostId, homeHostId: host.id) ?? "__self__"
      if let matchedHost = authorizedTargets.first(where: { $0.id == refHostKey }) {
        let normRef = BotTargetAuthorization.normalizeProjectPath(firstRef.projectPath, platform: matchedHost.platform)
        if let matchedProj = matchedHost.projects.first(where: {
          BotTargetAuthorization.normalizeProjectPath($0.path, platform: matchedHost.platform) == normRef
        }) {
          selectedHostKey = matchedHost.id
          selectedProjectPath = matchedProj.path
          return
        }
      }
    }
    if let firstWithProjects = authorizedTargets.first(where: { !$0.projects.isEmpty }) {
      selectedHostKey = firstWithProjects.id
      selectedProjectPath = firstWithProjects.projects.first?.path ?? ""
    } else if let first = authorizedTargets.first {
      selectedHostKey = first.id
      selectedProjectPath = ""
    }
  }

  private func syncProjectSelectionForCurrentHost() {
    guard let selectedHost else {
      selectedProjectPath = ""
      return
    }
    if !selectedHost.projects.contains(where: { $0.path == selectedProjectPath }) {
      selectedProjectPath = selectedHost.projects.first?.path ?? ""
    }
  }

  private func submit() {
    guard let selectedHost, let selectedProject else { return }
    let title = effectiveTitle
    let prompt = trimmedPrompt
    guard !title.isEmpty, !prompt.isEmpty else { return }

    let selectedAgentId: String?
    let selectedModel: String??
    switch agentChoice {
    case .botDefault:
      selectedAgentId = nil
      selectedModel = nil
    case .custom(let agentId, let model):
      selectedAgentId = agentId
      // Explicitly pass JSON null when switching to agent default so an incompatible Bot model is not inherited.
      selectedModel = .some(model)
    }

    let params = BotDispatchParams(
      botId: liveBot.id,
      targetHostId: selectedHost.isSelf ? nil : selectedHost.hostId,
      projectPath: selectedProject.path,
      title: title,
      prompt: prompt,
      agentId: selectedAgentId,
      model: selectedModel,
      worktree: useWorktree
    )

    submitting = true
    errorMessage = nil
    failedRequest = nil
    queuedOfflineRequest = nil

    Task {
      do {
        let request = try await host.dispatchBot(params)
        handleDispatchResult(request)
      } catch {
        errorMessage = host.words(for: error)
      }
      submitting = false
    }
  }

  private func retryRequest(_ request: BotRequest) {
    retrying = true
    errorMessage = nil
    Task {
      do {
        let updated = try await host.retryBotRequest(request.id)
        handleDispatchResult(updated)
      } catch {
        errorMessage = host.words(for: error)
      }
      retrying = false
    }
  }

  private func handleDispatchResult(_ request: BotRequest) {
    switch request.status {
    case .waitingHost:
      failedRequest = nil
      errorMessage = nil
      queuedOfflineRequest = request
    case .failed:
      queuedOfflineRequest = nil
      failedRequest = request
      let reason = request.error?.trimmingCharacters(in: .whitespacesAndNewlines)
      errorMessage =
        (reason?.isEmpty == false)
        ? reason
        : String(localized: "Dispatch failed. Check the target computer and try again.")
    default:
      onDispatched?(request)
      dismiss()
    }
  }
}
