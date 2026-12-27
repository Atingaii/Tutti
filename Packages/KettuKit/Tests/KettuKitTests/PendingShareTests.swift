import Foundation
import Testing

@testable import KettuKit

struct PendingShareTests {
  private func makeTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: "kettu-share-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  private func writeFile(_ content: String, named name: String, in dir: URL) throws -> URL {
    let url = dir.appending(path: name)
    try Data(content.utf8).write(to: url)
    return url
  }

  @Test func offlineRestartKeepsFilesWithoutRepeatingText() throws {
    let root = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = PendingShareStore(folder: root.appending(path: "Shares"))
    let src = try writeFile("photo-bytes", named: "pic.png", in: root)
    let share = PendingShare(
      sharedAt: Date(timeIntervalSince1970: 1_000),
      destination: .session(hostId: "h1", sessionId: "s1"),
      text: "Check this",
      files: [.init(name: "pic.png", kind: .image)]
    )
    try store.add(share, copying: [src])

    let first = try #require(store.pendingEntries(now: Date(timeIntervalSince1970: 1_010)).first)
    let plan1 = PendingSharePlanner.plan(
      entry: first, appliedShareIds: [], uploadedShareKeys: [], attachedShareKeys: [],
      existingAttachmentCount: 0)
    #expect(plan1.addText)
    #expect(plan1.filesToAttach == [0])
    #expect(plan1.overflowFiles.isEmpty)

    // Text persisted before app kill; file still waiting for offline host.
    store.markTextPlaced(share.id, now: Date(timeIntervalSince1970: 1_020))

    let reopened = PendingShareStore(folder: root.appending(path: "Shares"))
    let afterRestart = try #require(reopened.pendingEntries(now: Date(timeIntervalSince1970: 1_030)).first)
    #expect(!afterRestart.needsText)
    #expect(afterRestart.remainingFileIndices == [0])
    #expect(FileManager.default.fileExists(atPath: afterRestart.fileURLs[0].path))
    let plan2 = PendingSharePlanner.plan(
      entry: afterRestart, appliedShareIds: [share.id], uploadedShareKeys: [], attachedShareKeys: [],
      existingAttachmentCount: 0)
    #expect(!plan2.addText)
    #expect(plan2.filesToAttach == [0])

    // Remove or finish uploading deletes local copy and clears the share folder.
    reopened.markFileCompleted(share.id, index: 0, now: Date(timeIntervalSince1970: 1_040))
    #expect(reopened.pendingEntries(now: Date(timeIntervalSince1970: 1_050)).isEmpty)
    #expect(!FileManager.default.fileExists(atPath: root.appending(path: "Shares/\(share.id.uuidString)").path))
  }

  @Test func midUploadCrashDeduplicatesAlreadyPersistedDraftItems() throws {
    let root = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = PendingShareStore(folder: root.appending(path: "Shares"))
    let f0 = try writeFile("one", named: "a.txt", in: root)
    let f1 = try writeFile("two", named: "b.txt", in: root)
    let share = PendingShare(
      sharedAt: Date(timeIntervalSince1970: 2_000),
      destination: .session(hostId: "h1", sessionId: "s1"),
      text: "Two files",
      files: [.init(name: "a.txt", kind: .file), .init(name: "b.txt", kind: .file)]
    )
    try store.add(share, copying: [f0, f1])

    // App crashed after DraftStore saved text + file 0, before progress.json updated.
    let entry = try #require(store.pendingEntries(now: Date(timeIntervalSince1970: 2_010)).first)
    let plan = PendingSharePlanner.plan(
      entry: entry,
      appliedShareIds: [share.id],
      uploadedShareKeys: [PendingShare.shareKey(shareId: share.id, fileIndex: 0)],
      attachedShareKeys: [],
      existingAttachmentCount: 1
    )
    #expect(!plan.addText)
    #expect(plan.markTextAlreadyPlaced)
    #expect(plan.alreadyUploadedFiles == [0])
    #expect(plan.filesToAttach == [1])

    store.markTextPlaced(share.id)
    store.markFileCompleted(share.id, index: 0)
    let after = try #require(store.pendingEntries().first)
    #expect(after.remainingFileIndices == [1])
    #expect(!FileManager.default.fileExists(atPath: after.fileURLs[0].path))
    #expect(FileManager.default.fileExists(atPath: after.fileURLs[1].path))
  }

  @Test func waitingAttachmentSurvivesAReturnToTheForeground() throws {
    let root = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = PendingShareStore(folder: root.appending(path: "Shares"))
    let f0 = try writeFile("bytes", named: "doc.pdf", in: root)
    let share = PendingShare(
      sharedAt: Date(timeIntervalSince1970: 3_000),
      destination: .session(hostId: "h1", sessionId: "s1"),
      text: "Note",
      files: [.init(name: "doc.pdf", kind: .file)]
    )
    try store.add(share, copying: [f0])
    store.markTextPlaced(share.id, now: Date(timeIntervalSince1970: 3_005))

    // The box already shows the file, waiting for the computer; the app comes forward again.
    let entry = try #require(store.pendingEntries(now: Date(timeIntervalSince1970: 3_010)).first)
    let plan = PendingSharePlanner.plan(
      entry: entry, appliedShareIds: [share.id], uploadedShareKeys: [],
      attachedShareKeys: [entry.shareKey(for: 0)], existingAttachmentCount: 1)
    for index in plan.alreadyUploadedFiles { store.markFileCompleted(share.id, index: index) }

    #expect(plan.filesToAttach.isEmpty)
    #expect(plan.overflowFiles.isEmpty)
    #expect(FileManager.default.fileExists(atPath: entry.fileURLs[0].path))
    let after = try #require(store.pendingEntries(now: Date(timeIntervalSince1970: 3_020)).first)
    #expect(after.remainingFileIndices == [0])

    // The computer connects, the upload succeeds and the draft keeps it: only now it is done.
    let uploaded = PendingSharePlanner.plan(
      entry: after, appliedShareIds: [share.id], uploadedShareKeys: [after.shareKey(for: 0)],
      attachedShareKeys: [after.shareKey(for: 0)], existingAttachmentCount: 1)
    #expect(uploaded.alreadyUploadedFiles == [0])
    #expect(uploaded.filesToAttach.isEmpty)
    for index in uploaded.alreadyUploadedFiles { store.markFileCompleted(share.id, index: index) }
    #expect(store.pendingEntries(now: Date(timeIntervalSince1970: 3_030)).isEmpty)
    #expect(!FileManager.default.fileExists(atPath: entry.fileURLs[0].path))
  }

  @Test func botWithoutConversationKeepsFilesAndDefersReopen() throws {
    let root = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = PendingShareStore(folder: root.appending(path: "Shares"))
    let img = try writeFile("img", named: "shot.jpg", in: root)
    let withFiles = PendingShare(
      sharedAt: Date(timeIntervalSince1970: 4_000),
      destination: .bot(hostId: "h1", botId: "b1"),
      text: "Look at this",
      files: [.init(name: "shot.jpg", kind: .image)]
    )
    let textOnly = PendingShare(
      sharedAt: Date(timeIntervalSince1970: 4_001),
      destination: .bot(hostId: "h1", botId: "b2"),
      text: "Hello bot",
      files: []
    )
    try store.add(withFiles, copying: [img])
    try store.add(textOnly, copying: [])

    store.markOpened(withFiles.id, textPlaced: true, now: Date(timeIntervalSince1970: 4_010))
    store.markOpened(textOnly.id, textPlaced: true, now: Date(timeIntervalSince1970: 4_010))

    let entries = store.pendingEntries(now: Date(timeIntervalSince1970: 4_020))
    #expect(entries.count == 1)
    let kept = entries[0]
    #expect(kept.id == withFiles.id)
    #expect(kept.progress.opened)
    #expect(!kept.needsText)
    #expect(kept.remainingFileIndices == [0])
    #expect(FileManager.default.fileExists(atPath: kept.fileURLs[0].path))
  }

  @Test func overflowSplitsAtLimitAndRemovesSkippedBytes() throws {
    let root = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = PendingShareStore(folder: root.appending(path: "Shares"))
    let sources = try (0..<3).map { try writeFile("d\($0)", named: "f\($0).txt", in: root) }
    let share = PendingShare(
      sharedAt: Date(timeIntervalSince1970: 5_000),
      destination: .session(hostId: "h1", sessionId: "s1"),
      text: "",
      files: (0..<3).map { .init(name: "f\($0).txt", kind: .file) }
    )
    try store.add(share, copying: sources)

    let entry = try #require(store.pendingEntries(now: Date(timeIntervalSince1970: 5_010)).first)
    let plan = PendingSharePlanner.plan(
      entry: entry, appliedShareIds: [], uploadedShareKeys: [], attachedShareKeys: [],
      existingAttachmentCount: AttachmentLimits.count - 1)
    #expect(plan.filesToAttach == [0])
    #expect(plan.overflowFiles == [1, 2])

    store.markFilesOverflow(share.id, indices: plan.overflowFiles, now: Date(timeIntervalSince1970: 5_020))
    let after = try #require(store.pendingEntries(now: Date(timeIntervalSince1970: 5_030)).first)
    #expect(after.remainingFileIndices == [0])
    #expect(FileManager.default.fileExists(atPath: after.fileURLs[0].path))
    #expect(!FileManager.default.fileExists(atPath: after.fileURLs[1].path))
    #expect(!FileManager.default.fileExists(atPath: after.fileURLs[2].path))

    store.markFileCompleted(share.id, index: 0, now: Date(timeIntervalSince1970: 5_040))
    #expect(store.pendingEntries(now: Date(timeIntervalSince1970: 5_050)).isEmpty)
  }

  @Test func badRecordsRetentionAndHostRemovalBehaveSafely() throws {
    let root = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let sharesDir = root.appending(path: "Shares")
    let store = PendingShareStore(folder: sharesDir)
    let now = Date(timeIntervalSince1970: 100_000)

    let keep = PendingShare(
      sharedAt: now.addingTimeInterval(-60),
      destination: .session(hostId: "h-keep", sessionId: "s1"),
      text: "Valid",
      files: []
    )
    let dropHost = PendingShare(
      sharedAt: now.addingTimeInterval(-50),
      destination: .session(hostId: "h-gone", sessionId: "s2"),
      text: "Removed host",
      files: []
    )
    let expired = PendingShare(
      sharedAt: now.addingTimeInterval(-(PendingShareStore.retentionAfter + 60)),
      destination: .session(hostId: "h-keep", sessionId: "s3"),
      text: "Too old",
      files: []
    )
    try store.add(keep, copying: [])
    try store.add(dropHost, copying: [])
    try store.add(expired, copying: [])

    // Corrupt share.json should be removed without blocking valid shares.
    let badDir = sharesDir.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: badDir, withIntermediateDirectories: true)
    try Data("not-json".utf8).write(to: badDir.appending(path: "share.json"))

    // Corrupt progress.json should fall back without dropping the share.
    try Data("{bad".utf8).write(to: sharesDir.appending(path: "\(keep.id.uuidString)/progress.json"))

    // Unreadable (e.g. locked) share.json must be skipped without deleting.
    let lockedDir = sharesDir.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: lockedDir, withIntermediateDirectories: true)
    let lockedFile = lockedDir.appending(path: "share.json")
    try Data("{}".utf8).write(to: lockedFile)
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: lockedFile.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: lockedFile.path) }

    store.remove(host: "h-gone")
    let remaining = store.pendingEntries(now: now)
    #expect(remaining.map(\.id) == [keep.id])
    #expect(!FileManager.default.fileExists(atPath: badDir.path))
    #expect(!FileManager.default.fileExists(atPath: sharesDir.appending(path: expired.id.uuidString).path))
    #expect(!FileManager.default.fileExists(atPath: sharesDir.appending(path: dropHost.id.uuidString).path))
    #expect(FileManager.default.fileExists(atPath: lockedDir.path))
  }

  @Test func textOnlyNewSessionShareCompletesOnMarkTextPlaced() throws {
    let root = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = PendingShareStore(folder: root.appending(path: "Shares"))
    let share = PendingShare(
      destination: .newSession(hostId: "h1", projectPath: "/repo"),
      text: "Start task",
      files: []
    )
    try store.add(share, copying: [])
    #expect(store.pendingEntries().count == 1)
    store.markOpened(share.id, textPlaced: true)
    #expect(store.pendingEntries().isEmpty)
  }

  @Test func newSessionShareOpensOnceAndKeepsItsUnsentFiles() throws {
    let root = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = PendingShareStore(folder: root.appending(path: "Shares"))
    let file = try writeFile("bytes", named: "doc.pdf", in: root)
    let share = PendingShare(
      destination: .newSession(hostId: "h1", projectPath: "/repo"),
      text: "Start task",
      files: [.init(name: "doc.pdf", kind: .file)]
    )
    try store.add(share, copying: [file])
    #expect(PendingSharePlanner.newSessionToOpen(store.pendingEntries())?.id == share.id)

    // The page saved its draft with the text and was closed before the file uploaded.
    store.markOpened(share.id, textPlaced: true)

    let later = PendingShareStore(folder: root.appending(path: "Shares")).pendingEntries()
    #expect(PendingSharePlanner.newSessionToOpen(later) == nil)
    #expect(PendingSharePlanner.newSessionEntries(later, hostId: "h2", opening: nil).isEmpty)
    let kept = try #require(PendingSharePlanner.newSessionEntries(later, hostId: "h1", opening: nil).first)
    #expect(!kept.needsText)
    #expect(kept.remainingFileIndices == [0])
    #expect(FileManager.default.fileExists(atPath: kept.fileURLs[0].path))
  }

  @Test func sessionDraftRoundTripsShareMetadataBackwardsCompatibly() throws {
    let legacyJSON = #"{"text":"hi","items":[],"surfaces":[]}"#
    let legacy = try JSONDecoder().decode(SessionDraft.self, from: Data(legacyJSON.utf8))
    #expect(legacy.appliedShares == nil)

    let shareId = UUID()
    let attachment = Attachment(id: "a1", type: "image", name: "p.png", mimeType: "image/png", size: 10)
    let draft = SessionDraft(
      text: "with share",
      items: [.init(attachment: attachment, shareKey: PendingShare.shareKey(shareId: shareId, fileIndex: 0))],
      appliedShares: [shareId]
    )
    let encoded = try JSONEncoder().encode(draft)
    let decoded = try JSONDecoder().decode(SessionDraft.self, from: encoded)
    #expect(decoded.appliedShares == [shareId])
    #expect(decoded.items.first?.shareKey == "\(shareId.uuidString):0")
  }

  @Test func emptyBotShareWaitsWhileNewSessionIsOpeningWithoutLosingText() throws {
    let root = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = PendingShareStore(folder: root.appending(path: "Shares"))
    let botShare = PendingShare(
      destination: .bot(hostId: "h1", botId: "bot-empty"),
      text: "Check the release notes",
      files: []
    )
    try store.add(botShare, copying: [])

    var openedIds: Set<UUID> = []
    let firstPass = try #require(store.pendingEntries().first)
    // While a New session share holds the navigation slot, the empty-Bot share must stay unopened
    // and untouched on disk so its text is not lost.
    #expect(
      !PendingSharePlanner.shouldOpenEmptyBotShare(
        firstPass, isOpeningNewSession: true, openedShareIds: openedIds))
    #expect(store.pendingEntries().count == 1)
    #expect(store.pendingEntries().first?.needsText == true)

    // Once New session is no longer opening, the empty-Bot share opens once and places its text.
    let secondPass = try #require(store.pendingEntries().first)
    #expect(
      PendingSharePlanner.shouldOpenEmptyBotShare(
        secondPass, isOpeningNewSession: false, openedShareIds: openedIds))
    openedIds.insert(secondPass.id)
    store.markOpened(secondPass.id, textPlaced: secondPass.needsText)
    #expect(
      !PendingSharePlanner.shouldOpenEmptyBotShare(
        secondPass, isOpeningNewSession: false, openedShareIds: openedIds))
    #expect(store.pendingEntries().isEmpty)
  }

  @Test func newSessionShareDefersAcrossDifferentHolderAndCompletesCleanlyOnImmediateSend() throws {
    let root = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = PendingShareStore(folder: root.appending(path: "Shares"))
    let file = try writeFile("photo-bytes", named: "shot.png", in: root)
    let share = PendingShare(
      destination: .newSession(hostId: "host-b", projectPath: "/repo"),
      text: "Inspect this screenshot",
      files: [.init(name: "shot.png", kind: .image)]
    )
    try store.add(share, copying: [file])

    // While host-a still holds unsent attachments, host-b's share must wait instead of mixing into host-a.
    #expect(!PendingSharePlanner.canTakeNewSessionShare(shareHostId: "host-b", holderHostId: "host-a"))
    #expect(PendingSharePlanner.canTakeNewSessionShare(shareHostId: "host-a", holderHostId: "host-a"))
    #expect(PendingSharePlanner.canTakeNewSessionShare(shareHostId: "host-b", holderHostId: nil))
    #expect(PendingSharePlanner.newSessionEntries(store.pendingEntries(), hostId: "host-a", opening: nil).isEmpty)

    // Once host-a's attachments are removed (or on an offline target host-b), host-b loads its waiting file.
    let loaded = PendingSharePlanner.newSessionEntries(store.pendingEntries(), hostId: "host-b", opening: share.id)
    #expect(loaded.map(\.id) == [share.id])
    #expect(loaded.first?.remainingFileIndices == [0])

    // Text is taken over and the file uploads, then the user taps Send immediately before an async
    // draft flush completes: synchronous markFileCompleted removes the share so it never reappears.
    store.markOpened(share.id, textPlaced: true)
    store.markFileCompleted(share.id, index: 0)
    // A late idempotent completion from an in-flight flush stays safe.
    store.markFileCompleted(share.id, index: 0)
    #expect(store.pendingEntries().isEmpty)
    #expect(PendingSharePlanner.newSessionEntries(store.pendingEntries(), hostId: "host-b", opening: nil).isEmpty)
  }
}
