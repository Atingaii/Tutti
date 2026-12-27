/// Where a computer's Terminal page starts a new terminal. The computer only takes folders it
/// knows, such as its projects', so the home folder is used when it is one of them.
public enum TerminalStart {
  /// `home` when it is a project; else `keeping`, the folder chosen before, while it is still a
  /// project; else the project opened last, by path when two were opened at once. Nil when there
  /// is no project to use.
  public static func folder(home: String?, projects: [Project], keeping: String? = nil) -> String? {
    let present = projects.filter { !$0.missing }
    func isProject(_ path: String) -> Bool {
      let wanted = SessionLocationInfo.normalizePath(path)
      return present.contains { SessionLocationInfo.normalizePath($0.path) == wanted }
    }
    if let home, isProject(home) { return home }
    if let keeping, isProject(keeping) { return keeping }
    return present.filter { $0.archivedAt == nil }
      .min { ($1.lastOpenedAt, $0.path) < ($0.lastOpenedAt, $1.path) }?.path
  }
}
