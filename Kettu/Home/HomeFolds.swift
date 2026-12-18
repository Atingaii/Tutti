import Foundation
import Observation

/// Which parents on Home the user folded or unfolded, kept on this device alone by computer and
/// parent. Without a choice a task is folded and a session opens while something under it runs or
/// waits; a choice stays whatever happens under it.
@Observable
final class HomeFolds {
  private static let key = "homeFolds"
  /// Enough for every parent a person folds by hand; the oldest choices go first.
  private static let kept = 400

  /// The choices, the latest last.
  private var choices: [Choice] {
    didSet { index = Self.index(choices) }
  }
  /// Each parent's choice by its key, which Home asks for every node on every draw.
  @ObservationIgnored private var index: [String: Bool] = [:]

  private struct Choice: Codable {
    var key: String
    var open: Bool
  }

  init() {
    let saved = UserDefaults.standard.data(forKey: Self.key)
    choices = saved.flatMap { try? JSONDecoder().decode([Choice].self, from: $0) } ?? []
    index = Self.index(choices)
  }

  private static func index(_ choices: [Choice]) -> [String: Bool] {
    Dictionary(choices.map { ($0.key, $0.open) }) { _, latest in latest }
  }

  func isOpen(_ node: HomeNode) -> Bool {
    isOpen(key: node.id, defaultOpen: node.opensByItself)
  }

  func set(_ node: HomeNode, open: Bool) {
    set(key: node.id, open: open)
  }

  /// Returns whether a parent identified by `key` is unfolded, falling back to `defaultOpen`
  /// when the user has not explicitly folded or unfolded it yet.
  func isOpen(key: String, defaultOpen: Bool) -> Bool {
    // Read so a change to the choices still redraws what asked.
    _ = choices.count
    return index[key] ?? defaultOpen
  }

  /// 返回当前设备保存的全部显式折叠记录，供展开树默认展开判定读取并建立 Observation 依赖。
  var savedStates: [String: Bool] {
    _ = choices.count
    return index
  }

  /// Persists the user's fold choice for a parent identified by `key`.
  func set(key: String, open: Bool) {
    choices.removeAll { $0.key == key }
    choices.append(Choice(key: key, open: open))
    if choices.count > Self.kept { choices.removeFirst(choices.count - Self.kept) }
    if let data = try? JSONEncoder().encode(choices) { UserDefaults.standard.set(data, forKey: Self.key) }
  }

  /// 批量持久化多个父节点的折叠状态，避免一键折叠/展开全部时重复编码和多次刷新。
  func setMany(_ updates: [(key: String, open: Bool)]) {
    guard !updates.isEmpty else { return }
    let keys = Set(updates.map(\.key))
    var next = choices.filter { !keys.contains($0.key) }
    next.append(contentsOf: updates.map { Choice(key: $0.key, open: $0.open) })
    if next.count > Self.kept { next.removeFirst(next.count - Self.kept) }
    choices = next
    if let data = try? JSONEncoder().encode(choices) { UserDefaults.standard.set(data, forKey: Self.key) }
  }
}
