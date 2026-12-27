import Testing

@testable import KettuKit

@Suite struct TerminalStartTests {
  private func project(
    _ path: String, opened: Double, missing: Bool = false, archived: Bool = false
  ) -> Project {
    Project(path: path, name: path, missing: missing, lastOpenedAt: opened, archivedAt: archived ? 1 : nil)
  }

  @Test func homeThatIsAProjectIsUsedAsBefore() {
    let projects = [project("/Users/sam", opened: 1), project("/Users/sam/app", opened: 2)]
    #expect(TerminalStart.folder(home: "/Users/sam", projects: projects) == "/Users/sam")
  }

  @Test func otherwiseTheProjectOpenedLast() {
    let projects = [
      project("/p/old", opened: 1), project("/p/new", opened: 3), project("/p/gone", opened: 9, missing: true),
      project("/p/shelved", opened: 8, archived: true),
    ]
    #expect(TerminalStart.folder(home: "/Users/sam", projects: projects) == "/p/new")
    #expect(TerminalStart.folder(home: nil, projects: projects) == "/p/new")
  }

  @Test func theSameTimeGoesByPathWhateverTheListsOrder() {
    let projects = [project("/p/b", opened: 1), project("/p/a", opened: 1)]
    #expect(TerminalStart.folder(home: nil, projects: projects) == "/p/a")
    #expect(TerminalStart.folder(home: nil, projects: projects.reversed()) == "/p/a")
  }

  @Test func noUsableProjectGivesNoFolder() {
    #expect(TerminalStart.folder(home: "/Users/sam", projects: []) == nil)
    let projects = [project("/p/gone", opened: 1, missing: true)]
    #expect(TerminalStart.folder(home: "/Users/sam", projects: projects) == nil)
  }

  @Test func aChosenFolderStaysWhileItIsStillAProject() {
    let projects = [project("/p/a", opened: 1), project("/p/b", opened: 2)]
    #expect(TerminalStart.folder(home: nil, projects: projects, keeping: "/p/a") == "/p/a")
    #expect(TerminalStart.folder(home: nil, projects: projects, keeping: "/p/removed") == "/p/b")
  }
}
