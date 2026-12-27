import KettuKit
import SwiftUI

/// Where the composer goes on a sub-agent's page, which takes no messages: a card in the composer's
/// tray with the agent that runs it, how it is doing, for how long and with how many tools, and Stop
/// while it runs; under the card its model and effort, and how full its context is. That line opens
/// Session info.
struct SubagentBar: View {
  let model: SessionModel
  let session: SessionView

  @Environment(\.dynamicTypeSize) private var typeSize

  private var host: HostModel { model.host }

  /// Tool calls in the thread read so far.
  private var toolCalls: Int {
    model.entries.count { if case .tool = $0 { true } else { false } }
  }

  private var state: SubagentState {
    switch session.status {
    case .awaitingPermission: .waiting
    case .running, .starting: .running
    case .failed: .failed
    default: lastTurn?.stopReason == .cancelled ? .stopped : .finished
    }
  }

  private var lastTurn: TurnEndEntry? {
    for entry in model.entries.reversed() {
      if case .turnEnd(let end) = entry { return end }
    }
    return nil
  }

  var body: some View {
    ComposerTray {
      let large = typeSize.isAccessibilitySize
      let layout = large ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 11))
      layout {
        HStack(spacing: 11) {
          SubagentMark(host: host, agentId: session.agentId, size: 22)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: host.agentName(session.agentId)))
          VStack(alignment: .leading, spacing: 1) {
            status
            Text(verbatim: facts).font(Typography.facts).foregroundStyle(Palette.ink3)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .accessibilityElement(children: .combine)
        }
        if state.isLive, session.subagent?.canCancel != false {
          DangerStop(height: 34, wide: large, action: model.stop)
            .contentShape(Capsule().inset(by: -5))
            .disabled(!host.state.isConnected)
        }
      }
      // The tray leaves room for a field's own first line, which this card has none of.
      .padding(.top, -6)
      .padding(.leading, 9)
      .padding(.trailing, 2)
      .frame(minHeight: 40)
    } row: {
      SubagentTrayRow(model: model, session: session)
    }
    // It stands over the thread, which the largest sizes would leave no room.
    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
  }

  /// "Running · 2m 10s", drawn again each second only while it runs.
  @ViewBuilder private var status: some View {
    if state.isLive, let startedAt = session.turnStartedAt {
      let since = Date(timeIntervalSince1970: host.clock.local(startedAt) / 1000)
      TimelineView(.periodic(from: since, by: 1)) { context in
        statusText(Elapsed.text(context.date.timeIntervalSince(since)))
      }
    } else {
      statusText(state.isLive ? nil : took)
    }
  }

  private var took: String? {
    if let lastTurn { return Elapsed.text(lastTurn.durationMs / 1000) }
    return model.summary.map { Elapsed.text(($0.updatedAt - $0.createdAt) / 1000) }
  }

  private func statusText(_ time: String?) -> some View {
    let word =
      switch state {
      case .waiting: Text("Waiting for your approval").foregroundStyle(Palette.att)
      case .failed: Text(verbatim: state.word).foregroundStyle(Palette.dangerStrong)
      default: Text(verbatim: state.word).foregroundStyle(Palette.ink)
      }
    return ViewThatFits(in: .horizontal) {
      if let time {
        Text("\(word.fontWeight(.medium)) \u{00B7} \(time)").lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
      }
      if !typeSize.isAccessibilitySize || time == nil { word.fontWeight(.medium) }
    }
    .font(Typography.scaled(15, relativeTo: .subheadline))
    .foregroundStyle(Palette.ink2)
    .monospacedDigit()
  }

  /// "14 tools · Read-only".
  private var facts: String {
    let tools = toolCalls > 0 ? Inflected.text("^[\(toolCalls) tool](inflect: true)") : nil
    return [tools, String(localized: "Read-only")].compactMap(\.self).joined(separator: " \u{00B7} ")
  }
}

/// A sub-agent's model and effort as the menus of the session it works for name them; nothing until
/// those are read, so an id does not turn into a name.
struct SubagentRan {
  var model: ModelTitle?
  var effort: String?

  init(_ session: SessionModel) {
    let host = session.host
    guard let above = host.session(aboveSubagent: session.id), let menus = host.modelMenus(of: above) else { return }
    let agentId = host.summary(above)?.agentId ?? session.session?.agentId ?? ""
    let ran = host.ranModel(session.session?.subagent, in: menus, agentId: agentId)
    model = ran?.title
    effort = ran?.effort
  }
}

/// The line under the card: the model and effort, and at the end how full the context is, from the
/// first reply on.
private struct SubagentTrayRow: View {
  let model: SessionModel
  let session: SessionView
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let ran = SubagentRan(model)
    let layout =
      typeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 10))
    Button {
      model.infoOpen = true
    } label: {
      layout {
        if let name = ran.model {
          ModelName(model: name, effort: ran.effort, ink: Palette.ink).truncationMode(.tail)
        }
        if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
        if let usage = session.usage, usage.size > 0, usage.used > 0 { context(usage).layoutPriority(1) }
      }
      .font(Typography.scaled(12.5, relativeTo: .footnote))
      .padding(.vertical, typeSize.isAccessibilitySize ? 8 : 0)
      .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityHint("Opens session info")
    .task(id: host.state.isConnected) {
      if let above = host.session(aboveSubagent: model.id) {
        await host.subSessionDetails.readMenus(host, of: above)
      }
    }
  }

  private var host: HostModel { model.host }

  private func context(_ usage: SessionUsage) -> some View {
    let share = Double(usage.used) / Double(usage.size)
    let percent = Int((share * 100).rounded())
    return HStack(spacing: 5) {
      ContextPie(share: share, size: 15)
      Text(verbatim: "\(percent)%").fontWeight(.medium).foregroundStyle(Palette.ink)
      Text(verbatim: UsageFormat.tokens(usage.used)).foregroundStyle(Palette.ink3)
    }
    .monospacedDigit()
    .lineLimit(1)
    .fixedSize()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text("Context \(percent)% used"))
  }
}

/// Session info of a sub-agent, only to read: what it runs on and where, its context, its prompt
/// cache while it runs, and its output speed. What its agent does not tell is left out.
struct SubagentInfoSheet: View {
  let session: SessionModel
  @State private var requests: Int?

  private var host: HostModel { session.host }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top, spacing: 12) {
        if let id = session.session?.agentId ?? session.summary?.agentId {
          SubagentMark(host: host, agentId: id, size: 26).padding(.top, 5).accessibilityHidden(true)
        }
        VStack(alignment: .leading, spacing: 1) {
          Text("Session info").font(.headline).foregroundStyle(Palette.ink)
          heading
        }
        Spacer(minLength: 0)
        DrawerClose()
      }
      .padding(.bottom, 4)
      SessionPlace(session: session, paths: false, fallbackBranch: aboveBranch)
      if let view = session.session {
        if let usage = view.usage, usage.size > 0, usage.used > 0 { context(usage) }
        if view.status.isRunning {
          let snapshot = PromptCacheSnapshot.resolve(
            session: view, summary: session.summary, account: host.agents.first { $0.id == view.agentId }?.account)
          if snapshot.expiry != nil {
            PromptCacheRows(snapshot: snapshot, clock: host.clock, running: true, brief: true)
          }
        }
        if let speed = view.speed {
          ContextSection(title: Text("Output speed"), detail: Text("Last 12 requests")) {
            OutputSpeedRows(speed: speed, brief: true)
          }
        }
      }
    }
    .padding(.horizontal, 20)
    .padding(.top, 22)
    .padding(.bottom, 12)
    .drawerHeight(.fit, fill: Palette.card)
    .task { requests = try? await host.client.modelRequestsOverview(session.id)?.requests }
  }

  /// "Opus 5.6 Xhigh · 14 requests".
  @ViewBuilder private var heading: some View {
    let ran = SubagentRan(session)
    let facts = requests.flatMap { $0 > 0 ? String(localized: "\($0) requests") : nil }
    if ran.model != nil || facts != nil {
      SubagentLine(model: ran.model, effort: ran.effort, facts: [facts].compactMap(\.self)).font(.footnote)
    }
  }

  /// The branch of the session it works for, whose folder it works in.
  private var aboveBranch: String? {
    host.session(aboveSubagent: session.id).flatMap(host.summary)?.branch
  }

  private func context(_ usage: SessionUsage) -> some View {
    let share = Double(usage.used) / Double(usage.size)
    return ContextSection(
      title: Text("Context"),
      detail: Text(verbatim: "\(UsageFormat.tokens(usage.used)) / \(UsageFormat.tokens(usage.size))")
    ) {
      VStack(alignment: .leading, spacing: 9) {
        ContextBar(rows: nil, buffer: 0, used: usage.used, size: usage.size).padding(.bottom, 2)
        line(Text("Used"), tokens: usage.used, share: share, color: ContextPie.color(share))
        line(
          Text("Remaining"), tokens: max(0, usage.size - usage.used), share: 1 - min(1, share),
          color: Palette.selected)
      }
    }
  }

  private func line(_ name: Text, tokens: Int, share: Double, color: Color) -> some View {
    HStack(spacing: 8) {
      Circle().fill(color).frame(width: 8, height: 8)
      name.foregroundStyle(Palette.ink)
      Spacer(minLength: 8)
      Text(verbatim: UsageFormat.tokens(tokens)).foregroundStyle(.secondary).monospacedDigit()
      Text(verbatim: UsageFormat.wholePercent(share * 100)).foregroundStyle(Palette.ink).monospacedDigit()
        .frame(minWidth: 44, alignment: .trailing)
    }
    .font(.subheadline)
    .accessibilityElement(children: .combine)
  }
}
