import Foundation

/// Where a model comes from: what it comes in through, and who serves it behind that.
public struct ModelOrigin: Hashable, Sendable {
  /// The account, provider or gateway, with its address where another has the same name.
  public var source: String
  /// The prefix of the model ID as it is, empty when its source has just one.
  public var upstream: String

  public init(source: String, upstream: String = "") {
    self.source = source
    self.upstream = upstream
  }

  /// "Magpie · opencode", as it leads the line under a model or stands before its name.
  public var words: String { [source, upstream].filter { !$0.isEmpty }.joined(separator: " \u{00B7} ") }
}

/// Tells the models of a menu apart by one rule however the others read, the same as the desktop's
/// `resolveModelOrigins`: each names its source, and its upstream when the source has several.
public enum ModelOrigins {
  public struct Item: Hashable, Sendable {
    public var id: String
    public var name: String
    /// The whole ID the source knows the model by, such as `opencode/glm-5.4`.
    public var modelId: String
    public var sourceId: String
    public var sourceName: String
    /// Tells sources of one name apart.
    public var sourceAddress: String

    public init(
      id: String, name: String, modelId: String, sourceId: String, sourceName: String, sourceAddress: String = ""
    ) {
      self.id = id
      self.name = name
      self.modelId = modelId
      self.sourceId = sourceId
      self.sourceName = sourceName
      self.sourceAddress = sourceAddress
    }
  }

  /// The origin of every item, by its `id`. Models of one source, upstream and name take their full
  /// ID as the upstream.
  public static func resolve(_ items: [Item]) -> [String: ModelOrigin] {
    let labels = sourceLabels(items)
    let own = items.map { upstream(of: $0) }
    var known: [String: Set<String>] = [:]
    for (item, upstream) in zip(items, own) { known[item.sourceId, default: []].insert(upstream.lowercased()) }
    let shown = zip(items, own).map { item, upstream in (known[item.sourceId]?.count ?? 0) > 1 ? upstream : "" }
    let readings = zip(items, shown).map { item, upstream in
      [item.sourceId, upstream, trimmed(item.name)].joined(separator: "\0").lowercased()
    }
    var ids: [String: Set<String>] = [:]
    for (item, reading) in zip(items, readings) { ids[reading, default: []].insert(trimmed(item.modelId)) }
    var origins: [String: ModelOrigin] = [:]
    for (index, item) in items.enumerated() {
      let alike = (ids[readings[index]]?.count ?? 0) > 1
      origins[item.id] = ModelOrigin(
        source: labels[item.sourceId] ?? "", upstream: alike ? trimmed(item.modelId) : shown[index])
    }
    return origins
  }

  /// What a model ID says before its last `/`, nil when it has no prefix.
  public static func namespace(of modelId: String) -> String? {
    let id = trimmed(modelId)
    guard let slash = id.lastIndex(of: "/"), id.index(after: slash) < id.endIndex else { return nil }
    let prefix = trimmed(String(id[..<slash]))
    return prefix.isEmpty ? nil : prefix
  }

  /// The upstream a model ID names: its prefix, without the source's own name some agents put
  /// first, as in `openrouter/anthropic/<model>` of an agent signed in to OpenRouter.
  private static func upstream(of item: Item) -> String {
    let id = trimmed(item.modelId)
    let own = trimmed(item.sourceName).lowercased() + "/"
    let rest = own != "/" && id.lowercased().hasPrefix(own) ? String(id.dropFirst(own.count)) : id
    return namespace(of: rest) ?? ""
  }

  /// Each source's label: its name, and its address too when several sources have that name.
  private static func sourceLabels(_ items: [Item]) -> [String: String] {
    var sources: [String: Item] = [:]
    for item in items { sources[item.sourceId] = item }
    var named: [String: [Item]] = [:]
    for source in sources.values { named[trimmed(source.sourceName).lowercased(), default: []].append(source) }
    return sources.mapValues { source in
      let name = trimmed(source.sourceName)
      let address = trimmed(source.sourceAddress)
      guard !name.isEmpty else { return address }
      let namesakes = named[name.lowercased()] ?? []
      guard namesakes.count > 1 else { return name }
      let alike = namesakes.count { trimmed($0.sourceAddress).lowercased() == address.lowercased() } > 1
      let apart = alike ? source.sourceId : address
      return apart.isEmpty ? name : "\(name) \u{00B7} \(apart)"
    }
  }

  private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}

extension ProviderEndpoints {
  /// The host of the provider's address, with its port.
  public var address: String {
    guard
      let url = [anthropic, chat, responses, gemini].lazy.compactMap(\.self)
        .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }).first(where: { !$0.isEmpty })
    else { return "" }
    let parts = URLComponents(string: url.contains("://") ? url : "https://\(url)")
    guard let host = parts?.host, !host.isEmpty else { return url }
    return parts?.port.map { "\(host):\($0)" } ?? host
  }
}

extension HostModelProvider {
  /// The models the provider offers in menus: the ones the user keeps on, else every one it lists,
  /// with those of `needed` it lacks first, since a session in use stays listed.
  public func offeredModels(needed: [String] = []) -> [ProviderModel] {
    let listed = models.filter { $0.missingUpstream != true }
    let enabled = listed.filter(\.enabled)
    var offered = enabled.isEmpty ? (listed.isEmpty ? models : listed) : enabled
    for id in needed where !id.isEmpty && !offered.contains(where: { $0.id == id }) {
      let known = models.first { $0.id == id }
      offered.insert(known ?? ProviderModel(id: id, name: nil, enabled: true, source: .custom), at: 0)
    }
    return offered
  }

  /// What tells where the provider's models come from, each under its encoded choice.
  public func originItems(_ models: [ProviderModel]) -> [ModelOrigins.Item] {
    let address = endpoints.address
    return models.map { model in
      ModelOrigins.Item(
        id: AgentProviderRouting.encodeProviderModelChoice(providerId: id, modelId: model.id),
        name: AgentProviderRouting.displayModelName(modelId: model.id, modelName: model.name), modelId: model.id,
        sourceId: id, sourceName: name, sourceAddress: address)
    }
  }
}

/// The models an agent lists itself, whichever it signed in to, with what tells them apart.
public struct OwnModels: Sendable {
  public struct Model: Hashable, Sendable, Identifiable {
    public var choice: ConfigOption.Choice
    /// The name and version alone.
    public var name: String
    /// What else qualifies the name, such as "1M context".
    public var qualifier: String
    /// The name with its qualifier, for one line.
    public var fullName: String
    public var item: ModelOrigins.Item

    public var id: String { choice.value }
    public var isDefault: Bool { choice.isDefaultModel }
  }

  public let models: [Model]
  /// Whether they come from several providers the agent signed in to.
  public let several: Bool
  /// Whether they come through a gateway in the agent's own settings.
  public let viaGateway: Bool

  /// The one source they have as `sourceId`; a provider of the agent's own is `native:<name>`.
  public static let accountSource = ""

  /// `account` names the source when there is one; `official` does where the account has no name.
  public init(_ choices: [ConfigOption.Choice], account: AgentAccount?, official: String) {
    let gateway = Self.gatewayName(choices)
    // Read from the models while the account is not known.
    viaGateway = account.map { $0.kind == "gateway" } ?? (gateway != nil)
    let providers = Set(choices.lazy.filter { !$0.isDefaultModel }.map(\.ownProvider))
    several = !viaGateway && providers.count > 1
    var label = account.flatMap { $0.kind == "none" ? nil : $0.planName ?? $0.label } ?? ""
    if viaGateway, let gateway { label = gateway }
    if label.isEmpty { label = official }
    models = choices.map { [several] choice in
      let words = choice.nameParts
      let provider = several && !choice.isDefaultModel ? choice.ownProvider : ""
      return Model(
        choice: choice, name: words.name, qualifier: words.qualifier, fullName: words.full,
        item: ModelOrigins.Item(
          id: choice.value, name: words.full, modelId: choice.wholeModelId,
          sourceId: provider.isEmpty ? Self.accountSource : "native:\(provider)",
          sourceName: provider.isEmpty ? label : provider))
    }
  }

  public var items: [ModelOrigins.Item] { models.map(\.item) }

  /// The name the gateway behind the models gives itself, which it ends their descriptions with, as
  /// in "via magpie"; nil when it gives none.
  static func gatewayName(_ choices: [ConfigOption.Choice]) -> String? {
    var names: Set<String> = []
    for choice in choices {
      guard let last = choice.description?.components(separatedBy: " \u{00B7} ").last, last.hasPrefix("via ") else {
        continue
      }
      let name = last.dropFirst(4).trimmingCharacters(in: .whitespaces)
      if !name.isEmpty { names.insert(name) }
    }
    guard names.count == 1, let name = names.first else { return nil }
    return name.prefix(1).uppercased() + name.dropFirst()
  }
}

extension ConfigOption.Choice {
  /// The agent's Default, which stands for no model of the list.
  public var isDefaultModel: Bool {
    value.lowercased() == "default" || name.lowercased().prefix { $0.isLetter || $0.isNumber || $0 == "_" } == "default"
  }

  /// The provider of the agent's own it is from: the agent's heading for it, else what stands before
  /// the last `/` of its value or name. A heading for older models names no provider.
  public var ownProvider: String {
    if let group, !group.isEmpty { return group.localizedCaseInsensitiveContains("older") ? "" : group }
    if let modelId, !modelId.isEmpty {
      return value.hasSuffix("/\(modelId)") ? String(value.dropLast(modelId.count + 1)) : ""
    }
    for text in [name, value] {
      if let slash = text.lastIndex(of: "/"), slash > text.startIndex { return String(text[..<slash]) }
    }
    return ""
  }

  /// The whole ID its source knows the model by, with the upstream before it.
  public var wholeModelId: String {
    guard let modelId, !modelId.isEmpty else { return value }
    return value.hasSuffix("/\(modelId)") ? value : modelId
  }

  /// The name and version alone, what qualifies them, and both as one line has them. Leaves out the
  /// provider an agent writes before the name and the upstream a gateway writes after it:
  /// "GLM-5.4 · opencode" of `opencode/glm-5.4` is GLM-5.4.
  public var nameParts: (name: String, qualifier: String, full: String) {
    var whole = name
    let provider = ownProvider
    if !provider.isEmpty, whole.hasPrefix("\(provider)/"), whole.count > provider.count + 1 {
      whole = String(whole.dropFirst(provider.count + 1))
    }
    guard let (short, rest) = Self.split(whole) else { return (whole, "", whole) }
    let bare = Self.unwrapped(rest)
    guard !isDefaultModel, let upstream = ModelOrigins.namespace(of: wholeModelId)?.lowercased(),
      bare.lowercased().hasPrefix(upstream)
    else { return (short, bare, whole) }
    let left = bare.dropFirst(upstream.count)
    guard left.isEmpty || left.first == " " else { return (short, bare, whole) }
    let qualifier = Self.unwrapped(left.trimmingCharacters(in: .whitespaces))
    return (short, qualifier, qualifier.isEmpty ? short : "\(short) (\(qualifier))")
  }

  /// A name cut before its first " ·" or " (". Read by hand: a menu reads every name as it draws.
  private static func split(_ name: String) -> (short: String, rest: String)? {
    var space: String.Index?
    for index in name.indices {
      let mark = name[index]
      if mark.isWhitespace {
        space = space ?? index
      } else if let from = space, from > name.startIndex, mark == "\u{00B7}" || mark == "(" {
        let rest = mark == "(" ? name[index...] : name[name.index(after: index)...]
        return (String(name[..<from]), rest.trimmingCharacters(in: .whitespaces))
      } else {
        space = nil
      }
    }
    return nil
  }

  private static func unwrapped(_ text: String) -> String {
    text.hasPrefix("(") && text.hasSuffix(")") ? String(text.dropFirst().dropLast()) : text
  }
}
