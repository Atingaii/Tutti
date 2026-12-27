import KettuKit
import SwiftUI

/// Selection payload emitted when the user picks a custom provider model or official model in the agent panel.
struct ModelMenuProviderSelection: Equatable, Sendable {
  /// Nil when switching back to the agent's official account.
  let provider: HostModelProvider?
  let `protocol`: ProviderProtocol?
  let modelId: String
  let modelName: String
}

/// Composer notice state for a pending next-turn or staged handoff provider switch.
struct SessionProviderNotice: Equatable, Sendable {
  enum Mode: Equatable, Sendable {
    case sameProtocol
    case handoff
  }

  let target: SessionProviderTarget
  let targetTitle: ModelTitle
  let mode: Mode
  let previousProvider: SessionProviderView?
  let previousModelValue: String
}

/// The models an agent can run, from wherever they come: its own account or the providers it signed
/// in to, and the providers bound to it on its computer, each a section with the ones it offers.
struct ModelSources {
  let agentId: String
  let host: HostModel
  /// What the agent runs with, its level already the one the provider in use offers.
  let options: [ConfigOption]
  var running = false
  /// The custom provider in use, nil when it is the agent's own account.
  var activeProvider: SessionProviderView?
  /// The provider the session itself recorded, which decides how a change happens.
  var baseProvider: SessionProviderView?
  /// Whether the session already has turns, so a change waits for the next one.
  var hasTurns = false
  /// Whether whoever shows them can switch providers at all.
  var picksProviders = false

  struct Entry: Identifiable {
    let id: String
    /// The name and version alone.
    let title: String
    /// The name with what qualifies it, for a row without a line under it.
    let wholeTitle: String
    let rawModelId: String
    /// Under the name in a list of several sources: where it comes from, then its context length or
    /// why it cannot be used.
    let line: String?
    /// At the row's end under the heading of its source: its upstream.
    let upstream: String?
    /// Why it alone cannot be used, beside the upstream.
    let reason: String?
    /// All that tells it apart, for VoiceOver.
    let words: String
    let provider: HostModelProvider?
    let `protocol`: ProviderProtocol?
    let mark: String
    let rating: ModelRating?
    let switchMode: ProviderSwitchMode
    let disabled: Bool
    /// Why it is disabled, or how the change to it happens; nil when there is nothing to say.
    let note: String?
    let searchText: String
    let officialChoice: ConfigOption.Choice?
  }

  struct Source: Identifiable {
    let id: String
    let title: String
    let detail: String?
    let warn: Bool
    let entries: [Entry]
  }

  static let officialId = "__official__"

  var modelOption: ConfigOption? { options.first { $0.category == .model } }

  private var agent: AgentStatus? { host.agents.first { $0.id == agentId } }

  private var providerCapable: Bool {
    picksProviders && AgentProviderRouting.supportsModelProviders(agentId)
  }

  var officialDisabled: Bool { providerCapable && host.isOfficialDisabled(for: agentId) }

  private var boundProviders: [(provider: HostModelProvider, protocol: ProviderProtocol, mainModel: String)] {
    providerCapable ? host.boundProviders(for: agentId) : []
  }

  private var effectiveBaseProvider: SessionProviderView? { baseProvider ?? activeProvider }

  /// Keeps only the active official model on an existing official session with turns so history stays identifiable.
  private var keepLegacyOfficialCurrent: Bool {
    officialDisabled && activeProvider == nil && effectiveBaseProvider == nil && hasTurns
  }

  /// The agent's own controls apply: not while a session has no source to run on.
  var ownControls: Bool { !officialDisabled || activeProvider != nil || keepLegacyOfficialCurrent }

  private var activeProviderRecord: HostModelProvider? {
    activeProvider.flatMap { host.provider(id: $0.providerId) }
  }

  var effort: ConfigOption? {
    ownControls ? options.first { $0.category == .thoughtLevel && !$0.isBoolean } : nil
  }

  private var currentProviderTarget: SessionProviderTarget {
    if let base = effectiveBaseProvider {
      let record = host.provider(id: base.providerId)
      return .provider(
        providerId: base.providerId,
        protocol: AgentProviderRouting.resolveProtocol(
          agentId: agentId, activeProvider: base, providerRecord: record),
        model: base.model
      )
    }
    return .official
  }

  /// The entry in use.
  var chosenId: String {
    if let activeProvider {
      return AgentProviderRouting.encodeProviderModelChoice(
        providerId: activeProvider.providerId, modelId: activeProvider.model)
    }
    return modelOption?.stringValue ?? ""
  }

  /// The first few of the source in use, the one in use always among them.
  func short(_ all: [Source], rows: Int = 5) -> [Entry] {
    let own = all.flatMap(\.entries).filter { $0.provider == nil }
    let entries =
      all.first { $0.id == activeProvider?.providerId }?.entries ?? (own.isEmpty ? all.first?.entries ?? [] : own)
    let first = Array(entries.prefix(rows))
    guard let chosen = entries.first(where: { $0.id == chosenId }), !first.contains(where: { $0.id == chosen.id })
    else { return first }
    return Array(first.prefix(rows - 1)) + [chosen]
  }

  /// A model before it is known what tells it apart from the others.
  private struct Draft {
    let item: ModelOrigins.Item
    let name: String
    /// What its line ends with: its context length and the like, or why it cannot be used.
    var ends: String?
    /// Whether `ends` is such a reason, of this model alone.
    var gone = false
    /// The whole line, for a row that stands for no one model.
    var line: String?
    let entry: (Shown) -> Entry
  }

  private struct Shown {
    var line: String?
    var upstream: String?
    var reason: String?
    var words = ""
    var source = ""
  }

  /// Every source with what it offers: the agent's own first, then the providers bound to it.
  var all: [Source] {
    var drafts: [(id: String, down: String?, balance: String?, models: [Draft])] = []
    let own = OwnModels(ownChoices, account: agent?.account, official: String(localized: "Official"))
    if !own.models.isEmpty {
      let mode = AgentProviderRouting.classifySwitch(
        agentId: agentId, hasTurns: hasTurns, current: currentProviderTarget, next: .official)
      for model in own.models {
        let id = model.item.sourceId == OwnModels.accountSource ? Self.officialId : model.item.sourceId
        let draft = draft(model, of: own, mode: mode)
        if let at = drafts.firstIndex(where: { $0.id == id }) {
          drafts[at].models.append(draft)
        } else {
          drafts.append((id, nil, nil, [draft]))
        }
      }
    }
    var bound = boundProviders
    // The provider in use stays listed after it was unbound.
    if let activeProvider, !bound.contains(where: { $0.provider.id == activeProvider.providerId }) {
      let record = activeProviderRecord
      var provider =
        record ?? HostModelProvider(id: activeProvider.providerId, name: activeProvider.providerId, models: [])
      provider.models.removeAll { $0.id != activeProvider.model }
      let speaking = AgentProviderRouting.resolveProtocol(
        agentId: agentId, activeProvider: activeProvider, providerRecord: record)
      bound.insert((provider, speaking, activeProvider.model), at: 0)
    }
    for (provider, speaking, mainModel) in bound {
      let active = activeProvider?.providerId == provider.id ? activeProvider?.model : nil
      let models = provider.offeredModels(needed: [active ?? (provider.models.isEmpty ? mainModel : "")])
      guard !models.isEmpty else { continue }
      let down: String? =
        switch provider.status.state {
        case .unreachable: String(localized: "Not running")
        case .authError: String(localized: "Auth error")
        default: nil
        }
      let items = provider.originItems(models)
      drafts.append(
        (
          provider.id, down, ProviderFormat.balance(provider.balance),
          zip(models, items).map { draft($0, $1, of: provider, speaking: speaking) }
        ))
    }
    let origins = ModelOrigins.resolve(drafts.flatMap { $0.models.map(\.item) })
    let several = drafts.count > 1
    return drafts.map { source in
      let entries = source.models.map { model in
        let origin = origins[model.item.id] ?? ModelOrigin(source: model.item.sourceName)
        let ends = source.down ?? model.ends
        let named = several || !origin.upstream.isEmpty
        return model.entry(
          Shown(
            line: model.line ?? Self.joined([named ? origin.words : nil, ends]),
            upstream: origin.upstream.isEmpty ? nil : origin.upstream,
            reason: (several ? nil : source.down) ?? (model.gone ? model.ends : nil),
            words: Self.joined([origin.words, model.name, model.line ?? ends]) ?? model.name,
            source: origin.source))
      }
      return Source(
        id: source.id, title: source.models.first.flatMap { origins[$0.item.id]?.source } ?? "",
        detail: source.down ?? source.balance, warn: source.down != nil, entries: entries)
    }
  }

  private static func joined(_ parts: [String?]) -> String? {
    let words = parts.compactMap(\.self).filter { !$0.isEmpty }
    return words.isEmpty ? nil : words.joined(separator: " \u{00B7} ")
  }

  /// The agent's own models, without the ones its account is turned off for.
  private var ownChoices: [ConfigOption.Choice] {
    let agentOwn = host.agentOptions.first { $0.agentId == agentId }?.config
    let choices = options.officialModel(own: agentOwn, onProvider: effectiveBaseProvider != nil)?.choices ?? []
    guard providerCapable else { return choices }
    let own = choices.filter { !$0.value.hasPrefix("kettu_") }
    guard officialDisabled else { return own }
    guard keepLegacyOfficialCurrent, let current = modelOption?.stringValue, !current.isEmpty else { return [] }
    return own.filter { $0.value == current }
  }

  private func draft(_ model: OwnModels.Model, of own: OwnModels, mode: ProviderSwitchMode) -> Draft {
    let choice = model.choice
    let facts = ModelFacts.of(choice, agentId: agentId)
    // A gateway may write the size a model runs with after its ID, as in `glm-5.4[1m]`.
    let whole = choice.wholeModelId
    let size =
      own.viaGateway && whole.hasSuffix("]")
      ? whole.firstMatch(of: /(?i)\[(\d+[km])\]$/).map { $0.1.uppercased() } : nil
    var uses: String?
    if model.isDefault, let id = choice.modelId, !id.isEmpty {
      let name = own.models.first { !$0.isDefault && ($0.choice.modelId ?? $0.id) == id }?.name ?? id
      uses = String(localized: "Uses \(name)")
    }
    let qualifier = model.qualifier.prefix(1).uppercased() + model.qualifier.dropFirst()
    return Draft(
      item: model.item, name: model.name, ends: Self.joined([qualifier, size]), line: uses
    ) { shown in
      Entry(
        id: choice.value, title: model.name, wholeTitle: model.fullName, rawModelId: choice.modelId ?? choice.value,
        line: shown.line,
        upstream: shown.upstream, reason: shown.reason, words: shown.words, provider: nil, protocol: nil,
        mark: facts.mark, rating: facts.rating, switchMode: mode,
        disabled: running && modelOption?.idleOnly == true, note: note(mode, shown.source),
        searchText: [
          model.name, choice.name, choice.value, choice.modelId ?? "", shown.source, host.agentName(agentId),
        ].joined(separator: " "),
        officialChoice: choice)
    }
  }

  private func draft(
    _ model: ProviderModel, _ item: ModelOrigins.Item, of provider: HostModelProvider, speaking: ProviderProtocol
  ) -> Draft {
    let gone = model.missingUpstream == true
    let window = model.contextWindow(for: agentId).map(ProviderFormat.contextTokens)
    let facts = ModelFacts.of(ConfigOption.Choice(value: model.id, name: item.name), agentId: agentId)
    let mode = AgentProviderRouting.classifySwitch(
      agentId: agentId, hasTurns: hasTurns, current: currentProviderTarget,
      next: .provider(providerId: provider.id, protocol: speaking, model: model.id))
    let state = provider.status.state
    return Draft(item: item, name: item.name, ends: gone ? String(localized: "No longer offered") : window, gone: gone)
    { shown in
      Entry(
        id: item.id, title: item.name, wholeTitle: item.name, rawModelId: model.id, line: shown.line,
        upstream: shown.upstream,
        reason: shown.reason, words: shown.words, provider: provider, protocol: speaking, mark: facts.mark,
        rating: facts.rating, switchMode: mode, disabled: state == .unreachable || state == .authError,
        note: state == .unreachable
          ? String(localized: "\(provider.name) is not running")
          : state == .authError ? String(localized: "Check API key for \(provider.name)") : note(mode, provider.name),
        searchText: [item.name, model.id, shown.source, window ?? ""].joined(separator: " "), officialChoice: nil)
    }
  }

  private func note(_ mode: ProviderSwitchMode, _ source: String) -> String? {
    switch mode {
    case .handoff: String(localized: "Handoff · \(source)")
    case .sameProtocol: String(localized: "Next turn · \(source)")
    case .inPlace: nil
    }
  }

}

extension AgentStatus {
  /// Returns the trailing status tag for an agent row: missing model sources, sign-in required,
  /// exhausted limit, or tightest plan window at or above 90%.
  static func tag(
    _ item: AgentStatus,
    host: HostModel,
    displayMode: PlanLimitDisplayMode = .used
  ) -> (text: LocalizedStringKey, bad: Bool)? {
    if host.isOfficialDisabled(for: item.id) {
      return host.hasUsableBoundProvider(for: item.id) ? nil : ("No sources", false)
    }
    if host.requiresOfficialSignIn(item) { return ("Sign in", false) }
    guard let window = host.planLimits(of: item).tightest(now: Date.now.timeIntervalSince1970 * 1000) else {
      return nil
    }
    if window.reached || window.percent >= 100 { return ("\(window.limit.label) used up", true) }
    if window.percent >= 90 {
      let shown = window.shownPercent(in: displayMode)
      switch displayMode {
      case .used:
        return ("\(window.limit.label) \(shown)%", false)
      case .left:
        return ("\(window.limit.label) \(shown)% left", false)
      }
    }
    return nil
  }
}

extension View {
  /// Puts the keyboard away while the model menu is open, since the room above it cuts the card
  /// short, and brings it back when the menu closes if it was out.
  func keyboardAway(while open: Bool, focused: Binding<Bool>) -> some View {
    modifier(KeyboardAway(open: open, focused: focused))
  }
}

private struct KeyboardAway: ViewModifier {
  let open: Bool
  @Binding var focused: Bool
  @State private var refocus = false

  func body(content: Content) -> some View {
    content.onChange(of: open) { _, open in
      if open {
        refocus = focused
        focused = false
      } else if refocus {
        refocus = false
        focused = true
      }
    }
  }
}

/// What a model row shows that the model alone decides: its rating and its vendor's mark. Worked out
/// once per model, since the regexes behind them cost a good share of a frame and the menu can
/// redraw on every batch of a running turn.
struct ModelFacts {
  let rating: ModelRating?
  let mark: String

  private struct Key: Hashable {
    let choice: ConfigOption.Choice
    let agentId: String
  }

  private static var known: [Key: ModelFacts] = [:]

  static func of(_ choice: ConfigOption.Choice, agentId: String) -> ModelFacts {
    let key = Key(choice: choice, agentId: agentId)
    if let found = known[key] { return found }
    let facts = ModelFacts(rating: ModelRating.of(row: choice), mark: ModelVendor.mark(of: choice, agentId: agentId))
    // Agents list tens of models at most; the bound only keeps a long-lived app from growing it.
    if known.count >= 1024 { known.removeAll(keepingCapacity: true) }
    known[key] = facts
    return facts
  }
}

/// The harness whose mark is a model's vendor's, by the model's name and then its id: the
/// session's own when it is one of the vendor's agents, else the vendor's main one, else the
/// session's agent. OpenAI's models take Codex's mark and Google's Antigravity's.
enum ModelVendor {
  private static let vendors: [(Regex<Substring>, [String])] = [
    (/(?i)claude|\bfable\b|\bopus\b|\bsonnet\b|\bhaiku\b/, ["claude-code"]),
    (/(?i)deepseek/, ["deepseek"]),
    (/(?i)gemini|gemma/, ["antigravity", "gemini"]),
    (/(?i)kimi|moonshot/, ["kimi"]),
    (/(?i)\bglm|zhipu/, ["glm"]),
    (/(?i)grok/, ["grok"]),
    (/(?i)minimax/, ["minimax"]),
    (/(?i)qwen/, ["qwen"]),
    (/(?i)mistral|devstral|codestral|magistral/, ["mistral-vibe"]),
    (/(?i)\bmuse\b/, ["muse"]),
    (/(?i)gpt|openai|codex|\bo[1-9]\b|\bastra\b|\bsol\b|\bterra\b|\bluna\b/, ["codex"]),
  ]

  private static let nameSeparator = /\s+[·(]/

  static func mark(of choice: ConfigOption.Choice, agentId: String) -> String {
    let own = AgentMark.harness(agentId)
    let name = String(choice.name.split(separator: nameSeparator).first ?? Substring(choice.name))
    for text in [name, choice.value] {
      if let agents = vendors.first(where: { text.contains($0.0) })?.1 {
        return agents.contains(own) ? agentId : agents[0]
      }
    }
    return agentId
  }
}

/// Speed, quality and cost from 1 to 5, the desktop's table by model family: no agent reports
/// these, so a model of a family not listed shows no bars.
struct ModelRating: Equatable {
  var speed: Int
  var quality: Int
  var cost: Int

  private static let families: [(Regex<Substring>, ModelRating)] = [
    (/(?i)fable/, .init(speed: 1, quality: 5, cost: 5)),
    (/(?i)opus/, .init(speed: 2, quality: 5, cost: 4)),
    (/(?i)sonnet/, .init(speed: 4, quality: 4, cost: 3)),
    (/(?i)haiku/, .init(speed: 5, quality: 3, cost: 1)),
    (/(?i)\bsol\b|-sol\b/, .init(speed: 2, quality: 5, cost: 4)),
    (/(?i)astra/, .init(speed: 1, quality: 5, cost: 5)),
    (/(?i)terra/, .init(speed: 3, quality: 4, cost: 3)),
    (/(?i)luna/, .init(speed: 5, quality: 3, cost: 2)),
    // A vendor's fast tier, such as Gemini Flash, before the vendor's own row.
    (/(?i)flash|lite|turbo/, .init(speed: 5, quality: 3, cost: 1)),
    // Before the mini row, which their names contain.
    (/(?i)gemini/, .init(speed: 3, quality: 5, cost: 3)),
    (/(?i)minimax/, .init(speed: 3, quality: 4, cost: 1)),
    (/(?i)nano/, .init(speed: 5, quality: 2, cost: 1)),
    (/(?i)mini/, .init(speed: 5, quality: 3, cost: 1)),
    (/(?i)deepseek/, .init(speed: 3, quality: 4, cost: 1)),
    (/(?i)kimi|\bk2\b/, .init(speed: 3, quality: 4, cost: 2)),
    (/(?i)qwen/, .init(speed: 3, quality: 4, cost: 2)),
    (/(?i)glm/, .init(speed: 3, quality: 4, cost: 2)),
    (/(?i)grok/, .init(speed: 3, quality: 4, cost: 3)),
    (/(?i)gpt-?oss/, .init(speed: 4, quality: 3, cost: 1)),
    (/(?i)codex/, .init(speed: 3, quality: 4, cost: 3)),
    (/(?i)gpt-?\d/, .init(speed: 3, quality: 4, cost: 3)),
    (/(?i)\bo[134]\b/, .init(speed: 2, quality: 5, cost: 4)),
  ]

  /// A row's rating: the agent's Default takes the bars of the model its description names.
  static func of(row choice: ConfigOption.Choice) -> ModelRating? {
    let isDefault = choice.value.lowercased() == "default" || choice.name.lowercased().hasPrefix("default")
    guard isDefault else { return of(choice) }
    guard let description = choice.description else { return nil }
    return of(ConfigOption.Choice(value: description, name: description))
  }

  /// The family's rating; an older version rates a step lower, a long context costs a step more.
  static func of(_ choice: ConfigOption.Choice) -> ModelRating? {
    let text = "\(choice.value) \(choice.name)"
    guard let found = families.first(where: { text.contains($0.0) })?.1 else { return nil }
    let older = choice.group?.localizedCaseInsensitiveContains("older") == true
    let long = text.contains(/(?i)\b1m\b|1m context|\[1m\]/)
    return ModelRating(
      speed: found.speed, quality: min(5, max(1, found.quality - (older ? 1 : 0))),
      cost: min(5, max(1, found.cost + (long ? 1 : 0))))
  }
}
