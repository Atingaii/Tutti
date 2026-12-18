import KettuKit
import SwiftUI

/// Full host-wide filesystem browser (`fs.*` + `file.read` + `file.archive`) for any paired host.
struct HostFileBrowserPage: View {
  let host: HostModel
  @State private var roots: [HostFsRoot] = []
  @State private var sep = "/"
  @State private var currentPath = ""
  @State private var parentPath: String?
  @State private var entries: [HostFsEntry] = []
  @State private var truncated = false
  @State private var includeHidden = false
  @State private var query = ""
  @State private var loading = false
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

  private var filteredEntries: [HostFsEntry] {
    let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !needle.isEmpty else { return entries }
    return entries.filter { $0.name.lowercased().contains(needle) }
  }

  var body: some View {
    List {
      if !roots.isEmpty {
        Section {
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
              ForEach(roots) { root in
                let selected = currentPath == root.path
                Button {
                  Task { await openDirectory(root.path) }
                } label: {
                  Label(root.label, image: icon(forRoot: root.kind))
                    .font(.subheadline.weight(selected ? .semibold : .regular))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(selected ? Palette.selected : Palette.subtle, in: Capsule())
                    .foregroundStyle(selected ? Palette.ink : Palette.ink2)
                }
                .buttonStyle(.plain)
              }
            }
            .padding(.vertical, 2)
          }
          .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
        }
      }

      if !currentPath.isEmpty {
        Section {
          HStack(spacing: 8) {
            if let parentPath {
              Button {
                Task { await openDirectory(parentPath) }
              } label: {
                Image(icon: .arrowUp)
                  .font(Typography.icon(15))
                  .frame(width: 28, height: 28)
                  .background(Palette.subtle, in: Circle())
              }
              .buttonStyle(.plain)
              .accessibilityLabel("Up one folder")
            }
            Text(verbatim: currentPath)
              .font(Typography.mono(12.5, relativeTo: .footnote))
              .foregroundStyle(Palette.ink2)
              .lineLimit(2)
              .truncationMode(.head)
              .textSelection(.enabled)
          }
        }
      }

      if loading && entries.isEmpty {
        Section {
          HStack {
            Spacer()
            ProgressView()
            Spacer()
          }
        }
      } else if let error, entries.isEmpty {
        Section {
          VStack(spacing: 10) {
            Text(error).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Try again") { Task { await reload() } }
          }
          .frame(maxWidth: .infinity)
          .padding(.vertical, 16)
        }
      } else {
        Section {
          if filteredEntries.isEmpty {
            Text(query.isEmpty ? "This folder is empty." : "No matching files.")
              .foregroundStyle(.secondary)
          } else {
            ForEach(filteredEntries) { entry in
              entryRow(entry)
            }
          }
        } footer: {
          if truncated {
            Text("Only the first \(entries.count) items are shown.")
          }
        }
      }
    }
    .searchable(text: $query, prompt: "Filter folder")
    .navigationTitle(Text("Host files"))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItemGroup(placement: .topBarTrailing) {
        Button {
          newFolderName = ""
          newFolderPrompt = true
        } label: {
          Label("New folder", image: .folderAdd)
        }
        .disabled(currentPath.isEmpty)
        Menu {
          Toggle(isOn: $includeHidden) {
            Label("Show hidden files", image: .eye)
          }
          .toggleStyle(.automatic)
          if !currentPath.isEmpty {
            ShareLink(
              item: HostFolderArchiveExport(
                client: host.client, projectPath: nil, paths: [currentPath],
                archiveName: "\(FilePath.name(currentPath)).zip"),
              preview: SharePreview("\(FilePath.name(currentPath)).zip")
            ) {
              Label("Download folder as ZIP…", image: .download)
            }
          }
          Button {
            Task { await reload() }
          } label: {
            Label("Refresh", image: .refresh)
          }
        } label: {
          Label("More", image: .more)
        }
      }
    }
    .refreshable { await reload() }
    .task { await loadInitial() }
    .onChange(of: includeHidden) {
      Task { await reload() }
    }
    .onDisappear { cleanupTemp() }
    .sheet(item: $previewItem) { item in
      NavigationStack {
        QuickLookPreview(url: item.url)
          .ignoresSafeArea(edges: .bottom)
          .navigationTitle(Text(verbatim: item.name))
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
  }

  @ViewBuilder private func entryRow(_ entry: HostFsEntry) -> some View {
    Button {
      if entry.isDirectory {
        Task { await openDirectory(entry.path) }
      } else {
        Task { await openFile(entry) }
      }
    } label: {
      HStack(spacing: 10) {
        Image(icon: entry.isDirectory ? .folder : fileIcon(for: entry.name))
          .font(Typography.icon(18))
          .foregroundStyle(entry.isDirectory ? Palette.iconInk : Palette.ink2)
          .frame(width: 24)
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: entry.name)
            .font(.body)
            .foregroundStyle(entry.hidden ? Palette.ink3 : Palette.ink)
            .lineLimit(1)
            .truncationMode(.middle)
          if !entry.isDirectory {
            Text(verbatim: FilePreview.bytes(entry.size))
              .font(.caption)
              .foregroundStyle(.secondary)
              .monospacedDigit()
          }
        }
        Spacer()
        if downloadingPath == entry.path {
          ProgressView().controlSize(.small)
        } else if entry.isDirectory {
          Image(icon: .chevronRight).font(Typography.icon(13)).foregroundStyle(Palette.faint)
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .contextMenu {
      Button {
        UIPasteboard.general.string = entry.path
      } label: {
        Label("Copy path", image: .copy)
      }
      if entry.isDirectory {
        ShareLink(
          item: HostFolderArchiveExport(
            client: host.client, projectPath: nil, paths: [entry.path], archiveName: "\(entry.name).zip"),
          preview: SharePreview("\(entry.name).zip")
        ) {
          Label("Download as ZIP…", image: .download)
        }
      } else {
        Button {
          Task { await downloadAndOpen(entry, shareOnly: true) }
        } label: {
          Label("Download & Share", image: .download)
        }
        Button {
          editingEntry = entry
        } label: {
          Label("Edit as text", image: .fileEdit)
        }
      }
      Divider()
      Button {
        renameTarget = entry
        renameDraft = entry.name
      } label: {
        Label("Rename", image: .rename)
      }
      Button(role: .destructive) {
        deleteTarget = entry
      } label: {
        Label("Delete", image: .trash)
      }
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
    return .file
  }

  private func loadInitial() async {
    loading = true
    defer { loading = false }
    do {
      let result = try await host.client.fsRoots()
      roots = result.roots
      sep = result.sep
      let start =
        currentPath.isEmpty ? (result.home.isEmpty ? result.roots.first?.path ?? "/" : result.home) : currentPath
      await openDirectory(start)
    } catch {
      self.error = error.localizedDescription
    }
  }

  private func reload() async {
    guard !currentPath.isEmpty else {
      await loadInitial()
      return
    }
    await openDirectory(currentPath)
  }

  private func openDirectory(_ path: String) async {
    loading = true
    defer { loading = false }
    do {
      let listing = try await host.client.fsListDir(path: path, includeHidden: includeHidden)
      currentPath = listing.path
      parentPath = listing.parent
      entries = listing.entries
      truncated = listing.truncated
      error = nil
    } catch {
      self.error = error.localizedDescription
    }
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
  @State private var error: String?
  @Environment(\.dismiss) private var dismiss

  private var isDirty: Bool { editable && text != originalText }

  var body: some View {
    Group {
      if loading {
        ProgressView()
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
    .navigationTitle(Text(verbatim: entry.name))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button("Close") { dismiss() }
      }
      if editable {
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") { Task { await save() } }
            .disabled(!isDirty || saving)
        }
      }
    }
    .task { await load() }
    .failureAlert($error)
  }

  private func load() async {
    loading = true
    defer { loading = false }
    do {
      switch try await host.client.fsRead(path: entry.path, asText: true) {
      case .text(_, _, let body, let ver, let canEdit):
        text = body
        originalText = body
        version = ver
        editable = canEdit && entry.writable
      default:
        error = String(localized: "This file cannot be displayed as text.")
      }
    } catch {
      self.error = error.localizedDescription
    }
  }

  private func save() async {
    saving = true
    defer { saving = false }
    do {
      let written = try await host.client.fsWrite(path: entry.path, text: text, version: version)
      version = written.version
      originalText = text
      onSaved()
    } catch {
      self.error = error.localizedDescription
    }
  }
}
