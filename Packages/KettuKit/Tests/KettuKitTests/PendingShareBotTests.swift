import Foundation
import Testing

@testable import KettuKit

struct PendingShareBotTests {
  private func makeTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: "kettu-share-bot-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  private func writeFile(_ content: String, named name: String, in dir: URL) throws -> URL {
    let url = dir.appending(path: name)
    try Data(content.utf8).write(to: url)
    return url
  }

  @Test func emptyBotShareKeepsFilesAcrossRestartAndCompletesAfterFirstMessage() throws {
    let root = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = PendingShareStore(folder: root.appending(path: "Shares"))
    let photo = try writeFile("photo-bytes", named: "shot.jpg", in: root)
    let share = PendingShare(
      sharedAt: Date(timeIntervalSince1970: 10_000),
      destination: .bot(hostId: "h1", botId: "b-nova"),
      text: "Please check this photo",
      files: [.init(name: "shot.jpg", kind: .image)]
    )
    try store.add(share, copying: [photo])

    // First foreground opens the empty Bot once, without marking text placed before BotChatView persists it.
    let firstEntries = store.pendingEntries(now: Date(timeIntervalSince1970: 10_010))
    let first = try #require(PendingSharePlanner.emptyBotEntries(firstEntries, hostId: "h1", botId: "b-nova").first)
    #expect(PendingSharePlanner.shouldOpenEmptyBotShare(first, isOpeningNewSession: false, openedShareIds: []))
    store.markOpened(share.id, textPlaced: false, now: Date(timeIntervalSince1970: 10_011))

    // App killed while host is offline after text was saved to BotChatView's first draft; file is still waiting.
    store.markTextPlaced(share.id, now: Date(timeIntervalSince1970: 10_015))
    let afterRestart = PendingShareStore(folder: root.appending(path: "Shares"))
      .pendingEntries(now: Date(timeIntervalSince1970: 10_030))
    let kept = try #require(PendingSharePlanner.emptyBotEntries(afterRestart, hostId: "h1", botId: "b-nova").first)
    // Does not pop open again on relaunch, does not duplicate text, and still attaches the waiting file.
    #expect(!PendingSharePlanner.shouldOpenEmptyBotShare(kept, isOpeningNewSession: false, openedShareIds: []))
    let plan = PendingSharePlanner.plan(
      entry: kept, appliedShareIds: [share.id], uploadedShareKeys: [], attachedShareKeys: [],
      existingAttachmentCount: 0)
    #expect(!plan.addText)
    #expect(plan.filesToAttach == [0])
    #expect(FileManager.default.fileExists(atPath: kept.fileURLs[0].path))

    // Other bots do not receive b-nova's share.
    #expect(PendingSharePlanner.emptyBotEntries(afterRestart, hostId: "h1", botId: "b-other").isEmpty)

    // Once uploaded and persisted (or sent in the first message), local copy and share folder are removed.
    store.markFileCompleted(share.id, index: 0, now: Date(timeIntervalSince1970: 10_040))
    #expect(store.pendingEntries(now: Date(timeIntervalSince1970: 10_050)).isEmpty)
  }

  @Test func upgradedEmptyBotShareWithOpenedProgressStillAttachesFilesWithoutReopeningOrRepeatingText() throws {
    let root = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = PendingShareStore(folder: root.appending(path: "Shares"))
    let doc = try writeFile("pdf-bytes", named: "spec.pdf", in: root)
    let share = PendingShare(
      sharedAt: Date(timeIntervalSince1970: 20_000),
      destination: .bot(hostId: "h1", botId: "b-nova"),
      text: "Review spec",
      files: [.init(name: "spec.pdf", kind: .file)]
    )
    try store.add(share, copying: [doc])
    // Simulates a record left by the previous build (opened=true, textPlaced=true, file kept).
    store.markOpened(share.id, textPlaced: true, now: Date(timeIntervalSince1970: 20_005))

    let upgraded = PendingShareStore(folder: root.appending(path: "Shares"))
      .pendingEntries(now: Date(timeIntervalSince1970: 20_020))
    let entry = try #require(PendingSharePlanner.emptyBotEntries(upgraded, hostId: "h1", botId: "b-nova").first)
    #expect(!PendingSharePlanner.shouldOpenShare(entry, isOpeningNewSession: false, openedShareIds: []))
    let plan = PendingSharePlanner.plan(
      entry: entry, appliedShareIds: [], uploadedShareKeys: [], attachedShareKeys: [], existingAttachmentCount: 0)
    #expect(!plan.addText)
    #expect(plan.filesToAttach == [0])
    #expect(FileManager.default.fileExists(atPath: entry.fileURLs[0].path))
  }

  @Test func legacyShareWithoutProgressFileOpensOnceAndDoesNotReopenOnRestart() throws {
    let root = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let sharesDir = root.appending(path: "Shares")
    let store = PendingShareStore(folder: sharesDir)
    let file = try writeFile("legacy-bytes", named: "note.txt", in: root)
    let share = PendingShare(
      sharedAt: Date(timeIntervalSince1970: 30_000),
      destination: .session(hostId: "h1", sessionId: "s1"),
      text: "Legacy share",
      files: [.init(name: "note.txt", kind: .file)]
    )
    try store.add(share, copying: [file])
    // Confirm no progress.json exists, matching records written before progress tracking was introduced.
    let progressURL = sharesDir.appending(path: "\(share.id.uuidString)/progress.json")
    #expect(!FileManager.default.fileExists(atPath: progressURL.path))

    let first = try #require(store.pendingEntries(now: Date(timeIntervalSince1970: 30_010)).first)
    #expect(PendingSharePlanner.shouldOpenShare(first, isOpeningNewSession: false, openedShareIds: []))
    store.markOpened(share.id, now: Date(timeIntervalSince1970: 30_011))

    // After restart while the host is still offline, the share keeps its file without popping open again.
    let second = try #require(
      PendingShareStore(folder: sharesDir).pendingEntries(now: Date(timeIntervalSince1970: 30_020)).first)
    #expect(!PendingSharePlanner.shouldOpenShare(second, isOpeningNewSession: false, openedShareIds: []))
    #expect(second.remainingFileIndices == [0])
    #expect(FileManager.default.fileExists(atPath: second.fileURLs[0].path))
  }

  @Test func botDispositionDefersWhileOfflineOrLoadingAndFlagsDeletedOnceLiveBotsLoad() {
    #expect(
      PendingSharePlanner.botDisposition(botExists: false, chatSessionId: nil, botsLoadedLive: false)
        == .deferUntilBotsLoaded)
    #expect(
      PendingSharePlanner.botDisposition(botExists: false, chatSessionId: nil, botsLoadedLive: true)
        == .deletedBot)
    #expect(
      PendingSharePlanner.botDisposition(botExists: true, chatSessionId: nil, botsLoadedLive: false)
        == .emptyBot)
    #expect(
      PendingSharePlanner.botDisposition(botExists: true, chatSessionId: "s-main", botsLoadedLive: false)
        == .chatSession("s-main"))
  }

  @Test func deletedBotShareRedirectsToNewSessionKeepingTextAndFilesUntilCompleted() throws {
    let root = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let sharesDir = root.appending(path: "Shares")
    let store = PendingShareStore(folder: sharesDir)
    let file = try writeFile("attachment-bytes", named: "report.pdf", in: root)
    let share = PendingShare(
      sharedAt: Date(timeIntervalSince1970: 40_000),
      destination: .bot(hostId: "h1", botId: "b-deleted"),
      text: "Check this report",
      files: [.init(name: "report.pdf", kind: .file)]
    )
    try store.add(share, copying: [file])
    // Even if the share was previously opened as an empty Bot before deletion, redirect resets placement.
    store.markOpened(share.id, textPlaced: true, now: Date(timeIntervalSince1970: 40_005))

    let redirected = try #require(
      store.redirect(
        share.id, to: .newSession(hostId: "h1", projectPath: "", agentId: nil),
        now: Date(timeIntervalSince1970: 40_010)))
    #expect(redirected.share.destination == .newSession(hostId: "h1", projectPath: "", agentId: nil))
    #expect(!redirected.progress.opened)
    #expect(!redirected.progress.textPlaced)
    #expect(redirected.needsText)
    #expect(redirected.remainingFileIndices == [0])
    #expect(FileManager.default.fileExists(atPath: redirected.fileURLs[0].path))

    // Reloading from disk picks it up as an unopened New session share and removes it from Bot shares.
    let reloaded = PendingShareStore(folder: sharesDir).pendingEntries(now: Date(timeIntervalSince1970: 40_020))
    #expect(PendingSharePlanner.emptyBotEntries(reloaded, hostId: "h1", botId: "b-deleted").isEmpty)
    let toOpen = try #require(PendingSharePlanner.newSessionToOpen(reloaded))
    #expect(toOpen.id == share.id)

    let forNewSession = PendingSharePlanner.newSessionEntries(reloaded, hostId: "h1", opening: share.id)
    #expect(forNewSession.map(\.id) == [share.id])

    // Once New session takes over the text and uploads the file, the folder is cleaned up.
    store.markOpened(share.id, textPlaced: true, now: Date(timeIntervalSince1970: 40_025))
    store.markFileCompleted(share.id, index: 0, now: Date(timeIntervalSince1970: 40_030))
    #expect(PendingShareStore(folder: sharesDir).pendingEntries(now: Date(timeIntervalSince1970: 40_040)).isEmpty)
  }
}
