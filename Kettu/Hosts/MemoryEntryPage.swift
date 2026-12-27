import KettuKit
import SwiftUI
import UIKit

/// A memory entry, read as a short document: its layer, provider source, title, summary, who wrote
/// it and when, the session that wrote it while the host still has it, and its text rendered as
/// Markdown. Edit turns the page into its form; with no entry it is the form that adds one.
struct MemoryEntryPage: View {
  let host: HostModel
  /// The session the page was opened from, which its link goes back to instead of opening again.
  var fromSession: String?
  private let startedEditing: Bool
  @State private var scope: MemoryScope
  /// Nil while adding.
  @State private var id: String?
  @State private var editing: Bool
  @State private var removing = false
  @State private var fetchingEntry = false
  @State private var fetchError: String?
  @State private var failure: String?
  @State private var openSession: SessionRef?
  @Environment(AppModel.self) private var app: AppModel?
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL

  init(
    host: HostModel,
    scope: MemoryScope,
    id: String?,
    fromSession: String? = nil,
    startEditing: Bool = false
  ) {
    self.host = host
    self.fromSession = fromSession
    self.startedEditing = startEditing
    _scope = State(initialValue: scope)
    _id = State(initialValue: id)
    _editing = State(initialValue: id == nil || startEditing)
  }

  private var memory: HostMemory { HostMemory.of(host) }
  private var connected: Bool { host.state.isConnected }
  private var layerStatus: MemoryLayerBackendStatus { memory.layerStatus(scope.layer) }

  private var entry: MemoryEntry? {
    guard let id else { return nil }
    return memory.entry(scope, id: id)
  }

  private func canEdit(_ entry: MemoryEntry) -> Bool {
    memory.canUpdate(scope.layer, entry: entry)
  }

  private func canDelete(_ entry: MemoryEntry) -> Bool {
    memory.canDelete(scope.layer, entry: entry)
  }

  private func isReadOnly(_ entry: MemoryEntry) -> Bool {
    let caps = layerStatus.resolvedCapabilities
    return entry.isReadOnly || (!caps.update && !caps.delete)
  }

  private var loadKey: String {
    "\(scope.layer.rawValue):\(scope.project ?? scope.botId ?? ""):\(id ?? ""):\(connected)"
  }

  var body: some View {
    Group {
      if editing, id == nil || (entry.map(canEdit) == true) {
        MemoryEditor(host: host, scope: scope, id: id, entry: entry) { saved in
          id = saved.id
          editing = false
        } cancel: {
          if id == nil || startedEditing { dismiss() } else { editing = false }
        }
      } else if let entry {
        document(entry)
      } else {
        missing
      }
    }
    .task { await memory.follow() }
    .task(id: loadKey) {
      await loadEntry()
    }
    .navigationDestination(item: $openSession) { ref in
      SessionScreen(model: host.session(ref.sessionId))
    }
    .failureAlert($failure)
  }

  private func loadEntry() async {
    await memory.want(scope)
    guard let id, connected, !layerStatus.isDegraded else { return }
    let needDirectFetch = entry == nil || layerStatus.isExternal
    guard needDirectFetch else { return }
    if entry == nil { fetchingEntry = true }
    defer { fetchingEntry = false }
    do {
      _ = try await memory.fetchEntry(scope, id: id)
      fetchError = nil
    } catch {
      if entry == nil { fetchError = MemoryText.failure(error) }
    }
  }

  // MARK: Reading

  private func document(_ entry: MemoryEntry) -> some View {
    let editable = canEdit(entry)
    let deletable = canDelete(entry)
    let movable = scope.project != nil && memory.canMoveToGlobal(from: .project, entry: entry)
    let externalURL = entry.validExternalURL

    return ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 6) {
          layerTag
          if layerStatus.isExternal {
            MemoryProviderSourcePill(
              host: host,
              backendId: layerStatus.backendId,
              name: memory.backendDisplayName(layerStatus.backendId),
              state: layerStatus.state
            )
          }
          if isReadOnly(entry) {
            KindTag(Text("Read-only"), icon: .lock)
          }
        }
        Text(verbatim: entry.title)
          .font(Typography.scaled(22, .semibold, relativeTo: .title2))
          .textSelection(.enabled)
          .padding(.top, 10)
        if !entry.description.isEmpty {
          Text(verbatim: entry.description)
            .font(Typography.scaled(15.5, relativeTo: .callout))
            .foregroundStyle(Palette.ink2)
            .textSelection(.enabled)
            .padding(.top, 6)
        }
        byline(entry).padding(.top, 12)
        sessionLink(entry).padding(.top, 6)
        if let externalURL {
          Link(destination: externalURL) {
            HStack(spacing: 4) {
              Image(icon: .external)
              Text("Open externally")
            }
            .font(Typography.facts)
          }
          .foregroundStyle(Palette.primaryInk)
          .padding(.top, 6)
        }
        text(entry, editable: editable).padding(.top, 20)
      }
      .padding(.horizontal, 20)
      .padding(.top, 8)
      .padding(.bottom, 40)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .background(Palette.desk.ignoresSafeArea())
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if editable {
        ToolbarItem(placement: .topBarTrailing) {
          Button("Edit") { editing = true }.disabled(!connected)
        }
        KettuToolbarSpacer()
      }
      ToolbarItem(placement: .topBarTrailing) {
        SetMore { menu(entry, movable: movable, deletable: deletable) }
      }
    }
    .alert("Delete \u{201C}\(entry.title)\u{201D}?", isPresented: $removing) {
      Button("Delete", role: .destructive) { remove(entry) }
      Button("Cancel", role: .cancel) {}
    } message: {
      if let botId = scope.botId, let botName = host.bot(botId)?.name {
        Text("It is removed from \(botName)\u{2019}s memory, and won\u{2019}t be used in future chats.")
      } else {
        Text("It is removed from Tutti\u{2019}s memory, and agents are not handed it again.")
      }
    }
  }

  private func menu(_ entry: MemoryEntry, movable: Bool, deletable: Bool) -> [PopItem] {
    var items: [PopItem] = [
      .row(String(localized: "Copy Markdown"), icon: .copy) { copyMarkdown(entry) }
    ]
    if let url = entry.validExternalURL {
      items.append(.row(String(localized: "Open externally"), icon: .external) { openURL(url) })
    }
    // Moving is the user's own consent, which a memory for every session needs.
    if let project = scope.project, movable {
      items.append(
        .row(String(localized: "Move to global"), icon: .globe, disabled: !connected) { move(entry, from: project) })
    }
    if deletable {
      items += [
        .line,
        .row(String(localized: "Delete…"), icon: .trash, danger: true, disabled: !connected) { removing = true },
      ]
    }
    return items
  }

  /// Which layer the entry is in: its project's name, Bot's name, or Global.
  private var layerTag: some View {
    switch scope {
    case .global:
      KindTag(Text("Global"), icon: .globe)
    case .project(let path):
      KindTag(Text(verbatim: host.projectName(path)), icon: .folder)
    case .bot(let botId):
      KindTag(Text(verbatim: host.bot(botId)?.name ?? String(localized: "Bot")), icon: .bot)
    }
  }

  /// Who wrote it last and when: "Claude Code · Written 30 minutes ago".
  private func byline(_ entry: MemoryEntry) -> some View {
    let when = Date(timeIntervalSince1970: host.clock.local(entry.updatedAt) / 1000).formatted(
      .relative(presentation: .named))
    return HStack(spacing: 6) {
      if let agentId = entry.source.agentId {
        AgentMark(agentId, size: 13)
      } else {
        Image(icon: .user).font(Typography.icon(14))
      }
      Text(verbatim: MemoryText.writer(entry, on: host)).fontWeight(.medium).foregroundStyle(Palette.ink2)
      Text(verbatim: "·")
      entry.changedSinceWritten ? Text("Changed \(when)") : Text("Written \(when)")
    }
    .font(Typography.facts)
    .foregroundStyle(Palette.ink3)
    .accessibilityElement(children: .combine)
  }

  /// The session or Bot chat that wrote the entry, while the host still has it.
  @ViewBuilder private func sessionLink(_ entry: MemoryEntry) -> some View {
    if let sessionId = entry.source.sessionId {
      if let botId = scope.botId,
        let bot = host.bot(botId),
        let chat = bot.chat(forSessionId: sessionId),
        !chat.archived
      {
        let title = botChatTitle(chat)
        Button {
          if sessionId == fromSession {
            dismiss()
          } else if let app {
            app.open(.botChat(BotChatRoute(hostId: host.id, botId: botId, chatId: chat.id)))
          } else {
            openSession = SessionRef(hostId: host.id, sessionId: sessionId)
          }
        } label: {
          HStack(spacing: 4) {
            Image(icon: .chat)
            Text(verbatim: title).lineLimit(1)
            Image(icon: .chevronRight).font(Typography.icon(13))
          }
          .font(Typography.facts)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.primaryInk)
        .accessibilityLabel(Text("Go to the session that wrote it: \(title)"))
      } else if let summary = host.summaries[sessionId] {
        let title = summary.title ?? String(localized: "New session")
        Button {
          if sessionId == fromSession {
            dismiss()
          } else {
            openSession = SessionRef(hostId: host.id, sessionId: sessionId)
          }
        } label: {
          HStack(spacing: 4) {
            Image(icon: .sessions)
            Text(verbatim: title).lineLimit(1)
            Image(icon: .chevronRight).font(Typography.icon(13))
          }
          .font(Typography.facts)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.primaryInk)
        .accessibilityLabel(Text("Go to the session that wrote it: \(title)"))
      }
    }
  }

  private func botChatTitle(_ chat: BotChat) -> String {
    if let channelTitle = chat.channel?.chatTitle, !channelTitle.isEmpty { return channelTitle }
    if !chat.title.isEmpty { return chat.title }
    if let sid = chat.sessionId, let summaryTitle = host.summary(sid)?.title, !summaryTitle.isEmpty {
      return summaryTitle
    }
    return String(localized: "New chat")
  }

  private func text(_ entry: MemoryEntry, editable: Bool) -> some View {
    Group {
      if entry.body.isEmpty {
        HStack(spacing: 12) {
          Text("Only the title and summary.")
            .foregroundStyle(.secondary)
          Spacer(minLength: 0)
          if connected && editable {
            Button("Add details") { editing = true }
              .buttonStyle(.quiet(.small))
          }
        }
      } else {
        MarkdownText(markdown: entry.body, projectPath: scope.project)
      }
    }
    .padding(18)
    .frame(maxWidth: .infinity, alignment: .leading)
    .hairlineCard()
  }

  /// In place of an entry that is not there: degraded provider, still being read, unreadable, or gone.
  @ViewBuilder private var missing: some View {
    if layerStatus.isDegraded {
      Form {
        Section {
          MemoryDegradedCard(host: host, layer: scope.layer, status: layerStatus)
        }
      }
      .deskForm()
    } else if fetchingEntry {
      DotMatrix(phase: .chase, size: 16, tint: Palette.ink3)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.desk.ignoresSafeArea())
    } else if let error = fetchError ?? memory.layerError(scope) ?? (memory.entries(scope) == nil ? memory.error : nil)
    {
      ContentUnavailableView {
        Label("Something went wrong", image: .alert)
      } description: {
        Text("Memory could not be read: \(error)")
      } actions: {
        Button("Try again") { Task { await loadEntry() } }
      }
    } else if memory.entries(scope) == nil {
      if connected {
        DotMatrix(phase: .chase, size: 16, tint: Palette.ink3)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ContentUnavailableView("Opens once \(host.displayName) is online.", image: .unavailable)
      }
    } else {
      ContentUnavailableView("This memory entry is no longer here.", image: .brain)
    }
  }

  // MARK: Changes

  private func copyMarkdown(_ entry: MemoryEntry) {
    UIPasteboard.general.string = MemoryText.markdown(for: entry)
    UINotificationFeedbackGenerator().notificationOccurred(.success)
    app?.toast = Toast(
      message: String(localized: "Copied memory"),
      action: String(localized: "OK"),
      seconds: 2.5
    ) {}
  }

  private func move(_ entry: MemoryEntry, from project: String) {
    Task {
      do {
        let moved = try await memory.moveToGlobal(project: project, id: entry.id)
        scope = .global
        id = moved.id
      } catch {
        failure = MemoryText.failure(error)
      }
    }
  }

  private func remove(_ entry: MemoryEntry) {
    Task {
      do {
        try await memory.remove(scope, id: entry.id)
        dismiss()
      } catch {
        failure = MemoryText.failure(error)
      }
    }
  }
}

/// An entry written on its own page: the title and summary as fields, the text as its Markdown
/// source. The host refuses a write that looks like it holds a secret, and the alert says why.
private struct MemoryEditor: View {
  let host: HostModel
  let scope: MemoryScope
  /// Nil adds a new entry.
  let id: String?
  let saved: (MemoryEntry) -> Void
  let cancel: () -> Void
  private let initial: MemoryDraft?
  @State private var title: String
  @State private var summary: String
  @State private var content: String
  @State private var busy = false
  @State private var failure: String?

  init(
    host: HostModel, scope: MemoryScope, id: String?, entry: MemoryEntry?,
    saved: @escaping (MemoryEntry) -> Void, cancel: @escaping () -> Void
  ) {
    self.host = host
    self.scope = scope
    self.id = id
    self.saved = saved
    self.cancel = cancel
    initial = entry.map { MemoryDraft(title: $0.title, description: $0.description, body: $0.body) }
    _title = State(initialValue: entry?.title ?? "")
    _summary = State(initialValue: entry?.description ?? "")
    _content = State(initialValue: entry?.body ?? "")
  }

  private var draft: MemoryDraft { MemoryDraft(title: title, description: summary, body: content) }
  private var ready: Bool {
    !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && draft != initial && !busy
      && host.state.isConnected
  }

  var body: some View {
    Form {
      Section {
        SetField(Text("Title"), prompt: Text("Prefers pnpm"), text: $title)
        SetField(Text("In one line"), prompt: Text("What agents see in the list"), text: $summary)
      }
      Section {
        TextField(
          "Content", text: $content, prompt: Text("One thing, and why").foregroundStyle(Palette.faint), axis: .vertical
        )
        .font(Typography.body)
        .foregroundStyle(Palette.ink)
        .lineLimit(8...)
        .lineSpacing(2)
      } header: {
        SetHead(title: Text("Content")) { Text(verbatim: "Markdown").fontWeight(.regular) }
      } footer: {
        FormFootnoteMark { Text("One thing per entry, with why. Memory never keeps keys or passwords.") }
      }
    }
    .deskForm()
    .kettuNavigationTitle(id == nil ? Text("Add memory") : Text("Edit memory"), ground: Palette.desk)
    .navigationBarTitleDisplayMode(.inline)
    .navigationBarBackButtonHidden()
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button("Cancel", action: cancel)
      }
      ToolbarItem(placement: .confirmationAction) {
        if busy {
          DotMatrix(phase: .chase, size: 14, tint: Palette.ink2)
        } else {
          Button("Save", action: save)
            .disabled(!ready)
        }
      }
    }
    .onChange(of: title) { _, new in
      if new.count > MemoryDraft.titleChars { title = String(new.prefix(MemoryDraft.titleChars)) }
    }
    .onChange(of: summary) { _, new in
      // The summary is one line in the index agents read, so a pasted break becomes a space.
      var line = SafeTextParsers.collapseNewlines(new)
      if line.count > MemoryDraft.descriptionChars { line = String(line.prefix(MemoryDraft.descriptionChars)) }
      if line != new { summary = line }
    }
    .onChange(of: content) { _, new in
      if new.count > MemoryDraft.bodyChars { content = String(new.prefix(MemoryDraft.bodyChars)) }
    }
    .failureAlert($failure, title: "Couldn't save it")
  }

  private func save() {
    busy = true
    Task {
      do {
        saved(try await HostMemory.of(host).save(scope, id: id, draft: draft))
      } catch {
        failure = MemoryText.failure(error)
      }
      busy = false
    }
  }
}
