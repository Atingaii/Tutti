import Foundation

// What Kettu's own files take on a host, and clearing the part that comes back by itself, from
// hosts that say `storage` in their details.

/// One kind of Kettu's files on a host.
public struct StorageCategory: Codable, Hashable, Sendable, Identifiable {
  public enum Kind: Hashable, Sendable {
    /// The sessions themselves, which clearing never touches.
    case sessions
    case logs, caches, updates, searchIndex
    case other(String)

    init(id: String) {
      self =
        switch id {
        case "threads": .sessions
        case "rotatedLogs": .logs
        case "caches": .caches
        case "staleUpdates": .updates
        case "searchIndex": .searchIndex
        default: .other(id)
        }
    }
  }

  public var id: String
  public var bytes: Double
  public var fileCount: Int
  /// The user's own data, never cleared.
  public var protected: Bool
  public var cleanable: Bool
  /// Clearing it packs it again rather than emptying it.
  public var rebuilds: Bool?

  public var kind: Kind { Kind(id: id) }
}

/// Every kind of Kettu's files on a host, as of `scannedAt`.
public struct StorageScan: Codable, Hashable, Sendable {
  public var scannedAt: Double
  public var totalBytes: Double
  public var cleanableBytes: Double
  public var categories: [StorageCategory]

  /// What clearing asks for: every kind that may go and holds something.
  public var cleanable: [String] { categories.filter { $0.cleanable && !$0.protected && $0.bytes > 0 }.map(\.id) }
}

/// What a cleanup did, with the scan taken after it.
public struct StorageCleanup: Codable, Hashable, Sendable {
  public struct Item: Codable, Hashable, Sendable {
    public var id: String
    public var ok: Bool
    public var error: String?
  }

  public var freedBytes: Double
  public var items: [Item]
  public var scan: StorageScan
}

extension HostClient {
  /// Measures Kettu's files on the host.
  public func scanStorage() async throws -> StorageScan { try await call("storage.scan") }

  /// Clears the kinds named, only ones a scan calls cleanable.
  public func cleanStorage(_ categories: [String]) async throws -> StorageCleanup {
    try await call("storage.clean", ["categories": .array(categories.map(JSONValue.string))])
  }
}
