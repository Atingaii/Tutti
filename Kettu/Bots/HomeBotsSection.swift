import KettuKit
import SwiftUI
import UniformTypeIdentifiers

/// 跨主机场景下将 Bot 与其归属 Home Host 配对的轻量引用模型。
struct HostBot: Identifiable, Equatable {
  let host: HostModel
  let bot: BotView

  var id: String { "\(host.id)/\(bot.id)" }

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.host === rhs.host && lhs.bot == rhs.bot
  }

  /// 按优先级排序：待审批 > 正在运行 > 近期活跃 > 暂停。
  @MainActor static func ordered(from hosts: [HostModel]) -> [HostBot] {
    let all = hosts.flatMap { host in host.bots.map { HostBot(host: host, bot: $0) } }
    return all.sorted { a, b in
      if a.bot.homePriority != b.bot.homePriority { return a.bot.homePriority < b.bot.homePriority }
      if a.bot.needsYouCount != b.bot.needsYouCount { return a.bot.needsYouCount > b.bot.needsYouCount }
      if a.bot.sortTimestamp != b.bot.sortTimestamp { return a.bot.sortTimestamp > b.bot.sortTimestamp }
      return a.bot.name.localizedStandardCompare(b.bot.name) == .orderedAscending
    }
  }
}

/// Where each Bot sits in Home's row, kept on this iPhone: the Bots the user moved in that order,
/// then the others, the oldest first. Saved as one `hostId/botId` a line.
enum HomeBotOrder {
  static let key = "homeBotOrder"

  static func ordered(_ bots: [HostBot], saved: String) -> [HostBot] {
    let ids = saved.split(separator: "\n").map(String.init)
    let rank = Dictionary(ids.enumerated().map { ($1, $0) }) { first, _ in first }
    return bots.sorted { a, b in
      switch (rank[a.id], rank[b.id]) {
      case (let x?, let y?): return x < y
      case (_?, nil): return true
      case (nil, _?): return false
      case (nil, nil):
        return a.bot.createdAt != b.bot.createdAt ? a.bot.createdAt < b.bot.createdAt : a.id < b.id
      }
    }
  }

  /// What to save once `moving` takes `target`'s place among those `shown`: the Bots of other
  /// computers, not shown while one is chosen, keep their places.
  static func move(_ moving: String, to target: String, shown: [HostBot], saved: String) -> String? {
    var order = shown.map(\.id)
    guard let from = order.firstIndex(of: moving), let to = order.firstIndex(of: target), from != to else {
      return nil
    }
    order.remove(at: from)
    order.insert(moving, at: to)
    var all = saved.split(separator: "\n").map(String.init)
    for id in shown.map(\.id) where !all.contains(id) { all.append(id) }
    let shownIds = Set(order)
    var next = order.makeIterator()
    for index in all.indices where shownIds.contains(all[index]) {
      if let id = next.next() { all[index] = id }
    }
    return all.joined(separator: "\n")
  }
}

/// 首页 Bot 横排（B3 方案）：顶部统一按本机保存顺序横向排列，多台电脑且看全部时在 Bot 名下方
/// 附带轻量系统图标与电脑名；点击头像固定推入方案 C 的 `BotPage`，长按弹出快捷菜单（含编辑顺序入口）；
/// 进入编辑排序态时支持跨主机自由左右拖拽排序。
struct HomeBotsSection: View {
  let hosts: [HostModel]
  let editing: Bool
  /// 当前视野包含多台电脑（顶栏为 All 且已配对超过一台），需在 Bot 名下方显示所属电脑。
  var several = false
  /// 从 Bot 长按菜单快捷进入首页排序编辑态。
  var onEditOrder: (() -> Void)?
  @Environment(AppModel.self) private var app
  @AppStorage(HomeBotOrder.key) private var saved = ""
  @State private var idleCleanupOpen = false
  @State private var drag = BotDragSession()

  var body: some View {
    let bots = HomeBotOrder.ordered(
      hosts.flatMap { host in host.bots.map { HostBot(host: host, bot: $0) } }, saved: saved)
    let onlineHosts = hosts.filter { $0.state.isConnected }
    let creator = onlineHosts.first
    let idleBots = computeIdleBots(from: bots)
    if !bots.isEmpty || creator != nil {
      VStack(alignment: .leading, spacing: 0) {
        SectionTitle(text: Text("Bots"), count: bots.isEmpty ? nil : bots.count) {
          if !editing && !bots.isEmpty && !onlineHosts.isEmpty {
            newBotTrigger(onlineHosts: onlineHosts)
          }
        }
        ScrollView(.horizontal) {
          HStack(alignment: .top, spacing: 4) {
            ForEach(bots) { item in tile(item, shown: bots) }
            if bots.isEmpty, !onlineHosts.isEmpty {
              newBotTile(onlineHosts: onlineHosts)
            }
          }
          .padding(.horizontal, 12)
          .padding(.top, editing ? 7 : 4)
          .padding(.bottom, 2)
          .onDrop(
            of: [UTType.plainText],
            delegate: BotStripContainerDropDelegate(session: drag)
          )
        }
        .scrollIndicators(.hidden)

        // 30 天无活跃且未挂载例行/渠道/Webhook 的闲置 Bot 轻提示条
        if !idleBots.isEmpty && !editing {
          idleBanner(idleBots)
        }
      }
      .moveDisabled(true)
      .onChange(of: editing) { drag.end() }
      .onChange(of: hosts.map(\.id)) { drag.end() }
      .onDisappear { drag.end() }
      .sheet(isPresented: $idleCleanupOpen) {
        IdleBotsCleanupSheet(items: idleBots)
      }
    }
  }

  /// 右上角新建 Bot 入口：仅一台在线电脑时直接进入新建页，多台在线时弹原生菜单选择目标电脑。
  @ViewBuilder private func newBotTrigger(onlineHosts: [HostModel]) -> some View {
    if onlineHosts.count == 1, let host = onlineHosts.first {
      Button {
        app.open(.newBot(NewBotRoute(hostId: host.id)))
      } label: {
        Image(icon: .plus)
          .font(Typography.icon(16))
          .frame(width: 30, height: 22)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("New Bot")
    } else {
      Menu {
        ForEach(onlineHosts) { host in
          Button {
            app.open(.newBot(NewBotRoute(hostId: host.id)))
          } label: {
            Label {
              Text(verbatim: host.displayName)
            } icon: {
              Image(host: host.info)
            }
          }
        }
      } label: {
        Image(icon: .plus)
          .font(Typography.icon(16))
          .frame(width: 30, height: 22)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("New Bot")
    }
  }

  /// 无 Bot 时的虚线新建占位块：多台在线主机时同样弹出目标主机选择菜单。
  @ViewBuilder private func newBotTile(onlineHosts: [HostModel]) -> some View {
    if onlineHosts.count == 1, let host = onlineHosts.first {
      Button {
        app.open(.newBot(NewBotRoute(hostId: host.id)))
      } label: {
        HomeNewBotTile()
      }
      .buttonStyle(.plain)
    } else {
      Menu {
        ForEach(onlineHosts) { host in
          Button {
            app.open(.newBot(NewBotRoute(hostId: host.id)))
          } label: {
            Label {
              Text(verbatim: host.displayName)
            } icon: {
              Image(host: host.info)
            }
          }
        }
      } label: {
        HomeNewBotTile()
      }
      .buttonStyle(.plain)
    }
  }

  private func computeIdleBots(from bots: [HostBot]) -> [HostBot] {
    let now = Date().timeIntervalSince1970 * 1000
    return bots.filter { item in
      guard item.host.state.isConnected else { return false }
      let isChannelDefault = item.host.botChannels.contains {
        $0.config.defaultBotId == item.bot.id || $0.connection(for: item.bot.id) != nil
      }
      return item.bot.isIdleEligible(now: now, hasRoutine: false, isChannelDefault: isChannelDefault)
    }
  }

  private func idleBanner(_ idleBots: [HostBot]) -> some View {
    HStack(spacing: 10) {
      Image(icon: .clock)
        .font(Typography.icon(14))
        .foregroundStyle(Palette.ink3)
      Text("^[\(idleBots.count) Bot](inflect: true) idle for 30+ days")
        .font(Typography.scaled(12.5, relativeTo: .footnote))
        .foregroundStyle(Palette.ink2)
        .lineLimit(1)
      Spacer(minLength: 6)
      Button("Review") {
        idleCleanupOpen = true
      }
      .font(Typography.scaled(12.5, .semibold, relativeTo: .footnote))
      .foregroundStyle(Palette.primaryInk)
      .buttonStyle(.plain)

      Button {
        dismissIdle(idleBots)
      } label: {
        Image(icon: .close)
          .font(Typography.icon(13))
          .foregroundStyle(Palette.ink3)
          .frame(width: 22, height: 22)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Dismiss")
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .padding(.horizontal, 16)
    .padding(.top, 8)
  }

  private func dismissIdle(_ items: [HostBot]) {
    let grouped = Dictionary(grouping: items, by: \.host.id)
    for (_, group) in grouped {
      guard let host = group.first?.host else { continue }
      let ids = group.map(\.bot.id)
      Task { await host.dismissIdleBots(ids) }
    }
  }

  @ViewBuilder private func tile(_ item: HostBot, shown: [HostBot]) -> some View {
    if editing {
      let isDragging = drag.draggingId == item.id
      let isDropTarget = drag.dropTargetId == item.id && drag.draggingId != item.id
      HomeBotTile(
        item: item,
        showHost: several,
        editing: true,
        isDragging: isDragging,
        isDropTarget: isDropTarget
      )
      .onDrag {
        drag.begin(item.id)
      } preview: {
        HomeBotTile(item: item, showHost: several, editing: false)
          .padding(6)
      }
      .onDrop(
        of: [UTType.plainText],
        delegate: BotStripDropDelegate(
          targetId: item.id,
          allBots: shown,
          session: drag,
          saved: $saved
        )
      )
    } else {
      Button {
        app.open(BotRef(hostId: item.host.id, botId: item.bot.id))
      } label: {
        HomeBotTile(item: item, showHost: several, editing: false)
      }
      .buttonStyle(.plain)
      .contextMenu {
        menu(item)
      } preview: {
        HomeBotPeek(item: item)
          .environment(app)
      }
    }
  }

  @ViewBuilder private func menu(_ item: HostBot) -> some View {
    let live = item.host.state.isConnected
    Section {
      Button {
        app.open(BotRef(hostId: item.host.id, botId: item.bot.id))
      } label: {
        Label("Open Bot", image: .chat)
      }
      Button {
        startNewChat(for: item)
      } label: {
        Label("New chat", image: .newSession)
      }
      .disabled(!live)
      Button {
        app.open(.botPanel(BotPanelRoute(hostId: item.host.id, botId: item.bot.id, tab: .tasks)))
      } label: {
        Label("Tasks", image: .taskDaily)
      }
    }
    Section {
      Button {
        item.host.setBotPaused(item.bot.id, paused: !item.bot.paused)
      } label: {
        Label(item.bot.paused ? "Resume" : "Pause", image: item.bot.paused ? .play : .pause)
      }
      .disabled(!live)
      Button {
        app.open(.botSettings(BotSettingsRoute(hostId: item.host.id, botId: item.bot.id, tab: .brain)))
      } label: {
        Label("Bot settings", image: .settings)
      }
      .disabled(!live)
    }
    if let onEditOrder {
      Section {
        Button {
          onEditOrder()
        } label: {
          Label("Edit order", image: .drag)
        }
      }
    }
  }

  private func startNewChat(for item: HostBot) {
    Task {
      if let result = try? await item.host.newBotChat(item.bot.id) {
        app.open(.botChat(BotChatRoute(hostId: item.host.id, botId: item.bot.id, chatId: result.chatId)))
      } else {
        app.open(BotRef(hostId: item.host.id, botId: item.bot.id))
      }
    }
  }
}

/// A Bot in Home's row: its avatar over its name. The avatar's corner says, the most pressing
/// first, that it waits for the user, then that it works, that it finished work the user has not
/// seen, or that its work waits for another computer, whose system it shows; paused, it is gray.
private struct HomeBotTile: View {
  let item: HostBot
  var showHost = false
  var editing = false
  var isDragging = false
  var isDropTarget = false

  private var bot: BotView { item.bot }
  private var host: HostModel { item.host }

  var body: some View {
    let asks = bot.needsYouCount > 0 || bot.status == .needsYou || host.waitingBotWorkCount(for: bot.id) > 0
    let runs = bot.activeCount > 0 || bot.status == .running
    let waitsFor = bot.pendingHostCount > 0 ? waitingHost : nil
    let faded = bot.paused || host.isOffline || (waitsFor != nil && !runs)
    let tileStatus: BotStatus =
      if bot.paused {
        .paused
      } else if asks {
        .needsYou
      } else if runs {
        .running
      } else {
        .idle
      }
    VStack(spacing: 5) {
      BotAvatarView(
        avatar: bot.avatar,
        size: 54,
        status: tileStatus,
        unread: bot.unread,
        isPrivate: bot.isPrivate,
        offline: host.isOffline,
        host: host,
        botId: bot.id,
        fallbackName: bot.name,
        showStatusDot: false
      )
      .grayscale(bot.paused ? 1 : 0)
      .opacity(isDragging ? 0.35 : (faded ? 0.5 : 1))
      .overlay {
        if isDragging {
          RoundedRectangle(cornerRadius: 15, style: .continuous)
            .strokeBorder(Palette.control.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
        } else if isDropTarget {
          RoundedRectangle(cornerRadius: 15, style: .continuous)
            .strokeBorder(Palette.control, lineWidth: 2)
        } else if editing {
          RoundedRectangle(cornerRadius: 15, style: .continuous)
            .strokeBorder(Palette.control.opacity(0.35), lineWidth: 1.5)
        }
      }
      .overlay(alignment: .topLeading) {
        if editing {
          Image(icon: .drag)
            .font(Typography.icon(10.5))
            .foregroundStyle(Palette.ink3)
            .frame(width: 18, height: 18)
            .raised(.card, in: Circle())
            .offset(x: -4, y: -4)
        }
      }
      .overlay(alignment: .topTrailing) {
        if asks { AskDot(size: 12, ground: Palette.app).offset(x: 5, y: -5) }
      }
      .overlay(alignment: .bottomTrailing) {
        if runs {
          TypingBadge(live: host.state.isConnected).offset(x: 5, y: 4)
        } else if bot.unread {
          corner { Image(icon: .check).font(Typography.icon(11, .semibold)).foregroundStyle(Palette.ok) }
        } else if let waitsFor {
          corner { waitsFor.foregroundStyle(Palette.ink2) }
        }
      }
      VStack(spacing: 1) {
        Text(verbatim: bot.name)
          .font(Typography.scaled(12.5, asks ? .medium : .regular, relativeTo: .caption))
          .foregroundStyle(asks ? Palette.att : Palette.ink2)
          .lineLimit(1)
          .frame(maxWidth: 68)
        if showHost {
          HStack(spacing: 2.5) {
            HostIcon(host.info, size: 9, relativeTo: .caption2)
              .foregroundStyle(Palette.faint)
              .fixedSize()
            Text(verbatim: host.displayName)
              .font(Typography.scaled(10.5, relativeTo: .caption2))
              .foregroundStyle(Palette.faint)
              .lineLimit(1)
              .truncationMode(.tail)
          }
          .frame(maxWidth: 68)
        }
      }
      .opacity(isDragging ? 0.45 : 1)
    }
    .frame(width: 70)
    .scaleEffect(isDragging ? 0.94 : (isDropTarget ? 1.04 : 1))
    .animation(.snappy(duration: 0.18), value: isDragging)
    .animation(.snappy(duration: 0.18), value: isDropTarget)
    .contentShape(Rectangle())
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      showHost ? Text(verbatim: "\(bot.name), \(host.displayName)") : Text(verbatim: bot.name)
    )
    .accessibilityValue(state(asks: asks, runs: runs))
  }

  /// The system of the computer its work waits for, else a computer.
  private var waitingHost: AnyView {
    let id = host.requests(forBot: bot.id).first { $0.status == .waitingHost }?.targetHostId
    if let info = id.flatMap({ host.app?.host($0)?.info }) {
      return AnyView(HostIcon(info, size: 11, relativeTo: .caption2))
    }
    return AnyView(Image(icon: .computer).font(Typography.icon(11)))
  }

  private func corner<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    content()
      .frame(width: 20, height: 20)
      .raised(.control, in: Circle())
      .offset(x: 5, y: 5)
  }

  private func state(asks: Bool, runs: Bool) -> Text {
    if asks { return Text("Needs you") }
    if runs { return Text("Running") }
    if bot.paused { return Text("Paused") }
    if bot.unread { return Text("Done") }
    if bot.pendingHostCount > 0 { return Text("Waiting for a computer") }
    return Text(verbatim: "")
  }
}

/// The row when there is no Bot yet: a dashed New Bot.
private struct HomeNewBotTile: View {
  var body: some View {
    VStack(spacing: 6) {
      RoundedRectangle(cornerRadius: 15, style: .continuous)
        .strokeBorder(Palette.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        .frame(width: 54, height: 54)
        .overlay { Image(icon: .plus).font(Typography.icon(20)).foregroundStyle(Palette.ink3) }
      Text("New Bot")
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(Palette.ink2)
        .lineLimit(1)
    }
    .frame(width: 70)
    .contentShape(Rectangle())
  }
}

/// What a long press on a Bot shows above its menu: the Bot, its computer and model, then what it
/// is working on, what is queued and what it finished today.
private struct HomeBotPeek: View {
  let item: HostBot

  var body: some View {
    let requests = item.host.requests(forBot: item.bot.id)
    let working = requests.filter { $0.status == .running || $0.status == .waitingUser }
    let queued = requests.filter { $0.status == .received || $0.status == .queued || $0.status == .waitingHost }
    let done = requests.filter { request in
      request.status == .delivered
        && request.endedAt.map { Calendar.current.isDateInToday(Date(timeIntervalSince1970: $0 / 1000)) } == true
    }
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 12) {
        BotAvatarView(
          avatar: item.bot.avatar, size: 44, host: item.host, botId: item.bot.id, fallbackName: item.bot.name)
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: item.bot.name).font(Typography.body.weight(.semibold)).foregroundStyle(Palette.ink)
          Text(verbatim: [item.host.displayName, model].compactMap { $0 }.joined(separator: " · "))
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
        }
        .lineLimit(1)
      }
      .padding(.bottom, 4)
      if working.isEmpty && queued.isEmpty && done.isEmpty {
        Text(item.bot.paused ? "Paused" : "Nothing to do right now")
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
          .padding(.top, 10)
      }
      group(Text("Working"), working) { request in
        if request.status == .waitingUser {
          AskDot(ground: Palette.card)
        } else {
          DotMatrix(phase: .chase, size: 13)
        }
      }
      group(Text("Queued"), queued) { _ in
        Image(icon: .clock).font(Typography.icon(14)).foregroundStyle(Palette.ink3)
      }
      group(Text("Done today"), done) { _ in
        Image(icon: .check).font(Typography.icon(14)).foregroundStyle(Palette.ok)
      }
    }
    .padding(16)
    .frame(width: 340, alignment: .leading)
    .background(Palette.card)
  }

  /// The name its agent lists its model by, else the model's id.
  private var model: String? {
    guard let model = item.bot.model else { return nil }
    let options = item.host.agentOptions.first { $0.agentId == item.bot.agentId }
    let choices = options?.config.first { $0.category == .model }?.choices ?? []
    return choices.first { $0.value == model }?.name ?? model
  }

  @ViewBuilder private func group<Mark: View>(
    _ title: Text, _ requests: [BotRequest], @ViewBuilder mark: @escaping (BotRequest) -> Mark
  ) -> some View {
    if !requests.isEmpty {
      title
        .font(Typography.section)
        .foregroundStyle(Palette.ink3)
        .padding(.top, 12)
        .padding(.bottom, 2)
      ForEach(requests.prefix(3)) { request in
        HStack(spacing: 10) {
          mark(request).frame(width: 18)
          Text(verbatim: request.title)
            .font(Typography.body)
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          Spacer(minLength: 8)
          Text(verbatim: request.projectName)
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
            .layoutPriority(-1)
        }
        .padding(.vertical, 6)
      }
    }
  }
}

/// Device-local pinned Bot set (`hostId/botId` lines) and Bots list sort mode.
enum BotPinStore {
  static let pinsKey = "botsListPinnedIds"
  static let sortKey = "botsListSortMode"

  static func pinnedSet(from saved: String) -> Set<String> {
    Set(saved.split(separator: "\n").map(String.init).filter { !$0.isEmpty })
  }

  static func toggle(_ id: String, saved: String) -> String {
    var list = saved.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    if let idx = list.firstIndex(of: id) {
      list.remove(at: idx)
    } else {
      list.insert(id, at: 0)
    }
    return list.joined(separator: "\n")
  }
}

enum BotListSortMode: String, CaseIterable, Identifiable {
  case lastConversation
  case statusPriority

  var id: String { rawValue }

  var title: LocalizedStringKey {
    switch self {
    case .lastConversation: "Last conversation"
    case .statusPriority: "Status priority"
    }
  }
}

/// 首页与 Bots 主列表共用的 66pt 白纸平铺紧凑 Bot 行（对齐帧 01 / 02 / 03 / g8-bots-list）：
/// - 44pt 折纸头像 + 右上/右下角标（等待橙点 / 在做三点 / 做完绿勾 / 暂停灰标 / 离线电脑标）；
/// - 第 1 行：名称 + 置顶图钉 + 最多 2 枚渠道标 + 相对时间；
/// - 第 2 行：状态副标题（Needs approval 橙 / Working 绿 / Done & Paused & Offline 灰）；
/// - 第 3 行：系统图标 + 宿主机名 + 受管项目范围。
struct BotCompactRow: View {
  let host: HostModel
  let bot: BotView
  /// 在 Bots 主列表中在项目名前附带蓝色小文件夹标，首页中保持更轻盈文字。
  var showFolderIcon: Bool = true
  var isPinned: Bool = false
  var onTogglePin: (() -> Void)? = nil
  var onEdit: (() -> Void)? = nil
  var onEditProjects: (() -> Void)? = nil
  @Environment(AppModel.self) private var app

  var body: some View {
    let requests = host.requests(forBot: bot.id)
    let channels = BotDisplay.activeChannels(for: bot, allChannels: host.botChannels)
    let subtitle = rowSubtitle(requests: requests)
    let needsCount = max(bot.needsYouCount, host.waitingBotWorkCount(for: bot.id))
    let isWorking = bot.activeCount > 0 || bot.status == .running
    let scope = BotDisplay.managedProjectsSummary(for: bot, host: host)

    Button {
      app.open(BotRef(hostId: host.id, botId: bot.id))
    } label: {
      HStack(alignment: .center, spacing: 12) {
        BotAvatarView(
          avatar: bot.avatar,
          size: 44,
          status: needsCount > 0 ? .needsYou : bot.status,
          unread: false,
          isPrivate: bot.isPrivate,
          offline: host.isOffline,
          host: host,
          botId: bot.id,
          fallbackName: bot.name,
          ground: Palette.app,
          showStatusDot: false
        )
        .grayscale(bot.paused ? 1 : 0)
        .opacity(host.isOffline ? 0.55 : (bot.paused ? 0.72 : 1))
        .overlay(alignment: .topTrailing) {
          if needsCount > 0 {
            AskDot(size: 11, ground: Palette.app).offset(x: 4, y: -4)
          }
        }
        .overlay(alignment: .bottomTrailing) {
          if isWorking && !host.isOffline {
            TypingBadge(live: host.state.isConnected).offset(x: 5, y: 4)
          } else if bot.paused {
            avatarCornerBadge {
              Image(icon: .pause)
                .font(Typography.icon(9.5, .bold))
                .foregroundStyle(Palette.ink3)
            }
          } else if host.isOffline {
            avatarCornerBadge {
              HostIcon(host.info, size: 10, relativeTo: .caption2)
                .foregroundStyle(Palette.ink2)
            }
          } else if bot.unread {
            avatarCornerBadge {
              Image(icon: .check)
                .font(Typography.icon(10, .bold))
                .foregroundStyle(Palette.ok)
            }
          }
        }

        VStack(alignment: .leading, spacing: 2.5) {
          // 第 1 行：名称 + 置顶图钉 + 渠道标 + 最近时间
          HStack(alignment: .center, spacing: 5) {
            Text(verbatim: bot.name)
              .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)

            if isPinned {
              Image(icon: .pin)
                .font(Typography.icon(11.5))
                .foregroundStyle(Palette.ink3)
                .fixedSize()
            }

            ForEach(channels.prefix(2)) { ch in
              BotPluginIconTile(channel: ch, size: 16, cornerRadius: 5)
            }

            Spacer(minLength: 4)

            if bot.sortTimestamp > 0 {
              TimelineView(.periodic(from: .now, by: 60)) { context in
                Text(verbatim: BotV2Labels.shortRowTime(bot.sortTimestamp, now: context.date))
                  .font(Typography.scaled(12, relativeTo: .caption2))
                  .foregroundStyle(Palette.faint)
                  .monospacedDigit()
              }
              .fixedSize()
            }
          }

          // 第 2 行：状态副标题
          subtitleView(subtitle)
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)

          // 第 3 行：系统图标 + 宿主机名 + 受管项目范围
          HStack(spacing: 5) {
            HostIcon(host.info, size: 11, relativeTo: .caption2)
              .foregroundStyle(Palette.ink3)
              .fixedSize()
            Text(verbatim: scope.hostName)
              .fixedSize()
            Text(verbatim: "·")
              .fixedSize()
            Text(verbatim: scope.projectsText)
              .lineLimit(1)
          }
          .font(Typography.scaled(12, relativeTo: .caption2))
          .foregroundStyle(Palette.faint)
          .padding(.top, 0.5)
        }
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 10)
      .frame(minHeight: 66)
      .contentShape(Rectangle())
      .opacity(host.isOffline ? 0.68 : (bot.paused ? 0.8 : 1))
    }
    .buttonStyle(RowPressStyle())
    .contextMenu {
      if let onTogglePin {
        Button(action: onTogglePin) {
          Label(isPinned ? "Unpin" : "Pin", image: isPinned ? .unpin : .pin)
        }
      }
      Button {
        host.setBotPaused(bot.id, paused: !bot.paused)
      } label: {
        Label(bot.paused ? "Resume Bot" : "Pause Bot", image: bot.paused ? .play : .pause)
      }
      .disabled(!host.state.isConnected)
      if let onEditProjects {
        Button(action: onEditProjects) {
          Label("Managed projects", image: .folder)
        }
        .disabled(!host.state.isConnected)
      }
      if let onEdit {
        Button(action: onEdit) {
          Label("Edit Bot", image: .edit)
        }
        .disabled(!host.state.isConnected)
      }
    }
    .accessibilityElement(children: .combine)
  }

  private func avatarCornerBadge<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    content()
      .frame(width: 19, height: 19)
      .raised(.control, in: Circle())
      .offset(x: 4, y: 4)
  }

  private func rowSubtitle(requests: [BotRequest]) -> (lead: String?, leadColor: Color, detail: String) {
    if host.isOffline {
      if bot.pendingHostCount > 0 {
        return (
          nil,
          Palette.ink3,
          String(
            localized: "\(host.displayName) is offline · ^[\(bot.pendingHostCount) job](inflect: true) waits there")
        )
      }
      return (nil, Palette.ink3, String(localized: "\(host.displayName) is offline"))
    }
    if bot.paused {
      let calls = bot.pausedCalls?.count ?? 0
      if calls > 0 {
        return (nil, Palette.ink3, String(localized: "Paused · ^[\(calls) call](inflect: true) turned away"))
      }
      return (nil, Palette.ink3, String(localized: "Paused"))
    }
    let base = BotDisplay.contactSubtitle(for: bot, requests: requests)
    if let prefix = base.prefix {
      let color: Color =
        if base.attention {
          Palette.att
        } else if bot.activeCount > 0 || bot.status == .running {
          Palette.success
        } else {
          Palette.ink2
        }
      return (prefix, color, base.text)
    }
    return (nil, Palette.ink3, base.text)
  }

  @ViewBuilder private func subtitleView(_ info: (lead: String?, leadColor: Color, detail: String)) -> some View {
    if let lead = info.lead {
      Text(
        "\(Text(verbatim: lead).fontWeight(.medium).foregroundStyle(info.leadColor))\(Text(verbatim: " · \(info.detail)").foregroundStyle(Palette.ink2))"
      )
    } else {
      Text(verbatim: info.detail)
        .foregroundStyle(Palette.ink2)
    }
  }
}

/// 30 天闲置 Bot 清理 Sheet：支持多选删除或保留并标记 30 天内不再提示。
private struct IdleBotsCleanupSheet: View {
  let items: [HostBot]

  @Environment(\.dismiss) private var dismiss
  @State private var selectedIds: Set<String> = []
  @State private var working = false
  @State private var failure: String?

  var body: some View {
    NavigationStack {
      Form {
        Section {
          ForEach(items) { item in
            let picked = selectedIds.contains(item.id)
            Button {
              if picked {
                selectedIds.remove(item.id)
              } else {
                selectedIds.insert(item.id)
              }
            } label: {
              HStack(spacing: 12) {
                Image(icon: picked ? .checkCircle : .circle)
                  .font(Typography.icon(19))
                  .foregroundStyle(picked ? Palette.danger : Palette.ink3)
                BotAvatarView(
                  avatar: item.bot.avatar,
                  size: 36,
                  isPrivate: item.bot.isPrivate,
                  host: item.host,
                  botId: item.bot.id,
                  fallbackName: item.bot.name
                )
                VStack(alignment: .leading, spacing: 2) {
                  Text(verbatim: item.bot.name)
                    .font(Typography.scaled(15, .medium, relativeTo: .callout))
                    .foregroundStyle(Palette.ink)
                  Text(verbatim: "\(item.host.displayName) · \(lastActiveLabel(item.bot))")
                    .font(Typography.facts)
                    .foregroundStyle(Palette.ink3)
                }
                Spacer(minLength: 6)
              }
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }
        } header: {
          Text("Idle for 30+ days")
        } footer: {
          Text("Deleting removes the Bot and its workspace files while keeping historical work sessions.")
        }

        Section {
          Button(role: .destructive) {
            deleteSelected()
          } label: {
            HStack {
              Spacer()
              if working {
                DotMatrix(phase: .chase, size: 14)
              } else {
                Text("Delete ^[\(selectedIds.count) selected Bot](inflect: true)")
                  .fontWeight(.semibold)
              }
              Spacer()
            }
          }
          .disabled(selectedIds.isEmpty || working)

          Button {
            dismissAll()
          } label: {
            HStack {
              Spacer()
              Text("Keep all & dismiss reminder")
              Spacer()
            }
          }
          .disabled(working)
        }
      }
      .navigationTitle("Clean up idle Bots")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close") { dismiss() }
        }
      }
      .failureAlert($failure, title: "Couldn't clean up Bots")
    }
    .onAppear {
      selectedIds = Set(items.map(\.id))
    }
  }

  private func lastActiveLabel(_ bot: BotView) -> String {
    if let ts = bot.lastWorkTimestamp {
      return String(localized: "Last active \(BotV2Labels.relativeTime(ts))")
    }
    return String(localized: "Never active")
  }

  private func deleteSelected() {
    let targets = items.filter { selectedIds.contains($0.id) }
    guard !targets.isEmpty else { return }
    working = true
    Task {
      defer { working = false }
      for item in targets {
        do {
          try await item.host.deleteBot(item.bot.id, keepSessions: true)
        } catch {
          failure = error.localizedDescription
          return
        }
      }
      dismiss()
    }
  }

  private func dismissAll() {
    working = true
    Task {
      defer { working = false }
      let grouped = Dictionary(grouping: items, by: \.host.id)
      for (_, group) in grouped {
        guard let host = group.first?.host else { continue }
        await host.dismissIdleBots(group.map(\.bot.id))
      }
      dismiss()
    }
  }
}
