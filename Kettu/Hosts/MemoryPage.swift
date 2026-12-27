import KettuKit
import SwiftUI

/// What a computer's agents remember: the switches, where it is kept, a search over all of it, then
/// what holds everywhere, each project's and each Bot's, and what the agents' own memories still
/// hold to import.
struct HostMemoryPage: View {
  let host: HostModel
  @Environment(AppModel.self) private var app: AppModel?
  @State private var query = ""
  @State private var adding: MemoryScope?
  @State private var importing = false
  @State private var allProjects = false
  /// A switch's new position while the host has not answered.
  @State private var wanted: Bool?
  @State private var wantedBots: Bool?
  @State private var saving = false
  @State private var latest: [String: String] = [:]
  @State private var found: [MemoryScope: MemorySearchPage] = [:]
  @State private var searching = false
  @State private var failure: String?

  private static let shortGlobal = 3
  private static let shortProjects = 6

  private var memory: HostMemory { HostMemory.of(host) }
  private var needle: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var connected: Bool { host.state.isConnected }

  var body: some View {
    Form {
      if let overview = memory.overview {
        switches(overview)
        Section {
          SearchField(prompt: Text("Search memory"), text: $query, raised: true).formBareRow()
        }
        if needle.isEmpty { list(overview) } else { results(overview) }
      } else {
        Section {
          MemoryStatusRow(host: host, error: memory.error) { Task { await memory.load() } }
        }
      }
    }
    .formPage(Text("Memory"), computer: host)
    .toolbar {
      if let overview = memory.overview, memory.canWrite(.global) || memory.canWrite(.project) {
        ToolbarItem(placement: .topBarTrailing) {
          PopButton {
            addItems(overview)
          } label: {
            Image(icon: .plus).font(Typography.icon(19)).frame(width: 30, height: 30).contentShape(Rectangle())
          }
          .disabled(!connected)
          .accessibilityLabel("Add memory")
        }
      }
    }
    .task { await memory.follow() }
    .task(id: memory.overview?.projects) { await readLatest() }
    .task(id: "\(needle)\n\(connected)") { await search() }
    .navigationDestination(item: $adding) { MemoryEntryPage(host: host, scope: $0, id: nil) }
    .drawer(isPresented: $importing) { MemoryImportDrawer(host: host) }
    .failureAlert($failure)
  }

  private func addItems(_ overview: MemoryOverview) -> [PopItem] {
    var items: [PopItem] = []
    if memory.canWrite(.global) {
      items.append(.row(String(localized: "For every session"), icon: .globe) { adding = .global })
    }
    if memory.canWrite(.project), !overview.projects.isEmpty {
      if !items.isEmpty { items.append(.line) }
      items += overview.projects.map { project in
        .row(project.name, art: ProjectIconMark(icon: host.projectIcon(project.path), size: 19, fallback: .folder())) {
          adding = .project(project.path)
        }
      }
    }
    return items
  }

  // MARK: Switches

  private func switches(_ overview: MemoryOverview) -> some View {
    let on = wanted ?? overview.enabled
    return Section {
      SetSwitch(
        Text("Use memory"),
        note: on
          ? Text("Every agent gets it when a session starts, and can add to it")
          : Text("Off, so each agent goes back to its own"),
        on: Binding(get: { on }, set: { next in set($wanted, next) { try await memory.setEnabled(next) } })
      )
      .disabled(!connected || wanted != nil)
      if let bots = wantedBots ?? overview.botEnabled {
        SetSwitch(
          Text("Bot memory"), note: Text("Each Bot keeps its own across chats"),
          on: Binding(get: { bots }, set: { next in set($wantedBots, next) { try await memory.setBotEnabled(next) } })
        )
        .disabled(!connected || wantedBots != nil)
      }
      if on { place(overview) }
    }
  }

  private func set(_ wanted: Binding<Bool?>, _ next: Bool, _ run: @escaping () async throws -> Void) {
    wanted.wrappedValue = next
    Task {
      do { try await run() } catch { failure = MemoryText.failure(error) }
      wanted.wrappedValue = nil
    }
  }

  // MARK: Where it is kept

  private func place(_ overview: MemoryOverview) -> some View {
    let config = overview.resolvedProviders
    let several = config.activeOverrideCount > 0
    return SetMenu(
      Text("Where it is kept"), note: several ? Text("Not the same for every kind") : nil,
      value: Text(verbatim: memory.backendDisplayName(config.defaultBackend))
    ) { placeItems(overview) }
    .disabled(!connected || saving)
  }

  private func placeItems(_ overview: MemoryOverview) -> [PopItem] {
    let config = overview.resolvedProviders
    var items = backends(overview, chosen: config.defaultBackend, for: nil) { choose($0) }
    items.append(.line)
    if !overview.backends.isEmpty {
      for layer in MemoryLayer.allCases {
        let own = config.layerOverrides?[layer]
        let choices: [PopItem] =
          [.row(String(localized: "The same as the rest"), on: own == nil) { choose(nil, for: layer) }, .line]
          + backends(overview, chosen: own, for: layer) { choose($0, for: layer) }
        items.append(
          .more(MemoryText.layerShortName(layer), value: own.map { memory.backendDisplayName($0) }, choices))
      }
      items.append(.line)
    }
    if let plugin = memory.pluginId(for: config.defaultBackend) {
      items.append(
        .row(String(localized: "Set it up"), icon: .settings) {
          app?.open(.plugin(hostId: host.id, pluginId: plugin))
        })
    }
    items.append(
      .row(String(localized: "Find another in the Marketplace"), icon: .marketplace) {
        app?.open(.marketplace(hostId: host.id, tab: .plugins))
      })
    return items
  }

  private func backends(
    _ overview: MemoryOverview, chosen: String?, for layer: MemoryLayer?, pick: @escaping (String) -> Void
  ) -> [PopItem] {
    let builtin = MemoryProvidersConfig.builtinBackendId
    let usable = overview.backends.filter { layer.map($0.layers.contains) ?? true }
    var items: [PopItem] = [
      .row(memory.backendDisplayName(builtin), icon: .database, on: chosen == builtin) { pick(builtin) }
    ]
    items += usable.map { backend in
      .row(
        backend.name, icon: .puzzle, value: MemoryText.stateLabel(backend.state), warm: backend.state != "ready",
        on: chosen == backend.id
      ) { pick(backend.id) }
    }
    if let chosen, chosen != builtin, !usable.contains(where: { $0.id == chosen }) {
      items.append(
        .row(
          memory.backendDisplayName(chosen), icon: .puzzle, value: MemoryText.stateLabel("missing"), warm: true,
          on: true, disabled: true
        ) {})
    }
    return items
  }

  private func choose(_ backend: String) {
    let result = memory.providers.selectingDefault(backend, backends: memory.availableBackends)
    save(result.next) {
      guard let routed = result.routedPartial else { return }
      let layers = MemoryText.formattedLayers(routed.layers)
      app?.toast = Toast(
        message: String(localized: "\(routed.backend.name) only keeps \(layers). The rest stays where it was."),
        action: String(localized: "OK"), seconds: 4
      ) {}
    }
  }

  private func choose(_ backend: String?, for layer: MemoryLayer) {
    save(memory.providers.settingOverride(layer: layer, backendId: backend)) {}
  }

  private func save(_ config: MemoryProvidersConfig, then: @escaping () -> Void) {
    saving = true
    Task {
      defer { saving = false }
      do {
        _ = try await memory.setProviders(config)
        then()
      } catch {
        failure = MemoryText.failure(error)
      }
    }
  }

  // MARK: The list

  @ViewBuilder private func list(_ overview: MemoryOverview) -> some View {
    global
    projects(overview)
    bots
    if overview.importable > 0 {
      Section {
        SetAction {
          importing = true
        } row: {
          SetRow(
            Text("Import agents' memories"), lead: .icon(.download),
            value: Text("\(memory.scan?.count ?? overview.importable) found"))
        }
        .disabled(!connected)
      }
    }
  }

  private var global: some View {
    let status = memory.layerStatus(.global)
    let entries = memory.entries(.global)
    let total = memory.totalCount(.global) ?? entries?.count
    return Section {
      if status.isDegraded {
        MemoryDegradedCard(host: host, layer: .global, status: status)
      } else if let entries {
        let cut = entries.count > Self.shortGlobal + 1 || memory.hasMore(.global)
        if entries.isEmpty {
          SetRow(
            Text("Nothing here yet"),
            note: Text("Agents note what they learn about you, and ask before keeping it."), lead: .icon(.memory),
            noteLines: nil
          ) {}
        }
        ForEach(cut ? Array(entries.prefix(Self.shortGlobal)) : entries) {
          MemoryRow(host: host, scope: .global, entry: $0)
        }
        if cut {
          SetPush {
            MemoryLayerPage(host: host, scope: .global)
          } label: {
            SetRow(Text("\((total ?? entries.count) - Self.shortGlobal) more"), lead: .icon(.more)) {}
          }
        }
      } else {
        MemoryStatusRow(host: host, error: memory.layerError(.global)) {
          Task { await memory.readLayer(.global) }
        }
      }
    } header: {
      SetHead(Text("Global"), count: status.isDegraded ? nil : total)
    }
  }

  @ViewBuilder private func projects(_ overview: MemoryOverview) -> some View {
    let status = memory.layerStatus(.project)
    let kept = overview.projects.filter { $0.count > 0 || $0.countUnknown == true }
    if status.isDegraded || !kept.isEmpty {
      let shown = allProjects || kept.count <= Self.shortProjects + 1 ? kept : Array(kept.prefix(Self.shortProjects))
      Section {
        if status.isDegraded {
          MemoryDegradedCard(host: host, layer: .project, status: status)
        } else {
          ForEach(shown) { project in
            SetPush {
              MemoryLayerPage(host: host, scope: .project(project.path))
            } label: {
              SetRow(
                Text(verbatim: project.name), note: latest[project.path].map { Text(verbatim: $0) },
                lead: .view(ProjectIconMark(icon: host.projectIcon(project.path), size: 21, fallback: .folder())),
                value: project.countUnknown == true ? nil : Text(project.count, format: .number))
            }
          }
          if shown.count < kept.count {
            Button {
              withAnimation(.snappy) { allProjects = true }
            } label: {
              SetRow(Text("\(kept.count - shown.count) more"), lead: .icon(.more)) {}
            }
          }
        }
      } header: {
        SetHead(Text("Projects"), count: status.isDegraded ? nil : kept.reduce(0) { $0 + $1.count })
      }
    }
  }

  @ViewBuilder private var bots: some View {
    let bots = host.bots.filter { $0.memoryCount > 0 }
    if !bots.isEmpty {
      Section {
        ForEach(bots) { bot in
          SetLink(.botPanel(BotPanelRoute(hostId: host.id, botId: bot.id, tab: .memory))) {
            SetRow(
              Text(verbatim: bot.name),
              lead: .view(
                BotAvatarView(avatar: bot.avatar, size: 24, host: host, botId: bot.id, fallbackName: bot.name)),
              value: Text(bot.memoryCount, format: .number))
          }
        }
      } header: {
        Text("Bots")
      }
    }
  }

  /// The newest thing remembered of each project shown, one line under its name.
  private func readLatest() async {
    guard connected, memory.layerStatus(.project).isReady else { return }
    let kept = (memory.overview?.projects ?? []).filter { $0.count > 0 }.prefix(12)
    for project in kept {
      guard !Task.isCancelled else { return }
      let page = try? await memory.query(.project(project.path), limit: 1)
      if let title = page?.items.first?.title { latest[project.path] = title }
    }
  }

  // MARK: Search

  @ViewBuilder private func results(_ overview: MemoryOverview) -> some View {
    let scopes = scopes(overview).filter { found[$0]?.items.isEmpty == false }
    ForEach(scopes, id: \.self) { scope in
      let page = found[scope] ?? MemorySearchPage()
      Section {
        ForEach(page.items) { MemoryRow(host: host, scope: scope, entry: $0) }
        if page.hasMore {
          MemoryMoreRow(loading: page.loadingMore) { Task { await more(scope) } }.disabled(!connected)
        }
      } header: {
        SetHead(
          scope.project.map { Text(verbatim: host.projectName($0)) } ?? Text("Global"),
          count: page.total ?? page.items.count)
      }
    }
    if let error = found.values.lazy.compactMap(\.error).first {
      Section {
        MemoryStatusRow(host: host, error: error) { Task { await search() } }
      }
    } else if scopes.isEmpty {
      Section {
        if searching {
          FormLoadingRow()
        } else {
          SetRow(Text("Nothing matches “\(needle)”"), lead: .icon(.search)) {}
        }
      }
    }
  }

  private func scopes(_ overview: MemoryOverview) -> [MemoryScope] {
    var scopes: [MemoryScope] = memory.layerStatus(.global).isReady ? [.global] : []
    if memory.layerStatus(.project).isReady {
      scopes += overview.projects.filter { $0.count > 0 || $0.countUnknown == true }.map { .project($0.path) }
    }
    return scopes
  }

  private func search() async {
    guard !needle.isEmpty, connected, let overview = memory.overview else {
      found = [:]
      searching = false
      return
    }
    searching = true
    try? await Task.sleep(for: .milliseconds(300))
    guard !Task.isCancelled else { return }
    let text = needle
    // All at once; one that is slow does not hold the others up.
    let asked = scopes(overview).map { scope in (scope, Task { await first(scope, text) }) }
    var next: [MemoryScope: MemorySearchPage] = [:]
    for (scope, answer) in asked { next[scope] = await answer.value }
    guard !Task.isCancelled else { return }
    found = next
    searching = false
  }

  private func first(_ scope: MemoryScope, _ text: String) async -> MemorySearchPage {
    do {
      let page = try await memory.query(scope, query: text)
      return MemorySearchPage(items: page.items, hasMore: page.hasMore, total: page.total, mode: page.mode)
    } catch {
      return MemorySearchPage(error: MemoryText.failure(error))
    }
  }

  private func more(_ scope: MemoryScope) async {
    guard let page = found[scope], page.hasMore, !page.loadingMore else { return }
    found[scope]?.loadingMore = true
    defer { found[scope]?.loadingMore = false }
    do {
      let next = try await memory.query(scope, query: needle, offset: page.items.count)
      let seen = Set(page.items.map(\.id))
      found[scope]?.items += next.items.filter { !seen.contains($0.id) }
      found[scope]?.hasMore = next.hasMore
    } catch {
      failure = MemoryText.failure(error)
    }
  }
}

/// Everything remembered in one place: for every session, or for one project.
struct MemoryLayerPage: View {
  let host: HostModel
  let scope: MemoryScope
  @State private var adding = false

  private var memory: HostMemory { HostMemory.of(host) }

  var body: some View {
    let status = memory.layerStatus(scope.layer)
    Form {
      Section {
        if status.isDegraded {
          MemoryDegradedCard(host: host, layer: scope.layer, status: status)
        } else if let entries = memory.entries(scope) {
          if entries.isEmpty {
            SetRow(
              Text("Nothing here yet"), note: Text("Agents note how to run it, its pitfalls and what was decided."),
              lead: .icon(.memory), noteLines: nil
            ) {}
          }
          ForEach(entries) { MemoryRow(host: host, scope: scope, entry: $0) }
          if memory.hasMore(scope) {
            MemoryMoreRow(loading: memory.isLoadingMore(scope)) { Task { await memory.loadMore(scope) } }
              .disabled(!host.state.isConnected)
          }
        } else {
          MemoryStatusRow(host: host, error: memory.layerError(scope)) { Task { await memory.readLayer(scope) } }
        }
      } footer: {
        FormFootnoteMark {
          if status.isExternal {
            Text("Kept by \(memory.backendDisplayName(status.backendId)), and not part of cloud sync.")
          } else {
            Text("Kept on \(host.displayName). Cloud sync carries it to your other computers, end-to-end encrypted.")
          }
        }
      }
    }
    .formPage(scope.project.map { Text(verbatim: host.projectName($0)) } ?? Text("Global"), subtitle: Text("Memory"))
    .toolbar {
      if memory.canWrite(scope.layer) {
        ToolbarItem(placement: .topBarTrailing) {
          Button("Add memory", image: .plus) { adding = true }.disabled(!host.state.isConnected)
        }
      }
    }
    .navigationDestination(isPresented: $adding) { MemoryEntryPage(host: host, scope: scope, id: nil) }
    .task { await memory.follow() }
    .task(id: host.state.isConnected) { await memory.want(scope) }
  }
}

/// The next page of a long list.
private struct MemoryMoreRow: View {
  let loading: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      SetRow(Text("Show more"), lead: .icon(.more)) {
        if loading { ProgressView().controlSize(.small) }
      }
    }
    .disabled(loading)
  }
}

/// An entry in a list: what it says in short, and the line agents see.
struct MemoryRow: View {
  let host: HostModel
  let scope: MemoryScope
  let entry: MemoryEntry

  var body: some View {
    SetPush {
      MemoryEntryPage(host: host, scope: scope, id: entry.id)
    } label: {
      SetRow(
        Text(verbatim: entry.title), note: entry.description.isEmpty ? nil : Text(verbatim: entry.description),
        lead: .icon(.memory)
      ) {
        if entry.isReadOnly {
          Image(icon: .lock).font(Typography.icon(14)).foregroundStyle(Palette.faint).accessibilityLabel("Read-only")
        }
      }
    }
  }
}

/// A row that stands in while memory is read, or says why it could not be, with Try again.
struct MemoryStatusRow: View {
  let host: HostModel
  let error: String?
  let retry: () -> Void

  var body: some View {
    HStack(spacing: 10) {
      if !host.state.isConnected {
        Image(icon: .unavailable).foregroundStyle(.tertiary)
        Text("Opens once \(host.displayName) is online.")
      } else if let error {
        Image(icon: .alertCircle).foregroundStyle(Palette.danger)
        Text("Memory could not be read: \(error)").frame(maxWidth: .infinity, alignment: .leading)
        Button("Try again", action: retry)
          .buttonStyle(.secondary(.small))
          .fixedSize()
      } else {
        DotMatrix(phase: .chase, size: 14, tint: Palette.ink3)
        Text("Reading from \(host.displayName)\u{2026}")
      }
    }
    .font(.subheadline)
    .foregroundStyle(.secondary)
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}
