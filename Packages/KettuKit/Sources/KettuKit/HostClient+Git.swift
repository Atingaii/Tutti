import Foundation

extension HostClient {
  /// The project's repository status; the host keeps it current with `git.changed` until unwatched.
  /// `watcher` keeps one screen's watch apart from another's on the same connection, which hosts
  /// before 0.1.10 ignore.
  public func gitStatus(_ projectPath: String, watcher: String? = nil) async throws -> GitStatus {
    try await call("git.status", Self.watching(projectPath, watcher))
  }

  public func gitUnwatch(_ projectPath: String, watcher: String? = nil) async throws {
    try await send("git.unwatch", Self.watching(projectPath, watcher))
  }

  private static func watching(_ projectPath: String, _ watcher: String?) -> JSONValue {
    var params: JSONObject = ["projectPath": .string(projectPath)]
    if let watcher { params["watcher"] = .string(watcher) }
    return .object(params)
  }

  /// The working tree's uncommitted changes.
  public func gitChanges(_ projectPath: String) async throws -> [ChangedFile] {
    try await call("git.changes", ["projectPath": .string(projectPath)])
  }

  /// A file's change: HEAD against the working tree, or with `ref` that commit against its first
  /// parent.
  public func fileDiff(_ projectPath: String, path: String, oldPath: String?, ref: String? = nil) async throws
    -> FileDiff
  {
    try await call(
      "git.fileDiff",
      [
        "projectPath": .string(projectPath), "path": .string(path), "oldPath": oldPath.map(JSONValue.string) ?? .null,
        "ref": ref.map(JSONValue.string) ?? .null,
      ])
  }

  /// A commit's message, author and the files it changed.
  public func gitCommit(_ projectPath: String, oid: String) async throws -> CommitDetails {
    try await call("git.commit", ["projectPath": .string(projectPath), "oid": .string(oid)])
  }

  /// Any GitHub pull request by its URL, read with the GitHub CLI on the host.
  public func pullRequest(url: String) async throws -> PullRequest {
    try await call("git.pullRequest", ["url": .string(url)])
  }

  /// A GitHub issue by its URL, which is a pull request when the number names one.
  public func issue(url: String) async throws -> IssueLookup {
    try await call("git.issue", ["url": .string(url)])
  }

  /// The picture GitHub's avatar host serves for a login, or nil when it has none.
  public func avatarUrl(login: String) async throws -> String? {
    try await call("git.avatarUrl", ["login": .string(login)])
  }

  /// Replaces the pull requests and issues this connection has on screen, which the host keeps
  /// current with `git.reference` while they are open; none stops it.
  public func watchReferences(_ urls: [String]) async throws {
    try await send("git.watchReferences", ["urls": .array(urls.map(JSONValue.string))])
  }

  /// Whether git and the GitHub CLI are on the host, and gh's sign-in.
  public func gitTools() async throws -> GitTools {
    try await call("git.tools", .null)
  }

  /// The current branch's pull request, or nil when it has none.
  public func currentPullRequest(_ projectPath: String) async throws -> PullRequest? {
    try await call("git.currentPullRequest", ["projectPath": .string(projectPath)])
  }

  /// Fetches from the remote; the status after it.
  public func gitFetch(_ projectPath: String) async throws -> GitStatus {
    try await operation("git.fetch", ["projectPath": .string(projectPath)])
  }

  public func gitPull(_ projectPath: String) async throws -> GitStatus {
    try await operation("git.pull", ["projectPath": .string(projectPath)])
  }

  /// Pushes the branch where `PushTarget` says, publishing it when it has no upstream.
  public func gitPush(_ projectPath: String, remote: String, branch: String) async throws -> GitStatus {
    try await operation(
      "git.push", ["projectPath": .string(projectPath), "remote": .string(remote), "branch": .string(branch)])
  }

  /// Commits these files' working tree changes, paths relative to the repository root, and nothing
  /// else; the status after it.
  public func gitCommitChanges(_ projectPath: String, message: String, paths: [String]) async throws -> GitStatus {
    try await operation(
      "git.commitChanges",
      ["projectPath": .string(projectPath), "message": .string(message), "paths": .array(paths.map(JSONValue.string))])
  }

  /// Opens a pull request for the current branch into `base` with the GitHub CLI on the host.
  public func gitCreatePullRequest(
    _ projectPath: String, title: String, body: String = "", base: String, draft: Bool = false
  ) async throws -> PullRequest {
    try await call(
      "git.createPullRequest",
      [
        "projectPath": .string(projectPath), "title": .string(title), "body": .string(body), "base": .string(base),
        "draft": .bool(draft),
      ])
  }

  /// Puts the files back as HEAD has them; an untracked or added file is removed.
  public func gitDiscard(_ projectPath: String, paths: [String]) async throws -> GitStatus {
    try await operation(
      "git.discardChanges", ["projectPath": .string(projectPath), "paths": .array(paths.map(JSONValue.string))])
  }

  /// Switches to a local branch, or with `create` makes it from HEAD and switches to it.
  public func gitSwitchBranch(_ projectPath: String, branch: String, create: Bool) async throws -> GitStatus {
    try await operation(
      "git.switchBranch", ["projectPath": .string(projectPath), "branch": .string(branch), "create": .bool(create)])
  }

  /// Pushes the branch, which has no upstream yet, to `remote` and tracks it.
  public func gitPublishBranch(_ projectPath: String, remote: String) async throws -> GitStatus {
    try await operation("git.publishBranch", ["projectPath": .string(projectPath), "remote": .string(remote)])
  }

  /// Creates a GitHub repository named `name`, private unless `isPublic`, with the GitHub CLI on
  /// the host, and pushes the branch to it; for a repository without a remote.
  public func gitPublishRepository(_ projectPath: String, name: String, isPublic: Bool) async throws -> GitStatus {
    try await operation(
      "git.publish",
      [
        "projectPath": .string(projectPath), "name": .string(name),
        "visibility": .string(isPublic ? "public" : "private"),
      ])
  }

  private func operation(_ method: String, _ params: JSONValue) async throws -> GitStatus {
    let result = try await channel.request(method, params)
    return try (result["status"] ?? .null).decode()
  }

  /// A commit message for these files' working tree changes, paths as `gitCommitChanges` takes
  /// them, written by the model for lightweight tasks. Hosts before 0.1.10 throw `unknown_method`.
  public func gitCommitMessage(_ projectPath: String, paths: [String]) async throws -> String {
    try await call(
      "git.commitMessage", ["projectPath": .string(projectPath), "paths": .array(paths.map(JSONValue.string))])
  }

  /// A pull request's title and description for the branch against `base`, written by the model
  /// for lightweight tasks. Hosts up to 0.1.16 throw `unknown_method`.
  public func gitPullRequestDraft(_ projectPath: String, base: String) async throws -> PullRequestDraft {
    try await call("git.pullRequestDraft", ["projectPath": .string(projectPath), "base": .string(base)])
  }
}

/// A drafted pull request, before it is created.
public struct PullRequestDraft: Codable, Hashable, Sendable {
  public var title: String
  public var body: String
}
