import Foundation

/// A screen's watch on a project's repository. Reading the status has the host send `git.changed`
/// for the project on this connection until `stop()`, which is how an agent's edits arrive. The
/// host forgets the watch when the connection is made again and never sees an edit made outside
/// an agent, so the status is read again after a reconnect and back in the foreground, as the
/// desktop reads it again on window focus.
public struct GitWatch: Sendable {
  public let projectPath: String
  /// Keeps this watch apart from another screen's on the same project.
  public let watcher: String?
  private let client: HostClient

  public init(client: HostClient, projectPath: String, watcher: String? = nil) {
    self.client = client
    self.projectPath = projectPath
    self.watcher = watcher
  }

  /// Reads the status, and watches the project on this connection.
  public func status() async throws -> GitStatus {
    try await client.gitStatus(projectPath, watcher: watcher)
  }

  /// The status to show after `update`, or nil when it changes nothing here: the one a
  /// `git.changed` for the project carries, or the one read again after a reconnect or back in
  /// the foreground.
  public func status(after update: HostUpdate) async throws -> GitStatus? {
    switch update {
    case .event(let json):
      guard case .changed(let status)? = GitEvent(json: json), status.projectPath == projectPath else { return nil }
      return status
    case .connected, .foreground:
      return try await status()
    case .resumed:
      return nil
    }
  }

  public func stop() async throws {
    try await client.gitUnwatch(projectPath, watcher: watcher)
  }
}
