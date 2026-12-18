import KettuKit
import SwiftUI

/// One agent: its switch, its account with each plan window, the mode its new sessions start in,
/// when its harness compacts, its prompt cache, what it runs, and removing it.
struct AgentPage: View {
  let host: HostModel
  let agentId: String
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var confirm: Confirmation?
  @State private var failure: String?
  @State private var busy = false
  @State private var claude: ClaudeSettings?
  /// Nil until read, and on a host that cannot say.
  @State private var compact: AutoCompactSettings?
  /// The host has no `agents.autoCompact`: the Claude Code window picker stands in.
  @State private var compactOld = false
  @State private var compactError: String?
  @State private var compactEditing: CompactTarget?
  @State private var settingKey = false
  @State private var addingProvider = false
  @State private var providerKey: AgentProvider?
  @State private var choosingMode = false
  @State private var renaming = false
  @State private var readAt: Date?
  // 页面轻提示状态与触发计数（覆盖复制邮箱、重命名完成等反馈，连续触发时自动重置停留时间）
  @State private var toastMessage: String?
  @State private var toastTick = 0

  private var agent: AgentStatus? { host.agents.first { $0.id == agentId } }
  private var admin: HostAdminModel { host.admin }
  private var harness: String { AgentMark.harness(agentId) }

  var body: some View {
    Group {
      if let agent {
        page(agent)
      } else {
        ContentUnavailableView("This agent is gone", image: .help)
      }
    }
    .heroPage(density: .compact)
    .confirmation($confirm)
    .failureAlert($failure)
    .sheet(isPresented: $settingKey) {
      if let agent { AgentKeySheet(host: host, agent: agent) }
    }
    .sheet(isPresented: $addingProvider) {
      if let agent { AddProviderSheet(host: host, agent: agent) }
    }
    .sheet(item: $providerKey) { provider in
      if let agent {
        NavigationStack { ProviderKeyPage(host: host, agent: agent, provider: provider) }
      }
    }
    .sheet(isPresented: $choosingMode) {
      if let agent {
        StartModeSheet(host: host, agent: agent, choices: modeChoices, stored: admin.settings?.startModes[agent.id]) {
          value in run { try await admin.update(HostSettingsPatch().startMode(agent.id, value)) }
        }
        .presentationDetents([.medium, .large])
        .kettuSheet()
      }
    }
    .sheet(item: $compactEditing) { target in
      if let agent, let compact {
        CompactValueSheet(agent: agent, settings: compact, target: target) { value in
          run {
            try await host.client.setAutoCompact(agentId, model: target.model, value: value)
            await readCompact()
          }
        }
        .presentationDetents([.height(440), .large])
        .kettuSheet()
      }
    }
    .sheet(isPresented: $renaming) {
      NavigationStack {
        NameEditPage(
          title: String(localized: "Rename"), initial: agent?.name ?? "",
          note: String(localized: "The name its sessions and menus show, on every device."),
          maxLength: maxAgentName
        ) { name in
          try await host.client.renameAgent(agentId, name: name)
          await host.refreshAgents()
          showToast(String(localized: "Renamed"))
        }
      }
    }
    .task {
      try? await host.client.refreshAccount(agentId)
      readAt = .now
    }
    .task(id: host.state.isConnected) {
      guard host.state.isConnected else { return }
      await readCompact()
      guard harness == "claude-code" else { return }
      claude = try? await host.client.claudeSettings(agentId)
    }
  }

  private func page(_ agent: AgentStatus) -> some View {
    Form {
      Section {
        PageHero(
          title: Text(verbatim: agent.name), tags: agent.tags.map { Text($0) },
          // 默认智能体保持原名时仅展示主机名；用户改名后补充原 Harness 名称便于区分。
          line: agent.isDefault == true && agent.name == (agent.harnessName ?? agent.name)
            ? Text(verbatim: host.displayName)
            : Text("on \(agent.harnessName ?? agent.name) · \(host.displayName)"),
          dim: agent.isOff, dot: host.agentColor(agent)
        ) {
          AgentMark(agentId, size: 32)
        } trail: {
          Button("Rename") { renaming = true }
            .buttonStyle(.secondary(.small))
            .disabled(!host.state.isConnected)
        }
      }
      Section {
        Toggle(isOn: Binding(get: { !agent.isOff }, set: { turn(agent, on: $0) })) {
          VStack(alignment: .leading, spacing: 1) {
            Text("Enabled")
            Text("Available in New session and for routines.").font(Typography.facts).foregroundStyle(Palette.ink3)
          }
        }
        .disabled(admin.settings == nil || busy)
      }
      if AgentGuide.installKind(agent) == nil && !agent.installsPackage {
        if agent.providers != nil {
          ProvidersSection(
            host: host, agent: agent, adding: $addingProvider, keyFor: $providerKey, failure: $failure)
          if hasWindows(agent) {
            Section {
              limitsHead
              windows(agent)
            }
          }
        } else {
          account(agent)
        }
        if agent.color != nil { AgentColorSection(host: host, agent: agent, failure: $failure) }
        newSessions(agent)
        autoCompact(agent)
        if let claude { promptCache(claude) }
        configuration(agent)
      } else {
        HarnessInstallSection(host: host, agent: agent, busy: busy) { askInstall(agent) }
      }
      if agent.registered != false {
        Section {
          DestructiveRow(title: Text("Remove agent…")) { askRemove(agent) }
        } footer: {
          FormFootnoteMark {
            Text(removeNote(agent))
          }
        }
      }
    }
    .overlay(alignment: .bottom) {
      if let toastMessage {
        ToastPill(icon: .check, text: Text(verbatim: toastMessage))
          .padding(.bottom, 24)
          .transition(.move(edge: .bottom).combined(with: .opacity))
          .task(id: toastTick) {
            AccessibilityNotification.Announcement(toastMessage).post()
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation(.snappy) { self.toastMessage = nil }
          }
      }
    }
    .animation(.snappy, value: toastMessage)
  }

  /// 展示底部轻提示胶囊并在短时间后自动收起。
  private func showToast(_ message: String) {
    toastMessage = message
    toastTick += 1
  }

  // MARK: Install

  private func askInstall(_ agent: AgentStatus) {
    confirm = HarnessRow.confirmation(agent, host: host) {
      run { try await HarnessRow.install(agent, on: host) }
    }
  }

  // MARK: Account

  private func account(_ agent: AgentStatus) -> some View {
    let isExpired = agent.signIn == "expired" || (agent.account != nil && agent.signIn == "required")
    return Section {
      if isExpired {
        Banner(tone: .fox, icon: .alert) {
          VStack(alignment: .leading, spacing: 2) {
            Text("Sign-in has expired").fontWeight(.semibold)
            Text("Sign in again on \(host.displayName) to resume starting turns with \(agent.name).")
          }
        }
        .formBareRow()
      }
      if let method = loginMethod(agent) {
        LabeledContent("Login method") { Text(verbatim: method) }
      }
      if let email = agent.account?.email?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty {
        CopyableEmailRow(email: email) {
          withAnimation(.snappy) { showToast(String(localized: "Copied")) }
        }
      }
      if let plan = agent.account?.plan {
        LabeledContent {
          Text(verbatim: plan).foregroundStyle(Palette.ink)
        } label: {
          Text(LocalizedStringResource("Subscription plan", defaultValue: "Plan"))
        }
      }
      if agent.account == nil {
        LabeledContent("Account") {
          agent.signIn == "required" ? Text("Needs sign-in").foregroundStyle(Palette.att) : Text("Not reported")
        }
      }
      if hasWindows(agent) {
        limitsHead
        windows(agent)
      }
      if let key = agent.apiKey {
        Button {
          settingKey = true
        } label: {
          ChevronRow {
            VStack(alignment: .leading, spacing: 1) {
              Text(key.set ? "Replace API key…" : "Set API key…").foregroundStyle(Palette.ink)
              Text(keyNote(agent, set: key.set)).font(Typography.facts).foregroundStyle(Palette.ink3)
            }
          }
        }
        .disabled(busy)
        if key.set {
          Button("Clear API key", role: .destructive) { run { try await host.client.clearApiKey(agent.id) } }
            .foregroundStyle(Palette.dangerStrong)
            .disabled(busy)
        }
      }
      if agent.canLogout == true && agent.signIn == "signed-in" && !agent.isOff {
        Button("Sign out") { askSignOut(agent) }.foregroundStyle(Palette.dangerStrong)
      }
    } header: {
      Text("Account")
    } footer: {
      FormFootnoteMark {
        if agent.apiKey != nil {
          Text(
            "A key goes to \(host.displayName) over the encrypted connection; this \(UIDevice.current.model) keeps no copy. Signing in with an account is done on the computer."
          )
        } else if agent.signIn == "required" {
          Text("Signing in opens a browser or a terminal, so it is done on \(host.displayName).")
        }
      }
    }
  }

  /// "Claude subscription", "API key".
  private func loginMethod(_ agent: AgentStatus) -> String? {
    guard let account = agent.account else { return nil }
    if account.kind == "account" {
      let brand = account.label.split(separator: " ").first.map(String.init) ?? account.label
      return String(localized: "\(brand) subscription")
    }
    return account.label
  }

  /// "Plan limits" with when they were read and a refresh.
  private var limitsHead: some View {
    HStack {
      Text("Plan limits")
      Spacer()
      Button {
        Task {
          try? await host.client.refreshAccount(agentId)
          readAt = .now
        }
      } label: {
        HStack(spacing: 3) {
          if let readAt {
            Text("Read \(readAt.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))")
          }
          Image(icon: .refresh).font(Typography.icon(14))
        }
        .font(Typography.facts)
        .foregroundStyle(Palette.ink3)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Read again")
    }
  }

  /// Where the harness keeps a key it was handed, or what a key stands in for.
  private func keyNote(_ agent: AgentStatus, set: Bool) -> LocalizedStringKey {
    if set { return "Set. \(agent.harnessName ?? agent.name) keeps it in its own configuration folder." }
    if agent.apiKey?.providers == true { return "Your own key and provider, in place of a sign-in." }
    return agent.harnessKey == "deepseek"
      ? "A DeepSeek API key, in place of a sign-in." : "An OpenAI API key, in place of a sign-in."
  }

  private func hasWindows(_ agent: AgentStatus) -> Bool {
    !agent.isOff && !host.planLimits(of: agent).cardWindows(now: Date.now.timeIntervalSince1970 * 1000).isEmpty
  }

  /// Each plan window, the used up and the fullest first.
  private func windows(_ agent: AgentStatus) -> some View {
    TimelineView(.periodic(from: .now, by: 30)) { context in
      let now = context.date.timeIntervalSince1970 * 1000
      let windows = host.planLimits(of: agent).cardWindows(now: now).sorted { a, b in
        a.reached != b.reached ? a.reached : a.percent > b.percent
      }
      VStack(spacing: 11) {
        ForEach(windows, id: \.limit.window) { window in AgentWindowRow(window: window, now: now) }
      }
      .padding(.bottom, 4)
    }
  }

  private func askSignOut(_ agent: AgentStatus) {
    confirm = Confirmation(
      title: String(localized: "Sign out of \(agent.name)?"),
      message: String(
        localized:
          "\(host.displayName) runs \(agent.harnessName ?? agent.name)'s own logout. Signing in again happens on the computer."
      ),
      action: String(localized: "Sign out")
    ) { run { try await host.client.logOut(agent.id) } }
  }

  // MARK: New sessions

  @ViewBuilder private func newSessions(_ agent: AgentStatus) -> some View {
    let modes = ["claude-code", "codex"].contains(harness)
    let kettuOff = admin.settings?.mcp.kettu.off
    if modes || kettuOff != nil {
      Section {
        if modes {
          Button {
            choosingMode = true
          } label: {
            ChevronRow {
              Text("Mode for new sessions").foregroundStyle(Palette.ink)
              Spacer()
              Text(verbatim: modeName(agent)).foregroundStyle(Palette.ink2).lineLimit(1)
            }
          }
          .disabled(admin.settings == nil)
        }
        if let kettuOff {
          Toggle(
            isOn: Binding(
              get: { !kettuOff.contains(agent.id) },
              set: { on in
                let next = on ? kettuOff.filter { $0 != agent.id } : kettuOff + [agent.id]
                run { try await admin.update(HostSettingsPatch().kettuServerOff(next)) }
              })
          ) {
            VStack(alignment: .leading, spacing: 1) {
              Text("Tutti tools")
              Text("Plans, artifacts and sessions in its new sessions").font(Typography.facts)
                .foregroundStyle(Palette.ink3)
            }
          }
        }
      } header: {
        Text("New sessions")
      } footer: {
        FormFootnoteMark {
          if modes { Text("The permission mode a new session starts in, whatever a project's own settings say.") }
        }
      }
    }
  }

  private func modeName(_ agent: AgentStatus) -> String {
    guard let stored = admin.settings?.startModes[agent.id] else {
      return String(localized: "Follow \(agent.harnessName ?? agent.name)")
    }
    return modeChoices.first { $0.value == stored }?.name ?? stored
  }

  /// The agent's own modes from its cached options, Full access included.
  private var modeChoices: [ConfigOption.Choice] {
    host.agentOptions.first { $0.agentId == agentId }?.config.first {
      $0.category == .mode && $0.type == "select" && !($0.choices ?? []).isEmpty
    }?.choices ?? []
  }

  // MARK: Auto-compact

  @ViewBuilder private func autoCompact(_ agent: AgentStatus) -> some View {
    let name = agent.harnessName ?? agent.name
    if let compact {
      Section {
        Button {
          compactEditing = CompactTarget(model: nil, name: String(localized: "All models"), value: compact.all)
        } label: {
          ChevronRow {
            Text(compact.models == nil ? "Every model" : "All models").foregroundStyle(Palette.ink)
            Spacer()
            compactValue(compact.all, other: compact.allOther, settings: compact)
          }
        }
        ForEach(compact.models?.filter { $0.value != nil || $0.other != nil } ?? [], id: \.model) { row in
          Button {
            compactEditing = CompactTarget(model: row.model, name: row.name ?? row.model, value: row.value)
          } label: {
            ChevronRow {
              Text(verbatim: row.name ?? row.model).foregroundStyle(Palette.ink).lineLimit(1)
              Spacer()
              compactValue(row.value, other: row.other, settings: compact)
            }
          }
        }
        let unset = compact.models?.filter { $0.value == nil && $0.other == nil } ?? []
        if !unset.isEmpty {
          Menu {
            ForEach(unset, id: \.model) { row in
              Button(row.name ?? row.model) {
                compactEditing = CompactTarget(model: row.model, name: row.name ?? row.model, value: nil)
              }
            }
          } label: {
            Text("Add a model").foregroundStyle(Palette.primaryInk).fontWeight(.medium)
          }
        }
      } header: {
        Text(CompactText.title(compact.unit))
      } footer: {
        FormFootnoteMark {
          Text(CompactText.footer(compact.unit, harness: name))
        }
      }
      .disabled(!host.state.isConnected)
    } else if compactOld, let claude {
      Section {
        compactWindow(claude)
      } header: {
        Text("Auto-compact window")
      } footer: {
        FormFootnoteMark {
          Text(CompactText.footer("window", harness: name))
        }
      }
    } else if let compactError {
      Section {
        Text(compactError).font(Typography.facts).foregroundStyle(Palette.ink3)
      } header: {
        Text("Auto-compact")
      }
    }
  }

  private func compactValue(_ value: Int?, other: String?, settings: AutoCompactSettings) -> Text {
    if let value { return Text(verbatim: CompactText.value(value, unit: settings.unit)).foregroundStyle(Palette.ink2) }
    if let other { return Text(verbatim: other).foregroundStyle(Palette.ink2) }
    return Text("Auto").foregroundStyle(Palette.ink3)
  }

  private func readCompact() async {
    do {
      compact = try await host.client.autoCompact(agentId)
      compactError = nil
    } catch let error as HostRequestError where error.unknownMethod {
      compactOld = true
    } catch {
      // A harness Kettu cannot set says why; one with no setting says nothing.
      compact = nil
      compactError = harness == "claude-code" || harness == "codex" ? error.localizedDescription : nil
    }
  }

  /// The window for every model on a host before `agents.autoCompact`.
  private func compactWindow(_ settings: ClaudeSettings) -> some View {
    let current = settings.defaultWindow
    let steps = (ClaudeSettings.windowSteps + [current].compactMap { $0 }).reduce(into: [Int]()) {
      if !$0.contains($1) { $0.append($1) }
    }
    .sorted()
    return Picker(
      selection: Binding(
        get: { current },
        set: { value in setClaude(.autoCompactWindow(model: nil, tokens: value)) })
    ) {
      Text("Auto").tag(Int?.none)
      ForEach(steps, id: \.self) { tokens in
        Text(verbatim: CompactText.value(tokens, unit: "window")).tag(Int?.some(tokens))
      }
    } label: {
      Text("All models")
    }
    .tint(Palette.ink2)
  }

  // MARK: Prompt cache

  private func promptCache(_ settings: ClaudeSettings) -> some View {
    Section {
      Segmented(
        selection: Binding(
          get: { settings.promptCacheTtl ?? "" }, set: { setClaude(.promptCacheTtl($0.isEmpty ? nil : $0)) }),
        options: [""] + ClaudeSettings.cacheDurations, small: true
      ) { ttl in
        ttl.isEmpty ? Text("Auto") : ttl == "1h" ? Text("1 hour") : Text("5 minutes")
      }
      .formRowInsets(EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10))
    } header: {
      Text("Prompt cache")
    } footer: {
      FormFootnoteMark {
        Text(
          "How long Claude Code keeps a conversation's prompt cache warm. Auto is 1 hour on a subscription within its limits."
        )
      }
    }
  }

  private func setClaude(_ change: ClaudeSettingChange) {
    run {
      try await host.client.setClaudeSetting(agentId, change)
      claude = try await host.client.claudeSettings(agentId)
    }
  }

  // MARK: Configuration

  private func configuration(_ agent: AgentStatus) -> some View {
    Section {
      if let harnessId = agent.harnessId ?? (agent.isDefault == true ? agent.id : nil) {
        let defaultId = host.harnessStatuses.first { $0.harnessKey == agent.harnessKey }?.id ?? harnessId
        NavigationLink(value: AppRoute.manage(host.id, .harness(defaultId))) {
          LabeledContent("Harness") {
            HStack(spacing: 6) {
              Text(
                verbatim: [agent.harnessName ?? agent.name, agent.programVersion].compactMap { $0 }.joined(
                  separator: " "))
              if agent.availableUpdate != nil { Pill("Update", tone: .blue) }
            }
          }
        }
      }
      if let path = agent.programPath, let harnessId = agent.harnessId {
        NavigationLink {
          HostPathPage(
            host: host, title: String(localized: "Program"), kind: .program, initial: path,
            note: String(localized: "Type a path on \(host.displayName); folders complete from it as you type."),
            reset: agent.binaryOverride == nil
              ? nil
              : HostPathPage.ResetAction(
                label: String(localized: "Use the one on PATH"),
                run: { try await admin.update(HostSettingsPatch().foundProgram(harnessId)) }
              )
          ) { chosen in
            try await admin.setAgentBinary(harnessId: harnessId, path: chosen)
          }
        } label: {
          LabeledContent("Program") {
            Text(verbatim: NewSessionView.shortPath(path)).font(Typography.mono(13.5, relativeTo: .subheadline))
              .lineLimit(1)
              .truncationMode(.middle)
          }
        }
        .disabled(admin.settings == nil)
      }
      if let folder = agent.configDir?.runs {
        LabeledContent("Folder") {
          Text(verbatim: NewSessionView.shortPath(folder)).font(Typography.mono(13.5, relativeTo: .subheadline))
            .lineLimit(1)
            .truncationMode(.middle)
        }
      }
      if let file = compact?.file {
        LabeledContent("Settings file") {
          Text(verbatim: (file as NSString).lastPathComponent).font(Typography.mono(13.5, relativeTo: .subheadline))
        }
      }
      NavigationLink(value: AppRoute.marketplace(hostId: host.id, tab: .mcp)) {
        LabeledContent("MCP servers") { Text("Open Marketplace") }
      }
    } header: {
      Text("Configuration")
    } footer: {
      FormFootnoteMark {
        if let task = agent.task, task.state == "failed" {
          Text(task.error ?? String(localized: "The update failed."))
        }
      }
    }
  }

  // MARK: Changes

  private func turn(_ agent: AgentStatus, on: Bool) {
    guard let settings = admin.settings else { return }
    var ids = settings.disabledAgents.filter { $0 != agent.id }
    if !on { ids.append(agent.id) }
    let patch = HostSettingsPatch().disabledAgents(ids)
    let running = host.visibleSessions.filter { $0.agentId == agent.id && $0.status.isRunning }
    if !on && !running.isEmpty {
      confirm = Confirmation(
        title: String(localized: "Turn off \(agent.name)?"),
        message: Inflected.text(
          "^[\(running.count) session](inflect: true) running on it will stop. Its sessions, sign-in and settings stay."
        ),
        action: String(localized: "Turn off")
      ) { run { try await admin.update(patch) } }
      return
    }
    run { try await admin.update(patch) }
  }

  private func askRemove(_ agent: AgentStatus) {
    confirm = Confirmation(
      title: String(localized: "Remove \(agent.name)?"),
      message: String(localized: "Its sessions stay, and so do its program and folder on \(host.displayName)."),
      action: String(localized: "Remove")
    ) {
      run {
        try await host.client.removeAgent(agent.id, trash: false)
        dismiss()
      }
    }
  }

  private func removeNote(_ agent: AgentStatus) -> String {
    guard let full = agent.configDir?.runs else { return String(localized: "Its sessions stay.") }
    return String(
      localized:
        "Its sessions stay. \(agent.harnessName ?? agent.name) and \(NewSessionView.shortPath(full)) stay on \(host.displayName)."
    )
  }

  private func run(_ action: @escaping () async throws -> Void) {
    busy = true
    Task {
      defer { busy = false }
      do { try await action() } catch { failure = error.localizedDescription }
    }
  }
}

/// A home folder written as `~`.
/// A plan window on an agent's page: its name, when it resets and how full it is, over its bar.
private struct AgentWindowRow: View {
  let window: CardWindow
  let now: Double
  @AppStorage(PlanLimitDisplayMode.storageKey) private var displayMode = PlanLimitDisplayMode.used

  var body: some View {
    VStack(spacing: 6) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(verbatim: name).font(Typography.scaled(14, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
        if let reset {
          Text(verbatim: reset).font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3)
            .monospacedDigit()
        }
        Spacer(minLength: 8)
        Text(verbatim: window.formattedPercent(in: displayMode))
          .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
          .monospacedDigit()
          .accessibilityLabel(Text(verbatim: displayMode.spokenPercent(window.shownPercent(in: displayMode))))
      }
      LimitBar(share: window.shownShare(in: displayMode), level: window.level, height: 6)
    }
    .accessibilityElement(children: .combine)
  }

  private var name: String {
    let title = window.limit.title
    return title.model.map { "\(title.name) · \($0)" } ?? title.name
  }

  /// "resets Thu 9:00", or once used up, when it comes back.
  private var reset: String? {
    guard let resetsAt = window.limit.resetsAt, !window.limit.isStale(now: now) else { return nil }
    if window.reached { return String(localized: "back at \(UsageFormat.reset(resetsAt))") }
    return String(localized: "resets \(UsageFormat.reset(resetsAt))")
  }
}

/// Which value of the auto-compact setting is being changed: every model's, or one model's.
struct CompactTarget: Identifiable {
  let model: String?
  let name: String
  let value: Int?

  var id: String { model ?? "" }
}

/// How the auto-compact setting is written, in the harness's own unit.
enum CompactText {
  static func title(_ unit: String) -> LocalizedStringKey {
    switch unit {
    case "window": "Auto-compact window"
    case "trigger": "Auto-compact at"
    case "percent": "Auto-compact at"
    case "reserve": "Kept free before compacting"
    default: "Auto-compact"
    }
  }

  static func footer(_ unit: String, harness: String) -> LocalizedStringKey {
    switch unit {
    case "window": "How many tokens of a conversation \(harness) lets build up before it compacts it."
    case "trigger": "The token count at which \(harness) compacts a conversation."
    case "percent": "How full of its context window \(harness) lets a conversation get before it compacts it."
    case "reserve": "How many tokens of its context window \(harness) keeps free; it compacts when they run out."
    default: "When \(harness) compacts a conversation."
    }
  }

  /// 272K, 1M, 80%.
  static func value(_ value: Int, unit: String) -> String {
    if unit == "percent" { return "\(value)%" }
    if value >= 1_000_000 && value % 1_000_000 == 0 { return "\(value / 1_000_000)M" }
    if value >= 1000 && value % 1000 == 0 { return "\(value / 1000)K" }
    return value.formatted()
  }

  /// "272K", "1M", "1.5M", "80" as typed; nil when it is no value.
  static func parse(_ text: String, unit: String) -> Int? {
    let typed = text.trimmingCharacters(in: .whitespaces).uppercased().replacingOccurrences(of: ",", with: "")
      .replacingOccurrences(of: "%", with: "")
    guard !typed.isEmpty else { return nil }
    let factor: Double = typed.hasSuffix("M") ? 1_000_000 : typed.hasSuffix("K") ? 1000 : 1
    let digits = factor == 1 ? typed : String(typed.dropLast())
    guard let number = Double(digits.trimmingCharacters(in: .whitespaces)) else { return nil }
    return Int((number * factor).rounded())
  }

  /// The steps offered under the field, within the range the harness takes.
  static func presets(_ settings: AutoCompactSettings) -> [Int] {
    let steps: [Int] =
      settings.unit == "percent"
      ? [50, 60, 70, 75, 80, 85, 90, 95, 98, 100]
      : settings.unit == "reserve"
        ? [8_000, 16_000, 20_000, 32_000, 40_000, 50_000, 64_000, 80_000, 100_000, 128_000]
        : [100_000, 128_000, 200_000, 256_000, 272_000, 300_000, 400_000, 500_000, 750_000, 1_000_000]
    return steps.filter(settings.takes)
  }
}

/// The auto-compact value for every model or one: typed in the harness's unit, Auto for the
/// harness's own choice, or one of the steps.
private struct CompactValueSheet: View {
  let agent: AgentStatus
  let settings: AutoCompactSettings
  let target: CompactTarget
  let save: (Int?) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var text = ""
  @FocusState private var focused: Bool

  private var unitName: Text { settings.unit == "percent" ? Text(verbatim: "%") : Text("tokens") }
  private var typed: Int? { CompactText.parse(text, unit: settings.unit) }
  private var valid: Bool { typed.map(settings.takes) ?? false }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      SheetHeader(
        title: Text(CompactText.title(settings.unit)), note: Text("\(target.name) · \(agent.harnessName ?? agent.name)")
      )
      VStack(alignment: .leading, spacing: 0) {
        HStack {
          TextField(
            settings.unit == "percent" ? "Type a percent, such as 80" : "Type a value, such as 272K", text: $text
          )
          .focused($focused)
          .keyboardType(.asciiCapable)
          .autocorrectionDisabled()
          .textInputAutocapitalization(.characters)
          .submitLabel(.done)
          .onSubmit(commit)
          unitName.font(Typography.facts).foregroundStyle(Palette.ink3)
        }
        .padding(.horizontal, 12)
        .frame(height: 46)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(
            focused ? Palette.control : Palette.lineStrong, lineWidth: focused ? 1.5 : 0.5))
        Text(
          "From \(CompactText.value(settings.min, unit: settings.unit)) to \(CompactText.value(settings.max, unit: settings.unit))"
        )
        .font(Typography.facts)
        .foregroundStyle(!text.isEmpty && !valid ? Palette.danger : Palette.ink3)
        .padding(.top, 6)
        .padding(.leading, 4)
        Button {
          save(nil)
          dismiss()
        } label: {
          HStack(spacing: 10) {
            Image(icon: .auto).foregroundStyle(Palette.iconInk)
            Text("Auto").foregroundStyle(Palette.ink)
            Spacer()
            Text("\(agent.harnessName ?? agent.name) decides").font(Typography.facts).foregroundStyle(Palette.ink3)
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 10)
          .background(
            target.value == nil ? Palette.controlTint : Palette.card,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
          )
          .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(
              target.value == nil ? Palette.control : Palette.lineStrong, lineWidth: target.value == nil ? 1.5 : 0.5))
        }
        .buttonStyle(.plain)
        .padding(.top, 12)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 5), spacing: 7) {
          ForEach(CompactText.presets(settings), id: \.self) { value in
            let on = value == target.value
            Button {
              save(value)
              dismiss()
            } label: {
              Text(verbatim: CompactText.value(value, unit: settings.unit))
                .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
                .monospacedDigit()
                .foregroundStyle(on ? Palette.onFill : Palette.ink2)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(
                  on ? Palette.inkFill : Palette.subtle, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.top, 8)
        Text(
          "Other harnesses use a percent or the tokens kept free. Each shows here as its harness writes it."
        )
        .font(Typography.facts)
        .foregroundStyle(Palette.ink3)
        .padding(.top, 12)
        .padding(.horizontal, 4)
      }
      .padding(.horizontal, 16)
      Spacer(minLength: 0)
    }
    .onAppear {
      if let value = target.value { text = CompactText.value(value, unit: settings.unit) }
      focused = true
    }
  }

  private func commit() {
    guard let typed, settings.takes(typed) else { return }
    save(typed)
    dismiss()
  }
}

/// The mode an agent's new sessions start in: its own, or one of its modes, Full access in red.
private struct StartModeSheet: View {
  let host: HostModel
  let agent: AgentStatus
  let choices: [ConfigOption.Choice]
  let stored: String?
  let choose: (String?) -> Void
  @Environment(\.dismiss) private var dismiss

  private static let fullAccess: Set<String> = ["bypassPermissions", "agent-full-access", "danger-full-access"]

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      SheetHeader(
        title: Text("Mode for new sessions"),
        note: Text("\(agent.harnessName ?? agent.name) on \(host.displayName)"))
      ScrollView {
        VStack(spacing: 2) {
          row(
            value: nil, title: Text("Follow \(agent.harnessName ?? agent.name)"),
            note: Text("Starts where its own settings say"), full: false
          ) {
            AgentMark(agent.id, size: 20).grayscale(1).opacity(0.75)
          }
          ForEach(choices, id: \.value) { choice in
            let full = Self.fullAccess.contains(choice.value)
            row(
              value: choice.value, title: Text(verbatim: choice.name),
              note: choice.description.map { Text(verbatim: $0) }, full: full
            ) {
              Image(icon: Self.icon(choice.value))
                .foregroundStyle(
                  full ? Palette.dangerStrong : choice.value.contains("auto") ? Palette.violet : Palette.iconInk)
            }
          }
        }
        .padding(.horizontal, 8)
        Text("Sessions an agent starts never go wider than Auto.")
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 20)
          .padding(.top, 10)
      }
    }
  }

  private func row<Mark: View>(
    value: String?, title: Text, note: Text?, full: Bool, @ViewBuilder mark: () -> Mark
  ) -> some View {
    let on = value == stored
    return Button {
      choose(value)
      dismiss()
    } label: {
      HStack(spacing: 12) {
        mark().font(.system(size: 20)).frame(width: 24)
        VStack(alignment: .leading, spacing: 1) {
          title.font(Typography.scaled(16, .medium, relativeTo: .callout))
            .foregroundStyle(full ? Palette.dangerStrong : Palette.ink)
          if let note { note.font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(2) }
        }
        Spacer(minLength: 8)
        if on { Image(icon: .check).font(Typography.icon(18, .semibold)).foregroundStyle(Palette.control) }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 9)
      .background(on ? Palette.hover : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  private static func icon(_ value: String) -> ImageResource {
    if fullAccess.contains(value) { return .lock }
    let lower = value.lowercased()
    if lower.contains("plan") || lower.contains("read") { return .plan }
    if lower.contains("accept") || lower.contains("edit") { return .fileEdit }
    if lower.contains("auto") { return .auto }
    return .shield
  }
}

/// 账号邮箱行：点击整行复制到剪贴板，并切换行尾对勾图标与触觉反馈。
private struct CopyableEmailRow: View {
  let email: String
  let onCopied: () -> Void
  @State private var copied = false
  @State private var copyTick = 0
  @State private var resetTask: Task<Void, Never>?

  var body: some View {
    Button(action: copy) {
      LabeledContent {
        HStack(spacing: 6) {
          Text(verbatim: email)
            .lineLimit(1)
            .truncationMode(.middle)
          Image(icon: copied ? .check : .copy)
            .font(Typography.icon(14))
            .foregroundStyle(copied ? Palette.ok : Palette.faint)
        }
      } label: {
        Text("Email").foregroundStyle(Palette.ink)
      }
      .contentShape(Rectangle())
    }
    .foregroundStyle(Palette.ink)
    .sensoryFeedback(.success, trigger: copyTick)
    .accessibilityHint(Text("Copy"))
    .onDisappear {
      resetTask?.cancel()
      resetTask = nil
    }
  }

  private func copy() {
    UIPasteboard.general.string = email
    copyTick += 1
    withAnimation(.snappy(duration: 0.2)) { copied = true }
    resetTask?.cancel()
    resetTask = Task {
      try? await Task.sleep(for: .seconds(1.5))
      guard !Task.isCancelled else { return }
      withAnimation(.snappy(duration: 0.2)) { copied = false }
    }
    onCopied()
  }
}
