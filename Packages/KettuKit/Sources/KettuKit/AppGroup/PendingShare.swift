import Foundation
import os

/// Something shared to Kettu from another app, waiting for the app to put it in a draft.
public struct PendingShare: Codable, Hashable, Sendable, Identifiable {
  public enum Destination: Codable, Hashable, Sendable {
    case session(hostId: String, sessionId: String)
    /// New session on the host, in the project, with the agent when one was picked.
    case newSession(hostId: String, projectPath: String, agentId: String? = nil)
    /// The Bot's chat.
    case bot(hostId: String, botId: String)

    public var hostId: String {
      switch self {
      case .session(let hostId, _), .newSession(let hostId, _, _), .bot(let hostId, _): hostId
      }
    }
  }

  /// A picture or file that came with the share, copied into its folder.
  public struct File: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case image, file }

    /// The name a file other than a picture is attached under.
    public var name: String
    public var kind: Kind

    public init(name: String, kind: Kind) {
      let safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
      // "." and ".." name folders.
      self.name = safe.trimmingCharacters(in: CharacterSet(charactersIn: ".")).isEmpty ? "File" : safe
      self.kind = kind
    }
  }

  public var id: UUID
  public var sharedAt: Date
  public var destination: Destination
  /// The draft's text: the user's note, then the shared text and links.
  public var text: String
  public var files: [File]

  public init(id: UUID = UUID(), sharedAt: Date = .now, destination: Destination, text: String, files: [File]) {
    self.id = id
    self.sharedAt = sharedAt
    self.destination = destination
    self.text = text
    self.files = files
  }

  /// The note, then each shared text and link once, a blank line between them.
  public static func draft(note: String, shared: [String]) -> String {
    var seen = Set<String>()
    return ([note] + shared)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty && seen.insert($0).inserted }
      .joined(separator: "\n\n")
  }

  public static func shareKey(shareId: UUID, fileIndex: Int) -> String { "\(shareId.uuidString):\(fileIndex)" }
}

/// Durable placement progress stored beside `share.json` without rewriting the extension's record.
public struct PendingShareProgress: Codable, Hashable, Sendable {
  public var textPlaced = false
  public var opened = false
  public var completedFiles: Set<Int> = []
  public var overflowFiles: Set<Int> = []
  public var updatedAt: Date

  public init(
    textPlaced: Bool = false, opened: Bool = false, completedFiles: Set<Int> = [],
    overflowFiles: Set<Int> = [], updatedAt: Date = .now
  ) {
    self.textPlaced = textPlaced
    self.opened = opened
    self.completedFiles = completedFiles
    self.overflowFiles = overflowFiles
    self.updatedAt = updatedAt
  }
}

/// A share paired with its placement progress and on-disk file URLs.
public struct PendingShareEntry: Hashable, Sendable, Identifiable {
  public let share: PendingShare
  public let progress: PendingShareProgress
  public let fileURLs: [URL]
  public var id: UUID { share.id }
  public var needsText: Bool { !share.text.isEmpty && !progress.textPlaced }
  public var remainingFileIndices: [Int] {
    share.files.indices.filter { !progress.completedFiles.contains($0) && !progress.overflowFiles.contains($0) }
  }
  public var isComplete: Bool { !needsText && remainingFileIndices.isEmpty }
  public var lastActivity: Date { max(share.sharedAt, progress.updatedAt) }
  public func shareKey(for index: Int) -> String { PendingShare.shareKey(shareId: share.id, fileIndex: index) }
}

public struct PendingSharePlan: Equatable, Sendable {
  public let addText: Bool
  public let markTextAlreadyPlaced: Bool
  public let alreadyUploadedFiles: [Int]
  public let filesToAttach: [Int]
  public let overflowFiles: [Int]
}

public enum PendingSharePlanner {
  /// `uploadedShareKeys` are the attachments the host holds and the draft keeps, whose local copies
  /// can go; `attachedShareKeys` are all in the box, which are only not added again.
  public static func plan(
    entry: PendingShareEntry, appliedShareIds: Set<UUID>, uploadedShareKeys: Set<String>,
    attachedShareKeys: Set<String>, existingAttachmentCount: Int, limit: Int = AttachmentLimits.count
  ) -> PendingSharePlan {
    let seenText = appliedShareIds.contains(entry.share.id)
    let remaining = entry.remainingFileIndices
    let uploaded = remaining.filter { uploadedShareKeys.contains(entry.shareKey(for: $0)) }
    let candidates = remaining.filter {
      let key = entry.shareKey(for: $0)
      return !uploadedShareKeys.contains(key) && !attachedShareKeys.contains(key)
    }
    let room = max(0, limit - existingAttachmentCount)
    return PendingSharePlan(
      addText: entry.needsText && !seenText, markTextAlreadyPlaced: entry.needsText && seenText,
      alreadyUploadedFiles: uploaded, filesToAttach: Array(candidates.prefix(room)),
      overflowFiles: Array(candidates.dropFirst(room))
    )
  }

  /// Whether a session or Bot share should navigate into its destination now. Persisting `opened`
  /// prevents a share whose files are waiting offline from popping open on every relaunch.
  public static func shouldOpenShare(
    _ entry: PendingShareEntry, isOpeningNewSession: Bool, openedShareIds: Set<UUID>
  ) -> Bool {
    !entry.progress.opened && !isOpeningNewSession && !openedShareIds.contains(entry.id)
  }

  /// Shares targeting a Bot that has no chat session yet, including records left open across an
  /// app restart or upgrade while their files waited.
  public static func emptyBotEntries(
    _ entries: [PendingShareEntry], hostId: String, botId: String
  ) -> [PendingShareEntry] {
    entries.filter { entry in
      if case .bot(hostId, botId) = entry.share.destination { true } else { false }
    }
  }

  /// The latest share for New session that the page has not taken over yet, to open it with.
  public static func newSessionToOpen(_ entries: [PendingShareEntry]) -> PendingShareEntry? {
    entries.last { entry in
      if case .newSession = entry.share.destination { !entry.progress.opened } else { false }
    }
  }

  /// The shares whose files New session holds for this computer: those the page took over in
  /// any earlier visit, and the one it is `opening` with.
  public static func newSessionEntries(
    _ entries: [PendingShareEntry], hostId: String, opening: UUID?
  ) -> [PendingShareEntry] {
    entries.filter { entry in
      guard case .newSession(hostId, _, _) = entry.share.destination else { return false }
      return entry.progress.opened || entry.id == opening
    }
  }

  /// How `SharedInbox` should handle a share targeting a Bot given the host's current Bot list.
  public enum BotDisposition: Equatable, Sendable {
    /// The Bot has a chat session ready to receive the share directly.
    case chatSession(String)
    /// The Bot exists without a chat session yet; its empty chat holds the draft and waiting files.
    case emptyBot
    /// The host is connected and its live Bot list loaded without this Bot; fall back to New session.
    case deletedBot
    /// The host is offline or its live Bot list has not loaded yet; keep waiting.
    case deferUntilBotsLoaded
  }

  public static func botDisposition(
    botExists: Bool, chatSessionId: String?, botsLoadedLive: Bool
  ) -> BotDisposition {
    if let chatSessionId, !chatSessionId.isEmpty { return .chatSession(chatSessionId) }
    if botExists { return .emptyBot }
    return botsLoadedLive ? .deletedBot : .deferUntilBotsLoaded
  }

  /// Whether an empty-Bot share (whose Bot has no chat draft yet) should open and mark its text
  /// placed now. Deferred while a New session share occupies the navigation slot so the Bot's text
  /// is never marked placed before the Bot page can receive it.
  public static func shouldOpenEmptyBotShare(
    _ entry: PendingShareEntry, isOpeningNewSession: Bool, openedShareIds: Set<UUID>
  ) -> Bool {
    !entry.progress.opened && !isOpeningNewSession && !openedShareIds.contains(entry.id)
  }

  /// Whether New session may take over a share for `shareHostId` now. When another computer still
  /// holds unsent attachments on the page, a share for a different computer waits until those
  /// attachments are sent or removed.
  public static func canTakeNewSessionShare(shareHostId: String?, holderHostId: String?) -> Bool {
    guard let holderHostId, let shareHostId else { return true }
    return holderHostId == shareHostId
  }
}

/// The shares waiting in a folder, one folder each with its record and its files. A share is put
/// together in a hidden folder and then renamed into place, so the app never reads half of one.
public struct PendingShareStore: Sendable {
  public let folder: URL

  private static let record = "share.json"
  private static let progressRecord = "progress.json"
  /// The extension is ended seconds after it is dismissed, so an older hidden folder is leftovers.
  private static let staleAfter: TimeInterval = 3600
  public static let retentionAfter: TimeInterval = 14 * 86_400

  public init(folder: URL) {
    self.folder = folder
  }

  /// `Shares` in the app group's container; nil without the entitlement.
  public static var appGroup: PendingShareStore? {
    AppGroup.container.map { PendingShareStore(folder: $0.appending(path: "Shares")) }
  }

  /// Adds `share`, copying in each of `sources` as the file at its index in `share.files`.
  public func add(_ share: PendingShare, copying sources: [URL]) throws {
    let manager = FileManager.default
    let staging = folder.appending(path: ".\(share.id.uuidString)")
    try manager.createDirectory(at: staging, withIntermediateDirectories: true)
    do {
      for (index, (file, source)) in zip(share.files, sources).enumerated() {
        // A folder each, so two files of one name keep it.
        let place = staging.appending(path: String(index))
        try manager.createDirectory(at: place, withIntermediateDirectories: false)
        try manager.copyItem(at: source, to: place.appending(path: file.name))
      }
      try JSONEncoder().encode(share).write(to: staging.appending(path: Self.record), options: writeOptions)
      try manager.moveItem(at: staging, to: shareFolder(share.id))
    } catch {
      try? manager.removeItem(at: staging)
      throw error
    }
  }

  /// The shares waiting, the oldest first. What the extension left unfinished, records this version
  /// cannot decode, finished shares and those untouched past `retention` are removed; one that only
  /// cannot be read now, as while the phone is locked, is left for later.
  public func pendingEntries(
    now: Date = .now, retention: TimeInterval = PendingShareStore.retentionAfter
  ) -> [PendingShareEntry] {
    let manager = FileManager.default
    guard let entries = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])
    else { return [] }
    var out: [PendingShareEntry] = []
    for entry in entries {
      let created = (try? entry.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? now
      if entry.lastPathComponent.hasPrefix(".") {
        if now.timeIntervalSince(created) > Self.staleAfter { try? manager.removeItem(at: entry) }
        continue
      }
      let data: Data
      do {
        data = try Data(contentsOf: entry.appending(path: Self.record))
      } catch {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain && ns.code == NSFileReadNoSuchFileError
          && now.timeIntervalSince(created) > Self.staleAfter
        {
          try? manager.removeItem(at: entry)
        }
        continue
      }
      guard let share = try? JSONDecoder().decode(PendingShare.self, from: data) else {
        Logger.appGroup.error("Dropped a share that cannot be decoded")
        try? manager.removeItem(at: entry)
        continue
      }
      let item = PendingShareEntry(
        share: share, progress: readProgress(in: entry, fallback: share.sharedAt),
        fileURLs: share.files.indices.map { fileURL(for: share, index: $0) })
      if item.isComplete || now.timeIntervalSince(item.lastActivity) > retention {
        try? manager.removeItem(at: entry)
        continue
      }
      out.append(item)
    }
    return out.sorted { $0.share.sharedAt < $1.share.sharedAt }
  }

  public func fileURL(for share: PendingShare, index: Int) -> URL {
    shareFolder(share.id).appending(path: String(index)).appending(path: share.files[index].name)
  }

  public func markTextPlaced(_ shareId: UUID, now: Date = .now) {
    updateProgress(shareId, now: now) { $0.textPlaced = true }
  }

  public func markOpened(_ shareId: UUID, textPlaced: Bool = false, now: Date = .now) {
    updateProgress(shareId, now: now) {
      $0.opened = true
      if textPlaced { $0.textPlaced = true }
    }
  }

  public func markFileCompleted(_ shareId: UUID, index: Int, now: Date = .now) {
    updateProgress(shareId, now: now) { $0.completedFiles.insert(index) }
    // After the progress: a kill in between leaves stray bytes, not a waiting file that is gone.
    try? FileManager.default.removeItem(at: shareFolder(shareId).appending(path: String(index)))
  }

  public func markFilesOverflow(_ shareId: UUID, indices: [Int], now: Date = .now) {
    updateProgress(shareId, now: now) { $0.overflowFiles.formUnion(indices) }
    let dir = shareFolder(shareId)
    for index in indices { try? FileManager.default.removeItem(at: dir.appending(path: String(index))) }
  }

  /// Retargets a share to a new destination (such as falling back to New session after a Bot is
  /// deleted), keeping remaining files on disk and resetting placement state so the new
  /// destination opens and receives the share's text and files. Writes progress before rewriting
  /// `share.json` so a crash mid-redirect stays idempotent.
  @discardableResult
  public func redirect(
    _ shareId: UUID, to destination: PendingShare.Destination, resetPlacement: Bool = true, now: Date = .now
  ) -> PendingShareEntry? {
    let entry = shareFolder(shareId)
    guard let data = try? Data(contentsOf: entry.appending(path: Self.record)),
      var share = try? JSONDecoder().decode(PendingShare.self, from: data)
    else { return nil }
    var progress = readProgress(in: entry, fallback: share.sharedAt)
    if resetPlacement {
      progress.opened = false
      progress.textPlaced = false
    }
    progress.updatedAt = now
    share.destination = destination
    let updated = PendingShareEntry(
      share: share, progress: progress,
      fileURLs: share.files.indices.map { fileURL(for: share, index: $0) })
    if updated.isComplete {
      try? FileManager.default.removeItem(at: entry)
      return nil
    }
    do {
      try JSONEncoder().encode(progress).write(to: entry.appending(path: Self.progressRecord), options: writeOptions)
      try JSONEncoder().encode(share).write(to: entry.appending(path: Self.record), options: writeOptions)
      return updated
    } catch {
      return nil
    }
  }

  /// Removes a share and its files, as when its host is gone.
  public func remove(_ share: PendingShare) { try? FileManager.default.removeItem(at: shareFolder(share.id)) }

  public func remove(host hostId: String) {
    for entry in pendingEntries(retention: .infinity) where entry.share.destination.hostId == hostId {
      remove(entry.share)
    }
  }

  private func shareFolder(_ id: UUID) -> URL { folder.appending(path: id.uuidString) }

  private func readProgress(in entry: URL, fallback: Date) -> PendingShareProgress {
    guard let data = try? Data(contentsOf: entry.appending(path: Self.progressRecord)),
      let decoded = try? JSONDecoder().decode(PendingShareProgress.self, from: data)
    else { return PendingShareProgress(updatedAt: fallback) }
    return decoded
  }

  private func updateProgress(_ shareId: UUID, now: Date, _ mutate: (inout PendingShareProgress) -> Void) {
    let entry = shareFolder(shareId)
    guard let data = try? Data(contentsOf: entry.appending(path: Self.record)),
      let share = try? JSONDecoder().decode(PendingShare.self, from: data)
    else { return }
    var progress = readProgress(in: entry, fallback: share.sharedAt)
    mutate(&progress)
    progress.updatedAt = now
    if PendingShareEntry(share: share, progress: progress, fileURLs: []).isComplete {
      try? FileManager.default.removeItem(at: entry)
      return
    }
    try? JSONEncoder().encode(progress).write(to: entry.appending(path: Self.progressRecord), options: writeOptions)
  }

  private var writeOptions: Data.WritingOptions {
    #if os(iOS)
      [.atomic, .completeFileProtectionUnlessOpen]
    #else
      [.atomic]
    #endif
  }
}
