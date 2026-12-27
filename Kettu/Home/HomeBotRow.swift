import KettuKit
import SwiftUI

/// What a Bot does now, as its row says it: a word in front when there is one to say, then the
/// thing it is about.
struct HomeBotLine: Equatable {
  enum State: Equatable { case waits, runs, done, paused, quiet, signedOut }

  let state: State
  let text: String
  /// When it was last at it, for the row's end while nothing is going on.
  let at: Double?

  @MainActor init(_ item: HostBot) {
    let bot = item.bot
    let host = item.host
    let requests = host.requests(forBot: bot.id)
    let latest = requests.filter { $0.endedAt != nil }.max { ($0.endedAt ?? 0) < ($1.endedAt ?? 0) }
    at = bot.lastActivityAt ?? latest?.endedAt
    if bot.externalTrouble == .signedOut, !bot.paused {
      state = .signedOut
      text = ""
    } else if bot.needsYouCount > 0 || bot.status == .needsYou || host.waitingBotWorkCount(for: bot.id) > 0 {
      state = .waits
      text = requests.first { $0.status == .waitingUser }?.title ?? Self.chatTitle(bot, host) ?? bot.description
    } else if bot.paused {
      state = .paused
      text = bot.description
    } else if bot.activeCount > 0 || bot.status == .running {
      state = .runs
      text = requests.first { $0.status == .running }?.title ?? Self.chatTitle(bot, host) ?? bot.description
    } else if bot.unread {
      state = .done
      text =
        (bot.isExternal ? Self.replied(bot, host) : Self.said(latest) ?? Self.chatTitle(bot, host))
        ?? bot.description
    } else {
      state = .quiet
      text = (bot.isExternal ? Self.replied(bot, host) : Self.said(latest)) ?? bot.description
    }
  }

  /// The last thing an external Bot said in its main chat: it does no jobs of its own to tell of.
  @MainActor private static func replied(_ bot: BotView, _ host: HostModel) -> String? {
    let said = (bot.defaultChat?.sessionId ?? bot.mainSessionId).flatMap { host.summary($0)?.lastTurn?.summary }
    return said.flatMap { $0.isEmpty ? nil : ReplyAccessibilityText.plain($0) }
  }

  private static func said(_ request: BotRequest?) -> String? {
    guard let request else { return nil }
    let summary = request.summary?.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
    return ReplyAccessibilityText.plain(summary.isEmpty ? request.title : summary)
  }

  /// The main chat's own title, once it has one.
  @MainActor private static func chatTitle(_ bot: BotView, _ host: HostModel) -> String? {
    if let chat = bot.defaultChat {
      let summaryTitle = (chat.sessionId ?? bot.mainSessionId).flatMap { host.summary($0)?.title }
      if let manual = chat.resolvedTitle(summaryTitle: summaryTitle, isDefault: true) { return manual }
      if let summary = summaryTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
        return summary
      }
    }
    return bot.mainSessionId
      .flatMap { host.summary($0)?.title?.trimmingCharacters(in: .whitespacesAndNewlines) }
      .flatMap { $0.isEmpty ? nil : $0 }
  }
}

extension BotView {
  /// Its chats that are not put away, the main one first.
  var openChats: [BotChat] {
    let open = (chats ?? []).filter { !$0.archived }
    let main = defaultChatId ?? open.first { $0.kind == .main }?.id
    return open.filter { $0.id == main } + open.filter { $0.id != main }
  }

  /// Where Home keeps whether its chats are open under it.
  func chatsFoldKey(on hostId: String) -> String { "bot:\(hostId)/\(id)" }
}

/// A Bot on Home. A tap opens its main chat; its chats, when it has several, open under it.
struct HomeBotRow: View {
  let item: HostBot
  /// In the flat list, the computer it lives on.
  var place: String?
  var selected = false
  @Environment(AppModel.self) private var app
  @Environment(\.dynamicTypeSize) private var typeSize
  /// The room the chats' button takes at the end of the second line.
  @ScaledMetric(relativeTo: .subheadline) private var chatsWidth: CGFloat = 84

  private var bot: BotView { item.bot }
  private var host: HostModel { item.host }

  var body: some View {
    let line = HomeBotLine(item)
    let chats = bot.openChats.count
    let key = bot.chatsFoldKey(on: host.id)
    let open = chats > 1 && app.folds.isOpen(key: key, defaultOpen: false)
    // At the accessibility sizes the chats' button has no room beside what the Bot does.
    let large = typeSize.isAccessibilitySize
    Button {
      app.open(BotRef(hostId: host.id, botId: bot.id))
    } label: {
      HStack(spacing: 12) {
        face(line.state)
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(verbatim: bot.name).font(Typography.scaled(17, .semibold, relativeTo: .body))
              .foregroundStyle(Palette.ink)
              .layoutPriority(large ? 1 : 0)
            // An external Bot's picture is its service's mark already.
            if bot.externalMark == nil { AgentMark(bot.agentId, size: 15) }
            if let place { Text(verbatim: place).font(Typography.facts).foregroundStyle(Palette.faint) }
            Spacer(minLength: 8)
            HomeRowEndView(end(line))
          }
          let word = word(line.state)
          if word != nil || !line.text.isEmpty || chats > 1 && !large {
            HStack(spacing: 5) {
              if let word {
                word.fontWeight(.semibold)
                  .foregroundStyle(line.state == .waits || line.state == .signedOut ? Palette.att : Palette.ink)
                  .layoutPriority(1)
              }
              Text(verbatim: line.text).foregroundStyle(Palette.ink2)
              Spacer(minLength: chats > 1 && !large ? chatsWidth : 0)
            }
            .font(Typography.scaled(15, relativeTo: .subheadline))
          }
          if chats > 1 && large {
            // The line the chats' button lies over.
            Text("\(chats) chats").font(Typography.scaled(15, relativeTo: .subheadline)).hidden()
          }
        }
        .lineLimit(1)
      }
      .homeRow(HomeSize.bot, dim: host.isOffline, selected: selected)
    }
    .buttonStyle(RowPressStyle())
    .accessibilityElement(children: .combine)
    .overlay(alignment: .bottomTrailing) {
      if chats > 1 {
        Button {
          withAnimation(.snappy(duration: 0.22)) { app.folds.set(key: key, open: !open) }
        } label: {
          HStack(spacing: 1) {
            Text("\(chats) chats").monospacedDigit()
            Image(icon: .chevronRight).font(Typography.icon(12)).rotationEffect(.degrees(open ? 90 : 0))
              .frame(width: 16)
          }
          .font(Typography.scaled(15, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink3)
          .padding(.trailing, HomeSize.edge)
          .padding(.leading, 12)
          .frame(height: large ? nil : 38)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(host.isOffline ? 0.62 : 1)
        .accessibilityHint(open ? Text("Double-tap to collapse") : Text("Double-tap to expand"))
      }
    }
    .contextMenu { HomeBotMenu(item: item) }
    .gesture(StraySwipe(leadingActions: bot.unread))
    .swipeActions(edge: .leading) {
      if bot.unread {
        SwipeButton(title: Text("Mark as read"), icon: .checkDouble, color: Palette.control) {
          host.markBotSeen(bot.id)
        }
      }
    }
  }

  private func face(_ state: HomeBotLine.State) -> some View {
    BotAvatarView(
      avatar: bot.avatar, size: HomeSize.face,
      status: state == .waits ? .needsYou : state == .runs ? .running : state == .paused ? .paused : .idle,
      unread: bot.unread, isPrivate: bot.isPrivate, offline: host.isOffline, host: host, botId: bot.id,
      fallbackName: bot.name, showStatusDot: false
    )
    .faceRow(FaceFlight.key(host, bot.id))
  }

  private func word(_ state: HomeBotLine.State) -> Text? {
    switch state {
    case .waits: Text("Needs you")
    case .runs: Text("Working")
    case .done: bot.isExternal ? nil : Text("Done")
    case .paused: Text("Paused")
    case .signedOut: Text("Needs sign-in")
    case .quiet: nil
    }
  }

  private func end(_ line: HomeBotLine) -> HomeRowEnd {
    switch line.state {
    case .waits: .waits
    case .runs: .runs(live: host.state.isConnected, step: nil)
    case .done: .unread
    case .paused, .quiet, .signedOut: line.at.map { .time(RelativeTime.brief(host.clock.local($0))) } ?? .none
    }
  }
}

/// Takes a sideways drag that no swipe action takes. Without it the row's button counts such a
/// drag as a tap once the finger lifts.
private struct StraySwipe: UIGestureRecognizerRepresentable {
  /// The list swipes this row from the left, so that way is left to it.
  let leadingActions: Bool

  func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

  func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
    let pan = UIPanGestureRecognizer()
    pan.delegate = context.coordinator
    context.coordinator.leadingActions = leadingActions
    return pan
  }

  func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
    context.coordinator.leadingActions = leadingActions
  }

  final class Coordinator: NSObject, UIGestureRecognizerDelegate {
    var leadingActions = false

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
      guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
      let speed = pan.velocity(in: pan.view)
      // Up and down is the list's scroll.
      return abs(speed.x) > abs(speed.y) && !(leadingActions && speed.x > 0)
    }
  }
}

/// One of a Bot's chats, under it. A long press offers what its page does, and a swipe from the
/// right archives or deletes it, as for a session.
struct HomeBotChatRow: View {
  let item: HostBot
  let chat: BotChat
  let main: Bool
  var selected = false
  @Environment(AppModel.self) private var app
  @State private var renaming: BotChat?
  @State private var deleting: BotChat?

  var body: some View {
    let summary = chat.sessionId.flatMap { item.host.summary($0) }
    let choices = item.bot.choices(for: chat, sessionId: chat.sessionId)
    let offline = !item.host.state.isConnected
    Button {
      if main {
        app.open(BotRef(hostId: item.host.id, botId: item.bot.id))
      } else {
        app.open(.botChat(BotChatRoute(hostId: item.host.id, botId: item.bot.id, chatId: chat.id)))
      }
    } label: {
      HStack(spacing: 9) {
        Image(icon: main ? .home : chat.icon)
          .font(Typography.icon(17)).foregroundStyle(Palette.ink2).frame(width: 20)
        Text(verbatim: BotDisplay.chatTitle(chat, bot: item.bot, on: item.host))
          .font(Typography.scaled(16, relativeTo: .callout)).foregroundStyle(Palette.ink).lineLimit(1)
        Spacer(minLength: 8)
        HomeRowEndView(end(summary))
      }
      .homeRow(leading: HomeSize.chat, dim: item.host.isOffline, selected: selected)
    }
    .buttonStyle(RowPressStyle())
    .accessibilityElement(children: .combine)
    .contextMenu { menu(choices, offline: offline) }
    .swipeActions(edge: .trailing) {
      // Not the destructive role, which takes the row away before the user has confirmed.
      if choices.delete {
        SwipeButton(title: Text("Delete"), icon: .trash, color: Palette.dangerStrong) { deleting = chat }
          .disabled(offline)
      }
      if choices.archive {
        SwipeButton(title: Text("Archive"), icon: .archive, color: Palette.violet, action: archive)
          .disabled(offline)
      }
    }
    .botChatDialogs(
      renaming: $renaming, deleting: $deleting, bot: item.bot, host: item.host, sessionId: chat.sessionId,
      archived: { leave($0) }, deleted: { _, updated in leave(updated) })
  }

  @ViewBuilder private func menu(_ choices: BotChatChoices, offline: Bool) -> some View {
    Section {
      if choices.rename {
        Button {
          renaming = chat
        } label: {
          Label("Rename…", image: .edit)
        }
      }
      if choices.makeMain {
        Button {
          app.makeMainBotChat(chat, of: item.bot, on: item.host)
        } label: {
          Label("Make it the main chat", image: .home)
        }
      }
    }
    .disabled(offline)
    Section {
      if choices.archive {
        Button(action: archive) {
          Label("Archive", image: .archive)
        }
      }
      if choices.delete {
        Button("Delete…", image: .trash, role: .destructive) { deleting = chat }
          .destructiveMenuIcon()
      }
    }
    .disabled(offline)
  }

  private func archive() {
    app.archiveBotChat(chat, of: item.bot, on: item.host, sessionId: chat.sessionId) { leave($0) }
  }

  /// Beside the list, a page that shows a chat put away or deleted goes to the Bot's main chat.
  private func leave(_ updated: BotView) {
    app.botChatGone = BotChatGone(
      chat: BotFirstMessageTarget(hostId: item.host.id, botId: item.bot.id, chatId: chat.id),
      next: updated.defaultChat?.id ?? "main")
  }

  private func end(_ summary: SessionSummary?) -> HomeRowEnd {
    if summary?.waits == true { return .waits }
    if summary?.working == true { return .runs(live: item.host.state.isConnected, step: nil) }
    if summary?.attention == .unread { return .unread }
    let at = summary?.updatedAt ?? chat.updatedAt
    return at > 0 ? .time(RelativeTime.brief(item.host.clock.local(at))) : .none
  }
}

extension BotChat {
  /// The channel it comes from, or a chat.
  var icon: ImageResource {
    guard kind == .channel, let key = channel?.channelKey.lowercased() else { return .chat }
    let known: [(String, ImageResource)] = [
      ("telegram", .telegram), ("discord", .discord), ("slack", .slack), ("wechat", .wechat), ("weixin", .wechat),
    ]
    return known.first { key.contains($0.0) }?.1 ?? .message
  }
}

/// A Bot's long press: start something, look at it, then what changes it.
struct HomeBotMenu: View {
  let item: HostBot
  @Environment(AppModel.self) private var app

  var body: some View {
    let bot = item.bot
    let host = item.host
    let live = host.state.isConnected
    Section {
      if bot.canStartChat {
        Button {
          Task {
            if let chat = try? await host.newBotChat(bot.id) {
              app.open(.botChat(BotChatRoute(hostId: host.id, botId: bot.id, chatId: chat.chatId)))
            } else {
              app.open(BotRef(hostId: host.id, botId: bot.id))
            }
          }
        } label: {
          Label("New chat", image: .newSession)
        }
        .disabled(!live || bot.paused && bot.isExternal || bot.externalTrouble != nil)
      }
      Button {
        app.open(.botPanel(BotPanelRoute(hostId: host.id, botId: bot.id, tab: .tasks)))
      } label: {
        Label("Tasks", image: .plan)
      }
      Button {
        app.open(.botAbout(BotRef(hostId: host.id, botId: bot.id), chatSessionId: nil))
      } label: {
        Label(String(localized: "About Bot %@", defaultValue: "About \(bot.name)"), image: .info)
      }
    }
    Section {
      PinSystemMenuItem(target: PinPickerTarget(subject: .bot(host, bot)), disabled: !live)
      if !host.supportsSidebarPins {
        Button {
          HomeBotOrder.lead(item, among: app.hosts)
        } label: {
          Label("Move to top", image: .arrowUp)
        }
      }
      FollowMenuItem(subject: .bot(hostId: host.id, botId: bot.id))
      if bot.unread {
        Button {
          host.markBotSeen(bot.id)
        } label: {
          Label("Mark as read", image: .checkDouble)
        }
      }
      Button {
        host.setBotPaused(bot.id, paused: !bot.paused)
      } label: {
        Label(bot.paused ? "Resume" : "Pause", image: bot.paused ? .play : .pause)
      }
      .disabled(!live)
    }
  }
}
