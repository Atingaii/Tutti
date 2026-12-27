import KettuKit
import SwiftUI

/// What waits and what goes on across every computer, on a page: beside a split layout's sidebar
/// each request on a card of its own, answered in place; on a phone, where the drawer over Home
/// answers them, one row that opens it. Under them is what agents posted to look at, what runs
/// now, and what was answered.
struct NeedPage: View {
  @Environment(AppModel.self) private var app
  @Environment(\.inSplitLayout) private var inSplitLayout
  @Environment(\.tabletInboxSelect) private var tabletInboxSelect
  @State private var asking: Batch?
  @State private var busy = false

  /// Safe permissions about to be answered together.
  private struct Batch: Identifiable {
    let items: [NeedItem]
    let allow: Bool
    var id: Bool { allow }
  }

  var body: some View {
    let items = app.requests.items(in: app)
    let messages = app.agentInbox.openMessages()
    let running = RunningNowItem.items(in: app).filter { $0.group == .running }
    let done = app.agentInbox.doneDaySections()
    let nothing = items.isEmpty && messages.isEmpty && running.isEmpty && done.isEmpty
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 14) {
        title(items.count)
          .font(Typography.scaled(28, .bold, relativeTo: .title))
          .tracking(-0.4)
          .foregroundStyle(Palette.ink)
          .padding(.horizontal, 2)
          .accessibilityAddTraits(.isHeader)
        if inSplitLayout {
          ForEach(items) { NeedCard(item: $0) }
        } else if !items.isEmpty {
          waitingRow(items)
        }
        if !messages.isEmpty {
          section(Text("To look at")) {
            ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
              OverviewMessageRow(scoped: message) { open(message) }.ruled(index > 0)
            }
          }
        }
        if !running.isEmpty {
          section(Text("Running now")) {
            ForEach(Array(running.enumerated()), id: \.element.id) { index, item in
              RunningRow(item: item).ruled(index > 0)
            }
          }
        }
        ForEach(done) { day in
          section(Text(verbatim: InboxCopy.dayBucketTitle(day.bucket))) {
            ForEach(Array(day.items.enumerated()), id: \.element.id) { index, entry in
              DoneRow(entry: entry) { open(entry) }.ruled(index > 0)
            }
          }
        }
      }
      .frame(maxWidth: 640)
      // Once a card goes, the next one stands where its answers were; one that comes stands on top.
      .holdsAnswers(
        ofCards: inSplitLayout ? items.map { $0.answersId(app.requests.view($0)) } : [], asks: app.requests.asks
      )
      .padding(.horizontal, 16)
      .padding(.top, inSplitLayout ? 20 : 4)
      .padding(.bottom, 40)
      .frame(maxWidth: .infinity)
    }
    .background(Palette.desk.ignoresSafeArea())
    .kettuScrollEdgeSoftTop()
    .overlay {
      if nothing {
        ContentUnavailableView {
          Label("All caught up", image: .checkCircle)
        } description: {
          Text("When an agent needs a decision, approval, or hands something back, it lands here.")
        }
        .allowsHitTesting(false)
      }
    }
    .navigationBarTitleDisplayMode(.inline)
    .toolbar(.hidden, for: .tabBar)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        let menu = more(items, messages)
        if !menu.isEmpty {
          PopButton {
            menu
          } label: {
            Image(icon: .more).frame(minWidth: 32, minHeight: 32)
          }
          .disabled(busy)
          .accessibilityLabel("More")
        }
      }
    }
    .confirmationDialog(
      batchTitle, isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
      titleVisibility: .visible, presenting: asking
    ) { batch in
      Button(role: batch.allow ? nil : .destructive) {
        answer(batch)
      } label: {
        batch.allow ? Text("Allow once") : Text("Deny")
      }
      Button("Cancel", role: .cancel) {}
    } message: { batch in
      // Every request by what it asks for, which its session's name does not say. The numbers tell
      // that more follow where the list is cut.
      let lines = batch.items.enumerated().map { "\($0.offset + 1). \($0.element.batchLine(app.requests.asks))" }
        .joined(separator: "\n")
      batch.items.count > 5
        ? Text("Scroll to see all \(batch.items.count).\n\(lines)") : Text(verbatim: lines)
    }
    .task(id: app.hosts.map { "\($0.id):\($0.state.isConnected)" }.joined(separator: ",")) {
      await app.agentInbox.refresh(hosts: app.hosts)
    }
  }

  private func title(_ count: Int) -> Text {
    if count > 0, inSplitLayout { return Text("\(count) need you") }
    return Text("Overview")
  }

  private var batchTitle: Text {
    guard let asking else { return Text(verbatim: "") }
    return asking.allow
      ? Text("Allow \(asking.items.count) safe requests once?") : Text("Deny \(asking.items.count) safe requests?")
  }

  private func more(_ items: [NeedItem], _ messages: [ScopedAgentInboxItem]) -> [PopItem] {
    let asks = app.requests.asks
    let safe = items.filter { $0.isBatchEligible(asks) }
    var menu: [PopItem] = []
    if safe.count > 1 {
      menu.append(
        .row(String(localized: "Allow \(safe.count) safe requests once"), icon: .check) {
          asking = Batch(items: safe, allow: true)
        })
      menu.append(
        .row(String(localized: "Deny \(safe.count) safe requests"), icon: .close) {
          asking = Batch(items: safe, allow: false)
        })
    }
    if messages.contains(where: \.item.unread) {
      if !menu.isEmpty { menu.append(.line) }
      menu.append(
        .row(String(localized: "Mark all read"), icon: .checkDouble) { app.agentInbox.markAllRead(hosts: app.hosts) })
    }
    return menu
  }

  private func waitingRow(_ items: [NeedItem]) -> some View {
    Button {
      app.requests.sheet = true
    } label: {
      RequestBarLabel(items: items)
        .padding(.horizontal, 14)
        .frame(minHeight: 60)
        .contentShape(Rectangle())
    }
    .buttonStyle(RowPressStyle())
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
  }

  private func section<Rows: View>(_ title: Text, @ViewBuilder rows: () -> Rows) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      title.font(Typography.scaled(15, .medium, relativeTo: .subheadline)).foregroundStyle(Palette.ink3)
        .padding(.horizontal, 14)
        .accessibilityAddTraits(.isHeader)
      VStack(spacing: 0) { rows() }
        .background(Palette.card)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
    .padding(.top, 8)
  }

  private func open(_ message: ScopedAgentInboxItem) {
    if let host = app.host(message.hostId), message.item.unread {
      app.agentInbox.markRead(host: host, item: message.item, unread: false)
    }
    open(.message(hostId: message.hostId, itemId: message.item.id))
  }

  private func open(_ entry: InboxDoneEntry) {
    switch entry {
    case .message(let scoped): open(.message(hostId: scoped.hostId, itemId: scoped.item.id))
    case .blocking(let record): open(.doneBlocking(id: record.id))
    }
  }

  private func open(_ route: InboxDetailRoute) {
    if let tabletInboxSelect { tabletInboxSelect(route) } else { app.open(.inboxDetail(route)) }
  }

  private func answer(_ batch: Batch) {
    guard !busy else { return }
    busy = true
    Task {
      await app.answerTogether(batch.items, allow: batch.allow)
      busy = false
    }
  }
}

extension View {
  /// A hairline over this row, under the one before.
  fileprivate func ruled(_ on: Bool) -> some View {
    overlay(alignment: .top) {
      if on { Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 46) }
    }
  }
}

/// One waiting request on the page: its head opens where it comes from, its answers are here.
private struct NeedCard: View {
  let item: NeedItem
  @Environment(AppModel.self) private var app

  var body: some View {
    let store = app.requests
    let view = store.view(item)
    VStack(alignment: .leading, spacing: 8) {
      Button(action: open) { NeedHead(item: item, open: true, asks: store.asks, view: view) }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Opens the session"))
      NeedBody(item: item, asks: store.asks, view: view, open: open)
        .disabled(!item.host.state.isConnected)
    }
    .padding(.horizontal, 15)
    .padding(.top, 10)
    .padding(.bottom, 14)
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
  }

  private func open() { item.open(in: app, regular: app.usesSplitSelection) }
}

/// A row of the page: a mark, a name over one line of facts, and what goes at its end.
private struct OverviewRowBody<Mark: View, End: View>: View {
  let title: String
  let facts: Text
  var strong = false
  var quiet = false
  @ViewBuilder let mark: Mark
  @ViewBuilder let end: End

  var body: some View {
    HStack(spacing: 10) {
      mark.frame(width: 22, height: 22)
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: title)
          .font(Typography.scaled(16, strong ? .semibold : .regular, relativeTo: .callout))
          .foregroundStyle(quiet ? Palette.ink2 : Palette.ink)
        facts.font(Typography.facts).foregroundStyle(Palette.ink3)
      }
      .lineLimit(1)
      .frame(maxWidth: .infinity, alignment: .leading)
      end.font(Typography.facts).foregroundStyle(Palette.ink3).monospacedDigit().fixedSize()
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
    .frame(minHeight: 56)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }
}

/// Something an agent posted to look at that nothing waits on.
private struct OverviewMessageRow: View {
  let scoped: ScopedAgentInboxItem
  let action: () -> Void
  @Environment(AppModel.self) private var app

  var body: some View {
    let item = scoped.item
    let host = app.host(scoped.hostId)
    let kind = Text(verbatim: InboxCopy.messageTagString(item.kind))
      .foregroundStyle(item.kind == .failed ? Palette.danger : Palette.ink2)
    Button(action: action) {
      OverviewRowBody(
        title: item.title, facts: item.taskTitle.isEmpty ? kind : Text("\(kind) · \(Text(verbatim: item.taskTitle))"),
        strong: item.unread
      ) {
        PostedMark(
          agentId: item.agentId ?? item.harness, bot: item.botId.flatMap { host?.bot($0) }, name: item.agentName,
          host: host)
      } end: {
        HStack(spacing: 7) {
          TimelineView(.periodic(from: .now, by: 30)) { context in
            Text(verbatim: RelativeTime.short(host?.clock.local(item.createdAt) ?? item.createdAt, now: context.date))
          }
          if item.unread {
            Circle().fill(Palette.control).frame(width: 8, height: 8).accessibilityLabel("Unread")
          }
        }
      }
    }
    .buttonStyle(RowPressStyle())
    .opacity(host?.isOffline == true ? 0.5 : 1)
  }
}

/// A task, session, Bot or routine at work on any computer.
private struct RunningRow: View {
  let item: RunningNowItem
  @Environment(AppModel.self) private var app

  var body: some View {
    Button {
      item.open(in: app, regular: app.usesSplitSelection)
    } label: {
      OverviewRowBody(
        title: item.title,
        facts: Text(verbatim: "\(item.subtitleSubject) · \(item.host.displayName)")
      ) {
        if let bot = item.bot {
          PostedMark(agentId: item.agentId, bot: bot, name: item.botFallbackName, host: item.host)
        } else if item.ringStates.count > 1 {
          TaskRing(states: item.ringStates, size: 20, line: 2.4)
        } else {
          AgentMark(item.agentId ?? "", size: 20)
        }
      } end: {
        HStack(spacing: 7) {
          if let progress = item.stepProgressText { Text(verbatim: progress) }
          DotMatrix(size: 14, tint: Palette.fox, live: item.host.state.isConnected)
        }
      }
    }
    .buttonStyle(RowPressStyle())
    .opacity(item.host.isOffline ? 0.5 : 1)
  }
}

/// What was answered or put away, with what was chosen.
private struct DoneRow: View {
  let entry: InboxDoneEntry
  let action: () -> Void
  @Environment(AppModel.self) private var app

  var body: some View {
    let host = app.host(entry.hostId)
    let (title, under, outcome, tone, agentId, botId, name) = facts
    let word = Text(verbatim: outcome)
      .foregroundStyle(tone == .danger ? Palette.danger : tone == .ok ? Palette.success : Palette.ink2)
    Button(action: action) {
      OverviewRowBody(
        title: title, facts: under.isEmpty ? word : Text("\(word) · \(Text(verbatim: under))"), quiet: true
      ) {
        PostedMark(agentId: agentId, bot: botId.flatMap { host?.bot($0) }, name: name, host: host).opacity(0.8)
      } end: {
        Text(verbatim: InboxCopy.doneClock(entry.doneAt))
      }
    }
    .buttonStyle(RowPressStyle())
  }

  private var facts: (String, String, String, InboxDoneOutcomeTone, String?, String?, String?) {
    switch entry {
    case .message(let scoped):
      let item = scoped.item
      let outcome = InboxCopy.doneOutcome(for: item)
      return (
        item.title, item.taskTitle, outcome.label, outcome.tone, item.agentId ?? item.harness, item.botId,
        item.agentName
      )
    case .blocking(let record):
      return (
        record.title, record.taskTitle, record.outcomeLabel, record.outcomeTone, record.agentId, record.botId,
        record.agentName
      )
    }
  }
}

/// A Bot's avatar, or an agent's mark.
private struct PostedMark: View {
  let agentId: String?
  let bot: BotView?
  let name: String?
  let host: HostModel?

  var body: some View {
    if let bot, let host {
      BotAvatarView(avatar: bot.avatar, size: 22, host: host, botId: bot.id, fallbackName: name ?? bot.name)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    } else {
      AgentMark(agentId ?? "", size: 20)
    }
  }
}

extension AppModel {
  /// Opens what waits for the user: the drawer over the page in front, or the page beside a split
  /// layout's sidebar.
  func openNeeds() {
    if regular { open(.overview) } else { requests.sheet = true }
  }

  /// Says that requests answered here were gone by then: in the drawer while it is open, and at the
  /// bottom of the screen.
  func sayRequestsGone(_ count: Int = 1) {
    let note = Toast(
      message: count > 1
        ? String(localized: "\(count) requests were already answered or withdrawn.")
        : String(localized: "This request was already answered or withdrawn."),
      action: String(localized: "OK")
    ) {}
    requests.goneNote = note.id
    toast = note
  }

  /// Sends Allow once or Deny to several safe permissions, after one Face ID when allowing asks
  /// for it. One that fails stays and says why.
  func answerTogether(_ items: [NeedItem], allow: Bool) async {
    let asks = requests.asks
    if allow, !(await AppLock.mayAllow()) { return }
    let sends = items.compactMap { item -> Task<Bool, Never>? in
      guard let batch = item.batchPermission(asks), let permission = batch.tool.permission else { return nil }
      let option =
        allow
        ? permission.options.first { $0.kind == .allowOnce }
        : permission.options.first { $0.kind == .rejectOnce } ?? permission.options.first { !$0.kind.allows }
      guard let option else { return nil }
      let record = doneRecord(item, sessionId: batch.sessionId, allow: allow)
      let sessionId = batch.sessionId
      let entryId = batch.entryId
      let requestId = permission.requestId
      asks.answered(item.host, sessionId, entryId: entryId)
      return Task {
        do {
          try await item.host.client.respondToPermission(
            sessionId, requestId: requestId, optionId: option.id, note: nil)
          agentInbox.recordDoneBlocking(record)
        } catch let error as HostRequestError where error.answeredAlready || error.code == "not_found" {
          item.host.requestsMayDiffer(sessionId)
          return true
        } catch {
          asks.answerFailed(item.host, sessionId, entryId: entryId, item.host.words(for: error))
        }
        return false
      }
    }
    var gone = 0
    for send in sends where await send.value { gone += 1 }
    if gone > 0 { sayRequestsGone(gone) }
  }

  private func doneRecord(_ item: NeedItem, sessionId: String, allow: Bool) -> DoneBlockingRecord {
    let asks = requests.asks
    let tag = InboxCopy.blockingTag(for: item, asks: asks)
    let bot = item.bot(in: self)
    return DoneBlockingRecord(
      id: item.id, hostId: item.host.id, sessionId: sessionId, taskId: item.node?.task?.id, botId: bot?.ref.botId,
      agentId: item.agentIds.first, agentName: bot?.name ?? item.host.agentName(item.agentIds.first ?? ""),
      title: InboxCopy.blockingTitle(for: item, asks: asks, view: requests.view(item)), taskTitle: item.name(in: self),
      projectName: item.folder.map { item.host.projectName($0) } ?? String(localized: "No project"),
      branch: item.host.summary(sessionId)?.branch, context: nil, tagLabel: tag.label, tagTone: tag.tone,
      outcomeLabel: allow ? String(localized: "Allowed once") : String(localized: "Denied"),
      outcomeTone: allow ? .ok : .danger, answeredAt: Date.now.timeIntervalSince1970 * 1000)
  }
}
