import KettuKit
import SwiftUI

/// A computer's agents: one row for each with its plan and how much of it is used, the accounts of
/// one agent together; then what new sessions start with, what happens when a plan runs out, and
/// how many sessions agents may start.
struct AgentsPage: View {
  let host: HostModel
  @Environment(AppModel.self) private var app
  @State private var lightAgents: [LightAgent]?
  @State private var commands: Int?
  @State private var signingIn: AgentStatus?
  @State private var failure: String?
  /// The order shown while a move is being saved.
  @State private var moved: [String]?
  @State private var dragging: String?

  private var admin: HostAdminModel { host.admin }

  var body: some View {
    let groups = groups
    Form {
      Section {
        if let missing = host.missing(of: [.agents]) {
          SetRow(Text("Couldn't load \(missing)"), lead: .icon(.alert)) {
            Button("Retry") { host.retry() }.buttonStyle(.secondary(.small)).disabled(host.readingLists)
          }
        } else if groups.isEmpty {
          SetRow(
            Text("No agents yet"), note: Text("Install a harness on \(host.displayName) and its agent shows here."),
            lead: .icon(.robot))
        }
        ForEach(groups) { group in
          row(group)
            .opacity(dragging == group.id ? 0.55 : 1)
            .background {
              ListDragReorder(
                scope: "agents.\(host.id)",
                id: group.id,
                enabled: groups.count > 1 && admin.settings != nil,
                onDragging: { active in
                  withAnimation(.snappy(duration: 0.2)) {
                    if active {
                      dragging = group.id
                    } else if dragging == group.id {
                      dragging = nil
                    }
                  }
                }
              ) { source in
                _ = move(source, to: group.id, in: groups)
              }
            }
            .contextMenu { menu(group, in: groups) }
        }
      } header: {
        SetHead(
          Text("On this computer"), count: groups.isEmpty && host.missing(of: [.agents]) != nil ? nil : groups.count)
      } footer: {
        if groups.count > 1, admin.settings?.agentOrder != nil {
          FormFootnoteMark { Text("Hold and drag to set the order they appear in.") }
        }
      }
      if let settings = admin.settings {
        newSessions(settings)
        if !settings.supportsAtLimit {
          planRunsOut(settings.general)
        }
        StartedSessionsSection(host: host)
        WorkflowSettingsSection(host: host)
      } else {
        Section { LoadingRow(host: host) }
      }
    }
    .formPage(Text("Agents"), computer: host)
    .toolbar {
      if canAdd {
        ToolbarItem(placement: .topBarTrailing) {
          NavigationLink(value: AppRoute.manage(host.id, .addAgent)) { Image(icon: .plus) }
            .accessibilityLabel("Add agent")
        }
      }
    }
    .drawer(item: $signingIn) { AgentSignInDrawer(host: host, agent: $0) }
    .failureAlert($failure)
    .task(id: host.state.isConnected) {
      guard host.state.isConnected else { return }
      // A host before 0.1.13 cannot pin a model, and an older one keeps no commands: left out.
      lightAgents = try? await host.client.lightAgents()
      commands = (try? await host.client.kettuCommands())?.count
    }
    .onChange(of: admin.settings?.agentOrder) { moved = nil }
  }

  private var groups: [AgentGroup] {
    let groups = host.agentGroups
    guard let moved else { return groups }
    return groups.sorted { a, b in
      (moved.firstIndex(of: a.id) ?? .max) < (moved.firstIndex(of: b.id) ?? .max)
    }
  }

  private var canAdd: Bool {
    host.setUpAgents.contains { ["claude-code", "codex"].contains(AgentMark.harness($0.id)) && $0.isDefault == true }
  }

  // MARK: The agents

  private func row(_ group: AgentGroup) -> some View {
    let agent = group.current
    let needsSignIn = host.requiresOfficialSignIn(agent)
    return SetLink(.manage(host.id, .agent(agent.id)), chevron: !needsSignIn) {
      SetRow(
        Text(verbatim: agent.name), note: note(group, needsSignIn: needsSignIn),
        tag: host.isDefaultAgent(agent) ? Text("Default") : nil,
        lead: .view(
          AgentMark(agent.id, size: 21).agentDot(host.agentColor(agent), size: 8).opacity(agent.isOff ? 0.45 : 1))
      ) {
        if agent.isOff {
          Text("Off")
        } else if needsSignIn {
          Button("Sign in") { signingIn = agent }.buttonStyle(.primary(.small)).disabled(!host.state.isConnected)
        } else {
          AgentQuota(host: host, agent: agent)
        }
      }
    }
  }

  private func note(_ group: AgentGroup, needsSignIn: Bool) -> Text? {
    let agent = group.current
    if agent.isOff { return Text("Turned off") }
    if needsSignIn { return Text("Not signed in") }
    let line: String? =
      agent.account?.plan ?? agent.account?.label
      ?? host.boundProviders(for: agent.id).map(\.provider.name).nonEmptyList ?? agent.providerLine
    guard group.accounts.count > 1 else { return line.map { Text(verbatim: $0) } }
    let count = Text("\(group.accounts.count) accounts")
    return line.map { Text("\(Text(verbatim: $0)) · \(count)") } ?? count
  }

  @ViewBuilder private func menu(_ group: AgentGroup, in groups: [AgentGroup]) -> some View {
    let index = groups.firstIndex { $0.id == group.id } ?? 0
    if admin.settings != nil {
      if index > 0 {
        Button("Move up", image: .arrowUp) { _ = move(group.id, to: groups[index - 1].id, in: groups) }
      }
      if index < groups.count - 1 {
        Button("Move down", image: .arrowDown) { _ = move(group.id, to: groups[index + 1].id, in: groups) }
      }
      if !group.current.isOff && !host.isDefaultAgent(group.current) {
        Button("Use for new sessions", image: .star) { change(HostSettingsPatch().defaultAgent(group.current.id)) }
      }
    }
  }

  private func move(_ id: String, to target: String, in groups: [AgentGroup]) -> Bool {
    guard id != target, let from = groups.firstIndex(where: { $0.id == id }),
      let to = groups.firstIndex(where: { $0.id == target }), admin.settings != nil
    else { return false }
    var next = groups
    next.insert(next.remove(at: from), at: to)
    withAnimation(.snappy) { moved = next.map(\.id) }
    change(HostSettingsPatch().agentOrder(next.flatMap { $0.accounts.map(\.id) }))
    return true
  }

  // MARK: What sessions start with

  private func newSessions(_ settings: HostSettings) -> some View {
    Section {
      SetMenu(
        Text("Default agent"),
        value: settings.general.defaultAgent.map { Text(verbatim: host.agentName($0)) } ?? Text("Ask each time")
      ) {
        let chosen = settings.general.defaultAgent
        return host.setUpAgents.filter { !$0.isOff }.map { agent in
          PopItem.row(agent.name, art: AgentMark(agent.id, size: 19), on: chosen == agent.id) {
            change(HostSettingsPatch().defaultAgent(agent.id))
          }
        } + [
          .line,
          .row(String(localized: "Ask each time"), icon: .help, on: chosen == nil) {
            change(HostSettingsPatch().defaultAgent(nil))
          },
        ]
      }
      if let model = settings.general.lightModel {
        SetMenu(
          Text("Model for lightweight tasks"), note: Text("Titles, summaries, commit messages"),
          value: Text(verbatim: lightName(model)), cut: .head
        ) { lightItems(model) }
      }
      if let commands {
        SetLink(.manage(host.id, .commands)) {
          SetRow(Text("Your commands"), value: Text(commands, format: .number))
        }
      }
    } header: {
      Text("New sessions")
    }
    .disabled(!host.state.isConnected)
  }

  private func lightName(_ model: HostSettings.LightModel) -> String {
    switch model {
    case .small: String(localized: "A small one")
    case .session: String(localized: "The session's")
    case .pinned(let agentId, let model): host.modelTitle(model, agentId: agentId).words
    case .other(let mode): mode
    }
  }

  private func lightItems(_ model: HostSettings.LightModel) -> [PopItem] {
    var items: [PopItem] = [
      .row(String(localized: "A small one of each agent"), icon: .bolt, on: model == .small) { setLight(.small) },
      .row(String(localized: "The session's own model"), icon: .chat, on: model == .session) { setLight(.session) },
    ]
    let agents = (lightAgents ?? []).filter { !models($0.agentId).isEmpty }
    if !agents.isEmpty { items.append(.line) }
    for agent in agents {
      let chosen: String? = if case .pinned(agent.agentId, let model) = model { model } else { nil }
      var item = PopItem.more(
        agent.name,
        host.modelItems(of: agent.agentId, on: chosen) { setLight(.pinned(agentId: agent.agentId, model: $0)) })
      item.art = AnyView(AgentMark(agent.agentId, size: 19))
      items.append(item)
    }
    return items
  }

  /// The models the agent lists, from its cached options.
  private func models(_ agentId: String) -> [ConfigOption.Choice] {
    host.agentOptions.first { $0.agentId == agentId }?.config.first { $0.category == .model }?.choices ?? []
  }

  private func setLight(_ model: HostSettings.LightModel) { change(HostSettingsPatch().lightModel(model)) }

  // MARK: When a plan runs out

  @ViewBuilder private func planRunsOut(_ general: HostSettings.General) -> some View {
    if general.autoSwitchAccountOnLimit != nil || general.continueAfterLimit != nil {
      Section {
        if let on = general.autoSwitchAccountOnLimit {
          SetSwitch(
            Text("Switch to another account of the same agent"),
            on: Binding(get: { on }, set: { change(HostSettingsPatch().autoSwitchAccountOnLimit($0)) }))
        }
        if let on = general.continueAfterLimit {
          SetSwitch(
            Text("Carry on once the plan resets"), note: Text("A session that stopped goes on by itself"),
            on: Binding(get: { on }, set: { change(HostSettingsPatch().continueAfterLimit($0)) }))
        }
      } header: {
        Text("When a plan runs out")
      }
      .disabled(!host.state.isConnected)
    }
  }

  private func change(_ patch: HostSettingsPatch) {
    Task {
      do { try await admin.update(patch) } catch {
        withAnimation(.snappy) { moved = nil }
        failure = error.localizedDescription
      }
    }
  }
}

/// The accounts of one agent, the one new sessions use first asked for.
struct AgentGroup: Identifiable {
  let accounts: [AgentStatus]
  let current: AgentStatus

  var id: String { AgentMark.harness(current.id) }
}

extension HostModel {
  /// The agents set up on the computer in the order its owner gave them.
  var orderedAgents: [AgentStatus] {
    let agents = setUpAgents
    guard let order = admin.settings?.agentOrder, !order.isEmpty else { return agents }
    let place = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
    return agents.enumerated().sorted { a, b in
      let (pa, pb) = (place[a.element.id] ?? .max, place[b.element.id] ?? .max)
      return pa == pb ? a.offset < b.offset : pa < pb
    }
    .map(\.element)
  }

  /// Every agent with its accounts together, the ones turned off last.
  var agentGroups: [AgentGroup] {
    let agents = orderedAgents
    var order: [String] = []
    for agent in agents where !order.contains(AgentMark.harness(agent.id)) { order.append(AgentMark.harness(agent.id)) }
    let groups = order.compactMap { harness -> AgentGroup? in
      let accounts = agents.filter { AgentMark.harness($0.id) == harness }
      return accountInUse(accounts).map { AgentGroup(accounts: accounts, current: $0) }
    }
    return groups.filter { !$0.current.isOff } + groups.filter(\.current.isOff)
  }

  /// The account new sessions of an agent use: the default agent when it is one of them, else the
  /// first that is on.
  func accountInUse(_ accounts: [AgentStatus]) -> AgentStatus? {
    accounts.first { isDefaultAgent($0) && !$0.isOff } ?? accounts.first { !$0.isOff } ?? accounts.first
  }

  /// New sessions start with this agent.
  func isDefaultAgent(_ agent: AgentStatus) -> Bool { admin.settings?.general.defaultAgent == agent.id }
}

extension [String] {
  /// The names joined by commas; nil without any.
  var nonEmptyList: String? { isEmpty ? nil : joined(separator: ", ") }
}

/// How much of an agent's plan is used, or what is left of its balance, at its row's end.
struct AgentQuota: View {
  let host: HostModel
  let agent: AgentStatus
  @AppStorage(PlanLimitDisplayMode.storageKey) private var mode = PlanLimitDisplayMode.used

  var body: some View {
    let now = Date.now.timeIntervalSince1970 * 1000
    if let window = host.planLimits(of: agent).tightest(now: now) {
      SetMeter(
        fraction: window.shownShare(in: mode), share: window.formattedPercent(in: mode),
        tone: Palette.limit(window.level)
      )
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(
        Text(
          verbatim: mode.accessibilityLabel(
            windowName: window.limit.windowName, percent: window.shownPercent(in: mode))))
    } else if let balance = agent.balances?.first ?? agent.balance {
      Text(balance.amount, format: .currency(code: balance.currency))
    }
  }
}

/// How many sessions agents start at once and when idle ones let their agent go.
private struct StartedSessionsSection: View {
  let host: HostModel
  @State private var state: IdleReleaseState?
  @State private var failure: String?

  private var admin: HostAdminModel { host.admin }

  var body: some View {
    let idle = admin.settings?.idleSessions
    if admin.settings?.startedSessions != nil || idle != nil {
      Section {
        if let started = admin.settings?.startedSessions {
          SetMenu(
            Text("Working at once"), value: started.working.map { Text($0, format: .number) } ?? Text("No limit")
          ) {
            [2, 3, 4, 6, 8, 12, 16, 24].map { count in
              PopItem.row(count.formatted(), on: started.working == count) {
                apply(HostSettingsPatch().startedWorking(count))
              }
            } + [
              .line,
              .row(String(localized: "No limit"), on: started.working == nil) {
                apply(HostSettingsPatch().startedWorking(nil))
              },
            ]
          }
        }
        if let idle {
          release(idle)
          idleCompaction(idle)
        }
      } header: {
        Text("Sessions agents start")
      } footer: {
        if idle != nil, let state { FormFootnoteMark { Text(verbatim: Self.describe(state)) } }
      }
      .disabled(!host.state.isConnected)
      .task(id: idle) { await read() }
      .failureAlert($failure)
    }
  }

  @ViewBuilder private func release(_ idle: HostSettings.IdleSessions) -> some View {
    SetMenu(
      Text("Release idle sessions"),
      value: idle.release == "custom"
        ? Text("After \(Self.minutes(idle.outOfView))") : idle.release == "never" ? Text("Never") : Text("Auto")
    ) {
      [
        .row(String(localized: "Auto"), icon: .auto, on: idle.release == "auto") { set(idle) { $0.release = "auto" } },
        .row(String(localized: "Never"), icon: .unavailable, on: idle.release == "never") {
          set(idle) { $0.release = "never" }
        },
        .line, .head(String(localized: "After leaving view")),
      ]
        + HostSettings.IdleSessions.outOfViewMinutes.map { count in
          PopItem.row(Self.minutes(count), on: idle.release == "custom" && idle.outOfView == count) {
            set(idle) {
              $0.release = "custom"
              $0.outOfView = count
            }
          }
        }
    }
    if idle.release == "custom" {
      SetMenu(Text("While still in view"), value: Text("After \(Self.minutes(idle.inView))")) {
        HostSettings.IdleSessions.inViewMinutes.map { count in
          PopItem.row(Self.minutes(count), on: idle.inView == count) { set(idle) { $0.inView = count } }
        }
      }
      SetMenu(Text("Idle agents kept"), value: idle.limit.map { Text($0, format: .number) } ?? Text("No limit")) {
        HostSettings.IdleSessions.limits.map { count in
          PopItem.row(count?.formatted() ?? String(localized: "No limit"), on: idle.limit == count) {
            set(idle) { $0.limit = count }
          }
        }
      }
    }
  }

  @ViewBuilder private func idleCompaction(_ idle: HostSettings.IdleSessions) -> some View {
    if let compact = idle.compact {
      SetSwitch(
        Text("Compact context while idle"),
        note: Text(
          "Supported on Claude Code (1-hour caches by default; 5-minute caches are skipped unless enabled below). Antigravity\u{2019}s threshold compaction is set on its own agent page and unaffected."
        ),
        on: Binding(get: { compact }, set: { apply(HostSettingsPatch().idleCompact($0)) }))
      if compact {
        if let minPercent = idle.compactMinPercent {
          SetMenu(Text("Minimum context usage"), value: Text(verbatim: "\(minPercent)%")) {
            HostSettings.IdleSessions.compactMinPercents.map { percent in
              PopItem.row("\(percent)%", on: minPercent == percent) {
                apply(HostSettingsPatch().idleCompactMinPercent(percent))
              }
            }
          }
        }
        if let leadMinutes = idle.compactLeadMinutes {
          SetMenu(Text("Compact before cache expires"), value: Text(verbatim: Self.minutes(leadMinutes))) {
            HostSettings.IdleSessions.compactLeadMinutesOptions.map { minutes in
              PopItem.row(Self.minutes(minutes), on: leadMinutes == minutes) {
                apply(HostSettingsPatch().idleCompactLeadMinutes(minutes))
              }
            }
          }
        }
        if let shortCache = idle.compactShortCache {
          SetSwitch(
            Text("Include 5-minute short caches"),
            on: Binding(get: { shortCache }, set: { apply(HostSettingsPatch().idleCompactShortCache($0)) }))
        }
      }
    }
  }

  private func set(_ idle: HostSettings.IdleSessions, _ change: (inout HostSettings.IdleSessions) -> Void) {
    var next = idle
    change(&next)
    apply(HostSettingsPatch().idleSessions(next))
  }

  private func apply(_ patch: HostSettingsPatch) {
    Task {
      do {
        try await admin.update(patch)
        await read()
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  private func read() async {
    guard host.state.isConnected else { return }
    // A host before 0.1.4 has no such call: the footer stays empty.
    state = try? await host.client.idleRelease()
  }

  private static func minutes(_ minutes: Int) -> String {
    Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
  }

  private static func duration(_ minutes: Double) -> String {
    let whole = Int(minutes.rounded())
    return Duration.seconds(whole * 60).formatted(.units(allowed: [.hours, .minutes], width: .wide))
  }

  /// "Memory is plentiful: released 30 minutes after leaving view or after 2 hours idle in view."
  static func describe(_ state: IdleReleaseState) -> String {
    let rule: String
    if let current = state.rule {
      if current.now {
        rule = String(localized: "every idle session lets its agent go now.")
      } else {
        rule = String(
          localized:
            "released \(duration(current.outOfView)) after leaving view or after \(duration(current.inView)) idle in view."
        )
      }
    } else {
      rule = String(localized: "idle sessions keep their agent.")
    }
    let memory: String? =
      switch state.memory {
      case "plenty": String(localized: "Memory is plentiful")
      case "tight": String(localized: "Memory is tight")
      case "critical": String(localized: "Memory is critical")
      default: nil
      }
    guard let memory else { return rule.prefix(1).uppercased() + rule.dropFirst() }
    return "\(memory): \(rule)"
  }
}

/// The computer's workflow settings: whether agents may suggest a workflow, how many steps work at
/// once, and which agents Auto may pick. The host sends no event for the suggestions and the picks,
/// so its answer to each change is what shows.
private struct WorkflowSettingsSection: View {
  let host: HostModel
  @State private var settings: WorkflowSettings?
  @State private var failure: String?

  var body: some View {
    Section {
      if let settings {
        SetSwitch(
          Text("Agents can suggest a workflow"),
          on: Binding(
            get: { settings.suggest }, set: { on in change { try await $0.setWorkflowSettings(suggest: on) } }))
        if let steps = host.admin.settings?.workflow?.maxWorkingSteps {
          SetMenu(Text("Steps working at once"), value: Text(steps, format: .number)) {
            HostSettings.Workflow.workingStepLimits.map { count in
              PopItem.row(count.formatted(), on: count == steps) { setSteps(count) }
            }
          }
        }
        SetPush {
          AutoPickPage(host: host, settings: $settings)
        } label: {
          SetRow(
            Text("Agents Auto can pick"),
            value: settings.agents.isEmpty
              ? nil : Text("\(settings.agents.count { $0.allowed }) of \(settings.agents.count)"))
        }
      } else if let failure {
        Text("Couldn't read the workflow settings: \(failure)").font(Typography.facts).foregroundStyle(Palette.ink3)
      } else {
        FormLoadingRow()
      }
    } header: {
      Text("Workflows")
    }
    .disabled(!host.state.isConnected)
    .task(id: host.state.isConnected) { await read() }
  }

  private func setSteps(_ count: Int) {
    Task {
      do { try await host.admin.update(HostSettingsPatch().maxWorkingSteps(count)) } catch {
        failure = error.localizedDescription
      }
    }
  }

  private func read() async {
    guard host.state.isConnected else { return }
    do {
      settings = try await host.client.workflowSettings()
      failure = nil
    } catch {
      failure = error.localizedDescription
    }
  }

  private func change(_ request: @escaping (HostClient) async throws -> WorkflowSettings) {
    Task {
      do {
        settings = try await request(host.client)
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

/// Kettu's own commands on the computer: the owner's and the ones plugins bring, each typed after a
/// slash in any session.
struct HostCommandsPage: View {
  let host: HostModel
  @State private var commands: [KettuCommand]?
  @State private var failed: String?

  var body: some View {
    Form {
      if let commands {
        let own = commands.filter { $0.origin == .user }
        let others = commands.filter { $0.origin != .user }
        if commands.isEmpty {
          Section {
            SetRow(
              Text("No commands yet"),
              note: Text("A command is a prompt you type after a slash. Add one on \(host.displayName)."),
              lead: .icon(.slash))
          }
        }
        if !own.isEmpty { section(Text("Yours"), own) }
        if !others.isEmpty { section(Text("From plugins"), others) }
      } else if let failed {
        Section { Text(verbatim: failed).font(Typography.facts).foregroundStyle(Palette.ink3) }
      } else {
        Section { LoadingRow(host: host) }
      }
    }
    .formPage(Text("Your commands"), computer: host)
    .task(id: host.state.isConnected) {
      guard host.state.isConnected else { return }
      do {
        commands = try await host.client.kettuCommands()
        failed = nil
      } catch {
        failed = error.localizedDescription
      }
    }
  }

  private func section(_ title: Text, _ commands: [KettuCommand]) -> some View {
    Section {
      ForEach(Array(commands.enumerated()), id: \.offset) { _, command in
        SetRow(
          Text(verbatim: "/" + command.name),
          note: command.description.isEmpty ? nil : Text(verbatim: command.description), lead: .icon(.slash)
        ) {
          if let hint = command.inputHint, !hint.isEmpty {
            Text(verbatim: hint).font(Typography.mono(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3)
          }
        }
      }
    } header: {
      SetHead(title, count: commands.count)
    }
  }
}

/// Which Claude Code and Codex agents Auto may pick for a workflow step, and the defaults.
private struct AutoPickPage: View {
  let host: HostModel
  @Binding var settings: WorkflowSettings?
  @State private var failure: String?
  @State private var resetting = false

  var body: some View {
    Form {
      if let settings {
        Section {
          if settings.agents.isEmpty {
            SetRow(
              Text("No Claude Code or Codex agent"), note: Text("Steps run on those two. Add one to let Auto pick it."),
              lead: .icon(.robot), noteLines: nil
            ) {}
          }
          ForEach(settings.agents, id: \.agentId) { agent in
            // A subscription starts on and says nothing; an API key starts off, and says why.
            SetSwitch(
              Text(verbatim: host.agentName(agent.agentId)),
              note: agent.byDefault ? nil : Text("Off by default: paid by the token"), lead: .agent(agent.agentId),
              on: Binding(
                get: { agent.allowed },
                set: { on in change { try await $0.setWorkflowSettings(autoPick: [agent.agentId: on]) } }))
          }
        } footer: {
          FormFootnoteMark { Text("When a step is Auto, the agent handing it over picks one of these.") }
        }
        if settings.agents.contains(where: { $0.allowed != $0.byDefault }) {
          Section {
            SetAction(chevron: false, action: useDefaults) {
              SetRow(Text("Use the defaults"), lead: .icon(.undo)) {}
            }
            .disabled(resetting)
          }
        }
      }
    }
    .disabled(!host.state.isConnected)
    .formPage(Text("Agents Auto can pick"), computer: host)
    .failureAlert($failure)
  }

  /// Back to the default for every agent changed: subscriptions on, API keys off.
  private func useDefaults() {
    guard let settings else { return }
    let changed = settings.agents.filter { $0.allowed != $0.byDefault }.map(\.agentId)
    resetting = true
    change {
      defer { resetting = false }
      return try await $0.setWorkflowSettings(
        autoPick: Dictionary(uniqueKeysWithValues: changed.map { ($0, Bool?.none) }))
    }
  }

  private func change(_ request: @escaping (HostClient) async throws -> WorkflowSettings) {
    Task {
      do {
        settings = try await request(host.client)
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

extension AgentStatus {
  /// Who it is signed in as, then its plan; the sign-in's kind for an API key.
  var accountLines: [String] {
    if let account {
      guard let email = account.email else { return [account.label] }
      return [email] + [account.plan].compactMap { $0 }
    }
    switch signIn {
    case "required": return [String(localized: "Not signed in")]
    default: return []
    }
  }

  /// Default marks the agent sharing the terminal's own sign-in, which only Claude Code and Codex
  /// tell apart; Disabled one that is turned off.
  var tags: [LocalizedStringKey] {
    var tags: [LocalizedStringKey] = []
    if isDefault == true && ["claude-code", "codex"].contains(AgentMark.harness(id)) { tags.append("Default") }
    if isOff { tags.append("Turned off") }
    return tags
  }

  /// The first balance a provider reports, for an agent without plan limits.
  var balance: ProviderBalance? {
    providers?.lazy.compactMap { $0.usage?.balances.first }.first
  }

  var programVersion: String? { cli.map { $0.installed?.version } ?? version }

  /// The newer version an update brings, and the command it runs when the host says it.
  var availableUpdate: (version: String, command: String?)? {
    if let update = cli?.update { return (update.version, update.command) }
    if let update { return (update.cliVersion ?? update.adapterVersion, nil) }
    return nil
  }
}

extension AgentAccount {
  /// A subscription's plan with its tier, as "Claude Max 20x"; nil for a sign-in of another kind.
  var plan: String? {
    guard kind == "account" else { return nil }
    return tier.map { "\(label) \($0)" } ?? label
  }
}

// MARK: Adding an agent

/// Adds an agent: its harness, its configuration (the one already in use when the harness's own
/// agent is not set up, a new folder or one typed on the host), its name, and how it signs in, in a
/// terminal on the computer or with an API key typed here and kept on the computer.
struct AddAgentPage: View {
  let host: HostModel
  @Environment(\.dismiss) private var dismiss
  @State private var harness = ""
  @State private var name = ""
  @State private var config = Config.new
  @State private var folder: String?
  @State private var withKey = false
  @State private var key = ""
  @State private var baseUrl = ""
  @State private var model = ""
  @State private var shown = false
  @State private var saving = false
  @State private var failure: String?

  private enum Config { case current, new, folder }

  /// Harnesses that carry several agents, and any whose own agent is not set up yet.
  private static let multiple = ["claude-code", "codex", "deepseek"]

  private var harnesses: [AgentStatus] {
    host.agents.filter {
      $0.isDefault == true && $0.canStart && $0.uninstalled != true
        && ($0.registered == false || Self.multiple.contains(AgentMark.harness($0.id)))
    }
  }

  private var chosen: AgentStatus? {
    harnesses.first { AgentMark.harness($0.id) == harness } ?? harnesses.first
  }

  private var canUseCurrent: Bool { chosen?.registered == false }
  private var canAdd: Bool { chosen.map { Self.multiple.contains(AgentMark.harness($0.id)) } ?? false }
  private var useCurrent: Bool { config == .current && canUseCurrent }
  private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

  private var valid: Bool {
    guard chosen != nil else { return false }
    if useCurrent { return true }
    return canAdd && !trimmed.isEmpty && trimmed.count <= 40 && (config != .folder || folder != nil)
      && (!withKey || !key.trimmingCharacters(in: .whitespaces).isEmpty)
  }

  var body: some View {
    Form {
      if let chosen {
        Section {
          SetMenu(
            Text("Harness"), lead: .agent(chosen.id), value: Text(verbatim: chosen.harnessName ?? chosen.name)
          ) {
            harnesses.map { agent in
              .row(
                agent.harnessName ?? agent.name, art: AgentMark(agent.id, size: 20), value: agent.programVersion,
                on: agent.id == chosen.id
              ) { harness = AgentMark.harness(agent.id) }
            }
          }
        }
        Section {
          if canUseCurrent {
            pick(
              Text("The one you already use"),
              note: chosen.configDir.map { Text(verbatim: NewSessionView.shortPath($0.runs)) },
              on: useCurrent
            ) { config = .current }
          }
          if canAdd {
            pick(
              Text("A new folder"), note: Text("Tutti makes it next to the first"),
              on: config == .new || (config == .current && !canUseCurrent)
            ) { config = .new }
            pick(Text("A folder with another sign-in"), on: config == .folder) { config = .folder }
            if config == .folder {
              SetPush {
                HostPathPage(
                  host: host, title: String(localized: "Folder"), kind: .folder, initial: folder ?? "",
                  note: String(
                    localized: "A configuration folder on \(host.displayName), such as one with another sign-in.")
                ) { picked in
                  folder = picked
                }
              } label: {
                SetRow(
                  Text("Folder"), lead: .icon(.folder),
                  value: folder.map { Text(verbatim: NewSessionView.shortPath($0)) } ?? Text("Choose"),
                  monoValue: folder != nil)
              }
            }
          }
        } header: {
          Text("Configuration")
        }
        if !useCurrent {
          Section {
            SetField(Text("Name"), prompt: Text("Work"), text: $name)
          } footer: {
            FormFootnoteMark {
              if trimmed.count > 40 { Text("At most 40 characters.").foregroundStyle(Palette.danger) }
            }
          }
          Section {
            pick(Text("After adding it"), note: Text("In a browser, from its page"), on: !withKey) { withKey = false }
            if chosen.apiKey != nil {
              pick(
                Text("With an API key"), note: Text("Kept in \(host.displayName)'s keychain"), on: withKey
              ) { withKey = true }
            }
            if withKey {
              if chosen.apiKey?.providers == true {
                SetField(
                  Text("Address"), prompt: Text(verbatim: "https://api.example.com"), text: $baseUrl, mono: true,
                  keyboard: .URL)
              }
              SetField(
                name: Text("API key"), prompt: Text(verbatim: "sk-…"), text: $key, secret: !shown, mono: true,
                keyboard: .asciiCapable
              ) { SecretEye(shown: $shown) }
              if chosen.apiKey?.providers == true {
                SetField(Text("Model"), text: $model, mono: true)
              }
            }
          } header: {
            Text("Sign in")
          }
          .privacySensitive()
        }
      } else {
        Section {
          SetRow(
            Text("Nothing here takes another agent"), note: Text("Install a harness on \(host.displayName) first."),
            lead: .icon(.package), noteLines: nil
          ) {}
        }
      }
    }
    .formPage(Text("Add agent"), computer: host)
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        if saving {
          ProgressView()
        } else {
          Button("Add", action: add).disabled(!valid)
        }
      }
    }
    .onAppear {
      if harness.isEmpty, let first = harnesses.first { harness = AgentMark.harness(first.id) }
      if canUseCurrent { config = .current }
    }
    .onChange(of: harness) {
      config = canUseCurrent ? .current : .new
      if chosen?.apiKey == nil { withKey = false }
    }
    .failureAlert($failure)
  }

  /// One of a few ways that exclude each other.
  private func pick(_ title: Text, note: Text? = nil, on: Bool, action: @escaping () -> Void) -> some View {
    Button {
      withAnimation(.snappy, action)
    } label: {
      SetRow(title, note: note) { SetRadio(on: on) }
    }
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  private func add() {
    guard let chosen else { return }
    let harnessId = AgentMark.harness(chosen.id)
    saving = true
    Task {
      defer { saving = false }
      do {
        if useCurrent {
          try await host.admin.update(HostSettingsPatch().addAgents([harnessId]))
        } else {
          let id = try await host.client.addAgent(
            harnessId: harnessId, name: trimmed, folder: config == .folder ? folder : nil)
          if withKey {
            try await host.client.setApiKey(
              id, key: key.trimmingCharacters(in: .whitespaces),
              baseUrl: baseUrl.trimmingCharacters(in: .whitespaces),
              model: model.trimmingCharacters(in: .whitespaces))
          }
        }
        dismiss()
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}
