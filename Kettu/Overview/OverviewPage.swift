import KettuKit
import SwiftUI

/// Unified **Inbox** screen (`g15-inbox`), replacing the legacy three-view Overview (`Inbox` / `Flow` / `Timeline`).
/// Combines blocking requests (`Needs you`) across all hosts with non-blocking Agent messages (`Messages`),
/// a **Done** history tab grouped by day, safe-permission batching, and the bottom **Running now** pill & sheet.
struct OverviewPage: View {
  @Environment(AppModel.self) private var app
  @Environment(\.tabletInboxSelect) private var tabletInboxSelect
  @State private var tab: InboxTab = .open
  @State private var selecting = false
  @State private var selectedIds: Set<String> = []
  @State private var batchBusy = false
  @State private var showRunningSheet = false
  @State private var bottomInset: CGFloat = 0

  /// Aligns floating bottom pill / batch bar cleanly above home indicator on iOS 26+ and iOS 18.
  private var bottomPillPadding: CGFloat {
    if #available(iOS 26.0, *) { max(8, 26 - bottomInset) } else { 10 }
  }

  var body: some View {
    let asks = app.requests.asks
    let rawWaiting = app.requests.items(in: app)
    let waitingItems = app.agentInbox.orderedBlocking(rawWaiting)
    let openMessages = app.agentInbox.openMessages()
    let unreadMessagesCount = app.agentInbox.unreadOpenMessagesCount
    let doneSections = app.agentInbox.doneDaySections()
    let runningItems = RunningNowItem.items(in: app)
    let runningCount = runningItems.count { $0.group == .running }
    let runningNeedsYouCount = runningItems.count { $0.group == .needsYou }
    let anyConnected = app.hosts.contains { $0.state.isConnected }

    let safeWaitingIds = waitingItems.filter { $0.isBatchEligible(asks) }.map(\.id)
    let selectedSafeItems = waitingItems.filter { selectedIds.contains($0.id) && $0.isBatchEligible(asks) }
    let showBatchBar = tab == .open && selecting && !selectedSafeItems.isEmpty
    let isOpenEmpty = waitingItems.isEmpty && openMessages.isEmpty
    let isDoneEmpty = doneSections.isEmpty

    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        Segmented(selection: $tab, options: InboxTab.allCases) { option in
          Text(option.title)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 2)

        switch tab {
        case .open:
          if !isOpenEmpty {
            openContent(
              waitingItems: waitingItems,
              safeWaitingIds: safeWaitingIds,
              openMessages: openMessages,
              unreadMessagesCount: unreadMessagesCount,
              asks: asks
            )
          }
        case .done:
          if !isDoneEmpty {
            doneContent(sections: doneSections)
          }
        }

        Color.clear.frame(height: 112)
      }
    }
    .background(Palette.app)
    .overlay {
      if tab == .open && isOpenEmpty {
        InboxOpenEmpty(runningCount: runningItems.count) {
          showRunningSheet = true
        }
      } else if tab == .done && isDoneEmpty {
        InboxDoneEmpty()
      }
    }
    .overlay(alignment: .bottom) {
      if showBatchBar {
        InboxBatchBar(
          count: selectedSafeItems.count,
          busy: batchBusy,
          onDeny: { runBatch(selectedSafeItems, allow: false) },
          onAllow: { runBatch(selectedSafeItems, allow: true) }
        )
        .padding(.horizontal, 16)
        .padding(.bottom, bottomPillPadding)
        .transition(.move(edge: .bottom).combined(with: .opacity))
      } else if !selecting && !runningItems.isEmpty {
        InboxRunningNowPill(
          runningCount: runningCount,
          needsYouCount: runningNeedsYouCount,
          live: anyConnected
        ) {
          showRunningSheet = true
        }
        .padding(.bottom, bottomPillPadding)
        .transition(.move(edge: .bottom).combined(with: .opacity))
      }
    }
    .animation(.snappy(duration: 0.22), value: showBatchBar)
    .animation(.snappy(duration: 0.22), value: selecting)
    .onGeometryChange(for: CGFloat.self) {
      $0.safeAreaInsets.bottom
    } action: {
      bottomInset = $0
    }
    .navigationBarTitleDisplayMode(.inline)
    .toolbar(.hidden, for: .tabBar)
    .toolbar {
      ToolbarItem(placement: .principal) {
        VStack(spacing: 1) {
          Text("Inbox")
            .font(Typography.scaled(16, .semibold, relativeTo: .headline))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          navSubtitle(waitingCount: waitingItems.count, messagesCount: openMessages.count)
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .monospacedDigit()
            .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
      }

      if selecting {
        ToolbarItem(placement: .topBarTrailing) {
          Button("Done") { exitSelection() }
            .fontWeight(.semibold)
            .disabled(batchBusy)
        }
      } else {
        ToolbarItem(placement: .topBarTrailing) {
          Menu {
            if tab == .open {
              Button {
                withAnimation(.snappy(duration: 0.22)) {
                  selectedIds.removeAll()
                  selecting = true
                }
              } label: {
                Label("Select", image: .checkCircle)
              }
              .disabled(safeWaitingIds.isEmpty)
            }
            if unreadMessagesCount > 0 {
              Button {
                app.agentInbox.markAllRead(hosts: app.hosts)
              } label: {
                Label("Mark all read", image: .check)
              }
            }
            if !runningItems.isEmpty {
              Button {
                showRunningSheet = true
              } label: {
                Label("Running now", image: .clock)
              }
            }
          } label: {
            Label("More", image: .more)
          }
        }
      }
    }
    .sheet(isPresented: $showRunningSheet) {
      InboxRunningSheet(items: RunningNowItem.items(in: app))
    }
    .onChange(of: tab) { _, next in
      if next != .open && selecting { exitSelection() }
    }
    .onChange(of: safeWaitingIds.isEmpty) { _, empty in
      if empty && selecting { exitSelection() }
    }
    .onChange(of: rawWaiting.map(\.id)) { _, ids in
      app.agentInbox.pruneBlocking(activeIds: Set(ids))
    }
    .task(id: app.hosts.map { "\($0.id):\($0.state.isConnected)" }.joined(separator: ",")) {
      await app.agentInbox.refresh(hosts: app.hosts)
    }
    #if DEBUG
      .task(id: waitingItems.map(\.id)) {
        if HomeGallery.startInBatch, !safeWaitingIds.isEmpty {
          selecting = true
          selectedIds.formUnion(safeWaitingIds)
        }
        if HomeGallery.startInDone {
          tab = .done
        }
        if HomeGallery.startInRunningSheet {
          showRunningSheet = true
        }
      }
    #endif
  }

  // MARK: - Nav Subtitle

  private func navSubtitle(waitingCount: Int, messagesCount: Int) -> Text {
    if waitingCount == 0 && (tab == .done || messagesCount == 0) {
      return Text("All caught up on what blocks")
    }
    if waitingCount > 0 && messagesCount > 0 {
      return Text("\(waitingCount) need you · \(messagesCount) messages")
    }
    if waitingCount > 0 {
      return Text("\(waitingCount) need you")
    }
    return Text("\(messagesCount) messages")
  }

  // MARK: - Open Tab

  @ViewBuilder
  private func openContent(
    waitingItems: [NeedItem],
    safeWaitingIds: [String],
    openMessages: [ScopedAgentInboxItem],
    unreadMessagesCount: Int,
    asks: PendingAsks
  ) -> some View {
    if !waitingItems.isEmpty {
      HStack(spacing: 7) {
        Circle()
          .fill(Palette.attDot)
          .frame(width: 7, height: 7)
        Text(LocalizedStringResource("Inbox group: Needs you", defaultValue: "Needs you"))
          .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
          .foregroundStyle(Palette.ink2)
        Text(waitingItems.count, format: .number)
          .font(Typography.scaled(13.5, relativeTo: .footnote))
          .foregroundStyle(Palette.faint)
          .monospacedDigit()
        Spacer(minLength: 0)
        if selecting {
          Button("Select all safe permissions") {
            withAnimation(.snappy(duration: 0.18)) {
              selectedIds.formUnion(safeWaitingIds)
            }
          }
          .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
          .foregroundStyle(Palette.control)
          .buttonStyle(.plain)
          .disabled(safeWaitingIds.isEmpty)
        }
      }
      .padding(.horizontal, 20)
      .padding(.top, 18)
      .padding(.bottom, 4)
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(.isHeader)

      ForEach(Array(waitingItems.enumerated()), id: \.element.id) { index, item in
        if index > 0 { InboxRowDivider(leading: 64) }
        InboxBlockingRow(
          item: item,
          unread: app.agentInbox.isBlockingUnread(item),
          selecting: selecting,
          selected: selectedIds.contains(item.id)
        ) {
          if selecting {
            guard item.isBatchEligible(asks) else { return }
            withAnimation(.snappy(duration: 0.16)) {
              if selectedIds.contains(item.id) {
                selectedIds.remove(item.id)
              } else {
                selectedIds.insert(item.id)
              }
            }
          } else {
            app.agentInbox.markBlockingSeen(item.id)
            openDetail(.blocking(id: item.id))
          }
        }
      }
    }

    if !openMessages.isEmpty {
      HStack(spacing: 7) {
        Text("Messages")
          .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
          .foregroundStyle(Palette.ink2)
        Text(openMessages.count, format: .number)
          .font(Typography.scaled(13.5, relativeTo: .footnote))
          .foregroundStyle(Palette.faint)
          .monospacedDigit()
        Spacer(minLength: 0)
        if !selecting && unreadMessagesCount > 0 {
          Button("Mark all read") {
            app.agentInbox.markAllRead(hosts: app.hosts)
          }
          .font(Typography.scaled(14, .medium, relativeTo: .footnote))
          .foregroundStyle(Palette.control)
          .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 20)
      .padding(.top, waitingItems.isEmpty ? 18 : 22)
      .padding(.bottom, 4)
      .accessibilityAddTraits(.isHeader)

      ForEach(Array(openMessages.enumerated()), id: \.element.id) { index, scoped in
        if index > 0 { InboxRowDivider(leading: 64) }
        InboxMessageRow(scoped: scoped) {
          if let host = app.host(scoped.hostId), scoped.item.unread {
            app.agentInbox.markRead(host: host, item: scoped.item, unread: false)
          }
          openDetail(.message(hostId: scoped.hostId, itemId: scoped.item.id))
        }
        .opacity(selecting ? 0.45 : 1)
        .disabled(selecting)
      }
    }
  }

  // MARK: - Done Tab

  @ViewBuilder
  private func doneContent(sections: [InboxDoneDaySection<InboxDoneEntry>]) -> some View {
    ForEach(Array(sections.enumerated()), id: \.element.id) { secIdx, section in
      Text(verbatim: InboxCopy.dayBucketTitle(section.bucket))
        .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
        .foregroundStyle(Palette.ink2)
        .padding(.horizontal, 20)
        .padding(.top, secIdx == 0 ? 18 : 22)
        .padding(.bottom, 4)
        .accessibilityAddTraits(.isHeader)

      ForEach(Array(section.items.enumerated()), id: \.element.id) { index, entry in
        if index > 0 { InboxRowDivider(leading: 64) }
        switch entry {
        case .message(let scoped):
          InboxDoneMessageRow(scoped: scoped) {
            openDetail(.message(hostId: scoped.hostId, itemId: scoped.item.id))
          }
        case .blocking(let record):
          InboxDoneBlockingRow(record: record) {
            openDetail(.doneBlocking(id: record.id))
          }
        }
      }
    }
  }

  // MARK: - Navigation & Batch Actions

  private func openDetail(_ route: InboxDetailRoute) {
    if let tabletInboxSelect {
      tabletInboxSelect(route)
    } else {
      app.open(.inboxDetail(route))
    }
  }

  private func exitSelection() {
    withAnimation(.snappy(duration: 0.22)) {
      selecting = false
      selectedIds.removeAll()
    }
  }

  /// Sends Allow once or Deny to every checked safe permission. A single biometric confirmation
  /// covers an Allow batch when "Verify before allowing" is enabled; failures stay in the list
  /// with their reason.
  private func runBatch(_ items: [NeedItem], allow: Bool) {
    guard !batchBusy, !items.isEmpty else { return }
    let asks = app.requests.asks
    let targets:
      [(
        item: NeedItem, sessionId: String, entryId: String, requestId: String, optionId: String,
        title: String, tag: (label: String, tone: AgentInboxTone), agentName: String
      )] =
        items.compactMap { item in
          guard let batch = item.batchPermission(asks), let permission = batch.tool.permission else { return nil }
          let option: PendingPermission.Option? =
            allow
            ? permission.options.first { $0.kind == .allowOnce }
            : (permission.options.first { $0.kind == .rejectOnce } ?? permission.options.first { !$0.kind.allows })
          guard let option else { return nil }
          let title = InboxCopy.blockingTitle(for: item, asks: asks, view: app.requests.view(item))
          let tag = InboxCopy.blockingTag(for: item, asks: asks)
          let agentName = item.bot(in: app)?.name ?? item.host.agentName(item.agentIds.first ?? "")
          return (item, batch.sessionId, batch.entryId, permission.requestId, option.id, title, tag, agentName)
        }
    guard !targets.isEmpty else { return }

    batchBusy = true
    Task { @MainActor in
      defer { batchBusy = false }
      if allow, !(await AppLock.mayAllow()) { return }
      let nowMs = Date.now.timeIntervalSince1970 * 1000
      for target in targets {
        asks.answered(target.item.host, target.sessionId, entryId: target.entryId)
        selectedIds.remove(target.item.id)
      }
      await withTaskGroup(of: Void.self) { group in
        for target in targets {
          group.addTask {
            do {
              try await target.item.host.client.respondToPermission(
                target.sessionId, requestId: target.requestId, optionId: target.optionId, note: nil)
              await MainActor.run {
                let summary = target.item.host.summary(target.sessionId)
                let projectName = target.item.folder.map { target.item.host.projectName($0) }
                  ?? String(localized: "No project")
                app.agentInbox.recordDoneBlocking(
                  DoneBlockingRecord(
                    id: target.item.id,
                    hostId: target.item.host.id,
                    sessionId: target.sessionId,
                    taskId: target.item.node?.task?.id,
                    botId: target.item.bot(in: app)?.ref.botId,
                    agentId: target.item.agentIds.first,
                    agentName: target.agentName,
                    title: target.title,
                    taskTitle: target.item.name(in: app),
                    projectName: projectName,
                    branch: summary?.branch,
                    context: nil,
                    tagLabel: target.tag.label,
                    tagTone: target.tag.tone,
                    outcomeLabel: allow ? String(localized: "Allowed once") : String(localized: "Denied"),
                    outcomeTone: allow ? .ok : .danger,
                    answeredAt: nowMs
                  )
                )
              }
            } catch let error as HostRequestError where error.answeredAlready || error.code == "not_found" {
            } catch {
              await MainActor.run {
                asks.answerFailed(
                  target.item.host, target.sessionId, entryId: target.entryId, target.item.host.words(for: error))
              }
            }
          }
        }
      }
      exitSelection()
    }
  }
}

// MARK: - Inbox Rows

/// Fixed 2-line row for a blocking `Needs you` item (`g15-inbox-list.png`, `.ix-row`).
private struct InboxBlockingRow: View {
  let item: NeedItem
  let unread: Bool
  let selecting: Bool
  let selected: Bool
  let onTap: () -> Void
  @Environment(AppModel.self) private var app

  var body: some View {
    let asks = app.requests.asks
    let view = app.requests.view(item)
    let eligible = item.isBatchEligible(asks)
    let bot = item.bot(in: app)
    let tag = InboxCopy.blockingTag(for: item, asks: asks)
    let title = InboxCopy.blockingTitle(for: item, asks: asks, view: view)
    let taskName = item.name(in: app)
    let failure = item.sessionId.flatMap { asks.failure(item.host, $0, entryId: item.entryId) }

    Button(action: onTap) {
      HStack(alignment: .top, spacing: 12) {
        if selecting {
          ChoiceMark(multi: true, on: eligible && selected)
            .opacity(eligible ? 1 : 0.32)
            .padding(.top, 6)
        }
        NeedMark(item: item, bot: bot, size: 30)
          .clipShape(RoundedRectangle(cornerRadius: bot != nil ? 9 : 15, style: .continuous))
          .padding(.top, 1)

        VStack(alignment: .leading, spacing: 3) {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: title)
              .font(Typography.scaled(16, unread ? .semibold : .medium, relativeTo: .body))
              .tracking(-0.16)
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            Spacer(minLength: 0)
            TimelineView(.periodic(from: .now, by: 30)) { context in
              let ago =
                item.host.state.isConnected
                ? RelativeTime.short(item.askedAt, now: context.date)
                : RelativeTime.clock(item.askedAt)
              Text(verbatim: ago)
                .font(Typography.scaled(13, relativeTo: .footnote))
                .foregroundStyle(Palette.ink3)
                .monospacedDigit()
                .fixedSize()
            }
          }

          HStack(spacing: 5) {
            Text(verbatim: tag.label)
              .fontWeight(.medium)
              .foregroundStyle(InboxCopy.textColor(for: tag.tone))
              .fixedSize()
            Text(verbatim: "·")
              .foregroundStyle(Palette.ink3)
            Text(verbatim: taskName)
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
            Spacer(minLength: 8)
            HostIcon(item.host.info, size: 11, relativeTo: .caption2)
              .foregroundStyle(Palette.ink3)
              .fixedSize()
          }
          .font(Typography.scaled(13.5, relativeTo: .footnote))

          if let failure, !failure.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
              Image(icon: .alert).font(Typography.icon(12))
              Text(verbatim: failure).lineLimit(2)
            }
            .font(.footnote)
            .foregroundStyle(Palette.danger)
            .padding(.top, 2)
          }
        }
      }
      .padding(.leading, 22)
      .padding(.trailing, 20)
      .padding(.vertical, 10)
      .overlay(alignment: .topLeading) {
        if !selecting && unread {
          Circle()
            .fill(Palette.control)
            .frame(width: 8, height: 8)
            .offset(x: 8, y: 22)
            .accessibilityLabel("Unread")
        }
      }
      .background(selecting && eligible && selected ? Palette.controlTint : .clear)
      .contentShape(Rectangle())
    }
    .buttonStyle(RowPressStyle())
    .disabled(selecting && !eligible)
    .opacity(item.host.isOffline ? 0.45 : 1)
    .accessibilityAddTraits(selecting && eligible && selected ? .isSelected : [])
  }
}

/// Fixed 2-line row for an open non-blocking `AgentInboxItem` (`g15-inbox-list.png`, `.ix-row`).
private struct InboxMessageRow: View {
  let scoped: ScopedAgentInboxItem
  let onTap: () -> Void
  @Environment(AppModel.self) private var app

  var body: some View {
    let item = scoped.item
    let host = app.host(scoped.hostId)
    let bot = item.botId.flatMap { host?.bot($0) }
    let tagLabel = InboxCopy.messageTagString(item.kind)
    let tagColor = InboxCopy.textColor(for: item.kind.tone)

    Button(action: onTap) {
      HStack(alignment: .top, spacing: 12) {
        InboxAgentMark(
          agentId: item.agentId ?? item.harness,
          bot: bot,
          botFallbackName: item.agentName,
          host: host,
          size: 30
        )
        .padding(.top, 1)

        VStack(alignment: .leading, spacing: 3) {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: item.title)
              .font(Typography.scaled(16, item.unread ? .semibold : .regular, relativeTo: .body))
              .tracking(-0.16)
              .foregroundStyle(item.unread ? Palette.ink : Palette.ink2)
              .lineLimit(1)
            Spacer(minLength: 0)
            TimelineView(.periodic(from: .now, by: 30)) { context in
              Text(verbatim: RelativeTime.short(item.createdAt, now: context.date))
                .font(Typography.scaled(13, relativeTo: .footnote))
                .foregroundStyle(Palette.ink3)
                .monospacedDigit()
                .fixedSize()
            }
          }

          HStack(spacing: 5) {
            Text(verbatim: tagLabel)
              .fontWeight(.medium)
              .foregroundStyle(tagColor)
              .fixedSize()
            if !item.taskTitle.isEmpty {
              Text(verbatim: "·")
                .foregroundStyle(Palette.ink3)
              Text(verbatim: item.taskTitle)
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let host {
              HostIcon(host.info, size: 11, relativeTo: .caption2)
                .foregroundStyle(Palette.ink3)
                .fixedSize()
            }
          }
          .font(Typography.scaled(13.5, relativeTo: .footnote))
        }
      }
      .padding(.leading, 22)
      .padding(.trailing, 20)
      .padding(.vertical, 10)
      .overlay(alignment: .topLeading) {
        if item.unread {
          Circle()
            .fill(Palette.control)
            .frame(width: 8, height: 8)
            .offset(x: 8, y: 22)
            .accessibilityLabel("Unread")
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(RowPressStyle())
    .opacity(host?.isOffline == true ? 0.45 : 1)
  }
}

/// Subdued Done tab row for a completed `AgentInboxItem` (`g15-inbox-done.png`).
private struct InboxDoneMessageRow: View {
  let scoped: ScopedAgentInboxItem
  let onTap: () -> Void
  @Environment(AppModel.self) private var app

  var body: some View {
    let item = scoped.item
    let host = app.host(scoped.hostId)
    let bot = item.botId.flatMap { host?.bot($0) }
    let outcome = InboxCopy.doneOutcome(for: item)

    Button(action: onTap) {
      HStack(alignment: .top, spacing: 12) {
        InboxAgentMark(
          agentId: item.agentId ?? item.harness,
          bot: bot,
          botFallbackName: item.agentName,
          host: host,
          size: 30,
          dimmed: true
        )
        .padding(.top, 1)

        VStack(alignment: .leading, spacing: 4) {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: item.title)
              .font(Typography.scaled(16, .regular, relativeTo: .body))
              .tracking(-0.16)
              .foregroundStyle(Palette.ink2)
              .lineLimit(1)
            Spacer(minLength: 0)
            Text(verbatim: InboxCopy.doneClock(item.doneAt))
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(Palette.ink3)
              .monospacedDigit()
              .fixedSize()
          }

          HStack(spacing: 5) {
            InboxDoneOutcomeTag(text: outcome.label, tone: outcome.tone)
            if !item.taskTitle.isEmpty {
              Text(verbatim: "·")
                .foregroundStyle(Palette.ink3)
              Text(verbatim: item.taskTitle)
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let host {
              HostIcon(host.info, size: 11, relativeTo: .caption2)
                .foregroundStyle(Palette.ink3)
                .fixedSize()
            }
          }
          .font(Typography.scaled(13.5, relativeTo: .footnote))
        }
      }
      .padding(.leading, 22)
      .padding(.trailing, 20)
      .padding(.vertical, 10)
      .contentShape(Rectangle())
    }
    .buttonStyle(RowPressStyle())
  }
}

/// Subdued Done tab row for a locally completed blocking request (`g15-inbox-done.png`).
private struct InboxDoneBlockingRow: View {
  let record: DoneBlockingRecord
  let onTap: () -> Void
  @Environment(AppModel.self) private var app

  var body: some View {
    let host = app.host(record.hostId)
    let bot = record.botId.flatMap { host?.bot($0) }

    Button(action: onTap) {
      HStack(alignment: .top, spacing: 12) {
        InboxAgentMark(
          agentId: record.agentId,
          bot: bot,
          botFallbackName: record.agentName,
          host: host,
          size: 30,
          dimmed: true
        )
        .padding(.top, 1)

        VStack(alignment: .leading, spacing: 4) {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: record.title)
              .font(Typography.scaled(16, .regular, relativeTo: .body))
              .tracking(-0.16)
              .foregroundStyle(Palette.ink2)
              .lineLimit(1)
            Spacer(minLength: 0)
            Text(verbatim: InboxCopy.doneClock(record.answeredAt))
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(Palette.ink3)
              .monospacedDigit()
              .fixedSize()
          }

          HStack(spacing: 5) {
            InboxDoneOutcomeTag(text: record.outcomeLabel, tone: record.outcomeTone)
            if !record.taskTitle.isEmpty {
              Text(verbatim: "·")
                .foregroundStyle(Palette.ink3)
              Text(verbatim: record.taskTitle)
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let host {
              HostIcon(host.info, size: 11, relativeTo: .caption2)
                .foregroundStyle(Palette.ink3)
                .fixedSize()
            }
          }
          .font(Typography.scaled(13.5, relativeTo: .footnote))
        }
      }
      .padding(.leading, 22)
      .padding(.trailing, 20)
      .padding(.vertical, 10)
      .contentShape(Rectangle())
    }
    .buttonStyle(RowPressStyle())
  }
}

// MARK: - Batch Action Bar & Empty States

/// Floating Liquid Glass batch bar while safe permissions are checked in Select mode.
private struct InboxBatchBar: View {
  let count: Int
  let busy: Bool
  let onDeny: () -> Void
  let onAllow: () -> Void

  var body: some View {
    CardAnswers {
      Button(action: onDeny) {
        Label {
          Text("Deny all (\(count))").minimumScaleFactor(0.82)
        } icon: {
          Image(icon: .close).foregroundStyle(Palette.dangerStrong)
        }
      }
      .buttonStyle(.card(.secondary))

      Button(action: onAllow) {
        Label {
          Text("Allow all once (\(count))").minimumScaleFactor(0.82)
        } icon: {
          Image(icon: .check)
        }
      }
      .buttonStyle(.card(.primary))
    }
    .disabled(busy)
    .padding(8)
    .kettuGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous), fallback: .tray)
  }
}

private struct InboxOpenEmpty: View {
  let runningCount: Int
  let onViewRunning: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      Tile(icon: .overview, size: .large)
      Text("All caught up")
        .font(Typography.scaled(20, .semibold, relativeTo: .title3))
        .foregroundStyle(Palette.ink)
        .padding(.top, 16)
      Group {
        if runningCount > 0 {
          Text("\(runningCount) tasks keep running in the background")
        } else {
          Text("When an agent needs a decision, approval, or hands something back, it lands here.")
        }
      }
      .font(Typography.scaled(15, relativeTo: .subheadline))
      .foregroundStyle(Palette.ink2)
      .multilineTextAlignment(.center)
      .frame(maxWidth: 280)
      .padding(.top, 6)
      if runningCount > 0 {
        Button("View running now", action: onViewRunning)
          .buttonStyle(.secondary(.regular))
          .padding(.top, 16)
      }
    }
    .padding(.horizontal, 24)
    .padding(.bottom, 48)
  }
}

private struct InboxDoneEmpty: View {
  var body: some View {
    VStack(spacing: 0) {
      Tile(icon: .checkCircle, size: .large)
      Text("Nothing done yet")
        .font(Typography.scaled(20, .semibold, relativeTo: .title3))
        .foregroundStyle(Palette.ink)
        .padding(.top, 16)
      Text("What you answer or archive shows up here, with what you chose.")
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
        .multilineTextAlignment(.center)
        .frame(maxWidth: 280)
        .padding(.top, 6)
    }
    .padding(.horizontal, 24)
    .padding(.bottom, 48)
  }
}
