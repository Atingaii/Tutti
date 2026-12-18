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
  var subtitle: String? = nil
  let entries: [DiscoverEntry]
  var isFeatured = false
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
          subtitle: String(localized: "Picked by the Tutti team this week"),
          entries: featured,
          isFeatured: true))
    }
    if !development.isEmpty {
      groups.append(
        DiscoverGroup(
          id: "development",
          title: String(localized: "Development"),
          subtitle: String(localized: "Code, pull requests, issues, and testing"),
          entries: development))
    }
    if !design.isEmpty {
      groups.append(
        DiscoverGroup(
          id: "design",
          title: String(localized: "Design"),
          subtitle: String(localized: "Interfaces, prototypes, and visual assets"),
          entries: design))
    }
    if !docsAndData.isEmpty {
      groups.append(
        DiscoverGroup(
          id: "docs-data",
          title: String(localized: "Documents and data"),
          subtitle: String(localized: "Docs, spreadsheets, databases, and notes"),
          entries: docsAndData))
    }
    if !botsAndAlerts.isEmpty {
      groups.append(
        DiscoverGroup(
          id: "bots-alerts",
          title: String(localized: "Bots and alerts"),
          subtitle: String(localized: "Reach your Bots from the chat apps you already use"),
          entries: botsAndAlerts))
    }
    if !community.isEmpty {
      groups.append(
        DiscoverGroup(
          id: "community",
          title: String(localized: "From the community"),
          subtitle: String(localized: "Published by people who use Tutti"),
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
          subtitle: String(localized: "Published by people who use Tutti"),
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
          subtitle: String(localized: "Published by people who use Tutti"),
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
        default: String(localized: "More servers")
        }
      let subtitle: String? =
        switch section.id {
        case "featured": String(localized: "Picked by the Tutti team this week")
        case "development": String(localized: "Code, pull requests, issues, and testing")
        case "design": String(localized: "Interfaces, prototypes, and visual assets")
        case "data", "productivity": String(localized: "Docs, spreadsheets, databases, and notes")
        default: nil
        }
      groups.append(
        DiscoverGroup(
          id: "mcp-\(section.id)",
          title: title,
          subtitle: subtitle,
          entries: section.items.map(DiscoverEntry.server),
          isFeatured: section.id == "featured"))
    }
    let communityServers = combinedCommunityItems(model: model)
      .filter { $0.kind == "mcp-server" }
      .map(DiscoverEntry.community)
    if !communityServers.isEmpty {
      groups.append(
        DiscoverGroup(
          id: "mcp-community",
          title: String(localized: "From the community"),
          subtitle: String(localized: "Published by people who use Tutti"),
          entries: communityServers))
    }
    return groups
  }
}

// MARK: Discover views

/// Main Discover body: use-case groups while browsing, or filtered matches with manual fallback while searching.
struct MarketDiscoverBody: View {
  let model: MarketplaceModel
  let library: WorkflowLibrary
  @Binding var sheet: MarketSheet?

  private static let previewLimit = 4

  private var trimmedQuery: String {
    model.query.trimmingCharacters(in: .whitespaces)
  }

  var body: some View {
    if model.discoverFilter == .plugins, !model.kettuPlugins.supported {
      Section {
        MarketNote(text: Text(verbatim: PluginsUnavailable.message)).padding(.top, 4)
      }
    } else if !trimmedQuery.isEmpty {
      searchBody
    } else {
      browseBody
    }
  }

  @ViewBuilder private var browseBody: some View {
    let groups = DiscoverCatalog.groups(model: model, library: library, filter: model.discoverFilter)
    let scope = model.communityScope()
    let community = model.communityPages[scope]

    if let note = sourceNote {
      Section {
        MarketNote(text: Text(note)).padding(.top, 4)
      }
    }

    if model.discoverFilter == .workflows {
      Section {
        Text("Multi-step tasks that run across your agents and stop for you at the steps you choose.")
          .font(Typography.scaled(13.5, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 16)
          .formBareRow()
      }
    }

    if groups.isEmpty {
      Section {
        if isLoading || community?.read != true {
          FormLoadingRow().padding(.vertical, 40).formBareRow()
        } else {
          ContentUnavailableView(
            "Nothing here yet", image: .search,
            description: Text(emptyDescription)
          )
          .formBareRow()
        }
      }
    } else {
      ForEach(groups) { group in
        DiscoverGroupSection(
          model: model, group: group, hideKind: model.discoverFilter != .all,
          previewLimit: Self.previewLimit, sheet: $sheet)
      }
    }
  }

  @ViewBuilder private var searchBody: some View {
    let allHits = DiscoverCatalog.searchMatches(model: model, library: library)
    let hits =
      model.discoverFilter == .all ? allHits : allHits.filter { $0.filterKind == model.discoverFilter }

    if hits.isEmpty {
      Section {
        if model.searching {
          FormLoadingRow().padding(.vertical, 28).formBareRow()
        } else {
          ContentUnavailableView(
            "Nothing found", image: .search,
            description: Text("Nothing matches “\(trimmedQuery)”.")
          )
          .formBareRow()
        }
      }
    } else {
      Section {
        ForEach(hits) { entry in
          DiscoverEntryLink(model: model, entry: entry, hideKind: model.discoverFilter != .all, sheet: $sheet)
        }
      } header: {
        MarketGroupHeader(title: Text("Results"), count: hits.count) { EmptyView() }
      }
    }

    DiscoverManualFallbackSection(host: model.host, sheet: $sheet)
  }

  private var isLoading: Bool {
    (model.catalog == nil && model.catalogError == nil) || (model.skills == nil && model.skillsError == nil)
      || model.searching
  }

  private var emptyDescription: String {
    if model.discoverFilter == .plugins {
      return String(localized: "A Tutti plugin works on every agent you run. Add one from GitHub or a folder with +.")
    }
    if model.discoverFilter == .themes {
      return String(localized: "No themes are listed yet. You can also import a theme file from Installed > Themes.")
    }
    return String(localized: "Nothing is listed here yet.")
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

/// One Discover group section with optional `See all >` navigation to the full list.
private struct DiscoverGroupSection: View {
  let model: MarketplaceModel
  let group: DiscoverGroup
  let hideKind: Bool
  let previewLimit: Int
  @Binding var sheet: MarketSheet?

  var body: some View {
    let showSeeAll = group.entries.count > previewLimit + 1
    let visible = showSeeAll ? Array(group.entries.prefix(previewLimit)) : group.entries
    Section {
      ForEach(visible) { entry in
        DiscoverEntryLink(model: model, entry: entry, hideKind: hideKind, sheet: $sheet)
      }
    } header: {
      MarketGroupHeader(
        title: Text(verbatim: group.title),
        count: group.isFeatured ? nil : group.entries.count,
        subtitle: group.subtitle.map { Text(verbatim: $0) }
      ) {
        if showSeeAll {
          NavigationLink {
            MarketDiscoverGroupPage(model: model, group: group, hideKind: hideKind)
          } label: {
            HStack(spacing: 2) {
              Text("See all")
              Image(icon: .chevronRight).font(Typography.icon(13, .semibold))
            }
            .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
            .foregroundStyle(Palette.control)
            .textCase(nil)
          }
          .buttonStyle(.plain)
        }
      }
    }
  }
}

/// Full list page reached via `See all >` on any Discover group.
struct MarketDiscoverGroupPage: View {
  let model: MarketplaceModel
  let group: DiscoverGroup
  let hideKind: Bool
  @State private var sheet: MarketSheet?
  @State private var nextSheet: MarketSheet?

  var body: some View {
    Form {
      Section {
        ForEach(group.entries) { entry in
          DiscoverEntryLink(model: model, entry: entry, hideKind: hideKind, sheet: $sheet)
        }
      }
    }
    .deskForm()
    .navigationTitle(Text(verbatim: group.title))
    .navigationBarTitleDisplayMode(.inline)
    .sheet(item: $sheet) {
      if let next = nextSheet {
        nextSheet = nil
        sheet = next
      }
    } content: {
      MarketSheetView(model: model, sheet: $0) { nextSheet = $0 }
    }
    .overlay(alignment: .bottom) {
      if let toast = model.toast, sheet == nil {
        MarketToastView(toast: toast) { model.toast = nil }
          .padding(.bottom, 8)
          .transition(.move(edge: .bottom).combined(with: .opacity))
          .id(toast.id)
      }
    }
    .animation(.snappy, value: model.toast)
  }
}

/// Bottom fallback card shown during search when the user wants to add an item manually.
private struct DiscoverManualFallbackSection: View {
  let host: HostModel
  @Binding var sheet: MarketSheet?

  var body: some View {
    Section {
      VStack(alignment: .leading, spacing: 8) {
        Text("Not what you were looking for?")
          .font(Typography.scaled(15, .semibold, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
        Text("You can add any MCP server by its address or command, or a skill from a GitHub repository.")
          .font(Typography.scaled(13.5, relativeTo: .footnote))
          .foregroundStyle(Palette.ink2)
          .fixedSize(horizontal: false, vertical: true)
        Menu {
          Button {
            sheet = .addServer
          } label: {
            Label("An MCP server", image: MarketTileArt.server)
          }
          Button {
            sheet = .addSkill
          } label: {
            Label("A skill from GitHub", image: .github)
          }
          Button {
            sheet = .addPlugin
          } label: {
            Label("A plugin from GitHub", image: MarketTileArt.plugin)
          }
          Button {
            sheet = .addWorkflow
          } label: {
            Label("A workflow from GitHub", image: MarketTileArt.workflow)
          }
          Divider()
          Button {
            sheet = .skillFolder
          } label: {
            Label("From a folder on \(host.displayName)", image: .folder)
          }
        } label: {
          Text("Add manually…")
            .font(Typography.scaled(14, .semibold, relativeTo: .subheadline))
            .foregroundStyle(Palette.control)
            .padding(.horizontal, 14)
            .frame(minHeight: 34)
            .background(Palette.subtle, in: Capsule())
        }
        .menuOrder(.fixed)
        .padding(.top, 2)
      }
      .padding(.vertical, 6)
    }
  }
}

/// Navigation row for a single `DiscoverEntry`, opening its unified item page.
struct DiscoverEntryLink: View {
  let model: MarketplaceModel
  let entry: DiscoverEntry
  let hideKind: Bool
  @Binding var sheet: MarketSheet?

  var body: some View {
    if case .community(let item) = entry, item.kind == "theme" {
      ThemeDiscoverRow(model: model, item: item, hideKind: hideKind)
    } else {
      NavigationLink {
        destination
      } label: {
        MarketDiscoverRow(
          art: tileArt,
          title: entry.title,
          verified: entry.isOfficial,
          installsText: entry.communityInstallsText,
          description: entry.summary,
          publisher: entry.publisher,
          kindLabel: hideKind ? nil : entry.kindDisplayName
        ) {
          DiscoverEntryAction(model: model, entry: entry, sheet: $sheet)
        }
      }
      .navigationLinkIndicatorVisibility(.hidden)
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
    case .server(let server):
      MarketItemPage(model: model, item: .server(server))
    case .skill(let skill):
      MarketItemPage(model: model, item: .skill(skill))
    case .community(let item):
      CommunityItemPage(model: model, listingId: item.id, name: entry.title)
    case .officialWorkflow(let workflow):
      WorkflowPage(host: model.host, workflowId: workflow.id)
    }
  }

  private var tileArt: MarketTileArt {
    switch entry {
    case .server(let server): model.art(.server(server))
    case .skill(let skill): model.art(.skill(skill))
    case .community(let item):
      .community(kind: item.kind, slug: item.slug, name: entry.title, icon: item.icon)
    case .officialWorkflow(let workflow):
      .tinted(MarketTileArt.workflowIcon(workflow.name), MarketHue.of(workflow.id))
    }
  }
}

/// Trailing button on a Discover row: one-tap install when no sign-in or input is needed,
/// install sheet when sign-in or configuration is required, or quiet `✓ Installed`.
struct DiscoverEntryAction: View {
  let model: MarketplaceModel
  let entry: DiscoverEntry
  @Binding var sheet: MarketSheet?

  var body: some View {
    switch entry {
    case .server(let server):
      serverAction(server)
    case .skill(let skill):
      skillAction(skill)
    case .community(let item):
      communityAction(item)
    case .officialWorkflow:
      MarketInstalledLabel()
    }
  }

  @ViewBuilder private func serverAction(_ server: CatalogServer) -> some View {
    if model.keptServer(matching: server) != nil {
      MarketInstalledLabel()
    } else {
      MarketPillButton(title: "Install", busy: model.busy.contains(server.id)) {
        if server.spec.oauthFlow != nil || !server.spec.inputs.isEmpty {
          sheet = .install(server)
        } else {
          Task {
            let ok = await model.installServer(server, agents: .all, values: [:]) {
              if let kept = model.keptServer(matching: server) {
                sheet = .serverAgents(kept)
              }
            }
            if ok { await model.loadCommunityInstalled(refresh: true) }
          }
        }
      }
    }
  }

  @ViewBuilder private func skillAction(_ skill: CatalogSkill) -> some View {
    if model.keptSkill(skill.id) != nil {
      MarketInstalledLabel()
    } else {
      let key = "skill:\(skill.id)"
      MarketPillButton(title: "Install", busy: model.busy.contains(key)) {
        Task {
          await model.installSkill(.catalog(id: skill.id), agents: .all, key: key) {
            if let kept = model.keptSkill(skill.id) {
              sheet = .skillAgents(kept)
            }
          }
        }
      }
    }
  }

  @ViewBuilder private func communityAction(_ item: CommunityItem) -> some View {
    let isBusy =
      model.busy.contains("community:\(item.id)") || model.busy.contains("skill:\(CommunityIds.kept(item.id))")
      || model.busy.contains(CommunityIds.kept(item.id))
    if model.installedHere(item.id, kind: item.kind) {
      if item.kind != "mcp-server", model.communityUpdate(item.id, kind: item.kind) != nil {
        MarketPillButton(title: "Update", busy: isBusy) {
          Task { await updateCommunity(item) }
        }
      } else {
        MarketInstalledLabel()
      }
    } else {
      switch item.kind {
      case "skill":
        MarketPillButton(title: "Install", busy: isBusy) {
          Task {
            await model.installCommunitySkill(item.id, agents: .all) {
              if let kept = model.keptCommunitySkill(item.id) {
                sheet = .skillAgents(kept)
              }
            }
          }
        }
      case "workflow":
        MarketPillButton(title: "Install", busy: isBusy) {
          Task {
            _ = await model.addCommunityWorkflow(item.id, name: entry.title, approve: true)
          }
        }
      case "agent-plugin":
        MarketPillButton(title: "Install", busy: isBusy) {
          sheet = .pluginInstall(.kettu(id: item.id), title: entry.title)
        }
      default:
        DiscoverCommunityServerAction(model: model, item: item, sheet: $sheet)
      }
    }
  }

  private func updateCommunity(_ item: CommunityItem) async {
    switch item.kind {
    case "skill":
      if let kept = model.keptCommunitySkill(item.id) { await model.updateCommunitySkill(kept) }
    case "workflow":
      _ = await model.addCommunityWorkflow(item.id, name: entry.title, update: true, approve: true)
    case "agent-plugin":
      if let plugin = model.kettuPlugins.plugin(ofListing: item.id) { await model.checkPluginUpdate(plugin) }
    default:
      break
    }
  }
}

/// Community MCP server trailing button: opens Install sheet if sign-in/inputs are needed,
/// otherwise installs in one tap with Change toast.
private struct DiscoverCommunityServerAction: View {
  let model: MarketplaceModel
  let item: CommunityItem
  @Binding var sheet: MarketSheet?

  var body: some View {
    let isBusy = model.busy.contains("community:\(item.id)") || model.busy.contains(CommunityIds.kept(item.id))
    Group {
      switch model.listings[item.id] {
      case .read(.listed(_, let server?, _))?:
        MarketPillButton(title: "Install", busy: isBusy) {
          if server.spec.oauthFlow != nil || !server.spec.inputs.isEmpty {
            sheet = .install(server)
          } else {
            Task {
              let ok = await model.installServer(server, agents: .all, values: [:]) {
                if let kept = model.keptCommunityServer(item.id) {
                  sheet = .serverAgents(kept)
                }
              }
              if ok { await model.loadCommunityInstalled(refresh: true) }
            }
          }
        }
      default:
        Text("Install")
          .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
          .foregroundStyle(Palette.control)
          .padding(.horizontal, 14)
          .frame(minWidth: 68, minHeight: 30)
          .background(Palette.subtle, in: Capsule())
          .accessibilityHidden(true)
      }
    }
    .task { await model.loadListing(item.id) }
  }
}
