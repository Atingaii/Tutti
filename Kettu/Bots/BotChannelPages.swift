import KettuKit
import SwiftUI
import UIKit

// Who can give a Bot work from outside: its chat channels and one channel's page.

/// The places it takes work from: Kettu itself, the services connected, and those it could connect.
struct BotChannelsPage: View {
  let host: HostModel
  let bot: BotView

  @State private var connecting: BotChannelView?

  private var online: Bool { host.state.isConnected }

  /// Connected or set up for this Bot, whether or not it is on.
  private func isUsed(_ channel: BotChannelView) -> Bool {
    if channel.effectiveMode == .connections {
      guard let connection = channel.connection(for: bot.id) else { return false }
      return !connection.set.isEmpty || connection.state != .off
    }
    return bot.binding(for: channel.channelKey)?.enabled == true
  }

  var body: some View {
    let used = host.botChannels.filter(isUsed)
    let more = host.botChannels.filter { !isUsed($0) }
    Form {
      Section {
        LabeledContent {
          Text("Always on").fixedSize()
        } label: {
          TwoLineLabel(
            title: Text(verbatim: "Tutti"), note: Text("Its chats on your computers and phone"), icon: .phone)
        }
      } header: {
        Text("You")
      } footer: {
        if bot.isPrivate {
          FormFootnoteMark { Text("\(bot.name) is private, so nothing comes in from outside.") }
        }
      }
      if !used.isEmpty {
        Section {
          ForEach(used) { channel in row(channel) }
        } header: {
          CountedHeader(title: Text("Outside"), count: used.count)
        }
        .opacity(bot.isPrivate ? 0.5 : 1)
      }
      Section("Can connect") {
        ForEach(more) { channel in offer(channel) }
        NavigationLink(value: AppRoute.marketplace(hostId: host.id, tab: .plugins)) {
          HStack(spacing: 12) {
            Image(icon: .marketplace).font(.system(size: 17)).foregroundStyle(Palette.iconInk)
              .frame(width: 30, height: 30)
              .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
              .padding(.leading, -2)
            Text("More in the Marketplace").foregroundStyle(Palette.ink)
          }
        }
      }
    }
    .botPage(Text("Channels"), bot: bot, on: host)
    .task(id: online) { if online { await host.refreshBotChannels() } }
    .drawer(item: $connecting) { channel in
      if let spec = channel.connection {
        BotChannelConnectDrawer(
          host: host, botId: bot.id, channel: channel, spec: spec, existing: channel.connection(for: bot.id))
      }
    }
  }

  private func row(_ channel: BotChannelView) -> some View {
    let state = channel.connection(for: bot.id)?.state ?? channel.state
    let binding = bot.binding(for: channel.channelKey) ?? BotChannelBinding()
    return NavigationLink {
      BotChannelPage(host: host, botId: bot.id, channelKey: channel.channelKey)
    } label: {
      HStack(spacing: 12) {
        BotPluginIconTile(channel: channel, size: 30, cornerRadius: 9).padding(.leading, -2)
        BotRowText(
          Text(verbatim: channel.shownTitle(locale: WorkflowLocale.code)), note: note(channel, binding))
        Spacer(minLength: 8)
        HStack(spacing: 5) {
          Circle().fill(binding.enabled ? state.dot : Palette.faint).frame(width: 7, height: 7)
          Text(!binding.enabled ? "Off" : (binding.maxLevel ?? .read) == .read ? "Read only" : "Can change")
        }
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
        .fixedSize()
      }
    }
  }

  /// "@dev_habits_bot · only you": who it is there, and who it listens to or how it answers.
  private func note(_ channel: BotChannelView, _ binding: BotChannelBinding) -> Text {
    let connection = channel.connection(for: bot.id)
    let groups = (connection?.groups ?? []).filter { $0.state == .joined }
    let who = connection?.identity?.label ?? binding.scope?.first ?? "@\(bot.handle)"
    let how: String =
      if groups.isEmpty && channel.effectiveMode == .connections {
        String(localized: "only you")
      } else {
        switch binding.replyMode ?? "review_first" {
        case "auto": String(localized: "replies on its own")
        case "kettu_only": String(localized: "keeps replies in Tutti")
        default: String(localized: "shows you the reply first")
        }
      }
    return Text(verbatim: "\(who) · \(how)")
  }

  private func offer(_ channel: BotChannelView) -> some View {
    let title = channel.shownTitle(locale: WorkflowLocale.code)
    return HStack(spacing: 12) {
      BotPluginIconTile(channel: channel, size: 30, cornerRadius: 9).padding(.leading, -2)
      BotRowText(
        Text(verbatim: title),
        note: channel.shownDescription(locale: WorkflowLocale.code).map { Text(verbatim: $0) }
          ?? (channel.howToAsk.isEmpty
            ? nil : Text(verbatim: channel.howToAsk.replacingOccurrences(of: "{{handle}}", with: bot.handle))))
      Spacer(minLength: 8)
      Button("Connect") { connect(channel) }
        .buttonStyle(.secondary(.small))
        .disabled(!online)
        .accessibilityLabel("Connect \(title)")
    }
  }

  private func connect(_ channel: BotChannelView) {
    if channel.effectiveMode == .connections, channel.connection != nil {
      connecting = channel
      return
    }
    Task {
      do {
        _ = try await host.bindBotChannel(
          botId: bot.id, channelKey: channel.channelKey, binding: BotChannelBindingPatch(enabled: true))
      } catch {
        host.actionError = host.words(for: error)
      }
    }
  }
}

extension BotChannelConnectionState {
  fileprivate var dot: Color {
    switch self {
    case .connected: Palette.online
    case .connecting, .reconnecting: Palette.limitWarn
    case .error: Palette.danger
    case .off: Palette.faint
    }
  }

  fileprivate var words: LocalizedStringKey {
    switch self {
    case .connected: "Receiving messages"
    case .connecting, .reconnecting: "Connecting…"
    case .error: "Can't connect"
    case .off: "Off"
    }
  }
}

// MARK: - One channel

/// One channel of a Bot: who it is there, whether it may change things, who it listens to, how it
/// answers in groups and where it works.
struct BotChannelPage: View {
  let host: HostModel
  let botId: String
  let channelKey: String

  @State private var connecting = false
  @State private var disconnecting = false
  @State private var testing = false
  @State private var pairing = false
  @State private var code: BotPairingCode?
  @State private var copiedPairCode = false
  @State private var pairCodeResetTask: Task<Void, Never>?
  @State private var scopeDraft = ""

  private var bot: BotView? { host.bot(botId) }
  private var channel: BotChannelView? { host.botChannels.first { $0.channelKey == channelKey } }
  private var binding: BotChannelBinding { bot?.binding(for: channelKey) ?? BotChannelBinding() }
  private var connection: BotChannelConnectionView? { channel?.connection(for: botId) }
  private var online: Bool { host.state.isConnected }
  private var ownConnection: Bool { channel?.effectiveMode == .connections }
  private var set: Bool { connection?.set.isEmpty == false }

  var body: some View {
    if let bot, let channel {
      page(bot, channel)
    } else {
      ContentUnavailableView("Channel not found", image: .plug)
    }
  }

  private func page(_ bot: BotView, _ channel: BotChannelView) -> some View {
    let title = channel.shownTitle(locale: WorkflowLocale.code)
    let groups = connection?.groups ?? []
    return Form {
      Section { head(bot, channel) }
      Section {
        Toggle(
          isOn: Binding(
            get: { (binding.maxLevel ?? .read) != .read },
            set: { bind(BotChannelBindingPatch(maxLevel: $0 ? .commands : .read)) })
        ) {
          BotRowText(Text("Can change things"), note: Text("Off, it only reads. On, it works within its grants."))
        }
        if let level = binding.maxLevel, level != .read {
          BotChoiceRow(title: Text("How far"), value: BotV2Labels.grantLevelTitle(level)) {
            [BotGrantLevel.write, .commands].map { next in
              .row(BotV2Labels.grantLevelTitle(next), on: next == level, disabled: !online) {
                bind(BotChannelBindingPatch(maxLevel: next))
              }
            }
          }
        }
      }
      .disabled(!online)
      if channel.capabilities.pairing != false, !ownConnection || set || !(connection?.owners ?? []).isEmpty {
        listens(bot, channel, groups.filter { $0.state == .joined })
      }
      ForEach(groups.filter { $0.state == .asking }) { group in
        Section { asking(group, bot) }
      }
      if channel.capabilities.group == true { replies }
      Section("Where it works") {
        BotChoiceRow(
          title: Text("Project"), icon: .folder,
          value: binding.project?.name ?? String(localized: "\(bot.name)’s workspace")
        ) { projects(bot) }
        BotChoiceRow(title: Text("Agent"), icon: .cpu, value: agent(bot)) { agents(bot) }
      }
      .disabled(!online)
      if channel.capabilities.scopes == true { scopes(bot) }
    }
    .botPage(Text(verbatim: title), bot: bot, on: host)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        PopButton(items: { menu(channel) }) { Image(icon: .more) }.accessibilityLabel("More")
      }
    }
    .drawer(isPresented: $connecting) {
      if let spec = channel.connection {
        BotChannelConnectDrawer(host: host, botId: bot.id, channel: channel, spec: spec, existing: connection)
      }
    }
    .alert("Disconnect \(title)?", isPresented: $disconnecting) {
      Button("Disconnect", role: .destructive) { disconnect() }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Its key is deleted from \(host.displayName) and \(bot.name) stops hearing messages here.")
    }
  }

  // MARK: - Head

  private func head(_ bot: BotView, _ channel: BotChannelView) -> some View {
    let state = (ownConnection ? connection?.state : channel.state) ?? .off
    let shown = binding.enabled ? state : .off
    let detail = ownConnection ? connection?.detail : channel.detail
    return HStack(spacing: 14) {
      BotPluginIconTile(channel: channel, size: 52, cornerRadius: 14)
      VStack(alignment: .leading, spacing: 3) {
        Text(verbatim: connection?.identity?.label ?? "@\(bot.handle)")
          .font(Typography.scaled(19, .semibold, relativeTo: .title3)).foregroundStyle(Palette.ink)
          .lineLimit(1).minimumScaleFactor(0.8)
        HStack(spacing: 6) {
          Circle().fill(shown.dot).frame(width: 7, height: 7)
          Text(shown.words)
        }
        .font(Typography.scaled(14, relativeTo: .subheadline)).foregroundStyle(Palette.ink3)
        if connection?.conflict == true {
          Text("Something else uses the same bot key. Disconnect it there.")
            .font(Typography.facts).foregroundStyle(Palette.danger)
        } else if state == .error, let detail, !detail.isEmpty {
          Text(verbatim: detail).font(Typography.facts).foregroundStyle(Palette.danger).lineLimit(3)
        }
      }
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 6)
    .padding(.bottom, -4)
    .formBareRow()
  }

  // MARK: - Who it listens to

  private func listens(_ bot: BotView, _ channel: BotChannelView, _ groups: [BotChannelGroupView]) -> some View {
    let code = code ?? (ownConnection ? connection?.pairingCode : channel.pairingCode)
    return Section {
      ForEach(connection?.owners ?? []) { owner in
        HStack(spacing: 12) {
          Image(icon: .user).font(Typography.icon(19)).foregroundStyle(Palette.iconInk).frame(width: 22)
          BotRowText(
            Text("Your account"),
            note: Text(
              "\(owner.label.isEmpty ? owner.id : owner.label) · paired \(BotV2Labels.shortRowTime(owner.pairedAt))"))
          Spacer(minLength: 8)
          Button("Unpair") { unpair(owner) }.buttonStyle(.secondary(.small)).disabled(!online)
        }
      }
      ForEach(groups) { group in
        HStack(spacing: 12) {
          Image(icon: .users).font(Typography.icon(19)).foregroundStyle(Palette.iconInk).frame(width: 22)
          BotRowText(
            Text(verbatim: group.title),
            note: group.lastAt.map { Text("Group · last asked \(BotV2Labels.relativeTime(host.clock.local($0)))") }
              ?? Text("Group"))
          Spacer(minLength: 8)
          Button("Remove") { remove(group) }.buttonStyle(.secondary(.small)).disabled(!online)
        }
        .swipeActions(edge: .trailing) {
          Button("Remove", role: .destructive) { remove(group) }.disabled(!online)
        }
      }
      if let code, code.expiresAt > host.clock.hostMs() {
        HStack(spacing: 12) {
          BotRowText(
            Text(verbatim: "/pair \(code.code)").font(Typography.mono(17, relativeTo: .body, weight: .semibold)),
            note: copiedPairCode
              ? Text("Copied on this device · clears in 60 seconds.")
              : Text("Send this to it in a private message."))
          Spacer(minLength: 8)
          BotCopyButton(text: "/pair \(code.code)", sensitive: true) {
            copiedPairCode = true
            pairCodeResetTask?.cancel()
            pairCodeResetTask = Task {
              try? await Task.sleep(for: .seconds(4))
              guard !Task.isCancelled else { return }
              copiedPairCode = false
            }
          }
        }
      } else {
        Button(action: pair) {
          Label(pairing ? "Making a code…" : "Pair an account", image: .userAdd).labelStyle(TintedLabelStyle())
        }
        .disabled(!online || pairing)
      }
    } header: {
      Text("Who it listens to")
    }
  }

  private func asking(_ group: BotChannelGroupView, _ bot: BotView) -> some View {
    VStack(alignment: .leading, spacing: 11) {
      HStack(spacing: 12) {
        Image(icon: .users).font(Typography.icon(19)).foregroundStyle(Palette.att).frame(width: 22)
        BotRowText(
          Text("\(group.title) wants \(bot.name)"),
          note: group.ask.map { Text(verbatim: "\($0.senderLabel): “\($0.text)”") })
      }
      HStack(spacing: 8) {
        Button("Don’t join") { answer(group, join: false) }.buttonStyle(.secondary(.regular, fill: true))
        Button("Join") { answer(group, join: true) }.buttonStyle(.primary(.regular, fill: true))
      }
      .disabled(!online)
    }
    .padding(.vertical, 3)
  }

  // MARK: - Replies

  private var replies: some View {
    let mode = binding.replyMode ?? "review_first"
    return Section("Replies in groups") {
      reply("Show me first", "Waits under Needs you until you send it", "review_first", mode)
      reply("Reply on its own", nil, "auto", mode)
      reply("Keep in Tutti", nil, "kettu_only", mode)
      BotChoiceRow(
        title: Text("Length"),
        value: binding.replyLength == "full" ? String(localized: "Full reply") : String(localized: "Summary")
      ) {
        [
          .row(String(localized: "Summary"), on: binding.replyLength != "full", disabled: !online) {
            bind(BotChannelBindingPatch(replyLength: "summary"))
          },
          .row(String(localized: "Full reply"), on: binding.replyLength == "full", disabled: !online) {
            bind(BotChannelBindingPatch(replyLength: "full"))
          },
        ]
      }
    }
    .disabled(!online)
  }

  private func reply(_ title: LocalizedStringKey, _ note: LocalizedStringKey?, _ value: String, _ mode: String)
    -> some View
  {
    Button {
      if value != mode { bind(BotChannelBindingPatch(replyMode: value)) }
    } label: {
      HStack(spacing: 12) {
        BotRowText(Text(title), note: note.map { Text($0) }).frame(maxWidth: .infinity, alignment: .leading)
        BotPickMark(on: value == mode)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(value == mode ? .isSelected : [])
  }

  // MARK: - Where it works

  private func projects(_ bot: BotView) -> [PopItem] {
    [
      .row(String(localized: "\(bot.name)’s workspace"), icon: .home, on: binding.project == nil) {
        bind(BotChannelBindingPatch(project: .some(nil)))
      }
    ]
      + bot.grantedProjects.map { project in
        .row(project.name, art: ProjectFolderMark(size: 16), on: binding.project?.path == project.path) {
          bind(BotChannelBindingPatch(project: .some(project)))
        }
      }
  }

  private func agent(_ bot: BotView) -> String {
    guard let id = binding.start?.agentId else { return String(localized: "Same as \(bot.name)") }
    return [host.agentName(id), binding.start?.model].compactMap { $0 }.joined(separator: " · ")
  }

  private func agents(_ bot: BotView) -> [PopItem] {
    let picked = binding.start?.agentId
    return [
      .row(String(localized: "Same as \(bot.name)"), on: picked == nil) {
        bind(BotChannelBindingPatch(start: .some(nil)))
      }
    ]
      + host.botAgentChoices.map { agent in
        .row(agent.name, art: AgentMark(agent.id, size: 18), on: picked == agent.id) {
          if picked != agent.id { bind(BotChannelBindingPatch(start: .some(BotChatStart(agentId: agent.id)))) }
        }
      }
  }

  /// For a service shared by every Bot: the places whose calls come to this one.
  private func scopes(_ bot: BotView) -> some View {
    Section {
      ForEach(binding.scope ?? [], id: \.self) { scope in
        Text(verbatim: scope).font(Typography.mono(14, relativeTo: .callout))
          .swipeActions(edge: .trailing) {
            Button("Remove", role: .destructive) {
              bind(BotChannelBindingPatch(scope: (binding.scope ?? []).filter { $0 != scope }))
            }
          }
      }
      HStack(spacing: 12) {
        TextField("Repository", text: $scopeDraft, prompt: Text(verbatim: "owner/repo"))
          .font(Typography.mono(14, relativeTo: .callout))
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .onSubmit(addScope)
        Button("Add", action: addScope)
          .buttonStyle(.secondary(.small))
          .disabled(scopeDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !online)
      }
    } header: {
      Text("Only from")
    } footer: {
      FormFootnoteMark { Text("Calls from these repositories go to \(bot.name). Swipe a row to remove it.") }
    }
  }

  private func addScope() {
    let scope = scopeDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !scope.isEmpty else { return }
    scopeDraft = ""
    let list = binding.scope ?? []
    if !list.contains(scope) { bind(BotChannelBindingPatch(scope: list + [scope])) }
  }

  // MARK: - Acting

  private func menu(_ channel: BotChannelView) -> [PopItem] {
    var items: [PopItem] = [
      .row(
        binding.enabled ? String(localized: "Turn off") : String(localized: "Turn on"),
        icon: binding.enabled ? .pause : .play, disabled: !online || (ownConnection && !set)
      ) { bind(BotChannelBindingPatch(enabled: !binding.enabled)) }
    ]
    if ownConnection {
      if set {
        items.append(
          .row(
            testing ? String(localized: "Testing…") : String(localized: "Test the connection"), icon: .checkCircle,
            disabled: !online || testing, action: test))
      }
      if channel.connection != nil {
        items.append(
          .row(
            set ? String(localized: "Change the key…") : String(localized: "Connect…"), icon: .key, disabled: !online
          ) { connecting = true })
      }
      if set {
        items.append(.line)
        items.append(
          .row(String(localized: "Disconnect…"), icon: .unlink, danger: true, disabled: !online) {
            disconnecting = true
          })
      }
    }
    return items
  }

  private func act(_ work: @escaping () async throws -> Void) {
    Task {
      do {
        try await work()
      } catch {
        host.actionError = host.words(for: error)
      }
    }
  }

  private func bind(_ patch: BotChannelBindingPatch) {
    act { _ = try await host.bindBotChannel(botId: botId, channelKey: channelKey, binding: patch) }
  }

  private func test() {
    testing = true
    act {
      defer { testing = false }
      let result = try await host.testBotChannel(channelKey, botId: botId)
      if result.ok {
        app.toast = Toast(message: result.label ?? String(localized: "It works"), action: String(localized: "OK")) {}
      } else {
        host.actionError = result.error ?? String(localized: "It didn't answer.")
      }
    }
  }

  private func pair() {
    pairing = true
    act {
      defer { pairing = false }
      code = try await host.startBotChannelPairing(channelKey, botId: ownConnection ? botId : nil)
    }
  }

  private func unpair(_ owner: BotChannelOwner) {
    act { try await host.unbindBotChannelOwner(botId: botId, channelKey: channelKey, ownerId: owner.id) }
  }

  private func answer(_ group: BotChannelGroupView, join: Bool) {
    act { try await host.answerBotChannelGroup(botId: botId, channelKey: channelKey, chatId: group.chatId, join: join) }
  }

  private func remove(_ group: BotChannelGroupView) {
    act { try await host.removeBotChannelGroup(botId: botId, channelKey: channelKey, chatId: group.chatId) }
  }

  private func disconnect() {
    act { _ = try await host.disconnectBotChannel(botId: botId, channelKey: channelKey) }
  }

  @Environment(AppModel.self) private var app
}

extension BotView {
  /// The projects it may touch, as a channel or webhook names the one it works in.
  var grantedProjects: [BotChannelProject] {
    effectiveGrants.compactMap { grant in
      guard case .project(let hostId, _, let path, let name, _) = grant else { return nil }
      return BotChannelProject(hostId: hostId, path: path, name: name ?? SessionLocationInfo.lastPathComponent(path))
    }
  }
}

/// The keys a service needs to connect, as its plugin lists them. They go to the computer's keychain.
struct BotChannelConnectDrawer: View {
  let host: HostModel
  let botId: String
  let channel: BotChannelView
  let spec: BotChannelConnectionSpec
  let existing: BotChannelConnectionView?

  @Environment(\.putAway) private var putAway
  @State private var values: [String: String] = [:]
  @State private var saving = false
  @State private var failure: String?

  var body: some View {
    let locale = WorkflowLocale.code
    VStack(spacing: 0) {
      DrawerBar(title: Text("Connect \(channel.shownTitle(locale: locale))")) {
        Button(saving ? "Connecting…" : "Connect", action: save)
          .buttonStyle(.primary)
          .disabled(saving || !host.state.isConnected)
      }
      Form {
        Section {
          ForEach(spec.fields) { field in
            let isAlreadySet = existing?.set.contains(field.key) == true
            VStack(alignment: .leading, spacing: 4) {
              Text(verbatim: field.shownTitle(locale: locale))
                .font(Typography.scaled(13, .medium, relativeTo: .footnote))
                .foregroundStyle(Palette.ink2)
              if field.type == "select", let options = field.options {
                let choice = binding(for: field.key)
                PopButton {
                  options.map { option in
                    .row(option.shownTitle(locale: locale), on: choice.wrappedValue == option.value) {
                      choice.wrappedValue = option.value
                    }
                  }
                } label: {
                  MenuValue(
                    text: Text(
                      verbatim: options.first { $0.value == choice.wrappedValue }?.shownTitle(locale: locale)
                        ?? String(localized: "Choose"))
                  )
                  .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
              } else if field.isSecret {
                SecureField(
                  isAlreadySet ? String(localized: "Saved · leave blank to keep") : field.shownTitle(locale: locale),
                  text: binding(for: field.key)
                )
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
              } else {
                TextField(field.shownTitle(locale: locale), text: binding(for: field.key))
                  .textInputAutocapitalization(.never)
                  .autocorrectionDisabled()
              }
              if let desc = field.shownDescription(locale: locale) {
                Text(verbatim: desc)
                  .font(Typography.scaled(11.5, relativeTo: .caption2))
                  .foregroundStyle(Palette.ink3)
              }
            }
            .padding(.vertical, 2)
          }
        } footer: {
          if let help = spec.shownHelp(locale: locale) {
            FormFootnoteMark { Text(verbatim: help) }
          }
        }
      }
      .deskForm()
      .onAppear {
        for field in spec.fields {
          if let existingVal = existing?.fields[field.key], !field.isSecret {
            values[field.key] = existingVal
          } else if field.type == "select", let first = field.options?.first?.value {
            values[field.key] = first
          }
        }
      }
      .failureAlert($failure)
    }
    .drawerHeight(.half(460, tall: 760))
  }

  private func binding(for key: String) -> Binding<String> {
    Binding(get: { values[key] ?? "" }, set: { values[key] = $0 })
  }

  private func save() {
    saving = true
    let payload = values.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    Task {
      defer { saving = false }
      do {
        _ = try await host.connectBotChannel(botId: botId, channelKey: channel.channelKey, credentials: payload)
        putAway()
      } catch {
        failure = host.words(for: error)
      }
    }
  }
}
