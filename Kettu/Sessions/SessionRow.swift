import KettuKit
import SwiftUI

/// A session in a list: its agent's mark on a disc, or the dot matrix while a turn runs; the title
/// (with an optional `SubagentBadge`) and the time, what state it is in when that says something,
/// then its facts.
struct SessionRow: View {
  let host: HostModel
  let summary: SessionSummary
  /// Every unarchived sub-agent under this session, at any depth, rendered as a tappable `SubagentBadge`.
  var subagents: [SessionSummary] = []
  /// Number of folded child sub-sessions under this row when collapsed in a sidebar.
  var foldedChildren: Int? = nil
  /// Whether child sub-sessions are unfolded; nil when the session has no child sub-sessions.
  var childrenOpen: Bool? = nil
  /// Toggles folding of child sub-sessions in the sidebar.
  var toggleChildren: (() -> Void)? = nil
  /// In the sidebar, where the system insets the row itself.
  var compact = false

  private var waiting: Bool { summary.attention == .permission || subagents.contains(where: \.waits) }
  private var failed: Bool { summary.attention == .error }
  private var running: Bool { (summary.status.isRunning || subagents.contains(where: \.working)) && !waiting }

  private var isWorktree: Bool { summary.worktree?.isLive == true }
  private var isMuted: Bool {
    NotificationsModel.shared.states[host.id]?.choices.muted.contains(summary.id) == true
  }

  private var titleBadge: AnyView? {
    guard isWorktree || !subagents.isEmpty else { return nil }
    return AnyView(
      HStack(spacing: 5) {
        if isWorktree {
          Image(icon: .gitFork)
            .font(Typography.icon(13))
            .foregroundStyle(Palette.faint)
            .accessibilityLabel("In a worktree")
        }
        if !subagents.isEmpty {
          SubagentBadge(host: host, session: summary, subagents: subagents)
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
    Row(
      title: Text(summary.shownTitle),
      time: Text(verbatim: RelativeTime.clock(summary.updatedAt)),
      unread: summary.attention == .unread,
      pinned: summary.pinnedAt != nil,
      detail: detail?.font(.subheadline),
      badge: titleBadge,
      timeMark: mutedMark
    ) {
      Bubble {
        if failed {
          Image(icon: .alertCircle).font(Typography.icon(14)).foregroundStyle(Palette.dangerStrong)
            .accessibilityHidden(true)
        } else if running, host.state.isConnected {
          DotMatrix(phase: .chase, size: 15)
        } else {
          summary.mark
        }
      }
    } trail: {
      if let childrenOpen, let toggleChildren {
        Button(action: toggleChildren) {
          Image(icon: childrenOpen ? .chevronDown : .chevronRight)
            .font(Typography.icon(12, .semibold))
            .foregroundStyle(Palette.faint)
            .frame(width: 24, height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(childrenOpen ? Text("Collapse") : Text("Expand"))
      }
    } extra: {
      SessionFacts(host: host, summary: summary, folded: foldedChildren, compact: compact)
    }
    .padding(.horizontal, compact ? -24 : 0)
    .opacity(host.isOffline ? 0.45 : 1)
    .accessibilityElement(children: subagents.isEmpty && toggleChildren == nil ? .combine : .contain)
  }

  private var detail: Text? {
    if host.isOffline { return Text("Offline · saved copy") }
    if failed { return Text("Failed").foregroundStyle(Palette.dangerStrong) }
    if waiting { return Text("Waiting for you").foregroundStyle(Palette.attDot) }
    if running { return Text("Running") }
    return nil
  }
}

/// A time as a row's right side says it: Now, 4 min, 2 h, Yesterday, then the date.
enum RelativeTime {
  static func short(_ ms: Double, now: Date = .now) -> String {
    let date = Date(timeIntervalSince1970: ms / 1000)
    let seconds = now.timeIntervalSince(date)
    let calendar = Calendar.current
    if seconds < 60 { return String(localized: "Now") }
    if seconds < 3600 { return String(localized: "\(Int(seconds / 60)) min") }
    if calendar.isDateInToday(date) { return String(localized: "\(Int(seconds / 3600)) h") }
    if calendar.isDateInYesterday(date) { return String(localized: "Yesterday") }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }
}

extension View {
}

/// A session row that opens the session.
struct SessionLinkRow: View {
  let host: HostModel
  let summary: SessionSummary

  var body: some View {
    HomeSessionRow(host: host, summary: summary) {
      SessionRow(host: host, summary: summary, subagents: host.allSubagents(of: summary.id))
    }
    .dustAnchor(key: DustKey.session(hostId: host.id, sessionId: summary.id), background: Palette.app)
  }
}

extension View {
  /// Asks before deleting a session, which goes from the host for good.
  func deleteSessionAlert(
    isPresented: Binding<Bool>, host: HostModel, summary: SessionSummary, dust: Bool = false,
    deleted: (() -> Void)? = nil
  ) -> some View {
    alert("Delete this session?", isPresented: isPresented) {
      Button("Delete", role: .destructive) {
        if dust {
          DustCoordinator.shared.deleteSession(host: host, sessionId: summary.id, onFinished: deleted)
        } else {
          host.delete(summary.id)
          deleted?()
        }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(
        "\u{201C}\(summary.title ?? String(localized: "New session"))\u{201D} and its conversation are deleted on \(host.displayName)."
      )
    }
  }
}
