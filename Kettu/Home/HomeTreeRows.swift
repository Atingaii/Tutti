import KettuKit
import SwiftUI

// Session and workflow task child rows shared by Home, ProjectPage, and SessionListView:
// an inline count + chevron toggle on the parent row, quiet vertical tree connectors with rounded
// corners, and compact single-line child rows indented up to two levels.

/// Where a child sits in its parent's flat tree list, for drawing its tree connectors.
struct SessionTreePlace: Equatable {
  let level: Int
  let first: Bool
  let last: Bool
  /// For a second-level child: whether the first-level child it hangs under is the last one.
  let outerLast: Bool
  /// For a first-level child: whether a second-level child hangs directly below it.
  let hasNestedBelow: Bool

  init(_ children: [HomeChild], _ index: Int) {
    let child = children[index]
    level = child.level
    let after = children[(index + 1)...]
    if child.level == 1 {
      first = !children[..<index].contains { $0.level == 1 }
      last = !after.contains { $0.level == 1 }
      outerLast = true
      hasNestedBelow = after.first?.level == 2
    } else {
      first = index == 0 || children[index - 1].level == 1
      last = after.first?.level != 2
      outerLast = !after.contains { $0.level == 1 }
      hasNestedBelow = false
    }
  }
}

/// Column coordinates for a session tree's rails and child indents in a list view.
struct SessionTreeMetrics: Equatable {
  /// X center of the parent row's mark, where the outer tree rail drops from.
  let parentRail: CGFloat
  /// Y where the downward stub starts on an expanded parent row (just below its mark).
  let parentStubTop: CGFloat
  /// Leading inset of a first-level child row (aligned with the parent's title).
  let level1Leading: CGFloat
  /// Extra indent for second-level children (deeper descendants stay capped at level 2).
  let levelStep: CGFloat
  /// Trailing inset matching the enclosing list's rows.
  let trailing: CGFloat
  /// Box width of a child row's mark.
  let markWidth: CGFloat
  /// Minimum height of each child row.
  let rowHeight: CGFloat

  var level2Leading: CGFloat { level1Leading + levelStep }
  var level1Rail: CGFloat { level1Leading + markWidth / 2 }

  func leading(for level: Int) -> CGFloat {
    level <= 1 ? level1Leading : level2Leading
  }

  static func home(_ place: HomeNodePlace) -> Self {
    switch place {
    case .top:
      Self(
        parentRail: HomeSize.edge + HomeSize.mark / 2,
        parentStubTop: 32,
        level1Leading: HomeSize.session,
        levelStep: 22,
        trailing: HomeSize.edge,
        markWidth: 16,
        rowHeight: HomeSize.row
      )
    case .project:
      Self(
        parentRail: HomeSize.session + 9,
        parentStubTop: 31,
        level1Leading: HomeSize.work,
        levelStep: 22,
        trailing: HomeSize.edge,
        markWidth: 16,
        rowHeight: HomeSize.row
      )
    case .underBot:
      Self(
        parentRail: HomeSize.work + 9,
        parentStubTop: 31,
        level1Leading: 100,
        levelStep: 20,
        trailing: HomeSize.edge,
        markWidth: 16,
        rowHeight: HomeSize.row
      )
    }
  }

  static func projectPage(underBot: Bool = false) -> Self {
    let shift: CGFloat = underBot ? 42 : 0
    return Self(
      parentRail: 35 + shift,
      parentStubTop: 43,
      level1Leading: 62 + shift,
      levelStep: 22,
      trailing: 20,
      markWidth: 16,
      rowHeight: 40
    )
  }

  static let sessionList = projectPage(underBot: false)
}

/// Inline count + rotating chevron button on a parent row to fold or unfold its child rows.
struct SessionTreeToggle: View {
  let count: Int
  let open: Bool
  var isTask = false
  let toggle: () -> Void

  var body: some View {
    Button(action: toggle) {
      HStack(spacing: 3) {
        Image(icon: .subsession)
          .font(Typography.icon(11.5))
          .foregroundStyle(Palette.ink3)
        Text(count, format: .number)
          .monospacedDigit()
          .foregroundStyle(Palette.ink2)
        Image(icon: .chevronRight)
          .font(Typography.icon(9.5, .semibold))
          .foregroundStyle(Palette.faint)
          .rotationEffect(.degrees(open ? 90 : 0))
      }
      .font(Typography.scaled(12.5, .medium, relativeTo: .footnote))
      .padding(.leading, 6)
      .padding(.trailing, 5)
      .frame(minHeight: 22)
      .background(Palette.subtle, in: Capsule())
      .contentShape(Rectangle().inset(by: -11))
    }
    .buttonStyle(.borderless)
    .fixedSize()
    .accessibilityLabel(
      isTask
        ? Text("^[\(count) item](inflect: true)")
        : Text("^[\(count) sub-session](inflect: true)")
    )
    .accessibilityValue(open ? Text("Expanded") : Text("Collapsed"))
    .accessibilityHint(open ? Text("Double-tap to collapse") : Text("Double-tap to expand"))
  }
}

extension View {
  /// The start of the vertical tree line below an expanded parent's mark down to the row's bottom edge.
  func sessionTreeStub(_ shown: Bool, metrics: SessionTreeMetrics) -> some View {
    background(alignment: .topLeading) {
      if shown {
        GeometryReader { geo in
          if geo.size.height > metrics.parentStubTop {
            Path { p in
              p.move(to: CGPoint(x: metrics.parentRail, y: metrics.parentStubTop))
              p.addLine(to: CGPoint(x: metrics.parentRail, y: geo.size.height))
            }
            .stroke(Palette.lineStrong, style: StrokeStyle(lineWidth: 1, lineCap: .round))
          }
        }
        .accessibilityHidden(true)
      }
    }
  }
}

/// Tree connector lines behind a single child row: outer vertical continuation, rounded `└` turn on
/// the last sibling, and a downward stub when a first-level child has second-level children below it.
private struct SessionTreeConnector: View {
  let place: SessionTreePlace
  let metrics: SessionTreeMetrics

  var body: some View {
    GeometryReader { geo in
      let armY = geo.size.height / 2
      let corner: CGFloat = 4
      Path { p in
        let outer = metrics.parentRail
        if place.level == 1 {
          let armEnd = max(outer + corner, metrics.level1Leading - 5)
          if place.last {
            p.move(to: CGPoint(x: outer, y: 0))
            p.addLine(to: CGPoint(x: outer, y: max(0, armY - corner)))
            p.addQuadCurve(to: CGPoint(x: outer + corner, y: armY), control: CGPoint(x: outer, y: armY))
            p.addLine(to: CGPoint(x: armEnd, y: armY))
          } else {
            p.move(to: CGPoint(x: outer, y: 0))
            p.addLine(to: CGPoint(x: outer, y: geo.size.height))
            p.move(to: CGPoint(x: outer, y: armY))
            p.addLine(to: CGPoint(x: armEnd, y: armY))
          }
          if place.hasNestedBelow {
            let stubTop = armY + metrics.markWidth / 2 + 2
            if geo.size.height > stubTop {
              p.move(to: CGPoint(x: metrics.level1Rail, y: stubTop))
              p.addLine(to: CGPoint(x: metrics.level1Rail, y: geo.size.height))
            }
          }
        } else {
          if !place.outerLast {
            p.move(to: CGPoint(x: outer, y: 0))
            p.addLine(to: CGPoint(x: outer, y: geo.size.height))
          }
          let inner = metrics.level1Rail
          let armEnd = max(inner + corner, metrics.level2Leading - 5)
          if place.last {
            p.move(to: CGPoint(x: inner, y: 0))
            p.addLine(to: CGPoint(x: inner, y: max(0, armY - corner)))
            p.addQuadCurve(to: CGPoint(x: inner + corner, y: armY), control: CGPoint(x: inner, y: armY))
            p.addLine(to: CGPoint(x: armEnd, y: armY))
          } else {
            p.move(to: CGPoint(x: inner, y: 0))
            p.addLine(to: CGPoint(x: inner, y: geo.size.height))
            p.move(to: CGPoint(x: inner, y: armY))
            p.addLine(to: CGPoint(x: armEnd, y: armY))
          }
        }
      }
      .stroke(Palette.lineStrong, style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
    }
    .accessibilityHidden(true)
  }
}

/// One indented child row under an expanded session or workflow task: a sub-session or a started
/// workflow step, with its own mark, title, sub-agent count, status, menu, and swipe actions.
struct HomeChildRow: View {
  let node: HomeNode
  let child: HomeChild
  let place: SessionTreePlace
  let metrics: SessionTreeMetrics
  let run: RunLine?
  var selected = false
  @Environment(AppModel.self) private var app
  @Environment(\.splitCanDockColumns) private var splitCanDockColumns

  private var host: HostModel { node.host }

  var body: some View {
    switch child.kind {
    case .session(let summary):
      HomeSessionRow(
        host: host,
        summary: summary,
        hasKids: false,
        holdsButtons: !child.allSubagents.isEmpty
      ) {
        rowContent
      }
      .dustAnchor(key: DustKey.session(hostId: host.id, sessionId: summary.id), background: Palette.app)
    case .step(_, let session):
      if let session {
        HomeSessionRow(
          host: host,
          summary: session,
          swipes: false,
          hasKids: false,
          holdsButtons: !child.allSubagents.isEmpty
        ) {
          rowContent
        }
      } else {
        Button(action: openStep) { rowContent }
          .buttonStyle(RowPressStyle())
          .accessibilityElement(children: .combine)
      }
    }
  }

  private var rowContent: some View {
    HStack(spacing: 8) {
      mark.frame(width: metrics.markWidth, height: metrics.markWidth)
      HStack(spacing: 5) {
        Text(verbatim: title)
          .font(Typography.scaled(15, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        if let roundTag {
          Text(verbatim: roundTag)
            .font(Typography.scaled(12, .medium, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .monospacedDigit()
            .fixedSize()
        }
        if muted {
          Image(icon: .bellOff)
            .font(Typography.icon(12))
            .foregroundStyle(Palette.faint)
            .accessibilityLabel("Notifications muted")
        }
      }
      Spacer(minLength: 8)
      if let summary = child.session, !child.allSubagents.isEmpty {
        SubagentBadge(host: host, session: summary, subagents: child.allSubagents).fixedSize()
      }
      HomeRowEndView(HomeRowEnd.of(child, host: host, run: run))
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .frame(minHeight: metrics.rowHeight)
    .padding(.leading, metrics.leading(for: place.level))
    .padding(.trailing, metrics.trailing)
    .grayscale(host.isOffline ? 1 : 0)
    .opacity(host.isOffline ? 0.62 : 1)
    .background {
      if selected {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .fill(Palette.selected)
          .padding(.leading, max(6, metrics.leading(for: place.level) - 8))
          .padding(.trailing, 6)
      }
    }
    .background {
      SessionTreeConnector(place: place, metrics: metrics)
    }
    .contentShape(Rectangle())
  }

  @ViewBuilder private var mark: some View {
    switch child.kind {
    case .session(let summary):
      AgentMark(summary.agentId, size: 15)
    case .step(let step, let session):
      if let agentId = session?.agentId ?? step.agentId {
        AgentMark(agentId, size: 15)
      } else {
        Image(icon: .user)
          .font(Typography.icon(13.5))
          .foregroundStyle(Palette.ink3)
      }
    }
  }

  private var title: String {
    switch child.kind {
    case .session(let summary):
      summary.shownTitle
    case .step(let step, let session):
      session?.task?.resolvedStepTitle(stepName: step.name, sessionTitle: session?.title) ?? step.name
    }
  }

  private var roundTag: String? {
    if case .step(let step, _) = child.kind, step.rounds > 1 {
      return "R\(step.rounds)"
    }
    return nil
  }

  private var muted: Bool {
    guard let id = child.session?.id else { return false }
    return NotificationsModel.shared.states[host.id]?.choices.muted.contains(id) == true
  }

  private func openStep() {
    if let sessionId = child.sessionId {
      app.open(SessionRef(hostId: host.id, sessionId: sessionId), regular: splitCanDockColumns)
    } else if let task = node.task {
      app.open(TaskRef(hostId: host.id, taskId: task.id))
    }
  }
}
