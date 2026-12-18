import KettuKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Bot Panel · Files Detail View (Desktop 12-08 hi-fi)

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
  var onOpenFile: ((BotWorkspaceEntry) -> Void)? = nil

  @State private var space: BotSpaceList?
  @State private var query = ""
  @State private var group: SpaceGroup = .all
  @State private var loading = false
  @State private var uploading = false
  @State private var cleaningTemp = false
  @State private var previewEntry: BotWorkspaceEntry?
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
    Form {
      if let space {
        let isAllEmpty = space.notes.isEmpty && space.inbox.isEmpty && space.temp.isEmpty
        let notes = (group == .all || group == .notes) ? filtered(space.notes) : []
        let inbox = (group == .all || group == .inbox) ? filtered(space.inbox) : []
        let temp = (group == .all || group == .temp) ? filtered(space.temp) : []
        let hasMatches = !notes.isEmpty || !inbox.isEmpty || !temp.isEmpty

        if isAllEmpty {
          Section {
            BotDetailEmptyStage(
              icon: .folder,
              title: Text("No files yet"),
              description: Text("Notes \(bot.name) writes and files you send appear here.")
            ) {
              Button {
                importingFile = true
              } label: {
                Label("Add file", image: .plus)
              }
              .buttonStyle(.primary(.regular, pill: true))
              .disabled(!online || uploading)
            }
            .formBareRow()
          }
        } else {
          // Search bar + All / Notes / From you / Temp pill filters
          Section {
            SearchField(prompt: Text("Search \(bot.name)’s files"), text: $query, raised: true)
              .formBareRow()

            ScrollView(.horizontal, showsIndicators: false) {
              HStack(spacing: 6) {
                ForEach(SpaceGroup.allCases) { item in
                  let active = group == item
                  let count = countForGroup(item, in: space)
                  Button {
                    withAnimation(.snappy(duration: 0.18)) {
                      group = item
                    }
                  } label: {
                    HStack(spacing: 4) {
                      Text(item.title)
                      if count > 0 && item != .all {
                        Text(count, format: .number)
                          .font(Typography.scaled(11, .semibold, relativeTo: .caption2))
                          .foregroundStyle(active ? Palette.primaryInk.opacity(0.85) : Palette.ink3)
                          .monospacedDigit()
                      }
                    }
                    .font(Typography.scaled(12.5, active ? .semibold : .medium, relativeTo: .caption))
                    .foregroundStyle(active ? Palette.primaryInk : Palette.ink2)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(active ? Palette.primaryBg : Palette.card, in: Capsule())
                    .overlay {
                      Capsule().strokeBorder(active ? Palette.control.opacity(0.35) : Palette.line, lineWidth: 0.5)
                    }
                  }
                  .buttonStyle(.plain)
                }
                if uploading {
                  DotMatrix(phase: .chase, size: 12, tint: Palette.primaryInk)
                    .padding(.leading, 4)
                }
              }
            }
            .padding(.top, 8)
            .formBareRow()
          }

          if !hasMatches {
            Section {
              VStack(spacing: 8) {
                Text(trimmedQuery.isEmpty ? "No files in this group" : "No matching files")
                  .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
                  .foregroundStyle(Palette.ink2)
                if !trimmedQuery.isEmpty {
                  Button("Clear search") {
                    query = ""
                  }
                  .buttonStyle(.quiet(.small))
                } else if group != .all {
                  Button("Show all") {
                    group = .all
                  }
                  .buttonStyle(.quiet(.small))
                }
              }
              .frame(maxWidth: .infinity)
              .padding(.vertical, 14)
            }
          }

          if !notes.isEmpty {
            Section {
              ForEach(notes) { entry in
                fileRow(entry, defaultIcon: .doc, defaultTint: Palette.iconInk)
              }
            } header: {
              HStack(spacing: 5) {
                CountedHeader(title: Text("Notes"), count: notes.count)
                Text(verbatim: "·")
                  .foregroundStyle(Palette.ink3)
                Text("\(bot.name) wrote these")
                  .font(Typography.scaled(12, relativeTo: .caption))
                  .foregroundStyle(Palette.ink3)
                  .textCase(nil)
              }
            }
          }

          if !inbox.isEmpty {
            Section {
              ForEach(inbox) { entry in
                fileRow(entry, defaultIcon: .file, defaultTint: Palette.folder)
              }
            } header: {
              HStack(spacing: 5) {
                CountedHeader(title: Text("From you"), count: inbox.count)
                Text(verbatim: "·")
                  .foregroundStyle(Palette.ink3)
                Text("chats and channels")
                  .font(Typography.scaled(12, relativeTo: .caption))
                  .foregroundStyle(Palette.ink3)
                  .textCase(nil)
              }
            }
          }

          if !temp.isEmpty {
            Section {
              ForEach(temp) { entry in
                fileRow(entry, defaultIcon: .file, defaultTint: Palette.iconInk)
              }
            } header: {
              HStack(spacing: 5) {
                CountedHeader(title: Text("Temporary"), count: temp.count)
                Text(verbatim: "·")
                  .foregroundStyle(Palette.ink3)
                Text("cleared after 7 days")
                  .font(Typography.scaled(12, relativeTo: .caption))
                  .foregroundStyle(Palette.ink3)
                  .textCase(nil)
                Spacer()
                Button(cleaningTemp ? "Cleaning…" : "Clean temp files") {
                  cleanTemp()
                }
                .font(Typography.scaled(12, .medium, relativeTo: .caption))
                .foregroundStyle(Palette.danger)
                .textCase(nil)
                .buttonStyle(.plain)
                .disabled(!online || cleaningTemp)
              }
            }
          }

          // Footer summary matching desktop (`N files · <size> · On <Host>`)
          Section {
            HStack {
              Text("\(space.totalFileCount) files · \(BotV2Labels.byteSizeText(space.totalBytes))")
                .monospacedDigit()
              Spacer()
              Text("On \(host.displayName)")
            }
            .font(Typography.scaled(12, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .formBareRow()
          }
        }
      } else if loading {
        Section {
          HStack {
            Spacer()
            DotMatrix(phase: .chase, size: 18, tint: Palette.ink3)
            Spacer()
          }
          .padding(.vertical, 56)
          .formBareRow()
        }
      } else {
        Section {
          BotDetailEmptyStage(
            icon: .folder,
            title: Text("Files unavailable"),
            description: Text(online ? "Pull down to reload." : "\(host.displayName) is offline.")
          )
          .formBareRow()
        }
      }
    }
    .deskForm()
    .fileImporter(isPresented: $importingFile, allowedContentTypes: [.item]) { result in
      handleFileImport(result)
    }
    .modifier(
      OptionalSpaceFileDestination(
        enabled: onOpenFile == nil,
        entry: $previewEntry,
        host: host,
        bot: bot
      )
    )
    .task(id: "\(host.id)/\(bot.id)/\(online)") {
      await loadSpace()
    }
    .refreshable {
      await loadSpace()
    }
    .failureAlert($failure)
  }

  private func countForGroup(_ group: SpaceGroup, in space: BotSpaceList) -> Int {
    switch group {
    case .all: space.totalFileCount
    case .notes: space.notes.count
    case .inbox: space.inbox.count
    case .temp: space.temp.count
    }
  }

  private func fileRow(_ entry: BotWorkspaceEntry, defaultIcon: ImageResource, defaultTint: Color) -> some View {
    let isNew = BotAVDateHelpers.isToday(ms: entry.updatedAt)
    return Button {
      if let onOpenFile {
        onOpenFile(entry)
      } else {
        previewEntry = entry
      }
    } label: {
      HStack(spacing: 11) {
        Image(icon: entry.kind == .folder ? .folder : defaultIcon)
          .font(Typography.icon(17))
          .foregroundStyle(entry.kind == .folder ? Palette.folder : defaultTint)
          .frame(width: 22, height: 22)
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(verbatim: entry.name)
              .font(Typography.scaled(15, .medium, relativeTo: .body))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            if isNew {
              Text("NEW")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(Palette.primaryInk)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Palette.primaryBg, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
          }
          HStack(spacing: 6) {
            if entry.kind == .folder, let count = entry.itemCount {
              Text("\(count) items")
            } else {
              Text(verbatim: BotV2Labels.byteSizeText(entry.size))
            }
            if entry.updatedAt > 0 {
              Text(verbatim: "· \(BotV2Labels.relativeTime(entry.updatedAt))")
            }
          }
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
        }
        Spacer()
        Image(icon: .chevronRight).font(Typography.icon(12)).foregroundStyle(.tertiary)
      }
      .padding(.vertical, 2)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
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
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
          let data = try Data(contentsOf: url)
          _ = try await host.botSpaceAdd(botId: bot.id, name: url.lastPathComponent, bytes: data)
          await loadSpace()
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

// MARK: - Bot Work Record (All / Not done + By day / By chat + Source filter)

struct BotWorkRecordView: View {
  enum SourceFilter: String, CaseIterable {
    case all, chat, channel, webhook, routine, handoff

    var title: String {
      switch self {
      case .all: String(localized: "All sources")
      case .chat: String(localized: "Chat")
      case .channel: String(localized: "Channels")
      case .webhook: String(localized: "Webhooks")
      case .routine: String(localized: "Routines")
      case .handoff: String(localized: "Handoffs")
      }
    }
  }

  enum Grouping: String, CaseIterable {
    case byDay
    case byChat
  }

  let host: HostModel
  let bot: BotView
  var onSelectTask: ((String) -> Void)? = nil

  @State private var query = ""
  @State private var onlyNotDone = false
  @State private var grouping: Grouping = .byDay
  @State private var sourceFilter: SourceFilter = .all
  @State private var selectedRequestId: String?

  private var grouped: (rows: [BotRequest], earlier: [String: [BotRequest]], notDoneCount: Int) {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let raw = host.requests(forBot: bot.id).sorted { $0.createdAt > $1.createdAt }
    let folded = BotRequest.groupedAttempts(raw)
    let bySearchAndSource = folded.rows.filter { req in
      if !trimmed.isEmpty {
        let hit =
          req.title.lowercased().contains(trimmed)
          || req.projectName.lowercased().contains(trimmed)
          || (req.summary?.lowercased().contains(trimmed) ?? false)
        if !hit { return false }
      }
      switch sourceFilter {
      case .all: break
      case .chat: if req.source.kind != .main && req.source.kind != .mention { return false }
      case .channel: if req.source.kind != .channel { return false }
      case .webhook: if req.source.kind != .webhook { return false }
      case .routine: if req.source.kind != .routine { return false }
      case .handoff: if req.source.kind != .handoff { return false }
      }
      return true
    }
    let notDoneCount = bySearchAndSource.count { isNotDone($0) }
    let rows = onlyNotDone ? bySearchAndSource.filter { isNotDone($0) } : bySearchAndSource
    return (rows, folded.earlier, notDoneCount)
  }

  private func isNotDone(_ req: BotRequest) -> Bool {
    req.status == .failed || req.status == .approvalTimeout || req.status == .expired || req.status == .cancelled
  }

  var body: some View {
    let data = grouped
    Form {
      Section {
        SearchField(prompt: Text("Search work record"), text: $query, raised: true)
          .formBareRow()

        HStack(spacing: 6) {
          // All / Not done pills
          togglePill(title: String(localized: "All"), active: !onlyNotDone) {
            onlyNotDone = false
          }
          togglePill(
            title: data.notDoneCount > 0
              ? String(localized: "Not done \(data.notDoneCount)")
              : String(localized: "Not done"),
            active: onlyNotDone
          ) {
            onlyNotDone = true
          }

          Spacer(minLength: 4)

          // By day / By chat switch
          HStack(spacing: 2) {
            groupSegment(title: String(localized: "By day"), active: grouping == .byDay) {
              grouping = .byDay
            }
            groupSegment(title: String(localized: "By chat"), active: grouping == .byChat) {
              grouping = .byChat
            }
          }
          .padding(2)
          .background(Palette.subtle, in: Capsule())
        }
        .padding(.top, 8)
        .formBareRow()

        HStack(spacing: 8) {
          Menu {
            ForEach(SourceFilter.allCases, id: \.self) { f in
              Button {
                sourceFilter = f
              } label: {
                if sourceFilter == f {
                  Label(f.title, image: .check)
                } else {
                  Text(verbatim: f.title)
                }
              }
            }
          } label: {
            filterPill(sourceFilter.title)
          }

          Spacer()
          Text(verbatim: "\(data.rows.count)")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
            .monospacedDigit()
        }
        .padding(.top, 6)
        .formBareRow()
      }

      if data.rows.isEmpty {
        Section {
          BotDetailEmptyStage(
            icon: .history,
            title: Text(onlyNotDone ? "No unfinished tasks" : "No matching records")
          )
          .formBareRow()
        }
      } else if grouping == .byDay {
        let daySections = BotRequest.groupDoneByDay(data.rows)
        ForEach(daySections) { section in
          Section {
            ForEach(section.requests) { req in
              recordRow(req, retries: data.earlier[req.id] ?? [])
            }
          } header: {
            CountedHeader(
              title: Text(verbatim: BotV2Labels.doneDayTitle(section.dayStartMs)),
              count: section.requests.count
            )
          }
        }
      } else {
        let chatSections = BotRequest.groupDoneByChat(data.rows) { req in
          resolveRecordChatOrigin(for: req)
        }
        ForEach(chatSections) { section in
          Section {
            ForEach(section.requests) { req in
              recordRow(req, retries: data.earlier[req.id] ?? [])
            }
          } header: {
            CountedHeader(title: Text(verbatim: section.title), count: section.requests.count)
          }
        }
      }
    }
    .deskForm()
    .kettuNavigationTitle(Text("Work record"), subtitle: bot.name)
    .navigationBarTitleDisplayMode(.inline)
    .modifier(
      OptionalTaskDetailDestination(
        enabled: onSelectTask == nil,
        requestId: $selectedRequestId,
        host: host,
        bot: bot
      )
    )
  }

  private func recordRow(_ req: BotRequest, retries: [BotRequest]) -> some View {
    let badge = BotV2Labels.requestStatusLabel(req.status)
    return Button {
      if let onSelectTask {
        onSelectTask(req.id)
      } else {
        selectedRequestId = req.id
      }
    } label: {
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 6) {
          Text(verbatim: req.title.isEmpty ? req.projectName : req.title)
            .font(Typography.scaled(15, .medium, relativeTo: .body))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          if !retries.isEmpty {
            BotMiniTag(verbatim: "\(retries.count + 1) tries")
          }
          Spacer(minLength: 4)
          Text(verbatim: badge.text)
            .font(Typography.scaled(11, .semibold, relativeTo: .caption2))
            .foregroundStyle(badge.ink)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(badge.tint, in: Capsule())
        }
        HStack(spacing: 6) {
          BotSourceBadge(kind: req.source.kind, label: req.source.badgeLabel, compact: true)
          Text(verbatim: req.projectName.isEmpty ? host.displayName : req.projectName)
            .lineLimit(1)
          Spacer()
          Text(verbatim: BotV2Labels.relativeTime(req.createdAt))
        }
        .font(Typography.scaled(12, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
      }
      .padding(.vertical, 2)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private func resolveRecordChatOrigin(for req: BotRequest) -> (id: String, title: String) {
    let source = req.source
    if source.kind == .channel {
      if let chat = bot.allChats.first(where: {
        $0.channel?.channelKey == source.channelKey && $0.channel?.chatId == source.chatId
      }) {
        return (chat.id, chat.channel?.chatTitle ?? (chat.title.isEmpty ? String(localized: "Channel") : chat.title))
      }
      let title = source.channelTitle?.isEmpty == false ? source.channelTitle! : String(localized: "Channel")
      return ("channel:\(source.channelKey ?? title)", title)
    }
    if source.kind == .routine { return ("routine", String(localized: "Routine")) }
    if source.kind == .webhook { return ("webhook", String(localized: "Webhook")) }
    if source.kind == .handoff { return ("handoff", String(localized: "Handoff")) }
    if source.kind == .mention { return ("mention", String(localized: "Mentioned")) }
    if let sid = source.sessionId, let chat = bot.chat(forSessionId: sid) {
      let title =
        chat.title.isEmpty
        ? (host.summary(sid)?.title ?? String(localized: "Main chat"))
        : chat.title
      return (chat.id, title)
    }
    return ("main", String(localized: "Main chat"))
  }

  private func togglePill(title: String, active: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(verbatim: title)
        .font(Typography.scaled(12.5, active ? .semibold : .medium, relativeTo: .caption))
        .foregroundStyle(active ? Palette.primaryInk : Palette.ink2)
        .padding(.horizontal, 10)
        .padding(.vertical, 5.5)
        .background(active ? Palette.primaryBg : Palette.card, in: Capsule())
        .overlay {
          Capsule().strokeBorder(active ? Palette.control.opacity(0.35) : Palette.line, lineWidth: 0.5)
        }
    }
    .buttonStyle(.plain)
  }

  private func groupSegment(title: String, active: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(verbatim: title)
        .font(Typography.scaled(11.5, active ? .semibold : .medium, relativeTo: .caption2))
        .foregroundStyle(active ? Palette.ink : Palette.ink3)
        .padding(.horizontal, 8.5)
        .padding(.vertical, 4.5)
        .background(active ? Palette.card : Color.clear, in: Capsule())
    }
    .buttonStyle(.plain)
  }

  private func filterPill(_ title: String) -> some View {
    HStack(spacing: 4) {
      Text(verbatim: title)
      Image(icon: .chevronDown).font(Typography.icon(10, .semibold))
    }
    .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
    .foregroundStyle(Palette.ink)
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .background(Palette.card, in: Capsule())
    .overlay { Capsule().strokeBorder(Palette.line, lineWidth: 0.5) }
  }
}
