import KettuKit
import Observation
import SwiftUI

/// One host's memory as Settings › Memory and an entry's page show it: read when a page that
/// needs it appears, and again on `memory.changed`, each connection and each return to the
/// foreground while one does. Memory is kept per host, so each host has its own.
@Observable
final class HostMemory {
  /// A layer as last read: its entries, or why they could not be read.
  struct Layer {
    var entries: [MemoryEntry]?
    var error: String?
  }

  let host: HostModel
  private(set) var overview: MemoryOverview?
  /// Why the overview could not be read, as when the host is older than memory.
  private(set) var error: String?
  /// The layers a page asked for, kept current while one shows.
  private(set) var layers: [MemoryScope: Layer] = [:]
  /// What the agents' own memories hold not imported yet, read while the overview says there is some.
  private(set) var scan: MemoryImportScan?
  private(set) var scanError: String?
  /// The project the list shows, as the user chose it; nil takes the default.
  var chosenProject: String?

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

  /// The project the list shows: the one chosen, else the first that holds entries, else the first.
  var project: MemoryProject? {
    guard let projects = overview?.projects else { return nil }
    return projects.first { $0.path == chosenProject } ?? projects.first { $0.count > 0 } ?? projects.first
  }

  /// A layer's entries, newest updated first; nil until read.
  func entries(_ scope: MemoryScope) -> [MemoryEntry]? {
    layers[scope]?.entries ?? (scope == .global ? overview?.global : nil)
  }

  func layerError(_ scope: MemoryScope) -> String? { layers[scope]?.error }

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
      case .event(let json) where json["type"]?.stringValue == "memory.changed": await load()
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
    for scope in layers.keys { await readLayer(scope) }
  }

  /// Reads a layer the first time a page asks for it; `load` keeps it current after.
  func want(_ scope: MemoryScope) async {
    guard layers[scope]?.entries == nil, scope != .global || overview == nil else { return }
    if layers[scope] == nil { layers[scope] = Layer() }
    await readLayer(scope)
  }

  /// Reads a layer again, as Try again does.
  func readLayer(_ scope: MemoryScope) async {
    guard host.state.isConnected else { return }
    do {
      layers[scope] = Layer(entries: try await host.client.memoryEntries(scope))
    } catch {
      layers[scope] = Layer(entries: layers[scope]?.entries, error: MemoryText.failure(error))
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

  /// Writes the user's entry, a new one when `id` is nil; the host's answer shows at once,
  /// before its `memory.changed`.
  func save(_ scope: MemoryScope, id: String?, draft: MemoryDraft) async throws -> MemoryEntry {
    let saved = try await host.client.saveMemory(scope, id: id, draft: draft)
    keep(saved, in: scope)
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
    keep(moved, in: .global)
    return moved
  }

  func importMemory(_ sources: [MemoryImportSource], global: [String]) async throws -> MemoryImportResult {
    let result = try await host.client.importMemory(sources, global: global)
    await load()
    return result
  }

  private func keep(_ entry: MemoryEntry, in scope: MemoryScope) {
    var entries = (self.entries(scope) ?? []).filter { $0.id != entry.id }
    entries.insert(entry, at: 0)
    set(entries, in: scope)
  }

  private func drop(_ id: String, from scope: MemoryScope) {
    guard let entries = entries(scope) else { return }
    set(entries.filter { $0.id != id }, in: scope)
  }

  private func set(_ entries: [MemoryEntry], in scope: MemoryScope) {
    if scope == .global, overview != nil {
      overview?.global = entries
      if layers[.global] == nil { return }
    }
    layers[scope] = Layer(entries: entries)
  }
}

/// What the memory pages say for the host's answers.
enum MemoryText {
  /// Why a memory request failed: the refusal's reason in the desktop's words, else the host's own.
  static func failure(_ error: any Error) -> String {
    switch MemoryRefusal(error) {
    case .secret:
      String(localized: "This looks like it holds a secret, such as a key or a password. Memory never keeps those.")
    case .full: String(localized: "This memory is full. Delete some entries first.")
    case .changed: String(localized: "The memory changed after this write, so it stays as it is.")
    case .gone: String(localized: "This write can no longer be undone.")
    case .off: String(localized: "Memory is turned off.")
    case .notFound: String(localized: "This memory entry is no longer here.")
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
}

/// The writer's mark in one color, as the desktop's memory rows draw it: the agent's, or a person
/// for the user.
struct MemoryWriterMark: View {
  let agentId: String?
  var size: CGFloat = 12

  var body: some View {
    // A harness without a mark shows its letter on a tile, already gray.
    if let agentId, AgentMark.hasMark(agentId) {
      AgentMark(agentId, size: size, mono: true).foregroundStyle(.secondary)
    } else if let agentId {
      AgentMark(agentId, size: size)
    } else {
      Image(icon: .user)
        .font(.system(size: size * 0.8))
        .foregroundStyle(.secondary)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
  }
}
