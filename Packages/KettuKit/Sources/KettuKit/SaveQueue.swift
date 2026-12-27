/// Saves that send a whole list or object run one after another under one key, each built once the
/// one before it has answered. A save that fails leaves nothing behind for the next one to send.
@MainActor public final class SaveQueue {
  private var last: [String: Task<Void, Never>] = [:]

  public nonisolated init() {}

  /// `save` must read what it builds on when it runs, not when it is asked for.
  public func run(_ key: String, _ save: @escaping @MainActor () async throws -> Void) async throws {
    let previous = last[key]
    let task = Task { @MainActor in
      await previous?.value
      try await save()
    }
    let done = Task { _ = try? await task.value }
    last[key] = done
    defer { if last[key] == done { last[key] = nil } }
    try await task.value
  }
}
