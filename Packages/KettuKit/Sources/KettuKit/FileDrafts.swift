import Foundation
import Synchronization

/// A project file's text as the editor held it and had not saved, with the version of the file the
/// edits started from, so saving them over a newer one is still a conflict.
public struct FileDraft: Codable, Hashable, Sendable {
  public var text: String
  public var version: String?

  public init(text: String, version: String?) {
    self.text = text
    self.version = version
  }
}

/// One host's unsaved file edits, so an editor the system takes down gets them back. They are kept
/// with the sessions' drafts in `DraftStore`; those of a file that may hold secrets stay in memory.
public final class FileDrafts: Sendable {
  private let memory = Mutex<[String: FileDraft]>([:])

  public init() {}

  public func draft(_ path: String, in projectPath: String, on hostId: String, store: DraftStore?) -> FileDraft? {
    let key = Self.key(path, in: projectPath)
    if let store, !Self.holdsSecrets(path) {
      guard let saved = store.draft(key, on: hostId) else { return nil }
      return try? JSONDecoder().decode(FileDraft.self, from: Data(saved.text.utf8))
    }
    return memory.withLock { $0[key] }
  }

  /// The draft to bring back over `current`, the file as it was just read. One the file already
  /// holds, as after the same change was made elsewhere, is dropped.
  public func unsaved(
    _ path: String, in projectPath: String, on hostId: String, current: String, store: DraftStore?
  ) -> FileDraft? {
    guard let kept = draft(path, in: projectPath, on: hostId, store: store) else { return nil }
    guard kept.text == current else { return kept }
    remove(path, in: projectPath, on: hostId, store: store)
    return nil
  }

  /// Keeps the editor's text while it differs from the saved one, and nothing once it does not.
  public func keep(
    _ draft: FileDraft, saved: String, path: String, in projectPath: String, on hostId: String, store: DraftStore?
  ) {
    put(draft.text == saved ? nil : draft, path: path, in: projectPath, on: hostId, store: store)
  }

  /// Drops the draft, as when the user discards the edits.
  public func remove(_ path: String, in projectPath: String, on hostId: String, store: DraftStore?) {
    put(nil, path: path, in: projectPath, on: hostId, store: store)
  }

  /// `sent` is now the file, at `version`. Text typed while it was on its way stays a draft of that
  /// version; this holds even when the editor that sent it is gone.
  public func saved(
    _ sent: String, version: String?, path: String, in projectPath: String, on hostId: String, store: DraftStore?
  ) {
    guard var kept = draft(path, in: projectPath, on: hostId, store: store) else { return }
    kept.version = version
    keep(kept, saved: sent, path: path, in: projectPath, on: hostId, store: store)
  }

  /// Forgets what is held in memory, as once the host is removed.
  public func removeAll() {
    memory.withLock { $0 = [:] }
  }

  private func put(_ draft: FileDraft?, path: String, in projectPath: String, on hostId: String, store: DraftStore?) {
    let key = Self.key(path, in: projectPath)
    guard let store, !Self.holdsSecrets(path) else {
      memory.withLock { $0[key] = draft }
      return
    }
    guard let draft, let data = try? JSONEncoder().encode(draft) else {
      store.remove(key, on: hostId)
      return
    }
    // The editor already waits for a pause in typing, and one being taken down has no time left.
    store.save(SessionDraft(text: String(decoding: data, as: UTF8.self)), for: key, on: hostId, immediate: true)
  }

  /// No session id holds a line break, so a file's draft cannot take a session's place.
  private static func key(_ path: String, in projectPath: String) -> String {
    "file\n\(projectPath)\n\(path)"
  }

  /// Whether the file is of a kind that commonly holds keys or passwords, judged by its path.
  public static func holdsSecrets(_ path: String) -> Bool {
    let parts = path.lowercased().split(whereSeparator: { $0 == "/" || $0 == "\\" }).map(String.init)
    guard let name = parts.last else { return false }
    if parts.dropLast().contains(where: { [".ssh", ".aws", ".gnupg", ".kube", "secrets"].contains($0) }) {
      return true
    }
    if name == ".env" || name.hasPrefix(".env.") || name.hasSuffix(".env") { return true }
    if [".envrc", ".netrc", ".npmrc", ".pypirc", ".pgpass", ".git-credentials", "kubeconfig"].contains(name) {
      return true
    }
    if ["id_rsa", "id_dsa", "id_ecdsa", "id_ed25519"].contains(name) { return true }
    let words = ["secret", "credential", "password", "token"]
    let dataKinds = [".json", ".yaml", ".yml", ".toml", ".ini", ".txt", ".properties", ".xml", ".env"]
    if words.contains(where: name.contains), dataKinds.contains(where: name.hasSuffix) || !name.contains(".") {
      return true
    }
    return [".pem", ".key", ".p12", ".pfx", ".keystore", ".jks", ".mobileprovision", ".tfvars"]
      .contains(where: name.hasSuffix)
  }
}
