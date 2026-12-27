import KettuKit
import SwiftUI

// A computer's harnesses: the programs its agents run on, and one harness's version, program,
// updates and agents.

extension AgentStatus {
  /// The harness it runs on; an older host names none, so it is read from the id.
  var harnessKey: String { harnessId ?? AgentMark.harness(id) }

  /// Its program is on the computer, one too old to run included.
  var hasProgram: Bool {
    !["not-installed", "node-missing", "node-outdated"].contains(state) || cli?.installed != nil
  }

  /// Kettu's adapter waits to be installed, or the SDK while the user's own CLI is missing too.
  var awaitsPackage: Bool {
    guard let package, !package.installed, state == "available" else { return false }
    return !(package.isSdk == true && cli?.installed != nil)
  }

  /// Settings › Harnesses lists it under Installed.
  var isInstalledHarness: Bool { hasProgram && !awaitsPackage && uninstalled != true }

  /// Kettu installs its package, which the host runs as the agent's state instead of a task.
  var installsPackage: Bool { task == nil && state == "installing" }

  /// An install or update runs on the computer, as a task or as Kettu's package install.
  var isInstalling: Bool { task?.state == "running" || state == "installing" }

  /// Reinstall and Uninstall wait while it installs, updates or starts.
  var isSettling: Bool { isInstalling || state == "starting" }

  /// A package install that failed leaves the agent `failed` with its package still missing.
  var packageInstallFailed: Bool { task == nil && state == "failed" && package?.installed == false }

  /// The maker whose documented ways Install shows, as the desktop names them.
  var vendor: String? {
    switch harnessKey {
    case "claude-code": "Anthropic"
    case "codex": "OpenAI"
    case "opencode": "SST"
    case "gemini": "Google"
    case "pi": "Earendil"
    case "omp": "Oh My Pi"
    case "hermes": "Nous Research"
    case "muse": "Meta"
    case "codewhale": "Codewhale"
    case "deepseek": "DeepSeek"
    default: nil
    }
  }

  /// "Your own · Homebrew", or "Installed by Kettu" for Kettu's own install that a start runs.
  func harnessSource(on host: HostModel) -> String? {
    if binaryOverride == nil, cli?.installed == nil, release != nil { return String(localized: "Installed by Tutti") }
    return programSource(on: host)
  }

  /// "Your own · Homebrew", picked on the computer, or Kettu's own copy of the CLI.
  func programSource(on host: HostModel) -> String? {
    if binaryOverride != nil { return String(localized: "Picked for \(host.displayName)") }
    if let method = cli?.method { return String(localized: "Your own · \(HarnessText.method(method))") }
    if cli?.installed != nil { return String(localized: "Your own") }
    if package?.isCli == true && package?.installed == true { return String(localized: "Installed by Tutti") }
    return nil
  }
}

extension HostModel {
  /// Every harness Kettu knows on the computer, each through its default agent.
  var harnessStatuses: [AgentStatus] { agents.filter { $0.isDefault == true } }

  /// The agents that run on a harness, its default one included.
  func harnessAgents(_ harnessId: String) -> [AgentStatus] {
    agents.filter { $0.harnessKey == harnessId && $0.registered != false }
  }
}

/// The words the harness pages share with the agent page.
enum HarnessText {
  /// An install route as the desktop names it.
  static func method(_ id: String) -> String {
    switch id {
    case "script", "native": String(localized: "Official install script")
    case "archive": String(localized: "Download")
    case "brew": "Homebrew"
    case "npm": "npm"
    case "winget": "WinGet"
    default: id
    }
  }

  /// Asks before an update, with the command it runs on the computer when the update has one.
  static func updateConfirmation(
    _ agent: AgentStatus, version: String, command: String?, host: HostModel, run: @escaping () -> Void
  ) -> Confirmation {
    let message =
      command.map { String(localized: "\(host.displayName) runs:\n\($0)") }
      ?? String(localized: "\(host.displayName) installs \(version) beside the running version.")
    return Confirmation(
      title: String(localized: "Update \(agent.harnessName ?? agent.name) to \(version)?"), message: message,
      action: String(localized: "Update"), destructive: false, run: run)
  }
}

extension View {
  /// A small capsule button at a row's end, as Install and Update are drawn.
  func rowCapsule() -> some View {
    buttonStyle(.secondary(.small))
  }
}

/// Stopping what a command runs on the computer: red on the danger tint, as the sub-agent bar's
/// Stop.
struct DangerCapsuleButton: View {
  let title: LocalizedStringKey
  let action: () -> Void

  var body: some View {
    Button(title, action: action)
      .buttonStyle(.danger(.small))
      .fixedSize()
  }
}

// MARK: Harnesses

/// The programs a computer's agents run on: the installed ones with who uses them and Update where
/// one is out, then those Kettu can install.
struct HarnessesPage: View {
  let host: HostModel
  @Environment(AppModel.self) private var app
  @State private var installing: AgentStatus?
  @State private var confirm: Confirmation?
  @State private var failure: String?
  @State private var environment: EnvironmentInfo?
  @State private var refreshing = false
  @State private var all = false

  private static let short = 4

  var body: some View {
    let harnesses = host.harnessStatuses
    let installed = harnesses.filter(\.isInstalledHarness)
      .sorted { ($0.availableUpdate == nil ? 1 : 0) < ($1.availableUpdate == nil ? 1 : 0) }
    let missing = harnesses.filter { !$0.isInstalledHarness }
      .sorted { ($0.isInstalling ? 0 : 1) < ($1.isInstalling ? 0 : 1) }
    let shown = all || missing.count <= Self.short + 1 ? missing : Array(missing.prefix(Self.short))
    Form {
      Section { SetLeadText(text: Text("The programs your agents run on.")) }
      if harnesses.isEmpty {
        Section { LoadingRow(host: host) }
      }
      if !installed.isEmpty {
        Section {
          ForEach(installed) { row($0) }
        } header: {
          SetHead(Text("Installed"), count: installed.count)
        } footer: {
          FormFootnoteMark { found }
        }
      }
      if !missing.isEmpty {
        Section {
          ForEach(shown) { harness in
            SetLink(.manage(host.id, .harness(harness.id)), chevron: !HarnessRow.offersInstall(harness)) {
              HarnessRow.row(host: host, agent: harness) { installing = harness }
            }
          }
          if shown.count < missing.count {
            Button {
              withAnimation(.snappy) { all = true }
            } label: {
              SetRow(Text("\(missing.count - shown.count) more"), lead: .icon(.more)) {}
            }
          }
        } header: {
          Text("Not installed")
        }
      }
    }
    .formPage(Text("Harnesses"), computer: host)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button(action: refresh) {
          if refreshing { ProgressView().controlSize(.small) } else { Image(icon: .refresh) }
        }
        .disabled(refreshing || !host.state.isConnected)
        .accessibilityLabel("Look again")
      }
    }
    .refreshable { await look() }
    .confirmation($confirm)
    .installAlert($installing, host: host) { agent in
      Task {
        do { try await HarnessRow.install(agent, on: host) } catch { failure = error.localizedDescription }
      }
    }
    .failureAlert($failure)
    .task(id: host.state.isConnected) { await readEnvironment() }
    .task { await followEnvironment() }
  }

  // MARK: Installed

  private func row(_ harness: AgentStatus) -> some View {
    let update = harness.availableUpdate
    let state = state(harness)
    return SetLink(.manage(host.id, .harness(harness.id)), chevron: harness.isInstalling || update == nil) {
      SetRow(
        Text(verbatim: harness.harnessName ?? harness.name), note: state?.text ?? facts(harness),
        lead: .agent(harness.id), noteTone: state?.failed == true ? Palette.danger : nil
      ) {
        if harness.isInstalling {
          RowSpinner()
        } else if let update {
          Button("Update") { ask(harness, update) }
            .buttonStyle(.primary(.small))
            .disabled(!host.state.isConnected)
            .accessibilityLabel(Text("Update \(harness.harnessName ?? harness.name) to \(update.version)"))
        }
      }
    }
  }

  /// "0.168 · used by Codex", or how it got there while no agent uses it.
  private func facts(_ harness: AgentStatus) -> Text? {
    let used = host.harnessAgents(harness.harnessKey).filter { !$0.isOff }
    let tail =
      used.isEmpty
      ? harness.harnessSource(on: host).map { Text(verbatim: $0) }
      : Text("used by \(used.map(\.name).joined(separator: ", "))")
    guard let version = harness.programVersion else { return tail }
    return tail.map { Text("\(version) · \($0)") } ?? Text(verbatim: version)
  }

  private func state(_ harness: AgentStatus) -> (text: Text, failed: Bool)? {
    if let task = harness.task {
      let update = task.kind == "update"
      if task.state == "failed" { return (update ? Text("Update failed") : Text("Install failed"), true) }
      return (update ? Text("Updating…") : Text("Installing…"), false)
    }
    if harness.installsPackage {
      return (harness.progress?.last.map { Text(verbatim: $0) } ?? Text("Installing…"), false)
    }
    if harness.state == "failed", let detail = harness.detail { return (Text(verbatim: detail), true) }
    return nil
  }

  private func ask(_ harness: AgentStatus, _ update: (version: String, command: String?)) {
    confirm = HarnessText.updateConfirmation(harness, version: update.version, command: update.command, host: host) {
      HarnessUpdates.of(host).request([harness.id])
    }
  }

  // MARK: Where they were found

  /// "Found through zsh, read 3 min ago." and what to do after installing one by hand.
  private var found: Text {
    let how: Text
    switch environment?.source {
    case "login-shell":
      let name = environment?.shell.map { ($0 as NSString).lastPathComponent } ?? String(localized: "your shell")
      if let at = environment?.resolvedAt {
        let ago = Date(timeIntervalSince1970: host.clock.local(at) / 1000).formatted(.relative(presentation: .named))
        how = Text("Found through \(name), read \(ago).")
      } else {
        how = Text("Found through \(name).")
      }
    default: how = Text("Found on \(host.displayName).")
    }
    let next = Text("After installing one yourself, look again.")
    if let warning = environment?.warning { return Text("\(warning) \(next)") }
    return Text("\(how) \(next)")
  }

  private func refresh() {
    Task { await look() }
  }

  /// Reads the shell's environment again, which finds what was installed by hand, then asks for
  /// newer versions.
  private func look() async {
    refreshing = true
    defer { refreshing = false }
    do {
      _ = try await host.client.reloadEnvironment()
      await readEnvironment()
      _ = try await host.client.checkAgentUpdates()
    } catch is CancellationError {
      return
    } catch {
      failure = error.localizedDescription
    }
  }

  private func readEnvironment() async {
    guard host.state.isConnected else { return }
    environment = try? await host.client.agentEnvironment()
  }

  /// The host says when it reads the environment again, such as after another device asked.
  private func followEnvironment() async {
    for await update in host.updates() {
      guard case .event(let json) = update, json["type"]?.stringValue == "environment.changed",
        let info = try? (json["info"] ?? .null).decode(as: EnvironmentInfo.self)
      else { continue }
      environment = info
    }
  }
}

/// A harness the computer does not have: its mark and name, how its install is going, and
/// Install when the computer has a way to install it.
enum HarnessRow {
  static func row(host: HostModel, agent: AgentStatus, install: @escaping () -> Void) -> SetRow<AnyView> {
    let failed = agent.task?.state == "failed"
    return SetRow(
      Text(verbatim: agent.harnessName ?? agent.name), note: line(agent, host: host).map { Text(verbatim: $0) },
      lead: .agent(agent.id), noteTone: failed ? Palette.danger : nil
    ) {
      AnyView(
        Group {
          if agent.isInstalling {
            RowSpinner()
          } else if offersInstall(agent) {
            Button("Install", action: install).buttonStyle(.secondary(.small)).disabled(!host.state.isConnected)
              .accessibilityLabel(Text("Install \(agent.harnessName ?? agent.name)"))
          }
        })
    }
  }

  /// Whether its row ends in Install, in place of the chevron.
  static func offersInstall(_ agent: AgentStatus) -> Bool {
    !agent.isInstalling && agent.task == nil && canInstall(agent)
  }

  /// How its install is going, or what it needs first when it can't be installed from here.
  private static func line(_ agent: AgentStatus, host: HostModel) -> String? {
    if let task = agent.task {
      return task.state == "failed"
        ? task.error ?? String(localized: "Install failed") : String(localized: "Installing on \(host.displayName)…")
    }
    if agent.installsPackage { return agent.progress?.last ?? String(localized: "Installing…") }
    if AgentGuide.installKind(agent) == .package, agent.package?.isSdk == true {
      return String(localized: "Installs on first use")
    }
    return canInstall(agent) || agent.uninstalled == true ? nil : agent.detail
  }

  /// The way the computer would install it now: the first one whose tool it found.
  static func method(_ agent: AgentStatus) -> AgentStatus.InstallMethod? {
    agent.installMethods?.first { $0.available }
  }

  /// Install can do something from here: run a documented way, bring back an uninstalled
  /// harness, or put Kettu's adapter in place.
  static func canInstall(_ agent: AgentStatus) -> Bool {
    method(agent) != nil || agent.uninstalled == true
      || (AgentGuide.installKind(agent) == .package && agent.package?.isSdk != true)
  }

  /// Takes back an uninstalled harness, installs what it misses, by `method` or the first way
  /// the computer has, and gives a harness installed from here its default agent, as the desktop
  /// does. A harness whose program is still on the computer comes back without installing.
  static func install(_ agent: AgentStatus, method: String? = nil, on host: HostModel) async throws {
    var status = agent
    if agent.uninstalled == true {
      try await host.admin.update(HostSettingsPatch().reinstall(agent.harnessKey))
      status = try await host.client.checkAgents(agent.id).first { $0.id == agent.id } ?? agent
      if status.uninstalled == true || status.isInstalling { return }
    }
    let kind = AgentGuide.installKind(status) ?? (status.packageInstallFailed ? .package : nil)
    if let kind, kind != .setup {
      try await host.client.installAgent(status.id, method: method ?? Self.method(status)?.id)
      status = try await host.client.checkAgents(status.id).first { $0.id == status.id } ?? status
    }
    if status.registered == false && status.hasProgram && status.task == nil {
      try await host.admin.update(HostSettingsPatch().addAgents([status.harnessKey]))
    }
  }

  /// Asks before installing, with the exact command the computer runs.
  static func confirmation(_ agent: AgentStatus, host: HostModel, run: @escaping () -> Void) -> Confirmation {
    Confirmation(
      title: String(localized: "Install \(agent.harnessName ?? agent.name)?"), message: message(agent, host: host),
      action: String(localized: "Install"), destructive: false, run: run)
  }

  fileprivate static func message(_ agent: AgentStatus, host: HostModel) -> String {
    if let command = method(agent)?.command { return String(localized: "\(host.displayName) runs:\n\(command)") }
    if agent.uninstalled != true, AgentGuide.installKind(agent) == .package, let name = agent.package?.name {
      return String(localized: "Tutti installs \(name) into its own data folder and runs it on your Node.js.")
    }
    return String(localized: "\(host.displayName) sets it up again.")
  }
}

extension View {
  /// Asks before installing a harness, with the exact command the computer runs.
  fileprivate func installAlert(_ agent: Binding<AgentStatus?>, host: HostModel, run: @escaping (AgentStatus) -> Void)
    -> some View
  {
    alert(
      "Install \(agent.wrappedValue?.harnessName ?? agent.wrappedValue?.name ?? "")?",
      isPresented: Binding(get: { agent.wrappedValue != nil }, set: { if !$0 { agent.wrappedValue = nil } }),
      presenting: agent.wrappedValue
    ) { agent in
      Button("Install") { run(agent) }
      Button("Cancel", role: .cancel) {}
    } message: { agent in
      Text(verbatim: HarnessRow.message(agent, host: host))
    }
  }
}

/// A harness whose program is not on the computer yet: Install, which runs the first way the computer
/// can, then each of the vendor's ways with its command to copy.
struct HarnessInstallSection: View {
  let host: HostModel
  let agent: AgentStatus
  let busy: Bool
  let install: () -> Void

  var body: some View {
    let methods = agent.installMethods ?? []
    Section {
      if agent.task != nil || agent.installsPackage {
        SetPush {
          HarnessLogPage(host: host, harnessId: agent.id)
        } label: {
          if agent.task?.state == "failed" {
            SetLabel(title: Text("Install failed"), lead: .icon(.xCircle), danger: true)
          } else {
            SetRow(Text("Installing on \(host.displayName)…")) { RowSpinner() }
          }
        }
      } else if HarnessRow.canInstall(agent) {
        SetAction(chevron: false, action: install) {
          SetRow(Text("Install on \(host.displayName)"), note: way(methods), lead: .icon(.download), noteLines: nil) {}
        }
        .disabled(busy || agent.isInstalling)
      } else if let detail = agent.detail {
        // What it needs first, such as Node.js, in the host's words.
        SetRow(Text(verbatim: detail), lead: .icon(.alertCircle)) {}
      }
      ForEach(methods, id: \.id) { method in
        SetRow(
          Text(HarnessText.method(method.id)), note: Text(verbatim: method.command), lead: .icon(.command),
          noteLines: nil
        ) {
          Button {
            UIPasteboard.general.string = method.command
          } label: {
            Image(icon: .copy).font(Typography.icon(18)).foregroundStyle(Palette.iconInk).frame(width: 36, height: 36)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Copy command")
        }
      }
      if let url = agent.installUrl.flatMap(URL.init(string:)) {
        OutLink(title: Text("Installation guide"), icon: .book, url: url)
      }
    } header: {
      Text("Install")
    } footer: {
      if !methods.isEmpty {
        FormFootnoteMark { Text("Ran one yourself in a terminal? Go back and look again.") }
      }
    }
  }

  private func way(_ methods: [AgentStatus.InstallMethod]) -> Text? {
    if let method = HarnessRow.method(agent) { return Text(verbatim: HarnessText.method(method.id)) }
    guard AgentGuide.installKind(agent) == .package, let name = agent.package?.name else { return nil }
    return Text("Tutti keeps \(name) in its own data folder and runs it on your Node.js.")
  }
}

// MARK: One harness

/// One harness: which version runs and the newer one, the program and how it got there, whether it
/// updates by itself, the agents on it, then uninstalling it.
struct HarnessPage: View {
  let host: HostModel
  /// Its default agent's id, which the host's harness requests take.
  let harnessId: String
  @State private var confirm: Confirmation?
  @State private var failure: String?
  @State private var failureTitle: LocalizedStringKey = "Couldn't change it"
  @State private var busy = false
  @State private var uninstalling = false

  private var harness: AgentStatus? { host.agents.first { $0.id == harnessId } }

  var body: some View {
    Group {
      if let harness {
        page(harness)
      } else {
        ContentUnavailableView("This harness is gone", image: .help)
      }
    }
    .heroPage(Text(verbatim: harness.map { $0.harnessName ?? $0.name } ?? "")) {
      if let harness { AgentMark(harness.id, size: 21) }
    }
    .confirmation($confirm)
    .failureAlert($failure, title: failureTitle)
    .drawer(isPresented: $uninstalling) {
      if let harness {
        HarnessUninstallDrawer(host: host, harness: harness) { result in
          guard let error = result.error else { return }
          failureTitle = "Couldn't uninstall the program"
          failure = [result.command, error].compactMap { $0 }.joined(separator: "\n")
        }
      }
    }
  }

  private func page(_ harness: AgentStatus) -> some View {
    let name = harness.harnessName ?? harness.name
    let used = host.harnessAgents(harness.harnessKey)
    return Form {
      Section {
        SetHero(title: Text(verbatim: name), line: line(harness)) {
          AgentMark(harness.id, size: 30)
        } end: {
          if harness.isInstalling {
            RowSpinner()
          } else if let update = harness.availableUpdate {
            Button("Update") { askUpdate(harness, update) }
              .buttonStyle(.primary(.small))
              .disabled(busy || !host.state.isConnected)
          }
        }
      }
      if harness.state == "failed" { failed(harness) }
      if harness.uninstalled == true || AgentGuide.installKind(harness) != nil || harness.installsPackage {
        HarnessInstallSection(host: host, agent: harness, busy: busy || !host.state.isConnected) {
          askInstall(harness)
        }
      }
      if harness.isInstalledHarness {
        program(harness)
        updates(harness)
      }
      if !used.isEmpty {
        Section {
          ForEach(used) { agent in
            SetLink(.manage(host.id, .agent(agent.id))) {
              SetRow(
                Text(verbatim: agent.name), note: account(agent),
                lead: .view(AgentMark(agent.id, size: 21).agentDot(host.agentColor(agent), size: 8)),
                value: agent.isOff ? Text("Off") : nil)
            }
          }
        } header: {
          Text("Used by")
        }
      }
      if harness.isInstalledHarness {
        Section {
          if harness.package?.installed == true {
            SetAction(chevron: false) {
              run { try await host.client.reinstallHarness(harness.id) }
            } row: {
              SetRow(
                Text("Install it again"), note: Text("Deletes Tutti's copy first"), lead: .icon(.refresh)
              ) {}
            }
          }
          SetDanger(title: Text("Uninstall \(name)…")) { uninstalling = true }
        } footer: {
          FormFootnoteMark { Text("Your own sign-ins and config folders stay.") }
        }
        .disabled(busy || harness.isSettling || !host.state.isConnected)
      }
    }
  }

  /// "0.168 · 0.170 is out".
  private func line(_ harness: AgentStatus) -> Text? {
    guard harness.isInstalledHarness else { return Text("Not on \(host.displayName) yet") }
    let version = harness.programVersion ?? harness.release?.version
    if let update = harness.availableUpdate {
      return version.map { Text("\($0) · \(update.version) is out") } ?? Text("\(update.version) is out")
    }
    guard let version else { return nil }
    return harness.updateCheckedAt == nil ? Text(verbatim: version) : Text("\(version) · up to date")
  }

  /// Who an agent is signed in as, and on what plan.
  private func account(_ agent: AgentStatus) -> Text? {
    let parts = [agent.account?.email, agent.account?.plan].compactMap { $0 }.filter { !$0.isEmpty }
    return parts.isEmpty ? nil : Text(verbatim: parts.joined(separator: " · "))
  }

  private func failed(_ harness: AgentStatus) -> some View {
    Section {
      Banner(tone: .bad, icon: .alertCircle) {
        HStack {
          Text(verbatim: harness.detail ?? String(localized: "It stopped and did not come back."))
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
          Button("Try again") {
            // A package that failed to install is installed again; a retry only clears the failure.
            run {
              if harness.packageInstallFailed {
                try await HarnessRow.install(harness, on: host)
              } else {
                try await host.client.retryAgent(harness.id)
              }
            }
          }
          .buttonStyle(.secondary(.small))
          .disabled(busy || !host.state.isConnected)
        }
      }
      .formBareRow()
    }
  }

  // MARK: Program

  /// The program that runs, how it got there, and what Kettu keeps for it.
  private func program(_ harness: AgentStatus) -> some View {
    let path = harness.binaryOverride ?? harness.cli?.installed?.path
    let command = harness.cli?.command ?? harness.binaryCommand
    return Section {
      if let command {
        let row = SetRow(
          path == nil ? Text("Runs its own") : Text("Runs your own"),
          note: path.map {
            Text(verbatim: NewSessionView.shortPath($0)).font(Typography.mono(12.5, relativeTo: .footnote))
          }
            ?? Text("No \(command) on PATH")
        ) {}
        if harness.binaryCommand != nil {
          SetPush {
            HostPathPage(
              host: host, title: String(localized: "Program"), kind: .program, initial: path ?? "",
              note: String(localized: "Type a path on \(host.displayName); folders complete from it as you type."),
              reset: harness.binaryOverride == nil
                ? nil
                : HostPathPage.ResetAction(
                  label: String(localized: "Use the one on PATH"),
                  run: { try await host.admin.update(HostSettingsPatch().foundProgram(harness.harnessKey)) })
            ) { chosen in
              try await host.admin.setAgentBinary(harnessId: harness.harnessKey, path: chosen)
            }
          } label: {
            row
          }
          .disabled(host.admin.settings == nil)
        } else {
          row
        }
      }
      if let how = how(harness) { SetRow(Text("Installed with"), value: Text(verbatim: how)) }
      if let package = harness.package, let name = package.name, package.installed {
        SetRow(
          package.isSdk == true ? Text("Tutti drives it with") : Text("Tutti's adapter"), note: Text(verbatim: name),
          value: package.version.map { Text(verbatim: $0) })
      }
    } header: {
      Text("Program")
    }
  }

  private func how(_ harness: AgentStatus) -> String? {
    if harness.binaryOverride != nil { return String(localized: "Picked by you") }
    if let method = harness.cli?.method { return HarnessText.method(method) }
    if harness.cli?.installed == nil, harness.release != nil || harness.package?.isCli == true {
      return String(localized: "Tutti")
    }
    return nil
  }

  // MARK: Updates

  @ViewBuilder private func updates(_ harness: AgentStatus) -> some View {
    let update = harness.task?.kind == "update"
    if harness.automatic != nil || update {
      Section {
        if let automatic = harness.automatic {
          SetSwitch(
            Text("Automatic updates"), note: Text("Running sessions keep going; the next start uses the new one"),
            on: Binding(
              get: { automatic.on },
              set: { on in
                run { try await host.admin.update(HostSettingsPatch().autoUpdate(harness.harnessKey, on)) }
              })
          )
          .disabled(host.admin.settings == nil || busy || !host.state.isConnected)
          if let move = automatic.moved {
            SetRow(move.withdrawn ? Text("Went back") : Text("Last update"), note: moved(move))
          }
        }
        if update {
          SetPush {
            HarnessLogPage(host: host, harnessId: harness.id)
          } label: {
            if harness.task?.state == "failed" {
              SetLabel(title: Text("Update failed"), danger: true)
            } else {
              SetRow(Text("Updating…")) { RowSpinner() }
            }
          }
        }
      } footer: {
        if let automatic = harness.automatic, automatic.back {
          FormFootnoteMark {
            automatic.backReason.map { Text("The version on offer is an older one: \($0)") }
              ?? Text("The version on offer is an older one.")
          }
        } else if harness.automatic?.noChecksum == true {
          FormFootnoteMark {
            Text("This version has no checksum for this system, so it only installs when you tap Update.")
          }
        }
      }
    }
  }

  /// "0.168.0 to 0.169.0, 2 days ago".
  private func moved(_ move: AgentStatus.Automatic.Move) -> Text {
    let ago = Date(timeIntervalSince1970: host.clock.local(move.at) / 1000).formatted(.relative(presentation: .named))
    return Text("\(move.from) to \(move.to), \(ago)")
  }

  private func askUpdate(_ harness: AgentStatus, _ update: (version: String, command: String?)) {
    confirm = HarnessText.updateConfirmation(harness, version: update.version, command: update.command, host: host) {
      run {
        if harness.cli?.update != nil {
          try await host.client.updateProgram(harness.id)
        } else {
          try await host.client.updateAgent(harness.id)
        }
      }
    }
  }

  // MARK: Changes

  private func askInstall(_ harness: AgentStatus) {
    confirm = HarnessRow.confirmation(harness, host: host) {
      run { try await HarnessRow.install(harness, on: host) }
    }
  }

  private func run(_ action: @escaping () async throws -> Void) {
    busy = true
    Task {
      defer { busy = false }
      do {
        try await action()
      } catch {
        // A failed install or update shows with its log; only a refusal before it ran needs an alert.
        guard harness?.task?.state != "failed" else { return }
        failureTitle = "Couldn't change it"
        failure = error.localizedDescription
      }
    }
  }
}

/// Asks before uninstalling a harness: what goes and what stays, and the program's own uninstall when
/// its install route has one.
private struct HarnessUninstallDrawer: View {
  let host: HostModel
  let harness: AgentStatus
  /// What the program's uninstall ran and why it failed, once Kettu's part is done.
  let done: (HarnessUninstall) -> Void
  @Environment(\.putAway) private var putAway
  @State private var removeProgram = false
  @State private var busy = false
  @State private var failure: String?

  private var name: String { harness.harnessName ?? harness.name }

  var body: some View {
    VStack(spacing: 0) {
      DrawerBar(title: Text("Uninstall \(name)?"))
      SetNote(
        Text(
          "Its agents leave \(host.displayName) and a turn still running stops. Sessions stay to read, and your own sign-ins and config folders are not touched."
        ))
      if let command = harness.uninstallCommand {
        SetFieldCard {
          SetSwitch(Text("Uninstall the program too"), note: Text(verbatim: command), on: $removeProgram)
        }
        .padding(.top, 16)
      }
      HStack(spacing: 10) {
        Button("Cancel", action: putAway).buttonStyle(.secondary(.large, fill: true))
        Button(action: uninstall) {
          if busy { ProgressView().controlSize(.small) } else { Text("Uninstall") }
        }
        .buttonStyle(.danger(.large, fill: true))
      }
      .disabled(busy)
      .padding(16)
      .padding(.top, 4)
    }
    .drawerHeight(.fit)
    .failureAlert($failure)
  }

  /// Kettu's part on the host, then the agents and the harness itself in the settings, as the
  /// desktop does it.
  private func uninstall() {
    busy = true
    Task {
      defer { busy = false }
      do {
        let result = try await host.client.uninstallHarness(harness.id, removeProgram: removeProgram)
        for agent in host.harnessAgents(harness.harnessKey) {
          try await host.client.removeAgent(agent.id, trash: false)
        }
        try await host.admin.update(HostSettingsPatch().uninstalled(harness.harnessKey))
        putAway()
        done(result)
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

/// A small spinner for a list row, which otherwise stays blank once the row comes back from reuse.
struct RowSpinner: View {
  var body: some View {
    ProgressView().controlSize(.small).id(UUID())
  }
}
