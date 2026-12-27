import KettuKit
import SwiftUI

/// Who does a step, as a bottom sheet: Auto first unless the caller leaves it out, then the
/// models of each Claude Code and Codex agent on the host under the agent's name and the window
/// that holds it back, and the effort, dimmed until a model is chosen. A model that did a step
/// this one reviews, or whose window is used up, is grayed with why. A choice applies at once and
/// the sheet stays open for the effort; the caller's footer goes last.
struct StepPickSheet<Footer: View>: View {
  /// A model that did a step the picked one reviews, which it may not be.
  struct Taken: Hashable {
    let agentId: String
    let model: String?
    /// The step it did, by name.
    let step: String
  }

  let host: HostModel
  /// The step's name.
  let step: String
  /// Who does it now; nil for Auto.
  let current: StepPick?
  var allowsAuto = true
  /// Under Auto: who picks, and when.
  var autoNote: String?
  /// The steps it reviews, by name, for the note on top.
  var reviews: [String] = []
  var taken: [Taken] = []
  var subtitle: Text = Text("For this task only")
  /// The sheet's own title, with "Who does …" under it; else "Who does …" over `subtitle`.
  var title: Text?
  /// Called with each choice, nil for Auto.
  let onPick: (StepPick?) -> Void
  @ViewBuilder var footer: () -> Footer

  @State private var choice: Choice?
  @State private var effort: String?
  @State private var settings: WorkflowSettings?
  @AppStorage(PlanLimitDisplayMode.storageKey) private var planLimitDisplayMode = PlanLimitDisplayMode.used

  private enum Choice: Hashable {
    case auto
    case model(agentId: String, model: String?)
  }

  var body: some View {
    VStack(spacing: 0) {
      DrawerBar(title: title ?? Text("Who does \(step)"))
      (title == nil ? subtitle : Text("Who does \(step)"))
        .font(Typography.scaled(13.5, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
        .lineLimit(1)
        .padding(.horizontal, 24)
        .padding(.top, -6)
        .padding(.bottom, 6)
      VStack(alignment: .leading, spacing: 0) {
        if !reviews.isEmpty {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(icon: .eye).font(Typography.icon(14.5))
            Text(
              "\(step) reviews \(reviews.formatted(.list(type: .and))), so it can't be an agent and model that did either of them."
            )
          }
          .font(.system(size: 13))
          .foregroundStyle(Palette.ink3)
          .padding(.horizontal, 4)
          .padding(.bottom, 8)
        }
        if allowsAuto {
          option(.auto, title: Text("Auto"), note: autoNote, reason: nil) {
            Image(icon: .sparkles).font(Typography.icon(14)).foregroundStyle(Palette.violet)
              .frame(width: 24, height: 24)
              .background(Palette.violetTint, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
          }
        }
        ForEach(agents, id: \.id) { agent in group(agent) }
        if agents.isEmpty {
          Text("No Claude Code or Codex agent on \(host.displayName) can do steps.")
            .font(.system(size: 13))
            .foregroundStyle(Palette.ink3)
            .padding(.horizontal, 4)
            .padding(.top, 14)
        }
        efforts
        footer()
        Text("Only Claude Code and Codex agents can do steps.")
          .font(.system(size: 13))
          .foregroundStyle(Palette.ink3)
          .padding(.horizontal, 4)
          .padding(.top, 10)
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 16)
    }
    .drawerHeight(.fit)
    .onAppear(perform: start)
    .task { settings = try? await host.client.workflowSettings() }
  }

  /// The agents that can do steps: those the host's Workflow settings list, else its Claude Code
  /// and Codex agents that are on.
  private var agents: [AgentStatus] {
    if let settings {
      return settings.agents.compactMap { entry in host.agents.first { $0.id == entry.agentId } }
    }
    return host.agents.menuAgents.filter { StepAgents.canDoSteps($0.id) }
  }

  private func options(_ agentId: String) -> AgentOptions? {
    host.agentOptions.first { $0.agentId == agentId }
  }

  private func start() {
    guard choice == nil else { return }
    if let current {
      choice = .model(agentId: current.agentId, model: current.model)
      effort = current.effort
    } else if allowsAuto {
      choice = .auto
    }
  }

  private func apply() {
    switch choice {
    case .auto: onPick(nil)
    case .model(let agentId, let model): onPick(StepPick(agentId: agentId, model: model, effort: effort))
    case nil: return
    }
  }

  // MARK: Groups

  @ViewBuilder private func group(_ agent: AgentStatus) -> some View {
    HStack(spacing: 7) {
      AgentMark(agent.id, size: 15)
      Text(host.agentName(agent.id)).lineLimit(1)
      Spacer(minLength: 4)
      planNote(agent)
    }
    .font(.system(size: 13.5, weight: .medium))
    .foregroundStyle(Palette.ink2)
    .padding(.horizontal, 4)
    .padding(.top, 12)
    .padding(.bottom, 4)
    .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
    .padding(.top, 6)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isHeader)
    let listed = host.listedModels(of: agent.id)
    let own = listed.own
    if own.models.isEmpty {
      modelRow(agent, value: nil, name: host.agentName(agent.id))
    } else {
      ForEach(own.models) { model in
        let origin = listed.origins[model.id].flatMap { own.several || !$0.upstream.isEmpty ? $0.words : nil }
        modelRow(agent, value: model.id, name: model.fullName, origin: origin)
      }
    }
  }

  /// 展示限制该智能体默认模型的最紧窗口：已用完显示恢复时间，90% 及以上按全局设置显示已用或剩余百分比。
  @ViewBuilder private func planNote(_ agent: AgentStatus) -> some View {
    if let window = heldWindow(agent) {
      if window.reached {
        Pill(
          Text("\(window.limit.barName) full until \(window.limit.resetsAt.map(UsageFormat.reset) ?? "")"), tone: .bad)
      } else {
        switch planLimitDisplayMode {
        case .used:
          Pill(Text(verbatim: "\(window.limit.barName) \(window.formattedPercent(in: .used))"), tone: .fox)
        case .left:
          Pill(Text("\(window.limit.barName) \(window.shownPercent(in: .left))% left"), tone: .fox)
        }
      }
    }
  }

  private func heldWindow(_ agent: AgentStatus) -> CardWindow? {
    let now = Date.now.timeIntervalSince1970 * 1000
    let resets = { (window: CardWindow) in window.limit.resetsAt ?? .infinity }
    // Extra usage is no plan window: it says nothing of whether a step can start.
    let windows = host.planLimits(of: agent).holding(options(agent.id)?.modelOption)
      .filter { $0.window != "overage" }
      .cardWindows(now: now)
      .filter { resets($0) > now }
    if let reached = windows.filter(\.reached).max(by: { resets($0) < resets($1) }) { return reached }
    return windows.filter { $0.percent >= 90 }.max { a, b in
      a.percent != b.percent ? a.percent < b.percent : resets(a) < resets(b)
    }
  }

  private func modelRow(_ agent: AgentStatus, value: String?, name: String, origin: String? = nil) -> some View {
    let reason = reason(agent, value)
    let line = [origin, reason].compactMap(\.self).joined(separator: " \u{00B7} ")
    return option(
      .model(agentId: agent.id, model: value), title: Text(verbatim: name), note: origin,
      reason: reason == nil ? nil : line
    ) { EmptyView() }
  }

  /// Why a model may not be picked: it did a step this one reviews, or its window is used up.
  private func reason(_ agent: AgentStatus, _ model: String?) -> String? {
    if taken.contains(where: {
      $0.agentId == agent.id && ($0.model == nil || model == nil || $0.model == model)
    }) {
      return String(localized: "It doesn't review its own work")
    }
    let baseOption = options(agent.id)?.modelOption
    let option = model.flatMap { ConfigOption.modelOption(baseOption, value: $0) } ?? baseOption
    let now = Date.now.timeIntervalSince1970 * 1000
    guard let window = host.planLimits(of: agent).holding(option).tightest(now: now), window.reached else { return nil }
    let until = window.limit.resetsAt.map(UsageFormat.reset) ?? ""
    return String(localized: "Its \(window.limit.title.name) window is full until \(until)")
  }

  /// An option as a row: its radio circle, a mark where it has one, its name and a line under it;
  /// grayed with why when it may not be picked.
  private func option<Lead: View>(
    _ value: Choice, title: Text, note: String?, reason: String?, @ViewBuilder lead: () -> Lead
  ) -> some View {
    let on = choice == value
    return Button {
      choose(value)
    } label: {
      HStack(spacing: 11) {
        ChoiceMark(on: on).scaleEffect(22 / 18)
        lead()
        VStack(alignment: .leading, spacing: 1) {
          title.foregroundStyle(Palette.ink).lineLimit(1)
          if let line = reason ?? note {
            Text(line).font(.system(size: 12.5)).foregroundStyle(Palette.ink3).lineLimit(2)
          }
        }
        Spacer(minLength: 0)
      }
      .font(.system(size: 16))
      .padding(.horizontal, 4)
      .padding(.vertical, 5)
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(reason != nil)
    .opacity(reason != nil ? 0.45 : 1)
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  private func choose(_ value: Choice) {
    guard value != choice else { return }
    choice = value
    defer { apply() }
    guard case .model(let agentId, let model) = value else {
      effort = nil
      return
    }
    // A new model starts at the effort the agent gives it unless the one chosen is offered too.
    let level = options(agentId)?.effortOption(for: model)
    if let effort, level?.choices?.contains(where: { $0.value == effort }) == true { return }
    if case .string(let own)? = level?.value { effort = own } else { effort = nil }
  }

  // MARK: Effort

  /// The chosen model's efforts, dimmed while Auto or a model without them is chosen.
  @ViewBuilder private var efforts: some View {
    let level: ConfigOption? =
      if case .model(let agentId, let model)? = choice { options(agentId)?.effortOption(for: model) } else { nil }
    let shown = level ?? agents.lazy.compactMap { options($0.id)?.effortOption(for: nil) }.first
    if let stops = shown?.effortStops, !stops.isEmpty {
      let choices = stops.map { ConfigOption.Choice(value: $0.value, name: $0.name) }
      HStack(spacing: 14) {
        Text("Effort").font(.system(size: 16)).foregroundStyle(level == nil ? Palette.ink3 : Palette.ink)
        SegmentPicker(choices: choices, selected: level == nil ? nil : effort) {
          effort = $0
          apply()
        }
        .disabled(level == nil)
        .opacity(level == nil ? 0.45 : 1)
      }
      .padding(.horizontal, 4)
      .padding(.vertical, 12)
      .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
      .padding(.top, 6)
    }
  }
}

extension StepPickSheet where Footer == EmptyView {
  init(
    host: HostModel, step: String, current: StepPick?, allowsAuto: Bool = true, autoNote: String? = nil,
    reviews: [String] = [], taken: [Taken] = [], subtitle: Text = Text("For this task only"), title: Text? = nil,
    onPick: @escaping (StepPick?) -> Void
  ) {
    self.init(
      host: host, step: step, current: current, allowsAuto: allowsAuto, autoNote: autoNote, reviews: reviews,
      taken: taken, subtitle: subtitle, title: title, onPick: onPick
    ) { EmptyView() }
  }
}

/// The pick sheet's link to the workflow's page, where its steps are pinned for every task; left
/// out while the library does not hold the workflow.
struct PinEveryTaskRow: View {
  let host: HostModel
  let workflowId: String
  let open: () -> Void

  private var library: WorkflowLibrary { WorkflowLibrary.of(host) }

  var body: some View {
    VStack(spacing: 0) {
      if library.entry(workflowId) != nil {
        Button(action: open) {
          HStack(spacing: 12) {
            Image(icon: .pin).font(Typography.icon(18)).foregroundStyle(Palette.ink2)
            Text("Pin on the workflow for every task…").foregroundStyle(Palette.ink).lineLimit(1)
            Spacer(minLength: 4)
            Image(icon: .chevronRight).font(Typography.icon(14)).foregroundStyle(Palette.faint)
          }
          .font(.system(size: 16))
          .padding(.horizontal, 4)
          .frame(minHeight: 48)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
      }
    }
    .task { await library.follow() }
  }
}
