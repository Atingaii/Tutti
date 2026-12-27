import KettuKit
import SwiftUI

/// Copies what the agents remember on their own into Kettu's memory: each agent's projects, ticked
/// to begin with, then what is about the user one by one, put where every session reads it only
/// when ticked here.
struct MemoryImportDrawer: View {
  let host: HostModel
  @Environment(AppModel.self) private var app
  @Environment(\.putAway) private var putAway
  /// The sources unticked, by id.
  @State private var left: Set<String> = []
  /// The entries about the user ticked for every session, by key.
  @State private var global: Set<String> = []
  @State private var busy = false
  @State private var failure: String?

  private var memory: HostMemory { HostMemory.of(host) }
  private var chosen: [MemoryImportSource] { (memory.scan?.sources ?? []).filter { !left.contains($0.id) } }

  private var projectBlock: String? { block(memory.layerStatus(.project)) }
  private var globalBlock: String? { block(memory.layerStatus(.global)) }

  private var globalKeys: [String] {
    guard globalBlock == nil else { return [] }
    return chosen.flatMap { $0.entries.filter(\.aboutUser).map(\.key) }.filter(global.contains)
  }

  /// How many go into a project's memory; the ones ticked for every session go there instead.
  private var projectCount: Int {
    let keys = Set(globalKeys)
    return chosen.reduce(0) { sum, source in sum + source.entries.count { !keys.contains($0.key) } }
  }

  private var count: Int { projectCount + globalKeys.count }

  private var ready: Bool {
    host.state.isConnected && count > 0 && !(projectCount > 0 && projectBlock != nil)
  }

  var body: some View {
    VStack(spacing: 0) {
      SetDrawerBar(title: Text("Import agents' memories"), subtitle: Text("The originals stay as they are"))
      Form { content }
        .deskForm()
        .contentMargins(.bottom, 80, for: .scrollContent)
        .overlay(alignment: .bottom) {
          if memory.scan?.count ?? 0 > 0 {
            SetPickBar(
              chosen: Text("\(count) selected"), action: count == 0 ? Text("Import") : Text("Import \(count)"),
              busy: busy, off: !ready, run: run)
          }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }
    .drawerHeight(.full)
    .failureAlert($failure, title: "Couldn't import")
    .task { await memory.readScan() }
  }

  @ViewBuilder private var content: some View {
    if let scan = memory.scan {
      if scan.count == 0 {
        Section { SetRow(Text("Nothing is left to import"), lead: .icon(.memory)) {} }
      } else {
        if let projectBlock {
          Section { Banner(tone: .warn, icon: .alertCircle) { Text(verbatim: projectBlock) }.formBareRow() }
        }
        let agents = scan.sources.reduce(into: [String]()) { if !$0.contains($1.agentId) { $0.append($1.agentId) } }
        ForEach(agents, id: \.self) { agentId in
          let sources = scan.sources.filter { $0.agentId == agentId }
          Section {
            ForEach(sources) { sourceRow($0) }
          } header: {
            HStack(spacing: 6) {
              AgentMark(agentId, size: 14)
              Text(verbatim: sources.first?.agentName ?? agentId)
              Spacer()
              Text("\(sources.reduce(0) { $0 + $1.entries.count }) found").fontWeight(.regular)
            }
          }
        }
        let about = chosen.flatMap { $0.entries.filter(\.aboutUser) }
        if !about.isEmpty {
          Section {
            ForEach(about) { aboutRow($0) }
          } header: {
            SetHead(title: Text("About you")) { Text("Every session uses these").fontWeight(.regular) }
          } footer: {
            if let globalBlock { FormFootnoteMark { Text(verbatim: globalBlock).foregroundStyle(Palette.warning) } }
          }
        }
      }
    } else if let error = memory.scanError {
      Section {
        MemoryStatusRow(host: host, error: error) { Task { await memory.readScan() } }
      }
    } else {
      Section { FormLoadingRow() }
    }
  }

  private func block(_ status: MemoryLayerBackendStatus) -> String? {
    let provider = memory.backendDisplayName(status.backendId)
    if status.isDegraded { return String(localized: "\(provider) isn't ready. Set it up, or keep memory built in.") }
    if !status.resolvedCapabilities.write { return String(localized: "\(provider) can't take new memories.") }
    return nil
  }

  private func sourceRow(_ source: MemoryImportSource) -> some View {
    let on = !left.contains(source.id)
    return Button {
      if on { left.insert(source.id) } else { left.remove(source.id) }
    } label: {
      SetRow(
        Text(verbatim: source.projectName), lead: .view(ProjectFolderMark(size: 21))
      ) {
        HStack(spacing: 12) {
          SetValue(text: Text(source.entries.count, format: .number))
          SetPick(on: on)
        }
      }
    }
    .disabled(busy)
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  private func aboutRow(_ entry: MemoryImportEntry) -> some View {
    let on = globalBlock == nil && global.contains(entry.key)
    return Button {
      if on { global.remove(entry.key) } else { global.insert(entry.key) }
    } label: {
      SetRow(
        Text(verbatim: entry.title), note: entry.description.isEmpty ? nil : Text(verbatim: entry.description),
        noteLines: 1
      ) { SetPick(on: on) }
    }
    .disabled(busy || globalBlock != nil)
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  private func run() {
    let sources = chosen
    let keys = globalKeys
    busy = true
    Task {
      defer { busy = false }
      do {
        let result = try await memory.importMemory(sources, global: keys)
        putAway()
        // A toast shows inflection markup as typed, so the text is inflected first.
        let text =
          result.skipped > 0
          ? AttributedString(
            localized: "Imported ^[\(result.imported) memory](inflect: true), \(result.skipped) were here already")
          : AttributedString(localized: "Imported ^[\(result.imported) memory](inflect: true)")
        app.toast = Toast(
          message: String(text.characters), action: String(localized: "OK"), seconds: 3
        ) {}
      } catch {
        failure = MemoryText.failure(error)
      }
    }
  }
}
