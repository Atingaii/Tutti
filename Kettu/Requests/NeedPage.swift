import KettuKit
import SwiftUI

/// What waits for the user across every computer, on a page: beside a split layout's sidebar
/// each request on a card of its own, answered in place; on a phone, where the drawer answers
/// them, one row that opens it. Holds blocking requests only; messages live in Inbox.
struct NeedPage: View {
  @Environment(AppModel.self) private var app
  @Environment(\.inSplitLayout) private var inSplitLayout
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
      if items.isEmpty {
        ContentUnavailableView {
          Label("All caught up", image: .checkCircle)
        } description: {
          Text("When an agent needs a decision, approval, or permission, it lands here.")
        }
        .allowsHitTesting(false)
      }
    }
    .navigationBarTitleDisplayMode(.inline)
    .toolbar(.hidden, for: .tabBar)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        let menu = more(items)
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
  }

  private func title(_ count: Int) -> Text {
    if count > 0 { return Text("\(count) need you") }
    return Text("Needs you")
  }

  private var batchTitle: Text {
    guard let asking else { return Text(verbatim: "") }
    return asking.allow
      ? Text("Allow \(asking.items.count) safe requests once?") : Text("Deny \(asking.items.count) safe requests?")
  }

  private func more(_ items: [NeedItem]) -> [PopItem] {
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

  private func answer(_ batch: Batch) {
    guard !busy else { return }
    busy = true
    Task {
      await app.answerTogether(batch.items, allow: batch.allow)
      busy = false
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
