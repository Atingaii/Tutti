import KettuKit
import SwiftUI

/// Sort once per snapshot and show the very same time in the menu and both drawers.
@MainActor private func recentChats(_ chats: [BotChat], on host: HostModel) -> [BotChat] {
  chats.map { chat in
    guard let summary = chat.sessionId.flatMap({ host.summary($0) }) else { return chat }
    var row = chat
    row.updatedAt = max(chat.updatedAt, summary.updatedAt, summary.lastTurn?.endedAt ?? 0)
    return row
  }.sorted { $0.updatedAt > $1.updatedAt }
}

/// One of a Bot's chats as its menu and the drawer of all of them list it.
@MainActor private struct BotChatLine: Identifiable {
  let id: String
  let name: String
  let icon: ImageResource
  let waits: Bool
  let working: Bool
  let unread: Bool
  /// The chat on screen.
  let on: Bool
  /// When it was last used, while no mark says more.
  let time: String?

  /// The main chat, then the others by when they were last used, without those put away.
  static func all(_ bot: BotView, on host: HostModel, current: String) -> (main: BotChatLine, others: [BotChatLine]) {
    let main = bot.externalMainChat ?? bot.defaultChat
    let others = recentChats(bot.allChats.filter { !$0.archived && $0.id != main?.id }, on: host)
    return (
      BotChatLine(main, isMain: true, bot: bot, on: host, current: current),
      others.map { BotChatLine($0, isMain: false, bot: bot, on: host, current: current) }
    )
  }

  private init(_ chat: BotChat?, isMain: Bool, bot: BotView, on host: HostModel, current: String) {
    let summary = chat?.sessionId.flatMap { host.summary($0) }
    id = chat?.id ?? "main"
    on = id == current
    name =
      isMain
      ? (chat.map { BotDisplay.chatTitle($0, bot: bot, on: host) } ?? String(localized: "Main chat"))
      : Self.name(chat, bot: bot, on: host)
    icon = isMain ? .home : Self.icon(chat)
    waits = summary?.attention == .permission
    unread = summary?.attention == .unread && !on
    working = isMain ? BotDisplay.workingCount(bot, on: host) > 0 : summary?.working == true
    time =
      isMain || waits || working || unread || on
      ? nil : chat.map { BotV2Labels.shortRowTime(host.clock.local($0.updatedAt)) }
  }

  /// "Telegram · Amigoer" for a channel's chat, else its own name.
  private static func name(_ chat: BotChat?, bot: BotView, on host: HostModel) -> String {
    guard let chat else { return String(localized: "New chat") }
    let title = BotDisplay.chatTitle(chat, bot: bot, on: host)
    guard let key = chat.channel?.channelKey, let channel = host.botChannels.first(where: { $0.channelKey == key })
    else { return title }
    let place = channel.shownTitle(locale: WorkflowLocale.code)
    return title.localizedCaseInsensitiveContains(place) ? title : "\(place) · \(title)"
  }

  private static func icon(_ chat: BotChat?) -> ImageResource {
    guard let key = chat?.channel?.channelKey else { return .chat }
    return BotChannelBrand(key: key)?.icon ?? .chat
  }
}

extension BotView {
  /// The open chat that is the account's main conversation; nil for a Bot made in Kettu.
  fileprivate var externalMainChat: BotChat? {
    isExternal ? allChats.first { !$0.archived && isExternalMain($0) } : nil
  }

  /// The account's conversations that are open in no chat here, the last used first.
  fileprivate func elsewhere(_ conversations: [ExternalConversation]) -> [ExternalConversation] {
    let here = Set(allChats.compactMap { $0.external?.id })
    return conversations.filter { $0.chatId == nil && !here.contains($0.id) }
      .sorted { ($0.updatedAt ?? 0) > ($1.updatedAt ?? 0) }
  }
}

extension ExternalConversation {
  fileprivate var shownTitle: String { title.isEmpty ? String(localized: "Untitled") : title }

  @MainActor fileprivate func time(on host: HostModel) -> String? {
    updatedAt.map { BotV2Labels.shortRowTime(host.clock.local($0)) }
  }
}

/// The dot of a chat with something new.
private struct BotChatDot: View {
  var body: some View {
    Circle().fill(Palette.control).frame(width: 8, height: 8).padding(.trailing, 4)
      .accessibilityLabel("Something new")
  }
}

/// The menu at a Bot chat's chats button: the main chat first, then the others by when they were
/// last used, a new one, and those put away. It stays short however many chats there are: past
/// `most` others it lists the last few, and all of them are in a drawer.
@MainActor enum BotChatsMenu {
  private static let most = 5
  private static let recent = 4
  /// How many of an account's other conversations it lists.
  private static let few = 3

  /// An external Bot's lists the account's `conversations` that are not open here too, which
  /// `open` opens as chats.
  static func items(
    _ bot: BotView, on host: HostModel, current: String, conversations: [ExternalConversation] = [],
    pick: @escaping (String) -> Void, open: @escaping @MainActor (String) -> Void = { _ in },
    new: @escaping @MainActor () -> Void, all: @escaping @MainActor () -> Void,
    archived: @escaping @MainActor () -> Void, this: [PopItem]
  ) -> [PopItem] {
    let (main, others) = BotChatLine.all(bot, on: host, current: current)
    let elsewhere = bot.elsewhere(conversations)
    let listed = others.count > most ? short(others) : others
    var items = ([main] + listed).map { row($0, pick: pick) }
    if let provider = bot.external?.provider, !elsewhere.isEmpty {
      items.insert(.head(String(localized: "Opened in Tutti")), at: 0)
      items.append(.line)
      items.append(.head(String(localized: "Other conversations in \(provider.appName)")))
      items += elsewhere.prefix(few).map { one in
        .row(
          one.shownTitle, icon: .chat, value: one.time(on: host), disabled: !host.state.isConnected
        ) { open(one.id) }
      }
    }
    if listed.count < others.count || elsewhere.count > few {
      let shown = Set(listed.map(\.id))
      items.append(
        allRow(
          others.count + 1 + elsewhere.count, hidden: others.filter { !shown.contains($0.id) }, action: all))
    }
    items.append(.line)
    if bot.canStartChat {
      let locked = bot.isExternal && (bot.paused || bot.externalTrouble != nil)
      items.append(
        .row(
          String(localized: "New chat"), icon: .newSession, disabled: !host.state.isConnected || locked, action: new))
    }
    if !this.isEmpty { items.append(.more(String(localized: "This chat"), icon: .edit, this)) }
    let away = bot.allChats.count { $0.archived }
    if away > 0 {
      items.append(
        .row(
          String(localized: "Archived chats"), icon: .archiveBox, value: away.formatted(.number), action: archived))
    }
    return items
  }

  /// The chat on screen, those that wait for the user and then the last used, in the order they had.
  private static func short(_ others: [BotChatLine]) -> [BotChatLine] {
    let first = others.filter(\.on) + others.filter { $0.waits && !$0.on } + others.filter { !$0.waits && !$0.on }
    let kept = Set(first.prefix(recent).map(\.id))
    return others.filter { kept.contains($0.id) }
  }

  /// Opens the drawer, and says what matters most in the chats only that one lists.
  private static func allRow(_ count: Int, hidden: [BotChatLine], action: @escaping @MainActor () -> Void) -> PopItem {
    let waits = hidden.contains(where: \.waits)
    let item = PopItem.row(
      String(localized: "All chats"), icon: .search,
      value: waits ? String(localized: "Needs you") : count.formatted(.number), warm: waits, action: action)
    return !waits && hidden.contains(where: \.unread) ? item.tail(BotChatDot()) : item
  }

  private static func row(_ line: BotChatLine, pick: @escaping (String) -> Void) -> PopItem {
    // One mark at the end, for what matters most: it waits, it works, it has something new, else when.
    let item = PopItem.row(
      line.name, icon: line.icon, value: line.waits ? String(localized: "Needs you") : line.time, warm: line.waits,
      on: line.on
    ) {
      if !line.on { pick(line.id) }
    }
    if line.waits { return item }
    if line.working { return item.tail(DotMatrix(phase: .chase, size: 15, tint: Palette.fox)) }
    if line.unread { return item.tail(BotChatDot()) }
    return item
  }
}

/// All chats of a Bot but those put away, to search and open.
struct BotAllChatsDrawer: View {
  let host: HostModel
  let botId: String
  let current: String
  /// An external Bot's: the account's conversations, and opening one that is in no chat here yet.
  var conversations: [ExternalConversation] = []
  var openConversation: (String) -> Void = { _ in }
  let open: (String) -> Void

  @State private var query = ""
  @Environment(\.putAway) private var putAway

  private var words: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

  private var lines: [BotChatLine] {
    guard let bot = host.bot(botId) else { return [] }
    let (main, others) = BotChatLine.all(bot, on: host, current: current)
    return ([main] + others).filter { words.isEmpty || $0.name.localizedCaseInsensitiveContains(words) }
  }

  private var elsewhere: [ExternalConversation] {
    (host.bot(botId)?.elsewhere(conversations) ?? []).filter {
      words.isEmpty || $0.shownTitle.localizedCaseInsensitiveContains(words)
    }
  }

  var body: some View {
    let lines = lines
    let elsewhere = elsewhere
    VStack(spacing: 0) {
      DrawerBar(title: Text("All chats"))
      SearchField(prompt: Text("Search chats"), text: $query, raised: true)
        .padding(.horizontal, 16).padding(.bottom, 4)
      if lines.isEmpty && elsewhere.isEmpty {
        ContentUnavailableView.search(text: query)
      } else {
        Form {
          if elsewhere.isEmpty {
            Section { ForEach(lines) { line in row(line) } }
          } else {
            if !lines.isEmpty {
              Section("Opened in Tutti") { ForEach(lines) { line in row(line) } }
            }
            Section("Other conversations in \(host.bot(botId)?.external?.provider.appName ?? "")") {
              ForEach(elsewhere) { one in row(one) }
            }
          }
        }
        .deskForm()
        .scrollDismissesKeyboard(.immediately)
      }
    }
    .drawerHeight(.half(460, tall: 720))
  }

  private func row(_ line: BotChatLine) -> some View {
    Button {
      putAway()
      if !line.on { open(line.id) }
    } label: {
      HStack(spacing: 10) {
        Label {
          Text(verbatim: line.name).foregroundStyle(Palette.ink).fontWeight(line.on ? .medium : .regular)
            .lineLimit(2).multilineTextAlignment(.leading)
        } icon: {
          Image(icon: line.icon)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        mark(line)
        if line.on { Image(icon: .check).font(Typography.icon(15, .semibold)).foregroundStyle(Palette.ink) }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(line.on ? .isSelected : [])
  }

  private func row(_ one: ExternalConversation) -> some View {
    Button {
      putAway()
      openConversation(one.id)
    } label: {
      HStack(spacing: 10) {
        Label {
          Text(verbatim: one.shownTitle).foregroundStyle(Palette.ink).lineLimit(2).multilineTextAlignment(.leading)
        } icon: {
          Image(icon: .chat)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if let time = one.time(on: host) {
          Text(verbatim: time).font(Typography.facts).foregroundStyle(Palette.ink3).fixedSize()
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(!host.state.isConnected)
  }

  @ViewBuilder private func mark(_ line: BotChatLine) -> some View {
    if line.waits {
      Text("Needs you").font(Typography.facts).foregroundStyle(Palette.att).fixedSize()
    } else if line.working {
      DotMatrix(phase: .chase, size: 15, tint: Palette.fox)
    } else if line.unread {
      BotChatDot()
    } else if let time = line.time {
      Text(verbatim: time).font(Typography.facts).foregroundStyle(Palette.ink3).fixedSize()
    }
  }
}

/// The chats put away, to open, take back or delete.
struct BotArchivedChatsDrawer: View {
  let host: HostModel
  let botId: String
  let open: (String) -> Void

  @State private var query = ""
  @State private var deleting: BotChat?
  @State private var busy: String?
  @State private var failure: String?
  @Environment(\.putAway) private var putAway

  private var bot: BotView? { host.bot(botId) }
  private var online: Bool { host.state.isConnected }

  private var chats: [BotChat] {
    guard let bot else { return [] }
    let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let filtered = bot.allChats.filter {
      $0.archived && (words.isEmpty || title($0).localizedCaseInsensitiveContains(words))
    }
    return recentChats(filtered, on: host)
  }

  private func title(_ chat: BotChat) -> String {
    bot.map { BotDisplay.chatTitle(chat, bot: $0, on: host) } ?? chat.title
  }

  var body: some View {
    let chats = chats
    VStack(spacing: 0) {
      DrawerBar(title: Text("Archived chats"))
      if chats.isEmpty && query.isEmpty {
        ContentUnavailableView("No archived chats", image: .archiveBox)
      } else {
        Form {
          if !query.isEmpty || chats.count > 6 {
            SearchField(prompt: Text("Search chats"), text: $query, raised: true).formBareRow()
          }
          Section {
            ForEach(chats) { chat in row(chat) }
          } footer: {
            FormFootnoteMark {
              if let provider = bot?.external?.provider {
                Text("They are put away in Tutti alone and stay in \(provider.appName).")
              } else {
                Text("What was learned in them stays in the shared memory.")
              }
            }
          }
        }
        .deskForm()
      }
    }
    .drawerHeight(.half(420, tall: 720))
    .alert(
      deleting.map { String(localized: "Delete “\(title($0))”?") } ?? "",
      isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting
    ) { chat in
      Button("Delete permanently", role: .destructive) { delete(chat) }
      Button("Cancel", role: .cancel) {}
    } message: { _ in
      Text("Its messages are gone for good. Memory, files and running work are not affected.")
    }
    .failureAlert($failure)
  }

  private func row(_ chat: BotChat) -> some View {
    HStack(spacing: 10) {
      Button {
        putAway()
        open(chat.id)
      } label: {
        TwoLineLabel(
          title: Text(verbatim: title(chat)).foregroundStyle(Palette.ink),
          note: chat.updatedAt > 0 ? Text(verbatim: BotV2Labels.relativeTime(host.clock.local(chat.updatedAt))) : nil,
          icon: .chat
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      Button("Restore") { restore(chat) }
        .buttonStyle(.secondary(.small))
        .disabled(!online || busy == chat.id)
    }
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      if bot?.isExternal != true {
        Button(role: .destructive) {
          deleting = chat
        } label: {
          Label("Delete", image: .trash)
        }
        .disabled(!online)
      }
    }
    .contextMenu {
      Button {
        restore(chat)
      } label: {
        Label("Restore", image: .undo)
      }
      .disabled(!online)
      if bot?.isExternal != true {
        Button(role: .destructive) {
          deleting = chat
        } label: {
          Label("Delete…", image: .trash)
        }
        .disabled(!online)
      }
    }
  }

  private func restore(_ chat: BotChat) {
    busy = chat.id
    Task {
      defer { busy = nil }
      do {
        _ = try await host.restoreBotChat(botId: botId, chatId: chat.id)
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  private func delete(_ chat: BotChat) {
    Task {
      do {
        _ = try await host.deleteBotChat(botId: botId, chatId: chat.id)
      } catch {
        failure = host.words(for: error)
      }
    }
  }
}

/// What came in from outside while the Bot was paused, and was turned away.
struct BotPausedCallsDrawer: View {
  let bot: BotView

  var body: some View {
    let calls = bot.pausedCalls ?? []
    VStack(spacing: 0) {
      DrawerBar(title: Text("Turned away while paused"))
      if calls.isEmpty {
        ContentUnavailableView("Nothing was turned away", image: .pause)
      } else {
        Form {
          Section {
            ForEach(calls) { call in
              HStack(alignment: .top, spacing: 12) {
                Image(icon: call.source == .webhook ? .webhook : .chat)
                  .font(Typography.icon(19)).foregroundStyle(Palette.iconInk).frame(width: 20, height: 20)
                BotRowText(
                  Text(
                    verbatim: call.chatTitle.map { $0.isEmpty ? call.title : "\(call.title) · \($0)" } ?? call.title),
                  note: call.text.isEmpty ? nil : Text(verbatim: call.text))
                Spacer(minLength: 8)
                Text(verbatim: BotV2Labels.shortRowTime(call.at))
                  .font(Typography.facts).foregroundStyle(Palette.ink3).fixedSize()
              }
            }
          }
        }
        .deskForm()
      }
    }
    .drawerHeight(.half(420, tall: 720))
  }
}

/// A channel's own mark on its colour (`.chn`), for the services whose mark the app has.
struct BotChannelMark: View {
  let key: String
  var size: CGFloat = 30

  var body: some View {
    let brand = BotChannelBrand(key: key)
    Image(icon: brand?.icon ?? .chat)
      .font(.system(size: size * 0.6))
      .foregroundStyle(brand == nil ? Palette.iconInk : .white)
      .frame(width: size, height: size)
      .background(brand?.ground ?? Palette.subtle, in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
      .accessibilityHidden(true)
  }
}

/// The mark and colour of a channel Kettu knows by name.
struct BotChannelBrand {
  let icon: ImageResource
  let ground: Color

  init?(key: String) {
    let key = key.lowercased()
    if key.contains("telegram") {
      icon = .telegram
      ground = Color(hex: 0x2AA1DA)
    } else if key.contains("discord") {
      icon = .discord
      ground = Color(hex: 0x5865F2)
    } else if key.contains("github") {
      icon = .github
      ground = Color(light: 0x24292F, dark: 0x3A4048)
    } else if key.contains("wechat") || key.contains("weixin") {
      icon = .wechat
      ground = Color(hex: 0x17B15E)
    } else if key.contains("slack") {
      icon = .slack
      ground = Color(hex: 0x4A154B)
    } else {
      return nil
    }
  }
}
