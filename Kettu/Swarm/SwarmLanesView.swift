import KettuKit
import SwiftUI

/// Member lanes timeline card for the Swarm panel:
/// - Responsive name column: 48 pt avatar-only (<= 520 pt), 180 pt name+model (521..<700 pt),
///   200 pt name+state tag+model (>= 700 pt).
/// - 48 pt lane rows, 6 pt rounded blocks, dashed Bezier hand-off curves, time ticks & "now" edge.
/// - Tapping a waiting block opens inline Approve / Reject; tapping any other block opens a
///   high-contrast tooltip with full title, summary bullets, and "Show messages".
struct SwarmLanesView: View {
  let title: String
  let lanes: SwarmLanesResult
  /// What each member runs, by its id.
  let models: [String: RanModel]
  let spanMs: Double
  let availableWidth: CGFloat
  let focusMemberId: String?
  @Binding var openedTaskId: String?
  let onApprove: (SwarmLaneTask) -> Void
  let onReject: (SwarmLaneTask) -> Void
  let onShowMessages: (SwarmLaneTask) -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private static let rowHeight: CGFloat = 48
  private static let blockVerticalInset: CGFloat = 10
  private static let minTitleBlockWidth: CGFloat = 64
  private static let tickStepsMinutes: [Double] = [1, 5, 10, 15, 30, 60, 120, 180, 360, 720, 1440]

  private enum ColumnLayout {
    case compact  // <= 520 pt: 48 pt avatars only
    case medium  // 521..<700 pt: 180 pt name + model, no state tag
    case wide  // >= 700 pt: 200 pt name + state tag + model

    var nameColumnWidth: CGFloat {
      switch self {
      case .compact: 48
      case .medium: 180
      case .wide: 200
      }
    }
  }

  /// Room for the source before a model's name.
  private var nameColumnWidth: CGFloat {
    let named = layout != .compact && models.values.contains { $0.title.origin != nil }
    return layout.nameColumnWidth + (named ? 58 : 0)
  }

  private var layout: ColumnLayout {
    if availableWidth >= 700 { return .wide }
    if availableWidth > 520 { return .medium }
    return .compact
  }

  private var windowStart: Double {
    lanes.now - spanMs
  }

  private var visibleTasks: [SwarmLaneTask] {
    lanes.tasks.filter { ($0.end ?? lanes.now) > windowStart }
  }

  private var tickAgosMs: [Double] {
    let spanMin = spanMs / SwarmTimeline.minuteMs
    let stepMin =
      Self.tickStepsMinutes.first { spanMin / $0 <= 6 }
      ?? ceil(spanMin / (6 * 1440)) * 1440
    let stepMs = stepMin * SwarmTimeline.minuteMs
    var out: [Double] = []
    var ago = spanMs - stepMs
    while ago > 0.5 {
      out.append(ago)
      ago -= stepMs
    }
    return out
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    VStack(spacing: 0) {
      headerBar
      Rectangle()
        .fill(SwarmPalette.laneLine)
        .frame(height: 0.5)
      lanesBody
    }
    .background(SwarmPalette.lanesCard, in: shape)
    .overlay(shape.strokeBorder(SwarmPalette.laneLine, lineWidth: 0.5))
    .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
  }

  // MARK: - Header

  private var headerBar: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 10) {
        Text(verbatim: title)
          .font(Typography.scaled(13.5, .medium, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
          .truncationMode(.tail)

        if layout != .compact {
          summaryBadges
        }

        Spacer(minLength: 6)

        Text("Last \(Self.formatMinutes(spanMs))")
          .font(Typography.scaled(12, .medium, relativeTo: .caption).monospacedDigit())
          .foregroundStyle(Palette.ink2)
          .padding(.horizontal, 8)
          .padding(.vertical, 2.5)
          .background(SwarmPalette.laneFill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
          .fixedSize()
      }

      if layout == .compact {
        summaryBadges
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
  }

  private var summaryBadges: some View {
    HStack(spacing: 12) {
      if lanes.workingCount > 0 {
        HStack(spacing: 5) {
          Circle()
            .fill(SwarmPalette.laneRunFg)
            .frame(width: 6, height: 6)
          Text("\(lanes.workingCount) running")
            .foregroundStyle(Palette.ink3)
        }
      }
      if lanes.needsYouCount > 0 {
        HStack(spacing: 5) {
          SwarmPulseDot(color: SwarmPalette.laneWarnFg)
          Text(SwarmHeaderChip.needsYouLabel(lanes.needsYouCount))
            .foregroundStyle(SwarmPalette.laneWarnFg)
        }
      }
      if lanes.workingCount == 0 && lanes.needsYouCount == 0 {
        HStack(spacing: 5) {
          Circle()
            .fill(SwarmPalette.laneDoneDot)
            .frame(width: 6, height: 6)
          Text("Done")
            .foregroundStyle(Palette.ink3)
        }
      }
    }
    .font(Typography.scaled(12, relativeTo: .caption).monospacedDigit())
    .lineLimit(1)
    .fixedSize()
  }

  // MARK: - Lanes Body

  private var lanesBody: some View {
    let totalHeight = max(Self.rowHeight, CGFloat(lanes.agents.count) * Self.rowHeight)
    return HStack(alignment: .top, spacing: 0) {
      // Name / mark column
      VStack(spacing: 0) {
        ForEach(lanes.agents) { agent in
          agentLabelRow(agent)
            .frame(width: nameColumnWidth, height: Self.rowHeight)
        }
      }
      .padding(.top, 26)
      .padding(.bottom, 12)

      // Timeline track
      GeometryReader { geo in
        let trackWidth = max(1, geo.size.width)
        ZStack(alignment: .topLeading) {
          // Time axis ticks & "now" pill sitting above the lane grid
          timeAxisLabels(trackWidth: trackWidth)

          // Lane rows grid + blocks + hand-off curves
          ZStack(alignment: .topLeading) {
            laneGrid(trackWidth: trackWidth, totalHeight: totalHeight)

            ZStack(alignment: .topLeading) {
              handoffCurvesCanvas(trackWidth: trackWidth, totalHeight: totalHeight)
                .allowsHitTesting(false)

              ForEach(Array(lanes.agents.enumerated()), id: \.element.id) { index, agent in
                let faded = focusMemberId != nil && focusMemberId != agent.id
                let agentTasks = visibleTasks.filter { $0.agentId == agent.id }
                ZStack(alignment: .topLeading) {
                  ForEach(agentTasks) { task in
                    taskBlock(task, agent: agent, trackWidth: trackWidth)
                  }
                }
                .frame(width: trackWidth, height: Self.rowHeight, alignment: .topLeading)
                .offset(y: CGFloat(index) * Self.rowHeight)
                .opacity(faded ? 0.4 : 1)
                .animation(.easeOut(duration: 0.22), value: faded)
              }
            }
            .frame(width: trackWidth, height: totalHeight, alignment: .topLeading)
            .clipped()
            .mask(
              LinearGradient(
                stops: [
                  .init(color: .clear, location: 0),
                  .init(color: .black, location: min(0.14, 28 / trackWidth)),
                  .init(color: .black, location: 1),
                ],
                startPoint: .leading,
                endPoint: .trailing
              )
            )
          }
          .offset(y: 26)
        }
      }
      .frame(height: totalHeight + 38)
      .padding(.trailing, 14)
    }
  }

  // MARK: - Agent Column Row

  private func agentLabelRow(_ agent: SwarmLaneAgent) -> some View {
    let activeTask = lanes.tasks.first {
      $0.agentId == agent.id && ($0.status == .running || $0.status == .waiting)
    }
    let faded = focusMemberId != nil && focusMemberId != agent.id

    return HStack(spacing: 10) {
      SwarmMemberMark(name: agent.name, colorKey: agent.colorKey, size: 24)
      if layout != .compact {
        VStack(alignment: .leading, spacing: 1) {
          HStack(spacing: 6) {
            Text(verbatim: agent.name)
              .font(Typography.scaled(13, .medium, relativeTo: .footnote))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
              .truncationMode(.tail)

            if layout == .wide, activeTask?.status != .running {
              let isWaiting = activeTask?.status == .waiting
              Text(isWaiting ? "Needs you" : "Idle")
                .font(Typography.scaled(11, .medium, relativeTo: .caption2))
                .foregroundStyle(isWaiting ? SwarmPalette.laneWarnFg : Palette.ink2)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(
                  isWaiting ? SwarmPalette.laneWarnBg : SwarmPalette.laneFill,
                  in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                )
                .fixedSize()
            }
          }
          if let model = models[agent.id] {
            OriginLead(origin: model.title.origin, quiet: Palette.ink3) { _ in
              Text(verbatim: model.title.name).foregroundStyle(Palette.ink2)
            }
            .font(Typography.scaled(12, relativeTo: .caption))
            .lineLimit(1)
            .truncationMode(.tail)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: model.words))
          }
        }
        Spacer(minLength: 0)
      }
    }
    .padding(.leading, layout == .compact ? 12 : 14)
    .padding(.trailing, layout == .compact ? 12 : 10)
    .opacity(faded ? 0.4 : 1)
    .animation(.easeOut(duration: 0.22), value: faded)
  }

  // MARK: - Time Axis & Grid

  private func timeAxisLabels(trackWidth: CGFloat) -> some View {
    ZStack(alignment: .topLeading) {
      ForEach(tickAgosMs, id: \.self) { ago in
        let fraction = 1 - (ago / spanMs)
        let xPos = CGFloat(fraction) * trackWidth
        Text(verbatim: "\u{2212}\(Self.formatMinutes(ago))")
          .font(Typography.scaled(11, relativeTo: .caption2).monospacedDigit())
          .foregroundStyle(Palette.faint)
          .fixedSize()
          .position(x: xPos, y: 12)
      }

      Text("now")
        .font(Typography.scaled(10, .medium, relativeTo: .caption2))
        .foregroundStyle(SwarmPalette.laneRunFg)
        .padding(.horizontal, 5)
        .padding(.vertical, 1)
        .background(SwarmPalette.laneRunBg, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        .fixedSize()
        .frame(width: trackWidth, height: 20, alignment: .trailing)
        .offset(y: 2)
    }
    .frame(width: trackWidth, height: 22, alignment: .topLeading)
    .accessibilityHidden(true)
  }

  private func laneGrid(trackWidth: CGFloat, totalHeight: CGFloat) -> some View {
    Canvas { context, size in
      // Horizontal lane separators
      for row in 1...max(1, lanes.agents.count) {
        let y = CGFloat(row) * Self.rowHeight - 0.5
        var line = Path()
        line.move(to: CGPoint(x: 0, y: y))
        line.addLine(to: CGPoint(x: size.width, y: y))
        context.stroke(line, with: .color(SwarmPalette.laneLine), lineWidth: 0.5)
      }
      // Dashed vertical time gridlines
      for ago in tickAgosMs {
        let x = CGFloat(1 - (ago / spanMs)) * size.width
        var line = Path()
        line.move(to: CGPoint(x: x, y: 0))
        line.addLine(to: CGPoint(x: x, y: size.height))
        context.stroke(
          line,
          with: .color(SwarmPalette.laneLine),
          style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
      }
    }
    .frame(width: trackWidth, height: totalHeight)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }

  // MARK: - Handoff Curves

  private func handoffCurvesCanvas(trackWidth: CGFloat, totalHeight: CGFloat) -> some View {
    let rowIndexByAgent = Dictionary(
      lanes.agents.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
    let taskById = Dictionary(lanes.tasks.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })

    return Canvas { context, _ in
      for task in visibleTasks where !task.handoffTo.isEmpty {
        guard let row1 = rowIndexByAgent[task.agentId] else { continue }
        let x1 = xPosition(for: task.end ?? lanes.now, trackWidth: trackWidth)
        let y1 = CGFloat(row1) * Self.rowHeight + Self.rowHeight / 2

        for targetId in task.handoffTo {
          guard let next = taskById[targetId], let row2 = rowIndexByAgent[next.agentId] else { continue }
          let x2 = xPosition(for: next.start, trackWidth: trackWidth)
          let y2 = CGFloat(row2) * Self.rowHeight + Self.rowHeight / 2
          let bend = max(18, abs(x2 - x1) / 2)

          var path = Path()
          path.move(to: CGPoint(x: x1, y: y1))
          path.addCurve(
            to: CGPoint(x: x2, y: y2),
            control1: CGPoint(x: x1 + bend, y: y1),
            control2: CGPoint(x: x2 - bend, y: y2))

          let strokeColor = next.status == .running ? SwarmPalette.laneRunEdge : SwarmPalette.laneRail
          context.stroke(
            path,
            with: .color(strokeColor),
            style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        }
      }
    }
    .frame(width: trackWidth, height: totalHeight)
    .accessibilityHidden(true)
  }

  // MARK: - Task Blocks & Popovers

  private func xPosition(for timestampMs: Double, trackWidth: CGFloat) -> CGFloat {
    CGFloat((timestampMs - windowStart) / spanMs) * trackWidth
  }

  private func taskBlock(_ task: SwarmLaneTask, agent: SwarmLaneAgent, trackWidth: CGFloat) -> some View {
    let endTs = task.end ?? lanes.now
    let rawStartX = xPosition(for: task.start, trackWidth: trackWidth)
    let rawEndX = min(trackWidth, xPosition(for: endTs, trackWidth: trackWidth))
    let minWidth: CGFloat = (task.status == .running || task.status == .waiting) ? 2 : 6

    // Visible portion inside the track (excluding left overflow before windowStart)
    let visibleStartX = max(0, rawStartX)
    let visibleWidth = max(minWidth, rawEndX - visibleStartX)
    let showTitle = visibleWidth >= Self.minTitleBlockWidth
    let cutLeadingPadding: CGFloat = (task.end == nil && rawStartX < 0) ? 14 : 8

    let isOpen = Binding<Bool>(
      get: { openedTaskId == task.id },
      set: { isPresented in
        if isPresented {
          openedTaskId = task.id
        } else if openedTaskId == task.id {
          openedTaskId = nil
        }
      }
    )

    let blockHeight = Self.rowHeight - Self.blockVerticalInset * 2
    let blockShape = RoundedRectangle(cornerRadius: 6, style: .continuous)

    return Button {
      openedTaskId = (openedTaskId == task.id) ? nil : task.id
    } label: {
      ZStack(alignment: .leading) {
        blockShape.fill(blockBackground(for: task.status))

        if task.status == .running {
          if !reduceMotion {
            SwarmBlockShimmer()
              .clipShape(blockShape)
          }
          // Right "now" edge accent bar
          HStack(spacing: 0) {
            Spacer(minLength: 0)
            Rectangle()
              .fill(SwarmPalette.laneRunEdge)
              .frame(width: 2)
          }
          .clipShape(blockShape)
        }

        if showTitle {
          let trailingPad: CGFloat = (task.status == .waiting && visibleWidth >= 120) ? 84 : 8
          Text(verbatim: task.title)
            .font(Typography.scaled(12, .medium, relativeTo: .caption))
            .foregroundStyle(blockForeground(for: task.status))
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.leading, cutLeadingPadding)
            .padding(.trailing, trailingPad)
        }

        if task.status == .waiting && visibleWidth >= 26 {
          HStack(spacing: 0) {
            Spacer(minLength: 0)
            waitingFlag(compact: visibleWidth < 92)
              .padding(.trailing, 4)
          }
        }
      }
      .frame(width: visibleWidth, height: blockHeight)
      .contentShape(blockShape)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(blockAccessibilityLabel(task, agent: agent, endTs: endTs))
    .popover(isPresented: isOpen, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
      if task.status == .waiting {
        approvalPopover(task)
          .presentationCompactAdaptation(.popover)
      } else {
        detailsTooltip(task, agent: agent, endTs: endTs)
          .presentationCompactAdaptation(.popover)
      }
    }
    .padding(.leading, visibleStartX)
    .padding(.top, Self.blockVerticalInset)
    .zIndex(task.status == .waiting ? 2 : 1)
  }

  private func waitingFlag(compact: Bool) -> some View {
    HStack(spacing: 3) {
      SwarmTriangleMark()
        .fill(SwarmPalette.laneWarnFg)
        .frame(width: 8, height: 7)
      if !compact {
        Text("Needs you")
          .font(Typography.scaled(11, .medium, relativeTo: .caption2))
          .foregroundStyle(SwarmPalette.laneWarnFg)
      }
    }
    .padding(.horizontal, compact ? 4 : 6)
    .frame(height: 18)
    .background(SwarmPalette.lanesCard, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
    .accessibilityHidden(true)
  }

  private func approvalPopover(_ task: SwarmLaneTask) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      if let subject = task.approval?.subject {
        subjectTitle(subject)
          .font(Typography.scaled(13.5, .medium, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
          .fixedSize(horizontal: false, vertical: true)
        AskSubject(subject: subject, indent: 0)
        if let reason = subject.reason { AskFact(icon: .shield, text: Text("Why it asks: \(reason)"), lines: 4) }
        AgentWords(words: subject.agentWords)
      } else {
        Text(verbatim: task.title)
          .font(Typography.scaled(13.5, .medium, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
          .fixedSize(horizontal: false, vertical: true)
      }

      HStack(spacing: 8) {
        Spacer(minLength: 0)
        Button("Reject") {
          openedTaskId = nil
          onReject(task)
        }
        .buttonStyle(KettuButtonStyle(kind: .deny, size: .small))

        // Without an answer that approves from here, approving opens the member's session instead.
        if task.approval?.approveOptionId != nil {
          Button("Approve") {
            openedTaskId = nil
            onApprove(task)
          }
          .buttonStyle(KettuButtonStyle(kind: .allow, size: .small))
        } else {
          Button("Open request") {
            openedTaskId = nil
            onApprove(task)
          }
          .buttonStyle(KettuButtonStyle(kind: .secondary, size: .small))
        }
      }
      .padding(.top, 6)
    }
    .padding(14)
    .frame(width: 276, alignment: .leading)
    .background(Palette.card)
  }

  /// What kind of thing it asks for, in Kettu's words; a tool by its name.
  private func subjectTitle(_ subject: AskedSubject) -> Text {
    switch subject.kind {
    case .command: Text("Run a command")
    case .file, .address, .input: Text(verbatim: subject.agentTitle ?? String(localized: "Approval requested"))
    }
  }

  private func detailsTooltip(_ task: SwarmLaneTask, agent: SwarmLaneAgent, endTs: Double) -> some View {
    let duration = Self.formatMinutes(endTs - task.start)
    return VStack(alignment: .leading, spacing: 5) {
      Text(verbatim: "\(agent.name) · \(Self.statusLabel(task.status)) · \(duration)")
        .font(Typography.scaled(11.5, relativeTo: .caption2).monospacedDigit())
        .foregroundStyle(SwarmPalette.tooltipMuted)
        .lineLimit(1)

      Text(verbatim: task.title)
        .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
        .foregroundStyle(SwarmPalette.tooltipTitle)
        .fixedSize(horizontal: false, vertical: true)

      if let summary = task.summary, !summary.isEmpty {
        VStack(alignment: .leading, spacing: 3) {
          ForEach(Array(summary.enumerated()), id: \.offset) { _, line in
            HStack(alignment: .top, spacing: 6) {
              Circle()
                .fill(SwarmPalette.tooltipMuted)
                .frame(width: 3.5, height: 3.5)
                .padding(.top, 6)
              Text(verbatim: line)
                .font(Typography.scaled(12, relativeTo: .caption))
                .foregroundStyle(SwarmPalette.tooltipBody)
                .fixedSize(horizontal: false, vertical: true)
            }
          }
        }
        .padding(.top, 1)
      }

      Button {
        openedTaskId = nil
        onShowMessages(task)
      } label: {
        Text("Show messages")
          .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
          .foregroundStyle(SwarmPalette.tooltipTitle)
          .underline(true, color: SwarmPalette.tooltipUnderline)
          .padding(.top, 2)
      }
      .buttonStyle(.plain)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .frame(minWidth: 180, maxWidth: 248, alignment: .leading)
    .background(SwarmPalette.tooltipBg)
    .presentationBackground(SwarmPalette.tooltipBg)
  }

  // MARK: - Formatting & Colors

  private func blockBackground(for status: SwarmLaneTaskStatus) -> Color {
    switch status {
    case .done: SwarmPalette.laneDoneBg
    case .running: SwarmPalette.laneRunBg
    case .waiting: SwarmPalette.laneWarnBg
    case .failed: SwarmPalette.laneDangerBg
    }
  }

  private func blockForeground(for status: SwarmLaneTaskStatus) -> Color {
    switch status {
    case .done: Palette.ink2
    case .running: SwarmPalette.laneRunFg
    case .waiting: SwarmPalette.laneWarnFg
    case .failed: SwarmPalette.laneDangerFg
    }
  }

  private static func statusLabel(_ status: SwarmLaneTaskStatus) -> String {
    switch status {
    case .done: String(localized: "Done")
    case .running: String(localized: "Running")
    case .waiting: String(localized: "Needs you")
    case .failed: String(localized: "Stalled")
    }
  }

  private func blockAccessibilityLabel(_ task: SwarmLaneTask, agent: SwarmLaneAgent, endTs: Double) -> String {
    let duration = Self.formatMinutes(endTs - task.start)
    return "\(agent.name): \(task.title), \(Self.statusLabel(task.status)), \(duration)"
  }

  static func formatMinutes(_ ms: Double) -> String {
    let m = max(0, Int((ms / SwarmTimeline.minuteMs).rounded()))
    if m < 60 { return "\(m)m" }
    let h = m / 60
    let remM = m % 60
    if h < 24 { return remM > 0 ? "\(h)h \(remM)m" : "\(h)h" }
    let d = h / 24
    let remH = h % 24
    return remH > 0 ? "\(d)d \(remH)h" : "\(d)d"
  }
}

private nonisolated struct SwarmTriangleMark: Shape {
  func path(in rect: CGRect) -> Path {
    var path = Path()
    path.move(to: CGPoint(x: rect.midX, y: rect.minY))
    path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
    path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
    path.closeSubpath()
    return path
  }
}

private struct SwarmPulseDot: View {
  let color: Color
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var dimmed = false

  var body: some View {
    Circle()
      .fill(color)
      .frame(width: 6, height: 6)
      .opacity(dimmed ? 0.45 : 1)
      .onAppear {
        guard !reduceMotion else { return }
        withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) {
          dimmed = true
        }
      }
  }
}

private struct SwarmBlockShimmer: View {
  @State private var phase: CGFloat = -1

  var body: some View {
    GeometryReader { geo in
      LinearGradient(
        colors: [.clear, .white.opacity(0.28), .clear],
        startPoint: .leading,
        endPoint: .trailing
      )
      .frame(width: max(40, geo.size.width * 0.5))
      .offset(x: phase * geo.size.width)
      .onAppear {
        withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: false)) {
          phase = 1.5
        }
      }
    }
    .allowsHitTesting(false)
  }
}
