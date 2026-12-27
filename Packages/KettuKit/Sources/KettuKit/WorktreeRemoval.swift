import Foundation
import Observation

// Removing a worktree without losing what the user was not shown: what it holds as the host reads
// it, the question about it, and what the removal left to get back.

/// A commit the question about a removal lists.
public struct WorktreeCommit: Codable, Hashable, Sendable {
  public var oid: String
  public var subject: String

  public init(oid: String, subject: String) {
    self.oid = oid
    self.subject = subject
  }
}

/// The commits only the folder's own checkout leads to.
public struct WorktreeUnsavedCommits: Codable, Hashable, Sendable {
  /// The other local branch checked out there, which keeps them; nil when no branch does.
  public var branch: String?
  public var count: Int
  /// The newest of them.
  public var commits: [WorktreeCommit]

  public init(branch: String?, count: Int, commits: [WorktreeCommit]) {
    self.branch = branch
    self.count = count
    self.commits = commits
  }
}

/// Commits a removal left no branch for, under a ref of the host's own until `until`.
public struct WorktreeSavedCommits: Codable, Hashable, Sendable {
  public var repo: String
  public var ref: String
  public var count: Int
  /// In ms since 1970.
  public var until: Double

  /// How long the host keeps them, as the desktop says it.
  public static let days = 30
}

/// A repository of a worktree that a removal left on disk, and why.
public struct WorktreeKeptRepository: Codable, Hashable, Sendable {
  public var repo: String
  public var path: String
  public var reason: String
}

/// What one checkout holds: a worktree, or one repository of a worktree with several.
public struct WorktreeState: Codable, Hashable, Sendable {
  /// The folder is there and git lists it as a worktree of the project.
  public var exists: Bool
  public var branchExists: Bool
  /// The branch's tip, or nil without a branch.
  public var head: String?
  /// Changed, staged and untracked files in it.
  public var uncommitted: Int
  /// Commits on the branch that no remote branch has.
  public var unpushed: Int
  /// Every change of the branch is in its base already.
  public var merged: Bool
  /// The commit checked out in the folder; nil when it cannot be read and from older hosts.
  public var checkout: String?
  /// The newest of the branch's commits that are neither pushed nor merged.
  public var commits: [WorktreeCommit]?
  /// The folder has a commit checked out that is not the branch's and is neither pushed nor merged,
  /// or it cannot be read.
  public var unsavedHead: Bool?
  /// With `unsavedHead`, when it can be read: the commits.
  public var unsaved: WorktreeUnsavedCommits?
  /// The folder is there but git no longer lists it, so its files cannot be checked.
  public var unlisted: Bool?
  /// The folder may be on a drive that is not there, so nothing says it is gone.
  public var unreachable: Bool?

  public init(
    exists: Bool, branchExists: Bool, head: String?, uncommitted: Int, unpushed: Int, merged: Bool,
    checkout: String? = nil, commits: [WorktreeCommit]? = nil, unsavedHead: Bool? = nil,
    unsaved: WorktreeUnsavedCommits? = nil, unlisted: Bool? = nil, unreachable: Bool? = nil
  ) {
    self.exists = exists
    self.branchExists = branchExists
    self.head = head
    self.uncommitted = uncommitted
    self.unpushed = unpushed
    self.merged = merged
    self.checkout = checkout
    self.commits = commits
    self.unsavedHead = unsavedHead
    self.unsaved = unsaved
    self.unlisted = unlisted
    self.unreachable = unreachable
  }

  /// The branch holds commits that are nowhere else.
  var hasUnpushed: Bool { unpushed > 0 && !merged }

  /// It has commits that are kept nowhere else, or cannot tell.
  var isAtStake: Bool { hasUnpushed || unsavedHead == true || unlisted == true || unreachable == true }

  /// The host tells commits apart by what keeps them, and refuses to lose what was not shown.
  var saysWhatIsLost: Bool { checkout != nil || commits != nil || unsaved != nil || unreachable != nil }

  /// The part of it the host checks again before it removes anything.
  var shown: JSONObject {
    var shown: JSONObject = [
      "exists": .bool(exists), "branchExists": .bool(branchExists), "head": head.map(JSONValue.string) ?? .null,
      "uncommitted": .int(uncommitted), "unpushed": .int(unpushed), "merged": .bool(merged),
    ]
    if let checkout { shown["checkout"] = .string(checkout) }
    if unsavedHead == true { shown["unsavedHead"] = true }
    return shown
  }
}

/// What removing a worktree would lose, as the host read it when asked.
@dynamicMemberLookup
public struct WorktreeInspection: Decodable, Hashable, Sendable {
  /// One repository of a worktree that has several.
  @dynamicMemberLookup
  public struct Repository: Decodable, Hashable, Sendable {
    public var repo: String
    public var path: String
    public var state: WorktreeState

    private enum Keys: String, CodingKey { case repo, path }

    public init(from decoder: any Decoder) throws {
      let c = try decoder.container(keyedBy: Keys.self)
      repo = try c.decode(String.self, forKey: .repo)
      path = try c.decode(String.self, forKey: .path)
      state = try WorktreeState(from: decoder)
    }

    public subscript<T>(dynamicMember keyPath: KeyPath<WorktreeState, T>) -> T { state[keyPath: keyPath] }
  }

  public var state: WorktreeState
  /// Each repository of a worktree that has several.
  public var repositories: [Repository]?
  /// The other sessions still working in it; none for a task's worktree, whose host does not say.
  public var others: [String]

  private enum Keys: String, CodingKey { case repositories, others }

  public init(state: WorktreeState, others: [String] = []) {
    self.state = state
    self.others = others
  }

  public init(from decoder: any Decoder) throws {
    state = try WorktreeState(from: decoder)
    let c = try decoder.container(keyedBy: Keys.self)
    repositories = try c.decodeIfPresent([Repository].self, forKey: .repositories)
    others = try c.decodeIfPresent([String].self, forKey: .others) ?? []
  }

  public subscript<T>(dynamicMember keyPath: KeyPath<WorktreeState, T>) -> T { state[keyPath: keyPath] }

  /// Its repositories, or the worktree itself when it has one.
  private var parts: [WorktreeState] {
    if let repositories, !repositories.isEmpty { repositories.map(\.state) } else { [state] }
  }

  /// It holds something that is neither pushed nor merged, or cannot be checked.
  public var isAtStake: Bool { state.uncommitted > 0 || state.isAtStake || parts.contains(where: \.isAtStake) }

  /// It may be on a drive that is not there, so nothing can be removed now.
  public var isUnreachable: Bool { state.unreachable == true || parts.contains { $0.unreachable == true } }

  /// The host names what a removal would lose, which older ones do not.
  public var saysWhatIsLost: Bool { state.saysWhatIsLost || parts.contains(where: \.saysWhatIsLost) }

  public enum Choice: Sendable {
    /// Remove the worktree and its merged branch; nothing is lost.
    case branch
    /// Remove only the folder; nothing is lost and the branch stays.
    case worktree
    /// Remove the folder, which loses what the warning says.
    case atStake
  }

  /// The one removal the question offers, as the desktop decides it. Unpushed commits count as
  /// safe once the branch is merged, since its changes are in the base then.
  public var choice: Choice {
    if isAtStake { return .atStake }
    return state.merged && state.branchExists ? .branch : .worktree
  }

  /// What becomes of the worktree's commits when it is removed.
  public struct Commits: Hashable, Sendable {
    /// How many no branch leads to afterwards, and the newest of them.
    public var lost = 0
    public var lostNewest: [WorktreeCommit] = []
    /// How many stay on the worktree's own branch.
    public var onBranch = 0
    /// Those that stay on another branch, checked out in the folder.
    public var elsewhere: [Elsewhere] = []
    /// Something in it could not be read, so there may be more.
    public var unknown = false

    public struct Elsewhere: Hashable, Sendable {
      public var branch: String
      public var count: Int
    }
  }

  /// `droppingBranch` when the worktree's own branch goes too, whatever it holds.
  public func commits(droppingBranch: Bool = false) -> Commits {
    var commits = Commits()
    for part in parts {
      if part.unlisted == true || part.unreachable == true || (part.unsavedHead == true && part.unsaved == nil) {
        commits.unknown = true
      }
      if let unsaved = part.unsaved {
        if let branch = unsaved.branch {
          commits.elsewhere.append(Commits.Elsewhere(branch: branch, count: unsaved.count))
        } else {
          commits.lost += unsaved.count
          commits.lostNewest += unsaved.commits
        }
      }
      if part.hasUnpushed {
        if droppingBranch {
          commits.lost += part.unpushed
          commits.lostNewest += part.commits ?? []
        } else {
          commits.onBranch += part.unpushed
        }
      }
    }
    return commits
  }

  /// What the user was shown, which the host checks has not changed since: everything but the
  /// other sessions and the lists that only say it in words.
  public var expected: JSONValue {
    var expected = state.shown
    if let repositories {
      expected["repositories"] = .array(
        repositories.map { entry in
          var shown = entry.state.shown
          shown["repo"] = .string(entry.repo)
          shown["path"] = .string(entry.path)
          return .object(shown)
        })
    }
    return .object(expected)
  }
}

/// What a removal did.
public struct WorktreeRemoved: Hashable, Sendable {
  /// In words, for the page to say.
  public var text: String
  /// Why parts of it stayed on disk.
  public var kept: [String]
  /// The commits it left no branch for, which can be got back for a while.
  public var saved: [WorktreeSavedCommits]

  public init(text: String, kept: [String] = [], saved: [WorktreeSavedCommits] = []) {
    self.text = text
    self.kept = kept
    self.saved = saved
  }
}

/// A question about removing a worktree. It reads what the worktree holds, and the answer goes out
/// with exactly what was read. When the worktree changed meanwhile, the host refuses; the question
/// then reads it again and waits for a new answer, which it never gives by itself.
@MainActor @Observable
public final class WorktreeRemoval {
  /// What the user is shown; nil while it is read and when it could not be.
  public private(set) var inspected: WorktreeInspection?
  /// Why it could not be read.
  public private(set) var unread: (any Error)?
  /// The host refused the last answer because this is not what was shown then.
  public private(set) var changed = false
  /// Why the last answer failed otherwise.
  public private(set) var failure: (any Error)?
  /// The answer is on its way.
  public private(set) var removing = false
  /// What it did, once it is done.
  public private(set) var removed: WorktreeRemoved?

  private let inspect: () async throws -> WorktreeInspection
  private let remove: (WorktreeInspection) async throws -> WorktreeRemoved

  public init(
    inspected: WorktreeInspection? = nil, inspect: @escaping () async throws -> WorktreeInspection,
    remove: @escaping (WorktreeInspection) async throws -> WorktreeRemoved
  ) {
    self.inspected = inspected
    self.inspect = inspect
    self.remove = remove
  }

  /// Reads what the worktree holds now.
  public func read() async {
    inspected = nil
    unread = nil
    failure = nil
    changed = false
    do { inspected = try await inspect() } catch { unread = error }
  }

  /// Removes it as it is shown.
  public func answer() async {
    guard let shown = inspected, !removing else { return }
    removing = true
    defer { removing = false }
    failure = nil
    changed = false
    do {
      removed = try await remove(shown)
    } catch let error as HostRequestError where error.code == "conflict" {
      await read()
      changed = inspected != nil
    } catch {
      failure = error
    }
  }
}
