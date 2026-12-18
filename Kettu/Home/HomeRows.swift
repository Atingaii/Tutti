import KettuKit
import SwiftUI

/// A session row on Home: a tap opens the session, a long press the session menu, and the swipes
/// archive or delete it from the right, pin it or mark it unread from the left, as round light
/// buttons.
struct HomeSessionRow<Label: View>: View {
  let host: HostModel
  let summary: SessionSummary
  var swipes = true
  /// Sessions hang under it, so the menu offers to archive it alone.
  var hasKids = false
  @ViewBuilder let label: () -> Label
  @Environment(AppModel.self) private var app
  @Environment(\.inSplitLayout) private var inSplitLayout
  @State private var deleting = false
  @State private var renaming = false
  @State private var archiving: ArchiveAsk?

  var body: some View {
    Button(action: open, label: label)
      .buttonStyle(RowPressStyle())
      .accessibilityElement(children: .combine)
      .contextMenu {
        HomeSessionMenu(
          host: host, summary: summary, hasKids: hasKids, rename: { renaming = true },
          archive: archiveAll, delete: { deleting = true })
      }
      .deleteSessionAlert(isPresented: $deleting, host: host, summary: summary, dust: true)
      .renameSessionAlert(isPresented: $renaming, host: host, summary: summary)
      .sheet(item: $archiving) { ask in ArchiveSheet(ask: ask) }
      .swipeActions(edge: .trailing) {
        if swipes {
          // Not the destructive role, which takes the row away before the user has confirmed.
          SwipeButton(title: Text("Delete"), icon: .trash, color: Palette.dangerStrong) { deleting = true }
          // The computer pins and archives only top-level sessions; a sub-session goes with its parent.
          if summary.parentId == nil {
            SwipeButton(title: Text("Archive"), icon: .archive, color: Palette.violet, action: archiveAll)
          }
        }
      }
      .swipeActions(edge: .leading) {
        if swipes {
          if summary.parentId == nil && !summary.isBotWork {
            let pinned = summary.pinnedAt != nil
            SwipeButton(
              title: pinned ? Text("Unpin") : Text("Pin"), icon: pinned ? .unpin : .pin, color: Palette.usageOrange
            ) {
              host.pin(summary.id, !pinned)
            }
          }
          let unread = summary.attention == .unread
          SwipeButton(
            title: unread ? Text("Mark as read") : Text("Mark as unread"), icon: unread ? .circle : .inbox,
            color: Palette.control
          ) {
            host.markUnread(summary.id, !unread)
          }
        }
      }
  }

  private func open() {
    app.open(SessionRef(hostId: host.id, sessionId: summary.id), regular: inSplitLayout || app.regular)
  }

  /// Archives the session with what hangs under it, asking first while a sub-session still runs.
  private func archiveAll() {
    let kids = host.subSessions(of: summary.id)
    if kids.contains(where: \.working) {
      archiving = ArchiveAsk(host: host, summary: summary, kids: kids)
    } else {
      app.archive(host, summary)
    }
  }
}

/// A row that takes the hover fill while pressed.
struct RowPressStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.background(configuration.isPressed ? Palette.hover : .clear)
  }
}

extension HostModel {
  /// Not connected and not on its way: what is shown of it is this device's saved copy.
  var isOffline: Bool { !state.isConnected && state != .connecting && state != .reconnecting }
}

extension SessionSummary {
  var shownTitle: String { title ?? String(localized: "New session") }

  /// The agent's mark on a row's disc; the marks fill their boxes differently.
  var mark: some View {
    let size: CGFloat =
      switch AgentMark.harness(agentId) {
      case "codex": 18
      case "gemini": 16
      default: 17
      }
    return AgentMark(agentId, size: size)
  }
}

/// A session row's line of facts, each behind its symbol: the project, the branch or the pull
/// request in its state's color, and at the end the computer pill when more than one is paired.
/// A folded parent counts what hangs under it in the branch's place.
struct SessionFacts: View {
  let host: HostModel
  let summary: SessionSummary
  /// How many rows hang under it while they are folded away.
  var folded: Int?
  /// How its last turn ended, in the branch's place.
  var ending: Text?
  /// Narrow sidebar row layout: uses tighter spacing and omits the git branch when the host pill
  /// is also shown so the project name always keeps readable width without crowding or overlap.
  var compact = false
  /// On its project's page, which names the project and the computer already.
  var inProject = false
  @Environment(AppModel.self) private var app

  private var showsHost: Bool { app.hosts.count > 1 && app.hostFilter == nil }

  var body: some View {
    let gap: CGFloat = compact ? 6 : 8
    // Keep facts in a single flat HStack with explicit priorities: project name and short badges
    // take priority over the trailing host pill and git branch, and Spacer has the lowest priority.
    HStack(spacing: 0) {
      if !inProject {
        if summary.scratch {
          HomeFact(icon: .chat, text: Text("No project"))
            .layoutPriority(1)
        } else {
          ProjectHomeFact(icon: host.projectIcon(summary.projectPath), name: host.projectName(summary.projectPath))
            .layoutPriority(1)
        }
      }
      if let pr = summary.pr {
        HomeFact(pr: pr)
          .padding(.leading, inProject ? 0 : gap)
          .layoutPriority(1)
      }
      if let folded {
        HomeFact.below(folded)
          .padding(.leading, inProject && summary.pr == nil ? 0 : gap)
          .layoutPriority(1)
      }
      if let ending {
        ending
          .lineLimit(1)
          .truncationMode(.tail)
          .padding(.leading, inProject && summary.pr == nil && folded == nil ? 0 : gap)
          .layoutPriority(0)
      } else if !(compact && showsHost), folded == nil, summary.pr == nil, let branch = summary.branch,
        !branch.isEmpty
      {
        HomeFact(icon: .branch, text: Text(verbatim: branch))
          .padding(.leading, inProject ? 0 : gap)
          .layoutPriority(-1)
      }
      Spacer(minLength: 0)
        .layoutPriority(-2)
      if !inProject {
        HomeHostFact(host: host, compact: compact, leadingSpacing: gap)
          .layoutPriority(0)
      }
    }
    .font(.footnote)
    .padding(.top, 1)
  }

  /// "Merged in #212" with the merge symbol in GitHub's purple, or "Opened #208 as a draft".
  static func pullRequest(_ pr: PullRequestRef) -> Text {
    let merged = pr.state == "merged"
    let symbol = Text(Image(icon: merged ? .merge : .pr))
      .font(.footnote)
      .foregroundStyle(merged ? Palette.ghMerged : Palette.ink2)
    let words: Text =
      switch pr.state {
      case "merged": Text("Merged in #\(String(pr.number))")
      case "closed": Text("Closed #\(String(pr.number))")
      case "draft": Text("Opened #\(String(pr.number)) as a draft")
      default: Text("Opened #\(String(pr.number))")
      }
    return Text("\(symbol) \(words)")
  }
}

/// One fact on a row's last line: a gray symbol and gray words, or both in a color.
struct HomeFact: View {
  let icon: ImageResource
  let text: Text
  var color: Color?

  var body: some View {
    HStack(spacing: 3) {
      Image(icon: icon)
        .font(Typography.icon(13))
        .foregroundStyle(color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.tertiary))
        .fixedSize()
        .accessibilityHidden(true)
      text
        .foregroundStyle(color == nil ? AnyShapeStyle(Palette.ink3) : AnyShapeStyle(.primary))
        .lineLimit(1)
        .truncationMode(.tail)
    }
  }
}

/// A project fact on a row's metadata line: renders the project's custom built-in icon or emoji,
/// or falls back to the default muted folder glyph when unconfigured.
struct ProjectHomeFact: View {
  let icon: ProjectIcon?
  let name: String

  var body: some View {
    HStack(spacing: 3) {
      if let icon {
        ProjectIconMark(
          icon: icon,
          size: 13,
          fallback: .line(Palette.ink3),
          defaultIconTint: Palette.ink3,
          relativeTo: .footnote
        )
        .fixedSize()
      } else {
        Image(icon: .folder)
          .font(Typography.icon(13))
          .foregroundStyle(.tertiary)
          .fixedSize()
          .accessibilityHidden(true)
      }
      Text(verbatim: name)
        .foregroundStyle(Palette.ink3)
        .lineLimit(1)
        .truncationMode(.tail)
    }
  }
}

extension HomeFact {
  /// A pull request's number in its state's color.
  init(pr: PullRequestRef) {
    self.init(
      icon: pr.state == "merged" ? .merge : .pr,
      text: Text(verbatim: "#\(pr.number)"),
      color: Self.color(pr))
  }

  /// "↳ 4": how many rows a folded parent holds.
  static func below(_ count: Int) -> some View {
    HomeFact(icon: .subsession, text: Text(count, format: .number))
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text("^[\(count) item](inflect: true) folded"))
  }

  private static func color(_ pr: PullRequestRef) -> Color {
    switch pr.state {
    case "merged": Palette.ghMerged
    case "closed": Palette.dangerStrong
    case "draft": Palette.ghDraft
    default: Palette.ghOpen
    }
  }
}

/// The computer pill at a row's end when more than one host is paired and Home shows them all.
/// Uses lower layout priority and a non-expanding width cap so host names truncate cleanly and
/// never collide with the project name in narrow split sidebars.
struct HomeHostFact: View {
  let host: HostModel
  /// Tighter maximum width for narrow sidebar rows.
  var compact = false
  /// Leading gap applied only when the pill is actually rendered.
  var leadingSpacing: CGFloat = 0
  /// Always show when multiple hosts are paired, used on screens that never filter by host.
  var ignoreFilter = false
  @Environment(AppModel.self) private var app
  @ScaledMetric(relativeTo: .caption2) private var compactMaxWidth: CGFloat = 92
  @ScaledMetric(relativeTo: .caption2) private var regularMaxWidth: CGFloat = 132

  private var maxPillWidth: CGFloat {
    compact ? min(compactMaxWidth, 124) : min(regularMaxWidth, 176)
  }

  var body: some View {
    if app.hosts.count > 1 && (ignoreFilter || app.hostFilter == nil) {
      HostPillMaxWidthLayout(maxWidth: maxPillWidth) {
        HStack(spacing: 3) {
          HostIcon(host.info, size: 10.5, relativeTo: .caption2)
            .foregroundStyle(Palette.ink3)
            .fixedSize()
          Text(verbatim: host.displayName)
            .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
            .truncationMode(.tail)
          if !host.state.isConnected {
            ConnectionMark(signal: host.signal, size: 5.5)
              .fixedSize()
          }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 1.5)
        .background(Palette.subtle, in: Capsule())
        .clipped()
      }
      .padding(.leading, leadingSpacing)
      .layoutPriority(1)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(
        host.state.isConnected
          ? Text(verbatim: host.displayName)
          : Text(verbatim: "\(host.displayName), \(host.signal.name)")
      )
    }
  }
}

/// Caps a host pill's width to `maxWidth` without stretching shorter names up to the cap,
/// while still shrinking cleanly when the parent proposes less than `maxWidth`.
private struct HostPillMaxWidthLayout: Layout {
  let maxWidth: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard let child = subviews.first else { return .zero }
    let cap = GeometrySafety.nonNegativeFinite(maxWidth)
    let cappedWidth = GeometrySafety.cappedDimension(proposal.width, max: cap)
    let size = child.sizeThatFits(
      ProposedViewSize(width: cappedWidth, height: GeometrySafety.proposalWidth(proposal.height))
    )
    return CGSize(
      width: GeometrySafety.clamped(size.width, min: 0, max: cap),
      height: GeometrySafety.nonNegativeFinite(size.height)
    )
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    guard let child = subviews.first else { return }
    child.place(
      at: CGPoint(x: bounds.midX, y: bounds.midY),
      anchor: .center,
      proposal: ProposedViewSize(
        width: GeometrySafety.nonNegativeFinite(bounds.width),
        height: GeometrySafety.nonNegativeFinite(bounds.height)
      )
    )
  }
}

extension RelativeTime {
  /// The time of day today, Yesterday, else the date: what a row says when how long ago matters
  /// less.
  static func clock(_ ms: Double) -> String {
    let date = Date(timeIntervalSince1970: ms / 1000)
    if Calendar.current.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
    if Calendar.current.isDateInYesterday(date) { return String(localized: "Yesterday") }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }
}

/// Three fox-orange dots lighting up in turn, as a contact who is typing; gray and still until the
/// computer answers. Only opacity moves.
struct RunDots: View {
  let live: Bool
  var dot: CGFloat = 3.4
  var gap: CGFloat = 2.2
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Group {
      if live && !reduceMotion {
        // A 1.2 s breath reads smooth at 20 fps, so the list's rows are not rebuilt at 120 Hz.
        TimelineView(.periodic(from: .now, by: 0.05)) { context in dots(at: context.date.timeIntervalSinceReferenceDate)
        }
      } else {
        dots(at: nil)
      }
    }
    .accessibilityHidden(true)
  }

  private func dots(at t: TimeInterval?) -> some View {
    HStack(spacing: gap) {
      ForEach(0..<3, id: \.self) { index in
        Circle()
          .fill(live ? Palette.fox : Palette.faint.opacity(0.6))
          .frame(width: dot, height: dot)
          .opacity(t.map { Self.opacity(at: $0, index) } ?? 1)
      }
    }
  }

  /// A 1.2 s loop: each dot rises to full and falls back, 0.18 s after the one before.
  private static func opacity(at t: TimeInterval, _ index: Int) -> Double {
    var p = (t / 1.2 - Double(index) * 0.15).truncatingRemainder(dividingBy: 1)
    if p < 0 { p += 1 }
    let rise = p < 0.3 ? p / 0.3 : p < 0.6 ? 1 - (p - 0.3) / 0.3 : 0
    return 0.25 + 0.75 * rise * rise * (3 - 2 * rise)
  }
}

/// The dots on a small capsule pinned to a running mark's corner.
struct TypingBadge: View {
  let live: Bool

  var body: some View {
    RunDots(live: live)
      .padding(.horizontal, 4.5)
      .frame(height: 13)
      .raised(.control, in: Capsule())
      .accessibilityHidden(true)
  }
}

/// A session on Home with what hangs under it. Its mark is its agent's, with the typing badge while
/// its turn runs, the orange dot while something here waits, or how its last turn ended; the title
/// line ends with the plan's ring and step and how long the turn has run, or the time; then its
/// facts. Rows keep two lines, so a row keeps its height as its turn moves; requests are answered
/// on Needs you's card.
struct SessionNodeRow: View, Equatable {
  let node: HomeNode
  let summary: SessionSummary
  let group: HomeGroup
  /// The running turn, from the session's latest page.
  let line: RunLine?
  /// Whether what hangs under it is open.
  let open: Bool
  /// On its project's page: the facts leave out the project and the computer, and while something
  /// here waits, the second line says what in place of them.
  var inProject = false
  /// What waits here, once read.
  var request: OpenRequest?
  /// Only folds or unfolds the node, which the values compared already name.
  let toggle: () -> Void
  @Environment(AppModel.self) private var app

  /// One session's change draws its own row again, not every row on Home.
  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.node == rhs.node && lhs.summary == rhs.summary && lhs.group == rhs.group && lhs.line == rhs.line
      && lhs.open == rhs.open && lhs.inProject == rhs.inProject && lhs.request == rhs.request
  }

  private var host: HostModel { node.host }
  private var live: Bool { host.state.isConnected }
  private var runs: Bool { node.ownRuns }
  private var ending: RowEnding? { RowEnding(summary) }
  private var parent: Bool { !node.children.isEmpty }

  private var isWorktree: Bool { summary.worktree?.isLive == true }
  private var isMuted: Bool {
    NotificationsModel.shared.states[host.id]?.choices.muted.contains(summary.id) == true
  }

  private var nonSwarmSubagents: [SessionSummary] {
    host.nonSwarmSubagents(of: summary, from: node.subagents)
  }

  private var titleBadge: AnyView? {
    let visibleSubagents = nonSwarmSubagents
    guard isWorktree || summary.isBotWork || !visibleSubagents.isEmpty else { return nil }
    let resolvedBot = summary.bot.flatMap { app.resolveBot(for: $0, fallbackHost: host) }
    return AnyView(
      HStack(spacing: 5) {
        if isWorktree {
          Image(icon: .gitFork)
            .font(Typography.icon(13))
            .foregroundStyle(Palette.faint)
            .accessibilityLabel("In a worktree")
        }
        if summary.isBotWork {
          if let botRef = summary.bot {
            BotOriginBadge(
              ref: botRef,
              bot: resolvedBot?.bot,
              botHost: resolvedBot?.host,
              sourceLabel: host.botSourceLabel(for: summary)
            )
          } else {
            Image(icon: .bot)
              .font(Typography.icon(12))
              .foregroundStyle(Palette.ink3)
              .accessibilityLabel("Bot")
          }
        }
        if !visibleSubagents.isEmpty {
          SubagentBadge(host: host, subagents: visibleSubagents)
        }
      }
    )
  }

  private var mutedMark: AnyView? {
    guard isMuted else { return nil }
    return AnyView(
      Image(icon: .bellOff)
        .font(Typography.icon(12.5))
        .foregroundStyle(Palette.faint)
        .accessibilityLabel("Notifications muted")
    )
  }

  var body: some View {
    HomeSessionRow(host: host, summary: summary, hasKids: parent) {
      Row(
        title: Text(summary.shownTitle),
        // Whether there is a time does not change with the clock, only what it says.
        clock: time(at: .now) == nil
          ? nil : RowClock(every: runs && live ? 1 : 30) { time(at: $0) ?? Text(verbatim: "") },
        unread: summary.attention == .unread && ending == nil, pinned: summary.pinnedAt != nil,
        plan: runs && live ? line?.plan : nil,
        badge: titleBadge,
        timeMark: mutedMark,
        lead: { mark },
        trail: { EmptyView() },
        extra: {
          VStack(alignment: .leading, spacing: 0) {
            if inProject && node.needsYou {
              waiting
            } else {
              SessionFacts(
                host: host, summary: summary, folded: parent && !open ? node.children.count : nil, ending: ending?.line,
                inProject: inProject)
            }
          }
        }
      )
    }
    .foldChevron(open: parent ? open : nil, toggle: toggle)
    .treeStub(parent && open)
    .opacity(host.isOffline ? 0.45 : 1)
    .dustAnchor(key: DustKey.session(hostId: host.id, sessionId: summary.id), background: Palette.app)
  }

  private var mark: some View {
    Bubble {
      if let ending {
        ending.mark
      } else {
        summary.mark
      }
    }
    .overlay(alignment: .topTrailing) {
      if node.needsYou { AskDot(ground: Palette.app).offset(x: 3, y: -3) }
    }
    .overlay(alignment: .bottomTrailing) {
      if runs { TypingBadge(live: live).offset(x: 7, y: 4) }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(runs ? Text("Running") : Text(verbatim: host.agentName(summary.agentId)))
  }

  /// "Waiting · Run pnpm test", in place of the facts.
  private var waiting: some View {
    Group {
      if let request {
        Text("Waiting · \(request.headline(computer: host.displayName, folder: summary.projectPath, mono: 13))")
      } else {
        Text("Waiting")
      }
    }
    .font(.footnote)
    .foregroundStyle(Palette.att)
    .lineLimit(1)
    .truncationMode(.tail)
    .padding(.top, 1)
  }

  /// How long the turn has run while it runs; how long ago in Needs you; else the time.
  private func time(at now: Date) -> Text? {
    if runs {
      guard live else { return Text(verbatim: RelativeTime.clock(summary.updatedAt)) }
      guard let started = line?.startedAt else { return nil }
      let seconds = max(0, Int(now.timeIntervalSince1970 - started / 1000))
      return (seconds < 60 ? Text("\(seconds)s") : Text("\(seconds / 60) min")).monospacedDigit()
    }
    if group == .needsYou && live { return Text(verbatim: RelativeTime.short(summary.updatedAt, now: now)) }
    if let resets = ending?.time(now: now) { return resets }
    return Text(verbatim: RelativeTime.clock(summary.updatedAt))
  }

}

/// Home with no session yet: what Kettu does and New session, the computers that are connected
/// with their agents, and three requests to try, each of which fills New session in.
struct HomeEmpty: View {
  @Environment(AppModel.self) private var app

  private static let ideas: [(icon: ImageResource, title: LocalizedStringResource, detail: LocalizedStringResource)] = [
    (.bug, "Find and fix a failing test", "Runs the suite and proposes a fix"),
    (.book, "Explain how a project is laid out", "Reads the code and writes a short tour"),
    (.pr, "Review my open pull request", "Reads the diff and lists what to change"),
  ]

  private var ready: [HostModel] { app.hosts.filter { $0.state.isConnected } }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(
        "Give an agent on one of your computers something to do. It works there while you are away, and Tutti tells you when it needs you."
      )
      .font(Typography.scaled(15, relativeTo: .subheadline))
      .foregroundStyle(Palette.ink2)
      .lineSpacing(3)
      Button {
        app.startNewSession()
      } label: {
        Label {
          Text("New session")
        } icon: {
          Image(icon: .newSession).imageScale(.medium).font(Typography.icon(18))
        }
        .padding(.leading, -1)
        .padding(.trailing, 2)
        .frame(minHeight: 40)
      }
      .buttonStyle(.primary(.regular))
    }
    .padding(.horizontal, 20)
    .padding(.top, 10)

    if !ready.isEmpty {
      SectionTitle("Ready", count: ready.count).padding(.top, 6)
      ForEach(ready) { host in computer(host) }
    }

    SectionTitle("Try asking")
    ForEach(Self.ideas, id: \.title.key) { idea in
      Button {
        app.startNewSession(NewSessionTarget(draft: String(shown: idea.title)))
      } label: {
        Row(title: Text(idea.title.shown).fontWeight(.regular), note: Text(idea.detail.shown)) {
          Bubble { Image(icon: idea.icon).font(Typography.icon(16)).foregroundStyle(Palette.ink3) }
        } trail: {
          // Fills New session in, the way it points.
          Image(icon: .arrowUp).font(Typography.icon(16)).rotationEffect(.degrees(-45)).foregroundStyle(Palette.faint)
        }
      }
      .buttonStyle(RowPressStyle())
    }
  }

  private func computer(_ host: HostModel) -> some View {
    let projects = host.projects.count
    return Button {
      app.startNewSession(NewSessionTarget(hostId: host.id))
    } label: {
      Row(title: Text(verbatim: host.displayName)) {
        Bubble { HostIcon(host.info, size: 15, relativeTo: .footnote).foregroundStyle(Palette.ink) }
      } trail: {
        EmptyView()
      } extra: {
        HStack(spacing: 10) {
          HStack(spacing: 6) {
            ConnectionMark(signal: host.signal, size: 7)
            Text(verbatim: host.homeConnection)
          }
          HomeFact(icon: .folder, text: Text("\(projects) projects"), color: Palette.ink3)
          Spacer(minLength: 0)
        }
        .font(Typography.facts)
        .foregroundStyle(Palette.ink3)
        .lineLimit(1)
      }
      .overlay(alignment: .topTrailing) {
        HStack(spacing: 4) {
          ForEach(host.agents.menuAgents.prefix(4)) { agent in AgentMark(agent.id, size: 15) }
        }
        .padding(.trailing, 20)
        .padding(.top, 12)
      }
    }
    .buttonStyle(RowPressStyle())
  }
}
