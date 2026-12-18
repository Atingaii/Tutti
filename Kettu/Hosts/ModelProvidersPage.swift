import KettuKit
import SwiftUI

/// Model providers on one computer: configured providers with protocols, model count, agent
/// assignments and balances, auto-discovered config-file providers ready to import, and a 3-step
/// Add Provider wizard.
struct ModelProvidersPage: View {
  let host: HostModel
  @State private var providers: [HostModelProvider] = []
  @State private var discovered: [DiscoveredConfigProvider] = []
  @State private var agentBindings: [String: AgentProvidersConfig] = [:]
  @State private var loading = true
  @State private var unsupported = false
  @State private var importingId: String?
  @State private var showAddSheet = false
  @State private var failure: String?

  private var unimportedDiscovered: [DiscoveredConfigProvider] {
    discovered.filter { $0.matchedProviderId == nil }
  }

  var body: some View {
    Form {
      if unsupported {
        Section {
          Banner(tone: .neutral, icon: .plug) {
            VStack(alignment: .leading, spacing: 2) {
              Text("Update Kettu on \(host.displayName)").fontWeight(.medium)
              Text("Model providers require a newer version of Kettu on \(host.displayName).")
            }
          }
          .formBareRow()
        }
      } else if loading && providers.isEmpty {
        Section {
          HStack(spacing: 10) {
            DotMatrix(phase: .think, size: 14, tint: Palette.ink3)
            Text("Reading from \(host.displayName)…")
              .font(.subheadline)
              .foregroundStyle(.secondary)
          }
        }
      } else {
        Section {
          if providers.isEmpty {
            VStack(spacing: 10) {
              Image(icon: .plug).font(Typography.icon(28)).foregroundStyle(Palette.ink3)
              Text("No model providers yet")
                .font(Typography.scaled(16, .semibold, relativeTo: .headline))
                .foregroundStyle(Palette.ink)
              Text("Add an API key for an official vendor, coding plan, aggregator or local endpoint.")
                .font(Typography.facts)
                .foregroundStyle(Palette.ink3)
                .multilineTextAlignment(.center)
              Button("Add a provider") { showAddSheet = true }
                .buttonStyle(.primary())
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
          } else {
            ForEach(providers) { provider in
              NavigationLink {
                ModelProviderDetailPage(
                  host: host,
                  initialProvider: provider,
                  assignedAgents: assignedAgents(for: provider.id),
                  onChanged: { updated in
                    replace(updated)
                    Task { await host.admin.refreshProviders() }
                  },
                  onRemoved: { removedId in
                    providers.removeAll { $0.id == removedId }
                    Task { await host.admin.refreshProviders() }
                  })
              } label: {
                providerRow(provider)
              }
            }
          }
        } header: {
          CountedHeader(title: Text("On this computer"), count: providers.count)
        } footer: {
          FormFootnoteMark {
            Text(
              "API keys are encrypted in \(host.displayName)'s system keychain and never leave the computer in read requests."
            )
          }
        }

        if !unimportedDiscovered.isEmpty {
          Section {
            ForEach(unimportedDiscovered) { item in
              discoveredRow(item)
            }
          } header: {
            CountedHeader(title: Text("Found in config files"), count: unimportedDiscovered.count)
          } footer: {
            FormFootnoteMark {
              Text(
                "Found in existing agent configuration files on \(host.displayName). Import to manage keys and models in Kettu."
              )
            }
          }
        }
      }
    }
    .formPage(Text("Model providers"), computer: host, density: .compact)
    .toolbar {
      if !unsupported {
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            showAddSheet = true
          } label: {
            Image(icon: .plus)
          }
          .disabled(!host.state.isConnected)
          .accessibilityLabel("Add model provider")
        }
      }
    }
    .refreshable { await load() }
    .task { await load() }
    .sheet(isPresented: $showAddSheet) {
      AddModelProviderSheet(
        host: host,
        existingPresetIds: Set(providers.compactMap(\.presetId)),
        onCreated: { created in
          providers.append(created)
          Task { await host.admin.refreshProviders() }
        })
    }
    .failureAlert($failure)
  }

  private func providerRow(_ provider: HostModelProvider) -> some View {
    let agents = assignedAgents(for: provider.id)
    let enabledModels = provider.models.count { $0.enabled }
    let protoLabels = provider.endpoints.availableProtocols.map(\.shortLabel)
    let metaLine = (protoLabels + [Inflected.text("^[\(enabledModels) model](inflect: true)")]).joined(separator: " · ")

    return HStack(alignment: .top, spacing: 12) {
      ProviderMarkTile(name: provider.name, kind: provider.kind)
        .padding(.top, 2)
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Text(verbatim: provider.name)
            .font(Typography.scaled(16, .medium, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          providerStateDot(provider.status.state)
          Spacer(minLength: 4)
          if let bal = ProviderFormat.balance(provider.balance) {
            Text(verbatim: bal)
              .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink)
              .monospacedDigit()
          }
        }
        Text(verbatim: metaLine)
          .font(Typography.facts)
          .foregroundStyle(Palette.ink2)
          .lineLimit(1)
        if agents.isEmpty {
          Text("Not assigned to an agent")
            .font(Typography.facts)
            .foregroundStyle(Palette.faint)
            .lineLimit(1)
        } else {
          Text("Used by \(agents.map(\.name).formatted(.list(type: .and)))")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
        }
      }
    }
    .padding(.vertical, 2)
  }

  @ViewBuilder
  private func providerStateDot(_ state: ProviderConnectionState) -> some View {
    switch state {
    case .connected:
      Circle().fill(Palette.online).frame(width: 7, height: 7)
    case .authError, .unreachable, .error:
      Circle().fill(Palette.dangerStrong).frame(width: 7, height: 7)
    case .unknown:
      EmptyView()
    }
  }

  private func discoveredRow(_ item: DiscoveredConfigProvider) -> some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: item.hostLabel)
          .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Text(verbatim: item.sourceFileName.isEmpty ? item.sourceFile : item.sourceFileName)
          .font(Typography.mono(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
          .truncationMode(.middle)
        if let presetName = item.matchedPresetName {
          Text("Recognized as \(presetName)")
            .font(Typography.facts)
            .foregroundStyle(Palette.primaryInk)
        }
      }
      Spacer(minLength: 8)
      if importingId == item.id {
        ProgressView().controlSize(.small)
      } else {
        Button("Import") {
          Task { await importDiscovered(item) }
        }
        .buttonStyle(.secondary(.small))
      }
    }
  }

  private func assignedAgents(for providerId: String) -> [AgentStatus] {
    let matchedAgentIds = Set(
      agentBindings.compactMap { agentId, config in
        config.bindings.contains(where: { $0.providerId == providerId }) ? agentId : nil
      })
    return host.setUpAgents.filter { matchedAgentIds.contains($0.id) }
  }

  private func replace(_ updated: HostModelProvider) {
    if let index = providers.firstIndex(where: { $0.id == updated.id }) {
      providers[index] = updated
    } else {
      providers.append(updated)
    }
  }

  private func load() async {
    loading = true
    defer { loading = false }
    do {
      async let list = host.client.listProviders()
      async let disc = host.client.discoverConfigProviders()
      async let bindings = host.client.listAllAgentProviders()
      providers = try await list
      discovered = (try? await disc) ?? []
      agentBindings = (try? await bindings) ?? [:]
      unsupported = false
    } catch let error as HostRequestError where error.isUnsupportedMethod {
      unsupported = true
    } catch {
      failure = error.localizedDescription
    }
  }

  private func importDiscovered(_ item: DiscoveredConfigProvider) async {
    importingId = item.id
    defer { importingId = nil }
    do {
      let name = item.matchedPresetName ?? item.hostLabel
      let result = try await host.client.importConfigProvider(
        ProviderImportInput(agentId: item.agentId, discoveredId: item.id, name: name, bindAgent: true))
      replace(result.provider)
      await load()
      await host.admin.refreshProviders()
    } catch {
      failure = error.localizedDescription
    }
  }
}

// MARK: Provider Detail Page

struct ModelProviderDetailPage: View {
  let host: HostModel
  let initialProvider: HostModelProvider
  let assignedAgents: [AgentStatus]
  let onChanged: (HostModelProvider) -> Void
  let onRemoved: (String) -> Void

  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var provider: HostModelProvider
  @State private var testing = false
  @State private var lastTest: ProviderTestResult?
  @State private var refreshingBalance = false
  @State private var syncingModels = false
  @State private var syncPreview: ProviderSyncModelsResult?
  @State private var showKeySheet = false
  @State private var showEditSheet = false
  @State private var showAddModelSheet = false
  @State private var contextEditingModel: ProviderModel?
  @State private var confirm: Confirmation?
  @State private var failure: String?

  init(
    host: HostModel, initialProvider: HostModelProvider, assignedAgents: [AgentStatus],
    onChanged: @escaping (HostModelProvider) -> Void, onRemoved: @escaping (String) -> Void
  ) {
    self.host = host
    self.initialProvider = initialProvider
    self.assignedAgents = assignedAgents
    self.onChanged = onChanged
    self.onRemoved = onRemoved
    _provider = State(initialValue: initialProvider)
  }

  var body: some View {
    Form {
      heroSection
      connectionSection
      if provider.balance != nil || provider.balanceSpec != nil {
        balanceSection
      }
      modelsSection
      usedInSection
      Section {
        DestructiveRow(title: Text("Remove this provider…")) {
          askRemove()
        }
      } footer: {
        FormFootnoteMark {
          Text("Deletes this provider and its saved API key from \(host.displayName).")
        }
      }
    }
    .formPage(Text(verbatim: provider.name), computer: host)
    .confirmation($confirm)
    .failureAlert($failure)
    .sheet(isPresented: $showKeySheet) {
      ProviderApiKeySheet(host: host, provider: provider) { updated in
        apply(updated)
      }
    }
    .sheet(isPresented: $showEditSheet) {
      EditProviderSheet(host: host, provider: provider) { updated in
        apply(updated)
      }
    }
    .sheet(isPresented: $showAddModelSheet) {
      AddCustomModelSheet(host: host, provider: provider) { updated in
        apply(updated)
      }
    }
    .sheet(item: $contextEditingModel) { model in
      SetModelContextSheet(model: model) { newWindow in
        Task { await updateModelContext(modelId: model.id, contextWindow: newWindow) }
      }
    }
    .sheet(
      item: Binding(
        get: { syncPreview.map { SyncPreviewBox(result: $0) } },
        set: { if $0 == nil { syncPreview = nil } }
      )
    ) { box in
      ProviderModelSyncSheet(host: host, provider: provider, syncResult: box.result) { updated in
        apply(updated)
      }
    }
  }

  // MARK: Sections

  private var heroSection: some View {
    Section {
      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 12) {
          ProviderMarkTile(name: provider.name, kind: provider.kind, large: true)
          VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: provider.name)
              .font(Typography.scaled(19, .semibold, relativeTo: .title3))
              .foregroundStyle(Palette.ink)
            Text(verbatim: heroSubtitle)
              .font(Typography.facts)
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
            HStack(spacing: 6) {
              Circle().fill(statusColor).frame(width: 7, height: 7)
              Text(verbatim: statusLine)
                .font(Typography.facts)
                .foregroundStyle(statusColor == Palette.online ? Palette.ink2 : statusColor)
            }
          }
        }

        if let lastTest {
          testResultBanner(lastTest)
        }

        Button {
          Task { await testConnection() }
        } label: {
          HStack(spacing: 8) {
            if testing {
              ProgressView().controlSize(.small)
              Text("Testing connection…")
            } else {
              Image(icon: .bolt).font(Typography.icon(15))
              Text("Test connection")
            }
          }
          .frame(maxWidth: .infinity)
        }
        .buttonStyle(.secondary(fill: true))
        .disabled(testing)
      }
      .padding(.vertical, 4)
    }
  }

  private var connectionSection: some View {
    Section {
      HStack {
        VStack(alignment: .leading, spacing: 2) {
          Text("API key")
          Text(verbatim: apiKeyText)
            .font(Typography.mono(12.5, relativeTo: .footnote))
            .foregroundStyle(provider.key.set ? Palette.ink2 : Palette.warning)
        }
        Spacer()
        Button(provider.key.set ? "Replace" : "Set key") {
          showKeySheet = true
        }
        .buttonStyle(.secondary(.small))
      }

      endpointRow(title: String(localized: "Anthropic"), url: provider.endpoints.url(for: .anthropic), absentNote: nil)
      endpointRow(title: String(localized: "OpenAI Chat"), url: provider.endpoints.url(for: .chat), absentNote: nil)
      endpointRow(
        title: String(localized: "OpenAI Responses"),
        url: provider.endpoints.url(for: .responses),
        absentNote: String(localized: "Not supported — Codex cannot connect"))

      if provider.presetId != nil {
        Toggle(
          isOn: Binding(
            get: { provider.followPresetUpdates },
            set: { next in
              Task {
                do {
                  let updated = try await host.client.updateProvider(
                    provider.id, patch: ProviderUpdatePatch(followPresetUpdates: next))
                  apply(updated)
                } catch {
                  failure = error.localizedDescription
                }
              }
            })
        ) {
          VStack(alignment: .leading, spacing: 1) {
            Text("Follow preset updates")
            Text("Automatically receive updated endpoints and pricing for this preset.")
              .font(Typography.facts)
              .foregroundStyle(Palette.ink3)
          }
        }
      }
    } header: {
      HStack {
        Text("Connection")
        Spacer()
        Button("Edit") { showEditSheet = true }
          .font(Typography.facts)
          .foregroundStyle(Palette.primaryInk)
          .buttonStyle(.plain)
      }
    }
  }

  private var balanceSection: some View {
    Section {
      if let bal = provider.balance {
        HStack {
          VStack(alignment: .leading, spacing: 2) {
            if let formatted = ProviderFormat.balance(bal) {
              Text(verbatim: formatted)
                .font(Typography.scaled(22, .semibold, relativeTo: .title2))
                .foregroundStyle(Palette.ink)
                .monospacedDigit()
            } else if let err = bal.error {
              Text(verbatim: err)
                .font(Typography.facts)
                .foregroundStyle(Palette.danger)
            } else {
              Text("Unavailable").foregroundStyle(Palette.ink3)
            }
            if bal.fetchedAt > 0 {
              Text(
                "Updated \(Date(timeIntervalSince1970: bal.fetchedAt / 1000).formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))"
              )
              .font(Typography.facts)
              .foregroundStyle(Palette.ink3)
            }
          }
          Spacer()
          Button {
            Task { await refreshBalance() }
          } label: {
            if refreshingBalance {
              ProgressView().controlSize(.small)
            } else {
              Image(icon: .refresh).font(Typography.icon(15))
            }
          }
          .buttonStyle(.secondary(.small))
          .disabled(refreshingBalance)
        }
        if let parts = bal.parts, !parts.isEmpty {
          ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
            LabeledContent {
              Text(verbatim: ProviderFormat.money(part.amount, currency: part.currency))
                .monospacedDigit()
                .foregroundStyle(Palette.ink2)
            } label: {
              Text(verbatim: part.label ?? part.kind)
            }
          }
        }
      } else {
        HStack {
          Text("Balance not loaded yet").foregroundStyle(Palette.ink3)
          Spacer()
          Button("Refresh") { Task { await refreshBalance() } }
            .buttonStyle(.secondary(.small))
            .disabled(refreshingBalance)
        }
      }
    } header: {
      Text("Balance")
    }
  }

  private var modelsSection: some View {
    Section {
      if provider.models.isEmpty {
        Text("No models added yet. Sync from the provider or add a custom model ID.")
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
      } else {
        ForEach(provider.models) { model in
          modelRow(model)
        }
      }
    } header: {
      HStack(spacing: 12) {
        CountedHeader(title: Text("Models"), count: provider.models.count)
        Spacer()
        Button {
          Task { await syncModels() }
        } label: {
          HStack(spacing: 4) {
            if syncingModels {
              ProgressView().controlSize(.mini)
            } else {
              Image(icon: .refresh).font(Typography.icon(13))
            }
            Text("Sync")
          }
          .font(Typography.facts)
          .foregroundStyle(Palette.primaryInk)
        }
        .buttonStyle(.plain)
        .disabled(syncingModels)

        Button {
          showAddModelSheet = true
        } label: {
          HStack(spacing: 4) {
            Image(icon: .plus).font(Typography.icon(13))
            Text("Add")
          }
          .font(Typography.facts)
          .foregroundStyle(Palette.primaryInk)
        }
        .buttonStyle(.plain)
      }
    }
  }

  private func modelRow(_ model: ProviderModel) -> some View {
    HStack(alignment: .top, spacing: 10) {
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 6) {
          Text(verbatim: model.displayName)
            .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
            .foregroundStyle(model.enabled ? Palette.ink : Palette.ink3)
            .lineLimit(1)
          if model.missingUpstream == true {
            Pill("Missing", tone: .warn)
          }
        }
        if let name = model.name, !name.isEmpty, name != model.id {
          Text(verbatim: model.id)
            .font(Typography.mono(12, relativeTo: .caption))
            .foregroundStyle(Palette.faint)
            .lineLimit(1)
        }
        if let ctx = model.contextWindow, ctx > 0 {
          Text(verbatim: modelMetaLine(model, contextText: "\(ProviderFormat.contextTokens(ctx)) context"))
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
            .lineLimit(2)
        } else {
          HStack(spacing: 6) {
            Text("Context length unknown")
              .font(Typography.facts)
              .foregroundStyle(Palette.att)
            Button("Set context") {
              contextEditingModel = model
            }
            .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
            .foregroundStyle(Palette.primaryInk)
            .buttonStyle(.plain)
          }
          Text(verbatim: modelMetaLine(model, contextText: nil))
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
        }
      }
      Spacer(minLength: 6)
      Toggle(
        "",
        isOn: Binding(
          get: { model.enabled },
          set: { next in Task { await toggleModel(model.id, enabled: next) } })
      )
      .labelsHidden()
    }
    .padding(.vertical, 2)
  }

  private var usedInSection: some View {
    Section {
      if assignedAgents.isEmpty {
        Text("Not assigned to any agent yet. Bind this provider in an agent's page on \(host.displayName).")
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
      } else {
        ForEach(assignedAgents) { agent in
          Button {
            app.open(.manage(host.id, .agent(agent.id)))
          } label: {
            ChevronRow {
              AgentMark(agent.id, size: 22)
              Text(verbatim: agent.name).foregroundStyle(Palette.ink)
              Spacer()
            }
          }
        }
      }
    } header: {
      Text("Used in")
    }
  }

  // MARK: Helpers

  private var heroSubtitle: String {
    let kindText: String =
      switch provider.kind {
      case .preset: String(localized: "Preset")
      case .local: String(localized: "Local")
      case .plugin: String(localized: "Plugin")
      case .custom: String(localized: "Custom")
      }
    return [kindText, provider.endpoints.primaryHost].compactMap { $0 }.joined(separator: " · ")
  }

  private var statusColor: Color {
    switch provider.status.state {
    case .connected: Palette.online
    case .authError, .unreachable, .error: Palette.dangerStrong
    case .unknown: Palette.faint
    }
  }

  private var statusLine: String {
    switch provider.status.state {
    case .connected:
      var parts = [String(localized: "Connected")]
      if let ms = provider.status.latencyMs { parts.append("\(ms) ms") }
      if let checked = provider.status.checkedAt {
        parts.append(
          Date(timeIntervalSince1970: checked / 1000).formatted(
            .relative(presentation: .named, unitsStyle: .abbreviated)))
      }
      return parts.joined(separator: " · ")
    case .authError:
      return provider.status.error ?? String(localized: "API key refused")
    case .unreachable:
      return provider.status.error ?? String(localized: "Unreachable")
    case .error:
      return provider.status.error ?? String(localized: "Connection error")
    case .unknown:
      return String(localized: "Not tested yet")
    }
  }

  private var apiKeyText: String {
    guard provider.key.set else { return String(localized: "Not set") }
    if let last4 = provider.key.last4, !last4.isEmpty {
      return String(localized: "Set · ends in \(last4)")
    }
    return String(localized: "Set")
  }

  private func endpointRow(title: String, url: String?, absentNote: String?) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(verbatim: title).font(Typography.scaled(15, relativeTo: .callout))
      if let url {
        Text(verbatim: url)
          .font(Typography.mono(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink2)
          .textSelection(.enabled)
          .lineLimit(2)
      } else {
        Text(verbatim: absentNote ?? String(localized: "Not supported"))
          .font(Typography.facts)
          .foregroundStyle(absentNote != nil ? Palette.warning : Palette.faint)
      }
    }
    .padding(.vertical, 1)
  }

  private func modelMetaLine(_ model: ProviderModel, contextText: String?) -> String {
    var parts: [String] = []
    if let contextText { parts.append(contextText) }
    if let price = model.price {
      let input = ProviderFormat.compactPriceAmount(price.input, currency: price.currency)
      let output = ProviderFormat.compactPriceAmount(price.output, currency: price.currency)
      parts.append(String(localized: "\(input) in, \(output) out / 1M"))
    } else {
      parts.append(String(localized: "No pricing"))
    }
    parts.append(model.source.label)
    return parts.joined(separator: " · ")
  }

  @ViewBuilder
  private func testResultBanner(_ result: ProviderTestResult) -> some View {
    let ok = result.outcome == .ok || result.outcome == .noModelsEndpoint
    Banner(tone: ok ? .ok : .bad, icon: ok ? .checkCircle : .alertCircle) {
      VStack(alignment: .leading, spacing: 2) {
        if result.outcome == .ok {
          Text(
            "Connected · Read ^[\(result.models.count) model](inflect: true)\(result.latencyMs.map { " (\($0) ms)" } ?? "")."
          )
          .fontWeight(.medium)
        } else if result.outcome == .noModelsEndpoint {
          Text("Reachable (no /models list endpoint).").fontWeight(.medium)
        } else {
          Text(result.message ?? String(localized: "Connection test failed.")).fontWeight(.medium)
        }
      }
    }
  }

  // MARK: Actions

  private func apply(_ updated: HostModelProvider) {
    provider = updated
    onChanged(updated)
  }

  private func testConnection() async {
    testing = true
    defer { testing = false }
    do {
      let result = try await host.client.testProvider(ProviderTestInput(providerId: provider.id))
      lastTest = result
      if let refreshed = try? await host.client.getProvider(provider.id) {
        apply(refreshed)
      }
    } catch {
      failure = error.localizedDescription
    }
  }

  private func refreshBalance() async {
    refreshingBalance = true
    defer { refreshingBalance = false }
    do {
      let bal = try await host.client.refreshProviderBalance(provider.id)
      var updated = provider
      updated.balance = bal
      apply(updated)
    } catch {
      failure = error.localizedDescription
    }
  }

  private func syncModels() async {
    syncingModels = true
    defer { syncingModels = false }
    do {
      syncPreview = try await host.client.syncProviderModels(provider.id)
    } catch {
      failure = error.localizedDescription
    }
  }

  private func toggleModel(_ modelId: String, enabled: Bool) async {
    var nextModels = provider.models
    guard let idx = nextModels.firstIndex(where: { $0.id == modelId }) else { return }
    nextModels[idx].enabled = enabled
    nextModels[idx].userModified = true
    do {
      let updated = try await host.client.updateProvider(provider.id, patch: ProviderUpdatePatch(models: nextModels))
      apply(updated)
    } catch {
      failure = error.localizedDescription
    }
  }

  private func updateModelContext(modelId: String, contextWindow: Int) async {
    var nextModels = provider.models
    guard let idx = nextModels.firstIndex(where: { $0.id == modelId }) else { return }
    nextModels[idx].contextWindow = contextWindow
    nextModels[idx].userModified = true
    do {
      let updated = try await host.client.updateProvider(provider.id, patch: ProviderUpdatePatch(models: nextModels))
      apply(updated)
    } catch {
      failure = error.localizedDescription
    }
  }

  private func askRemove() {
    confirm = Confirmation(
      title: String(localized: "Remove \(provider.name)?"),
      message: String(
        localized:
          "This removes \(provider.name) and its saved API key from \(host.displayName). Agents assigned to it will stop using it."
      ),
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

private struct SyncPreviewBox: Identifiable {
  let id = UUID()
  let result: ProviderSyncModelsResult
}

// MARK: 3-Step Add Model Provider Sheet

private struct AddModelProviderSheet: View {
  enum Step { case pickPreset, configureKey, pickModels }

  let host: HostModel
  let existingPresetIds: Set<String>
  let onCreated: (HostModelProvider) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var step: Step = .pickPreset
  @State private var presets: [ProviderPreset] = []
  @State private var loadingPresets = true
  @State private var query = ""

  // Selected preset (nil == Custom)
  @State private var selectedPreset: ProviderPreset?
  @State private var name = ""
  @State private var anthropicUrl = ""
  @State private var chatUrl = ""
  @State private var responsesUrl = ""
  @State private var authKind: ProviderAuthKind = .bearer
  @State private var apiKey = ""
  @State private var showKey = false
  @State private var testing = false
  @State private var testResult: ProviderTestResult?

  // Step 3 models
  @State private var candidateModels: [ProviderModel] = []
  @State private var saving = false
  @State private var failure: String?

  private var filteredPresets: [ProviderPreset] {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return presets }
    return presets.filter {
      $0.name.localizedCaseInsensitiveContains(trimmed) || $0.id.localizedCaseInsensitiveContains(trimmed)
    }
  }

  private var builtEndpoints: ProviderEndpoints {
    ProviderEndpoints(
      anthropic: anthropicUrl.trimmedOrNil,
      chat: chatUrl.trimmedOrNil,
      responses: responsesUrl.trimmedOrNil)
  }

  var body: some View {
    NavigationStack {
      Group {
        switch step {
        case .pickPreset: step1Presets
        case .configureKey: step2Key
        case .pickModels: step3Models
        }
      }
      .formPage(Text(stepTitle))
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          if step == .pickPreset {
            Button("Cancel") { dismiss() }
          } else {
            Button("Back") {
              step = step == .pickModels ? .configureKey : .pickPreset
            }
          }
        }
      }
      .task { await loadPresets() }
      .failureAlert($failure)
    }
  }

  private var stepTitle: String {
    switch step {
    case .pickPreset: String(localized: "Add model provider")
    case .configureKey: selectedPreset?.name ?? String(localized: "Custom provider")
    case .pickModels: String(localized: "Choose models")
    }
  }

  // Step 1: Presets by category
  private var step1Presets: some View {
    Form {
      Section {
        SearchField(prompt: Text("Search presets"), text: $query)
      }
      .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))

      if loadingPresets && presets.isEmpty {
        Section {
          HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("Loading presets…").foregroundStyle(Palette.ink3)
          }
        }
      } else {
        presetCategorySection(.partner, title: Text("Partners"))
        presetCategorySection(.official, title: Text("Official vendor APIs"))
        presetCategorySection(.codingPlan, title: Text("Coding plans"))
        presetCategorySection(.aggregator, title: Text("Aggregators"))
        presetCategorySection(.local, title: Text("Run locally"))
      }

      Section {
        Button {
          chooseCustom()
        } label: {
          ChevronRow {
            ProviderMarkTile(name: "Custom", kind: .custom)
            VStack(alignment: .leading, spacing: 2) {
              Text("Custom provider").fontWeight(.medium).foregroundStyle(Palette.ink)
              Text("OpenAI-compatible, Anthropic-compatible or local endpoint")
                .font(Typography.facts)
                .foregroundStyle(Palette.ink3)
            }
            Spacer()
          }
        }
      } header: {
        Text("Other")
      }
    }
  }

  @ViewBuilder
  private func presetCategorySection(_ category: ProviderPresetCategory, title: Text) -> some View {
    let items = filteredPresets.filter { $0.category == category }
    if !items.isEmpty {
      Section {
        ForEach(items) { preset in
          Button {
            choosePreset(preset)
          } label: {
            ChevronRow {
              ProviderMarkTile(name: preset.name, kind: .preset)
              VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                  Text(verbatim: preset.name).fontWeight(.medium).foregroundStyle(Palette.ink)
                  if existingPresetIds.contains(preset.id) {
                    Pill("Added", tone: .neutral)
                  }
                }
                Text(verbatim: preset.endpoints.availableProtocols.map(\.shortLabel).joined(separator: " · "))
                  .font(Typography.facts)
                  .foregroundStyle(Palette.ink3)
              }
              Spacer()
            }
          }
        }
      } header: {
        title
      }
    }
  }

  // Step 2: Key & Test
  private var step2Key: some View {
    Form {
      Section {
        TextField("Provider name", text: $name)
        if selectedPreset == nil || selectedPreset?.category == .local {
          endpointAndAuthFields
        } else {
          DisclosureGroup("Endpoints & authentication") {
            endpointAndAuthFields
          }
        }
      } header: {
        Text("Provider")
      }

      if authKind != .none {
        Section {
          HStack(spacing: 8) {
            Group {
              if showKey {
                TextField("sk-…", text: $apiKey)
              } else {
                SecureField("sk-…", text: $apiKey)
              }
            }
            .font(Typography.mono(14.5))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()

            Button {
              showKey.toggle()
            } label: {
              Image(icon: showKey ? .eyeOff : .eye).foregroundStyle(Palette.ink3)
            }
            .buttonStyle(.plain)

            Button("Paste") {
              if let text = UIPasteboard.general.string {
                apiKey = text.trimmingCharacters(in: .whitespacesAndNewlines)
              }
            }
            .buttonStyle(.secondary(.small))
          }

          if let keyUrlStr = selectedPreset?.keyUrl, let url = URL(string: keyUrlStr) {
            Link(destination: url) {
              HStack {
                Text("Get an API key")
                Spacer()
                Image(icon: .external).font(Typography.icon(14)).foregroundStyle(Palette.ink3)
              }
            }
          }
        } header: {
          Text("API key")
        } footer: {
          FormFootnoteMark {
            Text("Sent directly to \(host.displayName) over the encrypted channel and stored in its keychain.")
          }
        }
      }

      Section {
        Button {
          Task { await runTest() }
        } label: {
          HStack(spacing: 8) {
            if testing {
              ProgressView().controlSize(.small)
              Text("Testing connection…")
            } else {
              Image(icon: .bolt).font(Typography.icon(15))
              Text("Test connection")
            }
          }
          .frame(maxWidth: .infinity)
        }
        .buttonStyle(.secondary(fill: true))
        .disabled(testing || builtEndpoints.availableProtocols.isEmpty)

        if let testResult {
          let ok = testResult.outcome == .ok || testResult.outcome == .noModelsEndpoint
          Banner(tone: ok ? .ok : .bad, icon: ok ? .checkCircle : .alertCircle) {
            VStack(alignment: .leading, spacing: 2) {
              if testResult.outcome == .ok {
                Text("Connected · Read ^[\(testResult.models.count) model](inflect: true); the key works.")
                  .fontWeight(.medium)
                Text("Uses the models list endpoint at no cost.")
              } else if testResult.outcome == .noModelsEndpoint {
                Text("Reachable (this endpoint doesn't expose a models list).").fontWeight(.medium)
              } else {
                Text(testResult.message ?? String(localized: "Couldn't verify this key or endpoint.")).fontWeight(
                  .medium)
              }
            }
          }
        }
      }

      Section {
        Button("Continue to models") {
          prepareStep3Models()
          step = .pickModels
        }
        .buttonStyle(.primary(.large, fill: true))
        .disabled(
          name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || builtEndpoints.availableProtocols.isEmpty
        )
        .formBareRow()
      }
    }
  }

  @ViewBuilder
  private var endpointAndAuthFields: some View {
    TextField("Anthropic base URL (optional)", text: $anthropicUrl)
      .font(Typography.mono(14))
      .keyboardType(.URL)
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
      .onChange(of: anthropicUrl) { testResult = nil }
    TextField("OpenAI Chat base URL (optional)", text: $chatUrl)
      .font(Typography.mono(14))
      .keyboardType(.URL)
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
      .onChange(of: chatUrl) { testResult = nil }
    TextField("OpenAI Responses base URL (optional)", text: $responsesUrl)
      .font(Typography.mono(14))
      .keyboardType(.URL)
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
      .onChange(of: responsesUrl) { testResult = nil }
    Picker("Authentication", selection: $authKind) {
      Text("Bearer token").tag(ProviderAuthKind.bearer)
      Text("x-api-key header").tag(ProviderAuthKind.xApiKey)
      Text("None (local)").tag(ProviderAuthKind.none)
    }
    .onChange(of: authKind) { testResult = nil }
  }

  // Step 3: Pick models & Create
  private var step3Models: some View {
    let selectedCount = candidateModels.count { $0.enabled }
    return Form {
      Section {
        if candidateModels.isEmpty {
          Text("No models were listed automatically. You can add model IDs after creating the provider.")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
        } else {
          ForEach($candidateModels) { $model in
            Toggle(isOn: $model.enabled) {
              VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                  Text(verbatim: model.displayName)
                    .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
                    .lineLimit(1)
                  if model.recommended == true {
                    Pill("Recommended", tone: .blue)
                  }
                }
                if let ctx = model.contextWindow, ctx > 0 {
                  Text(verbatim: "\(ProviderFormat.contextTokens(ctx)) context")
                    .font(Typography.facts)
                    .foregroundStyle(Palette.ink3)
                }
              }
            }
          }
        }
      } header: {
        CountedHeader(title: Text("Enabled models"), count: selectedCount)
      }

      Section {
        Button {
          Task { await createProvider() }
        } label: {
          if saving {
            ProgressView().controlSize(.small)
          } else {
            Text("Add provider")
          }
        }
        .buttonStyle(.primary(.large, fill: true))
        .disabled(saving)
        .formBareRow()
      }
    }
  }

  // MARK: Actions

  private func loadPresets() async {
    loadingPresets = true
    defer { loadingPresets = false }
    if let state = try? await host.client.providerPresets() {
      presets = state.presets
    }
  }

  private func choosePreset(_ preset: ProviderPreset) {
    selectedPreset = preset
    name = preset.name
    anthropicUrl = preset.endpoints.anthropic ?? ""
    chatUrl = preset.endpoints.chat ?? ""
    responsesUrl = preset.endpoints.responses ?? ""
    authKind = preset.authKind
    testResult = nil
    step = .configureKey
  }

  private func chooseCustom() {
    selectedPreset = nil
    name = ""
    anthropicUrl = ""
    chatUrl = ""
    responsesUrl = ""
    authKind = .bearer
    testResult = nil
    step = .configureKey
  }

  private func runTest() async {
    testing = true
    defer { testing = false }
    do {
      testResult = try await host.client.testProvider(
        ProviderTestInput(
          endpoints: builtEndpoints,
          authKind: authKind,
          headers: selectedPreset?.headers,
          apiKey: apiKey.trimmedOrNil,
          probeMode: .models))
    } catch {
      failure = error.localizedDescription
    }
  }

  private func prepareStep3Models() {
    var byId: [String: ProviderModel] = [:]
    var ordered: [ProviderModel] = []
    if let preset = selectedPreset {
      let hasRecommended = preset.models.contains { $0.recommended == true }
      for pm in preset.models {
        let model = pm.toProviderModel(enabled: hasRecommended ? (pm.recommended == true) : true)
        byId[model.id] = model
        ordered.append(model)
      }
    }
    if let discovered = testResult?.models {
      for dm in discovered where byId[dm.id] == nil {
        let model = dm.toSyncedModel(enabled: ordered.isEmpty)
        byId[model.id] = model
        ordered.append(model)
      }
    }
    candidateModels = ordered
  }

  private func createProvider() async {
    saving = true
    defer { saving = false }
    do {
      let input = ProviderCreateInput(
        name: name.trimmingCharacters(in: .whitespacesAndNewlines),
        icon: selectedPreset?.icon,
        presetId: selectedPreset?.id,
        followPresetUpdates: selectedPreset != nil ? true : nil,
        endpoints: builtEndpoints,
        authKind: authKind,
        headers: selectedPreset?.headers,
        apiKey: apiKey.trimmedOrNil,
        currency: selectedPreset?.currency,
        balanceSpec: selectedPreset?.balance,
        models: candidateModels)
      let created = try await host.client.createProvider(input)
      onCreated(created)
      dismiss()
    } catch {
      failure = error.localizedDescription
    }
  }
}

// MARK: Supporting Provider Sheets

private struct ProviderApiKeySheet: View {
  let host: HostModel
  let provider: HostModelProvider
  let onUpdated: (HostModelProvider) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var apiKey = ""
  @State private var showKey = false
  @State private var saving = false
  @State private var failure: String?

  var body: some View {
    NavigationStack {
      Form {
        Section {
          HStack(spacing: 8) {
            Group {
              if showKey {
                TextField("sk-…", text: $apiKey)
              } else {
                SecureField("sk-…", text: $apiKey)
              }
            }
            .font(Typography.mono(14.5))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()

            Button {
              showKey.toggle()
            } label: {
              Image(icon: showKey ? .eyeOff : .eye).foregroundStyle(Palette.ink3)
            }
            .buttonStyle(.plain)
          }
        } header: {
          Text("New API key")
        } footer: {
          FormFootnoteMark {
            Text("Encrypted in \(host.displayName)'s keychain.")
          }
        }

        if provider.key.set {
          Section {
            DestructiveRow(title: Text("Clear saved key")) {
              Task { await clearKey() }
            }
          }
        }
      }
      .formPage(Text("API key"))
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            Task { await saveKey() }
          }
          .disabled(apiKey.trimmedOrNil == nil || saving)
        }
      }
      .failureAlert($failure)
    }
  }

  private func saveKey() async {
    guard let key = apiKey.trimmedOrNil else { return }
    saving = true
    defer { saving = false }
    do {
      let updated = try await host.client.setProviderApiKey(provider.id, apiKey: key)
      onUpdated(updated)
      dismiss()
    } catch {
      failure = error.localizedDescription
    }
  }

  private func clearKey() async {
    saving = true
    defer { saving = false }
    do {
      let updated = try await host.client.clearProviderApiKey(provider.id)
      onUpdated(updated)
      dismiss()
    } catch {
      failure = error.localizedDescription
    }
  }
}

private struct EditProviderSheet: View {
  let host: HostModel
  let provider: HostModelProvider
  let onUpdated: (HostModelProvider) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var name: String
  @State private var anthropicUrl: String
  @State private var chatUrl: String
  @State private var responsesUrl: String
  @State private var authKind: ProviderAuthKind
  @State private var saving = false
  @State private var failure: String?

  init(host: HostModel, provider: HostModelProvider, onUpdated: @escaping (HostModelProvider) -> Void) {
    self.host = host
    self.provider = provider
    self.onUpdated = onUpdated
    _name = State(initialValue: provider.name)
    _anthropicUrl = State(initialValue: provider.endpoints.anthropic ?? "")
    _chatUrl = State(initialValue: provider.endpoints.chat ?? "")
    _responsesUrl = State(initialValue: provider.endpoints.responses ?? "")
    _authKind = State(initialValue: provider.authKind)
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("Name", text: $name)
          Picker("Authentication", selection: $authKind) {
            Text("Bearer token").tag(ProviderAuthKind.bearer)
            Text("x-api-key header").tag(ProviderAuthKind.xApiKey)
            Text("None").tag(ProviderAuthKind.none)
          }
        }
        Section {
          TextField("Anthropic base URL", text: $anthropicUrl)
            .font(Typography.mono(14))
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
          TextField("OpenAI Chat base URL", text: $chatUrl)
            .font(Typography.mono(14))
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
          TextField("OpenAI Responses base URL", text: $responsesUrl)
            .font(Typography.mono(14))
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        } header: {
          Text("Endpoints")
        }
      }
      .formPage(Text("Edit provider"))
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") { Task { await save() } }
            .disabled(name.trimmedOrNil == nil || saving)
        }
      }
      .failureAlert($failure)
    }
  }

  private func save() async {
    guard let trimmedName = name.trimmedOrNil else { return }
    saving = true
    defer { saving = false }
    do {
      let endpoints = ProviderEndpoints(
        anthropic: anthropicUrl.trimmedOrNil,
        chat: chatUrl.trimmedOrNil,
        responses: responsesUrl.trimmedOrNil)
      let updated = try await host.client.updateProvider(
        provider.id,
        patch: ProviderUpdatePatch(name: trimmedName, endpoints: endpoints, authKind: authKind))
      onUpdated(updated)
      dismiss()
    } catch {
      failure = error.localizedDescription
    }
  }
}

private struct SetModelContextSheet: View {
  let model: ProviderModel
  let onSave: (Int) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var customText = ""

  var body: some View {
    NavigationStack {
      Form {
        Section {
          ForEach(ProviderFormat.contextWindowPresets, id: \.self) { value in
            Button {
              onSave(value)
              dismiss()
            } label: {
              HStack {
                Text(verbatim: "\(ProviderFormat.contextTokens(value)) tokens").foregroundStyle(Palette.ink)
                Spacer()
                if model.contextWindow == value {
                  Image(icon: .check).foregroundStyle(Palette.control)
                }
              }
            }
          }
        } header: {
          Text("Common context lengths")
        }

        Section {
          HStack {
            TextField("e.g. 131072", text: $customText).keyboardType(.numberPad)
            Button("Apply") {
              if let parsed = Int(customText.trimmingCharacters(in: .whitespacesAndNewlines)), parsed >= 1024 {
                onSave(parsed)
                dismiss()
              }
            }
            .buttonStyle(.primary(.small))
            .disabled((Int(customText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) < 1024)
          }
        } header: {
          Text("Custom token count")
        }
      }
      .formPage(Text("Context length"))
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
      }
    }
    .presentationDetents([.medium, .large])
  }
}

private struct AddCustomModelSheet: View {
  let host: HostModel
  let provider: HostModelProvider
  let onUpdated: (HostModelProvider) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var modelId = ""
  @State private var displayName = ""
  @State private var contextWindow = 128_000
  @State private var saving = false
  @State private var failure: String?

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("Model ID (required)", text: $modelId)
            .font(Typography.mono(14))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
          TextField("Display name (optional)", text: $displayName)
          Picker("Context length", selection: $contextWindow) {
            ForEach(ProviderFormat.contextWindowPresets, id: \.self) { size in
              Text(verbatim: ProviderFormat.contextTokens(size)).tag(size)
            }
          }
        }
      }
      .formPage(Text("Add model"))
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Add") { Task { await save() } }
            .disabled(modelId.trimmedOrNil == nil || saving)
        }
      }
      .failureAlert($failure)
    }
  }

  private func save() async {
    guard let id = modelId.trimmedOrNil else { return }
    saving = true
    defer { saving = false }
    do {
      var next = provider.models
      next.append(
        ProviderModel(
          id: id,
          name: displayName.trimmedOrNil,
          contextWindow: contextWindow,
          enabled: true,
          source: .custom))
      let updated = try await host.client.updateProvider(provider.id, patch: ProviderUpdatePatch(models: next))
      onUpdated(updated)
      dismiss()
    } catch {
      failure = error.localizedDescription
    }
  }
}

private struct ProviderModelSyncSheet: View {
  let host: HostModel
  let provider: HostModelProvider
  let syncResult: ProviderSyncModelsResult
  let onUpdated: (HostModelProvider) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var toAdd: Set<String>
  @State private var toRemove: Set<String>
  @State private var applying = false
  @State private var failure: String?

  init(
    host: HostModel, provider: HostModelProvider, syncResult: ProviderSyncModelsResult,
    onUpdated: @escaping (HostModelProvider) -> Void
  ) {
    self.host = host
    self.provider = provider
    self.syncResult = syncResult
    self.onUpdated = onUpdated
    _toAdd = State(initialValue: Set(syncResult.added.map(\.id)))
    _toRemove = State(initialValue: [])
  }

  var body: some View {
    NavigationStack {
      Form {
        if syncResult.added.isEmpty && syncResult.missing.isEmpty {
          Section {
            Text("Already up to date (^[\(syncResult.unchanged.count) model](inflect: true)).")
              .foregroundStyle(Palette.ink2)
          }
        }
        if !syncResult.added.isEmpty {
          Section {
            ForEach(syncResult.added) { model in
              Toggle(
                isOn: Binding(
                  get: { toAdd.contains(model.id) },
                  set: { if $0 { toAdd.insert(model.id) } else { toAdd.remove(model.id) } })
              ) {
                VStack(alignment: .leading, spacing: 2) {
                  Text(verbatim: model.name ?? model.id).lineLimit(1)
                  Text(verbatim: model.id).font(Typography.mono(12)).foregroundStyle(Palette.ink3).lineLimit(1)
                }
              }
            }
          } header: {
            CountedHeader(title: Text("New upstream models"), count: syncResult.added.count)
          }
        }
        if !syncResult.missing.isEmpty {
          Section {
            ForEach(syncResult.missing, id: \.self) { id in
              Toggle(
                isOn: Binding(
                  get: { toRemove.contains(id) },
                  set: { if $0 { toRemove.insert(id) } else { toRemove.remove(id) } })
              ) {
                Text(verbatim: id).font(Typography.mono(13.5))
              }
            }
          } header: {
            CountedHeader(title: Text("No longer returned upstream"), count: syncResult.missing.count)
          } footer: {
            FormFootnoteMark {
              Text("Select models to remove from this provider.")
            }
          }
        }
      }
      .formPage(Text("Sync models"))
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Apply") { Task { await applySync() } }
            .disabled((toAdd.isEmpty && toRemove.isEmpty) || applying)
        }
      }
      .failureAlert($failure)
    }
  }

  private func applySync() async {
    applying = true
    defer { applying = false }
    do {
      let addedModels = syncResult.added.filter { toAdd.contains($0.id) }.map { $0.toSyncedModel(enabled: true) }
      let updated = try await host.client.applyProviderModelSync(
        ProviderSyncApplyInput(
          providerId: provider.id,
          add: addedModels.isEmpty ? nil : addedModels,
          remove: toRemove.isEmpty ? nil : Array(toRemove)))
      onUpdated(updated)
      dismiss()
    } catch {
      failure = error.localizedDescription
    }
  }
}

// MARK: Shared Visual Helpers

private struct ProviderMarkTile: View {
  let name: String
  let kind: ProviderKind
  var large = false

  var body: some View {
    let size: CGFloat = large ? 44 : 32
    let letter = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1)).uppercased()
    ZStack {
      RoundedRectangle(cornerRadius: large ? 12 : 9, style: .continuous)
        .fill(Palette.subtle)
        .overlay(
          RoundedRectangle(cornerRadius: large ? 12 : 9, style: .continuous)
            .strokeBorder(Palette.line, lineWidth: 0.5)
        )
      if letter.isEmpty {
        Image(icon: .plug).font(Typography.icon(large ? 20 : 16)).foregroundStyle(Palette.ink2)
      } else {
        Text(verbatim: letter)
          .font(Typography.scaled(large ? 18 : 14, .semibold, relativeTo: .headline))
          .foregroundStyle(Palette.ink)
      }
    }
    .frame(width: size, height: size)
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

private extension String {
  var trimmedOrNil: String? {
    let t = trimmingCharacters(in: .whitespacesAndNewlines)
    return t.isEmpty ? nil : t
  }
}
