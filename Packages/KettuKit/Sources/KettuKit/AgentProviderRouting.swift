import Foundation

/// Active or target provider source for a session.
public enum SessionProviderTarget: Hashable, Sendable {
  case official
  case provider(providerId: String, protocol: ProviderProtocol, model: String)
}

/// Reason a mid-session switch requires handing off to a fresh native session.
public enum ProviderHandoffReason: String, Hashable, Sendable {
  case `protocol` = "protocol"
  case thinkingFormat = "thinking-format"
  case officialBoundary = "official-boundary"
}

/// How a mid-session provider switch takes effect, matching desktop `classifyProviderSwitch`.
public enum ProviderSwitchMode: Hashable, Sendable {
  case inPlace
  case sameProtocol
  case handoff(reason: ProviderHandoffReason)
}

/// Resolution result for how an agent reaches a custom model provider.
public enum ProviderRoute: Hashable, Sendable {
  case direct(protocol: ProviderProtocol)
  case convert(agentProtocol: ProviderProtocol, upstreamProtocol: ProviderProtocol)
  case unavailable(reason: UnavailableReason)

  public enum UnavailableReason: String, Hashable, Sendable {
    case unsupportedAgent = "unsupported-agent"
    case noEndpoints = "no-endpoints"
    case conversionDisabled = "conversion-disabled"
    case noCompatibleProtocol = "no-compatible-protocol"
  }

  public var upstreamProtocol: ProviderProtocol? {
    switch self {
    case .direct(let proto): proto
    case .convert(_, let upstream): upstream
    case .unavailable: nil
    }
  }
}

/// Decision for applying a picked provider/official model in a live session.
public enum ProviderSelectionDecision: Hashable, Sendable {
  case blockHandoff(reason: ProviderHandoffReason)
  case cancelPending
  case queueProvider(sameProtocol: Bool)
  case applyInPlace
  case applySameProtocol
  case stageHandoff(reason: ProviderHandoffReason)
}

/// Pure routing, switch classification, and dynamic effort helpers aligned with desktop
/// `src/shared/agent-providers.ts` and `src/shared/provider-switch-policy.ts`.
public enum AgentProviderRouting {
  private static let providerChoicePrefix = "kettu-provider:"

  /// The protocols each harness speaks on its own, the ones it prefers first.
  private static let supportedProtocolsByHarness: [String: [ProviderProtocol]] = [
    "claude-code": [.anthropic],
    "codex": [.responses],
    "opencode": [.anthropic, .chat, .responses],
    "pi": [.anthropic, .chat, .responses],
    "deepseek": [.chat, .responses, .anthropic],
    "gemini": [.gemini],
    "goose": [.chat, .responses, .anthropic, .gemini],
    "fast-agent": [.chat, .responses, .anthropic],
    "codewhale": [.chat, .responses, .anthropic],
    "deepagents": [.anthropic, .responses],
    "poolside": [.chat],
    "dirac": [.chat],
    "sigit": [.chat],
    "glm": [.chat],
    "kilo": [.anthropic, .chat, .responses],
    "junie": [.chat, .responses, .anthropic, .gemini],
    "mistral-vibe": [.chat, .responses, .anthropic],
    "codebuddy": [.chat, .responses],
    "minion": [.chat],
    "omp": [.anthropic, .chat, .responses, .gemini],
    "vtcode": [.chat, .responses, .anthropic, .gemini],
    "qoder": [.chat, .responses, .anthropic, .gemini],
    "qoder-cn": [.chat, .responses, .anthropic, .gemini],
    "crow-cli": [.chat],
    "dimcode": [.chat, .responses, .anthropic, .gemini],
    "kimchi": [.chat, .responses, .anthropic, .gemini],
    "muse": [.responses],
    "trae": [.chat, .responses, .anthropic, .gemini],
    "zcode": [.chat, .responses, .anthropic],
    "cline": [.chat, .responses, .anthropic, .gemini],
    "antigravity": [.gemini, .chat],
    "copilot": [.chat, .responses, .anthropic],
    "qwen": [.chat, .responses, .anthropic, .gemini],
    "stakpak": [.anthropic, .chat],
    "grok": [.chat, .responses, .anthropic],
    "minimax": [.anthropic, .chat, .responses, .gemini],
    "kimi": [.anthropic, .chat, .responses, .gemini],
    "droid": [.anthropic, .responses, .chat],
    "hermes": [.chat, .responses],
  ]

  /// Which of a provider's protocols is converted when it lacks the one the agent speaks.
  private static let conversionOrder: [ProviderProtocol: [ProviderProtocol]] = [
    .anthropic: [.gemini, .chat, .responses],
    .responses: [.gemini, .chat, .anthropic],
    .gemini: [.chat, .anthropic, .responses],
    .chat: [.anthropic, .responses, .gemini],
  ]

  /// Harnesses that never convert: a provider must offer one of their own protocols.
  private static let directOnlyHarnesses: Set<String> = ["opencode", "pi", "deepseek"]

  /// Harnesses that reach every provider through the converter.
  private static let bridgedHarnesses: Set<String> = ["glm"]

  private static let codexEffortLevels = [
    "none", "minimal", "low", "medium", "high", "xhigh", "max", "ultra", "persistent",
  ]
  /// Modes of Codex itself: it sends the model another level for them, so no provider lists them.
  private static let codexModes = ["ultra", "persistent"]
  private static let codexDefaultEffortLevels = ["low", "medium", "high", "xhigh"]
  private static let claudeEffortLevels = ["low", "medium", "high", "xhigh", "max"]
  private static let claudeDefaultEffortLevels = ["low", "medium", "high", "max"]
  private static let piEffortLevels = ["off", "minimal", "low", "medium", "high", "xhigh", "max"]
  private static let piDefaultEffortLevels = ["off", "minimal", "low", "medium", "high"]
  private static let nonTunableEffortValues: Set<String> = ["", "none", "off", "default"]
  private static let effortOrder = [
    "off", "none", "minimal", "low", "medium", "high", "xhigh", "max", "ultra", "persistent",
  ]

  /// Extracts the underlying harness identifier from an agent ID (e.g. `claude-code~work` -> `claude-code`).
  public static func harnessId(of agentId: String) -> String {
    String(agentId.prefix { $0 != "~" })
  }

  public static func supportedProtocols(for agentOrHarnessId: String) -> [ProviderProtocol] {
    supportedProtocolsByHarness[harnessId(of: agentOrHarnessId)] ?? []
  }

  /// The protocols the agent takes this model on. Stakpak picks one by the model's name.
  private static func supportedProtocols(for harness: String, modelId: String?) -> [ProviderProtocol] {
    guard harness == "stakpak", let modelId else { return supportedProtocols(for: harness) }
    if modelId.hasPrefix("anthropic/") || modelId.contains("claude") { return [.anthropic] }
    if modelId.hasPrefix("openai/") || modelId.contains("gpt") { return [.chat] }
    return []
  }

  /// Whether the agent can run a model of this name at all.
  public static func takesModel(_ modelId: String, agentId: String) -> Bool {
    !supportedProtocols(for: harnessId(of: agentId), modelId: modelId).isEmpty
  }

  public static func supportsModelProviders(_ agentOrHarnessId: String) -> Bool {
    !supportedProtocols(for: agentOrHarnessId).isEmpty
  }

  public static func providerProtocols(_ provider: HostModelProvider) -> [ProviderProtocol] {
    provider.endpoints.availableProtocols
  }

  public static func modelProtocols(_ provider: HostModelProvider, model: ProviderModel?) -> [ProviderProtocol] {
    let available = providerProtocols(provider)
    guard let declared = model?.protocols, !declared.isEmpty else { return available }
    let filtered = available.filter { declared.contains($0) }
    return filtered.isEmpty ? available : filtered
  }

  public static func isConversionEnabled(_ binding: AgentProviderBinding?) -> Bool {
    binding?.convert != false
  }

  /// Resolves direct or converted route from an agent to a provider (and optional model).
  public static func resolveRoute(
    agentId: String,
    provider: HostModelProvider,
    binding: AgentProviderBinding? = nil,
    model: ProviderModel? = nil
  ) -> ProviderRoute {
    let harness = harnessId(of: agentId)
    guard supportsModelProviders(harness) else { return .unavailable(reason: .unsupportedAgent) }
    let supported = supportedProtocols(for: harness, modelId: model?.id)
    let available = modelProtocols(provider, model: model)
    if supported.isEmpty { return .unavailable(reason: .noCompatibleProtocol) }
    if available.isEmpty { return .unavailable(reason: .noEndpoints) }
    if let shared = supported.first(where: available.contains) {
      return bridgedHarnesses.contains(harness)
        ? .convert(agentProtocol: shared, upstreamProtocol: shared) : .direct(protocol: shared)
    }
    guard !directOnlyHarnesses.contains(harness), let own = supported.first,
      let upstream = conversionOrder[own]?.first(where: available.contains)
    else { return .unavailable(reason: .noCompatibleProtocol) }
    guard isConversionEnabled(binding) else { return .unavailable(reason: .conversionDisabled) }
    return .convert(agentProtocol: own, upstreamProtocol: upstream)
  }

  /// Whether the provider is on for the agent and can be reached.
  public static func isOn(_ provider: HostModelProvider, for agentId: String, in config: AgentProvidersConfig?) -> Bool
  {
    guard let binding = config?.bindings.first(where: { $0.providerId == provider.id }) else { return false }
    return resolveRoute(agentId: agentId, provider: provider, binding: binding).upstreamProtocol != nil
  }

  /// Returns whether `agentId` has at least one bound provider with a usable route.
  public static func hasUsableBoundProvider(
    agentId: String,
    config: AgentProvidersConfig?,
    providers: [HostModelProvider]
  ) -> Bool {
    guard supportsModelProviders(agentId), let config, !config.bindings.isEmpty else { return false }
    let byId = Dictionary(providers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    for binding in config.bindings {
      guard let provider = byId[binding.providerId] else { continue }
      if resolveRoute(agentId: agentId, provider: provider, binding: binding).upstreamProtocol != nil {
        return true
      }
    }
    return false
  }

  /// Resolves the default custom provider view for a new session on `agentId`.
  /// Honors an explicit bound provider in `config.defaultSelection`; when `config.isOfficialDisabled`
  /// is true and `defaultSelection` is empty, `.official`, or stale, falls back to the first usable
  /// bound provider (preferring `mainModel` -> first enabled model -> first model) instead of official.
  public static func resolveDefaultProvider(
    agentId: String,
    config: AgentProvidersConfig,
    providers: [HostModelProvider]
  ) -> SessionProviderView? {
    guard supportsModelProviders(agentId) else { return nil }
    let byId = Dictionary(providers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    var bound: [(provider: HostModelProvider, protocol: ProviderProtocol, mainModel: String)] = []
    for binding in config.bindings {
      guard let provider = byId[binding.providerId] else { continue }
      guard let proto = resolveRoute(agentId: agentId, provider: provider, binding: binding).upstreamProtocol else {
        continue
      }
      bound.append((provider, proto, binding.mainModel))
    }

    func resolveModel(
      for item: (provider: HostModelProvider, protocol: ProviderProtocol, mainModel: String),
      preferred: String?
    ) -> String? {
      let available = item.provider.models.filter { $0.missingUpstream != true }
      let model =
        (preferred?.isEmpty == false ? preferred : nil)
        ?? (!item.mainModel.isEmpty ? item.mainModel : nil)
        ?? available.first(where: \.enabled)?.id
        ?? item.provider.models.first(where: \.enabled)?.id
        ?? available.first?.id
        ?? item.provider.models.first?.id
      guard let model, !model.isEmpty else { return nil }
      return model
    }

    if let selection = config.defaultSelection,
      selection.kind == .provider,
      let providerId = selection.providerId,
      let matched = bound.first(where: { $0.provider.id == providerId }),
      let model = resolveModel(for: matched, preferred: selection.model)
    {
      return SessionProviderView(providerId: providerId, model: model, protocol: matched.protocol)
    }

    guard config.isOfficialDisabled else { return nil }
    for candidate in bound {
      if let model = resolveModel(for: candidate, preferred: nil) {
        return SessionProviderView(providerId: candidate.provider.id, model: model, protocol: candidate.protocol)
      }
    }
    return nil
  }

  public static func resolveProtocol(
    agentId: String,
    activeProvider: SessionProviderView?,
    providerRecord: HostModelProvider?
  ) -> ProviderProtocol {
    if let proto = activeProvider?.`protocol` { return proto }
    if let providerRecord, let proto = resolveRoute(agentId: agentId, provider: providerRecord).upstreamProtocol {
      return proto
    }
    return harnessId(of: agentId) == "codex" ? .responses : .anthropic
  }

  public static func sameSessionProvider(_ a: SessionProviderView?, _ b: SessionProviderView?) -> Bool {
    switch (a, b) {
    case (nil, nil): true
    case let (lhs?, rhs?): lhs.providerId == rhs.providerId && lhs.model == rhs.model
    default: false
    }
  }

  /// Classifies how a mid-session provider switch takes effect.
  public static func classifySwitch(
    agentId: String,
    hasTurns: Bool,
    current: SessionProviderTarget,
    next: SessionProviderTarget
  ) -> ProviderSwitchMode {
    guard hasTurns else { return .inPlace }
    switch (current, next) {
    case (.official, .official):
      return .inPlace
    case let (.provider(curId, _, _), .provider(nextId, _, _)) where curId == nextId:
      return .inPlace
    case (.provider, .official):
      let harness = harnessId(of: agentId)
      if harness == "claude-code" || harness == "codex" {
        return .handoff(reason: .officialBoundary)
      }
      return .sameProtocol
    default:
      return .sameProtocol
    }
  }

  /// Decides how to apply a picked provider/official model in a live session.
  public static func decideSelection(
    turnBusy: Bool,
    sessionProvider: SessionProviderView?,
    nextProvider: SessionProviderView?,
    mode: ProviderSwitchMode
  ) -> ProviderSelectionDecision {
    if turnBusy {
      if sameSessionProvider(sessionProvider, nextProvider) {
        return .cancelPending
      }
      if case .handoff(let reason) = mode {
        return .blockHandoff(reason: reason)
      }
      return .queueProvider(sameProtocol: mode == .sameProtocol)
    }
    switch mode {
    case .inPlace: return .applyInPlace
    case .sameProtocol: return .applySameProtocol
    case .handoff(let reason): return .stageHandoff(reason: reason)
    }
  }

  /// Four-layer authoritative precedence for the effective session provider shown in UI.
  public static func resolveEffectiveProvider(
    optimistic: SessionProviderView??,
    pendingProvider: PendingSessionProvider?,
    localSwitch: SessionProviderTarget?,
    sessionProvider: SessionProviderView?
  ) -> SessionProviderView? {
    if let optimistic { return optimistic }
    if let pendingProvider { return pendingProvider.provider }
    if let localSwitch {
      switch localSwitch {
      case .official: return nil
      case let .provider(providerId, proto, model):
        return SessionProviderView(providerId: providerId, model: model, protocol: proto)
      }
    }
    return sessionProvider
  }

  private static let providerIdAllowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))

  public static func encodeProviderModelChoice(providerId: String, modelId: String) -> String {
    let encoded = providerId.addingPercentEncoding(withAllowedCharacters: providerIdAllowed) ?? providerId
    return "\(providerChoicePrefix)\(encoded)/\(modelId)"
  }

  public static func decodeProviderModelChoice(_ value: String) -> (providerId: String, modelId: String)? {
    guard value.hasPrefix(providerChoicePrefix) else { return nil }
    let rest = String(value.dropFirst(providerChoicePrefix.count))
    guard let slash = rest.firstIndex(of: "/"), slash > rest.startIndex else { return nil }
    let afterSlash = rest.index(after: slash)
    guard afterSlash < rest.endIndex else { return nil }
    let rawProvider = String(rest[..<slash])
    let providerId = rawProvider.removingPercentEncoding ?? rawProvider
    let modelId = String(rest[afterSlash...])
    guard !providerId.isEmpty, !modelId.isEmpty else { return nil }
    return (providerId, modelId)
  }

  /// Resolves the `thought_level` option id for a harness when custom provider effort is supported.
  public static func effortOptionId(for agentOrHarnessId: String) -> String? {
    switch harnessId(of: agentOrHarnessId) {
    case "codex": "reasoning_effort"
    case "claude-code": "effort"
    case "pi": "thought_level"
    case "opencode": "effort"
    default: nil
    }
  }

  /// Whether the name is that of a Claude model with every level, Extra high included: Fable, Opus
  /// and Sonnet from 4.7 and Haiku from 5.5, as the computer reads it.
  static func namesAllClaudeLevels(_ modelId: String?) -> Bool {
    let version = /(?:^|[^a-z0-9])(fable|opus|sonnet|haiku)[\s_-]+(\d{1,2})(?:[.-](\d{1,2})(?![0-9]))?(?![0-9])/
    guard let match = modelId?.lowercased().firstMatch(of: version), let major = Int(match.2) else { return false }
    let minor = match.3.flatMap { Int($0) } ?? 0
    switch match.1 {
    case "fable": return true
    case "haiku": return major >= 6 || (major == 5 && minor >= 5)
    default: return major >= 5 || (major == 4 && minor >= 7)
    }
  }

  /// Resolves tunable effort levels for a custom provider model on a harness.
  public static func effortLevels(for agentOrHarnessId: String, model: ProviderModel?) -> [String] {
    if model?.reasoning == false { return [] }
    let harness = harnessId(of: agentOrHarnessId)
    let normalize: ([String], [String], [String: String]) -> [String] = { raw, allowed, remap in
      var out: [String] = []
      for item in raw {
        let mapped = remap[item] ?? item
        if allowed.contains(mapped), !out.contains(mapped) { out.append(mapped) }
      }
      return out
    }
    switch harness {
    case "codex":
      if let raw = model?.reasoningLevels, !raw.isEmpty {
        let levels = normalize(raw, codexEffortLevels, [:])
        if !levels.isEmpty { return levels }
      }
      return codexDefaultEffortLevels
    case "claude-code":
      if let raw = model?.reasoningLevels, !raw.isEmpty {
        let levels = normalize(raw, claudeEffortLevels, [:])
        if !levels.isEmpty { return levels }
      }
      // A relay lists Claude's own models by their names, mostly without their levels.
      return namesAllClaudeLevels(model?.id) ? claudeEffortLevels : claudeDefaultEffortLevels
    case "pi":
      if let raw = model?.reasoningLevels, !raw.isEmpty {
        let levels = normalize(raw, piEffortLevels, ["none": "off"])
        if !levels.isEmpty { return levels }
      }
      return piDefaultEffortLevels
    default:
      return []
    }
  }

  /// The levels a provider lists for its model, with the modes Codex offers for it (`own`) above
  /// `max`. Levels the user set stay as they are.
  private static func withCodexModes(_ levels: [String], model: ProviderModel?, own: ConfigOption?) -> [String] {
    guard let model, model.reasoningLevels?.isEmpty == false, !model.levelsEdited, levels.contains("max") else {
      return levels
    }
    let offered = own?.choices?.map(\.value) ?? []
    return levels + codexModes.filter { offered.contains($0) && !levels.contains($0) }
  }

  /// Carries an existing effort selection onto a new list of supported levels, lowering to the nearest supported tier.
  public static func carriedEffort(levels: [String], current: String?) -> String? {
    guard let current, !current.isEmpty, !levels.isEmpty else { return nil }
    if levels.contains(current) { return current }
    guard let currentRank = effortOrder.firstIndex(of: current) else { return nil }
    var bestLower: (rank: Int, level: String)?
    var bestHigher: (rank: Int, level: String)?
    for level in levels {
      guard let rank = effortOrder.firstIndex(of: level) else { continue }
      if rank <= currentRank {
        if bestLower == nil || rank > bestLower!.rank { bestLower = (rank, level) }
      } else {
        if bestHigher == nil || rank < bestHigher!.rank { bestHigher = (rank, level) }
      }
    }
    return bestLower?.level ?? bestHigher?.level
  }

  /// Whether a cached or reported `thought_level` option exposes at least one tunable effort choice
  /// beyond placeholder/disabled values (`""`, `"none"`, `"off"`, `"default"`).
  public static func hasUsableEffortChoices(_ option: ConfigOption?) -> Bool {
    guard let option, option.type == "select", let choices = option.choices, !choices.isEmpty else {
      return false
    }
    return choices.contains { choice in
      !nonTunableEffortValues.contains(
        choice.value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      )
    }
  }

  /// Resolves the dynamic `thought_level` ConfigOption for an active custom provider model.
  public static func resolveEffortOption(
    agentId: String,
    providerView: SessionProviderView?,
    providerRecord: HostModelProvider?,
    knownLevels: [String: ConfigOption]? = nil,
    fallbackOption: ConfigOption? = nil,
    pickedValue: String? = nil
  ) -> ConfigOption? {
    guard let providerView else { return fallbackOption }
    let modelMeta = providerRecord?.models.first { $0.id == providerView.model }
    if modelMeta?.reasoning == false { return nil }

    let fallbackValue = hasUsableEffortChoices(fallbackOption) ? fallbackOption?.stringValue : nil
    let currentVal = pickedValue ?? fallbackValue
    if modelMeta?.reasoningLevels?.isEmpty != false,
      var known = knownLevels?[providerView.model],
      hasUsableEffortChoices(known),
      let choices = known.choices, !choices.isEmpty
    {
      let values = choices.map(\.value)
      let carried = carriedEffort(levels: values, current: currentVal) ?? known.stringValue ?? values[0]
      known.value = .string(carried)
      return known
    }

    let harness = harnessId(of: agentId)
    guard let optionId = effortOptionId(for: harness) else { return fallbackOption }
    var levels = effortLevels(for: harness, model: modelMeta)
    if harness == "codex" {
      levels = withCodexModes(levels, model: modelMeta, own: knownLevels?[providerView.model])
    }
    guard !levels.isEmpty else { return nil }
    let carried = carriedEffort(levels: levels, current: currentVal)
    let chosen = carried ?? (levels.contains("medium") ? "medium" : levels[0])
    let optionName = harness == "codex" ? "Reasoning effort" : harness == "pi" ? "Thinking" : "Effort"
    let choices = levels.map { level in
      let title = harness == "pi" ? "Thinking: \(level)" : level.prefix(1).uppercased() + level.dropFirst()
      return ConfigOption.Choice(value: level, name: title)
    }
    return ConfigOption(
      id: optionId,
      name: optionName,
      description: nil,
      category: .thoughtLevel,
      type: "select",
      value: .string(chosen),
      choices: choices,
      idleOnly: nil
    )
  }

  /// Display name for a custom provider model: preserves custom name when given, otherwise keeps model ID distinct.
  public static func displayModelName(modelId: String, modelName: String?) -> String {
    if let trimmed = modelName?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
      return trimmed
    }
    return modelId
  }
}

extension [ConfigOption] {
  /// The model option whose choices are the agent's own account's. On a model provider a session's
  /// list names the provider's models in their place, so `own`, the agent's options without a
  /// provider, goes first; the session's stands in while there are none.
  public func officialModel(own: [ConfigOption]?, onProvider: Bool) -> ConfigOption? {
    let model = first { $0.category == .model }
    guard onProvider else { return model }
    return own?.first { $0.category == .model && $0.choices?.isEmpty == false } ?? model
  }

  /// The options as they show while a custom provider serves the model: the level is the one the
  /// provider's model offers, at the value picked, else the nearest to the one the options hold.
  /// Without a provider they stay as they are, and so do the ones a session reported on it: a
  /// session takes no other level than its own.
  public func served(
    by view: SessionProviderView?, agentId: String, record: HostModelProvider?, levels: [String: ConfigOption]?,
    picks: [String: ConfigValue], reportedOn session: SessionProviderView? = nil
  ) -> [ConfigOption] {
    guard let view else { return self }
    if let session, session.providerId == view.providerId, session.model == view.model,
      contains(where: { $0.category == .model || $0.category == .thoughtLevel })
    {
      return self
    }
    let at = firstIndex { $0.category == .thoughtLevel && !$0.isBoolean }
    var picked: String?
    if let id = AgentProviderRouting.effortOptionId(for: agentId), case .string(let value)? = picks[id] {
      picked = value
    }
    let level = AgentProviderRouting.resolveEffortOption(
      agentId: agentId, providerView: view, providerRecord: record, knownLevels: levels,
      fallbackOption: at.map { self[$0] }, pickedValue: picked)
    var shown = self
    if let level {
      if let at {
        shown[at] = level
      } else {
        shown.insert(level, at: shown.firstIndex { $0.category == .model }.map { $0 + 1 } ?? shown.count)
      }
    } else if record?.models.first(where: { $0.id == view.model })?.reasoning == false {
      shown.removeAll { $0.category == .thoughtLevel && !$0.isBoolean }
    }
    return shown
  }
}
