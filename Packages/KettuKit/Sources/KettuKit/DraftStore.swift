import CryptoKit
import Foundation
import Synchronization
import os

/// What a session's composer holds and has not sent: its text and the attachments the host keeps
/// for it, by reference, and the messages held while the computer was away. The bytes stay on the
/// host.
public struct SessionDraft: Codable, Hashable, Sendable {
  /// An attachment the host holds for the draft, and the word an `@` mention wrote for it in the
  /// text.
  public struct Item: Codable, Hashable, Sendable {
    public var attachment: Attachment
    public var mention: String?

    public init(attachment: Attachment, mention: String? = nil) {
      self.attachment = attachment
      self.mention = mention
    }
  }

  /// A terminal, tab or device of the session the text mentions, by the word it holds for it.
  public struct Surface: Codable, Hashable, Sendable {
    public var token: String
    public var ref: ContentRef

    public init(token: String, ref: ContentRef) {
      self.token = token
      self.ref = ref
    }
  }

  /// A message written while the computer was being reached again, which goes once it is back.
  public struct Held: Codable, Hashable, Sendable {
    /// A passage of a reply the message comments on, and the note on it.
    public struct Comment: Codable, Hashable, Sendable {
      public var passage: String
      public var note: String

      public init(passage: String, note: String) {
        self.passage = passage
        self.note = note
      }
    }

    public var text: String
    public var comments: [Comment]
    public var items: [Item]
    public var surfaces: [Surface]

    public init(text: String, comments: [Comment] = [], items: [Item] = [], surfaces: [Surface] = []) {
      self.text = text
      self.comments = comments
      self.items = items
      self.surfaces = surfaces
    }
  }

  public var text: String
  public var items: [Item]
  public var surfaces: [Surface]
  /// Oldest first.
  public var held: [Held]

  public init(text: String, items: [Item] = [], surfaces: [Surface] = [], held: [Held] = []) {
    self.text = text
    self.items = items
    self.surfaces = surfaces
    self.held = held
  }

  /// Drafts saved before messages were held have none.
  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    text = try container.decode(String.self, forKey: .text)
    items = try container.decode([Item].self, forKey: .items)
    surfaces = try container.decode([Surface].self, forKey: .surfaces)
    held = try container.decodeIfPresent([Held].self, forKey: .held) ?? []
  }

  public var isEmpty: Bool { text.isEmpty && items.isEmpty && surfaces.isEmpty && held.isEmpty }
}

/// Each session's draft on this device, and New session's, kept on disk until it is sent or
/// emptied so it outlives the app. Saves are written together a moment later, off the caller's
/// thread; the files are left out of backups and unreadable while the phone is locked.
public final class DraftStore: Sendable {
  private struct Pending: Sendable {
    /// The host whose folder holds the file; for New session's, the host its attachments are on.
    var hostId: String?
    /// The host's generation when it was saved; a removal since makes it void.
    var generation: Int
    /// Nil removes the file.
    var draft: SessionDraft?
  }

  private struct State {
    var pending: [URL: Pending] = [:]
    var scheduled = false
    var generations: [String: Int] = [:]
  }

  private struct File: Codable {
    var version = 1
    var content: SessionDraft
  }

  /// New session's draft, which no host's folder holds since its text belongs to none.
  private struct NewSessionFile: Codable {
    var version = 1
    var hostId: String?
    var content: SessionDraft
  }

  public let folder: URL
  private let delay: TimeInterval
  private let queue = DispatchQueue(label: "sh.kettu.draft-store", qos: .utility)
  private let state = Mutex(State())

  /// `drafts` in the app's Application Support folder.
  public static var defaultFolder: URL {
    URL.applicationSupportDirectory.appending(path: "drafts", directoryHint: .isDirectory)
  }

  /// `delay` gathers the saves of a burst of typing into one write.
  public init(folder: URL = DraftStore.defaultFolder, delay: TimeInterval = 1) {
    self.folder = folder
    self.delay = delay
  }

  /// The session's draft as last saved, nil when it has none.
  public func draft(_ sessionId: String, on hostId: String) -> SessionDraft? {
    let file = draftFile(sessionId, on: hostId)
    if let pending = state.withLock({ $0.pending[file] }) { return pending.draft }
    // Missing, or unreadable while the phone is locked.
    guard let data = try? Data(contentsOf: file) else { return nil }
    do {
      let saved = try JSONValue(parsing: data).decode(as: File.self)
      return saved.version == 1 ? saved.content : nil
    } catch {
      Logger.drafts.error("A saved draft is invalid: \(error.localizedDescription)")
      return nil
    }
  }

  /// Keeps the draft in place of the one saved; an empty one removes it.
  public func save(_ draft: SessionDraft, for sessionId: String, on hostId: String) {
    put(draft.isEmpty ? nil : draft, in: draftFile(sessionId, on: hostId), hostId: hostId)
  }

  /// Removes the session's draft, as once its message went or the session was deleted.
  public func remove(_ sessionId: String, on hostId: String) {
    put(nil, in: draftFile(sessionId, on: hostId), hostId: hostId)
  }

  /// New session's draft as last saved, with the host its attachments were added on; nil when it
  /// has none.
  public func newSessionDraft() -> (draft: SessionDraft, hostId: String?)? {
    if let pending = state.withLock({ $0.pending[newSessionFile] }) {
      return pending.draft.map { ($0, pending.hostId) }
    }
    return readNewSession()
  }

  /// Keeps New session's draft, its attachments added on `hostId`; an empty one removes it.
  public func saveNewSession(_ draft: SessionDraft, on hostId: String?) {
    put(draft.isEmpty ? nil : draft, in: newSessionFile, hostId: hostId)
  }

  private func put(_ draft: SessionDraft?, in file: URL, hostId: String?) {
    let schedule = state.withLock { state in
      state.pending[file] = Pending(
        hostId: hostId, generation: hostId.map { state.generations[$0, default: 0] } ?? 0, draft: draft)
      guard !state.scheduled else { return false }
      state.scheduled = true
      return true
    }
    if schedule { queue.asyncAfter(deadline: .now() + delay) { self.write() } }
  }

  /// Writes what is waiting now, as before the app is suspended, and tries again what could not be
  /// written while the phone was locked.
  public func flush() {
    queue.async { self.write() }
  }

  /// Deletes every draft of the host, and what was still waiting to be written. New session's
  /// keeps its text without the host's attachments.
  public func remove(host hostId: String) {
    let newSession = newSessionFile
    state.withLock { state in
      state.generations[hostId, default: 0] += 1
      state.pending = state.pending.filter { $0.key == newSession || $0.value.hostId != hostId }
      if let pending = state.pending[newSession], pending.hostId == hostId {
        state.pending[newSession] = Self.leaving(pending)
      }
    }
    // On the queue, so a write already under way cannot leave a file behind.
    let target = hostFolder(hostId)
    queue.sync {
      if FileManager.default.fileExists(atPath: target.path) {
        do {
          try FileManager.default.removeItem(at: target)
        } catch {
          Logger.drafts.error("Could not delete a host's drafts: \(error.localizedDescription)")
        }
      }
      // A save still waiting writes over the file anyway.
      guard state.withLock({ $0.pending[newSession] == nil }), let saved = readNewSession(), saved.hostId == hostId
      else { return }
      do {
        try write(Self.leaving(Pending(hostId: hostId, generation: 0, draft: saved.draft)), to: newSession)
      } catch {
        Logger.drafts.error(
          "Could not take a host's attachments out of New session's draft: \(error.localizedDescription)")
      }
    }
  }

  /// New session's draft without what it held on its host: the text alone, or nothing.
  private static func leaving(_ pending: Pending) -> Pending {
    let text = pending.draft?.text ?? ""
    return Pending(hostId: nil, generation: 0, draft: text.isEmpty ? nil : SessionDraft(text: text))
  }

  /// Writes what is waiting and returns once it is written, for tests.
  func flushNow() {
    queue.sync { write() }
  }

  private func write() {
    let work = state.withLock { state in
      state.scheduled = false
      defer { state.pending = [:] }
      return state.pending
    }
    for (file, item) in work {
      do {
        try write(item, to: file)
      } catch {
        Logger.drafts.error("Could not write a draft: \(error.localizedDescription)")
        state.withLock { state in
          // Kept for the next write unless a newer save replaced it or the host was removed since;
          // New session's then keeps its text alone.
          guard state.pending[file] == nil else { return }
          let current = item.hostId.map { state.generations[$0, default: 0] == item.generation } ?? true
          if current {
            state.pending[file] = item
          } else if file == newSessionFile {
            state.pending[file] = Self.leaving(item)
          }
        }
      }
    }
  }

  private func write(_ item: Pending, to file: URL) throws {
    let fileManager = FileManager.default
    guard let draft = item.draft else {
      if fileManager.fileExists(atPath: file.path) { try fileManager.removeItem(at: file) }
      return
    }
    let data =
      try file == newSessionFile
      ? JSONEncoder().encode(NewSessionFile(hostId: item.hostId, content: draft))
      : JSONEncoder().encode(File(content: draft))
    try fileManager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    var root = folder
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try root.setResourceValues(values)
    // Unless open, so a write in the background after the phone locks still lands.
    try data.write(to: file, options: [.atomic, .completeFileProtectionUnlessOpen])
  }

  private func hostFolder(_ hostId: String) -> URL {
    folder.appending(path: Self.fileName(hostId), directoryHint: .isDirectory)
  }

  private func draftFile(_ sessionId: String, on hostId: String) -> URL {
    hostFolder(hostId).appending(path: "\(Self.fileName(sessionId)).json")
  }

  private var newSessionFile: URL { folder.appending(path: "new-session.json") }

  private func readNewSession() -> (draft: SessionDraft, hostId: String?)? {
    // Missing, or unreadable while the phone is locked.
    guard let data = try? Data(contentsOf: newSessionFile) else { return nil }
    do {
      let saved = try JSONValue(parsing: data).decode(as: NewSessionFile.self)
      return saved.version == 1 ? (saved.content, saved.hostId) : nil
    } catch {
      Logger.drafts.error("New session's saved draft is invalid: \(error.localizedDescription)")
      return nil
    }
  }

  /// Ids come from the host, so they name no file directly.
  private static func fileName(_ id: String) -> String {
    SHA256.hash(data: Data(id.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
  }
}

extension Logger {
  static let drafts = Logger(subsystem: "sh.kettu.ios", category: "drafts")
}
