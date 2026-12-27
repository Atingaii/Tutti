import KettuKit
import SwiftUI

/// Every computer's artifacts by project, narrowed by kind, with the order and the other filters
/// behind the bar's sliders; from a session's panel, only its project's, newest first. An offline
/// computer's artifacts come from this iPhone's copy.
struct ArtifactsView: View {
  enum Scope: Hashable {
    case project(hostId: String, path: String)
  }

  var scope: Scope?
  /// The session the panel opened from, whose artifacts say so.
  var sessionId: String?

  @Environment(AppModel.self) private var app
  @State private var model = ArtifactsModel()
  @State private var filter = ""
  /// The kind the page is narrowed to; nil for all.
  @State private var kindFilter: ArtifactKind?
  /// The computer it is narrowed to; nil for all.
  @State private var hostPick: String?
  /// The agents and the projects it is narrowed to; none of either keeps all.
  @State private var agentFilter: Set<String> = []
  @State private var projectFilter: Set<String> = []
  /// The order holds from one visit to the next.
  @AppStorage("artifacts.sort") private var sort = ArtifactSort.recent
  private struct OpenedArtifact: Hashable {
    var hostId: String
    var id: String
    var opening: ViewerSheet? = nil
  }

  @State private var opened: OpenedArtifact?
  @State private var showDeleted = false
  @State private var openSession: SessionRef?
  @State private var renaming: ArtifactRef?
  @State private var newTitle = ""
  /// 批量多选删除状态（对齐归档会话的原生多选交互）。
  @State private var selecting = false
  @State private var selectedIds: Set<String> = []
  @State private var confirmingBatchDelete = false
  @State private var deletingBatch = false
  /// Measured container width for responsive multi-column card density on unfolded Duo & iPad screens.
  @State private var gridWidth: CGFloat = 0

  private var hosts: [HostModel] {
    switch scope {
    case .project(let hostId, _): app.hosts.filter { $0.id == hostId }
    case nil: hostPick.flatMap(app.host).map { [$0] } ?? app.hosts
    }
  }

  private var connected: [HostModel] { hosts.filter { $0.state.isConnected } }
  private var offline: [HostModel] { hosts.filter { !$0.state.isConnected } }

  private var scopeHost: HostModel? {
    guard case .project(let hostId, _) = scope else { return nil }
    return app.host(hostId)
  }

  private var scopePath: String? {
    guard case .project(_, let path) = scope else { return nil }
    return path
  }

  /// One card: the computer it is on, the artifact, and whether it only comes from this iPhone's copy.
  struct Item: Identifiable {
    var host: HostModel
    var artifact: ArtifactSummary
    var copy: Bool
    var id: String { host.id + "/" + artifact.id }
  }

  /// Every artifact on the computers shown, before the filters narrow them.
  private var allItems: [Item] {
    hosts.flatMap { host -> [Item] in
      let copy = !host.state.isConnected
      let list = copy ? (model.copies[host.id]?.artifacts ?? []) : (model.live[host.id] ?? [])
      return list.filter {
        if case .project(_, let path) = scope { return $0.project == path && !$0.scratch }
        return true
      }
      .map { Item(host: host, artifact: $0, copy: copy) }
    }
  }

  /// When each artifact was opened here or written, whichever is later (reads UserDefaults once).
  private func recencyMap(for all: [Item]) -> [String: Double] {
    let openedAt = ArtifactOpens.snapshot()
    var recency: [String: Double] = [:]
    recency.reserveCapacity(all.count)
    for item in all {
      recency[item.id] = max(openedAt[item.id] ?? 0, item.artifact.updatedAt)
    }
    return recency
  }

  private func items(from all: [Item], recency: [String: Double]) -> [Item] {
    let shown = all.filter { item in
      if let kindFilter, item.artifact.kind != kindFilter { return false }
      if !agentFilter.isEmpty, !agentFilter.contains(agentId(item) ?? "") { return false }
      if !projectFilter.isEmpty, !projectFilter.contains(projectKey(item)) { return false }
      return ArtifactGroups.matches(item.artifact.title, filter)
    }
    switch sort {
    case .recent: return shown.sorted { (recency[$0.id] ?? 0) > (recency[$1.id] ?? 0) }
    case .updated: return shown.sorted { $0.artifact.updatedAt > $1.artifact.updatedAt }
    case .name:
      return shown.sorted { $0.artifact.title.localizedStandardCompare($1.artifact.title) == .orderedAscending }
    }
  }

  private func agentId(_ item: Item) -> String? { item.host.summary(item.artifact.sessionId)?.agentId }

  private func projectKey(_ item: Item) -> String {
    item.host.id + "\n" + (item.artifact.scratch ? "" : item.artifact.project)
  }

  private var narrowed: Bool { hostPick != nil || !agentFilter.isEmpty || !projectFilter.isEmpty }
  private var filtered: Bool { kindFilter != nil || narrowed }

  private func clearFilters() {
    kindFilter = nil
    agentFilter = []
    projectFilter = []
    hostPick = nil
    filter = ""
  }

  /// A project's cards under its title.
  struct ProjectGroup: Identifiable {
    var host: HostModel
    var name: String
    var icon: ProjectIcon?
    var items: [Item]
    var id: String
  }

  /// The items by computer and project, in the order their first item comes.
  private func groups(_ items: [Item]) -> [ProjectGroup] {
    var groups: [ProjectGroup] = []
    var indexById: [String: Int] = [:]
    for item in items {
      let id = projectKey(item)
      if let index = indexById[id] {
        groups[index].items.append(item)
      } else {
        let name =
          item.artifact.scratch ? String(localized: "No project") : item.host.projectName(item.artifact.project)
        let icon = item.artifact.scratch ? nil : item.host.projectIcon(item.artifact.project)
        indexById[id] = groups.count
        groups.append(ProjectGroup(host: item.host, name: name, icon: icon, items: [item], id: id))
      }
    }
    return groups
  }

  private var loading: Bool { connected.contains { !model.loaded.contains($0.id) } }
  private func isNothingAnywhere(all: [Item]) -> Bool { !loading && all.isEmpty && !connected.isEmpty }
  private var deletedCount: Int {
    connected.reduce(0) { total, host in
      total
        + (model.deleted[host.id] ?? []).count {
          if case .project(_, let path) = scope { return $0.project == path }
          return true
        }
    }
  }

  var body: some View {
    let all = allItems
    let nothingAnywhere = isNothingAnywhere(all: all)
    let recency = recencyMap(for: all)
    let items = items(from: all, recency: recency)
    let selectableItems = items.filter { !$0.copy }
    let activeSelected = activeSelectedItems(in: selectableItems)
    let allVisibleSelected = !selectableItems.isEmpty && activeSelected.count == selectableItems.count
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        if scope == nil {
          if nothingAnywhere && !filtered {
            ArtifactsEmpty()
          } else {
            SearchField(prompt: Text("Search artifacts"), text: $filter, raised: true)
              .submitLabel(.search)
              .autocorrectionDisabled()
              .padding(.horizontal, 16)
              .padding(.top, 6)
            kinds
            let shown = groups(items)
            ForEach(shown) { group in
              projectGroupHeader(group, naming: shown.count { $0.name == group.name } > 1)
              grid(group.items, recency)
            }
            notes(empty: items.isEmpty, allEmpty: all.isEmpty)
          }
        } else {
          if !items.isEmpty {
            let mine = items.count { $0.artifact.sessionId == sessionId }
            SectionTitle(text: Text("In this project"), count: items.count) {
              if mine > 0 { Text("\(mine) from this session") }
            }
            .padding(.top, -10)
          }
          // The project's newest first, whatever order the tab keeps.
          grid(items.sorted { $0.artifact.updatedAt > $1.artifact.updatedAt }, [:])
          notes(empty: items.isEmpty, allEmpty: all.isEmpty)
          if deletedCount > 0 && !selecting { libraryDeletedLink }
        }
      }
      .padding(.bottom, 28)
    }
    .scrollDismissesKeyboard(.immediately)
    .onGeometryChange(for: CGFloat.self) {
      GeometrySafety.nonNegativeFinite($0.size.width)
    } action: { width in
      if GeometrySafety.valueChangedMeaningfully(from: gridWidth, to: width) {
        gridWidth = width
      }
    }
    .modifier(
      ArtifactsChrome(
        host: scopeHost,
        projectPath: scopePath,
        counts: counts(all),
        narrowed: narrowed,
        menu: nothingAnywhere && !filtered ? nil : { menuItems(canSelect: !selectableItems.isEmpty) },
        canSelect: !selectableItems.isEmpty,
        selecting: selecting,
        selectedCount: activeSelected.count,
        allSelected: allVisibleSelected,
        deleting: deletingBatch,
        enterSelection: { enterSelection() },
        exitSelection: { exitSelection() },
        toggleSelectAll: { toggleSelectAll(in: selectableItems) },
        requestDelete: { confirmingBatchDelete = true }
      )
    )
    .navigationDestination(item: $opened) { ref in
      if let host = app.host(ref.hostId) { ArtifactViewer(host: host, id: ref.id, opening: ref.opening) }
    }
    .navigationDestination(isPresented: $showDeleted) {
      RecentlyDeletedView(model: model, hosts: connected, scope: scope)
    }
    .navigationDestination(item: $openSession) { ref in
      if let host = app.host(ref.hostId) { SessionScreen(model: host.session(ref.sessionId)) }
    }
    .onChange(of: app.section) { if selecting { exitSelection() } }
    .onChange(of: selectableItems.isEmpty) { _, isEmpty in
      if isEmpty && selecting { exitSelection() }
    }
    .onDisappear { if selecting { exitSelection() } }
    .task(id: connected.map(\.id)) {
      model.seedFromCache(for: connected)
      await Task.yield()
      await model.follow(connected)
    }
    .task(id: offline.map(\.id)) { await model.readCopiesAsync(offline) }
    .textAlert("Rename artifact", isPresented: renamingShown, text: newTitle, placeholder: "Title", confirm: "Rename") {
      rename($0)
    }
    .alert(
      Text("Delete ^[\(activeSelected.count) artifact](inflect: true)?"),
      isPresented: $confirmingBatchDelete
    ) {
      Button("Delete", role: .destructive) { deleteSelected(activeSelected) }
      Button("Cancel", role: .cancel) {}
    } message: {
      let publishedCount = activeSelected.count { model.sharing[$0.host.id]?.page($0.artifact.id) != nil }
      if publishedCount > 0 {
        Text(
          "They move to Recently deleted for 30 days. ^[\(publishedCount) published link](inflect: true) will stop working while deleted."
        )
      } else {
        Text("They move to Recently deleted and stay there for 30 days before being removed for good.")
      }
    }
    .alert(
      "Something went wrong",
      isPresented: Binding(get: { model.actionError != nil }, set: { _ in model.actionError = nil })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(model.actionError ?? "")
    }
  }

  private var renamingShown: Binding<Bool> {
    Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
  }

  // MARK: Parts

  /// "24 in 5 projects", or that they are being read.
  private func counts(_ all: [Item]) -> Text? {
    guard scope == nil else { return nil }
    if all.isEmpty { return loading ? Text("Loading…") : nil }
    let projects = Set(all.map(projectKey)).count
    return projects == 1 ? Text("\(all.count) in 1 project") : Text("\(all.count) in \(projects) projects")
  }

  private var kinds: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        kindChip(nil)
        ForEach([ArtifactKind.web, .canvas, .document, .slides, .sheet], id: \.self) { kindChip($0) }
      }
      .padding(.horizontal, 16)
    }
    .padding(.top, 12)
    .sensoryFeedback(.selection, trigger: kindFilter)
  }

  private func kindChip(_ kind: ArtifactKind?) -> some View {
    FilterChip(
      title: Text(verbatim: kind?.pluralName ?? String(localized: "All")), on: kindFilter == kind
    ) {
      kindFilter = kind
    }
  }

  /// What the sliders hold: the order, what to narrow to, then Select and Recently deleted.
  private func menuItems(canSelect: Bool) -> [PopItem] {
    var items: [PopItem] = [.head(String(localized: "Sort"))]
    for (order, name, icon) in [
      (ArtifactSort.recent, String(localized: "Recently opened"), ImageResource.clock),
      (.updated, String(localized: "Recently updated"), .history), (.name, String(localized: "Name"), .text),
    ] {
      items.append(.row(name, icon: icon, on: sort == order) { sort = order })
    }
    items.append(.line)
    if app.hosts.count > 1 {
      items.append(
        .more(
          String(localized: "Computer"), icon: .computer,
          value: hostPick.flatMap(app.host)?.displayName ?? String(localized: "All"),
          [.row(String(localized: "All computers"), icon: .computer, on: hostPick == nil) { hostPick = nil }]
            + app.hosts.map { host in
              .row(host.displayName, art: HostIcon(host.info, size: 18, relativeTo: .body), on: hostPick == host.id) {
                hostPick = host.id
              }
            }))
    }
    let agents = agentChoices
    if agents.count > 1 {
      items.append(
        .more(
          String(localized: "Agent"), icon: .bot, value: chosen(agentFilter, of: agents.map { ($0.id, $0.name) }),
          [.row(String(localized: "Any agent"), icon: .bot, on: agentFilter.isEmpty) { agentFilter = [] }]
            + agents.map { choice in
              .row(choice.name, art: AgentMark(choice.id, size: 18), on: agentFilter.contains(choice.id)) {
                flip(&agentFilter, choice.id)
              }
            }))
    }
    let projects = projectChoices
    if projects.count > 1 {
      items.append(
        .more(
          String(localized: "Project"), icon: .folder,
          value: chosen(projectFilter, of: projects.map { ($0.key, $0.name) }),
          [.row(String(localized: "All projects"), icon: .layers, on: projectFilter.isEmpty) { projectFilter = [] }]
            + projects.map { choice in
              .row(
                choice.name,
                art: ProjectIconMark(
                  icon: choice.icon, size: 18, fallback: .line(Palette.iconInk), defaultIconTint: Palette.iconInk),
                on: projectFilter.contains(choice.key)
              ) { flip(&projectFilter, choice.key) }
            }))
    }
    if case .line = items.last?.kind {} else { items.append(.line) }
    if canSelect { items.append(.row(String(localized: "Select"), icon: .checkCircle) { enterSelection() }) }
    if !connected.isEmpty {
      items.append(
        .row(String(localized: "Recently deleted"), icon: .trash, value: deletedCount.formatted()) {
          showDeleted = true
        })
    }
    return items
  }

  private func chosen(_ set: Set<String>, of names: [(String, String)]) -> String {
    switch set.count {
    case 0: String(localized: "All")
    case 1: names.first { set.contains($0.0) }?.1 ?? String(localized: "All")
    default: set.count.formatted()
    }
  }

  /// The agents that made the artifacts shown, by name.
  private var agentChoices: [(id: String, name: String)] {
    var seen = Set<String>()
    var choices: [(id: String, name: String)] = []
    for item in allItems {
      guard let id = agentId(item), seen.insert(id).inserted else { continue }
      choices.append((id, item.host.agentName(id)))
    }
    return choices.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }

  /// The projects the artifacts shown are in, each with its computer where several show.
  private var projectChoices: [(key: String, name: String, icon: ProjectIcon?, scratch: Bool)] {
    var seen = Set<String>()
    var choices: [(key: String, name: String, icon: ProjectIcon?, scratch: Bool)] = []
    for item in allItems {
      let key = projectKey(item)
      guard seen.insert(key).inserted else { continue }
      let scratch = item.artifact.scratch
      let name = scratch ? String(localized: "No project") : item.host.projectName(item.artifact.project)
      let icon = scratch ? nil : item.host.projectIcon(item.artifact.project)
      choices.append((key, hosts.count > 1 ? "\(name) · \(item.host.displayName)" : name, icon, scratch))
    }
    return choices.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }

  /// `naming` adds its computer, where two of them hold a project of the same name.
  private func projectGroupHeader(_ group: ProjectGroup, naming: Bool) -> some View {
    HStack(spacing: 8) {
      HStack(spacing: 6) {
        if let first = group.items.first?.artifact, !first.scratch {
          ProjectIconMark(
            icon: group.icon, size: 15,
            fallback: .folder(repo: group.host.project(first.project)?.isRepository == true),
            defaultIconTint: Palette.ink3, relativeTo: .footnote
          )
          .fixedSize()
        }
        Text(
          "\(Text(verbatim: group.name))  \(Text(group.items.count, format: .number).foregroundStyle(Palette.faint).fontWeight(.regular))"
        )
        .lineLimit(1)
      }
      .accessibilityAddTraits(.isHeader)
      .padding(.vertical, 1.25)
      Spacer(minLength: 0)
      if selecting {
        groupSelectButton(for: group)
      } else if naming {
        HStack(spacing: 5) {
          HostIcon(group.host.info, size: 12, relativeTo: .footnote)
          Text(verbatim: group.host.displayName).lineLimit(1)
        }
        .fontWeight(.regular)
        .foregroundStyle(Palette.faint)
      }
    }
    .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
    .foregroundStyle(Palette.ink3)
    .padding(.horizontal, 32)
    .padding(.top, 22)
    .padding(.bottom, 8)
  }

  private func flip(_ set: inout Set<String>, _ value: String) {
    if set.contains(value) { set.remove(value) } else { set.insert(value) }
  }

  private var gridColumns: [GridItem] {
    let count: Int
    if gridWidth >= 860 {
      count = 4
    } else if gridWidth >= 560 {
      count = 3
    } else {
      count = 2
    }
    return Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: count)
  }

  private func grid(_ items: [Item], _ recency: [String: Double]) -> some View {
    LazyVGrid(
      columns: gridColumns,
      spacing: 12
    ) {
      ForEach(items) { item in
        let isSelected = selecting && !item.copy && selectedIds.contains(item.id)
        let cardButton = Button {
          if selecting {
            toggleSelection(item.id)
          } else {
            ArtifactOpens.opened(item.host.id, item.artifact.id)
            opened = OpenedArtifact(hostId: item.host.id, id: item.artifact.id)
          }
        } label: {
          ArtifactCard(
            host: item.host, artifact: item.artifact,
            access: item.copy ? nil : model.access(item.host.id, item.artifact.id),
            // The time the order goes by: when it was opened here or written, or when it was written.
            time: sort == .updated ? nil : recency[item.id],
            tag: scope != nil && item.artifact.sessionId == sessionId ? "This session" : nil,
            selecting: selecting,
            selected: isSelected,
            selectable: !item.copy)
        }
        .buttonStyle(ArtifactPressStyle())
        .disabled(item.copy || deletingBatch)
        .opacity(item.copy ? 0.5 : 1)

        if selecting {
          cardButton
        } else {
          cardButton.contextMenu {
            if !item.copy { menu(item) }
          }
        }
      }
    }
    .padding(.horizontal, 16)
  }

  /// Recently deleted at the library's end.
  private var libraryDeletedLink: some View {
    Button {
      showDeleted = true
    } label: {
      HStack(spacing: 12) {
        Tile(icon: .trash, size: .small)
        Text("Recently deleted").font(Typography.rowTitle).foregroundStyle(Palette.ink)
        Spacer(minLength: 0)
        Text(deletedCount, format: .number).font(Typography.facts).foregroundStyle(Palette.ink3).monospacedDigit()
        Image(icon: .chevronRight).font(Typography.icon(14)).foregroundStyle(Palette.faint)
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 9)
      .contentShape(Rectangle())
    }
    .buttonStyle(PanelRowStyle())
    .padding(.top, 14)
  }

  @ViewBuilder private func menu(_ item: Item) -> some View {
    let host = item.host
    let artifact = item.artifact
    ArtifactMenuItems(
      host: host, artifact: artifact, published: model.sharing[host.id]?.page(artifact.id),
      share: {
        ArtifactOpens.opened(host.id, artifact.id)
        opened = OpenedArtifact(hostId: host.id, id: artifact.id, opening: .share)
      },
      versions: {
        ArtifactOpens.opened(host.id, artifact.id)
        opened = OpenedArtifact(hostId: host.id, id: artifact.id, opening: .versions)
      },
      comments: {
        ArtifactOpens.opened(host.id, artifact.id)
        opened = OpenedArtifact(hostId: host.id, id: artifact.id, opening: .comments)
      },
      rename: {
        newTitle = artifact.title
        renaming = ArtifactRef(hostId: host.id, id: artifact.id)
      },
      openSession: { openSession = SessionRef(hostId: host.id, sessionId: $0) },
      select: { enterSelection(preselecting: item.id) })
  }

  // MARK: - 批量选择与删除逻辑

  private func activeSelectedItems(in selectableItems: [Item]) -> [Item] {
    guard !selectedIds.isEmpty else { return [] }
    return selectableItems.filter { selectedIds.contains($0.id) }
  }

  private func enterSelection(preselecting id: String? = nil) {
    withAnimation(.snappy(duration: 0.2)) {
      selectedIds = id.map { [$0] } ?? []
      selecting = true
    }
    UISelectionFeedbackGenerator().selectionChanged()
  }

  private func exitSelection() {
    withAnimation(.snappy(duration: 0.2)) {
      selecting = false
      selectedIds.removeAll()
    }
  }

  private func toggleSelection(_ id: String) {
    withAnimation(.snappy(duration: 0.16)) {
      if selectedIds.contains(id) {
        selectedIds.remove(id)
      } else {
        selectedIds.insert(id)
      }
    }
    UISelectionFeedbackGenerator().selectionChanged()
  }

  private func toggleSelectAll(in selectableItems: [Item]) {
    let allIds = Set(selectableItems.map(\.id))
    let allChosen = !allIds.isEmpty && allIds.isSubset(of: selectedIds)
    withAnimation(.snappy(duration: 0.18)) {
      if allChosen {
        selectedIds.subtract(allIds)
      } else {
        selectedIds.formUnion(allIds)
      }
    }
    UISelectionFeedbackGenerator().selectionChanged()
  }

  @ViewBuilder private func groupSelectButton(for group: ProjectGroup) -> some View {
    let ids = Set(group.items.filter { !$0.copy }.map(\.id))
    if !ids.isEmpty {
      let allChosen = ids.isSubset(of: selectedIds)
      Button {
        withAnimation(.snappy(duration: 0.18)) {
          if allChosen {
            selectedIds.subtract(ids)
          } else {
            selectedIds.formUnion(ids)
          }
        }
        UISelectionFeedbackGenerator().selectionChanged()
      } label: {
        Text(allChosen ? "Deselect group" : "Select group")
      }
      .font(Typography.scaled(13, .medium, relativeTo: .footnote))
      .foregroundStyle(Palette.primaryInk)
      .buttonStyle(.borderless)
      .disabled(deletingBatch)
    }
  }

  private func deleteSelected(_ items: [Item]) {
    guard !items.isEmpty, !deletingBatch else { return }
    let targets = items.map { ($0.host, $0.artifact) }
    deletingBatch = true
    Task {
      let deleted = await model.deleteArtifacts(targets)
      deletingBatch = false
      exitSelection()
      guard !deleted.isEmpty else { return }
      UINotificationFeedbackGenerator().notificationOccurred(.success)
      let message: String =
        if deleted.count == 1, let only = deleted.first {
          String(localized: "Moved \u{201C}\(only.artifact.title)\u{201D} to Recently deleted")
        } else {
          String(counted: "Moved ^[\(deleted.count) artifact](inflect: true) to Recently deleted")
        }
      app.toast = Toast(message: message) {
        model.undeleteArtifacts(deleted)
      }
    }
  }

  @ViewBuilder private func notes(empty: Bool, allEmpty: Bool) -> some View {
    if empty {
      Group {
        if loading {
          ProgressView().padding(.top, 60)
        } else if !filter.trimmingCharacters(in: .whitespaces).isEmpty {
          ContentUnavailableView.search(text: filter).padding(.top, 40)
        } else if hosts.isEmpty {
          ContentUnavailableView(
            "No computer yet", image: .computer,
            description: Text("Artifacts show here once a computer is added.")
          )
          .padding(.top, 60)
        } else if scope != nil {
          footnote(Text("No artifacts in this project yet. Ask the agent for a report, a deck or a prototype."))
        } else if filtered {
          VStack(alignment: .leading, spacing: 0) {
            footnote(Text("No artifact matches these filters."))
            Button("Clear filters") { clearFilters() }
              .font(.footnote.weight(.medium))
              .padding(.horizontal, 24)
              .padding(.top, 8)
          }
        } else if let host = hosts.first, hosts.count == 1, !host.state.isConnected, allEmpty {
          footnote(Text("\(host.displayName) is offline. Its artifacts show here once it is back."))
        }
      }
      .frame(maxWidth: .infinity)
    }
    ForEach(offline.filter { model.copies[$0.id] != nil }) { host in
      if let readAt = model.copies[host.id]?.readAt {
        footnote(
          Text(
            "\(host.displayName) is offline: its artifacts are this iPhone's copy from \(Self.time(readAt)) and open once it is back. Published pages still open in Safari from their link."
          ))
      }
    }
    ForEach(connected.filter { model.failures[$0.id] != nil }) { host in
      footnote(Text("Couldn't read the artifacts on \(host.displayName): \(model.failures[host.id] ?? "")"))
        .foregroundStyle(Palette.danger)
    }
  }

  private func footnote(_ text: Text) -> some View {
    text
      .font(.footnote)
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 24)
      .padding(.top, 12)
  }

  private static func time(_ date: Date) -> String {
    Calendar.current.isDateInToday(date)
      ? date.formatted(date: .omitted, time: .shortened) : date.formatted(date: .abbreviated, time: .shortened)
  }

  private func rename(_ text: String) {
    guard let renaming, let host = app.host(renaming.hostId) else { return }
    let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty, title.count <= Artifacts.titleChars else {
      model.actionError = String(localized: "Use a title of 1 to 120 characters.")
      return
    }
    model.run { try await host.client.renameArtifact(renaming.id, title: title) }
  }
}

/// 产物页导航栏、Tab 顶栏与多选底部液态玻璃操作栏（收口为独立 ViewModifier 保持主视图浅层结构）。
private struct ArtifactsChrome: ViewModifier {
  let host: HostModel?
  let projectPath: String?
  /// How many there are, under the title.
  let counts: Text?
  /// The sliders carry a dot while they hold a filter.
  let narrowed: Bool
  let menu: (() -> [PopItem])?
  let canSelect: Bool
  let selecting: Bool
  let selectedCount: Int
  let allSelected: Bool
  let deleting: Bool
  let enterSelection: () -> Void
  let exitSelection: () -> Void
  let toggleSelectAll: () -> Void
  let requestDelete: () -> Void

  func body(content: Content) -> some View {
    let chromed = applyTopChrome(to: content)
    chromed
      .kettuAnchoredBottomBar {
        if selecting {
          ArtifactsSelectionBar(
            selectedCount: selectedCount,
            allSelected: allSelected,
            deleting: deleting,
            onToggleAll: toggleSelectAll,
            onDelete: requestDelete
          )
        }
      }
  }

  @ViewBuilder private func applyTopChrome(to content: Content) -> some View {
    if let host {
      content
        .panelPage(
          selecting ? selectionNavTitle : Text("Artifacts"),
          subtitle: selecting ? nil : projectPath.map(host.projectName)
        )
        .navigationBarBackButtonHidden(selecting)
        .toolbar {
          selectionToolbarItems
        }
    } else {
      content
        .deskGround()
        .kettuNavigationTitle(
          selecting ? selectionNavTitle : Text("Artifacts"), subtitle: selecting ? nil : counts, ground: Palette.desk
        )
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(selecting)
        .toolbar { selectionToolbarItems }
    }
  }

  private var selectionNavTitle: Text {
    selectedCount > 0 ? Text("\(selectedCount) selected") : Text("Select artifacts")
  }

  @ToolbarContentBuilder
  private var selectionToolbarItems: some ToolbarContent {
    if selecting {
      ToolbarItem(placement: .topBarLeading) {
        Button(allSelected ? "Deselect all" : "Select all", action: toggleSelectAll)
          .disabled(deleting)
      }
      ToolbarItem(placement: .topBarTrailing) {
        Button("Done", action: exitSelection)
          .fontWeight(.semibold)
          .disabled(deleting)
      }
    } else {
      if host != nil && canSelect {
        ToolbarItem(placement: .topBarTrailing) {
          Button("Select", action: enterSelection)
        }
      }
      if host == nil, let menu {
        ToolbarItem(placement: .topBarTrailing) {
          PopButton(items: menu) {
            Image(icon: .sliders)
              .overlay(alignment: .topTrailing) {
                if narrowed { Circle().fill(Palette.control).frame(width: 7, height: 7).offset(x: 3, y: -3) }
              }
          }
          .accessibilityLabel("Sort and filter")
        }
      }
    }
  }
}

/// 产物批量删除底部液态玻璃操作栏（对齐 `ArchivedSessionsView` 的悬浮玻璃胶囊规范）。
private struct ArtifactsSelectionBar: View {
  let selectedCount: Int
  let allSelected: Bool
  let deleting: Bool
  let onToggleAll: () -> Void
  let onDelete: () -> Void

  var body: some View {
    HStack(spacing: 8) {
      Group {
        if selectedCount > 0 {
          Text("\(selectedCount) selected")
            .foregroundStyle(Palette.ink)
            .monospacedDigit()
        } else {
          Text("Select artifacts")
            .foregroundStyle(Palette.ink3)
        }
      }
      .font(Typography.scaled(15, .semibold, relativeTo: .subheadline))
      .lineLimit(1)
      .frame(maxWidth: .infinity, alignment: .leading)

      Button(action: onToggleAll) {
        Text(allSelected ? "Deselect all" : "Select all")
      }
      .buttonStyle(.secondary(.regular, pill: true))
      .disabled(deleting)

      Button(action: onDelete) {
        HStack(spacing: 5) {
          if deleting {
            DotMatrix(phase: .chase, size: 13, tint: .white)
          } else {
            Image(icon: .trash)
          }
          Text("Delete")
        }
      }
      .buttonStyle(.danger(.regular, pill: true))
      .disabled(selectedCount == 0 || deleting)
    }
    .padding(.leading, 16)
    .padding(.trailing, 8)
    .frame(height: 58)
    .kettuGlass(in: Capsule(), fallback: .surface)
    .padding(.horizontal, 12)
    .padding(.top, 8)
    .padding(.bottom, 6)
  }
}

/// No artifact anywhere yet: what shows here, then the kinds to ask an agent for, each starting a
/// session with a first message for it.
private struct ArtifactsEmpty: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      DeskNote(Text("Reports, decks, pages and canvases your agents make show here, from every project."))
      DeskHeader(Text("Ask an agent for one"))
      DeskCard {
        ForEach([ArtifactKind.web, .canvas, .document, .slides, .sheet], id: \.self) { kind in
          Button {
            app.startNewSession(NewSessionTarget(draft: draft(kind)))
          } label: {
            DeskRow(Text(verbatim: kind.shortName), icon: kind.tileIcon, note: Text(line(kind)), noteLines: 2) {
              DeskChevron()
            }
          }
        }
      }
      .buttonStyle(DeskPressStyle())
    }
  }

  private func line(_ kind: ArtifactKind) -> LocalizedStringKey {
    switch kind {
    case .document: "A write-up, spec or notes, exports to Word"
    case .slides: "A deck to present, exports to PowerPoint"
    case .sheet: "A spreadsheet with formulas, exports to Excel"
    case .web: "A web page you can open and share"
    case .canvas: "Screens and flows side by side"
    }
  }

  /// The first message New session starts with, naming the kind.
  private func draft(_ kind: ArtifactKind) -> String {
    switch kind {
    case .document: String(localized: "Make a document artifact: ")
    case .slides: String(localized: "Make a slide deck artifact: ")
    case .sheet: String(localized: "Make a spreadsheet artifact: ")
    case .web: String(localized: "Make a web page artifact: ")
    case .canvas: String(localized: "Make a canvas artifact: ")
    }
  }
}

/// A card dims a little while it is pressed.
struct ArtifactPressStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.opacity(configuration.isPressed ? 0.85 : 1)
  }
}
