import Foundation
import Synchronization

extension HostClient {
  public func files(_ projectPath: String) async throws -> FileList {
    try await call("files.list", ["projectPath": .string(projectPath)])
  }

  /// Lists a folder's direct files and subfolders (used to lazily expand git-ignored folders).
  public func listFolder(_ projectPath: String, path: String) async throws -> FolderList {
    try await call("files.listFolder", ["projectPath": .string(projectPath), "path": .string(path)])
  }

  public func readFile(_ projectPath: String, path: String) async throws -> FileContent {
    try await call("files.read", ["projectPath": .string(projectPath), "path": .string(path)])
  }

  /// Lines that hold the query, literally and ignoring case.
  public func searchFiles(_ projectPath: String, query: String) async throws -> FileSearch {
    try await call("files.search", ["projectPath": .string(projectPath), "query": .string(query)])
  }

  /// A media file, or `length` bytes of it from `offset`, as `media.open` names it: relative to
  /// the project, or a path the session's thread names. Without a session only a file in the
  /// project is read, as the Files screen finds one. Each read is checked again on the host.
  public func readMedia(
    projectPath: String, path: String, sessionId: String? = nil, offset: Int? = nil, length: Int? = nil
  ) async throws -> MediaRead {
    var params: JSONObject = ["projectPath": .string(projectPath), "path": .string(path)]
    if let sessionId { params["sessionId"] = .string(sessionId) }
    if let offset { params["offset"] = .int(offset) }
    if let length { params["length"] = .int(length) }
    return try MediaRead(json: try await channel.request("media.read", .object(params)))
  }

  /// Queries `media.read` across ordered path candidates (`MediaReferences.readCandidates(for:)`)
  /// so out-of-project files match the host's thread-mention check regardless of percent-encoding.
  public func readMediaWithFallback(
    projectPath: String, path: String, sessionId: String? = nil, offset: Int? = nil, length: Int? = nil
  ) async throws -> MediaRead {
    try await readMediaResolvingFallback(
      projectPath: projectPath, path: path, sessionId: sessionId, offset: offset, length: length
    ).read
  }

  /// 按 `MediaReferences.readCandidates(for:)` 顺序探测 `media.read`，并返回命中的候选路径以便分片读取复用。
  public func readMediaResolvingFallback(
    projectPath: String, path: String, sessionId: String? = nil, offset: Int? = nil, length: Int? = nil
  ) async throws -> (read: MediaRead, resolvedPath: String?) {
    let candidates = MediaReferences.readCandidates(for: path)
    var bestFailure: MediaRead = .notFound
    for (index, candidate) in candidates.enumerated() {
      let read = try await readMedia(
        projectPath: projectPath, path: candidate, sessionId: sessionId, offset: offset, length: length)
      switch read {
      case .granted:
        return (read, candidate)
      case .notFound:
        // Prefer reporting `notFound` over `forbidden` when any candidate was authorized.
        bestFailure = .notFound
      case .forbidden:
        if index == 0 { bestFailure = .forbidden }
      default:
        return (read, nil)
      }
    }
    return (bestFailure, nil)
  }

  // Changing files. Paths are relative to the project; a path with `/` in `rename` moves it.

  /// Writes UTF-8 text to an existing project file. When `version` is non-nil, the host checks
  /// the file's SHA-256 first and fails with `conflict` if another actor changed it since read;
  /// `nil` overwrites regardless. Hosts before 0.1.6 throw `unknown_method`.
  public func writeFile(
    _ projectPath: String, path: String, text: String, version: String?
  ) async throws -> FileWritten {
    try await call(
      "files.write",
      [
        "projectPath": .string(projectPath),
        "path": .string(path),
        "text": .string(text),
        "version": version.map(JSONValue.string) ?? .null,
      ])
  }

  /// A new empty file or folder; the folders above it are made when missing, and one already
  /// there is never replaced. Hosts before 0.1.6 throw `unknown_method`.
  public func createFile(_ projectPath: String, path: String, folder: Bool) async throws {
    try await send(
      "files.create",
      ["projectPath": .string(projectPath), "path": .string(path), "kind": .string(folder ? "folder" : "file")])
  }

  /// Renames or moves a file or folder; `conflict` when something is at `to` already. Hosts
  /// before 0.1.6 throw `unknown_method`.
  public func renameFile(_ projectPath: String, from: String, to: String) async throws {
    try await send("files.rename", ["projectPath": .string(projectPath), "from": .string(from), "to": .string(to)])
  }

  /// Copies each into `folder` (empty for the project's), naming a copy `name copy.ext` when its
  /// name is taken; the copies' paths, in order. Hosts before 0.1.6 throw `unknown_method`.
  public func copyFiles(_ projectPath: String, paths: [String], folder: String) async throws -> [String] {
    try await call(
      "files.copy",
      [
        "projectPath": .string(projectPath), "paths": .array(paths.map(JSONValue.string)),
        "folder": .string(folder),
      ])
  }

  /// To the system's trash, or for good with `permanently`; what is gone already is skipped.
  /// `unavailable` when the host has no trash to put them in. Hosts before 0.1.6 throw
  /// `unknown_method`.
  public func deleteFiles(_ projectPath: String, paths: [String], permanently: Bool = false) async throws {
    var params: JSONObject = ["projectPath": .string(projectPath), "paths": .array(paths.map(JSONValue.string))]
    if permanently { params["permanently"] = .bool(true) }
    try await send("files.delete", .object(params))
  }
}

/// The saved file's new SHA-256 version and byte length returned by `files.write`.
public struct FileWritten: Codable, Hashable, Sendable {
  public var version: String
  public var size: Int

  public init(version: String, size: Int) {
    self.version = version
    self.size = size
  }
}

/// Byte limits matching `src/shared/files.ts` for inline editing.
public enum FileWriteLimits {
  public static let textBytes = 1024 * 1024
  public static let htmlBytes = 10_000_000

  public static func limit(for path: String) -> Int {
    let lower = path.lowercased()
    if lower.hasSuffix(".html") || lower.hasSuffix(".htm") {
      return htmlBytes
    }
    return textBytes
  }
}

extension HostRequestError {
  /// True when `files.write`, `files.create`, or `files.rename` rejected due to version or name conflict.
  public var isFileConflict: Bool { code == "conflict" }

  /// True when `files.delete` could not move to system Trash and requires permanent deletion confirmation.
  public var isTrashUnavailable: Bool { code == "unavailable" }
}
