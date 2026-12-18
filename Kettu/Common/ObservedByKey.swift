import Observation

/// Values by key, each observed on its own: a view that read one key is drawn again when that key
/// changes, where an observed dictionary draws every view that read any key again on each change.
final class ObservedByKey<Key: Hashable, Value> {
  /// Kept once made, even with no value, so a view that read a key before it had one still hears
  /// when it gets one.
  private var slots: [Key: ObservedValue<Value>] = [:]

  // Explicit nonisolated deinit avoids the synthesized back-deployed MainActor isolated deinit,
  // which crashes Swift 6.3 (Xcode 26.6) EarlyPerfInliner on generic classes under -O for iOS 18
  // targets (swiftlang/swift#87462).
  nonisolated deinit {}

  subscript(key: Key) -> Value? {
    get { slot(key).value }
    set { slot(key).value = newValue }
  }

  private func slot(_ key: Key) -> ObservedValue<Value> {
    if let slot = slots[key] { return slot }
    let slot = ObservedValue<Value>()
    slots[key] = slot
    return slot
  }
}

@Observable
final class ObservedValue<Value> {
  var value: Value?

  // Explicit nonisolated deinit avoids the same Swift 6.3 EarlyPerfInliner crash on generic
  // classes with default MainActor isolation (swiftlang/swift#87462).
  nonisolated deinit {}
}
