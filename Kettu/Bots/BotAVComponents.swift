import KettuKit
import SwiftUI

// MARK: - Bot A·V Profile Header (Desktop 12-08 Layout)

/// Centered Bot profile header shared by `BotPage` and `BotColumnSheet`:
/// 64pt avatar, Name + `@handle`, live status line with host name, and first sentence of `ROLE.md`.
struct BotAVProfileHeader: View {
  let host: HostModel
  let bot: BotView
  let waitingCount: Int
  let activeCount: Int
  var compact: Bool = false

  private var online: Bool { host.state.isConnected }

  var body: some View {
    let sentence = BotDisplay.roleFirstSentence(for: bot)
    VStack(spacing: compact ? 8 : 10) {
      BotAvatarView(
        avatar: bot.avatar,
        size: compact ? 54 : 64,
        status: bot.status,
        unread: false,
        isPrivate: bot.isPrivate,
        offline: !online,
        host: host,
        botId: bot.id,
        fallbackName: bot.name,
        ground: Palette.app
      )
      .saturation(bot.paused ? 0 : 1)
      .opacity(bot.paused || !online ? 0.78 : 1)
      .shadow(color: .black.opacity(0.06), radius: 6, y: 2)

      VStack(spacing: 4) {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text(verbatim: bot.name)
            .font(Typography.scaled(compact ? 18 : 20, .semibold, relativeTo: .title3))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          if !bot.handle.isEmpty {
            Text(verbatim: "@\(bot.handle)")
              .font(Typography.mono(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
        }

        statusLine

        if !sentence.isEmpty {
          Text(verbatim: sentence)
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink2)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .frame(maxWidth: 320)
            .padding(.top, 2)
        }
      }
    }
    .frame(maxWidth: .infinity)
    .padding(.horizontal, 16)
    .padding(.top, compact ? 6 : 10)
    .padding(.bottom, compact ? 6 : 10)
  }

  private var statusLine: some View {
    HStack(spacing: 5) {
      if !online {
        Image(icon: .wifiOff)
          .font(Typography.icon(11.5, .medium))
          .foregroundStyle(Palette.warning)
        Text("Offline · \(host.displayName)")
          .foregroundStyle(Palette.warning)
      } else if bot.paused {
        Image(icon: .pause)
          .font(Typography.icon(11, .semibold))
          .foregroundStyle(Palette.ink3)
        Text("Paused · \(host.displayName)")
          .foregroundStyle(Palette.ink3)
      } else if waitingCount > 0 {
        Circle()
          .fill(Palette.attDot)
          .frame(width: 6.5, height: 6.5)
        if activeCount > 0 {
          Text("Waiting for you · Working on \(activeCount) · \(host.displayName)")
            .foregroundStyle(Palette.att)
        } else {
          Text("Waiting for you · \(host.displayName)")
            .foregroundStyle(Palette.att)
        }
      } else if activeCount > 0 {
        DotMatrix(phase: .chase, size: 10, tint: Palette.fox)
        Text("Working on \(activeCount) · \(host.displayName)")
          .foregroundStyle(Palette.ink2)
      } else {
        Circle()
          .fill(Palette.online)
          .frame(width: 6.5, height: 6.5)
        Text("Idle · \(host.displayName)")
          .foregroundStyle(Palette.ink2)
      }
    }
    .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
    .lineLimit(1)
  }
}

// MARK: - Bot A·V Segmented Bar (Tasks | Memory | Files)

/// Button style that tracks pressed state without blocking taps or outer list scrolling.
private struct BotAVSegmentButtonStyle: ButtonStyle {
  let onPressedChanged: (Bool) -> Void

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .onChange(of: configuration.isPressed) { _, pressed in
        onPressedChanged(pressed)
      }
  }
}

/// Full-width segmented switcher with fox-orange counts ONLY for items waiting on you
/// (waiting tasks on `Tasks`, pending memory proposals on `Memory`; never a badge on `Files`).
///
/// The sliding thumb animation stays isolated inside this control instead of wrapping `selection`
/// updates in `withAnimation`, so switching tabs never leaks an animation transaction into parent
/// `List` cells or preview containers.
struct BotAVSegmentedBar: View {
  private enum SlideDirection {
    case none, left, right
  }

  @Binding var selection: BotPanelRoute.Tab
  let waitingTasksCount: Int
  let memoryProposalCount: Int

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.layoutDirection) private var layoutDirection
  @State private var trackWidth: CGFloat = 0
  @State private var pillLeading: CGFloat = 0
  @State private var pillTrailing: CGFloat = 0
  @State private var pillReady = false
  @State private var direction: SlideDirection = .none
  @State private var animateSlide = false
  @State private var buttonPressed = false
  @State private var dragPressed = false
  @State private var suppressButtonTapUntil: Date = .distantPast

  private let trackSpace = "kettu-bot-av-segment-track"
  private let segmentSpacing: CGFloat = 3

  private var tabs: [BotPanelRoute.Tab] { BotPanelRoute.Tab.allCases }

  private var selectedIndex: Int? {
    tabs.firstIndex(of: selection)
  }

  private var isPressed: Bool {
    buttonPressed || dragPressed
  }

  private var leadingAnimation: Animation? {
    guard animateSlide, !reduceMotion else { return nil }
    let duration: Double =
      switch direction {
      case .left: 0.155
      case .right: 0.225
      case .none: 0.20
      }
    return .timingCurve(0.25, 0.9, 0.3, 1.0, duration: duration)
  }

  private var trailingAnimation: Animation? {
    guard animateSlide, !reduceMotion else { return nil }
    let duration: Double =
      switch direction {
      case .right: 0.155
      case .left: 0.225
      case .none: 0.20
      }
    return .timingCurve(0.25, 0.9, 0.3, 1.0, duration: duration)
  }

  private var pressAnimation: Animation? {
    reduceMotion ? nil : .timingCurve(0.25, 0.9, 0.3, 1.0, duration: 0.13)
  }

  private var thumbPill: some View {
    RoundedRectangle(cornerRadius: 9, style: .continuous)
      .fill(Palette.card)
      .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
      .overlay {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
          .strokeBorder(Palette.lineSubtle, lineWidth: 0.5)
      }
  }

  var body: some View {
    HStack(spacing: segmentSpacing) {
      ForEach(tabs) { tab in
        let selected = selection == tab
        let badge = badgeCount(for: tab)
        Button {
          guard Date() >= suppressButtonTapUntil else { return }
          selection = tab
        } label: {
          HStack(spacing: 5) {
            Text(tab.title)
              .font(Typography.scaled(13.5, selected ? .semibold : .medium, relativeTo: .subheadline))
              .foregroundStyle(selected ? Palette.ink : Palette.ink2)
              .lineLimit(1)
            if badge > 0 {
              Text(badge, format: .number)
                .font(.system(size: 10.5, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .frame(minWidth: 16, minHeight: 16)
                .background(Palette.attDot, in: Capsule())
            }
          }
          .frame(maxWidth: .infinity)
          .frame(height: 32)
          .background {
            if !pillReady, selected {
              thumbPill
            }
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(
          BotAVSegmentButtonStyle { pressed in
            buttonPressed = pressed
          }
        )
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
    .onGeometryChange(for: CGFloat.self) { proxy in
      proxy.size.width
    } action: { width in
      guard width > 0, abs(trackWidth - width) > 0.5 else { return }
      trackWidth = width
      syncPill(animated: false)
    }
    .background {
      if pillReady, selectedIndex != nil, trackWidth > 0 {
        thumbPill
          .scaleEffect(isPressed && !reduceMotion ? 0.965 : 1)
          .animation(pressAnimation, value: isPressed)
          .padding(.leading, pillLeading)
          .animation(leadingAnimation, value: pillLeading)
          .padding(.trailing, pillTrailing)
          .animation(trailingAnimation, value: pillTrailing)
          .allowsHitTesting(false)
      }
    }
    .coordinateSpace(name: trackSpace)
    .onChange(of: selection) { _, _ in
      syncPill(animated: true)
    }
    .simultaneousGesture(
      DragGesture(minimumDistance: 8, coordinateSpace: .named(trackSpace))
        .onChanged { value in
          // Only claim drags that are primarily horizontal so outer vertical scrolling stays free.
          guard abs(value.translation.width) >= abs(value.translation.height) else { return }
          dragPressed = true
          suppressButtonTapUntil = Date().addingTimeInterval(0.25)
          if let hit = tabIndex(at: value.location.x), hit < tabs.count, tabs[hit] != selection {
            selection = tabs[hit]
          }
        }
        .onEnded { _ in
          if dragPressed {
            suppressButtonTapUntil = Date().addingTimeInterval(0.25)
          }
          dragPressed = false
        }
    )
    .padding(3)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 11, style: .continuous)
        .strokeBorder(Palette.lineSubtle, lineWidth: 0.5)
    }
    .sensoryFeedback(.selection, trigger: selection)
    .accessibilityElement(children: .contain)
  }

  private func badgeCount(for tab: BotPanelRoute.Tab) -> Int {
    switch tab {
    case .tasks: waitingTasksCount
    case .memory: memoryProposalCount
    case .space: 0
    }
  }

  private func tabIndex(at x: CGFloat) -> Int? {
    guard !tabs.isEmpty, trackWidth > 0 else { return nil }
    let effectiveX = layoutDirection == .rightToLeft ? (trackWidth - x) : x
    let clamped = min(max(effectiveX, 0), trackWidth - 0.1)
    return min(tabs.count - 1, max(0, Int((clamped / trackWidth) * CGFloat(tabs.count))))
  }

  private func syncPill(animated: Bool) {
    guard let index = selectedIndex, trackWidth > 0, !tabs.isEmpty else { return }
    let count = tabs.count
    let slotWidth = max(0, (trackWidth - segmentSpacing * CGFloat(count - 1)) / CGFloat(count))
    let targetLeading = (slotWidth + segmentSpacing) * CGFloat(index)
    let targetTrailing = max(0, trackWidth - targetLeading - slotWidth)

    if !pillReady || !animated || reduceMotion {
      animateSlide = false
      direction = .none
      pillLeading = targetLeading
      pillTrailing = targetTrailing
      pillReady = true
      return
    }

    if abs(targetLeading - pillLeading) > 0.5 {
      direction = targetLeading > pillLeading ? .right : .left
    } else {
      direction = .none
    }
    animateSlide = true
    pillLeading = targetLeading
    pillTrailing = targetTrailing
  }
}

// MARK: - Bot A·V Segment Preview (Tasks / Memory / Files)

/// Compact top-of-page preview shared by `BotPage` and `BotColumnSheet`, showing the highest-priority
/// items for the active segment plus a one-line summary link that pushes the full page.
struct BotAVSegmentPreview: View {
  let host: HostModel
  let bot: BotView
  let tab: BotPanelRoute.Tab
  let space: BotSpaceList?
  let onOpenPanel: (BotPanelRoute.Tab) -> Void
  let onOpenTask: (BotRequest) -> Void
  let onOpenChat: (String) -> Void
  let onOpenMemoryEntry: (MemoryEntry) -> Void
  let onAddMemory: () -> Void
  let onOpenFile: (BotWorkspaceEntry) -> Void
  let onAddFile: () -> Void
  let onOpenPausedCalls: () -> Void
  let onFailure: (String?) -> Void

  @State private var busyProposalId: String?

  private var online: Bool { host.state.isConnected }
  private var memory: HostMemory { HostMemory.of(host) }
  private var scope: MemoryScope { .bot(bot.id) }
  private var proposals: [BotMemoryProposal] { host.botMemoryProposals[bot.id] ?? [] }
  private var entries: [MemoryEntry] { memory.entries(scope) ?? [] }

  private var sections: BotTaskSections {
    BotTaskSections.build(from: host.requests(forBot: bot.id))
  }

  private var runningHandoffs: [BotHandoffView] {
    (bot.handoffs ?? []).filter { $0.status == .running }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      switch tab {
      case .tasks:
        tasksPreview
      case .memory:
        memoryPreview
      case .space:
        filesPreview
      }
    }
    .task {
      await memory.follow()
    }
    .task(id: "\(host.id)/\(bot.id)/\(online)") {
      guard online else { return }
      // Prefetch bot memory when the preview appears so switching to Memory never flashes a loading state.
      await memory.want(scope)
    }
  }

  // MARK: Tasks Preview

  @ViewBuilder
  private var tasksPreview: some View {
    let current = sections
    let grantAsks = bot.grantAsks ?? []
    let replyWaits = bot.channelReplies ?? []
    let pausedCalls = bot.pausedCalls ?? []
    let hasWaiting = !grantAsks.isEmpty || !replyWaits.isEmpty || !current.needsYou.isEmpty
    let hasWorking = !current.running.isEmpty || !runningHandoffs.isEmpty

    if bot.paused && !pausedCalls.isEmpty {
      previewCard(tint: Palette.subtle, border: Palette.line) {
        Button(action: onOpenPausedCalls) {
          HStack(spacing: 10) {
            Image(icon: .pause)
              .font(Typography.icon(14, .semibold))
              .foregroundStyle(Palette.ink2)
            VStack(alignment: .leading, spacing: 2) {
              Text("Came in while paused")
                .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
                .foregroundStyle(Palette.ink)
              if let first = pausedCalls.first {
                Text(verbatim: first.title)
                  .font(Typography.scaled(12, relativeTo: .caption))
                  .foregroundStyle(Palette.ink2)
                  .lineLimit(1)
              }
            }
            Spacer(minLength: 6)
            Text(pausedCalls.count, format: .number)
              .font(Typography.scaled(12, .semibold, relativeTo: .caption))
              .foregroundStyle(Palette.ink2)
              .monospacedDigit()
            Image(icon: .chevronRight)
              .font(Typography.icon(11))
              .foregroundStyle(.tertiary)
          }
          .padding(.horizontal, 13)
          .padding(.vertical, 10)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
    }

    if hasWaiting {
      let totalWaiting = grantAsks.count + replyWaits.count + current.needsYou.count
      let previewItems = waitingPreviewItems(grants: grantAsks, replies: replyWaits, requests: current.needsYou)
      previewGroupHeader(
        title: Text("Waiting for you"),
        count: totalWaiting,
        attention: true
      )
      previewCard(tint: Palette.attTint, border: Palette.attRing) {
        VStack(spacing: 0) {
          ForEach(Array(previewItems.enumerated()), id: \.element.id) { index, item in
            waitingPreviewRow(item)
            if index + 1 < previewItems.count { rowDivider }
          }
        }
      }
    }

    if hasWorking {
      let shownRunning = Array(current.running.prefix(2))
      let shownHandoffs = Array(runningHandoffs.prefix(max(0, 2 - shownRunning.count)))
      previewGroupHeader(
        title: Text("Working"),
        count: current.running.count + runningHandoffs.count
      )
      previewCard {
        VStack(spacing: 0) {
          ForEach(Array(shownRunning.enumerated()), id: \.element.id) { index, req in
            Button {
              onOpenTask(req)
            } label: {
              HStack(spacing: 10) {
                DotMatrix(phase: .chase, size: 12, tint: Palette.fox)
                VStack(alignment: .leading, spacing: 2) {
                  Text(verbatim: req.title.isEmpty ? req.projectName : req.title)
                    .font(Typography.scaled(14, .medium, relativeTo: .callout))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                  Text(verbatim: taskPlaceLine(req))
                    .font(Typography.scaled(12, relativeTo: .caption))
                    .foregroundStyle(Palette.ink3)
                    .lineLimit(1)
                }
                Spacer(minLength: 6)
                if let lvl = req.level {
                  BotGrantLevelPill(level: lvl, compact: true)
                }
                Image(icon: .chevronRight)
                  .font(Typography.icon(11))
                  .foregroundStyle(.tertiary)
              }
              .padding(.horizontal, 13)
              .padding(.vertical, 10)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if index + 1 < shownRunning.count || !shownHandoffs.isEmpty { rowDivider }
          }

          ForEach(Array(shownHandoffs.enumerated()), id: \.element.id) { index, handoff in
            let target = host.bot(handoff.toBotId)
            HStack(spacing: 10) {
              DotMatrix(phase: .chase, size: 12, tint: Palette.fox)
              VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: handoff.title.isEmpty ? String(localized: "Handed-off task") : handoff.title)
                  .font(Typography.scaled(14, .medium, relativeTo: .callout))
                  .foregroundStyle(Palette.ink)
                  .lineLimit(1)
                Text("Handed to \(target?.name ?? handoff.toBotId)")
                  .font(Typography.scaled(12, relativeTo: .caption))
                  .foregroundStyle(Palette.ink3)
                  .lineLimit(1)
              }
              Spacer(minLength: 0)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            if index + 1 < shownHandoffs.count { rowDivider }
          }
        }
      }
    }

    if !hasWaiting && !hasWorking {
      previewCard(tint: Palette.subtle, border: Palette.lineSubtle) {
        VStack(alignment: .leading, spacing: 3) {
          Text("Nothing waiting or running")
            .font(Typography.scaled(14, .semibold, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
          Text("Give \(bot.name) a job in the chat, or let a Routine start one.")
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
      }

      if !current.todayDone.isEmpty {
        let shownToday = Array(current.todayDone.prefix(2))
        previewGroupHeader(title: Text("Today"), count: current.todayDone.count)
        previewCard {
          VStack(spacing: 0) {
            ForEach(Array(shownToday.enumerated()), id: \.element.id) { index, req in
              Button {
                onOpenTask(req)
              } label: {
                HStack(spacing: 9) {
                  Image(icon: .check)
                    .font(Typography.icon(13.5, .medium))
                    .foregroundStyle(Palette.success)
                  VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: req.title.isEmpty ? req.projectName : req.title)
                      .font(Typography.scaled(14, .medium, relativeTo: .callout))
                      .foregroundStyle(Palette.ink)
                      .lineLimit(1)
                    Text(verbatim: taskPlaceLine(req))
                      .font(Typography.scaled(12, relativeTo: .caption))
                      .foregroundStyle(Palette.ink3)
                      .lineLimit(1)
                  }
                  Spacer(minLength: 6)
                  Text(verbatim: BotV2Labels.shortRowTime(req.endTimestampMs))
                    .font(Typography.scaled(11.5, relativeTo: .caption2))
                    .foregroundStyle(Palette.ink3)
                    .monospacedDigit()
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 9)
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              if index + 1 < shownToday.count { rowDivider }
            }
          }
        }
      }
    }

    summaryFooterRow(text: tasksSummaryLine(current), action: { onOpenPanel(.tasks) })
  }

  private enum WaitingPreviewItem: Identifiable {
    case grant(BotGrantAsk)
    case reply(BotChannelReplyWait)
    case request(BotRequest)

    var id: String {
      switch self {
      case .grant(let ask): "grant:\(ask.id)"
      case .reply(let wait): "reply:\(wait.id)"
      case .request(let req): "req:\(req.id)"
      }
    }
  }

  private func waitingPreviewItems(
    grants: [BotGrantAsk], replies: [BotChannelReplyWait], requests: [BotRequest]
  ) -> [WaitingPreviewItem] {
    var out: [WaitingPreviewItem] = []
    for ask in grants.prefix(2) { out.append(.grant(ask)) }
    for wait in replies.prefix(max(0, 3 - out.count)) { out.append(.reply(wait)) }
    for req in requests.prefix(max(0, 3 - out.count)) { out.append(.request(req)) }
    return out
  }

  @ViewBuilder
  private func waitingPreviewRow(_ item: WaitingPreviewItem) -> some View {
    switch item {
    case .grant(let ask):
      Button {
        let chatId = bot.chat(forSessionId: ask.sessionId)?.id ?? bot.defaultChat?.id ?? "main"
        onOpenChat(chatId)
      } label: {
        HStack(spacing: 10) {
          Circle().fill(Palette.attDot).frame(width: 7, height: 7)
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: ask.ssh.map { "SSH · \($0.alias)" } ?? ask.projectName ?? ask.hostName)
              .font(Typography.scaled(14, .semibold, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            Text(
              ask.registerProjectOnly
                ? String(localized: "Add folder as project")
                : (ask.ssh != nil
                  ? String(localized: "SSH access on \(ask.hostName)")
                  : String(localized: "Requesting \(BotV2Labels.grantLevelTitle(ask.level)) on \(ask.hostName)"))
            )
            .font(Typography.scaled(12, relativeTo: .caption))
            .foregroundStyle(Palette.ink2)
            .lineLimit(1)
          }
          Spacer(minLength: 6)
          Text("Review")
            .font(Typography.scaled(12, .semibold, relativeTo: .caption))
            .foregroundStyle(Palette.att)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

    case .reply(let wait):
      Button {
        onOpenChat(wait.chatId)
      } label: {
        HStack(spacing: 10) {
          Circle().fill(Palette.attDot).frame(width: 7, height: 7)
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: wait.chatTitle.isEmpty ? String(localized: "Group reply") : wait.chatTitle)
              .font(Typography.scaled(14, .semibold, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            Text("Reply held for review · \(BotV2Labels.relativeTime(wait.createdAt))")
              .font(Typography.scaled(12, relativeTo: .caption))
              .foregroundStyle(Palette.ink2)
              .lineLimit(1)
          }
          Spacer(minLength: 6)
          Text("Review")
            .font(Typography.scaled(12, .semibold, relativeTo: .caption))
            .foregroundStyle(Palette.att)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

    case .request(let req):
      Button {
        onOpenTask(req)
      } label: {
        HStack(spacing: 10) {
          Circle().fill(Palette.attDot).frame(width: 7, height: 7)
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: req.title.isEmpty ? req.projectName : req.title)
              .font(Typography.scaled(14, .semibold, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            Text(verbatim: req.waitingTitle ?? taskPlaceLine(req))
              .font(Typography.scaled(12, relativeTo: .caption))
              .foregroundStyle(Palette.ink2)
              .lineLimit(1)
          }
          Spacer(minLength: 6)
          Image(icon: .chevronRight)
            .font(Typography.icon(11))
            .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    }
  }

  private func tasksSummaryLine(_ current: BotTaskSections) -> String {
    var parts: [String] = []
    if !current.queued.isEmpty {
      parts.append(String(localized: "Queued \(current.queued.count)"))
    }
    if !current.waitingHost.isEmpty {
      parts.append(String(localized: "For a computer \(current.waitingHost.count)"))
    }
    let todayCount = max(current.todayDone.count, bot.todayCount)
    if todayCount > 0 {
      parts.append(String(localized: "Today \(todayCount)"))
    }
    if !current.notDone.isEmpty {
      parts.append(String(localized: "Not done \(current.notDone.count)"))
    }
    if parts.isEmpty {
      return String(localized: "No queued or finished tasks today")
    }
    return parts.joined(separator: " · ")
  }

  // MARK: Memory Preview

  @ViewBuilder
  private var memoryPreview: some View {
    let totalCount = max(bot.memoryCount, entries.count)

    if !proposals.isEmpty {
      let shown = Array(proposals.prefix(2))
      previewGroupHeader(title: Text("Waiting for your OK"), count: proposals.count, attention: true)
      previewCard(tint: Palette.attTint, border: Palette.attRing) {
        VStack(spacing: 0) {
          ForEach(Array(shown.enumerated()), id: \.element.id) { index, proposal in
            VStack(alignment: .leading, spacing: 6) {
              Text(verbatim: proposal.title)
                .font(Typography.scaled(14, .semibold, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
                .lineLimit(2)
              if !proposal.description.isEmpty {
                Text(verbatim: proposal.description)
                  .font(Typography.scaled(12.5, relativeTo: .caption))
                  .foregroundStyle(Palette.ink2)
                  .lineLimit(2)
              }
              HStack(spacing: 8) {
                Button("Remember") {
                  answerProposal(proposal, remember: true)
                }
                .buttonStyle(.primary(.small, fill: true))
                .disabled(!online || busyProposalId == proposal.id)

                Button("Don’t") {
                  answerProposal(proposal, remember: false)
                }
                .buttonStyle(.quiet(.small, fill: true))
                .disabled(!online || busyProposalId == proposal.id)
              }
              .padding(.top, 2)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            if index + 1 < shown.count { rowDivider }
          }
        }
      }
    }

    previewGroupHeader(title: Text("Remembered"), count: totalCount) {
      Button(action: onAddMemory) {
        Label("Add", image: .plus)
          .font(Typography.scaled(12, .semibold, relativeTo: .caption))
          .foregroundStyle(Palette.primaryInk)
      }
      .buttonStyle(.plain)
      .disabled(!online)
    }

    if entries.isEmpty {
      previewCard(tint: Palette.subtle, border: Palette.lineSubtle) {
        VStack(alignment: .leading, spacing: 3) {
          Text(totalCount > 0 ? "Loading \(bot.name)’s memory…" : "No memories yet")
            .font(Typography.scaled(14, .medium, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
          Text("Notes saved here are shared by every chat with \(bot.name).")
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
      }
    } else {
      let shown = Array(entries.prefix(2))
      previewCard {
        VStack(spacing: 0) {
          ForEach(Array(shown.enumerated()), id: \.element.id) { index, entry in
            Button {
              onOpenMemoryEntry(entry)
            } label: {
              HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2.5) {
                  Text(verbatim: entry.title)
                    .font(Typography.scaled(14, .medium, relativeTo: .callout))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                  if !entry.description.isEmpty {
                    Text(verbatim: entry.description)
                      .font(Typography.scaled(12.5, relativeTo: .caption))
                      .foregroundStyle(Palette.ink2)
                      .lineLimit(1)
                  }
                }
                Spacer(minLength: 6)
                Image(icon: .chevronRight)
                  .font(Typography.icon(11))
                  .foregroundStyle(.tertiary)
              }
              .padding(.horizontal, 13)
              .padding(.vertical, 10)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if index + 1 < shown.count { rowDivider }
          }
        }
      }
    }

    summaryFooterRow(
      text: String(localized: "\(totalCount) remembered · shared by every chat"),
      action: { onOpenPanel(.memory) }
    )
  }

  // MARK: Files Preview

  @ViewBuilder
  private var filesPreview: some View {
    let notes = space?.notes ?? []
    let inbox = space?.inbox ?? []
    let temp = space?.temp ?? []
    let hasAny = !notes.isEmpty || !inbox.isEmpty || !temp.isEmpty

    if !hasAny {
      previewCard(tint: Palette.subtle, border: Palette.lineSubtle) {
        HStack(spacing: 10) {
          VStack(alignment: .leading, spacing: 3) {
            Text(space == nil && online ? "Loading files…" : "No files yet")
              .font(Typography.scaled(14, .medium, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
            Text("Notes \(bot.name) writes and files you send appear here.")
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
          }
          Spacer(minLength: 6)
          if online {
            Button("Add", action: onAddFile)
              .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
              .foregroundStyle(Palette.primaryInk)
              .padding(.horizontal, 10)
              .padding(.vertical, 5)
              .background(Palette.primaryBg, in: Capsule())
              .buttonStyle(.plain)
          }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
      }
    } else {
      if !notes.isEmpty {
        let shown = Array(notes.prefix(2))
        previewGroupHeader(
          title: Text("Notes"),
          count: notes.count,
          subtitle: Text("\(bot.name) wrote these")
        )
        previewCard {
          VStack(spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, entry in
              previewFileRow(entry, icon: .doc, tint: Palette.iconInk)
              if index + 1 < shown.count { rowDivider }
            }
          }
        }
      }

      if !inbox.isEmpty {
        let shown = Array(inbox.prefix(2))
        previewGroupHeader(
          title: Text("From you"),
          count: inbox.count,
          subtitle: Text("chats and channels")
        )
        previewCard {
          VStack(spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, entry in
              previewFileRow(entry, icon: .file, tint: Palette.folder)
              if index + 1 < shown.count { rowDivider }
            }
          }
        }
      }
    }

    summaryFooterRow(text: filesSummaryLine(space), action: { onOpenPanel(.space) })
  }

  private func previewFileRow(_ entry: BotWorkspaceEntry, icon: ImageResource, tint: Color) -> some View {
    let isNew = BotAVDateHelpers.isToday(ms: entry.updatedAt)
    return Button {
      onOpenFile(entry)
    } label: {
      HStack(spacing: 10) {
        Image(icon: entry.kind == .folder ? .folder : icon)
          .font(Typography.icon(15.5))
          .foregroundStyle(entry.kind == .folder ? Palette.folder : tint)
          .frame(width: 20)
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(verbatim: entry.name)
              .font(Typography.scaled(14, .medium, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            if isNew {
              Text("NEW")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(Palette.primaryInk)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Palette.primaryBg, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
          }
          Text(
            verbatim: "\(BotV2Labels.byteSizeText(entry.size)) · \(BotV2Labels.relativeTime(entry.updatedAt))"
          )
          .font(Typography.scaled(11.5, relativeTo: .caption2))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
        }
        Spacer(minLength: 6)
        Image(icon: .chevronRight)
          .font(Typography.icon(11))
          .foregroundStyle(.tertiary)
      }
      .padding(.horizontal, 13)
      .padding(.vertical, 9.5)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private func filesSummaryLine(_ space: BotSpaceList?) -> String {
    guard let space else {
      return String(localized: "Notes, files you send, and temporary outputs")
    }
    var parts = [
      String(localized: "\(space.totalFileCount) files"),
      BotV2Labels.byteSizeText(space.totalBytes),
    ]
    if !space.temp.isEmpty {
      parts.append(String(localized: "\(space.temp.count) temporary"))
    }
    return parts.joined(separator: " · ")
  }

  // MARK: Helpers

  private func previewGroupHeader<Trailing: View>(
    title: Text,
    count: Int,
    subtitle: Text? = nil,
    attention: Bool = false,
    @ViewBuilder trailing: () -> Trailing = { EmptyView() }
  ) -> some View {
    HStack(spacing: 6) {
      if attention {
        Circle().fill(Palette.attDot).frame(width: 6, height: 6)
      }
      title
        .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
        .foregroundStyle(attention ? Palette.att : Palette.ink2)
      Text(count, format: .number)
        .font(Typography.scaled(12, .medium, relativeTo: .caption))
        .foregroundStyle(attention ? Palette.att.opacity(0.85) : Palette.ink3)
        .monospacedDigit()
      if let subtitle {
        Text(verbatim: "·")
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
        subtitle
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
      }
      Spacer(minLength: 6)
      trailing()
    }
    .padding(.horizontal, 4)
  }

  private func previewCard<Content: View>(
    tint: Color = Palette.card,
    border: Color = Palette.lineSubtle,
    @ViewBuilder content: () -> Content
  ) -> some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    return content()
      .background(tint, in: shape)
      .overlay { shape.strokeBorder(border, lineWidth: 0.5) }
  }

  private var rowDivider: some View {
    Rectangle()
      .fill(Palette.lineSubtle)
      .frame(height: 0.5)
      .padding(.leading, 13)
  }

  private func summaryFooterRow(text: String, action: @escaping () -> Void) -> some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    return Button(action: action) {
      HStack(spacing: 8) {
        Text(verbatim: text)
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink2)
          .lineLimit(1)
        Spacer(minLength: 6)
        HStack(spacing: 2) {
          Text("All")
          Image(icon: .chevronRight).font(Typography.icon(11, .semibold))
        }
        .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
        .foregroundStyle(Palette.primaryInk)
      }
      .padding(.horizontal, 13)
      .padding(.vertical, 9.5)
      .background(Palette.subtle, in: shape)
      .overlay { shape.strokeBorder(Palette.lineSubtle, lineWidth: 0.5) }
      .contentShape(shape)
    }
    .buttonStyle(RowPressStyle())
  }

  private func taskPlaceLine(_ req: BotRequest) -> String {
    if req.workspace == true { return String(localized: "Bot workspace · \(host.displayName)") }
    let proj = req.projectName.isEmpty ? SessionLocationInfo.lastPathComponent(req.projectPath) : req.projectName
    let h = req.targetHostName.isEmpty ? host.displayName : req.targetHostName
    return proj.isEmpty ? h : "\(proj) · \(h)"
  }

  private func answerProposal(_ proposal: BotMemoryProposal, remember: Bool) {
    busyProposalId = proposal.id
    Task {
      defer { busyProposalId = nil }
      do {
        try await host.answerBotMemoryProposal(botId: bot.id, proposal: proposal, remember: remember)
        if remember { await memory.readLayer(scope) }
      } catch {
        onFailure(host.words(for: error))
      }
    }
  }
}

enum BotAVDateHelpers {
  static func isToday(ms: Double) -> Bool {
    guard ms > 0 else { return false }
    let date = Date(timeIntervalSince1970: ms / 1000)
    return Calendar.current.isDateInToday(date)
  }
}

// MARK: - Dedicated Archived Chats Page

struct BotArchivedChatsView: View {
  let host: HostModel
  let botId: String
  var onOpenChat: ((String) -> Void)? = nil

  @Environment(AppModel.self) private var app
  @State private var query = ""
  @State private var deleteTarget: BotChat?
  @State private var busyChatId: String?
  @State private var failure: String?

  private var bot: BotView? { host.bot(botId) }
  private var online: Bool { host.state.isConnected }

  private var archivedChats: [BotChat] {
    guard let bot else { return [] }
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return bot.allChats
      .filter { chat in
        guard chat.archived else { return false }
        if trimmed.isEmpty { return true }
        let title = displayTitle(chat).lowercased()
        let chTitle = (chat.channel?.chatTitle ?? "").lowercased()
        return title.contains(trimmed) || chTitle.contains(trimmed)
      }
      .sorted { $0.updatedAt > $1.updatedAt }
  }

  var body: some View {
    let list = archivedChats
    let botName = bot?.name ?? String(localized: "Bot")
    Form {
      if !list.isEmpty || !query.isEmpty {
        Section {
          SearchField(prompt: Text("Search archived chats"), text: $query, raised: true)
            .formBareRow()
        }
      }

      if list.isEmpty {
        Section {
          BotDetailEmptyStage(
            icon: .archive,
            title: Text(query.isEmpty ? "No archived chats" : "No matching archived chats"),
            description: Text("Archived chats keep their messages while staying out of your main list.")
          )
          .formBareRow()
        }
      } else {
        Section {
          ForEach(list) { chat in
            HStack(spacing: 10) {
              Button {
                if let onOpenChat {
                  onOpenChat(chat.id)
                } else {
                  app.open(.botChat(BotChatRoute(hostId: host.id, botId: botId, chatId: chat.id)))
                }
              } label: {
                HStack(spacing: 10) {
                  Image(icon: chat.kind == .channel ? (chat.channel?.direct == true ? .chat : .users) : .chat)
                    .font(Typography.icon(16))
                    .foregroundStyle(Palette.ink3)
                    .frame(width: 22)
                  VStack(alignment: .leading, spacing: 2.5) {
                    Text(verbatim: displayTitle(chat))
                      .font(Typography.scaled(15, .medium, relativeTo: .body))
                      .foregroundStyle(Palette.ink)
                      .lineLimit(1)
                    if chat.updatedAt > 0 {
                      Text(verbatim: BotV2Labels.relativeTime(chat.updatedAt))
                        .font(Typography.scaled(12, relativeTo: .caption))
                        .foregroundStyle(Palette.ink3)
                    }
                  }
                  Spacer(minLength: 6)
                }
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)

              Button("Restore") {
                restore(chat)
              }
              .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
              .foregroundStyle(Palette.primaryInk)
              .padding(.horizontal, 10)
              .padding(.vertical, 5)
              .background(Palette.primaryBg, in: Capsule())
              .buttonStyle(.plain)
              .disabled(!online || busyChatId == chat.id)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
              Button(role: .destructive) {
                deleteTarget = chat
              } label: {
                Label("Delete", image: .trash)
              }
              .disabled(!online)
            }
            .contextMenu {
              Button {
                restore(chat)
              } label: {
                Label("Restore chat", image: .undo)
              }
              .disabled(!online)

              Button(role: .destructive) {
                deleteTarget = chat
              } label: {
                Label("Delete permanently…", image: .trash)
              }
              .disabled(!online)
            }
          }
        } footer: {
          Text(
            "Restore to carry on. Archived chats keep their history; what they learned stays in \(botName)’s shared memory."
          )
        }
      }
    }
    .deskForm()
    .kettuNavigationTitle(Text("Archived chats"), subtitle: botName)
    .navigationBarTitleDisplayMode(.inline)
    .alert(
      deleteTarget.map { String(localized: "Delete “\(displayTitle($0))”?") } ?? "",
      isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }),
      presenting: deleteTarget
    ) { target in
      Button("Delete permanently", role: .destructive) {
        deleteTarget = nil
        deleteChat(target)
      }
      Button("Cancel", role: .cancel) { deleteTarget = nil }
    } message: { _ in
      Text(
        "This permanently deletes all messages in this chat and cannot be undone. \(botName)’s memory, workspace, grants and running work sessions are not affected."
      )
    }
    .failureAlert($failure)
  }

  private func displayTitle(_ chat: BotChat) -> String {
    if let chTitle = chat.channel?.chatTitle, !chTitle.isEmpty { return chTitle }
    if !chat.title.isEmpty { return chat.title }
    if let sid = chat.sessionId, let t = host.summary(sid)?.title, !t.isEmpty { return t }
    return String(localized: "Chat")
  }

  private func restore(_ chat: BotChat) {
    busyChatId = chat.id
    Task {
      defer { busyChatId = nil }
      do {
        _ = try await host.restoreBotChat(botId: botId, chatId: chat.id)
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  private func deleteChat(_ chat: BotChat) {
    Task {
      do {
        _ = try await host.deleteBotChat(botId: botId, chatId: chat.id)
      } catch {
        failure = host.words(for: error)
      }
    }
  }
}

// MARK: - Bot Chat Switcher Sheet (Title Chevron -> Sheet)

struct BotChatSwitcherSheet: View {
  let host: HostModel
  let bot: BotView
  let currentChatId: String
  let onSelectChat: (String) -> Void
  let onNewChat: () -> Void
  let onRenameCurrent: (() -> Void)?
  let onSetDefaultCurrent: (() -> Void)?
  let onArchiveCurrent: (() -> Void)?
  let onDeleteCurrent: (() -> Void)?
  let isEmptyCurrent: Bool

  @Environment(\.dismiss) private var dismiss
  @State private var showArchived = false

  private var online: Bool { host.state.isConnected }

  var body: some View {
    let defaultChat = bot.defaultChat
    let openUserChats = bot.allChats
      .filter { !$0.archived && $0.kind != .channel && $0.id != defaultChat?.id }
      .sorted { $0.updatedAt > $1.updatedAt }
    let channelChats = bot.allChats
      .filter { !$0.archived && $0.kind == .channel }
      .sorted { $0.updatedAt > $1.updatedAt }
    let archivedCount = bot.allChats.count { $0.archived }

    NavigationStack {
      Form {
        Section {
          if let defaultChat {
            switcherRow(defaultChat, isDefault: true)
          }
          ForEach(openUserChats) { chat in
            switcherRow(chat, isDefault: false)
          }
        } header: {
          Text("Chats")
        }

        if !channelChats.isEmpty {
          Section("Channels") {
            ForEach(channelChats) { chat in
              switcherRow(chat, isDefault: false)
            }
          }
        }

        Section {
          Button {
            dismiss()
            onNewChat()
          } label: {
            Label("New chat", image: .chatAdd)
              .foregroundStyle(Palette.primaryInk)
          }
          .disabled(!online)

          if archivedCount > 0 {
            Button {
              showArchived = true
            } label: {
              HStack {
                Label("Archived chats", image: .archive)
                  .foregroundStyle(Palette.ink)
                Spacer()
                Text(archivedCount, format: .number)
                  .font(Typography.facts)
                  .foregroundStyle(Palette.ink3)
                  .monospacedDigit()
                Image(icon: .chevronRight)
                  .font(Typography.icon(11))
                  .foregroundStyle(.tertiary)
              }
            }
          }
        }

        if onRenameCurrent != nil || onSetDefaultCurrent != nil || onArchiveCurrent != nil || onDeleteCurrent != nil {
          Section("This chat") {
            if let onRenameCurrent {
              Button {
                dismiss()
                onRenameCurrent()
              } label: {
                Label("Rename", image: .rename)
                  .foregroundStyle(Palette.ink)
              }
              .disabled(!online)
            }

            if let onSetDefaultCurrent {
              Button {
                dismiss()
                onSetDefaultCurrent()
              } label: {
                Label("Set as default chat", image: .home)
                  .foregroundStyle(Palette.ink)
              }
              .disabled(!online)
            }

            if let onArchiveCurrent {
              Button {
                dismiss()
                onArchiveCurrent()
              } label: {
                Label(
                  isEmptyCurrent ? "Close empty chat" : "Archive this chat",
                  image: isEmptyCurrent ? .close : .archive
                )
                .foregroundStyle(Palette.ink)
              }
              .disabled(!online)
            }

            if let onDeleteCurrent {
              Button(role: .destructive) {
                dismiss()
                onDeleteCurrent()
              } label: {
                Label("Delete this chat…", image: .trash)
              }
              .disabled(!online)
            }
          }
        }
      }
      .deskForm()
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .principal) {
          VStack(spacing: 1) {
            Text("\(bot.name)’s chats")
              .font(Typography.scaled(15.5, .semibold, relativeTo: .headline))
              .foregroundStyle(Palette.ink)
            Text("One shared memory")
              .font(Typography.scaled(11.5, relativeTo: .caption2))
              .foregroundStyle(Palette.ink3)
          }
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            dismiss()
          } label: {
            Image(icon: .close)
          }
          .accessibilityLabel("Close")
        }
      }
      .navigationDestination(isPresented: $showArchived) {
        BotArchivedChatsView(host: host, botId: bot.id) { pickedChatId in
          dismiss()
          onSelectChat(pickedChatId)
        }
      }
    }
    .presentationDetents([.medium, .large])
    .presentationDragIndicator(.visible)
  }

  private func switcherRow(_ chat: BotChat, isDefault: Bool) -> some View {
    let summary = chat.sessionId.flatMap { host.summary($0) }
    let isRunning = summary?.status == .running || summary?.status == .starting
    let replyWaits = (bot.channelReplies ?? []).count { $0.chatId == chat.id }
    let askWaits = (bot.grantAsks ?? []).count { $0.sessionId == chat.sessionId }
    let needsYou = replyWaits > 0 || askWaits > 0 || (summary?.waits == true)
    let isCurrent = chat.id == currentChatId
    let title = rowTitle(chat, isDefault: isDefault)

    return Button {
      dismiss()
      if !isCurrent {
        onSelectChat(chat.id)
      }
    } label: {
      HStack(spacing: 10) {
        ZStack {
          if isRunning {
            DotMatrix(phase: .chase, size: 13, tint: Palette.fox)
          } else if needsYou {
            Circle().fill(Palette.attDot).frame(width: 8, height: 8)
          } else if chat.kind == .channel {
            Image(icon: chat.channel?.direct == true ? .chat : .users)
              .font(Typography.icon(15.5))
              .foregroundStyle(Palette.iconInk)
          } else if isDefault {
            Image(icon: .home)
              .font(Typography.icon(15.5))
              .foregroundStyle(Palette.primaryInk)
          } else {
            Image(icon: .chat)
              .font(Typography.icon(15.5))
              .foregroundStyle(Palette.iconInk)
          }
        }
        .frame(width: 24)

        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(verbatim: title)
              .font(Typography.scaled(15, isCurrent || isDefault ? .semibold : .medium, relativeTo: .body))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            if chat.kind == .channel {
              BotMiniTag(chat.channel?.direct == true ? "DM" : "Group")
            }
          }

          if needsYou {
            Text("Waiting for you")
              .font(Typography.scaled(12, .medium, relativeTo: .caption))
              .foregroundStyle(Palette.att)
          } else if isRunning {
            Text(summary?.activity?.displayText ?? String(localized: "Working…"))
              .font(Typography.scaled(12, relativeTo: .caption))
              .foregroundStyle(Palette.ink2)
              .lineLimit(1)
          } else if let line = summary?.lastTurn?.summary, !line.isEmpty {
            Text(verbatim: line)
              .font(Typography.scaled(12, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
        }

        Spacer(minLength: 6)

        if isCurrent {
          Image(icon: .check)
            .font(Typography.icon(14, .semibold))
            .foregroundStyle(Palette.primaryInk)
        } else if chat.updatedAt > 0 {
          Text(verbatim: BotV2Labels.relativeTime(chat.updatedAt))
            .font(Typography.scaled(11.5, relativeTo: .caption2))
            .foregroundStyle(Palette.ink3)
        }
      }
      .padding(.vertical, 2)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private func rowTitle(_ chat: BotChat, isDefault: Bool) -> String {
    if let chTitle = chat.channel?.chatTitle, !chTitle.isEmpty { return chTitle }
    if !chat.title.isEmpty { return chat.title }
    if let sid = chat.sessionId, let t = host.summary(sid)?.title, !t.isEmpty { return t }
    return isDefault ? String(localized: "Main chat") : String(localized: "New chat")
  }
}

// MARK: - Bot Column Large Sheet (Status Capsule -> Sheet)

struct BotColumnSheet: View {
  let host: HostModel
  let botId: String
  let waitingCount: Int
  let activeCount: Int
  let onOpenSettings: () -> Void
  let onOpenPanel: (BotPanelRoute.Tab) -> Void
  let onOpenChat: (String) -> Void

  @Environment(\.dismiss) private var dismiss
  @AppStorage("botColumnLastSegment") private var storedSegment: String = BotPanelRoute.Tab.tasks.rawValue
  @State private var segment: BotPanelRoute.Tab = .tasks
  @State private var space: BotSpaceList?
  @State private var path: [BotSidebarRoute] = []
  @State private var addingMemory = false
  @State private var showPausedCalls = false
  @State private var failure: String?

  private var bot: BotView? { host.bot(botId) }
  private var online: Bool { host.state.isConnected }
  private var memoryProposalCount: Int { host.botMemoryProposals[botId]?.count ?? 0 }

  var body: some View {
    NavigationStack(path: $path) {
      Group {
        if let bot {
          ScrollView {
            VStack(spacing: 12) {
              BotAVProfileHeader(
                host: host,
                bot: bot,
                waitingCount: waitingCount,
                activeCount: activeCount,
                compact: true
              )

              BotAVSegmentedBar(
                selection: $segment,
                waitingTasksCount: waitingCount,
                memoryProposalCount: memoryProposalCount
              )
              .padding(.horizontal, 16)

              BotAVSegmentPreview(
                host: host,
                bot: bot,
                tab: segment,
                space: space,
                onOpenPanel: { tab in
                  dismiss()
                  onOpenPanel(tab)
                },
                onOpenTask: { req in
                  path.append(.task(req.id))
                },
                onOpenChat: { chatId in
                  dismiss()
                  onOpenChat(chatId)
                },
                onOpenMemoryEntry: { entry in
                  path.append(.memoryEntry(entry.id))
                },
                onAddMemory: { addingMemory = true },
                onOpenFile: { entry in
                  path.append(.spaceFile(entry))
                },
                onAddFile: {
                  dismiss()
                  onOpenPanel(.space)
                },
                onOpenPausedCalls: { showPausedCalls = true },
                onFailure: { failure = $0 }
              )
              .padding(.horizontal, 16)

              HStack {
                Text("\(bot.todayCount) today · \(activeCount) working")
                  .font(Typography.scaled(12, relativeTo: .caption))
                  .foregroundStyle(Palette.ink3)
                  .monospacedDigit()
                Spacer()
                Button {
                  path.append(.workRecord)
                } label: {
                  HStack(spacing: 2) {
                    Text("Work record")
                    Image(icon: .chevronRight).font(Typography.icon(11, .semibold))
                  }
                  .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
                  .foregroundStyle(Palette.primaryInk)
                }
                .buttonStyle(.plain)
              }
              .padding(.horizontal, 20)
              .padding(.top, 4)
              .padding(.bottom, 20)
            }
          }
          .background(Palette.app)
          .navigationTitle(Text(segment.title))
          .navigationBarTitleDisplayMode(.inline)
          .toolbar {
            ToolbarItem(placement: .principal) {
              EmptyView()
            }
            ToolbarItem(placement: .topBarLeading) {
              Button {
                dismiss()
                onOpenSettings()
              } label: {
                Image(icon: .settings)
              }
              .accessibilityLabel("Bot settings")
            }
            ToolbarItem(placement: .topBarTrailing) {
              Button {
                dismiss()
              } label: {
                Image(icon: .close)
              }
              .accessibilityLabel("Close")
            }
          }
          .sheet(isPresented: $addingMemory) {
            NavigationStack {
              MemoryEntryPage(host: host, scope: .bot(bot.id), id: nil)
            }
          }
          .sheet(isPresented: $showPausedCalls) {
            BotPausedCallsSheet(bot: bot)
          }
        } else {
          ContentUnavailableView("Bot not found", image: .bot)
        }
      }
      .navigationDestination(for: BotSidebarRoute.self) { route in
        if let bot {
          switch route {
          case .task(let requestId):
            BotTaskDetailView(host: host, bot: bot, requestId: requestId)
          case .doneIssues:
            BotDoneIssuesView(host: host, bot: bot) { requestId in
              path.append(.task(requestId))
            }
          case .workRecord:
            BotWorkRecordView(host: host, bot: bot) { requestId in
              path.append(.task(requestId))
            }
          case .memoryEntry(let entryId):
            BotMemoryEntryView(host: host, bot: bot, entryId: entryId)
          case .spaceFile(let entry):
            BotSpaceFilePreview(host: host, bot: bot, entry: entry)
          }
        }
      }
      .failureAlert($failure)
      .onAppear {
        if waitingCount > 0 {
          segment = .tasks
        } else if memoryProposalCount > 0 {
          segment = .memory
        } else if let saved = BotPanelRoute.Tab(rawValue: storedSegment) {
          segment = saved
        }
      }
      .onChange(of: segment) { _, next in
        storedSegment = next.rawValue
      }
      .task(id: "\(host.id)/\(botId)/\(online)") {
        guard online else { return }
        async let spaceRes = try? host.botSpaceList(botId)
        async let propRes: Void = host.refreshBotMemoryProposals(botId)
        space = await spaceRes
        _ = await propRes
      }
    }
    .presentationDetents([.large])
    .presentationDragIndicator(.visible)
  }
}

// MARK: - Desktop Status Capsule (Bot Chat Top-Right)

/// Status Capsule for Bot chat navigation bar:
/// Priority order: Offline → Paused → Waiting (orange dot + count + icon) → Working (3 dots + count + icon) → Icon only.
/// Uses the three-dot icon on iPhone (opening the Bot sheet) and the side panel icon on iPad split layouts.
struct BotStatusCapsuleButton: View {
  let online: Bool
  let paused: Bool
  let waitingCount: Int
  let activeCount: Int
  var sidebar = false
  let action: () -> Void

  private var panelIcon: ImageResource { sidebar ? .panel : .more }

  var body: some View {
    Button(action: action) {
      if !online {
        HStack(spacing: 5) {
          Image(icon: .wifiOff)
            .font(Typography.icon(12, .medium))
          Text("Offline")
            .font(Typography.scaled(12, .semibold, relativeTo: .caption))
        }
        .foregroundStyle(Palette.warning)
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(Palette.warningTint, in: Capsule())
      } else if paused {
        HStack(spacing: 5) {
          Image(icon: .pause)
            .font(Typography.icon(11, .semibold))
          Text("Paused")
            .font(Typography.scaled(12, .semibold, relativeTo: .caption))
        }
        .foregroundStyle(Palette.ink2)
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(Palette.subtle, in: Capsule())
      } else if waitingCount > 0 {
        HStack(spacing: 5) {
          Circle()
            .fill(Palette.attDot)
            .frame(width: 7, height: 7)
          Text(waitingCount, format: .number)
            .font(Typography.scaled(12, .bold, relativeTo: .caption))
            .monospacedDigit()
          Image(icon: panelIcon)
            .font(Typography.icon(14, .medium))
        }
        .foregroundStyle(Palette.att)
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(Palette.attTint, in: Capsule())
        .overlay {
          Capsule().strokeBorder(Palette.attRing, lineWidth: 0.5)
        }
      } else if activeCount > 0 {
        HStack(spacing: 5) {
          DotMatrix(phase: .chase, size: 10, tint: Palette.fox)
          Text(activeCount, format: .number)
            .font(Typography.scaled(12, .semibold, relativeTo: .caption))
            .monospacedDigit()
          Image(icon: panelIcon)
            .font(Typography.icon(14, .medium))
        }
        .foregroundStyle(Palette.ink)
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(Palette.subtle, in: Capsule())
        .overlay {
          Capsule().strokeBorder(Palette.lineSubtle, lineWidth: 0.5)
        }
      } else {
        Image(icon: panelIcon)
          .font(Typography.icon(18))
      }
    }
    .accessibilityLabel(Text("Bot overview"))
  }
}
