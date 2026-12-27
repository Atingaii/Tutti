import KettuKit
import SwiftUI

/// Pushed message page for one Inbox sender, matching the approved design (`i-read`, `i-sent`,
/// `i-todo`, `i-fail`, `i-dark-read`): timestamp, headline, context, optional visual preview,
/// grouped attachments card (with Full session / Last run always last), sent replies with live
/// working indicator, Earlier messages, and a persistent bottom reply bar with suggested replies
/// and a Done button for hand-offs.
struct InboxDetailPage: View {
  let initialRoute: InboxDetailRoute
  /// True when displayed inside iPad Column 3 instead of pushed onto a navigation stack.
  var embedded = false

  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.isSplitRoot) private var isSplitRoot
  @Environment(\.splitCanDockColumns) private var splitCanDockColumns

  @State private var current: InboxDetailRoute
  @State private var replyText = ""
  @State private var selectedOptionId: String?
  @State private var busy = false
  @State private var inlineError: String?
  @State private var isPageVisible = false
  @State private var readTracker = InboxDetailReadTracker()

  init(initialRoute: InboxDetailRoute, embedded: Bool = false) {
    self.initialRoute = initialRoute
    self.embedded = embedded
    _current = State(initialValue: initialRoute)
  }

  private var resolvedThread: InboxSenderThread? {
    switch current {
    case .sender(let hostId, let sender):
      return app.agentInbox.senderThread(hostId: hostId, sender: sender)
    case .message(let hostId, let itemId):
      guard let scoped = app.agentInbox.item(hostId: hostId, itemId: itemId) else { return nil }
      return app.agentInbox.senderThread(hostId: hostId, sender: scoped.item.resolvedSender)
    case .doneBlocking:
      return nil
    }
  }

  private struct AutoReadTrigger: Equatable {
    let route: InboxDetailRoute
    let sender: ScopedInboxSender?
    let latestId: String?
    let unreadIds: [String]
    let isActive: Bool
    let isVisible: Bool
  }

  private var autoReadTrigger: AutoReadTrigger {
    let thread = resolvedThread
    return AutoReadTrigger(
      route: current,
      sender: thread?.scopedSender,
      latestId: thread?.latest.id,
      unreadIds: thread?.allItems.filter(\.unread).map(\.id) ?? [],
      isActive: scenePhase == .active,
      isVisible: isPageVisible
    )
  }

  var body: some View {
    Group {
      if let thread = resolvedThread {
        senderPage(thread: thread)
      } else if case .doneBlocking(let id) = current {
        doneBlockingPage(recordId: id)
      } else {
        missingState
      }
    }
    .background(Palette.app.ignoresSafeArea())
    .kettuScrollEdgeSoftTop()
    .navigationBarTitleDisplayMode(.inline)
    .toolbar(.hidden, for: .tabBar)
    .onAppear {
      isPageVisible = true
      syncAutoRead()
    }
    .onDisappear {
      isPageVisible = false
      syncAutoRead()
    }
    .onChange(of: initialRoute) { _, next in
      selectRoute(next)
    }
    .onChange(of: current, initial: true) { _, route in
      prepareDraft(for: route)
    }
    .onChange(of: autoReadTrigger) { _, _ in
      syncAutoRead()
    }
    .task(id: current) {
      await loadContext(for: current)
    }
  }

  // MARK: - Lifecycle

  private func selectRoute(_ route: InboxDetailRoute) {
    if current != route {
      readTracker.reset()
    }
    current = route
    replyText = ""
    inlineError = nil
    prepareDraft(for: route)
    syncAutoRead()
  }

  private func prepareDraft(for route: InboxDetailRoute) {
    replyText = ""
    inlineError = nil
    switch route {
    case .sender(let hostId, let sender):
      selectedOptionId = app.agentInbox.senderThread(hostId: hostId, sender: sender)?.latest.recommendedOption?.id
    case .message(let hostId, let itemId):
      if let scoped = app.agentInbox.item(hostId: hostId, itemId: itemId),
        let thread = app.agentInbox.senderThread(hostId: hostId, sender: scoped.item.resolvedSender)
      {
        selectedOptionId = thread.latest.recommendedOption?.id
      } else {
        selectedOptionId = nil
      }
    case .doneBlocking:
      selectedOptionId = nil
    }
  }

  private func syncAutoRead() {
    let thread = resolvedThread
    guard
      readTracker.shouldAutoMarkSenderRead(
        thread: thread,
        isPageVisible: isPageVisible,
        isAppForeground: scenePhase == .active
      ),
      let thread,
      let host = app.host(thread.hostId)
    else { return }
    app.agentInbox.markSenderRead(host: host, sender: thread.sender, unread: false)
  }

  private func loadContext(for route: InboxDetailRoute) async {
    guard let thread = resolvedThread, let host = app.host(thread.hostId) else { return }
    let item = thread.latest
    let updatedAt = host.summary(item.sessionId)?.updatedAt ?? item.updatedAt
    await app.overview.loadSessionOutputs(host: host, sessionId: item.sessionId, updatedAt: updatedAt)
    if let taskId = item.taskId {
      await app.overview.loadTaskView(host: host, taskId: taskId)
    }
  }

  // MARK: - Sender Message Page

  private func senderPage(thread: InboxSenderThread) -> some View {
    let info = InboxSenderInfo.resolve(thread: thread, in: app)
    let item = thread.latest
    let host = info.host
    let replies = app.agentInbox.replies(for: thread)
    let errMsg =
      inlineError ?? app.agentInbox.error(for: "\(thread.hostId)/\(item.id)") ?? app.agentInbox.error(for: thread.id)
    let timestamp = host?.clock.local(item.createdAt) ?? item.createdAt

    return ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        TimelineView(.periodic(from: .now, by: 30)) { context in
          Text(verbatim: InboxTimeFormat.messageTime(timestamp, now: context.date))
            .font(Typography.scaled(14, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink3)
            .monospacedDigit()
        }

        Text(verbatim: item.title)
          .font(Typography.scaled(27, .semibold, relativeTo: .title))
          .tracking(-0.6)
          .foregroundStyle(Palette.ink)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.top, 5)

        if let context = item.context, !context.isEmpty {
          Text(verbatim: context)
            .font(Typography.scaled(17, relativeTo: .body))
            .tracking(-0.2)
            .foregroundStyle(Palette.ink)
            .lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 9)
        }

        if let options = item.options, !options.isEmpty {
          messageOptionsView(item: item, options: options, host: host)
            .padding(.top, 18)
        } else {
          firstVisualPreview(item: item, host: host)
        }

        attachmentsCard(thread: thread, info: info)
          .padding(.top, 18)

        if !replies.isEmpty {
          sentRepliesSection(replies: replies, thread: thread, info: info)
            .padding(.top, 18)
        }

        if let errMsg, !errMsg.isEmpty {
          Banner(tone: .bad, icon: .alert) {
            Text(verbatim: errMsg).fixedSize(horizontal: false, vertical: true)
          }
          .padding(.top, 14)
        }

        if !thread.earlier.isEmpty {
          earlierSection(items: thread.earlier, host: host)
            .padding(.top, 30)
        }
      }
      .padding(.horizontal, 20)
      .padding(.top, 16)
      .padding(.bottom, 28)
      .frame(maxWidth: 640, alignment: .leading)
      .frame(maxWidth: .infinity)
    }
    .scrollDismissesKeyboard(.interactively)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      InboxReplyFooter(
        senderName: info.name,
        suggestions: replies.isEmpty ? (item.suggestions ?? []) : [],
        isHandOff: item.kind == .handOff,
        isHandOffOpen: item.kind == .handOff && item.status == .open,
        showDoneCheck: item.kind == .handOff && item.status == .done && replies.isEmpty,
        showApprovalRow: item.renderKind == .approval && item.status == .open && replies.isEmpty,
        connected: host?.state.isConnected == true,
        busy: busy,
        text: $replyText,
        onSend: { text in
          guard let host else { return }
          sendReply(host: host, thread: thread, text: text)
        },
        onDone: {
          guard let host else { return }
          markHandOffDone(host: host, item: item)
        },
        onApprove: {
          guard let host else { return }
          submitApproval(host: host, item: item, action: .primary)
        },
        onDecline: {
          guard let host else { return }
          submitApproval(host: host, item: item, action: .decline)
        }
      )
      .id(thread.id)
    }
    .kettuNavigationTitle(
      Text(verbatim: info.name),
      subtitle: info.subtitle.isEmpty ? nil : Text(verbatim: info.subtitle),
      ground: Palette.app
    )
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        PopButton {
          moreMenu(thread: thread, host: host)
        } label: {
          Image(icon: .more)
            .frame(minWidth: 32, minHeight: 32)
        }
        .accessibilityLabel("More")
      }
    }
  }

  // MARK: - More Menu

  private func moreMenu(thread: InboxSenderThread, host: HostModel?) -> [PopItem] {
    var items: [PopItem] = [
      .row(String(localized: "Mark as unread"), icon: .mailOpen) {
        guard let host else { return }
        readTracker.didMarkUnread(sender: thread.scopedSender, latestItemId: thread.latest.id)
        app.agentInbox.markSenderRead(host: host, sender: thread.sender, unread: true)
        if !embedded && !isSplitRoot { dismiss() }
      }
    ]
    if thread.supportsSenderActions {
      items.append(
        .row(
          thread.isMuted ? String(localized: "Unmute this sender") : String(localized: "Mute this sender"),
          icon: thread.isMuted ? .bell : .bellOff
        ) {
          guard let host else { return }
          Task {
            _ = await app.agentInbox.setMuted(host: host, sender: thread.sender, muted: !thread.isMuted)
          }
        })
      items.append(.line)
      items.append(
        .row(String(localized: "Remove from Inbox"), icon: .trash, danger: true) {
          guard let host else { return }
          let sender = thread.sender
          Task {
            guard let snapshot = await app.agentInbox.removeSender(host: host, sender: sender) else { return }
            if !embedded { dismiss() }
            app.toast = Toast(
              message: String(localized: "Removed from Inbox"),
              action: String(localized: "Undo")
            ) {
              Task {
                await app.agentInbox.restoreSender(host: host, sender: sender, fallbackItems: snapshot)
              }
            }
          }
        })
    }
    return items
  }

  // MARK: - Attachments Card

  private struct AttachmentRow: Identifiable {
    let id: String
    let icon: ImageResource
    let iconColor: Color
    let title: String
    let subtitle: String
    let subtitleColor: Color
    let trailingIcon: ImageResource
    let action: (() -> Void)?
  }

  private func attachmentsCard(thread: InboxSenderThread, info: InboxSenderInfo) -> some View {
    let rows = buildAttachmentRows(thread: thread, info: info)
    return VStack(spacing: 0) {
      ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
        if index > 0 {
          Rectangle()
            .fill(Palette.line)
            .frame(height: 0.5)
            .padding(.leading, 49)
            .padding(.trailing, 16)
        }
        if let action = row.action {
          Button(action: action) {
            attachmentRowContent(row)
          }
          .buttonStyle(RowPressStyle())
        } else {
          attachmentRowContent(row)
        }
      }
    }
    .background(Palette.app, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 20, style: .continuous)
        .strokeBorder(Palette.lineStrong, lineWidth: 0.75)
    )
  }

  private func attachmentRowContent(_ row: AttachmentRow) -> some View {
    HStack(spacing: 13) {
      Image(icon: row.icon)
        .font(Typography.icon(20))
        .foregroundStyle(row.iconColor)
        .frame(width: 22)

      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: row.title)
          .font(Typography.scaled(16, .medium, relativeTo: .callout))
          .tracking(-0.2)
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        if !row.subtitle.isEmpty {
          Text(verbatim: row.subtitle)
            .font(Typography.scaled(14, relativeTo: .subheadline))
            .foregroundStyle(row.subtitleColor)
            .lineLimit(1)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      if row.action != nil {
        Image(icon: row.trailingIcon)
          .font(Typography.icon(15))
          .foregroundStyle(Palette.faint)
      }
    }
    .padding(.horizontal, 16)
    .frame(minHeight: 62)
    .contentShape(Rectangle())
  }

  private func buildAttachmentRows(thread: InboxSenderThread, info: InboxSenderInfo) -> [AttachmentRow] {
    let item = thread.latest
    let host = info.host
    var rows: [AttachmentRow] = []

    // 1. Pull requests (from `finished.pullRequests`, or session summary PR if absent)
    var seenPRNumbers: Set<Int> = []
    for pr in item.finished?.pullRequests ?? [] {
      seenPRNumbers.insert(pr.number)
      let summaryPR = info.summary?.pr?.number == pr.number ? info.summary?.pr : nil
      let iconColor = prColor(summaryPR?.state)
      let subtitle = prSubtitle(summaryPR: summaryPR, fallbackRepo: pr.repo)
      rows.append(
        AttachmentRow(
          id: "pr:\(pr.number)",
          icon: .pr,
          iconColor: iconColor,
          title: String(localized: "Pull request #\(pr.number)"),
          subtitle: subtitle,
          subtitleColor: Palette.ink2,
          trailingIcon: .external,
          action: URL(string: pr.url).map { url in { openURL(url) } }
        )
      )
    }
    if seenPRNumbers.isEmpty, let summaryPR = info.summary?.pr {
      let prURL = URL(string: summaryPR.url)
      rows.append(
        AttachmentRow(
          id: "pr:\(summaryPR.number)",
          icon: .pr,
          iconColor: prColor(summaryPR.state),
          title: String(localized: "Pull request #\(summaryPR.number)"),
          subtitle: prSubtitle(summaryPR: summaryPR, fallbackRepo: nil),
          subtitleColor: Palette.ink2,
          trailingIcon: .external,
          action: prURL.map { url in { openURL(url) } }
        )
      )
    }

    // 2. External link
    if let link = item.link {
      rows.append(
        AttachmentRow(
          id: "link:\(link.url)",
          icon: .globe,
          iconColor: Palette.ink2,
          title: link.label,
          subtitle: link.subtitle ?? (URL(string: link.url)?.host() ?? link.url),
          subtitleColor: Palette.ink2,
          trailingIcon: .external,
          action: URL(string: link.url).map { url in { openURL(url) } }
        )
      )
    }

    // 3. Artifacts
    if let artifacts = item.artifacts, let host {
      for artifact in artifacts {
        let meta = [artifact.kind?.capitalized, artifact.version.map { "v\($0)" }]
          .compactMap { $0 }
          .joined(separator: ", ")
        rows.append(
          AttachmentRow(
            id: "artifact:\(artifact.id)",
            icon: .note,
            iconColor: Palette.ink2,
            title: artifact.title,
            subtitle: meta.isEmpty ? String(localized: "Artifact") : meta,
            subtitleColor: Palette.ink2,
            trailingIcon: .external,
            action: { app.open(.artifact(hostId: host.id, id: artifact.id, sheet: nil)) }
          )
        )
      }
    }

    // 4. Facts
    for (idx, fact) in (item.facts ?? []).enumerated() {
      let isFailureFact = item.kind == .failed && idx == (item.facts?.count ?? 0) - 1 && fact.mono != true
      rows.append(
        AttachmentRow(
          id: "fact:\(idx):\(fact.label)",
          icon: fact.label.localizedCaseInsensitiveContains("asked")
            || fact.label.localizedCaseInsensitiveContains("run")
            ? .repeat : .info,
          iconColor: Palette.ink2,
          title: fact.label,
          subtitle: fact.value,
          subtitleColor: isFailureFact ? Palette.danger : Palette.ink2,
          trailingIcon: .chevronRight,
          action: nil
        )
      )
    }

    // 5. Last row is ALWAYS Full session (or Last run for routines)
    let isRoutine = thread.sender.kind == .routine
    let sessionTitle = isRoutine ? String(localized: "Last run") : String(localized: "Full session")
    let (sessionSubtitle, isBad) = fullSessionSubtitle(thread: thread, info: info)
    rows.append(
      AttachmentRow(
        id: "session:\(item.sessionId)",
        icon: .chat,
        iconColor: Palette.ink2,
        title: sessionTitle,
        subtitle: sessionSubtitle,
        subtitleColor: isBad ? Palette.danger : Palette.ink2,
        trailingIcon: .external,
        action: host.map { host in
          { openFullSession(host: host, thread: thread, info: info) }
        }
      )
    )
    return rows
  }

  private func prColor(_ state: String?) -> Color {
    switch state?.lowercased() {
    case "merged": Palette.ghMerged
    case "closed": Palette.ghClosed
    case "draft": Palette.ghDraft
    default: Palette.ghOpen
    }
  }

  private func prSubtitle(summaryPR: PullRequestRef?, fallbackRepo: String?) -> String {
    if let summaryPR {
      switch summaryPR.state.lowercased() {
      case "merged": return String(localized: "Merged")
      case "closed": return String(localized: "Closed")
      case "draft": return String(localized: "Draft")
      default: return fallbackRepo ?? String(localized: "Open")
      }
    }
    return fallbackRepo ?? String(localized: "Open")
  }

  private func fullSessionSubtitle(thread: InboxSenderThread, info: InboxSenderInfo) -> (String, Bool) {
    let item = thread.latest
    let isRoutine = thread.sender.kind == .routine
    let isFailed = item.kind == .failed

    if let finished = item.finished {
      let dur = InboxTimeFormat.duration(finished.durationMs)
      if isRoutine {
        let time = InboxTimeFormat.listTime(info.host?.clock.local(item.createdAt) ?? item.createdAt)
        if isFailed {
          return (String(localized: "\(time), stopped after \(dur)"), true)
        }
        return (String(localized: "\(time), \(dur)"), false)
      }
      var parts: [String] = []
      if finished.steps > 0 {
        parts.append(
          finished.steps == 1 ? String(localized: "1 step") : String(localized: "\(finished.steps) steps")
        )
      }
      if finished.durationMs > 0 {
        parts.append(dur)
      }
      if !parts.isEmpty {
        return (parts.joined(separator: ", "), isFailed)
      }
    }

    if let task = info.task, !task.steps.isEmpty {
      let done = task.steps.count { $0.state == .done }
      return (String(localized: "\(done) of \(task.steps.count) steps"), isFailed)
    }
    if let plan = info.summary?.plan, plan.total > 0 {
      return (String(localized: "\(plan.done) of \(plan.total) steps"), isFailed)
    }
    if isRoutine {
      let time = InboxTimeFormat.listTime(info.host?.clock.local(item.createdAt) ?? item.createdAt)
      return (isFailed ? String(localized: "\(time), failed") : time, isFailed)
    }
    return (String(localized: "Open session"), isFailed)
  }

  private func openFullSession(host: HostModel, thread: InboxSenderThread, info: InboxSenderInfo) {
    let item = thread.latest
    if let task = info.task {
      app.open(TaskRef(hostId: host.id, taskId: task.id))
    } else if thread.sender.kind == .routine, let routine = info.routine,
      let run = routine.activeRun ?? routine.lastRun
    {
      app.open(.routineRun(RoutineRunRef(host: host, routine: routine, run: run, sessionId: item.sessionId)))
    } else if thread.sender.kind == .bot {
      app.open(BotRef(hostId: host.id, botId: thread.sender.id))
    } else {
      app.open(SessionRef(hostId: host.id, sessionId: item.sessionId), regular: splitCanDockColumns)
    }
  }

  // MARK: - Visual Preview & Options

  @ViewBuilder
  private func firstVisualPreview(item: AgentInboxItem, host: HostModel?) -> some View {
    if let host, let firstArtifact = item.artifacts?.first {
      // Only show when a visual preview thumbnail is meaningful; otherwise artifacts appear cleanly in the rows card.
      if let previewKind = firstArtifact.kind?.lowercased(),
        ["page", "canvas", "image", "slides", "diagram"].contains(previewKind)
      {
        InboxArtifactPreviewBox(host: host, artifactId: firstArtifact.id)
          .padding(.top, 18)
      }
    }
  }

  @ViewBuilder
  private func messageOptionsView(item: AgentInboxItem, options: [AgentInboxOption], host: HostModel?) -> some View {
    let isDone = item.status == .done
    let doneOptionId: String? = {
      if case .reply(let opt, _)? = item.done?.answer { return opt }
      return nil
    }()
    let activeId =
      isDone ? (doneOptionId ?? item.recommendedOption?.id) : (selectedOptionId ?? item.recommendedOption?.id)
    let useGrid =
      (item.renderKind == .pick || item.kind == .defaultChosen || item.hasVisualPreviews)
      && options.count <= 3
      && !options.contains { !($0.pros ?? []).isEmpty || !($0.cons ?? []).isEmpty }

    if useGrid {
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
          }
          .buttonStyle(.plain)
          .disabled(isDone)
        }
      }
    } else {
      VStack(spacing: 8) {
        ForEach(Array(options.enumerated()), id: \.element.id) { idx, option in
          let isOn = option.id == activeId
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
              VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                  Text(verbatim: option.title)
                    .font(Typography.scaled(15.5, .medium, relativeTo: .subheadline))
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
                    .font(Typography.scaled(14, relativeTo: .footnote))
                    .foregroundStyle(Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                }
              }
              Spacer(minLength: 0)
            }
            .padding(12)
            .background(
              isOn ? Palette.controlTint : Palette.card,
              in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay(
              RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(isOn ? Palette.control : Palette.line, lineWidth: isOn ? 1.5 : 0.5)
            )
          }
          .buttonStyle(.plain)
          .disabled(isDone)
        }
      }
    }
  }

  // MARK: - Sent Replies & Working Status

  private func sentRepliesSection(replies: [String], thread: InboxSenderThread, info: InboxSenderInfo) -> some View {
    let isWorking = info.summary?.working == true || info.task?.status == .running
    let workingLabel: String = {
      if let step = info.summary?.plan?.current?.text, !step.isEmpty {
        return step
      }
      if let outcome = thread.latest.done?.outcomeText, !outcome.isEmpty {
        return outcome
      }
      return String(localized: "Working")
    }()

    return VStack(alignment: .trailing, spacing: 8) {
      ForEach(Array(replies.enumerated()), id: \.offset) { _, reply in
        Text(verbatim: reply)
          .font(Typography.scaled(16, relativeTo: .body))
          .foregroundStyle(Palette.ink)
          .padding(.horizontal, 16)
          .padding(.vertical, 9)
          .background(Palette.messageUserBg, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
          .frame(maxWidth: 290, alignment: .trailing)
      }

      HStack(spacing: 9) {
        DotMatrix(size: 14, tint: Palette.fox, live: isWorking || info.host?.state.isConnected == true)
        Text(verbatim: workingLabel)
          .font(Typography.scaled(15, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink2)
          .lineLimit(1)
        Spacer(minLength: 0)
      }
      .padding(.top, 4)
    }
    .frame(maxWidth: .infinity, alignment: .trailing)
  }

  // MARK: - Earlier Messages

  private func earlierSection(items: [AgentInboxItem], host: HostModel?) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Earlier")
        .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink3)
        .padding(.bottom, 6)
        .accessibilityAddTraits(.isHeader)

      ForEach(items) { old in
        let oldTime = host?.clock.local(old.createdAt) ?? old.createdAt
        let oldReply: String? = {
          if case .reply(_, let text)? = old.done?.answer {
            let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
          }
          return nil
        }()

        VStack(alignment: .leading, spacing: 0) {
          Rectangle()
            .fill(Palette.line)
            .frame(height: 0.5)

          HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
              Text(verbatim: old.title)
                .font(Typography.scaled(16, relativeTo: .body))
                .tracking(-0.2)
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
              if let oldReply {
                Text("You: \(oldReply)")
                  .font(Typography.scaled(14, relativeTo: .subheadline))
                  .foregroundStyle(Palette.ink2)
                  .fixedSize(horizontal: false, vertical: true)
              }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(verbatim: InboxTimeFormat.earlierTime(oldTime))
              .font(Typography.scaled(14, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink3)
              .monospacedDigit()
              .fixedSize()
          }
          .padding(.vertical, 11)
        }
      }
    }
  }

  // MARK: - Actions

  private func sendReply(host: HostModel, thread: InboxSenderThread, text: String) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, !busy else { return }
    busy = true
    inlineError = nil
    replyText = ""
    let optionId = selectedOptionId
    Task { @MainActor in
      defer { busy = false }
      let ok = await app.agentInbox.sendReply(host: host, thread: thread, text: trimmed, optionId: optionId)
      if !ok {
        replyText = trimmed
      }
    }
  }

  private func markHandOffDone(host: HostModel, item: AgentInboxItem) {
    guard !busy else { return }
    busy = true
    inlineError = nil
    Task { @MainActor in
      defer { busy = false }
      _ = await app.agentInbox.answer(
        host: host,
        item: item,
        answer: .approve,
        label: String(localized: "Done")
      )
    }
  }

  private func submitApproval(host: HostModel, item: AgentInboxItem, action: AgentInboxApprovalAction) {
    guard !busy else { return }
    busy = true
    inlineError = nil
    let submission = AgentInboxApprovalSubmission.resolve(action: action, note: replyText)
    let label: String? =
      switch submission.label {
      case .approved: String(localized: "Approved")
      case .declined: String(localized: "Declined")
      case nil: nil
      }
    Task { @MainActor in
      defer { busy = false }
      let ok = await app.agentInbox.answer(host: host, item: item, answer: submission.answer, label: label)
      if ok { replyText = "" }
    }
  }

  // MARK: - Legacy Done Blocking Record Page

  @ViewBuilder
  private func doneBlockingPage(recordId: String) -> some View {
    if let record = app.agentInbox.doneBlockingRecord(id: recordId) {
      let host = app.host(record.hostId)
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          Text(verbatim: InboxCopy.doneClock(record.answeredAt))
            .font(Typography.scaled(14, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink3)
            .monospacedDigit()
          Text(verbatim: record.title)
            .font(Typography.scaled(27, .semibold, relativeTo: .title))
            .foregroundStyle(Palette.ink)
          InboxDoneOutcomeTag(text: record.outcomeLabel, tone: record.outcomeTone)
          if let host, record.taskId != nil || record.sessionId != nil {
            Button(record.taskId != nil ? "Open task" : "Open session") {
              if let taskId = record.taskId {
                app.open(TaskRef(hostId: host.id, taskId: taskId))
              } else if let sessionId = record.sessionId {
                app.open(SessionRef(hostId: host.id, sessionId: sessionId), regular: splitCanDockColumns)
              }
            }
            .buttonStyle(.primary)
            .padding(.top, 8)
          }
        }
        .padding(20)
        .frame(maxWidth: 640, alignment: .leading)
        .frame(maxWidth: .infinity)
      }
      .kettuNavigationTitle(Text(verbatim: record.taskTitle), ground: Palette.app)
    } else {
      missingState
    }
  }

  private var missingState: some View {
    ContentUnavailableView("Not found", image: .eyeOff)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

// MARK: - Visual Artifact Preview Box

/// Loads and displays a rounded 208pt preview when an Inbox message attaches a visual artifact.
private struct InboxArtifactPreviewBox: View {
  let host: HostModel
  let artifactId: String

  @State private var summary: ArtifactSummary?

  var body: some View {
    Group {
      if let summary {
        ArtifactThumbnail(host: host, artifact: summary)
          .frame(maxWidth: .infinity)
          .frame(height: 208)
          .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
              .strokeBorder(Palette.line, lineWidth: 0.5)
          )
      }
    }
    .task(id: "\(host.id):\(artifactId)") {
      guard host.state.isConnected else { return }
      if let list = try? await host.client.artifacts() {
        summary = list.first { $0.id == artifactId }
      }
    }
  }
}

// MARK: - Stable Bottom Reply Footer

/// Fixed bottom reply footer matching `i-read`, `i-sent`, `i-todo`, `i-fail`, and `i-dark-read`.
/// Keeps the `TextField` in a fixed structural position across redraws so tapping Reply keeps the
/// keyboard up and background state updates (such as `markRead` completing) never steal focus.
private struct InboxReplyFooter: View {
  let senderName: String
  let suggestions: [String]
  let isHandOff: Bool
  let isHandOffOpen: Bool
  let showDoneCheck: Bool
  let showApprovalRow: Bool
  let connected: Bool
  let busy: Bool
  @Binding var text: String
  let onSend: (String) -> Void
  let onDone: () -> Void
  let onApprove: () -> Void
  let onDecline: () -> Void

  @FocusState private var isFocused: Bool

  private var trimmed: String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var canSend: Bool {
    !trimmed.isEmpty && connected && !busy
  }

  var body: some View {
    VStack(spacing: 0) {
      if !suggestions.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            ForEach(suggestions.prefix(6), id: \.self) { chip in
              Button {
                onSend(chip)
              } label: {
                Text(verbatim: chip)
                  .font(Typography.scaled(16, .medium, relativeTo: .callout))
                  .tracking(-0.2)
                  .foregroundStyle(Palette.ink)
                  .padding(.horizontal, 17)
                  .frame(height: 44)
                  .background(Palette.messageUserBg, in: Capsule())
              }
              .buttonStyle(.plain)
              .disabled(!connected || busy)
            }
          }
          .padding(.horizontal, 16)
          .padding(.bottom, 10)
        }
      }

      if showApprovalRow {
        HStack(spacing: 8) {
          Button(action: onDecline) {
            HStack(spacing: 5) {
              Image(icon: .close).font(Typography.icon(15, .semibold)).foregroundStyle(Palette.dangerStrong)
              Text("Decline")
            }
            .font(Typography.scaled(16, .medium, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Palette.card, in: Capsule())
            .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 0.75))
          }
          .buttonStyle(.plain)
          .disabled(!connected || busy)

          Button(action: onApprove) {
            HStack(spacing: 5) {
              Image(icon: .check).font(Typography.icon(15, .semibold))
              Text(trimmed.isEmpty ? "Approve" : "Send")
            }
            .font(Typography.scaled(16, .semibold, relativeTo: .callout))
            .foregroundStyle(Palette.primaryInk)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Palette.primaryBg, in: Capsule())
          }
          .buttonStyle(.plain)
          .disabled(!connected || busy)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
      }

      HStack(spacing: 8) {
        HStack(spacing: 8) {
          TextField("Reply", text: $text)
            .font(Typography.scaled(17, relativeTo: .body))
            .tracking(-0.25)
            .foregroundStyle(Palette.ink)
            .focused($isFocused)
            .submitLabel(.send)
            .onSubmit {
              if canSend { onSend(trimmed) }
            }
            .accessibilityLabel(Text("Reply to \(senderName)"))

          Button {
            if canSend {
              onSend(trimmed)
            } else {
              isFocused = true
            }
          } label: {
            Image(icon: .send)
              .font(Typography.icon(18, .medium))
              .foregroundStyle(canSend ? Palette.primaryInk : Palette.faint)
              .frame(width: 36, height: 36)
              .background(canSend ? Palette.primaryBg : Palette.hover, in: Circle())
          }
          .buttonStyle(.plain)
          .disabled(busy)
          .accessibilityLabel("Send")
        }
        .padding(.leading, 18)
        .padding(.trailing, 6)
        .frame(height: 48)
        .kettuGlass(in: Capsule(), interactive: true, fallback: .surface)

        if isHandOffOpen {
          Button(action: onDone) {
            HStack(spacing: 6) {
              Image(icon: .check)
                .font(Typography.icon(17, .semibold))
              Text("Done")
                .font(Typography.scaled(17, .semibold, relativeTo: .body))
                .tracking(-0.25)
            }
            .foregroundStyle(Palette.primaryInk)
            .padding(.leading, 16)
            .padding(.trailing, 20)
            .frame(height: 48)
            .background(Palette.primaryBg, in: Capsule())
          }
          .buttonStyle(.plain)
          .disabled(!connected || busy)
        } else if showDoneCheck {
          HStack(spacing: 6) {
            Image(icon: .check)
              .font(Typography.icon(17, .medium))
            Text("Done")
              .font(Typography.scaled(17, .medium, relativeTo: .body))
          }
          .foregroundStyle(Palette.ink2)
          .padding(.horizontal, 14)
          .frame(height: 48)
        }
      }
      .padding(.horizontal, 12)
      .padding(.bottom, 10)
    }
    .padding(.top, 16)
    .background {
      LinearGradient(
        stops: [
          .init(color: Palette.app.opacity(0), location: 0),
          .init(color: Palette.app.opacity(0.92), location: 0.32),
          .init(color: Palette.app, location: 1),
        ],
        startPoint: .top,
        endPoint: .bottom
      )
      .ignoresSafeArea(edges: .bottom)
      .allowsHitTesting(false)
    }
    .frame(maxWidth: 640)
    .frame(maxWidth: .infinity)
  }
}
