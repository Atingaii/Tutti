import KettuKit
import SwiftUI
import UniformTypeIdentifiers

/// The Workflows tab: what a workflow is, the Kettu Marketplace's, then the ones added from GitHub
/// or a file and the user's or an agent's from the host's library, each waiting for approval saying
/// so, and a row to add one someone shared.
struct WorkflowSections: View {
  let model: MarketplaceModel
  let library: WorkflowLibrary
  @Binding var sheet: MarketSheet?

  var body: some View {
    let needle = model.query.trimmingCharacters(in: .whitespaces).lowercased()
    let shown = library.entries.filter { needle.isEmpty || Self.matches($0, needle) }
    if needle.isEmpty {
      Section {
        Text(
          "A workflow is a flowchart that has several agents carry out one piece of work. Steps in amber wait for you."
        )
        .font(Typography.scaled(13.5, relativeTo: .footnote))
        .tracking(-0.14)
        .foregroundStyle(Palette.ink3)
        .lineSpacing(2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        // 14 under the tabs (`.mk-intro`), inside the section's own spacing.
        .padding(.top, -8)
        .formBareRow()
      }
    }
    let official = shown.filter { $0.group == .official }
    if !official.isEmpty { group(.official, rows: official) }
    CommunitySections(model: model, scope: model.communityScope(.workflows), sheet: $sheet)
    if !library.loaded {
      Section {
        FormLoadingRow()
      }
    } else if let error = library.error, library.entries.isEmpty {
      Section {
        MarketNote(text: Text("Couldn't read the workflows: \(error)"))
      }
    } else {
      ForEach([WorkflowGroup.added, .yours], id: \.self) { kind in
        let rows = shown.filter { $0.group == kind }
        if !rows.isEmpty { group(kind, rows: rows) }
      }
    }
    if needle.isEmpty {
      Section {
        Button {
          sheet = .addWorkflow
        } label: {
          MarketRow(
            tile: MarketTile(art: .glyph(.link), size: .list),
            title: String(localized: "Add a workflow someone shared"),
            tight: true
          ) {
            Text("Paste a GitHub file URL or choose a .yaml file")
              .font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3)
              .fixedSize(horizontal: false, vertical: true)
          } trailing: {
            EmptyView()
          }
        }
        .buttonStyle(.plain)
        .marketRowInsets(tight: true)
      }
    }
  }

  private func group(_ kind: WorkflowGroup, rows: [WorkflowEntry]) -> some View {
    Section {
      ForEach(rows) { entry in
        NavigationLink(value: AppRoute.workflow(hostId: library.host.id, workflowId: entry.id)) {
          WorkflowRow(entry: entry, host: library.host)
        }
        .marketRowInsets()
      }
    } header: {
      MarketCountHeader(title: Text(title(kind, rows: rows)), count: rows.count)
    }
  }

  private func title(_ kind: WorkflowGroup, rows: [WorkflowEntry]) -> LocalizedStringKey {
    if kind == .added {
      return rows.contains(where: { $0.source == .file }) ? "Added from GitHub or a file" : "Added from GitHub"
    }
    return kind.title
  }

  private static func matches(_ entry: WorkflowEntry, _ needle: String) -> Bool {
    [entry.shownName, entry.name, entry.shownDescription ?? "", entry.workflow?.stepChain ?? ""]
      .joined(separator: " ").lowercased().contains(needle)
  }
}

/// A workflow of the library: its tile, its name, where it came from and how many steps, then what
/// keeps it from starting tasks, or its steps.
struct WorkflowRow: View {
  let entry: WorkflowEntry
  let host: HostModel

  var body: some View {
    MarketRow(
      tile: MarketTile(art: entry.art, size: .list),
      title: entry.shownName, below: below
    ) {
      MarketFacts(kind: MarketKind.of(kind: "workflow"), kettu: entry.source == .official, parts: facts)
    } trailing: {
      EmptyView()
    }
  }

  private var facts: [Text] {
    var parts = [Text(verbatim: WorkflowFiles.byline(entry, host: host))]
    if let count = entry.workflow?.steps.count { parts.append(Text("\(count) steps")) }
    return parts
  }

  private var below: Text {
    guard let block = entry.block else {
      guard let workflow = entry.workflow else { return Text(verbatim: "") }
      return CommunityRow.steps(
        workflow.steps.map { workflow.shownName($0.id) },
        waits: Set(workflow.steps.filter { $0.by == .you || $0.youReview }.map { workflow.shownName($0.id) }))
    }
    let text: Text =
      switch block {
      case .changed: Text("Changed · Needs approval")
      case .pending: Text("Needs approval")
      default: Text(block.label)
      }
    return text.fontWeight(.medium).foregroundStyle(block.waits ? Palette.warning : Palette.dangerStrong)
  }
}

extension WorkflowEntry {
  /// Its tile: a Marketplace listing's as its page draws it, else an icon from its name.
  var art: MarketTileArt {
    if case .community(_, _, _, let slug)? = origin { return .community(kind: "workflow", slug: slug) }
    return .tinted(MarketTileArt.workflowIcon(name), MarketHue.of(id))
  }
}

/// Where workflow files come from, as the Marketplace says it.
enum WorkflowFiles {
  /// "acme/workflows", "From release.yaml", "Made by Claude Code", "Your file".
  @MainActor static func byline(_ entry: WorkflowEntry, host: HostModel) -> String {
    switch entry.origin {
    case .github(let url):
      return githubRepo(url) ?? String(localized: "GitHub")
    case .file(let name):
      return String(localized: "From \(name)")
    case .agent(_, let agentId):
      return String(localized: "Made by \(host.harnessName(agentId))")
    case .community(_, _, let handle, _):
      return "@\(handle)"
    default:
      return entry.source == .official ? "@kettu" : String(localized: "Your file")
    }
  }

  /// The repository a GitHub file URL points into, as owner/repo.
  static func githubRepo(_ url: String) -> String? {
    guard let parsed = URL(string: url), ["github.com", "raw.githubusercontent.com"].contains(parsed.host() ?? "")
    else { return nil }
    let parts = parsed.pathComponents.filter { $0 != "/" }
    return parts.count >= 2 ? "\(parts[0])/\(parts[1])" : nil
  }

  /// Whether the host can fetch the text as a workflow file: a file in a GitHub repository, by its
  /// page or its raw address.
  static func isFileURL(_ text: String) -> Bool {
    guard let url = URL(string: text), url.scheme == "https", url.user == nil, url.password == nil, url.port == nil
    else { return false }
    let parts = url.pathComponents.filter { $0 != "/" }
    switch url.host() {
    case "raw.githubusercontent.com": return parts.count >= 4
    case "github.com": return parts.count >= 5 && parts[2] == "blob"
    default: return false
    }
  }

  /// The largest workflow file the host reads.
  static let maxBytes = 256 * 1024

  /// "~/code/app/workflows/release.yaml" for a file in the home folder.
  static func shortPath(_ path: String) -> String { NewSessionView.shortPath(path) }
}

extension View {
  /// Picks a .yaml file on this iPhone and hands its text to the host, which keeps it
  /// unapproved; `done` says how it went.
  func workflowFileImporter(isPresented: Binding<Bool>, library: WorkflowLibrary, done: @escaping (MarketToast) -> Void)
    -> some View
  {
    let types = ["yaml", "yml"].compactMap { UTType(filenameExtension: $0) }
    return fileImporter(isPresented: isPresented, allowedContentTypes: types.isEmpty ? [.plainText] : types) { result in
      guard case .success(let url) = result else { return }
      Task { @MainActor in
        do {
          let text = try WorkflowFiles.read(url)
          let entry = try await library.host.client.addWorkflow(fileName: url.lastPathComponent, text: text)
          library.keep(entry)
          done(MarketToast(text: String(localized: "Added \(entry.shownName). Approve it to use it."), ok: true))
        } catch {
          done(
            MarketToast(text: String(localized: "Couldn't add the workflow: \(error.localizedDescription)"), ok: false))
        }
      }
    }
  }
}

extension WorkflowFiles {
  struct FileError: LocalizedError {
    let errorDescription: String?
  }

  /// A picked file's text, within the size the host takes.
  static func read(_ url: URL) throws -> String {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    guard ["yaml", "yml"].contains(url.pathExtension.lowercased()) else {
      throw FileError(errorDescription: String(localized: "Choose a .yaml or .yml file."))
    }
    let data = try Data(contentsOf: url)
    guard data.count <= maxBytes else {
      throw FileError(errorDescription: String(localized: "The file is larger than \(maxBytes / 1024) KB."))
    }
    guard let text = String(data: data, encoding: .utf8) else {
      throw FileError(errorDescription: String(localized: "The file isn't text."))
    }
    return text
  }
}
