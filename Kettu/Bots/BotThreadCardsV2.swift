import KettuKit
import SwiftUI

// Bot v2 全部新增会话内卡片、事件行与只读工作会话底栏：
// - BotReceiptCard（轻回执）
// - BotDeliveryCard（代码交付三态）
// - BotNoticeCard（仅主人可见外部触发通知）
// - BotEventLine（暂停/恢复事件行）
// - BotTargetAccessCard / BotTargetAccessLine（就地放行项目/文件夹/整台电脑）
// - BotSshAccessCard / BotSshAccessLine（就地放行托管 SSH 服务器）
// - BotChannelReplyCard / BotChannelReplyLine（群回帖审核 + 编辑 Sheet）
// - BotWorkRequestCard（工作会话上报到主对话的权限卡）
// - BotWorkReadOnlyBar（只读工作会话底栏：Stop / Tell <Bot> / Copy as mine）

// MARK: - 1. 轻回执卡（bot_receipt）

struct BotReceiptCard: View {
  let entry: BotReceiptEntry
  let model: SessionModel

  @Environment(AppModel.self) private var app
  @Environment(\.horizontalSizeClass) private var sizeClass

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Image(icon: .taskDaily)
          .font(Typography.icon(14, .medium))
          .foregroundStyle(Palette.primaryInk)
        Text(
          entry.jobs.count == 1
            ? String(localized: "Dispatched 1 task")
            : String(localized: "Dispatched \(entry.jobs.count) tasks")
        )
        .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
        .foregroundStyle(Palette.ink2)
        Spacer()
      }

      VStack(spacing: 6) {
        ForEach(entry.jobs) { job in
          let live = model.host.botRequests.first { $0.id == job.requestId }
          let status = live?.status ?? job.status
          let badge = BotV2Labels.requestStatusLabel(status)
          let targetHostId = live?.targetHostId ?? job.targetHostId
          let sessionId = live?.sessionId ?? job.sessionId

          Button {
            if let sid = sessionId {
              let targetHost = targetHostId.flatMap { app.host($0) } ?? (targetHostId == nil ? model.host : nil)
              if let targetHost {
                app.open(SessionRef(hostId: targetHost.id, sessionId: sid), regular: sizeClass == .regular)
              }
            } else {
              app.open(.botPanel(BotPanelRoute(hostId: model.host.id, botId: entry.botId, tab: .tasks)))
            }
          } label: {
            HStack(spacing: 9) {
              if status == .running {
                DotMatrix(phase: .chase, size: 12, tint: Palette.online)
              } else if status == .waitingUser || status == .approvalTimeout {
                Circle().fill(Palette.attDot).frame(width: 7, height: 7)
              } else {
                AgentMark(job.agentId, size: 14)
              }

              VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: job.title.isEmpty ? job.projectName : job.title)
                  .font(Typography.scaled(14, .medium, relativeTo: .callout))
                  .foregroundStyle(Palette.ink)
                  .lineLimit(1)
                HStack(spacing: 5) {
                  Text(verbatim: job.workspace == true ? String(localized: "Bot workspace") : job.projectName)
                  if !job.targetHostName.isEmpty {
                    Text(verbatim: "· \(job.targetHostName)")
                  }
                  if let branch = job.branch, !branch.isEmpty {
                    Text(verbatim: "· \(branch)")
                  }
                }
                .font(Typography.scaled(11.5, relativeTo: .caption2))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
              }

              Spacer(minLength: 4)

              Text(verbatim: badge.text)
                .font(Typography.scaled(10.5, .semibold, relativeTo: .caption2))
                .foregroundStyle(badge.ink)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 2)
                .background(badge.tint, in: Capsule())

              if sessionId != nil {
                Image(icon: .chevronRight).font(Typography.icon(11)).foregroundStyle(.tertiary)
              }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
          }
          .buttonStyle(.plain)
        }
      }
    }
    .padding(12)
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
    }
  }
}

// MARK: - 2. 代码交付三态卡（bot_delivery）

struct BotDeliveryCard: View {
  let entry: BotDeliveryEntry
  let model: SessionModel

  @Environment(AppModel.self) private var app
  @Environment(\.horizontalSizeClass) private var sizeClass
  @State private var busy = false
  @State private var failure: String?

  private var liveDelivery: BotDelivery {
    model.host.botRequests.first { $0.id == entry.requestId }?.delivery ?? entry.delivery
  }

  var body: some View {
    let delivery = liveDelivery
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Image(icon: .pr)
          .font(Typography.icon(15, .medium))
          .foregroundStyle(delivery.awaitsChoice || delivery.isUnfinished ? Palette.att : Palette.primaryInk)
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: entry.title.isEmpty ? entry.projectName : entry.title)
            .font(Typography.scaled(14.5, .semibold, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          Text(verbatim: entry.projectName)
            .font(Typography.scaled(12, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
        }
        Spacer(minLength: 4)
        if let sid = entry.sessionId {
          Button("Session") {
            let targetHost =
              entry.targetHostId.flatMap { app.host($0) } ?? (entry.targetHostId == nil ? model.host : nil)
            if let targetHost {
              app.open(SessionRef(hostId: targetHost.id, sessionId: sid), regular: sizeClass == .regular)
            }
          }
          .font(Typography.scaled(12, .semibold, relativeTo: .caption))
          .foregroundStyle(Palette.primaryInk)
          .buttonStyle(.plain)
        }
      }

      BotDeliveryDetailBlock(
        delivery: delivery,
        branch: entry.branch,
        busy: busy,
        disabled: !model.host.state.isConnected,
        onAction: { action in
          busy = true
          Task {
            defer { busy = false }
            do {
              _ = try await model.host.botDeliveryAction(requestId: entry.requestId, action: action)
            } catch {
              failure = model.host.words(for: error)
            }
          }
        }
      )
    }
    .padding(13)
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .strokeBorder(delivery.awaitsChoice || delivery.isUnfinished ? Palette.attRing : Palette.line, lineWidth: 0.7)
    }
    .failureAlert($failure)
  }
}

// MARK: - 3. 仅主人可见外部通知卡（bot_notice）

struct BotNoticeCard: View {
  let entry: BotNoticeEntry
  let model: SessionModel

  @Environment(AppModel.self) private var app
  @Environment(\.horizontalSizeClass) private var sizeClass

  var body: some View {
    let live = model.host.botRequests.first { $0.id == entry.requestId }
    let status = live?.status ?? entry.job.status
    let badge = BotV2Labels.requestStatusLabel(status)

    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        BotSourceBadge(kind: entry.sourceKind, label: entry.sourceLabel, compact: true)
        if let sender = entry.senderLabel, !sender.isEmpty {
          Text(verbatim: sender)
            .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
            .foregroundStyle(Palette.ink2)
            .lineLimit(1)
        }
        Spacer(minLength: 4)
        Text("Visible only to you")
          .font(Typography.scaled(11, relativeTo: .caption2))
          .foregroundStyle(Palette.ink3)
      }

      if !entry.asked.isEmpty {
        Text(verbatim: entry.asked)
          .font(Typography.scaled(13.5, relativeTo: .footnote))
          .foregroundStyle(Palette.ink)
          .lineLimit(3)
      }

      Button {
        let sid = live?.sessionId ?? entry.job.sessionId
        if let sid {
          let targetHost =
            (live?.targetHostId ?? entry.job.targetHostId).flatMap { app.host($0) }
            ?? ((live?.targetHostId ?? entry.job.targetHostId) == nil ? model.host : nil)
          if let targetHost {
            app.open(SessionRef(hostId: targetHost.id, sessionId: sid), regular: sizeClass == .regular)
          }
        }
      } label: {
        HStack(spacing: 8) {
          if status == .running {
            DotMatrix(phase: .chase, size: 11, tint: Palette.online)
          } else {
            Image(icon: .taskDaily).font(Typography.icon(13)).foregroundStyle(Palette.ink2)
          }
          Text(verbatim: entry.job.title.isEmpty ? entry.job.projectName : entry.job.title)
            .font(Typography.scaled(13, .medium, relativeTo: .footnote))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          Spacer()
          Text(verbatim: badge.text)
            .font(Typography.scaled(10.5, .semibold, relativeTo: .caption2))
            .foregroundStyle(badge.ink)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2)
            .background(badge.tint, in: Capsule())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      }
      .buttonStyle(.plain)
    }
    .padding(12)
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
    }
  }
}

// MARK: - 4. 暂停/恢复事件行（bot_event）

struct BotEventLine: View {
  let entry: BotEventEntry

  var body: some View {
    HStack(spacing: 8) {
      Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
      HStack(spacing: 5) {
        Image(icon: entry.event == .paused ? .pause : .play)
          .font(Typography.icon(11.5))
          .foregroundStyle(Palette.ink3)
        Text(
          entry.event == .paused
            ? String(localized: "\(entry.botName) paused")
            : String(localized: "\(entry.botName) resumed")
        )
        .font(Typography.scaled(12, .medium, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
        if entry.at > 0 {
          Text(verbatim: "· \(BotV2Labels.relativeTime(entry.at))")
            .font(Typography.scaled(11.5, relativeTo: .caption2))
            .foregroundStyle(Palette.faint)
        }
      }
      .fixedSize()
      Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
    }
    .padding(.vertical, 4)
  }
}

// MARK: - 5. 就地放行项目/文件夹/整台电脑卡片（bot_target_access）

struct BotTargetAccessCard: View {
  let entry: BotTargetAccessEntry
  let model: SessionModel

  @Environment(\.answersInDock) private var answersInDock
  @State private var chosenLevel: BotGrantLevel
  @State private var busy = false
  @State private var failure: String?

  init(entry: BotTargetAccessEntry, model: SessionModel) {
    self.entry = entry
    self.model = model
    _chosenLevel = State(initialValue: entry.requestedLevel)
  }

  private var targetLabel: String {
    if let name = entry.requestedProjectName, !name.isEmpty { return name }
    if let path = entry.requestedProjectPath, !path.isEmpty { return SessionLocationInfo.lastPathComponent(path) }
    return entry.hostName
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Image(icon: entry.registerProjectOnly ? .folderAdd : (entry.requestedProjectPath == nil ? .computer : .folder))
          .font(Typography.icon(17))
          .foregroundStyle(Palette.att)
        VStack(alignment: .leading, spacing: 2) {
          if entry.registerProjectOnly {
            Text("Register \(targetLabel) as project")
              .font(Typography.scaled(14.5, .semibold, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
            Text(verbatim: "\(entry.hostName) · \(String(localized: "Register folder as project"))")
              .font(Typography.scaled(12, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
          } else {
            Text("\(entry.botName) asks for \(targetLabel)")
              .font(Typography.scaled(14.5, .semibold, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
            Text(
              verbatim:
                "\(entry.hostName) · \(entry.requestedFolder == true ? String(localized: "Folder") : entry.requestedProjectPath == nil ? String(localized: "Whole computer") : String(localized: "Project"))"
            )
            .font(Typography.scaled(12, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
          }
        }
        Spacer()
        if !entry.registerProjectOnly {
          BotGrantLevelPill(level: chosenLevel, compact: true)
        }
      }

      if !entry.reason.isEmpty {
        Text(verbatim: entry.reason)
          .font(Typography.scaled(13.5, relativeTo: .footnote))
          .foregroundStyle(Palette.ink2)
      }

      if !answersInDock {
        if entry.registerProjectOnly {
          HStack(spacing: 8) {
            Button("Register folder as project") {
              answer(.allowPermanent, registerProject: true)
            }
            .buttonStyle(.primary(.regular, fill: true))
            .disabled(busy || !model.host.state.isConnected)

            Button("Deny") {
              answer(.decline)
            }
            .buttonStyle(.quiet(.regular, fill: true))
            .disabled(busy || !model.host.state.isConnected)
          }
        } else {
          // Allow downgrading the granted permission level inline (never above the requested level).
          let allowedLevels = BotGrantLevel.upTo(entry.requestedLevel)
          if allowedLevels.count > 1 {
            Menu {
              ForEach(allowedLevels, id: \.self) { lvl in
                Button {
                  chosenLevel = lvl
                } label: {
                  if chosenLevel == lvl {
                    Label(BotV2Labels.grantLevelTitle(lvl), image: .check)
                  } else {
                    Text(verbatim: BotV2Labels.grantLevelTitle(lvl))
                  }
                }
              }
            } label: {
              HStack(spacing: 5) {
                Text("Grant level:")
                  .foregroundStyle(Palette.ink3)
                Text(verbatim: BotV2Labels.grantLevelTitle(chosenLevel))
                  .fontWeight(.medium)
                  .foregroundStyle(Palette.ink)
                Image(icon: .chevronDown).font(Typography.icon(10, .semibold)).foregroundStyle(Palette.ink3)
              }
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .padding(.horizontal, 10)
              .padding(.vertical, 6)
              .background(Palette.subtle, in: Capsule())
            }
            .menuOrder(.fixed)
          }

          VStack(spacing: 8) {
            if entry.canPromoteLocalFolderToProject {
              Button {
                answer(.allowPermanent, registerProject: true)
              } label: {
                Label("Add as project & allow", image: .folderAdd)
                  .frame(maxWidth: .infinity)
              }
              .buttonStyle(.primary(.regular, fill: true))
              .disabled(busy || !model.host.state.isConnected)
            }

            HStack(spacing: 8) {
              Button("Just this once") {
                answer(.allowOnce)
              }
              .buttonStyle(.secondary(.regular, fill: true))
              .disabled(busy || !model.host.state.isConnected)

              Button(entry.requestedFolder == true ? "Add folder to grants" : "Add to grants") {
                answer(.allowPermanent)
              }
              .buttonStyle(.secondary(.regular, fill: true))
              .disabled(busy || !model.host.state.isConnected)

              Button("Deny") {
                answer(.decline)
              }
              .buttonStyle(.quiet(.regular, fill: true))
              .disabled(busy || !model.host.state.isConnected)
            }
          }
        }
      }
    }
    .padding(13)
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.attRing, lineWidth: 0.8)
    }
    .failureAlert($failure)
  }

  private func answer(_ decision: BotTargetAccessDecision, registerProject: Bool? = nil) {
    busy = true
    let mode: BotHostProjectMode? = entry.requestedProjectPath == nil ? .allProjects : .selectedProjects
    let paths: [String]? = entry.requestedProjectPath.map { [$0] }
    Task {
      defer { busy = false }
      do {
        try await model.host.answerBotTargetAccess(
          model.id, entryId: entry.id, decision: decision,
          projectMode: decision == .decline ? nil : mode,
          projectPaths: decision == .decline ? nil : paths,
          level: decision == .decline ? nil : chosenLevel,
          registerProject: decision == .allowPermanent ? registerProject : nil
        )
      } catch {
        failure = model.host.words(for: error)
      }
    }
  }
}

struct BotTargetAccessLine: View {
  let entry: BotTargetAccessEntry

  var body: some View {
    let target = entry.requestedProjectName ?? entry.hostName
    let text: String =
      switch entry.outcome {
      case .allowed(let permanent, _, _, let lvl, let promotedProject):
        if promotedProject {
          String(
            localized:
              "Added \(target) as project & authorized (\(BotV2Labels.grantLevelShort(lvl ?? entry.requestedLevel)))")
        } else if permanent {
          String(localized: "Added \(target) to grants (\(BotV2Labels.grantLevelShort(lvl ?? entry.requestedLevel)))")
        } else {
          String(localized: "Allowed \(target) once (\(BotV2Labels.grantLevelShort(lvl ?? entry.requestedLevel)))")
        }
      case .declined: String(localized: "Denied access to \(target)")
      case .expired: String(localized: "Access request for \(target) expired")
      case .ended, nil: String(localized: "Access request for \(target) ended")
      }
    HStack(spacing: 6) {
      Image(icon: .shield).font(Typography.icon(13)).foregroundStyle(Palette.ink3)
      Text(verbatim: text)
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
      Spacer()
    }
    .padding(.vertical, 3)
  }
}

// MARK: - 6. 就地放行托管 SSH 卡片（bot_ssh_access）

struct BotSshAccessCard: View {
  let entry: BotSshAccessEntry
  let model: SessionModel

  @Environment(\.answersInDock) private var answersInDock
  @State private var chosenLevel: BotSshGrantLevel
  @State private var busy = false
  @State private var failure: String?

  init(entry: BotSshAccessEntry, model: SessionModel) {
    self.entry = entry
    self.model = model
    _chosenLevel = State(initialValue: entry.level)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Image(icon: .server)
          .font(Typography.icon(17))
          .foregroundStyle(entry.production ? Palette.danger : Palette.att)
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(verbatim: entry.alias.isEmpty ? entry.endpoint : entry.alias)
              .font(Typography.scaled(14.5, .semibold, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
            if entry.production {
              Text("Production")
                .font(Typography.scaled(10.5, .bold, relativeTo: .caption2))
                .foregroundStyle(Palette.danger)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Palette.dangerTint, in: Capsule())
            }
          }
          Text(verbatim: entry.endpoint)
            .font(Typography.mono(12, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
        }
        Spacer()
        BotSshLevelPill(level: chosenLevel)
      }

      if !entry.reason.isEmpty {
        Text(verbatim: entry.reason)
          .font(Typography.scaled(13.5, relativeTo: .footnote))
          .foregroundStyle(Palette.ink2)
      }

      if !answersInDock {
        if entry.level == .exec && entry.current == .none {
          Picker("SSH level", selection: $chosenLevel) {
            Text("Read-only").tag(BotSshGrantLevel.read)
            Text("Run commands").tag(BotSshGrantLevel.exec)
          }
          .pickerStyle(.segmented)
        }

        HStack(spacing: 8) {
          Button("Just this once") { answer(.allowOnce) }
            .buttonStyle(.secondary(.regular, fill: true))
            .disabled(busy || !model.host.state.isConnected)
          Button("Add to grants") { answer(.allowPermanent) }
            .buttonStyle(.secondary(.regular, fill: true))
            .disabled(busy || !model.host.state.isConnected)
          Button("Deny") { answer(.decline) }
            .buttonStyle(.quiet(.regular, fill: true))
            .disabled(busy || !model.host.state.isConnected)
        }
      }
    }
    .padding(13)
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .strokeBorder(entry.production ? Palette.danger.opacity(0.4) : Palette.attRing, lineWidth: 0.8)
    }
    .failureAlert($failure)
  }

  private func answer(_ decision: BotSshAccessDecision) {
    busy = true
    Task {
      defer { busy = false }
      do {
        try await model.host.client.answerBotSshAccess(
          model.id, entryId: entry.id, decision: decision,
          level: decision == .decline ? nil : chosenLevel
        )
      } catch {
        failure = model.host.words(for: error)
      }
    }
  }
}

struct BotSshAccessLine: View {
  let entry: BotSshAccessEntry

  var body: some View {
    let name = entry.alias.isEmpty ? entry.endpoint : entry.alias
    let text: String =
      switch entry.outcome {
      case .allowed(let permanent, let lvl):
        permanent
          ? String(localized: "Added SSH \(name) to grants (\(BotV2Labels.sshLevelTitle(lvl)))")
          : String(localized: "Allowed SSH \(name) once (\(BotV2Labels.sshLevelTitle(lvl)))")
      case .declined: String(localized: "Denied SSH access to \(name)")
      case .expired: String(localized: "SSH request for \(name) expired")
      case .ended, nil: String(localized: "SSH request for \(name) ended")
      }
    HStack(spacing: 6) {
      Image(icon: .server).font(Typography.icon(13)).foregroundStyle(Palette.ink3)
      Text(verbatim: text)
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
      Spacer()
    }
    .padding(.vertical, 3)
  }
}

// MARK: - 7. 群聊回帖审核卡片（bot_channel_reply）

struct BotChannelReplyCard: View {
  let entry: BotChannelReplyEntry
  let model: SessionModel

  @State private var editing = false
  @State private var editedBody = ""
  @State private var busy = false
  @State private var failure: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 7) {
        Image(icon: .reply).font(Typography.icon(15)).foregroundStyle(Palette.att)
        Text(
          entry.chatTitle.map { String(localized: "Reply to \($0)") }
            ?? String(localized: "Reply to \(entry.channelTitle)")
        )
        .font(Typography.scaled(14, .semibold, relativeTo: .callout))
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
        Spacer()
        BotMiniTag(verbatim: entry.channelTitle)
      }

      if let ask = entry.ask, !ask.text.isEmpty {
        HStack(spacing: 6) {
          Rectangle().fill(Palette.line).frame(width: 2)
          Text(verbatim: (ask.senderLabel.map { "\($0): " } ?? "") + ask.text)
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .lineLimit(2)
        }
      }

      Text(verbatim: entry.body)
        .font(Typography.scaled(14, relativeTo: .callout))
        .foregroundStyle(Palette.ink)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

      if let sendAs = entry.sendAs, !sendAs.isEmpty {
        Text("Will send as \(sendAs)")
          .font(Typography.scaled(11.5, relativeTo: .caption2))
          .foregroundStyle(Palette.ink3)
      }

      HStack(spacing: 8) {
        Button("Send") {
          submit(send: true, customText: nil)
        }
        .buttonStyle(.secondary(.regular, fill: true))
        .disabled(busy || !model.host.state.isConnected)

        Button("Edit") {
          editedBody = entry.body
          editing = true
        }
        .buttonStyle(.secondary(.regular, fill: true))
        .disabled(busy || !model.host.state.isConnected)

        Button("Keep in Tutti") {
          submit(send: false, customText: nil)
        }
        .buttonStyle(.quiet(.regular, fill: true))
        .disabled(busy || !model.host.state.isConnected)
      }
    }
    .padding(13)
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.attRing, lineWidth: 0.8)
    }
    .sheet(isPresented: $editing) {
      NavigationStack {
        Form {
          Section("Reply copy") {
            TextEditor(text: $editedBody)
              .frame(minHeight: 160)
          }
        }
        .navigationTitle("Edit before sending")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") { editing = false }
          }
          ToolbarItem(placement: .confirmationAction) {
            Button("Send") {
              editing = false
              submit(send: true, customText: editedBody)
            }
            .disabled(editedBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          }
        }
      }
      .presentationDetents([.medium, .large])
    }
    .failureAlert($failure)
  }

  private func submit(send: Bool, customText: String?) {
    busy = true
    Task {
      defer { busy = false }
      do {
        _ = try await model.host.answerBotChannelReply(
          botId: entry.botId, replyId: entry.replyId, sendToChannel: send, text: customText)
      } catch {
        failure = model.host.words(for: error)
      }
    }
  }
}

struct BotChannelReplyLine: View {
  let entry: BotChannelReplyEntry

  var body: some View {
    let whereName = entry.chatTitle ?? entry.channelTitle
    let text: String =
      switch entry.state {
      case .sent:
        entry.edited == true
          ? String(localized: "Edited & sent reply to \(whereName)")
          : String(localized: "Sent reply to \(whereName)")
      case .kept:
        String(localized: "Kept reply for \(whereName) in Kettu")
      case .failed:
        String(localized: "Failed to send reply to \(whereName): \(entry.error ?? "")")
      case .waiting:
        String(localized: "Waiting to send reply to \(whereName)")
      }
    HStack(spacing: 6) {
      Image(icon: entry.state == .failed ? .alert : .reply)
        .font(Typography.icon(13))
        .foregroundStyle(entry.state == .failed ? Palette.danger : Palette.ink3)
      Text(verbatim: text)
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(entry.state == .failed ? Palette.danger : Palette.ink3)
      Spacer()
    }
    .padding(.vertical, 3)
  }
}

// MARK: - 8. 工作会话上报权限卡（bot_work_request）

struct BotWorkRequestCard: View {
  let entry: BotWorkRequestEntry
  let model: SessionModel

  @Environment(AppModel.self) private var app
  @Environment(\.horizontalSizeClass) private var sizeClass
  @Environment(\.answersInDock) private var answersInDock
  @State private var answered = 0

  private var targetHost: HostModel {
    entry.workHostId.flatMap { app.host($0) } ?? model.host
  }

  /// 来源副标题：工作会话标题 + 所在主机名。
  private var sourceSubtitle: String {
    [entry.workSessionTitle, entry.workHostName]
      .compactMap { $0 }
      .filter { !$0.isEmpty }
      .joined(separator: " · ")
  }

  /// 展示在代码块中的摘要：优先使用原始命令/参数，缺失时回退到首个目标路径。
  private var subjectPreview: String? {
    if let raw = entry.rawInput, !raw.isEmpty { return raw }
    if let path = entry.locations.first?.path, !path.isEmpty { return path }
    return nil
  }

  private func openWorkSession() {
    app.open(
      SessionRef(hostId: targetHost.id, sessionId: entry.workSessionId),
      regular: sizeClass == .regular
    )
  }

  var body: some View {
    if entry.waits, let perm = entry.permission, usesNativeCompoundCard(perm) {
      let tool = entry.syntheticToolEntry
      VStack(alignment: .leading, spacing: 6) {
        escalatedSourceHeader
        if case .form(let server, let message, let fields) = perm.elicitation, ElicitationFormCard.draws(fields) {
          ElicitationFormCard(tool: tool, server: server, message: message, fields: fields, model: model)
        } else if case .url(let server, let message, let url) = perm.elicitation {
          ElicitationLinkCard(tool: tool, server: server, message: message, url: url, model: model)
        } else if perm.questions?.isEmpty == false {
          QuestionCard(tool: tool, model: model)
        } else if perm.plan != nil {
          PlanApprovalCard(tool: tool, model: model)
        }
      }
    } else {
      permissionSummaryCard
    }
  }

  /// 提问、计划与 MCP 表单/链接审批统一复用原生复合卡片，经由当前 Bot 对话的 `model.id` 提交。
  private func usesNativeCompoundCard(_ permission: PendingPermission) -> Bool {
    if case .form(_, _, let fields) = permission.elicitation, ElicitationFormCard.draws(fields) { return true }
    if case .url = permission.elicitation { return true }
    if permission.questions?.isEmpty == false { return true }
    if permission.plan != nil { return true }
    return false
  }

  private var escalatedSourceHeader: some View {
    HStack(spacing: 6) {
      AgentMark(entry.workAgentId, size: 14)
      Text(verbatim: sourceSubtitle.isEmpty ? entry.workSessionTitle : sourceSubtitle)
        .font(Typography.scaled(12, .medium, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
        .lineLimit(1)
      Spacer(minLength: 4)
      Button("Open", action: openWorkSession)
        .font(Typography.scaled(12, .semibold, relativeTo: .caption))
        .foregroundStyle(Palette.primaryInk)
        .buttonStyle(.plain)
    }
    .padding(.horizontal, 4)
  }

  private var permissionSummaryCard: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack(spacing: 7) {
        Image(icon: entry.waits ? .alert : .checkCircle)
          .font(Typography.icon(15))
          .foregroundStyle(entry.waits ? Palette.att : Palette.ink3)
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: entry.toolTitle.isEmpty ? entry.workSessionTitle : entry.toolTitle)
            .font(Typography.scaled(14.5, .semibold, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          if !sourceSubtitle.isEmpty {
            Text(verbatim: sourceSubtitle)
              .font(Typography.scaled(12, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
        }
        Spacer()
        Button("Open", action: openWorkSession)
          .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
          .foregroundStyle(Palette.primaryInk)
          .buttonStyle(.plain)
      }

      if let preview = subjectPreview {
        Text(verbatim: preview)
          .font(Typography.mono(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink2)
          .lineLimit(3)
          .padding(9)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(Palette.codeBlock, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
      }

      if let reason = entry.reason, !reason.isEmpty {
        Text(verbatim: reason)
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink2)
          .fixedSize(horizontal: false, vertical: true)
      }

      if let perm = entry.permission, entry.permissionResult == nil {
        if !answersInDock {
          let botMcpOption = perm.options.first { $0.id == kettuAllowBotMcpOptionId }
          let standardOptions = perm.options.filter { $0.id != kettuAllowBotMcpOptionId }
          VStack(spacing: 8) {
            if !standardOptions.isEmpty {
              HStack(spacing: 8) {
                ForEach(standardOptions.prefix(3)) { option in
                  Button {
                    answered += 1
                    model.answerer.permission(perm.requestId, option)
                  } label: {
                    Text(verbatim: workOptionLabel(option))
                  }
                  .buttonStyle(.secondary(.regular, fill: true))
                  .disabled(!model.host.state.isConnected)
                }
              }
            }
            if let botMcpOption {
              Button {
                answered += 1
                model.answerer.permission(perm.requestId, botMcpOption)
              } label: {
                Label("Always allow for this Bot", image: .bot)
                  .frame(maxWidth: .infinity)
              }
              .buttonStyle(.secondary(.regular, fill: true))
              .disabled(!model.host.state.isConnected)
            }
          }
        }
      } else if let res = entry.permissionResult {
        let label: String =
          switch res {
          case .answered(let optionId, let kind, let details):
            if details?.questions?.isEmpty == false {
              String(localized: "Answered")
            } else if optionId == kettuAllowBotMcpOptionId {
              String(localized: "Always allowed for this Bot")
            } else if optionId == kettuAllowSessionOptionId {
              String(localized: "Always allowed in this session")
            } else {
              kind.allows ? String(localized: "Allowed") : String(localized: "Declined")
            }
          case .cancelled: String(localized: "Cancelled")
          case .withdrawn: String(localized: "Withdrawn")
          }
        Text(verbatim: label)
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
      }
    }
    .padding(13)
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .strokeBorder(entry.waits ? Palette.attRing : Palette.line, lineWidth: 0.7)
    }
    .sensoryFeedback(.success, trigger: answered)
  }

  private func workOptionLabel(_ option: PendingPermission.Option) -> String {
    if option.id == kettuAllowBotMcpOptionId { return String(localized: "Always allow for this Bot") }
    if option.id == kettuAllowSessionOptionId { return String(localized: "Always allow in this session") }
    return option.name
  }
}

// MARK: - 8b. Direct In-Place Bot Work Approval & Legacy Restricted Fallback

/// Resolves the live `BotWorkApprovalRoute` and fallback-capable `RequestAnswerer` for a `bot_work` session.
struct BotWorkApprovalContext {
  let route: BotWorkApprovalRoute
  let answerer: RequestAnswerer
  let workRequest: BotRequest?
  let homeHost: HostModel
  let bot: BotView?
  let botName: String

  @MainActor
  static func resolve(model: SessionModel, app: AppModel) -> BotWorkApprovalContext {
    let botRef = model.summary?.bot ?? model.host.summary(model.id)?.bot
    let homeHost = botRef?.homeHostId.flatMap { app.host($0) } ?? model.host
    let bot = botRef.flatMap { homeHost.bot($0.botId) }
    let botName = bot?.name ?? botRef?.botName ?? String(localized: "Bot")
    let workRequest = BotWorkApprovalRouting.findWorkRequest(
      in: homeHost.botRequests, workSessionId: model.id, requestId: botRef?.requestId)
    let target = bot.map { BotWorkApprovalTarget.resolve(bot: $0, request: workRequest) }
    let botMainSessionId = target?.chatSessionId ?? bot?.mainSessionId ?? bot?.defaultChat?.sessionId

    let route = BotWorkApprovalRouting.resolveRoute(
      workHostId: model.host.id,
      workSessionId: model.id,
      workRequest: workRequest,
      botHomeHostId: homeHost.id,
      botHomeHostOnline: homeHost.state.isConnected,
      botMainSessionId: botMainSessionId,
      botsLoaded: true,
      directRestrictedByHost: model.botWorkDirectRestricted
    )

    let answerer: RequestAnswerer
    if case .direct(let targetHostId, let targetSessionId, let fallbackHostId, let fallbackSessionId) = route {
      let targetHost = app.host(targetHostId) ?? model.host
      let fallbackHost = fallbackHostId.flatMap { app.host($0) }
      answerer = RequestAnswerer(
        host: targetHost,
        sessionId: targetSessionId,
        fallbackHost: fallbackHost,
        fallbackSessionId: fallbackSessionId,
        failed: { [weak model] in model?.fail($0) },
        onRestricted: { [weak model] in model?.botWorkDirectRestricted = true }
      )
    } else {
      answerer = model.answerer
    }

    return BotWorkApprovalContext(
      route: route, answerer: answerer, workRequest: workRequest,
      homeHost: homeHost, bot: bot, botName: botName)
  }
}

/// Renders pending permissions, questions, plan approvals, and MCP elicitations directly in place
/// inside `bot_work` sessions, falling back cleanly when the Bot is still handling internally or
/// when an older host rejects direct approval with `restricted`.
struct BotWorkPermissionEntryView: View {
  let tool: ToolEntry
  let model: SessionModel

  @Environment(AppModel.self) private var app

  var body: some View {
    let context = BotWorkApprovalContext.resolve(model: model, app: app)
    switch context.route {
    case .direct:
      Group {
        if case .form(let server, let message, let fields) = tool.permission?.elicitation,
          ElicitationFormCard.draws(fields)
        {
          ElicitationFormCard(tool: tool, server: server, message: message, fields: fields, model: model)
        } else if case .url(let server, let message, let url) = tool.permission?.elicitation {
          ElicitationLinkCard(tool: tool, server: server, message: message, url: url, model: model)
        } else if tool.permission?.questions?.isEmpty == false {
          QuestionCard(tool: tool, model: model)
        } else if tool.permission?.plan != nil {
          PlanApprovalCard(tool: tool, model: model)
        } else {
          PermissionCard(tool: tool, model: model)
        }
      }
      .environment(\.requestAnswerer, context.answerer)

    case .fallbackBanner:
      BotWorkReadOnlyPermissionCard(tool: tool, model: model, forceFallbackBanner: true)

    case .botHandling:
      BotWorkReadOnlyPermissionCard(tool: tool, model: model, forceFallbackBanner: false)
    }
  }
}

/// Status or fallback card shown inside `bot_work` when the Bot is still handling a request
/// internally or when an older host requires answering inside the Bot chat.
struct BotWorkReadOnlyPermissionCard: View {
  let tool: ToolEntry
  let model: SessionModel
  var forceFallbackBanner: Bool = false

  @Environment(AppModel.self) private var app

  private var botRef: BotSessionRef? {
    model.host.summary(model.id)?.bot
  }

  private var homeHost: HostModel {
    botRef?.homeHostId.flatMap { app.host($0) } ?? model.host
  }

  private var bot: BotView? {
    botRef.flatMap { homeHost.bot($0.botId) }
  }

  private var botName: String {
    bot?.name ?? botRef?.botName ?? String(localized: "Bot")
  }

  private var workRequest: BotRequest? {
    BotWorkApprovalRouting.findWorkRequest(
      in: homeHost.botRequests, workSessionId: model.id, requestId: botRef?.requestId)
  }

  private var escalated: Bool {
    forceFallbackBanner || workRequest?.status == .waitingUser || workRequest?.status == .approvalTimeout
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack(spacing: 8) {
        if escalated {
          Image(icon: .alert)
            .font(Typography.icon(15))
            .foregroundStyle(Palette.att)
        } else {
          DotMatrix(phase: .chase, size: 12, tint: Palette.att)
        }

        VStack(alignment: .leading, spacing: 2) {
          if forceFallbackBanner {
            Text("Answer in Bot chat")
              .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
              .foregroundStyle(Palette.ink)
          } else if escalated {
            Text("Waiting for your approval")
              .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
              .foregroundStyle(Palette.ink)
          } else {
            Text("Waiting for \(botName)")
              .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
              .foregroundStyle(Palette.ink)
          }
          if !tool.title.isEmpty {
            Text(verbatim: tool.title)
              .font(Typography.scaled(12, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .lineLimit(2)
          }
        }
        Spacer(minLength: 0)
      }

      if escalated, let botId = botRef?.botId {
        Button {
          let targetChatId = bot.map { BotWorkApprovalTarget.resolve(bot: $0, request: workRequest).chatId } ?? "main"
          app.open(.botChat(BotChatRoute(hostId: homeHost.id, botId: botId, chatId: targetChatId)))
        } label: {
          Label(
            forceFallbackBanner
              ? String(localized: "Answer in Bot chat")
              : String(localized: "Open \(botName)"),
            image: .external
          )
          .frame(maxWidth: .infinity)
        }
        .buttonStyle(.secondary(.regular, fill: true))
      }
    }
    .padding(12)
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 15, style: .continuous)
        .strokeBorder(escalated ? Palette.attRing : Palette.line, lineWidth: 0.7)
    }
  }
}

// MARK: - 9. Bot Watch-Only Work Session Bar (Stop / Tell <Bot> / Copy as mine)

struct BotWorkReadOnlyBar: View {
  let model: SessionModel
  let session: SessionView

  @Environment(AppModel.self) private var app
  @Environment(\.horizontalSizeClass) private var sizeClass
  @State private var confirmCopy = false
  @State private var copying = false
  @State private var failure: String?

  private var botRef: BotSessionRef? {
    model.host.summary(model.id)?.bot
  }

  private var homeHost: HostModel {
    botRef?.homeHostId.flatMap { app.host($0) } ?? model.host
  }

  private var bot: BotView? {
    botRef.flatMap { homeHost.bot($0.botId) }
  }

  private var botName: String {
    bot?.name ?? botRef?.botName ?? String(localized: "Bot")
  }

  private var workRequest: BotRequest? {
    BotWorkApprovalRouting.findWorkRequest(
      in: homeHost.botRequests, workSessionId: model.id, requestId: botRef?.requestId)
  }

  private var executionLevel: BotGrantLevel? {
    BotWorkApprovalRouting.executionLevel(
      agentId: session.agentId, request: workRequest, config: model.config)
  }

  private var isRunning: Bool {
    session.status == .running || session.status == .starting || session.status == .awaitingPermission
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .top, spacing: 8) {
        if let bot {
          BotAvatarView(
            avatar: bot.avatar, size: 22, status: bot.status, host: homeHost, botId: bot.id,
            fallbackName: bot.name, ground: Palette.card
          )
          .padding(.top, 1)
        } else {
          Image(icon: .bot).font(Typography.icon(16)).foregroundStyle(Palette.ink2)
            .padding(.top, 1)
        }
        VStack(alignment: .leading, spacing: 2) {
          Text(
            isRunning
              ? String(localized: "\(botName) is running this session · Watch-only")
              : String(localized: "\(botName) ran this session · Watch-only")
          )
          .font(Typography.scaled(13, .semibold, relativeTo: .footnote))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
          Text("You can only watch here. Guide the Bot in chat or copy this session to take over.")
            .font(Typography.scaled(11.5, relativeTo: .caption2))
            .foregroundStyle(Palette.ink3)
            .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        HStack(spacing: 6) {
          if let executionLevel {
            let isFull = executionLevel == .full
            Text(
              isRunning
                ? String(localized: "Runs at \(BotV2Labels.grantLevelShort(executionLevel))")
                : String(localized: "Ran at \(BotV2Labels.grantLevelShort(executionLevel))")
            )
            .font(Typography.scaled(10.5, .semibold, relativeTo: .caption2))
            .foregroundStyle(isFull ? Palette.dangerStrong : Palette.ink2)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(isFull ? Palette.dangerTint : Palette.subtle, in: Capsule())
            .fixedSize()
          }
          if isRunning {
            DotMatrix(phase: .chase, size: 11, tint: Palette.online)
          }
        }
        .padding(.top, 1)
      }

      HStack(spacing: 8) {
        if isRunning {
          Button {
            model.stop()
          } label: {
            Label("Stop", image: .stop)
          }
          .buttonStyle(.secondary(.regular))
          .disabled(!model.host.state.isConnected)
        }

        if let botId = botRef?.botId {
          Button {
            let quote = "Regarding \"\(session.title ?? model.id)\": "
            let chatId = resolveSourceChatId(botId: botId)
            app.open(.botChat(BotChatRoute(hostId: homeHost.id, botId: botId, chatId: chatId, draftQuote: quote)))
          } label: {
            Label("Tell \(botName)", image: .chat)
              .frame(maxWidth: .infinity)
          }
          .buttonStyle(.secondary(.regular, fill: true))
        }

        Button {
          confirmCopy = true
        } label: {
          if copying {
            DotMatrix(phase: .chase, size: 14, tint: Palette.ink2)
          } else {
            Label("Copy as mine", image: .copy)
          }
        }
        .buttonStyle(.quiet(.regular))
        .disabled(copying || !model.host.state.isConnected)
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .kettuGlass(in: shape, fallback: .tray)
    .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
    .padding(.horizontal, 12)
    .padding(.bottom, 8)
    .alert("Copy as your own session?", isPresented: $confirmCopy) {
      Button("Copy as mine") { copyAsMine() }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(
        isRunning
          ? "This stops \(botName)’s run here and copies the full conversation into a new session you control."
          : "This copies the full conversation into a new session you control in this project."
      )
    }
    .failureAlert($failure)
  }

  private func resolveSourceChatId(botId: String) -> String {
    guard let bot = homeHost.bot(botId) else { return "main" }
    if let reqId = botRef?.requestId,
      let req = homeHost.botRequests.first(where: { $0.id == reqId }),
      let sid = req.source.sessionId,
      let matched = bot.chat(forSessionId: sid), !matched.archived
    {
      return matched.id
    }
    return bot.defaultChat?.id ?? "main"
  }

  private func copyAsMine() {
    copying = true
    Task {
      defer { copying = false }
      do {
        let result = try await model.host.copyBotWorkAsMySession(model.id)
        let destHostId = result.hostId ?? model.host.id
        app.open(SessionRef(hostId: destHostId, sessionId: result.session.id), regular: sizeClass == .regular)
      } catch {
        failure = model.host.words(for: error)
      }
    }
  }
}
