import Testing

@testable import KettuKit

struct SessionMentionDraftTests {
  private let grid = SessionMention(
    sessionId: "s-1a2b", projectPath: "/Users/me/habit-tracker", projectName: "habit-tracker",
    title: "Weekly [grid] view")

  @Test func writesTheBlockEveryClientReads() {
    let sent = SessionMentionDraft.write("Do it the way @session:s-1a2b did, not @session:gone") { id in
      id == "s-1a2b" ? (grid, "idle") : nil
    }
    #expect(
      sent == """
        Do it the way "Weekly [grid] view" did, not

        Referenced sessions (the user picked these; read them with get_session / read_session_history and message them with send_message, using the exact id):
        - [Weekly \\[grid\\] view](kettu://session/s-1a2b) (`sessionId`: `s-1a2b`, `project`: `/Users/me/habit-tracker`, `status`: `idle`)
        """)
    let read = SessionMentions(sent)
    #expect(read?.text == "Do it the way \"Weekly [grid] view\" did, not")
    #expect(read?.sessions == [grid])
    #expect(SessionMentionDraft.draft(from: sent) == "Do it the way @session:s-1a2b did, not")
  }

  @Test func leavesOtherTextAlone() {
    #expect(SessionMentionDraft.write("mail me@session.dev") { _ in nil } == "mail me@session.dev")
    #expect(SessionMentionDraft.draft(from: "See [this](kettu://session/n1)") == "See [this](kettu://session/n1)")
  }
}
