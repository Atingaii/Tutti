import Foundation
import KettuKit
import Observation

/// Where New session starts the next session of a project: Local, its folder, or a new worktree,
/// remembered per project as on the desktop, with the base and the branch name being picked.
@MainActor @Observable
final class WorktreeChoice {
  static let shared = WorktreeChoice()

  private static let key = "worktreeChoice"

  /// The projects whose next session starts in a new worktree, by `hostId\nprojectPath`.
  private var worktree: Set<String>
  /// The base picked for each project's next worktree; none is its current branch.
  private var bases: [String: String] = [:]
  /// What the user wrote for the next worktree's `{slug}`; nil lets Kettu name it.
  var slug: String?
  /// Each project's branch template, as last read from its host.
  private var templates: [String: String] = [:]
  /// Why a project's template couldn't be read, until it is.
  private var templateErrors: [String: String] = [:]

  private init() {
    worktree = Set(UserDefaults.standard.stringArray(forKey: Self.key) ?? [])
  }

  private static func key(_ host: String, _ project: String) -> String { "\(host)\n\(project)" }

  func inWorktree(host: String, project: String) -> Bool { worktree.contains(Self.key(host, project)) }

  func choose(worktree on: Bool, host: String, project: String) {
    let key = Self.key(host, project)
    if on { worktree.insert(key) } else { worktree.remove(key) }
    UserDefaults.standard.set(Array(worktree).sorted(), forKey: Self.key)
  }

  func base(host: String, project: String) -> String? { bases[Self.key(host, project)] }

  /// A nil base is the project's current branch.
  func choose(base: String?, host: String, project: String) { bases[Self.key(host, project)] = base }

  func template(host: String, project: String) -> String? { templates[Self.key(host, project)] }
  func templateError(host: String, project: String) -> String? { templateErrors[Self.key(host, project)] }

  /// Reads the project's branch template, which the branch named here goes into.
  func readTemplate(_ client: HostClient, host: String, project: String) async {
    let key = Self.key(host, project)
    do {
      templates[key] = try await client.worktreeSettings(project).branchTemplate
      templateErrors[key] = nil
    } catch {
      templateErrors[key] = error.localizedDescription
    }
  }

  func keep(template: String, host: String, project: String) {
    let key = Self.key(host, project)
    templates[key] = template
    templateErrors[key] = nil
  }

  /// The branch the user named: nil when Kettu names it, and `.unread` while the template is.
  func namedBranch(host: String, project: String) -> NamedBranch {
    guard let slug, !slug.isEmpty else { return .auto }
    guard let template = template(host: host, project: project) else { return .unread }
    return .named(BranchName.named(slug: slug, template: template) ?? slug)
  }

  /// What holds the send back in the branch named for a project, if anything.
  func hold(host: String, project: String) -> Hold? {
    switch namedBranch(host: host, project: project) {
    case .auto: nil
    case .unread: templateError(host: host, project: project) == nil ? .reading : .failed
    case .named(let name): BranchName.isValid(name) ? nil : .invalid
    }
  }

  /// What New session asks for: nil to work in the project's folder. Before the project's status is
  /// read, its checked-out commit, so a chosen worktree never quietly becomes the folder.
  func request(host: String, project: String, current: String?) -> NewWorktree? {
    guard inWorktree(host: host, project: project) else { return nil }
    let from = base(host: host, project: project) ?? current ?? "HEAD"
    if case .named(let name) = namedBranch(host: host, project: project) {
      return NewWorktree(base: from, branch: name)
    }
    return NewWorktree(base: from, branch: nil)
  }

  enum NamedBranch: Equatable {
    case auto, unread
    case named(String)
  }

  enum Hold { case reading, failed, invalid }
}
