import KettuKit
import SwiftUI

/// Copies what the agents remember on their own into Kettu's memory: each agent's projects with
/// how many entries it remembers, ticked to import, then those about the user one by one, each
/// put in global memory only when ticked. Made anew with each opening, so nothing starts ticked
/// for global.
struct MemoryImportSheet: View {
  let host: HostModel
  let done: (MemoryImportResult) -> Void
  /// The sources unticked, by id.
  @State private var left: Set<String> = []
  /// The entries about the user ticked for global memory, by key.
  @State private var global: Set<String> = []
  @State private var busy = false
  @State private var failure: String?
  @Environment(\.dismiss) private var dismiss

  private var memory: HostMemory { HostMemory.of(host) }
  private var chosen: [MemoryImportSource] { (memory.scan?.sources ?? []).filter { !left.contains($0.id) } }

  var body: some View {
    NavigationStack {
      Form { content }
        .deskForm()
        .navigationTitle(Text("Import agents\u{2019} memories"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Cancel", image: .close) { dismiss() }
          }
          ToolbarItem(placement: .confirmationAction) {
            if busy {
              DotMatrix(phase: .chase, size: 14, tint: Palette.ink2)
            } else {
              Button("Import", image: .check, action: run)
                .disabled(chosen.allSatisfy(\.entries.isEmpty) || !host.state.isConnected)
            }
          }
        }
        .failureAlert($failure, title: "Couldn't import")
    }
    .task { await memory.readScan() }
  }

  @ViewBuilder private var content: some View {
    if let scan = memory.scan {
      if scan.count == 0 {
        Section {
          Text("Nothing is left to import.").foregroundStyle(.secondary)
        }
      } else {
        let agents = scan.sources.reduce(into: [String]()) { if !$0.contains($1.agentId) { $0.append($1.agentId) } }
        ForEach(agents, id: \.self) { agentId in
          let sources = scan.sources.filter { $0.agentId == agentId }
          Section {
            ForEach(sources) { sourceRow($0) }
          } header: {
            Text("\(sources.first?.agentName ?? agentId), by project")
          } footer: {
            FormFootnoteMark {
              if agentId == agents.last {
                Text(
                  "Each goes into its project\u{2019}s memory on \(host.displayName), and the originals stay as they are."
                )
              }
            }
          }
        }
        let aboutYou = chosen.flatMap { $0.entries.filter(\.aboutUser) }
        if !aboutYou.isEmpty {
          Section {
            ForEach(aboutYou) { aboutRow($0) }
          } header: {
            Text("About you")
          } footer: {
            FormFootnoteMark {
              Text(
                "Tick the ones to put in global memory, which every session uses. The rest go into their project\u{2019}s memory."
              )
            }
          }
        }
      }
    } else if let error = memory.scanError {
      Section {
        HStack(spacing: 10) {
          Image(icon: .alertCircle).foregroundStyle(Palette.dangerStrong)
          Text("The agents\u{2019} memories could not be read: \(error)").frame(
            maxWidth: .infinity, alignment: .leading)
          Button("Try again") { Task { await memory.readScan() } }
            .buttonStyle(.secondary(.small))
            .fixedSize()
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
      }
    } else {
      Section { FormLoadingRow() }
    }
  }

  private func sourceRow(_ source: MemoryImportSource) -> some View {
    let on = !left.contains(source.id)
    return Button {
      if on { left.insert(source.id) } else { left.remove(source.id) }
    } label: {
      HStack(spacing: 12) {
        Tick(on: on)
        Label {
          Text(verbatim: source.projectName)
        } icon: {
          ProjectFolderMark(size: 17)
        }
        Spacer(minLength: 4)
        Text("^[\(source.entries.count) entry](inflect: true)").foregroundStyle(.secondary)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(busy)
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  private func aboutRow(_ entry: MemoryImportEntry) -> some View {
    let on = global.contains(entry.key)
    return Button {
      if on { global.remove(entry.key) } else { global.insert(entry.key) }
    } label: {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: entry.title)
          if !entry.description.isEmpty {
            Text(verbatim: entry.description).font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(1)
          }
        }
        Spacer(minLength: 4)
        VStack(spacing: 2) {
          Tick(on: on)
          Text("Global").font(.caption2).foregroundStyle(.secondary)
        }
        .accessibilityHidden(true)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(busy)
    .accessibilityHint(Text("Put in global"))
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  private func run() {
    let sources = chosen
    let keys = sources.flatMap { $0.entries.filter(\.aboutUser).map(\.key) }.filter(global.contains)
    busy = true
    Task {
      do {
        let result = try await memory.importMemory(sources, global: keys)
        done(result)
        dismiss()
      } catch {
        failure = MemoryText.failure(error)
        busy = false
      }
    }
  }
}

/// A round tick: filled in the tint when on.
private struct Tick: View {
  let on: Bool

  var body: some View {
    Image(icon: on ? .checkCircle : .circle)
      .font(.title3)
      .foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
  }
}
