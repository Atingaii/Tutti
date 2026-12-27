import KettuKit
import SwiftUI

/// Search, pushed with the keyboard up: the field and Cancel, what was opened and searched lately
/// until something is typed, then Bots, sessions, projects, library items and settings together,
/// each group under its title and the words marked. What was said is searched on each computer
/// from 2 characters, and a hit opens its thread at the message; a computer that is offline, whose
/// search failed or that is still indexing is named at the end.
struct SearchView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.splitCanDockColumns) private var splitCanDockColumns
  @State private var query = ""
  @State private var scope = SearchScope.all
  @FocusState private var focused: Bool
  @State private var sources = SearchSources()
  @State private var results = SearchResults()
  /// The computers are still being asked what was said.
  @State private var asking = false
  /// The computers that answered that they have no conversation search.
  @State private var noSearch: Set<String> = []
  /// The computers whose search of `failedText` failed.
  @State private var failed: Set<String> = []
  @State private var failedText = ""
  /// Retries, each asking the computers again.
  @State private var attempt = 0
  @State private var recents = RecentSearches.load()
  @State private var opened = RecentOpens.load()

  private var words: [String] { query.split(whereSeparator: \.isWhitespace).map(String.init) }
  private var trimmed: String { query.trimmingCharacters(in: .whitespaces) }

  /// How many of a group All shows before its chip has the rest.
  private static let shownInAll = 5

  var body: some View {
    VStack(spacing: 0) {
      bar
      if !trimmed.isEmpty { chips }
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          if trimmed.isEmpty { start } else { found }
        }
        .padding(.bottom, 30)
      }
      .scrollDismissesKeyboard(.interactively)
    }
    .listGround()
    .toolbar(.hidden, for: .navigationBar)
    .task {
      try? await Task.sleep(for: .milliseconds(300))
      guard !Task.isCancelled else { return }
      focused = true
    }
    .onDisappear { focused = false }
    .onChange(of: trimmed) {
      if trimmed.isEmpty { scope = .all }
      refresh()
    }
    .task { await loadLists() }
    .task(id: [trimmed, String(attempt)]) { await searchConversations(trimmed) }
  }

  private func refresh() { results = SearchResults(words, app: app, sources: sources) }

  // MARK: The bar and the chips

  private var bar: some View {
    HStack(spacing: 8) {
      SearchField(prompt: Text("Search"), text: $query)
        .focused($focused)
        .submitLabel(.search)
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .onSubmit(remember)
      Button {
        focused = false
        app.goBack()
      } label: {
        Text("Cancel").font(Typography.scaled(16, .medium, relativeTo: .callout)).foregroundStyle(Palette.ink)
          .padding(.horizontal, 15).frame(height: 42)
          .contentShape(Capsule())
      }
      .buttonStyle(.plain)
      .kettuGlass(in: Capsule(), interactive: true)
    }
    .padding(.horizontal, 16)
    .frame(minHeight: 52)
    .kettuClearsWindowControls()
  }

  private var chips: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(SearchScope.chips.filter { $0 == .all || $0 == scope || results.count($0) > 0 }, id: \.self) { item in
          FilterChip(title: chipTitle(item), on: scope == item) {
            withAnimation(.snappy(duration: 0.2)) { scope = item }
          }
        }
      }
      .padding(.horizontal, 16)
      .padding(.top, 8)
      .padding(.bottom, 2)
    }
  }

  private func chipTitle(_ item: SearchScope) -> Text {
    guard item != .all else { return Text(item.title) }
    return Text("\(Text(item.title)) \(Text(results.count(item), format: .number))")
  }

  // MARK: Before typing

  @ViewBuilder private var start: some View {
    let items = recentItems
    if !items.isEmpty {
      SectionTitle("Recent").padding(.top, Self.firstLabel)
      ForEach(items) { item in recentRow(item) }
    }
    if !recents.isEmpty {
      SectionTitle(text: Text("Recent searches"), count: nil) {
        Button("Clear") {
          withAnimation(.snappy(duration: 0.2)) { recents = RecentSearches.clear() }
        }
        .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
        .foregroundStyle(Palette.primaryInk)
        .buttonStyle(.plain)
      }
      .padding(.top, items.isEmpty ? Self.firstLabel : 0)
      ForEach(recents, id: \.self) { text in
        Button {
          query = text
          remember()
        } label: {
          HStack(spacing: 12) {
            Image(icon: .clock).font(Typography.icon(18)).foregroundStyle(Palette.ink3).frame(width: 30)
            Text(verbatim: text).font(Typography.body).foregroundStyle(Palette.ink).lineLimit(1)
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 20)
          .frame(minHeight: 44)
          .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .contextMenu {
          Button(role: .destructive) {
            recents = RecentSearches.remove(text)
          } label: {
            Label("Remove", image: .trash)
          }
          .destructiveMenuIcon()
        }
      }
    }
  }

  @ViewBuilder private func recentRow(_ item: RecentItem) -> some View {
    switch item {
    case .session(let host, let summary): SessionHitRow(hit: .init(host: host, summary: summary), words: []) {}
    case .artifact(let host, let artifact): LibraryHitRow(hit: .artifact(host, artifact), words: []) {}
    case .routine(let host, let routine): LibraryHitRow(hit: .routine(host, routine), words: []) {}
    }
  }

  /// What was opened from Search lately, still there; the latest sessions before anything was.
  private var recentItems: [RecentItem] {
    var items: [RecentItem] = []
    for kept in opened {
      guard let host = app.host(kept.hostId) else { continue }
      switch kept.kind {
      case .session:
        if let summary = host.summaries[kept.id] { items.append(.session(host, summary)) }
      case .artifact:
        if let row = sources.artifacts.first(where: { $0.host.id == host.id && $0.artifact.id == kept.id }) {
          items.append(.artifact(host, row.artifact))
        }
      case .routine:
        if let row = sources.routines.first(where: { $0.host.id == host.id && $0.routine.id == kept.id }) {
          items.append(.routine(host, row.routine))
        }
      }
    }
    if items.isEmpty {
      items = app.hosts.flatMap { host in host.userSessions.map { (host, $0) } }
        .sorted { $0.1.updatedAt > $1.1.updatedAt }.prefix(4).map { .session($0, $1) }
    }
    return Array(items.prefix(6))
  }

  // MARK: What was found

  @ViewBuilder private var found: some View {
    if results.count(scope) == 0 {
      if asking {
        ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
      } else {
        ContentUnavailableView {
          Label {
            Text("No results for \u{201C}\(trimmed)\u{201D}")
          } icon: {
            Image(icon: .search)
          }
        }
        .padding(.top, 40)
      }
    }
    var first = true
    group(.bots, results.bots, first: &first) { hit in
      BotHitRow(hit: hit, words: words, opened: remember)
    }
    group(.sessions, results.sessions, first: &first) { hit in
      SessionHitRow(hit: hit, words: words) { keep(.session, hit.host, hit.summary.id) }
    }
    group(.projects, results.projects, first: &first) { hit in
      Button {
        remember()
        app.open(.project(hostId: hit.host.id, path: hit.project.path))
      } label: {
        Row(title: Text(marked(hit.project.name, words)), note: Text(verbatim: hit.host.displayName)) {
          Bubble { Image(icon: .folder).font(Typography.icon(16)).foregroundStyle(Palette.ink2) }
        }
      }
      .buttonStyle(RowPressStyle())
    }
    group(.library, results.library, first: &first) { hit in
      LibraryHitRow(hit: hit, words: words) {
        switch hit {
        case .artifact(let host, let artifact): keep(.artifact, host, artifact.id)
        case .routine(let host, let routine): keep(.routine, host, routine.id)
        }
      }
    }
    group(.settings, results.settings, first: &first) { entry in
      SettingsHitRow(entry: entry, words: words, opened: remember)
    }
    ForEach(app.hosts) { host in
      if !host.state.isConnected {
        hostNote(host) { Text("\(host.displayName) is offline and was not searched.") }
      } else if failedText == trimmed, failed.contains(host.id) {
        hostNote(host) {
          Text("Could not search conversations on \(host.displayName).")
          Spacer(minLength: 8)
          if asking {
            ProgressView().controlSize(.small)
          } else {
            Button("Retry") { attempt += 1 }
              .fontWeight(.medium)
              .foregroundStyle(Palette.primaryInk)
              .buttonStyle(.plain)
          }
        }
      } else if trimmed.count >= 2, let indexing = sources.found[host.id]?.indexing, indexing.total > 0 {
        let percent = min(99, indexing.done * 100 / indexing.total)
        hostNote(host) {
          Text("Indexing conversations on \(host.displayName) (\(percent)%). What is built can be searched.")
        }
      }
    }
  }

  /// A line at the end about a computer whose conversations are not all in what was found.
  private func hostNote(_ host: HostModel, @ViewBuilder content: () -> some View) -> some View {
    HStack(spacing: 7) {
      HostIcon(host.info, size: 12, relativeTo: .footnote)
      content()
    }
    .font(Typography.facts)
    .foregroundStyle(Palette.ink3)
    .padding(.horizontal, 20)
    .padding(.top, 18)
  }

  /// A group under its title: the first few in All, with the rest behind its chip.
  @ViewBuilder private func group<Hit: Identifiable>(
    _ item: SearchScope, _ hits: [Hit], first: inout Bool, @ViewBuilder row: @escaping (Hit) -> some View
  ) -> some View {
    if !hits.isEmpty, scope == .all || scope == item {
      let shown = scope == .all ? Array(hits.prefix(Self.shownInAll)) : hits
      SectionTitle(text: Text(item.title), count: nil) {
        if shown.count < hits.count {
          Button {
            withAnimation(.snappy(duration: 0.2)) { scope = item }
          } label: {
            Text("All \(hits.count)").font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
              .foregroundStyle(Palette.primaryInk)
              .padding(.leading, 16)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.top, lead(&first))
      ForEach(shown) { row($0) }
    }
  }

  /// The first title sits closer to the chips than the others to the group above them.
  private func lead(_ first: inout Bool) -> CGFloat {
    defer { first = false }
    return first ? Self.firstLabel : 0
  }

  private static let firstLabel: CGFloat = -8.5

  /// Keeps what was searched and what was opened from it.
  private func keep(_ kind: RecentOpens.Kind, _ host: HostModel, _ id: String) {
    remember()
    opened = RecentOpens.add(.init(kind: kind, hostId: host.id, id: id))
  }

  private func remember() {
    guard !trimmed.isEmpty else { return }
    recents = RecentSearches.add(trimmed)
  }

  // MARK: Reading

  /// Each computer's artifacts and routines, once: an offline one's artifacts as this device kept them.
  private func loadLists() async {
    var arts: [(host: HostModel, artifact: ArtifactSummary)] = []
    var runs: [(host: HostModel, routine: Routine)] = []
    for host in app.hosts {
      if host.state.isConnected, let list = try? await host.client.artifacts() {
        arts += list.filter { $0.deletedAt == nil }.map { (host, $0) }
      } else if let copy = ArtifactListCopy.load(hostId: host.id) {
        arts += copy.artifacts.filter { $0.deletedAt == nil }.map { (host, $0) }
      }
      if host.state.isConnected, let list = try? await host.client.routines() {
        runs += list.routines.map { (host, $0) }
      }
    }
    sources.artifacts = arts.sorted { $0.artifact.updatedAt > $1.artifact.updatedAt }
    sources.routines = runs
    refresh()
  }

  /// Asks each connected computer after a pause in typing; one without a search of its own has
  /// the conversations this device saved of it looked through instead.
  private func searchConversations(_ text: String) async {
    guard text.count >= 2 else {
      sources.found = [:]
      sources.saved = []
      failed = []
      asking = false
      return
    }
    asking = true
    try? await Task.sleep(for: .milliseconds(250))
    guard !Task.isCancelled else { return }
    var next: [String: ConversationSearch] = [:]
    var older: [HostModel] = []
    var missed: Set<String> = []
    for host in app.hosts where host.state.isConnected && !noSearch.contains(host.id) {
      do {
        next[host.id] = try await host.client.searchConversations(text)
      } catch let error as HostRequestError where error.unknownMethod {
        noSearch.insert(host.id)
        older.append(host)
      } catch {
        missed.insert(host.id)
      }
    }
    older += app.hosts.filter { host in noSearch.contains(host.id) && !older.contains { $0.id == host.id } }
    guard !Task.isCancelled else { return }
    let saved = await savedMatches(text, on: older)
    guard !Task.isCancelled else { return }
    sources.found = next
    sources.saved = saved
    failed = missed
    failedText = text
    asking = false
    refresh()
  }

  private func savedMatches(_ text: String, on hosts: [HostModel]) async -> [ConversationMatch] {
    let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
    guard !words.isEmpty else { return [] }
    // Only the list of what to read is made here; reading and matching happen off the main thread.
    let candidates: [(hostId: String, cache: DeviceCache, sessionId: String)] = hosts.flatMap { host in
      guard let cache = host.deviceCache else { return [(String, DeviceCache, String)]() }
      return host.userSessions
        .sorted(by: { $0.updatedAt > $1.updatedAt })
        .prefix(300)
        .map { (host.id, cache, $0.id) }
    }
    guard !candidates.isEmpty else { return [] }
    return await Task.detached(priority: .userInitiated) {
      var out: [ConversationMatch] = []
      for item in candidates {
        guard !Task.isCancelled else { return out }
        guard let thread = item.cache.thread(item.sessionId, on: item.hostId),
          let hit = ConversationMatch.hit(in: thread.entries, words: words)
        else { continue }
        out.append(
          ConversationMatch(
            hostId: item.hostId, sessionId: item.sessionId, snippet: hit.snippet, fromUser: hit.fromUser, at: hit.at))
        if out.count >= 30 { return out }
      }
      return out
    }.value
  }
}

/// The text with each word found marked in yellow.
func marked(_ text: String, _ words: [String]) -> AttributedString {
  var result = AttributedString(text)
  for word in words where !word.isEmpty {
    var searchRange = result.startIndex..<result.endIndex
    while let found = result[searchRange].range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) {
      result[found].backgroundColor = Palette.searchMark
      result[found].foregroundColor = Palette.ink
      searchRange = found.upperBound..<result.endIndex
    }
  }
  return result
}

/// The line of a thread that holds the words, in quotes, the words marked.
private struct SaidLine: View {
  let snippet: String
  let words: [String]

  var body: some View {
    Text(AttributedString("\u{201C}") + marked(snippet, words) + AttributedString("\u{201D}"))
      .font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(1)
  }
}

/// Where a session or a routine is: gray words, then its computer with its system's mark.
private struct PlaceLine: View {
  let words: String?
  var host: HostModel?

  var body: some View {
    HStack(spacing: 10) {
      if let words { Text(verbatim: words) }
      if let host {
        HStack(spacing: 4) {
          HostIcon(host.info, size: 12, relativeTo: .footnote)
          Text(verbatim: host.displayName)
        }
      }
    }
    .font(Typography.facts)
    .foregroundStyle(Palette.ink3)
    .lineLimit(1)
  }
}

/// A Bot found by its name, or by what one of its chats says, which it opens at.
private struct BotHitRow: View {
  let hit: BotSearchHit
  let words: [String]
  let opened: () -> Void
  @Environment(AppModel.self) private var app

  var body: some View {
    Button {
      opened()
      guard let chatId = hit.chatId else {
        app.open(.bot(BotRef(hostId: hit.host.id, botId: hit.bot.id)))
        return
      }
      if let target = hit.said?.target, let sessionId { hit.host.session(sessionId).revealOnOpen = target }
      app.open(.botChat(BotChatRoute(hostId: hit.host.id, botId: hit.bot.id, chatId: chatId)))
    } label: {
      Row(title: Text(marked(hit.bot.name, words)), time: Text(verbatim: RelativeTime.clock(hit.at))) {
        BotAvatarView(
          avatar: hit.bot.avatar, size: 30, status: nil, host: hit.host, botId: hit.bot.id,
          fallbackName: hit.bot.name)
      } extra: {
        if let said = hit.said {
          SaidLine(snippet: said.snippet, words: words)
        } else {
          PlaceLine(words: nil, host: hit.host)
        }
      }
    }
    .buttonStyle(RowPressStyle())
    .accessibilityElement(children: .combine)
  }

  private var sessionId: String? {
    hit.bot.chats?.first { $0.id == hit.chatId }?.sessionId ?? hit.bot.mainSessionId
  }
}

/// A session found by its title, or by what it says, which it opens at.
private struct SessionHitRow: View {
  let hit: SessionSearchHit
  let words: [String]
  let opened: () -> Void
  @Environment(AppModel.self) private var app
  @Environment(\.splitCanDockColumns) private var splitCanDockColumns

  var body: some View {
    let summary = hit.summary
    Button {
      opened()
      if let target = hit.said?.target { hit.host.session(summary.id).revealOnOpen = target }
      app.open(SessionRef(hostId: hit.host.id, sessionId: summary.id), regular: splitCanDockColumns)
    } label: {
      Row(title: Text(marked(summary.shownTitle, words)), time: Text(verbatim: RelativeTime.clock(summary.updatedAt))) {
        Bubble { summary.mark }
      } extra: {
        if let said = hit.said {
          SaidLine(snippet: said.snippet, words: words)
        } else {
          PlaceLine(
            words: summary.scratch ? String(localized: "No project") : hit.host.projectName(summary.projectPath),
            host: app.hosts.count > 1 ? hit.host : nil)
        }
      }
    }
    .buttonStyle(RowPressStyle())
    .accessibilityElement(children: .combine)
  }
}

/// An artifact or a routine found: what it is, and whose.
private struct LibraryHitRow: View {
  let hit: LibrarySearchHit
  let words: [String]
  let opened: () -> Void
  @Environment(AppModel.self) private var app

  var body: some View {
    Button {
      opened()
      switch hit {
      case .artifact(let host, let artifact):
        ArtifactOpens.opened(host.id, artifact.id)
        app.open(.artifact(hostId: host.id, id: artifact.id, sheet: nil))
      case .routine(let host, let routine):
        app.open(.routine(hostId: host.id, routineId: routine.id))
      }
    } label: {
      switch hit {
      case .artifact(let host, let artifact):
        Row(
          title: Text(marked(artifact.title, words)),
          note: Text(
            verbatim: artifact.scratch
              ? artifact.kind.shortName
              : "\(artifact.kind.shortName) \u{00B7} \(host.projectName(artifact.project))"),
          time: Text(verbatim: RelativeTime.clock(artifact.updatedAt))
        ) {
          Bubble { Image(icon: artifact.kind.symbol).font(Typography.icon(16)).foregroundStyle(Palette.ink2) }
        }
      case .routine(let host, let routine):
        Row(
          title: Text(marked(routine.name, words)),
          note: Text("Routine \u{00B7} \(host.displayName)"),
          time: routine.nextRunAt.map { Text(verbatim: RoutineFormat.rowWhen($0)) }
        ) {
          Bubble { Image(icon: .routines).font(Typography.icon(16)).foregroundStyle(Palette.ink2) }
        }
      }
    }
    .buttonStyle(RowPressStyle())
    .accessibilityElement(children: .combine)
  }
}

/// A settings page found: its name, and the computer or device it belongs to.
private struct SettingsHitRow: View {
  let entry: SettingsEntry
  let words: [String]
  let opened: () -> Void
  @Environment(AppModel.self) private var app

  var body: some View {
    Button {
      opened()
      app.open(entry.route)
    } label: {
      Row(title: Text(marked(entry.title, words))) {
        Bubble { Image(icon: entry.icon).font(Typography.icon(16)).foregroundStyle(Palette.ink2) }
      } extra: {
        if let host = entry.host {
          PlaceLine(words: nil, host: host)
        } else {
          // What it is about says why it was found, when its name does not.
          let named = words.allSatisfy { entry.title.localizedStandardContains($0) }
          Group {
            if named { Text("This \(UIDevice.current.model)") } else { Text(marked(entry.detail, words)) }
          }
          .font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(1)
        }
      }
    }
    .buttonStyle(RowPressStyle())
    .accessibilityElement(children: .combine)
  }
}
