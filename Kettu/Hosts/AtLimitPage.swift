import KettuKit
import SwiftUI

// Per-agent "When the quota runs out" settings UI, shared resolution helpers, and switch-agent
// mark stack used by AgentPage, AtLimitPage, RateLimitCard, TakeoverLine, and ContextSheet.

/// Resolved next takeover target for Session info and summary displays.
struct AtLimitNextTarget: Equatable {
  let agentId: String
  let name: String
  let modelLabel: String?
  let effortLabel: String?

  var detailLine: String? {
    let parts = [modelLabel, effortLabel].compactMap { $0?.isEmpty == false ? $0 : nil }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }
}

/// Pure UI-layer helpers bridging `KettuKit.AtLimit` with `HostModel`.
@MainActor
enum AtLimitUI {
  static var isChinese: Bool {
    Locale.current.language.languageCode?.identifier == "zh"
  }

  /// Adds a trailing space after ASCII letters/digits in Chinese sentences (matching desktop copy).
  static func spaceAfterLatin(_ text: String) -> String {
    guard isChinese, let last = text.unicodeScalars.last else { return text }
    let asciiAlnum =
      (last.value >= 48 && last.value <= 57)
      || (last.value >= 65 && last.value <= 90)
      || (last.value >= 97 && last.value <= 122)
    return asciiAlnum ? "\(text) " : text
  }

  /// Adds a leading space before an ASCII digit in Chinese sentences so "的额度 21:02 刷新" keeps
  /// its space while "的额度周四 21:00 刷新" and "的额度晚上 9:02 刷新" do not gap before a word.
  static func spaceBeforeDigit(_ text: String) -> String {
    guard isChinese, let first = text.unicodeScalars.first else { return text }
    let asciiDigit = first.value >= 48 && first.value <= 57
    return asciiDigit ? " \(text)" : text
  }

  /// Resolves the effective rule for `agentId` on `host`, falling back to legacy toggles when absent.
  static func resolvedRule(host: HostModel, agentId: String) -> ResolvedAtLimitRule {
    let settings = host.admin.settings
    let order = host.orderedAgents.filter { !$0.isOff }.map(\.id)
    return AtLimit.resolve(
      agentId: agentId,
      atLimit: settings?.atLimit,
      continueAfterLimit: settings?.general.continueAfterLimit,
      autoSwitchAccountOnLimit: settings?.general.autoSwitchAccountOnLimit,
      agentOrder: order)
  }

  /// Official model choices for `agentId`, excluding Kettu-managed model provider choices.
  static func officialModelChoices(host: HostModel, agentId: String) -> [ConfigOption.Choice] {
    let opt = host.agentOptions.first { $0.agentId == agentId }?.config.first {
      $0.category == .model && $0.type == "select"
    }
    return (opt?.choices ?? []).filter { AgentProviderRouting.decodeProviderModelChoice($0.value) == nil }
  }

  /// Default official model value for `agentId`, if cached options are available.
  static func defaultOfficialModel(host: HostModel, agentId: String) -> String? {
    let opt = host.agentOptions.first { $0.agentId == agentId }?.config.first {
      $0.category == .model && $0.type == "select"
    }
    let choices = officialModelChoices(host: host, agentId: agentId)
    if let current = opt?.stringValue, choices.contains(where: { $0.value == current }) {
      return current
    }
    return choices.first?.value
  }

  /// Display name for an explicit model value on `agentId`.
  static func modelLabel(host: HostModel, agentId: String, model: String) -> String {
    if let choice = officialModelChoices(host: host, agentId: agentId).first(where: { $0.value == model }) {
      return choice.name
    }
    return host.modelTitle(model, agentId: agentId).name
  }

  /// Non-default effort stops for `agentId` and optional `model`.
  static func effortStops(host: HostModel, agentId: String, model: String?) -> [EffortStop] {
    guard let options = host.agentOptions.first(where: { $0.agentId == agentId }) else { return [] }
    let resolvedModel = model ?? defaultOfficialModel(host: host, agentId: agentId)
    guard let opt = options.effortOption(for: resolvedModel) else { return [] }
    return opt.effortStops.filter { !$0.isDefault }
  }

  /// Display name for a reasoning effort value on `agentId`.
  static func effortName(host: HostModel, agentId: String, model: String?, effort: String) -> String {
    let stops = effortStops(host: host, agentId: agentId, model: model)
    if let match = stops.first(where: { $0.value == effort }) { return match.name }
    switch effort.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "minimal": return "Minimal"
    case "low": return "Low"
    case "medium": return "Medium"
    case "high": return "High"
    case "xhigh": return "Xhigh"
    case "max": return "Max"
    default: return effort
    }
  }

  /// Status badge for a fallback candidate: remaining quota percentage, or amber warning when it
  /// cannot take over now.
  static func candidateStatus(
    host: HostModel,
    agentId: String,
    model: String?,
    now: Double
  ) -> (text: String, warn: Bool)? {
    guard let agent = host.agents.first(where: { $0.id == agentId }), agent.registered != false else {
      return (String(localized: "Removed"), true)
    }
    if agent.isOff {
      return (String(localized: "Turned off"), true)
    }
    if (agent.signIn == "required" && host.requiresOfficialSignIn(agent)) || agent.credentialExpired == true {
      return (String(localized: LocalizedStringResource("atLimit.status.signedOut", defaultValue: "Signed out")), true)
    }
    let limits = host.planLimits(of: agent)
    let opt = host.agentOptions.first { $0.agentId == agentId }?.config.first {
      $0.category == .model && $0.type == "select"
    }
    let effectiveModel = model ?? opt?.stringValue
    let modelForLimits = ConfigOption.modelOption(opt, value: effectiveModel) ?? opt
    let quota = AtLimit.exhaustedResetAt(limits: limits, modelOption: modelForLimits, now: now)
    if quota.exhausted {
      if let resetsAt = quota.resetsAt, resetsAt > now {
        let reset = UsageFormat.reset(resetsAt)
        return (
          String(localized: LocalizedStringResource("atLimit.status.resets", defaultValue: "Resets \(reset)")), true
        )
      }
      return (String(localized: "Used up"), true)
    }
    if let left = AtLimit.remainingPercent(limits: limits, modelOption: modelForLimits, now: now) {
      return (String(localized: LocalizedStringResource("atLimit.status.left", defaultValue: "\(left)% left")), false)
    }
    return nil
  }

  /// Whether `agent` can take over a session right now (signed in, enabled, startable, quota not exhausted).
  static func canTakeOverNow(
    host: HostModel,
    agent: AgentStatus,
    model: String? = nil,
    now: Double
  ) -> Bool {
    guard agent.canStart, !agent.isOff, agent.hidden != true, agent.registered != false, agent.uninstalled != true
    else { return false }
    if (agent.signIn == "required" && host.requiresOfficialSignIn(agent)) || agent.credentialExpired == true {
      return false
    }
    let limits = host.planLimits(of: agent)
    let opt = host.agentOptions.first { $0.agentId == agent.id }?.config.first {
      $0.category == .model && $0.type == "select"
    }
    let modelForLimits = model.flatMap { ConfigOption.modelOption(opt, value: $0) } ?? opt
    return !AtLimit.exhaustedResetAt(limits: limits, modelOption: modelForLimits, now: now).exhausted
  }

  /// Agents that can take over now for the mark stack on "Switch agent" / "Pick another":
  /// one mark per harness, at most three in all, never a skipped exhausted step whose `resetsAt`
  /// is still in the future or an agent the card is waiting for, and accounts of the session's own
  /// harness last.
  static func switchableMarks(
    host: HostModel,
    currentAgentId: String,
    skipped: [AtLimitSkippedStep] = [],
    waitingFor: String? = nil,
    now: Double
  ) -> [String] {
    let excluded = AtLimit.excludedSwitchAgents(skipped: skipped, waitingFor: waitingFor, now: now)
    let readyIds = host.orderedAgents
      .filter {
        $0.id != currentAgentId
          && !excluded.contains($0.id)
          && canTakeOverNow(host: host, agent: $0, now: now)
      }
      .map(\.id)
    return AtLimit.pickSwitchMarks(
      readyAgentIds: readyIds,
      currentAgentId: currentAgentId,
      excludedAgentIds: excluded)
  }

  /// Computes the next ready takeover target for Session info, walking `[home, ...rule.to]` in order.
  static func nextTakeover(
    host: HostModel,
    home: SessionHome,
    currentAgentId: String,
    now: Double
  ) -> (rule: ResolvedAtLimitRule, target: AtLimitNextTarget?) {
    let rule = resolvedRule(host: host, agentId: home.agentId)
    guard rule.mode == .swap else { return (rule, nil) }

    var chain: [(agent: String, isHome: Bool, model: String?, effort: String?)] = [
      (home.agentId, true, home.model, home.effort)
    ]
    var seen: Set<String> = [home.agentId]
    for step in rule.to where seen.insert(step.agent).inserted {
      chain.append((step.agent, false, step.model, step.effort))
    }

    for step in chain {
      guard step.agent != currentAgentId,
        let candidate = host.agents.first(where: { $0.id == step.agent })
      else { continue }
      let sameHarness = AtLimit.harness(of: step.agent) == AtLimit.harness(of: home.agentId)
      let wantedModel: String? =
        if step.isHome {
          home.model ?? defaultOfficialModel(host: host, agentId: step.agent)
        } else if let explicit = step.model {
          explicit
        } else if sameHarness {
          home.model
        } else {
          nil
        }
      if !step.isHome && !sameHarness && wantedModel == nil { continue }
      guard canTakeOverNow(host: host, agent: candidate, model: wantedModel, now: now) else { continue }

      let modelLabel = wantedModel.map { Self.modelLabel(host: host, agentId: step.agent, model: $0) }
      let wantedEffort = step.isHome ? home.effort : (step.effort ?? home.effort)
      let resolvedEffort: String? = {
        guard let wantedEffort else { return nil }
        if let effortOpt = host.agentOptions.first(where: { $0.agentId == step.agent })?
          .effortOption(for: wantedModel)
        {
          if let carried = AtLimit.carriedEffort(target: effortOpt, wanted: wantedEffort) {
            return effortOpt.effortDisplayName(for: carried)
          }
          return nil
        }
        return step.effort.map { effortName(host: host, agentId: step.agent, model: wantedModel, effort: $0) }
      }()
      return (
        rule,
        AtLimitNextTarget(
          agentId: candidate.id,
          name: candidate.name,
          modelLabel: modelLabel,
          effortLabel: resolvedEffort)
      )
    }
    return (rule, nil)
  }

  /// Subtitle under the title bar of `AtLimitPage`: mark + harness name · account.
  static func subtitleText(for agent: AgentStatus) -> String {
    let harness = agent.harnessName ?? agent.name
    if let email = agent.account?.email, !email.isEmpty {
      return "\(harness) · \(email)"
    }
    if agent.providers != nil || agent.apiKey?.set == true {
      return "\(harness) · \(String(localized: "API key"))"
    }
    if let plan = agent.account?.plan ?? agent.account?.label, !plan.isEmpty {
      return "\(harness) · \(plan)"
    }
    return harness
  }
}

/// Up to three ready agent marks on "Switch agent" / "Pick another", falling back to swap arrows
/// when no other agent can take over right now.
struct SwitchAgentMarks: View {
  let agentIds: [String]
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    if agentIds.isEmpty {
      Image(icon: .swap)
        .font(Typography.icon(15))
        .accessibilityHidden(true)
    } else {
      HStack(spacing: -2) {
        ForEach(Array(agentIds.prefix(3)), id: \.self) { id in
          AgentMark(id, size: 15)
            .frame(width: 21, height: 21)
            .background(
              colorScheme == .dark ? Color.clear : Palette.card,
              in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
      }
      .padding(.leading, -3)
      .accessibilityHidden(true)
    }
  }
}

/// Row inside an agent's account section showing its effective quota-exhausted rule and pushing
/// `AtLimitPage`.
struct AtLimitSummaryRow: View {
  let host: HostModel
  let agent: AgentStatus

  var body: some View {
    let rule = AtLimitUI.resolvedRule(host: host, agentId: agent.id)
    SetPush {
      AtLimitPage(host: host, agentId: agent.id)
    } label: {
      SetRow(Text("When it runs out"), lead: .none) {
        summaryValue(rule)
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text("When it runs out"))
      .accessibilityValue(Text(verbatim: spokenSummary(rule)))
    }
  }

  @ViewBuilder
  private func summaryValue(_ rule: ResolvedAtLimitRule) -> some View {
    switch rule.mode {
    case .wait:
      SetValue(text: Text("Continue after reset"))
    case .stop:
      SetValue(text: Text(LocalizedStringResource("atLimit.mode.stop", defaultValue: "Stop")))
    case .swap:
      HStack(spacing: 3) {
        SetValue(text: Text(LocalizedStringResource("atLimit.stepTo", defaultValue: "To")))
        HStack(spacing: 5) {
          ForEach(Array(rule.to.prefix(4).enumerated()), id: \.offset) { _, step in
            AgentMark(step.agent, size: 17)
              .frame(width: 26, height: 26)
              .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
          }
        }
        .accessibilityHidden(true)
      }
    case .other(let raw):
      SetValue(text: Text(verbatim: raw))
    }
  }

  private func spokenSummary(_ rule: ResolvedAtLimitRule) -> String {
    switch rule.mode {
    case .wait:
      return String(localized: "Continue after reset")
    case .stop:
      return String(localized: LocalizedStringResource("atLimit.mode.stop", defaultValue: "Stop"))
    case .swap:
      let names = rule.to.map { host.agentName($0.agent) }.formatted(.list(type: .and))
      return names.isEmpty
        ? String(localized: LocalizedStringResource("atLimit.mode.swap", defaultValue: "Switch agent"))
        : String(localized: "Switch to \(names)")
    case .other(let raw):
      return raw
    }
  }
}

/// Per-agent page for choosing what happens when the quota runs out: wait for reset, switch in
/// order to other agents, or stop.
struct AtLimitPage: View {
  let host: HostModel
  let agentId: String

  @State private var optimistic: AtLimitRule?
  @State private var saving = false
  @State private var saveCount = 0
  @State private var failure: String?
  @State private var editingAgentId: String?
  @State private var draggingId: String?

  private var admin: HostAdminModel { host.admin }
  private var agent: AgentStatus? { host.agents.first { $0.id == agentId } }
  private var harness: String { AtLimit.harness(of: agentId) }
  private var sameHarnessCount: Int {
    host.orderedAgents.count { AtLimit.harness(of: $0.id) == harness }
  }

  private var storedOwn: AtLimitRule? { admin.settings?.atLimit?[agentId] }

  private var effective: ResolvedAtLimitRule {
    if let optimistic {
      return ResolvedAtLimitRule(
        mode: optimistic.mode,
        to: optimistic.to,
        waitWhenAllExhausted: optimistic.mode != .stop,
        legacy: false)
    }
    return AtLimitUI.resolvedRule(host: host, agentId: agentId)
  }

  private var currentSteps: [AtLimitStep] {
    if let optimistic { return optimistic.to }
    if let storedOwn { return storedOwn.to }
    return effective.to
  }

  /// Other agents on this computer available to add to the fallback list.
  private var addableCandidates: [AgentStatus] {
    let used = Set([agentId] + currentSteps.map(\.agent))
    return host.orderedAgents.filter { !used.contains($0.id) && !$0.isOff }
  }

  var body: some View {
    let rule = effective
    let online = host.state.isConnected
    Form {
      Section {
        modeRow(
          mode: .wait,
          title: Text("Continue after reset"),
          note: Text("Wait for the quota to reset, then go on."),
          selected: rule.mode == .wait)
        modeRow(
          mode: .swap,
          title: Text(LocalizedStringResource("atLimit.mode.swap", defaultValue: "Switch agent")),
          note: Text("Hand over to another agent, in your order."),
          selected: rule.mode == .swap)
        modeRow(
          mode: .stop,
          title: Text(LocalizedStringResource("atLimit.mode.stop", defaultValue: "Stop")),
          note: Text("Stop the session and wait for you."),
          selected: rule.mode == .stop)
      } footer: {
        if rule.mode != .swap, sameHarnessCount > 1 {
          FormFootnoteMark {
            Text("Applies to this account only. Set other accounts and agents on their own pages.")
          }
        }
      }
      .disabled(!online)

      if rule.mode == .swap {
        swapSection(steps: rule.to, online: online)
      }
    }
    .formPage(Text("When the quota runs out")) {
      HStack(spacing: 5) {
        AgentMark(agentId, size: 13).accessibilityHidden(true)
        Text(verbatim: agent.map(AtLimitUI.subtitleText) ?? host.agentName(agentId)).lineLimit(1)
      }
      .font(Typography.scaled(12.5, relativeTo: .caption))
      .foregroundStyle(Palette.ink3)
    }
    .failureAlert($failure)
    .drawer(
      isPresented: Binding(
        get: { editingAgentId != nil && rule.to.contains(where: { $0.agent == editingAgentId }) },
        set: { if !$0 { editingAgentId = nil } })
    ) {
      if let targetId = editingAgentId, let step = rule.to.first(where: { $0.agent == targetId }) {
        AtLimitStepDrawer(
          host: host,
          sourceAgentId: agentId,
          step: step,
          online: online,
          onUpdate: { updated in updateStep(agent: targetId, to: updated) },
          onRemove: {
            editingAgentId = nil
            removeStep(agent: targetId)
          })
      }
    }
    .onChange(of: admin.settings?.atLimit?[agentId]) { _, _ in
      if !saving { optimistic = nil }
    }
    #if DEBUG
      .task {
        if let raw = UserDefaults.standard.string(forKey: "KettuAtLimitOpenStep").flatMap(Int.init),
          effective.to.indices.contains(raw)
        {
          try? await Task.sleep(for: .milliseconds(350))
          editingAgentId = effective.to[raw].agent
        }
      }
    #endif
  }

  private func modeRow(mode: AtLimitMode, title: Text, note: Text, selected: Bool) -> some View {
    Button {
      chooseMode(mode)
    } label: {
      SetRow(title, note: note, lead: .none) {
        SetRadio(on: selected)
      }
    }
    .sensoryFeedback(.selection, trigger: selected)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  @ViewBuilder
  private func swapSection(steps: [AtLimitStep], online: Bool) -> some View {
    let remaining = addableCandidates
    Section {
      ForEach(Array(steps.enumerated()), id: \.element.agent) { index, step in
        stepRow(step: step, index: index, total: steps.count, online: online)
      }
    } header: {
      SetHead(title: Text("Switch to")) {
        if !remaining.isEmpty, steps.count < AtLimit.maxSteps {
          PopButton {
            addMenuItems(remaining: remaining)
          } label: {
            Text("Add")
              .font(Typography.scaled(14.5, .medium, relativeTo: .subheadline))
              .foregroundStyle(online ? Palette.control : Palette.faint)
              .padding(.vertical, 4)
              .padding(.leading, 8)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .disabled(!online)
        }
      }
    } footer: {
      FormFootnoteMark {
        Text("The first one that is ready takes over. If all are used up, whichever resets first continues.")
        if steps.count > 1 {
          Text("Hold and drag to change the order.")
        }
      }
    }
    .disabled(!online)
  }

  private func stepRow(step: AtLimitStep, index: Int, total: Int, online: Bool) -> some View {
    let name = host.agentName(step.agent)
    let modelText =
      step.model.map { AtLimitUI.modelLabel(host: host, agentId: step.agent, model: $0) }
      ?? String(localized: "Same model")
    let effortText =
      step.effort.map { AtLimitUI.effortName(host: host, agentId: step.agent, model: step.model, effort: $0) }
      ?? String(localized: "Same effort")
    let note = "\(modelText) · \(effortText)"

    return SetAction(action: { editingAgentId = step.agent }) {
      SetRow(
        Text(verbatim: name),
        note: Text(verbatim: note),
        lead: .view(AgentMark(step.agent, size: 22))
      ) {
        TimelineView(.everyMinute) { context in
          let now = context.date.timeIntervalSince1970 * 1000
          if let status = AtLimitUI.candidateStatus(host: host, agentId: step.agent, model: step.model, now: now) {
            Text(verbatim: status.text)
              .font(Typography.scaled(15, relativeTo: .subheadline))
              .foregroundStyle(status.warn ? Palette.warning : Palette.ink2)
              .monospacedDigit()
              .lineLimit(1)
          }
        }
      }
    }
    .opacity(draggingId == step.agent ? 0.55 : 1)
    .background {
      ListDragReorder(
        scope: "atLimit.\(host.id).\(agentId)",
        id: step.agent,
        enabled: total > 1 && online,
        onDragging: { active in
          withAnimation(.snappy(duration: 0.2)) {
            if active {
              draggingId = step.agent
            } else if draggingId == step.agent {
              draggingId = nil
            }
          }
        }
      ) { source in
        moveStep(fromAgent: source, toAgent: step.agent)
      }
    }
    .contextMenu {
      if index > 0 {
        Button("Move up", image: .arrowUp) { moveStep(agent: step.agent, offset: -1) }
      }
      if index < total - 1 {
        Button("Move down", image: .arrowDown) { moveStep(agent: step.agent, offset: 1) }
      }
      Button("Remove from order", image: .trash, role: .destructive) { removeStep(agent: step.agent) }
    }
    .accessibilityElement(children: .combine)
  }

  private func addMenuItems(remaining: [AgentStatus]) -> [PopItem] {
    let now = Date.now.timeIntervalSince1970 * 1000
    return remaining.map { candidate in
      let status = AtLimitUI.candidateStatus(host: host, agentId: candidate.id, model: nil, now: now)
      return PopItem.row(
        candidate.name,
        art: AgentMark(candidate.id, size: 19),
        value: status?.text,
        warm: status?.warn == true
      ) {
        addStep(candidate)
      }
    }
  }

  // MARK: Mutations

  private var currentExtras: JSONObject {
    optimistic?.extras ?? storedOwn?.extras ?? [:]
  }

  private func chooseMode(_ mode: AtLimitMode) {
    var steps = currentSteps
    if mode == .swap, steps.isEmpty {
      let candidates = host.orderedAgents.filter { !$0.isOff }.map { agent in
        (id: agent.id, defaultModel: AtLimitUI.defaultOfficialModel(host: host, agentId: agent.id))
      }
      steps = AtLimit.defaultSteps(agentId: agentId, candidates: candidates)
    }
    save(AtLimitRule(mode: mode, to: steps, extras: currentExtras))
  }

  private func addStep(_ candidate: AgentStatus) {
    var steps = currentSteps
    guard !steps.contains(where: { $0.agent == candidate.id }), steps.count < AtLimit.maxSteps else { return }
    let sameHarness = AtLimit.harness(of: candidate.id) == harness
    let model = sameHarness ? nil : AtLimitUI.defaultOfficialModel(host: host, agentId: candidate.id)
    steps.append(AtLimitStep(agent: candidate.id, model: model))
    save(AtLimitRule(mode: .swap, to: steps, extras: currentExtras))
  }

  private func updateStep(agent targetId: String, to step: AtLimitStep) {
    var steps = currentSteps
    guard let index = steps.firstIndex(where: { $0.agent == targetId }) else { return }
    steps[index] = step
    save(AtLimitRule(mode: effective.mode, to: steps, extras: currentExtras))
  }

  private func removeStep(agent targetId: String) {
    var steps = currentSteps
    guard let index = steps.firstIndex(where: { $0.agent == targetId }) else { return }
    steps.remove(at: index)
    let nextMode: AtLimitMode = steps.isEmpty ? .wait : effective.mode
    save(AtLimitRule(mode: nextMode, to: steps, extras: currentExtras))
  }

  private func moveStep(agent targetId: String, offset: Int) {
    let steps = currentSteps
    guard let from = steps.firstIndex(where: { $0.agent == targetId }) else { return }
    moveStep(from: from, to: from + offset)
  }

  private func moveStep(fromAgent: String, toAgent: String) {
    let steps = currentSteps
    guard fromAgent != toAgent,
      let from = steps.firstIndex(where: { $0.agent == fromAgent }),
      let to = steps.firstIndex(where: { $0.agent == toAgent })
    else { return }
    moveStep(from: from, to: to)
  }

  private func moveStep(from: Int, to: Int) {
    var steps = currentSteps
    guard from != to, steps.indices.contains(from), steps.indices.contains(to) else { return }
    let item = steps.remove(at: from)
    steps.insert(item, at: to)
    save(AtLimitRule(mode: .swap, to: steps, extras: currentExtras))
  }

  private func save(_ rule: AtLimitRule) {
    saveCount += 1
    let current = saveCount
    withAnimation(.snappy) { optimistic = rule }
    saving = true
    Task {
      do {
        try await admin.update(HostSettingsPatch().atLimit(agentId, rule))
        if saveCount == current {
          optimistic = nil
          saving = false
        }
      } catch {
        if saveCount == current {
          withAnimation(.snappy) { optimistic = nil }
          saving = false
        }
        failure = error.localizedDescription
      }
    }
  }
}

/// Bottom drawer for editing one fallback step's model, reasoning effort, or removing it from
/// the fallback order.
private struct AtLimitStepDrawer: View {
  let host: HostModel
  let sourceAgentId: String
  let step: AtLimitStep
  let online: Bool
  let onUpdate: (AtLimitStep) -> Void
  let onRemove: () -> Void

  @State private var draft: AtLimitStep

  init(
    host: HostModel,
    sourceAgentId: String,
    step: AtLimitStep,
    online: Bool,
    onUpdate: @escaping (AtLimitStep) -> Void,
    onRemove: @escaping () -> Void
  ) {
    self.host = host
    self.sourceAgentId = sourceAgentId
    self.step = step
    self.online = online
    self.onUpdate = onUpdate
    self.onRemove = onRemove
    _draft = State(initialValue: step)
  }

  private var sameHarness: Bool {
    AtLimit.harness(of: step.agent) == AtLimit.harness(of: sourceAgentId)
  }

  private var modelChoices: [ConfigOption.Choice] {
    AtLimitUI.officialModelChoices(host: host, agentId: step.agent)
  }

  private var effortStops: [EffortStop] {
    AtLimitUI.effortStops(host: host, agentId: step.agent, model: draft.model)
  }

  private var showsEffort: Bool {
    !effortStops.isEmpty || draft.effort != nil
  }

  var body: some View {
    VStack(spacing: 0) {
      Text(verbatim: host.agentName(step.agent))
        .font(Typography.scaled(17, .semibold, relativeTo: .headline))
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 16)

      VStack(alignment: .leading, spacing: 0) {
        VStack(spacing: 0) {
          drawerRow {
            SetMenu(Text("Model"), value: Text(verbatim: modelValueText)) {
              modelItems()
            }
          }
          if showsEffort {
            Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 14)
            drawerRow {
              SetMenu(Text("Reasoning effort"), value: Text(verbatim: effortValueText)) {
                effortItems()
              }
            }
          }
        }
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(Palette.line, lineWidth: 0.5))

        if showsEffort {
          Text("Unchanged: keeps the session’s effort, stepping down if unavailable.")
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14)
            .padding(.top, 8)
        }

        VStack(spacing: 0) {
          drawerRow {
            SetDanger(title: Text("Remove from order"), action: onRemove)
          }
        }
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(Palette.line, lineWidth: 0.5)
        )
        .padding(.top, 14)
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 22)
      .disabled(!online)
    }
    .drawerHeight(.fit, fill: Palette.desk)
    .onChange(of: step) { _, next in draft = next }
  }

  private func drawerRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    content()
      .font(FormDensity.regular.font)
      .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
      .padding(.horizontal, 14)
      .padding(.vertical, 6)
  }

  private var modelValueText: String {
    if let model = draft.model {
      return AtLimitUI.modelLabel(host: host, agentId: step.agent, model: model)
    }
    return String(localized: "Unchanged")
  }

  private var effortValueText: String {
    if let effort = draft.effort {
      return AtLimitUI.effortName(host: host, agentId: step.agent, model: draft.model, effort: effort)
    }
    return String(localized: "Unchanged")
  }

  private func modelItems() -> [PopItem] {
    var items: [PopItem] = []
    if sameHarness {
      items.append(
        PopItem.row(String(localized: "Unchanged"), on: draft.model == nil) {
          apply(model: nil, effort: draft.effort)
        })
    }
    for choice in modelChoices {
      items.append(
        PopItem.row(choice.name, on: draft.model == choice.value) {
          // Clear effort if the newly selected model doesn't offer the chosen effort.
          let nextStops = AtLimitUI.effortStops(host: host, agentId: step.agent, model: choice.value)
          let keptEffort =
            draft.effort.flatMap { value in nextStops.contains { $0.value == value } ? value : nil }
          apply(model: choice.value, effort: keptEffort)
        })
    }
    return items
  }

  private func effortItems() -> [PopItem] {
    var items: [PopItem] = [
      PopItem.row(String(localized: "Unchanged"), on: draft.effort == nil) {
        apply(model: draft.model, effort: nil)
      }
    ]
    for stop in effortStops {
      items.append(
        PopItem.row(stop.name, on: draft.effort == stop.value) {
          apply(model: draft.model, effort: stop.value)
        })
    }
    return items
  }

  private func apply(model: String?, effort: String?) {
    var next = draft
    next.model = model
    next.effort = effort
    draft = next
    onUpdate(next)
  }
}
