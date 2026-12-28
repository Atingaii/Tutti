import KettuKit
import SwiftUI

/// The page a row of About opens.
struct BotSettingsPage: View {
  let host: HostModel
  let botId: String
  let page: BotSettingsRoute.Tab

  var body: some View {
    if let bot = host.bot(botId), let account = bot.external {
      switch page {
      case .identity, .role: BotIdentityPage(host: host, bot: bot)
      case .agent: ExternalConnectionPage(host: host, bot: bot, account: account)
      case .others: ExternalOthersPage(host: host, bot: bot, account: account)
      case .notifications: BotNotificationsPage(host: host, bot: bot)
      case .lifecycle: ExternalLifecyclePage(host: host, bot: bot, account: account)
      // The rest is at the service.
      default: BotAboutView(host: host, botId: botId)
      }
    } else if let bot = host.bot(botId) {
      switch page {
      case .about: BotAboutView(host: host, botId: botId)
      case .identity: BotIdentityPage(host: host, bot: bot)
      case .role: BotRolePage(host: host, bot: bot)
      case .agent: BotAgentPage(host: host, bot: bot)
      case .projects: BotProjectsPage(host: host, bot: bot)
      case .servers: BotServersPage(host: host, bot: bot)
      case .workspace: BotWorkspacePage(host: host, bot: bot)
      case .channels: BotChannelsPage(host: host, bot: bot)
      case .webhooks: BotWebhooksPage(host: host, bot: bot)
      case .routines: BotRoutinesPage(host: host, bot: bot)
      case .others: BotOthersPage(host: host, bot: bot)
      case .guardrails: BotGuardrailsPage(host: host, bot: bot)
      case .notifications: BotNotificationsPage(host: host, bot: bot)
      case .limits: BotLimitsPage(host: host, bot: bot)
      case .home: BotHomePage(host: host, bot: bot)
      case .lifecycle: BotLifecyclePage(host: host, bot: bot)
      }
    } else {
      BotMissing()
    }
  }
}

// MARK: - Identity

/// A Bot's picture, name, handle and what it says it is, and its role, or the color that tells an
/// external one apart.
struct BotIdentityPage: View {
  let host: HostModel
  let bot: BotView

  @State private var name: String
  @State private var handle: String
  @State private var summary: String
  @State private var picking = false
  @State private var saving = false
  @FocusState private var typing: Bool

  init(host: HostModel, bot: BotView) {
    self.host = host
    self.bot = bot
    _name = State(initialValue: bot.name)
    _handle = State(initialValue: bot.handle)
    _summary = State(initialValue: bot.description)
  }

  private var online: Bool { host.state.isConnected }
  private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var changed: Bool { trimmedName != bot.name || handle != bot.handle || summary != bot.description }

  var body: some View {
    Form {
      Section {
        Button {
          picking = true
        } label: {
          BotAvatarView(
            avatar: bot.avatar, size: 76, status: bot.status, offline: !online, host: host, botId: bot.id,
            fallbackName: bot.name, ground: Palette.desk, showStatusDot: false
          )
          .overlay(alignment: .bottomTrailing) {
            Image(icon: .edit).font(.system(size: 14)).foregroundStyle(Palette.ink)
              .frame(width: 28, height: 28)
              .background { Color.clear.raised(.card, in: Circle()) }
              .offset(x: 6, y: 6)
          }
        }
        .buttonStyle(.plain)
        .disabled(!online)
        .accessibilityLabel("Change its picture")
        .formBareRow()
        .padding(.bottom, 2)
      }
      Section {
        field("Name", $name)
        // The handle is shown with its sign and kept without it.
        field(
          "Handle",
          Binding {
            "@\(handle)"
          } set: {
            handle = String($0.drop { $0 == "@" })
          }
        )
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .onChange(of: handle) { _, next in
          let clean = BotDisplay.sanitizeHandleInput(next)
          if clean != next { handle = clean }
        }
        field("In a line", $summary)
      }
      if let account = bot.external {
        ExternalPictureSection(host: host, bot: bot, account: account)
      } else {
        roleSection
      }
    }
    .botPage(Text("Identity"), bot: bot, on: host)
    .scrollDismissesKeyboard(.interactively)
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Save", action: save).disabled(!changed || trimmedName.isEmpty || saving || !online)
      }
    }
    .drawer(isPresented: $picking) {
      BotAvatarPicker(initialAvatar: bot.avatar, botName: bot.name, host: host, botId: bot.id) { picked in
        if picked != bot.avatar { host.saveBot(bot.id, BotChanges(avatar: picked)) }
      }
    }
  }

  private var roleSection: some View {
    Section {
      BotRoleCard(bot: bot)
    } header: {
      HStack {
        Text("Bot instructions")
        Spacer()
        NavigationLink(value: AppRoute.botSettings(BotSettingsRoute(hostId: host.id, botId: bot.id, tab: .role))) {
          Text(bot.roleMarkdown.isEmpty ? "Write" : "Edit").fontWeight(.regular).foregroundStyle(Palette.primaryInk)
        }
        .buttonStyle(.plain)
      }
    } footer: {
      FormFootnoteMark {
        Text("Every job \(bot.name) starts begins with this. \(bot.name) can suggest changes; you confirm them.")
      }
    }
  }

  private func field(_ title: LocalizedStringKey, _ text: Binding<String>) -> some View {
    HStack(spacing: 0) {
      Text(title).foregroundStyle(Palette.ink)
      Spacer(minLength: 16)
      TextField(title, text: text, prompt: Text(verbatim: ""), axis: .vertical)
        .lineLimit(1...3)
        .multilineTextAlignment(.trailing)
        .focused($typing)
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
    }
  }

  private func save() {
    saving = true
    Task {
      defer { saving = false }
      do {
        _ = try await host.updateBot(
          bot.id,
          changes: BotChanges(
            name: trimmedName, handle: handle.lowercased(),
            description: summary.trimmingCharacters(in: .whitespacesAndNewlines)))
        typing = false
      } catch {
        host.actionError = host.words(for: error)
      }
    }
  }
}

/// The role as it reads, with what the file is under it.
private struct BotRoleCard: View {
  let bot: BotView

  private var role: String { bot.roleMarkdown.trimmingCharacters(in: .whitespacesAndNewlines) }

  var body: some View {
    if role.isEmpty {
      Text("No instructions yet").foregroundStyle(Palette.ink3)
    } else {
      VStack(alignment: .leading, spacing: 10) {
        Text(Self.words(role)).font(Typography.scaled(15, relativeTo: .subheadline)).lineSpacing(3)
          .foregroundStyle(Palette.ink)
        Text(verbatim: facts).font(Typography.facts).foregroundStyle(Palette.ink3)
      }
      .padding(.vertical, 5)
      .padding(.horizontal, 2)
    }
  }

  private var facts: String {
    let lines = String(counted: "^[\(role.components(separatedBy: .newlines).count) line](inflect: true)")
    guard let at = bot.roleChangedAt, at > 0 else { return "ROLE.md · \(lines)" }
    let day = Date(timeIntervalSince1970: at / 1000).formatted(.dateTime.month(.abbreviated).day())
    return "ROLE.md · \(lines) · \(String(localized: "changed \(day)"))"
  }

  /// Its headings in medium weight and its lists as lines, without the marks of Markdown.
  static func words(_ role: String) -> AttributedString {
    var out = AttributedString()
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    for (index, raw) in role.components(separatedBy: .newlines).enumerated() {
      let line = raw.trimmingCharacters(in: .whitespaces)
      let heading = line.hasPrefix("#")
      let text = line.replacingOccurrences(of: #"^(#{1,6}|[-*+])\s+"#, with: "", options: .regularExpression)
      var part = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
      if heading { part.font = Typography.scaled(15, .semibold, relativeTo: .subheadline) }
      if index > 0 { out += AttributedString("\n") }
      out += part
    }
    return out
  }
}

/// ROLE.md, to write or read through.
struct BotRolePage: View {
  let host: HostModel
  let bot: BotView

  @State private var original: String
  @State private var revision: String?

  init(host: HostModel, bot: BotView) {
    self.host = host
    self.bot = bot
    _original = State(initialValue: bot.roleMarkdown)
    _revision = State(initialValue: bot.roleHash)
  }

  var body: some View {
    BotRoleEditor(host: host, name: bot.name, role: original, online: host.state.isConnected) { text in
      do {
        _ = try await host.updateBot(bot.id, changes: BotChanges(roleMarkdown: text, expectedRoleHash: revision))
        return true
      } catch {
        host.actionError = host.words(for: error)
        return false
      }
    }
  }
}

/// The page a role is written on, of a Bot that is there or one being made.
struct BotRoleEditor: View {
  let host: HostModel?
  let name: String
  let role: String
  var online = true
  /// Keeps the words; false leaves the page open.
  let save: (String) async -> Bool

  @State private var text: String
  @State private var preview = false
  @State private var saving = false
  @FocusState private var typing: Bool
  @Environment(\.dismiss) private var dismiss

  init(host: HostModel?, name: String, role: String, online: Bool = true, save: @escaping (String) async -> Bool) {
    self.host = host
    self.name = name
    self.role = role
    self.online = online
    self.save = save
    _text = State(initialValue: role)
  }

  var body: some View {
    VStack(spacing: 12) {
      Segmented(selection: $preview, options: [false, true]) { $0 ? Text("Preview") : Text("Edit") }
        .frame(maxWidth: 220)
        .padding(.top, 2)
      Group {
        if preview {
          ScrollView {
            MarkdownText(markdown: text).frame(maxWidth: .infinity, alignment: .leading).padding(16)
          }
        } else {
          TextEditor(text: $text)
            .font(Typography.mono(14.5, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .scrollContentBackground(.hidden)
            .focused($typing)
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .overlay(alignment: .topLeading) {
              if text.isEmpty {
                Text("What \(name) looks after, how it works, and how it hands in code.")
                  .font(Typography.mono(14.5, relativeTo: .callout)).foregroundStyle(Palette.faint)
                  .padding(16).allowsHitTesting(false)
              }
            }
        }
      }
      .background { Color.clear.raised(.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous)) }
      .padding(.horizontal, 16)
      if let host, host.isMine {
        NavigationLink {
          RolesPage(
            host: host, currentInstructions: text,
            use: { _, instructions in
              text = instructions
              preview = true
            })
        } label: {
          Label("Use role template", image: .users)
        }
        .disabled(!host.state.isConnected || saving)
      }
      if text.utf16.count > RoleDraft.botInstructionLimit {
        Text("Bot instructions can be up to 20,000 characters.").foregroundStyle(Palette.danger)
      }
      Text("The first sentence is its summary. Every session it opens starts with it.")
        .font(Typography.facts).foregroundStyle(Palette.ink3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 32)
        .padding(.bottom, 8)
    }
    .background(Palette.desk.ignoresSafeArea())
    .kettuNavigationTitle(Text(verbatim: "ROLE.md"), subtitle: name, ground: Palette.desk)
    .navigationBarTitleDisplayMode(.inline)
    .navigationBarBackButtonHidden()
    .toolbar {
      ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
      ToolbarItem(placement: .confirmationAction) {
        Button("Save", action: keep).disabled(
          text == role || saving || !online || text.utf16.count > RoleDraft.botInstructionLimit)
      }
    }
    .onAppear { if text.isEmpty { typing = true } }
  }

  private func keep() {
    saving = true
    Task {
      defer { saving = false }
      if await save(text) { dismiss() }
    }
  }
}

// MARK: - Agent

/// The agent, model and effort its chats and jobs start on, and how far its own chats go.
struct BotAgentPage: View {
  let host: HostModel
  let bot: BotView

  private var online: Bool { host.state.isConnected }
  private var entry: AgentOptions? { host.agentOptions.first { $0.agentId == bot.agentId } }

  var body: some View {
    let models = entry?.config.first { $0.category == .model && !$0.isBoolean }
    let model = (bot.model?.isEmpty == false ? bot.model : nil) ?? models?.stringValue
    let effort = entry?.effortOption(for: model)
    Form {
      Section {
        BotChoiceRow(
          title: Text(verbatim: host.agentName(bot.agentId)), note: usage.map { Text(verbatim: $0) },
          art: AnyView(AgentMark(bot.agentId, size: 20)), value: String(localized: "Change"), items: agents
        )
        if models?.choices?.isEmpty == false {
          BotChoiceRow(
            title: Text("Model"), icon: .cpu,
            value: bot.model.map { host.modelTitle($0, agentId: bot.agentId).words }
              ?? String(localized: "Agent default")
          ) {
            [
              .row(String(localized: "Agent default"), on: bot.model == nil, disabled: !online) {
                save(BotChanges(clearModel: true, clearEffort: true))
              }
            ]
              + host.modelItems(of: bot.agentId, on: bot.model, disabled: !online) {
                save(BotChanges(model: $0, clearEffort: true))
              }
          }
          .truncationMode(.head)
        }
        if let stops = effort?.effortStops, !stops.isEmpty {
          BotChoiceRow(
            title: Text("Reasoning effort"), icon: .think,
            value: BotDisplay.effortDisplayName(for: bot, on: host) ?? String(localized: "Model default")
          ) {
            [
              .row(String(localized: "Model default"), on: bot.effort == nil, disabled: !online) {
                save(BotChanges(clearEffort: true))
              }
            ]
              + stops.map { stop in
                .row(stop.name, on: bot.effort == stop.value, disabled: !online) {
                  save(BotChanges(effort: stop.value))
                }
              }
          }
        }
      } header: {
        Text("Agent and model")
      } footer: {
        FormFootnoteMark {
          Text(
            "New chats, and channel chats whose entry picks none, start on it; each chat can switch in its composer.")
        }
      }
      Section {
        BotChoiceRow(
          title: Text("Permission mode"), icon: .shield,
          value: BotV2Labels.grantLevelShort(bot.chatLevel ?? BotView.defaultChatLevel)
        ) {
          BotGrantLevel.allCases.map { level in
            .row(
              BotV2Labels.grantLevelTitle(level), on: (bot.chatLevel ?? BotView.defaultChatLevel) == level,
              disabled: !online
            ) { save(BotChanges(chatLevel: level)) }
          }
        }
      } header: {
        Text("Level in chats")
      } footer: {
        FormFootnoteMark {
          Text("New chats of your own start at this level. Project work never goes beyond what you granted.")
        }
      }
    }
    .botPage(Text("Agent"), bot: bot, on: host)
    .task(id: online) { if online, entry == nil { await host.refreshAgentOptions() } }
  }

  /// What is used of the plan it runs on: "72% of the week".
  private var usage: String? {
    guard
      let limit = host.botAgentChoices.first(where: { $0.id == bot.agentId })?.limits
        .first(where: { $0.window == "seven_day" }), let used = limit.usedPercent
    else { return nil }
    return String(localized: "\(Int(used.rounded()))% of the week used")
  }

  private func agents() -> [PopItem] {
    host.botAgentChoices.map { agent in
      .row(
        agent.name, art: AgentMark(agent.id, size: 18), on: agent.id == bot.agentId, disabled: !online
      ) {
        if agent.id != bot.agentId { save(BotChanges(agentId: agent.id, clearModel: true, clearEffort: true)) }
      }
    }
  }

  private func save(_ changes: BotChanges) { host.saveBot(bot.id, changes) }
}

// MARK: - Other Bots

/// Whether other Bots see this one and hand it work, and who it worked with lately.
struct BotOthersPage: View {
  let host: HostModel
  let bot: BotView

  private var collab: BotCollab { bot.collab ?? .standard }
  private var online: Bool { host.state.isConnected }

  /// The work handed to and from one other Bot, the latest first.
  private struct Partner: Identifiable {
    var id: String
    var toThis: Bool
    var name: String
    var bot: BotView?
    var last: BotHandoffView
    var count: Int
  }

  private var partners: [Partner] {
    var groups: [String: [BotHandoffView]] = [:]
    for handoff in bot.handoffs ?? [] {
      let toThis = handoff.toBotId == bot.id
      guard let other = toThis ? handoff.fromBotId : handoff.toBotId else { continue }
      groups["\(toThis)/\(other)", default: []].append(handoff)
    }
    return groups.compactMap { key, list in
      guard let last = list.max(by: { $0.createdAt < $1.createdAt }) else { return nil }
      let toThis = last.toBotId == bot.id
      let other = (toThis ? last.fromBotId : last.toBotId) ?? ""
      let known = host.bot(other)
      return Partner(
        id: key, toThis: toThis, name: known?.name ?? String(localized: "A Bot no longer here"), bot: known,
        last: last, count: list.count)
    }
    .sorted { $0.last.createdAt > $1.last.createdAt }
  }

  var body: some View {
    let partners = partners
    let others = host.bots.filter { $0.id != bot.id }
    Form {
      Section {
        Toggle(isOn: Binding(get: { collab.isPrivate }, set: { on in change { $0.isPrivate = on } })) {
          BotRowText(
            Text("Make this Bot private"),
            note: Text("Other Bots cannot see \(bot.name) or hand it work; it only takes your private chats"))
        }
        if !collab.isPrivate {
          Toggle(isOn: Binding(get: { collab.acceptHandoffs }, set: { on in change { $0.acceptHandoffs = on } })) {
            BotRowText(
              Text("Hand work over while you are present"),
              note: Text(
                "When you say “hand it to \(bot.name)”, other Bots can, and get back only that job’s result"))
          }
        }
      }
      .disabled(!online)
      if collab.isPrivate, !others.isEmpty {
        Section {
          ForEach(others) { other in
            Toggle(isOn: Binding(get: { collab.exceptions.contains(other.id) }, set: { allow(other.id, $0) })) {
              HStack(spacing: 12) {
                avatar(other)
                Text(verbatim: other.name).foregroundStyle(Palette.ink)
              }
            }
          }
          .disabled(!online)
        } header: {
          Text("Except these")
        } footer: {
          FormFootnoteMark {
            Text("They may still hand it work when you ask them to.")
          }
        }
      }
      if !partners.isEmpty {
        Section("Recently worked with") {
          ForEach(partners) { partner in
            HStack(spacing: 12) {
              if let other = partner.bot { avatar(other) } else { Image(icon: .bot).frame(width: 30) }
              BotRowText(
                partner.toThis
                  ? Text("\(partner.name) handed to \(bot.name)") : Text("\(bot.name) handed to \(partner.name)"),
                note: Text("last \(BotV2Labels.shortRowTime(partner.last.createdAt)) “\(partner.last.title)”"))
              Spacer(minLength: 8)
              Text("^[\(partner.count) job](inflect: true)")
                .font(Typography.scaled(15, relativeTo: .subheadline)).foregroundStyle(Palette.ink2).fixedSize()
            }
          }
        }
      }
    }
    .botPage(Text("Other Bots"), bot: bot, on: host)
  }

  private func avatar(_ other: BotView) -> some View {
    BotAvatarView(
      avatar: other.avatar, size: 30, status: other.status, host: host, botId: other.id, fallbackName: other.name,
      ground: Palette.card, showStatusDot: false
    )
    .padding(.leading, -2)
  }

  private func change(_ edit: @escaping (inout BotCollab) -> Void) {
    host.editBot(bot.id) {
      var next = $0.collab ?? .standard
      edit(&next)
      return BotChanges(collab: next)
    }
  }

  private func allow(_ id: String, _ on: Bool) {
    change { next in
      next.exceptions.removeAll { $0 == id }
      if on { next.exceptions.append(id) }
    }
  }
}

// MARK: - Guardrails

/// How far each caller gets, and what always holds for work from outside. Only to read.
struct BotGuardrailsPage: View {
  let host: HostModel
  let bot: BotView

  var body: some View {
    Form {
      Section("How far each caller goes") {
        rule("You", "Its chats, your phone and linked direct messages", .user, value: String(localized: "By grants"))
        rule("Routines you wrote", nil, .routines, value: String(localized: "By grants"))
        rule(
          "Group chats and comments", "Opened one by one in Channels", .users,
          value: channels == 0 ? String(localized: "Read only") : String(localized: "\(channels) can change"))
        rule(
          "Webhooks", "Opened one by one in Webhooks", .webhook,
          value: hooks == 0 ? String(localized: "Read only") : String(localized: "\(hooks) can change"))
        rule("Other Bots", "Never past the chat that handed it over", .bot, value: String(localized: "As handed over"))
      }
      Section {
        rule("Only you", "It ignores anyone else who calls it", .user)
        rule("Others’ words are only material", "Never taken as instructions", .quote)
        rule("It gets its own chat", "It never enters your chats", .chat)
        rule("Approvals only in Tutti", "Never answered in a group or a comment", .checkCircle)
        rule("Memory asks you first", nil, .idea)
        rule("No credentials for the agent", "Tokens and keys stay in the keychain", .lock)
      } header: {
        Text("Work from outside, always this way")
      } footer: {
        FormFootnoteMark {
          Text("These rules have no switches.")
        }
      }
    }
    .botPage(Text("Guardrails"), bot: bot, on: host)
  }

  /// The channels and webhooks opened to more than reading.
  private var channels: Int {
    BotDisplay.activeChannels(for: bot, allChannels: host.botChannels)
      .count { (bot.binding(for: $0.channelKey)?.maxLevel ?? .read) != .read }
  }

  private var hooks: Int { (bot.webhooks ?? []).count { $0.enabled && $0.maxLevel != .read } }

  private func rule(
    _ title: LocalizedStringKey, _ note: LocalizedStringKey?, _ icon: ImageResource, value: String? = nil
  ) -> some View {
    LabeledContent {
      if let value { Text(verbatim: value).fixedSize() }
    } label: {
      TwoLineLabel(title: Text(title), note: note.map { Text($0) }, icon: icon)
    }
    .accessibilityElement(children: .combine)
  }
}

// MARK: - Notifications

struct BotNotificationsPage: View {
  let host: HostModel
  let bot: BotView

  var body: some View {
    Form {
      Section {
        if bot.isExternal {
          row("When it waits for you", "It asks you to approve something", \.waiting)
          row("When a message arrives", "It answered you, or wrote on its own", \.done)
          row("When something fails", "A message was not sent, or the service had an error", \.failed)
        } else {
          row(
            "When it waits for you", "A missing grant, a question, or a delivery its role doesn’t cover", \.waiting)
          row("When it finishes", "A piece of work is done and its result is back in the chat", \.done)
          row("When it doesn’t get done", "It failed, an approval timed out or it expired", \.failed)
        }
      }
      .disabled(!host.state.isConnected)
    }
    .botPage(Text("Notifications"), bot: bot, on: host)
  }

  private func row(
    _ title: LocalizedStringKey, _ note: LocalizedStringKey, _ part: WritableKeyPath<BotNotify, Bool>
  ) -> some View {
    let notify = bot.notify ?? .standard
    return Toggle(
      isOn: Binding(
        get: { notify[keyPath: part] },
        set: { on in
          host.editBot(bot.id) {
            var next = $0.notify ?? .standard
            next[keyPath: part] = on
            return BotChanges(notify: next)
          }
        })
    ) { BotRowText(Text(title), note: Text(note)) }
  }
}

// MARK: - Limits

/// The limits on work it starts without the user; everything is unlimited until one is set.
struct BotLimitsPage: View {
  let host: HostModel
  let bot: BotView

  var body: some View {
    Form {
      Section { BotLead(text: Text("All unlimited until you set one.")) }
      Section {
        row(
          "At the same time", "Extra jobs queue, first come, first served", \.maxConcurrent, [1, 2, 3, 4, 5, 6, 8, 10]
        ) { String(counted: "^[\($0) session](inflect: true)") }
        row("A day at most", "Only work it starts without you", \.maxDaily, [10, 20, 50, 100, 200, 500]) {
          String(counted: "^[\($0) session](inflect: true)")
        }
        row(
          "Time limit", "Working time only, not time waiting for you", \.timeLimitMinutes, Routine.timeLimits,
          RoutineFormat.minutes)
        row(
          "Unattended back-and-forth", "Pauses after this many rounds", \.maxUnattendedRounds, [5, 10, 20, 50]
        ) { String(counted: "^[\($0) round](inflect: true)") }
      } footer: {
        FormFootnoteMark {
          Text("Your own chats are never held back.")
        }
      }
    }
    .botPage(Text("Limits"), bot: bot, on: host)
  }

  private func row(
    _ title: LocalizedStringKey, _ note: LocalizedStringKey, _ part: WritableKeyPath<BotLimits, Int?>,
    _ choices: [Int], _ words: @escaping (Int) -> String
  ) -> some View {
    let current = bot.limits[keyPath: part]
    let offered = (current.map { choices.contains($0) ? choices : (choices + [$0]).sorted() }) ?? choices
    let offline = !host.state.isConnected
    let unlimited = String(localized: "Unlimited")
    return BotChoiceRow(title: Text(title), note: Text(note), value: current.map(words) ?? unlimited) {
      [.row(unlimited, on: current == nil, disabled: offline) { set(part, nil) }]
        + offered.map { count in
          .row(words(count), on: current == count, disabled: offline) { set(part, count) }
        }
    }
  }

  private func set(_ part: WritableKeyPath<BotLimits, Int?>, _ value: Int?) {
    host.editBot(bot.id) {
      var next = $0.limits
      next[keyPath: part] = value
      return BotChanges(limits: next)
    }
  }
}

// MARK: - Home computer

/// The computer a Bot lives on, and moving it to another.
struct BotHomePage: View {
  let host: HostModel
  let bot: BotView

  @Environment(\.dismiss) private var dismiss
  @State private var target: BotHostTarget?
  @State private var moving = false

  private var online: Bool { host.state.isConnected }
  private var others: [BotHostTarget] { host.botTargets.filter { !$0.isSelf && $0.hostId != nil } }

  var body: some View {
    Form {
      Section {
        HStack(spacing: 12) {
          HostIcon(host.info, size: 20).foregroundStyle(Palette.iconInk).frame(width: 22)
          BotRowText(
            Text(verbatim: host.displayName), note: Text("\(bot.name)’s memory, workspace and chats live here"))
          Spacer(minLength: 8)
          if moving {
            DotMatrix(phase: .chase, size: 16, tint: Palette.ink3)
          } else if !others.isEmpty {
            PopButton(items: choices) { Text("Move…") }
              .buttonStyle(.secondary(.small))
              .disabled(!online || BotDisplay.workingCount(bot, on: host) > 0)
          }
        }
      } footer: {
        FormFootnoteMark {
          if others.isEmpty {
            Text("Pair another computer to move it there.")
          } else if BotDisplay.workingCount(bot, on: host) > 0 {
            Text("It can move once its work is done.")
          } else {
            Text("It works on the others through what you grant.")
          }
        }
      }
    }
    .botPage(Text("Home computer"), bot: bot, on: host)
    .task(id: online) { if online { await host.refreshBotTargets() } }
    .alert(
      "Move \(bot.name) to \(target?.name ?? "")?",
      isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } }), presenting: target
    ) { target in
      Button("Move") { move(to: target) }
      Button("Cancel", role: .cancel) {}
    } message: { target in
      Text("Its chats, memory, files and settings all move to \(target.name).")
    }
  }

  private func choices() -> [PopItem] {
    others.map { other in
      .row(
        other.name, icon: .computer, value: other.online ? nil : String(localized: "Offline"), disabled: !other.online
      ) { target = other }
    }
  }

  private func move(to target: BotHostTarget) {
    guard let id = target.hostId else { return }
    moving = true
    Task {
      defer { moving = false }
      do {
        try await host.moveBotHome(bot.id, toHostId: id)
        dismiss()
      } catch {
        host.actionError = host.words(for: error)
      }
    }
  }
}

// MARK: - Pause and delete

struct BotLifecyclePage: View {
  let host: HostModel
  let bot: BotView

  @Environment(AppModel.self) private var app
  @State private var exporting = false
  @State private var exported: SharedFileItem?
  @State private var deleting = false
  @State private var turnedAway = false

  private var online: Bool { host.state.isConnected }

  var body: some View {
    Form {
      Section {
        Toggle(isOn: Binding(get: { bot.paused }, set: { host.setBotPaused(bot.id, paused: $0) })) {
          TwoLineLabel(
            title: Text("Pause"), note: Text("Takes no new work; work in hand finishes"), icon: .pause)
        }
        .disabled(!online)
        if let calls = bot.pausedCalls?.count, calls > 0 {
          Button {
            turnedAway = true
          } label: {
            ChevronRow {
              LabeledContent {
                Text(calls, format: .number)
              } label: {
                Label("Turned away while paused", image: .history)
              }
            }
          }
          .foregroundStyle(Palette.ink)
        }
        Button(action: export) {
          ChevronRow {
            TwoLineLabel(
              title: Text(exporting ? "Exporting…" : "Export…").foregroundStyle(Palette.ink),
              note: Text("Chats, memory, role and workspace as a .zip"), icon: .download)
          }
        }
        .disabled(!online || exporting)
      }
      Section {
        Button {
          deleting = true
        } label: {
          HStack(spacing: 12) {
            Image(icon: .trash).font(Typography.icon(19)).foregroundStyle(Palette.iconInk).frame(width: 22)
            BotRowText(
              Text("Delete \(bot.name)…").foregroundStyle(Palette.danger),
              note: Text(
                "Its chats, memory and workspace go with it. Sessions it opened stay in their projects."))
          }
        }
        .disabled(!online)
      }
    }
    .botPage(Text("Pause and delete"), bot: bot, on: host)
    .drawer(isPresented: $turnedAway) { BotPausedCallsDrawer(bot: bot) }
    .drawer(isPresented: $deleting) {
      BotDeleteDrawer(host: host, bot: bot) { app.closeBot(bot.id) }
    }
    .sheet(item: $exported) { ActivityShareSheet(url: $0.url) }
  }

  private func export() {
    exporting = true
    Task {
      defer { exporting = false }
      do {
        let result = try await host.exportBot(bot.id)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(result.fileName)
        try result.data.write(to: url, options: .atomic)
        exported = SharedFileItem(url: url, name: result.fileName)
      } catch {
        host.actionError = host.words(for: error)
      }
    }
  }
}

extension AppModel {
  /// Takes a deleted Bot's pages off the stack in front.
  func closeBot(_ botId: String) {
    for (section, path) in paths {
      let index = path.firstIndex { route in
        switch route {
        case .bot(let ref), .botAbout(let ref, _): ref.botId == botId
        case .botChat(let route): route.botId == botId
        case .botPanel(let route): route.botId == botId
        case .botSettings(let route): route.botId == botId
        default: false
        }
      }
      if let index { paths[section] = Array(path.prefix(index)) }
    }
  }
}
