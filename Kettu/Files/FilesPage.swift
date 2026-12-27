import KettuKit
import SwiftUI

/// A file the page pushes: its preview, at a line when a search found it there, or straight into
/// the editor right after creating a new file.
struct FileTarget: Hashable, Identifiable {
  var path: String
  var line: Int?
  var editOnOpen: Bool = false

  var id: String { "\(path):\(line ?? 0):\(editOnOpen ? 1 : 0)" }
}

private struct NewItemTarget: Identifiable {
  var folder: String
  var isFolder: Bool
  var id: String { "\(folder)#\(isFolder)" }
}

private struct FilterKey: Equatable {
  var query: String
  var list: FileList?
  var showHidden: Bool
  var showIgnored: Bool
  var folderReadsVersion: Int
}

/// The session's project on the host as a tree: changed files carry git's letter in its color,
/// folders that hold changes a dot, and the filter matches as it is typed; `?` first searches
/// inside the files on the host. Files and folders can be created, renamed, deleted, and edited.
struct FilesPage: View {
  let session: SessionModel
  @State private var model: FilesModel
  @State private var opened: FileTarget?
  @State private var viewing: MediaTarget?
  @State private var showing: Showing = .all
  /// Pushes the session's terminals once Open in terminal made one.
  @State private var terminalOpened = false
  @State private var newItem: NewItemTarget?
  @State private var renamingPath: String?
  @State private var renameDraft = ""
  @State private var deletingPath: String?
  @State private var deletingPermanentlyPath: String?
  @State private var fileActionError: String?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dismiss) private var dismiss
  @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 34
  @ScaledMetric(relativeTo: .body) private var indent: CGFloat = 18

  /// The tree of every file, or only the files with uncommitted changes.
  private enum Showing: Hashable { case changes, all }

  /// Whether a file can be mentioned in the session's composer; not from a task's panel.
  private let mentions: Bool

  init(session: SessionModel, projectPath: String, mentions: Bool = true) {
    self.session = session
    self.mentions = mentions
    _model = State(initialValue: FilesModel(host: session.host, projectPath: projectPath))
  }

  private var host: HostModel { session.host }

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        VStack(spacing: 0) {
          filterField
          if model.query.isEmpty && !model.offline { showingPicker }
          content
        }
        .padding(.bottom, 24)
      }
      .refreshable { await model.load() }
      .scrollDismissesKeyboard(.immediately)
      .onChange(of: model.revealCount) {
        withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(model.selected, anchor: .center) }
      }
    }
    .kettuSafeAreaBar(edge: .top) {
      if model.offline {
        OfflineCapsule(host: host, since: host.cachedAt)
          .padding(.top, 2)
          .padding(.bottom, 8)
      }
    }
    .panelPage(Text("Files"), subtitle: host.projectName(model.projectPath))
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) { moreMenu }
    }
    .navigationDestination(item: $opened) { target in
      FilePreview(host: host, projectPath: model.projectPath, target: target, change: model.changes[target.path])
    }
    .task { await model.load() }
    .task { await model.follow() }
    .task(
      id: FilterKey(
        query: model.query,
        list: model.list,
        showHidden: model.showHidden,
        showIgnored: model.showIgnored,
        folderReadsVersion: model.folderReadsVersion
      )
    ) { await model.update(for: model.query) }
    .onDisappear { model.stopWatching() }
    .navigationDestination(isPresented: $terminalOpened) {
      SessionPanelPage(panel: .surfaces, session: session)
    }
    .sheet(item: $newItem) { target in
      NewFileItemSheet(
        model: model,
        folder: target.folder,
        isFolder: target.isFolder
      ) { createdPath in
        newItem = nil
        if !target.isFolder {
          opened = FileTarget(path: createdPath, editOnOpen: true)
        }
      }
    }
    .alert(
      "Rename",
      isPresented: Binding(get: { renamingPath != nil }, set: { if !$0 { renamingPath = nil } })
    ) {
      TextField("Name", text: $renameDraft)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
      Button("Rename") {
        guard let target = renamingPath else { return }
        let name = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        renamingPath = nil
        Task { await performRename(at: target, to: name) }
      }
      .disabled(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || renameDraft.contains("/"))
      Button("Cancel", role: .cancel) { renamingPath = nil }
    } message: {
      if let target = renamingPath {
        Text("Enter a new name for “\(FilePath.name(target))”.")
      }
    }
    .alert(
      deletingPath.map { Text("Delete “\(FilePath.name($0))”?") } ?? Text("Delete?"),
      isPresented: Binding(get: { deletingPath != nil }, set: { if !$0 { deletingPath = nil } })
    ) {
      Button("Move to Trash", role: .destructive) {
        guard let target = deletingPath else { return }
        deletingPath = nil
        Task { await performDelete(at: target, permanently: false) }
      }
      Button("Cancel", role: .cancel) { deletingPath = nil }
    } message: {
      Text("You can put it back from the Trash on \(host.displayName).")
    }
    .alert(
      deletingPermanentlyPath.map { Text("Delete “\(FilePath.name($0))” for good?") } ?? Text("Delete for good?"),
      isPresented: Binding(
        get: { deletingPermanentlyPath != nil }, set: { if !$0 { deletingPermanentlyPath = nil } })
    ) {
      Button("Delete for good", role: .destructive) {
        guard let target = deletingPermanentlyPath else { return }
        deletingPermanentlyPath = nil
        Task { await performDelete(at: target, permanently: true) }
      }
      Button("Cancel", role: .cancel) { deletingPermanentlyPath = nil }
    } message: {
      Text("\(host.displayName) couldn't move it to the Trash. Deleting it for good can't be undone.")
    }
    .failureAlert($fileActionError)
    .fullScreenCover(item: $viewing) { target in
      MediaViewer(host: host, items: target.items, start: target.index) { path in
        viewing = nil
        opened = nil
        model.reveal(path)
      }
    }
  }

  // MARK: Parts

  private var moreMenu: some View {
    PopButton(items: {
      var items: [PopItem] = []
      if !model.offline {
        items = [
          .row(String(localized: "New file"), icon: .fileAdd) { newItem = NewItemTarget(folder: "", isFolder: false) },
          .row(String(localized: "New folder"), icon: .folderAdd) {
            newItem = NewItemTarget(folder: "", isFolder: true)
          },
          .line,
        ]
      }
      return items + [
        .row(String(localized: "Show hidden files"), icon: .eye, on: model.showHidden, stays: true) {
          model.showHidden.toggle()
        },
        .row(String(localized: "Show ignored files"), icon: .eyeOff, on: model.showIgnored, stays: true) {
          model.showIgnored.toggle()
        },
        .row(String(localized: "Collapse all"), icon: .shrink, disabled: model.expanded.isEmpty) {
          withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { model.collapseAll() }
        },
      ]
    }) {
      Image(icon: .more)
    }
    .accessibilityLabel("More")
  }

  private var filterField: some View {
    HStack(spacing: 7) {
      Image(icon: .search).font(Typography.icon(17)).foregroundStyle(Palette.ink3)
      TextField(
        "Filter, or ? to search in files", text: $model.query,
        prompt: (model.offline ? Text("Filter loaded files") : Text("Filter, or ? to search in files"))
          .foregroundStyle(Palette.ink3)
      )
      .font(Typography.scaled(16, relativeTo: .body))
      .foregroundStyle(Palette.ink)
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
      .submitLabel(.search)
      if !model.query.isEmpty {
        Button {
          model.query = ""
        } label: {
          Image(icon: .xCircle)
            .font(Typography.icon(16))
            .foregroundStyle(.tertiary)
            .frame(width: 32, height: 38)
        }
        .accessibilityLabel("Clear")
      }
    }
    .lineLimit(1)
    .padding(.leading, 11)
    .padding(.trailing, model.query.isEmpty ? 11 : 3)
    .frame(minHeight: 38)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .padding(.horizontal, 16)
    .padding(.top, 6)
  }

  /// Changes with their count, or every file.
  private var showingPicker: some View {
    Segmented(selection: $showing, options: [.changes, .all], small: true) { option in
      switch option {
      case .changes:
        model.changes.isEmpty
          ? Text("Changes")
          : Text("Changes \(Text(verbatim: "\(model.changes.count)").foregroundStyle(Palette.faint))")
      case .all: Text("All files")
      }
    }
    .padding(.horizontal, 16)
    .padding(.top, 12)
    .padding(.bottom, 2)
  }

  @ViewBuilder private var content: some View {
    if let list = model.list {
      VStack(alignment: .leading, spacing: 0) {
        results(list)
        if list.truncated {
          note(Text("This project has more files than the list shows."))
        }
        if model.offline {
          note(
            Text(
              "Only what was opened before is here; contents search, Changes, Terminal and Devices wait for the computer."
            ))
        }
      }
    } else if model.offline {
      PanelEmpty(
        icon: .folder, title: Text("Waiting for \(host.displayName)"),
        detail: Text(
          "This iPhone hasn't loaded this project's files yet. They show once the computer is online."))
    } else if let failure = model.failure {
      PanelEmpty(icon: .folder, title: Text("Couldn't load the files"), detail: Text(failure)) {
        Button("Try again") { Task { await model.load() } }
      }
    } else {
      ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
    }
  }

  @ViewBuilder private func results(_ list: FileList) -> some View {
    if FilesModel.searchText(model.query) != nil {
      searchResults
    } else if model.query.trimmingCharacters(in: .whitespaces).isEmpty && showing == .changes {
      if model.changes.isEmpty {
        note(Text("No uncommitted changes."))
      } else {
        LazyVStack(spacing: 0) {
          ForEach(model.changes.keys.sorted(), id: \.self) { path in fileRow(path, positions: []) }
        }
        .padding(.top, 8)
      }
    } else if model.query.trimmingCharacters(in: .whitespaces).isEmpty {
      let rows = model.treeRows
      if rows.isEmpty {
        emptyTreeNote
      } else {
        let folders = model.changedFolders
        LazyVStack(spacing: 0) {
          ForEach(rows) { row in
            treeRow(row, changedFolders: folders)
            if row.isFolder, model.expanded.contains(row.path) {
              if let error = model.folderReadErrors[row.path] {
                folderStatusRow(depth: row.depth + 1, message: Text(error), retryFolder: row.path)
              } else if model.folderReads[row.path]?.truncated == true {
                folderStatusRow(
                  depth: row.depth + 1,
                  message: Text("This folder has more files than the list shows."),
                  retryFolder: nil
                )
              }
            }
          }
        }
        .padding(.top, 8)
      }
    } else if let filtered = model.filtered {
      if filtered.total == 0 {
        note(Text("No file matches “\(model.query.trimmingCharacters(in: .whitespaces))”."))
      } else {
        LazyVStack(spacing: 0) {
          ForEach(filtered.matches, id: \.path) { match in
            fileRow(match.path, positions: match.positions)
          }
        }
        .padding(.top, 8)
        if filtered.total > filtered.matches.count {
          note(Text("\(filtered.total - filtered.matches.count) more; type more to narrow it down."))
        }
      }
    }
  }

  @ViewBuilder private var emptyTreeNote: some View {
    let showIgnoredAction = model.hasFilterableIgnoredEntries
    let showHiddenAction = model.hasFilterableHiddenEntries
    if showIgnoredAction || showHiddenAction {
      VStack(alignment: .leading, spacing: 10) {
        Text(emptyFilterMessage(ignored: showIgnoredAction, hidden: showHiddenAction))
          .font(.footnote)
          .foregroundStyle(.secondary)
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 8) {
            emptyFilterButtons(ignored: showIgnoredAction, hidden: showHiddenAction)
          }
          VStack(alignment: .leading, spacing: 8) {
            emptyFilterButtons(ignored: showIgnoredAction, hidden: showHiddenAction)
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 24)
      .padding(.top, 12)
    } else {
      note(Text("No files in this project."))
    }
  }

  private func emptyFilterMessage(ignored: Bool, hidden: Bool) -> LocalizedStringKey {
    switch (ignored, hidden) {
    case (true, true): "All files in this project are hidden or ignored."
    case (true, false): "All files in this project are ignored by .gitignore."
    case (false, true): "All files in this project are hidden."
    case (false, false): "No files in this project."
    }
  }

  @ViewBuilder private func emptyFilterButtons(ignored: Bool, hidden: Bool) -> some View {
    if ignored {
      Button("Show ignored files") {
        model.showIgnored = true
      }
      .buttonStyle(.secondary(.small))
    }
    if hidden {
      Button("Show hidden files") {
        model.showHidden = true
      }
      .buttonStyle(.secondary(.small))
    }
  }

  private func folderStatusRow(depth: Int, message: Text, retryFolder: String?) -> some View {
    HStack(spacing: 8) {
      message
        .font(.footnote)
        .foregroundStyle(.secondary)
        .lineLimit(2)
      Spacer(minLength: 8)
      if let retryFolder, !model.offline {
        Button("Try again") {
          Task { await model.loadFolder(retryFolder, force: true) }
        }
        .buttonStyle(.secondary(.small))
      }
    }
    .padding(.leading, 16 + CGFloat(depth) * indent + Typography.iconSpace(14) + 8)
    .padding(.trailing, 20)
    .padding(.vertical, 6)
  }

  private func note(_ text: Text) -> some View {
    text
      .font(.footnote)
      .foregroundStyle(.secondary)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 24)
      .padding(.top, 12)
  }

  /// A picture or video opens in the viewer, with the others in its folder to swipe through,
  /// each read with `media.read` and no session; any other file in the preview.
  private func open(_ path: String) {
    guard let item = MediaItem(path: path, projectPath: model.projectPath, sessionId: nil) else {
      opened = FileTarget(path: path)
      return
    }
    let items = model.mediaBeside(path).compactMap {
      MediaItem(path: $0, projectPath: model.projectPath, sessionId: nil)
    }
    viewing = MediaTarget(items: items, index: items.firstIndex(of: item) ?? 0)
  }

  private func treeRow(_ row: FileTree.Row, changedFolders: Set<String>) -> some View {
    let open = model.expanded.contains(row.path)
    let change = row.isFolder ? nil : model.changes[row.path]
    let loading = row.isFolder && model.loadingFolders.contains(row.path)
    return Button {
      if row.isFolder {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { model.toggle(row.path) }
      } else if change != .deleted {
        self.open(row.path)
      }
    } label: {
      HStack(spacing: 8) {
        Image(icon: open ? .chevronDown : .chevronRight)
          .font(Typography.icon(13))
          .foregroundStyle(Palette.faint)
          .frame(width: Typography.iconSpace(14))
          .opacity(row.isFolder ? 1 : 0)
        if row.isFolder {
          Image(icon: open ? .folderOpen : .folder)
            .font(Typography.icon(18))
            .foregroundStyle(row.isIgnored ? Palette.faint : Palette.iconInk)
            .frame(width: Typography.iconSpace(20))
        } else {
          TreeMark(name: FilePath.name(row.path), ignored: row.isIgnored)
        }
        TreeName(name: FilePath.name(row.path), change: change, folder: row.isFolder, ignored: row.isIgnored)
        Spacer(minLength: 8)
        if loading {
          ProgressView().controlSize(.mini)
        } else if let change {
          ChangeLetter(status: change)
        } else if row.isFolder && changedFolders.contains(row.path) {
          Circle().fill(Palette.limitWarn).frame(width: 6, height: 6).frame(width: 14)
            .accessibilityLabel("Holds changes")
        }
      }
      .padding(.leading, 16 + CGFloat(row.depth) * indent)
      .padding(.trailing, 20)
      .frame(minHeight: rowHeight)
    }
    .buttonStyle(PanelRowStyle(selected: model.selected == row.path))
    .contextMenu {
      if row.isFolder {
        folderActions(row.path)
      } else if change != .deleted {
        fileActions(row.path)
      }
    } preview: {
      LiftedRow(path: row.path, change: change, ignored: row.isIgnored)
    }
    .accessibilityValue(row.isFolder ? (open ? Text("Expanded") : Text("Collapsed")) : Text(verbatim: ""))
    .id(row.path)
  }

  @ViewBuilder private func folderActions(_ path: String) -> some View {
    if !model.offline {
      Button {
        newItem = NewItemTarget(folder: path, isFolder: false)
      } label: {
        Label("New file", image: .fileAdd)
      }
      Button {
        newItem = NewItemTarget(folder: path, isFolder: true)
      } label: {
        Label("New folder", image: .folderAdd)
      }
      Divider()
    }
    Button {
      UIPasteboard.general.string = Self.absolute(path, in: model.projectPath)
    } label: {
      Label("Copy path", image: .copy)
    }
    Button {
      UIPasteboard.general.string = path
    } label: {
      Label("Copy relative path", image: .copy)
    }
    if host.terminalAllowed && !model.offline {
      Button {
        Task { await openTerminal(inFolder: path) }
      } label: {
        Label("Open in terminal", image: .terminal)
      }
    }
    if !model.offline {
      ShareLink(
        item: HostFolderArchiveExport(
          client: host.client, projectPath: model.projectPath, paths: [path],
          archiveName: "\(FilePath.name(path)).zip"),
        preview: SharePreview("\(FilePath.name(path)).zip")
      ) {
        Label("Download as ZIP…", image: .download)
      }
      Divider()
      Button {
        renameDraft = FilePath.name(path)
        renamingPath = path
      } label: {
        Label("Rename", image: .rename)
      }
      Button(role: .destructive) {
        deletingPath = path
      } label: {
        Label("Delete", image: .trash)
      }
    }
  }

  @ViewBuilder private func fileActions(_ path: String) -> some View {
    if !model.offline {
      let parent = FilePath.folder(path)
      Button {
        newItem = NewItemTarget(folder: parent, isFolder: false)
      } label: {
        Label("New file", image: .fileAdd)
      }
      Button {
        newItem = NewItemTarget(folder: parent, isFolder: true)
      } label: {
        Label("New folder", image: .folderAdd)
      }
      Divider()
    }
    Button {
      UIPasteboard.general.string = Self.absolute(path, in: model.projectPath)
    } label: {
      Label("Copy path", image: .copy)
    }
    Button {
      UIPasteboard.general.string = path
    } label: {
      Label("Copy relative path", image: .copy)
    }
    if mentions {
      Button {
        mention(path)
      } label: {
        Label("Mention in the conversation", image: .at)
      }
    }
    if host.terminalAllowed && !model.offline {
      Button {
        Task { await openTerminal(beside: path) }
      } label: {
        Label("Open in terminal", image: .terminal)
      }
    }
    ShareLink(
      item: HostFileExport(client: host.client, projectPath: model.projectPath, path: path),
      preview: SharePreview(FilePath.name(path))
    ) {
      Label("Share…", image: .share)
    }
    if !model.offline {
      Divider()
      Button {
        renameDraft = FilePath.name(path)
        renamingPath = path
      } label: {
        Label("Rename", image: .rename)
      }
      Button(role: .destructive) {
        deletingPath = path
      } label: {
        Label("Delete", image: .trash)
      }
    }
  }

  /// The file's path on the computer, for pasting into a shell there.
  private static func absolute(_ path: String, in projectPath: String) -> String {
    projectPath.hasSuffix("/") ? projectPath + path : projectPath + "/" + path
  }

  /// A new terminal of the session's, started in the file's folder, then the session's terminals.
  private func openTerminal(beside path: String) async {
    await openTerminal(inFolder: FilePath.folder(path))
  }

  private func openTerminal(inFolder folder: String) async {
    guard let terminals = TerminalsModel.of(host) else { return }
    await terminals.create(
      in: model.projectPath, folder: folder.isEmpty ? nil : folder, sessionId: session.id, cols: 80, rows: 24)
    if terminals.error == nil { terminalOpened = true }
  }

  private func performRename(at path: String, to newName: String) async {
    guard !newName.isEmpty, !newName.contains("/") else { return }
    do {
      _ = try await model.renameItem(at: path, to: newName)
    } catch let error as HostRequestError where error.isFileConflict {
      fileActionError = String(localized: "“\(newName)” already exists here. Choose another name.")
    } catch {
      fileActionError = host.words(for: error) ?? error.localizedDescription
    }
  }

  private func performDelete(at path: String, permanently: Bool) async {
    do {
      try await model.deleteItem(at: path, permanently: permanently)
    } catch let error as HostRequestError where error.isTrashUnavailable && !permanently {
      deletingPermanentlyPath = path
    } catch {
      fileActionError = host.words(for: error) ?? error.localizedDescription
    }
  }

  /// Adds the file to the session's draft as the desktop names a file to an agent, then goes back
  /// to the session.
  private func mention(_ path: String) {
    let draft = session.draft
    let space = draft.isEmpty || draft.last?.isWhitespace == true ? "" : " "
    session.draft = draft + space + "@" + path + " "
    dismiss()
  }

  /// A file in the filter's list: its name, the filter's characters marked, then its folder.
  private func fileRow(_ path: String, positions: [Int]) -> some View {
    let folder = FilePath.folder(path)
    let change = model.changes[path]
    let ignored = model.tree.isIgnored(path)
    return Button {
      if change != .deleted { open(path) }
    } label: {
      HStack(spacing: 8) {
        TreeMark(name: FilePath.name(path), ignored: ignored)
        HStack(alignment: .firstTextBaseline, spacing: 7) {
          Text(markedName(path, positions))
            .font(Typography.scaled(15.5, relativeTo: .body))
            .strikethrough(change == .deleted, color: .secondary)
            .foregroundStyle(
              change == .deleted
                ? AnyShapeStyle(.secondary)
                : (ignored ? AnyShapeStyle(Palette.ink3) : AnyShapeStyle(Palette.ink))
            )
            .lineLimit(1)
            .layoutPriority(1)
          if !folder.isEmpty {
            Text(folder).font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
              .lineLimit(1).truncationMode(.head)
          }
        }
        Spacer(minLength: 8)
        if let change { ChangeLetter(status: change) }
      }
      .padding(.leading, 16)
      .padding(.trailing, 20)
      .frame(minHeight: rowHeight)
    }
    .buttonStyle(PanelRowStyle(selected: model.selected == path))
    .contextMenu {
      if change != .deleted { fileActions(path) }
    } preview: {
      LiftedRow(path: path, change: change, ignored: ignored)
    }
    .id(path)
  }

  private func markedName(_ path: String, _ positions: [Int]) -> AttributedString {
    let name = FilePath.name(path)
    let nameStart = path.unicodeScalars.count - name.unicodeScalars.count
    let marked = Set(positions.map { $0 - nameStart })
    var result = AttributedString()
    for (offset, scalar) in name.unicodeScalars.enumerated() {
      var piece = AttributedString(String(scalar))
      if marked.contains(offset) { piece.font = Typography.scaled(15.5, .semibold, relativeTo: .body) }
      result += piece
    }
    return result
  }

  // MARK: Search

  @ViewBuilder private var searchResults: some View {
    switch model.search {
    case .idle:
      note(
        model.offline
          ? Text("Searching contents needs the computer.") : Text("Type after ? to search inside the files."))
    case .searching:
      HStack(spacing: 8) {
        ProgressView().controlSize(.small)
        Text("Searching on \(host.displayName)…")
      }
      .font(.footnote)
      .foregroundStyle(.secondary)
      .padding(.horizontal, 24)
      .padding(.top, 12)
    case .failed(_, let message):
      note(Text(message))
    case .done(let query, let result):
      if result.matches.isEmpty {
        note(Text("No line contains “\(query)”."))
      } else {
        let groups = Self.groups(result)
        VStack(alignment: .leading, spacing: 0) {
          Group {
            if result.truncated {
              Text(
                "The first \(result.matches.count) matches in \(groups.count) files · \(host.displayName) stopped there"
              )
            } else {
              Text(
                "^[\(result.matches.count) match](inflect: true) in ^[\(groups.count) file](inflect: true) · searched on \(host.displayName)"
              )
            }
          }
          .font(.footnote)
          .foregroundStyle(.secondary)
          .padding(.horizontal, 24)
          .padding(.top, 12)
          .padding(.bottom, 4)
          LazyVStack(spacing: 0) {
            ForEach(groups, id: \.path) { group in
              hitGroup(group.path, group.matches, query: query)
            }
          }
        }
      }
    }
  }

  private static func groups(_ result: FileSearch) -> [(path: String, matches: [FileMatch])] {
    var groups: [(path: String, matches: [FileMatch])] = []
    for match in result.matches {
      if groups.last?.path == match.path {
        groups[groups.count - 1].matches.append(match)
      } else {
        groups.append((match.path, [match]))
      }
    }
    return groups
  }

  /// One file's matches: its name, folder and count, then each line with its number.
  private func hitGroup(_ path: String, _ matches: [FileMatch], query: String) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 7) {
        TreeMark(name: FilePath.name(path))
        Text(FilePath.name(path)).font(.system(size: 15, weight: .medium)).foregroundStyle(Palette.ink).lineLimit(1)
        let folder = FilePath.folder(path)
        if !folder.isEmpty {
          Text(folder).font(.subheadline).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.head)
        }
        Spacer(minLength: 6)
        Text(verbatim: "\(matches.count)").font(.subheadline).foregroundStyle(.secondary)
      }
      .frame(minHeight: rowHeight)
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(.isHeader)
      ForEach(matches, id: \.line) { match in
        Button {
          opened = FileTarget(path: match.path, line: match.line)
        } label: {
          HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: "\(match.line)")
              .foregroundStyle(.tertiary)
              .frame(minWidth: 24, alignment: .trailing)
            Text(marked(match.text.trimmingCharacters(in: .whitespaces), query))
              .foregroundStyle(.secondary)
              .lineLimit(1)
            Spacer(minLength: 0)
          }
          .font(Typography.mono(12.5, relativeTo: .footnote))
          .frame(minHeight: 22)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Line \(match.line)"))
        .accessibilityValue(Text(match.text))
      }
    }
    .padding(.horizontal, 24)
    .padding(.top, 6)
    .padding(.bottom, 6)
  }

  private func marked(_ text: String, _ query: String) -> AttributedString {
    var result = AttributedString(text)
    var start = result.startIndex
    while start < result.endIndex, let range = result[start...].range(of: query, options: .caseInsensitive) {
      result[range].backgroundColor = CodeColors.match
      result[range].foregroundColor = Palette.ink
      start = range.upperBound
    }
    return result
  }
}

/// A name in the tree: a folder's in medium, a deleted file's gray and struck through, and an
/// ignored entry dimmed.
private struct TreeName: View {
  let name: String
  let change: ChangeStatus?
  var folder = false
  var ignored = false

  var body: some View {
    Text(name)
      .font(Typography.scaled(15.5, folder ? .medium : .regular, relativeTo: .body))
      .tracking(-0.2)
      .strikethrough(change == .deleted, color: .secondary)
      .foregroundStyle(
        change == .deleted
          ? AnyShapeStyle(.secondary)
          : (ignored ? AnyShapeStyle(Palette.ink3) : AnyShapeStyle(Palette.ink))
      )
      .lineLimit(1)
      .truncationMode(.middle)
  }
}

/// A file's row lifted above its long-press menu: its mark, name, folder and git's letter.
private struct LiftedRow: View {
  let path: String
  let change: ChangeStatus?
  var ignored = false

  var body: some View {
    HStack(spacing: 8) {
      TreeMark(name: FilePath.name(path), ignored: ignored)
      TreeName(name: FilePath.name(path), change: change, ignored: ignored)
      Spacer(minLength: 8)
      let folder = FilePath.folder(path)
      if !folder.isEmpty {
        Text(folder).font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3).lineLimit(1)
          .truncationMode(.head)
      }
      if let change { ChangeLetter(status: change) }
    }
    .padding(.horizontal, 14)
    .frame(width: 360, height: 42)
    .background(Palette.card)
  }
}

/// Compact sheet hugging the keyboard for creating a new file or folder (`g6-workbench/file-new`).
private struct NewFileItemSheet: View {
  let model: FilesModel
  let folder: String
  let isFolder: Bool
  let onCreated: (String) -> Void

  @State private var name = ""
  @State private var creating = false
  @State private var serverError: String?
  @FocusState private var focused: Bool
  @Environment(\.dismiss) private var dismiss

  private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var existingNames: Set<String> { model.existingNames(in: folder) }

  private var validationError: String? {
    if let serverError { return serverError }
    guard !trimmed.isEmpty else { return nil }
    if trimmed == "." || trimmed == ".." || trimmed.contains("/") {
      return String(localized: "Use a single name without slashes.")
    }
    if existingNames.contains(trimmed) {
      return String(localized: "“\(trimmed)” already exists here. Choose another name.")
    }
    return nil
  }

  private var canCreate: Bool {
    !trimmed.isEmpty && validationError == nil && !creating
  }

  var body: some View {
    FittedSheet {
      SheetHeader(title: Text(isFolder ? "New folder" : "New file"))
    } content: {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 6) {
          Image(icon: .folderOpen).font(Typography.icon(15)).foregroundStyle(Palette.ink3)
          if folder.isEmpty {
            Text("In \(model.host.projectName(model.projectPath))")
              .font(Typography.scaled(13.5, relativeTo: .footnote))
              .foregroundStyle(Palette.ink3)
          } else {
            Text("In \(Text(verbatim: folder).font(Typography.mono(13, relativeTo: .footnote)))")
              .font(Typography.scaled(13.5, relativeTo: .footnote))
              .foregroundStyle(Palette.ink3)
          }
        }
        .padding(.horizontal, 20)

        TextField(isFolder ? "Folder name" : "File name", text: $name)
          .font(Typography.mono(16, relativeTo: .body))
          .foregroundStyle(Palette.ink)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .submitLabel(.done)
          .focused($focused)
          .onSubmit {
            if canCreate { Task { await create() } }
          }
          .padding(.horizontal, 14)
          .frame(height: 46)
          .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
              .fill(Palette.card)
              .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                  .strokeBorder(validationError != nil ? Palette.dangerStrong : Palette.control, lineWidth: 1.5)
              )
          }
          .padding(.horizontal, 16)
          .onChange(of: name) { serverError = nil }

        if let validationError {
          Text(verbatim: validationError)
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.danger)
            .padding(.horizontal, 20)
        } else if !isFolder {
          Text("It opens in the editor once it is made.")
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .padding(.horizontal, 20)
        }

        Button {
          Task { await create() }
        } label: {
          if creating {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity)
          } else {
            Text("Create").frame(maxWidth: .infinity)
          }
        }
        .buttonStyle(KettuButtonStyle(kind: .primary, size: .large, fill: true))
        .disabled(!canCreate)
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 12)
      }
    }
    .onAppear { focused = true }
  }

  private func create() async {
    guard canCreate else { return }
    creating = true
    defer { creating = false }
    do {
      let path = try await model.createItem(in: folder, name: trimmed, isFolder: isFolder)
      onCreated(path)
    } catch let error as HostRequestError where error.isFileConflict {
      serverError = String(localized: "“\(trimmed)” already exists here. Choose another name.")
    } catch {
      serverError = model.host.words(for: error) ?? error.localizedDescription
    }
  }
}
