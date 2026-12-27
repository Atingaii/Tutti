import KettuKit
import SwiftUI

/// The model providers of a computer: each with its models, the agents that use it and what is left
/// on it, then the ones the agents' own configuration files name, ready to import.
struct ModelProvidersPage: View {
  let host: HostModel
  @State private var providers: [HostModelProvider] = []
  @State private var discovered: [DiscoveredConfigProvider] = []
  /// What each agent uses; nil until it was read.
  @State private var bindings: [String: AgentProvidersConfig]?
  @State private var loading = true
  @State private var unsupported = false
  @State private var importing: String?
  @State private var adding = false
  @State private var failure: String?

  var body: some View {
    let found = discovered.filter { $0.matchedProviderId == nil }
    Form {
      if unsupported {
        Section { NeedsNewerKettu(host: host, icon: .plug) }
      } else if loading && providers.isEmpty {
        Section { LoadingRow(host: host) }
      } else {
        Section {
          if providers.isEmpty {
            SetAction {
              adding = true
            } row: {
              SetRow(
                Text("Add a provider"),
                note: Text("Your own API key for any vendor, a coding plan, or a model running on the computer."),
                lead: .icon(.plug), noteLines: nil
              ) {}
            }
          }
          ForEach(providers) { provider in
            SetPush {
              ModelProviderDetailPage(
                host: host, provider: provider, bindings: $bindings,
                onChanged: { updated in
                  replace(updated)
                  Task { await host.admin.refreshProviders() }
                },
                onRemoved: { id in
                  providers.removeAll { $0.id == id }
                  Task { await host.admin.refreshProviders() }
                })
            } label: {
              row(provider)
            }
          }
        } header: {
          SetHead(Text("On this computer"), count: providers.count)
        } footer: {
          if found.isEmpty { FormFootnoteMark { keys } }
        }
        if !found.isEmpty {
          Section {
            ForEach(found) { foundRow($0) }
          } header: {
            SetHead(Text("Found in config files"), count: found.count)
          } footer: {
            FormFootnoteMark { keys }
          }
        }
      }
    }
    .formPage(Text("Model providers"), computer: host)
    .toolbar {
      if !unsupported {
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            adding = true
          } label: {
            Image(icon: .plus)
          }
          .disabled(!host.state.isConnected)
          .accessibilityLabel("Add model provider")
        }
      }
    }
    .refreshable { await load() }
    .task(id: host.state.isConnected) { await load() }
    .drawer(isPresented: $adding) {
      AddModelProviderDrawer(host: host, known: Set(providers.compactMap(\.presetId))) { created, agentIds in
        replace(created)
        Task {
          await host.admin.refreshProviders()
          await turnOn(created, for: agentIds)
        }
      }
    }
    .failureAlert($failure)
  }

  private var keys: Text { Text("Keys stay in \(host.displayName)'s keychain.") }

  private func row(_ provider: HostModelProvider) -> some View {
    let problem = provider.problem
    return SetRow(
      Text(verbatim: provider.name), note: problem.map { Text(verbatim: $0) } ?? facts(provider),
      lead: .view(ProviderMark(provider: provider)), noteTone: problem == nil ? nil : Palette.danger
    ) {
      SetValue(text: ProviderFormat.balance(provider.balance).map { Text(verbatim: $0) })
    }
  }

  /// "3 models · used by OpenCode, Claude Code", with the key's end where two share a name.
  private func facts(_ provider: HostModelProvider) -> Text {
    let count = provider.models.count { $0.enabled }
    let models =
      provider.isLocal
      ? Text("^[\(count) model](inflect: true) on this computer") : Text("^[\(count) model](inflect: true)")
    let agents = host.setUpAgents.filter { agent in
      AgentProviderRouting.isOn(provider, for: agent.id, in: bindings?[agent.id])
    }
    let used =
      agents.isEmpty
      ? Text("no agent uses it yet") : Text("used by \(agents.map(\.name).joined(separator: ", "))")
    let line = bindings == nil ? models : Text("\(models) · \(used)")
    if providers.count(where: { $0.name == provider.name }) > 1, let end = provider.key.last4 {
      return Text("\(Text(verbatim: "…\(end)")) · \(line)")
    }
    return line
  }

  private func foundRow(_ item: DiscoveredConfigProvider) -> some View {
    let file = NewSessionView.shortPath(item.sourceFile)
    return SetRow(
      Text(verbatim: item.hostLabel),
      note: item.matchedPresetName.map { Text("In \(file) · \($0)") } ?? Text("In \(file)"),
      lead: .agent(item.agentId)
    ) {
      if importing == item.id {
        ProgressView().controlSize(.small)
      } else {
        Button("Import") { Task { await bring(item) } }
          .buttonStyle(.secondary(.small))
          .disabled(importing != nil || !host.state.isConnected)
      }
    }
  }

  private func replace(_ updated: HostModelProvider) {
    if let index = providers.firstIndex(where: { $0.id == updated.id }) {
      providers[index] = updated
    } else {
      withAnimation(.snappy) { providers.append(updated) }
    }
  }

  private func load() async {
    guard host.state.isConnected else {
      if let known = host.admin.providers {
        providers = known
        loading = false
      }
      return
    }
    loading = true
    defer { loading = false }
    do {
      async let list = host.client.listProviders()
      async let files = host.client.discoverConfigProviders()
      async let used = host.client.listAllAgentProviders()
      providers = try await list
      discovered = (try? await files) ?? []
      if let used = try? await used { bindings = used }
      unsupported = false
    } catch let error as HostRequestError where error.isUnsupportedMethod {
      unsupported = true
    } catch {
      failure = error.localizedDescription
    }
  }

  private func turnOn(_ provider: HostModelProvider, for agentIds: [String]) async {
    guard !agentIds.isEmpty else { return }
    do {
      let change = try await host.switchProvider(provider, on: true, for: agentIds)
      bindings = (bindings ?? [:]).merging(change.configs) { $1 }
      failure = change.failure
    } catch {
      failure = error.localizedDescription
    }
  }

  private func bring(_ item: DiscoveredConfigProvider) async {
    importing = item.id
    defer { importing = nil }
    do {
      let result = try await host.client.importConfigProvider(
        ProviderImportInput(
          agentId: item.agentId, discoveredId: item.id, name: item.matchedPresetName ?? item.hostLabel, bindAgent: true)
      )
      replace(result.provider)
      await load()
      await host.admin.refreshProviders()
    } catch {
      failure = error.localizedDescription
    }
  }
}

/// A page's one row when the computer's Kettu is older than what the page needs.
struct NeedsNewerKettu: View {
  let host: HostModel
  let icon: ImageResource

  var body: some View {
    SetRow(
      Text("Needs a newer Tutti"), note: Text("Update Tutti on \(host.displayName) to use this."), lead: .icon(icon))
  }
}

extension HostModelProvider {
  /// Why it does not answer now; nil while it does or nothing is known.
  fileprivate var problem: String? {
    switch status.state {
    case .authError: status.error ?? String(localized: "Its key was refused")
    case .unreachable: status.error ?? String(localized: "It can't be reached")
    case .error: status.error ?? String(localized: "It answered with an error")
    case .connected, .unknown: nil
    }
  }
}

/// A provider's mark: the vendor's when Kettu draws it, a computer for one running there, else its
/// initial.
struct ProviderMark: View {
  let name: String
  let icon: String
  var local = false
  var size: CGFloat = 21

  init(provider: HostModelProvider, size: CGFloat = 21) {
    self.init(name: provider.name, icon: provider.icon, local: provider.isLocal, size: size)
  }

  init(name: String, icon: String, local: Bool = false, size: CGFloat = 21) {
    self.name = name
    self.icon = icon
    self.local = local
    self.size = size
  }

  var body: some View {
    if let vendor {
      AgentMark(vendor, size: size)
    } else if local {
      Image(icon: .computer).font(Typography.icon(size * 0.92)).foregroundStyle(Palette.iconInk)
        .frame(width: size, height: size)
    } else {
      ProviderInitial(name: name, size: size)
    }
  }

  /// The agent mark that is also the vendor's.
  private var vendor: String? {
    let known = [
      "deepseek": "deepseek", "anthropic": "claude-code", "claude": "claude-code", "openai": "codex",
      "gemini": "gemini", "google": "gemini", "kimi": "kimi", "moonshot": "kimi", "qwen": "qwen", "bailian": "qwen",
      "xai": "grok", "grok": "grok", "mistral": "vibe", "opencode": "opencode",
    ]
    let words = [icon.lowercased(), name.lowercased()]
    return known.first { key, mark in words.contains { $0.contains(key) } && AgentMark.hasMark(mark) }?.value
  }
}

// MARK: One provider

/// One provider: what is left on it and how fast it answered, the agents that use it, its models,
/// and how it is reached.
struct ModelProviderDetailPage: View {
  let host: HostModel
  @Binding var bindings: [String: AgentProvidersConfig]?
  let onChanged: (HostModelProvider) -> Void
  let onRemoved: (String) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var provider: HostModelProvider
  @State private var testing = false
  @State private var result: ProviderTestResult?
  @State private var sync = ProviderModelSyncState()
  @State private var changing: Set<String> = []
  @State private var switchingAll = false
  @State private var settingKey = false
  @State private var editing = false
  @State private var addingModel = false
  @State private var shownModel: ProviderModel?
  @State private var confirm: Confirmation?
  @State private var failure: String?

  init(
    host: HostModel, provider: HostModelProvider, bindings: Binding<[String: AgentProvidersConfig]?>,
    onChanged: @escaping (HostModelProvider) -> Void, onRemoved: @escaping (String) -> Void
  ) {
    self.host = host
    _bindings = bindings
    self.onChanged = onChanged
    self.onRemoved = onRemoved
    _provider = State(initialValue: provider)
  }

  var body: some View {
    Form {
      Section {
        SetHero(title: Text(verbatim: provider.name), line: line) {
          ProviderMark(provider: provider, size: 28)
        } end: {
          Button {
            Task { await test() }
          } label: {
            if testing { ProgressView().controlSize(.small) } else { Text("Test") }
          }
          .buttonStyle(.secondary(.small))
          .disabled(testing)
        }
        if let problem = failed {
          Banner(tone: .bad, icon: .alertCircle) { Text(verbatim: problem) }.formBareRow()
        }
      }
      agentsSection
      modelsSection
      connection
      if let parts = provider.balance?.parts, parts.count > 1 { balance(parts) }
    }
    .heroPage(Text(verbatim: provider.name)) { ProviderMark(provider: provider) }
    .disabled(!host.state.isConnected)
    .toolbar { ToolbarItem(placement: .topBarTrailing) { SetMore { menu } } }
    .confirmation($confirm)
    .failureAlert($failure)
    .drawer(isPresented: $settingKey) { ProviderSecretDrawer(host: host, provider: provider, onUpdated: apply) }
    .drawer(isPresented: $editing) { EditProviderDrawer(host: host, provider: provider, onUpdated: apply) }
    .drawer(isPresented: $addingModel) { AddCustomModelDrawer(host: host, provider: provider, onUpdated: apply) }
    .drawer(item: $shownModel) { model in
      ProviderModelDrawer(provider: provider, model: model) { change in
        Task { await setModels(change) }
      }
    }
    .drawer(item: $sync.preview) { preview in
      ProviderModelSyncDrawer(host: host, provider: provider, found: preview.result, onUpdated: apply)
    }
  }

  // MARK: Head

  private var line: Text? {
    var parts: [Text] = []
    if let left = ProviderFormat.balance(provider.balance) { parts.append(Text("\(left) left")) }
    if provider.status.state == .connected, let ms = provider.status.latencyMs {
      let seconds = (Double(ms) / 1000).formatted(.number.precision(.fractionLength(1)))
      parts.append(Text("replied in \(seconds) s"))
    } else if provider.status.state == .unknown {
      parts.append(Text("not tested yet"))
    }
    if parts.isEmpty { return provider.endpoints.primaryHost.map { Text(verbatim: $0) } }
    return parts.dropFirst().reduce(parts[0]) { Text("\($0) · \($1)") }
  }

  private var failed: String? {
    if let result, result.outcome != .ok, result.outcome != .noModelsEndpoint {
      return result.message ?? provider.problem ?? String(localized: "It did not answer.")
    }
    return provider.problem
  }

  private var menu: [PopItem] {
    let online = host.state.isConnected
    var items: [PopItem] = [
      .row(String(localized: "Edit"), icon: .edit, disabled: !online) { editing = true },
      .row(String(localized: "Add a model ID"), icon: .tag, disabled: !online) { addingModel = true },
    ]
    if provider.balance != nil || provider.balanceSpec != nil {
      items.append(
        .row(String(localized: "Read the balance again"), icon: .refresh, disabled: !online) {
          Task { await readBalance() }
        })
    }
    items += [
      .line,
      .row(String(localized: "Remove provider…"), icon: .trash, danger: true, disabled: !online) { askRemove() },
    ]
    return items
  }

  // MARK: Agents

  @ViewBuilder private var agentsSection: some View {
    let agents = host.agentsTakingProviders
    if !agents.isEmpty {
      let able = agents.filter { lacks($0) == nil }
      let off = able.filter { !isOn($0) }
      Section {
        if bindings == nil {
          SetRow(Text("Couldn't read which agents use it.")) {
            Button("Try again") { Task { await readAgents() } }.buttonStyle(.secondary(.small))
          }
        } else {
          ForEach(agents) { agent in
            let on = isOn(agent)
            let lacks = lacks(agent)
            SetSwitch(
              Text(verbatim: agent.name), note: lacks,
              lead: .view(AgentMark(agent.id, size: 21).agentDot(host.agentColor(agent), size: 8)),
              on: Binding(get: { on }, set: { use([agent], $0) })
            )
            .disabled((lacks != nil && !on) || changing.contains(agent.id))
          }
        }
      } header: {
        SetHead(title: Text("Agents that use it"), count: bindings == nil ? nil : agents.count(where: isOn)) {
          if bindings != nil, able.count > 1 {
            SetHeadButton(title: off.isEmpty ? Text("Turn off for all") : Text("Turn on for all"), busy: switchingAll) {
              use(off.isEmpty ? able : off, !off.isEmpty)
            }
            .disabled(!changing.isEmpty)
          }
        }
      } footer: {
        FormFootnoteMark { Text("Turned on, its models join that agent's model menu.") }
      }
    }
  }

  private func isOn(_ agent: AgentStatus) -> Bool {
    // One the agent has but can no longer reach stays on, so that it can be turned off.
    AgentProviderRouting.isOn(provider, for: agent.id, in: bindings?[agent.id])
      || lacks(agent) != nil && bindings?[agent.id]?.bindings.contains { $0.providerId == provider.id } == true
  }

  /// What the provider would need for this agent to reach it; nil when it can.
  private func lacks(_ agent: AgentStatus) -> Text? {
    guard
      case .unavailable = AgentProviderRouting.resolveRoute(agentId: agent.id, provider: provider)
    else { return nil }
    let wanted = AgentProviderRouting.supportedProtocols(for: agent.id).first?.shortLabel ?? ""
    return Text("Needs a \(wanted) address")
  }

  private func use(_ agents: [AgentStatus], _ on: Bool) {
    let ids = agents.map(\.id)
    let before = bindings
    for id in ids {
      var next = bindings?[id] ?? AgentProvidersConfig()
      next.bindings.removeAll { $0.providerId == provider.id }
      if on { next.bindings.append(AgentProviderBinding(providerId: provider.id)) }
      bindings?[id] = next
    }
    changing.formUnion(ids)
    switchingAll = ids.count > 1
    Task {
      defer {
        changing.subtract(ids)
        switchingAll = false
      }
      do {
        let change = try await host.switchProvider(provider, on: on, for: ids)
        for id in ids { bindings?[id] = change.configs[id] ?? before?[id] }
        failure = change.failure
      } catch {
        for id in ids { bindings?[id] = before?[id] }
        failure = error.localizedDescription
      }
    }
  }

  private func readAgents() async {
    do {
      bindings = try await host.client.listAllAgentProviders()
    } catch {
      failure = error.localizedDescription
    }
  }

  // MARK: Models

  private var modelsSection: some View {
    Section {
      if provider.models.isEmpty {
        SetRow(Text("No models yet"), note: Text("Fetch them from the provider, or add a model ID."))
      }
      ForEach(provider.models) { model in
        HStack(spacing: 12) {
          Button {
            shownModel = model
          } label: {
            SetLabel(
              title: Text(verbatim: model.displayName), note: facts(model),
              noteTone: model.missingUpstream == true ? Palette.warning : nil
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityHint(Text("Shows its context and price"))
          Toggle(
            isOn: Binding(
              get: { model.enabled },
              set: { on in
                Task {
                  await setModels { models in
                    guard let index = models.firstIndex(where: { $0.id == model.id }) else { return }
                    models[index].enabled = on
                    models[index].userModified = true
                  }
                }
              })
          ) { Text(verbatim: model.displayName) }
          .labelsHidden()
        }
      }
    } header: {
      SetHead(title: Text("Models"), count: provider.models.count) {
        SetHeadButton(title: Text("Fetch again"), busy: sync.isSyncing) { Task { await fetchModels() } }
          .disabled(!sync.canStartSync)
      }
    }
  }

  private func facts(_ model: ProviderModel) -> Text {
    if model.missingUpstream == true { return Text("The provider no longer lists it") }
    guard let context = model.contextWindow, context > 0 else { return Text("Context not known") }
    return Text("\(ProviderFormat.contextTokens(context)) context")
  }

  // MARK: Connection

  private var connection: some View {
    Section {
      SetAction {
        settingKey = true
      } row: {
        SetRow(Text("API key"), value: Text(verbatim: keyText), monoValue: provider.key.set)
      }
      SetAction {
        editing = true
      } row: {
        SetRow(
          Text("Address"), value: Text(verbatim: provider.endpoints.primaryHost ?? String(localized: "None")),
          monoValue: true)
      }
      SetAction {
        editing = true
      } row: {
        SetRow(
          Text("Formats"),
          value: Text(verbatim: provider.endpoints.availableProtocols.map(\.shortLabel).joined(separator: ", ")))
      }
      if provider.presetId != nil {
        SetSwitch(
          Text("Keep it up to date"), note: Text("New addresses and prices from Tutti's list"),
          on: Binding(get: { provider.followPresetUpdates }, set: { follow($0) }))
      }
    } header: {
      Text("Connection")
    }
  }

  private var keyText: String {
    guard provider.key.set else { return String(localized: "None") }
    return provider.key.last4.map { "…\($0)" } ?? "••••"
  }

  private func balance(_ parts: [ProviderBalancePart]) -> some View {
    Section {
      ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
        SetRow(
          Text(verbatim: part.label ?? part.kind),
          value: Text(verbatim: ProviderFormat.money(part.amount, currency: part.currency)))
      }
    } header: {
      Text("Balance")
    }
  }

  // MARK: Actions

  private func apply(_ updated: HostModelProvider) {
    provider = updated
    onChanged(updated)
  }

  private func follow(_ on: Bool) {
    Task {
      do {
        apply(try await host.client.updateProvider(provider.id, patch: ProviderUpdatePatch(followPresetUpdates: on)))
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  private func test() async {
    testing = true
    defer { testing = false }
    do {
      result = try await host.client.testProvider(ProviderTestInput(providerId: provider.id))
      if let refreshed = try? await host.client.getProvider(provider.id) { apply(refreshed) }
    } catch {
      failure = error.localizedDescription
    }
  }

  private func readBalance() async {
    do {
      let balance = try await host.client.refreshProviderBalance(provider.id)
      var updated = provider
      updated.balance = balance
      apply(updated)
    } catch {
      failure = error.localizedDescription
    }
  }

  private func fetchModels() async {
    guard sync.beginSync() else { return }
    do {
      sync.finishSync(with: try await host.client.syncProviderModels(provider.id))
    } catch {
      sync.failSync()
      if !(error is CancellationError) { failure = error.localizedDescription }
    }
  }

  private func setModels(_ change: (inout [ProviderModel]) -> Void) async {
    var next = provider.models
    change(&next)
    let before = provider
    provider.models = next
    do {
      apply(try await host.client.updateProvider(provider.id, patch: ProviderUpdatePatch(models: next)))
    } catch {
      provider = before
      failure = error.localizedDescription
    }
  }

  private func askRemove() {
    confirm = Confirmation(
      title: String(localized: "Remove \(provider.name)?"),
      message: String(
        localized: "Its key is deleted from \(host.displayName), and the agents that use it lose its models."),
      action: String(localized: "Remove")
    ) {
      Task {
        do {
          try await host.client.removeProvider(provider.id)
          onRemoved(provider.id)
          dismiss()
        } catch {
          failure = error.localizedDescription
        }
      }
    }
  }
}

// MARK: Drawers

/// A model's own page in a drawer: its id, its context, which can be corrected, and its price.
private struct ProviderModelDrawer: View {
  let provider: HostModelProvider
  let model: ProviderModel
  let change: (@escaping (inout [ProviderModel]) -> Void) -> Void
  @Environment(\.putAway) private var putAway
  @State private var context: Int?

  var body: some View {
    let shown = context ?? model.contextWindow
    VStack(spacing: 0) {
      DrawerBar(title: Text(verbatim: model.displayName))
      SetFieldCard {
        SetRow(Text("ID"), value: Text(verbatim: model.id), monoValue: true)
        SetMenu(
          Text("Context"),
          value: shown.map { Text(verbatim: ProviderFormat.contextTokens($0)) } ?? Text("Not known")
        ) {
          ProviderFormat.contextWindowPresets.map { size in
            PopItem.row(ProviderFormat.contextTokens(size), on: size == shown) { set(size) }
          }
        }
        if let price = model.price {
          SetRow(
            Text("Price for a million tokens"),
            value: Text(
              "\(ProviderFormat.compactPriceAmount(price.input, currency: price.currency)) in, \(ProviderFormat.compactPriceAmount(price.output, currency: price.currency)) out"
            ))
        }
        SetRow(Text("From"), value: Text(verbatim: model.source.label))
      }
      Button("Remove this model", role: .destructive) {
        change { $0.removeAll { $0.id == model.id } }
        putAway()
      }
      .buttonStyle(.danger(.large, fill: true))
      .padding(16)
    }
    .buttonStyle(.plain)
    .drawerHeight(.fit)
  }

  private func set(_ size: Int) {
    context = size
    change { models in
      guard let index = models.firstIndex(where: { $0.id == model.id }) else { return }
      models[index].contextWindow = size
      models[index].userModified = true
    }
  }
}

/// A provider's key, typed here and kept in the computer's keychain.
private struct ProviderSecretDrawer: View {
  let host: HostModel
  let provider: HostModelProvider
  let onUpdated: (HostModelProvider) -> Void
  @Environment(\.putAway) private var putAway
  @State private var key = ""
  @State private var shown = false
  @State private var saving = false
  @State private var failure: String?

  var body: some View {
    VStack(spacing: 0) {
      DrawerBar(title: Text("API key for \(provider.name)"))
      SetFieldCard {
        SetField(
          name: Text("API key"), prompt: Text(verbatim: "sk-…"), text: $key, secret: !shown, mono: true,
          keyboard: .asciiCapable
        ) { SecretEye(shown: $shown) }
      }
      .privacySensitive()
      SetNote(Text("Kept in \(host.displayName)'s keychain. This \(UIDevice.current.model) keeps no copy."))
      HStack(spacing: 10) {
        if provider.key.set {
          Button("Clear the key") { run { try await host.client.clearProviderApiKey(provider.id) } }
            .buttonStyle(.danger(.large, fill: true))
        }
        Button(provider.key.set ? "Replace" : "Save key") {
          guard let key = key.trimmedOrNil else { return }
          run { try await host.client.setProviderApiKey(provider.id, apiKey: key) }
        }
        .buttonStyle(.primary(.large, fill: true))
        .disabled(key.trimmedOrNil == nil)
      }
      .disabled(saving)
      .padding(16)
    }
    .drawerHeight(.fit)
    .failureAlert($failure)
    .onDisappear { key = "" }
  }

  private func run(_ action: @escaping () async throws -> HostModelProvider) {
    saving = true
    Task {
      defer { saving = false }
      do {
        onUpdated(try await action())
        putAway()
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

/// A provider's addresses by format and how it takes the key, shared by adding and editing one.
private struct ProviderAddresses: View {
  @Binding var endpoints: ProviderEndpoints
  @Binding var auth: ProviderAuthKind

  var body: some View {
    SetGroupTitle(Text("Address by format"))
    SetFieldCard {
      field(Text("Anthropic"), \.anthropic, "https://api.example.com")
      field(Text("Chat"), \.chat, "https://api.example.com/v1")
      field(Text("Responses"), \.responses, "https://api.example.com/v1")
      field(Text("Gemini"), \.gemini, "https://api.example.com")
    }
    SetNote(Text("Fill in the formats it speaks."))
    SetFieldCard {
      SetMenu(Text("Sends the key as"), value: Text(verbatim: Self.name(auth))) {
        [ProviderAuthKind.bearer, .xApiKey, .none].map { kind in
          .row(Self.name(kind), on: kind == auth) { auth = kind }
        }
      }
      .buttonStyle(.plain)
    }
    .padding(.top, 14)
  }

  private func field(_ name: Text, _ path: WritableKeyPath<ProviderEndpoints, String?>, _ prompt: String) -> some View {
    SetField(
      name, prompt: Text(verbatim: prompt),
      text: Binding(get: { endpoints[keyPath: path] ?? "" }, set: { endpoints[keyPath: path] = $0.trimmedOrNil }),
      mono: true, keyboard: .URL)
  }

  static func name(_ kind: ProviderAuthKind) -> String {
    switch kind {
    case .bearer: String(localized: "Bearer token")
    case .xApiKey: String(localized: "x-api-key header")
    case .none: String(localized: "No key")
    }
  }
}

private struct EditProviderDrawer: View {
  let host: HostModel
  let provider: HostModelProvider
  let onUpdated: (HostModelProvider) -> Void
  @Environment(\.putAway) private var putAway
  @State private var name = ""
  @State private var endpoints = ProviderEndpoints()
  @State private var auth = ProviderAuthKind.bearer
  @State private var saving = false
  @State private var failure: String?

  var body: some View {
    VStack(spacing: 0) {
      DrawerBar(title: Text("Edit \(provider.name)"))
      ScrollView {
        VStack(spacing: 0) {
          SetFieldCard { SetField(Text("Name"), prompt: Text(verbatim: provider.name), text: $name) }
          ProviderAddresses(endpoints: $endpoints, auth: $auth)
          Button("Save", action: save)
            .buttonStyle(.primary(.large, fill: true))
            .disabled(name.trimmedOrNil == nil || endpoints.availableProtocols.isEmpty || saving)
            .padding(16)
        }
      }
      .scrollDismissesKeyboard(.interactively)
    }
    .drawerHeight(.full)
    .failureAlert($failure)
    .onAppear {
      name = provider.name
      endpoints = provider.endpoints
      auth = provider.authKind
    }
  }

  private func save() {
    guard let name = name.trimmedOrNil else { return }
    saving = true
    Task {
      defer { saving = false }
      do {
        onUpdated(
          try await host.client.updateProvider(
            provider.id, patch: ProviderUpdatePatch(name: name, endpoints: endpoints, authKind: auth)))
        putAway()
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

private struct AddCustomModelDrawer: View {
  let host: HostModel
  let provider: HostModelProvider
  let onUpdated: (HostModelProvider) -> Void
  @Environment(\.putAway) private var putAway
  @State private var modelId = ""
  @State private var name = ""
  @State private var context = 128_000
  @State private var saving = false
  @State private var failure: String?

  var body: some View {
    VStack(spacing: 0) {
      DrawerBar(title: Text("Add a model"))
      SetFieldCard {
        SetField(Text("Model ID"), prompt: Text(verbatim: "vendor/model-name"), text: $modelId, mono: true)
        SetField(Text("Name"), text: $name)
        SetMenu(Text("Context"), value: Text(verbatim: ProviderFormat.contextTokens(context))) {
          ProviderFormat.contextWindowPresets.map { size in
            .row(ProviderFormat.contextTokens(size), on: size == context) { context = size }
          }
        }
        .buttonStyle(.plain)
      }
      Button("Add", action: save)
        .buttonStyle(.primary(.large, fill: true))
        .disabled(modelId.trimmedOrNil == nil || saving)
        .padding(16)
    }
    .drawerHeight(.fit)
    .failureAlert($failure)
  }

  private func save() {
    guard let id = modelId.trimmedOrNil else { return }
    saving = true
    Task {
      defer { saving = false }
      do {
        let model = ProviderModel(
          id: id, name: name.trimmedOrNil, contextWindow: context, enabled: true, source: .custom)
        onUpdated(
          try await host.client.updateProvider(
            provider.id, patch: ProviderUpdatePatch(models: provider.models.filter { $0.id != id } + [model])))
        putAway()
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

/// What the provider lists now that differs from the models kept: the new ones to add, and the gone
/// ones to drop.
private struct ProviderModelSyncDrawer: View {
  let host: HostModel
  let provider: HostModelProvider
  let found: ProviderSyncModelsResult
  let onUpdated: (HostModelProvider) -> Void
  @Environment(\.putAway) private var putAway
  @State private var add: Set<String> = []
  @State private var drop: Set<String> = []
  @State private var applying = false
  @State private var failure: String?

  private var same: Bool { found.added.isEmpty && found.missing.isEmpty }

  var body: some View {
    VStack(spacing: 0) {
      DrawerBar(title: Text("Models from \(provider.name)"))
      if same {
        SetNote(Text("Nothing new. All ^[\(found.unchanged.count) model](inflect: true) are up to date."))
        Button("Done", action: putAway).buttonStyle(.primary(.large, fill: true)).padding(16)
      } else {
        Form {
          if !found.added.isEmpty {
            Section {
              ForEach(found.added) { model in
                pick(model.name ?? model.id, note: model.name == nil ? nil : model.id, in: $add, id: model.id)
              }
            } header: {
              SetHead(Text("New"), count: found.added.count)
            }
          }
          if !found.missing.isEmpty {
            Section {
              ForEach(found.missing, id: \.self) { pick($0, note: nil, in: $drop, id: $0) }
            } header: {
              SetHead(Text("No longer listed"), count: found.missing.count)
            } footer: {
              FormFootnoteMark { Text("Pick the ones to remove.") }
            }
          }
        }
        .deskForm()
        .contentMargins(.bottom, 80, for: .scrollContent)
        .overlay(alignment: .bottom) {
          SetPickBar(
            chosen: Text("\(add.count) to add, \(drop.count) to remove"), action: Text("Apply"), busy: applying,
            off: add.isEmpty && drop.isEmpty, run: apply)
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
      }
    }
    .drawerHeight(same ? .fit : .full)
    .failureAlert($failure)
    .onAppear { add = Set(found.added.map(\.id)) }
  }

  private func pick(_ title: String, note: String?, in set: Binding<Set<String>>, id: String) -> some View {
    let on = set.wrappedValue.contains(id)
    return Button {
      if on { set.wrappedValue.remove(id) } else { set.wrappedValue.insert(id) }
    } label: {
      SetRow(Text(verbatim: title), note: note.map { Text(verbatim: $0) }) { SetPick(on: on) }
    }
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  private func apply() {
    guard !applying else { return }
    applying = true
    Task {
      defer { applying = false }
      do {
        let models = found.added.filter { add.contains($0.id) }.map { $0.toSyncedModel(enabled: true) }
        onUpdated(
          try await host.client.applyProviderModelSync(
            ProviderSyncApplyInput(
              providerId: provider.id, add: models.isEmpty ? nil : models, remove: drop.isEmpty ? nil : Array(drop))))
        putAway()
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

// MARK: Adding one

/// Adding a provider in three steps in one drawer: which one, its key, and its models. A vendor
/// already added can be added again, for a second key.
private struct AddModelProviderDrawer: View {
  let host: HostModel
  let known: Set<String>
  /// The new provider and the agents it was picked for.
  let onCreated: (HostModelProvider, [String]) -> Void

  private enum Step { case pick, key, models }

  @Environment(\.putAway) private var putAway
  @State private var step = Step.pick
  @State private var presets: [ProviderPreset] = []
  @State private var loading = true
  @State private var query = ""
  /// Nil for one typed in by hand.
  @State private var preset: ProviderPreset?
  @State private var name = ""
  @State private var endpoints = ProviderEndpoints()
  @State private var auth = ProviderAuthKind.bearer
  @State private var addresses = false
  @State private var key = ""
  @State private var shown = false
  @State private var testing = false
  @State private var result: ProviderTestResult?
  @State private var models: [ProviderModel] = []
  /// The agents to turn it on for; none until the user picks them.
  @State private var picked: Set<String> = []
  @State private var saving = false
  @State private var failure: String?

  var body: some View {
    VStack(spacing: 0) {
      ZStack {
        DrawerBar(title: title)
        if step != .pick {
          // Over the bar's close button: a step back, then away.
          HStack {
            GlassButton(.chevronLeft, label: "Back") {
              withAnimation(.snappy) { step = step == .models ? .key : .pick }
            }
            Spacer()
          }
          .padding(.horizontal, 16)
          .padding(.top, 18)
          .padding(.bottom, 10)
          .background(alignment: .leading) { Palette.desk.frame(width: 80) }
        }
      }
      switch step {
      case .pick: picking
      case .key: keying
      case .models: choosing
      }
    }
    .drawerHeight(.full)
    .task {
      presets = (try? await host.client.providerPresets())?.presets ?? []
      loading = false
    }
    .failureAlert($failure)
    .onDisappear { key = "" }
  }

  private var title: Text {
    switch step {
    case .pick: Text("Add a provider")
    case .key: preset.map { Text(verbatim: $0.name) } ?? Text("Another provider")
    case .models: able.isEmpty ? Text("Its models") : Text("Agents and models")
    }
  }

  // MARK: Which one

  private var picking: some View {
    VStack(spacing: 0) {
      SearchField(prompt: Text("Search providers"), text: $query, desk: true).padding(.horizontal, 16)
      Form {
        if loading {
          Section { FormLoadingRow() }
        }
        group(.partner, Text("Partners"))
        group(.official, Text("Vendors"))
        group(.codingPlan, Text("Coding plans"))
        group(.aggregator, Text("Many vendors at once"))
        group(.local, Text("On the computer"))
        Section {
          SetAction {
            choose(nil)
          } row: {
            SetRow(
              Text("Another provider"), note: Text("Any address that speaks Anthropic's or OpenAI's format"),
              lead: .icon(.plug)
            ) {}
          }
        }
      }
      .deskForm()
    }
  }

  @ViewBuilder private func group(_ category: ProviderPresetCategory, _ title: Text) -> some View {
    let wanted = query.trimmedOrNil
    let items = presets.filter { preset in
      preset.category == category
        && (wanted.map {
          preset.name.localizedCaseInsensitiveContains($0) || preset.id.localizedCaseInsensitiveContains($0)
        } ?? true)
    }
    if !items.isEmpty {
      Section {
        ForEach(items) { preset in
          SetAction {
            choose(preset)
          } row: {
            SetRow(
              Text(verbatim: preset.name),
              lead: .view(ProviderMark(name: preset.name, icon: preset.icon, local: preset.category == .local)),
              value: known.contains(preset.id) ? Text("Added") : nil)
          }
        }
      } header: {
        title
      }
    }
  }

  private func choose(_ next: ProviderPreset?) {
    preset = next
    name = next?.name ?? ""
    endpoints = next?.endpoints ?? ProviderEndpoints()
    auth = next?.authKind ?? .bearer
    addresses = next == nil || next?.category == .local
    result = nil
    picked = []
    withAnimation(.snappy) { step = .key }
  }

  // MARK: Its key

  private var keying: some View {
    ScrollView {
      VStack(spacing: 0) {
        SetFieldCard {
          SetField(Text("Name"), prompt: preset.map { Text(verbatim: $0.name) } ?? Text("My provider"), text: $name)
          if auth != .none {
            SetField(
              name: Text("API key"), prompt: Text(verbatim: "sk-…"), text: $key, secret: !shown, mono: true,
              keyboard: .asciiCapable
            ) { SecretEye(shown: $shown) }
          }
        }
        .privacySensitive()
        if auth != .none {
          SetNote(Text("Kept in \(host.displayName)'s keychain. This \(UIDevice.current.model) keeps no copy."))
        }
        if let page = preset?.keyUrl.flatMap(URL.init(string:)) {
          SetFieldCard { OutLink(title: Text("Get an API key"), icon: .key, url: page) }
            .labelStyle(FormRowLabelStyle())
            .padding(.top, 14)
        }
        if addresses {
          ProviderAddresses(endpoints: $endpoints, auth: $auth)
        } else {
          SetFieldCard {
            SetAction {
              withAnimation(.snappy) { addresses = true }
            } row: {
              SetRow(
                Text("Address and formats"), value: Text(verbatim: endpoints.primaryHost ?? ""), monoValue: true)
            }
            .buttonStyle(.plain)
          }
          .padding(.top, 14)
        }
        if let result { outcome(result).padding(.horizontal, 16).padding(.top, 14) }
        Button {
          Task { await next() }
        } label: {
          if testing { ProgressView().controlSize(.small) } else { Text("Connect") }
        }
        .buttonStyle(.primary(.large, fill: true))
        .disabled(testing || name.trimmedOrNil == nil || endpoints.availableProtocols.isEmpty)
        .padding(16)
        if result != nil {
          Button("Add it anyway") { toModels() }.buttonStyle(.ghost(.regular))
        }
      }
      .padding(.bottom, 20)
    }
    .scrollDismissesKeyboard(.interactively)
  }

  private func outcome(_ result: ProviderTestResult) -> some View {
    Banner(tone: .bad, icon: .alertCircle) {
      Text(verbatim: result.message ?? String(localized: "It did not answer with this key and address."))
    }
  }

  /// Tries the key, and goes on to the models when it works.
  private func next() async {
    testing = true
    defer { testing = false }
    do {
      let tried = try await host.client.testProvider(
        ProviderTestInput(
          endpoints: endpoints, authKind: auth, headers: preset?.headers, apiKey: key.trimmedOrNil, probeMode: .models))
      if tried.outcome == .ok || tried.outcome == .noModelsEndpoint {
        result = nil
        toModels(tried)
      } else {
        withAnimation(.snappy) { result = tried }
      }
    } catch {
      failure = error.localizedDescription
    }
  }

  private func toModels(_ tried: ProviderTestResult? = nil) {
    var seen: Set<String> = []
    var list: [ProviderModel] = []
    if let preset {
      let picked = preset.models.contains { $0.recommended == true }
      for model in preset.models where seen.insert(model.id).inserted {
        list.append(model.toProviderModel(enabled: picked ? model.recommended == true : true))
      }
    }
    let first = list.isEmpty
    for model in tried?.models ?? [] where seen.insert(model.id).inserted {
      list.append(model.toSyncedModel(enabled: first))
    }
    models = list
    withAnimation(.snappy) { step = .models }
  }

  // MARK: Its models

  /// The agents that can reach a provider at these addresses.
  private var able: [AgentStatus] {
    let draft = HostModelProvider(id: "", name: name, endpoints: endpoints)
    return host.agentsTakingProviders.filter {
      AgentProviderRouting.resolveRoute(agentId: $0.id, provider: draft).upstreamProtocol != nil
    }
  }

  private var choosing: some View {
    Form {
      if !able.isEmpty { ProviderAgentPicks(host: host, agents: able, picked: $picked) }
      Section {
        if models.isEmpty {
          SetRow(Text("It lists no models"), note: Text("Add their IDs on its page once it is here."))
        }
        ForEach($models) { $model in
          SetSwitch(
            Text(verbatim: model.displayName),
            note: model.contextWindow.map { Text("\(ProviderFormat.contextTokens($0)) context") }, on: $model.enabled)
        }
      } header: {
        SetHead(Text("Shown in model menus"), count: models.count { $0.enabled })
      }
    }
    .deskForm()
    .contentMargins(.bottom, 80, for: .scrollContent)
    .overlay(alignment: .bottom) {
      SetPickBar(
        chosen: Text("^[\(models.count { $0.enabled }) model](inflect: true)"), action: Text("Add provider"),
        busy: saving,
        run: create)
    }
    .ignoresSafeArea(.keyboard, edges: .bottom)
  }

  private func create() {
    saving = true
    Task {
      defer { saving = false }
      do {
        let created = try await host.client.createProvider(
          ProviderCreateInput(
            name: name.trimmedOrNil ?? preset?.name ?? "", icon: preset?.icon, presetId: preset?.id,
            followPresetUpdates: preset != nil ? true : nil, endpoints: endpoints, authKind: auth,
            headers: preset?.headers, apiKey: key.trimmedOrNil, currency: preset?.currency,
            balanceSpec: preset?.balance, models: models))
        onCreated(created, able.map(\.id).filter(picked.contains))
        putAway()
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

extension ProviderProtocol {
  var shortLabel: String {
    switch self {
    case .anthropic: String(localized: "Anthropic")
    case .chat: String(localized: "OpenAI Chat")
    case .responses: String(localized: "Responses")
    case .gemini: String(localized: "Gemini")
    }
  }
}

extension ProviderModelSource {
  var label: String {
    switch self {
    case .preset: String(localized: "Preset")
    case .synced: String(localized: "Synced")
    case .custom: String(localized: "Custom")
    }
  }
}

extension String {
  fileprivate var trimmedOrNil: String? {
    let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }
}
