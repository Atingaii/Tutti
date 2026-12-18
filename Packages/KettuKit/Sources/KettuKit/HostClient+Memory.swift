import Foundation

// Settings › Memory of a host: its switch, global memory and each project's, the user's own
// writes, and importing what the agents remember on their own. A refusal carries its reason as
// `MemoryRefusal`, which says why in words the user can act on.

extension HostClient {
  /// The switch, global memory, the projects with their counts and how much could be imported.
  public func memoryOverview() async throws -> MemoryOverview { try await call("memory.overview") }

  /// A layer's entries, newest updated first.
  public func memoryEntries(_ scope: MemoryScope) async throws -> [MemoryEntry] {
    try await call("memory.list", ["scope": scope.json])
  }

  /// Writes the user's entry: a new one when `id` is nil, else that entry changed. The host
  /// refuses one that looks like it holds a secret.
  public func saveMemory(_ scope: MemoryScope, id: String?, draft: MemoryDraft) async throws -> MemoryEntry {
    try await call(
      "memory.save", ["scope": scope.json, "id": id.map(JSONValue.string) ?? .null, "draft": draft.json])
  }

  public func removeMemory(_ scope: MemoryScope, id: String) async throws {
    try await send("memory.remove", ["scope": scope.json, "id": .string(id)])
  }

  /// Moves a project's entry to global memory, where it may take a new id; the user asking is
  /// the consent a global write needs.
  public func moveMemoryToGlobal(project: String, id: String) async throws -> MemoryEntry {
    try await call("memory.moveToGlobal", ["project": .string(project), "id": .string(id)])
  }

  public func setMemoryEnabled(_ enabled: Bool) async throws {
    try await send("memory.setEnabled", ["enabled": .bool(enabled)])
  }

  /// What the agents' own memories hold for projects Kettu knows, not imported yet.
  public func memoryImportScan() async throws -> MemoryImportScan { try await call("memory.importScan") }

  /// Copies the sources into their projects' memory, the entries `global` names into global
  /// memory instead. The originals stay as they are.
  public func importMemory(_ sources: [MemoryImportSource], global: [String]) async throws -> MemoryImportResult {
    let refs: [JSONValue] = sources.map { ["agentId": .string($0.agentId), "project": .string($0.project)] }
    return try await call("memory.import", ["sources": .array(refs), "global": .array(global.map(JSONValue.string))])
  }
}
