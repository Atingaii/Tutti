import KettuKit
import SwiftUI

/// What a Bot is and can do, opened from its picture: its tasks, memory, files and the chat's
/// terminals, then every setting on one page, each row opening one page of its own. Beside its chat
/// on a wide screen it stands in the third column, where `close` puts the column away.
struct BotAboutView: View {
  let host: HostModel
  let botId: String
  /// The session of the chat it was opened from; nil for a chat that has not started, and where no
  /// chat led here.
  var chatSessionId: String?
  var close: (() -> Void)?

  @Environment(AppModel.self) private var app
  @Environment(\.openBotPage) private var openPage
  @State private var space: BotSpaceList?
  @State private var routinesOn: Int?
  @State private var dispatching = false
  @State private var turnedAway = false

  private var bot: BotView? { host.bot(botId) }
  private var online: Bool { host.state.isConnected }
  /// The session whose terminals the Terminal tile opens; nil without the tile.
  private var terminalsOf: String? {
    BotChatTerminals.session(ofChat: chatSessionId, allowed: host.terminalAllowed, online: online)
  }

  var body: some View {
    Group {
      if let bot { page(bot) } else { BotMissing() }
    }
    .task(id: "\(host.id)/\(botId)/\(online)") { await read() }
    .drawer(isPresented: $dispatching) {
      if let bot { BotJobDrawer(host: host, bot: bot) }
    }
    .drawer(isPresented: $turnedAway) {
      if let bot { BotPausedCallsDrawer(bot: bot) }
    }
    .trackBotVisibility(host: host, botId: botId)
  }

  private func page(_ bot: BotView) -> some View {
    Form {
      Section { head(bot) }
      if let provider = bot.external?.provider {
        externalPages(bot, provider)
      } else {
        pages(bot)
      }
    }
    .formPage(Text(verbatim: ""))
    .contentMargins(.top, 0, for: .scrollContent)
    .shrinkingHead(Text(verbatim: bot.name), note: bot.handle.isEmpty ? nil : Text(verbatim: "@\(bot.handle)")) {
      BotAvatarView(
        avatar: bot.avatar, size: 76, status: bot.status, unread: bot.unread, isPrivate: bot.isPrivate,
        offline: !online, host: host, botId: bot.id, fallbackName: bot.name, ground: Palette.desk, showStatusDot: false)
    }
    .refreshable { await read() }
    .toolbar {
      if let close {
        ToolbarItem(placement: .topBarLeading) {
          Button(action: close) { Image(icon: .close) }.accessibilityLabel("Close")
        }
      }
      ToolbarItem(placement: .topBarTrailing) {
        PopButton(items: { menu(bot) }) { Image(icon: .more) }.accessibilityLabel("More")
      }
    }
  }

  @ViewBuilder private func pages(_ bot: BotView) -> some View {
    Section { tiles(bot).formBareRow() }
    Section("Who it is") {
      row("Identity", .user, roleValue(bot), .identity)
      row("Agent", .cpu, agentValue(bot), .agent)
    }
    Section("What it can touch") {
      row("Projects and computers", .laptop, count(places(bot)), .projects)
      row("SSH servers", .server, count(servers(bot)), .servers)
      row("Workspace", .home, space.map { BotV2Labels.byteSizeText($0.totalBytes) }, .workspace)
    }
    Section("Who can give it work") {
      row("Channels", .chat, channelsValue(bot), .channels)
      row("Webhooks", .webhook, count(bot.webhooks?.count ?? 0), .webhooks)
      row("Routines", .routines, routinesOn.map { String(localized: "\($0) on") }, .routines)
      row("Other Bots", .bot, othersValue(bot), .others)
      row("Guardrails", .shield, nil, .guardrails)
    }
    Section("How it runs") {
      row("Notifications", .bell, notifyValue(bot), .notifications)
      row("Limits", .speed, limitsValue(bot), .limits)
      row("Home computer", .computer, host.displayName, .home)
      row("Pause and delete", .pause, bot.paused ? String(localized: "Paused") : nil, .lifecycle)
    }
  }

  /// The pages of a Bot whose assistant lives in an account: only what Kettu decides about it.
  @ViewBuilder private func externalPages(_ bot: BotView, _ provider: ExternalProvider) -> some View {
    Section { externalTiles(bot, provider).formBareRow() }
    Section("Who it is") {
      row("Identity", .user, bot.name, .identity)
      row("Connection", .link, BotDisplay.accountState(bot).words, .agent)
    }
    Section("Who can give it work") {
      row("Other Bots", .bot, othersValue(bot), .others)
    }
    Section("How it runs") {
      row("Notifications", .bell, notifyValue(bot), .notifications)
      // Its sign-in is on this computer, so it cannot move to another.
      LabeledContent {
        Text(verbatim: host.displayName)
      } label: {
        Label("Home computer", image: .computer)
      }
      row("Pause and disconnect", .pause, bot.paused ? String(localized: "Paused") : nil, .lifecycle)
    }
  }

  // MARK: - Head

  private func head(_ bot: BotView) -> some View {
    let state = BotDisplay.stateLine(for: bot, on: host, computers: 1)
    let trouble = bot.externalTrouble != nil && !bot.paused
    let role =
      bot.external.map { bot.description.isEmpty ? $0.provider.accountWords : bot.description }
      ?? BotDisplay.roleFirstSentence(for: bot)
    return VStack(spacing: 0) {
      ShrinkingHeadRoom(name: Text(verbatim: bot.name))
      HStack(spacing: 6) {
        if online {
          if trouble {
            let account = BotDisplay.accountState(bot)
            Text(verbatim: account.words).foregroundStyle(account.ink)
            Text(verbatim: "·")
          } else if state.working {
            DotMatrix(phase: .chase, size: 11, tint: Palette.fox)
          }
          if !trouble, !state.text.isEmpty {
            Text(state.working ? "Working on \(BotDisplay.workingCount(bot, on: host))" : "\(state.text)")
              .foregroundStyle(state.warm ? Palette.att : Palette.ink2)
            Text(verbatim: "·")
          }
          HostIcon(host.info, size: 12, relativeTo: .subheadline)
          Text(verbatim: host.displayName)
        } else {
          HostIcon(host.info, size: 12, relativeTo: .subheadline)
          Text(verbatim: state.text)
        }
      }
      .lineLimit(1)
      .font(Typography.scaled(14.5, relativeTo: .subheadline))
      .foregroundStyle(Palette.ink2)
      .padding(.top, 3)
      if !role.isEmpty {
        Text(verbatim: role)
          .font(Typography.scaled(14.5, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink3)
          .lineSpacing(2)
          .lineLimit(3)
          .multilineTextAlignment(.center)
          .padding(.top, 6)
      }
      if let calls = bot.pausedCalls?.count, calls > 0 {
        Button("\(calls) calls turned away") { turnedAway = true }
          .buttonStyle(.secondary(.small))
          .padding(.top, 10)
      }
    }
    .padding(.horizontal, 14)
    .padding(.top, -48)
    .padding(.bottom, -4)
    .formBareRow()
  }

  /// Tasks, Memory and Files (`.tg`), each saying what waits in it, and Terminal for a chat that can
  /// have one. Four stand two by two where a row has no room for them.
  private func tiles(_ bot: BotView) -> some View {
    let waiting = BotDisplay.waitingCount(bot, on: host)
    let working = BotDisplay.workingCount(bot, on: host)
    let check = host.botMemoryProposals[bot.id]?.count ?? 0
    let memory: String =
      check > 0
      ? String(localized: "\(bot.memoryCount) · \(check) to check") : bot.memoryCount.formatted(.number)
    return ViewThatFits(in: .horizontal) {
      HStack(alignment: .top, spacing: 9) { tileList(waiting: waiting, working: working, memory: memory) }
      if terminalsOf != nil {
        VStack(spacing: 9) {
          HStack(alignment: .top, spacing: 9) {
            tasksTile(waiting: waiting, working: working)
            memoryTile(memory)
          }
          HStack(alignment: .top, spacing: 9) {
            filesTile
            terminalTile
          }
        }
      }
      VStack(spacing: 9) { tileList(waiting: waiting, working: working, memory: memory) }
    }
  }

  /// What was handed to it, and the way to the service's own app.
  private func externalTiles(_ bot: BotView, _ provider: ExternalProvider) -> some View {
    let jobs = BotDisplay.externalJobs(bot)
    let working = jobs.count { $0.status == .running }
    let today = jobs.count { Calendar.current.isDateInToday(Date(timeIntervalSince1970: $0.createdAt / 1000)) }
    let note =
      working > 0
      ? String(localized: "\(working) working")
      : today > 0
        ? String(localized: "\(today) today")
        : jobs.isEmpty ? String(localized: "None yet") : jobs.count.formatted(.number)
    return HStack(alignment: .top, spacing: 9) {
      tile("Handed to it", .taskDaily, note, warm: false, panel(.tasks))
      Link(destination: provider.link) {
        face(Text(verbatim: provider.openWords), .external, there(provider), warm: false)
      }
      .buttonStyle(.plain)
    }
  }

  /// What the user does in the service's own app.
  private func there(_ provider: ExternalProvider) -> String {
    switch provider {
    case .muse: String(localized: "Its rights and memory")
    case .cue: String(localized: "Change its settings")
    case .dots: String(localized: "Approve what it asks for")
    }
  }

  @ViewBuilder private func tileList(waiting: Int, working: Int, memory: String) -> some View {
    tasksTile(waiting: waiting, working: working)
    memoryTile(memory)
    filesTile
    terminalTile
  }

  private func tasksTile(waiting: Int, working: Int) -> some View {
    tile(
      "Tasks", .taskDaily,
      waiting > 0
        ? String(localized: "\(waiting) need you")
        : working > 0
          ? String(localized: "\(working) working") : bot.map { String(localized: "\($0.todayCount) today") },
      warm: waiting > 0, panel(.tasks))
  }

  private func memoryTile(_ note: String) -> some View {
    tile("Memory", .idea, note, warm: false, panel(.memory))
  }

  private var filesTile: some View {
    tile("Files", .folder, space.map { $0.totalFileCount.formatted(.number) }, warm: false, panel(.space))
  }

  @ViewBuilder private var terminalTile: some View {
    if let terminalsOf {
      tile(
        "Terminal", .terminal, nil, warm: false,
        .botTerminals(SessionRef(hostId: host.id, sessionId: terminalsOf)))
    }
  }

  private func panel(_ tab: BotPanelRoute.Tab) -> AppRoute {
    .botPanel(BotPanelRoute(hostId: host.id, botId: botId, tab: tab))
  }

  private func tile(
    _ name: LocalizedStringKey, _ icon: ImageResource, _ note: String?, warm: Bool, _ route: AppRoute
  ) -> some View {
    Button {
      go(route)
    } label: {
      face(Text(name), icon, note, warm: warm)
    }
    .buttonStyle(.plain)
  }

  private func face(_ name: Text, _ icon: ImageResource, _ note: String?, warm: Bool) -> some View {
    let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
    return VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top) {
        Image(icon: icon).font(Typography.icon(21)).foregroundStyle(Palette.iconInk).frame(height: 21)
        Spacer(minLength: 0)
        if warm { WaitDot(size: 8).frame(width: 8, height: 8).padding(.top, 1) }
      }
      .padding(.bottom, 11)
      name.font(Typography.scaled(14.5, .medium, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
      Text(verbatim: note ?? " ")
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(warm ? Palette.att : Palette.ink3)
        .padding(.top, 1)
    }
    .lineLimit(1)
    .minimumScaleFactor(0.85)
    .frame(minWidth: 72, maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
    .padding(12)
    .background { Color.clear.raised(.card, in: shape) }
    .contentShape(shape)
  }

  // MARK: - Rows

  private func row(
    _ name: LocalizedStringKey, _ icon: ImageResource, _ value: String?, _ page: BotSettingsRoute.Tab
  ) -> some View {
    NavigationLink(value: AppRoute.botSettings(BotSettingsRoute(hostId: host.id, botId: botId, tab: page))) {
      LabeledContent {
        if let value { Text(verbatim: value) }
      } label: {
        Label(name, image: icon)
      }
    }
  }

  private func go(_ route: AppRoute) {
    if let openPage { openPage(route) } else { app.open(route) }
  }

  private func count(_ number: Int) -> String? { number > 0 ? number.formatted(.number) : nil }

  private func roleValue(_ bot: BotView) -> String? {
    let role = bot.roleMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !role.isEmpty else { return String(localized: "No role yet") }
    return String(counted: "Role, ^[\(role.components(separatedBy: .newlines).count) line](inflect: true)")
  }

  private func agentValue(_ bot: BotView) -> String {
    [BotDisplay.modelDisplayName(for: bot, on: host), BotDisplay.effortDisplayName(for: bot, on: host)]
      .compactMap { $0 }.joined(separator: " · ")
  }

  private func places(_ bot: BotView) -> Int { bot.effectiveGrants.count { $0.isPlaceGrant } }

  private func servers(_ bot: BotView) -> Int {
    bot.effectiveGrants.count { if case .ssh = $0 { true } else { false } }
  }

  private func channelsValue(_ bot: BotView) -> String? {
    if bot.isPrivate { return String(localized: "Off, private") }
    let names = BotDisplay.activeChannels(for: bot, allChannels: host.botChannels)
      .map { $0.shownTitle(locale: WorkflowLocale.code) }
    return names.isEmpty ? nil : names.formatted(.list(type: .and, width: .narrow))
  }

  private func othersValue(_ bot: BotView) -> String {
    let collab = bot.collab ?? .standard
    if collab.isPrivate { return String(localized: "Private") }
    return collab.acceptHandoffs ? String(localized: "Allowed") : String(localized: "Off")
  }

  private func notifyValue(_ bot: BotView) -> String {
    let notify = bot.notify ?? .standard
    let on = [notify.waiting, notify.done, notify.failed].count { $0 }
    return on == 0 ? String(localized: "Off") : String(localized: "\(on) on")
  }

  private func limitsValue(_ bot: BotView) -> String {
    let limits = bot.limits
    let set = [limits.maxConcurrent, limits.maxDaily, limits.timeLimitMinutes, limits.maxUnattendedRounds]
      .count { $0 != nil }
    return set == 0 ? String(localized: "Unlimited") : String(localized: "\(set) set")
  }

  // MARK: - Menu and reading

  private func menu(_ bot: BotView) -> [PopItem] {
    var items: [PopItem] = []
    if bot.canStartChat {
      let locked = bot.isExternal && (bot.paused || bot.externalTrouble != nil)
      items.append(
        .row(String(localized: "New chat"), icon: .newSession, disabled: !online || locked) { newChat(bot) })
    }
    if !bot.isExternal {
      items.append(
        .row(String(localized: "Give it a job"), icon: .taskDaily, disabled: !online) { dispatching = true })
    }
    // Where no menu of chats offers it.
    if bot.external?.provider.abilities.conversations == false, let session = bot.mainSessionId {
      items.append(
        .row(String(localized: "Copy session ID"), icon: .copy) {
          app.copySessionID(host.summary(session)?.copyableID ?? session)
        })
    }
    if !items.isEmpty { items.append(.line) }
    items.append(
      .row(
        bot.paused ? String(localized: "Resume") : String(localized: "Pause"), icon: bot.paused ? .play : .pause,
        disabled: !online
      ) { host.setBotPaused(bot.id, paused: !bot.paused) })
    return items
  }

  private func newChat(_ bot: BotView) {
    Task {
      do {
        let result = try await host.newBotChat(bot.id)
        app.open(.botChat(BotChatRoute(hostId: host.id, botId: bot.id, chatId: result.chatId)))
      } catch {
        host.actionError = host.words(for: error)
      }
    }
  }

  private func read() async {
    guard online else { return }
    if bot?.isExternal == true { return await host.refreshExternal(botId) }
    async let files = try? host.botSpaceList(botId)
    async let routines = try? host.client.routines()
    async let proposals: Void = host.refreshBotMemoryProposals(botId)
    async let targets: Void = host.refreshBotTargets()
    async let servers: Void = host.refreshSshServers()
    if let files = await files { space = files }
    if let routines = await routines {
      routinesOn = routines.routines.count { $0.botId == botId && $0.enabled }
    }
    _ = await (proposals, targets, servers)
  }
}
