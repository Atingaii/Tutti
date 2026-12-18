import Foundation

/// A host the device can reach, as the device keeps it in its host list.
public struct HostInfo: Hashable, Sendable, Identifiable, Codable {
  public enum Kind: String, Sendable, Codable {
    case laptop, desktop, server
  }

  public var id: String
  public var name: String
  public var kind: Kind
  /// The teammate who shares it; nil for the user's own host.
  public var sharedBy: String?
  /// The host's system and Kettu version as it last said, such as "macOS 26.1" and "0.1.0".
  public var system: String?
  public var version: String?
  /// The origin of the relay its owner runs, when it is reached through one rather than the
  /// Kettu relay; it needs no Kettu account then.
  public var ownRelay: String?

  public init(
    id: String, name: String, kind: Kind, sharedBy: String? = nil, system: String? = nil, version: String? = nil,
    ownRelay: String? = nil
  ) {
    self.id = id
    self.name = name
    self.kind = kind
    self.sharedBy = sharedBy
    self.system = system
    self.version = version
    self.ownRelay = ownRelay
  }
}
