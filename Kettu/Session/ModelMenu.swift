import KettuKit
import SwiftUI

/// A model row under a finger that slid onto the model menu from the model button, and where each
/// row is, so the button's slide can find it. A tap on the button opens the menu; a press that
/// slides onto a row chooses it on release.
@Observable
final class ModelSlide {
  var pressed: String?
  @ObservationIgnored var frames: [String: CGRect] = [:]

  func row(at point: CGPoint) -> String? {
    frames.first { $0.value.contains(point) }?.key
  }
}

/// Selection payload emitted when the user picks a custom provider model or official model in `ModelMenu`.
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
  let targetProviderName: String
  let targetModelName: String
  let mode: Mode
  let previousProvider: SessionProviderView?
  let previousModelValue: String
}

/// The model menu, the desktop's model picker as a card: the agent's models with their speed,
/// quality and cost bars, More models, the effort, the agent's switches, Switch agent, and a line
/// at the foot about the last thing touched. More models and Switch agent are levels inside the
/// card; choosing a model or an agent closes it.
struct ModelMenu: View {
  let agentId: String
  let host: HostModel
  let options: [ConfigOption]
  let running: Bool
  let set: (String, ConfigValue) -> Void
  /// Active custom provider shown as selected in this picker (nil when official).
  var activeProvider: SessionProviderView? = nil
  /// Authoritative provider recorded on the session for switch classification (defaults to `activeProvider`).
  var baseProvider: SessionProviderView? = nil
  /// Whether the session already has user turns (drives `Next turn` vs `Handoff` classification).
  var hasTurns = false
  /// Called when a provider-capable session picks either a custom provider model or an official model.
  var onPickProvider: ((ModelMenuProviderSelection) -> Void)? = nil
  /// Picks another agent. With `choose` the values chosen for it go along.
  var switchTo: ((String) -> Void)?
  var agentTitle: LocalizedStringKey = "Switch agent"
  var agentNote: LocalizedStringKey?
  /// Opens on the agents, with nothing before them to go back to.
  var startsOnAgents = false
  var choose: ((String, [String: ConfigValue]) -> Void)?
  /// Roles to start as, a group before the agents; none where a session is not being started.
  var roles: [KettuRole] = []
  var activeRole: String?
  var pickRole: ((KettuRole) -> Void)?
  var close: () -> Void = {}
  /// The height the card may take, less while the keyboard is out.
  var maxHeight: CGFloat = 640
  /// The model button's slide, where the menu opens over a session's composer.
  var slide: ModelSlide?
  /// When true, renders as a bottom sheet with sheet header (`Model` + agent/account subtitle + close)
  /// instead of a floating bordered card.
  var sheetMode = false
  @State private var level = Level.main
  @State private var forward = true
  @State private var query = ""
  @State private var pressed: String?
  /// What the foot says about the control last touched, until the menu closes or changes level.
  @State private var hint: String?
  @State private var mainHeight: CGFloat = 0
  @FocusState private var searching: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage(PlanLimitDisplayMode.storageKey) private var planLimitDisplayMode = PlanLimitDisplayMode.used

  private enum Level: Hashable {
    case main, more, agents
  }

  private enum AgentScrollID: Hashable {
    case role(String)
    case agent(String)
  }

  private static let mainRows = 4
  private let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)

  private var agent: AgentStatus? { host.agents.first { $0.id == agentId } }
  private var modelOption: ConfigOption? { options.first { $0.category == .model } }
  private var rawEffort: ConfigOption? { options.first { $0.category == .thoughtLevel && !$0.isBoolean } }
  private var effort: ConfigOption? {
    if let activeProvider {
      let knownLevels = host.agentOptions.first { $0.agentId == agentId }?.levels
      return AgentProviderRouting.resolveEffortOption(
        agentId: agentId,
        providerView: activeProvider,
        providerRecord: activeProviderRecord,
        knownLevels: knownLevels,
        fallbackOption: rawEffort
      )
    }
    if officialDisabled && !keepLegacyOfficialCurrent { return nil }
    return rawEffort
  }
  private var canSwitch: Bool { switchTo != nil || choose != nil }
  private var ultracode: Bool {
    if officialDisabled && activeProvider == nil && !keepLegacyOfficialCurrent { return false }
    return ComposerOptions.ultracodeOn(options)
  }
  private func idleOnly(_ option: ConfigOption) -> Bool { option.idleOnly == true && running }

  private var providerCapable: Bool {
    onPickProvider != nil && AgentProviderRouting.supportsModelProviders(agentId)
  }

  private var officialDisabled: Bool {
    providerCapable && host.isOfficialDisabled(for: agentId)
  }

  private var boundProviders: [(provider: HostModelProvider, protocol: ProviderProtocol, mainModel: String)] {
    providerCapable ? host.boundProviders(for: agentId) : []
  }

  private var effectiveBaseProvider: SessionProviderView? {
    baseProvider ?? activeProvider
  }

  /// Keeps only the active official model on an existing official session with turns so history stays identifiable.
  private var keepLegacyOfficialCurrent: Bool {
    officialDisabled && activeProvider == nil && effectiveBaseProvider == nil && hasTurns
  }

  private var useGroupedMenu: Bool {
    providerCapable
      && (!boundProviders.isEmpty || activeProvider != nil || effectiveBaseProvider != nil || officialDisabled)
  }

  private var activeProviderRecord: HostModelProvider? {
    activeProvider.flatMap { host.provider(id: $0.providerId) }
  }

  private var activeProviderName: String? {
    activeProvider.map { activeProviderRecord?.name ?? $0.providerId }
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

  private var activeGroupedSelectionId: String {
    if let activeProvider {
      return AgentProviderRouting.encodeProviderModelChoice(
        providerId: activeProvider.providerId, modelId: activeProvider.model)
    }
    return modelOption?.stringValue ?? ""
  }

  private struct GroupedEntry: Identifiable {
    let id: String
    let title: String
    let rawModelId: String
    let subtitle: String?
    let moreSubtitle: String?
    let provider: HostModelProvider?
    let `protocol`: ProviderProtocol?
    let providerName: String
    let markId: String
    let rating: ModelRating?
    let switchMode: ProviderSwitchMode
    let disabled: Bool
    let footCaption: String
    let searchText: String
    let officialChoice: ConfigOption.Choice?
  }

  private struct GroupedSection: Identifiable {
    let id: String
    let title: String
    let detail: String?
    let warn: Bool
    let entries: [GroupedEntry]
  }

  private var officialVendorDetail: String? {
    if let tier = agent?.account?.planTier, !tier.isEmpty { return tier }
    if let label = agent?.account?.label, !label.isEmpty { return label }
    switch AgentProviderRouting.harnessId(of: agentId) {
    case "codex": return "OpenAI"
    case "claude-code": return "Anthropic"
    case "gemini": return "Google"
    case "deepseek": return "DeepSeek"
    default: return nil
    }
  }

  private var groupedSections: [GroupedSection] {
    guard useGroupedMenu else { return [] }
    var sections: [GroupedSection] = []
    var seenProviderIds: Set<String> = []
    let officialTitle = String(localized: "Official")

    for bound in boundProviders {
      let provider = bound.provider
      seenProviderIds.insert(provider.id)
      let isUnreachable = provider.status.state == .unreachable
      let isAuthBad = provider.status.state == .authError
      let isDown = isUnreachable || isAuthBad
      let balance = ProviderFormat.balance(provider.balance)
      let detail: String? =
        isUnreachable
        ? String(localized: "Not running")
        : isAuthBad
          ? String(localized: "Auth error")
          : balance

      let available = provider.models.filter { $0.missingUpstream != true }
      let enabled = available.filter(\.enabled)
      var candidates = enabled.isEmpty ? (available.isEmpty ? provider.models : available) : enabled
      let ensureIds = [
        activeProvider?.providerId == provider.id ? activeProvider?.model : nil,
        candidates.isEmpty && !bound.mainModel.isEmpty ? bound.mainModel : nil,
      ].compactMap { $0?.isEmpty == false ? $0 : nil }
      for ensureId in ensureIds where !candidates.contains(where: { $0.id == ensureId }) {
        candidates.insert(ProviderModel(id: ensureId, name: nil, enabled: true, source: .custom), at: 0)
      }

      let entries: [GroupedEntry] = candidates.map { entry in
        makeCustomEntry(
          provider: provider,
          protocol: bound.protocol,
          entry: entry,
          isUnreachable: isUnreachable,
          isAuthBad: isAuthBad,
          isDown: isDown
        )
      }
      if !entries.isEmpty {
        sections.append(
          GroupedSection(
            id: provider.id,
            title: provider.name.uppercased(),
            detail: detail,
            warn: isDown,
            entries: entries
          ))
      }
    }

    if let activeProvider, !seenProviderIds.contains(activeProvider.providerId) {
      let providerRecord = activeProviderRecord
      let name = providerRecord?.name ?? activeProvider.providerId
      let modelEntry =
        providerRecord?.models.first(where: { $0.id == activeProvider.model })
        ?? ProviderModel(id: activeProvider.model, name: nil, enabled: true, source: .custom)
      let proto = AgentProviderRouting.resolveProtocol(
        agentId: agentId, activeProvider: activeProvider, providerRecord: providerRecord)
      let fallbackProvider =
        providerRecord
        ?? HostModelProvider(
          id: activeProvider.providerId,
          name: name,
          models: [modelEntry]
        )
      let entry = makeCustomEntry(
        provider: fallbackProvider,
        protocol: proto,
        entry: modelEntry,
        isUnreachable: fallbackProvider.status.state == .unreachable,
        isAuthBad: fallbackProvider.status.state == .authError,
        isDown: fallbackProvider.status.state == .unreachable || fallbackProvider.status.state == .authError
      )
      sections.insert(
        GroupedSection(
          id: activeProvider.providerId,
          title: name.uppercased(),
          detail: nil,
          warn: false,
          entries: [entry]
        ),
        at: 0
      )
    }

    let allOfficialChoices = (modelOption?.choices ?? []).filter { !$0.value.hasPrefix("kettu_") }
    let officialChoices: [ConfigOption.Choice] =
      if officialDisabled {
        if keepLegacyOfficialCurrent,
          let activeValue = modelOption?.stringValue, !activeValue.isEmpty
        {
          allOfficialChoices.filter { $0.value == activeValue }
        } else {
          []
        }
      } else {
        allOfficialChoices
      }
    if !officialChoices.isEmpty {
      let officialMode = AgentProviderRouting.classifySwitch(
        agentId: agentId,
        hasTurns: hasTurns,
        current: currentProviderTarget,
        next: .official
      )
      let vendorDetail = officialVendorDetail
      let entries: [GroupedEntry] = officialChoices.map { choice in
        let facts = ModelFacts.of(choice, agentId: agentId)
        let caption: String =
          switch officialMode {
          case .handoff:
            String(localized: "Handoff \u{00B7} \(vendorDetail ?? officialTitle)")
          case .sameProtocol:
            String(localized: "Next turn \u{00B7} \(vendorDetail ?? officialTitle)")
          case .inPlace:
            facts.line ?? choice.name
          }
        let searchTerms = [
          facts.name, choice.name, choice.value, choice.modelId ?? "", officialTitle,
          vendorDetail ?? "", host.agentName(agentId),
        ].joined(separator: " ")
        return GroupedEntry(
          id: choice.value,
          title: facts.name,
          rawModelId: choice.modelId ?? choice.value,
          subtitle: facts.line,
          moreSubtitle: facts.line,
          provider: nil,
          protocol: nil,
          providerName: officialTitle,
          markId: facts.mark,
          rating: facts.rating,
          switchMode: officialMode,
          disabled: modelOption.map(idleOnly) ?? false,
          footCaption: caption,
          searchText: searchTerms,
          officialChoice: choice
        )
      }
      sections.append(
        GroupedSection(
          id: "__official__",
          title: officialTitle.uppercased(),
          detail: vendorDetail,
          warn: false,
          entries: entries
        ))
    }

    return sections
  }

  private func makeCustomEntry(
    provider: HostModelProvider,
    protocol proto: ProviderProtocol,
    entry: ProviderModel,
    isUnreachable: Bool,
    isAuthBad: Bool,
    isDown: Bool
  ) -> GroupedEntry {
    let displayName = AgentProviderRouting.displayModelName(modelId: entry.id, modelName: entry.name)
    let ctx = entry.contextWindow.map(ProviderFormat.contextTokens).flatMap { $0.isEmpty ? nil : $0 }
    let idPart = displayName != entry.id ? entry.id : nil
    let subtitle = [provider.name, idPart, ctx].compactMap(\.self).joined(separator: " \u{00B7} ")
    let moreSubParts = [idPart, ctx].compactMap(\.self)
    let moreSubtitle = moreSubParts.isEmpty ? nil : moreSubParts.joined(separator: " \u{00B7} ")
    let synthChoice = ConfigOption.Choice(value: entry.id, name: displayName)
    let rating = ModelRating.of(row: synthChoice)
    let markId = ModelVendor.mark(of: synthChoice, agentId: agentId)
    let switchMode = AgentProviderRouting.classifySwitch(
      agentId: agentId,
      hasTurns: hasTurns,
      current: currentProviderTarget,
      next: .provider(providerId: provider.id, protocol: proto, model: entry.id)
    )
    let infoLine = [provider.name, ctx].compactMap(\.self).joined(separator: " \u{00B7} ")
    let caption: String =
      if isUnreachable {
        String(localized: "\(provider.name) is not running")
      } else if isAuthBad {
        String(localized: "Check API key for \(provider.name)")
      } else {
        switch switchMode {
        case .handoff: String(localized: "Handoff \u{00B7} \(infoLine)")
        case .sameProtocol: String(localized: "Next turn \u{00B7} \(infoLine)")
        case .inPlace: infoLine.isEmpty ? displayName : infoLine
        }
      }
    let searchTerms = [displayName, entry.id, provider.name, ctx ?? ""].joined(separator: " ")
    return GroupedEntry(
      id: AgentProviderRouting.encodeProviderModelChoice(providerId: provider.id, modelId: entry.id),
      title: displayName,
      rawModelId: entry.id,
      subtitle: subtitle.isEmpty ? nil : subtitle,
      moreSubtitle: moreSubtitle,
      provider: provider,
      protocol: proto,
      providerName: provider.name,
      markId: markId,
      rating: rating,
      switchMode: switchMode,
      disabled: isDown,
      footCaption: caption,
      searchText: searchTerms,
      officialChoice: nil
    )
  }

  /// Shortcut models shown on the Main level when grouped multi-provider mode is active:
  /// top 4 from the currently active source (active provider, or official, or first bound provider).
  private func mainGroupedEntries(from sections: [GroupedSection]) -> [GroupedEntry] {
    let sourceEntries: [GroupedEntry] =
      if let activeProvider, let section = sections.first(where: { $0.id == activeProvider.providerId }) {
        section.entries
      } else if let official = sections.first(where: { $0.id == "__official__" }), !official.entries.isEmpty {
        official.entries
      } else {
        sections.first?.entries ?? []
      }
    let first = Array(sourceEntries.prefix(Self.mainRows))
    let activeId = activeGroupedSelectionId
    guard let chosen = sourceEntries.first(where: { $0.id == activeId }),
      !first.contains(where: { $0.id == chosen.id })
    else { return first }
    return Array(first.prefix(Self.mainRows - 1)) + [chosen]
  }

  private func litGrouped(in shown: [GroupedEntry]) -> GroupedEntry? {
    shown.first { $0.id == pointed } ?? shown.first { $0.id == activeGroupedSelectionId }
  }

  private func pickGroupedEntry(_ entry: GroupedEntry) {
    if let onPickProvider {
      onPickProvider(
        ModelMenuProviderSelection(
          provider: entry.provider,
          protocol: entry.protocol,
          modelId: entry.officialChoice?.value ?? entry.rawModelId,
          modelName: entry.title
        ))
    } else if let choice = entry.officialChoice, let modelOption {
      set(modelOption.id, .string(choice.value))
    }
    close()
  }

  var body: some View {
    let level = startsOnAgents && level == .main ? Level.agents : level
    let content = VStack(alignment: .leading, spacing: 0) {
      if sheetMode && level == .main {
        sheetHeader
      }
      Group {
        switch level {
        case .main: main
        case .more: more
        case .agents: agents
        }
      }
      .id(level)
      .transition(levelTransition)
    }
    .background(alignment: .bottom) {
      if ultracode && level == .main { UltraFloor().frame(height: 170).transition(.opacity) }
    }
    .animation(.easeInOut(duration: 0.5), value: ultracode)
    .animation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.28), value: level)
    .simultaneousGesture(
      DragGesture(minimumDistance: 24).onEnded { drag in
        guard level != .main, drag.translation.width > 70, abs(drag.translation.height) < 50 else { return }
        back()
      }
    )
    .sensoryFeedback(.selection, trigger: modelOption?.stringValue)
    .sensoryFeedback(.selection, trigger: slide?.pressed) { _, now in now != nil }
    .onDisappear { slide?.frames = [:] }

    if sheetMode {
      content
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.raised)
    } else {
      content
        .background(Palette.raised)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
        // Cast by the card's shape rather than its contents, so a switch or bar moving inside does not
        // draw the shadow again on every frame.
        .background {
          shape.fill(Palette.raised)
            .shadow(color: .black.opacity(0.2), radius: 28, y: 16)
            .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
        }
    }
  }

  /// Sheet header shown when presented as a bottom sheet from the session composer (`g3-session/model.html`).
  private var sheetHeader: some View {
    let officialSecondary =
      (officialDisabled && !keepLegacyOfficialCurrent) ? nil : (agent?.account?.planTier ?? agent?.account?.label)
    let secondary = activeProviderName ?? officialSecondary
    let subtitleParts = [
      host.agentName(agentId),
      secondary,
    ].compactMap(\.self).filter { !$0.isEmpty }
    return HStack(spacing: 10) {
      VStack(alignment: .leading, spacing: 1) {
        Text("Model")
          .font(Typography.navTitle)
          .foregroundStyle(Palette.ink)
        if !subtitleParts.isEmpty {
          Text(verbatim: subtitleParts.joined(separator: " \u{00B7} "))
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
        }
      }
      Spacer(minLength: 0)
      SheetCloseButton()
    }
    .padding(.leading, 20)
    .padding(.trailing, 16)
    .padding(.top, 16)
    .padding(.bottom, 6)
  }

  private var levelTransition: AnyTransition {
    if reduceMotion { return .opacity }
    return .asymmetric(
      insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
      removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity))
  }

  private func push(_ next: Level) {
    forward = true
    query = ""
    hint = nil
    level = next
  }

  private func back() {
    forward = false
    query = ""
    searching = false
    if startsOnAgents { close() } else { level = .main }
  }

  // MARK: The models

  /// The first four models, and the chosen one in the fourth row when it is not among them.
  private var shownModels: [ConfigOption.Choice] {
    let choices = modelOption?.choices ?? []
    let first = Array(choices.prefix(Self.mainRows))
    guard let chosen = choices.first(where: { $0.value == modelOption?.stringValue }),
      !first.contains(chosen)
    else { return first }
    return Array(first.prefix(Self.mainRows - 1)) + [chosen]
  }

  private var moreModels: [ConfigOption.Choice] {
    let shown = Set(shownModels.map(\.value))
    return (modelOption?.choices ?? []).filter { !shown.contains($0.value) }
  }

  /// The row a finger is on, from a press here or the button's slide.
  private var pointed: String? { pressed ?? slide?.pressed }

  /// The row whose bars light up and whose words the foot says: the pointed one, else the chosen.
  private var lit: ConfigOption.Choice? {
    let shown = shownModels
    return shown.first { $0.value == pointed } ?? shown.first { $0.value == modelOption?.stringValue }
  }

  // MARK: Levels

  private var main: some View {
    let grouped = useGroupedMenu
    let sections = grouped ? groupedSections : []
    let groupedShown = grouped ? mainGroupedEntries(from: sections) : []
    let groupedTotal = grouped ? sections.reduce(0) { $0 + $1.entries.count } : 0
    let hasNoModelSources = grouped && officialDisabled && sections.isEmpty
    let shown = grouped ? [] : shownModels
    let rated =
      grouped
      ? groupedShown.contains { $0.rating != nil }
      : shown.contains { ModelFacts.of($0, agentId: agentId).rating != nil }
    let litValue = grouped ? litGrouped(in: groupedShown)?.id : self.lit?.value
    let footerLine: String =
      if let hint {
        hint
      } else if grouped {
        litGrouped(in: groupedShown)?.footCaption ?? " "
      } else {
        lit.map { ModelFacts.of($0, agentId: agentId).line ?? $0.name } ?? " "
      }
    return ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        if grouped {
          if !groupedShown.isEmpty {
            head(rated: rated)
            VStack(spacing: 0) {
              ForEach(groupedShown) { entry in
                groupedMainRow(entry, rated: rated, lit: litValue)
              }
            }
          } else if hasNoModelSources {
            noModelSourcesEmptyView
          }
          if groupedTotal > 0 {
            moreModelsButton(count: groupedTotal)
          }
        } else if let modelOption, !shown.isEmpty {
          head(rated: rated)
          VStack(spacing: 0) {
            ForEach(shown, id: \.value) { modelRow($0, option: modelOption, rated: rated, lit: litValue) }
          }
          if !moreModels.isEmpty {
            moreModelsButton(count: moreModels.count)
          }
        }
        settings(hideOfficialControls: hasNoModelSources)
        foot(Text(verbatim: footerLine))
      }
      .padding(6)
      .onGeometryChange(for: CGFloat.self, of: \.size.height) { mainHeight = $0 }
    }
    .scrollBounceBehavior(.basedOnSize)
    .scrollIndicators(.hidden)
    .frame(maxHeight: sheetMode ? .infinity : maxHeight)
    .fixedSize(horizontal: false, vertical: !sheetMode)
  }

  private func moreModelsButton(count: Int) -> some View {
    Button {
      push(.more)
    } label: {
      HStack(spacing: 8) {
        Text("More models").foregroundStyle(Palette.ink2)
        Spacer(minLength: 8)
        Text(count, format: .number)
          .font(Self.small)
          .foregroundStyle(Palette.faint)
          .monospacedDigit()
        chevron
      }
      .font(Self.label)
      .padding(.horizontal, 12)
      .frame(minHeight: 40)
      .contentShape(Rectangle())
    }
    .buttonStyle(PickerRowStyle())
  }

  private var noModelSourcesEmptyView: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text("No model sources enabled")
        .font(Self.name)
        .foregroundStyle(Palette.ink)
      Text("Official models are turned off and no Model API is enabled. Enable one in Agent Settings on your computer.")
        .font(Self.small)
        .foregroundStyle(Palette.ink3)
        .fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 12)
    .padding(.vertical, 14)
  }

  /// Effort, model-config selects, the agent's switches and Switch agent, under a hairline.
  @ViewBuilder private func settings(hideOfficialControls: Bool) -> some View {
    let selects = hideOfficialControls ? [] : options.modelConfigSelects
    let switches = hideOfficialControls ? [] : options.switches
    let effortOption = hideOfficialControls ? nil : effort
    let effortDial = effortOption?.effortDial
    let hasEffort = effortDial?.stops.isEmpty == false
    if hasEffort || !selects.isEmpty || !switches.isEmpty || canSwitch {
      VStack(alignment: .leading, spacing: 0) {
        if let effortOption, let effortDial, !effortDial.stops.isEmpty { effortRow(effortOption, dial: effortDial) }
        ForEach(selects) { selectRow($0) }
        ForEach(switches) { switchRow($0) }
        if canSwitch { switchAgentRow }
      }
      .padding(.top, 4)
      .overlay(alignment: .top) { rule }
      .padding(.top, 4)
    }
  }

  @ViewBuilder private var more: some View {
    if useGroupedMenu {
      groupedMore
    } else {
      officialMore
    }
  }

  private var groupedMore: some View {
    let allSections = groupedSections
    let totalCount = allSections.reduce(0) { $0 + $1.entries.count }
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let filteredSections: [GroupedSection] =
      if trimmed.isEmpty {
        allSections
      } else {
        allSections.compactMap { section in
          let matches = section.entries.filter { $0.searchText.localizedCaseInsensitiveContains(trimmed) }
          return matches.isEmpty
            ? nil
            : GroupedSection(
              id: section.id, title: section.title, detail: section.detail, warn: section.warn, entries: matches)
        }
      }
    let shownCount = filteredSections.reduce(0) { $0 + $1.entries.count }
    return VStack(alignment: .leading, spacing: 0) {
      backRow(Text("More models")) {
        if trimmed.isEmpty {
          Text(totalCount, format: .number)
        } else {
          Text("\(shownCount) of \(totalCount)")
        }
      }
      SearchBox(prompt: "Search models", text: $query, focused: $searching)
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          if filteredSections.isEmpty {
            Text("No models match")
              .font(Typography.scaled(14, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink3)
              .frame(maxWidth: .infinity)
              .padding(.vertical, 24)
          }
          ForEach(filteredSections) { section in
            groupedSectionHead(section)
            ForEach(section.entries) { entry in
              groupedMoreRow(entry)
            }
          }
        }
      }
      .scrollBounceBehavior(.basedOnSize)
      .mask {
        LinearGradient(
          stops: [.init(color: .black, location: 0.9), .init(color: .clear, location: 1)], startPoint: .top,
          endPoint: .bottom)
      }
      .frame(maxHeight: .infinity)
      foot(Text("From \(source)"))
    }
    .padding(6)
    .frame(height: levelHeight)
  }

  private var officialMore: some View {
    let shown = filtered(moreModels) { $0.name }
    let groups = Self.groups(shown)
    return VStack(alignment: .leading, spacing: 0) {
      backRow(Text("More models")) {
        if query.isEmpty {
          Text(moreModels.count, format: .number)
        } else {
          Text("\(shown.count) of \(moreModels.count)")
        }
      }
      SearchBox(prompt: "Search models", text: $query, focused: $searching)
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          if shown.isEmpty {
            Text("No models match")
              .font(Typography.scaled(14, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink3)
              .frame(maxWidth: .infinity)
              .padding(.vertical, 24)
          }
          ForEach(groups, id: \.name) { group in
            if groups.count > 1 { groupHead(group.name) }
            ForEach(group.items, id: \.value) { choice in
              if let modelOption { moreRow(choice, option: modelOption) }
            }
          }
        }
      }
      .scrollBounceBehavior(.basedOnSize)
      .mask {
        LinearGradient(
          stops: [.init(color: .black, location: 0.9), .init(color: .clear, location: 1)], startPoint: .top,
          endPoint: .bottom)
      }
      .frame(maxHeight: .infinity)
      foot(Text("From \(source)"))
    }
    .padding(6)
    .frame(height: levelHeight)
  }

  private var agents: some View {
    let list = host.agents.menuAgents.filter { $0.disabled != true }
    let shown = filtered(list) { host.agentName($0.id) }
    let searchable = list.count > 7
    let scrollTarget = AnyHashable(activeRole.map(AgentScrollID.role) ?? .agent(agentId))
    // Keep header/footer chrome pinned whenever the search field is shown (so opening the keyboard
    // never swaps view branches and drops focus) or when there is enough room for a usable list.
    let pinChrome =
      searchable
      || FloatingMenuLayout.keepsPinnedChrome(
        cardMaxHeight: maxHeight,
        fixedChromeHeight: 76
      )
    return MenuMaxHeightCapLayout(maxHeight: maxHeight) {
      VStack(alignment: .leading, spacing: 0) {
        if pinChrome {
          backRow(Text(agentTitle)) { EmptyView() }
          // A long list of agents can be searched; a short one shows whole.
          if searchable { SearchBox(prompt: "Search agents", text: $query, focused: $searching) }
          MenuAdaptiveScroll(scrollToID: scrollTarget) {
            agentList(shown)
          }
          foot(agentNote.map { Text($0) } ?? Text("Agents on \(host.displayName)"))
        } else {
          MenuAdaptiveScroll(scrollToID: scrollTarget) {
            backRow(Text(agentTitle)) { EmptyView() }
            agentList(shown)
            foot(agentNote.map { Text($0) } ?? Text("Agents on \(host.displayName)"))
          }
        }
      }
      .padding(6)
    }
  }

  @ViewBuilder private func agentList(_ shown: [AgentStatus]) -> some View {
    let roles = shownRoles
    if !roles.isEmpty {
      groupHead(String(localized: "Roles"))
      ForEach(roles) { role in
        roleRow(role).id(AgentScrollID.role(role.ref))
      }
      groupHead(String(localized: "Agents"))
    }
    ForEach(shown) { item in
      agentRow(item).id(AgentScrollID.agent(item.id))
    }
  }

  /// A second level keeps the main level's height, so the card does not jump; the keyboard takes
  /// height from it.
  private var levelHeight: CGFloat {
    min(maxHeight, max(mainHeight, 360))
  }

  // MARK: Parts

  /// Model, and the three columns over the bars.
  private func head(rated: Bool) -> some View {
    HStack(spacing: 12) {
      if !sheetMode { Text("Model") }
      Spacer(minLength: 0)
      if rated {
        HStack(spacing: Self.barGap) {
          // A word wider than its column spills into the gap rather than being cut.
          Text("Speed").fixedSize().frame(width: Self.barWidth)
          Text("Quality").fixedSize().frame(width: Self.barWidth)
          Text("Cost").fixedSize().frame(width: Self.barWidth)
        }
        .fixedSize()
      }
    }
    .font(Self.heading)
    .foregroundStyle(Palette.faint)
    .lineLimit(1)
    .padding(.horizontal, 12)
    .padding(.top, 2)
    .frame(height: 26)
    .accessibilityHidden(true)
  }

  private static let barWidth: CGFloat = 32
  private static let barGap: CGFloat = 10

  // A step under the app's own rows, so the card stays dense.
  /// A model's name.
  private static var name: Font { Typography.scaled(15, .medium, relativeTo: .subheadline) }
  /// A one-line row's label: a switch, Switch agent, More models.
  private static var label: Font { Typography.scaled(15, relativeTo: .subheadline) }
  /// A model's line, the foot and the counts.
  private static var small: Font { Typography.scaled(12.5, relativeTo: .caption) }
  /// The heads over the models and the groups.
  private static var heading: Font { Typography.scaled(11, .medium, relativeTo: .caption2) }
  private static let rowIcon: CGFloat = 17
  private static let mark: CGFloat = 18
  private static let check: CGFloat = 12
  private static let rowRadius: CGFloat = 12

  private func groupedMainRow(_ entry: GroupedEntry, rated: Bool, lit: String?) -> some View {
    let chosen = activeGroupedSelectionId == entry.id
    let isLit = lit == entry.id
    let dimmed = pointed != nil && pointed != entry.id
    return Button {
      pickGroupedEntry(entry)
    } label: {
      HStack(spacing: 10) {
        AgentMark(entry.markId, size: Self.mark)
          .frame(width: Typography.iconSpace(20))
        VStack(alignment: .leading, spacing: 1) {
          HStack(spacing: 4) {
            Text(verbatim: entry.title)
              .font(Self.name)
              .foregroundStyle(entry.disabled ? Palette.ink3 : Palette.ink)
            if chosen {
              Image(icon: .check)
                .font(Typography.icon(Self.check, .semibold))
                .foregroundStyle(Palette.control)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
            }
          }
          if let subtitle = entry.subtitle {
            Text(verbatim: subtitle)
              .font(Self.small)
              .foregroundStyle(Palette.ink3)
          }
        }
        .lineLimit(1)
        Spacer(minLength: 10)
        if let rating = entry.rating {
          Bars(rating: rating, lit: isLit, width: Self.barWidth, gap: Self.barGap)
        } else if rated, entry.provider == nil {
          Text("Varies")
            .font(Self.small)
            .foregroundStyle(Palette.faint)
            .frame(width: Self.barWidth * 3 + Self.barGap * 2)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 6)
      .frame(minHeight: 48)
      .background(
        pointed == entry.id ? Palette.selected : .clear,
        in: RoundedRectangle(cornerRadius: Self.rowRadius, style: .continuous)
      )
      .opacity(entry.disabled ? 0.45 : (dimmed ? 0.5 : 1))
      .animation(.easeOut(duration: 0.2), value: dimmed)
      .contentShape(Rectangle())
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(
        Text(verbatim: [entry.title, entry.subtitle].compactMap(\.self).joined(separator: ", "))
      )
    }
    .buttonStyle(PressReport { down in pressed = down ? entry.id : (pressed == entry.id ? nil : pressed) })
    .disabled(entry.disabled)
    .onGeometryChange(for: CGRect.self) {
      $0.frame(in: .global)
    } action: {
      slide?.frames[entry.id] = $0
    }
    .accessibilityAddTraits(chosen ? .isSelected : [])
  }

  private func groupedSectionHead(_ section: GroupedSection) -> some View {
    HStack(spacing: 8) {
      Text(verbatim: section.title)
        .font(Self.heading)
        .foregroundStyle(Palette.faint)
        .lineLimit(1)
      Spacer(minLength: 8)
      if let detail = section.detail, !detail.isEmpty {
        Text(verbatim: detail)
          .font(Typography.scaled(11, relativeTo: .caption2))
          .foregroundStyle(section.warn ? Palette.warning : Palette.faint)
          .lineLimit(1)
      }
    }
    .padding(.horizontal, 12)
    .padding(.top, 12)
    .padding(.bottom, 4)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isHeader)
  }

  private func groupedMoreRow(_ entry: GroupedEntry) -> some View {
    let chosen = activeGroupedSelectionId == entry.id
    let switchBadge: String? =
      if !chosen, hasTurns {
        switch entry.switchMode {
        case .sameProtocol: String(localized: "Next turn")
        case .handoff: String(localized: "Handoff")
        case .inPlace: nil
        }
      } else {
        nil
      }
    return Button {
      pickGroupedEntry(entry)
    } label: {
      HStack(alignment: .center, spacing: 10) {
        AgentMark(entry.markId, size: Self.mark)
          .frame(width: Typography.iconSpace(20))
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: entry.title)
            .font(Self.name)
            .foregroundStyle(entry.disabled ? Palette.ink3 : Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
          if let subtitle = entry.moreSubtitle, !subtitle.isEmpty {
            Text(verbatim: subtitle)
              .font(Self.small)
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if let switchBadge {
          Text(verbatim: switchBadge)
            .font(Typography.scaled(11, .medium, relativeTo: .caption2))
            .foregroundStyle(Palette.ink3)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Palette.subtle, in: Capsule())
            .fixedSize()
        }
        if chosen {
          Image(icon: .check)
            .font(Typography.icon(Self.check + 1, .semibold))
            .foregroundStyle(Palette.control)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 9)
      .frame(minHeight: 42)
      .background(
        chosen ? Palette.selected : .clear,
        in: RoundedRectangle(cornerRadius: Self.rowRadius, style: .continuous)
      )
      .opacity(entry.disabled ? 0.45 : 1)
      .contentShape(Rectangle())
    }
    .buttonStyle(PickerRowStyle())
    .disabled(entry.disabled)
    .accessibilityAddTraits(chosen ? .isSelected : [])
  }

  private func modelRow(_ choice: ConfigOption.Choice, option: ConfigOption, rated: Bool, lit: String?) -> some View {
    let chosen = option.stringValue == choice.value
    let facts = ModelFacts.of(choice, agentId: agentId)
    let rating = facts.rating
    let isLit = lit == choice.value
    let dimmed = pointed != nil && pointed != choice.value
    return Button {
      set(option.id, .string(choice.value))
      close()
    } label: {
      HStack(spacing: 10) {
        AgentMark(facts.mark, size: Self.mark)
          .frame(width: Typography.iconSpace(20))
        VStack(alignment: .leading, spacing: 1) {
          HStack(spacing: 4) {
            Text(verbatim: facts.name)
              .font(Self.name)
              .foregroundStyle(Palette.ink)
            if chosen {
              Image(icon: .check)
                .font(Typography.icon(Self.check, .semibold))
                .foregroundStyle(Palette.control)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
            }
          }
          if let line = facts.line {
            Text(verbatim: line)
              .font(Self.small)
              .foregroundStyle(Palette.ink3)
          }
        }
        .lineLimit(1)
        Spacer(minLength: 10)
        if let rating {
          Bars(rating: rating, lit: isLit, width: Self.barWidth, gap: Self.barGap)
        } else if rated {
          Text("Varies")
            .font(Self.small)
            .foregroundStyle(Palette.faint)
            .frame(width: Self.barWidth * 3 + Self.barGap * 2)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 6)
      .frame(minHeight: 48)
      .background(
        pointed == choice.value ? Palette.selected : .clear,
        in: RoundedRectangle(cornerRadius: Self.rowRadius, style: .continuous)
      )
      .opacity(dimmed ? 0.5 : 1)
      .animation(.easeOut(duration: 0.2), value: dimmed)
      .contentShape(Rectangle())
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(verbatim: [choice.name, choice.description].compactMap(\.self).joined(separator: ", ")))
      .accessibilityValue(
        rating.map { Text("Speed \($0.speed) of 5, quality \($0.quality) of 5, cost \($0.cost) of 5") }
          ?? Text(verbatim: "")
      )
    }
    .buttonStyle(PressReport { down in pressed = down ? choice.value : (pressed == choice.value ? nil : pressed) })
    .disabled(idleOnly(option))
    .onGeometryChange(for: CGRect.self) {
      $0.frame(in: .global)
    } action: {
      slide?.frames[choice.value] = $0
    }
    .accessibilityAddTraits(chosen ? .isSelected : [])
  }

  private func effortRow(_ effort: ConfigOption, dial: EffortDial) -> some View {
    let stops = dial.stops
    let pick = Binding(
      get: { dial.shown ?? "" },
      set: { value in
        hint =
          idleOnly(effort)
          ? String(localized: "Changes between turns")
          : String(localized: "Higher thinks longer, uses more of your plan")
        guard !idleOnly(effort), value != effort.stringValue else { return }
        set(effort.id, .string(value))
      })
    return VStack(alignment: .leading, spacing: 6) {
      Text(verbatim: effort.name)
        .font(Self.small)
        .foregroundStyle(Palette.ink3)
      Segmented(selection: pick, options: stops.map(\.value), small: true) { value in
        Text(verbatim: stops.first { $0.value == value }?.name ?? value)
      }
      .opacity(idleOnly(effort) ? 0.45 : 1)
      .accessibilityLabel(Text(verbatim: effort.name))
    }
    .padding(.horizontal, 12)
    .padding(.top, 8)
    .padding(.bottom, 6)
  }

  /// A model-configuration select option, such as Codex's Speed tiers (Standard / Fast / Ultrafast),
  /// matching the desktop picker's segmented setting row with active-choice hint and idle locking.
  private func selectRow(_ option: ConfigOption) -> some View {
    let choices = option.choices ?? []
    let locked = idleOnly(option)
    let current = option.activeChoice
    let pick = Binding(
      get: { option.stringValue ?? "" },
      set: { value in
        let picked = choices.first { $0.value == value }
        hint =
          locked
          ? String(localized: "Changes between turns")
          : picked?.description ?? option.description ?? picked?.name ?? option.name
        guard !locked, value != option.stringValue else { return }
        set(option.id, .string(value))
      })
    return VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(verbatim: option.name)
          .font(Self.small)
          .foregroundStyle(Palette.ink3)
          .fixedSize()
        if let description = current?.description, !description.isEmpty {
          Spacer(minLength: 4)
          Text(verbatim: description)
            .font(Typography.scaled(11.5, relativeTo: .caption2))
            .foregroundStyle(Palette.faint)
            .lineLimit(1)
            .truncationMode(.tail)
        }
      }
      Segmented(selection: pick, options: choices.map(\.value), small: true) { value in
        Text(verbatim: choices.first { $0.value == value }?.name ?? value)
      }
      .opacity(locked ? 0.45 : 1)
      .accessibilityLabel(Text(verbatim: option.name))
      .accessibilityHint(
        locked ? Text("Changes between turns") : Text(verbatim: current?.description ?? option.description ?? ""))
    }
    .padding(.horizontal, 12)
    .padding(.top, 8)
    .padding(.bottom, 6)
  }

  /// A switch of the agent's, such as Fast mode; Ultracode's name shimmers in violet while it is
  /// on. One held still during a turn is dimmed, and a tap says why.
  private func switchRow(_ option: ConfigOption) -> some View {
    let on = option.isBooleanOn
    let ultra = ComposerOptions.ultracode([option]) != nil
    let locked = idleOnly(option)
    let binding = Binding(
      get: { on },
      set: {
        hint = option.description ?? option.name
        set(option.id, .bool($0))
      })
    return Toggle(isOn: binding) {
      HStack(spacing: 10) {
        Image(icon: ultra ? .workflow : option.isFast ? .bolt : .sliders)
          .font(Typography.icon(Self.rowIcon))
          .foregroundStyle(on ? Palette.ink : Palette.iconInk)
          .frame(width: Typography.iconSpace(20))
          .accessibilityHidden(true)
        Group {
          if ultra && on {
            ShimmerText(text: Text(verbatim: option.name))
          } else {
            Text(verbatim: option.name).foregroundStyle(Palette.ink)
          }
        }
        .font(Self.label)
        .lineLimit(1)
      }
      // The switch dims itself while disabled; dimming the row as well left it a blank shape.
      .opacity(locked ? 0.42 : 1)
    }
    .toggleStyle(.soft)
    .controlSize(.small)
    .disabled(locked)
    .padding(.horizontal, 12)
    .frame(minHeight: 42)
    .contentShape(Rectangle())
    // Outside the disabled toggle, so a tap on a held switch can still say why.
    .onTapGesture {
      if locked {
        hint = String(localized: "Changes between turns")
      } else {
        // The spring the switch settles with when it is flipped itself.
        withAnimation(.spring(response: 0.3, dampingFraction: 0.68)) { binding.wrappedValue.toggle() }
      }
    }
  }

  private var switchAgentRow: some View {
    Button {
      if running {
        hint = String(localized: "Switch between turns")
      } else {
        push(.agents)
      }
    } label: {
      HStack(spacing: 10) {
        Image(icon: .relay)
          .font(Typography.icon(Self.rowIcon))
          .foregroundStyle(Palette.iconInk)
          .frame(width: Typography.iconSpace(20))
        Text("Switch agent…")
          .font(Self.label)
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Spacer(minLength: 8)
        chevron
      }
      .padding(.horizontal, 12)
      .frame(minHeight: 42)
      .opacity(running ? 0.42 : 1)
      .contentShape(Rectangle())
    }
    .buttonStyle(PickerRowStyle())
    .accessibilityHint(running ? Text("Switch between turns") : Text(verbatim: ""))
  }

  private func moreRow(_ choice: ConfigOption.Choice, option: ConfigOption) -> some View {
    let chosen = option.stringValue == choice.value
    return Button {
      set(option.id, .string(choice.value))
      close()
    } label: {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        AgentMark(ModelFacts.of(choice, agentId: agentId).mark, size: Self.mark)
          .frame(width: Typography.iconSpace(20))
          .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
        // A long name wraps: there is no hover here to show the rest.
        Text(verbatim: choice.name)
          .font(Self.name)
          .foregroundStyle(Palette.ink)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
        if chosen {
          Image(icon: .check).font(Typography.icon(Self.check + 1, .semibold)).foregroundStyle(Palette.control)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 10)
      .frame(minHeight: 42)
      .background(
        chosen ? Palette.selected : .clear, in: RoundedRectangle(cornerRadius: Self.rowRadius, style: .continuous)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(PickerRowStyle())
    .disabled(idleOnly(option))
    .accessibilityAddTraits(chosen ? .isSelected : [])
  }

  private func agentRow(_ item: AgentStatus) -> some View {
    let current = item.id == agentId
    let tag = Self.tag(item, host: host, displayMode: planLimitDisplayMode)
    return Button {
      chooseAgent(item.id)
    } label: {
      HStack(spacing: 10) {
        AgentMark(item.id, size: 20).frame(width: Typography.iconSpace(20))
        Text(host.agentName(item.id))
          .font(Self.name)
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Spacer(minLength: 8)
        if let tag {
          Text(tag.text)
            .font(Self.small)
            .foregroundStyle(tag.bad ? Palette.danger : Palette.warning)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
        }
        if current {
          Image(icon: .check).font(Typography.icon(Self.check + 1, .semibold)).foregroundStyle(Palette.control)
        }
      }
      .padding(.horizontal, 12)
      .frame(minHeight: 44)
      .background(
        current ? Palette.selected : .clear, in: RoundedRectangle(cornerRadius: Self.rowRadius, style: .continuous)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(PickerRowStyle())
    .accessibilityAddTraits(current ? .isSelected : [])
  }

  /// The roles the search leaves, while a session is being started.
  private var shownRoles: [KettuRole] {
    guard pickRole != nil else { return [] }
    return filtered(roles) { $0.title }
  }

  private func roleRow(_ role: KettuRole) -> some View {
    let current = role.ref == activeRole
    return Button {
      pickRole?(role)
      close()
    } label: {
      HStack(spacing: 10) {
        Image(icon: .user).font(Typography.icon(Self.rowIcon + 1)).foregroundStyle(Palette.ink2)
          .frame(width: Typography.iconSpace(20))
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: role.title)
            .font(Self.name)
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          if let line = suggestion(role) {
            Text(verbatim: line).font(Self.small).foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
        }
        Spacer(minLength: 8)
        Text(verbatim: roleSource(role)).font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.faint).lineLimit(1).frame(maxWidth: 90, alignment: .trailing)
        if current {
          Image(icon: .check).font(Typography.icon(Self.check + 1, .semibold)).foregroundStyle(Palette.control)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 6)
      .frame(minHeight: 48)
      .background(
        current ? Palette.selected : .clear, in: RoundedRectangle(cornerRadius: Self.rowRadius, style: .continuous)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(PickerRowStyle())
    .accessibilityAddTraits(current ? .isSelected : [])
  }

  /// "Claude Code · Opus · High": the agent, model and effort a role suggests.
  private func suggestion(_ role: KettuRole) -> String? {
    let agent = role.suggests.agent.map { id in
      host.agents.contains { $0.id == id } ? host.agentName(id) : host.harnessName(id)
    }
    let line = [agent, role.suggests.model, role.suggests.effort].compactMap(\.self).joined(separator: " · ")
    return line.isEmpty ? nil : line
  }

  private func roleSource(_ role: KettuRole) -> String {
    switch role.origin {
    case .plugin(_, _, let title): title
    case .user: String(localized: "Yours")
    }
  }

  private func backRow<Trail: View>(_ title: Text, @ViewBuilder trail: () -> Trail) -> some View {
    Button(action: back) {
      HStack(spacing: 10) {
        Image(icon: .chevronLeft)
          .font(Typography.icon(16))
          .foregroundStyle(Palette.ink3)
          .frame(width: Typography.iconSpace(20))
        title
          .font(Typography.scaled(15, .semibold, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Spacer(minLength: 8)
        trail()
          .font(Self.small)
          .foregroundStyle(Palette.faint)
          .monospacedDigit()
      }
      .padding(.horizontal, 12)
      .frame(minHeight: 42)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text("Back"))
  }

  private func groupHead(_ name: String) -> some View {
    Text(verbatim: name)
      .font(Self.heading)
      .foregroundStyle(Palette.faint)
      .lineLimit(1)
      .padding(.horizontal, 12)
      .padding(.top, 10)
      .padding(.bottom, 4)
      .accessibilityAddTraits(.isHeader)
  }

  /// The last row: one quiet line, under a hairline from edge to edge.
  private func foot(_ text: Text) -> some View {
    text
      .font(Self.small)
      .foregroundStyle(Palette.ink3)
      .lineLimit(1)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 12)
      .padding(.top, 9)
      .padding(.bottom, 4)
      .overlay(alignment: .top) { rule }
      .padding(.top, 4)
      .contentTransition(.opacity)
      .animation(.easeOut(duration: 0.2), value: hint)
      .animation(.easeOut(duration: 0.2), value: lit?.value)
  }

  /// A hairline across the whole card, over its padding.
  private var rule: some View {
    Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.horizontal, -6)
  }

  private var chevron: some View {
    Image(icon: .chevronRight).font(Typography.icon(13)).foregroundStyle(Palette.faint)
  }

  private func chooseAgent(_ picked: String) {
    if let choose {
      choose(picked, [:])
    } else if picked != agentId {
      switchTo?(picked)
    }
    close()
  }

  private func filtered<T>(_ items: [T], name: (T) -> String) -> [T] {
    let text = query.trimmingCharacters(in: .whitespaces)
    guard !text.isEmpty else { return items }
    return items.filter { name($0).localizedCaseInsensitiveContains(text) }
  }

  // MARK: Words

  /// "Claude Code 2.1.0": where the models come from.
  private var source: String {
    [host.harnessName(agentId), agent?.version].compactMap(\.self).joined(separator: " ")
  }

  /// A row's name without what qualifies it, which leads the line under it: "Opus 5.5 (1M context)"
  /// is Opus 5.5 over "1M context", and "Default (recommended)" fits as Default.
  static func split(_ choice: ConfigOption.Choice) -> (name: String, line: String?) {
    let name = choice.name
    guard let at = name.firstMatch(of: /\s+(?:·|\()/) else {
      return (name, choice.description)
    }
    var rest = name[at.range.lowerBound...].trimmingCharacters(in: .whitespaces)
    if rest.hasPrefix("·") { rest = rest.dropFirst().trimmingCharacters(in: .whitespaces) }
    if rest.hasPrefix("("), rest.hasSuffix(")") { rest = String(rest.dropFirst().dropLast()) }
    let qualifier = rest.prefix(1).uppercased() + rest.dropFirst()
    let line = [qualifier, choice.description].compactMap { $0?.isEmpty == false ? $0 : nil }
    return (String(name[..<at.range.lowerBound]), line.joined(separator: " · "))
  }

  /// The models under their headings, in the order the agent lists them; one without a group is
  /// under none.
  private static func groups(_ items: [ConfigOption.Choice]) -> [(name: String, items: [ConfigOption.Choice])] {
    var order: [String] = []
    var by: [String: [ConfigOption.Choice]] = [:]
    for item in items {
      let name = item.group ?? ""
      if by[name] == nil { order.append(name) }
      by[name, default: []].append(item)
    }
    return order.map { ($0, by[$0] ?? []) }
  }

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

/// The light shade over the page while the model menu is open.
struct ModelMenuScrim: View {
  /// The card's widest, where the screen is wide.
  static let cardWidth: CGFloat = 440

  var body: some View {
    Color(light: 0x000000, 0.1, dark: 0x000000, 0.38).allowsHitTesting(false).accessibilityHidden(true)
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

/// A model's speed, quality and cost as three meters of five segments; the lit row's fill in the
/// accent blue, one segment after another.
private struct Bars: View {
  let rating: ModelRating
  let lit: Bool
  let width: CGFloat
  let gap: CGFloat
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private static let on = Color(light: 0x000000, 0.2, dark: 0xFFFFFF, 0.26)
  private static let off = Color(light: 0x000000, 0.07, dark: 0xFFFFFF, 0.09)

  var body: some View {
    HStack(spacing: gap) {
      ForEach(Array([rating.speed, rating.quality, rating.cost].enumerated()), id: \.offset) { column, level in
        HStack(spacing: 2) {
          ForEach(0..<5, id: \.self) { step in
            RoundedRectangle(cornerRadius: 1, style: .continuous)
              .fill(step < level ? (lit ? Palette.control.opacity(0.78) : Self.on) : Self.off)
              .animation(
                reduceMotion
                  ? nil : .easeOut(duration: 0.18).delay(lit ? Double(column) * 0.07 + Double(step) * 0.045 : 0),
                value: lit)
          }
        }
        .frame(width: width, height: 4)
      }
    }
    .accessibilityHidden(true)
  }
}

/// A row's pressed ground in the model menu.
private struct PickerRowStyle: ButtonStyle {
  var radius: CGFloat = 12

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background(
        configuration.isPressed ? Palette.selected : .clear,
        in: RoundedRectangle(cornerRadius: radius, style: .continuous))
  }
}

/// A model row's press, reported so the menu can light that row and step the others back.
private struct PressReport: ButtonStyle {
  let report: (Bool) -> Void

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .onChange(of: configuration.isPressed) { _, down in report(down) }
  }
}

/// A level's search field, on the card's wash with a hairline.
private struct SearchBox: View {
  let prompt: LocalizedStringKey
  @Binding var text: String
  var focused: FocusState<Bool>.Binding

  var body: some View {
    let box = RoundedRectangle(cornerRadius: 10, style: .continuous)
    HStack(spacing: 8) {
      Image(icon: .search).font(Typography.icon(15)).foregroundStyle(Palette.faint)
      TextField(prompt, text: $text)
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .focused(focused)
        .submitLabel(.search)
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
      if !text.isEmpty {
        Button {
          text = ""
        } label: {
          Image(icon: .xCircle).font(Typography.icon(15)).foregroundStyle(Palette.faint)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Clear"))
      }
    }
    .padding(.horizontal, 10)
    .frame(height: 36)
    .background(Palette.hover, in: box)
    .overlay(box.strokeBorder(Palette.line, lineWidth: 0.5))
    .padding(.horizontal, 6)
    .padding(.bottom, 4)
  }
}

/// What a model row shows that the model alone decides: its rating, its vendor's mark and its name
/// split from its qualifier. Worked out once per model, since the regexes behind them cost a good
/// share of a frame and the menu can redraw on every batch of a running turn.
struct ModelFacts {
  let rating: ModelRating?
  let mark: String
  let name: String
  let line: String?

  private struct Key: Hashable {
    let choice: ConfigOption.Choice
    let agentId: String
  }

  private static var known: [Key: ModelFacts] = [:]

  static func of(_ choice: ConfigOption.Choice, agentId: String) -> ModelFacts {
    let key = Key(choice: choice, agentId: agentId)
    if let found = known[key] { return found }
    let words = ModelMenu.split(choice)
    let facts = ModelFacts(
      rating: ModelRating.of(row: choice), mark: ModelVendor.mark(of: choice, agentId: agentId), name: words.name,
      line: words.line)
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
