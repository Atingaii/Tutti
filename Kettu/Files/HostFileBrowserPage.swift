import KettuKit
import SwiftUI
import UniformTypeIdentifiers

/// A computer's files, from its home folder or the one it was opened on: the way down as crumbs,
/// the folder's own search, opening, renaming and deleting, and at its end sending a file to this
/// folder and starting a session in it.
struct HostFileBrowserPage: View {
  let host: HostModel
  /// The folder to open first; nil for the home folder.
  var start: String?
  @Environment(AppModel.self) private var app
  @State private var roots: [HostFsRoot] = []
  @State private var home = ""
  @State private var sep = "/"
  @State private var currentPath = ""
  @State private var entries: [HostFsEntry] = []
  @State private var truncated = false
  @AppStorage("hostFiles.hidden") private var includeHidden = false
  @State private var query = ""
  @State private var load = LatestLoad()
  /// Ends the wait of whoever awaits the pending load, as pulling to refresh does.
  @State private var stopAwaiting: AsyncStream<Void>.Continuation?
  /// The first folder was given up on, so there is none to show.
  @State private var gaveUp = false
  @State private var error: String?
  @State private var downloadingPath: String?
  @State private var previewItem: SharedFileItem?
  @State private var shareItem: SharedFileItem?
  @State private var editingEntry: HostFsEntry?
  @State private var newFolderPrompt = false
  @State private var newFolderName = ""
  @State private var renameTarget: HostFsEntry?
  @State private var renameDraft = ""
  @State private var deleteTarget: HostFsEntry?
  @State private var tempFolders: [URL] = []
  @State private var picking = false
  @State private var sending = false
  @State private var packing = false

  private var filteredEntries: [HostFsEntry] {
    let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !needle.isEmpty else { return entries }
    return entries.filter { $0.name.lowercased().contains(needle) }
  }

  var body: some View {
    ScrollView {
      LazyVStack(spacing: 0) {
        SearchField(prompt: Text("Filter this folder"), text: $query)
          .padding(.horizontal, 16)
          .padding(.top, 4)
          .padding(.bottom, 8)
        if !currentPath.isEmpty { crumbs }
        if entries.isEmpty, load.pending != nil || !host.state.isConnected {
          LoadingRow(host: host).padding(.horizontal, 20).padding(.top, 20)
        } else if gaveUp, currentPath.isEmpty {
          Button("Try again") { Task { await reload(preferPending: true) } }
            .buttonStyle(.secondary(.small))
            .padding(.top, 20)
        } else if filteredEntries.isEmpty {
          Text(query.isEmpty ? "This folder is empty." : "Nothing here has that name.")
            .font(Typography.scaled(15, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        } else {
          ForEach(filteredEntries) { row($0) }
          if truncated {
            Text("Only the first \(entries.count) items are shown.")
              .font(Typography.facts)
              .foregroundStyle(Palette.ink3)
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(.horizontal, 20)
              .padding(.vertical, 12)
          }
        }
      }
    }
    .scrollDismissesKeyboard(.interactively)
    .background(Palette.app)
    .kettuNavigationTitle(Text("Files")) {
      HStack(spacing: 4) {
        HostIcon(host.info, size: 11, relativeTo: .caption)
        Text(verbatim: host.displayName).lineLimit(1)
      }
      .font(Typography.scaled(12.5, relativeTo: .caption))
      .foregroundStyle(Palette.ink3)
    }
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        PopButton {
          menu
        } label: {
          if packing { DotMatrix(phase: .fetch, size: 15, tint: Palette.ink) } else { Image(icon: .more) }
        }
        .disabled(currentPath.isEmpty || packing)
        .accessibilityLabel("More")
      }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if !currentPath.isEmpty, host.state.isConnected { bar }
    }
    .refreshable { await reload(preferPending: currentPath.isEmpty) }
    .task(id: host.state.isConnected) { if entries.isEmpty { await open(currentPath.isEmpty ? nil : currentPath) } }
    .onChange(of: includeHidden) {
      Task { await reload() }
    }
    .onDisappear {
      giveUp()
      cleanupTemp()
    }
    .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { send($0) }
    .sheet(item: $previewItem) { item in
      NavigationStack {
        QuickLookPreview(url: item.url)
          .ignoresSafeArea(edges: .bottom)
          .kettuNavigationTitle(Text(verbatim: item.name), ground: Color(.systemBackground))
          .navigationBarTitleDisplayMode(.inline)
          .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
              ShareLink(item: item.url, preview: SharePreview(item.name)) {
                Label("Share", image: .share)
              }
            }
            ToolbarItem(placement: .cancellationAction) {
              Button("Done") { previewItem = nil }
            }
          }
      }
    }
    .sheet(item: $shareItem) { item in
      ActivityShareSheet(url: item.url)
    }
    .sheet(item: $editingEntry) { entry in
      NavigationStack {
        HostFsTextEditorPage(host: host, entry: entry) {
          Task { await reload() }
        }
      }
    }
    .alert("New folder", isPresented: $newFolderPrompt) {
      TextField("Folder name", text: $newFolderName)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
      Button("Cancel", role: .cancel) {}
      Button("Create") {
        let trimmed = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        Task { await createFolder(named: trimmed) }
      }
    }
    .alert("Rename", isPresented: Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })) {
      TextField("New name", text: $renameDraft)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
      Button("Cancel", role: .cancel) { renameTarget = nil }
      Button("Rename") {
        if let target = renameTarget {
          let next = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
          renameTarget = nil
          if !next.isEmpty, next != target.name {
            Task { await renameEntry(target, to: next) }
          }
        }
      }
    }
    .alert(
      Text("Delete \(deleteTarget?.name ?? "")?"),
      isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } })
    ) {
      Button("Cancel", role: .cancel) { deleteTarget = nil }
      Button("Delete", role: .destructive) {
        if let target = deleteTarget {
          deleteTarget = nil
          Task { await deleteEntry(target) }
        }
      }
    } message: {
      Text("This moves the item to Trash on \(host.displayName) when available.")
    }
    .failureAlert($error)
    .stillWaitingAlert(asksToWait, host: host, keepWaiting: { load.keepWaiting() }, cancel: cancelLoad)
  }

  /// Only one thing asks at a time: the notice waits behind a failure, another prompt or a sheet.
  private var asksToWait: Bool {
    load.asks && host.state.isConnected && error == nil && !newFolderPrompt && renameTarget == nil
      && deleteTarget == nil && editingEntry == nil && previewItem == nil && shareItem == nil && !picking
  }

  // MARK: The way here

  /// "Home › code › habit-tracker": each folder on the way down opens again.
  private var crumbs: some View {
    let steps = steps
    return HStack(spacing: 0) {
      crumbTrail(steps)
      // A folder with a row of its own says so there; a crumb or a place from the menu says it here.
      if let target = load.pending?.target, target != currentPath,
        !filteredEntries.contains(where: { $0.path == target })
      {
        DotMatrix(phase: .fetch, size: 14, tint: Palette.ink3)
          .padding(.trailing, 20)
          .accessibilityElement()
          .accessibilityLabel("Loading")
      }
    }
  }

  private func crumbTrail(_ steps: [(name: String, path: String)]) -> some View {
    ScrollViewReader { proxy in
      ScrollView(.horizontal) {
        HStack(spacing: 6) {
          ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
            if index > 0 {
              Image(icon: .chevronRight).font(Typography.icon(12, .semibold)).foregroundStyle(Palette.faint)
            }
            Button {
              Task { await open(step.path) }
            } label: {
              Text(verbatim: step.name)
                .fontWeight(index == steps.count - 1 ? .semibold : .regular)
                .foregroundStyle(index == steps.count - 1 ? Palette.ink : Palette.ink3)
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .id(index)
          }
        }
        .font(Typography.scaled(14, relativeTo: .footnote))
      }
      .scrollIndicators(.hidden)
      .contentMargins(.horizontal, 20, for: .scrollContent)
      .onChange(of: currentPath, initial: true) { proxy.scrollTo(steps.count - 1, anchor: .trailing) }
    }
  }

  private var steps: [(name: String, path: String)] {
    let base: (name: String, path: String)
    if !home.isEmpty, currentPath == home || currentPath.hasPrefix(home + sep) {
      base = (String(localized: "Home"), home)
    } else if let root = roots.filter({ currentPath.hasPrefix($0.path) }).max(by: { $0.path.count < $1.path.count }) {
      base = (root.label, root.path)
    } else {
      base = (host.displayName, sep)
    }
    var steps = [base]
    var path = base.path
    for part in currentPath.dropFirst(base.path.count).split(separator: Character(sep)) {
      path += (path.hasSuffix(sep) ? "" : sep) + part
      steps.append((String(part), path))
    }
    return steps
  }

  private var menu: [PopItem] {
    var items: [PopItem] = [
      .row(String(localized: "New folder"), icon: .folderAdd) {
        newFolderName = ""
        newFolderPrompt = true
      },
      .row(String(localized: "Save folder as ZIP"), icon: .download) { shareFolder() },
      .row(String(localized: "Copy path"), icon: .copy) { UIPasteboard.general.string = currentPath },
      .row(String(localized: "Hidden files"), icon: .eye, on: includeHidden) { includeHidden.toggle() },
    ]
    if roots.count > 1 {
      items.append(.line)
      items += roots.map { root in
        .row(root.label, icon: icon(forRoot: root.kind), on: currentPath == root.path) {
          Task { await open(root.path) }
        }
      }
    }
    return items
  }

  /// Sending needs a project around the folder; the computer takes files nowhere else.
  private var bar: some View {
    GlassBar {
      if project != nil {
        Button {
          picking = true
        } label: {
          HStack(spacing: 7) {
            if sending { DotMatrix(phase: .fetch, size: 14, tint: Palette.ink2) } else { Image(icon: .upload) }
            Text("Send a file here")
          }
        }
        .buttonStyle(.secondary(fill: true, pill: true))
        .disabled(sending)
      }
      Button(action: startSession) {
        Label("New session here", image: .newSession)
      }
      .buttonStyle(.secondary(fill: true, pill: true))
    }
  }

  // MARK: Rows

  private func row(_ entry: HostFsEntry) -> some View {
    Button {
      Task { if entry.isDirectory { await open(entry.path) } else { await openFile(entry) } }
    } label: {
      HStack(spacing: 12) {
        Image(icon: entry.isDirectory ? .folder : fileIcon(for: entry.name))
          .font(Typography.icon(20)).foregroundStyle(Palette.ink3).frame(width: 22)
        Text(verbatim: entry.name)
          .font(Typography.scaled(16, relativeTo: .callout))
          .foregroundStyle(entry.hidden ? Palette.ink3 : Palette.ink)
          .lineLimit(1)
          .truncationMode(.middle)
        Spacer(minLength: 8)
        if downloadingPath == entry.path || load.pending?.target == entry.path {
          DotMatrix(phase: .fetch, size: 14, tint: Palette.ink3)
            .accessibilityElement()
            .accessibilityLabel("Loading")
        } else {
          Text(verbatim: facts(entry)).font(Typography.facts).foregroundStyle(Palette.ink3).monospacedDigit()
            .lineLimit(1).layoutPriority(1)
        }
        if entry.isDirectory {
          Image(icon: .chevronRight).font(Typography.icon(14, .semibold)).foregroundStyle(Palette.faint)
        }
      }
      .padding(.horizontal, 20)
      .frame(minHeight: 52)
      .overlay(alignment: .bottom) {
        Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 54)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(PanelRowStyle())
    .contextMenu { actions(entry) }
  }

  /// "4 KB · yesterday"; a folder only says when it last changed.
  private func facts(_ entry: HostFsEntry) -> String {
    let changed = entry.mtimeMs > 0 ? ActivityTime.text(entry.mtimeMs) : nil
    return [entry.isDirectory ? nil : LoadText.diskBytes(Double(entry.size)), changed].compactMap(\.self).joined(
      separator: " · ")
  }

  @ViewBuilder private func actions(_ entry: HostFsEntry) -> some View {
    if entry.isDirectory {
      ShareLink(
        item: HostFolderArchiveExport(
          client: host.client, projectPath: nil, paths: [entry.path], archiveName: "\(entry.name).zip"),
        preview: SharePreview("\(entry.name).zip")
      ) {
        Label("Save as ZIP…", image: .download)
      }
    } else {
      Button {
        Task { await downloadAndOpen(entry, shareOnly: true) }
      } label: {
        Label("Share…", image: .share)
      }
      Button {
        editingEntry = entry
      } label: {
        Label("Edit as text", image: .fileEdit)
      }
    }
    Button {
      UIPasteboard.general.string = entry.path
    } label: {
      Label("Copy path", image: .copy)
    }
    Button {
      renameTarget = entry
      renameDraft = entry.name
    } label: {
      Label("Rename", image: .rename)
    }
    Divider()
    Button(role: .destructive) {
      deleteTarget = entry
    } label: {
      Label("Delete", image: .trash)
    }
  }

  private func icon(forRoot kind: String) -> ImageResource {
    switch kind {
    case "home": .home
    case "downloads": .download
    case "documents": .doc
    case "drive", "root": .hardDrive
    default: .folder
    }
  }

  private func fileIcon(for name: String) -> ImageResource {
    if FilePath.isImage(name) { return .image }
    if FilePath.isDocument(name) { return .pdf }
    if FilePath.isPlayable(name) { return .video }
    switch (name as NSString).pathExtension.lowercased() {
    case "md", "txt", "rtf": return .doc
    case "swift", "ts", "tsx", "js", "jsx", "json", "py", "go", "rs", "rb", "java", "kt", "c", "h", "cpp", "css",
      "html",
      "sh", "toml", "xml":
      return .code
    default: return .file
    }
  }

  // MARK: Reading and changing

  /// Reads the current folder again; only an empty initial load retries a pending target.
  private func reload(preferPending: Bool = false) async {
    await open(load.reloadTarget(currentPath: currentPath, preferPending: preferPending), again: true)
  }

  /// Opens a folder, the one the page starts at for nil, and returns once it is answered, replaced
  /// or given up. The request runs in a task of its own, which outlives the view's.
  private func open(_ path: String?, again: Bool = false) async {
    guard let ticket = load.begin(path, again: again) else { return }
    stopAwaiting?.finish()
    let (ended, end) = AsyncStream<Void>.makeStream()
    stopAwaiting = end
    gaveUp = false
    let notice = Task {
      try await Task.sleep(for: LatestLoad.noticeAfter)
      load.overdue(ticket)
    }
    Task {
      defer {
        notice.cancel()
        end.finish()
      }
      await read(ticket)
    }
    for await _ in ended {}
  }

  private func read(_ ticket: LatestLoad.Ticket) async {
    do {
      if home.isEmpty {
        let result = try await host.client.fsRoots()
        roots = result.roots
        sep = result.sep
        home = result.home
      }
      guard load.pending == ticket else { return }
      let first = home.isEmpty ? roots.first?.path ?? "/" : home
      let listing: HostFsListDirResult
      do {
        listing = try await host.client.fsListDir(path: ticket.target ?? start ?? first, includeHidden: includeHidden)
      } catch {
        // The folder the page was to open on cannot be read: the home folder stands in.
        guard load.pending == ticket, ticket.target == nil, start != nil else { throw error }
        listing = try await host.client.fsListDir(path: first, includeHidden: includeHidden)
      }
      guard load.finish(ticket) else { return }
      if listing.path != currentPath { query = "" }
      currentPath = listing.path
      entries = listing.entries
      truncated = listing.truncated
      error = nil
    } catch {
      guard load.finish(ticket) else { return }
      self.error = error.localizedDescription
    }
  }

  private func cancelLoad() {
    gaveUp = true
    giveUp()
  }

  private func giveUp() {
    load.cancel()
    stopAwaiting?.finish()
  }

  private func openFile(_ entry: HostFsEntry) async {
    if FilePath.isDocument(entry.name) || FilePath.isImage(entry.name) || FilePath.isPlayable(entry.name) {
      await downloadAndOpen(entry, shareOnly: false)
      return
    }
    if entry.size <= 1024 * 1024 {
      editingEntry = entry
    } else {
      await downloadAndOpen(entry, shareOnly: true)
    }
  }

  private func downloadAndOpen(_ entry: HostFsEntry, shareOnly: Bool) async {
    downloadingPath = entry.path
    defer { downloadingPath = nil }
    do {
      let downloaded = try await host.client.downloadFileToTemp(path: entry.path)
      tempFolders.append(downloaded.url.deletingLastPathComponent())
      let item = SharedFileItem(url: downloaded.url, name: downloaded.name)
      if shareOnly {
        shareItem = item
      } else {
        previewItem = item
      }
    } catch {
      self.error = error.localizedDescription
    }
  }

  private func createFolder(named name: String) async {
    let target = currentPath.hasSuffix(sep) ? currentPath + name : currentPath + sep + name
    do {
      try await host.client.fsMkdir(path: target)
      await reload()
    } catch {
      self.error = error.localizedDescription
    }
  }

  private func renameEntry(_ entry: HostFsEntry, to newName: String) async {
    let target = currentPath.hasSuffix(sep) ? currentPath + newName : currentPath + sep + newName
    do {
      try await host.client.fsRename(from: entry.path, to: target)
      await reload()
    } catch {
      self.error = error.localizedDescription
    }
  }

  private func deleteEntry(_ entry: HostFsEntry) async {
    do {
      try await host.client.fsDelete(paths: [entry.path], permanently: false)
      await reload()
    } catch {
      self.error = error.localizedDescription
    }
  }

  private func cleanupTemp() {
    let folders = tempFolders
    tempFolders = []
    guard !folders.isEmpty else { return }
    Task.detached(priority: .utility) {
      for folder in folders { try? FileManager.default.removeItem(at: folder) }
    }
  }

  // MARK: Sending and starting here

  /// Files land only inside a project, where the computer keeps what its devices may write.
  private func send(_ picked: Result<[URL], any Error>) {
    guard case .success(let urls) = picked, let project, let prefix = pathInProject else {
      if case .failure(let error) = picked { self.error = error.localizedDescription }
      return
    }
    sending = true
    Task {
      defer { sending = false }
      do {
        for url in urls {
          let data = try await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return try AttachmentFile.readBoundedBytes(at: url, maxBytes: ByteStreams.maxUpload)
          }.value
          try await host.client.sendFile(project: project, path: prefix + url.lastPathComponent, bytes: data)
        }
        await reload()
      } catch AttachmentFile.ReadFailure.tooLarge {
        error = RemoteChannel.tooLarge
      } catch {
        self.error = error.localizedDescription
      }
    }
  }

  /// The project this folder is in: the deepest when one holds another.
  private var project: String? {
    host.projects.filter { !$0.missing && (currentPath == $0.path || currentPath.hasPrefix($0.path + sep)) }
      .max { $0.path.count < $1.path.count }?.path
  }

  /// This folder's path from its project's, ending in a separator; empty at the project itself.
  private var pathInProject: String? {
    guard let project else { return nil }
    let rest = currentPath.dropFirst(project.count).trimmingPrefix(sep)
    return rest.isEmpty ? "" : String(rest) + sep
  }

  /// A folder that is no project yet becomes one first, as opening it on the computer would do.
  private func startSession() {
    let path = currentPath
    Task {
      do {
        if !host.projects.contains(where: { $0.path == path }) { _ = try await host.client.addProject(path) }
        app.startNewSession(NewSessionTarget(hostId: host.id, projectPath: path))
      } catch {
        self.error = error.localizedDescription
      }
    }
  }

  private func shareFolder() {
    let name = currentPath.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? "archive"
    packing = true
    Task {
      defer { packing = false }
      do {
        let url = try await HostFolderArchiveExport(
          client: host.client, projectPath: nil, paths: [currentPath], archiveName: "\(name).zip"
        ).file()
        tempFolders.append(url.deletingLastPathComponent())
        shareItem = SharedFileItem(url: url, name: url.lastPathComponent)
      } catch {
        self.error = error.localizedDescription
      }
    }
  }
}

/// Inline text reader & editor for any text file opened via `HostFileBrowserPage`.
private struct HostFsTextEditorPage: View {
  let host: HostModel
  let entry: HostFsEntry
  let onSaved: () -> Void
  @State private var text = ""
  @State private var originalText = ""
  @State private var version: String?
  @State private var editable = false
  @State private var loading = true
  @State private var saving = false
  @State private var loadError: String?
  @State private var error: String?
  @State private var confirmDiscard = false
  @Environment(\.dismiss) private var dismiss

  private var isDirty: Bool { editable && text != originalText }

  var body: some View {
    Group {
      if loading {
        ProgressView()
      } else if let loadError {
        ContentUnavailableView {
          Label("Couldn't read file", image: .alert)
        } description: {
          Text(verbatim: loadError)
        } actions: {
          Button("Try again") { Task { await load() } }
        }
      } else if editable {
        TextEditor(text: $text)
          .font(Typography.mono(13.5, relativeTo: .body))
          .padding(.horizontal, 12)
      } else {
        ScrollView {
          Text(verbatim: text)
            .font(Typography.mono(13.5, relativeTo: .body))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
      }
    }
    .kettuNavigationTitle(Text(verbatim: entry.name), ground: Color(.systemBackground))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button("Close") {
          if isDirty {
            confirmDiscard = true
          } else {
            dismiss()
          }
        }
        .disabled(saving)
      }
      if editable {
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") { Task { await save() } }
            .disabled(!isDirty || saving)
        }
      }
    }
    .interactiveDismissDisabled(isDirty || saving)
    .task { await load() }
    .alert("Save changes to \(entry.name)?", isPresented: $confirmDiscard) {
      Button("Don't save", role: .destructive) { dismiss() }
      Button("Save") { Task { await saveAndDismiss() } }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Your changes are lost if you don't save them.")
    }
    .failureAlert($error)
  }

  private func load() async {
    loading = true
    loadError = nil
    defer { loading = false }
    do {
      switch try await host.client.fsRead(path: entry.path, asText: true) {
      case .text(_, _, let body, let ver, let canEdit):
        text = body
        originalText = body
        version = ver
        editable = canEdit && entry.writable
      default:
        loadError = String(localized: "This file cannot be displayed as text.")
      }
    } catch {
      loadError = error.localizedDescription
    }
  }

  private func save() async {
    saving = true
    defer { saving = false }
    // What is typed while the write is out is still unsaved.
    let sent = text
    do {
      let written = try await host.client.fsWrite(path: entry.path, text: sent, version: version)
      version = written.version
      originalText = sent
      onSaved()
    } catch {
      self.error = error.localizedDescription
    }
  }

  private func saveAndDismiss() async {
    await save()
    if !isDirty, error == nil { dismiss() }
  }
}
