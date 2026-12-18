import KettuKit
import SwiftUI

/// What Search looks through, as the desktop's search palette scopes it.
enum SearchScope: CaseIterable, Hashable {
  case all, sessions, conversations, artifacts, routines, projects, settings

  var title: LocalizedStringKey {
    switch self {
    case .all: "All"
    case .sessions: "Sessions"
    case .conversations: "Conversations"
    case .artifacts: "Artifacts"
    case .routines: "Routines"
    case .projects: "Projects"
    case .settings: "Settings"
    }
  }
}

/// Search, pushed from Home with the keyboard up: the field and Cancel, the scopes under them;
/// before typing what was opened lately and three actions, then sessions by title, what was said
/// in conversations, artifacts, routines, projects and settings. Conversations are searched on
/// each computer from 2 characters, a hit opening its session at the message; a computer that is
/// offline is named at the end as not searched.
struct SearchView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @Environment(\.horizontalSizeClass) private var sizeClass
  @State private var query = ""
  @State private var scope = SearchScope.all
  @FocusState private var focused: Bool
  /// What each computer's own search found, by computer.
  @State private var found: [String: ConversationSearch] = [:]
  /// The conversations this device saved of computers that have no search of their own.
  @State private var saved: [ConversationMatch] = []
  /// The computers that answered that they have no conversation search.
  @State private var noSearch: Set<String> = []
  @State private var artifacts: [(host: HostModel, artifact: ArtifactSummary)] = []
  @State private var routines: [(host: HostModel, routine: Routine)] = []
  @State private var recents = RecentSearches.load()
  @State private var opened = RecentOpens.load()

  private var words: [String] { query.split(whereSeparator: \.isWhitespace).map(String.init) }
  private var trimmed: String { query.trimmingCharacters(in: .whitespaces) }

  private func matches(_ text: String) -> Bool { words.allSatisfy { text.localizedStandardContains($0) } }

  // MARK: What matches

  private var sessions: [(host: HostModel, summary: SessionSummary)] {
    app.hosts.flatMap { host in host.userSessions.map { (host, $0) } }
      .filter { trimmed.isEmpty || matches($0.summary.title ?? "") }
      .sorted { $0.summary.updatedAt > $1.summary.updatedAt }
  }

  /// Every hit, newest session first, as one list.
  private var conversations: [ConvHit] {
    guard trimmed.count >= 2 else { return [] }
    var hits: [ConvHit] = []
    for host in app.hosts {
      for hit in found[host.id]?.hits ?? [] {
        guard let summary = host.summaries[hit.sessionId], summary.origin == .user else { continue }
        hits.append(
          ConvHit(
            host: host, summary: summary, snippet: hit.snippet, fromUser: hit.role == .user,
            matches: hit.matches, target: (hit.entryId, hit.pos)))
      }
    }
    for match in saved {
      guard let host = app.host(match.hostId), let summary = host.summaries[match.sessionId] else { continue }
      hits.append(
        ConvHit(
          host: host, summary: summary, snippet: match.snippet, fromUser: match.fromUser,
          matches: nil, target: nil))
    }
    return hits.sorted { $0.summary.updatedAt > $1.summary.updatedAt }
  }

  private var artifactHits: [(host: HostModel, artifact: ArtifactSummary)] {
    artifacts.filter { trimmed.isEmpty || matches($0.artifact.title) }
  }

  private var routineHits: [(host: HostModel, routine: Routine)] {
    routines.filter { trimmed.isEmpty || matches($0.routine.name) }
  }

  private var projects: [(host: HostModel, project: Project)] {
    app.hosts.flatMap { host in host.projects.map { (host, $0) } }
      .filter { trimmed.isEmpty || matches($0.project.name) }
  }

  private var settings: [SettingsEntry] {
    let all = SettingsEntry.index(app)
    return trimmed.isEmpty ? all : all.filter { matches($0.title) || matches($0.detail) }
  }

  /// The computers that may hold more than was searched: offline ones.
  private var offline: [HostModel] { app.hosts.filter { !$0.state.isConnected } }

  var body: some View {
    VStack(spacing: 0) {
      bar
      scopes
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          if trimmed.isEmpty {
            start
          } else {
            results
          }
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
    .onDisappear {
      focused = false
    }
    .task { await loadLists() }
    .task(id: trimmed) { await searchConversations(trimmed) }
  }

  // MARK: The bar and the scopes

  private var bar: some View {
    HStack(spacing: 10) {
      HStack(spacing: 8) {
        Image(icon: .search).font(Typography.icon(18)).foregroundStyle(Palette.ink3)
        TextField(text: $query, prompt: Text("Search sessions and more").foregroundStyle(Palette.faint)) {
          Text("Search")
        }
        .focused($focused)
        .font(Typography.body)
        .foregroundStyle(Palette.ink)
        .submitLabel(.search)
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .onSubmit(remember)
        if !query.isEmpty {
          Button {
            query = ""
          } label: {
            Image(icon: .xCircle).font(Typography.icon(18)).foregroundStyle(Palette.faint)
              .frame(width: 30, height: 40).contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Clear")
        }
      }
      .padding(.horizontal, 12)
      .frame(minHeight: 44)
      .background {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Color.clear.raised(.control, in: shape)
          .overlay { if focused { shape.strokeBorder(Palette.control, lineWidth: 1.5) } }
          .background { if focused { shape.fill(Palette.control.opacity(0.14)).padding(-4) } }
      }
      Button {
        focused = false
        dismiss()
      } label: {
        Text("Cancel").font(Typography.scaled(16, .medium, relativeTo: .callout)).foregroundStyle(Palette.ink)
          .padding(.horizontal, 16).frame(height: 42)
      }
      .buttonStyle(.plain)
      .kettuGlass(in: Capsule(), interactive: true)
    }
    .padding(.horizontal, 16)
    .frame(height: 52)
  }

  private var scopes: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(shownScopes, id: \.self) { item in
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

  /// Conversations only while a computer can search them.
  private var shownScopes: [SearchScope] {
    let canSearch = app.hosts.contains { !noSearch.contains($0.id) } || !saved.isEmpty
    return SearchScope.allCases.filter { $0 != .conversations || canSearch }
  }

  /// "Sessions  21": the count of what matches, or of everything before typing.
  private func chipTitle(_ item: SearchScope) -> Text {
    let count: Int? =
      switch item {
      case .all: nil
      case .sessions: sessions.count
      case .conversations: trimmed.count >= 2 ? conversations.count : nil
      case .artifacts: artifactHits.count
      case .routines: routineHits.count
      case .projects: projects.count
      case .settings: trimmed.isEmpty ? nil : settings.count
      }
    guard let count else { return Text(item.title) }
    let figure = Text(count, format: .number).foregroundStyle(
      scope == item ? Palette.onFill.opacity(0.6) : Palette.ink3)
    return Text("\(Text(item.title))  \(figure)")
  }

  // MARK: Before typing

  @ViewBuilder private var start: some View {
    let items = recentItems
    if !items.isEmpty {
      SectionTitle("Recent").padding(.top, Self.firstLabel)
      ForEach(items) { item in
        hitRow(lead: item.lead, title: Text(verbatim: item.title), end: Text(verbatim: item.end)) { open(item) }
      }
    }
    SectionTitle("Actions").padding(.top, items.isEmpty ? Self.firstLabel : Self.label)
    hitRow(lead: AnyView(actionIcon(.newSession)), title: Text("New session"), end: nil) { app.startNewSession() }
    if let host = app.hosts.first(where: { $0.state.isConnected }) ?? app.hosts.first {
      hitRow(lead: AnyView(actionIcon(.marketplace)), title: Text("Marketplace"), end: nil) {
        app.open(.marketplace(hostId: app.hostFilter ?? host.id, tab: .all))
      }
    }
    hitRow(lead: AnyView(actionIcon(.user)), title: Text("You"), end: nil) { app.open(.settings) }
    if !recents.isEmpty {
      SectionTitle(text: Text("Recent searches"), count: nil) {
        Button("Clear") {
          withAnimation(.snappy(duration: 0.2)) {
            recents = RecentSearches.clear()
          }
        }
        .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
        .foregroundStyle(Palette.primaryInk)
        .buttonStyle(.plain)
      }
      .padding(.top, Self.label)
      ForEach(recents, id: \.self) { text in
        hitRow(lead: AnyView(actionIcon(.clock)), title: Text(verbatim: text), end: nil) {
          query = text
          remember()
        }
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

  private func actionIcon(_ icon: ImageResource) -> some View {
    Image(icon: icon).font(Typography.icon(18)).foregroundStyle(Palette.ink3)
  }

  /// A line of the start page: a lead, the title and a gray end.
  private func hitRow(lead: AnyView, title: Text, end: Text?, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 12) {
        lead.frame(width: 30, height: 30)
        title.font(Typography.scaled(15.5, relativeTo: .callout)).foregroundStyle(Palette.ink).lineLimit(1)
        Spacer(minLength: 8)
        if let end { end.font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(1) }
      }
      .padding(.horizontal, 20)
      .frame(minHeight: 42)
      .contentShape(Rectangle())
    }
    .buttonStyle(RowPressStyle())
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
        if let artifact = artifacts.first(where: { $0.host.id == host.id && $0.artifact.id == kept.id })?.artifact {
          items.append(.artifact(host, artifact))
        }
      case .routine:
        if let routine = routines.first(where: { $0.host.id == host.id && $0.routine.id == kept.id })?.routine {
          items.append(.routine(host, routine))
        }
      }
    }
    if items.isEmpty { items = sessions.prefix(4).map { .session($0.host, $0.summary) } }
    return Array(items.prefix(6))
  }

  // MARK: Results

  @ViewBuilder private var results: some View {
    let show = { (item: SearchScope) in scope == .all || scope == item }
    let sessions = show(.sessions) ? sessions : []
    let conversations = show(.conversations) ? conversations : []
    let artifacts = show(.artifacts) ? artifactHits : []
    let routines = show(.routines) ? routineHits : []
    let projects = show(.projects) ? projects : []
    let settings = show(.settings) ? settings : []
    let none =
      sessions.isEmpty && conversations.isEmpty && artifacts.isEmpty && routines.isEmpty
      && projects.isEmpty && settings.isEmpty
    if none {
      ContentUnavailableView {
        Label {
          Text("No results for \u{201C}\(trimmed)\u{201D}")
        } icon: {
          Image(icon: .search)
        }
      } description: {
        if show(.conversations) && trimmed.count < 2 {
          Text("Conversations are searched from 2 characters.")
        }
      }
      .padding(.top, 40)
    }
    var first = true
    if !sessions.isEmpty {
      section("Sessions", sessions.count, first: &first)
      ForEach(sessions, id: \.summary.id) { row in
        SessionHitRow(host: row.host, summary: row.summary, words: words) { keep(.session, row.host, row.summary.id) }
      }
    }
    if !conversations.isEmpty {
      section("In conversations", conversations.count, first: &first)
      ForEach(conversations) { hit in
        ConversationHitRow(hit: hit, words: words) { keep(.session, hit.host, hit.summary.id) }
      }
    }
    if !artifacts.isEmpty {
      section("Artifacts", artifacts.count, first: &first)
      ForEach(artifacts, id: \.artifact.id) { row in
        ArtifactHitRow(host: row.host, artifact: row.artifact, words: words) {
          keep(.artifact, row.host, row.artifact.id)
        }
      }
    }
    if !routines.isEmpty {
      section("Routines", routines.count, first: &first)
      ForEach(routines, id: \.routine.id) { row in
        Button {
          keep(.routine, row.host, row.routine.id)
          app.open(.routines(hostId: row.host.id))
        } label: {
          Row(
            title: Text(marked(row.routine.name, words)),
            note: Text(verbatim: RoutineFormat.words(row.routine.schedule))
          ) {
            Bubble { Image(icon: .routines).font(Typography.icon(16)).foregroundStyle(Palette.ink3) }
          }
        }
        .buttonStyle(RowPressStyle())
      }
    }
    if !projects.isEmpty {
      section("Projects", projects.count, first: &first)
      ForEach(projects, id: \.project.path) { row in
        Button {
          remember()
          app.open(.project(hostId: row.host.id, path: row.project.path))
        } label: {
          Row(title: Text(marked(row.project.name, words)), note: Text(verbatim: row.host.displayName)) {
            Bubble { Image(icon: .folder).font(Typography.icon(16)).foregroundStyle(Palette.control) }
          }
        }
        .buttonStyle(RowPressStyle())
      }
    }
    if !settings.isEmpty {
      section("Settings", settings.count, first: &first)
      ForEach(settings) { entry in
        SettingsHitRow(entry: entry, words: words, opened: remember)
      }
    }
    let unsearched = offline
    if !unsearched.isEmpty {
      ForEach(unsearched) { host in
        HStack(spacing: 7) {
          HostIcon(host.info, size: 12, relativeTo: .footnote)
          Text("\(host.displayName) is offline and was not searched.")
        }
        .font(Typography.facts)
        .foregroundStyle(Palette.ink3)
        .padding(.horizontal, 20)
        .padding(.top, 18)
      }
    }
  }

  private func section(_ title: LocalizedStringKey, _ count: Int, first: inout Bool) -> some View {
    defer { first = false }
    return SectionTitle(title, count: count).padding(.top, first ? Self.firstLabel : Self.label)
  }

  // The kit's search labels sit 16 points under the group above them, not a list's 22, and the
  // first 13.5 under the scopes.
  private static let label: CGFloat = -6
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

  private func open(_ item: RecentItem) {
    switch item {
    case .session(let host, let summary):
      app.open(SessionRef(hostId: host.id, sessionId: summary.id), regular: sizeClass == .regular)
    case .artifact(let host, let artifact):
      ArtifactOpens.opened(host.id, artifact.id)
      app.open(.artifact(hostId: host.id, id: artifact.id, sheet: nil))
    case .routine(let host, _):
      app.open(.routines(hostId: host.id))
    }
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
    artifacts = arts.sorted { $0.artifact.updatedAt > $1.artifact.updatedAt }
    routines = runs
  }

  /// Asks each connected computer after a pause in typing; one without a search of its own has
  /// the conversations this device saved of it looked through instead.
  private func searchConversations(_ text: String) async {
    guard text.count >= 2 else {
      found = [:]
      saved = []
      return
    }
    try? await Task.sleep(for: .milliseconds(250))
    guard !Task.isCancelled else { return }
    var next: [String: ConversationSearch] = [:]
    var older: [HostModel] = []
    for host in app.hosts where host.state.isConnected && !noSearch.contains(host.id) {
      do {
        next[host.id] = try await host.client.searchConversations(text)
      } catch let error as HostRequestError where error.unknownMethod {
        noSearch.insert(host.id)
        older.append(host)
      } catch {
        continue
      }
    }
    older += app.hosts.filter { host in noSearch.contains(host.id) && !older.contains { $0.id == host.id } }
    guard !Task.isCancelled else { return }
    found = next
    saved = await savedMatches(text, on: older)
  }

  private func savedMatches(_ text: String, on hosts: [HostModel]) async -> [ConversationMatch] {
    let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
    guard !words.isEmpty else { return [] }
    // 在主线程仅提取轻量的 (hostId, cache, sessionId) 候选清单，将磁盘读取与全文扫描完全移出主线程。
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

/// A conversation that holds every word: the session, the line around the first match, and the
/// message to open at, when its computer said which.
struct ConvHit: Identifiable {
  let host: HostModel
  let summary: SessionSummary
  let snippet: String
  let fromUser: Bool
  /// How many of its messages match, from computers that count them.
  let matches: Int?
  let target: (entryId: String, pos: Int)?

  var id: String { "\(host.id)/\(summary.id)" }
}

/// Something opened lately, as Search's start page lists it.
enum RecentItem: Identifiable {
  case session(HostModel, SessionSummary)
  case artifact(HostModel, ArtifactSummary)
  case routine(HostModel, Routine)

  var id: String {
    switch self {
    case .session(let host, let summary): "s/\(host.id)/\(summary.id)"
    case .artifact(let host, let artifact): "a/\(host.id)/\(artifact.id)"
    case .routine(let host, let routine): "r/\(host.id)/\(routine.id)"
    }
  }

  var title: String {
    switch self {
    case .session(_, let summary): summary.shownTitle
    case .artifact(_, let artifact): artifact.title
    case .routine(_, let routine): routine.name
    }
  }

  /// The project, the artifact's kind and version, or the routine's schedule.
  var end: String {
    switch self {
    case .session(let host, let summary):
      summary.scratch ? String(localized: "No project") : host.projectName(summary.projectPath)
    case .artifact(_, let artifact): "\(artifact.kind.shortName) · v\(artifact.version)"
    case .routine(_, let routine): RoutineFormat.words(routine.schedule, short: true)
    }
  }

  var lead: AnyView {
    switch self {
    case .session(_, let summary): AnyView(Bubble(size: 22) { AgentMark(summary.agentId, size: 12.5) })
    case .artifact(_, let artifact):
      AnyView(Image(icon: artifact.kind.symbol).font(Typography.icon(18)).foregroundStyle(artifact.kind.color))
    case .routine: AnyView(Image(icon: .routines).font(Typography.icon(18)).foregroundStyle(Palette.ink3))
    }
  }
}

/// What this device opened from Search, newest first.
enum RecentOpens {
  enum Kind: String, Codable { case session, artifact, routine }

  struct Item: Codable, Hashable {
    var kind: Kind
    var hostId: String
    var id: String
  }

  private static let key = "searchOpened"
  private static let limit = 12

  static func load() -> [Item] {
    UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Item].self, from: $0) } ?? []
  }

  static func add(_ item: Item) -> [Item] {
    let list = Array(([item] + load().filter { $0 != item }).prefix(limit))
    if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: key) }
    return list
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

/// A session found by its title: Home's row, the words marked.
private struct SessionHitRow: View {
  let host: HostModel
  let summary: SessionSummary
  let words: [String]
  let opened: () -> Void
  @Environment(AppModel.self) private var app
  @Environment(\.horizontalSizeClass) private var sizeClass

  var body: some View {
    Button {
      opened()
      app.open(SessionRef(hostId: host.id, sessionId: summary.id), regular: sizeClass == .regular)
    } label: {
      Row(title: Text(marked(summary.shownTitle, words)), time: Text(verbatim: RelativeTime.clock(summary.updatedAt))) {
        Bubble { summary.mark }
      } extra: {
        SessionFacts(host: host, summary: summary)
      }
    }
    .buttonStyle(RowPressStyle())
    .accessibilityElement(children: .combine)
  }
}

/// A conversation found: the session's title with how many messages match, then the line of
/// context with the words marked, after "You:" when the user said it. A tap opens the session at
/// that message.
private struct ConversationHitRow: View {
  let hit: ConvHit
  let words: [String]
  let opened: () -> Void
  @Environment(AppModel.self) private var app
  @Environment(\.horizontalSizeClass) private var sizeClass

  var body: some View {
    Button {
      opened()
      if let target = hit.target { hit.host.session(hit.summary.id).revealOnOpen = target }
      app.open(SessionRef(hostId: hit.host.id, sessionId: hit.summary.id), regular: sizeClass == .regular)
    } label: {
      Row(title: Text(verbatim: hit.summary.shownTitle), time: time) {
        Bubble { hit.summary.mark }
      } extra: {
        said.font(Typography.scaled(14, relativeTo: .subheadline)).foregroundStyle(Palette.ink2).lineLimit(1)
          .padding(.top, 1)
      }
    }
    .buttonStyle(RowPressStyle())
    .accessibilityElement(children: .combine)
  }

  /// "2 messages · 9:36", or the time alone.
  private var time: Text {
    let clock = RelativeTime.clock(hit.summary.updatedAt)
    guard let count = hit.matches, count > 1 else { return Text(verbatim: clock) }
    return Text("\(count) messages · \(clock)")
  }

  private var said: Text {
    hit.fromUser ? Text("You: \(Text(marked(hit.snippet, words)))") : Text(marked(hit.snippet, words))
  }
}

/// An artifact found: its kind's icon, its title, its project with its kind and version.
private struct ArtifactHitRow: View {
  let host: HostModel
  let artifact: ArtifactSummary
  let words: [String]
  let opened: () -> Void
  @Environment(AppModel.self) private var app

  var body: some View {
    Button {
      opened()
      ArtifactOpens.opened(host.id, artifact.id)
      app.open(.artifact(hostId: host.id, id: artifact.id, sheet: nil))
    } label: {
      Row(title: Text(marked(artifact.title, words)), time: Text(verbatim: RelativeTime.clock(artifact.updatedAt))) {
        Bubble { Image(icon: artifact.kind.symbol).font(Typography.icon(16)).foregroundStyle(artifact.kind.color) }
      } extra: {
        HStack(spacing: 10) {
          if !artifact.scratch {
            ProjectHomeFact(icon: host.projectIcon(artifact.project), name: host.projectName(artifact.project))
          }
          Text(verbatim: "\(artifact.kind.shortName) · v\(artifact.version)").foregroundStyle(Palette.ink3)
          Spacer(minLength: 0)
        }
        .font(Typography.facts)
        .lineLimit(1)
      }
    }
    .buttonStyle(RowPressStyle())
  }
}

/// A setting found: its icon, its name and what it is about, opening its page.
private struct SettingsHitRow: View {
  let entry: SettingsEntry
  let words: [String]
  let opened: () -> Void

  var body: some View {
    NavigationLink {
      entry.page()
    } label: {
      Row(title: Text(marked(entry.title, words)), note: Text(marked(entry.detail, words))) {
        Bubble { Image(icon: entry.icon).font(Typography.icon(16)).foregroundStyle(Palette.ink3) }
      } trail: {
        Image(icon: .chevronRight).font(Typography.icon(14)).foregroundStyle(Palette.faint)
      }
    }
    .buttonStyle(RowPressStyle())
    .simultaneousGesture(TapGesture().onEnded(opened))
  }
}
/// A conversation that says what was searched, with the words around it.
nonisolated struct ConversationMatch: Identifiable, Sendable {
  let hostId: String
  let sessionId: String
  let snippet: String
  /// Who said it: the user, or the agent's reply.
  var fromUser = false
  /// When the user sent it, in milliseconds; the host keeps no time for a reply.
  var at: Double?

  var id: String { "\(hostId)/\(sessionId)" }

  /// The first message that holds every word, cut to the words around the first.
  static func hit(in entries: [JSONObject], words: [String]) -> (snippet: String, fromUser: Bool, at: Double?)? {
    for entry in entries {
      let text: String
      switch entry["kind"]?.stringValue {
      case "agent": text = entry["markdown"]?.stringValue ?? ""
      case "user":
        guard case .array(let parts)? = entry["content"] else { continue }
        text = parts.compactMap { $0["text"]?.stringValue }.joined(separator: " ")
      default: continue
      }
      guard let first = words.first, words.allSatisfy({ text.localizedStandardContains($0) }),
        let range = text.range(of: first, options: [.caseInsensitive, .diacriticInsensitive])
      else { continue }
      let start = text.index(range.lowerBound, offsetBy: -40, limitedBy: text.startIndex) ?? text.startIndex
      let end = text.index(range.upperBound, offsetBy: 80, limitedBy: text.endIndex) ?? text.endIndex
      let cut = text[start..<end].replacingOccurrences(of: "\n", with: " ")
      let snippet = (start > text.startIndex ? "…" : "") + cut + (end < text.endIndex ? "…" : "")
      let fromUser = entry["kind"]?.stringValue == "user"
      return (snippet, fromUser, fromUser ? entry["at"]?.numberValue : nil)
    }
    return nil
  }
}

/// The searches kept on this device, newest first.
enum RecentSearches {
  private static let key = "recentSearches"
  private static let limit = 8

  static func load() -> [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

  static func add(_ text: String) -> [String] {
    let list = Array(([text] + load().filter { $0 != text }).prefix(limit))
    UserDefaults.standard.set(list, forKey: key)
    return list
  }

  static func remove(_ text: String) -> [String] {
    let list = load().filter { $0 != text }
    UserDefaults.standard.set(list, forKey: key)
    return list
  }

  static func clear() -> [String] {
    UserDefaults.standard.removeObject(forKey: key)
    return []
  }
}
