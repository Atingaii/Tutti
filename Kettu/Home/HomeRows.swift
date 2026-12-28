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
  /// The row holds interactive buttons of its own (such as a tree toggle or sub-agent badge), so
  /// taps are handled on the row container without nesting SwiftUI `Button`s.
  var holdsButtons = false
  @ViewBuilder let label: () -> Label
  @Environment(AppModel.self) private var app
  @Environment(\.splitCanDockColumns) private var splitCanDockColumns
  @State private var deleting = false
  @State private var renaming = false
  @State private var archiving: ArchiveAsk?

  var body: some View {
    Group {
      if holdsButtons {
        label()
          .contentShape(Rectangle())
          .onTapGesture(perform: open)
          .accessibilityAction(named: Text("Open"), open)
      } else {
        Button(action: open, label: label)
          .buttonStyle(RowPressStyle())
          .accessibilityElement(children: .combine)
      }
    }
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
        if summary.parentId == nil && !summary.isBotWork && host.state.isConnected {
          SwipeButton(title: Text("Pin"), icon: .pin, color: Palette.usageOrange) {
            app.pinning = PinPickerTarget(subject: .session(host, summary))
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
    app.open(SessionRef(hostId: host.id, sessionId: summary.id), regular: splitCanDockColumns)
  }

  /// Archives the session with what hangs under it, asking first while it or a sub-session still runs.
  private func archiveAll() {
    if let ask = ArchiveAsk(host: host, stopping: summary) {
      archiving = ask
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
    let width = dot * 3 + gap * 2
    LoopDots(
      dots: (0..<3).map { index in
        LoopDots.Dot(
          frame: CGRect(x: Double(index) * (dot + gap) / width, y: 0, width: dot / width, height: dot / width),
          rest: 1, values: [0.25, 1, 0.25, 0.25], times: [0, 0.3, 0.6, 1], shift: 1 - Double(index) * 0.15)
      }, color: live ? Palette.fox : Palette.faint.opacity(0.6), period: 1.2, eased: true, moves: live && !reduceMotion
    )
    .frame(width: width, height: dot)
    .accessibilityHidden(true)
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
