import KettuKit
import SwiftUI

/// The panel's Sub-sessions: what hangs under the session, as on the desktop's sidebar, grouped as
/// Needs you, Running and Done. Needs you is a card like Home's, each request answered in place; a
/// row says who started it and how, or what kind of sub-agent it is, and one that is done shows the
/// start of its result. The + starts a new sub-session.
struct SubSessionsPage: View {
  let session: SessionModel
  @Environment(AppModel.self) private var app
  @State private var details = SubSessionDetails()
  @State private var asks = PendingAsks()

  private var host: HostModel { session.host }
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
            Button("New sub-session") { app.open(.newSubSession(ref)) }
          }
        }
        if !waiting.isEmpty {
          SectionTitle(text: Text("Needs you"), count: waiting.count) { EmptyView() }.padding(.top, -10)
          VStack(spacing: 0) {
            ForEach(Array(waiting.enumerated()), id: \.element.id) { index, summary in
              SubSessionNeed(host: host, summary: summary, kind: kind(summary), asks: asks) {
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
        }
        group(Text("Running"), running, first: waiting.isEmpty)
        group(Text("Done"), done, first: waiting.isEmpty && running.isEmpty)
      }
      .padding(.bottom, 24)
    }
    .panelPage(Text("Sub-sessions"), subtitle: Self.summary(all))
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          app.open(.newSubSession(ref))
        } label: {
          Image(icon: .plus)
        }
        .accessibilityLabel("New sub-session")
      }
    }
    .task(id: SubSessionDetails.key(host, all)) { await details.refresh(host, all) }
    .task(id: asks.key(sources)) { await asks.refresh(sources) }
  }

  /// "1 needs you · 2 running", under the title.
  private static func summary(_ all: [SessionSummary]) -> String? {
    let waiting = all.count(where: \.needsAnswer)
    let running = all.count { !$0.needsAnswer && $0.runs }
    let parts = [
      waiting > 0 ? String(localized: "\(waiting) needs you") : nil,
      running > 0 ? String(localized: "\(running) running") : nil,
    ]
    let line = parts.compactMap(\.self).joined(separator: " \u{00B7} ")
    return line.isEmpty ? nil : line
  }

  private func kind(_ summary: SessionSummary) -> Text? {
    host.subSessionKind(summary, detail: details[summary.id], parentEntries: session.thread?.entries)
  }

  @ViewBuilder private func group(_ title: Text, _ rows: [SessionSummary], first: Bool) -> some View {
    if !rows.isEmpty {
      SectionTitle(text: title, count: rows.count) { EmptyView() }.padding(.top, first ? -10 : 0)
      ForEach(rows) { summary in
        Button {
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

  /// A sub-agent's icon, or the agent's mark.
  @ViewBuilder fileprivate var subMark: some View {
    if origin == .subagent {
      Image(icon: .subagent).font(Typography.icon(17)).foregroundStyle(Palette.iconInk)
    } else {
      mark
    }
  }
}

/// A sub-session that waits, as on Home's Needs you card: its head, then what it asks with the
/// answers, or a way into it while the request is read.
private struct SubSessionNeed: View {
  let host: HostModel
  let summary: SessionSummary
  let kind: Text?
  let asks: PendingAsks
  let answered: () -> Void
  @Environment(AppModel.self) private var app
  @Environment(\.horizontalSizeClass) private var sizeClass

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
          VStack(alignment: .leading, spacing: 0) {
            RequestLead(
              icon: .clock, text: host.state.isConnected ? Text("Reading the request…") : Text("Waiting for you"))
            CardAnswers {
              Button(action: open) {
                Label("Open session", image: .external)
              }
              .buttonStyle(.card(.primary))
            }
            .padding(.top, 4)
          }
        }
      }
      .padding(.horizontal, 12)
      .padding(.bottom, 13)
      .disabled(!host.state.isConnected)
    }
  }

  private var head: some View {
    HStack(alignment: .top, spacing: 12) {
      Bubble { summary.subMark }
        .overlay(alignment: .topTrailing) { AskDot().offset(x: 3, y: -3) }
        .padding(.top, 2)
      VStack(alignment: .leading, spacing: 2) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(verbatim: summary.shownTitle).font(Typography.rowTitle).foregroundStyle(Palette.ink).lineLimit(1)
          Spacer(minLength: 0)
          TimelineView(.periodic(from: .now, by: 30)) { context in
            Text(verbatim: RelativeTime.short(asks.askedAt(host, summary.id) ?? summary.updatedAt, now: context.date))
              .font(Typography.facts).foregroundStyle(Palette.ink3).monospacedDigit()
          }
          .fixedSize()
        }
        .padding(.vertical, 1.5)
        if let kind {
          kind.font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(1).padding(.vertical, 1.2)
        }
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
    app.open(SessionRef(hostId: host.id, sessionId: summary.id), regular: sizeClass == .regular)
  }
}

/// A sub-session that runs or ended: its mark, with the typing badge while it runs; its title with
/// the plan's step and how long it has run, or how it ended and how long it took; who started it
/// or what kind of sub-agent it is; and the first two lines of its result once it is done.
struct SubSessionRow: View {
  let host: HostModel
  let summary: SessionSummary
  let detail: SubSessionDetail?
  let kind: Text?
  /// The first two lines of its result once it is done.
  var result = true

  var body: some View {
    TimelineView(.periodic(from: .now, by: summary.runs ? 1 : 60)) { context in
      Row(
        title: Text(verbatim: summary.shownTitle), note: kind, time: time(at: context.date), plan: plan,
        timeMark: ended
      ) {
        Bubble { summary.subMark }
          .overlay(alignment: .bottomTrailing) {
            if summary.runs { TypingBadge(live: host.state.isConnected).offset(x: 7, y: 4) }
          }
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(summary.runs ? Text("Running") : Text(verbatim: host.agentName(summary.agentId)))
      } trail: {
        EmptyView()
      } extra: {
        if result, !summary.runs, let result = detail?.result {
          Text(Self.plain(result))
            .font(Typography.facts)
            .foregroundStyle(Palette.ink2)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            .padding(.top, 1)
        }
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

  /// How long its turn has run while it runs, else how long it took.
  private func time(at now: Date) -> Text {
    if summary.runs {
      let start = (detail?.turnStartedAt ?? summary.turnStartedAt ?? summary.createdAt) / 1000
      return Text(verbatim: Elapsed.text(now.timeIntervalSince1970 - start))
    }
    return Text(verbatim: Elapsed.text((summary.updatedAt - summary.createdAt) / 1000))
  }

  /// A check once it is done, a cross once it failed.
  private var ended: AnyView? {
    if summary.runs { return nil }
    return summary.endedInError
      ? AnyView(Image(icon: .close).foregroundStyle(Palette.dangerStrong))
      : AnyView(Image(icon: .check).foregroundStyle(Palette.ok))
  }

  /// The reply's inline Markdown on one run of lines.
  private static func plain(_ markdown: String) -> AttributedString {
    let line = markdown.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }.joined(separator: " ")
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    return (try? AttributedString(markdown: line, options: options)) ?? AttributedString(line)
  }
}

extension HostModel {
  /// Who started a sub-session and how, "Started by Claude Code · Read-only" or "Started by you";
  /// for a sub-agent its kind and its tool calls, "Sub-agent · Explore · 14 tools". `parentEntries`
  /// is the parent's thread as far as it is here, whose Started cards name what its agent started.
  func subSessionKind(
    _ summary: SessionSummary, detail: SubSessionDetail?, parentEntries: [ThreadEntry]?, mode: Bool = true
  ) -> Text? {
    if summary.origin == .subagent {
      var parts = [String(localized: "Sub-agent")]
      if let kind = summary.description, kind != summary.title { parts.append(kind) }
      if let tools = detail?.tools { parts.append(Inflected.text("^[\(tools) tool](inflect: true)")) }
      return Text(verbatim: parts.joined(separator: " · "))
    }
    let starter: String?
    switch detail?.opener {
    case .session(let id): starter = id
    case .user: return Text("Started by you")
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
    guard let starter, let agentId = self.summary(starter)?.agentId else { return nil }
    let by = String(localized: "Started by \(agentName(agentId))")
    return Text(verbatim: [by, mode ? detail?.mode : nil].compactMap(\.self).joined(separator: " · "))
  }
}

/// The Sub-sessions item's value in the panel menu: the orange dot and how many need the user, else
/// how many run or are done.
struct SubSessionsPanelValue: View {
  let host: HostModel
  let sessionId: String

  var body: some View {
    let waiting = host.subSessionList(of: sessionId).count(where: \.needsAnswer)
    HStack(spacing: 3) {
      if waiting > 0 {
        WaitDot(still: true).padding(.horizontal, -4)
        Text("\(waiting) needs you").foregroundStyle(Palette.att).lineLimit(1)
      } else if let detail = Self.detail(host, sessionId: sessionId) {
        Text(verbatim: detail).lineLimit(1)
      }
    }
    .font(Typography.scaled(13.5, relativeTo: .footnote))
  }

  static func detail(_ host: HostModel, sessionId: String) -> String? {
    let all = host.subSessionList(of: sessionId)
    let waiting = all.count(where: \.needsAnswer)
    if waiting > 0 { return String(localized: "\(waiting) needs you") }
    let running = all.count { $0.status.isRunning }
    if running > 0 { return String(localized: "\(running) running") }
    return all.isEmpty ? nil : String(localized: "\(all.count) done")
  }
}
