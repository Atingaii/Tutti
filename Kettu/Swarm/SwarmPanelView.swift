import KettuKit
import SwiftUI

/// Unified Swarm panel: member lanes timeline on top, shared collaboration board below,
/// sharing one focused member between both sections.
struct SwarmPanelView: View {
  let session: SessionModel
  /// Optional hook when an approval needs the member's full session screen (e.g. questions/plan).
  var onOpenMemberSession: ((String) -> Void)?

  @State private var swarm: SwarmSessionModel
  @State private var selectedMessageId: String?
  @State private var openedTaskId: String?
  @State private var panelSettled = false
  @State private var containerWidth: CGFloat = 390
  private var uiState = SwarmUiState.shared

  private static let doneFreezeGraceMs: Double = 2 * SwarmTimeline.minuteMs

  init(
    session: SessionModel,
    onOpenMemberSession: ((String) -> Void)? = nil
  ) {
    self.session = session
    self.onOpenMemberSession = onOpenMemberSession
    _swarm = State(initialValue: SwarmSessionModel.of(session))
  }

  private var focusBinding: Binding<String?> {
    Binding(
      get: { uiState.focus(for: swarm.swarmKey) },
      set: { uiState.setFocus($0, for: swarm.swarmKey) }
    )
  }

  var body: some View {
    Group {
      if let snapshot = swarm.effectiveSnapshot {
        liveContent(snapshot)
      } else if !swarm.loaded {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        PanelEmpty(
          icon: .share,
          title: Text("No Swarm in this session"),
          detail: Text("Start a Swarm with /swarm to watch member lanes and the shared message board here.")
        ) {
          Button("Reload") { Task { await swarm.reload() } }
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Palette.app)
    .onGeometryChange(for: CGFloat.self) { proxy in
      GeometrySafety.nonNegativeFinite(proxy.size.width)
    } action: { next in
      if GeometrySafety.valueChangedMeaningfully(from: containerWidth, to: next) {
        containerWidth = next
      }
    }
    .overlay(alignment: .bottom) {
      if let toast = swarm.actionToast {
        MarketToastView(toast: toast) { swarm.actionToast = nil }
          .padding(.bottom, 24)
          .transition(.move(edge: .bottom).combined(with: .opacity))
          .task(id: toast.id) {
            try? await Task.sleep(for: .seconds(2.5))
            swarm.actionToast = nil
          }
      }
    }
    .animation(.easeOut(duration: 0.2), value: swarm.actionToast)
    .ignoresSafeArea(.keyboard, edges: .bottom)
    .panelPage(
      Text("Swarm"),
      subtitle: session.session?.title ?? session.summary?.title,
      gradient: false
    )
    .task { await swarm.follow() }
    .task {
      // Wait for NavigationStack push transition to settle before auto-presenting any popover.
      try? await Task.sleep(for: .milliseconds(450))
      panelSettled = true
    }
    .task(id: swarm.waitingRequestsKey) { await swarm.refreshPendingApprovals() }
    .task(id: session.host.state.isConnected ? swarm.resolvedCoordinatorId : nil) {
      if let id = swarm.resolvedCoordinatorId { await session.host.subSessionDetails.readMenus(session.host, of: id) }
    }
  }

  @ViewBuilder
  private func liveContent(_ snapshot: SwarmSnapshot) -> some View {
    let approvals = swarm.pendingApprovals
    let turnStarts = swarm.memberTurnStartedAt
    let clock = session.host.clock
    let probeNow = clock.hostTime(.now).timeIntervalSince1970 * 1000
    let probeLanes = deriveSwarmLanes(
      snapshot: snapshot, pendingApprovals: approvals, now: probeNow, memberTurnStartedAt: turnStarts)
    let hasOpenBlock =
      probeLanes.workingCount > 0
      || probeLanes.needsYouCount > 0
      || probeLanes.tasks.contains { $0.end == nil }

    if hasOpenBlock {
      TimelineView(.periodic(from: .now, by: 1)) { context in
        panelBody(
          snapshot: snapshot,
          approvals: approvals,
          turnStarts: turnStarts,
          clockMs: clock.hostTime(context.date).timeIntervalSince1970 * 1000,
          hasOpenBlock: true)
      }
    } else {
      panelBody(
        snapshot: snapshot,
        approvals: approvals,
        turnStarts: turnStarts,
        clockMs: probeNow,
        hasOpenBlock: false)
    }
  }

  private func panelBody(
    snapshot: SwarmSnapshot,
    approvals: [SwarmPendingApproval],
    turnStarts: [String: Double],
    clockMs: Double,
    hasOpenBlock: Bool
  ) -> some View {
    let baseLanes = deriveSwarmLanes(
      snapshot: snapshot, pendingApprovals: approvals, now: clockMs, memberTurnStartedAt: turnStarts)
    let effectiveNow: Double =
      if hasOpenBlock {
        clockMs
      } else {
        min(clockMs, baseLanes.latestActivityAt + Self.doneFreezeGraceMs)
      }
    let lanes =
      effectiveNow == baseLanes.now
      ? baseLanes
      : SwarmLanesResult(
        agents: baseLanes.agents,
        tasks: baseLanes.tasks,
        workingCount: baseLanes.workingCount,
        needsYouCount: baseLanes.needsYouCount,
        startedAt: baseLanes.startedAt,
        latestActivityAt: baseLanes.latestActivityAt,
        now: effectiveNow)

    let wide = containerWidth >= 700
    let horizontalPadding: CGFloat = wide ? 20 : 12
    let innerWidth = max(240, containerWidth - horizontalPadding * 2)
    let spanMs = computeSwarmTimelineSpan(lanes, maximized: wide)
    let messages = deriveSwarmBoardMessages(snapshot: snapshot, pendingApprovals: approvals)
    let swarmTitle = snapshot.title.isEmpty ? String(localized: "Untitled Swarm") : snapshot.title
    let isLive = lanes.workingCount > 0 || lanes.needsYouCount > 0
    let models = swarm.models(of: lanes.agents)

    return ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        SwarmLanesView(
          title: swarmTitle,
          lanes: lanes,
          models: models,
          spanMs: spanMs,
          availableWidth: innerWidth,
          focusMemberId: uiState.focus(for: swarm.swarmKey),
          openedTaskId: $openedTaskId,
          onApprove: { task in handleDecision(task, approve: true) },
          onReject: { task in handleDecision(task, approve: false) },
          onShowMessages: { task in
            selectedMessageId = nil
            withAnimation(.easeOut(duration: 0.18)) {
              uiState.setFocus(task.agentId, for: swarm.swarmKey)
            }
          }
        )

        SwarmBoardView(
          agents: lanes.agents,
          models: models,
          messages: messages,
          live: isLive,
          wide: wide,
          focusMemberId: focusBinding,
          selectedMessageId: $selectedMessageId
        )
      }
      .padding(.horizontal, horizontalPadding)
      .padding(.top, 8)
      .padding(.bottom, 24)
    }
    .refreshable { await swarm.reload() }
    .onChange(of: uiState.approvalOpenRequest, initial: true) { _, request in
      consumeApprovalOpenRequest(request, in: lanes)
    }
    .onChange(of: panelSettled) { _, settled in
      if settled {
        consumeApprovalOpenRequest(uiState.approvalOpenRequest, in: lanes)
      }
    }
    .onChange(of: lanes.tasks.map { "\($0.id)|\($0.approval?.entryId ?? "")" }) { _, _ in
      consumeApprovalOpenRequest(uiState.approvalOpenRequest, in: lanes)
    }
  }

  private func consumeApprovalOpenRequest(_ request: SwarmUiState.ApprovalOpenRequest?, in lanes: SwarmLanesResult) {
    guard panelSettled, let request, request.swarmKey == swarm.swarmKey else { return }
    let exactMatch = lanes.tasks.first { task in
      task.status == .waiting
        && task.approval?.sessionId == request.sessionId
        && (request.entryId == nil || task.approval?.entryId == request.entryId)
    }
    let sessionMatch = lanes.tasks.first { task in
      task.status == .waiting && task.approval?.sessionId == request.sessionId
    }
    if let match = exactMatch {
      openedTaskId = match.id
      uiState.clearApprovalOpen(nonce: request.nonce)
    } else if let match = sessionMatch {
      // Wait for real permission details when only the placeholder entry is loaded so far.
      if let wanted = request.entryId, wanted != "pending", match.approval?.entryId == "pending" {
        return
      }
      openedTaskId = match.id
      uiState.clearApprovalOpen(nonce: request.nonce)
    } else if let fallback = lanes.tasks.first(where: { $0.status == .waiting }) {
      openedTaskId = fallback.id
      uiState.clearApprovalOpen(nonce: request.nonce)
    } else if swarm.loaded {
      uiState.clearApprovalOpen(nonce: request.nonce)
    }
  }

  private func handleDecision(_ task: SwarmLaneTask, approve: Bool) {
    guard let approval = task.approval else { return }
    Task {
      await swarm.answerApproval(approval, approve: approve) { memberSessionId in
        onOpenMemberSession?(memberSessionId)
      }
    }
  }
}
