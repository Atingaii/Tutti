import KettuKit
import SwiftUI

/// What narrows the figures besides the range: the computer, with each one's tokens today; the
/// agent, with each one's amount in the range; where the figures come from; and what they count.
struct UsageFilterSheet: View {
  @Bindable var model: UsagePageModel
  /// The computers the page shows, whose agents it lists.
  let hosts: [HostModel]
  let names: UsageNames
  @Environment(AppModel.self) private var app

  private var kind: UsageMetric.Kind { model.metric.kind(model.scope) }

  var body: some View {
    VStack(spacing: 0) {
      SheetHeader(title: Text("Filters")) {
        HStack(spacing: 14) {
          Button("Reset") {
            model.agent = nil
            model.scope = .computer
            model.metric = .tokens
            app.hostFilter = nil
          }
          .font(Typography.scaled(15, relativeTo: .subheadline))
          .foregroundStyle(Palette.primaryInk)
          .buttonStyle(.plain)
          .disabled(model.filterCount == 0 && app.hostFilter == nil)
          SheetCloseButton()
        }
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          title(Text("Computer"), end: Text("Today"), first: true)
          computers
          if agents.count > 1 || model.agent != nil {
            title(Text("Agent"))
            agentList
          }
          if model.displayStatus(for: hosts)?.fromComputer == true {
            title(Text("Source"))
            Segmented(selection: $model.scope, options: [.computer, .kettu], large: true) { scope in
              scope == .computer ? Text("This computer") : Text("Only Tutti")
            }
            .accessibilityLabel("Source")
            note(Text("Only Tutti counts sessions started in Tutti, and turns instead of requests."))
          }
          title(Text("Show"))
          Segmented(selection: $model.metric, options: [.tokens, .requests, .cost], large: true) { metric in
            switch metric {
            case .tokens: Text("Tokens")
            case .requests: model.scope == .kettu ? Text("Turns") : Text("Requests")
            case .cost: Text("Cost")
            }
          }
          .accessibilityLabel("Show")
          note(Text("Cost is estimated at API prices."))
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 24)
      }
    }
    .presentationDetents([.large])
    .kettuSheet()
    .task { await model.readToday(of: app.hosts.filter { $0.state.isConnected }) }
  }

  /// The agents the figures can be narrowed to.
  private var agents: [String] { model.displayPage(for: hosts)?.summary.agents ?? [] }

  private var computers: some View {
    let all = app.hosts.filter { $0.state.isConnected }.compactMap { model.todayTotal($0.id) }
    return OptionList {
      OptionRow(
        on: app.hostFilter == nil, value: all.isEmpty ? "—" : UsageFormat.count(all.reduce(0) { $0 + $1.total })
      ) {
        app.hostFilter = nil
      } lead: {
        Image(icon: .layers).font(Typography.icon(18))
      } title: {
        Text("All computers")
      }
      ForEach(app.hosts, id: \.id) { host in
        let total = host.state.isConnected ? model.todayTotal(host.id) : nil
        OptionRow(
          on: app.hostFilter == host.id, dim: !host.state.isConnected, signal: host.signal,
          value: total.map { UsageFormat.count($0.total) } ?? "—"
        ) {
          app.hostFilter = host.id
        } lead: {
          HostIcon(host.info, size: 17)
        } title: {
          Text(verbatim: host.displayName)
        }
        .accessibilityValue(Text(verbatim: host.signal.name))
      }
    }
  }

  private var agentList: some View {
    let order = names.order
    let shown = agents.sorted { (order.firstIndex(of: $0) ?? .max) < (order.firstIndex(of: $1) ?? .max) }
    return OptionList {
      OptionRow(on: model.agent == nil, value: total(nil)) {
        model.agent = nil
      } lead: {
        Image(icon: .bot).font(Typography.icon(18))
      } title: {
        Text("All agents")
      }
      ForEach(shown, id: \.self) { id in
        OptionRow(on: model.agent == id, value: total(id)) {
          model.agent = id
        } lead: {
          AgentMark(id, size: 18)
        } title: {
          Text(verbatim: names.agentName(id))
        }
      }
    }
  }

  /// An agent's amount over the range in the metric, or a dash with none.
  private func total(_ agent: String?) -> String {
    guard let page = model.displayPage(for: hosts) else { return "—" }
    let facts = page.calendar.figures(
      page.days(agent: agent), range: page.range, metric: model.metric, scope: model.scope)
    return facts.total > 0 ? UsageFormat.value(facts.total, kind) : "—"
  }

  private func title(_ text: Text, end: Text? = nil, first: Bool = false) -> some View {
    HStack {
      text
      Spacer()
      if let end { end.fontWeight(.regular) }
    }
    .font(Typography.scaled(13, .medium, relativeTo: .footnote))
    .foregroundStyle(Palette.ink3)
    .padding(.horizontal, 6)
    .padding(.top, first ? 2 : 14)
    .padding(.bottom, 6)
    .accessibilityAddTraits(.isHeader)
  }

  private func note(_ text: Text) -> some View {
    text
      .font(Typography.scaled(12.5, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .lineSpacing(2)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 6)
      .padding(.top, 8)
  }
}

/// A sheet's list of choices (`.opt-l`): white rows on one card, a hairline between them from
/// after the icon.
struct OptionList<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    VStack(spacing: 0) {
      Group(subviews: content) { rows in
        ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
          row.overlay(alignment: .top) {
            if index > 0 { Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 44) }
          }
        }
      }
    }
    .raised(.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
  }
}

/// A choice in an `OptionList`: its mark, its name, its amount and a check while chosen.
struct OptionRow<Lead: View, Title: View>: View {
  let on: Bool
  var dim = false
  /// A computer's connection, before the value.
  var signal: HostSignal?
  let value: String
  let action: () -> Void
  @ViewBuilder var lead: Lead
  @ViewBuilder var title: Title

  var body: some View {
    Button(action: action) {
      HStack(spacing: 11) {
        lead.foregroundStyle(Palette.ink2).frame(width: 19).opacity(dim ? 0.5 : 1)
        title.foregroundStyle(Palette.ink).lineLimit(1).opacity(dim ? 0.5 : 1)
        Spacer(minLength: 8)
        if let signal { ConnectionMark(signal: signal, size: 7) }
        Text(verbatim: value)
          .font(Typography.scaled(14, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink3)
          .monospacedDigit()
        Image(icon: .check)
          .font(Typography.icon(17, .medium))
          .foregroundStyle(Palette.primaryInk)
          .frame(width: Typography.iconSpace(18))
          .opacity(on ? 1 : 0)
      }
      .font(Typography.scaled(15.5, relativeTo: .callout))
      .padding(.horizontal, 14)
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}
