import KettuKit
import SwiftUI
import UniformTypeIdentifiers

extension WorkflowEntry {
  /// Its tile: a Marketplace listing's as its page draws it, else an icon from its name.
  var art: MarketTileArt {
    if case .community(_, _, _, let slug)? = origin { return .community(kind: "workflow", slug: slug) }
    return .glyph(MarketTileArt.workflowIcon(name))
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
  nonisolated static let maxBytes = PickedFileLimits.workflowBytes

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
          let text = try await Task.detached(priority: .userInitiated) { try WorkflowFiles.read(url) }.value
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
  nonisolated struct FileError: LocalizedError {
    let errorDescription: String?
  }

  /// A picked file's text, within the size the host takes.
  nonisolated static func read(_ url: URL) throws -> String {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    guard ["yaml", "yml"].contains(url.pathExtension.lowercased()) else {
      throw FileError(errorDescription: String(localized: "Choose a .yaml or .yml file."))
    }
    do {
      return try PickedFileReader.readUTF8Text(at: url, maxBytes: maxBytes)
    } catch PickedTextFailure.tooLarge(let limit) {
      throw FileError(errorDescription: String(localized: "The file is larger than \(limit / 1024) KB."))
    } catch PickedTextFailure.notUTF8 {
      throw FileError(errorDescription: String(localized: "The file isn't text."))
    }
  }
}
