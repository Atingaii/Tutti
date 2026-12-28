import KettuKit
import SwiftUI

/// Everything a Bot worked on, or what ended in the last week: found by its words, narrowed to
/// what did not get done or to where it came from, and put under its day or its chat.
struct BotWorkRecordView: View {
  enum Source: CaseIterable {
    case chat, channel, webhook, routine, handoff

    var title: String {
      switch self {
      case .chat: String(localized: "Chat")
      case .channel: String(localized: "Channels")
      case .webhook: String(localized: "Webhooks")
      case .routine: String(localized: "Routines")
      case .handoff: String(localized: "Handoffs")
      }
    }

    var icon: ImageResource {
      switch self {
      case .chat: .chat
      case .channel: .send
      case .webhook: .webhook
      case .routine: .routines
      case .handoff: .swap
      }
    }

    func holds(_ request: BotRequest) -> Bool {
      switch request.source.kind {
      case .main, .mention: self == .chat
      case .channel: self == .channel
      case .webhook: self == .webhook
      case .routine: self == .routine
      case .handoff: self == .handoff
      default: false
      }
    }
  }

  let host: HostModel
  let bot: BotView
  /// Only what ended in the last seven days.
  var week = false

  @Environment(AppModel.self) private var app
  @State private var query = ""
  @State private var notDoneOnly = false
  @State private var byChat = false
  @State private var source: Source?
  @State private var opened: String?
  @State private var failure: String?

  private var online: Bool { host.state.isConnected }

  /// Newest first, with the tries of one task under its last one.
  private var rows: [BotRequest] {
    let since = Date.now.timeIntervalSince1970 * 1000 - 7 * 24 * 3_600_000
    // A retry can still be running. Pick the current attempt before filtering by completion.
    let latest = BotRequest.groupedAttempts(host.requests(forBot: bot.id)).rows
    let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
    return latest.sorted { $0.endTimestampMs > $1.endTimestampMs }.filter { request in
      if week && (!(request.status.isTerminal || request.status == .approvalTimeout) || request.endTimestampMs < since)
      {
        return false
      }
      if let source, !source.holds(request) { return false }
      if notDoneOnly, !isNotDone(request) { return false }
      return words.isEmpty
        || [request.title, request.projectName, request.summary ?? ""].contains {
          $0.localizedCaseInsensitiveContains(words)
        }
    }
  }

  private func isNotDone(_ request: BotRequest) -> Bool {
    switch request.status {
    case .failed, .approvalTimeout, .expired, .cancelled: true
    default: false
    }
  }

  var body: some View {
    let rows = rows
    List {
      SearchField(prompt: Text("Search work record"), text: $query, raised: true)
        .botRow(top: 6, bottom: 4)
      if notDoneOnly || source != nil {
        HStack(spacing: 8) {
          Text(
            verbatim: [notDoneOnly ? String(localized: "Not done") : nil, source?.title].compactMap(\.self)
              .joined(separator: " · "))
          Spacer(minLength: 8)
          Button("Show all") {
            notDoneOnly = false
            source = nil
          }
          .buttonStyle(.plain)
          .foregroundStyle(Palette.primaryInk)
          .contentShape(Rectangle().inset(by: -10))
        }
        .font(Typography.scaled(13, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .botRow(top: 6, bottom: 0)
      }
      if rows.isEmpty {
        BotDetailEmptyStage(icon: .history, title: empty).botRow()
      } else if byChat {
        ForEach(BotRequest.groupDoneByChat(rows) { resolveDoneChatOrigin(for: $0, bot: bot, host: host) }) { group in
          BotListHeader(title: Text(verbatim: group.title), count: group.requests.count)
          ForEach(group.requests) { row($0) }
        }
      } else {
        ForEach(BotRequest.groupDoneByDay(rows)) { group in
          BotListHeader(title: Text(verbatim: BotV2Labels.doneDayTitle(group.dayStartMs)), count: group.requests.count)
          ForEach(group.requests) { row($0) }
        }
      }
    }
    .botList()
    .kettuNavigationTitle(week ? Text("Last 7 days") : Text("Work record"), subtitle: bot.name)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        PopButton(items: menu) { Image(icon: .sort) }
          .accessibilityLabel("Sort and filter")
      }
    }
    .navigationDestination(item: $opened) { BotTaskDetailView(host: host, bot: bot, requestId: $0) }
    .failureAlert($failure)
    .refreshable { await host.refreshBots() }
  }

  private var empty: Text {
    if !query.isEmpty || notDoneOnly || source != nil { return Text("No matching records") }
    return week ? Text("Nothing in the last 7 days") : Text("Nothing here yet")
  }

  private func menu() -> [PopItem] {
    var items: [PopItem] = [
      .row(String(localized: "By day"), icon: .calendar, on: !byChat) { byChat = false },
      .row(String(localized: "By chat"), icon: .chat, on: byChat) { byChat = true },
      .line,
      .row(String(localized: "Not done"), icon: .alert, on: notDoneOnly) { notDoneOnly.toggle() },
      .line,
    ]
    for kind in Source.allCases {
      items.append(.row(kind.title, icon: kind.icon, on: source == kind) { source = source == kind ? nil : kind })
    }
    let left = rows.filter { isNotDone($0) && $0.canArchive && $0.archivedAt == nil }
    if online, !left.isEmpty {
      items += [.line, .row(String(localized: "Put all not done away"), icon: .archiveBox) { putAway(left) }]
    }
    return items
  }

  @ViewBuilder private func row(_ request: BotRequest) -> some View {
    if isNotDone(request) {
      BotNotDoneListRow(request: request, online: online) {
        opened = request.id
      } onRetry: {
        Task { await host.retryPendingBotRequest(request.id) }
      }
      .botRow()
      .swipeActions(edge: .trailing, allowsFullSwipe: true) {
        if online, request.canArchive, request.archivedAt == nil {
          Button("Put away", image: .archiveBox) { putAway([request]) }.tint(Palette.ink3)
        }
      }
    } else {
      Button {
        opened = request.id
      } label: {
        BotListRow(title: request.shownTitle, time: BotV2Labels.shortRowTime(request.endTimestampMs)) {
          BotRowTile {
            if request.status == .delivered {
              Image(icon: .checkCircle).font(Typography.icon(17)).foregroundStyle(Palette.success)
            } else {
              AgentMark(request.agentId, size: 17)
            }
          }
        } lines: {
          Text(
            verbatim: request.status == .delivered
              ? request.endLine(bot: bot, home: host)
              : "\(BotV2Labels.requestStatusLabel(request.status).text) · \(request.place(bot: bot, home: host))"
          )
          .lineLimit(1)
        }
      }
      .buttonStyle(.plain)
      .botRow()
    }
  }

  private func putAway(_ requests: [BotRequest]) {
    Task {
      do {
        let done = try await host.archiveBotRequests(requests.map(\.id)).map(\.id)
        guard !done.isEmpty else { return }
        app.toast = Toast(message: String(localized: "Put away. It stays in the work record.")) {
          Task { try? await host.unarchiveBotRequests(done) }
        }
      } catch {
        failure = host.words(for: error)
      }
    }
  }
}
