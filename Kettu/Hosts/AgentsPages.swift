import KettuKit
import SwiftUI

/// A host's agents in one list, each with its account and plan and its tightest plan window; then
/// Harnesses, when idle sessions let their agent go, and the Workflow settings.
struct AgentsPage: View {
  let host: HostModel
  @Environment(AppModel.self) private var app

  var body: some View {
    let agents = host.setUpAgents
    Form {
      Section {
        if agents.isEmpty {
          Text("No agents on \(host.displayName) yet.").foregroundStyle(Palette.ink3)
        }
        ForEach(agents) { agent in
          Button {
            app.open(.manage(host.id, .agent(agent.id)))
          } label: {
            AgentListRow(host: host, agent: agent)
          }
          .buttonStyle(.plain)
        }
      } header: {
        CountedHeader(title: Text("On this computer"), count: agents.count)
      } footer: {
        FormFootnoteMark {
          Text(
            "Tutti adds an agent for each harness it finds when a computer first starts, and for each one you install in Tutti."
          )
        }
      }
      Section {
        NavigationLink(value: AppRoute.manage(host.id, .harnesses)) {
          LabeledContent {
            harnessesValue
          } label: {
            Label("Harnesses", image: .package)
          }
        }
      }
      IdleSessionsSection(host: host)
      WorkflowSettingsSections(host: host)
    }
    .formPage(Text("Agents"), computer: host, density: .compact)
    .toolbar {
      if canAdd(agents) {
        ToolbarItem(placement: .topBarTrailing) {
          NavigationLink(value: AppRoute.manage(host.id, .addAgent)) {
            Image(icon: .plus)
          }
          .accessibilityLabel("Add agent")
        }
      }
    }
  }

  /// "6 installed · 2 updates".
  private var harnessesValue: Text {
    let installed = Text("\(host.harnessStatuses.count(where: \.isInstalledHarness)) installed")
    let updates = host.harnessStatuses.count { HarnessOffer($0) != nil }
    guard updates > 0 else { return installed }
    return Text("\(installed) · \(Text("\(updates) updates").foregroundStyle(Palette.primaryInk))")
  }

  private func canAdd(_ agents: [AgentStatus]) -> Bool {
    agents.contains { ["claude-code", "codex"].contains(AgentMark.harness($0.id)) && $0.isDefault == true }
  }
}

/// When idle Claude Code sessions let their agent go, and what the host follows now.
private struct IdleSessionsSection: View {
  let host: HostModel
  @State private var state: IdleReleaseState?
  @State private var failure: String?

  private var admin: HostAdminModel { host.admin }

  var body: some View {
    if let idle = admin.settings?.idleSessions {
      Section {
        Picker(selection: Binding(get: { idle.release }, set: { set(idle, release: $0) })) {
          Text("Auto").tag("auto")
          Text("Custom").tag("custom")
          Text("Never").tag("never")
        } label: {
          Text("Release idle sessions' agents")
        }
        if idle.release == "custom" {
          Picker(
            selection: Binding(
              get: { idle.outOfView },
              set: {
                var next = idle; next.outOfView = $0; apply(next)
              })
          ) {
            ForEach(HostSettings.IdleSessions.outOfViewMinutes, id: \.self) { Text(Self.minutes($0)).tag($0) }
          } label: {
            Text("After leaving view")
          }
          Picker(
            selection: Binding(
              get: { idle.inView },
              set: {
                var next = idle; next.inView = $0; apply(next)
              })
          ) {
            ForEach(HostSettings.IdleSessions.inViewMinutes, id: \.self) { Text(Self.minutes($0)).tag($0) }
          } label: {
            Text("Idle in view")
          }
          Picker(
            selection: Binding(
              get: { idle.limit },
              set: {
                var next = idle; next.limit = $0; apply(next)
              })
          ) {
            ForEach(HostSettings.IdleSessions.limits, id: \.self) { limit in
              if let limit { Text(limit, format: .number).tag(limit) } else { Text("No limit").tag(Int?.none) }
            }
          } label: {
            Text("Idle agents kept")
          }
        }
      } header: {
        Text("Idle sessions")
      } footer: {
        FormFootnoteMark {
          if let state { Text(Self.describe(state)) }
        }
      }
      .tint(Palette.ink2)
      .task(id: idle) { await read() }
      .failureAlert($failure)
    }
  }

  private func set(_ idle: HostSettings.IdleSessions, release: String) {
    var next = idle
    next.release = release
    apply(next)
  }

  private func apply(_ idle: HostSettings.IdleSessions) {
    Task {
      do {
        try await admin.update(HostSettingsPatch().idleSessions(idle))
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

  private static func minutes(_ minutes: Int) -> LocalizedStringKey {
    minutes % 60 == 0 ? "\(minutes / 60) hours" : "\(minutes) minutes"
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

/// The Workflow settings of the host: whether agents may suggest a workflow, how many steps work
/// at once, and which Claude Code and Codex agents Auto may pick. The host sends no event for the
/// suggestions and the picks, so its answer to each change is what shows.
private struct WorkflowSettingsSections: View {
  let host: HostModel
  @State private var settings: WorkflowSettings?
  @State private var failure: String?

  var body: some View {
    Section {
      if let settings {
        Toggle(
          isOn: Binding(
            get: { settings.suggest }, set: { on in change { try await $0.setWorkflowSettings(suggest: on) } })
        ) {
          Text("Agents can suggest a workflow")
        }
        if let steps = host.admin.settings?.workflow?.maxWorkingSteps {
          Picker(
            selection: Binding(
              get: { steps },
              set: { count in
                Task {
                  do { try await host.admin.update(HostSettingsPatch().maxWorkingSteps(count)) } catch {
                    failure = error.localizedDescription
                  }
                }
              })
          ) {
            ForEach(HostSettings.Workflow.workingStepLimits, id: \.self) { Text($0, format: .number).tag($0) }
          } label: {
            Text("Steps working at once")
          }
        }
        NavigationLink {
          AutoPickPage(host: host, settings: $settings)
        } label: {
          LabeledContent {
            if !settings.agents.isEmpty {
              Text("\(settings.agents.count { $0.allowed }) of \(settings.agents.count)")
            }
          } label: {
            Text("Agents Auto can pick")
          }
        }
      } else if let failure {
        Text("Couldn't read the workflow settings: \(failure)").font(Typography.facts).foregroundStyle(Palette.ink3)
      } else {
        FormLoadingRow()
      }
    } header: {
      Text("Workflows")
    }
    .tint(Palette.ink2)
    .task(id: host.state.isConnected) { await read() }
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
            VStack(alignment: .leading, spacing: 1) {
              Text("No Claude Code or Codex agent")
              Text("Steps run on Claude Code and Codex. Add one of them to let Auto pick it.").font(.subheadline)
                .foregroundStyle(.secondary)
            }
          }
          ForEach(settings.agents, id: \.agentId) { agent in
            Toggle(
              isOn: Binding(
                get: { agent.allowed },
                set: { on in change { try await $0.setWorkflowSettings(autoPick: [agent.agentId: on]) } })
            ) {
              HStack(spacing: 12) {
                Bubble(size: 30) { AgentMark(agent.agentId, size: 17) }
                VStack(alignment: .leading, spacing: 1) {
                  Text(verbatim: host.agentName(agent.agentId)).lineLimit(1)
                  // A subscription starts on and says nothing; an API key starts off, and says why.
                  if !agent.byDefault {
                    Text("Off by default: paid by the token").font(Typography.facts).foregroundStyle(Palette.ink3)
                      .lineLimit(1)
                  }
                }
              }
            }
          }
          if settings.agents.contains(where: { $0.allowed != $0.byDefault }) {
            Button("Use the defaults", action: useDefaults).disabled(resetting)
          }
        } footer: {
          FormFootnoteMark {
            Text(
              "When a step is Auto, the agent handing off to it picks one of these. An agent signed in with an API key starts off here, since every step it runs is paid by the token."
            )
          }
        }
      }
    }
    .formPage(Text("Agents Auto can pick"), density: .compact)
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

/// A small quiet tag beside a name or at a row's end: Default, This; in the attention color for
/// what waits for the user.
struct RowTag: View {
  let text: Text
  var waiting = false

  var body: some View {
    Pill(text, tone: waiting ? .fox : .neutral)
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

  /// The harness's own program and its version: the user's CLI, else the program it runs.
  var programPath: String? { cli?.installed?.path ?? binaryOverride ?? binaryCommand }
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
          Menu {
            Picker(selection: $harness) {
              ForEach(harnesses) { agent in
                Text(verbatim: agent.harnessName ?? agent.name).tag(AgentMark.harness(agent.id))
              }
            } label: {
              EmptyView()
            }
          } label: {
            HStack(spacing: 12) {
              AgentMark(chosen.id, size: 20)
              Text(verbatim: chosen.harnessName ?? chosen.name).foregroundStyle(Palette.ink)
              Spacer()
              MenuValue(text: Text(verbatim: chosen.programVersion ?? ""))
            }
            .contentShape(Rectangle())
          }
        } header: {
          Text("Harness")
        }
        Section {
          if canUseCurrent {
            RadioRow(
              title: Text("Use the configuration you already use"),
              note: chosen.configDir.map {
                Text(
                  "\(Text(verbatim: NewSessionView.shortPath($0.runs)).font(Typography.mono(12.5, relativeTo: .footnote))), the one your terminal uses"
                )
              },
              on: useCurrent
            ) { config = .current }
          }
          if canAdd {
            RadioRow(
              title: Text("A new folder"), note: Text("Tutti makes it next to the first"),
              on: config == .new || (config == .current && !canUseCurrent)
            ) { config = .new }
            RadioRow(title: Text("A folder you already use"), on: config == .folder) {
              config = .folder
            } extra: {
              VStack(alignment: .leading, spacing: 8) {
                NavigationLink {
                  HostPathPage(
                    host: host, title: String(localized: "Folder"), kind: .folder, initial: folder ?? "",
                    note: String(
                      localized: "A configuration folder on \(host.displayName), such as one with another sign-in.")
                  ) { picked in
                    folder = picked
                  }
                } label: {
                  HStack(spacing: 10) {
                    Image(icon: .folder).foregroundStyle(Palette.ink3)
                    Text(verbatim: folder.map(NewSessionView.shortPath) ?? String(localized: "Choose a folder"))
                      .font(Typography.mono(15, relativeTo: .body))
                      .foregroundStyle(folder == nil ? Palette.ink3 : Palette.ink)
                      .lineLimit(1)
                      .truncationMode(.middle)
                    Spacer(minLength: 0)
                    if folder != nil { Image(icon: .check).foregroundStyle(Palette.online) }
                  }
                  .padding(.horizontal, 14)
                  .padding(.vertical, 11)
                  .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                Text("Completes from \(host.displayName)\u{2019}s folders as you type.")
                  .font(Typography.facts)
                  .foregroundStyle(Palette.ink3)
              }
              .padding(.top, 10)
              .padding(.bottom, 4)
            }
          }
        } header: {
          Text("Configuration")
        }
        if !useCurrent {
          Section {
            TextField("Work", text: $name)
          } header: {
            Text("Name")
          } footer: {
            FormFootnoteMark {
              if trimmed.count > 40 { Text("At most 40 characters.").foregroundStyle(Palette.danger) }
            }
          }
          Section {
            RadioRow(
              title: Text("In a terminal"), note: Text("On \(host.displayName), where it opens a browser"),
              on: !withKey
            ) { withKey = false }
            if chosen.apiKey != nil {
              RadioRow(
                title: Text("With an API key"), note: Text("Typed here, sent to \(host.displayName) and kept there"),
                on: withKey
              ) { withKey = true }
            }
          } header: {
            Text("Sign in")
          }
          if withKey {
            Section {
              if chosen.apiKey?.providers == true {
                TextField("Base URL", text: $baseUrl).keyboardType(.URL)
              }
              SecureField("API key", text: $key)
              if chosen.apiKey?.providers == true {
                TextField("Model", text: $model)
              }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
          }
        }
      } else {
        Section {
          Text("No harness on \(host.displayName) takes another agent. Install one in Harnesses first.")
            .foregroundStyle(Palette.ink3)
        }
      }
    }
    .formPage(Text("Add agent"), computer: host, density: .compact)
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
