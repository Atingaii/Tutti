import KettuKit
import SwiftUI

/// Settings › Memory on a computer, as the desktop's: the switch, an offer to import what the
/// agents remember on their own while there is any, then global memory and one project's, each
/// with Add at its heading. The search under the bar looks through titles, summaries and text.
struct HostMemoryPage: View {
  let host: HostModel
  @State private var query = ""
  @State private var adding: MemoryScope?
  @State private var importing = false
  /// What the import did, said once its sheet is gone.
  @State private var imported: MemoryImportResult?
  @State private var justImported: MemoryImportResult?
  /// The layers listed whole after Show more.
  @State private var whole: Set<MemoryScope> = []
  /// The switch's new position while the host has not answered.
  @State private var wanted: Bool?
  @State private var failure: String?

  /// A layer longer than this lists its latest `short` entries and a row that shows the rest.
  private static let long = 12
  private static let short = 10

  private var memory: HostMemory { HostMemory.of(host) }
  private var needle: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var connected: Bool { host.state.isConnected }

  var body: some View {
    Form {
      if let overview = memory.overview {
        switchSection(overview)
        Section {
          SearchField(prompt: Text("Search memory"), text: $query, raised: true)
            .formBareRow()
        }
        if needle.isEmpty { list(overview) } else { results }
      } else {
        Section {
          MemoryStatusRow(host: host, error: memory.error) { Task { await memory.load() } }
        }
      }
    }
    .formPage(Text("Memory"), computer: host)
    .task { await memory.follow() }
    .task(id: memory.project?.path) {
      if let path = memory.project?.path { await memory.want(.project(path)) }
    }
    .navigationDestination(item: $adding) { MemoryEntryPage(host: host, scope: $0, id: nil) }
    .sheet(isPresented: $importing) {
      imported = justImported
      justImported = nil
    } content: {
      MemoryImportSheet(host: host) { justImported = $0 }
    }
    .failureAlert($failure)
    .alert(
      importedTitle, isPresented: Binding(get: { imported != nil }, set: { if !$0 { imported = nil } })
    ) {
      Button("OK", role: .cancel) {}
    }
  }

  // MARK: The list

  private func switchSection(_ overview: MemoryOverview) -> some View {
    let on = wanted ?? overview.enabled
    return Section {
      Toggle(isOn: Binding(get: { on }, set: { setEnabled($0) })) {
        VStack(alignment: .leading, spacing: 1) {
          Text("Use memory")
          Group {
            if on {
              Text(
                "Every agent gets it when a session starts. Harnesses\u{2019} own memory is off in Kettu\u{2019}s sessions."
              )
            } else {
              Text("Off: each agent goes back to its own memory, as its harness keeps it.")
            }
          }
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
        }
      }
      .disabled(!connected || wanted != nil)
    }
  }

  @ViewBuilder private func list(_ overview: MemoryOverview) -> some View {
    if overview.importable > 0 {
      Section {
        TwoLineLabel(
          title: found(overview),
          note: Text(
            "Copy them into Kettu\u{2019}s memory so every agent can use them. The originals stay as they are."),
          icon: .download)
        Button("Import\u{2026}") { importing = true }.disabled(!connected)
      }
    }
    globalSection
    projectSection(overview)
  }

  private var globalSection: some View {
    let entries = memory.entries(.global) ?? []
    return Section {
      if entries.isEmpty {
        EmptyLayerRow(
          title: Text("Nothing in global memory yet"),
          hint: Text(
            "Agents note what they learn about you as they work, and ask you before keeping it. You can add things yourself too."
          ))
      } else {
        rows(.global, entries)
      }
    } header: {
      heading(Text("Global"), count: entries.count, add: .global)
    }
  }

  @ViewBuilder private func projectSection(_ overview: MemoryOverview) -> some View {
    if let project = memory.project {
      let scope = MemoryScope.project(project.path)
      let entries = memory.entries(scope)
      Section {
        if let entries {
          if entries.isEmpty {
            EmptyLayerRow(
              title: Text("Nothing remembered for \(project.name) yet"),
              hint: Text(
                "Agents note how to run it, its pitfalls and decisions as they work. You can add things yourself too."))
          } else {
            rows(scope, entries)
          }
        } else {
          MemoryStatusRow(host: host, error: memory.layerError(scope)) { Task { await memory.readLayer(scope) } }
        }
      } header: {
        heading(Text("Project"), count: entries?.count ?? 0, add: scope) {
          Menu {
            ForEach(overview.projects) { item in
              Button(item.name) { memory.chosenProject = item.path }
            }
          } label: {
            HStack(spacing: 4) {
              ProjectIconMark(
                icon: host.projectIcon(project.path),
                size: 14,
                fallback: .folder(),
                defaultIconTint: Palette.iconInk,
                dynamicType: false
              )
              Text(verbatim: project.name).lineLimit(1)
              Image(icon: .chevronDown).font(Typography.icon(11, .semibold))
            }
            .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
            .foregroundStyle(Palette.ink2)
          }
          .textCase(nil)
        }
      } footer: {
        FormFootnoteMark {
          Text("Kept on \(host.displayName). Cloud sync carries it to your other computers, end-to-end encrypted.")
        }
      }
    } else {
      Section {
        EmptyLayerRow(
          title: Text("No projects yet"),
          hint: Text("Once you open a project, agents note what they learn about it as they work."))
      } header: {
        Text("Project")
      }
    }
  }

  @ViewBuilder private func rows(_ scope: MemoryScope, _ entries: [MemoryEntry]) -> some View {
    let cut = !whole.contains(scope) && entries.count > Self.long
    ForEach(cut ? Array(entries.prefix(Self.short)) : entries) { MemoryRow(host: host, scope: scope, entry: $0) }
    if cut {
      Button("Show \(entries.count - Self.short) more") {
        withAnimation(.snappy) { _ = whole.insert(scope) }
      }
      .frame(maxWidth: .infinity)
    }
  }

  /// A layer's title with its count, and Add at the right, in reach however long the list is.
  private func heading(_ title: Text, count: Int, add scope: MemoryScope) -> some View {
    heading(title, count: count, add: scope) { EmptyView() }
  }

  private func heading(
    _ title: Text, count: Int, add scope: MemoryScope, @ViewBuilder middle: () -> some View
  ) -> some View {
    HStack(spacing: 10) {
      if count > 0 { CountedHeader(title: title, count: count) } else { title }
      Spacer()
      middle()
      Button {
        adding = scope
      } label: {
        Label("Add", image: .plus).font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
          .labelStyle(TintedLabelStyle())
      }
      .textCase(nil)
      .disabled(!connected)
    }
  }

  private func found(_ overview: MemoryOverview) -> Text {
    guard let scan = memory.scan, scan.count > 0 else {
      return Text("Found ^[\(overview.importable) memory](inflect: true) in the agents\u{2019} own memory")
    }
    let agents = Set(scan.sources.map(\.agentId))
    if agents.count == 1, let name = scan.sources.first?.agentName {
      return Text("Found ^[\(scan.count) memory](inflect: true) in \(name)")
    }
    return Text("Found ^[\(scan.count) memory](inflect: true) in ^[\(agents.count) agent](inflect: true)")
  }

  // MARK: Search

  /// What matches, grouped by layer; a layer without a match is left out. The project searched is
  /// the one the list shows.
  @ViewBuilder private var results: some View {
    let global = (memory.entries(.global) ?? []).filter(matches)
    let project = memory.project
    let local = project.flatMap { memory.entries(.project($0.path)) }?.filter(matches) ?? []
    if global.isEmpty && local.isEmpty {
      ContentUnavailableView("No memory matches \u{201C}\(needle)\u{201D}", image: .search)
        .formBareRow()
    }
    if !global.isEmpty {
      Section {
        ForEach(global) { MemoryRow(host: host, scope: .global, entry: $0) }
      } header: {
        CountedHeader(title: Text("Global"), count: global.count)
      }
    }
    if let project, !local.isEmpty {
      Section {
        ForEach(local) { MemoryRow(host: host, scope: .project(project.path), entry: $0) }
      } header: {
        CountedHeader(title: Text(verbatim: project.name), count: local.count)
      }
    }
  }

  private func matches(_ entry: MemoryEntry) -> Bool {
    "\(entry.title)\n\(entry.description)\n\(entry.body)".localizedStandardContains(needle)
  }

  // MARK: Changes

  private func setEnabled(_ on: Bool) {
    wanted = on
    Task {
      do { try await memory.setEnabled(on) } catch { failure = MemoryText.failure(error) }
      wanted = nil
    }
  }

  /// An alert's title shows inflection markup as typed, so the text is inflected first.
  private var importedTitle: Text {
    guard let imported else { return Text(verbatim: "") }
    let title =
      imported.skipped > 0
      ? AttributedString(
        localized:
          "Imported ^[\(imported.imported) memory](inflect: true) and skipped \(imported.skipped) already in Kettu\u{2019}s memory"
      )
      : AttributedString(localized: "Imported ^[\(imported.imported) memory](inflect: true)")
    return Text(verbatim: String(title.characters))
  }
}

/// An entry's row: its title, then who wrote it last and when, the summary under them; the row
/// opens the entry's page.
struct MemoryRow: View {
  let host: HostModel
  let scope: MemoryScope
  let entry: MemoryEntry

  var body: some View {
    NavigationLink {
      MemoryEntryPage(host: host, scope: scope, id: entry.id)
    } label: {
      VStack(alignment: .leading, spacing: 2) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(verbatim: entry.title).font(Typography.scaled(15.5, .medium, relativeTo: .callout)).lineLimit(1)
          Spacer(minLength: 4)
          let when = RelativeTime.short(entry.updatedAt)
          HStack(spacing: 4) {
            MemoryWriterMark(agentId: entry.source.agentId)
            Text(verbatim: when).font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3)
              .monospacedDigit()
          }
          .fixedSize()
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(Text(verbatim: "\(MemoryText.writer(entry, on: host)) · \(when)"))
        }
        if !entry.description.isEmpty {
          Text(verbatim: entry.description).font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(1)
        }
      }
      // `.mem`: 10 points of padding and the kit's line heights, 20 and 18.
      .padding(.vertical, 2)
    }
    .navigationLinkIndicatorVisibility(.hidden)
  }
}

/// A layer with nothing in it yet: what fills it, and that the user can add to it.
private struct EmptyLayerRow: View {
  let title: Text
  let hint: Text

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      title
      hint.font(Typography.facts).foregroundStyle(Palette.ink3)
    }
    .padding(.vertical, 2)
  }
}

/// A row that stands in while memory is read, or says why it could not be, with Try again.
struct MemoryStatusRow: View {
  let host: HostModel
  let error: String?
  let retry: () -> Void

  var body: some View {
    HStack(spacing: 10) {
      if !host.state.isConnected {
        Image(icon: .unavailable).foregroundStyle(.tertiary)
        Text("Opens once \(host.displayName) is online.")
      } else if let error {
        Image(icon: .alertCircle).foregroundStyle(Palette.dangerStrong)
        Text("Memory could not be read: \(error)").frame(maxWidth: .infinity, alignment: .leading)
        Button("Try again", action: retry)
          .buttonStyle(.secondary(.small))
          .fixedSize()
      } else {
        DotMatrix(phase: .chase, size: 14, tint: Palette.ink3)
        Text("Reading from \(host.displayName)\u{2026}")
      }
    }
    .font(.subheadline)
    .foregroundStyle(.secondary)
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}
