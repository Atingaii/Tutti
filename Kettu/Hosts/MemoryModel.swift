import KettuKit
import Observation
import SwiftUI

/// One host's memory as Settings › Memory, Bot Memory, and entry pages show it: read when a page
/// that needs it appears, and again on `memory.changed`, `plugins.changed`, each connection, and
/// each return to the foreground while one does. Memory is kept per host, so each host has its own.
@Observable
final class HostMemory {
  /// Default page size for external / paginated `memory.query` requests.
  static let pageSize = 30

  /// A layer as last read: its entries, pagination metadata, or why they could not be read.
  struct Layer {
    var entries: [MemoryEntry]?
    var hasMore: Bool = false
    var total: Int?
    var mode: String?
    var loadingMore: Bool = false
    var error: String?
  }

  let host: HostModel
  private(set) var overview: MemoryOverview?
  /// Why the overview could not be read, as when the host is older than memory.
  private(set) var error: String?
  /// The layers a page asked for, kept current while one shows.
  private(set) var layers: [MemoryScope: Layer] = [:]
  /// Individual entries fetched on demand via `memory.get` (e.g. beyond the first page).
  private(set) var singleEntries: [MemoryScope: [String: MemoryEntry]] = [:]
  /// What the agents' own memories hold not imported yet, read while the overview says there is some.
  private(set) var scan: MemoryImportScan?
  private(set) var scanError: String?

  @ObservationIgnored private var followers = 0
  @ObservationIgnored private var following: Task<Void, Never>?

  /// Weak-key map tied to HostModel lifetime so removed hosts release cleanly.
  private static let memories = NSMapTable<HostModel, HostMemory>.weakToStrongObjects()

  /// The host's memory, the same one for every page.
  static func of(_ host: HostModel) -> HostMemory {
    if let memory = memories.object(forKey: host) { return memory }
    let memory = HostMemory(host: host)
    memories.setObject(memory, forKey: host)
    return memory
  }

  private init(host: HostModel) {
    self.host = host
  }

  // MARK: Provider & capability resolution

  var providers: MemoryProvidersConfig {
    overview?.resolvedProviders ?? MemoryProvidersConfig()
  }

  var availableBackends: [PluginMemoryBackendInfo] {
    overview?.backends ?? []
  }

  func layerStatus(_ layer: MemoryLayer) -> MemoryLayerBackendStatus {
    overview?.layerStatus(layer) ?? .builtinReady
  }

  func backendInfo(_ backendId: String) -> PluginMemoryBackendInfo? {
    availableBackends.first { $0.id == backendId }
  }

  func backendDisplayName(_ backendId: String) -> String {
    if backendId == MemoryProvidersConfig.builtinBackendId {
      return String(localized: "Built-in")
    }
    if let info = backendInfo(backendId) { return info.name }
    if let parsed = MemoryProvidersConfig.parsePluginBackendId(backendId) { return parsed.backendId }
    return backendId
  }

  func pluginId(for backendId: String) -> String? {
    MemoryProvidersConfig.parsePluginBackendId(backendId)?.pluginId
  }

  func canWrite(_ layer: MemoryLayer) -> Bool {
    let status = layerStatus(layer)
    return status.isReady && status.resolvedCapabilities.write
  }

  func canUpdate(_ layer: MemoryLayer, entry: MemoryEntry) -> Bool {
    let status = layerStatus(layer)
    return status.isReady && status.resolvedCapabilities.update && !entry.isReadOnly
  }

  func canDelete(_ layer: MemoryLayer, entry: MemoryEntry) -> Bool {
    let status = layerStatus(layer)
    return status.isReady && status.resolvedCapabilities.delete && !entry.isReadOnly
  }

  func canMoveToGlobal(from sourceLayer: MemoryLayer, entry: MemoryEntry) -> Bool {
    canDelete(sourceLayer, entry: entry) && canWrite(.global)
  }

  // MARK: Layer accessors

  /// A layer's entries, newest updated first; nil until read.
  func entries(_ scope: MemoryScope) -> [MemoryEntry]? {
    if scope == .global {
      if layerStatus(.global).isExternal {
        return layers[.global]?.entries
      }
      return layers[.global]?.entries ?? overview?.global
    }
    return layers[scope]?.entries
  }

  func entry(_ scope: MemoryScope, id: String) -> MemoryEntry? {
    entries(scope)?.first { $0.id == id } ?? singleEntries[scope]?[id]
  }

  func layerError(_ scope: MemoryScope) -> String? { layers[scope]?.error }
  func hasMore(_ scope: MemoryScope) -> Bool { layers[scope]?.hasMore ?? false }
  func isLoadingMore(_ scope: MemoryScope) -> Bool { layers[scope]?.loadingMore ?? false }
  func totalCount(_ scope: MemoryScope) -> Int? { layers[scope]?.total }
  func layerMode(_ scope: MemoryScope) -> String? { layers[scope]?.mode }

  // MARK: Following & loading

  /// Keeps the memory current while the calling page shows.
  func follow() async {
    followers += 1
    if following == nil {
      following = Task { [weak self] in await self?.run() }
    }
    // Held until the page goes, which cancels this task.
    while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
    followers -= 1
    if followers == 0 {
      following?.cancel()
      following = nil
    }
  }

  private func run() async {
    let updates = host.updates()
    await load()
    for await update in updates {
      switch update {
      case .connected, .foreground: await load()
      case .event(let json)
      where json["type"]?.stringValue == "memory.changed" || json["type"]?.stringValue == "plugins.changed":
        await load()
      default: break
      }
    }
  }

  /// Reads the overview and every layer asked for again.
  func load() async {
    guard host.state.isConnected else { return }
    do {
      let read = try await host.client.memoryOverview()
      overview = read
      error = nil
      if read.importable > 0 { await readScan() } else { scan = nil }
    } catch {
      self.error = MemoryText.failure(error)
    }
    if layerStatus(.global).isExternal {
      await readLayer(.global)
    } else {
      layers[.global] = nil
    }
    for scope in layers.keys where scope != .global {
      await readLayer(scope)
    }
  }

  /// Reads a layer the first time a page asks for it; `load` keeps it current after.
  func want(_ scope: MemoryScope) async {
    if scope == .global, layerStatus(.global).isBuiltin, overview != nil { return }
    guard layers[scope]?.entries == nil else { return }
    if layers[scope] == nil { layers[scope] = Layer() }
    await readLayer(scope)
  }

  /// Reads the first page of a layer again, as Try again does.
  func readLayer(_ scope: MemoryScope) async {
    guard host.state.isConnected else { return }
    if layerStatus(scope.layer).isDegraded {
      layers[scope] = Layer()
      return
    }
    do {
      let page = try await host.client.queryMemory(scope, offset: 0, limit: Self.pageSize)
      layers[scope] = Layer(
        entries: page.items,
        hasMore: page.hasMore,
        total: page.total,
        mode: page.mode
      )
    } catch let err as HostRequestError where err.isUnsupportedMethod {
      do {
        layers[scope] = Layer(entries: try await host.client.memoryEntries(scope))
      } catch {
        layers[scope] = Layer(entries: layers[scope]?.entries, error: MemoryText.failure(error))
      }
    } catch {
      layers[scope] = Layer(entries: layers[scope]?.entries, error: MemoryText.failure(error))
    }
  }

  /// Loads the next page for `scope` and appends deduplicated items.
  func loadMore(_ scope: MemoryScope) async {
    guard host.state.isConnected,
      var layer = layers[scope],
      let current = layer.entries,
      layer.hasMore,
      !layer.loadingMore
    else { return }
    layer.loadingMore = true
    layer.error = nil
    layers[scope] = layer
    do {
      let page = try await host.client.queryMemory(scope, offset: current.count, limit: Self.pageSize)
      let seen = Set(current.map(\.id))
      let merged = current + page.items.filter { !seen.contains($0.id) }
      layers[scope] = Layer(
        entries: merged,
        hasMore: page.hasMore,
        total: page.total ?? layer.total,
        mode: page.mode ?? layer.mode,
        loadingMore: false,
        error: nil
      )
    } catch {
      var failed = layers[scope] ?? layer
      failed.loadingMore = false
      failed.error = MemoryText.failure(error)
      layers[scope] = failed
    }
  }

  /// Queries a layer with optional search text and pagination, falling back cleanly on older hosts.
  func query(
    _ scope: MemoryScope, query: String? = nil, offset: Int = 0, limit: Int = pageSize
  ) async throws -> MemoryListResult {
    do {
      return try await host.client.queryMemory(scope, query: query, offset: offset, limit: limit)
    } catch let err as HostRequestError where err.isUnsupportedMethod {
      let source: [MemoryEntry]
      if let cached = entries(scope) {
        source = cached
      } else {
        source = try await host.client.memoryEntries(scope)
      }
      let needle = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let filtered =
        needle.isEmpty
        ? source
        : source.filter {
          "\($0.title)\n\($0.description)\n\($0.body)".localizedStandardContains(needle)
        }
      return MemoryListResult(items: filtered, hasMore: false, total: filtered.count, mode: "keyword")
    }
  }

  /// Fetches a single entry via `memory.get`, caching it locally for detail views.
  @discardableResult
  func fetchEntry(_ scope: MemoryScope, id: String) async throws -> MemoryEntry? {
    guard host.state.isConnected else { return entry(scope, id: id) }
    do {
      let fetched = try await host.client.memoryEntry(scope, id: id)
      if let fetched {
        singleEntries[scope, default: [:]][id] = fetched
      } else {
        singleEntries[scope]?[id] = nil
      }
      return fetched
    } catch let err as HostRequestError where err.isUnsupportedMethod {
      await readLayer(scope)
      return entry(scope, id: id)
    }
  }

  func readScan() async {
    do {
      scan = try await host.client.memoryImportScan()
      scanError = nil
    } catch {
      scanError = MemoryText.failure(error)
    }
  }

  // MARK: Changes, each checked on the host

  func setEnabled(_ enabled: Bool) async throws {
    try await host.client.setMemoryEnabled(enabled)
    overview?.enabled = enabled
  }

  func setBotEnabled(_ enabled: Bool) async throws {
    try await host.client.setBotMemoryEnabled(enabled)
    overview?.botEnabled = enabled
  }

  /// Updates per-layer memory provider routing and refreshes the overview and active layers.
  @discardableResult
  func setProviders(_ config: MemoryProvidersConfig) async throws -> MemoryProvidersConfig {
    let updated = try await host.client.setMemoryProviders(config)
    singleEntries.removeAll()
    await load()
    return updated
  }

  /// Writes the user's entry, a new one when `id` is nil; the host's answer shows at once,
  /// before its `memory.changed`.
  func save(_ scope: MemoryScope, id: String?, draft: MemoryDraft) async throws -> MemoryEntry {
    let saved = try await host.client.saveMemory(scope, id: id, draft: draft)
    keep(saved, in: scope, isNew: id == nil)
    if scope.botId != nil { Task { await host.refreshBots() } }
    return saved
  }

  func remove(_ scope: MemoryScope, id: String) async throws {
    try await host.client.removeMemory(scope, id: id)
    drop(id, from: scope)
    if scope.botId != nil { Task { await host.refreshBots() } }
  }

  func moveToGlobal(project: String, id: String) async throws -> MemoryEntry {
    let moved = try await host.client.moveMemoryToGlobal(project: project, id: id)
    drop(id, from: .project(project))
    keep(moved, in: .global, isNew: true)
    return moved
  }

  func importMemory(_ sources: [MemoryImportSource], global: [String]) async throws -> MemoryImportResult {
    let result = try await host.client.importMemory(sources, global: global)
    await load()
    return result
  }

  private func keep(_ entry: MemoryEntry, in scope: MemoryScope, isNew: Bool) {
    singleEntries[scope, default: [:]][entry.id] = entry
    let existing = self.entries(scope) ?? []
    let hadEntry = existing.contains { $0.id == entry.id }
    var entries = existing.filter { $0.id != entry.id }
    entries.insert(entry, at: 0)
    set(entries, in: scope, totalDelta: (isNew && !hadEntry) ? 1 : 0)
  }

  private func drop(_ id: String, from scope: MemoryScope) {
    singleEntries[scope]?[id] = nil
    guard let entries = entries(scope) else { return }
    let hadEntry = entries.contains { $0.id == id }
    set(entries.filter { $0.id != id }, in: scope, totalDelta: hadEntry ? -1 : 0)
  }

  private func set(_ entries: [MemoryEntry], in scope: MemoryScope, totalDelta: Int = 0) {
    if scope == .global, layerStatus(.global).isBuiltin, overview != nil {
      overview?.global = entries
      if layers[.global] == nil { return }
    }
    var layer = layers[scope] ?? Layer()
    layer.entries = entries
    layer.error = nil
    if let total = layer.total {
      layer.total = max(0, total + totalDelta)
    }
    layers[scope] = layer
  }
}

/// What the memory pages say for the host's answers and provider metadata.
enum MemoryText {
  /// Why a memory request failed: the refusal's reason in clear words, else the host's own.
  static func failure(_ error: any Error) -> String {
    switch MemoryRefusal(error) {
    case .secret:
      String(localized: "This looks like it holds a secret, such as a key or a password. Memory never keeps those.")
    case .full: String(localized: "This memory is full. Delete some entries first.")
    case .changed: String(localized: "The memory changed after this write, so it stays as it is.")
    case .gone: String(localized: "This write can no longer be undone.")
    case .off: String(localized: "Memory is turned off.")
    case .notFound: String(localized: "This memory entry is no longer here.")
    case .readOnly: String(localized: "This memory layer or entry is read-only and cannot be modified.")
    case .unavailable: error.localizedDescription
    case .conflict, .invalid, nil: error.localizedDescription
    }
  }

  /// Who wrote an entry last: its agent, or the user.
  static func writer(_ entry: MemoryEntry, on host: HostModel) -> String {
    entry.source.agentId.map { host.agentName($0) } ?? String(localized: "You")
  }

  /// Renders a memory entry as plain Markdown for copying to the clipboard.
  static func markdown(for entry: MemoryEntry) -> String {
    ["# \(entry.title)", entry.description, entry.body]
      .filter { !$0.isEmpty }
      .joined(separator: "\n\n")
  }

  /// Short layer title ("Global", "Project", "Bot").
  static func layerName(_ layer: MemoryLayer) -> String {
    switch layer {
    case .global: String(localized: "Global")
    case .project: String(localized: "Project")
    case .bot: String(localized: "Bot")
    }
  }

  /// Descriptive layer title ("Global memory", "Project memory", "Bot memory").
  static func layerShortName(_ layer: MemoryLayer) -> String {
    switch layer {
    case .global: String(localized: "Global memory")
    case .project: String(localized: "Project memory")
    case .bot: String(localized: "Bot memory")
    }
  }

  /// Formats a list of memory layers using locale-appropriate list punctuation.
  static func formattedLayers(_ layers: [MemoryLayer]) -> String {
    layers.map(layerName).formatted(.list(type: .and))
  }

  /// Human-readable label for a non-ready backend state; nil when `"ready"`.
  static func stateLabel(_ state: String) -> String? {
    switch state {
    case "needs_setup": String(localized: "Needs setup")
    case "disabled": String(localized: "Disabled")
    case "error": String(localized: "Error")
    case "missing": String(localized: "Not installed")
    default: nil
    }
  }

  /// Tone matching a backend state for badges and indicators.
  static func stateTone(_ state: String) -> Tone {
    switch state {
    case "ready": .ok
    case "needs_setup": .warn
    case "error", "missing": .bad
    default: .neutral
    }
  }

  static func degradedTitle(provider: String, state: String) -> String {
    switch state {
    case "needs_setup": String(localized: "\(provider) needs setup")
    case "disabled": String(localized: "\(provider) is disabled")
    case "missing": String(localized: "\(provider) is not installed")
    default: String(localized: "\(provider) is unavailable")
    }
  }

  static func degradedBody(state: String) -> String {
    switch state {
    case "needs_setup":
      String(
        localized:
          "Finish configuring this plugin before Tutti can read or write this memory layer. Your local Markdown files are untouched."
      )
    case "disabled":
      String(
        localized:
          "Turn this plugin back on in Marketplace, or switch this layer back to Tutti built-in. Your local Markdown files are untouched."
      )
    case "missing":
      String(
        localized:
          "Install this plugin to restore access to this layer, or switch back to Tutti built-in. Your local Markdown files are untouched."
      )
    default:
      String(
        localized:
          "Check the plugin\u{2019}s status and settings, or switch this layer back to Tutti built-in. Your local Markdown files are untouched."
      )
    }
  }
}
