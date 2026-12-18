import Foundation
import os

/// Something shared to Kettu from another app, waiting for the app to put it in a draft.
public struct PendingShare: Codable, Hashable, Sendable, Identifiable {
  public enum Destination: Codable, Hashable, Sendable {
    case session(hostId: String, sessionId: String)
    /// New session on the host, in the project, with the agent when one was picked.
    case newSession(hostId: String, projectPath: String, agentId: String? = nil)

    public var hostId: String {
      switch self {
      case .session(let hostId, _), .newSession(let hostId, _, _): hostId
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
}

/// The shares waiting in a folder, one folder each with its record and its files. A share is put
/// together in a hidden folder and then renamed into place, so the app never reads half of one.
public struct PendingShareStore: Sendable {
  public let folder: URL

  private static let record = "share.json"
  /// The extension is ended seconds after it is dismissed, so an older hidden folder is leftovers.
  private static let staleAfter: TimeInterval = 3600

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
      let data = try JSONEncoder().encode(share)
      try data.write(to: staging.appending(path: Self.record), options: .completeFileProtectionUnlessOpen)
      try manager.moveItem(at: staging, to: folder.appending(path: share.id.uuidString))
    } catch {
      try? manager.removeItem(at: staging)
      throw error
    }
  }

  /// The shares waiting, the oldest first. What the extension left unfinished and shares this
  /// version cannot read are removed.
  public func pending(now: Date = .now) -> [PendingShare] {
    let manager = FileManager.default
    guard let entries = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])
    else { return [] }
    var shares: [PendingShare] = []
    for entry in entries {
      if entry.lastPathComponent.hasPrefix(".") {
        let created = (try? entry.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? now
        if now.timeIntervalSince(created) > Self.staleAfter { try? manager.removeItem(at: entry) }
        continue
      }
      do {
        let data = try Data(contentsOf: entry.appending(path: Self.record))
        shares.append(try JSONDecoder().decode(PendingShare.self, from: data))
      } catch {
        Logger.appGroup.error("Dropped a share that cannot be read: \(error.localizedDescription)")
        try? manager.removeItem(at: entry)
      }
    }
    return shares.sorted { $0.sharedAt < $1.sharedAt }
  }

  /// Takes a share out of the store. Its files move into `directory`, and their new places are
  /// returned in the order of `share.files`.
  public func take(_ share: PendingShare, into directory: URL) throws -> [URL] {
    let manager = FileManager.default
    let moved = directory.appending(path: share.id.uuidString)
    try manager.createDirectory(at: directory, withIntermediateDirectories: true)
    try? manager.removeItem(at: moved)
    try manager.moveItem(at: folder.appending(path: share.id.uuidString), to: moved)
    try? manager.removeItem(at: moved.appending(path: Self.record))
    return share.files.enumerated().map { index, file in
      moved.appending(path: String(index)).appending(path: file.name)
    }
  }

  /// Removes a share and its files, as when its host is gone.
  public func remove(_ share: PendingShare) {
    try? FileManager.default.removeItem(at: folder.appending(path: share.id.uuidString))
  }
}
