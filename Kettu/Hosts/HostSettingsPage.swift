import KettuKit
import SwiftUI

/// The host's half of the desktop's settings, one row per group with what it is set to now; what
/// changes only one window stays in each client. Each change is checked and applied on the host,
/// then shows on every device of the owner's.
struct HostSettingsPage: View {
  let host: HostModel

  private var admin: HostAdminModel { host.admin }

  var body: some View {
    Form {
      if let settings = admin.settings {
        content(settings)
      } else {
        Section { LoadingRow(host: host) }
      }
    }
    .formPage(Text("Settings"), computer: host, density: .compact, wideIcons: true)
    .task { admin.start() }
  }

  @ViewBuilder private func content(_ settings: HostSettings) -> some View {
    Section {
      link(Text("General"), icon: .sliders, value: generalValue(settings)) {
        GeneralSettingsPage(host: host)
      }
      link(
        Text("Git"), icon: .branch,
        value: settings.git.backgroundFetch ? String(localized: "Fetch on") : String(localized: "Fetch off")
      ) {
        GitPage(host: host)
      }
      link(Text("Terminal"), icon: .terminal, value: shellName(settings)) {
        shellPage(settings)
      }
      link(Text("Archived sessions"), icon: .archive, value: host.archivedSessions.count.formatted()) {
        ArchivedSessionsView(host: host)
      }
      link(Text("Artifacts"), icon: .artifacts, value: nil) {
        PagePermissionsPage(host: host)
      }
      link(Text("Sharing"), icon: .share, value: sharingValue) {
        SharingSettingsPage(host: host)
      }
      link(Text("Usage"), icon: .usage, value: onOff(settings.usage.fromComputer)) {
        UsageSettingsPage(host: host)
      }
    }
    Section {
      link(Text("Computer use"), icon: .cursor, value: computerUseValue(settings)) {
        ComputerUsePage(host: host)
      }
      link(Text("Mobile devices"), icon: .phone, value: nil) {
        AllowedDevicesPage(host: host)
      }
    } header: {
      Text("What agents may use")
    }
    Section {
      link(Text("Advanced"), icon: .wrench, value: advancedValue) {
        AdvancedPage(host: host)
      }
    } footer: {
      FormFootnoteMark {
        Text(
          "Agents, model providers, SSH servers, cloud sync, memory, remote access and updates sit on \(host.displayName)'s page."
        )
      }
    }
  }

  private func generalValue(_ settings: HostSettings) -> String? {
    if let defaultAgent = settings.general.defaultAgent,
      let name = host.setUpAgents.first(where: { $0.id == defaultAgent })?.name
    {
      return name
    }
    return lightModelValue(settings)
  }

  private var syncValue: String? {
    guard let sync = admin.syncState else { return nil }
    if !sync.keyInitialized { return String(localized: "Not set up") }
    return sync.enabled ? String(localized: "On") : String(localized: "Off")
  }

  /// "On · 2 devices".
  private func remoteValue(_ settings: HostSettings) -> String {
    guard settings.remote.enabled else { return String(localized: "Off") }
    guard let count = admin.remote?.devices.count else { return String(localized: "On") }
    return String(localized: "On · \(count) devices")
  }

  /// "Pick a small model", as General's choice reads.
  private func lightModelValue(_ settings: HostSettings) -> String? {
    switch settings.general.lightModel {
    case .small?: String(localized: "Pick a small model")
    case .session?: String(localized: "Same as the session")
    case .pinned(let agentId, let model)?: modelName(agentId, model)
    case .other?, nil: nil
    }
  }

  /// The name the agent lists a model by, else its id.
  private func modelName(_ agentId: String, _ model: String) -> String {
    let options = host.agentOptions.first { $0.agentId == agentId }
    let choices: [ConfigOption.Choice] = options?.config.first { $0.category == .model }?.choices ?? []
    return choices.first { $0.value == model }?.name ?? model
  }

  private func link<Destination: View>(
    _ title: Text, icon: ImageResource, value: String?, @ViewBuilder destination: () -> Destination
  ) -> some View {
    NavigationLink(destination: destination) {
      LabeledContent {
        if let value { Text(verbatim: value).lineLimit(1) }
      } label: {
        Label {
          title
        } icon: {
          Image(icon: icon)
        }
      }
    }
  }

  private func onOff(_ on: Bool) -> String { on ? String(localized: "On") : String(localized: "Off") }

  private var sharingValue: String? {
    if admin.details?.sharing == false { return String(localized: "Not on \(host.displayName)") }
    return admin.sharing?.auto.map { onOff($0.enabled) }
  }

  private func computerUseValue(_ settings: HostSettings) -> String? {
    switch admin.computerUseSupport {
    case .loading: nil
    case .unsupported: String(localized: "Not on \(host.displayName)")
    case .older: String(localized: "Update needed")
    case .supported: onOff(settings.effectiveComputerUse.enabled)
    }
  }

  private var advancedValue: String? {
    let recording = admin.diagnostics?.recording != nil
    let debugOn = admin.diagnostics?.debug.on == true
    switch (recording, debugOn) {
    case (true, true): return String(localized: "Recording · Debug mode")
    case (true, false): return String(localized: "Recording")
    case (false, true): return String(localized: "Debug mode")
    case (false, false): return nil
    }
  }

  /// The shell's program name, or Default for the system's own.
  private func shellName(_ settings: HostSettings) -> String {
    guard let path = settings.terminal.shellPath else { return String(localized: "Default") }
    return path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? path
  }

  private func shellPage(_ settings: HostSettings) -> some View {
    let reset: HostPathPage.ResetAction? =
      settings.terminal.shellPath == nil
      ? nil
      : HostPathPage.ResetAction(
        label: String(localized: "Use the default shell"),
        run: { try await admin.update(HostSettingsPatch().defaultShell()) }
      )
    return HostPathPage(
      host: host, title: String(localized: "Shell"), kind: .program, initial: settings.terminal.shellPath ?? "",
      note: String(localized: "Type a path on \(host.displayName); folders complete from it as you type."),
      reset: reset
    ) { path in
      try await admin.setShellPath(path)
    }
  }
}

/// A switch of the host's settings: the title over what it does, and the switch, which writes
/// `patch` on the host.
struct HostSettingSwitch: View {
  let host: HostModel
  let title: String
  let detail: String
  let value: Bool
  let patch: (Bool) -> HostSettingsPatch
  @State private var failure: String?

  var body: some View {
    Toggle(
      isOn: Binding(
        get: { value },
        set: { on in
          Task {
            do { try await host.admin.update(patch(on)) } catch { failure = error.localizedDescription }
          }
        })
    ) {
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: title)
        Text(verbatim: detail).font(Typography.facts).foregroundStyle(Palette.ink3)
      }
    }
    .failureAlert($failure)
  }
}

/// Git on the host: the programs it found, fetching in the background and where worktrees go.
private struct GitPage: View {
  let host: HostModel
  @State private var tools: GitTools?
  @State private var toolsError: String?

  var body: some View {
    Form {
      if let settings = host.admin.settings {
        Section {
          gitRow
          ghRow
        } header: {
          Text("Tools")
        } footer: {
          FormFootnoteMark {
            Text("Pull requests and their checks come through gh. Sign in to gh on \(host.displayName).")
          }
        }
        Section {
          HostSettingSwitch(
            host: host, title: String(localized: "Fetch in the background"),
            detail: String(localized: "Every 5 minutes, so ahead and behind stay current."),
            value: settings.git.backgroundFetch
          ) { HostSettingsPatch().backgroundFetch($0) }
        } header: {
          Text("Sync")
        }
        Section {
          NavigationLink {
            worktreePage(settings.git.worktreeRoot)
          } label: {
            LabeledContent {
              Text(verbatim: settings.git.worktreeRoot ?? String(localized: "Next to each project")).lineLimit(1)
                .truncationMode(.head)
            } label: {
              Text("Worktree location")
            }
          }
        } header: {
          Text("Worktrees")
        } footer: {
          FormFootnoteMark {
            Text("Where new worktrees of sessions go on \(host.displayName).")
          }
        }
      }
    }
    .formPage(Text("Git"))
    .task {
      do { tools = try await host.client.gitTools() } catch { toolsError = error.localizedDescription }
    }
  }

  private var gitRow: some View {
    LabeledContent {
      if let tools {
        Text(tools.git.found ? "Found" : "Not found on PATH")
          .foregroundStyle(tools.git.found ? Palette.ok : Palette.danger)
      } else {
        toolsState
      }
    } label: {
      Label {
        VStack(alignment: .leading, spacing: 1) {
          Text("Git")
          Text(verbatim: tools?.git.version ?? String(localized: "Branch, changes and commits in the top bar."))
            .font(Typography.facts).foregroundStyle(Palette.ink3)
        }
      } icon: {
        Image(icon: .branch)
      }
    }
  }

  private var ghRow: some View {
    LabeledContent {
      if let gh = tools?.gh {
        switch gh.state {
        case .ready: Text("Ready").foregroundStyle(Palette.ok)
        case .signedOut: Text("Not signed in").foregroundStyle(.secondary)
        case .notInstalled: EmptyView()
        }
      } else {
        toolsState
      }
    } label: {
      Label {
        VStack(alignment: .leading, spacing: 1) {
          Text("GitHub CLI")
          Text(verbatim: ghLine).font(Typography.facts).foregroundStyle(Palette.ink3)
        }
      } icon: {
        Image(icon: .code)
      }
    }
  }

  @ViewBuilder private var toolsState: some View {
    if toolsError != nil {
      Image(icon: .alertCircle).foregroundStyle(Palette.dangerStrong)
    } else {
      DotMatrix(phase: .think, size: 14, tint: Palette.ink3)
    }
  }

  /// "2.83.0 · Signed in as octocat", or what gh is for while it is not read or not installed.
  private var ghLine: String {
    guard let gh = tools?.gh else {
      return toolsError ?? String(localized: "Pull requests and their checks, through gh.")
    }
    if gh.state == .notInstalled { return String(localized: "Not installed") }
    let account = gh.account.map { String(localized: "Signed in as \($0)") }
    return [gh.version, gh.state == .ready ? account : nil].compactMap { $0 }.joined(separator: " · ")
  }

  private func worktreePage(_ root: String?) -> some View { HostPathPage.worktreeLocation(host: host, root: root) }
}

extension HostPathPage {
  /// Where the host puts sessions' worktrees, one setting for every project.
  static func worktreeLocation(host: HostModel, root: String?) -> HostPathPage {
    let reset: HostPathPage.ResetAction? =
      root == nil
      ? nil
      : HostPathPage.ResetAction(
        label: String(localized: "Next to each project"),
        run: { try await host.admin.update(HostSettingsPatch().worktreeRoot(nil)) }
      )
    return HostPathPage(
      host: host, title: String(localized: "Worktree location"), kind: .folder, initial: root ?? "",
      note: String(
        localized: "Where new worktrees of sessions go on \(host.displayName). Folders complete from it as you type."),
      reset: reset
    ) { path in
      try await host.admin.update(HostSettingsPatch().worktreeRoot(path))
    }
  }
}

/// The rest of the host's settings: proxy, Kettu's tools, host diagnostics (recording, detailed
/// records, debug mode status and normal restart), and removing every session from the host's list.
struct AdvancedPage: View {
  let host: HostModel
  @State private var removing = false
  @State private var failure: String?
  @State private var notice: String?

  private var admin: HostAdminModel { host.admin }

  var body: some View {
    Form {
      if let settings = admin.settings {
        Section {
          NavigationLink {
            ProxyPage(host: host, proxy: settings.proxy)
          } label: {
            LabeledContent {
              Text(verbatim: proxyValue(settings.proxy)).lineLimit(1)
            } label: {
              Text("Proxy")
            }
          }
        } header: {
          Text("Network")
        }
        Section {
          let agents = host.setUpAgents.map(\.id)
          let off = settings.mcp.kettu.off
          HostSettingSwitch(
            host: host, title: String(localized: "Tutti tools"),
            detail: String(localized: "Plans, artifacts and sessions for agents"),
            value: !agents.allSatisfy(off.contains) || agents.isEmpty
          ) { on in HostSettingsPatch().kettuServerOff(on ? [] : agents) }
        } header: {
          Text("MCP")
        } footer: {
          FormFootnoteMark {
            Text("Turn them off for one agent on its page.")
          }
        }
        HostDiagnosticsSections(
          host: host,
          settings: settings,
          onNotice: { message in
            withAnimation { notice = message }
          },
          onFailure: { failure = $0 }
        )
        Section {
          Button("Remove all sessions\u{2026}", role: .destructive) { removing = true }
            .disabled(sessionCount == 0 || !host.state.isConnected)
        } header: {
          Text("Danger zone")
        } footer: {
          FormFootnoteMark {
            Text("Clears the list on \(host.displayName) and every device. Agents keep their own transcripts.")
          }
        }
      } else {
        Section { LoadingRow(host: host) }
      }
    }
    .formPage(Text("Advanced"), computer: host)
    .task { admin.start() }
    .overlay(alignment: .bottom) {
      if let notice {
        ToastPill(icon: .check, text: Text(verbatim: notice))
          .padding(.bottom, 24)
          .transition(.move(edge: .bottom).combined(with: .opacity))
          .task(id: notice) {
            AccessibilityNotification.Announcement(notice).post()
            try? await Task.sleep(for: .seconds(4))
            withAnimation { self.notice = nil }
          }
      }
    }
    .animation(.snappy, value: notice)
    .alert(removeTitle, isPresented: $removing) {
      Button("Cancel", role: .cancel) {}
      Button("Remove all", role: .destructive, action: removeAll)
    } message: {
      Text(
        "Home starts empty. The agents keep their transcripts, so you can import the sessions again from each project\u{2019}s page."
      )
    }
    .failureAlert($failure)
  }

  /// Every session the host lists, archived ones included, as the desktop counts them.
  private var sessionCount: Int { host.summaries.count }

  private var removeTitle: String {
    sessionCount == 1
      ? String(localized: "Remove the only session from Tutti?")
      : String(localized: "Remove all \(sessionCount) sessions from Kettu?")
  }

  private func removeAll() {
    Task {
      do { try await host.client.removeAllSessions() } catch { failure = error.localizedDescription }
    }
  }

  private func proxyValue(_ proxy: HostSettings.Proxy) -> String {
    switch proxy {
    case .environment: String(localized: "None")
    case .custom(let url, _): url
    }
  }
}

/// The proxy the host's agents and requests go through: the environment's, or one set here.
private struct ProxyPage: View {
  let host: HostModel
  @State private var custom: Bool
  @State private var url: String
  @State private var noProxy: String
  @State private var failure: String?
  @Environment(\.dismiss) private var dismiss

  init(host: HostModel, proxy: HostSettings.Proxy) {
    self.host = host
    switch proxy {
    case .environment:
      _custom = State(initialValue: false)
      _url = State(initialValue: "")
      _noProxy = State(initialValue: "")
    case .custom(let url, let noProxy):
      _custom = State(initialValue: true)
      _url = State(initialValue: url)
      _noProxy = State(initialValue: noProxy)
    }
  }

  var body: some View {
    Form {
      Section {
        ChoiceRow(
          title: Text("None"), note: Text("Or the one \(host.displayName)'s environment sets"), on: !custom
        ) { custom = false }
        ChoiceRow(title: Text("A proxy"), on: custom) { custom = true }
      }
      if custom {
        Section {
          TextField("http://proxy.example.com:8080", text: $url)
            .font(Typography.mono(14.5, relativeTo: .body))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)
        } header: {
          Text("Address")
        }
        Section {
          TextField("localhost, .internal", text: $noProxy)
            .font(Typography.mono(14.5, relativeTo: .body))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        } header: {
          Text("Not through the proxy")
        }
      }
    }
    .formPage(Text("Proxy"))
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Save", action: save).disabled(custom && url.trimmingCharacters(in: .whitespaces).isEmpty)
      }
    }
    .failureAlert($failure)
  }

  private func save() {
    let proxy: HostSettings.Proxy =
      custom
      ? .custom(url: url.trimmingCharacters(in: .whitespaces), noProxy: noProxy.trimmingCharacters(in: .whitespaces))
      : .environment
    Task {
      do {
        try await host.admin.update(HostSettingsPatch().proxy(proxy))
        dismiss()
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}
