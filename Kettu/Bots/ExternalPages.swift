import KettuKit
import SwiftUI

// The pages of an external Bot: how its account is connected, the Bots that may hand it work, the
// jobs it was handed, and leaving it. Its role, memory, files and rights are at the service, so it
// has no pages for them.

extension ExternalProvider {
  /// "Open Muse", the way to the service's own app.
  var openWords: String { String(localized: "Open \(appName)") }
}

extension BotDisplay {
  /// How the account behind an external Bot does.
  static func accountState(_ bot: BotView) -> (words: String, ink: Color) {
    switch bot.externalTrouble {
    case .signedOut: (String(localized: "Needs sign-in"), Palette.att)
    case .unreachable: (String(localized: "Not reachable"), Palette.ink3)
    case .ready, nil: (String(localized: "Connected"), Palette.success)
    }
  }

  /// The jobs other Bots and the user's sessions handed to an external Bot, the latest first.
  static func externalJobs(_ bot: BotView) -> [BotHandoffView] {
    (bot.handoffs ?? []).filter { $0.toBotId == bot.id }.sorted { $0.createdAt > $1.createdAt }
  }
}

// MARK: - Identity

/// The ground of its avatar, and the way back to the service's mark from a picture of the user's.
struct ExternalPictureSection: View {
  let host: HostModel
  let bot: BotView
  let account: ExternalBotAccount

  var body: some View {
    Section {
      HStack(spacing: 16) {
        Text("Color").foregroundStyle(Palette.ink).frame(maxWidth: .infinity, alignment: .leading)
        ExternalSwatches(
          color: Binding(
            get: { bot.externalMark == nil ? nil : account.color },
            set: { host.setExternalColor(bot.id, $0) }))
      }
      if bot.externalMark == nil {
        Button("Use \(account.provider.name)’s mark") { host.setExternalColor(bot.id, account.color) }
          .foregroundStyle(Palette.primaryInk)
      }
    } footer: {
      FormFootnoteMark {
        Text("The ground of its picture, to tell your \(account.provider.name) accounts apart.")
      }
    }
    .disabled(!host.state.isConnected)
  }
}

// MARK: - Connection

/// Whose account it is, how it is reached and what is changed at the service instead.
struct ExternalConnectionPage: View {
  let host: HostModel
  let bot: BotView
  let account: ExternalBotAccount

  @State private var options: ExternalConnectOptions?
  @State private var signingIn = false

  private var provider: ExternalProvider { account.provider }
  private var online: Bool { host.state.isConnected }

  var body: some View {
    let state = BotDisplay.accountState(bot)
    Form {
      Section("Account") {
        HStack(spacing: 12) {
          ExternalTile(provider: provider, size: 34)
          BotRowText(Text(verbatim: provider.accountWords), note: facts.map { Text(verbatim: $0) })
            .frame(maxWidth: .infinity, alignment: .leading)
          Text(verbatim: state.words)
            .font(Typography.scaled(15, relativeTo: .subheadline)).foregroundStyle(state.ink).fixedSize()
        }
        .accessibilityElement(children: .combine)
        Button {
          signingIn = true
        } label: {
          ChevronRow {
            Label(provider == .cue ? "Change key" : "Sign in again", image: provider == .cue ? .key : .refresh)
          }
        }
        .foregroundStyle(Palette.ink)
        .disabled(!online)
        if bot.externalTrouble == .unreachable {
          Button {
            host.retryExternal(bot.id)
          } label: {
            Label("Try now", image: .plug)
          }
          .foregroundStyle(Palette.ink)
          .disabled(!online)
        }
      }
      Section {
        Toggle(
          isOn: Binding(get: { account.receiveOff != true }, set: { host.setExternalReceive(bot.id, $0) })
        ) {
          BotRowText(
            Text("Messages it sends on its own"), note: Text("When \(bot.name) writes to you, it shows up here"))
        }
        .disabled(!online)
      }
      Section(provider == .muse ? "Connector" : "Connected through") {
        HStack(spacing: 12) {
          Image(icon: .plug).font(Typography.icon(19)).foregroundStyle(Palette.iconInk).frame(width: 22)
          BotRowText(way, note: wayNote).frame(maxWidth: .infinity, alignment: .leading)
          Text(kind).font(Typography.scaled(15, relativeTo: .subheadline)).foregroundStyle(Palette.ink2).fixedSize()
        }
        .accessibilityElement(children: .combine)
      }
      Section {
        Link(destination: provider.link) {
          HStack(spacing: 12) {
            Image(icon: .shield).font(Typography.icon(19)).foregroundStyle(Palette.iconInk).frame(width: 22)
            BotRowText(
              Text("Permissions and memory"),
              note: Text("What \(bot.name) can reach and remembers is changed in \(provider.appName)")
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(icon: .external).font(Typography.icon(15)).foregroundStyle(Palette.faint)
          }
        }
      } header: {
        Text("Managed in \(provider.appName)")
      } footer: {
        FormFootnoteMark {
          Text("The sign-in and the copies of its chats are kept on \(host.displayName) alone.")
        }
      }
    }
    .botPage(Text("Connection"), bot: bot, on: host)
    .drawer(isPresented: $signingIn) { ExternalSignInDrawer(host: host, bot: bot) }
    .task(id: online) {
      guard online else { return }
      await host.refreshExternal(bot.id)
      if provider == .muse { options = try? await host.client.externalOptions(provider) }
    }
  }

  /// Who is signed in and when the service last answered.
  private var facts: String? {
    let state = bot.externalState
    let synced = state?.syncedAt.map {
      String(localized: "synced \(BotV2Labels.relativeTime(host.clock.local($0)))")
    }
    let parts = [state?.accountName, synced].compactMap(\.self).filter { !$0.isEmpty }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }

  private var kind: LocalizedStringKey {
    switch provider {
    case .muse: "Unofficial"
    case .cue: "Official API"
    case .dots: "Experimental"
    }
  }

  private var way: Text {
    switch provider {
    case .muse: Text(verbatim: ["mused", options?.muse?.version].compactMap(\.self).joined(separator: " "))
    case .cue: Text(verbatim: "Manus API")
    case .dots: Text("The ChatGPT sign-in of Codex")
    }
  }

  private var wayNote: Text {
    switch provider {
    case .muse: Text("Open source (MIT), runs on \(host.displayName), updated with Tutti")
    case .cue: Text("With the key you made, kept in the keychain of \(host.displayName)")
    case .dots: Text("A change at OpenAI may break it")
    }
  }
}

// MARK: - Other Bots

/// Whether other Bots may hand it work, and the ones that no longer ask first.
struct ExternalOthersPage: View {
  let host: HostModel
  let bot: BotView
  let account: ExternalBotAccount

  private var collab: BotCollab { bot.collab ?? .standard }
  private var online: Bool { host.state.isConnected }

  var body: some View {
    let allowed = account.handoffAllowed ?? []
    let service = account.provider == .dots ? account.provider.appName : account.provider.name
    Form {
      Section {
        Toggle(
          isOn: Binding(
            get: { collab.acceptHandoffs },
            set: { on in
              var next = collab
              next.acceptHandoffs = on
              host.saveBot(bot.id, BotChanges(collab: next))
            })
        ) {
          BotRowText(
            Text("Other Bots can hand work over while you are there"),
            note: Text(
              "The work is sent to your \(service) account, and the result goes back only to the Bot that handed it over"
            ))
        }
        .disabled(!online)
      } footer: {
        FormFootnoteMark {
          Text("\(bot.name) only answers the work it is given. It never turns to the Bots in Tutti.")
        }
      }
      if !allowed.isEmpty {
        Section {
          ForEach(allowed, id: \.botId) { row($0) }
        } header: {
          Text("Allowed without asking")
        } footer: {
          FormFootnoteMark {
            Text("Bots you chose “Always allow” for hand work over without asking you.")
          }
        }
      }
    }
    .botPage(Text("Other Bots"), bot: bot, on: host)
  }

  private func row(_ allowed: ExternalBotAccount.Allowed) -> some View {
    let other = host.bot(allowed.botId)
    return HStack(spacing: 12) {
      if let other {
        BotAvatarView(
          avatar: other.avatar, size: 30, status: other.status, host: host, botId: other.id, fallbackName: other.name,
          ground: Palette.card, showStatusDot: false)
      } else {
        Image(icon: .bot).font(Typography.icon(19)).foregroundStyle(Palette.iconInk).frame(width: 30)
      }
      BotRowText(
        Text(verbatim: other?.name ?? String(localized: "A Bot no longer here")),
        note: Text("Allowed \(BotV2Labels.relativeTime(host.clock.local(allowed.at)))")
      )
      .frame(maxWidth: .infinity, alignment: .leading)
      Button("Ask every time") { host.revokeExternalHandoff(bot.id, from: allowed.botId) }
        .buttonStyle(.secondary(.small))
        .disabled(!online)
    }
  }
}

// MARK: - Pause and disconnect

struct ExternalLifecyclePage: View {
  let host: HostModel
  let bot: BotView
  let account: ExternalBotAccount

  @Environment(AppModel.self) private var app
  @State private var leaving = false

  var body: some View {
    Form {
      Section {
        Toggle(isOn: Binding(get: { bot.paused }, set: { host.setBotPaused(bot.id, paused: $0) })) {
          TwoLineLabel(
            title: Text("Pause"),
            note: bot.paused
              ? Text("Once resumed, the messages from this time are filled in")
              : Text("Tutti stops sending and receiving; \(account.provider.name) itself goes on"),
            icon: .pause)
        }
      }
      Section {
        Button {
          leaving = true
        } label: {
          ChevronRow {
            TwoLineLabel(
              title: Text("Disconnect \(bot.name)…").foregroundStyle(Palette.danger),
              note: Text("Takes it out of Tutti; the chats in \(account.provider.appName) stay"), icon: .plug)
          }
        }
        .buttonStyle(.plain)
      }
    }
    .disabled(!host.state.isConnected)
    .botPage(Text("Pause and disconnect"), bot: bot, on: host)
    .drawer(isPresented: $leaving) {
      ExternalDisconnectDrawer(host: host, bot: bot, provider: account.provider) { app.closeBot(bot.id) }
    }
  }
}

/// Takes an account out of Kettu: what goes from the computer and what stays at the service.
struct ExternalDisconnectDrawer: View {
  let host: HostModel
  let bot: BotView
  let provider: ExternalProvider
  let onDisconnected: () -> Void

  @Environment(\.putAway) private var putAway
  @State private var busy = false
  @State private var failure: String?

  private var chats: Int { bot.allChats.count { $0.sessionId != nil } }

  var body: some View {
    VStack(spacing: 0) {
      DrawerBar(title: Text("Disconnect \(bot.name)?"))
      VStack(alignment: .leading, spacing: 4) {
        if chats > 0 {
          Text(
            "Tutti removes the sign-in from \(host.displayName), and its copies of ^[\(chats) chat](inflect: true)."
          )
        } else {
          Text("Tutti removes the sign-in from \(host.displayName).")
        }
        Text("The chats in \(provider.appName) stay as they are, and you can connect again later.")
      }
      .font(Typography.scaled(15, relativeTo: .subheadline))
      .foregroundStyle(Palette.ink2)
      .lineSpacing(3)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 20)
      .padding(.top, 10)
      if let failure {
        Banner(tone: .bad) { Text(verbatim: failure) }.padding(.horizontal, 16).padding(.top, 14)
      }
      HStack(spacing: 10) {
        Button("Cancel", action: putAway).buttonStyle(.secondary(.large, fill: true))
        Button("Disconnect", role: .destructive, action: disconnect).buttonStyle(.danger(.large, fill: true))
          .disabled(!host.state.isConnected)
      }
      .disabled(busy)
      .padding(.horizontal, 16)
      .padding(.top, 18)
      .padding(.bottom, 16)
    }
    .drawerHeight(.fit)
  }

  private func disconnect() {
    busy = true
    failure = nil
    Task {
      defer { busy = false }
      do {
        try await host.deleteBot(bot.id)
        putAway()
        onDisconnected()
      } catch {
        failure = host.words(for: error)
      }
    }
  }
}

// MARK: - Jobs

/// The work other Bots and the user's sessions handed to it; each opens the chat it was sent in.
struct ExternalJobsView: View {
  let host: HostModel
  let bot: BotView

  @Environment(AppModel.self) private var app

  var body: some View {
    let jobs = BotDisplay.externalJobs(bot)
    let running = jobs.filter { $0.status == .running }
    let over = jobs.filter { $0.status != .running }
    List {
      if !running.isEmpty {
        BotListHeader(title: Text("Working"), count: running.count)
        ForEach(running) { row($0) }
      }
      if !over.isEmpty {
        BotListHeader(title: Text("Handed back"), count: over.count)
        ForEach(over) { row($0) }
      }
      if jobs.isEmpty {
        BotDetailEmptyStage(
          icon: .taskDaily, title: Text("Nothing handed to it yet"),
          description: Text("Work other Bots and sessions hand to it shows up here.")
        )
        .botRow()
      }
    }
    .botList()
  }

  private func row(_ job: BotHandoffView) -> some View {
    let from = job.fromBotId.flatMap { host.bot($0) }
    let chat = job.chatId.flatMap { id in bot.allChats.first { $0.id == id && !$0.archived } }
    let time = job.status == .running ? nil : BotV2Labels.shortRowTime(host.clock.local(job.endedAt ?? job.createdAt))
    return Button {
      if let chat { app.open(.botChat(BotChatRoute(hostId: host.id, botId: bot.id, chatId: chat.id))) }
    } label: {
      BotListRow(title: job.title.isEmpty ? String(localized: "Handed-off task") : job.title, time: time) {
        BotRowTile(raised: from != nil) {
          if let from {
            BotAvatarView(
              avatar: from.avatar, size: 22, host: host, botId: from.id, fallbackName: from.name, ground: Palette.card,
              showStatusDot: false, quiet: true)
          } else {
            Image(icon: job.fromBotId == nil ? .chat : .bot).font(Typography.icon(17))
          }
        }
      } lines: {
        HStack(spacing: 6) {
          if job.status == .running { DotMatrix(phase: .chase, size: 11, tint: Palette.fox) }
          Text(verbatim: "\(giver(job, from)) · \(outcome(job, in: chat))").lineLimit(1)
        }
      }
    }
    .buttonStyle(.plain)
    .disabled(chat == nil)
    .botRow()
  }

  private func giver(_ job: BotHandoffView, _ from: BotView?) -> String {
    guard job.fromBotId != nil else { return String(localized: "From a session") }
    return String(localized: "From \(from?.name ?? String(localized: "A Bot no longer here"))")
  }

  private func outcome(_ job: BotHandoffView, in chat: BotChat?) -> String {
    switch job.status {
    case .running:
      let asks = chat?.sessionId.flatMap { host.summary($0) }?.status == .awaitingPermission
      return asks ? String(localized: "Needs your approval") : String(localized: "Working on it")
    case .completed: return String(localized: "Handed back")
    case .failed: return String(localized: "Not done")
    }
  }
}
