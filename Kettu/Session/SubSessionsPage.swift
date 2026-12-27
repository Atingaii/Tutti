import KettuKit
import SwiftUI

/// The panel's Sub-sessions: what hangs under the session, as on the desktop's sidebar, grouped as
/// Needs you, Running and Done. Needs you is a card like Home's, each request answered in place; a
/// row says who started it and how, or what kind of sub-agent it is, and one that is done shows the
/// start of its result. The + starts a new sub-session.
struct SubSessionsPage: View {
  let session: SessionModel
  @Environment(AppModel.self) private var app

  var body: some View {
    SubSessionsList(session: session)
      .panelPage(
        Text("Sub-sessions"), subtitle: SubSessionsList.summary(session.host.subSessionList(of: session.id))
      )
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            app.open(.newSubSession(SessionRef(hostId: session.host.id, sessionId: session.id)))
          } label: {
            Image(icon: .plus)
          }
          .accessibilityLabel("New sub-session")
        }
      }
  }
}

/// The Sub-sessions over a session on a phone.
struct SubSessionsDrawer: View {
  let session: SessionModel
  @Environment(AppModel.self) private var app
  @Environment(\.putAway) private var putAway

  var body: some View {
    VStack(spacing: 0) {
      DrawerHead(
        title: Text("Sub-sessions"),
        note: SubSessionsList.summary(session.host.subSessionList(of: session.id)).map { Text(verbatim: $0) }
      ) {
        Button {
          putAway()
          app.open(.newSubSession(SessionRef(hostId: session.host.id, sessionId: session.id)))
        } label: {
          RoundIcon(icon: .plus, size: 32).frame(width: 44, height: 44).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("New sub-session")
      }
      SubSessionsList(session: session)
    }
    .drawerHeight(.half(440, tall: 760))
  }
}

/// What the Sub-sessions list, in their panel or their drawer.
struct SubSessionsList: View {
  let session: SessionModel
  @Environment(AppModel.self) private var app
  @Environment(\.putAway) private var putAway
  @Environment(\.drawerPulledUp) private var pulledUp
  @State private var asks = PendingAsks()

  private var host: HostModel { session.host }
  private var details: SubSessionDetails { host.subSessionDetails }
  private var ref: SessionRef { SessionRef(hostId: host.id, sessionId: session.id) }

  var body: some View {
    let all = host.subSessionList(of: session.id)
    let waiting = all.filter(\.needsAnswer)
    let running = all.filter { !$0.needsAnswer && $0.runs }
    let done = all.filter { !$0.needsAnswer && !$0.runs }
    let sources = waiting.map { AskSource(host: host, sessionId: $0.id, changedAt: $0.updatedAt) }
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        if all.isEmpty {
          PanelEmpty(
            icon: .subsession, title: Text("No sub-sessions"),
            detail: Text("Sessions its agent starts, the ones you start from it and its sub-agents show here.")
          ) {
            Button("New sub-session") {
              putAway()
              app.open(.newSubSession(ref))
            }
          }
        }
        if !waiting.isEmpty {
          SectionTitle(text: Text("Needs you"), count: waiting.count) { EmptyView() }.padding(.top, -10)
          VStack(spacing: 0) {
            ForEach(Array(waiting.enumerated()), id: \.element.id) { index, summary in
              SubSessionNeed(
                host: host, summary: summary, detail: details[summary.id], kind: kind(summary), asks: asks
              ) {
                details.answered(summary.id)
              }
              .overlay(alignment: .top) {
                if index > 0 { Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 54) }
              }
            }
          }
          .background(Palette.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
          .shadow(color: .black.opacity(0.06), radius: 12, y: 4)
          .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
          .padding(.horizontal, 8)
          .holdsAnswers(
            ofCards: waiting.map { "\(host.id)/\($0.id)\t\(asks.ask(host, $0.id)?.id ?? "")" }, asks: asks)
        }
        group(Text("Running"), running, first: waiting.isEmpty)
        group(Text("Done"), done, first: waiting.isEmpty && running.isEmpty)
      }
      .padding(.bottom, 24)
    }
    .scrollDisabled(!pulledUp)
    .task(id: SubSessionDetails.key(host, all)) { await details.refresh(host, all) }
    .task(id: asks.key(sources)) { await asks.refresh(sources) }
  }

  /// "1 needs you · 2 running", under the title.
  static func summary(_ all: [SessionSummary]) -> String? {
    let waiting = all.count(where: \.needsAnswer)
    let running = all.count { !$0.needsAnswer && $0.runs }
    let parts = [
      waiting > 0 ? String(localized: "\(waiting) needs you") : nil,
      running > 0 ? String(localized: "\(running) running") : nil,
    ]
    let line = parts.compactMap(\.self).joined(separator: " \u{00B7} ")
    return line.isEmpty ? nil : line
  }

  private func kind(_ summary: SessionSummary) -> [String] {
    host.subSessionKind(summary, detail: details[summary.id], parentEntries: session.thread?.entries)
  }

  @ViewBuilder private func group(_ title: Text, _ rows: [SessionSummary], first: Bool) -> some View {
    if !rows.isEmpty {
      SectionTitle(text: title, count: rows.count) { EmptyView() }.padding(.top, first ? -10 : 0)
      ForEach(rows) { summary in
        Button {
          putAway()
          app.open(.session(SessionRef(hostId: host.id, sessionId: summary.id)))
        } label: {
          SubSessionRow(host: host, summary: summary, detail: details[summary.id], kind: kind(summary))
        }
        .buttonStyle(PanelRowStyle())
      }
    }
  }
}

extension SessionSummary {
  /// Its turn runs, or it is starting.
  fileprivate var runs: Bool { status.isRunning || status == .starting }
}

/// A sub-session that waits, as on Home's Needs you card: its head, then what it asks with the
/// answers, or a way into it while the request is read.
private struct SubSessionNeed: View {
  let host: HostModel
  let summary: SessionSummary
  let detail: SubSessionDetail?
  let kind: [String]
  let asks: PendingAsks
  let answered: () -> Void
  @Environment(AppModel.self) private var app
  @Environment(\.splitCanDockColumns) private var splitCanDockColumns
  @Environment(\.putAway) private var putAway
  @Environment(\.dynamicTypeSize) private var typeSize

  private var ask: OpenRequest? { asks.ask(host, summary.id) }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button(action: open) { head }.buttonStyle(RowPressStyle())
      Group {
        if let ask {
          RequestCard(
            request: ask, answerer: asks.answerer(host, summary.id, sent: { answered() }),
            computer: host.displayName, folder: summary.projectPath, drafts: asks.drafts,
            connected: host.state.isConnected, failure: asks.failure(host, summary.id), open: open
          )
          .id(ask.id)
        } else {
          VStack(spacing: 14) {
            AskCard(
              icon: .clock, title: host.state.isConnected ? Text("Reading the request…") : Text("Waiting for you"))
            OpenCapsule(title: Text("Open session"), action: open)
          }
        }
      }
      .padding(.horizontal, 12)
      .padding(.bottom, 13)
      .disabled(!host.state.isConnected)
    }
  }

  private var facts: SubagentFacts { SubagentFacts(host: host, summary: summary, detail: detail) }

  private var head: some View {
    HStack(alignment: .top, spacing: 12) {
      Bubble { SubagentMark(host: host, agentId: summary.agentId, size: 17) }
        .padding(.top, 2)
      VStack(alignment: .leading, spacing: 2) {
        // The time goes under the title at the largest text sizes, where a line has no room for both.
        let layout =
          typeSize.isAccessibilitySize
          ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
          : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        layout {
          SubagentTitle(summary.shownTitle).font(Typography.rowTitle).foregroundStyle(Palette.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
          SubagentClock(facts: facts) { now in
            Text(verbatim: facts.took(at: now))
              .font(Typography.facts).foregroundStyle(Palette.ink3).monospacedDigit()
          }
          .fixedSize()
        }
        .padding(.vertical, 1.5)
        SubagentLine(model: detail?.model, effort: detail?.effort, facts: kind)
          .font(Typography.facts).padding(.vertical, 1.2)
      }
    }
    .padding(.leading, 12)
    .padding(.trailing, 14)
    .padding(.top, 11)
    .padding(.bottom, 12)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
    .accessibilityHint(Text("Opens the session"))
  }

  private func open() {
    putAway()
    app.open(SessionRef(hostId: host.id, sessionId: summary.id), regular: splitCanDockColumns)
  }
}

/// A sub-session that runs or ended: its agent's mark; its title with the plan's step, how it is
/// doing and how long it has run or took; its model and effort, then its tools and what kind of
/// sub-agent it is or who started it; and the first two lines of its result once it is done.
struct SubSessionRow: View {
  let host: HostModel
  let summary: SessionSummary
  let detail: SubSessionDetail?
  let kind: [String]
  /// The first two lines of its result once it is done.
  var result = true

  private var facts: SubagentFacts { SubagentFacts(host: host, summary: summary, detail: detail) }

  var body: some View {
    let state = facts.state
    SubagentClock(facts: facts) { now in
      Row(
        title: Text(verbatim: summary.shownTitle), time: Text(verbatim: facts.took(at: now)), plan: plan,
        timeMark: state == .stopped
          ? nil : AnyView(SubagentStateMark(state: state, live: host.state.isConnected, size: 13))
      ) {
        Bubble { SubagentMark(host: host, agentId: summary.agentId, size: 17) }
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(Text(verbatim: "\(host.agentName(summary.agentId)), \(state.word)"))
      } trail: {
        EmptyView()
      } extra: {
        VStack(alignment: .leading, spacing: 3) {
          SubagentLine(model: detail?.model, effort: detail?.effort, note: state.note, facts: kind)
            .font(Typography.facts)
          if result, !summary.runs, let result = detail?.result {
            Text(Self.plain(result))
              .font(Typography.facts)
              .foregroundStyle(Palette.ink2)
              .lineLimit(2)
              .multilineTextAlignment(.leading)
          }
        }
        .padding(.top, 1)
      }
    }
    .opacity(host.isOffline ? 0.45 : 1)
  }

  /// The plan's ring and step while it runs.
  private var plan: PlanStep? {
    guard summary.runs, let plan = detail?.plan, !plan.items.isEmpty else { return nil }
    return PlanStep(
      done: plan.items.count { $0.status == .completed }, total: plan.items.count, number: plan.stepNumber)
  }

  /// The reply's inline Markdown on one run of lines.
  private static func plain(_ markdown: String) -> AttributedString {
    let line = MarkdownHtmlComments.strip(markdown)
      .split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }.joined(separator: " ")
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    return (try? AttributedString(markdown: line, options: options)) ?? AttributedString(line)
  }
}

extension HostModel {
  /// What a sub-session's line says after its model: a sub-agent's tool calls and its kind, "14 tools",
  /// "Explore"; else who started it and the mode it runs in, "Started by Claude Code", "Read-only".
  /// `parentEntries` is the parent's thread as far as it is here, whose Started cards name what its
  /// agent started.
  func subSessionKind(
    _ summary: SessionSummary, detail: SubSessionDetail?, parentEntries: [ThreadEntry]?, mode: Bool = true
  ) -> [String] {
    if summary.origin == .subagent {
      let kind = summary.description.flatMap { $0 == summary.title ? nil : $0 }
      return [SubagentFacts(host: self, summary: summary, detail: detail).tools, kind].compactMap(\.self)
    }
    let starter: String?
    switch detail?.opener {
    case .session(let id): starter = id
    case .user: return [String(localized: "Started by you")]
    case nil:
      let startedThere = parentEntries?.contains { entry in
        if case .subagent(let started) = entry {
          started.startedSession && started.sessionId == summary.id
        } else {
          false
        }
      }
      starter = startedThere == true ? summary.parentId : nil
    }
    guard let starter, let agentId = self.summary(starter)?.agentId else { return [] }
    let by = String(localized: "Started by \(agentName(agentId))")
    return [by, mode ? detail?.mode : nil].compactMap(\.self)
  }
}
