import KettuKit
import SwiftUI

/// Bot page (Desktop 12-08 A·V layout):
/// - Centered profile header (64pt avatar, Name + `@handle`, live status line, ROLE.md first sentence);
/// - Full-width segmented control (`Tasks | Memory | Files`) with fox-orange counts only for items waiting on you;
/// - Compact segment preview with summary row pushing the full page;
/// - Chats list (`Main chat`, your chats, `Channels`, `Archived chats` pushing dedicated page);
/// - Bottom `"New chat with <Bot>"` bar (or paused / offline read-only bar).
struct BotPage: View {
  let host: HostModel
  let botId: String

  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss

  @State private var segment: BotPanelRoute.Tab = .tasks
  @State private var space: BotSpaceList?
  @State private var creatingChat = false
  @State private var showArchived = false
  @State private var showPausedCalls = false
  @State private var showQuickDispatch = false
  @State private var addingMemory = false
  @State private var selectedTask: BotRequest?
  @State private var selectedMemoryEntry: MemoryEntry?
  @State private var selectedFile: BotWorkspaceEntry?
  @State private var renameTarget: BotChat?
  @State private var renameDraft = ""
  @State private var deleteTarget: BotChat?
  @State private var actionFailure: String?

  private var bot: BotView? { host.bot(botId) }
  private var online: Bool { host.state.isConnected }

  private var allRequests: [BotRequest] {
    BotRequest.groupedAttempts(host.requests(forBot: botId)).rows.filter { $0.archivedAt == nil }
  }

  private var waitingTasksCount: Int {
    guard let bot else { return 0 }
    let reqWait = allRequests.count {
      $0.status == .waitingUser || ($0.status == .delivered && $0.awaitsDeliveryAction)
    }
    return max(bot.needsYouCount, reqWait) + (bot.channelReplies?.count ?? 0) + (bot.grantAsks?.count ?? 0)
  }

  private var activeTasksCount: Int {
    guard let bot else { return 0 }
    let reqRun = allRequests.count { $0.status == .running || $0.status == .queued || $0.status == .received }
    return max(bot.activeCount, reqRun)
  }

  private var memoryProposalCount: Int {
    host.botMemoryProposals[botId]?.count ?? 0
  }

  var body: some View {
    Group {
      if let bot {
        content(bot)
      } else {
        ContentUnavailableView(
          "Bot not found",
          image: .bot,
          description: Text("This Bot was removed or its computer is not available.")
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.app)
      }
    }
    .failureAlert($actionFailure)
    .task(id: "\(host.id)/\(botId)/\(online)") {
      guard online else { return }
      async let spaceRes = try? host.botSpaceList(botId)
      async let proposals: Void = host.refreshBotMemoryProposals(botId)
      space = await spaceRes
      _ = await proposals
    }
    .trackBotVisibility(host: host, botId: botId)
  }

  private func content(_ bot: BotView) -> some View {
    let chats = bot.allChats
    let openChats = chats.filter { !$0.archived }
    let defaultChat = bot.defaultChat
    let userChats =
      chats
      .filter { $0.kind != .channel && !$0.archived && $0.id != defaultChat?.id }
      .sorted { $0.updatedAt > $1.updatedAt }
    let channelChats =
      chats
      .filter { $0.kind == .channel && !$0.archived }
      .sorted { $0.updatedAt > $1.updatedAt }
    let archivedChats = chats.filter(\.archived)

    let canDismiss: (BotChat) -> Bool = { chat in
      chat.sessionId != nil || openChats.count > 1
    }

    let personalChatsCount = (defaultChat != nil ? 1 : 0) + userChats.count

    return List {
      Group {
        // 1. Centered Bot A·V Profile Header
        BotAVProfileHeader(
          host: host,
          bot: bot,
          waitingCount: waitingTasksCount,
          activeCount: activeTasksCount
        )

        // 2. Offline / Paused status banner
        if !online {
          offlineBanner
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        } else if bot.paused {
          pausedBanner(bot)
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }

        // 3. Full-width segmented control (Tasks | Memory | Files) in its own fixed-height row
        // so preview height changes never re-measure or flash the sliding bar cell.
        BotAVSegmentedBar(
          selection: $segment,
          waitingTasksCount: waitingTasksCount,
          memoryProposalCount: memoryProposalCount
        )
        .padding(.horizontal, 16)
        .padding(.bottom, 12)

        // 4. Compact preview for the active segment
        BotAVSegmentPreview(
          host: host,
          bot: bot,
          tab: segment,
          space: space,
          onOpenPanel: { tab in
            app.open(.botPanel(BotPanelRoute(hostId: host.id, botId: bot.id, tab: tab)))
          },
          onOpenTask: { req in
            selectedTask = req
          },
          onOpenChat: { chatId in
            app.open(.botChat(BotChatRoute(hostId: host.id, botId: bot.id, chatId: chatId)))
          },
          onOpenMemoryEntry: { entry in
            selectedMemoryEntry = entry
          },
          onAddMemory: { addingMemory = true },
          onOpenFile: { entry in
            selectedFile = entry
          },
          onAddFile: {
            app.open(.botPanel(BotPanelRoute(hostId: host.id, botId: bot.id, tab: .space)))
          },
          onOpenPausedCalls: { showPausedCalls = true },
          onFailure: { actionFailure = $0 }
        )
        .padding(.horizontal, 16)
        .padding(.bottom, 8)

        // 4. Chats section (Main chat + your chats)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text("Chats")
            .font(Typography.section)
            .foregroundStyle(Palette.ink2)
          Text(personalChatsCount, format: .number)
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
            .monospacedDigit()
          Text(verbatim: "·")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
          Text("One shared memory")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
          Spacer(minLength: 8)
          if online && !bot.paused {
            Button {
              startNewChat(bot)
            } label: {
              HStack(spacing: 3) {
                Image(icon: .plus).font(Typography.icon(11, .semibold))
                Text("New")
              }
              .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
              .foregroundStyle(Palette.primaryInk)
            }
            .buttonStyle(.plain)
            .disabled(creatingChat)
          }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 4)

        if let defaultChat {
          let dismissable = canDismiss(defaultChat)
          chatRow(defaultChat, bot: bot, isDefault: true, canDismiss: dismissable)
            .id(defaultChat.id)
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
              if dismissable && online {
                Button {
                  archiveChat(defaultChat, bot: bot)
                } label: {
                  Label(
                    defaultChat.sessionId == nil ? "Close" : "Archive",
                    image: defaultChat.sessionId == nil ? .close : .archive)
                }
                .tint(Palette.ink3)
              }
            }
        }

        ForEach(userChats) { chat in
          let dismissable = canDismiss(chat)
          chatRow(chat, bot: bot, isDefault: false, canDismiss: dismissable)
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
              if dismissable && online {
                Button {
                  archiveChat(chat, bot: bot)
                } label: {
                  Label(
                    chat.sessionId == nil ? "Close" : "Archive",
                    image: chat.sessionId == nil ? .close : .archive)
                }
                .tint(Palette.ink3)
              }
            }
        }

        // 5. Channels (external DM/Group chats)
        if !channelChats.isEmpty {
          SectionTitle(text: Text("Channels"), count: channelChats.count) { EmptyView() }
          ForEach(channelChats) { chat in
            chatRow(chat, bot: bot, isDefault: false, canDismiss: true)
              .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                if online {
                  Button {
                    archiveChat(chat, bot: bot)
                  } label: {
                    Label("Archive", image: .archive)
                  }
                  .tint(Palette.ink3)
                }
              }
          }
        }

        // 6. Archived chats entry pushing dedicated page
        if !archivedChats.isEmpty {
          archivedSectionRow(count: archivedChats.count)
        }
      }
      .plainRow()
    }
    .environment(\.defaultMinListRowHeight, 0)
    .plainList()
    .kettuAnchoredBottomBar(extraBottomMargin: 24) { bottomBar(bot) }
    .navigationBarTitleDisplayMode(.inline)
    .toolbar { toolbar(bot) }
    .navigationDestination(isPresented: $showArchived) {
      BotArchivedChatsView(host: host, botId: bot.id)
    }
    .navigationDestination(item: $selectedTask) { req in
      BotTaskDetailView(host: host, bot: bot, requestId: req.id)
    }
    .navigationDestination(item: $selectedMemoryEntry) { entry in
      BotMemoryEntryView(host: host, bot: bot, entryId: entry.id)
    }
    .navigationDestination(item: $selectedFile) { entry in
      BotSpaceFilePreview(host: host, bot: bot, entry: entry)
    }
    .sheet(isPresented: $showPausedCalls) {
      BotPausedCallsSheet(bot: bot)
    }
    .sheet(isPresented: $showQuickDispatch) {
      BotQuickDispatchSheet(host: host, bot: bot) { _ in
        showQuickDispatch = false
      }
    }
    .sheet(isPresented: $addingMemory) {
      NavigationStack {
        MemoryEntryPage(host: host, scope: .bot(bot.id), id: nil)
      }
    }
    .alert(
      "Rename chat",
      isPresented: Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })
    ) {
      TextField("Chat title", text: $renameDraft)
      Button("Cancel", role: .cancel) { renameTarget = nil }
      Button("Save") {
        if let target = renameTarget {
          let title = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
          renameTarget = nil
          if !title.isEmpty { renameChat(target, bot: bot, title: title) }
        }
      }
    }
    .alert(
      deleteTarget.map { String(localized: "Delete “\(chatTitle($0, bot: bot, isDefault: bot.isDefaultChat($0)))”?") }
        ?? "",
      isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }),
      presenting: deleteTarget
    ) { target in
      Button("Delete permanently", role: .destructive) {
        deleteTarget = nil
        deleteChat(target, bot: bot)
      }
      if !target.archived {
        Button("Archive instead") {
          deleteTarget = nil
          archiveChat(target, bot: bot)
        }
      }
      Button("Cancel", role: .cancel) { deleteTarget = nil }
    } message: { _ in
      Text(
        "This permanently deletes all messages in this chat and cannot be undone. \(bot.name)'s memory, workspace, grants and running work sessions are not affected."
      )
    }
  }

  // MARK: - Navigation Bar

  @ToolbarContentBuilder
  private func toolbar(_ bot: BotView) -> some ToolbarContent {
    ToolbarItem(placement: .topBarTrailing) {
      Menu {
        Button {
          startNewChat(bot)
        } label: {
          Label("New chat", image: .chatAdd)
        }
        .disabled(!online || creatingChat || bot.paused)

        Button {
          showQuickDispatch = true
        } label: {
          Label("Quick dispatch…", image: .bolt)
        }
        .disabled(!online || bot.paused)

        Divider()

        Button {
          host.setBotPaused(bot.id, paused: !bot.paused)
        } label: {
          Label(bot.paused ? "Resume \(bot.name)" : "Pause \(bot.name)", image: bot.paused ? .play : .pause)
        }
        .disabled(!online)
      } label: {
        Image(icon: .more)
      }
      .menuOrder(.fixed)
      .accessibilityLabel("Bot options")
    }

    ToolbarItem(placement: .topBarTrailing) {
      Button {
        app.open(.botSettings(BotSettingsRoute(hostId: host.id, botId: bot.id, tab: .brain)))
      } label: {
        Image(icon: .settings)
      }
      .accessibilityLabel("Bot settings")
    }
  }

  // MARK: - Status Banners

  private var offlineBanner: some View {
    HStack(spacing: 10) {
      Image(icon: .wifiOff)
        .font(Typography.icon(16))
        .foregroundStyle(Palette.warning)
      VStack(alignment: .leading, spacing: 2) {
        Text("\(host.displayName) is offline")
          .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
          .foregroundStyle(Palette.ink)
        Text("Cached chats and files are read-only until it reconnects.")
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink2)
      }
      Spacer(minLength: 0)
    }
    .padding(12)
    .background(Palette.warningTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.warning.opacity(0.25), lineWidth: 0.5)
    }
  }

  private func pausedBanner(_ bot: BotView) -> some View {
    let callsCount = bot.pausedCalls?.count ?? 0
    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 10) {
        Image(icon: .pause)
          .font(Typography.icon(15, .semibold))
          .foregroundStyle(Palette.ink2)
        VStack(alignment: .leading, spacing: 2) {
          Text("\(bot.name) is paused")
            .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
            .foregroundStyle(Palette.ink)
          Text(
            activeTasksCount > 0
              ? String(
                localized:
                  "It takes no new work; the ^[\(activeTasksCount) job](inflect: true) in hand finish as usual.")
              : String(localized: "It takes no new work from chats, channels, webhooks, or Routines until resumed.")
          )
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink2)
        }
        Spacer(minLength: 8)
        Button("Resume") {
          host.setBotPaused(bot.id, paused: false)
        }
        .font(Typography.scaled(13, .semibold, relativeTo: .footnote))
        .foregroundStyle(Palette.primaryInk)
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(Palette.primaryBg, in: Capsule())
        .buttonStyle(.plain)
      }

      if callsCount > 0 {
        Button {
          showPausedCalls = true
        } label: {
          HStack(spacing: 4) {
            Text("^[\(callsCount) call](inflect: true) turned away while paused")
              .font(Typography.scaled(12, .medium, relativeTo: .caption))
            Image(icon: .chevronRight).font(Typography.icon(10.5, .semibold))
          }
          .foregroundStyle(Palette.primaryInk)
        }
        .buttonStyle(.plain)
        .padding(.leading, 25)
      }
    }
    .padding(12)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
    }
  }

  // MARK: - Chat Rows

  private func chatRow(
    _ chat: BotChat, bot: BotView, isDefault: Bool, canDismiss: Bool
  ) -> some View {
    let summary = chat.sessionId.flatMap { host.summary($0) }
    let isRunning = summary?.status == .running || summary?.status == .starting
    let replyWaits = (bot.channelReplies ?? []).count { $0.chatId == chat.id }
    let askWaits = (bot.grantAsks ?? []).count { $0.sessionId == chat.sessionId }
    let needsYou = replyWaits > 0 || askWaits > 0 || (summary?.waits == true)
    let ceiling = bot.chatCeiling(for: chat)
    let channelMeta = chat.channel.flatMap { ch in host.botChannels.first { $0.channelKey == ch.channelKey } }

    return Button {
      app.open(.botChat(BotChatRoute(hostId: host.id, botId: bot.id, chatId: chat.id)))
    } label: {
      HStack(alignment: .top, spacing: 12) {
        ZStack {
          if isRunning {
            DotMatrix(phase: .chase, size: 15, tint: Palette.fox)
          } else if needsYou {
            Circle().fill(Palette.attDot).frame(width: 9, height: 9)
          } else if let channelMeta {
            BotPluginIconTile(channel: channelMeta, size: 26, cornerRadius: 7)
          } else if chat.kind == .channel {
            Image(icon: chat.channel?.direct == true ? .chat : .users)
              .font(Typography.icon(17))
              .foregroundStyle(Palette.iconInk)
          } else if isDefault {
            Image(icon: .home)
              .font(Typography.icon(16.5))
              .foregroundStyle(Palette.primaryInk)
          } else {
            Image(icon: .chat)
              .font(Typography.icon(17))
              .foregroundStyle(Palette.iconInk)
          }
        }
        .frame(width: 28, height: 24)
        .padding(.top, 1)

        VStack(alignment: .leading, spacing: 4) {
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: chatTitle(chat, bot: bot, isDefault: isDefault))
              .font(Typography.scaled(15.5, isDefault || needsYou ? .semibold : .medium, relativeTo: .body))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)

            if chat.kind == .channel {
              BotMiniTag(chat.channel?.direct == true ? "DM" : "Group")
            }

            Spacer(minLength: 4)

            let ts = max(chat.updatedAt, summary?.updatedAt ?? 0)
            if ts > 0 {
              Text(verbatim: BotV2Labels.relativeTime(ts))
                .font(Typography.scaled(12, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
            }
          }

          HStack(spacing: 6) {
            if needsYou {
              Text(
                replyWaits > 0
                  ? String(localized: "\(replyWaits) reply awaiting review")
                  : String(localized: "Waiting for your approval")
              )
              .font(Typography.scaled(13, .medium, relativeTo: .footnote))
              .foregroundStyle(Palette.att)
              .lineLimit(1)
            } else if let line = summary?.lastTurn?.summary, !line.isEmpty {
              Text(verbatim: line)
                .font(Typography.scaled(13, relativeTo: .footnote))
                .foregroundStyle(Palette.ink2)
                .lineLimit(1)
            } else if isRunning {
              Text(summary?.activity?.displayText ?? String(localized: "Working…"))
                .font(Typography.scaled(13, relativeTo: .footnote))
                .foregroundStyle(Palette.ink2)
                .lineLimit(1)
            } else if isDefault {
              Text(
                bot.handle.isEmpty
                  ? String(localized: "Main chat · task reports land here")
                  : String(localized: "Main chat · @\(bot.handle) and task reports land here")
              )
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
            } else {
              Text(chat.sessionId == nil ? String(localized: "No messages yet") : String(localized: "Ready"))
                .font(Typography.scaled(13, relativeTo: .footnote))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            if chat.isOutsideGroup {
              BotGrantLevelPill(level: ceiling, compact: true)
            }
          }
        }
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 11)
      .contentShape(Rectangle())
    }
    .buttonStyle(RowPressStyle())
    .contextMenu {
      if chat.sessionId != nil {
        Button {
          renameDraft = chatTitle(chat, bot: bot, isDefault: isDefault)
          renameTarget = chat
        } label: {
          Label("Rename", image: .rename)
        }
        .disabled(!online)
      }

      if !isDefault && chat.isDefaultCandidate {
        Button {
          setDefaultChat(chat, bot: bot)
        } label: {
          Label("Set as default chat", image: .home)
        }
        .disabled(!online)
      }

      if canDismiss {
        Button {
          archiveChat(chat, bot: bot)
        } label: {
          Label(
            chat.sessionId == nil ? "Close empty chat" : "Archive chat",
            image: chat.sessionId == nil ? .close : .archive)
        }
        .disabled(!online)
      }

      if chat.sessionId != nil {
        Button(role: .destructive) {
          deleteTarget = chat
        } label: {
          Label("Delete chat…", image: .trash)
        }
        .disabled(!online)
      }
    }
  }

  private func archivedSectionRow(count: Int) -> some View {
    Button {
      showArchived = true
    } label: {
      HStack(spacing: 12) {
        Image(icon: .archive).font(Typography.icon(17)).foregroundStyle(Palette.iconInk).frame(width: 28)
        Text("Archived chats").font(Typography.body).foregroundStyle(Palette.ink)
        Spacer(minLength: 8)
        Text(count, format: .number).font(Typography.facts).foregroundStyle(Palette.ink3).monospacedDigit()
        Image(icon: .chevronRight)
          .font(Typography.icon(12))
          .foregroundStyle(.tertiary)
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 13)
      .overlay(alignment: .top) {
        Rectangle().fill(Palette.line).frame(height: 0.5).padding(.horizontal, 20)
      }
      .padding(.top, 10)
      .contentShape(Rectangle())
    }
    .buttonStyle(RowPressStyle())
  }

  // MARK: - Bottom Bar (Active / Paused / Offline)

  @ViewBuilder
  private func bottomBar(_ bot: BotView) -> some View {
    if !online {
      HStack(spacing: 9) {
        Image(icon: .wifiOff)
          .font(Typography.icon(15, .medium))
          .foregroundStyle(Palette.warning)
        Text("\(host.displayName) is offline; you can give it work once it connects")
          .font(Typography.scaled(13, .medium, relativeTo: .footnote))
          .foregroundStyle(Palette.ink2)
          .lineLimit(2)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      .kettuGlass(in: Capsule(), fallback: .tray)
      .padding(.horizontal, 16)
      .padding(.bottom, 8)
    } else if bot.paused {
      HStack(spacing: 10) {
        Image(icon: .pause)
          .font(Typography.icon(14, .semibold))
          .foregroundStyle(Palette.ink2)
        Text("\(bot.name) is paused; resume it to give it new work")
          .font(Typography.scaled(13, .medium, relativeTo: .footnote))
          .foregroundStyle(Palette.ink2)
          .lineLimit(2)
        Spacer(minLength: 6)
        Button("Resume") {
          host.setBotPaused(bot.id, paused: false)
        }
        .font(Typography.scaled(13, .semibold, relativeTo: .footnote))
        .foregroundStyle(Palette.primaryInk)
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(Palette.primaryBg, in: Capsule())
        .buttonStyle(.plain)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 11)
      .kettuGlass(in: Capsule(), interactive: true, fallback: .tray)
      .padding(.horizontal, 16)
      .padding(.bottom, 8)
    } else {
      let modelName = BotDisplay.modelDisplayName(for: bot, on: host)
      Button {
        startNewChat(bot)
      } label: {
        HStack(spacing: 10) {
          if creatingChat {
            DotMatrix(phase: .chase, size: 15, tint: Palette.primaryInk)
          } else {
            Image(icon: .chatAdd)
              .font(Typography.icon(18, .medium))
              .foregroundStyle(Palette.primaryInk)
          }
          Text("New chat with \(bot.name)")
            .font(Typography.scaled(15, .semibold, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          Spacer(minLength: 6)
          HStack(spacing: 5) {
            AgentMark(bot.agentId, size: 13)
            Text(verbatim: modelName)
              .font(Typography.scaled(12, .medium, relativeTo: .caption))
              .foregroundStyle(Palette.ink2)
              .lineLimit(1)
          }
          .padding(.horizontal, 9)
          .padding(.vertical, 5)
          .background(Palette.subtle, in: Capsule())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .kettuGlass(in: Capsule(), interactive: true, fallback: .tray)
        .contentShape(Capsule())
      }
      .buttonStyle(.plain)
      .disabled(creatingChat)
      .padding(.horizontal, 16)
      .padding(.bottom, 8)
    }
  }

  // MARK: - Helpers

  private func chatTitle(_ chat: BotChat, bot: BotView, isDefault: Bool) -> String {
    if let chTitle = chat.channel?.chatTitle, !chTitle.isEmpty {
      return chTitle
    }
    if !chat.title.isEmpty { return chat.title }
    if let sid = chat.sessionId, let summaryTitle = host.summary(sid)?.title, !summaryTitle.isEmpty {
      return summaryTitle
    }
    return isDefault ? String(localized: "Main chat") : String(localized: "New chat")
  }

  private func startNewChat(_ bot: BotView) {
    guard !creatingChat else { return }
    creatingChat = true
    Task {
      defer { creatingChat = false }
      do {
        let result = try await host.newBotChat(bot.id)
        app.open(.botChat(BotChatRoute(hostId: host.id, botId: bot.id, chatId: result.chatId)))
      } catch {
        actionFailure = host.words(for: error)
      }
    }
  }

  private func archiveChat(_ chat: BotChat, bot: BotView) {
    let wasDefault = bot.isDefaultChat(chat)
    let isEmpty = chat.sessionId == nil
    let title = chatTitle(chat, bot: bot, isDefault: wasDefault)
    Task {
      do {
        let updated = try await host.archiveBotChat(botId: bot.id, chatId: chat.id)
        guard !isEmpty else { return }
        let nextDefault = wasDefault ? updated.defaultChat : nil
        let message: String =
          if wasDefault, let nextDefault, nextDefault.sessionId != nil {
            String(
              localized:
                "Archived “\(title)”; “\(chatTitle(nextDefault, bot: updated, isDefault: true))” is now default")
          } else {
            String(localized: "Archived “\(title)”")
          }
        app.toast = Toast(message: message) {
          Task {
            do {
              _ = try await host.restoreBotChat(botId: bot.id, chatId: chat.id)
            } catch {
              actionFailure = host.words(for: error)
            }
          }
        }
      } catch {
        actionFailure = host.words(for: error)
      }
    }
  }

  private func renameChat(_ chat: BotChat, bot: BotView, title: String) {
    Task {
      do {
        _ = try await host.renameBotChat(botId: bot.id, chatId: chat.id, title: title)
      } catch {
        actionFailure = host.words(for: error)
      }
    }
  }

  private func setDefaultChat(_ chat: BotChat, bot: BotView) {
    let title = chatTitle(chat, bot: bot, isDefault: false)
    Task {
      do {
        _ = try await host.setBotDefaultChat(botId: bot.id, chatId: chat.id)
        app.toast = Toast(
          message: String(localized: "“\(title)” is now the default chat"),
          action: String(localized: "OK")
        ) {}
      } catch {
        actionFailure = host.words(for: error)
      }
    }
  }

  private func deleteChat(_ chat: BotChat, bot: BotView) {
    let wasDefault = !chat.archived && bot.isDefaultChat(chat)
    let title = chatTitle(chat, bot: bot, isDefault: wasDefault)
    Task {
      do {
        let updated = try await host.deleteBotChat(botId: bot.id, chatId: chat.id)
        let nextDefault = wasDefault ? updated.defaultChat : nil
        let message: String =
          if wasDefault, let nextDefault, nextDefault.sessionId != nil {
            String(
              localized:
                "Deleted “\(title)”; “\(chatTitle(nextDefault, bot: updated, isDefault: true))” is now default")
          } else {
            String(localized: "Deleted “\(title)”")
          }
        app.toast = Toast(message: message, action: String(localized: "OK")) {}
      } catch {
        actionFailure = host.words(for: error)
      }
    }
  }
}

/// Turned-away calls log sheet when Bot was paused.
struct BotPausedCallsSheet: View {
  let bot: BotView
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List {
        let calls = bot.pausedCalls ?? []
        if calls.isEmpty {
          ContentUnavailableView("No paused calls", image: .pause)
        } else {
          ForEach(calls) { call in
            VStack(alignment: .leading, spacing: 4) {
              HStack(spacing: 6) {
                Image(icon: call.source == .webhook ? .link : .plug)
                  .font(Typography.icon(13))
                  .foregroundStyle(Palette.ink2)
                Text(verbatim: call.title)
                  .font(Typography.scaled(14.5, .semibold, relativeTo: .callout))
                if let chatTitle = call.chatTitle, !chatTitle.isEmpty {
                  Text(verbatim: "· \(chatTitle)")
                    .font(Typography.scaled(13, relativeTo: .footnote))
                    .foregroundStyle(Palette.ink2)
                }
                Spacer(minLength: 4)
                Text(verbatim: BotV2Labels.relativeTime(call.at))
                  .font(Typography.scaled(12, relativeTo: .caption))
                  .foregroundStyle(Palette.ink3)
              }
              if !call.text.isEmpty {
                Text(verbatim: call.text)
                  .font(Typography.scaled(13.5, relativeTo: .footnote))
                  .foregroundStyle(Palette.ink2)
                  .lineLimit(3)
              }
            }
            .padding(.vertical, 3)
          }
        }
      }
      .navigationTitle("Turned away while paused")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }
        }
      }
    }
    .presentationDetents([.medium, .large])
  }
}

/// Foreground visibility tracking for Bot unread/read synchronization.
private struct BotVisibilityModifier: ViewModifier {
  let host: HostModel
  let botId: String
  let chatSessionId: String?

  @State private var screen = UUID()
  @State private var isVisible = false
  @State private var claimedHost: HostModel?

  private struct ClaimKey: Equatable {
    let hostIdentity: ObjectIdentifier
    let botId: String
    let chatSessionId: String?
  }

  private var claimKey: ClaimKey {
    ClaimKey(hostIdentity: ObjectIdentifier(host), botId: botId, chatSessionId: chatSessionId)
  }

  func body(content: Content) -> some View {
    content
      .onAppear {
        isVisible = true
        applyClaim()
      }
      .onChange(of: claimKey) { _, _ in
        guard isVisible else { return }
        applyClaim()
      }
      .onDisappear {
        isVisible = false
        claimedHost?.botDisappear(screen)
        claimedHost = nil
      }
  }

  private func applyClaim() {
    if let previous = claimedHost, previous !== host {
      previous.botDisappear(screen)
    }
    claimedHost = host
    host.botAppear(screen, botId: botId, chatSessionId: chatSessionId)
  }
}

extension View {
  func trackBotVisibility(host: HostModel, botId: String, chatSessionId: String? = nil) -> some View {
    modifier(BotVisibilityModifier(host: host, botId: botId, chatSessionId: chatSessionId))
  }
}
