import KettuKit
import SwiftUI
import UIKit

/// 40pt 四分段 Bot 工作台 Sheet（替代旧 `BotInfoSheet`，对齐高保真设计稿帧 09 / 10 / 11 / 12）：
/// - 顶栏：40pt 折纸头像 + 名称 + `@handle · host · N projects` + 圆形关闭键；
/// - 四分段 `Segmented`：`Work` / `Files` / `Channels` / `Details`。
struct BotWorkbenchSheet: View {
  enum Tab: Hashable, CaseIterable {
    case work, files, channels, details

    var title: LocalizedStringKey {
      switch self {
      case .work: "Work"
      case .files: "Files"
      case .channels: "Channels"
      case .details: "Details"
      }
    }
  }

  let host: HostModel
  let bot: BotView
  var initialTab: Tab = .work
  /// 删除当前 Bot 后的回调（供外层对话页退出）。
  var onDeleted: (() -> Void)? = nil
  /// 重置主会话线程后的回调。
  var onResetMain: ((BotView) -> Void)? = nil

  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @Environment(\.horizontalSizeClass) private var sizeClass

  @State private var tab: Tab
  @State private var archivingDone = false
  @State private var quickDispatchOpen = false
  @State private var projectsSheetOpen = false
  @State private var editorOpen = false
  @State private var roleEditorOpen = false
  @State private var selectedChannel: BotChannelView?
  @State private var busyRequestIds: Set<String> = []
  @State private var rowErrors: [String: String] = [:]
  @State private var detachingRequest: BotRequest?
  @State private var detachedSessionIds: Set<String> = []

  // Files 工作域状态
  @State private var workspacePath = ""
  @State private var workspaceList: BotWorkspaceList?
  @State private var workspaceLoading = false
  @State private var workspaceError: String?
  @State private var previewEntry: BotWorkspaceEntry?
  @State private var confirmingClean = false
  @State private var cleaning = false
  @State private var revealing = false

  // Bound routines 状态
  @State private var routines: [Routine] = []
  @State private var routinesLoaded = false

  // Details 危险操作确认
  @State private var confirmingResetMain = false
  @State private var confirmingDelete = false
  @State private var maintenanceBusy = false
  @State private var bannerMessage: String?

  init(
    host: HostModel,
    bot: BotView,
    initialTab: Tab = .work,
    onDeleted: (() -> Void)? = nil,
    onResetMain: ((BotView) -> Void)? = nil
  ) {
    self.host = host
    self.bot = bot
    self.initialTab = initialTab
    self.onDeleted = onDeleted
    self.onResetMain = onResetMain
    _tab = State(initialValue: initialTab)
  }

  private var liveBot: BotView { host.bot(bot.id) ?? bot }

  private var requests: [BotRequest] {
    host.requests(forBot: bot.id).filter { $0.archivedAt == nil }.sorted { $0.updatedAt > $1.updatedAt }
  }

  private var activeRequests: [BotRequest] {
    requests.filter { $0.status.isWorking }
  }

  private var waitingHostRequests: [BotRequest] {
    requests.filter { $0.status == .waitingHost }
  }

  private var completedRequests: [BotRequest] {
    requests.filter { $0.status.isTerminal }
  }

  private var boundRoutines: [Routine] {
    routines.filter { $0.botId == liveBot.id }
  }

  var body: some View {
    VStack(spacing: 0) {
      header
      Segmented(selection: $tab, options: Tab.allCases) { segment in
        if segment == .work, activeRequests.count > 0 {
          Text("Work \(Text(activeRequests.count, format: .number).foregroundStyle(Palette.faint))")
        } else {
          Text(segment.title)
        }
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 12)

      Group {
        switch tab {
        case .work: workTab
        case .files: filesTab
        case .channels: channelsTab
        case .details: detailsTab
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .kettuSheet(desk: true)
    .presentationDetents([.large])
    .sheet(isPresented: $quickDispatchOpen) {
      BotQuickDispatchSheet(host: host, bot: liveBot) { request in
        let place = request.projectName.isEmpty ? request.targetHostName : request.projectName
        let message =
          request.status == .queued
          ? String(localized: "Queued for \(place)")
          : String(localized: "Dispatched to \(place)")
        app.toast = Toast(message: message) {}
      }
    }
    .sheet(isPresented: $projectsSheetOpen) {
      BotProjectsSheet(host: host, bot: liveBot)
    }
    .sheet(isPresented: $editorOpen) {
      BotEditorSheet(host: host, editingBot: liveBot)
    }
    .sheet(isPresented: $roleEditorOpen) {
      BotRoleEditorSheet(host: host, bot: liveBot)
    }
    .sheet(item: $selectedChannel) { channel in
      BotChannelConfigSheet(host: host, channel: channel, bot: liveBot)
    }
    .sheet(item: $previewEntry) { entry in
      BotWorkspaceFilePreviewSheet(host: host, botId: liveBot.id, entry: entry)
    }
    .confirmationDialog(
      "Move to regular session?",
      isPresented: Binding(
        get: { detachingRequest != nil },
        set: { if !$0 { detachingRequest = nil } }
      ),
      titleVisibility: .visible
    ) {
      Button("Move to regular session") {
        if let req = detachingRequest {
          detachingRequest = nil
          detachWorkRequest(req)
        }
      }
      Button("Cancel", role: .cancel) {
        detachingRequest = nil
      }
    } message: {
      Text("Removes Bot ownership and moves this session into your regular project list.")
    }
    .confirmationDialog(
      "Clean temporary workspace files?",
      isPresented: $confirmingClean,
      titleVisibility: .visible
    ) {
      Button("Clean temp", role: .destructive) { cleanWorkspace() }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Removes temporary scratch files inside this Bot's workspace without touching any project repositories.")
    }
    .confirmationDialog(
      "Start a fresh main thread?",
      isPresented: $confirmingResetMain,
      titleVisibility: .visible
    ) {
      Button("Start fresh main thread", role: .destructive) { performResetMain() }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Clears the active main thread context for \(liveBot.name). Dispatched project sessions stay untouched.")
    }
    .confirmationDialog(
      "Delete \(liveBot.name)?",
      isPresented: $confirmingDelete,
      titleVisibility: .visible
    ) {
      Button("Delete Bot (Keep sessions)", role: .destructive) { performDelete(keepSessions: true) }
      Button("Delete Bot & sessions", role: .destructive) { performDelete(keepSessions: false) }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Choose whether historical work sessions should stay in your project lists as normal sessions.")
    }
    .task(id: tab) {
      switch tab {
      case .work:
        if host.state.isConnected { await host.refreshBotTargets() }
      case .files:
        await loadWorkspace(path: workspacePath)
      case .channels:
        await loadBoundRoutines()
      case .details:
        break
      }
    }
  }

  private var header: some View {
    let handlePart = liveBot.handle.isEmpty ? nil : "@\(liveBot.handle)"
    let subtitle = [handlePart, host.displayName, BotDisplay.projectsChipText(for: liveBot)]
      .compactMap { $0 }
      .joined(separator: " · ")

    return HStack(spacing: 11) {
      BotAvatarView(
        avatar: liveBot.avatar,
        size: 40,
        status: liveBot.needsYouCount > 0 ? .needsYou : liveBot.status,
        host: host,
        botId: liveBot.id,
        fallbackName: liveBot.name,
        ground: Palette.desk
      )

      VStack(alignment: .leading, spacing: 1.5) {
        Text(verbatim: liveBot.name)
          .font(Typography.navTitle)
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Text(verbatim: subtitle)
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

  // MARK: - 分段 1 · Work（帧 09）

  private struct ManagedComputerRow: Identifiable {
    let id: String
    let name: String
    let platform: String
    let online: Bool
    let isHome: Bool
    let projectNames: [String]
    let workingCount: Int
    let queuedCount: Int
  }

  private var managedComputers: [ManagedComputerRow] {
    var rows: [ManagedComputerRow] = []
    var seen: Set<String> = []
    let discovered = BotDisplay.allDiscoveredTargets(for: host, app: app)
    let authorized = BotTargetAuthorization.authorizedTargets(for: liveBot, from: discovered, homeHostId: host.id)

    func makeRow(
      id: String, name: String, platform: String, online: Bool, isHome: Bool, projectNames: [String]
    ) -> ManagedComputerRow {
      let working = activeRequests.count { req in
        (isHome && (req.targetHostId == nil || req.targetHostId == host.id))
          || (!isHome && req.targetHostId == id)
      }
      let queued = waitingHostRequests.count { req in
        (isHome && (req.targetHostId == nil || req.targetHostId == host.id))
          || (!isHome && req.targetHostId == id)
      }
      return ManagedComputerRow(
        id: id, name: name, platform: platform, online: online, isHome: isHome,
        projectNames: projectNames, workingCount: working, queuedCount: queued
      )
    }

    for target in authorized {
      let id = target.isSelf ? "__self__" : (target.hostId ?? "__self__")
      guard seen.insert(id).inserted else { continue }
      rows.append(
        makeRow(
          id: id,
          name: target.name.isEmpty ? host.displayName : target.name,
          platform: target.platform,
          online: target.online,
          isHome: target.isSelf,
          projectNames: target.projects.map(\.name)
        )
      )
    }

    // Keep any remote host that still has active or queued requests visible even if scope changed.
    let requestRemoteIds = Set(requests.compactMap(\.targetHostId).filter { $0 != host.id })
    for remoteId in requestRemoteIds.sorted() where seen.insert(remoteId).inserted {
      let target = discovered.first { $0.hostId == remoteId }
      let peer = app.host(remoteId)
      let reqName = requests.first { $0.targetHostId == remoteId }?.targetHostName
      rows.append(
        makeRow(
          id: remoteId,
          name: target?.name ?? peer?.displayName ?? reqName ?? remoteId,
          platform: target?.platform ?? peer?.info.system ?? "linux",
          online: target?.online ?? peer?.state.isConnected ?? false,
          isHome: false,
          projectNames: []
        )
      )
    }

    if rows.isEmpty {
      let homeTarget = discovered.first { $0.isSelf }
      rows.append(
        makeRow(
          id: "__self__",
          name: homeTarget?.name.isEmpty == false ? (homeTarget?.name ?? host.displayName) : host.displayName,
          platform: homeTarget?.platform ?? (host.info.system ?? "darwin"),
          online: host.state.isConnected,
          isHome: true,
          projectNames: []
        )
      )
    }

    return rows
  }

  private var workTab: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 8) {
          Button {
            quickDispatchOpen = true
          } label: {
            Label("Quick dispatch", image: .bolt)
          }
          .buttonStyle(.primary(.regular, fill: true))
          .disabled(!host.state.isConnected)
        }
        .padding(.horizontal, 16)
        .padding(.top, 2)
        .padding(.bottom, 4)

        sheetSection(title: "Managed computers", count: managedComputers.count) {
          Button("Edit scope") { projectsSheetOpen = true }
            .font(Typography.scaled(12.5, .medium, relativeTo: .footnote))
            .foregroundStyle(Palette.primaryInk)
            .buttonStyle(.plain)
        }

        VStack(spacing: 0) {
          ForEach(Array(managedComputers.enumerated()), id: \.element.id) { index, computer in
            Button {
              projectsSheetOpen = true
            } label: {
              HStack(spacing: 11) {
                Image(icon: DevicePlatform.family(computer.platform) == .linux ? .server : .laptop)
                  .font(Typography.icon(15))
                  .foregroundStyle(Palette.ink2)
                  .frame(width: 30, height: 30)
                  .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                  HStack(spacing: 6) {
                    Text(verbatim: computer.name)
                      .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
                      .foregroundStyle(Palette.ink)
                      .lineLimit(1)
                    Circle()
                      .fill(computer.online ? Palette.online : Palette.disabled)
                      .frame(width: 6.5, height: 6.5)
                    if computer.isHome {
                      BotMiniTag("Home")
                    }
                  }
                  Text(verbatim: computerSubtitle(computer))
                    .font(Typography.scaled(12.5, relativeTo: .footnote))
                    .foregroundStyle(Palette.ink3)
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(icon: .chevronRight)
                  .font(Typography.icon(13))
                  .foregroundStyle(Palette.faint)
              }
              .padding(.horizontal, 14)
              .padding(.vertical, 10)
              .frame(minHeight: 56)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .overlay(alignment: .top) {
              if index > 0 {
                Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, 55)
              }
            }
          }
        }
        .hairlineCard(radius: 18)
        .padding(.horizontal, 16)

        if !waitingHostRequests.isEmpty {
          sheetSection(title: "Waiting for computer", count: waitingHostRequests.count)
          VStack(spacing: 0) {
            ForEach(Array(waitingHostRequests.enumerated()), id: \.element.id) { index, req in
              waitingHostRow(req)
                .overlay(alignment: .top) {
                  if index > 0 {
                    Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, 14)
                  }
                }
            }
          }
          .hairlineCard(radius: 18)
          .padding(.horizontal, 16)
        }

        if !activeRequests.isEmpty {
          sheetSection(title: "Active & queued", count: activeRequests.count)
          VStack(spacing: 0) {
            ForEach(Array(activeRequests.enumerated()), id: \.element.id) { index, req in
              workRequestRow(req, completed: false)
                .overlay(alignment: .top) {
                  if index > 0 {
                    Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, 14)
                  }
                }
            }
          }
          .hairlineCard(radius: 18)
          .padding(.horizontal, 16)
        }

        if !completedRequests.isEmpty {
          sheetSection(title: "Completed", count: completedRequests.count) {
            Button(action: archiveDone) {
              if archivingDone {
                ProgressView().controlSize(.mini)
              } else {
                Text("Archive done")
                  .font(Typography.scaled(12.5, .medium, relativeTo: .footnote))
                  .foregroundStyle(Palette.primaryInk)
              }
            }
            .buttonStyle(.plain)
            .disabled(archivingDone || !host.state.isConnected)
          }
          VStack(spacing: 0) {
            ForEach(Array(completedRequests.enumerated()), id: \.element.id) { index, req in
              workRequestRow(req, completed: true)
                .overlay(alignment: .top) {
                  if index > 0 {
                    Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, 14)
                  }
                }
            }
          }
          .hairlineCard(radius: 18)
          .padding(.horizontal, 16)
        }

        if waitingHostRequests.isEmpty && activeRequests.isEmpty && completedRequests.isEmpty {
          VStack(spacing: 10) {
            VStack(spacing: 5) {
              Text("No dispatched work yet")
                .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
              Text("Send a message to \(liveBot.name) or use Quick dispatch to start a scoped project session.")
                .font(Typography.facts)
                .foregroundStyle(Palette.ink3)
                .multilineTextAlignment(.center)
            }
            Button {
              quickDispatchOpen = true
            } label: {
              Label("Quick dispatch", image: .bolt)
            }
            .buttonStyle(.secondary(.small))
            .disabled(!host.state.isConnected)
          }
          .frame(maxWidth: .infinity)
          .padding(.horizontal, 20)
          .padding(.vertical, 22)
          .hairlineCard(radius: 18)
          .padding(.horizontal, 16)
          .padding(.top, 16)
        }
      }
      .padding(.bottom, 28)
    }
    .scrollIndicators(.hidden)
  }

  private func computerSubtitle(_ computer: ManagedComputerRow) -> String {
    var parts: [String] = []
    if !computer.online {
      parts.append(String(localized: "Offline"))
    }
    if !computer.projectNames.isEmpty {
      parts.append(computer.projectNames.prefix(3).joined(separator: ", "))
    } else if computer.isHome && liveBot.targets.isEmpty && liveBot.authorizedHosts == nil {
      parts.append(String(localized: "Any project"))
    }
    if computer.workingCount > 0 {
      parts.append(String(localized: "\(computer.workingCount) working"))
    }
    if computer.queuedCount > 0 {
      parts.append(BotDisplay.pluralized(computer.queuedCount, singular: "queued task", plural: "queued tasks"))
    }
    return parts.isEmpty ? String(localized: "Ready") : parts.joined(separator: " · ")
  }

  private func isDetachEligible(_ req: BotRequest) -> Bool {
    if let sid = req.sessionId, detachedSessionIds.contains(sid) {
      return false
    }
    let summary = req.sessionId.flatMap { host.summary($0) }
    return BotSessionDetachPolicy.isEligible(request: req, homeHostId: host.id, sessionSummary: summary)
  }

  private func waitingHostRow(_ req: BotRequest) -> some View {
    let ago = req.createdAt > 0 ? RelativeTime.short(req.createdAt, now: .now) : ""
    let busy = busyRequestIds.contains(req.id)
    let hostName = req.targetHostName.isEmpty ? host.displayName : req.targetHostName
    let note =
      (req.summary?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
      ? req.summary!
      : String(localized: "Saved locally on \(host.displayName). Dispatch once \(hostName) is back online.")
    let errorText = rowErrors[req.id] ?? req.error?.trimmingCharacters(in: .whitespacesAndNewlines)

    return VStack(alignment: .leading, spacing: 8) {
      VStack(alignment: .leading, spacing: 2.5) {
        Text(verbatim: req.title.isEmpty ? req.projectName : req.title)
          .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .lineLimit(2)
        HStack(spacing: 5) {
          Circle().fill(Palette.warning).frame(width: 6.5, height: 6.5)
          Text("\(hostName) offline")
            .foregroundStyle(Palette.warning)
          if !req.projectName.isEmpty {
            Text(verbatim: "·").foregroundStyle(Palette.ink3)
            Text(verbatim: req.projectName).foregroundStyle(Palette.ink3)
          }
          if !ago.isEmpty {
            Text(verbatim: "·").foregroundStyle(Palette.ink3)
            Text("Queued \(ago)").foregroundStyle(Palette.ink3)
          }
        }
        .font(Typography.scaled(12.5, relativeTo: .footnote))
        .lineLimit(1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      Text(verbatim: note)
        .font(Typography.scaled(12, relativeTo: .caption))
        .foregroundStyle(Palette.warning)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.warningTint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

      if let errorText, !errorText.isEmpty {
        Text(verbatim: errorText)
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.danger)
          .lineLimit(3)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 10)
          .padding(.vertical, 7)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(Palette.dangerTint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      }

      BotChipFlow(spacing: 7) {
        Button {
          retryWorkRequest(req)
        } label: {
          if busy {
            ProgressView().controlSize(.mini)
          } else {
            Label("Dispatch now", image: .play)
          }
        }
        .buttonStyle(.primary(.small))
        .disabled(!host.state.isConnected || busy)

        Button {
          cancelWorkRequest(req)
        } label: {
          Text("Cancel")
        }
        .buttonStyle(.quiet(.small))
        .disabled(!host.state.isConnected || busy)
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 11)
    .frame(minHeight: 56)
  }

  private func workRequestRow(_ req: BotRequest, completed: Bool) -> some View {
    let targetHost = req.targetHostId.flatMap { app.host($0) } ?? (req.targetHostId == nil ? host : nil)
    let canOpen = req.sessionId != nil && targetHost != nil
    let hostLabel = req.targetHostName.isEmpty ? (targetHost?.displayName ?? host.displayName) : req.targetHostName
    let place = [hostLabel, req.projectName].filter { !$0.isEmpty }.joined(separator: " · ")
    let busy = busyRequestIds.contains(req.id)
    let canDetach = isDetachEligible(req)
    let canRetry = req.status == .failed
    let failureText: String? = {
      if let err = rowErrors[req.id], !err.isEmpty { return err }
      if let err = req.error?.trimmingCharacters(in: .whitespacesAndNewlines), !err.isEmpty { return err }
      return nil
    }()

    return VStack(alignment: .leading, spacing: 8) {
      Button {
        guard let sid = req.sessionId, let targetHost else { return }
        dismiss()
        app.open(SessionRef(hostId: targetHost.id, sessionId: sid), regular: sizeClass == .regular)
      } label: {
        HStack(spacing: 10) {
          if req.source.kind.isExternal {
            BotSourceBadge(kind: req.source.kind, label: req.source.badgeLabel, compact: true)
          }

          VStack(alignment: .leading, spacing: 2.5) {
            Text(verbatim: req.title.isEmpty ? req.projectName : req.title)
              .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
              .lineLimit(2)
              .multilineTextAlignment(.leading)

            if completed {
              let ago = req.endedAt ?? req.updatedAt
              let timePart = ago > 0 ? RelativeTime.short(ago, now: .now) : nil
              let line = [place, timePart].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
              Text(verbatim: line)
                .font(Typography.scaled(12.5, relativeTo: .footnote))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
            } else {
              HStack(spacing: 5) {
                Circle()
                  .fill(req.status == .waitingUser ? Palette.attDot : Palette.online)
                  .frame(width: 6.5, height: 6.5)
                Text(req.status == .waitingUser ? "Needs approval" : "Running")
                  .foregroundStyle(req.status == .waitingUser ? Palette.att : Palette.success)
                  .fontWeight(req.status == .waitingUser ? .medium : .regular)
                  .fixedSize()
                if !place.isEmpty {
                  Text(verbatim: "·").foregroundStyle(Palette.ink3).fixedSize()
                  Text(verbatim: place).foregroundStyle(Palette.ink3).lineLimit(1)
                }
              }
              .font(Typography.scaled(12.5, relativeTo: .footnote))
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)

          if completed {
            Image(icon: req.status == .failed ? .xCircle : .check)
              .font(Typography.icon(14, .semibold))
              .foregroundStyle(req.status == .failed ? Palette.dangerStrong : Palette.ok)
          } else if req.status == .waitingUser {
            Image(icon: .chevronRight).font(Typography.icon(13)).foregroundStyle(Palette.faint)
          } else {
            DotMatrix(phase: .chase, size: 13).frame(width: 16, height: 16)
          }
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(!canOpen)

      if let failureText {
        HStack(alignment: .top, spacing: 6) {
          Image(icon: .alertCircle)
            .font(Typography.icon(12.5))
            .foregroundStyle(Palette.dangerStrong)
            .padding(.top, 1)
          Text(verbatim: failureText)
            .font(Typography.scaled(12, relativeTo: .caption))
            .foregroundStyle(Palette.danger)
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Palette.dangerTint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      }

      if canDetach || canRetry {
        BotChipFlow(spacing: 7) {
          if canDetach {
            Button {
              detachingRequest = req
            } label: {
              if busy {
                ProgressView().controlSize(.mini)
              } else {
                Label("Move to regular session", image: .unlink)
              }
            }
            .buttonStyle(.quiet(.small))
            .disabled(!host.state.isConnected || busy)
          }

          if canRetry {
            Button {
              retryWorkRequest(req)
            } label: {
              if busy {
                ProgressView().controlSize(.mini)
              } else {
                Label("Retry", image: .refresh)
              }
            }
            .buttonStyle(.secondary(.small))
            .disabled(!host.state.isConnected || busy)
          }
        }
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .frame(minHeight: 56)
    .contextMenu {
      if canOpen, let sid = req.sessionId, let targetHost {
        Button {
          dismiss()
          app.open(SessionRef(hostId: targetHost.id, sessionId: sid), regular: sizeClass == .regular)
        } label: {
          Label("Open session", image: .external)
        }
      }
      if canDetach {
        Button {
          detachingRequest = req
        } label: {
          Label("Move to regular session", image: .unlink)
        }
        .disabled(!host.state.isConnected || busy)
      }
      if req.status == .waitingHost || req.status == .failed {
        Button {
          retryWorkRequest(req)
        } label: {
          Label(
            req.status == .waitingHost ? "Dispatch now" : "Retry", image: req.status == .waitingHost ? .play : .refresh)
        }
        .disabled(!host.state.isConnected || busy)
      }
      if req.status.isWorking || req.status == .waitingHost {
        Button(role: .destructive) {
          cancelWorkRequest(req)
        } label: {
          Label("Cancel request", image: .stopCircle)
        }
        .destructiveMenuIcon()
        .disabled(!host.state.isConnected || busy)
      }
    }
  }

  private func detachWorkRequest(_ req: BotRequest) {
    guard let sid = req.sessionId else { return }
    busyRequestIds.insert(req.id)
    rowErrors[req.id] = nil
    Task {
      do {
        let ok = try await host.detachBotSessionThrowing(sid)
        if ok {
          detachedSessionIds.insert(sid)
          app.toast = Toast(message: String(localized: "Moved to regular sessions")) {}
        } else {
          rowErrors[req.id] = String(localized: "This session is no longer managed by the Bot.")
        }
      } catch {
        rowErrors[req.id] = host.words(for: error)
      }
      busyRequestIds.remove(req.id)
    }
  }

  private func retryWorkRequest(_ req: BotRequest) {
    busyRequestIds.insert(req.id)
    rowErrors[req.id] = nil
    Task {
      do {
        let updated = try await host.retryBotRequest(req.id)
        if updated.status == .failed, let err = updated.error, !err.isEmpty {
          rowErrors[req.id] = err
        }
      } catch {
        rowErrors[req.id] = host.words(for: error)
      }
      busyRequestIds.remove(req.id)
    }
  }

  private func cancelWorkRequest(_ req: BotRequest) {
    busyRequestIds.insert(req.id)
    rowErrors[req.id] = nil
    Task {
      await host.cancelBotRequest(req.id)
      busyRequestIds.remove(req.id)
    }
  }

  // MARK: - 分段 2 · Files（帧 10）

  private var filesTab: some View {
    let list = workspaceList
    let entries = list?.entries ?? []
    let displayPath =
      list?.displayPath.isEmpty == false
      ? (list?.displayPath ?? "")
      : "bots/\(liveBot.handle.isEmpty ? liveBot.id : liveBot.handle)/workspace"

    return VStack(spacing: 0) {
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          HStack(spacing: 8) {
            HStack(spacing: 4) {
              Text("Bot workspace")
                .font(Typography.scaled(12.5, .semibold, relativeTo: .footnote))
                .foregroundStyle(Palette.ink3)
              Text("^[\(entries.count) item](inflect: true)")
                .font(Typography.scaled(12, relativeTo: .caption))
                .foregroundStyle(Palette.faint)
                .monospacedDigit()
            }
            Spacer(minLength: 6)
            Text(verbatim: displayPath)
              .font(Typography.mono(11, relativeTo: .caption2))
              .foregroundStyle(Palette.faint)
              .lineLimit(1)
              .truncationMode(.head)
          }
          .padding(.horizontal, 20)
          .padding(.top, 6)
          .padding(.bottom, 6)

          // 子目录面包屑返回条
          if !workspacePath.isEmpty {
            HStack(spacing: 8) {
              Button {
                navigateUpWorkspace()
              } label: {
                HStack(spacing: 4) {
                  Image(icon: .chevronLeft).font(Typography.icon(12, .semibold))
                  Text("Back")
                }
                .font(Typography.scaled(13, .medium, relativeTo: .footnote))
                .foregroundStyle(Palette.primaryInk)
              }
              .buttonStyle(.plain)

              Text(verbatim: "/\(workspacePath)")
                .font(Typography.mono(12, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
                .truncationMode(.head)
              Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
          }

          if workspaceLoading && list == nil {
            HStack {
              Spacer()
              ProgressView()
              Spacer()
            }
            .padding(.vertical, 28)
            .hairlineCard(radius: 18)
            .padding(.horizontal, 16)
          } else if let workspaceError {
            VStack(alignment: .leading, spacing: 8) {
              Text(verbatim: workspaceError)
                .font(Typography.facts)
                .foregroundStyle(Palette.danger)
              Button("Try again") { Task { await loadWorkspace(path: workspacePath) } }
                .buttonStyle(.secondary(.small))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hairlineCard(radius: 18)
            .padding(.horizontal, 16)
          } else if entries.isEmpty {
            VStack(spacing: 6) {
              Text("Workspace is empty")
                .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
              Text("Drafts, reports, and channel attachments saved by \(liveBot.name) appear here.")
                .font(Typography.facts)
                .foregroundStyle(Palette.ink3)
                .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.vertical, 24)
            .hairlineCard(radius: 18)
            .padding(.horizontal, 16)
          } else {
            VStack(spacing: 0) {
              ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                workspaceEntryRow(entry)
                  .overlay(alignment: .top) {
                    if index > 0 {
                      Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, 55)
                    }
                  }
              }
            }
            .hairlineCard(radius: 18)
            .padding(.horizontal, 16)
          }

          sheetSection(title: "Storage & isolation")
          VStack(spacing: 0) {
            kvRow(first: true, key: "Host location") {
              Text(verbatim: host.displayName).foregroundStyle(Palette.ink3)
            }
            kvRow(first: false, key: "Workspace size") {
              Text(verbatim: BotDisplay.formatBytes(list?.totalBytes ?? 0))
                .foregroundStyle(Palette.ink3)
                .monospacedDigit()
            }
            kvRow(first: false, key: "Write policy") {
              Text("Bot scratch only")
                .foregroundStyle(Palette.success)
                .fontWeight(.medium)
            }
          }
          .hairlineCard(radius: 18)
          .padding(.horizontal, 16)

          if let bannerMessage {
            Text(verbatim: bannerMessage)
              .font(Typography.facts)
              .foregroundStyle(Palette.ink2)
              .padding(.horizontal, 20)
              .padding(.top, 10)
          }

          Text(
            "Private scratch space for drafts, summaries, and channel attachments. Project code is still modified only through scoped work sessions."
          )
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .lineSpacing(2)
          .padding(.horizontal, 20)
          .padding(.top, 10)
        }
        .padding(.bottom, 20)
      }
      .scrollIndicators(.hidden)
      .refreshable { await loadWorkspace(path: workspacePath) }

      SheetFooter(line: true) {
        Button {
          revealWorkspace()
        } label: {
          if revealing {
            ProgressView().controlSize(.mini)
          } else {
            Label("Reveal on \(host.displayName)", image: .external)
          }
        }
        .buttonStyle(.secondary(.regular, fill: true))
        .disabled(!host.state.isConnected || revealing)

        Button {
          confirmingClean = true
        } label: {
          if cleaning {
            ProgressView().controlSize(.mini)
          } else {
            Label("Clean temp", image: .trash)
          }
        }
        .buttonStyle(.quiet(.regular))
        .disabled(!host.state.isConnected || cleaning)
      }
    }
  }

  private func workspaceEntryRow(_ entry: BotWorkspaceEntry) -> some View {
    let isFolder = entry.kind == .folder
    let isDoc = entry.name.hasSuffix(".md") || entry.name.hasSuffix(".txt")
    return Button {
      if isFolder {
        workspacePath = entry.path
        Task { await loadWorkspace(path: entry.path) }
      } else {
        previewEntry = entry
      }
    } label: {
      HStack(spacing: 11) {
        Image(icon: isFolder ? .folder : .file)
          .font(Typography.icon(15))
          .foregroundStyle(isFolder ? Palette.folder : (isDoc ? Palette.primaryInk : Palette.ink2))
          .frame(width: 30, height: 30)
          .background(
            (isFolder || isDoc) ? Palette.primaryBg : Palette.subtle,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
          )

        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(verbatim: entry.name)
              .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            if isFolder, let count = entry.itemCount {
              BotMiniTag(verbatim: "\(count)")
            }
          }
          HStack(spacing: 5) {
            if isFolder {
              if let count = entry.itemCount {
                Text("^[\(count) item](inflect: true)")
              } else {
                Text("Folder")
              }
            } else {
              Text(verbatim: BotDisplay.formatBytes(entry.size)).monospacedDigit()
            }
            if entry.updatedAt > 0 {
              Text(verbatim: "·")
              Text("Updated \(RelativeTime.short(entry.updatedAt, now: .now))")
            }
          }
          .font(Typography.scaled(12.5, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        Image(icon: .chevronRight).font(Typography.icon(13)).foregroundStyle(Palette.faint)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .frame(minHeight: 56)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  // MARK: - 分段 3 · Channels & Routines（帧 11）

  private var channelsTab: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        sheetSection(title: "Bound channels", count: host.botChannels.count)

        if host.botChannels.isEmpty {
          VStack(alignment: .leading, spacing: 5) {
            Text("No channel plugins installed")
              .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
            Text(
              "Install Bot channel plugins from the Kettu Marketplace on \(host.displayName) to connect external messaging or event platforms."
            )
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
            .fixedSize(horizontal: false, vertical: true)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(14)
          .hairlineCard(radius: 18)
          .padding(.horizontal, 16)
        } else {
          BotChannelsGroupCard(
            items: host.botChannels.map { .init(host: host, channel: $0) },
            bot: liveBot,
            onSelect: { _, channel in selectedChannel = channel }
          )
          .padding(.horizontal, 16)
        }

        sheetSection(title: "Bound routines", count: boundRoutines.count) {
          Button("Open routines") {
            dismiss()
            app.open(.routines(hostId: host.id))
          }
          .font(Typography.scaled(12.5, .medium, relativeTo: .footnote))
          .foregroundStyle(Palette.primaryInk)
          .buttonStyle(.plain)
        }

        if !routinesLoaded && host.state.isConnected {
          HStack {
            Spacer()
            ProgressView().controlSize(.small)
            Spacer()
          }
          .padding(.vertical, 18)
          .hairlineCard(radius: 18)
          .padding(.horizontal, 16)
        } else if boundRoutines.isEmpty {
          VStack(alignment: .leading, spacing: 4) {
            Text("No routines bound to \(liveBot.name)")
              .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink)
            Text("Scheduled routines assigned to this Bot will run with its role and report here.")
              .font(Typography.facts)
              .foregroundStyle(Palette.ink3)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(14)
          .hairlineCard(radius: 18)
          .padding(.horizontal, 16)
        } else {
          VStack(spacing: 0) {
            ForEach(Array(boundRoutines.enumerated()), id: \.element.id) { index, routine in
              routineRow(routine)
                .overlay(alignment: .top) {
                  if index > 0 {
                    Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, 55)
                  }
                }
            }
          }
          .hairlineCard(radius: 18)
          .padding(.horizontal, 16)
        }

        Text(
          "Tap any channel row to edit reply mode, pairing codes, summon handles, and allowed scopes. Approvals always stay inside Tutti."
        )
        .font(Typography.scaled(12, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
        .lineSpacing(2)
        .padding(.horizontal, 20)
        .padding(.top, 12)
      }
      .padding(.bottom, 28)
    }
    .scrollIndicators(.hidden)
    .refreshable {
      await host.refreshBotChannels()
      await loadBoundRoutines()
    }
  }

  private func routineRow(_ routine: Routine) -> some View {
    let schedule = RoutineFormat.words(routine.schedule, short: true)
    let project = routine.projectPath.map { host.projectName($0) }
    let detail = [schedule, project].compactMap { $0 }.joined(separator: " · ")

    return HStack(spacing: 11) {
      Image(icon: .clock)
        .font(Typography.icon(15))
        .foregroundStyle(Palette.ink2)
        .frame(width: 30, height: 30)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: routine.name)
          .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Text(verbatim: detail)
          .font(Typography.scaled(12.5, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      Toggle(
        "Routine enabled",
        isOn: Binding(
          get: { routine.enabled },
          set: { next in toggleRoutine(routine, enabled: next) }
        )
      )
      .labelsHidden()
      .toggleStyle(.soft)
      .disabled(!host.state.isConnected)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .frame(minHeight: 56)
  }

  // MARK: - 分段 4 · Details（帧 12）

  private var detailsTab: some View {
    let roleLines = liveBot.roleMarkdown
      .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
      .count
    let hasRole = !liveBot.roleMarkdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

    return ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        sheetSection(title: "Status & limits")
        VStack(spacing: 0) {
          kvRow(first: true, key: "Active") {
            Toggle(
              "Active",
              isOn: Binding(
                get: { !liveBot.paused },
                set: { host.setBotPaused(liveBot.id, paused: !$0) }
              )
            )
            .labelsHidden()
            .toggleStyle(.soft)
            .disabled(!host.state.isConnected)
          }
          kvRow(first: false, key: "Today's dispatches") {
            Text(
              verbatim: liveBot.limits.maxDaily.map { "\(liveBot.todayCount) / \($0)" }
                ?? "\(liveBot.todayCount)"
            )
            .foregroundStyle(Palette.ink3)
            .monospacedDigit()
          }
          kvRow(first: false, key: liveBot.limits.maxConcurrent == nil ? "Running" : "Concurrent ceiling") {
            Text(
              verbatim: liveBot.limits.maxConcurrent.map { "\(liveBot.activeCount) / \($0)" }
                ?? "\(liveBot.activeCount)"
            )
            .foregroundStyle(Palette.ink3)
            .monospacedDigit()
          }
          Button {
            editorOpen = true
          } label: {
            kvRow(first: false, key: "Permission ceiling") {
              HStack(spacing: 4) {
                Text(verbatim: BotDisplay.permissionCeilingLabel(liveBot.scope.level))
                  .foregroundStyle(Palette.ink)
                Image(icon: .chevronRight).font(Typography.icon(12)).foregroundStyle(Palette.faint)
              }
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
        .hairlineCard(radius: 18)
        .padding(.horizontal, 16)

        sheetSection(title: "Scope & instructions")
        VStack(spacing: 0) {
          Button {
            projectsSheetOpen = true
          } label: {
            kvRow(first: true, key: "Managed projects") {
              HStack(spacing: 4) {
                Text(
                  verbatim: liveBot.targets.isEmpty
                    ? String(localized: "Any project") : String(localized: "\(liveBot.targets.count) selected")
                )
                .foregroundStyle(Palette.ink)
                Image(icon: .chevronRight).font(Typography.icon(12)).foregroundStyle(Palette.faint)
              }
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)

          Button {
            editorOpen = true
          } label: {
            kvRow(first: false, key: "Default model") {
              HStack(spacing: 4) {
                Text(verbatim: resolvedModelDisplay)
                  .foregroundStyle(Palette.ink)
                  .lineLimit(1)
                Image(icon: .chevronRight).font(Typography.icon(12)).foregroundStyle(Palette.faint)
              }
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)

          Button {
            roleEditorOpen = true
          } label: {
            kvRow(first: false, key: "ROLE.md") {
              HStack(spacing: 4) {
                Text(hasRole ? "^[\(roleLines) line](inflect: true)" : "Empty")
                  .foregroundStyle(Palette.ink3)
                  .monospacedDigit()
                Image(icon: .chevronRight).font(Typography.icon(12)).foregroundStyle(Palette.faint)
              }
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)

          kvRow(first: false, key: "Bot memories") {
            Text("^[\(liveBot.memoryCount) entry](inflect: true)")
              .foregroundStyle(Palette.ink3)
              .monospacedDigit()
          }
        }
        .hairlineCard(radius: 18)
        .padding(.horizontal, 16)

        sheetSection(title: "Thread & maintenance")
        VStack(spacing: 8) {
          Button {
            confirmingResetMain = true
          } label: {
            Label("Start fresh main thread", image: .refresh)
          }
          .buttonStyle(.secondary(.large, fill: true))
          .disabled(!host.state.isConnected || maintenanceBusy)

          Button {
            confirmingDelete = true
          } label: {
            Label("Delete Bot", image: .trash)
          }
          .buttonStyle(.danger(.large, fill: true))
          .disabled(!host.state.isConnected || maintenanceBusy)
        }
        .padding(.horizontal, 16)
      }
      .padding(.bottom, 28)
    }
    .scrollIndicators(.hidden)
  }

  private var resolvedModelDisplay: String {
    if let model = liveBot.model, !model.isEmpty {
      if let options = host.agentOptions.first(where: { $0.agentId == liveBot.agentId }),
        let choice = options.config.first(where: { $0.category == .model })?.choices?.first(where: { $0.value == model }
        )
      {
        return choice.name
      }
      return model
    }
    return host.agentName(liveBot.agentId)
  }

  // MARK: - 布局小件与动作

  private func sheetSection(title: LocalizedStringKey, count: Int? = nil) -> some View {
    sheetSection(title: title, count: count) { EmptyView() }
  }

  private func sheetSection<Trail: View>(
    title: LocalizedStringKey, count: Int? = nil, @ViewBuilder trail: () -> Trail
  ) -> some View {
    HStack(spacing: 6) {
      HStack(spacing: 4) {
        Text(title)
          .font(Typography.scaled(12.5, .semibold, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
        if let count {
          Text(count, format: .number)
            .font(Typography.scaled(12, relativeTo: .caption))
            .foregroundStyle(Palette.faint)
            .monospacedDigit()
        }
      }
      Spacer(minLength: 4)
      trail()
    }
    .padding(.horizontal, 20)
    .padding(.top, 14)
    .padding(.bottom, 6)
  }

  private func kvRow<Value: View>(first: Bool, key: LocalizedStringKey, @ViewBuilder value: () -> Value) -> some View {
    HStack(spacing: 12) {
      Text(key)
        .font(Typography.scaled(14.5, relativeTo: .callout))
        .foregroundStyle(Palette.ink)
      Spacer(minLength: 8)
      value()
        .font(Typography.scaled(13.5, relativeTo: .subheadline))
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .frame(minHeight: 46)
    .overlay(alignment: .top) {
      if !first {
        Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, 14)
      }
    }
  }

  private func archiveDone() {
    archivingDone = true
    Task {
      await host.archiveDoneBotRequests(liveBot.id)
      archivingDone = false
    }
  }

  private func loadWorkspace(path: String) async {
    guard host.state.isConnected else { return }
    workspaceLoading = true
    workspaceError = nil
    do {
      workspaceList = try await host.botWorkspaceList(liveBot.id, path: path.isEmpty ? nil : path)
    } catch {
      workspaceError = host.words(for: error)
    }
    workspaceLoading = false
  }

  private func navigateUpWorkspace() {
    let parent = (workspacePath as NSString).deletingLastPathComponent
    workspacePath = (parent == "." || parent == "/") ? "" : parent
    Task { await loadWorkspace(path: workspacePath) }
  }

  private func revealWorkspace() {
    revealing = true
    bannerMessage = nil
    Task {
      defer { revealing = false }
      let ok =
        (try? await host.botWorkspaceReveal(liveBot.id, path: workspacePath.isEmpty ? nil : workspacePath)) ?? false
      bannerMessage =
        ok
        ? String(localized: "Opened workspace on \(host.displayName)")
        : String(localized: "Could not reveal workspace on \(host.displayName)")
    }
  }

  private func cleanWorkspace() {
    cleaning = true
    bannerMessage = nil
    Task {
      defer { cleaning = false }
      do {
        let removed = try await host.botWorkspaceClean(liveBot.id, path: workspacePath.isEmpty ? nil : workspacePath)
        let removedText = BotDisplay.pluralized(removed, singular: "file", plural: "files")
        bannerMessage =
          removed > 0
          ? String(localized: "Removed \(removedText)")
          : String(localized: "No temporary files to clean")
        await loadWorkspace(path: workspacePath)
      } catch {
        bannerMessage = host.words(for: error)
      }
    }
  }

  private func loadBoundRoutines() async {
    guard host.state.isConnected else {
      routinesLoaded = true
      return
    }
    if let list = try? await host.client.routines() {
      routines = list.routines
    }
    routinesLoaded = true
  }

  private func toggleRoutine(_ routine: Routine, enabled: Bool) {
    Task {
      if let updated = try? await host.client.updateRoutine(routine.id, [.enabled(enabled)]) {
        if let idx = routines.firstIndex(where: { $0.id == updated.id }) {
          routines[idx] = updated
        }
      }
    }
  }

  private func performResetMain() {
    maintenanceBusy = true
    Task {
      defer { maintenanceBusy = false }
      if let updated = try? await host.resetBotMain(liveBot.id) {
        onResetMain?(updated)
        dismiss()
      }
    }
  }

  private func performDelete(keepSessions: Bool) {
    maintenanceBusy = true
    Task {
      defer { maintenanceBusy = false }
      do {
        try await host.deleteBot(liveBot.id, keepSessions: keepSessions)
        dismiss()
        onDeleted?()
      } catch {
        host.actionError = host.words(for: error)
      }
    }
  }
}

// MARK: - Bot 工作域文件预览 Sheet

private struct BotWorkspaceFilePreviewSheet: View {
  let host: HostModel
  let botId: String
  let entry: BotWorkspaceEntry

  @State private var fileContent: BotWorkspaceFileContent?
  @State private var loading = true
  @State private var errorMessage: String?
  @State private var copied = false

  @State private var binaryLoading = false
  @State private var previewImage: UIImage?
  @State private var quickLookURL: URL?
  @State private var downloadedFile: URL?
  @State private var downloading = false
  @State private var downloadProgress: Double?
  @State private var downloadError: String?
  @State private var sharingFile: SharedFileItem?
  @State private var viewingMedia: MediaTarget?

  private var workspacePath: String? {
    let trimmed = fileContent?.workspacePath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return trimmed.isEmpty ? nil : trimmed
  }

  private var effectiveMediaKind: MediaKind? {
    if let kind = fileContent?.mediaFile?.kind { return kind }
    if let kind = FilePath.mediaKind(entry.path) { return kind }
    if FilePath.isDocument(entry.path) { return .document }
    return nil
  }

  private var mediaItem: MediaItem? {
    guard let workspacePath else { return nil }
    return MediaItem(path: entry.path, projectPath: workspacePath, sessionId: nil)
  }

  var body: some View {
    VStack(spacing: 0) {
      SheetHeader(
        title: Text(verbatim: entry.name),
        note: Text(verbatim: "\(BotDisplay.formatBytes(entry.size)) · \(entry.path)")
      )

      Group {
        if loading {
          ProgressView()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let errorMessage {
          ContentUnavailableView("Couldn't read file", image: .alert, description: Text(verbatim: errorMessage))
        } else if let fileContent {
          if fileContent.binary {
            binaryPreviewBody(fileContent)
          } else {
            ScrollView {
              VStack(alignment: .leading, spacing: 10) {
                if fileContent.truncated {
                  Text("Showing a preview of the beginning of this file.")
                    .font(Typography.facts)
                    .foregroundStyle(Palette.ink3)
                }
                Text(verbatim: fileContent.content)
                  .font(Typography.mono(13, relativeTo: .footnote))
                  .foregroundStyle(Palette.ink)
                  .textSelection(.enabled)
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .padding(14)
                  .background(Palette.codeBlock, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                  .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
              }
              .padding(.horizontal, 16)
              .padding(.bottom, 24)
            }
          }
        }
      }

      footerBar
    }
    .kettuSheet(desk: true)
    .presentationDetents([.medium, .large])
    .fullScreenCover(item: $viewingMedia) { target in
      MediaViewer(host: host, items: target.items, start: target.index)
    }
    .sheet(item: $sharingFile) { item in
      ActivityShareSheet(url: item.url)
        .ignoresSafeArea()
    }
    .onDisappear {
      cleanupDownloadedFile()
    }
    .task {
      do {
        let loaded = try await host.botWorkspaceRead(botId, path: entry.path)
        fileContent = loaded
        loading = false
        if loaded.binary {
          await prepareBinaryPreview(loaded)
        }
      } catch {
        errorMessage = host.words(for: error)
        loading = false
      }
    }
  }

  @ViewBuilder
  private func binaryPreviewBody(_ content: BotWorkspaceFileContent) -> some View {
    if binaryLoading {
      ProgressView()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else if let previewImage {
      ScrollView {
        VStack(spacing: 12) {
          Button {
            if let item = mediaItem {
              viewingMedia = MediaTarget(items: [item], index: 0)
            }
          } label: {
            Image(uiImage: previewImage)
              .resizable()
              .scaledToFit()
              .frame(maxWidth: .infinity)
              .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                  .strokeBorder(Palette.line, lineWidth: 0.5)
              )
          }
          .buttonStyle(.plain)
          if let downloadError {
            Text(verbatim: downloadError)
              .font(Typography.facts)
              .foregroundStyle(Palette.dangerStrong)
          }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 24)
      }
    } else if let quickLookURL {
      QuickLookPreview(url: quickLookURL)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      let icon: ImageResource =
        switch effectiveMediaKind {
        case .image: .image
        case .video: .video
        case .audio: .music
        case .document: .pdf
        case .other, nil: .file
        }
      VStack(spacing: 12) {
        Spacer(minLength: 0)
        Image(icon: icon)
          .font(Typography.icon(38))
          .foregroundStyle(Palette.ink3)
        Text(verbatim: entry.name)
          .font(Typography.scaled(16, .semibold, relativeTo: .headline))
          .foregroundStyle(Palette.ink)
          .multilineTextAlignment(.center)
          .lineLimit(2)
        if workspacePath != nil {
          Text(
            effectiveMediaKind == .video || effectiveMediaKind == .image
              ? "Open in the full-screen viewer or download to share."
              : "Download this file to preview or open it in another app."
          )
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
          .multilineTextAlignment(.center)
        } else {
          Text("Reveal this file on \(host.displayName) to open it with a desktop app.")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
            .multilineTextAlignment(.center)
        }
        if let downloadError {
          Text(verbatim: downloadError)
            .font(Typography.facts)
            .foregroundStyle(Palette.dangerStrong)
            .multilineTextAlignment(.center)
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 24)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  @ViewBuilder
  private var footerBar: some View {
    if let fileContent {
      if fileContent.binary {
        if workspacePath != nil || host.state.isConnected {
          SheetFooter(line: true) {
            if let item = mediaItem, effectiveMediaKind == .video || effectiveMediaKind == .image {
              Button {
                viewingMedia = MediaTarget(items: [item], index: 0)
              } label: {
                Label("Open in viewer", image: .expand)
              }
              .buttonStyle(.primary(.regular, fill: true))
              .disabled(!host.state.isConnected)
            }
            if workspacePath != nil {
              Button {
                Task { await downloadAndShare() }
              } label: {
                if downloading {
                  HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    if let progress = downloadProgress {
                      Text(verbatim: "\(Int(progress * 100))%")
                        .monospacedDigit()
                    }
                  }
                } else {
                  Label("Download & Share", image: .share)
                }
              }
              .buttonStyle(.secondary(.regular, fill: true))
              .disabled(!host.state.isConnected || downloading)
            }
            Button {
              Task { _ = try? await host.botWorkspaceReveal(botId, path: entry.path) }
            } label: {
              Label("Reveal", image: .external)
            }
            .buttonStyle(.quiet(.regular))
            .disabled(!host.state.isConnected)
          }
        }
      } else if !fileContent.content.isEmpty {
        SheetFooter(line: true) {
          Button {
            UIPasteboard.general.string = fileContent.content
            copied = true
            Task {
              try? await Task.sleep(for: .seconds(1.5))
              copied = false
            }
          } label: {
            Label(copied ? "Copied" : "Copy text", image: copied ? .check : .copy)
          }
          .buttonStyle(.secondary(.regular, fill: true))

          Button {
            Task { _ = try? await host.botWorkspaceReveal(botId, path: entry.path) }
          } label: {
            Label("Reveal", image: .external)
          }
          .buttonStyle(.quiet(.regular))
          .disabled(!host.state.isConnected)
        }
      }
    }
  }

  private func prepareBinaryPreview(_ content: BotWorkspaceFileContent) async {
    guard let root = workspacePath else { return }
    let kind = effectiveMediaKind
    let size = content.mediaFile?.size ?? Int(content.size)
    guard size <= 64 * 1024 * 1024 else { return }

    switch kind {
    case .image:
      binaryLoading = true
      defer { binaryLoading = false }
      if let url = await fetchBinaryToTemp(projectPath: root, expectedSize: size),
        let data = try? Data(contentsOf: url),
        let decoded = UIImage(data: data)
      {
        downloadedFile = url
        previewImage = decoded
      }
    case .document, .audio:
      binaryLoading = true
      defer { binaryLoading = false }
      if let url = await fetchBinaryToTemp(projectPath: root, expectedSize: size) {
        downloadedFile = url
        quickLookURL = url
      }
    case .video, .other, nil:
      break
    }
  }

  private func fetchBinaryToTemp(projectPath: String, expectedSize: Int) async -> URL? {
    if let downloaded = try? await host.client.downloadFileToTemp(path: entry.path, projectPath: projectPath) {
      return downloaded.url
    }
    let reader = MediaRangeReader(client: host.client, projectPath: projectPath, path: entry.path)
    var data = Data()
    let targetSize = max(expectedSize, 1)
    while data.count < targetSize {
      guard
        case .granted(_, _, let got, let bytes) = try? await reader.read(
          offset: data.count, length: 2 * 1024 * 1024),
        got > 0
      else { break }
      data.append(bytes)
    }
    guard !data.isEmpty else { return nil }
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "kettu-bot-preview-\(UUID().uuidString)", directoryHint: .isDirectory)
    guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else {
      return nil
    }
    let url = folder.appending(path: FilePath.name(entry.path))
    guard (try? data.write(to: url)) != nil else { return nil }
    return url
  }

  private func downloadAndShare() async {
    guard let root = workspacePath else { return }
    if let existing = downloadedFile, FileManager.default.fileExists(atPath: existing.path) {
      sharingFile = SharedFileItem(url: existing, name: entry.name)
      return
    }
    downloading = true
    downloadProgress = 0
    downloadError = nil
    defer {
      downloading = false
      downloadProgress = nil
    }
    do {
      let downloaded = try await host.client.downloadFileToTemp(
        path: entry.path, projectPath: root
      ) { received, total in
        guard total > 0 else { return }
        let ratio = min(1, Double(received) / Double(total))
        Task { @MainActor in self.downloadProgress = ratio }
      }
      cleanupDownloadedFile()
      downloadedFile = downloaded.url
      sharingFile = SharedFileItem(url: downloaded.url, name: downloaded.name)
    } catch {
      downloadError = host.words(for: error)
    }
  }

  private func cleanupDownloadedFile() {
    guard let url = downloadedFile else { return }
    downloadedFile = nil
    let folder = url.deletingLastPathComponent()
    Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: folder) }
  }
}

// MARK: - ROLE.md 阅读 / 编辑 Sheet

private struct BotRoleEditorSheet: View {
  let host: HostModel
  let bot: BotView
  @Environment(\.dismiss) private var dismiss
  @State private var draft: String
  @State private var saving = false
  @State private var errorMessage: String?

  init(host: HostModel, bot: BotView) {
    self.host = host
    self.bot = bot
    _draft = State(initialValue: bot.roleMarkdown)
  }

  var body: some View {
    VStack(spacing: 0) {
      SheetHeader(
        title: Text("ROLE.md"),
        note: Text("Standing instructions for \(bot.name)")
      )

      VStack(spacing: 8) {
        TextEditor(text: $draft)
          .font(Typography.mono(13.5, relativeTo: .footnote))
          .foregroundStyle(Palette.ink)
          .scrollContentBackground(.hidden)
          .padding(10)
          .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
          .padding(.horizontal, 16)

        if let errorMessage {
          Text(verbatim: errorMessage)
            .font(Typography.facts)
            .foregroundStyle(Palette.danger)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .padding(.bottom, 8)

      SheetFooter(line: true) {
        Button {
          save()
        } label: {
          if saving {
            ProgressView().controlSize(.small)
          } else {
            Text("Save ROLE.md")
          }
        }
        .buttonStyle(.primary(.large, fill: true))
        .disabled(saving || !host.state.isConnected)
      }
    }
    .kettuSheet(desk: true)
    .presentationDetents([.large])
  }

  private func save() {
    saving = true
    errorMessage = nil
    Task {
      do {
        _ = try await host.updateBot(bot.id, changes: BotChanges(roleMarkdown: draft))
        dismiss()
      } catch {
        errorMessage = host.words(for: error)
      }
      saving = false
    }
  }
}
