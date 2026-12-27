import KettuKit
import Observation
import SwiftUI
import os

/// Where something shared from another app went, for the navigation to open.
enum SharedDestination {
  /// Its draft already holds the share.
  case session(SessionRef)
  case newSession(SharedNewSession)
  /// The Bot's chat; `text` goes into its first message when no chat holds a draft yet.
  case bot(BotRef, text: String?)
}

/// New session to open with what was shared to it: its host and project, and the draft.
struct SharedNewSession: Identifiable {
  let id: UUID
  let hostId: String
  let projectPath: String?
  /// The agent picked in the share, else New session's own choice.
  let agentId: String?
  let draft: String
}

/// A shared picture or file, kept in `PendingShareStore` until it is uploaded or removed.
struct SharedFile {
  let url: URL
  let kind: PendingShare.File.Kind
  let shareId: UUID
  let fileIndex: Int
  var shareKey: String { PendingShare.shareKey(shareId: shareId, fileIndex: fileIndex) }

  init(_ entry: PendingShareEntry, _ index: Int) {
    url = entry.fileURLs[index]
    kind = entry.share.files[index].kind
    shareId = entry.share.id
    fileIndex = index
  }
}

extension DraftAttachments {
  /// Adds the files that shares for New session on this computer still hold, as New session's
  /// restored or new draft takes them.
  func addNewSessionShares(opening: UUID?) {
    guard let shareStore, let host else { return }
    let entries = PendingSharePlanner.newSessionEntries(shareStore.pendingEntries(), hostId: host.id, opening: opening)
    for entry in entries {
      let plan = PendingSharePlanner.plan(
        entry: entry, appliedShareIds: [entry.id], uploadedShareKeys: uploadedShareKeys,
        attachedShareKeys: shareKeys, existingAttachmentCount: items.count)
      for index in plan.alreadyUploadedFiles { shareStore.markFileCompleted(entry.id, index: index) }
      addShared((plan.filesToAttach + plan.overflowFiles).map { SharedFile(entry, $0) })
    }
  }
}

extension AppModel {
  /// Puts what was shared to Kettu in place, at launch and on each return to the foreground: a
  /// session's share into its draft, the latest share for New session into `shared`, and otherwise
  /// the last session shared to. A New session in `shared` stays until the navigation opens it.
  /// Shares stay in `PendingShareStore` until uploaded and kept in a draft, or removed.
  func receiveShares() {
    guard let store = PendingShareStore.appGroup else { return }
    // One read at a time, so none places a share twice.
    receivesSharesAgain = true
    guard !receivingShares else { return }
    receivingShares = true
    // The folder is read off the main actor, so its disk does not hold up the frame the app comes
    // forward in.
    Task {
      while receivesSharesAgain {
        receivesSharesAgain = false
        let pending = await Task.detached(priority: .userInitiated) { store.pendingEntries() }.value
        if !pending.isEmpty { place(pending, from: store) }
      }
      receivingShares = false
    }
  }

  private func place(_ pending: [PendingShareEntry], from store: PendingShareStore) {
    // One New session at a time; the others wait for the next return to the foreground.
    let newSession = PendingSharePlanner.newSessionToOpen(pending)
    var sawEmptyBotShare = false
    var redirectedDeletedBotShare = false
    for entry in pending {
      let share = entry.share
      guard let host = host(share.destination.hostId), !host.wasRemoved else {
        Logger.appGroup.notice("Dropped a share for a host this device no longer has")
        store.remove(share)
        continue
      }
      if case .newSession = share.destination, share.id != newSession?.id || isOpeningNewSession { continue }
      switch share.destination {
      case .session(let hostId, let sessionId):
        host.session(sessionId).applyShared(entry, from: store)
        if PendingSharePlanner.shouldOpenShare(
          entry, isOpeningNewSession: isOpeningNewSession, openedShareIds: openedShareIds)
        {
          openedShareIds.insert(share.id)
          store.markOpened(share.id)
          shared = .session(SessionRef(hostId: hostId, sessionId: sessionId))
        }
      case .bot(let hostId, let botId):
        let bot = host.bot(botId)
        switch PendingSharePlanner.botDisposition(
          botExists: bot != nil,
          chatSessionId: bot.flatMap { $0.mainSessionId ?? $0.defaultChat?.sessionId },
          botsLoadedLive: host.botsLoadedLive)
        {
        case .chatSession(let chat):
          host.session(chat).applyShared(entry, from: store)
          if PendingSharePlanner.shouldOpenShare(
            entry, isOpeningNewSession: isOpeningNewSession, openedShareIds: openedShareIds)
          {
            openedShareIds.insert(share.id)
            store.markOpened(share.id)
            shared = .bot(BotRef(hostId: hostId, botId: botId), text: nil)
          }
        case .emptyBot:
          sawEmptyBotShare = true
          if PendingSharePlanner.shouldOpenEmptyBotShare(
            entry, isOpeningNewSession: isOpeningNewSession, openedShareIds: openedShareIds)
          {
            openedShareIds.insert(share.id)
            // Keep `textPlaced` false until `BotChatView` saves the first-message draft on disk.
            store.markOpened(share.id)
            shared = .bot(BotRef(hostId: hostId, botId: botId), text: nil)
          }
        case .deletedBot:
          // The host's live Bot list loaded without this Bot: move text and files to New session.
          if store.redirect(share.id, to: .newSession(hostId: hostId, projectPath: "", agentId: nil)) != nil {
            openedShareIds.remove(share.id)
            redirectedDeletedBotShare = true
          }
        case .deferUntilBotsLoaded:
          // Bots may still be loading on cold launch or while offline; keep the share intact.
          hasDeferredBotShares = true
        }
      case .newSession(let hostId, let projectPath, let agentId):
        guard openedShareIds.insert(share.id).inserted else { continue }
        shared = .newSession(
          SharedNewSession(
            id: share.id, hostId: hostId, projectPath: projectPath.isEmpty ? nil : projectPath,
            agentId: agentId, draft: entry.needsText ? share.text : ""))
      }
    }
    if sawEmptyBotShare { sharedInboxRevision &+= 1 }
    if redirectedDeletedBotShare {
      toast = Toast(
        message: String(localized: "That Bot was deleted. Moved what you shared to New session."),
        action: String(localized: "OK")
      ) {}
      receiveShares()
    }
  }

  /// Releases a share that New session deferred so the next foreground read can open it again.
  func deferShare(_ id: UUID) {
    openedShareIds.remove(id)
  }

  private var isOpeningNewSession: Bool {
    if case .newSession = shared { true } else { false }
  }
}

extension SessionModel {
  /// Adds a share to the draft through the composer's own paths, its files once the host is
  /// connected; nothing is sent. Taking the same share again adds nothing twice.
  func applyShared(_ entry: PendingShareEntry, from store: PendingShareStore) {
    let plan = PendingSharePlanner.plan(
      entry: entry, appliedShareIds: appliedShares, uploadedShareKeys: attachments.uploadedShareKeys,
      attachedShareKeys: attachments.shareKeys, existingAttachmentCount: attachments.items.count)
    if plan.addText {
      appliedShares.insert(entry.share.id)
      draft = draft.isEmpty ? entry.share.text : draft + "\n\n" + entry.share.text
      let shareId = entry.share.id
      Task {
        await persistDraftNow()
        store.markTextPlaced(shareId)
      }
    } else if plan.markTextAlreadyPlaced {
      store.markTextPlaced(entry.share.id)
    }
    if !plan.alreadyUploadedFiles.isEmpty {
      Task {
        await persistDraftNow()
        for index in plan.alreadyUploadedFiles { store.markFileCompleted(entry.id, index: index) }
      }
    }
    attachments.addShared((plan.filesToAttach + plan.overflowFiles).map { SharedFile(entry, $0) })
  }
}
