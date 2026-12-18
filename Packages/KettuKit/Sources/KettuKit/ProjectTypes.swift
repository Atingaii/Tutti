import Foundation

// A host's projects as the host's `projects.*`, `git.branches` and `agents.listSessions` methods
// read and write them. Times are milliseconds since 1970.

/// Result returned by `projects.addRepository` when registering a Git repository inside a project.
public struct ProjectAddRepositoryResult: Codable, Hashable, Sendable {
  public var project: Project
  public var repositoryPath: String
  public var alreadyPresent: Bool

  public init(project: Project, repositoryPath: String, alreadyPresent: Bool) {
    self.project = project
    self.repositoryPath = repositoryPath
    self.alreadyPresent = alreadyPresent
  }
}

/// How a project names and prepares the worktrees of its new sessions.
public struct ProjectWorktreeSettings: Codable, Hashable, Sendable {
  public static let defaultTemplate = "kettu/{slug}"

  /// The branch name, with `{slug}`, `{type}` and `{issue}` filled in.
  public var branchTemplate: String
  /// Paths relative to the project copied into each new worktree, besides its `.worktreeinclude`.
  public var copy: [String]
  /// The command run in each new worktree; nil runs none.
  public var setup: String?
  /// The first message waits for the files and the command.
  public var waitForSetup: Bool

  public init(branchTemplate: String, copy: [String], setup: String?, waitForSetup: Bool) {
    self.branchTemplate = branchTemplate
    self.copy = copy
    self.setup = setup
    self.waitForSetup = waitForSetup
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(branchTemplate, forKey: .branchTemplate)
    try container.encode(copy, forKey: .copy)
    // The host takes null for no command, never a missing key.
    try container.encode(setup, forKey: .setup)
    try container.encode(waitForSetup, forKey: .waitForSetup)
  }
}

/// A local branch, as the branch list names it.
public struct BranchInfo: Codable, Hashable, Sendable {
  public var name: String
  /// Its tip's commit, or nil on an unborn branch.
  public var oid: String?
  public var committedAt: Double?
  public var current: Bool
  /// The folder of another worktree that has it checked out.
  public var worktree: String?
}

/// A remote-tracking branch, such as `origin/main`.
public struct RemoteBranchInfo: Codable, Hashable, Sendable {
  public var name: String
  public var oid: String
  public var committedAt: Double?
}

/// A project's branches, the most recently committed first, and its remotes.
public struct BranchList: Codable, Hashable, Sendable {
  public var branches: [BranchInfo]
  /// Without `<remote>/HEAD`.
  public var remoteBranches: [RemoteBranchInfo]
  public var remotes: [GitStatus.Remote]
}

/// A session an agent already has for a folder, such as one started in a terminal.
public struct ImportableSession: Codable, Hashable, Sendable, Identifiable {
  public var acpSessionId: String
  public var title: String?
  /// An ISO 8601 date, as the agent wrote it.
  public var updatedAt: String?
  /// Already in Kettu's list.
  public var imported: Bool
  /// Its prompt cache as its last request left it, for a Claude Code session used in the last
  /// hour; nil otherwise and from hosts before 0.1.6.
  public var cache: PromptCache?
  /// A Claude Code process outside Kettu, such as a terminal, still has it open: it is imported
  /// only as a fork, or once that process exits.
  public var held: Bool?

  public var id: String { acpSessionId }

  /// When it last changed, in milliseconds since 1970.
  public var updatedTime: Double? {
    guard let updatedAt else { return nil }
    let full = ISO8601DateFormatter()
    full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let plain = ISO8601DateFormatter()
    guard let date = full.date(from: updatedAt) ?? plain.date(from: updatedAt) else { return nil }
    return date.timeIntervalSince1970 * 1000
  }
}

/// A page of an agent's sessions for a folder; `nextCursor` reads the next.
public struct ImportableSessions: Codable, Hashable, Sendable {
  public var sessions: [ImportableSession]
  public var nextCursor: String?
}

/// The new worktree a session works in: cut from `base`, on `branch`, which the host names from
/// the first message when nil.
public struct NewWorktree: Hashable, Sendable {
  public var base: String
  public var branch: String?

  public init(base: String, branch: String?) {
    self.base = base
    self.branch = branch
  }

  var json: JSONValue {
    var object: JSONObject = ["base": .string(base)]
    if let branch { object["branch"] = .string(branch) }
    return .object(object)
  }
}

/// A worktree's branch name as the host checks it: the project's template filled in, and Git's
/// rules for a new branch, so New session tells what the host will refuse before the send.
public enum BranchName {
  public static let maxLength = 100

  /// Whether Git takes it as a new branch's name.
  public static func isValid(_ name: String) -> Bool { problem(name) == nil }

  /// Why `git check-ref-format --branch` would refuse it, or a leading `-`, or more than 100
  /// characters; nil when it is usable.
  public static func problem(_ name: String) -> String? {
    if name.isEmpty { return "it is empty" }
    if name.utf16.count > maxLength { return "it is longer than \(maxLength) characters" }
    if name.hasPrefix("-") { return "it starts with \"-\"" }
    if name == "@" || name == "HEAD" { return "it is reserved" }
    let special = Set("~^:?*[\\")
    if name.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value == 0x7F })
      || name.contains(where: special.contains)
    {
      return "it has a space, a control or a special character"
    }
    if name.contains("..") { return "it has \"..\"" }
    if name.contains("@{") { return "it has \"@{\"" }
    if name.hasPrefix("/") || name.hasSuffix("/") || name.contains("//") { return "it has an empty path component" }
    if name.hasSuffix(".") { return "it ends with \".\"" }
    for component in name.split(separator: "/", omittingEmptySubsequences: false) {
      if component.hasPrefix(".") { return "a path component starts with \".\"" }
      if component.hasSuffix(".lock") { return "a path component ends with \".lock\"" }
    }
    return nil
  }

  /// The template's text around the `{slug}` the user writes; a template without `{slug}` leaves
  /// the whole name to the user. An empty template is the default one.
  public static func frame(_ template: String) -> (before: String, after: String) {
    let filled = fill(template, slug: "\u{0}")
    let parts = filled.components(separatedBy: "\u{0}")
    guard parts.count >= 2 else { return ("", "") }
    return (parts[0], parts.dropFirst().joined())
  }

  /// The branch the user named: the slug in the template's frame, or nil when Kettu names it.
  public static func named(slug: String?, template: String) -> String? {
    guard let slug, !slug.isEmpty else { return nil }
    let frame = frame(template)
    return frame.before + slug + frame.after
  }

  /// Fills `{slug}`, `{type}` as `feat` and drops `{issue}` with one dash beside it.
  private static func fill(_ template: String, slug: String) -> String {
    var filled =
      template.trimmingCharacters(in: .whitespaces).isEmpty ? ProjectWorktreeSettings.defaultTemplate : template
    for issue in ["{issue}-", "-{issue}", "{issue}"] { filled = filled.replacingOccurrences(of: issue, with: "") }
    return filled.replacingOccurrences(of: "{slug}", with: slug).replacingOccurrences(of: "{type}", with: "feat")
  }
}
