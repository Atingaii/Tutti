import KettuKit
import SwiftUI

/// Desktop-parity Edit project sheet (`g1-shell-edit-project`):
/// - Display name (leaving blank uses the folder name) + tappable project icon picker.
/// - Repositories & folders: Primary root badge, auto-discovered child repos with Ignore,
///   manually added folders with Remove (`×`), Rescan action, and Add folder via `HostFolderBrowser`.
/// - Ignored repositories section with Restore action.
/// - Remove project confirmation at the bottom.
struct EditProjectSheet: View {
  let host: HostModel
  let project: Project
  /// Called after the project is removed so a host screen (e.g. `ProjectPage`) can dismiss itself.
  var onRemoved: (() -> Void)? = nil

  @Environment(\.dismiss) private var dismiss
  @State private var displayName: String
  @State private var draftIcon: ProjectIcon?
  @State private var draftFolders: [String]
  @State private var draftIgnored: [String]
  @State private var initialIgnored: [String]
  @State private var repositories: [ProjectRepository]
  @State private var pickingIcon = false
  @State private var addingFolder = false
  @State private var rescanning = false
  @State private var saving = false
  @State private var askingRemove = false
  @State private var removing = false
  @State private var errorMessage: String?

  init(host: HostModel, project: Project, onRemoved: (() -> Void)? = nil) {
    self.host = host
    self.project = project
    self.onRemoved = onRemoved
    let initialName = project.customName == true ? project.name : ""
    _displayName = State(initialValue: initialName)
    _draftIcon = State(initialValue: project.icon)
    let rawFolders = project.folders?.isEmpty == false ? project.folders! : [project.path]
    _draftFolders = State(initialValue: rawFolders)
    let ignored = project.ignoreRepositories ?? []
    _draftIgnored = State(initialValue: ignored)
    _initialIgnored = State(initialValue: ignored)
    _repositories = State(initialValue: project.repositories ?? [])
  }

  private var liveProject: Project { host.project(project.path) ?? project }
  private var online: Bool { host.state.isConnected }
  private var folderName: String { SessionLocationInfo.lastPathComponent(project.path) }
  private var isPrimaryRepo: Bool {
    repositories.first { samePath($0.path, project.path) }?.git ?? liveProject.isRepository
  }

  private var hasChanges: Bool {
    let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    let initialName = project.customName == true ? project.name : ""
    let initialFolders = project.folders?.isEmpty == false ? project.folders! : [project.path]
    return trimmed != initialName
      || draftIcon != project.icon
      || draftFolders != initialFolders
      || draftIgnored != initialIgnored
  }

  private var visibleDiscovered: [(repo: ProjectRepository, relativePath: String)] {
    let excluded = Set(draftIgnored.map { ignoreKey($0) })
    return repositories.compactMap { repo in
      guard repo.source == "discovered", let rel = relativeRepoPath(repo.path) else { return nil }
      guard !excluded.contains(ignoreKey(rel)) else { return nil }
      return (repo, rel)
    }
  }

  private var addedFolders: [String] {
    Array(draftFolders.dropFirst())
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          if let errorMessage {
            Banner(tone: .bad, icon: .alertCircle) {
              Text(verbatim: errorMessage)
            }
          }

          nameAndIconSection
          repositoriesSection
          if !draftIgnored.isEmpty {
            ignoredSection
          }
          removeSection
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 28)
      }
      .background(Palette.desk.ignoresSafeArea())
      .kettuScrollEdgeSoftTop()
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          if #available(iOS 26.0, *) {
            Button(role: .close) { dismiss() }
              .disabled(saving || removing)
          } else {
            SheetCloseButton().disabled(saving || removing)
          }
        }
        ToolbarItem(placement: .principal) {
          VStack(spacing: 1) {
            Text("Edit project")
              .font(.headline)
              .foregroundStyle(Palette.ink)
            HStack(spacing: 4) {
              HostIcon(host.info, size: 11, relativeTo: .caption)
              Text(verbatim: "\(host.displayName) · \(folderName)")
                .lineLimit(1)
                .truncationMode(.middle)
            }
            .font(.caption)
            .foregroundStyle(Palette.ink3)
          }
          .modifier(TitleGround(color: Palette.desk))
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(action: save) {
            if saving {
              ProgressView().controlSize(.small)
            } else {
              Text("Save").fontWeight(.semibold)
            }
          }
          .disabled(!online || saving || removing || !hasChanges)
        }
      }
    }
    .presentationDetents([.large])
    .kettuSheet(desk: true)
    .interactiveDismissDisabled(saving || removing)
    .sheet(isPresented: $pickingIcon) {
      ProjectIconPickerSheet(host: host, project: liveProject, initialIcon: draftIcon) { picked in
        draftIcon = picked
      }
    }
    .sheet(isPresented: $addingFolder) {
      HostFolderBrowser(
        host: host,
        action: "Add",
        verb: "Adds",
        note: Text("Added folders stay available across sessions in \(liveProject.name) on \(host.displayName).")
      ) { pickedPath in
        try await appendFolder(pickedPath)
      }
    }
    .removeProjectConfirmation($askingRemove, host: host, project: liveProject, remove: removeProject)
  }

  // MARK: Name & icon

  private var nameAndIconSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .center, spacing: 14) {
        Button {
          pickingIcon = true
        } label: {
          ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
              .fill(Palette.card)
              .frame(width: 62, height: 62)
              .overlay {
                ProjectIconMark(
                  icon: draftIcon,
                  size: 28,
                  fallback: .folder(repo: isPrimaryRepo),
                  dynamicType: false
                )
              }
              .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                  .strokeBorder(Palette.line, lineWidth: 0.5)
              }

            Image(icon: .edit)
              .font(Typography.icon(11))
              .foregroundStyle(Palette.ink2)
              .frame(width: 22, height: 22)
              .raised(.card, in: Circle())
              .offset(x: 4, y: 4)
          }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Change project icon")

        VStack(alignment: .leading, spacing: 6) {
          Text("Display name")
            .font(Typography.scaled(13, .medium, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
          TextField(
            text: $displayName,
            prompt: Text(verbatim: folderName).foregroundStyle(Palette.faint)
          ) {
            Text("Display name")
          }
          .font(Typography.body)
          .foregroundStyle(Palette.ink)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .padding(.horizontal, 12)
          .frame(height: 44)
          .background(Palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
              .strokeBorder(Palette.lineStrong, lineWidth: 0.8)
          }
        }
      }

      Text("Leave blank to use the folder name (\(folderName)). Tap the icon to change it.")
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 4)
    }
  }

  // MARK: Repositories & folders

  private var repositoriesSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("Repositories & folders")
          .font(Typography.section)
          .foregroundStyle(Palette.ink3)
        Spacer(minLength: 8)
        Button(action: rescan) {
          HStack(spacing: 5) {
            if rescanning {
              ProgressView().controlSize(.mini)
            } else {
              Image(icon: .refresh).font(Typography.icon(13))
            }
            Text("Rescan")
          }
          .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
          .foregroundStyle(Palette.primaryInk)
        }
        .buttonStyle(.plain)
        .disabled(!online || rescanning || saving)
      }
      .padding(.horizontal, 4)

      VStack(spacing: 0) {
        primaryRow
        ForEach(visibleDiscovered, id: \.relativePath) { entry in
          rowDivider
          discoveredRow(entry.repo, relativePath: entry.relativePath)
        }
        ForEach(addedFolders, id: \.self) { folder in
          rowDivider
          addedFolderRow(folder)
        }
        rowDivider
        Button {
          addingFolder = true
        } label: {
          HStack(spacing: 12) {
            Image(icon: .folderAdd)
              .font(Typography.icon(18))
              .foregroundStyle(Palette.primaryInk)
              .frame(width: 24)
            Text("Add folder…")
              .font(Typography.body.weight(.medium))
              .foregroundStyle(Palette.primaryInk)
            Spacer(minLength: 8)
          }
          .padding(.horizontal, 14)
          .frame(minHeight: 50)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!online || saving)
      }
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
          .strokeBorder(Palette.line, lineWidth: 0.5)
      }

      Text("Discovered child repositories stay synced from disk. Added folders stay available across sessions.")
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 4)
    }
  }

  private var primaryRow: some View {
    HStack(spacing: 12) {
      ProjectFolderMark(size: 20, repo: isPrimaryRepo)
        .frame(width: 24)
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: folderName)
          .font(Typography.body.weight(.medium))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Text(verbatim: NewSessionView.shortPath(project.path))
          .font(Typography.mono(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
          .truncationMode(.middle)
      }
      Spacer(minLength: 8)
      Text("Primary root")
        .font(Typography.scaled(12, .medium, relativeTo: .caption2))
        .foregroundStyle(Palette.ink2)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(Palette.line, lineWidth: 0.5)
        }
        .fixedSize()
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .frame(minHeight: 56)
  }

  private func discoveredRow(_ repo: ProjectRepository, relativePath: String) -> some View {
    HStack(spacing: 12) {
      ProjectFolderMark(size: 20, repo: repo.git)
        .frame(width: 24)
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: repo.name)
          .font(Typography.body.weight(.medium))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        HStack(spacing: 4) {
          Text(verbatim: "./\(relativePath)")
            .font(Typography.mono(12.5, relativeTo: .caption))
            .lineLimit(1)
            .truncationMode(.middle)
          Text(verbatim: "·")
          Text("Discovered")
            .font(Typography.scaled(12.5, relativeTo: .caption))
        }
        .foregroundStyle(Palette.ink3)
      }
      Spacer(minLength: 8)
      Button("Ignore") {
        withAnimation(.snappy(duration: 0.2)) {
          if !draftIgnored.contains(where: { ignoreKey($0) == ignoreKey(relativePath) }) {
            draftIgnored.append(relativePath)
          }
        }
      }
      .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
      .foregroundStyle(Palette.primaryInk)
      .buttonStyle(.plain)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .frame(minHeight: 56)
  }

  private func addedFolderRow(_ folder: String) -> some View {
    let isGit = repositories.first { samePath($0.path, folder) }?.git ?? false
    let name = SessionLocationInfo.lastPathComponent(folder)
    return HStack(spacing: 12) {
      ProjectFolderMark(size: 20, repo: isGit)
        .frame(width: 24)
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: name)
          .font(Typography.body.weight(.medium))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        HStack(spacing: 4) {
          Text(verbatim: NewSessionView.shortPath(folder))
            .font(Typography.mono(12.5, relativeTo: .caption))
            .lineLimit(1)
            .truncationMode(.middle)
          Text(verbatim: "·")
          Text("Added")
            .font(Typography.scaled(12.5, relativeTo: .caption))
        }
        .foregroundStyle(Palette.ink3)
      }
      Spacer(minLength: 8)
      Button {
        withAnimation(.snappy(duration: 0.2)) {
          draftFolders.removeAll { samePath($0, folder) && !samePath($0, project.path) }
        }
      } label: {
        Image(icon: .close)
          .font(Typography.icon(13))
          .foregroundStyle(Palette.ink3)
          .frame(width: 28, height: 28)
          .background(Palette.subtle, in: Circle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text("Remove \(name)"))
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .frame(minHeight: 56)
  }

  // MARK: Ignored repositories

  private var ignoredSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Ignored repositories")
        .font(Typography.section)
        .foregroundStyle(Palette.ink3)
        .padding(.horizontal, 4)

      VStack(spacing: 0) {
        ForEach(Array(draftIgnored.enumerated()), id: \.element) { index, rel in
          if index > 0 { rowDivider }
          let name = rel.split(separator: "/").last.map(String.init) ?? rel
          HStack(spacing: 12) {
            ProjectFolderMark(size: 20, repo: true)
              .opacity(0.55)
              .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
              Text(verbatim: name)
                .font(Typography.body.weight(.medium))
                .foregroundStyle(Palette.ink2)
                .lineLimit(1)
              HStack(spacing: 4) {
                Text(verbatim: "./\(rel)")
                  .font(Typography.mono(12.5, relativeTo: .caption))
                  .lineLimit(1)
                  .truncationMode(.middle)
                Text(verbatim: "·")
                Text("Ignored")
                  .font(Typography.scaled(12.5, relativeTo: .caption))
              }
              .foregroundStyle(Palette.ink3)
            }
            Spacer(minLength: 8)
            Button("Restore") {
              withAnimation(.snappy(duration: 0.2)) {
                draftIgnored.removeAll { ignoreKey($0) == ignoreKey(rel) }
              }
            }
            .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
            .foregroundStyle(Palette.primaryInk)
            .buttonStyle(.plain)
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 10)
          .frame(minHeight: 56)
        }
      }
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
          .strokeBorder(Palette.line, lineWidth: 0.5)
      }
    }
  }

  // MARK: Remove project

  private var removeSection: some View {
    VStack(alignment: .center, spacing: 8) {
      Button(role: .destructive) {
        askingRemove = true
      } label: {
        Text("Remove project…")
          .font(Typography.body.weight(.medium))
          .foregroundStyle(Palette.dangerStrong)
          .frame(maxWidth: .infinity, minHeight: 50)
          .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
              .strokeBorder(Palette.line, lineWidth: 0.5)
          }
      }
      .buttonStyle(.plain)
      .disabled(!online || removing || saving)

      Text("Its sessions and files on \(host.displayName) stay.")
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
        .multilineTextAlignment(.center)
    }
  }

  private var rowDivider: some View {
    Rectangle()
      .fill(Palette.line)
      .frame(height: 0.5)
      .padding(.leading, 50)
  }

  // MARK: Actions

  private func rescan() {
    guard online, !rescanning else { return }
    rescanning = true
    errorMessage = nil
    Task {
      defer { rescanning = false }
      do {
        let updated = try await host.client.rescanProject(project.path)
        repositories = updated.repositories ?? []
      } catch {
        errorMessage = error.localizedDescription
      }
    }
  }

  @MainActor
  private func appendFolder(_ pickedPath: String) async throws {
    if draftFolders.contains(where: { samePath($0, pickedPath) }) {
      throw EditProjectValidationError.duplicate
    }
    for other in host.projects where !samePath(other.path, project.path) {
      let otherFolders = other.folders?.isEmpty == false ? other.folders! : [other.path]
      if otherFolders.contains(where: { samePath($0, pickedPath) }) {
        throw EditProjectValidationError.otherProject(other.name)
      }
    }
    draftFolders.append(pickedPath)
  }

  private func save() {
    guard online, !saving, hasChanges else { return }
    saving = true
    errorMessage = nil
    let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    let namePatch: FieldPatch<String?> = .set(trimmed.isEmpty ? nil : trimmed)
    let foldersPatch: FieldPatch<[String]> = .set(draftFolders)
    let iconPatch = ProjectIcon.iconPatch(initial: project.icon, draft: draftIcon)
    let ignoredChanged = draftIgnored != initialIgnored
    let ignoredPatch: FieldPatch<[String]> =
      (ignoredChanged || !draftIgnored.isEmpty) ? .set(draftIgnored) : .unchanged

    Task {
      defer { saving = false }
      do {
        _ = try await host.client.updateProject(
          project.path,
          name: namePatch,
          folders: foldersPatch,
          icon: iconPatch,
          ignoreRepositories: ignoredPatch
        )
        dismiss()
      } catch {
        errorMessage = error.localizedDescription
      }
    }
  }

  private func removeProject() {
    removing = true
    errorMessage = nil
    Task {
      defer { removing = false }
      do {
        try await host.client.removeProject(project.path)
        dismiss()
        onRemoved?()
      } catch {
        errorMessage = error.localizedDescription
      }
    }
  }

  // MARK: Path helpers

  private func normalizedPath(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed == "/" { return trimmed }
    return trimmed.replacingOccurrences(of: #"[/\\]+$"#, with: "", options: .regularExpression)
  }

  private func samePath(_ a: String, _ b: String) -> Bool {
    let na = normalizedPath(a)
    let nb = normalizedPath(b)
    if na.contains("\\") || nb.contains("\\") {
      return na.replacingOccurrences(of: "/", with: "\\").lowercased()
        == nb.replacingOccurrences(of: "/", with: "\\").lowercased()
    }
    return na == nb
  }

  private func relativeRepoPath(_ repoPath: String) -> String? {
    let root = normalizedPath(project.path).replacingOccurrences(of: "\\", with: "/")
    let child = normalizedPath(repoPath).replacingOccurrences(of: "\\", with: "/")
    let rootCmp = isWindowsPath ? root.lowercased() : root
    let childCmp = isWindowsPath ? child.lowercased() : child
    guard childCmp != rootCmp, childCmp.hasPrefix(rootCmp + "/") else { return nil }
    let rel = String(child.dropFirst(root.count + 1))
    let parts = rel.split(separator: "/").filter { !$0.isEmpty && $0 != "." }
    guard !parts.isEmpty, !parts.contains("..") else { return nil }
    return parts.joined(separator: "/")
  }

  private var isWindowsPath: Bool {
    project.path.contains("\\")
      || (project.path.count >= 2 && project.path[project.path.index(after: project.path.startIndex)] == ":")
  }

  private func ignoreKey(_ rel: String) -> String {
    isWindowsPath ? rel.lowercased() : rel
  }
}

private enum EditProjectValidationError: LocalizedError {
  case duplicate
  case otherProject(String)

  var errorDescription: String? {
    switch self {
    case .duplicate:
      String(localized: "That folder is already in this project.")
    case .otherProject(let name):
      String(localized: "That folder already belongs to \(name).")
    }
  }
}
