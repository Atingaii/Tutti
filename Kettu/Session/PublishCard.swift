import KettuKit
import SwiftUI

/// An agent asks to publish a folder to the Kettu Marketplace, as a new listing or a new version,
/// or to unlist one: what the desktop's card asks, laid out for the phone's width. Who sees a new
/// listing, a new version's notes and a first publish's publisher name can be changed on the card;
/// with a dock, the dock holds only the answers and sends what the card holds. Publish uploads
/// with the computer's sign-in; Not now keeps a draft and uploads nothing. The same card confirms
/// a folder checked from Published, where Publish publishes it.
struct PublishCard: View {
  typealias Send = (
    MarketPublishEntry.Decision, MarketPublishEntry.Visibility?, String?, String?
  ) async throws -> Void

  let entry: MarketPublishEntry
  private let host: HostModel
  /// Who wrote the notes; nil when no agent asked, as for a folder the user checked.
  private let agentName: String?
  /// 当前登录账号已有的发布者 `@handle`（若有，确认卡片默认展示）。
  private let publisherHandle: String?
  private let send: Send
  /// The quiet answer's name where it keeps no draft, such as Cancel for a folder just checked.
  private var laterTitle: String?
  /// Drawn as the dock's answer: who sees it, the notes, the publisher, Not now and Publish.
  private var dock = false
  /// Swaps the dock for the composer, so the answer is a message instead.
  private var replyInstead: (() -> Void)?
  @Environment(\.answersInDock) private var inDock
  @State private var filesOpen = false
  @State private var busy: String?
  private let drafts = PublishDrafts.shared

  init(entry: MarketPublishEntry, model: SessionModel, dock: Bool = false) {
    self.init(entry: entry, host: model.host, agentName: model.agentName) { decision, visibility, notes, handle in
      try await model.host.client.answerPublish(
        model.id, entryId: entry.id, decision: decision, visibility: visibility, notes: notes, handle: handle)
    }
    self.dock = dock
    replyInstead = { withAnimation(.easeOut(duration: 0.22)) { model.replyingInstead = true } }
  }

  init(
    entry: MarketPublishEntry, host: HostModel, agentName: String?, publisherHandle: String? = nil,
    laterTitle: String? = nil, send: @escaping Send
  ) {
    self.entry = entry
    self.host = host
    self.agentName = agentName
    self.publisherHandle = publisherHandle
    self.laterTitle = laterTitle
    self.send = send
  }

  private var draft: PublishDrafts.Draft { drafts.draft(entry) }
  private var visibility: MarketPublishEntry.Visibility { draft.visibility }
  private var problem: String? { draft.problem }

  private func edit(_ change: (inout PublishDrafts.Draft) -> Void) {
    var next = draft
    change(&next)
    drafts.items[entry.id] = next
  }

  private var notes: Binding<String> {
    Binding(get: { draft.notes }, set: { value in edit { $0.notes = value } })
  }

  private var handle: Binding<String> {
    Binding(
      get: { draft.handle },
      set: { value in
        edit {
          $0.handle = value.lowercased()
          $0.problem = nil
        }
      })
  }

  var body: some View {
    if dock { dockBody } else { card }
  }

  private var card: some View {
    VStack(alignment: .leading, spacing: 8) {
      VStack(alignment: .leading, spacing: 0) {
        VStack(alignment: .leading, spacing: 0) {
          AskHeading(icon: actionIcon, title: title, note: note)
          PublishListing(entry: entry).padding(.top, 12)
          if entry.isNewListing { visibilityField.padding(.top, 12) }
          facts.padding(.top, 9)
          if entry.isNewVersion { notesField.padding(.top, 8) }
          if entry.suggestedPublisher != nil { publisherField.padding(.top, 12) }
        }
        .padding(.horizontal, 14)
        .padding(.top, 13)
        .padding(.bottom, 14)
        if !inDock {
          CardRule()
          AnswerButtons(
            answers: [
              .init(
                id: "later", title: laterTitle ?? String(localized: "Not now"), look: .quiet,
                icon: laterTitle == nil ? .clock : .close),
              .init(
                id: "confirm", title: confirmTitle, look: entry.action == .delete ? .deny : .allow,
                icon: actionIcon),
            ], busy: busy
          ) { item in
            item.id == "confirm" ? confirm() : answer(.later)
          }
          .disabled(!host.state.isConnected)
          .padding(10)
        }
      }
      .requestCard()
      .waitingCard(inDock)
      if let problem, !inDock { problemLine(problem) }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Marketplace request")
  }

  private var dockBody: some View {
    AnswerDock {
      DockHead(icon: actionIcon) {
        Text(
          "\(dockVerb) \(Text(verbatim: subject).fontWeight(.medium).foregroundStyle(Palette.ink))"
        )
        .foregroundStyle(Palette.ink2)
      } trail: {
        if let replyInstead {
          Button(action: replyInstead) {
            HStack(spacing: 6) {
              Image(icon: .keyboard).font(Typography.icon(16))
              Text("Reply instead")
            }
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .frame(minHeight: 32)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      }
    } content: {
      if let problem { problemLine(problem) }
    } actions: {
      DockActions {
        Button {
          confirm()
        } label: {
          Label(confirmTitle, image: actionIcon)
        }
        .buttonStyle(.dock(.primary))
        .tint(entry.action == .delete ? Palette.dangerStrong : Palette.primaryInk)
      } others: {
        Button {
          answer(.later)
        } label: {
          Label(laterTitle ?? String(localized: "Not now"), image: laterTitle == nil ? .clock : .close)
        }
        .buttonStyle(.dock(.secondary))
        .tint(Palette.ink)
      }
      .disabled(busy != nil)
    }
    .disabled(!host.state.isConnected)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Marketplace request")
  }

  /// The listing and the version it would publish.
  private var subject: String {
    guard entry.action == .publish, let version = entry.version else { return entry.item.name }
    return "\(entry.item.name) \(version)"
  }

  private func problemLine(_ problem: String) -> some View {
    Text(verbatim: problem).threadFont(13, relativeTo: .footnote).foregroundStyle(Palette.dangerStrong)
      .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
  }

  private var actionIcon: ImageResource {
    switch entry.action {
    case .unlist: .eyeOff
    case .delete: .trash
    case .publish, .other: .upload
    }
  }

  private var dockVerb: String {
    switch entry.action {
    case .unlist: String(localized: "Unlist")
    case .delete: String(localized: "Delete")
    case .publish, .other: String(localized: "Publish")
    }
  }

  private var title: Text {
    switch entry.action {
    case .unlist: return Text("Unlist \(entry.item.name) from the Tutti Marketplace?")
    case .delete: return Text("Delete private listing \(entry.item.name)?")
    case .publish, .other: return Text("Publish \(subject)?")
    }
  }

  private var note: Text {
    if entry.action == .unlist {
      return Text("It leaves the Marketplace. People who have it keep it and its updates.")
    }
    if entry.action == .delete {
      return Text(
        "This private listing and its uploaded files will be permanently deleted, freeing your cloud storage.")
    }
    if entry.isNewVersion, entry.installs > 0 {
      return Text(
        "\(entry.installs) people have it installed and get it on their next update. Nothing uploads until you tap Publish."
      )
    }
    return Text("Nothing uploads until you tap Publish. Later versions ask you again.")
  }

  private var confirmTitle: String {
    if entry.action == .unlist { return String(localized: "Unlist") }
    if entry.action == .delete { return String(localized: "Delete") }
    if entry.isNewVersion, let version = entry.version { return String(localized: "Publish \(version)") }
    return String(localized: "Publish")
  }

  // MARK: Fields

  private var visibilityField: some View {
    PublishField(label: Text("Visible to")) {
      SegmentPicker(
        choices: [
          .init(value: MarketPublishEntry.Visibility.everyone.rawValue, name: String(localized: "Public")),
          .init(value: MarketPublishEntry.Visibility.onlyMe.rawValue, name: String(localized: "Only me")),
        ], selected: visibility.rawValue
      ) { value in
        edit { $0.visibility = MarketPublishEntry.Visibility(rawValue: value) ?? .everyone }
      }
      Text(
        visibility == .onlyMe
          ? "Not listed and skips public review. Installs on the computers signed in to your account."
          : "Submitted for Tutti review before going live in the public Marketplace."
      )
      .threadFont(12.5, relativeTo: .caption).foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
    }
  }

  /// The version's notes (`.relnote`): a box with its label inside, typed in place.
  private var notesField: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text("Release notes · you can edit them").threadFont(12, relativeTo: .caption).foregroundStyle(.secondary)
      TextField("What changed in this version", text: notes, axis: .vertical)
        .lineLimit(1...8)
        .threadFont(14, relativeTo: .subheadline)
        .foregroundStyle(Palette.ink)
    }
    .padding(.horizontal, 11)
    .padding(.vertical, 9)
    .frame(maxWidth: .infinity, alignment: .leading)
    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Palette.lineStrong, lineWidth: 0.5))
  }

  private var publisherField: some View {
    PublishField(label: Text("Publisher name")) {
      HStack(spacing: 2) {
        Text(verbatim: "@").foregroundStyle(.tertiary)
        TextField("name", text: handle)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
      }
      .font(Typography.mono(13.5, relativeTo: .footnote))
      .publishBox(invalid: problem != nil)
      Text("Your first publish: this name goes on everything you publish. Change it later in Published.")
        .threadFont(12.5, relativeTo: .caption).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  /// What it is (`.ptab2`): a row each, a hairline between them.
  @ViewBuilder private var facts: some View {
    let publish = entry.action == .publish
    PublishFacts {
      if let handle = publisherHandle, !handle.isEmpty, entry.suggestedPublisher == nil {
        PublishFact(label: Text("Publisher")) {
          Text(verbatim: "@\(handle)").font(Typography.mono(13.5, relativeTo: .footnote))
        }
      }
      if !entry.isNewListing {
        PublishFact(label: Text("Visible to")) {
          HStack(spacing: 5) {
            Image(icon: entry.visibility.symbol).font(Typography.icon(14)).foregroundStyle(.secondary)
              .accessibilityHidden(true)
            if publish { Text("\(entry.visibility.title), as before") } else { Text(verbatim: entry.visibility.title) }
          }
        }
      }
      if !entry.adds.isEmpty {
        PublishFact(label: Text("Adds")) {
          ForEach(entry.adds, id: \.label) { group in
            Text(
              "\(Text(verbatim: group.title(workflow: entry.item.kind == "workflow"))) \(Text(verbatim: group.items.joined(separator: group.label == "steps" ? " → " : ", ")).font(Typography.mono(12.5, relativeTo: .footnote)).foregroundStyle(.secondary))"
            )
          }
        }
      }
      if publish, !entry.files.isEmpty { changes }
      if publish {
        PublishFact(label: entry.item.kind == "workflow" ? Text("Steps run by") : Text("Works with")) {
          WorksWith(item: entry.item)
        }
      }
      if !entry.runs.isEmpty {
        PublishFact(label: Text("Runs")) {
          ForEach(entry.runs, id: \.self) { line in
            Text(verbatim: line).font(Typography.mono(12.5, relativeTo: .footnote)).lineLimit(2)
          }
        }
      }
      if publish {
        PublishFact(label: Text("Checks")) {
          HStack(spacing: 5) {
            Image(icon: .checkCircle).font(Typography.icon(14)).foregroundStyle(Palette.ok).accessibilityHidden(true)
            Text("\(checks) passed, no keys or tokens")
          }
        }
      }
    }
  }

  /// The checks the card stands for: what it is read from, no secrets, and what it runs.
  private var checks: Int { (entry.manifest == nil ? 0 : 1) + 2 }

  /// The files it uploads: how many, and for a new version the lines changed; View files lists
  /// them with what changed in each.
  private var changes: some View {
    let added = entry.changes?.compactMap(\.added).reduce(0, +) ?? 0
    let removed = entry.changes?.compactMap(\.removed).reduce(0, +) ?? 0
    let changed = entry.changes.map { $0.count } ?? entry.files.count
    return PublishFact(label: entry.changes == nil ? Text("Uploads") : Text("Changes")) {
      HStack(spacing: 6) {
        if entry.changes == nil {
          Text(
            "\(entry.files.count) files, \(ByteCountFormatter.string(fromByteCount: Int64(entry.bytes), countStyle: .file))"
          )
        } else {
          Text("\(changed) files")
          if added > 0 || removed > 0 {
            Text(verbatim: "·").foregroundStyle(.tertiary)
            if added > 0 { Text(verbatim: "+\(added)").foregroundStyle(Palette.ok) }
            if removed > 0 { Text(verbatim: "−\(removed)").foregroundStyle(Palette.dangerStrong) }
          }
        }
        Spacer(minLength: 6)
        Button(filesOpen ? "Hide files" : "View files") {
          withAnimation(.snappy(duration: 0.25)) { filesOpen.toggle() }
        }
        .threadFont(14, .medium, relativeTo: .subheadline)
        .foregroundStyle(Palette.primaryInk)
        .buttonStyle(.plain)
        .fixedSize()
      }
      .monospacedDigit()
      if filesOpen { files.transition(.opacity) }
    }
  }

  private var files: some View {
    VStack(alignment: .leading, spacing: 3) {
      Text("From \(entry.folder)").font(Typography.mono(12.5, relativeTo: .footnote)).foregroundStyle(.tertiary)
        .lineLimit(1).truncationMode(.head)
      if let changes = entry.changes {
        ForEach(changes, id: \.path) { change in
          HStack(spacing: 6) {
            Text(verbatim: change.path).lineLimit(1).truncationMode(.middle)
            if let added = change.added, added > 0 { Text(verbatim: "+\(added)").foregroundStyle(Palette.ok) }
            if let removed = change.removed, removed > 0 {
              Text(verbatim: "−\(removed)").foregroundStyle(Palette.dangerStrong)
            }
            if change.status == "added" { Text("new").foregroundStyle(.tertiary) }
            if change.status == "removed" { Text("removed").foregroundStyle(.tertiary) }
          }
          .font(Typography.mono(12.5, relativeTo: .footnote))
        }
      } else {
        ForEach(entry.files, id: \.path) { file in
          HStack {
            Text(verbatim: file.path).font(Typography.mono(12.5, relativeTo: .footnote)).lineLimit(1)
              .truncationMode(.middle)
            Spacer(minLength: 6)
            Text(verbatim: ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))
              .threadFont(12.5, relativeTo: .caption).foregroundStyle(.tertiary)
          }
        }
      }
    }
    .padding(.top, 2)
  }

  // MARK: Answers

  private static let handlePattern = /^[a-z0-9](?:[a-z0-9-]{0,30}[a-z0-9])?$/

  private func confirm() {
    let name = draft.handle.trimmingCharacters(in: .whitespaces)
    if entry.suggestedPublisher != nil, (try? Self.handlePattern.wholeMatch(in: name)) == nil {
      edit {
        $0.problem = String(
          localized:
            "A publisher name is 1 to 32 lowercase letters, digits and hyphens, starting and ending with a letter or digit."
        )
      }
      return
    }
    answer(
      .confirm, visibility: entry.isNewListing ? visibility : nil, notes: entry.isNewVersion ? draft.notes : nil,
      handle: entry.suggestedPublisher != nil ? name : nil)
  }

  private func answer(
    _ decision: MarketPublishEntry.Decision, visibility: MarketPublishEntry.Visibility? = nil, notes: String? = nil,
    handle: String? = nil
  ) {
    busy = decision.rawValue
    edit { $0.problem = nil }
    Task {
      defer { busy = nil }
      do {
        try await send(decision, visibility, notes, handle)
        drafts.items[entry.id] = nil
      } catch let error as HostRequestError where error.answeredAlready {
        drafts.items[entry.id] = nil
      } catch {
        // A refusal, such as a publisher name the service does not take, keeps the card waiting.
        edit { $0.problem = error.localizedDescription }
      }
    }
  }
}

/// What the user changed on a waiting card, by the request's id, shared by the card in the thread
/// and the dock that sends it.
@MainActor @Observable final class PublishDrafts {
  struct Draft {
    var visibility: MarketPublishEntry.Visibility
    var notes: String
    var handle: String
    var problem: String?
  }

  static let shared = PublishDrafts()
  var items: [String: Draft] = [:]

  func draft(_ entry: MarketPublishEntry) -> Draft {
    items[entry.id]
      ?? Draft(
        visibility: entry.visibility == .onlyMe ? .onlyMe : .everyone, notes: entry.notes ?? "",
        handle: entry.suggestedPublisher ?? "")
  }
}

/// The listing's line (`.pub-item`): its tile, name and kind, and its version, old to new for a
/// new version, on the subtle ground.
private struct PublishListing: View {
  let entry: MarketPublishEntry

  var body: some View {
    HStack(spacing: 11) {
      MarketTile(art: .community(kind: entry.item.kind, slug: entry.item.slug, name: entry.item.name), size: .small)
      HStack(spacing: 6) {
        Text(verbatim: entry.item.name).threadFont(15, .medium, relativeTo: .callout).foregroundStyle(Palette.ink)
          .lineLimit(1)
        MarketKind.of(kind: entry.item.kind).fixedSize()
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if let version = entry.version, entry.action == .publish {
        HStack(spacing: 4) {
          if let previous = entry.previous {
            Text(verbatim: previous)
            Image(icon: .arrowRight).font(Typography.icon(12))
          }
          Text(verbatim: version).fontWeight(.medium).foregroundStyle(Palette.ink)
        }
        .threadFont(13, relativeTo: .footnote)
        .monospacedDigit()
        .foregroundStyle(.tertiary)
        .fixedSize()
      }
    }
    .padding(.horizontal, 11)
    .padding(.vertical, 10)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
  }
}

/// The agents an install works with: a plugin's harness, the agents that do a workflow's steps,
/// else every agent Kettu runs.
private struct WorksWith: View {
  let item: MarketPublishEntry.Item

  var body: some View {
    HStack(spacing: 4) {
      ForEach(marks, id: \.self) { AgentMark($0, size: 13) }
      Text(words).padding(.leading, 2)
    }
  }

  private var marks: [String] {
    if item.kind == "workflow" { return ["claude-code", "codex"] }
    if item.kind == "plugin", let harness = item.harness { return [harness] }
    return ["claude-code", "codex", "opencode", "pi"]
  }

  private var words: String {
    if item.kind == "workflow" { return String(localized: "Claude Code and Codex") }
    if item.kind == "plugin", let harness = item.harness { return harness == "codex" ? "Codex" : "Claude Code" }
    return String(localized: "Every agent")
  }
}

/// A labelled field of the card: its label over what can be changed.
private struct PublishField<Content: View>: View {
  let label: Text
  @ViewBuilder var content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      label.threadFont(12.5, .medium, relativeTo: .caption).foregroundStyle(.secondary)
      content
    }
  }
}

/// A fact of the card (`.ptab2` row): its label in an 82-point column, what it says beside it.
private struct PublishFact<Content: View>: View {
  let label: Text
  @ViewBuilder var content: Content

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      label.foregroundStyle(.secondary).frame(width: 82, alignment: .leading)
      VStack(alignment: .leading, spacing: 3) { content }
        .foregroundStyle(Palette.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .threadFont(14, relativeTo: .subheadline)
    .padding(.vertical, 7)
    .padding(.horizontal, 1)
  }
}

/// The card's facts, a hairline between each two.
private struct PublishFacts<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Group(subviews: content) { rows in
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
          row.overlay(alignment: .top) {
            if index > 0 { Rectangle().fill(Palette.line).frame(height: 0.5) }
          }
        }
      }
    }
  }
}

extension View {
  /// A field's box on the card: white with a hairline, red when its value can't go.
  fileprivate func publishBox(invalid: Bool = false) -> some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    return threadFont(14.5, relativeTo: .subheadline)
      .foregroundStyle(Palette.ink)
      .padding(.horizontal, 11)
      .padding(.vertical, 9)
      .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
      .background(Palette.card, in: shape)
      .overlay(
        shape.strokeBorder(invalid ? Palette.dangerStrong.opacity(0.7) : Palette.line, lineWidth: invalid ? 1 : 0.5))
  }
}

extension MarketPublishEntry.Visibility {
  var title: String {
    switch self {
    case .everyone: String(localized: "Public")
    case .onlyMe: String(localized: "Only me")
    case .unlisted: String(localized: "Unlisted")
    }
  }

  var symbol: ImageResource {
    switch self {
    case .everyone: .globe
    case .onlyMe: .lock
    case .unlisted: .eyeOff
    }
  }
}

extension MarketPublishEntry.Adds {
  /// What the group adds, as the desktop's card names it.
  func title(workflow: Bool) -> String {
    switch (workflow, label) {
    case (true, "steps"): String(localized: "Steps")
    case (true, "waits"): String(localized: "Waits for you at")
    case (true, "servers"): String(localized: "Names MCP servers")
    case (true, "skills"): String(localized: "Names Skills")
    case (false, "skills"): String(localized: "Skill")
    case (false, "commands"): String(localized: "Commands")
    case (false, "agents"): String(localized: "Agents")
    case (false, "hooks"): String(localized: "Hooks")
    case (false, "servers"): String(localized: "MCP server")
    case (false, "tools"): String(localized: "Tools")
    case (false, "mentions"): String(localized: "Mentions")
    case (false, "links"): String(localized: "Links")
    case (false, "panels"): String(localized: "Panels")
    case (false, "roles"): String(localized: "Roles")
    case (false, "channels"): String(localized: "Channels")
    default: label
    }
  }
}

/// A Marketplace card once answered: on its way, done, refused with its problems, or kept as a
/// draft.
struct PublishLine: View {
  let entry: MarketPublishEntry
  let model: SessionModel
  @Environment(\.openInPlace) private var openInPlace
  @State private var open = false

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      AnsweredRequestLine(mark: mark, answer: title, subject: subject, device: model.otherDevice(entry.device)) {
        if case .failed(_, let problems) = entry.outcome, !problems.isEmpty {
          Button {
            openInPlace { open.toggle() }
          } label: {
            HStack(spacing: 4) {
              Text(open ? "Hide problems" : "Show ^[\(problems.count) problem](inflect: true)")
              Image(icon: .chevronDown).font(Typography.icon(13))
                .rotationEffect(.degrees(open ? 180 : 0))
            }
            .threadFont(13, .medium, relativeTo: .footnote)
            .foregroundStyle(.secondary)
          }
          .buttonStyle(.plain)
          .fixedSize()
        }
      }
      if let heldNote {
        Text(verbatim: heldNote).threadFont(13.5, relativeTo: .footnote).foregroundStyle(.secondary)
          .padding(.leading, Typography.iconSpace(16) + 7)
      }
      if case .failed(let message, let problems) = entry.outcome {
        VStack(alignment: .leading, spacing: 8) {
          if !message.isEmpty {
            Text(verbatim: message).threadFont(13.5, relativeTo: .footnote).foregroundStyle(.secondary)
          }
          if open {
            ForEach(Array(problems.enumerated()), id: \.offset) { _, problem in
              VStack(alignment: .leading, spacing: 2) {
                if let path = problem.path {
                  Text(verbatim: path).font(Typography.mono(12.5, relativeTo: .footnote)).foregroundStyle(Palette.ink2)
                }
                Text(verbatim: problem.message).threadFont(14, relativeTo: .subheadline).foregroundStyle(Palette.ink)
              }
            }
          }
        }
        .textSelection(.enabled)
        .padding(.leading, 46)
      }
    }
  }

  private var name: String { entry.item.name }

  /// A held version's facts wrap under its line, since the line's end has no room for both.
  private var heldNote: String? {
    guard case .held = entry.outcome else { return nil }
    return [
      String(localized: "Not listed until it's been reviewed"),
      entry.previous.map { String(localized: "\($0) stays listed") },
    ]
    .compactMap(\.self).joined(separator: " · ")
  }

  private var mark: AnsweredMark {
    switch entry.outcome {
    case .publishing, .unlisting, .deleting: .busy
    case .published, .unlisted, .deleted: .ok
    case .failed: .no
    case .held, .later: .quiet(.clock)
    default: .quiet(.xCircle)
    }
  }

  private var title: String {
    switch entry.outcome {
    case .publishing: String(localized: "Publishing \(name)…")
    case .unlisting: String(localized: "Unlisting \(name)…")
    case .deleting: String(localized: "Deleting \(name)…")
    case .published(_, let version): String(localized: "Published \(name) \(version)")
    case .held(_, let version): String(localized: "\(name) \(version) is waiting for review")
    case .unlisted: String(localized: "Unlisted \(name)")
    case .deleted: String(localized: "Deleted \(name)")
    case .failed:
      switch entry.action {
      case .unlist: String(localized: "Couldn't unlist \(name)")
      case .delete: String(localized: "Couldn’t delete \(name)")
      case .publish, .other: String(localized: "Couldn't publish \(name)")
      }
    case .later:
      switch entry.action {
      case .delete: String(localized: "Not deleted")
      case .unlist: String(localized: "Not unlisted")
      case .publish, .other: String(localized: "Not published")
      }
    case .expired: String(localized: "No answer in time")
    case .ended: String(localized: "The turn ended first")
    case .interrupted: String(localized: "Tutti stopped before the Marketplace answered")
    case .other(let kind): kind.isEmpty ? String(localized: "Done") : kind
    case nil: ""
    }
  }

  private var subject: String? {
    switch entry.outcome {
    case .published(let handle, _): "@\(handle)/\(entry.item.slug) · \(entry.visibility.title)"
    case .later, .expired, .ended:
      entry.action == .publish ? String(localized: "Kept as a draft") : nil
    default: nil
    }
  }
}
