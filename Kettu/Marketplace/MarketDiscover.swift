import KettuKit
import SwiftUI

/// A unified item displayed on Discover across catalog MCP servers, catalog skills,
/// community listings and built-in official workflows.
enum DiscoverEntry: Identifiable, Hashable {
  case server(CatalogServer)
  case skill(CatalogSkill)
  case community(CommunityItem)
  case officialWorkflow(WorkflowEntry)

  var id: String {
    switch self {
    case .server(let server): "server:\(server.id)"
    case .skill(let skill): "skill:\(skill.id)"
    case .community(let item): "community:\(item.id)"
    case .officialWorkflow(let entry): "workflow:\(entry.id)"
    }
  }

  var filterKind: DiscoverFilter {
    switch self {
    case .server: .mcp
    case .skill: .skills
    case .officialWorkflow: .workflows
    case .community(let item):
      switch item.kind {
      case "agent-plugin", "plugin": .plugins
      case "skill": .skills
      case "workflow": .workflows
      case "theme": .themes
      default: .mcp
      }
    }
  }

  var kindDisplayName: String {
    switch filterKind {
    case .plugins: String(localized: "Plugin")
    case .skills: String(localized: "Skill")
    case .mcp: String(localized: "MCP server")
    case .workflows: String(localized: "Workflow")
    case .themes: String(localized: "Theme")
    case .all: ""
    }
  }

  var title: String {
    switch self {
    case .server(let server): server.shownTitle(locale: WorkflowLocale.code)
    case .skill(let skill): MarketText.title(skill.name)
    case .community(let item): item.shownName(locale: WorkflowLocale.code)
    case .officialWorkflow(let entry): entry.shownName
    }
  }

  var summary: String? {
    switch self {
    case .server(let server): server.shownDescription(locale: WorkflowLocale.code)
    case .skill(let skill): skill.description
    case .community(let item): item.shownDescription(locale: WorkflowLocale.code)
    case .officialWorkflow(let entry): entry.shownDescription
    }
  }

  var publisher: String {
    switch self {
    case .server(let server): server.publisher.isEmpty ? String(localized: "MCP Registry") : server.publisher
    case .skill(let skill): skill.publisher
    case .community(let item): item.official == true ? "Tutti" : "@\(item.handle)"
    case .officialWorkflow: "Tutti"
    }
  }

  var isOfficial: Bool {
    switch self {
    case .server(let server): server.official
    case .skill(let skill): skill.isOfficial
    case .community(let item): item.official == true
    case .officialWorkflow: true
    }
  }

  /// Non-official community install count text; nil for official items and registry entries.
  var communityInstallsText: String? {
    guard case .community(let item) = self, item.official != true, let count = item.installs, count > 0 else {
      return nil
    }
    return count < 1000
      ? String(localized: "\(count) installs")
      : String(localized: "\(count.formatted(.number.notation(.compactName))) installs")
  }

  var searchableText: String {
    switch self {
    case .server(let server):
      ([server.title, server.publisher, server.description, server.id, server.category] + (server.tags ?? []))
        .compactMap(\.self).joined(separator: " ").lowercased()
    case .skill(let skill):
      ([skill.name, MarketText.title(skill.name), skill.publisher, skill.description, skill.category]
        + (skill.tags ?? []))
        .compactMap(\.self).joined(separator: " ").lowercased()
    case .community(let item):
      ([item.name, item.slug, item.handle, item.description, item.category] + (item.tags ?? []) + (item.steps ?? []))
        .compactMap(\.self).joined(separator: " ").lowercased()
    case .officialWorkflow(let entry):
      [entry.shownName, entry.name, entry.shownDescription ?? "", entry.workflow?.stepChain ?? ""]
        .joined(separator: " ").lowercased()
    }
  }

  /// Normalized slug or key used to deduplicate official items across local and cloud sources.
  var dedupeKey: String {
    switch self {
    case .server(let server): "mcp:\(server.id.lowercased())"
    case .skill(let skill): "skill:\(skill.id.lowercased())"
    case .community(let item):
      item.kind == "workflow" ? "workflow:\(item.slug.lowercased())" : "community:\(item.id.lowercased())"
    case .officialWorkflow(let entry): "workflow:\(entry.id.lowercased())"
    }
  }
}

/// One Discover section grouped by use case or source.
struct DiscoverGroup: Identifiable {
  let id: String
  let title: String
  var entries: [DiscoverEntry]
}

/// Builds Discover use-case groups, type-filtered groups and search counts from real host data.
enum DiscoverCatalog {
  /// Returns all known Discover items across the host's catalogs and cloud directory.
  @MainActor static func allEntries(model: MarketplaceModel, library: WorkflowLibrary) -> [DiscoverEntry] {
    var result: [DiscoverEntry] = []
    var seen: Set<String> = []

    func append(_ entry: DiscoverEntry) {
      if seen.insert(entry.dedupeKey).inserted { result.append(entry) }
    }

    // Cloud community items for All scope (or currently active scope).
    let communityItems = combinedCommunityItems(model: model)
    for item in communityItems where item.kind != "plugin" {
      append(.community(item))
    }

    // Catalog MCP servers in catalog order.
    for section in model.catalog?.sections ?? [] {
      for server in section.items {
        append(.server(server))
      }
    }

    // Catalog skills.
    for skill in model.skills?.catalog ?? [] {
      append(.skill(skill))
    }

    // Built-in official workflows that aren't already listed from the community directory.
    for entry in library.entries where entry.group == .official {
      append(.officialWorkflow(entry))
    }

    return result
  }

  /// Returns combined community items loaded so far for the current query (or default browse).
  @MainActor static func combinedCommunityItems(model: MarketplaceModel) -> [CommunityItem] {
    let text = model.query.trimmingCharacters(in: .whitespaces)
    let normalizedQuery = text.isEmpty ? nil : String(text.prefix(100))
    let allScope = CommunityScope(kind: nil, query: normalizedQuery, category: nil, publisher: nil, sort: .popular)
    let activeScope = model.communityScope()
    var seen: Set<String> = []
    var items: [CommunityItem] = []

    for scope in [activeScope, allScope] {
      if let page = model.communityPages[scope] {
        for item in page.yours + page.items where seen.insert(item.id).inserted {
          items.append(item)
        }
      }
    }
    return items
  }

  /// Search results matched against the active query across all sources, including remote MCP registry hits.
  @MainActor static func searchMatches(model: MarketplaceModel, library: WorkflowLibrary) -> [DiscoverEntry] {
    let text = model.query.trimmingCharacters(in: .whitespaces)
    guard !text.isEmpty else { return [] }
    let needle = text.lowercased()
    var result: [DiscoverEntry] = []
    var seen: Set<String> = []

    func append(_ entry: DiscoverEntry) {
      if seen.insert(entry.dedupeKey).inserted { result.append(entry) }
    }

    // Community hits returned for the query.
    for item in combinedCommunityItems(model: model) where item.kind != "plugin" {
      let entry = DiscoverEntry.community(item)
      if entry.searchableText.contains(needle) { append(entry) }
    }

    // Remote MCP Registry search results when available (query >= 3 chars).
    if let remote = model.search, text.count >= 3 {
      for server in remote.items {
        append(.server(server))
      }
    } else {
      for section in model.catalog?.sections ?? [] {
        for server in section.items {
          let entry = DiscoverEntry.server(server)
          if entry.searchableText.contains(needle) { append(entry) }
        }
      }
    }

    // Catalog skills.
    for skill in model.skills?.catalog ?? [] {
      let entry = DiscoverEntry.skill(skill)
      if entry.searchableText.contains(needle) { append(entry) }
    }

    // Official workflows.
    for workflow in library.entries where workflow.group == .official {
      let entry = DiscoverEntry.officialWorkflow(workflow)
      if entry.searchableText.contains(needle) { append(entry) }
    }

    return result
  }

  /// Real match counts per Discover filter pill while searching.
  @MainActor static func searchCounts(model: MarketplaceModel, library: WorkflowLibrary) -> [DiscoverFilter: Int] {
    let hits = searchMatches(model: model, library: library)
    var counts: [DiscoverFilter: Int] = [.all: hits.count]
    for filter in DiscoverFilter.allCases where filter != .all {
      counts[filter] = hits.count { $0.filterKind == filter }
    }
    return counts
  }

  /// Use-case groups for Discover when not searching.
  @MainActor static func groups(model: MarketplaceModel, library: WorkflowLibrary, filter: DiscoverFilter)
    -> [DiscoverGroup]
  {
    switch filter {
    case .all:
      return useCaseGroups(model: model, library: library)
    case .workflows:
      return workflowGroups(model: model, library: library)
    case .plugins:
      return kindGroups(
        entries: allEntries(model: model, library: library).filter { $0.filterKind == .plugins },
        officialTitle: String(localized: "From Tutti"),
        communityTitle: String(localized: "From the community"))
    case .skills:
      return skillGroups(model: model)
    case .mcp:
      return mcpGroups(model: model)
    case .themes:
      return kindGroups(
        entries: allEntries(model: model, library: library).filter { $0.filterKind == .themes },
        officialTitle: String(localized: "From Tutti"),
        communityTitle: String(localized: "From the community"))
    }
  }

  @MainActor private static func useCaseGroups(model: MarketplaceModel, library: WorkflowLibrary) -> [DiscoverGroup] {
    let all = allEntries(model: model, library: library)
    guard !all.isEmpty else { return [] }

    let featuredServerIds = Set(
      model.catalog?.sections.first(where: { $0.id == "featured" })?.items.map(\.id) ?? [])
    var featured: [DiscoverEntry] = []
    var seenFeatured: Set<String> = []
    func addFeatured(_ entry: DiscoverEntry) {
      if seenFeatured.insert(entry.dedupeKey).inserted { featured.append(entry) }
    }

    // Interleave official featured servers, Kettu official plugins/workflows and official skills.
    let featuredServers = all.filter {
      if case .server(let server) = $0 { return featuredServerIds.contains(server.id) }
      return false
    }
    let officialCommunity = all.filter {
      if case .community(let item) = $0 { return item.official == true }
      return false
    }
    let officialSkills = all.filter {
      if case .skill(let skill) = $0 { return skill.isOfficial }
      return false
    }
    let officialWorkflows = all.filter {
      if case .officialWorkflow = $0 { return true }
      return false
    }

    let maxRounds = max(featuredServers.count, officialCommunity.count, officialSkills.count, officialWorkflows.count)
    for idx in 0..<maxRounds {
      if idx < featuredServers.count { addFeatured(featuredServers[idx]) }
      if idx < officialSkills.count { addFeatured(officialSkills[idx]) }
      if idx < officialCommunity.count { addFeatured(officialCommunity[idx]) }
      if idx < officialWorkflows.count { addFeatured(officialWorkflows[idx]) }
    }

    var development: [DiscoverEntry] = []
    var design: [DiscoverEntry] = []
    var docsAndData: [DiscoverEntry] = []
    var botsAndAlerts: [DiscoverEntry] = []
    var community: [DiscoverEntry] = []

    let sectionOfServer: [String: String] = {
      var map: [String: String] = [:]
      for section in model.catalog?.sections ?? [] where section.id != "featured" {
        for item in section.items where map[item.id] == nil { map[item.id] = section.id }
      }
      return map
    }()

    for entry in all {
      let bucket = useCaseBucket(for: entry, serverSection: sectionOfServer)
      switch bucket {
      case .development: development.append(entry)
      case .design: design.append(entry)
      case .docsAndData: docsAndData.append(entry)
      case .botsAndAlerts: botsAndAlerts.append(entry)
      case .community: community.append(entry)
      }
    }

    var groups: [DiscoverGroup] = []
    if !featured.isEmpty {
      groups.append(
        DiscoverGroup(
          id: "featured",
          title: String(localized: "Featured"),
          entries: featured))
    }
    if !development.isEmpty {
      groups.append(
        DiscoverGroup(
          id: "development",
          title: String(localized: "Development"),
          entries: development))
    }
    if !design.isEmpty {
      groups.append(
        DiscoverGroup(
          id: "design",
          title: String(localized: "Design"),
          entries: design))
    }
    if !docsAndData.isEmpty {
      groups.append(
        DiscoverGroup(
          id: "docs-data",
          title: String(localized: "Documents and data"),
          entries: docsAndData))
    }
    if !botsAndAlerts.isEmpty {
      groups.append(
        DiscoverGroup(
          id: "bots-alerts",
          title: String(localized: "Bots and alerts"),
          entries: botsAndAlerts))
    }
    if !community.isEmpty {
      groups.append(
        DiscoverGroup(
          id: "community",
          title: String(localized: "From the community"),
          entries: community))
    }
    return groups
  }

  private enum UseCaseBucket { case development, design, docsAndData, botsAndAlerts, community }

  private static func useCaseBucket(for entry: DiscoverEntry, serverSection: [String: String]) -> UseCaseBucket {
    // Non-official community items go to "From the community" unless clearly matching bots/alerts.
    if case .community(let item) = entry, item.official != true {
      if matchesAny(
        entry.searchableText, keywords: ["bot", "slack", "telegram", "discord", "feishu", "alert", "pagerduty"])
      {
        return .botsAndAlerts
      }
      return .community
    }

    if case .server(let server) = entry {
      switch serverSection[server.id] ?? server.category?.lowercased() {
      case "design": return .design
      case "data", "productivity", "docs", "documents": return .docsAndData
      case "bots", "alerts", "monitoring", "communication": return .botsAndAlerts
      case "development", "developer", "code": return .development
      default: break
      }
    }

    let text = entry.searchableText
    if matchesAny(
      text,
      keywords: [
        "bot", "slack", "telegram", "discord", "feishu", "whatsapp", "alert", "sentry", "pagerduty", "incident",
        "monitor",
      ])
    {
      return .botsAndAlerts
    }
    if matchesAny(
      text, keywords: ["figma", "design", "canvas", "theme", "brand", "ui ", "frontend", "art", "gif", "css"])
    {
      return .design
    }
    if matchesAny(
      text,
      keywords: [
        "pdf", "docx", "xlsx", "pptx", "notion", "postgres", "sql", "database", "data", "spreadsheet", "slides",
        "document", "notes", "wiki", "docs",
      ])
    {
      return .docsAndData
    }
    if matchesAny(
      text,
      keywords: [
        "github", "gitlab", "linear", "playwright", "xcode", "code", "commit", "review", "bug", "feature", "test",
        "mcp", "skill", "deploy", "ci", "pull request", "dev",
      ])
    {
      return .development
    }
    return .community
  }

  private static func matchesAny(_ text: String, keywords: [String]) -> Bool {
    keywords.contains { text.contains($0) }
  }

  @MainActor private static func workflowGroups(model: MarketplaceModel, library: WorkflowLibrary) -> [DiscoverGroup] {
    let entries = allEntries(model: model, library: library).filter { $0.filterKind == .workflows }
    return kindGroups(
      entries: entries,
      officialTitle: String(localized: "From Tutti"),
      communityTitle: String(localized: "From the community"))
  }

  @MainActor private static func kindGroups(
    entries: [DiscoverEntry], officialTitle: String, communityTitle: String
  ) -> [DiscoverGroup] {
    let official = entries.filter(\.isOfficial)
    let community = entries.filter { !$0.isOfficial }
    var groups: [DiscoverGroup] = []
    if !official.isEmpty {
      groups.append(DiscoverGroup(id: "official", title: officialTitle, entries: official))
    }
    if !community.isEmpty {
      groups.append(
        DiscoverGroup(
          id: "community",
          title: communityTitle,
          entries: community))
    }
    return groups
  }

  @MainActor private static func skillGroups(model: MarketplaceModel) -> [DiscoverGroup] {
    var official: [DiscoverEntry] = []
    var community: [DiscoverEntry] = []
    var seen: Set<String> = []
    for skill in model.skills?.catalog ?? [] {
      let entry = DiscoverEntry.skill(skill)
      if seen.insert(entry.dedupeKey).inserted {
        if entry.isOfficial { official.append(entry) } else { community.append(entry) }
      }
    }
    for item in combinedCommunityItems(model: model) where item.kind == "skill" {
      let entry = DiscoverEntry.community(item)
      if seen.insert(entry.dedupeKey).inserted {
        if entry.isOfficial { official.append(entry) } else { community.append(entry) }
      }
    }
    var groups: [DiscoverGroup] = []
    if !official.isEmpty {
      groups.append(
        DiscoverGroup(id: "skills-official", title: String(localized: "Official skills"), entries: official))
    }
    if !community.isEmpty {
      groups.append(
        DiscoverGroup(
          id: "skills-community",
          title: String(localized: "From the community"),
          entries: community))
    }
    return groups
  }

  @MainActor private static func mcpGroups(model: MarketplaceModel) -> [DiscoverGroup] {
    var groups: [DiscoverGroup] = []
    for section in model.catalog?.sections ?? [] where !section.items.isEmpty {
      let title: String =
        switch section.id {
        case "featured": String(localized: "Featured")
        case "development": String(localized: "Development")
        case "design": String(localized: "Design")
        case "data", "productivity": String(localized: "Documents and data")
        case "cloud": String(localized: "Cloud and monitoring")
        case "search": String(localized: "Search and web")
        default: String(localized: "More servers")
        }
      let entries = section.items.map(DiscoverEntry.server)
      // Sections that go by one title here, such as those this version has no name for, are one group.
      if let same = groups.firstIndex(where: { $0.title == title }) {
        groups[same].entries += entries
      } else {
        groups.append(DiscoverGroup(id: "mcp-\(section.id)", title: title, entries: entries))
      }
    }
    let communityServers = combinedCommunityItems(model: model)
      .filter { $0.kind == "mcp-server" }
      .map(DiscoverEntry.community)
    if !communityServers.isEmpty {
      groups.append(
        DiscoverGroup(
          id: "mcp-community",
          title: String(localized: "From the community"),
          entries: communityServers))
    }
    return groups
  }
}

// MARK: Discover views

/// Discover: groups by use while browsing, or what matches with a way to add by hand while searching.
struct MarketDiscoverBody: View {
  let model: MarketplaceModel
  let library: WorkflowLibrary
  @Binding var open: MarketOpen?

  private var query: String { model.query.trimmingCharacters(in: .whitespaces) }

  var body: some View {
    if model.discoverFilter == .plugins, !model.kettuPlugins.supported {
      Section { MarketNote(text: Text(verbatim: PluginsUnavailable.message)).padding(.top, 4) }
    } else if !query.isEmpty {
      results
    } else {
      browse
    }
  }

  @ViewBuilder private var browse: some View {
    let groups = DiscoverCatalog.groups(model: model, library: library, filter: model.discoverFilter)
    let scope = model.communityScope()
    let community = model.communityPages[scope]
    let communityError = community?.loading == true ? nil : community?.error
    if let note = sourceNote {
      Section { MarketNote(text: Text(note)).padding(.top, 4) }
    }
    if let error = communityError, !error.isEmpty {
      communityErrorSection(error, scope: scope)
    }
    if groups.isEmpty {
      if communityError?.isEmpty != false {
        Section {
          if loading || community?.loading == true || community?.read != true {
            FormLoadingRow().padding(.vertical, 40).formBareRow()
          } else {
            ContentUnavailableView("Nothing here yet", image: .search, description: Text(nothing)).formBareRow()
          }
        }
      }
    } else {
      ForEach(groups) {
        DiscoverGroupSection(model: model, group: $0, hideKind: model.discoverFilter != .all, open: $open)
      }
      if model.discoverFilter != .all { DiscoverMore(model: model) }
    }
  }

  @ViewBuilder private var results: some View {
    let all = DiscoverCatalog.searchMatches(model: model, library: library)
    let hits = model.discoverFilter == .all ? all : all.filter { $0.filterKind == model.discoverFilter }
    let scope = model.communityScope()
    let community = model.communityPages[scope]
    let communityError = community?.loading == true ? nil : community?.error
    if let error = communityError, !error.isEmpty {
      communityErrorSection(error, scope: scope)
    }
    if hits.isEmpty {
      if model.searching || community?.loading == true {
        Section { FormLoadingRow().padding(.vertical, 28).formBareRow() }
      } else if communityError?.isEmpty != false {
        Section {
          ContentUnavailableView(
            "Nothing found", image: .search, description: Text("Nothing matches “\(query)”.")
          )
          .formBareRow()
        }
      }
    } else {
      Section {
        ForEach(hits) {
          DiscoverEntryLink(model: model, entry: $0, hideKind: model.discoverFilter != .all, open: $open)
        }
      } header: {
        CountedHeader(title: Text("Results"), count: hits.count)
      }
      DiscoverMore(model: model)
    }
    Section {
      byHand(Text("Add an MCP server by its address"), MarketTileArt.server, .addServer)
      byHand(Text("Add from a GitHub repository"), .github, .addFromGitHub)
      byHand(Text("Add from a folder"), .folder, .skillFolder)
    } header: {
      Text("Not what you were looking for?")
    }
  }

  private func communityErrorSection(_ error: String, scope: CommunityScope) -> some View {
    Section {
      Text("Couldn't read the Tutti Marketplace: \(error)")
        .font(Typography.scaled(14, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
      Button("Try again") {
        Task {
          await model.loadCommunity(scope, refresh: true)
          if scope.kind != nil {
            let all = CommunityScope(kind: nil, query: scope.query, category: nil, publisher: nil, sort: .popular)
            await model.loadCommunity(all, refresh: true)
          }
        }
      }
    }
  }

  private func byHand(_ title: Text, _ icon: ImageResource, _ sheet: MarketSheet) -> some View {
    Button {
      open = MarketOpen(model: model, sheet: sheet)
    } label: {
      Label {
        title
      } icon: {
        Image(icon: icon)
      }
    }
    .foregroundStyle(Palette.ink)
  }

  private var loading: Bool {
    (model.catalog == nil && model.catalogError == nil) || (model.skills == nil && model.skillsError == nil)
      || model.searching
  }

  private var nothing: String {
    switch model.discoverFilter {
    case .plugins:
      String(localized: "A Tutti plugin works on every agent you run. Add one from GitHub or a folder with +.")
    case .themes: String(localized: "No themes are listed yet. You can import a theme file from Installed, Themes.")
    default: String(localized: "Nothing is listed here yet.")
    }
  }

  private var sourceNote: String? {
    let notes = [
      model.catalogError.map { String(localized: "Couldn't reach the MCP Registry: \($0)") },
      model.catalog?.error.map { _ in
        String(localized: "The MCP Registry couldn't be reached, so the catalog may be out of date.")
      },
      model.skillsError.map { String(localized: "Couldn't read the skills catalog: \($0)") },
    ]
    let found = notes.compactMap(\.self)
    return found.isEmpty ? nil : found.joined(separator: " ")
  }
}

/// A group's first few, with the way to the rest.
private struct DiscoverGroupSection: View {
  let model: MarketplaceModel
  let group: DiscoverGroup
  let hideKind: Bool
  @Binding var open: MarketOpen?

  private static let shown = 3

  var body: some View {
    let more = group.entries.count > Self.shown + 1
    Section {
      ForEach(more ? Array(group.entries.prefix(Self.shown)) : group.entries) {
        DiscoverEntryLink(model: model, entry: $0, hideKind: hideKind, open: $open)
      }
    } header: {
      HStack(spacing: 8) {
        Text(verbatim: group.title)
        Spacer(minLength: 8)
        if more {
          NavigationLink {
            MarketDiscoverGroupPage(model: model, group: group, hideKind: hideKind)
          } label: {
            Text("See all \(group.entries.count)").foregroundStyle(Palette.primaryInk).contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel(Text("See all \(group.entries.count) in \(group.title)"))
        }
      }
    }
  }
}

/// The directory's next page, read as the end of what was read comes into view.
private struct DiscoverMore: View {
  let model: MarketplaceModel

  var body: some View {
    let scope = model.communityScope()
    if let pages = model.communityPages[scope], let next = pages.next {
      Section {
        if let error = pages.moreError {
          Button {
            Task { await model.loadMoreCommunity(scope) }
          } label: {
            VStack(alignment: .leading, spacing: 2) {
              Text("Try again").foregroundStyle(Palette.primaryInk)
              Text("Couldn't read more: \(error)")
                .font(Typography.scaled(13.5, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
            }
          }
        } else {
          FormLoadingRow().padding(.vertical, 16).formBareRow()
            .task(id: next) { await model.loadMoreCommunity(scope) }
        }
      }
    }
  }
}

/// A whole Discover group.
struct MarketDiscoverGroupPage: View {
  let model: MarketplaceModel
  let group: DiscoverGroup
  let hideKind: Bool
  @State private var open: MarketOpen?

  var body: some View {
    // Its entries grow as more of the directory is read.
    let now = DiscoverCatalog.groups(
      model: model, library: WorkflowLibrary.of(model.host), filter: model.discoverFilter
    ).first { $0.id == group.id }
    Form {
      Section {
        ForEach((now ?? group).entries) {
          DiscoverEntryLink(model: model, entry: $0, hideKind: hideKind, open: $open)
        }
      }
      DiscoverMore(model: model)
    }
    .formPage(Text(verbatim: group.title))
    .modifier(MarketSheetPresenter(open: $open))
    .marketToasts(quiet: open != nil)
    .marketPlacesFollowed()
  }
}

/// One Discover row, with its page behind it.
struct DiscoverEntryLink: View {
  let model: MarketplaceModel
  let entry: DiscoverEntry
  let hideKind: Bool
  @Binding var open: MarketOpen?

  var body: some View {
    if case .community(let item) = entry, item.kind == "theme" {
      ThemeDiscoverRow(model: model, item: item, hideKind: hideKind)
    } else {
      RowLink {
        destination
      } label: {
        MarketDiscoverRow(
          art: art, title: entry.title, installsText: entry.communityInstallsText, description: entry.summary,
          publisher: entry.publisher, kindLabel: hideKind ? nil : entry.kindDisplayName
        ) {
          DiscoverEntryAction(model: model, entry: entry, open: $open)
        }
      }
      .marketRowInsets()
      .task {
        if case .server(let server) = entry, let url = model.siteURL(.server(server)) {
          await SiteIcons.shared.load([url])
        }
      }
    }
  }

  @ViewBuilder private var destination: some View {
    switch entry {
    case .server(let server): MarketItemPage(model: model, item: .server(server))
    case .skill(let skill): MarketItemPage(model: model, item: .skill(skill))
    case .community(let item): CommunityItemPage(model: model, listingId: item.id, name: entry.title)
    case .officialWorkflow(let workflow): WorkflowPage(host: model.host, workflowId: workflow.id)
    }
  }

  private var art: MarketTileArt {
    switch entry {
    case .server(let server): model.art(.server(server))
    case .skill(let skill): model.art(.skill(skill))
    case .community(let item): .community(kind: item.kind, slug: item.slug, name: entry.title, icon: item.icon)
    case .officialWorkflow(let workflow):
      .glyph(MarketTileArt.workflowIcon(workflow.name))
    }
  }
}

/// What ends a Discover row: Install, Update, or that some computer has it.
private struct DiscoverEntryAction: View {
  let model: MarketplaceModel
  let entry: DiscoverEntry
  @Binding var open: MarketOpen?
  @Environment(AppModel.self) private var app
  @State private var reading = false

  var body: some View {
    switch entry {
    case .server(let server): MarketThingAction(lead: model, thing: .server(server), open: $open)
    case .skill(let skill): MarketThingAction(lead: model, thing: .skill(skill), open: $open)
    case .community(let item): community(item)
    case .officialWorkflow: MarketInstalledLabel()
    }
  }

  @ViewBuilder private func community(_ item: CommunityItem) -> some View {
    let models = app.hosts.map(MarketplaceModel.of)
    let stale = models.filter {
      $0.host.state.isConnected && item.kind != "mcp-server" && $0.communityUpdate(item.id, kind: item.kind) != nil
    }
    let busy = reading || models.contains { working($0, item) }
    if !stale.isEmpty {
      MarketPillButton(title: "Update", busy: busy) {
        for model in stale { Task { await update(item, on: model) } }
      }
    } else if models.contains(where: { $0.installedHere(item.id, kind: item.kind) }) {
      MarketInstalledLabel()
    } else {
      MarketPillButton(title: "Install", busy: busy) { install(item, on: models) }
    }
  }

  private func working(_ model: MarketplaceModel, _ item: CommunityItem) -> Bool {
    let kept = CommunityIds.kept(item.id)
    return model.busy.contains("community:\(item.id)") || model.busy.contains("skill:\(kept)")
      || model.busy.contains(kept)
  }

  private func install(_ item: CommunityItem, on models: [MarketplaceModel]) {
    let show: (MarketSheet) -> Void = { open = MarketOpen(model: model, sheet: $0) }
    switch item.kind {
    case "skill": MarketThing.listedSkill(id: item.id, name: entry.title).start(lead: model, on: models, open: show)
    case "workflow": MarketThing.workflow(id: item.id, name: entry.title).start(lead: model, on: models, open: show)
    case "agent-plugin": show(.pluginInstall(.kettu(id: item.id), title: entry.title))
    default:
      // Its listing says how it runs and what it asks for.
      reading = true
      Task {
        await model.loadListing(item.id)
        reading = false
        guard case .read(.listed(_, let server?, _))? = model.listings[item.id] else {
          model.toast = MarketToast(text: String(localized: "Couldn't read \(entry.title). Try again."), ok: false)
          return
        }
        MarketThing.server(server).start(lead: model, on: models, open: show)
      }
    }
  }

  private func update(_ item: CommunityItem, on model: MarketplaceModel) async {
    switch item.kind {
    case "skill": if let kept = model.keptCommunitySkill(item.id) { await model.updateCommunitySkill(kept) }
    case "workflow": _ = await model.addCommunityWorkflow(item.id, name: entry.title, update: true, approve: true)
    case "agent-plugin":
      if let plugin = model.kettuPlugins.plugin(ofListing: item.id) { await model.checkPluginUpdate(plugin) }
    default: break
    }
  }
}
