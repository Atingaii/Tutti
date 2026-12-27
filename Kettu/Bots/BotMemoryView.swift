import KettuKit
import SwiftUI
import UIKit

/// What a Bot remembers, shared by every chat with it: what waits for the user's word first, then
/// the entries. Memory kept by another provider is searched there, and says when it is not ready.
struct BotMemoryView: View {
  let host: HostModel
  let bot: BotView
  @Binding var addingMemory: Bool

  @State private var query = ""
  @State private var externalSearch = MemorySearchPage()
  @State private var editingEntryId: String?
  @State private var openedEntryId: String?
  @State private var pendingDelete: MemoryEntry?
  @State private var busyProposalId: String?
  @State private var failure: String?
  @Environment(AppModel.self) private var app: AppModel?

  private var memory: HostMemory { HostMemory.of(host) }
  private var scope: MemoryScope { .bot(bot.id) }
  private var online: Bool { host.state.isConnected }
  private var botStatus: MemoryLayerBackendStatus { memory.layerStatus(.bot) }
  private var canWrite: Bool { memory.canWrite(.bot) }

  private var proposals: [BotMemoryProposal] {
    host.botMemoryProposals[bot.id] ?? []
  }

  private var trimmedQuery: String {
    query.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var rawEntries: [MemoryEntry]? {
    memory.entries(scope)
  }

  private var entries: [MemoryEntry] {
    if botStatus.isExternal && !trimmedQuery.isEmpty {
      return externalSearch.items
    }
    let raw = rawEntries ?? []
    let needle = trimmedQuery
    guard !needle.isEmpty else { return raw }
    return raw.filter {
      "\($0.title)\n\($0.description)\n\($0.body)".localizedStandardContains(needle)
    }
  }

  private var isCompletelyEmpty: Bool {
    guard !botStatus.isDegraded, let raw = rawEntries else { return false }
    return raw.isEmpty && proposals.isEmpty && trimmedQuery.isEmpty && memory.layerError(scope) == nil
  }

  private var searchTaskKey: String {
    "\(trimmedQuery)\n\(botStatus.backendId):\(botStatus.state)\n\(online)\n\(bot.id)"
  }

  var body: some View {
    List {
      if botStatus.isExternal { externalSource }
      if botStatus.isDegraded {
        MemoryDegradedCard(host: host, layer: .bot, status: botStatus).botRow()
        proposalsSection
      } else if isCompletelyEmpty {
        BotDetailEmptyStage(
          icon: .idea,
          title: Text("Nothing remembered yet"),
          description: Text("What \(bot.name) learns here is shared by every chat with it.")
        ) {
          if canWrite {
            Button("Add memory", image: .plus) { addingMemory = true }
              .buttonStyle(.primary(.regular, pill: true))
              .disabled(!online)
          }
        }
        .botRow()
      } else {
        if !(rawEntries ?? []).isEmpty || !trimmedQuery.isEmpty {
          SearchField(prompt: Text("Search \(bot.name)’s memory"), text: $query).botRow(top: 6, bottom: 2)
        }
        proposalsSection
        remembered
      }
      BotListFooter(text: Text("Shared by every chat")) {
        NavigationLink {
          HostMemoryPage(host: host)
        } label: {
          Text("Project › \(bot.name) › Global")
        }
        .buttonStyle(.plain)
        .fixedSize()
      }
    }
    .botList()
    .navigationDestination(item: $editingEntryId) { entryId in
      MemoryEntryPage(host: host, scope: scope, id: entryId, startEditing: true)
    }
    .navigationDestination(item: $openedEntryId) { entryId in
      BotMemoryEntryView(host: host, bot: bot, entryId: entryId)
    }
    .sheet(isPresented: $addingMemory) {
      NavigationStack {
        MemoryEntryPage(host: host, scope: scope, id: nil)
      }
    }
    .alert(
      pendingDelete.map { String(localized: "Delete \u{201C}\($0.title)\u{201D}?") } ?? "",
      isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
      presenting: pendingDelete
    ) { entry in
      Button("Delete", role: .destructive) { remove(entry) }
      Button("Cancel", role: .cancel) {}
    } message: { _ in
      Text("It is removed from \(bot.name)\u{2019}s memory, and won\u{2019}t be used in future chats.")
    }
    .task {
      await memory.follow()
    }
    .task(id: "\(host.id)/\(bot.id)/\(online)") {
      guard online else { return }
      await memory.want(scope)
      await host.refreshBotMemoryProposals(bot.id)
    }
    .task(id: searchTaskKey) {
      await runExternalSearch()
    }
    .refreshable {
      await memory.readLayer(scope)
      await host.refreshBotMemoryProposals(bot.id)
    }
    .failureAlert($failure)
  }

  // MARK: Subsections

  /// The provider that keeps it, when that is not the computer itself.
  private var externalSource: some View {
    HStack(spacing: 8) {
      MemoryProviderSourcePill(
        host: host,
        backendId: botStatus.backendId,
        name: memory.backendDisplayName(botStatus.backendId),
        state: botStatus.state,
        fallbackToMemorySettings: true
      )
      Text("Kept there, not in Tutti’s sync").font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
      Spacer(minLength: 0)
    }
    .botRow()
  }

  @ViewBuilder private var remembered: some View {
    let external = botStatus.isExternal && !trimmedQuery.isEmpty
    let entries = entries
    let count =
      external
      ? (externalSearch.total ?? entries.count)
      : trimmedQuery.isEmpty ? (memory.totalCount(scope) ?? entries.count) : entries.count
    BotListHeader(title: Text("Remembered"), count: count) {
      if external && externalSearch.mode == "semantic" { KindTag(Text("Semantic"), icon: .sparkles) }
    }
    if external {
      externalSearchBody
    } else if rawEntries == nil {
      MemoryStatusRow(host: host, error: memory.layerError(scope)) {
        Task { await memory.readLayer(scope) }
      }
      .botRow()
    } else {
      if let error = memory.layerError(scope) {
        MemoryStatusRow(host: host, error: error) {
          Task { await memory.readLayer(scope) }
        }
        .botRow()
      }
      if entries.isEmpty {
        noMatch
      } else {
        ForEach(entries) { entryRow($0) }
        if trimmedQuery.isEmpty && memory.hasMore(scope) {
          loadMoreButton(loading: memory.isLoadingMore(scope)) {
            Task { await memory.loadMore(scope) }
          }
        }
      }
    }
  }

  @ViewBuilder private var proposalsSection: some View {
    if !proposals.isEmpty {
      BotListHeader(title: Text("Waiting for your OK"), count: proposals.count, warm: true)
      ForEach(proposals) { proposal in
        BotWaitCard {
          BotRowTile(raised: true) { source(sessionId: proposal.sessionId, agentId: nil, size: 18) }
        } content: {
          Text(verbatim: proposal.title)
            .font(Typography.scaled(15.5, .semibold, relativeTo: .body))
            .foregroundStyle(Palette.ink)
          Text(
            verbatim: proposal.description.isEmpty
              ? String(localized: "It came from someone else, so it waits for you.") : proposal.description
          )
          .foregroundStyle(Palette.ink2)
          .fixedSize(horizontal: false, vertical: true)
          HStack(spacing: 8) {
            Button("Remember") { answer(proposal, remember: true) }.buttonStyle(.primary(.small))
            Button("Don’t") { answer(proposal, remember: false) }.buttonStyle(.ghost(.small))
          }
          .disabled(!online || busyProposalId == proposal.id)
          .padding(.top, 5)
        }
        .font(Typography.scaled(13.5, relativeTo: .footnote))
      }
    }
  }

  @ViewBuilder private var externalSearchBody: some View {
    if externalSearch.loading && externalSearch.items.isEmpty {
      FormLoadingRow().botRow()
    } else if let error = externalSearch.error {
      MemoryStatusRow(host: host, error: error) {
        Task { await runExternalSearch(immediate: true) }
      }
      .botRow()
    } else if externalSearch.items.isEmpty {
      noMatch
    } else {
      ForEach(externalSearch.items) { entryRow($0) }
      if externalSearch.hasMore {
        loadMoreButton(loading: externalSearch.loadingMore) {
          Task { await loadMoreExternalSearch() }
        }
      }
    }
  }

  private var noMatch: some View {
    Text(trimmedQuery.isEmpty ? "Nothing remembered yet" : "Nothing matches")
      .font(Typography.scaled(14.5, relativeTo: .subheadline))
      .foregroundStyle(Palette.ink3)
      .frame(maxWidth: .infinity)
      .botRow(top: 28, bottom: 28)
  }

  /// Where an entry came from: the user, a chat, a channel's chat or an agent.
  @ViewBuilder private func source(sessionId: String?, agentId: String?, size: CGFloat) -> some View {
    if let sessionId, let chat = bot.chat(forSessionId: sessionId) {
      if let channel = chat.channel {
        BotChannelMark(key: channel.channelKey, size: size)
      } else {
        Image(icon: .chat).font(Typography.icon(17))
      }
    } else if let agentId {
      AgentMark(agentId, size: size - 1)
    } else {
      Image(icon: sessionId == nil ? .user : .chat).font(Typography.icon(17))
    }
  }

  private func sourceName(_ entry: MemoryEntry) -> String {
    if let id = entry.source.sessionId, let chat = bot.chat(forSessionId: id) {
      return BotDisplay.chatTitle(chat, bot: bot, on: host)
    }
    return entry.source.agentId == nil && entry.source.sessionId == nil
      ? String(localized: "You wrote it") : MemoryText.writer(entry, on: host)
  }

  private func entryRow(_ entry: MemoryEntry) -> some View {
    let canEdit = memory.canUpdate(.bot, entry: entry)
    let canDelete = memory.canDelete(.bot, entry: entry)
    let externalURL = entry.validExternalURL

    return Button {
      openedEntryId = entry.id
    } label: {
      BotListRow(title: entry.title) {
        BotRowTile { source(sessionId: entry.source.sessionId, agentId: entry.source.agentId, size: 18) }
      } lines: {
        if !entry.description.isEmpty {
          Text(verbatim: entry.description).foregroundStyle(Palette.ink2).lineLimit(2)
        }
        HStack(spacing: 5) {
          if entry.isReadOnly { Image(icon: .lock).font(Typography.icon(11)).accessibilityLabel("Read-only") }
          Text(verbatim: "\(sourceName(entry)) · \(Self.day(entry.updatedAt))").lineLimit(1)
        }
        .font(Typography.scaled(12.5, relativeTo: .caption))
      }
    }
    .buttonStyle(.plain)
    .botRow()
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      if canDelete {
        Button("Delete", image: .trash) { pendingDelete = entry }.tint(Palette.danger).disabled(!online)
      }
      if canEdit {
        Button("Edit", image: .edit) { editingEntryId = entry.id }.tint(Palette.primaryInk).disabled(!online)
      }
    }
    .contextMenu {
      if canEdit { Button("Edit", image: .edit) { editingEntryId = entry.id }.disabled(!online) }
      Button("Copy Markdown", image: .copy) { copyMarkdown(entry) }
      if let externalURL {
        Link(destination: externalURL) { Label("Open externally", image: .external) }
      }
      if canDelete {
        Divider()
        Button("Delete\u{2026}", image: .trash, role: .destructive) { pendingDelete = entry }
          .destructiveMenuIcon()
          .disabled(!online)
      }
    }
  }

  /// "Dec 6".
  static func day(_ ms: Double) -> String {
    Date(timeIntervalSince1970: ms / 1000).formatted(.dateTime.month(.abbreviated).day())
  }

  private func loadMoreButton(loading: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 8) {
        if loading { DotMatrix(phase: .chase, size: 13, tint: Palette.ink3) }
        Text("Load more")
      }
      .frame(maxWidth: .infinity)
    }
    .buttonStyle(.ghost(.regular))
    .disabled(!online || loading)
    .botRow()
  }

  // MARK: External Search & Actions

  private func runExternalSearch(immediate: Bool = false) async {
    let q = trimmedQuery
    guard !q.isEmpty, online, botStatus.isExternal, botStatus.isReady else {
      externalSearch = MemorySearchPage()
      return
    }
    externalSearch.loading = true
    externalSearch.error = nil
    if !immediate {
      try? await Task.sleep(for: .milliseconds(300))
      guard !Task.isCancelled else { return }
    }
    do {
      let page = try await memory.query(scope, query: q, offset: 0, limit: HostMemory.pageSize)
      guard !Task.isCancelled else { return }
      externalSearch = MemorySearchPage(
        items: page.items, hasMore: page.hasMore, total: page.total, mode: page.mode, loading: false)
    } catch {
      guard !Task.isCancelled else { return }
      externalSearch = MemorySearchPage(loading: false, error: MemoryText.failure(error))
    }
  }

  private func loadMoreExternalSearch() async {
    let q = trimmedQuery
    guard !q.isEmpty, online, externalSearch.hasMore, !externalSearch.loadingMore else { return }
    externalSearch.loadingMore = true
    do {
      let page = try await memory.query(
        scope, query: q, offset: externalSearch.items.count, limit: HostMemory.pageSize)
      let seen = Set(externalSearch.items.map(\.id))
      externalSearch.items.append(contentsOf: page.items.filter { !seen.contains($0.id) })
      externalSearch.hasMore = page.hasMore
      externalSearch.total = page.total ?? externalSearch.total
      externalSearch.mode = page.mode ?? externalSearch.mode
      externalSearch.loadingMore = false
    } catch {
      externalSearch.loadingMore = false
      failure = MemoryText.failure(error)
    }
  }

  private func answer(_ proposal: BotMemoryProposal, remember: Bool) {
    busyProposalId = proposal.id
    Task {
      defer { busyProposalId = nil }
      do {
        try await host.answerBotMemoryProposal(botId: bot.id, proposal: proposal, remember: remember)
        if remember { await memory.readLayer(scope) }
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  private func copyMarkdown(_ entry: MemoryEntry) {
    UIPasteboard.general.string = MemoryText.markdown(for: entry)
    UINotificationFeedbackGenerator().notificationOccurred(.success)
    app?.toast = Toast(
      message: String(localized: "Copied memory"),
      action: String(localized: "OK"),
      seconds: 2.5
    ) {}
  }

  private func remove(_ entry: MemoryEntry) {
    Task {
      do {
        try await memory.remove(scope, id: entry.id)
        externalSearch.items.removeAll { $0.id == entry.id }
      } catch {
        failure = MemoryText.failure(error)
      }
    }
  }
}

// MARK: - Bot Memory Entry Page

struct BotMemoryEntryView: View {
  let host: HostModel
  let bot: BotView
  let entryId: String

  @Environment(AppModel.self) private var app: AppModel?
  @Environment(\.dismiss) private var dismiss

  @State private var editing = false
  @State private var moving = false
  @State private var confirmDelete = false
  @State private var fetchingEntry = false
  @State private var fetchError: String?
  @State private var failure: String?

  private var memory: HostMemory { HostMemory.of(host) }
  private var scope: MemoryScope { .bot(bot.id) }
  private var online: Bool { host.state.isConnected }
  private var botStatus: MemoryLayerBackendStatus { memory.layerStatus(.bot) }

  private var entry: MemoryEntry? {
    memory.entry(scope, id: entryId)
  }

  private func isReadOnly(_ entry: MemoryEntry) -> Bool {
    let caps = botStatus.resolvedCapabilities
    return entry.isReadOnly || (!caps.update && !caps.delete)
  }

  var body: some View {
    Group {
      if let entry {
        let canEdit = memory.canUpdate(.bot, entry: entry)
        let canDelete = memory.canDelete(.bot, entry: entry)
        let canMove = memory.canMoveToGlobal(from: .bot, entry: entry)
        let externalURL = entry.validExternalURL

        Form {
          Section {
            VStack(alignment: .leading, spacing: 8) {
              HStack(spacing: 6) {
                KindTag(Text(verbatim: bot.name), icon: .bot)
                if botStatus.isExternal {
                  MemoryProviderSourcePill(
                    host: host,
                    backendId: botStatus.backendId,
                    name: memory.backendDisplayName(botStatus.backendId),
                    state: botStatus.state,
                    fallbackToMemorySettings: true
                  )
                }
                if isReadOnly(entry) {
                  KindTag(Text("Read-only"), icon: .lock)
                }
              }
              Text(verbatim: entry.title)
                .font(Typography.scaled(20, .semibold, relativeTo: .title3))
                .foregroundStyle(Palette.ink)
                .textSelection(.enabled)
              if !entry.description.isEmpty {
                Text(verbatim: entry.description)
                  .font(Typography.scaled(14.5, relativeTo: .callout))
                  .foregroundStyle(Palette.ink2)
                  .textSelection(.enabled)
              }
              byline(entry)
                .padding(.top, 2)
            }
            .padding(.vertical, 4)

            if !entry.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
              MarkdownText(markdown: entry.body)
                .padding(.vertical, 6)
            }
          }

          Section {
            Button {
              copyMarkdown(entry)
            } label: {
              Label("Copy Markdown", image: .copy)
                .foregroundStyle(Palette.ink)
            }

            if let externalURL {
              Link(destination: externalURL) {
                Label("Open externally", image: .external)
                  .foregroundStyle(Palette.primaryInk)
              }
            }

            if canMove {
              Button {
                moveToGlobal(entry)
              } label: {
                HStack {
                  Label("Move to global", image: .globe)
                    .foregroundStyle(Palette.ink)
                  Spacer()
                  if moving {
                    DotMatrix(phase: .chase, size: 13, tint: Palette.primaryInk)
                  }
                }
              }
              .disabled(!online || moving)
            }

            if canDelete {
              Button(role: .destructive) {
                confirmDelete = true
              } label: {
                Label("Delete\u{2026}", image: .trash)
              }
              .disabled(!online || moving)
            }
          }
        }
        .deskForm()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          if canEdit {
            ToolbarItem(placement: .topBarTrailing) {
              Button("Edit") {
                editing = true
              }
              .disabled(!online)
            }
          }
        }
        .navigationDestination(isPresented: $editing) {
          MemoryEntryPage(host: host, scope: scope, id: entry.id, startEditing: true)
        }
        .alert("Delete \u{201C}\(entry.title)\u{201D}?", isPresented: $confirmDelete) {
          Button("Delete", role: .destructive) { remove(entry) }
          Button("Cancel", role: .cancel) {}
        } message: {
          Text("It is removed from \(bot.name)\u{2019}s memory, and won\u{2019}t be used in future chats.")
        }
      } else if botStatus.isDegraded {
        Form {
          Section {
            MemoryDegradedCard(host: host, layer: .bot, status: botStatus)
          }
        }
        .deskForm()
      } else if fetchingEntry {
        DotMatrix(phase: .chase, size: 16, tint: Palette.ink3)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(Palette.desk.ignoresSafeArea())
      } else if let error = fetchError {
        ContentUnavailableView {
          Label("Something went wrong", image: .alert)
        } description: {
          Text("Memory could not be read: \(error)")
        } actions: {
          Button("Try again") { Task { await loadEntry() } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.desk.ignoresSafeArea())
      } else {
        ContentUnavailableView("This memory entry is no longer here.", image: .idea)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(Palette.desk.ignoresSafeArea())
      }
    }
    .task {
      await memory.follow()
    }
    .task(id: "\(host.id)/\(bot.id)/\(entryId)/\(online)") {
      await loadEntry()
    }
    .failureAlert($failure)
  }

  private func loadEntry() async {
    guard online else { return }
    await memory.want(scope)
    guard !botStatus.isDegraded else { return }
    let needFetch = entry == nil || botStatus.isExternal
    guard needFetch else { return }
    if entry == nil { fetchingEntry = true }
    defer { fetchingEntry = false }
    do {
      _ = try await memory.fetchEntry(scope, id: entryId)
      fetchError = nil
    } catch {
      if entry == nil { fetchError = MemoryText.failure(error) }
    }
  }

  private func byline(_ entry: MemoryEntry) -> some View {
    let when = Date(timeIntervalSince1970: host.clock.local(entry.updatedAt) / 1000).formatted(
      .relative(presentation: .named))
    return HStack(spacing: 5) {
      if let agentId = entry.source.agentId {
        AgentMark(agentId, size: 12)
      } else {
        Image(icon: .user).font(Typography.icon(13))
      }
      Text(verbatim: MemoryText.writer(entry, on: host))
        .fontWeight(.medium)
        .foregroundStyle(Palette.ink2)
      Text(verbatim: "·")
      entry.changedSinceWritten ? Text("Changed \(when)") : Text("Written \(when)")
    }
    .font(Typography.scaled(12, relativeTo: .caption))
    .foregroundStyle(Palette.ink3)
  }

  private func copyMarkdown(_ entry: MemoryEntry) {
    UIPasteboard.general.string = MemoryText.markdown(for: entry)
    UINotificationFeedbackGenerator().notificationOccurred(.success)
    app?.toast = Toast(
      message: String(localized: "Copied memory"),
      action: String(localized: "OK"),
      seconds: 2.5
    ) {}
  }

  private func moveToGlobal(_ entry: MemoryEntry) {
    moving = true
    Task {
      defer { moving = false }
      do {
        let draft = MemoryDraft(title: entry.title, description: entry.description, body: entry.body)
        _ = try await memory.save(.global, id: nil, draft: draft)
        try await memory.remove(scope, id: entry.id)
        app?.toast = Toast(
          message: String(localized: "Moved to Global memory"),
          action: String(localized: "OK"),
          seconds: 2.5
        ) {}
        dismiss()
      } catch {
        failure = MemoryText.failure(error)
      }
    }
  }

  private func remove(_ entry: MemoryEntry) {
    Task {
      do {
        try await memory.remove(scope, id: entry.id)
        dismiss()
      } catch {
        failure = MemoryText.failure(error)
      }
    }
  }
}
