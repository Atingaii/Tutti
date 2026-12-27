import KettuKit
import SwiftUI

// MARK: Versions

/// The version history, newest first, at half height, so the version tapped shows on the page above
/// at once; the older one shown can be restored, which writes it again as the newest.
struct VersionsSheet: View {
  let model: ArtifactViewerModel

  private var host: HostModel { model.host }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      DrawerBar(title: Text("Version history"))
      if let note { DrawerNote(note) }
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(model.versions) { version in
            Button {
              Task { await model.pick(version.version) }
              UISelectionFeedbackGenerator().selectionChanged()
            } label: {
              row(version)
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.bottom, 10)
      }
      footer
    }
    .drawerHeight(.half(526, tall: 900), fill: Palette.card)
  }

  private var note: Text? {
    guard !model.versions.isEmpty else { return nil }
    if let earlier = model.earlier, let head = model.head {
      return Text("Showing v\(earlier) of \(head) · newest first")
    }
    return Text("\(model.versions.count) versions · newest first")
  }

  /// Restore under an older version shown, with what it writes; else how to show one.
  @ViewBuilder private var footer: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let earlier = model.earlier, let head = model.head, !model.inTrash {
        Text("Restoring writes v\(earlier) again as version \(head + 1). The history is never rewritten.")
          .modifier(SheetNote())
        Button {
          Task { await model.restoreShown() }
        } label: {
          Label {
            Text("Restore this version")
          } icon: {
            Image(icon: .undo).font(Typography.icon(18))
          }
        }
        .buttonStyle(.primary(.large, fill: true))
      } else if model.versions.count > 1 {
        Text("Tap a version to show it on the page above.").modifier(SheetNote())
      }
    }
    .padding(.horizontal, 16)
    .padding(.top, 10)
    .padding(.bottom, 8)
  }

  /// A version (`.ver`): its number on a ringed disc, what changed with Latest on the newest,
  /// who wrote it, and when, with a check on the one shown.
  private func row(_ version: VersionSummary) -> some View {
    let on = model.shown?.version == version.version
    return HStack(alignment: .top, spacing: 12) {
      Text(verbatim: "v\(version.version)")
        .font(Typography.scaled(12, .medium, relativeTo: .caption))
        .monospacedDigit()
        .foregroundStyle(Palette.ink2)
        .minimumScaleFactor(0.7)
        .lineLimit(1)
        .frame(width: 30, height: 30)
        .raised(.card, in: Circle())
        .padding(.top, 1)
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 8) {
          Group {
            if let note = version.note, !note.isEmpty {
              Text(note)
            } else {
              Text("Version \(version.version)")
            }
          }
          .font(Typography.scaled(15.5, .medium, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
          .minimumScaleFactor(0.9)
          if version.version == model.head { KindTag("Latest") }
        }
        author(version)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      HStack(spacing: 6) {
        Text(verbatim: Self.sentenceCase(ArtifactTime.card(version.createdAt)))
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .monospacedDigit()
          .fixedSize()
        if on { Image(icon: .check).font(Typography.icon(18)).foregroundStyle(Palette.control) }
      }
      .padding(.top, 2)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .background(on ? Palette.hover : .clear, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .padding(.horizontal, 8)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  /// A time standing alone, as "Yesterday" rather than the card line's "yesterday".
  private static func sentenceCase(_ text: String) -> String {
    text.prefix(1).localizedUppercase + text.dropFirst()
  }

  /// The agent's mark and the session that wrote it, or You.
  @ViewBuilder private func author(_ version: VersionSummary) -> some View {
    HStack(spacing: 5) {
      if let author = version.author {
        let summary = host.summaries[author]
        if let agentId = summary?.agentId { AgentMark(agentId, size: 13) }
        Text(summary.map { $0.title ?? String(localized: "New session") } ?? String(localized: "Deleted session"))
      } else {
        Image(icon: .user).font(Typography.icon(13))
        Text("You")
      }
    }
    .font(Typography.scaled(13, relativeTo: .footnote))
    .foregroundStyle(Palette.ink3)
    .lineLimit(1)
  }
}

/// The line under a drawer's title, such as how many versions there are.
private struct DrawerNote: View {
  let text: Text

  init(_ text: Text) { self.text = text }

  var body: some View {
    text.font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(1)
      .frame(maxWidth: .infinity)
      .padding(.horizontal, 20)
      .padding(.bottom, 10)
  }
}

/// A sheet's quiet note (`.note`), 13 in the tertiary ink.
private struct SheetNote: ViewModifier {
  func body(content: Content) -> some View {
    content
      .font(Typography.scaled(13, relativeTo: .footnote))
      .lineSpacing(2)
      .foregroundStyle(Palette.ink3)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 4)
  }
}

// MARK: Comments

/// The comments at about half height, so their pins show on the page above: each
/// thread under its number with who wrote what, Reply and Mark resolved; the resolved ones behind
/// Show resolved; a new comment on the page shown at the list's end; and every open one sent to an
/// agent's session in one tap at the foot.
struct CommentsSheet: View {
  let model: ArtifactViewerModel
  /// The canvas page on screen, which a new comment is left on, and the file it is in.
  let page: CommentAnchor.Page?
  var path = ArtifactPaths.entry
  let openSession: (SessionRef) -> Void
  @Environment(AppModel.self) private var app
  @State private var draft = ""
  @State private var replyDraft = ""
  @State private var replyingTo: String?
  @State private var showResolved = false
  @State private var target: String?
  @State private var sending = false
  @State private var posting: CommentSubmission?
  @State private var replySending: CommentSubmission?
  @State private var pulledUp = false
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
            Text("No comments yet. Leave one on the page, and send it to an agent when you are ready.")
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
      if !pending.isEmpty, let session = targetSession { footer(session) }
    }
    .drawerHeight(.half(520, tall: 900), pulledUp: $pulledUp, fill: Palette.card)
    // Writing takes the tall height, so the keyboard does not cover the field.
    .onChange(of: field) { _, active in
      if active != nil { withAnimation(.spring(duration: 0.36, bounce: 0.1)) { pulledUp = true } }
    }
  }

  @ViewBuilder private var header: some View {
    DrawerBar(title: Text("Comments"))
    if model.threads != nil, !threads.isEmpty {
      CommentCounts(open: open.count, resolved: resolved.count, showsResolved: $showResolved)
    }
  }

  // MARK: A thread

  /// A thread (`.cmt`): its pin, the first comment, the replies set in under it, then Reply and
  /// Mark resolved, or Reopen once resolved; a reply is written right under it.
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
            .disabled(replySending != nil)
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
          input(text: $replyDraft, prompt: Text("Reply…"), focus: .reply, busy: replySending != nil) {
            reply(to: thread)
          }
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

  /// Where a thread points, said only when its pin cannot stand on its element on this page: an
  /// element a later version lost, another file, or a canvas page.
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

  /// A field with its send arrow, for a reply or a new comment.
  private func input(text: Binding<String>, prompt: Text, focus: Field, busy: Bool, send: @escaping () -> Void)
    -> some View
  {
    HStack(alignment: .bottom, spacing: 6) {
      TextField("Comment", text: text, prompt: prompt.foregroundStyle(Palette.faint), axis: .vertical)
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink)
        .lineLimit(1...4)
        .focused($field, equals: focus)
        .padding(.vertical, 9)
      let ready = !busy && !text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      Button(action: send) {
        Group {
          if busy {
            ProgressView().controlSize(.small)
          } else {
            Image(icon: .arrowUp).font(Typography.icon(15, .semibold))
          }
        }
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

  /// A new comment on the page shown, at the list's end.
  private var newComment: some View {
    input(text: $draft, prompt: Text("Add a comment on this page…"), focus: .new, busy: posting != nil, send: post)
      .padding(.horizontal, 16)
      .padding(.top, 10)
  }

  private func resolve(_ thread: CommentThread, _ resolved: Bool) {
    if resolved, replyingTo == thread.id { replyingTo = nil }
    Task {
      await model.comments { _ = try await host.client.resolve(model.id, threadId: thread.id, resolved: resolved) }
    }
  }

  // MARK: The foot

  /// Every open comment to one session's agent (`.sheet-foot`): the session to pick, then Send.
  private func footer(_ session: SessionSummary) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Send \(pending.count) open comments to")
        .font(Typography.scaled(13, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .padding(.horizontal, 4)
        .padding(.bottom, 7)
      HStack(spacing: 8) {
        PopButton {
          targets.map { candidate in
            .row(
              candidate.title ?? String(localized: "New session"), art: AgentMark(candidate.agentId, size: 18),
              on: candidate.id == session.id
            ) { target = candidate.id }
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

  // MARK: Actions

  private func post() {
    guard posting == nil, let version = model.head, let submission = CommentSubmission(draft: draft) else { return }
    posting = submission
    Task {
      defer { posting = nil }
      let ok = await model.comments {
        _ = try await host.client.comment(
          model.id, anchor: .page(version: version, page: page, path: path), body: submission.body)
      }
      if submission.shouldClear(current: draft, succeeded: ok) { draft = "" }
    }
  }

  private func reply(to thread: CommentThread) {
    guard replySending == nil, let submission = CommentSubmission(draft: replyDraft, target: thread.id) else { return }
    replySending = submission
    Task {
      defer { replySending = nil }
      let ok = await model.comments {
        _ = try await host.client.reply(model.id, threadId: thread.id, body: submission.body)
      }
      if submission.shouldClear(current: replyDraft, target: replyingTo, succeeded: ok) {
        replyDraft = ""
        replyingTo = nil
      }
    }
  }

  /// The open comments go to the session as one message, then count as sent.
  private func send() {
    guard let session = targetSession, let artifact = model.summary else { return }
    let threads = pending
    let message = Comments.message(
      artifactId: artifact.id, title: artifact.title, version: model.head ?? artifact.version, threads: threads)
    let client = host.client
    let markSent = {
      try await client.markSent(artifact.id, threadIds: threads.map(\.id), sessionId: session.id)
    }
    sending = true
    Task {
      defer { sending = false }
      await model.comments {
        try await SendOnce.shared(
          from: "comments:\(artifact.id)", on: host.id, to: session.id, sent: message.sent, client: client,
          arrived: { Task { await model.comments { try await markSent() } } },
          send: {
            _ = try await client.queue(session.id, content: [.text(message.text)], requestId: $0)
            try await markSent()
          })
      }
      UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
  }
}

/// The line under a comments drawer's title: how many are open, and the way to see the resolved.
struct CommentCounts: View {
  let open: Int
  let resolved: Int
  @Binding var showsResolved: Bool

  var body: some View {
    HStack(spacing: 0) {
      Text("\(open) open")
      if resolved > 0 {
        Text(verbatim: " · ")
        Button {
          withAnimation(.snappy(duration: 0.25)) { showsResolved.toggle() }
        } label: {
          (showsResolved ? Text("Hide resolved") : Text("Show \(resolved) resolved"))
            .frame(minHeight: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fontWeight(.medium)
        .foregroundStyle(Palette.primaryInk)
      }
    }
    .font(Typography.facts)
    .foregroundStyle(Palette.ink3)
    .lineLimit(1)
    .frame(maxWidth: .infinity, minHeight: 32)
    .padding(.bottom, 4)
  }
}

/// A comment's number as the page's pin; gray once its thread is resolved.
struct CommentPin: View {
  let number: Int
  var resolved = false
  var size: CGFloat = 22
  /// Without the ring and shadow it takes on a page, as a comment's row shows it (`.cmt-n`).
  var plain = false

  var body: some View {
    let shape = UnevenRoundedRectangle(
      topLeadingRadius: size / 2, bottomLeadingRadius: 3, bottomTrailingRadius: size / 2, topTrailingRadius: size / 2,
      style: .continuous)
    Text(number, format: .number)
      .font(.system(size: size * 0.55, weight: .semibold))
      .foregroundStyle(.white)
      .frame(width: size, height: size)
      .background(resolved ? Palette.pinResolved : Palette.control, in: shape)
      .overlay(shape.strokeBorder(.white.opacity(plain ? 0 : 0.9), lineWidth: 1.5))
      .shadow(color: .black.opacity(plain ? 0 : 0.22), radius: 3, y: 1.5)
      .accessibilityLabel(Text("Comment \(number)"))
  }
}
