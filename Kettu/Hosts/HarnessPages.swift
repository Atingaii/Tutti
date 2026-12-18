import KettuKit
import SwiftUI

// A computer's harnesses, as the desktop's Settings › Harnesses: the installed ones with their
// version and agents, the ones Kettu can install, the environment Kettu found them in, and one
// harness's program, what Kettu installed for it, its agents, reinstalling and uninstalling.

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

  /// "Your own · Homebrew", or "Installed by Tutti" for Kettu's own install that a start runs.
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
    case "script": String(localized: "Official install script")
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

/// A newer version that is out, in the fox orange: a mark in a list, the same capsule as the
/// button on the harness's own page.
struct VersionCapsule: View {
  let version: String

  var body: some View {
    Pill(Text(verbatim: version), tone: .fox)
  }
}

// MARK: Harnesses

/// Every harness on the computer: the installed ones open their page, the others install; the
/// environment Kettu found them in last.
struct HarnessesPage: View {
  let host: HostModel
  @Environment(AppModel.self) private var app
  @State private var installing: AgentStatus?
  @State private var failure: String?
  @State private var environment: EnvironmentInfo?
  @State private var reloading = false
  @State private var checking = false

  var body: some View {
    let harnesses = host.harnessStatuses
    let installed = harnesses.filter(\.isInstalledHarness)
    let missing = harnesses.filter { !$0.isInstalledHarness }
      .sorted {
        ($0.harnessName ?? $0.name).localizedCaseInsensitiveCompare($1.harnessName ?? $1.name) == .orderedAscending
      }
    Form {
      Section {
        HStack(spacing: 10) {
          checkedLine.font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(2)
          Spacer(minLength: 4)
          Button(action: check) {
            Label("Check for updates", image: .refresh)
          }
          .buttonStyle(.secondary(.small))
          .fixedSize()
          .disabled(checking || !host.state.isConnected)
        }
        .padding(.horizontal, 16)
        .formBareRow()
      }
      if !installed.isEmpty {
        Section {
          LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(installed) { harness in
              Button {
                app.open(.manage(host.id, .harness(harness.id)))
              } label: {
                HarnessCard(host: host, harness: harness)
              }
              .buttonStyle(.plain)
            }
          }
          .formBareRow()
        } header: {
          CountedHeader(title: Text("Installed"), count: installed.count)
        }
      }
      if !missing.isEmpty {
        Section {
          ForEach(missing) { harness in
            if harness.task != nil || harness.installsPackage {
              NavigationLink {
                HarnessLogPage(host: host, harnessId: harness.id)
              } label: {
                HarnessRow(host: host, agent: harness) {}
              }
            } else {
              HarnessRow(host: host, agent: harness) { installing = harness }
            }
          }
        } header: {
          Text("Not installed")
        }
      }
      Section {
        HStack(spacing: 12) {
          Image(icon: .refresh).font(Typography.icon(19)).foregroundStyle(Palette.iconInk)
          Button("Reload environment", action: reload)
            .foregroundStyle(Palette.ink)
            .disabled(reloading || !host.state.isConnected)
          Spacer(minLength: 4)
          if reloading {
            RowSpinner()
          } else {
            environmentNote.font(Typography.scaled(13.5, relativeTo: .footnote)).foregroundStyle(Palette.ink2)
              .lineLimit(1)
          }
        }
      } footer: {
        FormFootnoteMark {
          VStack(alignment: .leading, spacing: 6) {
            if let warning = environment?.warning { Text(verbatim: warning) }
            Text("To use another program, install it on \(host.displayName), then reload the environment.")
          }
        }
      }
    }
    .formPage(Text("Harnesses"), computer: host, density: .compact)
    .installAlert($installing, host: host) { agent in
      Task {
        do { try await HarnessRow.install(agent, on: host) } catch { failure = error.localizedDescription }
      }
    }
    .failureAlert($failure)
    .task(id: host.state.isConnected) { await readEnvironment() }
    .task { await followEnvironment() }
  }

  /// "Checked 5 min ago · 2 updates".
  private var checkedLine: Text {
    let updates = host.harnessStatuses.count { HarnessOffer($0) != nil }
    let checked = host.harnessStatuses.compactMap(\.updateCheckedAt).max().map { at in
      Text(
        "Checked \(Date(timeIntervalSince1970: at / 1000).formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))"
      )
    }
    let count =
      updates > 0
      ? Text("\(updates) updates").fontWeight(.medium).foregroundStyle(Palette.primaryInk) : nil
    switch (checked, count) {
    case (let checked?, let count?): return Text("\(checked) · \(count)")
    case (let checked?, nil): return checked
    case (nil, let count?): return count
    case (nil, nil): return Text("Not checked yet")
    }
  }

  private func check() {
    checking = true
    Task {
      defer { checking = false }
      do { _ = try await host.client.checkAgentUpdates() } catch { failure = error.localizedDescription }
    }
  }

  /// "zsh · read 3 min ago", as the desktop's line under the list says where it came from.
  private var environmentNote: Text {
    guard let environment, environment.source != "pending" else { return Text("Reading…") }
    switch environment.source {
    case "login-shell":
      let name = environment.shell.map { ($0 as NSString).lastPathComponent }
      guard let at = environment.resolvedAt else { return name.map { Text(verbatim: $0) } ?? Text("Login shell") }
      let ago = Date(timeIntervalSince1970: at / 1000).formatted(
        .relative(presentation: .named, unitsStyle: .abbreviated))
      return Text("\(name ?? "") · read \(ago)")
    case "inherited": return Text("Inherited")
    default: return Text("Fallback PATH")
    }
  }

  private func readEnvironment() async {
    guard host.state.isConnected else { return }
    environment = try? await host.client.agentEnvironment()
  }

  /// The host says when it reads the environment again, such as after another device's Reload.
  private func followEnvironment() async {
    for await update in host.updates() {
      guard case .event(let json) = update, json["type"]?.stringValue == "environment.changed",
        let info = try? (json["info"] ?? .null).decode(as: EnvironmentInfo.self)
      else { continue }
      environment = info
    }
  }

  private func reload() {
    reloading = true
    Task {
      defer { reloading = false }
      do {
        _ = try await host.client.reloadEnvironment()
        await readEnvironment()
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

/// An installed harness as a card: its mark and version, its name, the update that is out, how it
/// got there and how many agents use it.
private struct HarnessCard: View {
  let host: HostModel
  let harness: AgentStatus

  var body: some View {
    let used = host.harnessAgents(harness.harnessKey).count
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        AgentMark(harness.id, size: 24)
        Spacer()
        if harness.isInstalling {
          RowSpinner()
        } else if let version = harness.programVersion {
          Text(verbatim: version).font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3)
            .monospacedDigit()
        }
      }
      .frame(height: 26)
      Text(verbatim: harness.harnessName ?? harness.name)
        .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
        .padding(.top, 8)
      if let update = harness.availableUpdate, !harness.isInstalling {
        Text("Update to \(update.version)").font(Typography.scaled(12.5, .medium, relativeTo: .caption))
          .foregroundStyle(Palette.primaryInk)
          .padding(.top, 1)
      } else {
        state.font(Typography.scaled(12.5, relativeTo: .caption)).lineLimit(1).padding(.top, 1)
      }
      Spacer(minLength: 7)
      Group {
        Text(verbatim: harness.harnessSource(on: host) ?? "")
        used > 0 ? Text("\(used) agents") : Text("No agents")
      }
      .font(Typography.scaled(12.5, relativeTo: .caption))
      .foregroundStyle(Palette.ink3)
      .lineLimit(1)
    }
    .padding(.horizontal, 13)
    .padding(.vertical, 12)
    .frame(maxWidth: .infinity, minHeight: 124, alignment: .topLeading)
    .raised(.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .contentShape(Rectangle())
  }

  @ViewBuilder private var state: some View {
    if let task = harness.task {
      let update = task.kind == "update"
      if task.state == "failed" {
        (update ? Text("Update failed") : Text("Install failed")).foregroundStyle(Palette.dangerStrong)
      } else {
        (update ? Text("Updating…") : Text("Installing…")).foregroundStyle(.secondary)
      }
    } else if harness.installsPackage {
      Group {
        if let line = harness.progress?.last { Text(verbatim: line) } else { Text("Installing…") }
      }
      .foregroundStyle(.secondary)
    } else if harness.state == "failed", let detail = harness.detail {
      Text(verbatim: detail).foregroundStyle(Palette.dangerStrong)
    }
  }
}

/// A harness the computer does not have: its mark and name, how its install is going, and
/// Install when the computer has a way to install it.
struct HarnessRow: View {
  let host: HostModel
  let agent: AgentStatus
  let install: () -> Void

  var body: some View {
    HStack(spacing: 12) {
      AgentMark(agent.id, size: 20).frame(width: 22)
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: agent.harnessName ?? agent.name)
        Text(verbatim: line).font(Typography.facts)
          .foregroundStyle(agent.task?.state == "failed" ? Palette.dangerStrong : Palette.ink3)
      }
      Spacer(minLength: 8)
      if agent.isInstalling {
        RowSpinner()
      } else if agent.task == nil && Self.canInstall(agent) {
        Button("Install", action: install).rowCapsule()
      }
    }
  }

  private var line: String {
    if let task = agent.task {
      return task.state == "failed"
        ? task.error ?? String(localized: "Install failed") : String(localized: "Installing on \(host.displayName)…")
    }
    if agent.installsPackage { return agent.progress?.last ?? String(localized: "Installing…") }
    if AgentGuide.installKind(agent) == .package {
      return agent.package?.isSdk == true
        ? String(localized: "Installs on first use")
        : String(localized: "Not installed yet. Install puts its adapter in Tutti’s data folder.")
    }
    if Self.method(agent) != nil {
      return agent.vendor.map { String(localized: "Install shows the ways \($0) documents.") }
        ?? String(localized: "Install shows the ways its maker documents.")
    }
    // 已卸载项统一按普通“未安装”展示，避免旧版主机下发“已卸载”文案。
    if agent.uninstalled == true { return String(localized: "Not on \(host.displayName) yet") }
    return agent.detail ?? String(localized: "Not on \(host.displayName) yet")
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
      return String(localized: "Kettu installs \(name) into its own data folder and runs it on your Node.js.")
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

/// A harness whose program is not on the computer yet: each of the vendor's ways to install it
/// with the command to copy, and Install, which runs the first one the computer can on it.
struct HarnessInstallSection: View {
  let host: HostModel
  let agent: AgentStatus
  let busy: Bool
  let install: () -> Void

  var body: some View {
    let methods = agent.installMethods ?? []
    Section {
      if agent.task != nil || agent.installsPackage {
        NavigationLink {
          HarnessLogPage(host: host, harnessId: agent.id)
        } label: {
          HStack(spacing: 10) {
            if agent.task?.state == "failed" {
              Image(icon: .xCircle).foregroundStyle(Palette.dangerStrong)
              Text("Install failed").foregroundStyle(Palette.dangerStrong)
            } else {
              RowSpinner()
              Text("Installing on \(host.displayName)…")
            }
          }
        }
      }
      ForEach(methods, id: \.id) { method in
        VStack(alignment: .leading, spacing: 6) {
          HStack(spacing: 6) {
            Text(HarnessText.method(method.id)).font(.subheadline.weight(.medium))
            // The vendor's first way, as the desktop marks it.
            if method.id == methods.first?.id && method.available {
              Text("Recommended").font(.caption.weight(.medium)).foregroundStyle(Palette.ok)
            } else if !method.available {
              Text("not found").font(.caption).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
            Button {
              UIPasteboard.general.string = method.command
            } label: {
              Label("Copy command", image: .copy).labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
          }
          Text(verbatim: method.command)
            .font(Typography.mono(13, relativeTo: .footnote))
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
        }
        .padding(.vertical, 2)
      }
      if methods.isEmpty, AgentGuide.installKind(agent) == .package, let name = agent.package?.name {
        Text("Kettu installs \(name) into its own data folder and runs it on your Node.js.")
          .font(Typography.facts).foregroundStyle(Palette.ink3)
      } else if methods.isEmpty, agent.uninstalled != true, let detail = agent.detail {
        // What it needs first, such as Node.js, in the host's words.
        Text(verbatim: detail).font(Typography.facts).foregroundStyle(Palette.ink3).textSelection(.enabled)
      }
      if let url = agent.installUrl.flatMap(URL.init(string:)) {
        OutLink(title: Text("Installation guide"), icon: .book, url: url)
      }
      if agent.task == nil && !agent.isInstalling && HarnessRow.canInstall(agent) {
        Button(action: install) {
          Label("Install on \(host.displayName)", image: .download)
        }
        .disabled(busy)
      }
    } header: {
      Text("Install")
    } footer: {
      FormFootnoteMark {
        Text(
          "You can also run a command in your own terminal on \(host.displayName), then come back and tap Re-detect in New session."
        )
      }
    }
  }
}

// MARK: One harness

/// One harness: the program Kettu runs and where it came from, what Kettu installed for it, the
/// agents on it, then Reinstall and Uninstall.
struct HarnessPage: View {
  let host: HostModel
  @Environment(AppModel.self) private var app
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
    .heroPage(density: .compact)
    .confirmation($confirm)
    .failureAlert($failure, title: failureTitle)
    .sheet(isPresented: $uninstalling) {
      if let harness {
        HarnessUninstallSheet(host: host, harness: harness) { result in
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
        PageHero(
          title: Text(verbatim: name),
          quiet: harness.isInstalledHarness
            ? Text("Harness on \(host.displayName)") : Text("Not installed on \(host.displayName)")
        ) {
          AgentMark(harness.id, size: 32)
        }
      }
      if harness.state == "failed" {
        Section {
          if let detail = harness.detail {
            Text(verbatim: detail).foregroundStyle(Palette.dangerStrong).textSelection(.enabled)
          }
          Button("Retry") {
            // A package that failed to install is installed again; agents.retry only clears the failure.
            run {
              if harness.packageInstallFailed {
                try await HarnessRow.install(harness, on: host)
              } else {
                try await host.client.retryAgent(harness.id)
              }
            }
          }
          .disabled(busy)
        }
      }
      if harness.uninstalled == true || AgentGuide.installKind(harness) != nil || harness.installsPackage {
        HarnessInstallSection(host: host, agent: harness, busy: busy) { askInstall(harness) }
      } else if harness.task?.kind == "update" {
        Section {
          NavigationLink {
            HarnessLogPage(host: host, harnessId: harness.id)
          } label: {
            if harness.task?.state == "failed" {
              Label("Update failed", image: .xCircle).foregroundStyle(Palette.dangerStrong)
            } else {
              HStack(spacing: 10) {
                RowSpinner()
                Text("Updating…")
              }
            }
          }
        }
      }
      program(harness)
      if harness.isInstalledHarness { version(harness) }
      package(harness)
      if !used.isEmpty {
        Section {
          ForEach(used) { agent in
            Button {
              app.open(.manage(host.id, .agent(agent.id)))
            } label: {
              AgentListRow(host: host, agent: agent)
            }
            .buttonStyle(.plain)
          }
        } header: {
          LinkHeader(title: Text("Used by"), link: Text("Manage in Agents")) { app.open(.manage(host.id, .agents)) }
        }
      }
      if harness.isInstalledHarness {
        Section {
          if harness.package?.installed == true {
            Button {
              run { try await host.client.reinstallHarness(harness.id) }
            } label: {
              VStack(alignment: .leading, spacing: 2) {
                Text("Reinstall")
                Text("Delete Tutti’s install and install it again.").font(Typography.facts).foregroundStyle(
                  Palette.ink3)
              }
            }
            .disabled(busy || harness.isSettling)
          }
          Button("Uninstall \(name)…", role: .destructive) { uninstalling = true }
            .foregroundStyle(Palette.dangerStrong)
            .frame(maxWidth: .infinity)
            .disabled(harness.isSettling)
        } footer: {
          FormFootnoteMark {
            Text("Uninstall removes what Tutti installed for it. Your own program and configuration stay.")
          }
        }
      }
    }
  }

  // MARK: Program

  /// The program that runs: the user's own CLI or binary, its version, how it was installed and
  /// where it is; a binary can be another one typed on the computer.
  @ViewBuilder private func program(_ harness: AgentStatus) -> some View {
    if let command = harness.cli?.command ?? harness.binaryCommand {
      let path = harness.binaryOverride ?? harness.cli?.installed?.path
      Section {
        if harness.binaryCommand != nil {
          NavigationLink {
            HostPathPage(
              host: host, title: String(localized: "Program"), kind: .program, initial: path ?? "",
              note: String(localized: "Type a path on \(host.displayName); folders complete from it as you type."),
              reset: harness.binaryOverride == nil
                ? nil
                : HostPathPage.ResetAction(
                  label: String(localized: "Use the one on PATH"),
                  run: { try await host.admin.update(HostSettingsPatch().foundProgram(harness.harnessKey)) }
                )
            ) { chosen in
              try await host.admin.setAgentBinary(harnessId: harness.harnessKey, path: chosen)
            }
          } label: {
            programRow(harness, command: command, path: path)
          }
          .disabled(host.admin.settings == nil)
        } else {
          programRow(harness, command: command, path: path)
        }
      } header: {
        Text("Program")
      }
    }
  }

  private func programRow(_ harness: AgentStatus, command: String, path: String?) -> some View {
    let title = harness.programVersion.map { "\(command) \($0)" } ?? command
    let source: String =
      if harness.binaryOverride != nil {
        String(localized: "Picked for \(host.displayName)")
      } else if let method = harness.cli?.method {
        String(localized: "Your own · \(HarnessText.method(method))")
      } else if harness.package?.isSdk == true {
        String(localized: "Your own, which the SDK runs.")
      } else {
        String(localized: "Your own, which Tutti runs.")
      }
    return HStack(spacing: 8) {
      VStack(alignment: .leading, spacing: 2) {
        if let path {
          Text(verbatim: NewSessionView.shortPath(path)).font(Typography.mono(15, relativeTo: .body))
            .lineLimit(2).truncationMode(.middle)
        } else {
          Text(verbatim: title)
          Text("No \(command) found on PATH.").font(Typography.facts).foregroundStyle(Palette.ink3)
        }
        Text(verbatim: source).font(Typography.facts).foregroundStyle(Palette.ink3)
      }
      Spacer(minLength: 0)
    }
  }

  // MARK: Version

  /// The version that runs, the one that is out with Update, and for Kettu's own install whether
  /// it follows new versions by itself and its last move.
  private func version(_ harness: AgentStatus) -> some View {
    Section {
      HStack(spacing: 10) {
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: harness.programVersion ?? harness.release?.version ?? "–")
            .font(Typography.scaled(20, .semibold, relativeTo: .title3))
            .monospacedDigit()
          if let update = harness.availableUpdate {
            Text("\(update.version) is out").font(Typography.facts).foregroundStyle(Palette.primaryInk)
          } else if let checked = harness.updateCheckedAt {
            Text(
              "Up to date · checked \(Date(timeIntervalSince1970: checked / 1000).formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))"
            )
            .font(Typography.facts).foregroundStyle(Palette.ink3)
          }
        }
        Spacer(minLength: 8)
        if harness.task?.kind == "update" && harness.task?.state == "running" {
          RowSpinner()
        } else if let update = harness.availableUpdate {
          Button("Update") { askUpdate(harness, update) }
            .buttonStyle(.primary(.regular))
            .disabled(busy)
        }
      }
      .padding(.vertical, 2)
      if let automatic = harness.automatic {
        Toggle(
          isOn: Binding(
            get: { automatic.on },
            set: { on in run { try await host.admin.update(HostSettingsPatch().autoUpdate(harness.harnessKey, on)) } })
        ) {
          VStack(alignment: .leading, spacing: 1) {
            Text("Automatic updates")
            Text(
              automatic.follows == "registry"
                ? "Installs the version the ACP Registry lists in the background. Running sessions keep going, and the next start uses it."
                : "Installs the version Tutti lists in the background. Running sessions keep going, and the next start uses it."
            )
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
          }
        }
        .disabled(host.admin.settings == nil || busy)
        if let move = automatic.moved {
          Text(verbatim: Self.moveLine(move))
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
        }
      }
    } header: {
      Text("Version")
    } footer: {
      FormFootnoteMark {
        if let automatic = harness.automatic, automatic.back {
          Text("The version on offer goes back to an older one\(automatic.backReason.map { ": \($0)" } ?? "").")
        } else if harness.automatic?.noChecksum == true {
          Text("This version has no checksum for this system, so it installs only when you tap Update.")
        }
      }
    }
  }

  /// "Updated from 0.168.0 to 0.169.0 2 days ago", or a move back.
  private static func moveLine(_ move: AgentStatus.Automatic.Move) -> String {
    let ago = Date(timeIntervalSince1970: move.at / 1000).formatted(.relative(presentation: .named))
    return move.withdrawn
      ? String(localized: "Went back from \(move.from) to \(move.to) \(ago)")
      : String(localized: "Updated from \(move.from) to \(move.to) \(ago)")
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

  // MARK: Installed by Kettu

  /// Kettu's own package for the harness: Claude Code's SDK or an ACP adapter, and its range.
  @ViewBuilder private func package(_ harness: AgentStatus) -> some View {
    if let package = harness.package, let packageName = package.name {
      let name = harness.harnessName ?? harness.name
      let version = package.version ?? ""
      Section {
        HStack(spacing: 8) {
          TwoLineLabel(
            title: Text(verbatim: [packageName, version].filter { !$0.isEmpty }.joined(separator: " ")),
            note: harness.installsPackage
              ? Text("Installing…")
              : !package.installed
                ? Text("Installs on first use")
                : package.isSdk == true
                  ? Text("In Tutti’s data folder, without the CLI") : Text("In Tutti’s data folder"),
            icon: .package)
          Spacer(minLength: 0)
        }
      } header: {
        Text("Installed by Tutti")
      } footer: {
        FormFootnoteMark {
          if package.isSdk == true {
            // The SDK takes updates within its minor version, as Kettu pins it.
            let range = version.split(separator: ".").prefix(2).joined(separator: ".") + ".x"
            Text("Kettu brings no \(name), only the SDK that drives it; updates stay within \(range).")
          } else if harness.harnessKey == "deepseek" {
            Text("\(name) itself, which Kettu runs on your Node.js.")
          } else {
            Text("The adapter Kettu runs \(name) through, on your Node.js.")
          }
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

/// Asks before uninstalling a harness, in a sheet since it carries a switch: what goes and what
/// stays, and the program's own uninstall when its install route has one.
private struct HarnessUninstallSheet: View {
  let host: HostModel
  let harness: AgentStatus
  /// What the program's uninstall ran and why it failed, once Kettu's part is done.
  let done: (HarnessUninstall) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var removeProgram = false
  @State private var busy = false
  @State private var failure: String?

  private var name: String { harness.harnessName ?? harness.name }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          Text(
            "Kettu deletes its installed package for \(name) and removes the agents you added on \(host.displayName). Any turn still running stops; their sessions stay and can still be read. Your own program, its sign-in and configuration folders are not touched."
          )
          .font(.subheadline)
        }
        if let command = harness.uninstallCommand {
          Section {
            Toggle("Also uninstall the program with this command", isOn: $removeProgram)
            Text(verbatim: command)
              .font(Typography.mono(13, relativeTo: .footnote))
              .foregroundStyle(.secondary)
              .textSelection(.enabled)
          }
        }
        Section {
          Button(role: .destructive, action: uninstall) {
            HStack {
              Spacer()
              if busy { ProgressView() } else { Text("Uninstall").fontWeight(.semibold) }
              Spacer()
            }
          }
          .disabled(busy)
        }
      }
      .formPage(Text("Uninstall \(name)?"))
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel", image: .close) { dismiss() }
        }
      }
      .failureAlert($failure)
    }
    .presentationDetents([.medium, .large])
    .interactiveDismissDisabled(busy)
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
        dismiss()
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
