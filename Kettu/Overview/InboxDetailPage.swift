import KettuKit
import SwiftUI

/// Pushed reading & answering detail page for any Inbox item (`g15-inbox-perm`, `m-pick`, `m-handoff`),
/// with centered section position (`1 of 3 · Needs you`), prev/next navigation chevrons, kind-specific
/// content, compact single-row tappable Task card, and floating Liquid Glass answer dock.
struct InboxDetailPage: View {
  let initialRoute: InboxDetailRoute
  /// True when displayed side-by-side in iPad Column 3 instead of pushed onto a navigation stack.
  var embedded = false

  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL
  @Environment(\.horizontalSizeClass) private var sizeClass

  @State private var current: InboxDetailRoute
  @State private var replyText = ""
  @State private var selectedOptionId: String?
  @State private var busy = false
  @State private var inlineError: String?
  @State private var bottomInset: CGFloat = 0
  @State private var dockHeight: CGFloat = 132

  init(initialRoute: InboxDetailRoute, embedded: Bool = false) {
    self.initialRoute = initialRoute
    self.embedded = embedded
    _current = State(initialValue: initialRoute)
  }

  /// Resolves the ordered list of routes in the active section for prev/next stepping and position header.
  private func sectionRoutes() -> (routes: [InboxDetailRoute], label: String) {
    switch current {
    case .blocking:
      let waiting = app.agentInbox.orderedBlocking(app.requests.items(in: app))
      return (
        waiting.map { .blocking(id: $0.id) },
        String(localized: LocalizedStringResource("Inbox group: Needs you", defaultValue: "Needs you"))
      )
    case .message(let hostId, let itemId):
      if let scoped = app.agentInbox.item(hostId: hostId, itemId: itemId), scoped.item.status == .done {
        return doneRoutes()
      }
      let open = app.agentInbox.openMessages()
      return (
        open.map { .message(hostId: $0.hostId, itemId: $0.item.id) },
        String(localized: "Messages")
      )
    case .doneBlocking:
      return doneRoutes()
    }
  }

  private func doneRoutes() -> (routes: [InboxDetailRoute], label: String) {
    let entries = app.agentInbox.doneDaySections().flatMap(\.items)
    let routes: [InboxDetailRoute] = entries.map { entry in
      switch entry {
      case .message(let scoped): .message(hostId: scoped.hostId, itemId: scoped.item.id)
      case .blocking(let record): .doneBlocking(id: record.id)
      }
    }
    return (routes, String(localized: LocalizedStringResource("Inbox tab: Done", defaultValue: "Done")))
  }

  var body: some View {
    let section = sectionRoutes()
    let index = section.routes.firstIndex(of: current)
    let canPrev = (index ?? 0) > 0
    let canNext = index.map { $0 + 1 < section.routes.count } ?? false
    let positionText: String = {
      guard let index, !section.routes.isEmpty else { return section.label }
      return String(localized: "\(index + 1) of \(section.routes.count) · \(section.label)")
    }()

    Group {
      switch current {
      case .blocking(let id):
        blockingPage(itemId: id, routes: section.routes, index: index)
      case .message(let hostId, let itemId):
        messagePage(hostId: hostId, itemId: itemId, routes: section.routes, index: index)
      case .doneBlocking(let id):
        doneBlockingPage(recordId: id)
      }
    }
    .background(Palette.app)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar(.hidden, for: .tabBar)
    .toolbar {
      if !embedded {
        ToolbarItem(placement: .principal) {
          Text(verbatim: positionText)
            .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .monospacedDigit()
            .lineLimit(1)
        }
      }
      if section.routes.count > 1 {
        ToolbarItemGroup(placement: .topBarTrailing) {
          Button {
            step(-1, in: section.routes, from: index)
          } label: {
            Image(icon: .chevronUp)
          }
          .disabled(!canPrev || busy)
          .accessibilityLabel("Previous")

          Button {
            step(1, in: section.routes, from: index)
          } label: {
            Image(icon: .chevronDown)
          }
          .disabled(!canNext || busy)
          .accessibilityLabel("Next")
        }
      }
    }
    .onGeometryChange(for: CGFloat.self) {
      $0.safeAreaInsets.bottom
    } action: {
      bottomInset = $0
    }
    .onChange(of: initialRoute) { _, next in
      selectRoute(next)
    }
    .onChange(of: current, initial: true) { _, route in
      prepareDraft(for: route)
    }
    .task(id: current) {
      await loadContext(for: current)
    }
  }

  // MARK: - Navigation & Draft Lifecycle

  private func selectRoute(_ route: InboxDetailRoute) {
    current = route
    replyText = ""
    inlineError = nil
    prepareDraft(for: route)
  }

  private func step(_ delta: Int, in routes: [InboxDetailRoute], from index: Int?) {
    guard let index else { return }
    let nextIdx = index + delta
    guard routes.indices.contains(nextIdx) else { return }
    withAnimation(.snappy(duration: 0.2)) {
      selectRoute(routes[nextIdx])
    }
  }

  private func advanceAfterAction(from routes: [InboxDetailRoute], index: Int?) {
    let remaining = routes.filter { $0 != current }
    guard !remaining.isEmpty else {
      if !embedded { dismiss() }
      return
    }
    let nextIdx = min(index ?? 0, remaining.count - 1)
    withAnimation(.snappy(duration: 0.22)) {
      selectRoute(remaining[nextIdx])
    }
  }

  private func prepareDraft(for route: InboxDetailRoute) {
    replyText = ""
    inlineError = nil
    switch route {
    case .blocking(let id):
      app.agentInbox.markBlockingSeen(id)
      selectedOptionId = nil
    case .message(let hostId, let itemId):
      if let scoped = app.agentInbox.item(hostId: hostId, itemId: itemId) {
        selectedOptionId = scoped.item.recommendedOption?.id
        if scoped.item.unread, let host = app.host(hostId) {
          app.agentInbox.markRead(host: host, item: scoped.item, unread: false)
        }
      } else {
        selectedOptionId = nil
      }
    case .doneBlocking:
      selectedOptionId = nil
    }
  }

  private func loadContext(for route: InboxDetailRoute) async {
    switch route {
    case .blocking(let id):
      guard let item = app.requests.items(in: app).first(where: { $0.id == id }) else { return }
      if let sessionId = item.sessionId {
        await app.requests.asks.loadLastAgentMessage(for: item.host, sessionId: sessionId, changedAt: item.changedAt)
        await app.overview.loadSessionOutputs(host: item.host, sessionId: sessionId, updatedAt: item.changedAt)
      }
      if let taskId = item.node?.task?.id {
        await app.overview.loadTaskView(host: item.host, taskId: taskId)
      }
    case .message(let hostId, let itemId):
      guard let host = app.host(hostId), let scoped = app.agentInbox.item(hostId: hostId, itemId: itemId) else { return }
      let updatedAt = host.summary(scoped.item.sessionId)?.updatedAt ?? scoped.item.updatedAt
      await app.overview.loadSessionOutputs(host: host, sessionId: scoped.item.sessionId, updatedAt: updatedAt)
      if let taskId = scoped.item.taskId {
        await app.overview.loadTaskView(host: host, taskId: taskId)
      }
    case .doneBlocking:
      break
    }
  }

  // MARK: - 1. Blocking Request Page

  @ViewBuilder
  private func blockingPage(itemId: String, routes: [InboxDetailRoute], index: Int?) -> some View {
    let allWaiting = app.requests.items(in: app)
    if let item = allWaiting.first(where: { $0.id == itemId }) {
      let asks = app.requests.asks
      let ask = item.ask(asks)
      let view = app.requests.view(item)
      let bot = item.bot(in: app)
      let tag = InboxCopy.blockingTag(for: item, asks: asks)
      let title = InboxCopy.blockingTitle(for: item, asks: asks, view: view)
      let agentId = item.agentIds.first
      let agentName = bot?.name ?? item.host.agentName(agentId ?? "")
      let summary = item.sessionId.flatMap { item.host.summary($0) }
      let projectName = item.folder.map { item.host.projectName($0) } ?? String(localized: "No project")
      let projectIcon = item.folder.flatMap { item.host.projectIcon($0) }
      let branch = summary?.branch
      let failure = inlineError ?? item.sessionId.flatMap { asks.failure(item.host, $0, entryId: item.entryId) }

      ZStack(alignment: .bottom) {
        ScrollView {
          VStack(alignment: .leading, spacing: 0) {
            readingHeader(
              agentId: agentId,
              bot: bot?.bot,
              agentName: agentName,
              host: item.host,
              tagLabel: tag.label,
              tagTone: tag.tone,
              timestampMs: item.askedAt,
              title: title,
              projectName: projectName,
              projectIcon: projectIcon,
              branch: branch
            )

            switch ask {
            case .permission(let tool):
              blockingPermissionBody(item: item, tool: tool, asks: asks)
            case .decision(let entry):
              blockingDecisionBody(item: item, entry: entry)
            default:
              blockingGenericBody(item: item, asks: asks, view: view, routes: routes, index: index)
            }

            if let failure, !failure.isEmpty {
              Banner(tone: .bad, icon: .alert) {
                Text(verbatim: failure)
                  .fixedSize(horizontal: false, vertical: true)
              }
              .padding(.horizontal, 20)
              .padding(.top, 12)
            }

            blockingTaskCard(item: item, summary: summary, view: view)
              .padding(.horizontal, 16)
              .padding(.top, 20)

            Color.clear.frame(height: dockHeight + 36)
          }
        }

        blockingDock(item: item, ask: ask, agentName: agentName, routes: routes, index: index)
          .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { dockHeight = max(84, $0) }
      }
    } else {
      missingState
    }
  }

  @ViewBuilder
  private func blockingPermissionBody(item: NeedItem, tool: ToolEntry, asks: PendingAsks) -> some View {
    let lastMsg = item.sessionId.flatMap {
      asks.lastAgentMessage(item.host, $0) ?? app.overview.reply(hostId: item.host.id, sessionId: $0)
    }
    let prose = (lastMsg?.isEmpty == false ? lastMsg : nil) ?? tool.description
    let destructive = tool.effectivePermissionRisk == .destructive

    if let prose, !prose.isEmpty {
      Text(verbatim: prose)
        .font(Typography.scaled(16, relativeTo: .body))
        .foregroundStyle(Palette.ink)
        .lineSpacing(4)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 20)
        .padding(.top, 14)
    }

    Text("Wants to \(Text(tool.wantsWhat))")
      .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .padding(.horizontal, 20)
      .padding(.top, 20)
      .padding(.bottom, 8)

    if let diff = tool.firstDiff {
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 8) {
          Text(verbatim: PermissionSubject.of(tool, folder: item.folder))
            .font(Typography.mono(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .truncationMode(.head)
          Spacer(minLength: 4)
          let counts = tool.diffCounts
          LineCounts(added: counts.added, removed: counts.removed, size: 13.5)
        }
        CompactDiff(diff: diff, inset: 10)
          .frame(maxHeight: 200, alignment: .top)
          .clipped()
          .background(Palette.card)
          .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
      }
      .padding(.horizontal, 16)
    } else {
      let rows = permissionFacts(tool: tool, folder: item.folder, destructive: destructive, proseUsedDescription: lastMsg == nil)
      InboxFactsCard(rows: rows)
        .padding(.horizontal, 16)
    }

    if destructive {
      HStack(spacing: 6) {
        Image(icon: .alert)
          .font(Typography.icon(14))
        Text("Destructive permissions cannot be batch-allowed.")
      }
      .font(Typography.scaled(13, relativeTo: .footnote))
      .foregroundStyle(Palette.danger)
      .padding(.horizontal, 20)
      .padding(.top, 10)
    }
  }

  private func permissionFacts(
    tool: ToolEntry, folder: String?, destructive: Bool, proseUsedDescription: Bool
  ) -> [InboxFactRowData] {
    var rows: [InboxFactRowData] = []
    let subject = PermissionSubject.of(tool, folder: folder)
    if tool.toolKind == .execute {
      rows.append(
        InboxFactRowData(
          id: "cmd",
          label: String(localized: "Command"),
          value: tool.rawInput ?? subject,
          mono: true
        )
      )
    } else {
      rows.append(
        InboxFactRowData(
          id: "target",
          label: String(localized: "Target"),
          value: subject,
          mono: true
        )
      )
    }
    if let folder, !folder.isEmpty {
      rows.append(
        InboxFactRowData(
          id: "in",
          label: String(localized: "In"),
          value: folder,
          mono: true
        )
      )
    }
    if destructive {
      if !proseUsedDescription, let impact = tool.description, !impact.isEmpty {
        rows.append(
          InboxFactRowData(
            id: "loses",
            label: String(localized: "Loses"),
            value: impact,
            mono: false,
            danger: true
          )
        )
      }
    } else if !proseUsedDescription, let desc = tool.description, !desc.isEmpty {
      rows.append(
        InboxFactRowData(
          id: "why",
          label: String(localized: "Reason"),
          value: desc
        )
      )
    }
    return rows
  }

  @ViewBuilder
  private func blockingDecisionBody(item: NeedItem, entry: DecisionEntry) -> some View {
    let ordered = entry.orderedOptions
    let pickedId = app.requests.asks.drafts.decisionOption(for: entry)
    let picked = ordered.first { $0.id == pickedId } ?? ordered.first

    if let prompt = entry.prompt, !prompt.isEmpty {
      Text(verbatim: prompt)
        .font(Typography.scaled(16, relativeTo: .body))
        .foregroundStyle(Palette.ink)
        .lineSpacing(4)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 20)
        .padding(.top, 14)
    }

    if entry.hasVisualPreviews && ordered.count <= 3 {
      let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: max(2, min(3, ordered.count)))
      LazyVGrid(columns: columns, spacing: 10) {
        ForEach(Array(ordered.enumerated()), id: \.element.id) { idx, option in
          let isOn = option.id == pickedId
          let letter = entry.optionLetter(for: option.id)
          let fallback = entry.fallbackImage(for: option, at: idx)
          Button {
            app.requests.asks.drafts.decisionSelection[entry.id] = option.id
          } label: {
            VStack(alignment: .leading, spacing: 0) {
              ZStack(alignment: .topTrailing) {
                DecisionPreviewView(
                  option: option, letter: letter, sessionId: item.sessionId ?? "", host: item.host,
                  fallbackImage: fallback
                )
                .frame(height: 86)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                if isOn {
                  Image(icon: .check)
                    .font(Typography.icon(12, .bold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(Palette.control, in: Circle())
                    .padding(6)
                }
              }
              Text(verbatim: option.isCurrent ? String(localized: "Current") : (letter ?? option.label))
                .font(Typography.scaled(14, .semibold, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .padding(.top, 8)
              Text(verbatim: option.label.isEmpty ? option.summary : option.label)
                .font(Typography.scaled(12.5, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
                .lineLimit(2)
              if option.recommended == true {
                Text("Recommended")
                  .font(Typography.scaled(11, .medium, relativeTo: .caption2))
                  .lineLimit(1)
                  .minimumScaleFactor(0.8)
                  .foregroundStyle(Palette.primaryInk)
                  .padding(.horizontal, 5)
                  .frame(height: 19)
                  .background(Palette.primaryBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                  .padding(.top, 6)
              }
            }
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(isOn ? Palette.control : Palette.line, lineWidth: isOn ? 2 : 0.5)
            )
            .background {
              if isOn {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                  .fill(Palette.controlTint)
                  .padding(-4)
              }
            }
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 20)
      .padding(.top, 16)
    } else {
      VStack(spacing: 8) {
        ForEach(Array(ordered.enumerated()), id: \.element.id) { idx, option in
          let isOn = option.id == pickedId
          Button {
            app.requests.asks.drafts.decisionSelection[entry.id] = option.id
          } label: {
            HStack(alignment: .top, spacing: 10) {
              Text(verbatim: option.isCurrent ? "•" : (entry.optionLetter(for: option.id) ?? "\(idx + 1)"))
                .font(Typography.scaled(13, .semibold, relativeTo: .caption))
                .foregroundStyle(isOn ? .white : Palette.ink2)
                .frame(width: 24, height: 24)
                .background(isOn ? Palette.control : Palette.subtle, in: Circle())
              VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                  Text(verbatim: option.label)
                    .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
                    .foregroundStyle(Palette.ink)
                  if option.recommended == true {
                    Text("Recommended")
                      .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
                      .foregroundStyle(Palette.primaryInk)
                      .padding(.horizontal, 6)
                      .frame(height: 19)
                      .background(Palette.primaryBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                  }
                }
                if !option.summary.isEmpty {
                  Text(verbatim: option.summary)
                    .font(Typography.scaled(13.5, relativeTo: .footnote))
                    .foregroundStyle(Palette.ink3)
                    .fixedSize(horizontal: false, vertical: true)
                }
              }
              Spacer(minLength: 0)
            }
            .padding(12)
            .background(isOn ? Palette.controlTint : Palette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isOn ? Palette.control : Palette.line, lineWidth: isOn ? 1.5 : 0.5)
            )
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 16)
      .padding(.top, 16)
    }

    if let thenText = picked?.then, !thenText.isEmpty {
      HStack(alignment: .top, spacing: 6) {
        Image(icon: .info)
          .font(Typography.icon(14))
          .padding(.top, 1)
        Text(verbatim: thenText)
      }
      .font(Typography.scaled(13, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .padding(.horizontal, 20)
      .padding(.top, 12)
    }
  }

  @ViewBuilder
  private func blockingGenericBody(
    item: NeedItem, asks: PendingAsks, view: TaskView?, routes: [InboxDetailRoute], index: Int?
  ) -> some View {
    NeedBody(
      item: item,
      asks: asks,
      view: view,
      openBelow: true,
      full: true,
      lastAgentMessage: item.sessionId.flatMap { asks.lastAgentMessage(item.host, $0) }
    ) {
      item.open(in: app, regular: sizeClass == .regular)
    }
    .padding(.horizontal, 16)
    .padding(.top, 14)
    .disabled(!item.host.state.isConnected)
    .onChange(of: asks.answeredHere(item.host, item.sessionId ?? "", entryId: item.entryId ?? item.suggestionId)) {
      _, answered in
      if answered {
        recordGenericBlockingDone(item: item, asks: asks, view: view)
        advanceAfterAction(from: routes, index: index)
      }
    }
  }

  private func recordGenericBlockingDone(item: NeedItem, asks: PendingAsks, view: TaskView?) {
    let tag = InboxCopy.blockingTag(for: item, asks: asks)
    let title = InboxCopy.blockingTitle(for: item, asks: asks, view: view)
    let agentName = item.bot(in: app)?.name ?? item.host.agentName(item.agentIds.first ?? "")
    let summary = item.sessionId.flatMap { item.host.summary($0) }
    let projectName = item.folder.map { item.host.projectName($0) } ?? String(localized: "No project")
    let outcome: (String, InboxDoneOutcomeTone) = {
      switch item.ask(asks) {
      case .plan?: return (String(localized: "Approved"), .ok)
      case .questions?: return (String(localized: "Answered"), .mute)
      default: return (String(localized: "Answered"), .ok)
      }
    }()
    app.agentInbox.recordDoneBlocking(
      DoneBlockingRecord(
        id: item.id,
        hostId: item.host.id,
        sessionId: item.sessionId,
        taskId: item.node?.task?.id,
        botId: item.bot(in: app)?.ref.botId,
        agentId: item.agentIds.first,
        agentName: agentName,
        title: title,
        taskTitle: item.name(in: app),
        projectName: projectName,
        branch: summary?.branch,
        context: nil,
        tagLabel: tag.label,
        tagTone: tag.tone,
        outcomeLabel: outcome.0,
        outcomeTone: outcome.1,
        answeredAt: Date.now.timeIntervalSince1970 * 1000
      )
    )
  }

  @ViewBuilder
  private func blockingTaskCard(item: NeedItem, summary: SessionSummary?, view: TaskView?) -> some View {
    let task = item.node?.task
    let title = task?.title ?? summary?.shownTitle ?? item.title
    let steps = task?.steps.map(\.state) ?? sessionRingStates(summary: summary, waiting: true)
    let subtitle: String = {
      if let task, !task.steps.isEmpty {
        let stepNum = task.at ?? min(task.steps.count, task.steps.count { $0.state == .done } + 1)
        let artifactsCount = view?.rounds.compactMap(\.document).count ?? 0
        if artifactsCount > 0 {
          return String(localized: "Step \(stepNum) of \(task.steps.count) · \(artifactsCount) artifacts")
        }
        return String(localized: "Step \(stepNum) of \(task.steps.count)")
      }
      if let summary, let plan = summary.plan, plan.total > 0 {
        let stepNum = min(plan.total, plan.done + 1)
        let artifactsCount = app.overview.outputs(hostId: item.host.id, sessionId: summary.id)?.artifacts.count ?? 0
        if artifactsCount > 0 {
          return String(localized: "Step \(stepNum) of \(plan.total) · \(artifactsCount) artifacts")
        }
        return String(localized: "Step \(stepNum) of \(plan.total)")
      }
      if let pr = summary?.pr {
        return String(localized: "PR #\(pr.number)")
      }
      return String(localized: "Open session")
    }()

    InboxTaskSummaryCard(
      title: title,
      subtitle: subtitle,
      status: .waitingOnYou,
      ringStates: steps,
      ended: false
    ) {
      item.open(in: app, regular: sizeClass == .regular)
    }
  }

  @ViewBuilder
  private func blockingDock(
    item: NeedItem, ask: OpenRequest?, agentName: String, routes: [InboxDetailRoute], index: Int?
  ) -> some View {
    let connected = item.host.state.isConnected
    switch ask {
    case .permission(let tool):
      let destructive = tool.effectivePermissionRisk == .destructive
      let allowOption = tool.permission?.options.first { $0.kind == .allowOnce }
        ?? tool.permission?.options.first { $0.kind.allows }
      let denyOption = tool.permission?.options.first { $0.kind == .rejectOnce }
        ?? tool.permission?.options.first { !$0.kind.allows }
      let alwaysOption = destructive ? nil : tool.permission?.options.first { $0.kind == .allowAlways }
      let trimmedNote = replyText.trimmingCharacters(in: .whitespacesAndNewlines)

      InboxGlassDock(
        placeholder: String(localized: "Add a note for \(agentName)"),
        text: $replyText,
        canSendText: !trimmedNote.isEmpty && connected && !busy,
        onSendText: {
          guard let denyOption else { return }
          submitPermission(
            item: item, tool: tool, option: denyOption, note: trimmedNote,
            outcomeLabel: String(localized: "Denied"), outcomeTone: .danger, routes: routes, index: index
          )
        }
      ) {
        HStack(spacing: 8) {
          Button(LocalizedStringResource("Inbox action: Later", defaultValue: "Later")) {
            app.agentInbox.deferBlocking(item.id)
            advanceAfterAction(from: routes, index: index)
          }
          .buttonStyle(InboxDockButtonStyle(kind: .later))
          .frame(maxWidth: 88)

          if let denyOption {
            Button {
              submitPermission(
                item: item, tool: tool, option: denyOption, note: trimmedNote.isEmpty ? nil : trimmedNote,
                outcomeLabel: String(localized: "Denied"), outcomeTone: .danger, routes: routes, index: index
              )
            } label: {
              HStack(spacing: 5) {
                Image(icon: .close)
                  .font(Typography.icon(15, .semibold))
                  .foregroundStyle(Palette.dangerStrong)
                Text("Deny")
              }
            }
            .buttonStyle(InboxDockButtonStyle(kind: .secondary))
            .disabled(!connected || busy)
          }

          if let allowOption {
            Button {
              submitPermission(
                item: item, tool: tool, option: allowOption, note: trimmedNote.isEmpty ? nil : trimmedNote,
                outcomeLabel: String(localized: "Allowed once"), outcomeTone: .ok, routes: routes, index: index
              )
            } label: {
              HStack(spacing: 5) {
                Image(icon: .check)
                  .font(Typography.icon(15, .semibold))
                Text("Allow once")
              }
            }
            .buttonStyle(InboxDockButtonStyle(kind: destructive ? .dangerOutline : .primary))
            .disabled(!connected || busy)
            .contextMenu {
              if let alwaysOption {
                Button("Always allow") {
                  submitPermission(
                    item: item, tool: tool, option: alwaysOption, note: trimmedNote.isEmpty ? nil : trimmedNote,
                    outcomeLabel: String(localized: "Always allowed"), outcomeTone: .ok, routes: routes, index: index
                  )
                }
              }
            }
          }
        }
      }
      .padding(.horizontal, 12)
      .padding(.bottom, dockBottomPadding)

    case .decision(let entry):
      let ordered = entry.orderedOptions
      let pickedId = app.requests.asks.drafts.decisionOption(for: entry)
      let pickedOption = ordered.first { $0.id == pickedId } ?? ordered.first
      let pickLabel = pickedOption.map { entry.shortLabel(for: $0) } ?? ""
      let trimmedNote = replyText.trimmingCharacters(in: .whitespacesAndNewlines)

      InboxGlassDock(
        placeholder: String(localized: "Add a note for \(agentName)"),
        text: $replyText,
        canSendText: !trimmedNote.isEmpty && connected && !busy,
        onSendText: {
          submitDecision(
            item: item, entry: entry, kind: .revise, optionId: pickedOption?.id, note: trimmedNote,
            outcomeLabel: String(localized: "Asked for another version"), outcomeTone: .mute,
            routes: routes, index: index
          )
        }
      ) {
        HStack(spacing: 8) {
          Button(LocalizedStringResource("Inbox action: Later", defaultValue: "Later")) {
            app.agentInbox.deferBlocking(item.id)
            advanceAfterAction(from: routes, index: index)
          }
          .buttonStyle(InboxDockButtonStyle(kind: .later))
          .frame(maxWidth: 82)

          Button("None") {
            submitDecision(
              item: item, entry: entry, kind: .none, optionId: nil, note: trimmedNote.isEmpty ? nil : trimmedNote,
              outcomeLabel: String(localized: "None of these"), outcomeTone: .danger, routes: routes, index: index
            )
          }
          .buttonStyle(InboxDockButtonStyle(kind: .secondary))
          .disabled(!connected || busy)

          Button {
            guard let pickedOption else { return }
            submitDecision(
              item: item, entry: entry, kind: .pick, optionId: pickedOption.id,
              note: trimmedNote.isEmpty ? nil : trimmedNote,
              outcomeLabel: String(localized: "Picked \(pickLabel)"), outcomeTone: .ok, routes: routes, index: index
            )
          } label: {
            HStack(spacing: 5) {
              Image(icon: .check).font(Typography.icon(15, .semibold))
              Text("Pick \(pickLabel)")
            }
          }
          .buttonStyle(InboxDockButtonStyle(kind: .primary))
          .disabled(!connected || busy || pickedOption == nil)
        }
      }
      .padding(.horizontal, 12)
      .padding(.bottom, dockBottomPadding)

    default:
      HStack(spacing: 8) {
        Button(LocalizedStringResource("Inbox action: Later", defaultValue: "Later")) {
          app.agentInbox.deferBlocking(item.id)
          advanceAfterAction(from: routes, index: index)
        }
        .buttonStyle(InboxDockButtonStyle(kind: .later))
        .frame(maxWidth: 96)

        Button {
          item.open(in: app, regular: sizeClass == .regular)
        } label: {
          HStack(spacing: 6) {
            Text(item.node?.isTask == true ? "Open task" : "Open session")
            Image(icon: .chevronRight).font(Typography.icon(14, .semibold))
          }
        }
        .buttonStyle(InboxDockButtonStyle(kind: .secondary))
      }
      .padding(8)
      .kettuGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous), fallback: .tray)
      .padding(.horizontal, 12)
      .padding(.bottom, dockBottomPadding)
    }
  }

  private func submitPermission(
    item: NeedItem,
    tool: ToolEntry,
    option: PendingPermission.Option,
    note: String?,
    outcomeLabel: String,
    outcomeTone: InboxDoneOutcomeTone,
    routes: [InboxDetailRoute],
    index: Int?
  ) {
    guard !busy, let sessionId = item.sessionId, let requestId = tool.permission?.requestId else { return }
    let asks = app.requests.asks
    let entryId = item.entryId ?? tool.id
    let title = InboxCopy.blockingTitle(for: item, asks: asks, view: app.requests.view(item))
    let tag = InboxCopy.blockingTag(for: item, asks: asks)
    let agentName = item.bot(in: app)?.name ?? item.host.agentName(item.agentIds.first ?? "")
    let summary = item.host.summary(sessionId)
    let projectName = item.folder.map { item.host.projectName($0) } ?? String(localized: "No project")

    busy = true
    inlineError = nil
    Task { @MainActor in
      defer { busy = false }
      if option.kind.allows, !(await AppLock.mayAllow()) { return }
      asks.answered(item.host, sessionId, entryId: entryId)
      do {
        try await item.host.client.respondToPermission(
          sessionId, requestId: requestId, optionId: option.id, note: note)
        app.agentInbox.recordDoneBlocking(
          DoneBlockingRecord(
            id: item.id,
            hostId: item.host.id,
            sessionId: sessionId,
            taskId: item.node?.task?.id,
            botId: item.bot(in: app)?.ref.botId,
            agentId: item.agentIds.first,
            agentName: agentName,
            title: title,
            taskTitle: item.name(in: app),
            projectName: projectName,
            branch: summary?.branch,
            context: tool.description,
            tagLabel: tag.label,
            tagTone: tag.tone,
            outcomeLabel: outcomeLabel,
            outcomeTone: outcomeTone,
            answeredAt: Date.now.timeIntervalSince1970 * 1000
          )
        )
        advanceAfterAction(from: routes, index: index)
      } catch let error as HostRequestError where error.answeredAlready || error.code == "not_found" {
        advanceAfterAction(from: routes, index: index)
      } catch {
        let message = item.host.words(for: error)
        asks.answerFailed(item.host, sessionId, entryId: entryId, message)
        inlineError = message
      }
    }
  }

  private func submitDecision(
    item: NeedItem,
    entry: DecisionEntry,
    kind: DecisionAnswerKind,
    optionId: String?,
    note: String?,
    outcomeLabel: String,
    outcomeTone: InboxDoneOutcomeTone,
    routes: [InboxDetailRoute],
    index: Int?
  ) {
    guard !busy, let sessionId = item.sessionId else { return }
    let asks = app.requests.asks
    let entryId = item.entryId ?? entry.id
    let title = entry.title.isEmpty ? String(localized: "Decision") : entry.title
    let agentName = item.bot(in: app)?.name ?? item.host.agentName(item.agentIds.first ?? "")
    let summary = item.host.summary(sessionId)
    let projectName = item.folder.map { item.host.projectName($0) } ?? String(localized: "No project")

    busy = true
    inlineError = nil
    Task { @MainActor in
      defer { busy = false }
      if kind == .pick, !(await AppLock.mayAllow()) { return }
      asks.answered(item.host, sessionId, entryId: entryId)
      do {
        _ = try await item.host.client.answerDecision(
          sessionId, entryId: entry.id, kind: kind, optionId: optionId, note: note)
        app.agentInbox.recordDoneBlocking(
          DoneBlockingRecord(
            id: item.id,
            hostId: item.host.id,
            sessionId: sessionId,
            taskId: item.node?.task?.id,
            botId: item.bot(in: app)?.ref.botId,
            agentId: item.agentIds.first,
            agentName: agentName,
            title: title,
            taskTitle: item.name(in: app),
            projectName: projectName,
            branch: summary?.branch,
            context: entry.prompt,
            tagLabel: String(localized: "Decision"),
            tagTone: .wait,
            outcomeLabel: outcomeLabel,
            outcomeTone: outcomeTone,
            answeredAt: Date.now.timeIntervalSince1970 * 1000
          )
        )
        advanceAfterAction(from: routes, index: index)
      } catch let error as HostRequestError where error.answeredAlready || error.code == "not_found" {
        advanceAfterAction(from: routes, index: index)
      } catch {
        let message = item.host.words(for: error)
        asks.answerFailed(item.host, sessionId, entryId: entryId, message)
        inlineError = message
      }
    }
  }

  // MARK: - 2. Non-Blocking AgentInboxItem Page (Open & Done)

  @ViewBuilder
  private func messagePage(hostId: String, itemId: String, routes: [InboxDetailRoute], index: Int?) -> some View {
    if let scoped = app.agentInbox.item(hostId: hostId, itemId: itemId) {
      let item = scoped.item
      let host = app.host(hostId)
      let bot = item.botId.flatMap { host?.bot($0) }
      let summary = host?.summary(item.sessionId)
      let task = item.taskId.flatMap { host?.tasks[$0] }
      let agentId = item.agentId ?? item.harness ?? summary?.agentId
      let agentName = bot?.name ?? item.agentName ?? host?.agentName(agentId ?? "") ?? String(localized: "Agent")
      let projectPath = item.projectPath ?? task?.projectPath ?? summary?.projectPath
      let projectName = projectPath.map { host?.projectName($0) ?? URL(fileURLWithPath: $0).lastPathComponent }
        ?? String(localized: "No project")
      let projectIcon = projectPath.flatMap { host?.projectIcon($0) }
      let branch = summary?.branch
      let errMsg = inlineError ?? app.agentInbox.error(for: scoped.id)

      ZStack(alignment: .bottom) {
        ScrollView {
          VStack(alignment: .leading, spacing: 0) {
            readingHeader(
              agentId: agentId,
              bot: bot,
              agentName: agentName,
              host: host,
              tagLabel: InboxCopy.messageTagString(item.kind),
              tagTone: item.kind.tone,
              timestampMs: item.status == .done ? item.doneAt : item.createdAt,
              title: item.title,
              projectName: projectName,
              projectIcon: projectIcon,
              branch: branch
            )

            if let context = item.context, !context.isEmpty {
              Text(verbatim: context)
                .font(Typography.scaled(16, relativeTo: .body))
                .foregroundStyle(Palette.ink)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 20)
                .padding(.top, 14)
            }

            if item.status == .done {
              messageDoneBanner(item: item)
            }

            if let link = item.link {
              messageLinkCard(link: link)
                .padding(.horizontal, 16)
                .padding(.top, 16)
            }

            if let options = item.options, !options.isEmpty {
              messageOptionsView(item: item, options: options, host: host)
            }

            if let facts = item.facts, !facts.isEmpty {
              let rows = facts.enumerated().map { idx, fact in
                InboxFactRowData(
                  id: "\(idx):\(fact.label)",
                  label: fact.label,
                  value: fact.value,
                  mono: fact.mono == true,
                  danger: item.kind == .failed && idx == facts.count - 1 && fact.mono != true
                )
              }
              InboxFactsCard(rows: rows)
                .padding(.horizontal, 16)
                .padding(.top, 16)
            }

            if let artifacts = item.artifacts, !artifacts.isEmpty, let host {
              messageArtifactsCard(artifacts: artifacts, host: host)
                .padding(.horizontal, 16)
                .padding(.top, 16)
            }

            if item.status == .open, let suggestions = item.suggestions, !suggestions.isEmpty {
              InboxFlowChips(spacing: 8, lineSpacing: 8) {
                ForEach(suggestions.prefix(6), id: \.self) { chip in
                  let active = replyText == chip
                  Button {
                    withAnimation(.snappy(duration: 0.16)) {
                      replyText = active ? "" : chip
                    }
                  } label: {
                    Text(verbatim: chip)
                      .font(Typography.scaled(15, active ? .medium : .regular, relativeTo: .subheadline))
                      .foregroundStyle(active ? Palette.primaryInk : Palette.ink)
                      .padding(.horizontal, 14)
                      .frame(height: 36)
                      .background(
                        active ? Palette.primaryBg : Palette.card,
                        in: Capsule()
                      )
                      .overlay(
                        Capsule()
                          .strokeBorder(active ? Palette.control : Palette.line, lineWidth: active ? 1 : 0.5)
                      )
                      .shadow(color: .black.opacity(active ? 0 : 0.04), radius: 2, y: 1)
                  }
                  .buttonStyle(.plain)
                }
              }
              .padding(.horizontal, 20)
              .padding(.top, 16)
            }

            if item.status == .open {
              messageInfoNote(item: item, agentName: agentName, summary: summary, task: task)
            }

            if let errMsg, !errMsg.isEmpty {
              Banner(tone: .bad, icon: .alert) {
                Text(verbatim: errMsg).fixedSize(horizontal: false, vertical: true)
              }
              .padding(.horizontal, 20)
              .padding(.top, 12)
            }

            messageTaskCard(item: item, host: host, task: task, summary: summary)
              .padding(.horizontal, 16)
              .padding(.top, 20)

            Color.clear.frame(height: dockHeight + 36)
          }
        }

        if item.status == .open {
          messageOpenDock(item: item, host: host, agentName: agentName, routes: routes, index: index)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { dockHeight = max(84, $0) }
        } else {
          messageDoneDock(item: item, host: host, routes: routes, index: index)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { dockHeight = max(72, $0) }
        }
      }
    } else {
      missingState
    }
  }

  private func messageDoneBanner(item: AgentInboxItem) -> some View {
    let outcome = InboxCopy.doneOutcome(for: item)
    return VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        InboxDoneOutcomeTag(text: outcome.label, tone: outcome.tone)
        Spacer(minLength: 0)
        Text(verbatim: InboxCopy.doneClock(item.doneAt))
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .monospacedDigit()
      }
      if let text = item.done?.outcomeText, !text.isEmpty, text != outcome.label {
        Text(verbatim: text)
          .font(Typography.scaled(14, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink2)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(14)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .padding(.horizontal, 16)
    .padding(.top, 16)
  }

  private func messageLinkCard(link: AgentInboxLink) -> some View {
    Button {
      if let url = URL(string: link.url) { openURL(url) }
    } label: {
      HStack(spacing: 12) {
        Image(icon: .external)
          .font(Typography.icon(19))
          .foregroundStyle(Palette.ink)
          .frame(width: 24)
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: link.label)
            .font(Typography.scaled(15.5, .medium, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          Text(verbatim: link.subtitle ?? (URL(string: link.url)?.host ?? link.url))
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
        }
        Spacer(minLength: 4)
        Image(icon: .chevronRight)
          .font(Typography.icon(15))
          .foregroundStyle(Palette.faint)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 12)
      .frame(minHeight: 58)
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 16, style: .continuous)
          .strokeBorder(Palette.line, lineWidth: 0.5)
      )
      .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
    .buttonStyle(RowPressStyle())
  }

  @ViewBuilder
  private func messageOptionsView(item: AgentInboxItem, options: [AgentInboxOption], host: HostModel?) -> some View {
    let isDone = item.status == .done
    let doneOptionId: String? = {
      if case .reply(let opt, _)? = item.done?.answer { return opt }
      return nil
    }()
    let activeId = isDone ? (doneOptionId ?? item.recommendedOption?.id) : (selectedOptionId ?? item.recommendedOption?.id)
    let useThreeColumnGrid =
      (item.renderKind == .pick || item.kind == .defaultChosen || item.hasVisualPreviews)
      && options.count <= 3
      && !options.contains { !($0.pros ?? []).isEmpty || !($0.cons ?? []).isEmpty }

    if useThreeColumnGrid {
      let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: max(2, min(3, options.count)))
      LazyVGrid(columns: columns, spacing: 10) {
        ForEach(options) { option in
          let isOn = option.id == activeId
          Button {
            guard !isDone else { return }
            withAnimation(.snappy(duration: 0.16)) { selectedOptionId = option.id }
          } label: {
            VStack(alignment: .leading, spacing: 0) {
              ZStack(alignment: .topTrailing) {
                InboxOptionPreviewView(option: option, sessionId: item.sessionId, host: host)
                  .frame(height: 86)
                  .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                if isOn {
                  Image(icon: .check)
                    .font(Typography.icon(12, .bold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(Palette.control, in: Circle())
                    .padding(6)
                }
              }
              Text(verbatim: option.title)
                .font(Typography.scaled(14, .semibold, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .padding(.top, 8)
              if let summary = option.summary, !summary.isEmpty {
                Text(verbatim: summary)
                  .font(Typography.scaled(12.5, relativeTo: .caption))
                  .foregroundStyle(Palette.ink3)
                  .lineLimit(2)
              }
              if option.recommended == true {
                Text("Recommended")
                  .font(Typography.scaled(11, .medium, relativeTo: .caption2))
                  .lineLimit(1)
                  .minimumScaleFactor(0.8)
                  .foregroundStyle(Palette.primaryInk)
                  .padding(.horizontal, 5)
                  .frame(height: 19)
                  .background(Palette.primaryBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                  .padding(.top, 6)
              }
            }
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(isOn ? Palette.control : Palette.line, lineWidth: isOn ? 2 : 0.5)
            )
            .background {
              if isOn {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                  .fill(Palette.controlTint)
                  .padding(-4)
              }
            }
          }
          .buttonStyle(.plain)
          .disabled(isDone)
        }
      }
      .padding(.horizontal, 20)
      .padding(.top, 16)
    } else {
      VStack(spacing: 8) {
        ForEach(Array(options.enumerated()), id: \.element.id) { idx, option in
          let isOn = option.id == activeId
          let pros = (option.pros ?? []).prefix(3)
          let cons = (option.cons ?? []).prefix(3)
          Button {
            guard !isDone else { return }
            withAnimation(.snappy(duration: 0.16)) { selectedOptionId = option.id }
          } label: {
            HStack(alignment: .top, spacing: 10) {
              Text(verbatim: "\(idx + 1)")
                .font(Typography.scaled(13, .semibold, relativeTo: .caption))
                .foregroundStyle(isOn ? .white : Palette.ink2)
                .frame(width: 24, height: 24)
                .background(isOn ? Palette.control : Palette.subtle, in: Circle())
                .padding(.top, 1)

              VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                  Text(verbatim: option.title)
                    .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
                    .foregroundStyle(Palette.ink)
                  if option.recommended == true {
                    Text("Recommended")
                      .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
                      .foregroundStyle(Palette.primaryInk)
                      .padding(.horizontal, 6)
                      .frame(height: 19)
                      .background(Palette.primaryBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                  }
                }
                if let summary = option.summary, !summary.isEmpty {
                  Text(verbatim: summary)
                    .font(Typography.scaled(13.5, relativeTo: .footnote))
                    .foregroundStyle(Palette.ink3)
                    .fixedSize(horizontal: false, vertical: true)
                }
                if isOn && (!pros.isEmpty || !cons.isEmpty) {
                  VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(pros), id: \.self) { pro in
                      HStack(alignment: .top, spacing: 5) {
                        Text(verbatim: "+").fontWeight(.semibold).foregroundStyle(Palette.success)
                        Text(verbatim: pro).foregroundStyle(Palette.ink2)
                      }
                      .font(Typography.scaled(13, relativeTo: .footnote))
                    }
                    ForEach(Array(cons), id: \.self) { con in
                      HStack(alignment: .top, spacing: 5) {
                        Text(verbatim: "–").fontWeight(.semibold).foregroundStyle(Palette.danger)
                        Text(verbatim: con).foregroundStyle(Palette.ink2)
                      }
                      .font(Typography.scaled(13, relativeTo: .footnote))
                    }
                  }
                  .padding(.top, 4)
                }
              }
              Spacer(minLength: 0)
            }
            .padding(12)
            .background(
              isOn ? Palette.controlTint : Palette.card,
              in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay(
              RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isOn ? Palette.control : Palette.line, lineWidth: isOn ? 1.5 : 0.5)
            )
          }
          .buttonStyle(.plain)
          .disabled(isDone)
        }
      }
      .padding(.horizontal, 16)
      .padding(.top, 16)
    }
  }

  private func messageArtifactsCard(artifacts: [AgentInboxArtifact], host: HostModel) -> some View {
    VStack(spacing: 0) {
      ForEach(Array(artifacts.enumerated()), id: \.element.id) { idx, artifact in
        if idx > 0 {
          Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 46)
        }
        Button {
          app.open(.artifact(hostId: host.id, id: artifact.id, sheet: nil))
        } label: {
          HStack(spacing: 12) {
            Image(icon: .artifacts)
              .font(Typography.icon(18))
              .foregroundStyle(Palette.control)
              .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
              Text(verbatim: artifact.title)
                .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
              let meta = [artifact.kind, artifact.version.map { "v\($0)" }].compactMap { $0 }.joined(separator: " · ")
              Text(verbatim: meta.isEmpty ? String(localized: "Artifact") : meta)
                .font(Typography.scaled(12.5, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
            }
            Spacer(minLength: 4)
            Image(icon: .chevronRight).font(Typography.icon(15)).foregroundStyle(Palette.faint)
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 10)
          .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
      }
    }
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
  }

  @ViewBuilder
  private func messageInfoNote(
    item: AgentInboxItem, agentName: String, summary: SessionSummary?, task: TaskSummary?
  ) -> some View {
    let noteText: String? = {
      switch item.kind {
      case .defaultChosen:
        if let rec = item.recommendedOption {
          return String(localized: "\(agentName) kept working with \(rec.title). This does not stop it.")
        }
        return String(localized: "\(agentName) kept working with the default. This does not stop it.")
      case .handOff:
        let isRunning = (task?.status == .running) || (summary?.working == true)
        return isRunning
          ? String(localized: "The session is running. Your answer goes back to it.")
          : String(localized: "The session finished. Your answer goes back to it.")
      default:
        return nil
      }
    }()

    if let noteText {
      HStack(alignment: .top, spacing: 6) {
        Image(icon: .info)
          .font(Typography.icon(14))
          .padding(.top, 1)
        Text(verbatim: noteText)
      }
      .font(Typography.scaled(13, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .padding(.horizontal, 20)
      .padding(.top, 12)
    }
  }

  @ViewBuilder
  private func messageTaskCard(
    item: AgentInboxItem, host: HostModel?, task: TaskSummary?, summary: SessionSummary?
  ) -> some View {
    // Non-blocking messages NEVER show "Waiting on you"; always show the real live task/session status.
    let status: InboxTaskCardStatus = {
      if let task {
        if task.error { return .failed }
        switch task.status {
        case .running: return .running
        case .done: return .finished
        case .dropped, .cancelled, .unknown: return .paused
        }
      }
      if let summary {
        if summary.status == .failed || summary.attention == .error { return .failed }
        if summary.working { return .running }
        if summary.lastTurn?.reason == .cancelled { return .paused }
        return .finished
      }
      return item.kind == .failed ? .failed : .finished
    }()

    let ringStates: [StepState] = {
      if let task, !task.steps.isEmpty { return task.steps.map(\.state) }
      if let summary { return sessionRingStates(summary: summary, waiting: false) }
      switch status {
      case .running: return [.running]
      case .finished: return [.done]
      case .failed: return [.error]
      case .paused, .waitingOnYou: return [.waiting]
      }
    }()

    let title = task?.title ?? (item.taskTitle.isEmpty ? (summary?.shownTitle ?? item.title) : item.taskTitle)
    let subtitle: String = {
      var parts: [String] = []
      if let task, !task.steps.isEmpty {
        let done = task.steps.count { $0.state == .done }
        if task.status == .running {
          let at = task.at ?? min(task.steps.count, done + 1)
          parts.append(String(localized: "Step \(at) of \(task.steps.count)"))
        } else {
          parts.append(String(localized: "\(done) of \(task.steps.count) steps"))
        }
      } else if let summary, let plan = summary.plan, plan.total > 0 {
        if status == .running {
          let at = min(plan.total, plan.done + 1)
          parts.append(String(localized: "Step \(at) of \(plan.total)"))
        } else {
          parts.append(String(localized: "\(plan.done) of \(plan.total) steps"))
        }
      }
      if let pr = summary?.pr {
        parts.append(String(localized: "PR #\(pr.number)"))
      } else {
        let count = item.artifacts?.count
          ?? (host.flatMap { app.overview.outputs(hostId: $0.id, sessionId: item.sessionId)?.artifacts.count } ?? 0)
        if count == 1 {
          parts.append(String(localized: "1 artifact"))
        } else if count > 1 {
          parts.append(String(localized: "\(count) artifacts"))
        }
      }
      if parts.isEmpty {
        return task != nil ? String(localized: "Open task") : String(localized: "Open session")
      }
      return parts.joined(separator: " · ")
    }()

    InboxTaskSummaryCard(
      title: title,
      subtitle: subtitle,
      status: status,
      ringStates: ringStates,
      ended: status == .paused
    ) {
      guard let host else { return }
      if let task {
        app.open(TaskRef(hostId: host.id, taskId: task.id))
      } else if let botId = item.botId {
        app.open(BotRef(hostId: host.id, botId: botId))
      } else {
        app.open(SessionRef(hostId: host.id, sessionId: item.sessionId), regular: sizeClass == .regular)
      }
    }
  }

  @ViewBuilder
  private func messageOpenDock(
    item: AgentInboxItem, host: HostModel?, agentName: String, routes: [InboxDetailRoute], index: Int?
  ) -> some View {
    let connected = host?.state.isConnected == true
    let trimmed = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
    let activeOptionId = selectedOptionId ?? item.recommendedOption?.id
    let activeOption = item.options?.first { $0.id == activeOptionId }
    let recommendedOption = item.recommendedOption
    let isPick = item.renderKind == .pick || item.kind == .defaultChosen
    let isApproval = item.renderKind == .approval
    let isQuestion = item.renderKind == .question && (item.options?.isEmpty ?? true)
    let placeholder =
      isQuestion
      ? String(localized: "Answer \(agentName)")
      : String(localized: "Add a note for \(agentName)")

    InboxGlassDock(
      placeholder: placeholder,
      text: $replyText,
      canSendText: !trimmed.isEmpty && connected && !busy,
      onSendText: {
        guard let host else { return }
        submitMessageAnswer(
          host: host,
          item: item,
          answer: .reply(option: activeOption?.id, text: trimmed),
          label: nil,
          routes: routes,
          index: index
        )
      }
    ) {
      HStack(spacing: 8) {
        Button(LocalizedStringResource("Inbox action: Later", defaultValue: "Later")) {
          guard let host else { return }
          submitMessageLater(host: host, item: item, routes: routes, index: index)
        }
        .buttonStyle(InboxDockButtonStyle(kind: .later))
        .frame(maxWidth: 88)
        .disabled(!connected || busy)

        if isPick, let activeOption {
          let keepingDefault =
            item.kind == .defaultChosen && activeOption.id == recommendedOption?.id && trimmed.isEmpty
          let buttonTitle: String =
            keepingDefault
            ? String(localized: "Send · keep \(activeOption.title)")
            : String(localized: "Send · \(activeOption.title)")
          Button {
            guard let host else { return }
            let answerLabel = keepingDefault ? String(localized: "Kept the default") : nil
            submitMessageAnswer(
              host: host,
              item: item,
              answer: .reply(option: activeOption.id, text: trimmed.isEmpty ? nil : trimmed),
              label: answerLabel,
              routes: routes,
              index: index
            )
          } label: {
            HStack(spacing: 6) {
              Image(icon: .send).font(Typography.icon(15, .medium))
              Text(verbatim: buttonTitle)
            }
          }
          .buttonStyle(InboxDockButtonStyle(kind: .primary))
          .disabled(!connected || busy)
        } else if isApproval {
          Button {
            guard let host else { return }
            submitMessageAnswer(
              host: host,
              item: item,
              answer: trimmed.isEmpty ? .decline : .reply(option: nil, text: trimmed),
              label: trimmed.isEmpty ? String(localized: "Declined") : nil,
              routes: routes,
              index: index
            )
          } label: {
            HStack(spacing: 5) {
              Image(icon: .close).font(Typography.icon(15, .semibold)).foregroundStyle(Palette.dangerStrong)
              Text("Decline")
            }
          }
          .buttonStyle(InboxDockButtonStyle(kind: .secondary))
          .disabled(!connected || busy)

          Button {
            guard let host else { return }
            submitMessageAnswer(
              host: host,
              item: item,
              answer: trimmed.isEmpty ? .approve : .reply(option: nil, text: trimmed),
              label: trimmed.isEmpty ? String(localized: "Approved") : nil,
              routes: routes,
              index: index
            )
          } label: {
            HStack(spacing: 5) {
              Image(icon: .check).font(Typography.icon(15, .semibold))
              Text(trimmed.isEmpty ? "Approve" : "Send")
            }
          }
          .buttonStyle(InboxDockButtonStyle(kind: .primary))
          .disabled(!connected || busy)
        } else if isQuestion {
          if !trimmed.isEmpty {
            Button {
              guard let host else { return }
              submitMessageAnswer(
                host: host,
                item: item,
                answer: .reply(option: nil, text: trimmed),
                label: nil,
                routes: routes,
                index: index
              )
            } label: {
              HStack(spacing: 6) {
                Image(icon: .send).font(Typography.icon(15, .medium))
                Text("Send")
              }
            }
            .buttonStyle(InboxDockButtonStyle(kind: .primary))
            .disabled(!connected || busy)
          } else {
            Button {
              guard let host else { return }
              submitMessageArchive(host: host, item: item, routes: routes, index: index)
            } label: {
              HStack(spacing: 6) {
                Image(icon: .archive).font(Typography.icon(16))
                Text("Archive")
              }
            }
            .buttonStyle(InboxDockButtonStyle(kind: .secondary))
            .disabled(!connected || busy)
          }
        } else {
          Button {
            guard let host else { return }
            submitMessageArchive(host: host, item: item, routes: routes, index: index)
          } label: {
            HStack(spacing: 5) {
              Image(icon: .archive).font(Typography.icon(15))
              Text("Archive")
            }
          }
          .buttonStyle(InboxDockButtonStyle(kind: .secondary))
          .disabled(!connected || busy)

          Button {
            guard let host else { return }
            submitMessageAnswer(
              host: host,
              item: item,
              answer: .reply(option: activeOption?.id, text: trimmed.isEmpty ? nil : trimmed),
              label: nil,
              routes: routes,
              index: index
            )
          } label: {
            HStack(spacing: 5) {
              Image(icon: .send).font(Typography.icon(15, .medium))
              Text("Send")
            }
          }
          .buttonStyle(InboxDockButtonStyle(kind: .primary))
          .disabled(!connected || busy || (activeOption == nil && trimmed.isEmpty))
        }
      }
    }
    .padding(.horizontal, 12)
    .padding(.bottom, dockBottomPadding)
  }

  @ViewBuilder
  private func messageDoneDock(
    item: AgentInboxItem, host: HostModel?, routes: [InboxDetailRoute], index: Int?
  ) -> some View {
    let connected = host?.state.isConnected == true
    HStack(spacing: 8) {
      Button {
        guard let host else { return }
        busy = true
        Task { @MainActor in
          defer { busy = false }
          let ok = await app.agentInbox.reopen(host: host, item: item)
          if ok { advanceAfterAction(from: routes, index: index) }
        }
      } label: {
        HStack(spacing: 6) {
          Image(icon: .undo).font(Typography.icon(15))
          Text("Reopen")
        }
      }
      .buttonStyle(InboxDockButtonStyle(kind: .secondary))
      .disabled(!connected || busy)

      if let host {
        Button {
          if let taskId = item.taskId {
            app.open(TaskRef(hostId: host.id, taskId: taskId))
          } else {
            app.open(SessionRef(hostId: host.id, sessionId: item.sessionId), regular: sizeClass == .regular)
          }
        } label: {
          Text(item.taskId != nil ? "Open task" : "Open session")
        }
        .buttonStyle(InboxDockButtonStyle(kind: .primary))
      }
    }
    .padding(8)
    .kettuGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous), fallback: .tray)
    .padding(.horizontal, 12)
    .padding(.bottom, dockBottomPadding)
  }

  private func submitMessageAnswer(
    host: HostModel,
    item: AgentInboxItem,
    answer: AgentInboxAnswer,
    label: String?,
    routes: [InboxDetailRoute],
    index: Int?
  ) {
    guard !busy else { return }
    busy = true
    inlineError = nil
    Task { @MainActor in
      defer { busy = false }
      let ok = await app.agentInbox.answer(host: host, item: item, answer: answer, label: label)
      if ok { advanceAfterAction(from: routes, index: index) }
    }
  }

  private func submitMessageArchive(
    host: HostModel, item: AgentInboxItem, routes: [InboxDetailRoute], index: Int?
  ) {
    guard !busy else { return }
    busy = true
    inlineError = nil
    Task { @MainActor in
      defer { busy = false }
      let ok = await app.agentInbox.archive(host: host, item: item)
      if ok { advanceAfterAction(from: routes, index: index) }
    }
  }

  private func submitMessageLater(
    host: HostModel, item: AgentInboxItem, routes: [InboxDetailRoute], index: Int?
  ) {
    guard !busy else { return }
    busy = true
    inlineError = nil
    Task { @MainActor in
      defer { busy = false }
      let ok = await app.agentInbox.later(host: host, item: item)
      if ok { advanceAfterAction(from: routes, index: index) }
    }
  }

  // MARK: - 3. Done Blocking Record Page

  @ViewBuilder
  private func doneBlockingPage(recordId: String) -> some View {
    if let record = app.agentInbox.doneBlockingRecord(id: recordId) {
      let host = app.host(record.hostId)
      let bot = record.botId.flatMap { host?.bot($0) }
      let summary = record.sessionId.flatMap { host?.summary($0) }
      let task = record.taskId.flatMap { host?.tasks[$0] }

      ZStack(alignment: .bottom) {
        ScrollView {
          VStack(alignment: .leading, spacing: 0) {
            readingHeader(
              agentId: record.agentId,
              bot: bot,
              agentName: record.agentName,
              host: host,
              tagLabel: record.tagLabel,
              tagTone: record.tagTone,
              timestampMs: record.answeredAt,
              title: record.title,
              projectName: record.projectName,
              projectIcon: nil,
              branch: record.branch
            )

            if let context = record.context, !context.isEmpty {
              Text(verbatim: context)
                .font(Typography.scaled(16, relativeTo: .body))
                .foregroundStyle(Palette.ink)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 20)
                .padding(.top, 14)
            }

            HStack(spacing: 8) {
              InboxDoneOutcomeTag(text: record.outcomeLabel, tone: record.outcomeTone)
              Spacer(minLength: 0)
              Text(verbatim: InboxCopy.doneClock(record.answeredAt))
                .font(Typography.scaled(12.5, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
                .monospacedDigit()
            }
            .padding(14)
            .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.top, 16)

            if let host {
              let taskStatus: InboxTaskCardStatus =
                task?.status == .running || summary?.working == true ? .running : .finished
              InboxTaskSummaryCard(
                title: task?.title ?? record.taskTitle,
                subtitle: task != nil ? String(localized: "Open task") : String(localized: "Open session"),
                status: taskStatus,
                ringStates: task?.steps.map(\.state) ?? [.done],
                ended: false
              ) {
                if let taskId = record.taskId {
                  app.open(TaskRef(hostId: host.id, taskId: taskId))
                } else if let sessionId = record.sessionId {
                  app.open(SessionRef(hostId: host.id, sessionId: sessionId), regular: sizeClass == .regular)
                }
              }
              .padding(.horizontal, 16)
              .padding(.top, 20)
            }

            Color.clear.frame(height: 110)
          }
        }

        if let host, record.taskId != nil || record.sessionId != nil {
          Button {
            if let taskId = record.taskId {
              app.open(TaskRef(hostId: host.id, taskId: taskId))
            } else if let sessionId = record.sessionId {
              app.open(SessionRef(hostId: host.id, sessionId: sessionId), regular: sizeClass == .regular)
            }
          } label: {
            Text(record.taskId != nil ? "Open task" : "Open session")
          }
          .buttonStyle(InboxDockButtonStyle(kind: .primary))
          .padding(8)
          .kettuGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous), fallback: .tray)
          .padding(.horizontal, 12)
          .padding(.bottom, dockBottomPadding)
        }
      }
    } else {
      missingState
    }
  }

  // MARK: - Shared Header & Helpers

  private func readingHeader(
    agentId: String?,
    bot: BotView?,
    agentName: String,
    host: HostModel?,
    tagLabel: String,
    tagTone: AgentInboxTone,
    timestampMs: Double,
    title: String,
    projectName: String,
    projectIcon: ProjectIcon?,
    branch: String?
  ) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        InboxAgentMark(
          agentId: agentId,
          bot: bot,
          botFallbackName: agentName,
          host: host,
          size: 26
        )
        Text(verbatim: agentName)
          .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        InboxTagPill(text: tagLabel, tone: tagTone)
        Spacer(minLength: 4)
        TimelineView(.periodic(from: .now, by: 30)) { context in
          Text(verbatim: RelativeTime.short(timestampMs, now: context.date))
            .font(Typography.scaled(14, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink3)
            .monospacedDigit()
            .fixedSize()
        }
      }

      Text(verbatim: title)
        .font(Typography.scaled(23, .semibold, relativeTo: .title2))
        .tracking(-0.5)
        .foregroundStyle(Palette.ink)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 12)

      HStack(spacing: 5) {
        if let projectIcon {
          ProjectIconMark(
            icon: projectIcon,
            size: 14,
            fallback: .line(Palette.folder),
            defaultIconTint: Palette.folder,
            relativeTo: .footnote
          )
          .fixedSize()
        } else {
          Image(icon: .folder)
            .font(Typography.icon(14))
            .foregroundStyle(Palette.folder)
            .fixedSize()
        }
        Text(verbatim: projectName)
          .lineLimit(1)
        if let branch, !branch.isEmpty {
          Text(verbatim: "·")
          Image(icon: .branch)
            .font(Typography.icon(13))
            .fixedSize()
          Text(verbatim: branch)
            .lineLimit(1)
        }
        if let host {
          Text(verbatim: "·")
          HostIcon(host.info, size: 12, relativeTo: .caption)
            .fixedSize()
          Text(verbatim: host.displayName)
            .lineLimit(1)
        }
      }
      .font(Typography.scaled(13.5, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .padding(.top, 6)
    }
    .padding(.horizontal, 20)
    .padding(.top, 8)
  }

  private func sessionRingStates(summary: SessionSummary?, waiting: Bool) -> [StepState] {
    if let plan = summary?.plan, plan.total > 0 {
      let currentIdx = plan.current?.index ?? min(plan.done, plan.total - 1)
      return (0..<plan.total).map { idx in
        if idx < plan.done { return .done }
        if idx == currentIdx {
          if waiting { return .needsYou }
          return summary?.working == true ? .running : .done
        }
        return .notReached
      }
    }
    if waiting { return [.needsYou] }
    if summary?.working == true { return [.running] }
    if summary?.status == .failed { return [.error] }
    return [.done]
  }

  private var dockBottomPadding: CGFloat {
    if #available(iOS 26.0, *) { max(6, 20 - bottomInset) } else { 8 }
  }

  private var missingState: some View {
    ContentUnavailableView("Not found", image: .eyeOff)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

// MARK: - Bottom Liquid Glass Dock

/// Floating Liquid Glass bottom dock matching `.ix-dock` (`g15-inbox-perm`, `m-pick`, `m-handoff`):
/// rounded reply/note text field with circular send arrow on top, action buttons row underneath.
private struct InboxGlassDock<Actions: View>: View {
  let placeholder: String
  @Binding var text: String
  let canSendText: Bool
  let onSendText: () -> Void
  @ViewBuilder var actions: Actions

  var body: some View {
    VStack(spacing: 8) {
      HStack(spacing: 8) {
        TextField(placeholder, text: $text, axis: .vertical)
          .lineLimit(1...4)
          .font(Typography.scaled(15.5, relativeTo: .body))
          .foregroundStyle(Palette.ink)
          .submitLabel(.send)
          .onSubmit {
            if canSendText { onSendText() }
          }

        Button(action: onSendText) {
          Image(icon: .send)
            .font(Typography.icon(15, .medium))
            .foregroundStyle(canSendText ? .white : Palette.faint)
            .frame(width: 30, height: 30)
            .background(canSendText ? Palette.control : Palette.subtle, in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(!canSendText)
        .accessibilityLabel("Send")
      }
      .padding(.leading, 14)
      .padding(.trailing, 6)
      .padding(.vertical, 6)
      .frame(minHeight: 42)
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 20, style: .continuous)
          .strokeBorder(Palette.line, lineWidth: 0.75)
      )

      actions
    }
    .padding(8)
    .kettuGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous), fallback: .tray)
  }
}

/// Dock action button matching `.ix-acts .btn` (`height: 46pt`, `radius: 20pt`, `16pt medium`).
private struct InboxDockButtonStyle: ButtonStyle {
  enum Kind {
    case later
    case secondary
    case primary
    case dangerOutline
  }

  let kind: Kind
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
    configuration.label
      .font(Typography.scaled(16, .medium, relativeTo: .body))
      .lineLimit(1)
      .minimumScaleFactor(0.82)
      .foregroundStyle(ink)
      .padding(.horizontal, 12)
      .frame(maxWidth: .infinity, minHeight: 46)
      .background {
        switch kind {
        case .later:
          Color.clear
        case .secondary:
          shape.fill(Palette.card)
            .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.75))
            .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
        case .primary:
          shape.fill(Palette.primaryBg)
        case .dangerOutline:
          shape.fill(configuration.isPressed ? Palette.dangerTint : Palette.card)
            .overlay(shape.strokeBorder(Palette.dangerBorder, lineWidth: 1))
            .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
        }
      }
      .contentShape(shape)
      .opacity(configuration.isPressed ? (kind == .dangerOutline ? 1 : 0.72) : (isEnabled ? 1 : 0.45))
      .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
  }

  private var ink: Color {
    switch kind {
    case .later: Palette.ink2
    case .secondary: Palette.ink
    case .primary: Palette.primaryInk
    case .dangerOutline: Palette.danger
    }
  }
}
