import KettuKit
import SwiftUI

/// Public publisher page for both `@handle` cloud publishers (fetched via `market.community(publisher:)`)
/// and built-in catalog publishers such as GitHub, Anthropic or Linear.
struct MarketPublicPublisherPage: View {
  let model: MarketplaceModel
  /// Cloud publisher handle without `@`, or nil for a catalog-only publisher.
  let handle: String?
  let displayName: String
  var verified = false
  var since: String?

  @State private var cloudItems: [CommunityItem] = []
  @State private var loading = false
  @State private var loadError: String?
  @State private var filter: DiscoverFilter = .all
  @State private var sheet: MarketSheet?
  @State private var nextSheet: MarketSheet?

  private var catalogEntries: [DiscoverEntry] {
    let needle = displayName.lowercased()
    var seen: Set<String> = []
    var list: [DiscoverEntry] = []

    for server in (model.catalog?.sections.flatMap(\.items) ?? [])
    where server.publisher.lowercased() == needle {
      let entry = DiscoverEntry.server(server)
      if seen.insert(entry.dedupeKey).inserted { list.append(entry) }
    }
    for skill in (model.skills?.catalog ?? []) where skill.publisher.lowercased() == needle {
      let entry = DiscoverEntry.skill(skill)
      if seen.insert(entry.dedupeKey).inserted { list.append(entry) }
    }
    return list
  }

  private var allEntries: [DiscoverEntry] {
    var seen: Set<String> = []
    var combined: [DiscoverEntry] = []
    for item in cloudItems where item.kind != "plugin" {
      let entry = DiscoverEntry.community(item)
      if seen.insert(entry.dedupeKey).inserted { combined.append(entry) }
    }
    for entry in catalogEntries where seen.insert(entry.dedupeKey).inserted {
      combined.append(entry)
    }
    return combined
  }

  private var visibleEntries: [DiscoverEntry] {
    filter == .all ? allEntries : allEntries.filter { $0.filterKind == filter }
  }

  private var totalInstalls: Int {
    cloudItems.reduce(0) { $0 + ($1.installs ?? 0) }
  }

  var body: some View {
    Form {
      Section {
        headerView
      }

      if !allEntries.isEmpty {
        Section {
          filterBar
        }
      }

      if loading && allEntries.isEmpty {
        Section {
          FormLoadingRow().padding(.vertical, 32).formBareRow()
        }
      } else if let loadError, allEntries.isEmpty {
        Section {
          MarketNote(text: Text("Couldn't load listings: \(loadError)"))
        }
      } else if visibleEntries.isEmpty {
        Section {
          MarketNote(text: Text("Nothing public listed here yet."))
        }
      } else {
        Section {
          ForEach(visibleEntries) { entry in
            DiscoverEntryLink(model: model, entry: entry, hideKind: filter != .all, sheet: $sheet)
          }
        } header: {
          MarketGroupHeader(title: Text("Listings"), count: visibleEntries.count) { EmptyView() }
        }
      }
    }
    .deskForm()
    .contentMargins(.top, -10, for: .scrollContent)
    .navigationTitle(Text(verbatim: ""))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if let shareURL = publicURL {
        ToolbarItem(placement: .topBarTrailing) {
          ShareLink(item: shareURL) { Image(icon: .share) }
            .accessibilityLabel(Text("Share publisher"))
        }
      }
    }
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
    .task(id: handle ?? displayName) {
      await loadCloudListings()
    }
  }

  private var headerView: some View {
    VStack(spacing: 10) {
      if displayName == "Tutti" || handle == "kettu-labs" {
        MarketTile(art: .kettu, size: .hero)
      } else {
        AccountAvatar(name: displayName, size: 72)
      }

      VStack(spacing: 4) {
        HStack(spacing: 5) {
          Text(verbatim: displayName)
            .font(Typography.scaled(22, .bold, relativeTo: .title2))
            .foregroundStyle(Palette.ink)
          if verified || handle == "kettu-labs" {
            MarketVerified(size: 16)
          }
        }
        if let meta = subtitleLine {
          Text(verbatim: meta)
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
        }
      }

      if !allEntries.isEmpty {
        HStack(spacing: 18) {
          statItem(value: "\(allEntries.count)", label: String(localized: "Listings"))
          if totalInstalls > 0 {
            statItem(value: UsageFormat.count(totalInstalls), label: String(localized: "Installs"))
          }
        }
        .padding(.top, 4)
      }
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 10)
    .padding(.horizontal, 16)
    .marketEdgeRow()
  }

  private func statItem(value: String, label: String) -> some View {
    HStack(spacing: 5) {
      Text(verbatim: value)
        .font(Typography.scaled(15, .semibold, relativeTo: .callout))
        .monospacedDigit()
        .foregroundStyle(Palette.ink)
      Text(verbatim: label)
        .font(Typography.scaled(13.5, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
    }
  }

  private var subtitleLine: String? {
    var parts: [String] = []
    if let handle, !handle.isEmpty { parts.append("@\(handle)") }
    if let since, let date = MarketDates.parse(since) {
      let formatted = date.formatted(.dateTime.month(.abbreviated).year())
      parts.append(String(localized: "Since \(formatted)"))
    }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }

  private var filterBar: some View {
    let available = DiscoverFilter.allCases.filter { kind in
      kind == .all || allEntries.contains(where: { $0.filterKind == kind })
    }
    return ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(available, id: \.self) { kind in
          let count = kind == .all ? allEntries.count : allEntries.count { $0.filterKind == kind }
          FilterChip(title: Text(verbatim: "\(kind.name) \(count)"), on: filter == kind, desk: true) {
            filter = kind
          }
        }
      }
      .padding(.horizontal, 16)
    }
    .marketEdgeRow()
    .sensoryFeedback(.selection, trigger: filter)
  }

  private var publicURL: URL? {
    guard let handle, !handle.isEmpty else { return nil }
    return URL(string: "https://kettu.sh/marketplace/@\(handle)")
  }

  private func loadCloudListings() async {
    guard let handle, !handle.isEmpty else { return }
    loading = true
    loadError = nil
    defer { loading = false }
    do {
      let page = try await model.host.client.marketCommunity(publisher: handle, sort: .popular)
      cloudItems = page.items
    } catch {
      loadError = error.localizedDescription
    }
  }
}
