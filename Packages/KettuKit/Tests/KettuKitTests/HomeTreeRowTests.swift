import Foundation
import Testing

@testable import KettuKit

/// The work sessions of one Bot fold into a row of a project's list, which the computer's own
/// order names by the same key.
struct HomeTreeRowTests {
  private let project = "/Users/me/app"

  private func node(_ id: String, bot: String? = nil, at: Double, pinned: Bool = false) throws -> HomeTreeNode {
    let summary: SessionSummary = try JSONValue.object([
      "id": .string(id), "agentId": "claude-code", "projectPath": .string(project), "scratch": false,
      "title": .string(id), "status": "ready", "attention": "none", "permissionCount": 0, "createdAt": .double(at),
      "updatedAt": .double(at), "parentId": nil, "origin": .string(bot == nil ? "user" : "bot_work"),
      "bot": bot.map { ["botId": .string($0), "role": "work", "botName": .string($0), "visibility": "project"] } ?? nil,
      "description": nil, "missing": false, "pinnedAt": pinned ? 1 : nil,
    ]).decode()
    return HomeTreeNode(kind: .session(summary), children: [])
  }

  private func rows(
    _ nodes: [HomeTreeNode], foldingIn path: String?, sort: SessionSort = .activity, order: [String]? = nil
  ) -> [HomeTreeRow] {
    HomeProjectSessionOrder.groups(
      nodes, foldingIn: path, sort: sort, order: order, pinnedSort: .pin, pinnedOrder: nil
    ).flatMap(\.rows)
  }

  @Test func foldsTheWorkOfEachBotThatHasSeveral() throws {
    let nodes = [
      try node("own-new", at: 50), try node("a1", bot: "a", at: 10), try node("b1", bot: "b", at: 30),
      try node("a2", bot: "a", at: 40), try node("own-old", at: 5), try node("a-pinned", bot: "a", at: 1, pinned: true),
    ]
    let folded = rows(nodes, foldingIn: project)
    // The fold stands where its latest session would; one session of a Bot and a pinned one stay.
    #expect(folded.map(\.id) == ["a-pinned", "own-new", "bot-work:a:\(project)", "b1", "own-old"])
    #expect(folded.map(\.botId) == [nil, nil, "a", nil, nil])
    #expect(folded[2].nodes.map(\.id) == ["a2", "a1"])
    // Without a project, or in a search, nothing folds and nothing is lost.
    #expect(rows(nodes, foldingIn: nil).map(\.id) == ["a-pinned", "own-new", "a2", "b1", "a1", "own-old"])
  }

  @Test func followsTheComputersOrder() throws {
    let nodes = [try node("own", at: 50), try node("a1", bot: "a", at: 10), try node("a2", bot: "a", at: 40)]
    let fold = "bot-work:a:\(project)"
    #expect(rows(nodes, foldingIn: project, sort: .custom, order: [fold, "own"]).map(\.id) == [fold, "own"])
    #expect(rows(nodes, foldingIn: project, sort: .custom, order: ["own", fold]).map(\.id) == ["own", fold])
    #expect(rows(nodes, foldingIn: project, sort: .name).map(\.id) == [fold, "own"])
  }
}
