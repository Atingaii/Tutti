import Foundation

/// Copies this device keeps of what its computers hold, measured and cleared as one: whole folders,
/// and the files directly in a folder whose names start with a prefix. Clearing them leaves
/// everything else where it is; the app saves them again as it reads from its computers.
public struct KeptCopies: Sendable {
  /// The files directly in `folder` whose names start with `prefix`.
  public struct Files: Hashable, Sendable {
    public var folder: URL
    public var prefix: String

    public init(in folder: URL, prefix: String) {
      self.folder = folder
      self.prefix = prefix
    }
  }

  public var folders: [URL]
  public var files: [Files]

  public init(folders: [URL] = [], files: [Files] = []) {
    self.folders = folders
    self.files = files
  }

  /// The bytes its files take; 0 for what is not there.
  public func size() -> Int64 {
    items().reduce(0) { $0 + Self.size(of: $1) }
  }

  /// Deletes every folder and file it names, and nothing else.
  public func clear() throws {
    for item in items() {
      try FileManager.default.removeItem(at: item)
    }
  }

  private func items() -> [URL] {
    let manager = FileManager.default
    var found = folders.filter { manager.fileExists(atPath: $0.path) }
    for part in files where !part.prefix.isEmpty {
      let names = (try? manager.contentsOfDirectory(at: part.folder, includingPropertiesForKeys: nil)) ?? []
      found += names.filter { $0.lastPathComponent.hasPrefix(part.prefix) }
    }
    return found
  }

  private static func size(of item: URL) -> Int64 {
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
    func bytes(_ url: URL) -> Int64 {
      guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { return 0 }
      return Int64(values.fileSize ?? 0)
    }
    guard
      let walk = FileManager.default.enumerator(
        at: item, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, _ in true })
    else { return bytes(item) }
    var total = bytes(item)
    for case let url as URL in walk { total += bytes(url) }
    return total
  }
}
