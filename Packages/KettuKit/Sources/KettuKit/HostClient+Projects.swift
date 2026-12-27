import Foundation

/// The list whose order `projects.setSessionSort` sets.
public enum SessionSortGroup: Hashable, Sendable {
  case project(String)
  case noProject
  case pinned
}

extension HostClient {
  // MARK: Projects

  /// Makes a folder on the host a project; the host checks that it is one.
  public func addProject(_ path: String) async throws -> Project {
    try await call("projects.add", ["path": .string(path)])
  }

  /// Updates a project's display name, source folders, custom icon, or ignored child repositories.
  /// Pass `.set(nil)` for `name` or `icon` to reset to the default; `.unchanged` omits the field.
  public func updateProject(
    _ path: String,
    name: FieldPatch<String?> = .unchanged,
    folders: FieldPatch<[String]> = .unchanged,
    icon: FieldPatch<ProjectIcon?> = .unchanged,
    ignoreRepositories: FieldPatch<[String]> = .unchanged
  ) async throws -> Project {
    var params: JSONObject = ["path": .string(path)]
    if case .set(let nextName) = name {
      params["name"] = nextName.map(JSONValue.string) ?? .null
    }
    if case .set(let nextFolders) = folders {
      params["folders"] = .array(nextFolders.map(JSONValue.string))
    }
    if case .set(let nextIcon) = icon {
      if let nextIcon {
        let wireIcon: ProjectIcon =
          if case .image(let value, _) = nextIcon, ProjectIcon.isValidImageFile(value) {
            nextIcon.strippingDataUrl
          } else {
            nextIcon
          }
        params["icon"] = wireIcon.jsonValue
      } else {
        params["icon"] = .null
      }
    }
    if case .set(let nextIgnored) = ignoreRepositories {
      params["ignoreRepositories"] = .array(nextIgnored.map(JSONValue.string))
    }
    return try await call("projects.update", .object(params))
  }

  /// Rescans a project's folders immediately for nested Git repositories.
  public func rescanProject(_ path: String) async throws -> Project {
    try await call("projects.rescan", ["path": .string(path)])
  }

  /// Registers a Git repository located inside the project or its added folders.
  public func addProjectRepository(_ path: String, repositoryPath: String) async throws -> ProjectAddRepositoryResult {
    try await call(
      "projects.addRepository",
      ["path": .string(path), "repositoryPath": .string(repositoryPath)]
    )
  }

  /// Pins or unpins a project (pass `nil` for the No project group).
  /// Without `sidebarPins`, `scope` is never sent and `'sidebar'` is refused.
  public func pinProject(
    _ path: String?,
    pinned: Bool,
    scope: PinScope? = nil,
    sidebarPins: Bool = false
  ) async throws {
    let params = try PinWireParams.projectPin(
      path: path, pinned: pinned, scope: scope, sidebarPins: sidebarPins)
    try await send("projects.pin", .object(params))
  }

  /// Saves the custom order of pinned projects on this host.
  public func setPinnedProjectOrder(_ order: [String]) async throws {
    try await send("projects.setPinnedOrder", ["order": .array(order.map(JSONValue.string))])
  }

  /// Archives a project and its sessions; the folder stays on disk.
  @discardableResult
  public func archiveProject(_ path: String) async throws -> Project {
    try await call("projects.archive", ["path": .string(path)])
  }

  /// Restores an archived project back into the active project list.
  @discardableResult
  public func unarchiveProject(_ path: String) async throws -> Project {
    try await call("projects.unarchive", ["path": .string(path)])
  }

  /// Takes the project out of Kettu: its sessions leave the list and the running ones stop. The
  /// folder stays.
  public func removeProject(_ path: String) async throws {
    try await send("projects.remove", ["path": .string(path)])
  }

  /// Puts a project just before another of the same host, or last with nil; every project then
  /// has a place in the host's order.
  public func moveProject(_ path: String, before: String?) async throws {
    try await send("projects.move", ["path": .string(path), "before": before.map(JSONValue.string) ?? .null])
  }

  /// The No project group's orders and the Pinned group's.
  public func noProject() async throws -> NoProject {
    try await call("projects.noProject")
  }

  /// Sets how a project, No project or the Pinned group orders its sessions and tasks, with the
  /// order the user put them in for `custom`. Only the Pinned group takes `pin`.
  public func setSessionSort(_ sort: SessionSort, for group: SessionSortGroup, order: [String]? = nil) async throws {
    var params: JSONObject = ["sort": .string(sort.rawValue)]
    switch group {
    case .project(let path): params["path"] = .string(path)
    case .noProject: params["path"] = .null
    case .pinned: params["pinned"] = .bool(true)
    }
    if let order { params["order"] = .array(order.map(JSONValue.string)) }
    try await send("projects.setSessionSort", .object(params))
  }

  public func worktreeSettings(_ path: String) async throws -> ProjectWorktreeSettings {
    try await call("projects.worktreeSettings", ["path": .string(path)])
  }

  /// A device may change these only while the host lets it use the terminal, since the setup
  /// command runs there.
  public func setWorktreeSettings(_ path: String, _ settings: ProjectWorktreeSettings) async throws {
    try await send(
      "projects.setWorktreeSettings", ["path": .string(path), "settings": try JSONValue(encoding: settings)])
  }

  /// The project's local and remote-tracking branches, for a worktree's base.
  public func gitBranches(_ projectPath: String) async throws -> BranchList {
    try await call("git.branches", ["projectPath": .string(projectPath)])
  }

  // MARK: Importing sessions

  /// A page of the sessions an agent has for the folder, such as ones started in a terminal.
  public func importableSessions(agentId: String, projectPath: String, cursor: String? = nil) async throws
    -> ImportableSessions
  {
    var params: JSONObject = ["agentId": .string(agentId), "projectPath": .string(projectPath)]
    if let cursor { params["cursor"] = .string(cursor) }
    return try await call("agents.listSessions", .object(params))
  }

  /// Brings one of them into Kettu's list, where it can go on; with `fork`, a copy of it, as for one
  /// a terminal still holds. Hosts before 0.1.6 drop `fork` and import the session itself.
  public func importSession(agentId: String, projectPath: String, acpSessionId: String, fork: Bool = false)
    async throws -> SessionSummary
  {
    var params: JSONObject = [
      "agentId": .string(agentId), "projectPath": .string(projectPath), "acpSessionId": .string(acpSessionId),
    ]
    if fork { params["fork"] = .bool(true) }
    return try await call("sessions.import", .object(params))
  }

  // MARK: Agents

  /// Detects again, then names the harnesses whose program the host found, in the order to add
  /// their agents.
  public func detectedPrograms() async throws -> [String] { try await call("agents.detectedPrograms") }
}
