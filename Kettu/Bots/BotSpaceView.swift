import KettuKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// A Bot's own files: the notes it writes, what the user sent it and what it needs for a while.
struct BotSpaceView: View {
  enum SpaceGroup: String, CaseIterable, Identifiable {
    case all, notes, inbox, temp

    var id: String { rawValue }

    var title: LocalizedStringKey {
      switch self {
      case .all: "All"
      case .notes: "Notes"
      case .inbox: "From you"
      case .temp: "Temp"
      }
    }
  }

  let host: HostModel
  let bot: BotView
  @Binding var importingFile: Bool
  let onOpenFile: (BotWorkspaceEntry) -> Void

  @State private var space: BotSpaceList?
  @State private var query = ""
  @State private var group: SpaceGroup = .all
  @State private var loading = false
  @State private var uploading = false
  @State private var cleaningTemp = false
  @State private var failure: String?

  private var online: Bool { host.state.isConnected }

  private var trimmedQuery: String {
    query.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private func filtered(_ items: [BotWorkspaceEntry]) -> [BotWorkspaceEntry] {
    let needle = trimmedQuery.lowercased()
    guard !needle.isEmpty else { return items }
    return items.filter {
      $0.name.lowercased().contains(needle) || $0.path.lowercased().contains(needle)
    }
  }

  var body: some View {
    List {
      if let space {
        if space.notes.isEmpty && space.inbox.isEmpty && space.temp.isEmpty {
          BotDetailEmptyStage(
            icon: .folder,
            title: Text("No files yet"),
            description: Text("Notes \(bot.name) writes and files you send are kept here.")
          ) {
            Button("Add file", image: .plus) { importingFile = true }
              .buttonStyle(.primary(.regular, pill: true))
              .disabled(!online || uploading)
          }
          .botRow()
        } else {
          files(space)
        }
      } else if loading || (online && failure == nil) {
        DotMatrix(phase: .chase, size: 18, tint: Palette.ink3)
          .frame(maxWidth: .infinity)
          .botRow(top: 72, bottom: 72)
      } else {
        BotDetailEmptyStage(
          icon: .folder,
          title: Text("Files can’t be read"),
          description: online ? Text("Pull down to try again.") : Text("\(host.displayName) is offline.")
        )
        .botRow()
      }
    }
    .botList()
    .fileImporter(isPresented: $importingFile, allowedContentTypes: [.item]) { result in
      handleFileImport(result)
    }
    .task(id: "\(host.id)/\(bot.id)/\(online)") {
      await loadSpace()
    }
    .refreshable {
      await loadSpace()
    }
    .failureAlert($failure)
  }

  @ViewBuilder private func files(_ space: BotSpaceList) -> some View {
    let notes = group == .all || group == .notes ? filtered(space.notes) : []
    let inbox = group == .all || group == .inbox ? filtered(space.inbox) : []
    let temp = group == .all || group == .temp ? filtered(space.temp) : []
    SearchField(prompt: Text("Search \(bot.name)’s files"), text: $query).botRow(top: 6, bottom: 4)
    Segmented(selection: $group, options: SpaceGroup.allCases, small: true) { Text($0.title) }
      .botRow(top: 6, bottom: 2)
    if uploading {
      HStack(spacing: 8) {
        DotMatrix(phase: .chase, size: 12, tint: Palette.fox)
        Text("Adding the file").font(Typography.scaled(13.5, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
      }
      .botRow()
    }
    if notes.isEmpty && inbox.isEmpty && temp.isEmpty {
      (trimmedQuery.isEmpty ? Text("Nothing here") : Text("Nothing matches"))
        .font(Typography.scaled(14.5, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink3)
        .frame(maxWidth: .infinity)
        .botRow(top: 28, bottom: 28)
    }
    if !notes.isEmpty {
      BotListHeader(title: Text("Notes"), count: notes.count) { Text("\(bot.name) wrote these") }
      ForEach(notes) { fileRow($0, icon: .note) }
    }
    if !inbox.isEmpty {
      BotListHeader(title: Text("From you"), count: inbox.count) { Text("chats and channels") }
      ForEach(inbox) { fileRow($0, icon: .file) }
    }
    if !temp.isEmpty {
      BotListHeader(title: Text("Temporary"), count: temp.count) { Text("cleared after 7 days") }
      ForEach(temp) { entry in
        HStack(spacing: 8) {
          fileRow(entry, icon: .file)
          if entry.id == temp.first?.id {
            Button(cleaningTemp ? "Cleaning…" : "Clean") { cleanTemp() }
              .buttonStyle(.plain)
              .font(Typography.scaled(14.5, relativeTo: .subheadline))
              .foregroundStyle(Palette.primaryInk)
              .frame(minHeight: 44)
              .disabled(!online || cleaningTemp)
              .accessibilityHint("Clears the temporary files")
          }
        }
        .botRow()
      }
    }
    BotListFooter(text: Text("\(space.totalFileCount) files · \(BotV2Labels.byteSizeText(space.totalBytes))")) {
      Text("On \(host.displayName)")
    }
  }

  private func fileRow(_ entry: BotWorkspaceEntry, icon: ImageResource) -> some View {
    Button {
      onOpenFile(entry)
    } label: {
      BotListRow(title: entry.name) {
        BotRowTile(raised: true) {
          if entry.kind == .folder {
            Image(icon: .folder).font(Typography.icon(17)).foregroundStyle(Palette.folder)
          } else {
            Image(icon: icon == .note ? .note : TreeMark.icon(entry.name)).font(Typography.icon(17))
          }
        }
      } lines: {
        HStack(spacing: 7) {
          if Calendar.current.isDateInToday(Date(timeIntervalSince1970: entry.updatedAt / 1000)) {
            Text("NEW").font(Typography.scaled(11.5, .semibold, relativeTo: .caption2)).kerning(0.4)
              .foregroundStyle(Palette.primaryInk)
          }
          Text(verbatim: facts(entry)).lineLimit(1)
        }
      }
    }
    .buttonStyle(.plain)
    .botRow()
  }

  private func facts(_ entry: BotWorkspaceEntry) -> String {
    let date = Date(timeIntervalSince1970: entry.updatedAt / 1000)
    let day = Calendar.current.isDateInToday(date) ? String(localized: "Today") : BotMemoryView.day(entry.updatedAt)
    let size =
      entry.kind == .folder
      ? entry.itemCount.map { String(localized: "\($0) items") } : BotV2Labels.byteSizeText(entry.size)
    return [entry.updatedAt > 0 ? day : nil, size].compactMap(\.self).joined(separator: " · ")
  }

  private func loadSpace() async {
    guard online else { return }
    loading = space == nil
    defer { loading = false }
    do {
      space = try await host.botSpaceList(bot.id)
    } catch {
      failure = host.words(for: error)
    }
  }

  private func handleFileImport(_ result: Result<URL, any Error>) {
    switch result {
    case .failure(let err):
      failure = err.localizedDescription
    case .success(let url):
      uploading = true
      Task {
        defer { uploading = false }
        do {
          let data = try await Task.detached(priority: .userInitiated) {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            return try PickedFileReader.readBytes(at: url, maxBytes: PickedFileLimits.botSpaceBytes)
          }.value
          _ = try await host.botSpaceAdd(botId: bot.id, name: url.lastPathComponent, bytes: data)
          await loadSpace()
        } catch AttachmentFile.ReadFailure.tooLarge {
          failure = RemoteChannel.tooLarge
        } catch {
          failure = host.words(for: error)
        }
      }
    }
  }

  private func cleanTemp() {
    cleaningTemp = true
    Task {
      defer { cleaningTemp = false }
      do {
        _ = try await host.botWorkspaceClean(bot.id, path: "tmp")
        await loadSpace()
      } catch {
        failure = host.words(for: error)
      }
    }
  }
}

/// Full-page file preview (Markdown rendered by default, top-right source toggle, bottom Copy/Share bar).
struct BotSpaceFilePreview: View {
  let host: HostModel
  let bot: BotView
  let entry: BotWorkspaceEntry

  @Environment(AppModel.self) private var app: AppModel?
  @State private var fileContent: BotWorkspaceFileContent?
  @State private var showSource = false
  @State private var loading = false
  @State private var failure: String?

  private var isMarkdown: Bool {
    let ext = (entry.name as NSString).pathExtension.lowercased()
    return ext == "md" || ext == "mdx" || ext == "markdown"
  }

  var body: some View {
    Group {
      if loading {
        DotMatrix(phase: .chase, size: 18, tint: Palette.ink3)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if let fileContent {
        if fileContent.binary {
          ContentUnavailableView(
            "Binary file",
            image: .file,
            description: Text(
              "\(entry.name) (\(BotV2Labels.byteSizeText(fileContent.size))) cannot be previewed as text.")
          )
        } else {
          ScrollView {
            VStack(alignment: .leading, spacing: 12) {
              if fileContent.truncated {
                Text("Showing the first portion of this large file.")
                  .font(Typography.scaled(12, relativeTo: .caption))
                  .foregroundStyle(Palette.warning)
              }
              if isMarkdown && !showSource {
                MarkdownText(markdown: fileContent.content)
              } else {
                Text(verbatim: fileContent.content)
                  .font(Typography.mono(13, relativeTo: .footnote))
                  .foregroundStyle(Palette.ink)
                  .textSelection(.enabled)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
            .padding(16)
          }
        }
      } else {
        ContentUnavailableView("Couldn't read file", image: .alert)
      }
    }
    .background(Palette.app)
    .kettuAnchoredBottomBar {
      if let text = fileContent?.content, !(fileContent?.binary ?? true) {
        HStack(spacing: 10) {
          Button {
            UIPasteboard.general.string = text
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            app?.toast = Toast(
              message: String(localized: "Copied file content"),
              action: String(localized: "OK"),
              seconds: 2.0
            ) {}
          } label: {
            Label("Copy", image: .copy)
              .frame(maxWidth: .infinity)
          }
          .buttonStyle(.card(.secondary))

          ShareLink(item: text, subject: Text(verbatim: entry.name)) {
            Label("Share", image: .share)
              .frame(maxWidth: .infinity)
          }
          .buttonStyle(.card(.primary))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .kettuGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous), fallback: .tray)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
      }
    }
    .kettuNavigationTitle(Text(verbatim: entry.name), subtitle: BotV2Labels.byteSizeText(entry.size))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if fileContent != nil, !(fileContent?.binary ?? true), isMarkdown {
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            showSource.toggle()
          } label: {
            Image(icon: showSource ? .eye : .code)
          }
          .accessibilityLabel(showSource ? "Preview" : "Source")
        }
      }
    }
    .task {
      loading = true
      defer { loading = false }
      do {
        fileContent = try await host.botWorkspaceRead(bot.id, path: entry.path)
      } catch {
        failure = host.words(for: error)
      }
    }
    .failureAlert($failure)
  }
}
