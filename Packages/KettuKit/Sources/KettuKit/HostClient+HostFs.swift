import Foundation

// Control Lane raw file reads (`file.read`), live ZIP directory/multi-file archives (`file.archive`),
// and host-wide filesystem browsing/editing (`fs.*`).

/// `file.read`: arbitrary file byte-range slice returned over Control Lane.
public enum RawFileRead: Hashable, Sendable {
  case granted(name: String, size: Int, offset: Int, length: Int, bytes: Data)
  case notFound
  case isDirectory
  case forbidden
  case unsupported(kind: String)

  init(json: JSONValue) throws {
    let kind = json["kind"]?.stringValue ?? ""
    switch kind {
    case "granted":
      guard let bytes = json["bytes"]?.bytesValue else {
        throw HostRequestError(code: "internal", message: t("The host sent a malformed answer."))
      }
      self = .granted(
        name: json["name"]?.stringValue ?? "download",
        size: json["size"]?.intValue ?? bytes.count,
        offset: json["offset"]?.intValue ?? 0,
        length: json["length"]?.intValue ?? bytes.count,
        bytes: bytes)
    case "not_found": self = .notFound
    case "is_directory": self = .isDirectory
    case "forbidden": self = .forbidden
    default: self = .unsupported(kind: kind)
    }
  }
}

/// `file.archive`: live-streamed ZIP archive returned over Control Lane.
public enum FileArchiveResult: Hashable, Sendable {
  case granted(name: String, fileCount: Int, totalBytes: Int, bytes: Data)
  case notFound
  case forbidden
  case unsupported(kind: String)

  init(json: JSONValue) throws {
    let kind = json["kind"]?.stringValue ?? ""
    switch kind {
    case "granted":
      guard let bytes = json["bytes"]?.bytesValue else {
        throw HostRequestError(code: "internal", message: t("The host sent a malformed answer."))
      }
      self = .granted(
        name: json["name"]?.stringValue ?? "archive.zip",
        fileCount: json["fileCount"]?.intValue ?? 0,
        totalBytes: json["totalBytes"]?.intValue ?? bytes.count,
        bytes: bytes)
    case "not_found": self = .notFound
    case "forbidden": self = .forbidden
    default: self = .unsupported(kind: kind)
    }
  }
}

/// Quick-access filesystem root returned by `fs.roots`.
public struct HostFsRoot: Codable, Hashable, Sendable, Identifiable {
  public var label: String
  public var path: String
  public var kind: String
  public var id: String { path }

  public init(label: String, path: String, kind: String) {
    self.label = label
    self.path = path
    self.kind = kind
  }
}

public struct HostFsRootsResult: Codable, Hashable, Sendable {
  public var home: String
  public var sep: String
  public var roots: [HostFsRoot]

  public init(home: String, sep: String, roots: [HostFsRoot]) {
    self.home = home
    self.sep = sep
    self.roots = roots
  }
}

/// One entry inside a host-wide directory listing (`fs.listDir`).
public struct HostFsEntry: Codable, Hashable, Sendable, Identifiable {
  public var name: String
  public var path: String
  /// `"file"`, `"dir"`, or `"symlink"`.
  public var kind: String
  public var targetKind: String?
  public var size: Int
  public var mtimeMs: Double
  public var hidden: Bool
  public var readable: Bool
  public var writable: Bool

  public var id: String { path }
  public var isDirectory: Bool { kind == "dir" || (kind == "symlink" && targetKind == "dir") }

  public init(
    name: String, path: String, kind: String, targetKind: String? = nil, size: Int = 0,
    mtimeMs: Double = 0, hidden: Bool = false, readable: Bool = true, writable: Bool = true
  ) {
    self.name = name
    self.path = path
    self.kind = kind
    self.targetKind = targetKind
    self.size = size
    self.mtimeMs = mtimeMs
    self.hidden = hidden
    self.readable = readable
    self.writable = writable
  }
}

public struct HostFsListDirResult: Codable, Hashable, Sendable {
  public var path: String
  public var parent: String?
  public var entries: [HostFsEntry]
  public var truncated: Bool

  public init(path: String, parent: String?, entries: [HostFsEntry], truncated: Bool) {
    self.path = path
    self.parent = parent
    self.entries = entries
    self.truncated = truncated
  }
}

public struct HostFsWriteResult: Codable, Hashable, Sendable {
  public var version: String
  public var size: Int

  public init(version: String, size: Int) {
    self.version = version
    self.size = size
  }
}

extension HostClient {
  /// Reads a byte slice of any file on the host via `file.read` (Control Lane).
  public func readRawFile(
    path: String, projectPath: String? = nil, offset: Int? = nil, length: Int? = nil
  ) async throws -> RawFileRead {
    var params: JSONObject = ["path": .string(path)]
    if let projectPath { params["projectPath"] = .string(projectPath) }
    if let offset { params["offset"] = .int(offset) }
    if let length { params["length"] = .int(length) }
    return try RawFileRead(json: try await channel.request("file.read", .object(params)))
  }

  /// Downloads an entire file to a temporary local URL by chunked `file.read` calls, with progress.
  public func downloadFileToTemp(
    path: String, projectPath: String? = nil, chunkSize: Int = 2 * 1024 * 1024,
    onProgress: (@Sendable (_ received: Int, _ total: Int) -> Void)? = nil
  ) async throws -> (url: URL, name: String, size: Int) {
    let first = try await readRawFile(path: path, projectPath: projectPath, offset: 0, length: chunkSize)
    guard case .granted(let name, let totalSize, _, _, let firstBytes) = first else {
      switch first {
      case .notFound: throw HostRequestError(code: "not_found", message: t("File not found on the host."))
      case .isDirectory: throw HostRequestError(code: "invalid_params", message: t("That path is a folder."))
      case .forbidden: throw HostRequestError(code: "forbidden", message: t("Access to this file was refused."))
      case .unsupported(let kind):
        throw HostRequestError(code: "unsupported", message: "Unsupported file read result: \(kind)")
      case .granted: fatalError()
      }
    }
    let safeName = name.isEmpty ? FilePath.name(path) : name
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "kettu-dl-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let fileURL = folder.appending(path: safeName)
    FileManager.default.createFile(atPath: fileURL.path, contents: nil)
    let handle = try FileHandle(forWritingTo: fileURL)
    defer { try? handle.close() }
    if !firstBytes.isEmpty { try handle.write(contentsOf: firstBytes) }
    var received = firstBytes.count
    onProgress?(received, totalSize)
    while received < totalSize {
      try Task.checkCancellation()
      let next = try await readRawFile(path: path, projectPath: projectPath, offset: received, length: chunkSize)
      guard case .granted(_, _, _, let got, let bytes) = next, got > 0 else { break }
      try handle.write(contentsOf: bytes)
      received += got
      onProgress?(received, totalSize)
    }
    return (fileURL, safeName, totalSize)
  }

  /// Requests a live-streamed ZIP archive of one or more host paths via `file.archive`.
  public func archiveFiles(
    paths: [String], projectPath: String? = nil, name: String? = nil
  ) async throws -> FileArchiveResult {
    var params: JSONObject = ["paths": .array(paths.map(JSONValue.string))]
    if let projectPath { params["projectPath"] = .string(projectPath) }
    if let name { params["name"] = .string(name) }
    return try FileArchiveResult(json: try await channel.request("file.archive", .object(params)))
  }

  // MARK: Host-wide filesystem (`fs.*`)

  public func fsRoots() async throws -> HostFsRootsResult {
    try await call("fs.roots")
  }

  public func fsListDir(
    path: String, includeHidden: Bool = false, limit: Int? = nil
  ) async throws -> HostFsListDirResult {
    var params: JSONObject = ["path": .string(path), "includeHidden": .bool(includeHidden)]
    if let limit { params["limit"] = .int(limit) }
    return try await call("fs.listDir", .object(params))
  }

  public func fsRead(path: String, asText: Bool = false) async throws -> FileContent {
    var params: JSONObject = ["path": .string(path)]
    if asText { params["asText"] = .bool(true) }
    return try await call("fs.read", .object(params))
  }

  public func fsWrite(path: String, text: String, version: String? = nil) async throws -> HostFsWriteResult {
    var params: JSONObject = ["path": .string(path), "text": .string(text)]
    if let version { params["version"] = .string(version) }
    return try await call("fs.write", .object(params))
  }

  public func fsMkdir(path: String) async throws {
    try await send("fs.mkdir", ["path": .string(path)])
  }

  public func fsRename(from: String, to: String) async throws {
    try await send("fs.rename", ["from": .string(from), "to": .string(to)])
  }

  public func fsDelete(paths: [String], permanently: Bool = false) async throws {
    try await send(
      "fs.delete",
      ["paths": .array(paths.map(JSONValue.string)), "permanently": .bool(permanently)])
  }
}
