import KettuKit
import SwiftUI

/// A computer's folders, one level a page from its home folder: going back is going up, quick
/// shortcuts jump straight to Home, Volumes/Drives, and Root, Git repositories are marked, and the
/// foot names the folder the button opens, the one picked or else the page's own. Open project uses
/// it, and so does anything else that takes a folder on the computer.
struct HostFolderBrowser: View {
  let host: HostModel
  /// What the button at the foot says.
  var action: LocalizedStringResource = "Open"
  /// What the foot says before the folder it names.
  var verb: LocalizedStringResource = "Opens"
  /// The line over each page's folders.
  var note: Text?
  /// What a folder's row says at its end from the folder's own entries, such as SKILL.md; each
  /// folder of a page is read for it.
  var mark: ((PathCompletion) -> LocalizedStringResource?)?
  /// A page the chosen folder opens in place of closing the sheet, given the way to close it.
  var next: ((String, @escaping () -> Void) -> AnyView)?
  /// Runs with the folder's path as the computer writes it; the sheet closes once it returns.
  let choose: (String) async throws -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var path: [String] = []
  @State private var chosen: ChosenFolder?
  /// The first page's folder: the home folder, a folder above it, or a jumped-to location.
  @State private var root: String?
  /// The home folder as the computer writes it, once it answered.
  @State private var home: String?
  /// Ready Windows drive roots (`C:\`, `D:\`, ...) once probed via `paths.drives`.
  @State private var drives: [String]?
  /// Whether this host supports `paths.drives`; nil until known or probed.
  @State private var supportsDrives: Bool?

  private var platform: HostFolderPlatform {
    HostFolderPlatform.detect(system: host.info.system, samplePath: home ?? root)
  }

  private var effectiveSupportsDrives: Bool {
    guard platform == .windows else { return false }
    if let supportsDrives { return supportsDrives }
    return host.adminIfCreated?.details?.drives ?? true
  }

  private var rootFolder: String {
    root ?? Self.homeListing(host)
  }

  var body: some View {
    NavigationStack(path: $path) {
      page(rootFolder, isRoot: true)
        .id(rootFolder)
        .navigationDestination(for: String.self) { folder in page(folder, isRoot: false) }
        .navigationDestination(item: $chosen) { folder in
          next?(folder.path) { dismiss() }
        }
    }
    .presentationDetents([.large])
    .task(id: platform) {
      await probeDrivesIfNeeded()
    }
  }

  private func page(_ folder: String, isRoot: Bool) -> some View {
    HostFolderPage(
      host: host,
      folder: folder,
      platform: platform,
      home: $home,
      drives: $drives,
      supportsDrives: effectiveSupportsDrives,
      onDrivesUnsupported: { supportsDrives = false },
      action: action,
      verb: verb,
      note: note,
      mark: mark,
      isRoot: isRoot,
      goIn: { path.append($0) },
      jumpTo: jumpTo,
      cancel: { dismiss() },
      choose: { picked in
        try await choose(picked)
        if next != nil { chosen = ChosenFolder(path: picked) } else { dismiss() }
      })
  }

  private func jumpTo(_ destination: String) {
    let targetKey = HostFolderPath.normalizedForComparison(destination, platform: platform)
    let resolvedRoot = rootFolder.hasPrefix("~") ? (home ?? rootFolder) : rootFolder
    if targetKey == HostFolderPath.normalizedForComparison(resolvedRoot, platform: platform) {
      path = []
      return
    }
    if let index = path.firstIndex(where: {
      HostFolderPath.normalizedForComparison($0, platform: platform) == targetKey
    }) {
      path.removeSubrange((index + 1)...)
      return
    }
    root = destination
    path = []
  }

  private func probeDrivesIfNeeded() async {
    guard platform == .windows else { return }
    if host.adminIfCreated?.details?.drives == false {
      supportsDrives = false
      return
    }
    do {
      let roots = try await host.client.listDrives()
      drives = roots
      supportsDrives = !roots.isEmpty || host.adminIfCreated?.details?.drives == true
    } catch let error as HostRequestError where error.code == "unknown_method" {
      supportsDrives = false
    } catch {
      // Keep default availability so the user can still retry from the Drives view.
    }
  }

  /// The folder chosen, for the page it opens.
  struct ChosenFolder: Hashable, Identifiable {
    let path: String
    var id: String { path }
  }

  /// `~/`, or `~\` on Windows, which `paths.complete` reads as the home folder.
  static func homeListing(_ host: HostModel) -> String {
    HostFolderPath.homeListing(for: HostFolderPlatform.detect(system: host.info.system))
  }
}

/// One folder's subfolders (or a Windows host's drive list). A tap picks a folder and its arrow
/// goes into it; tapping a drive goes straight into its root.
private struct HostFolderPage: View {
  let host: HostModel
  let folder: String
  let platform: HostFolderPlatform
  @Binding var home: String?
  @Binding var drives: [String]?
  let supportsDrives: Bool
  let onDrivesUnsupported: () -> Void
  let action: LocalizedStringResource
  let verb: LocalizedStringResource
  let note: Text?
  let mark: ((PathCompletion) -> LocalizedStringResource?)?
  let isRoot: Bool
  let goIn: (String) -> Void
  let jumpTo: (String) -> Void
  let cancel: () -> Void
  let choose: (String) async throws -> Void
  @State private var read: Read?
  @State private var attempt = 0
  @State private var picked: String?
  @State private var opening = false
  @State private var failure: String?
  @State private var showsNote = false
  /// What each folder's own entries say of it, by path, once read.
  @State private var marks: [String: LocalizedStringResource] = [:]
  @State private var creatingFolder = false
  @State private var newFolderName = ""
  @State private var creatingBusy = false
  @State private var load = LatestLoad()
  @Environment(\.dismiss) private var dismiss

  private enum Read {
    case listed(PathCompletion)
    case drives([String])
    case failed(String)
  }

  private struct Folder: Identifiable {
    let name: String
    let path: String
    let repo: Bool
    var id: String { path }
  }

  private var atDrives: Bool { HostFolderPath.isDrivesSentinel(folder) }

  private var completion: PathCompletion? {
    if case .listed(let completion) = read { return completion }
    return nil
  }

  private var listedDrives: [String]? {
    if case .drives(let roots) = read { return roots }
    return nil
  }

  private var isUnreadable: Bool {
    guard let completion else { return false }
    return HostFolderPath.isUnreadable(completion)
  }

  /// The folder this page shows, absolute once the computer answered.
  private var shown: String { completion?.folder ?? folder }
  private var separator: Character { HostFolderPath.separator(of: shown, platform: platform) }
  /// What the button opens: the folder picked, or this page's own (nil on the virtual Drives view).
  private var target: String? {
    guard !atDrives, !isUnreadable else { return nil }
    return picked ?? completion?.folder
  }

  private var parent: String? {
    HostFolderPath.parent(of: shown, platform: platform, supportsDrives: supportsDrives)
  }

  private var shortcuts: [HostFolderShortcut] {
    HostFolderPath.shortcuts(
      platform: platform,
      homePath: home,
      currentFolder: shown,
      drives: drives,
      supportsDrives: supportsDrives
    )
  }

  private var crumbs: [HostFolderCrumb] {
    HostFolderPath.crumbs(of: shown, platform: platform, supportsDrives: supportsDrives)
  }

  private var folders: [Folder] {
    guard let completion else { return [] }
    return completion.entries
      .filter { $0.kind == "folder" && !$0.name.hasPrefix(".") }
      .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
      .map { Folder(name: $0.name, path: HostFolderPath.join(completion.folder, $0.name), repo: $0.repo == true) }
  }

  private var itemCount: Int? {
    if atDrives { return listedDrives?.count }
    if let completion, !HostFolderPath.isUnreadable(completion) { return folders.count }
    return nil
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 10) {
        if let note {
          note.font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 6)
        }
        shortcutsBar
        if !shown.hasPrefix("~") {
          breadcrumbsBar
        }
        HStack(spacing: 6) {
          Text(atDrives ? "Drives" : "Folders")
          if let itemCount { Text(itemCount, format: .number).monospacedDigit() }
          if !atDrives {
            Button {
              showsNote = true
            } label: {
              Image(icon: .info).font(Typography.icon(16)).foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Only folders are listed, with paths as \(host.displayName) writes them."))
            .popover(isPresented: $showsNote) {
              Text("Only folders are listed, with paths as \(host.displayName) writes them.")
                .font(.subheadline)
                .padding()
                .presentationCompactAdaptation(.popover)
            }
            Spacer(minLength: 8)
            Button {
              newFolderName = ""
              creatingFolder = true
            } label: {
              HStack(spacing: 4) {
                Image(icon: .folderAdd).font(Typography.icon(15))
                Text("New folder")
              }
              .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
              .foregroundStyle(Palette.primaryInk)
            }
            .buttonStyle(.plain)
            .disabled(completion == nil || isUnreadable || creatingBusy || !host.state.isConnected)
          }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .padding(.top, 4)
        list
      }
      .padding(.horizontal, 16)
      .padding(.top, 8)
      .padding(.bottom, 24)
    }
    .background(Palette.app.ignoresSafeArea())
    .safeAreaInset(edge: .bottom, spacing: 0) { foot }
    .ignoresSafeArea(.keyboard, edges: .bottom)
    .kettuNavigationTitle(Text(verbatim: title), subtitle: atDrives ? host.displayName : shortPath(shown))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if isRoot {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel", image: .close, action: cancel)
        }
        if let parent {
          ToolbarItem(placement: .primaryAction) {
            Button("Up one folder", image: .arrowUp) { jumpTo(parent) }
          }
        }
      }
    }
    .task(id: "\(folder)#\(attempt)") { await list() }
    .onDisappear { load.cancel() }
    .stillWaitingAlert(
      load.asks && host.state.isConnected && !creatingFolder, host: host, keepWaiting: { load.keepWaiting() },
      cancel: stopWaiting
    )
    .alert("New folder", isPresented: $creatingFolder) {
      TextField("Folder name", text: $newFolderName)
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
      Button("Cancel", role: .cancel) {}
      Button("Create") { createNewFolder() }
        .disabled(!isValidNewFolderName(newFolderName))
    } message: {
      Text("Creates a folder in \(shortPath(shown)) on \(host.displayName).")
    }
  }

  private func isValidNewFolderName(_ raw: String) -> Bool {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed != ".", trimmed != ".." else { return false }
    return !trimmed.contains("/") && !trimmed.contains("\\") && !trimmed.contains("\0")
  }

  private func createNewFolder() {
    guard let parentPath = completion?.folder else { return }
    let trimmed = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard isValidNewFolderName(trimmed) else { return }
    let createdPath = HostFolderPath.join(parentPath, trimmed)
    creatingBusy = true
    failure = nil
    Task {
      defer { creatingBusy = false }
      do {
        try await host.client.fsMkdir(path: createdPath)
        picked = createdPath
        attempt += 1
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  /// Horizontal quick-access chips for Home, Volumes/Drives, and Root so users can reach external
  /// storage in one tap from any depth.
  private var shortcutsBar: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(shortcuts) { shortcut in
          let active = isShortcutActive(shortcut)
          Button {
            guard !active else { return }
            jumpTo(shortcut.path)
          } label: {
            HStack(spacing: 6) {
              Image(icon: shortcutIcon(shortcut.kind))
                .font(Typography.icon(14))
                .foregroundStyle(active ? Palette.control : Palette.iconInk)
              shortcutLabel(shortcut.kind)
                .font(Typography.scaled(13.5, active ? .semibold : .medium, relativeTo: .footnote))
                .foregroundStyle(active ? Palette.ink : Palette.ink2)
                .lineLimit(1)
            }
            .padding(.horizontal, 11)
            .frame(height: 32)
            .background {
              if active {
                Color.clear.raised(.card, in: Capsule())
              } else {
                Capsule().fill(Palette.subtle)
              }
            }
            .overlay {
              Capsule().strokeBorder(active ? Palette.control.opacity(0.45) : Palette.lineSubtle, lineWidth: 0.5)
            }
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(active ? .isSelected : [])
        }
      }
      .padding(.horizontal, 2)
      .padding(.vertical, 2)
    }
  }

  /// Horizontally scrollable path breadcrumbs anchored to the current folder.
  private var breadcrumbsBar: some View {
    ScrollViewReader { proxy in
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 2) {
          ForEach(Array(crumbs.enumerated()), id: \.element.id) { index, crumb in
            let isLast = index == crumbs.count - 1
            let label = crumb.isDrivesPlace ? String(localized: "This PC") : crumb.name
            if isLast {
              Text(verbatim: label)
                .font(
                  crumb.isDrivesPlace
                    ? .footnote.weight(.semibold) : Typography.mono(12.5, relativeTo: .footnote, weight: .semibold)
                )
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .id("crumb-end")
            } else {
              Button {
                jumpTo(crumb.path)
              } label: {
                Text(verbatim: label)
                  .font(crumb.isDrivesPlace ? .footnote : Typography.mono(12.5, relativeTo: .footnote))
                  .foregroundStyle(.secondary)
                  .padding(.horizontal, 6)
                  .padding(.vertical, 4)
                  .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              Image(icon: .chevronRight)
                .font(Typography.icon(11))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            }
          }
        }
        .padding(.horizontal, 4)
      }
      .onAppear { proxy.scrollTo("crumb-end", anchor: .trailing) }
      .onChange(of: shown) { proxy.scrollTo("crumb-end", anchor: .trailing) }
    }
  }

  @ViewBuilder private var list: some View {
    switch read {
    case nil:
      VStack(spacing: 0) {
        ForEach(0..<6, id: \.self) { index in
          HStack(spacing: 11) {
            if atDrives {
              Image(icon: .hardDrive).font(Typography.icon(20)).foregroundStyle(.tertiary).frame(width: 26)
            } else {
              ProjectFolderMark(size: 24).frame(width: 26)
            }
            Text(verbatim: String(repeating: "x", count: 8 + index * 3)).redacted(reason: .placeholder)
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 12)
          .frame(height: 46)
        }
      }
      .padding(4)
      .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
      .accessibilityLabel("Loading")
    case .failed(let message):
      VStack(alignment: .leading, spacing: 8) {
        Text(verbatim: message).foregroundStyle(Palette.dangerStrong)
        Text("You can go up, or try again.").font(.subheadline).foregroundStyle(.secondary)
        HStack(spacing: 8) {
          Button("Try again") {
            read = nil
            attempt += 1
          }
          .buttonStyle(.secondary(.small))
          if let parent {
            Button("Go up") { jumpTo(parent) }
              .buttonStyle(.secondary(.small))
          }
        }
      }
      .padding(16)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    case .drives(let roots):
      if roots.isEmpty {
        VStack(spacing: 8) {
          Text("No drives found.").foregroundStyle(.secondary)
          Button("Try again") {
            read = nil
            attempt += 1
          }
          .buttonStyle(.secondary(.small))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
      } else {
        VStack(spacing: 0) {
          ForEach(roots, id: \.self) { drive in
            driveRow(drive)
          }
        }
        .padding(4)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
      }
    case .listed:
      if isUnreadable {
        VStack(alignment: .leading, spacing: 8) {
          Text("This folder can't be read on \(host.displayName).")
            .foregroundStyle(Palette.ink)
          Text("Check permissions on your computer, or go up to choose another folder.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
          HStack(spacing: 8) {
            Button("Try again") {
              read = nil
              attempt += 1
            }
            .buttonStyle(.secondary(.small))
            if let parent {
              Button("Go up") { jumpTo(parent) }
                .buttonStyle(.secondary(.small))
            }
          }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
      } else if folders.isEmpty {
        VStack(spacing: 4) {
          Text("No folders here.").foregroundStyle(.secondary)
          if HostFolderPath.isMountedVolumePath(shown, platform: platform) {
            Text("You can still open this folder, or check disk permissions on \(host.displayName).")
              .font(.subheadline)
              .foregroundStyle(.tertiary)
              .multilineTextAlignment(.center)
              .padding(.horizontal, 16)
          } else {
            Text("You can still open this folder.").font(.subheadline).foregroundStyle(.tertiary)
          }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
      } else {
        VStack(spacing: 0) {
          ForEach(folders) { row($0) }
        }
        .padding(4)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
      }
    }
  }

  private func driveRow(_ drive: String) -> some View {
    Button {
      goIn(drive)
    } label: {
      HStack(spacing: 11) {
        Image(icon: .hardDrive)
          .font(Typography.icon(20))
          .foregroundStyle(Palette.iconInk)
          .frame(width: 26)
        Text(verbatim: drive)
          .font(Typography.mono(15, relativeTo: .body, weight: .medium))
          .foregroundStyle(.primary)
          .lineLimit(1)
        Spacer(minLength: 6)
        Image(icon: .chevronRight)
          .font(Typography.icon(15))
          .foregroundStyle(.tertiary)
          .frame(width: 28)
      }
      .padding(.horizontal, 12)
      .frame(height: 46)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text("Go into \(drive)"))
  }

  private func row(_ item: Folder) -> some View {
    let on = item.path == picked
    return HStack(spacing: 0) {
      Button {
        picked = on ? nil : item.path
      } label: {
        HStack(spacing: 11) {
          ProjectFolderMark(size: 24, repo: item.repo).frame(width: 26)
          Text(verbatim: item.name)
            .font(.body.weight(on ? .medium : .regular))
            .foregroundStyle(.primary)
            .lineLimit(1)
          Spacer(minLength: 6)
          if let mark = marks[item.path] {
            Text(mark).font(.footnote).foregroundStyle(.tertiary).lineLimit(1)
          } else if item.repo {
            Text("Git repository").font(.footnote).foregroundStyle(.tertiary).lineLimit(1)
          }
        }
        .padding(.leading, 12)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityAddTraits(on ? .isSelected : [])
      Button {
        goIn(item.path)
      } label: {
        Image(icon: .chevronRight)
          .font(Typography.icon(15))
          .foregroundStyle(.tertiary)
          .frame(width: 40)
          .frame(maxHeight: .infinity)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text("Go into \(item.name)"))
    }
    .frame(height: 46)
    .background {
      if on {
        Color.clear.raised(.card, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
      }
    }
    .animation(.snappy(duration: 0.2), value: on)
  }

  private var foot: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let failure {
        Label {
          Text(verbatim: failure).lineLimit(2)
        } icon: {
          Image(icon: .alertCircle)
        }
        .font(.footnote)
        .foregroundStyle(Palette.dangerStrong)
      } else if atDrives {
        Text("Choose a drive to browse.")
          .font(.subheadline)
          .foregroundStyle(.secondary)
      } else {
        HStack(spacing: 8) {
          Text(verb).font(.subheadline).foregroundStyle(.secondary)
          targetChip
          Spacer(minLength: 0)
        }
      }
      Button {
        open()
      } label: {
        HStack(spacing: 8) {
          if opening { ProgressView().tint(Palette.primaryInk) }
          Text(action)
        }
      }
      .buttonStyle(.primary(.large, fill: true))
      .disabled(target == nil || opening || completion == nil || isUnreadable)
    }
    .padding(.horizontal, 20)
    .padding(.top, 12)
    .padding(.bottom, 4)
    .background(.bar)
  }

  /// The folder's own name in ink, the path above it quiet and cut at its start.
  private var targetChip: some View {
    let path = shortPath(target ?? shown)
    let cut = path.dropLast().lastIndex(of: separator).map { path.index(after: $0) } ?? path.startIndex
    let head = String(path[..<cut])
    let tail = String(path[cut...])
    let repo = folders.first { $0.path == picked }?.repo ?? false
    return HStack(spacing: 5) {
      ProjectFolderMark(size: 15, repo: repo)
      Text("\(Text(verbatim: head).foregroundStyle(.secondary))\(Text(verbatim: tail).foregroundStyle(.primary))")
        .font(Typography.mono(13.5, relativeTo: .footnote))
        .lineLimit(1)
        .truncationMode(.head)
    }
    .padding(.horizontal, 9)
    .frame(height: 28)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    .opacity(target == nil ? 0.5 : 1)
  }

  private var title: String {
    if atDrives { return String(localized: "This PC") }
    let normalized = HostFolderPath.normalizedForComparison(shown, platform: platform)
    if let home, normalized == HostFolderPath.normalizedForComparison(home, platform: platform) {
      return String(localized: "Home folder")
    }
    if shown.hasPrefix("~") { return String(localized: "Home folder") }
    let rootPath = HostFolderPath.root(of: shown, platform: platform)
    if normalized == HostFolderPath.normalizedForComparison(rootPath, platform: platform) {
      return rootPath
    }
    let trimmed = shown.hasSuffix(String(separator)) && shown.count > 1 ? String(shown.dropLast()) : shown
    let name = trimmed.split(separator: separator).last.map(String.init) ?? trimmed
    return name.isEmpty ? trimmed : name
  }

  /// "~/Developer" for a folder in the home folder.
  private func shortPath(_ path: String) -> String {
    guard let home, path == home || path.hasPrefix(home + String(separator)) else { return path }
    return "~" + path.dropFirst(home.count)
  }

  private func isShortcutActive(_ shortcut: HostFolderShortcut) -> Bool {
    if shortcut.kind == .home, shown.hasPrefix("~") { return true }
    return HostFolderPath.normalizedForComparison(shown, platform: platform)
      == HostFolderPath.normalizedForComparison(shortcut.path, platform: platform)
  }

  private func shortcutIcon(_ kind: HostFolderShortcut.Kind) -> ImageResource {
    switch kind {
    case .home: .home
    case .volumes, .drives, .drive: .hardDrive
    case .root: .computer
    }
  }

  @ViewBuilder private func shortcutLabel(_ kind: HostFolderShortcut.Kind) -> some View {
    switch kind {
    case .home: Text("Home folder")
    case .volumes: Text("Volumes")
    case .root: Text("Root")
    case .drives: Text("This PC")
    case .drive(let label): Text(verbatim: label)
    }
  }

  private func list() async {
    guard let ticket = load.begin(folder, again: true) else { return }
    // A page that shows its folders already reads them again quietly.
    let notice = Task {
      try await Task.sleep(for: LatestLoad.noticeAfter)
      if read == nil { load.overdue(ticket) }
    }
    defer { notice.cancel() }
    if atDrives {
      do {
        let roots = try await host.client.listDrives()
        guard load.finish(ticket) else { return }
        drives = roots
        read = .drives(roots)
      } catch {
        guard load.finish(ticket) else { return }
        if (error as? HostRequestError)?.code == "unknown_method" { onDrivesUnsupported() }
        read = .failed(error.localizedDescription)
      }
      return
    }

    let listing = HostFolderPath.listing(folder, platform: platform)
    do {
      let completion = try await host.client.completePath(listing)
      guard load.finish(ticket) else { return }
      if folder.hasPrefix("~") { home = completion.folder }
      read = .listed(completion)
      await readMarks()
    } catch {
      guard load.finish(ticket) else { return }
      read = .failed(error.localizedDescription)
    }
  }

  /// Back to the folder this page was opened from; the first page, which has none, offers another try.
  private func stopWaiting() {
    load.cancel()
    guard read == nil else { return }
    if isRoot {
      read = .failed(String(localized: "Stopped waiting for this folder."))
    } else {
      dismiss()
    }
  }

  private func open() {
    guard let target, !opening else { return }
    opening = true
    failure = nil
    Task {
      do {
        try await choose(target)
      } catch {
        failure = error.localizedDescription
      }
      opening = false
    }
  }

  /// Reads each folder of the page for its mark, all at once; a page of many folders is not read.
  private func readMarks() async {
    guard let mark, folders.count <= 80 else { return }
    let client = host.client
    let separator = String(separator)
    await withTaskGroup(of: (String, PathCompletion?).self) { group in
      for folder in folders {
        group.addTask { (folder.path, try? await client.completePath(folder.path + separator)) }
      }
      for await (path, completion) in group {
        if let completion, let found = mark(completion) { marks[path] = found }
      }
    }
  }
}
