import KettuKit
import SwiftUI

/// The document a round of a task handed in, read and reviewed over the task's page: the words
/// commented on marked with their comment's number and its card under them, the version compared
/// with the one before, and while it waits for the person's review, Send back and Approve on a
/// glass bar with the comments that go back and an optional note. A handed-in page that is not a
/// document opens in the artifact viewer, with the same bar.
struct TaskDocumentScreen: View {
  @State private var model: TaskPageModel
  @State private var artifact: ArtifactViewerModel?
  @State private var loaded: Loaded?
  @State private var failure: String?
  @State private var showingComments = false
  @State private var comparing = false
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  let roundId: String

  init(host: HostModel, taskId: String, roundId: String) {
    _model = State(initialValue: TaskPageModel(host: host, taskId: taskId))
    self.roundId = roundId
  }

  /// The version's Markdown, nil for a page that is not a document.
  struct Loaded: Equatable {
    let version: Int
    let markdown: String?
  }

  private var round: RoundView? { model.view?.rounds.first { $0.id == roundId } }

  private var reviewing: Bool {
    model.view?.needs.contains { if case .review(_, let id) = $0 { id == roundId } else { false } } == true
  }

  /// The open threads, numbered in the order the comments sheet numbers them.
  private var threads: [CommentThread] { (artifact?.threads ?? []).filter { !$0.isResolved } }

  var body: some View {
    Group {
      if let view = model.view, let round, let document = round.document {
        page(view, round, document)
      } else if model.removed {
        ContentUnavailableView("This task is gone", image: .flowchart)
      } else if let failure = model.failure ?? failure {
        ContentUnavailableView(
          "Couldn't open this document", image: .alert, description: Text(failure))
      } else if model.view != nil {
        ContentUnavailableView("No document", image: .doc)
      } else {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .toolbarVisibility(.hidden, for: .tabBar)
    .task { await model.start() }
    .task(id: round?.document) {
      guard let document = round?.document else { return }
      let viewer = ArtifactViewerModel(host: model.host, id: document.artifactId)
      artifact = viewer
      async let reading: Void = read(document, viewer.handler)
      async let following: Void = viewer.start()
      _ = await (reading, following)
    }
    .onDisappear { artifact?.stop() }
    .alert(
      "Something went wrong",
      isPresented: Binding(get: { model.actionError != nil }, set: { _ in model.actionError = nil })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(model.actionError ?? "")
    }
  }

  private func read(_ document: HandedDocument, _ files: ArtifactSchemeHandler) async {
    do {
      loaded = Loaded(version: document.version, markdown: try await TaskDocumentText.markdown(files, document.version))
      failure = nil
    } catch {
      failure = error.localizedDescription
    }
  }

  @ViewBuilder
  private func page(_ view: TaskView, _ round: RoundView, _ document: HandedDocument) -> some View {
    let step = TaskWords.step(view, round.stepId)
    let subtitle =
      reviewing
      ? String(localized: "Version \(document.version) · waiting for your review")
      : String(localized: "Version \(document.version)")
    Group {
      if let loaded, loaded.version == document.version, let files = artifact?.handler {
        if let markdown = loaded.markdown {
          TaskDocumentBody(
            markdown: markdown, title: document.title,
            byline: [
              view.title, String(localized: "Version \(document.version)"),
              round.by.map {
                model.host.agentName($0.agentId)
              },
            ].compactMap(\.self).joined(separator: " · "),
            threads: threads, version: document.version, files: files, host: model.host
          )
          .kettuNavigationTitle(Text(verbatim: step), subtitle: subtitle)
          .navigationBarTitleDisplayMode(.inline)
          .toolbar {
            if document.version > 1 {
              ToolbarItem(placement: .topBarTrailing) {
                Button {
                  comparing = true
                } label: {
                  Image(icon: .history)
                }
                .accessibilityLabel(Text("Compare with version \(document.version - 1)"))
              }
            }
            ToolbarItem(placement: .topBarTrailing) {
              Button {
                showingComments = true
              } label: {
                Image(icon: .message)
              }
              .accessibilityLabel(Text("Comments"))
              .badge(threads.count)
              .disabled(artifact?.threads == nil)
            }
          }
        } else {
          ArtifactViewer(host: model.host, id: document.artifactId)
        }
      } else {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if reviewing {
        TaskReviewBar(view: view, round: round, model: model, comments: threads.count) { dismiss() }
      }
    }
    .sheet(isPresented: $showingComments) {
      if let artifact {
        TaskCommentsSheet(
          model: artifact,
          page: nil,
          path: ArtifactTypeName.document.entry,
          hideSendFooter: reviewing
        ) { ref in
          showingComments = false
          app.open(.session(ref))
        }
      }
    }
    .sheet(isPresented: $comparing) {
      if let files = artifact?.handler { TaskDocumentCompare(files: files, document: document) }
    }
  }
}

enum TaskDocumentText {
  /// A document's Markdown at a version; nil when the version is a page and not a document.
  static func markdown(_ files: ArtifactSchemeHandler, _ version: Int) async throws -> String? {
    let content = try await files.content(version)
    guard content.type?.name == ArtifactTypeName.document.rawValue else { return nil }
    return String(decoding: try await files.file(version, path: ArtifactTypeName.document.entry), as: UTF8.self)
  }
}

/// The document as the review reads it: its title and byline, then its blocks, each commented
/// passage marked in blue with its comment's number, and the comment's card under its block;
/// comments on what the text no longer has close the page.
private struct TaskDocumentBody: View {
  let markdown: String
  let title: String
  let byline: String
  let threads: [CommentThread]
  let version: Int
  let files: ArtifactSchemeHandler
  let host: HostModel
  @State private var blocks: [DocumentBlock] = []
  private let font = Typography.scaled(14.5, relativeTo: .callout)

  private enum Piece: Identifiable {
    case text(id: String, [MarkdownBlock])
    case image(id: String, path: String, alt: String)
    case comments(id: String, [(Int, CommentThread)])

    var id: String {
      switch self {
      case .text(let id, _), .image(let id, _, _), .comments(let id, _): id
      }
    }
  }

  var body: some View {
    let (heading, rest) = DocumentBlock.title(blocks)
    let (pieces, unplaced) = Self.pieces(rest, threads: threads)
    let paper = RoundedRectangle(cornerRadius: 14, style: .continuous)
    ScrollView {
      VStack(alignment: .leading, spacing: 10) {
        VStack(alignment: .leading, spacing: 2) {
          Text(heading ?? title)
            .font(.system(size: 20, weight: .bold))
            .tracking(-0.4)
            .foregroundStyle(Palette.threadInk)
            .accessibilityAddTraits(.isHeader)
          Text(verbatim: byline)
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.threadMuted)
        }
        .padding(.bottom, 4)
        ForEach(pieces) { piece in
          switch piece {
          case .text(_, let blocks):
            MarkdownText(markdown: "", font: font, blocks: blocks)
          case .image(_, let path, let alt):
            ArtifactImage(path: path, alt: alt, version: version, files: files)
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(.vertical, 4)
          case .comments(_, let threads):
            VStack(spacing: 8) {
              ForEach(threads, id: \.1.id) { number, thread in
                TaskCommentCard(number: number, thread: thread, host: host)
              }
            }
            .padding(.vertical, 2)
          }
        }
        if !unplaced.isEmpty {
          Text("Other comments")
            .font(.system(size: 20, weight: .semibold))
            .padding(.top, 16)
          ForEach(unplaced, id: \.1.id) { number, thread in
            TaskCommentCard(number: number, thread: thread, host: host)
          }
        }
      }
      .padding(16)
      .frame(maxWidth: 672, alignment: .leading)
      .background(Palette.planPaper, in: paper)
      .overlay(paper.strokeBorder(Palette.line, lineWidth: 0.5))
      .padding(.horizontal, 16)
      .padding(.top, 2)
      .padding(.bottom, 24)
      .frame(maxWidth: .infinity)
      .textSelection(.enabled)
    }
    .task(id: markdown) {
      let text = markdown
      blocks = await Task.detached(priority: .userInitiated) { DocumentBlock.parse(text) }.value
    }
  }

  /// The blocks with each thread's passage marked, cut after a commented block for its cards.
  private static func pieces(_ blocks: [DocumentBlock], threads: [CommentThread]) -> (
    [Piece], [(Int, CommentThread)]
  ) {
    var left = Array(threads.enumerated().map { ($0.offset + 1, $0.element) })
    var pieces: [Piece] = []
    for block in blocks {
      switch block.kind {
      case .image(let path, let alt):
        pieces.append(.image(id: "i\(block.id)", path: path, alt: alt))
      case .text(let run):
        var current: [MarkdownBlock] = []
        for item in run {
          var marked = item
          var here: [(Int, CommentThread)] = []
          left.removeAll { number, thread in
            guard let range = Self.passage(thread.anchor, in: marked.text) else { return false }
            Self.mark(&marked.text, range, number: number)
            here.append((number, thread))
            return true
          }
          current.append(marked)
          if !here.isEmpty {
            pieces.append(.text(id: "t\(block.id)-\(item.id)", current))
            pieces.append(.comments(id: "c\(block.id)-\(item.id)", here))
            current = []
          }
        }
        if !current.isEmpty { pieces.append(.text(id: "t\(block.id)-end", current)) }
      }
    }
    return (pieces, left)
  }

  /// Where a comment's anchor text starts in a block: the start of the element's text it was left
  /// on, as the page reported it.
  private static func passage(_ anchor: CommentAnchor, in text: AttributedString) -> Range<AttributedString.Index>? {
    guard !anchor.missing else { return nil }
    let words = anchor.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    guard words.count >= 3 else { return nil }
    for length in [words.count, 80, 24] where length <= words.count {
      if let range = text.range(of: String(words.prefix(length))) { return range }
    }
    return nil
  }

  private static func mark(_ text: inout AttributedString, _ range: Range<AttributedString.Index>, number: Int) {
    text[range].backgroundColor = Palette.primaryBg
    text[range].underlineStyle = Text.LineStyle(pattern: .solid, color: Palette.control)
    var badge = AttributedString("\u{2009}\(number)\u{2009}")
    badge.font = .system(size: 11, weight: .semibold)
    badge.foregroundColor = Palette.onFill
    badge.backgroundColor = Palette.control
    var gap = AttributedString(" ")
    gap.append(badge)
    text.insert(gap, at: range.upperBound)
  }
}

/// A comment thread under the passage it was left on: who wrote each comment, when, and what.
private struct TaskCommentCard: View {
  let number: Int
  let thread: CommentThread
  let host: HostModel
  @Environment(AppModel.self) private var app

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    VStack(alignment: .leading, spacing: 8) {
      ForEach(Array(thread.comments.enumerated()), id: \.offset) { _, comment in
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 7) {
            author(comment)
            Text(Date(timeIntervalSince1970: comment.createdAt / 1000), format: .relative(presentation: .named))
              .foregroundStyle(Palette.threadMuted)
          }
          .font(Typography.scaled(13, relativeTo: .footnote))
          Text(comment.body)
            .font(Typography.scaled(14.5, relativeTo: .callout))
            .lineSpacing(2)
            .foregroundStyle(Palette.prose)
        }
      }
    }
    .padding(.horizontal, 12)
    .padding(.top, 10)
    .padding(.bottom, 11)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Palette.card, in: shape)
    .overlay(shape.strokeBorder(Palette.control.opacity(0.3), lineWidth: 1))
    .shadow(color: .black.opacity(0.06), radius: 6, y: 4)
    .accessibilityElement(children: .combine)
    .accessibilityLabel(Text("Comment \(number)"))
  }

  @ViewBuilder private func author(_ comment: ArtifactComment) -> some View {
    if comment.byAgent {
      let agentId = comment.author.session.flatMap { host.summaries[$0]?.agentId }
      if let agentId { AgentMark(agentId, size: 20) }
      Text(host.agentName(agentId)).fontWeight(.medium).foregroundStyle(Palette.threadInk)
    } else {
      let profile = app.account.account?.profile
      AccountAvatar(name: profile?.displayName, url: profile?.avatarURL, size: 24)
      Text("You").fontWeight(.medium).foregroundStyle(Palette.threadInk)
    }
  }
}

/// Send back and Approve on a glass bar over the document, with what goes back with a send back
/// and an optional note above it.
private struct TaskReviewBar: View {
  let view: TaskView
  let round: RoundView
  let model: TaskPageModel
  let comments: Int
  let done: () -> Void
  @State private var note = ""
  @State private var noting = false
  @FocusState private var focused: Bool

  private var agent: String { round.by.map { model.host.agentName($0.agentId) } ?? String(localized: "the agent") }

  var body: some View {
    let outer = RoundedRectangle(cornerRadius: 28, style: .continuous)
    VStack(spacing: 10) {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 8) {
          goesBack
          addNote
        }
        VStack(spacing: 4) {
          goesBack
          addNote
        }
      }
      .font(Typography.scaled(12.5, relativeTo: .caption))
      .foregroundStyle(Palette.ink3)
      .padding(.horizontal, 16)
      VStack(spacing: 8) {
        if noting {
          TaskNoteField(placeholder: String(localized: "A note for \(agent) (optional)"), text: $note)
            .focused($focused)
        }
        HStack(spacing: 8) {
          Button {
            Task { if await model.review(round.id, approve: false, note: note.noteValue) { done() } }
          } label: {
            Label {
              Text("Send back")
            } icon: {
              Image(icon: .reply)
            }
          }
          .buttonStyle(KettuButtonStyle(kind: .secondary, size: .large))
          .fixedSize()
          Button {
            Task { if await model.review(round.id, approve: true, note: note.noteValue) { done() } }
          } label: {
            Label {
              if let next = TaskWords.nextAfter(view, round) {
                Text("Approve, go to \(next)")
              } else {
                Text("Approve")
              }
            } icon: {
              Image(icon: .check)
            }
          }
          .buttonStyle(KettuButtonStyle(kind: .primary, size: .large, fill: true))
        }
        .disabled(model.busy)
      }
      .padding(8)
      .kettuGlass(in: outer, fallback: .tray)
      .padding(.horizontal, 16)
    }
    .padding(.top, 14)
    .padding(.bottom, 2)
    .background {
      LinearGradient(
        stops: [.init(color: Palette.app.opacity(0), location: 0), .init(color: Palette.app, location: 0.26)],
        startPoint: .top, endPoint: .bottom
      )
      .padding(.top, -48)
      .ignoresSafeArea(edges: .bottom)
      .allowsHitTesting(false)
    }
  }

  @ViewBuilder private var goesBack: some View {
    if comments > 0 {
      HStack(spacing: 6) {
        Image(icon: .message).font(Typography.icon(14))
        Text(
          comments == 1
            ? String(localized: "Your comment goes back to \(agent) with a send back")
            : String(localized: "\(comments) comments go back to \(agent) with a send back")
        )
        .lineLimit(1)
        .minimumScaleFactor(0.88)
      }
    }
  }

  @ViewBuilder private var addNote: some View {
    if !noting {
      Button("Add a note") {
        noting = true
        focused = true
      }
      .fontWeight(.medium)
      .foregroundStyle(Palette.control)
      .fixedSize()
    }
  }
}

/// The handed-in version against the one before, line by line.
private struct TaskDocumentCompare: View {
  let files: ArtifactSchemeHandler
  let document: HandedDocument
  @State private var diff: LineDiff?
  @State private var failure: String?

  var body: some View {
    NavigationStack {
      Group {
        if let diff {
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
              ForEach(Array(diff.hunks.enumerated()), id: \.offset) { index, hunk in
                if index > 0 {
                  Text(verbatim: "\u{22EF}").foregroundStyle(Palette.ink3).padding(.horizontal, 16).padding(
                    .vertical, 4)
                }
                ForEach(hunk.range, id: \.self) { line in row(diff.lines[line]) }
              }
              if diff.hunks.isEmpty {
                Text("The two versions read the same.").foregroundStyle(.secondary).padding(16)
              }
            }
            .padding(.vertical, 8)
          }
        } else if let failure {
          ContentUnavailableView(
            "Couldn't compare the versions", image: .alert, description: Text(failure))
        } else {
          ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }
      .navigationTitle(Text("Version \(document.version) against \(document.version - 1)"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) { SheetCloseButton() }
      }
    }
    .task {
      do {
        async let old = TaskDocumentText.markdown(files, document.version - 1)
        async let new = TaskDocumentText.markdown(files, document.version)
        let (before, after) = try await (old, new)
        diff = await Task.detached(priority: .userInitiated) {
          LineDiff(old: before ?? "", new: after ?? "", context: 2)
        }.value
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  private func row(_ line: DiffLine) -> some View {
    Text(verbatim: line.text.isEmpty ? " " : line.text)
      .font(.system(size: 14.5))
      .foregroundStyle(line.kind == .removed ? Palette.ink2 : Palette.ink)
      .strikethrough(line.kind == .removed, color: Palette.ink3)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.leading, 16)
      .padding(.trailing, 12)
      .padding(.vertical, 3)
      .background {
        switch line.kind {
        case .added: Palette.diffAdd.overlay(alignment: .leading) { Palette.ghOpen.frame(width: 3) }
        case .removed: Palette.diffDel.overlay(alignment: .leading) { Palette.ghClosed.frame(width: 3) }
        case .context: Color.clear
        }
      }
      .accessibilityLabel(
        line.kind == .added
          ? Text("Added: \(line.text)") : line.kind == .removed ? Text("Removed: \(line.text)") : Text(line.text))
  }
}

/// Comments sheet for task documents (`g7-flow`): hides the `"Send to"` footer while the document is
/// actively under review (since comments automatically go back on Send back), and fixes singular
/// `"Send 1 open comment to"` copy when sending outside review.
private struct TaskCommentsSheet: View {
  let model: ArtifactViewerModel
  let page: CommentAnchor.Page?
  var path = ArtifactPaths.entry
  let hideSendFooter: Bool
  let openSession: (SessionRef) -> Void

  @State private var draft = ""
  @State private var replyDraft = ""
  @State private var replyingTo: String?
  @State private var showResolved = false
  @State private var target: String?
  @State private var sending = false
  @State private var detent: PresentationDetent = .height(520)
  @FocusState private var field: Field?

  private enum Field: Hashable { case reply, new }

  private var host: HostModel { model.host }
  private var threads: [CommentThread] { model.threads ?? [] }
  private var open: [CommentThread] { threads.filter { !$0.isResolved } }
  private var resolved: [CommentThread] { threads.filter(\.isResolved) }
  private var pending: [CommentThread] { open.filter(\.isPending) }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          if model.threads == nil {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 30)
          } else if threads.isEmpty {
            Text(
              hideSendFooter
                ? "No comments yet. Comments you leave here go back automatically if you send this step back."
                : "No comments yet. Leave one on the page, and send it to an agent when you are ready."
            )
            .font(Typography.scaled(15, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
          }
          ForEach(Array(open.enumerated()), id: \.element.id) { index, thread in
            row(thread, number: index + 1, first: index == 0)
          }
          if showResolved {
            ForEach(Array(resolved.enumerated()), id: \.element.id) { index, thread in
              row(thread, number: open.count + index + 1, first: open.isEmpty && index == 0)
            }
          }
          newComment
        }
        .padding(.bottom, 10)
      }
      .scrollDismissesKeyboard(.interactively)
      if !hideSendFooter, !pending.isEmpty, let session = targetSession {
        footer(session)
      }
    }
    .presentationDetents([.height(520), .large], selection: $detent)
    .presentationBackgroundInteraction(.enabled(upThrough: .height(520)))
    .onChange(of: field) { _, active in
      if active != nil { detent = .large }
    }
    .kettuSheet()
  }

  private var header: some View {
    HStack(spacing: 10) {
      VStack(alignment: .leading, spacing: 1) {
        Text("Comments").font(Typography.navTitle).foregroundStyle(Palette.ink)
        if model.threads != nil, !threads.isEmpty {
          HStack(spacing: 0) {
            Text("\(open.count) open")
            if !resolved.isEmpty {
              Text(verbatim: " · ")
              Button {
                withAnimation(.snappy(duration: 0.25)) { showResolved.toggle() }
              } label: {
                showResolved ? Text("Hide resolved") : Text("Show \(resolved.count) resolved")
              }
              .buttonStyle(.plain)
              .fontWeight(.medium)
              .foregroundStyle(Palette.primaryInk)
            }
          }
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
        }
      }
      Spacer(minLength: 0)
      SheetCloseButton()
    }
    .padding(.leading, 20)
    .padding(.trailing, 16)
    .padding(.top, 16)
    .padding(.bottom, 10)
    .frame(minHeight: 52)
  }

  private func row(_ thread: CommentThread, number: Int, first: Bool) -> some View {
    HStack(alignment: .top, spacing: 10) {
      CommentPin(number: number, resolved: thread.isResolved, plain: true).padding(.top, 1)
      VStack(alignment: .leading, spacing: 0) {
        if let place = place(thread) {
          Text(place).font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3).lineLimit(1)
            .padding(.bottom, 2)
        }
        if let opening = thread.comments.first { comment(opening, reply: false) }
        ForEach(Array(thread.comments.dropFirst().enumerated()), id: \.offset) { _, reply in
          comment(reply, reply: true)
            .padding(.leading, 10)
            .overlay(alignment: .leading) { Rectangle().fill(Palette.line).frame(width: 2) }
            .padding(.top, 8)
        }
        if thread.sentAt != nil, !thread.isResolved {
          Text("Sent to the agent").font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3)
            .padding(.top, 6)
        }
        HStack(spacing: 8) {
          if !thread.isResolved {
            Button {
              replyDraft = ""
              replyingTo = replyingTo == thread.id ? nil : thread.id
              if replyingTo != nil { field = .reply }
            } label: {
              Label {
                Text("Reply")
              } icon: {
                Image(icon: .reply)
              }
            }
          }
          Button {
            resolve(thread, !thread.isResolved)
          } label: {
            if thread.isResolved {
              Label {
                Text("Reopen")
              } icon: {
                Image(icon: .undo)
              }
            } else {
              Label {
                Text("Mark resolved")
              } icon: {
                Image(icon: .check)
              }
            }
          }
        }
        .buttonStyle(.quiet(.small))
        .padding(.top, 8)
        if replyingTo == thread.id {
          input(text: $replyDraft, prompt: Text("Reply…"), focus: .reply) { reply(to: thread) }
            .padding(.top, 8)
        }
      }
      Spacer(minLength: 0)
    }
    .opacity(thread.isResolved ? 0.6 : 1)
    .padding(.leading, 18)
    .padding(.trailing, 20)
    .padding(.top, 8)
    .padding(.bottom, 9)
    .overlay(alignment: .top) {
      if !first { Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 50) }
    }
  }

  private func place(_ thread: CommentThread) -> String? {
    let anchor = thread.anchor
    guard anchor.missing || anchor.path != path || anchor.page != nil else { return nil }
    let page = anchor.page.map { $0.name ?? String(localized: "Page \($0.number)") }
    let element = anchor.tag.map { tag in
      anchor.text.isEmpty ? tag : "\(tag) \u{201C}\(Comments.snippet(anchor.text))\u{201D}"
    }
    switch (page, element) {
    case (let page?, let element?): return "\(page) › \(element)"
    default: return element ?? page
    }
  }

  private func comment(_ comment: ArtifactComment, reply: Bool) -> some View {
    let agentId = comment.author.session.flatMap { host.summaries[$0]?.agentId }
    return VStack(alignment: .leading, spacing: 1) {
      HStack(spacing: 5) {
        if let agentId { AgentMark(agentId, size: 14) }
        Group {
          if comment.byAgent { Text(host.agentName(agentId)) } else { Text("You") }
        }
        .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
        .foregroundStyle(reply ? Palette.ink2 : Palette.ink)
        Text(verbatim: ArtifactTime.card(comment.createdAt))
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .monospacedDigit()
      }
      Text(comment.body)
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .lineSpacing(2)
        .foregroundStyle(reply ? Palette.ink2 : Palette.ink)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }
    .accessibilityElement(children: .combine)
  }

  private func input(text: Binding<String>, prompt: Text, focus: Field, send: @escaping () -> Void) -> some View {
    HStack(alignment: .bottom, spacing: 6) {
      TextField("Comment", text: text, prompt: prompt.foregroundStyle(Palette.faint), axis: .vertical)
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink)
        .lineLimit(1...4)
        .focused($field, equals: focus)
        .padding(.vertical, 9)
      let ready = !text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      Button(action: send) {
        Image(icon: .arrowUp)
          .font(Typography.icon(15, .semibold))
          .foregroundStyle(ready ? Palette.primaryInk : Palette.faint)
          .frame(width: 30, height: 30)
          .background(ready ? Palette.primaryBg : .clear, in: Circle())
      }
      .buttonStyle(.plain)
      .disabled(!ready)
      .padding(.bottom, 4)
      .accessibilityLabel(focus == .reply ? Text("Reply") : Text("Comment"))
    }
    .padding(.leading, 12)
    .padding(.trailing, 4)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
  }

  private var newComment: some View {
    input(text: $draft, prompt: Text("Add a comment on this page…"), focus: .new, send: post)
      .padding(.horizontal, 16)
      .padding(.top, 10)
  }

  private func resolve(_ thread: CommentThread, _ resolved: Bool) {
    if resolved, replyingTo == thread.id { replyingTo = nil }
    Task {
      await model.comments { _ = try await host.client.resolve(model.id, threadId: thread.id, resolved: resolved) }
    }
  }

  private func footer(_ session: SessionSummary) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(
        pending.count == 1
          ? String(localized: "Send 1 open comment to")
          : String(localized: "Send \(pending.count) open comments to")
      )
      .font(Typography.scaled(13, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .padding(.horizontal, 4)
      .padding(.bottom, 7)
      HStack(spacing: 8) {
        Menu {
          Picker("Session", selection: Binding(get: { session.id }, set: { target = $0 })) {
            ForEach(targets) { candidate in
              Text(candidate.title ?? String(localized: "New session")).tag(candidate.id)
            }
          }
        } label: {
          HStack(spacing: 8) {
            AgentMark(session.agentId, size: 16)
            Text(session.title ?? String(localized: "New session"))
              .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            Spacer(minLength: 0)
            Image(icon: .upDown).font(Typography.icon(14)).foregroundStyle(Palette.faint)
          }
          .padding(.leading, 12)
          .padding(.trailing, 10)
          .frame(height: 44)
          .raised(.control, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Session"))
        .accessibilityValue(Text(session.title ?? String(localized: "New session")))
        Button(action: send) {
          HStack(spacing: 6) {
            Image(icon: .send).font(Typography.icon(16))
            Text("Send")
          }
          .font(Typography.button)
          .foregroundStyle(Palette.primaryInk)
          .padding(.horizontal, 18)
          .frame(height: 44)
          .background(Palette.primaryBg, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(sending || !host.state.isConnected)
        .opacity(sending || !host.state.isConnected ? 0.45 : 1)
        .accessibilityLabel(Text("Send \(pending.count) to \(host.agentName(session.agentId))"))
      }
    }
    .padding(.horizontal, 16)
    .padding(.top, 11)
    .padding(.bottom, 8)
    .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
  }

  private var targets: [SessionSummary] {
    guard let artifact = model.summary else { return [] }
    return Comments.sendTargets(
      Array(host.summaries.values), project: artifact.project,
      editing: model.sessions?.filter(\.editing).map(\.sessionId) ?? [], author: artifact.sessionId)
  }

  private var targetSession: SessionSummary? {
    target.flatMap { host.summaries[$0] } ?? targets.first
  }

  private func post() {
    let body = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !body.isEmpty, let version = model.head else { return }
    draft = ""
    Task {
      await model.comments {
        _ = try await host.client.comment(model.id, anchor: .page(version: version, page: page, path: path), body: body)
      }
    }
  }

  private func reply(to thread: CommentThread) {
    let body = replyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !body.isEmpty else { return }
    replyDraft = ""
    replyingTo = nil
    Task { await model.comments { _ = try await host.client.reply(model.id, threadId: thread.id, body: body) } }
  }

  private func send() {
    guard let session = targetSession, let artifact = model.summary else { return }
    let threads = pending
    let text = Comments.prompt(
      artifactId: artifact.id, title: artifact.title, version: model.head ?? artifact.version, threads: threads)
    sending = true
    Task {
      defer { sending = false }
      await model.comments {
        _ = try await host.client.queue(session.id, content: [.text(text)])
        try await host.client.markSent(artifact.id, threadIds: threads.map(\.id), sessionId: session.id)
      }
      UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
  }
}
