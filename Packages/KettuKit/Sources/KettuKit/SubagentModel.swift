import Foundation

/// What names a session's models: its options, and the provider that serves them, when one does.
public struct ModelMenus: Hashable, Sendable {
  public var config: [ConfigOption]
  public var provider: SessionProviderView?

  public init(config: [ConfigOption], provider: SessionProviderView? = nil) {
    self.config = config
    self.provider = provider
  }
}

/// What a sub-agent runs on: its model and how hard that thinks, as the host tells them of it.
public struct SubagentModel: Hashable, Sendable {
  public var model: String?
  public var effort: String?

  /// The efforts an agent puts in parentheses behind the model, as Pi does.
  private static let efforts: Set<String> = ["off", "minimal", "low", "medium", "high", "xhigh", "max"]

  /// Takes only what the host says; the model and effort of the session that started it are its own.
  /// A Swarm's worker is read by what its Swarm says, as `init(swarm:in:served:)` does.
  public init(_ info: SubagentInfo?, in config: [ConfigOption] = [], served: (String) -> Bool = { _ in false }) {
    effort = Self.told(info?.effort)
    if let member = Self.told(info?.swarmMember?.model) {
      model = member
      splitEnd(in: config, served: served)
      return
    }
    model = Self.told(info?.model)
    guard effort == nil, let model, model.hasSuffix(")"), let open = model.range(of: " (") else { return }
    let name = model[..<open.lowerBound]
    let level = String(model[open.upperBound...].dropLast())
    guard !name.isEmpty, !name.contains(where: \.isWhitespace), Self.efforts.contains(level) else { return }
    self.model = String(name)
    effort = level
  }

  /// What a Swarm member runs, told as one id that can end with the effort, "gpt-5.5-high". `served`
  /// tells the models of the provider the Coordinator is on, which its menu does not list.
  public init(swarm id: String?, in config: [ConfigOption], served: (String) -> Bool) {
    model = Self.told(id)
    splitEnd(in: config, served: served)
  }

  /// An end counts as an effort only behind a known model, since a model's own name can end so.
  private mutating func splitEnd(in config: [ConfigOption], served: (String) -> Bool) {
    func known(_ id: String) -> Bool { served(id) || Self.choice(of: id, in: config) != nil }
    guard let model, !known(model) else { return }
    let menu = config.first { $0.category == .thoughtLevel }?.choices?.map(\.value) ?? []
    for level in menu + Self.efforts.subtracting(menu).sorted() {
      let end = "-\(level.lowercased())"
      guard model.count > end.count, model.lowercased().hasSuffix(end) else { continue }
      let name = String(model.dropLast(end.count))
      guard known(name) else { continue }
      self.model = name
      effort = effort ?? level
      return
    }
  }

  /// The model in the model menu of the session that started it, nil when it lists none such.
  public func choice(in config: [ConfigOption]) -> ConfigOption.Choice? {
    model.flatMap { Self.choice(of: $0, in: config) }
  }

  private static func choice(of model: String, in config: [ConfigOption]) -> ConfigOption.Choice? {
    let choices = config.first { $0.category == .model }?.choices ?? []
    let key = canonical(model)
    guard
      let choice = choices.first(where: { $0.modelId.map(canonical) == key })
        ?? choices.first(where: { canonical($0.value) == key })
    else { return nil }
    return choice.shownAs.flatMap { value in choices.first { $0.value == value && !$0.name.isEmpty } } ?? choice
  }

  /// The effort's name in the effort menu of the session that started it, else the level's own; nil
  /// while the model is not known.
  public func effortName(in config: [ConfigOption]) -> String? {
    guard model != nil, let effort else { return nil }
    let option = config.first { $0.category == .thoughtLevel }
    if let name = option?.effortDisplayName(for: effort), name != effort { return name }
    return effort.prefix(1).uppercased() + effort.dropFirst()
  }

  private static func told(_ text: String?) -> String? {
    let text = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return text.isEmpty ? nil : text
  }

  /// One model under the ids it goes by: without a window in brackets or a release date.
  private static func canonical(_ id: String) -> String {
    id.replacing(/\[[^\]]*\]$/, with: "").replacing(/-\d{8}$/, with: "").lowercased()
  }
}
