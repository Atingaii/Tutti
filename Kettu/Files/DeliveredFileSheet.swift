import KettuHighlight
import KettuKit
import QuickLook
import SwiftUI
import WebKit

/// A file a task delivered, at its path on the computer. Unlike `FilePreview` it needs no project:
/// a delivery may sit in a task's worktree or anywhere else the step wrote it. The file downloads
/// to a temporary copy as any other does, then shows by its kind, and can be shared.
struct DeliveredFileSheet: View {
  let host: HostModel
  let path: String
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      DeliveredFilePage(host: host, path: path)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Close", image: .close) { dismiss() }
          }
        }
    }
    .popHost()
  }
}

/// The temporary copy of a delivered file, removed once nothing holds it. A share hands over the
/// copy's address, which the receiver may read after the page has closed, so the share sheet holds
/// it too.
private final class DeliveredCopy: Identifiable {
  let url: URL

  init(_ url: URL) {
    self.url = url
  }

  deinit {
    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
  }
}

private struct DeliveredFilePage: View {
  let host: HostModel
  let path: String

  fileprivate enum Shown {
    case loading
    case code(CodeLines, size: Int)
    case markdown([MarkdownBlock])
    case web(String)
    case quickLook(URL)
    case folder
    /// Past what downloads by itself.
    case large(size: Int)
    case longText(size: Int)
    case unshowable(size: Int)
    case missing
    case forbidden
    case failed(String)
  }

  /// As `FilePreview` downloads a document by itself, and no further.
  private static let automaticLimit = 64 * 1024 * 1024
  /// The host's limit for showing a file as text, and the same for a web page's source.
  private static let textLimit = 1024 * 1024
  private static let webLimit = 5 * 1024 * 1024

  @State private var shown = Shown.loading
  @State private var copy: DeliveredCopy?
  /// Set by the button on a large file, which then downloads and opens the share sheet.
  @State private var downloadAsked = false
  @State private var attempt = 0
  @State private var progress: Double?
  @State private var sharing: DeliveredCopy?

  private struct LoadKey: Equatable {
    let connected: Bool
    let attempt: Int
  }

  private var name: String { FilePath.name(path) }

  var body: some View {
    content
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .panelPage(Text(verbatim: name), subtitle: FilePath.folder(path), gradient: false)
      .toolbar {
        if let copy {
          ToolbarItem(placement: .topBarTrailing) {
            Button("Share", image: .share) { sharing = copy }
          }
        }
      }
      .task(id: LoadKey(connected: host.state.isConnected, attempt: attempt)) { await load() }
      .sheet(item: $sharing) { ActivityShareSheet(url: $0.url, keeping: $0) }
      .onDisappear {
        // A pushed folder browser covers the page without ending it; a folder has no copy.
        guard copy != nil else { return }
        copy = nil
        shown = .loading
      }
  }

  @ViewBuilder private var content: some View {
    switch shown {
    case .loading:
      if !host.state.isConnected {
        LoadingRow(host: host).padding(20).frame(maxHeight: .infinity, alignment: .top)
      } else if let progress {
        ProgressView(value: progress) {
          Text("Downloading…")
        } currentValueLabel: {
          Text("\(Int(progress * 100))%").monospacedDigit()
        }
        .font(.subheadline)
        .padding(.horizontal, 40)
      } else {
        ProgressView()
      }
    case .code(let code, let size):
      if code.lines.isEmpty {
        Text("This file is empty.").font(.subheadline).foregroundStyle(.secondary)
      } else {
        CodeView(code: code, facts: [Text(verbatim: FilePreview.bytes(size))])
      }
    case .markdown(let blocks):
      ScrollView {
        MarkdownText(markdown: "", blocks: blocks)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 20)
          .padding(.vertical, 8)
      }
    case .web(let html):
      DeliveredWebPage(html: html).ignoresSafeArea(edges: .bottom)
    case .quickLook(let url):
      QuickLookPreview(url: url).ignoresSafeArea(edges: .bottom)
    case .folder:
      empty(.folder, Text("This is a folder"), Text("Browse it, or save it as a ZIP to share.")) {
        NavigationLink("Browse folder") { HostFileBrowserPage(host: host, start: path) }
        ShareLink(
          item: HostFolderArchiveExport(
            client: host.client, projectPath: nil, paths: [path], archiveName: "\(name).zip"),
          preview: SharePreview("\(name).zip")
        ) {
          Text("Save as ZIP…")
        }
      }
    case .large(let size):
      empty(
        .file, Text("Too large to preview"),
        Text("\(FilePreview.bytes(size)) · Download it to share or open in another app.")
      ) {
        Button("Download & Share") {
          downloadAsked = true
          attempt += 1
        }
        copyPath
      }
    case .longText(let size):
      empty(
        .file, Text("Too large for text preview"),
        Text("\(FilePreview.bytes(size)) · You can still share it or open it on the computer.")
      ) {
        shareAndCopy
      }
    case .unshowable(let size):
      empty(
        .file, Text("Can't show this file on your phone"),
        Text("\(FilePreview.bytes(size)) · You can still share it or open it on the computer.")
      ) {
        shareAndCopy
      }
    case .missing:
      empty(
        .alert, Text("File not found"),
        Text("It may have been deleted, removed with its task's worktree, or made on another computer.")
      ) {
        retry
        copyPath
      }
    case .forbidden:
      empty(
        .lock, Text("No permission to read this file"),
        Text("The computer didn't allow this device to read it. Open it on the computer instead.")
      ) {
        retry
        copyPath
      }
    case .failed(let message):
      empty(.alert, Text("Couldn't open this file"), Text(message)) {
        retry
        copyPath
      }
    }
  }

  private func empty(
    _ icon: ImageResource, _ title: Text, _ detail: Text, @ViewBuilder actions: () -> some View
  ) -> some View {
    ScrollView {
      PanelEmpty(icon: icon, title: title, detail: detail) {
        VStack(spacing: 10) { actions() }
      }
    }
  }

  private var retry: some View {
    Button("Try again") {
      shown = .loading
      attempt += 1
    }
  }

  private var copyPath: some View {
    Button("Copy path") { UIPasteboard.general.string = path }
  }

  @ViewBuilder private var shareAndCopy: some View {
    if let copy {
      Button("Share") { sharing = copy }
    }
    copyPath
  }

  private func load() async {
    // What already came stays readable when the computer goes offline.
    guard copy == nil, host.state.isConnected else { return }
    shown = .loading
    progress = nil
    do {
      let size: Int
      switch try await host.client.readRawFile(path: path, offset: 0, length: 1) {
      case .granted(_, let total, _, _, _): size = total
      case .isDirectory:
        shown = .folder
        return
      case .notFound:
        shown = .missing
        return
      case .forbidden:
        shown = .forbidden
        return
      case .unsupported:
        shown = .failed(String(localized: "Update Tutti on the host to download this file."))
        return
      }
      let asked = downloadAsked
      guard asked || size <= Self.automaticLimit else {
        shown = .large(size: size)
        return
      }
      let downloaded = try await host.client.downloadFileToTemp(path: path) { received, total in
        guard total > 0 else { return }
        Task { @MainActor in progress = min(1, Double(received) / Double(total)) }
      }
      let fetched = DeliveredCopy(downloaded.url)
      guard !Task.isCancelled else { return }
      copy = fetched
      downloadAsked = false
      shown = await Self.shown(downloaded.url, size: downloaded.size)
      if asked { sharing = fetched }
    } catch is CancellationError {
    } catch let error as HostRequestError where error.code == "not_found" {
      shown = .missing
    } catch let error as HostRequestError where error.code == "forbidden" {
      shown = .forbidden
    } catch {
      guard !Task.isCancelled else { return }
      shown = .failed(host.words(for: error) ?? error.localizedDescription)
    }
  }

  /// What the downloaded copy shows as. Documents, pictures, sound and video go to Quick Look when
  /// it can show them; a web page runs walled off; anything else shows only if it reads as text.
  fileprivate static func shown(_ url: URL, size: Int) async -> Shown {
    let path = url.path
    let kind = url.pathExtension.lowercased()
    if kind == "svg" {
      guard size <= webLimit, let data = try? Data(contentsOf: url) else { return .unshowable(size: size) }
      // As an image a drawing runs no script and loads nothing.
      return .web(
        "<meta name=viewport content='width=device-width'>"
          + "<img style='max-width:100%' src='data:image/svg+xml;base64,\(data.base64EncodedString())'>")
    }
    if FilePath.isDocument(path) || FilePath.isImage(path) || FilePath.isPlayable(path) {
      return QLPreviewController.canPreview(url as NSURL) ? .quickLook(url) : .unshowable(size: size)
    }
    let isWeb = kind == "html" || kind == "htm"
    guard size <= (isWeb ? webLimit : textLimit) else {
      // Its first bytes tell text from the rest.
      let handle = try? FileHandle(forReadingFrom: url)
      defer { try? handle?.close() }
      let start = (try? handle?.read(upToCount: 4096)) ?? Data()
      return start.contains(0) ? .unshowable(size: size) : .longText(size: size)
    }
    guard let data = try? Data(contentsOf: url), !data.contains(0), let text = String(data: data, encoding: .utf8)
    else { return .unshowable(size: size) }
    if isWeb { return .web(text) }
    return await Task.detached(priority: .userInitiated) {
      ["md", "markdown", "mdx"].contains(kind) && !text.isEmpty
        ? Shown.markdown(MarkdownBlock.parse(text))
        : .code(CodeLines(text, language: CodeLanguage(path: path)), size: size)
    }.value
  }
}

/// A non-image file attachment stored in a session's blob store (`sessions.blob`), downloaded to a
/// temporary file and previewed with the same QuickLook, Markdown, code, and walled HTML viewers as
/// `DeliveredFileSheet`.
struct SentAttachmentSheet: View {
  let host: HostModel
  let sessionId: String
  let hash: String
  let name: String
  let mimeType: String?
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      SentAttachmentPage(host: host, sessionId: sessionId, hash: hash, name: name, mimeType: mimeType)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Close", image: .close) { dismiss() }
          }
        }
    }
    .popHost()
  }
}

private struct SentAttachmentPage: View {
  let host: HostModel
  let sessionId: String
  let hash: String
  let name: String
  let mimeType: String?

  private enum Shown {
    case loading
    case code(CodeLines, size: Int)
    case markdown([MarkdownBlock])
    case web(String)
    case quickLook(URL)
    case longText(size: Int)
    case unshowable(size: Int)
    case missing
    case failed(String)
  }

  @State private var shown = Shown.loading
  @State private var copy: DeliveredCopy?
  @State private var attempt = 0
  @State private var sharing: DeliveredCopy?

  private struct LoadKey: Equatable {
    let connected: Bool
    let attempt: Int
  }

  private var displayName: String {
    let base = FilePath.name(name).trimmingCharacters(in: .whitespacesAndNewlines)
    return base.isEmpty ? String(localized: "Attachment") : base
  }

  var body: some View {
    content
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .panelPage(Text(verbatim: displayName), subtitle: host.displayName, gradient: false)
      .toolbar {
        if let copy {
          ToolbarItem(placement: .topBarTrailing) {
            Button("Share", image: .share) { sharing = copy }
          }
        }
      }
      .task(id: LoadKey(connected: host.state.isConnected, attempt: attempt)) { await load() }
      .sheet(item: $sharing) { ActivityShareSheet(url: $0.url, keeping: $0) }
      .onDisappear {
        guard copy != nil else { return }
        copy = nil
        shown = .loading
      }
  }

  @ViewBuilder private var content: some View {
    switch shown {
    case .loading:
      if !host.state.isConnected {
        LoadingRow(host: host).padding(20).frame(maxHeight: .infinity, alignment: .top)
      } else {
        ProgressView()
      }
    case .code(let code, let size):
      if code.lines.isEmpty {
        Text("This file is empty.").font(.subheadline).foregroundStyle(.secondary)
      } else {
        CodeView(code: code, facts: [Text(verbatim: FilePreview.bytes(size))])
      }
    case .markdown(let blocks):
      ScrollView {
        MarkdownText(markdown: "", blocks: blocks)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 20)
          .padding(.vertical, 8)
      }
    case .web(let html):
      DeliveredWebPage(html: html).ignoresSafeArea(edges: .bottom)
    case .quickLook(let url):
      QuickLookPreview(url: url).ignoresSafeArea(edges: .bottom)
    case .longText(let size):
      empty(
        .file, Text("Too large for text preview"),
        Text("\(FilePreview.bytes(size)) · You can still share it or open it on the computer.")
      ) {
        if let copy { Button("Share") { sharing = copy } }
      }
    case .unshowable(let size):
      empty(
        .file, Text("Can't show this file on your phone"),
        Text("\(FilePreview.bytes(size)) · You can still share it or open it on the computer.")
      ) {
        if let copy { Button("Share") { sharing = copy } }
      }
    case .missing:
      empty(
        .alert, Text("File not found"),
        Text("It may have been deleted, removed with its task's worktree, or made on another computer.")
      ) {
        Button("Try again") {
          shown = .loading
          attempt += 1
        }
      }
    case .failed(let message):
      empty(.alert, Text("Couldn't open this file"), Text(message)) {
        Button("Try again") {
          shown = .loading
          attempt += 1
        }
      }
    }
  }

  private func empty(
    _ icon: ImageResource, _ title: Text, _ detail: Text, @ViewBuilder actions: () -> some View
  ) -> some View {
    ScrollView {
      PanelEmpty(icon: icon, title: title, detail: detail) {
        VStack(spacing: 10) { actions() }
      }
    }
  }

  private func load() async {
    guard copy == nil, host.state.isConnected else { return }
    shown = .loading
    do {
      let blob = try await host.client.blob(sessionId, hash: hash)
      let fileName = Self.resolvedFileName(
        name: displayName, mimeType: blob.mimeType.isEmpty ? mimeType : blob.mimeType)
      let folder = FileManager.default.temporaryDirectory.appending(
        path: "kettu-blob-\(UUID().uuidString)", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let fileURL = folder.appending(path: fileName)
      try blob.bytes.write(to: fileURL)
      let fetched = DeliveredCopy(fileURL)
      guard !Task.isCancelled else { return }
      copy = fetched
      let preview = await DeliveredFilePage.shown(fileURL, size: blob.bytes.count)
      guard !Task.isCancelled else { return }
      switch preview {
      case .code(let code, let size): shown = .code(code, size: size)
      case .markdown(let blocks): shown = .markdown(blocks)
      case .web(let html): shown = .web(html)
      case .quickLook(let url): shown = .quickLook(url)
      case .longText(let size): shown = .longText(size: size)
      case .unshowable(let size): shown = .unshowable(size: size)
      case .missing: shown = .missing
      case .failed(let message): shown = .failed(message)
      default: shown = .unshowable(size: blob.bytes.count)
      }
    } catch is CancellationError {
    } catch let error as HostRequestError where error.code == "not_found" {
      shown = .missing
    } catch {
      guard !Task.isCancelled else { return }
      shown = .failed(host.words(for: error) ?? error.localizedDescription)
    }
  }

  private static func resolvedFileName(name: String, mimeType: String?) -> String {
    let cleaned = name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "\\", with: "_")
    if cleaned.contains(".") { return cleaned }
    let ext: String? =
      switch mimeType?.lowercased().split(separator: ";").first.map(String.init) {
      case "application/pdf": "pdf"
      case "text/markdown": "md"
      case "text/html": "html"
      case "text/csv": "csv"
      case "application/json": "json"
      case "text/plain": "txt"
      case "application/vnd.openxmlformats-officedocument.wordprocessingml.document": "docx"
      case "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet": "xlsx"
      case "application/vnd.openxmlformats-officedocument.presentationml.presentation": "pptx"
      default: nil
      }
    return ext.map { "\(cleaned).\($0)" } ?? cleaned
  }
}

/// A delivered web page, walled off as an artifact's page is: the same policy at its head, no data
/// kept, no channel to the app, nothing loaded but the CDN list, and no way to another page.
private struct DeliveredWebPage: UIViewRepresentable {
  let html: String

  final class Coordinator {
    let origin = UUID().uuidString.lowercased()
    lazy var guardian = ArtifactWebGuard(origin: origin)
  }

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeUIView(context: Context) -> UIView {
    let holder = UIView()
    let coordinator = context.coordinator
    Task {
      // Without the rule list there is no page.
      guard let configuration = await ArtifactWeb.walledConfiguration() else { return }
      let web = ArtifactWeb.webView(configuration, guard: coordinator.guardian)
      web.frame = holder.bounds
      web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      holder.addSubview(web)
      web.loadHTMLString(
        Artifacts.withLeadingHeadStart(html, ArtifactSchemeHandler.headStart),
        baseURL: URL(string: "\(ArtifactWeb.scheme)://\(coordinator.origin)/"))
    }
    return holder
  }

  func updateUIView(_ view: UIView, context: Context) {}
}
