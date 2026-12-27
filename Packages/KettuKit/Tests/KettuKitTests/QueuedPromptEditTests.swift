import Foundation
import Synchronization
import Testing

@testable import KettuKit

@Suite struct QueuedPromptEditTests {
  private func makeAttachment(
    id: String,
    type: String = "file",
    name: String = "notes.txt",
    mimeType: String? = "text/plain",
    thumb: String? = nil
  ) throws -> KettuKit.Attachment {
    var json: JSONObject = [
      "id": .string(id),
      "type": .string(type),
      "name": .string(name),
    ]
    if let mimeType { json["mimeType"] = .string(mimeType) }
    if let thumb { json["thumb"] = .string(thumb) }
    return try JSONValue.object(json).decode()
  }

  @Test func restoresPlainTextPromptAndPreservesExistingDraftMerging() throws {
    let prompt = QueuedPrompt(
      id: "q-text",
      content: [
        .text("<kettu-bot-context>\nSystem instructions\n</kettu-bot-context>\n\nFix the crash"),
        .command("/review src/main.swift", CommandRun(name: "review", origin: .user, sent: "review")),
      ]
    )

    let resolution = QueuedPromptEdit.resolve(prompt)
    guard case .ready(let payload) = resolution else {
      Issue.record("Expected ready resolution, got \(resolution)")
      return
    }
    #expect(payload.text == "Fix the crash\n\n/review src/main.swift")
    #expect(payload.comments.isEmpty)
    #expect(payload.attachments.isEmpty)
    #expect(payload.surfaces.isEmpty)

    #expect(QueuedPromptEdit.mergeDraft(restored: "First", into: "") == "First")
    #expect(QueuedPromptEdit.mergeDraft(restored: "First", into: "   \n ") == "First")
    #expect(QueuedPromptEdit.mergeDraft(restored: "First", into: "Second") == "First\nSecond")

    // Plain-text prompt containing user-authored markdown blockquotes without `comments` metadata
    // must remain plain text rather than fabricating structured passage comments.
    let quotedPlain = QueuedPrompt(
      id: "q-manual-quote",
      content: [.text("> User typed quote\n\nFollow-up thought")],
      comments: nil
    )
    guard case .ready(let manualPayload) = QueuedPromptEdit.resolve(quotedPlain) else {
      Issue.record("Expected ready resolution for manual blockquote text")
      return
    }
    #expect(manualPayload.comments.isEmpty)
    #expect(manualPayload.text == "> User typed quote\n\nFollow-up thought")
  }

  @Test func restoresAttachmentOnlyQueuedPromptWithoutAddingStrayNewline() throws {
    let image = try makeAttachment(
      id: "att-img-1",
      type: "image",
      name: "Image 1",
      mimeType: "image/jpeg",
      thumb: "data:image/jpeg;base64,/9j/4AAQ"
    )
    let file = try makeAttachment(id: "att-file-1", type: "file", name: "report.pdf", mimeType: "application/pdf")

    let prompt = QueuedPrompt(
      id: "q-att-only",
      content: [
        .ref(.attachment(image)),
        .ref(.attachment(file)),
        .ref(.attachment(image)),  // Duplicate record ID should be deduplicated.
      ]
    )

    guard case .ready(let payload) = QueuedPromptEdit.resolve(prompt) else {
      Issue.record("Expected attachment-only queued prompt to be restorable")
      return
    }
    #expect(payload.text.isEmpty)
    #expect(payload.comments.isEmpty)
    #expect(payload.attachments == [image, file])
    #expect(payload.surfaces.isEmpty)

    #expect(QueuedPromptEdit.mergeDraft(restored: payload.text, into: "") == "")
    #expect(QueuedPromptEdit.mergeDraft(restored: payload.text, into: "Existing draft") == "Existing draft")
  }

  @Test func restoresMixedAttachmentsAndSurfaceMentionsWithMissingTokenInjection() throws {
    let doc = try makeAttachment(id: "att-doc", type: "file", name: "spec.md")
    let terminal = ContentRef.terminal(id: "term:1a2b3c4d9999", name: "zsh")
    let page = ContentRef.page(tabId: "tab-abcdef1234", name: "Docs")
    let device = ContentRef.device(id: "dev:9876543210", name: "iPhone")
    let plugin = ContentRef.plugin(
      PluginMentionRef(pluginId: "gh", source: "issues", item: "370", word: "gh:370", name: "#370")
    )

    // Terminal and plugin tokens already exist in the text; page and device tokens are missing.
    let mixed = QueuedPrompt(
      id: "q-mixed",
      content: [
        .text("Check @terminal:1a2b3c4d and @gh:370"),
        .ref(.attachment(doc)),
        .ref(terminal),
        .ref(page),
        .ref(device),
        .ref(plugin),
      ]
    )

    guard case .ready(let payload) = QueuedPromptEdit.resolve(mixed) else {
      Issue.record("Expected mixed prompt to resolve cleanly")
      return
    }
    #expect(payload.attachments == [doc])
    #expect(payload.surfaces == [terminal, page, device, plugin])
    #expect(payload.text == "@page:tababcde @device:98765432 Check @terminal:1a2b3c4d and @gh:370")
    // Every restored surface token must now be matched whole-word so composer mention pruning keeps it.
    for ref in payload.surfaces {
      let token = try #require(ref.surfaceMentionToken)
      #expect(!PlainTextStylePlanner.wholeWordRanges(of: [token], in: payload.text).isEmpty)
    }

    // Pure surface-ref prompt (no text block at all) still restores its token into text.
    let pureSurface = QueuedPrompt(id: "q-surface-only", content: [.ref(terminal)])
    guard case .ready(let surfaceOnly) = QueuedPromptEdit.resolve(pureSurface) else {
      Issue.record("Expected pure surface prompt to resolve cleanly")
      return
    }
    #expect(surfaceOnly.surfaces == [terminal])
    #expect(surfaceOnly.text == "@terminal:1a2b3c4d")
  }

  @Test func restoresStructuredCommentsOnlyPromptFromWireContent() throws {
    let originalComments = [
      PassageComment(passage: "Line 1\n\nLine 2", note: "Keep blank line inside passage"),
      PassageComment(passage: "> Nested quote line", note: "Preserve nested quote\n\nWith second paragraph"),
    ]
    let wireText = PassageComment.formatMessage(originalComments, text: "")
    let marker = try #require(PassageComment.queuedMarker(originalComments, text: ""))

    let prompt = QueuedPrompt(id: "q-comments-only", content: [.text(wireText)], comments: marker)
    guard case .ready(let payload) = QueuedPromptEdit.resolve(prompt) else {
      Issue.record("Expected comment-only prompt to resolve cleanly")
      return
    }
    #expect(payload.text == "")
    #expect(payload.comments.map(\.passage) == ["Line 1\n\nLine 2", "> Nested quote line"])
    #expect(
      payload.comments.map(\.note) == [
        "Keep blank line inside passage",
        "Preserve nested quote\n\nWith second paragraph",
      ])
    // Re-serializing the restored comments produces the exact same wire text and marker.
    #expect(PassageComment.formatMessage(payload.comments, text: payload.text) == wireText)
    #expect(PassageComment.queuedMarker(payload.comments, text: payload.text) == marker)
  }

  @Test func restoresStructuredCommentsWithDraftTextAttachmentsAndEdgeCases() throws {
    let screenshot = try makeAttachment(id: "att-shot", type: "image", name: "Image 1", mimeType: "image/png")
    let comments = [
      PassageComment(passage: "func edit(_ item: QueuedPrompt)", note: "Restore attachments"),
      PassageComment(passage: "unqueue(item.id)", note: "Wait for validation\n\nBefore removing"),
    ]
    let draftText = "> User draft quote\n\nPlease apply both changes."
    let wireText = PassageComment.formatMessage(comments, text: draftText)
    let marker = try #require(PassageComment.queuedMarker(comments, text: draftText))

    let prompt = QueuedPrompt(
      id: "q-comment-draft-att",
      content: [.text(wireText), .ref(.attachment(screenshot))],
      comments: marker
    )

    guard case .ready(let payload) = QueuedPromptEdit.resolve(prompt) else {
      Issue.record("Expected commented prompt with draft and attachment to resolve cleanly")
      return
    }
    #expect(payload.attachments == [screenshot])
    #expect(payload.comments.map(\.passage) == ["func edit(_ item: QueuedPrompt)", "unqueue(item.id)"])
    #expect(payload.comments.map(\.note) == ["Restore attachments", "Wait for validation\n\nBefore removing"])
    #expect(payload.text == draftText)

    // Prepending restored comments ahead of existing composer comments keeps order intact.
    let existingComment = PassageComment(passage: "Existing passage", note: "Existing note")
    let mergedComments = QueuedPromptEdit.mergeComments(restored: payload.comments, into: [existingComment])
    #expect(
      mergedComments.map(\.passage) == ["func edit(_ item: QueuedPrompt)", "unqueue(item.id)", "Existing passage"])

    // Long draft text exceeding `QueuedComments.maxText` (500 chars) still splits cleanly.
    let longDraft = String(repeating: "a", count: 420) + "\n\n" + String(repeating: "b", count: 200)
    let longComments = [PassageComment(passage: "Long passage", note: "Note para 1\n\nNote para 2")]
    let longWire = PassageComment.formatMessage(longComments, text: longDraft)
    let longMarker = try #require(PassageComment.queuedMarker(longComments, text: longDraft))
    #expect(longMarker.text.count == QueuedComments.maxText)
    guard
      case .ready(let longPayload) = QueuedPromptEdit.resolve(
        QueuedPrompt(id: "q-long", content: [.text(longWire)], comments: longMarker))
    else {
      Issue.record("Expected long commented prompt to resolve cleanly")
      return
    }
    #expect(longPayload.comments.map(\.note) == ["Note para 1\n\nNote para 2"])
    #expect(longPayload.text == longDraft)

    // Comment 0 note containing an embedded blockquote before comment 1 aligns via `marker.text`.
    let embeddedQuoteComments = [
      PassageComment(passage: "Passage A", note: "Use:\n\n> quoted snippet\n\nInstead"),
      PassageComment(passage: "Passage B", note: "Second note"),
    ]
    let embeddedWire = PassageComment.formatMessage(embeddedQuoteComments, text: "")
    let embeddedMarker = try #require(PassageComment.queuedMarker(embeddedQuoteComments, text: ""))
    guard
      case .ready(let embeddedPayload) = QueuedPromptEdit.resolve(
        QueuedPrompt(id: "q-embedded", content: [.text(embeddedWire)], comments: embeddedMarker))
    else {
      Issue.record("Expected embedded-quote comments to resolve cleanly")
      return
    }
    #expect(embeddedPayload.comments.map(\.passage) == ["Passage A", "Passage B"])
    #expect(embeddedPayload.comments.map(\.note) == ["Use:\n\n> quoted snippet\n\nInstead", "Second note"])
    #expect(embeddedPayload.text == "")

    // Malformed / non-blockquote text with a `comments` marker falls back to plain text without dropping text.
    let malformed = QueuedPrompt(
      id: "q-malformed",
      content: [.text("Plain text without quote prefix")],
      comments: QueuedComments(count: 2, text: "Rename this")
    )
    guard case .ready(let fallbackPayload) = QueuedPromptEdit.resolve(malformed) else {
      Issue.record("Expected malformed comment marker to fall back to plain text")
      return
    }
    #expect(fallbackPayload.comments.isEmpty)
    #expect(fallbackPayload.text == "Plain text without quote prefix")
  }

  @Test func usesLocalSnapshotForLosslessMentionsPastedAndLegacyHosts() throws {
    let mentionedFile = try makeAttachment(id: "att-mention", type: "file", name: "SessionModel.swift")
    let unmentionedFile = try makeAttachment(id: "att-tile", type: "file", name: "Other.swift")
    let pastedFile = try makeAttachment(id: "att-paste", type: "text", name: "Pasted text 1")
    let longPassage = String(repeating: "x", count: 2200)
    let localComments = [PassageComment(passage: longPassage, note: "Fix @SessionModel.swift")]
    let localDraft = "Check @SessionModel.swift"
    let wireText = PassageComment.formatMessage(localComments, text: localDraft)
    let snapshot = LocalQueuedPromptSnapshot(
      draft: localDraft,
      comments: localComments,
      attachmentMentions: [
        mentionedFile.id: "@SessionModel.swift",
        unmentionedFile.id: "@MissingToken.swift",
      ],
      pastedTexts: [pastedFile.id: "Very long pasted content"]
    )

    // Even if a legacy host (< 0.1.15) omitted `comments` metadata on the wire, matching formatted
    // wire text still restores the full untruncated local passage comments.
    let legacyPrompt = QueuedPrompt(
      id: "q-legacy",
      content: [
        .text(wireText),
        .ref(.attachment(mentionedFile)),
        .ref(.attachment(unmentionedFile)),
        .ref(.attachment(pastedFile)),
      ],
      comments: nil
    )
    guard case .ready(let payload) = QueuedPromptEdit.resolve(legacyPrompt, localSnapshot: snapshot) else {
      Issue.record("Expected legacy prompt with matching local snapshot to resolve cleanly")
      return
    }
    #expect(payload.comments.count == 1)
    #expect(payload.comments[0].passage == longPassage)
    #expect(payload.comments[0].note == "Fix @SessionModel.swift")
    #expect(payload.text == localDraft)
    #expect(payload.attachments == [mentionedFile, unmentionedFile, pastedFile])

    // Only `@SessionModel.swift` appears in the draft text; `@MissingToken.swift` must be omitted
    // so `keepMentions` does not prune `unmentionedFile`.
    let resolvedMentions = QueuedPromptEdit.resolvedAttachmentMentions(
      for: payload.attachments,
      localSnapshot: snapshot,
      draftText: payload.text
    )
    #expect(resolvedMentions == [mentionedFile.id: "@SessionModel.swift"])
  }

  @Test @MainActor func blocksUnsupportedNonTextRefsWithoutCallingUnqueue() async throws {
    let channel = CallRecorder(["sessions.unqueue": .null])
    let client = HostClient(channel: channel)
    let coordinator = QueueEditCoordinator()

    let cases: [ContentRef] = [
      .image(mimeType: "image/png", data: "iVBORw0KGgo=", blob: nil),
      .audio(mimeType: "audio/m4a", data: "AAAA", size: 4, name: "clip.m4a"),
      .video(mimeType: "video/mp4", data: "AAAA", size: 4, name: "clip.mp4"),
      .link(uri: "file:///tmp/demo.txt", name: "demo.txt"),
      .unsupported(label: "custom-widget"),
      .terminal(id: "---", name: "broken"),
      .plugin(PluginMentionRef(pluginId: "gh", source: "issues", item: "1", word: "   ", name: "#1")),
    ]

    for (index, ref) in cases.enumerated() {
      let item = QueuedPrompt(id: "q-bad-\(index)", content: [.text("Keep me"), .ref(ref)])
      let outcome = try await coordinator.edit(sessionId: "s-1", item: item, using: client)
      #expect(outcome == .blocked(.unsupportedRefs([ref])))
      #expect(!coordinator.isEditing)
    }

    #expect(channel.requests.isEmpty)
  }

  @Test @MainActor func blocksWhenAttachmentLimitWouldBeExceededWithoutCallingUnqueue() async throws {
    let channel = CallRecorder(["sessions.unqueue": .null])
    let client = HostClient(channel: channel)
    let coordinator = QueueEditCoordinator()

    let existing = try makeAttachment(id: "att-existing", name: "a.txt")
    let fresh1 = try makeAttachment(id: "att-fresh-1", name: "b.txt")
    let fresh2 = try makeAttachment(id: "att-fresh-2", name: "c.txt")

    // 19 existing + 2 fresh = 21 > 20 -> blocked without calling `sessions.unqueue`.
    let overflowItem = QueuedPrompt(
      id: "q-overflow",
      content: [.ref(.attachment(fresh1)), .ref(.attachment(fresh2))]
    )
    let blockedOutcome = try await coordinator.edit(
      sessionId: "s-1",
      item: overflowItem,
      existingAttachmentCount: AttachmentLimits.count - 1,
      existingAttachmentIds: [existing.id],
      using: client
    )
    #expect(
      blockedOutcome == .blocked(.attachmentLimitExceeded(limit: AttachmentLimits.count, needed: 2, available: 1)))
    #expect(channel.requests.isEmpty)

    // 19 existing + 1 already-present + 1 fresh = 20 <= 20 -> allowed and unqueued.
    let dedupItem = QueuedPrompt(
      id: "q-dedup-fits",
      content: [.ref(.attachment(existing)), .ref(.attachment(fresh1))]
    )
    let okOutcome = try await coordinator.edit(
      sessionId: "s-1",
      item: dedupItem,
      existingAttachmentCount: AttachmentLimits.count - 1,
      existingAttachmentIds: [existing.id],
      using: client
    )
    guard case .restored(let payload, _) = okOutcome else {
      Issue.record("Expected deduplicated prompt within limit to restore, got \(okOutcome)")
      return
    }
    #expect(payload.attachments == [existing, fresh1])
    #expect(channel.requests.count == 1)
    #expect(channel.requests[0].method == "sessions.unqueue")
    #expect(channel.requests[0].params == ["sessionId": "s-1", "itemId": "q-dedup-fits"])
  }

  @Test @MainActor func coordinatorSerializesConcurrentEditsPreservesSnapshotOnFailureAndPrunesQueue() async throws {
    final class SuspendedUnqueueChannel: HostChannel, @unchecked Sendable {
      private let lock = NSLock()
      private var callCount = 0
      private var startedContinuation: CheckedContinuation<Void, Never>?
      private var replyContinuation: CheckedContinuation<JSONValue, any Error>?
      private var started = false

      var requestsSent: Int {
        lock.lock()
        defer { lock.unlock() }
        return callCount
      }

      func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
        #expect(method == "sessions.unqueue")
        return try await withCheckedThrowingContinuation { continuation in
          let notify: CheckedContinuation<Void, Never>?
          lock.lock()
          callCount += 1
          started = true
          replyContinuation = continuation
          notify = startedContinuation
          startedContinuation = nil
          lock.unlock()
          notify?.resume()
        }
      }

      func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }

      func waitUntilStarted() async {
        await withCheckedContinuation { continuation in
          let ready: Bool
          lock.lock()
          ready = started
          if !ready { startedContinuation = continuation }
          lock.unlock()
          if ready { continuation.resume() }
        }
      }

      func succeed() {
        let reply: CheckedContinuation<JSONValue, any Error>?
        lock.lock()
        reply = replyContinuation
        replyContinuation = nil
        started = false
        lock.unlock()
        reply?.resume(returning: .null)
      }

      func fail(with error: any Error) {
        let reply: CheckedContinuation<JSONValue, any Error>?
        lock.lock()
        reply = replyContinuation
        replyContinuation = nil
        started = false
        lock.unlock()
        reply?.resume(throwing: error)
      }
    }

    let channel = SuspendedUnqueueChannel()
    let client = HostClient(channel: channel)
    let coordinator = QueueEditCoordinator()

    let comment = PassageComment(passage: "return nil", note: "Throw error")
    let snapshot = LocalQueuedPromptSnapshot(draft: "See attached", comments: [comment])
    let wireText = PassageComment.formatMessage([comment], text: "See attached")
    let marker = try #require(PassageComment.queuedMarker([comment], text: "See attached"))
    let item = QueuedPrompt(id: "q-live", content: [.text(wireText)], comments: marker)

    coordinator.recordQueued(itemId: item.id, snapshot: snapshot)
    // Reconciling before the host patch echoes `q-live` must NOT prematurely drop its snapshot.
    coordinator.reconcileQueue([])
    #expect(coordinator.snapshot(for: item.id) == snapshot)

    // Once observed in the queue, it stays tracked while present.
    coordinator.reconcileQueue([item])
    #expect(coordinator.snapshot(for: item.id) == snapshot)

    // 1. Failing `sessions.unqueue` keeps the snapshot and resets `isEditing`.
    let failTask = Task {
      try await coordinator.edit(sessionId: "s-1", item: item, using: client)
    }
    await channel.waitUntilStarted()
    #expect(coordinator.isEditing)
    #expect(coordinator.inFlightItemId == "q-live")

    // Concurrent edit while `sessions.unqueue` is suspended returns `.busy` without sending a second RPC.
    let busyOutcome = try await coordinator.edit(sessionId: "s-1", item: item, using: client)
    #expect(busyOutcome == .busy)
    #expect(channel.requestsSent == 1)

    channel.fail(with: HostRequestError(code: "offline", message: "Disconnected"))
    do {
      _ = try await failTask.value
      Issue.record("Expected offline error from failed unqueue")
    } catch let error as HostRequestError {
      #expect(error.code == "offline")
    }
    #expect(!coordinator.isEditing)
    #expect(coordinator.snapshot(for: item.id) == snapshot)

    // 2. Retrying succeeds even if the host queue patch removes `q-live` while `sessions.unqueue` is in flight.
    let successTask = Task {
      try await coordinator.edit(sessionId: "s-1", item: item, using: client)
    }
    await channel.waitUntilStarted()
    coordinator.reconcileQueue([])
    channel.succeed()

    let outcome = try await successTask.value
    guard case .restored(let payload, let returnedSnapshot) = outcome else {
      Issue.record("Expected restored outcome, got \(outcome)")
      return
    }
    #expect(!coordinator.isEditing)
    #expect(returnedSnapshot == snapshot)
    #expect(payload.comments.map(\.passage) == ["return nil"])
    #expect(payload.comments.map(\.note) == ["Throw error"])
    #expect(payload.text == "See attached")
    #expect(coordinator.snapshot(for: item.id) == nil)
    #expect(coordinator.trackedSnapshotCount == 0)

    // 3. Another queued item that drains normally from the host queue is pruned cleanly.
    let drained = QueuedPrompt(id: "q-drained", content: [.text("hello")])
    coordinator.recordQueued(itemId: drained.id, snapshot: LocalQueuedPromptSnapshot(draft: "hello"))
    coordinator.reconcileQueue([drained])
    #expect(coordinator.trackedSnapshotCount == 1)
    coordinator.reconcileQueue([])
    #expect(coordinator.trackedSnapshotCount == 0)
  }

  @Test func restoredAttachmentDraftPersistsAndCleansUpInDraftStore() async throws {
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "kettu-queued-edit-draft-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: folder) }

    let store = DraftStore(folder: folder, delay: 60)
    let photo = try makeAttachment(id: "att-photo-1", type: "image", name: "Image 1", mimeType: "image/jpeg")
    let prompt = QueuedPrompt(id: "q-photo", content: [.ref(.attachment(photo))])

    guard case .ready(let payload) = QueuedPromptEdit.resolve(prompt) else {
      Issue.record("Expected photo prompt to resolve cleanly")
      return
    }
    let restoredDraft = SessionDraft(
      text: payload.text,
      items: payload.attachments.map { SessionDraft.Item(attachment: $0) }
    )
    #expect(!restoredDraft.isEmpty)
    await store.saveAndFlush(restoredDraft, for: "sess-1", on: "host-1")

    let reloaded = DraftStore(folder: folder, delay: 60).draft("sess-1", on: "host-1")
    #expect(reloaded == restoredDraft)

    // Removing the attachment (or sending the message) saves an empty draft and deletes the file.
    await store.saveAndFlush(SessionDraft(text: ""), for: "sess-1", on: "host-1")
    let afterCleanup = DraftStore(folder: folder, delay: 60).draft("sess-1", on: "host-1")
    #expect(afterCleanup == nil)
  }
}
