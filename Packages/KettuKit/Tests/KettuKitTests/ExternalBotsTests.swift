import Foundation
import Testing

@testable import KettuKit

@Suite("External Bots")
struct ExternalBotsTests {
  private func bot(_ json: String) throws -> BotView {
    try JSONDecoder().decode(BotView.self, from: Data(json.utf8))
  }

  @Test func readsTheAccountBehindABot() throws {
    let muse = try bot(
      """
      {"id":"b1","name":"Muse","handle":"muse","agentId":"external~muse-0123456789ab",
       "avatar":{"kind":"monogram","text":"M","palette":"cyan"},
       "external":{"provider":"muse","color":"teal","receiveOff":true,"handoffAllowed":[{"botId":"b2","at":5}]},
       "externalState":{"state":"signed_out","detail":"Token expired","accountName":"Sam","syncedAt":9},
       "chats":[{"id":"c1","kind":"user","external":{"id":"main"}},{"id":"c2","kind":"user","external":{"id":null}},
                {"id":"c3","kind":"user"}]}
      """)
    #expect(muse.isExternal)
    #expect(muse.external?.color == .teal)
    #expect(muse.external?.receiveOff == true)
    #expect(muse.external?.handoffAllowed == [ExternalBotAccount.Allowed(botId: "b2", at: 5)])
    #expect(muse.externalMark == .muse)
    #expect(muse.externalTrouble == .signedOut)
    let chats = try #require(muse.chats)
    #expect(muse.isExternalMain(chats[0]))
    #expect(!muse.isExternalMain(chats[1]))
    // Another open chat is the main conversation, so one that names none is a new one.
    #expect(!muse.isExternalMain(chats[2]))

    let picked = try bot(
      """
      {"id":"b1","name":"dots","avatar":{"kind":"preset","preset":"fox","palette":"fox"},
       "external":{"provider":"dots"},"externalState":{"state":"on_holiday"}}
      """)
    #expect(picked.isExternal && picked.externalMark == nil)
    // A state of a newer host's keeps nothing from being sent.
    #expect(picked.externalTrouble == nil)
    #expect(!picked.canStartChat)
  }

  @Test func anUnknownServiceLeavesTheBotReadable() throws {
    let later = try bot(#"{"id":"b1","name":"X","external":{"provider":"later"},"externalState":{"state":"ready"}}"#)
    #expect(!later.isExternal && later.externalTrouble == nil && later.canStartChat)
  }

  @Test func namesTheServiceOfAnAgentId() {
    #expect(ExternalProvider(agentId: "external~dots-0123456789ab") == .dots)
    #expect(ExternalProvider(agentId: "external~later-0123456789ab") == nil)
    #expect(ExternalProvider(agentId: "muse") == nil)
    #expect(ExternalProvider(agentId: "claude-code~work") == nil)
  }

  @Test func offersOnlyWhatAnAccountsChatCanDo() {
    let main = BotChat(id: "main", kind: .main, sessionId: "s1", external: ExternalChatRef(id: "main"))
    let other = BotChat(id: "c2", kind: .user, sessionId: "s2", external: ExternalChatRef(id: "t-1"))
    let bot = BotView(
      id: "b1", name: "Muse", handle: "muse", defaultChatId: "main", chats: [main, other],
      external: ExternalBotAccount(provider: .muse))
    #expect(bot.choices(for: main, sessionId: "s1") == BotChatChoices())
    #expect(bot.choices(for: other, sessionId: "s2") == BotChatChoices(archive: true))
  }

  @Test func numbersFurtherAccountsOfAService() {
    #expect(ExternalProvider.muse.botName(taken: ["Fox"]) == "Muse")
    #expect(ExternalProvider.muse.botName(taken: [" muse", "Muse 2"]) == "Muse 3")
  }

  @Test func readsWhatTheThreadSaysOfAnAccount() throws {
    func entry(_ json: String) throws -> ThreadEntry {
      ThreadEntry(json: try #require(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)).objectValue))
    }
    guard
      case .user(let typed) = try entry(
        #"{"kind":"user","id":"1","content":[],"at":1,"external":{"provider":"muse"}}"#),
      case .user(let job) = try entry(
        """
        {"kind":"user","id":"2","content":[],"from":{"sessionId":"s","title":"T",
         "job":{"id":"j","botId":"","name":"Dev","own":true}}}
        """),
      case .agent(let own) = try entry(
        #"{"kind":"agent","id":"3","markdown":"Hi","attachments":[],"streaming":false,"proactive":true}"#),
      case .tool(let sub) = try entry(
        """
        {"kind":"tool","id":"4","title":"Find a hotel","toolKind":"other","status":"completed","content":[],
         "locations":[],"permission":null,"permissionResult":null,
         "subtask":{"title":"Find a hotel","at":null,"steps":[{"at":3,"text":"Looked"}]}}
        """),
      case .notice(let there) = try entry(
        #"{"kind":"notice","id":"5","severity":"info","title":"Wants an answer","answerThere":{"provider":"dots"}}"#)
    else {
      Issue.record("an entry was not read")
      return
    }
    #expect(typed.external?.provider == .muse)
    #expect(job.from?.job?.name == "Dev" && job.from?.job?.botId == nil && job.from?.job?.own == true)
    #expect(own.proactive == true)
    #expect(sub.subtask?.steps == [ExternalSubtask.Step(at: 3, text: "Looked")])
    #expect(there.answerThere?.provider == .dots)
  }

  @Test func readsWhatAHandOffWouldGiveAway() throws {
    let card = try JSONDecoder().decode(
      BotTargetAccessEntry.self,
      from: Data(
        """
        {"id":"1","botId":"b","botName":"Dev","botHandle":"dev","hostId":null,"hostName":"","outcome":null,
         "handoff":{"botId":"m","name":"Muse","handle":"muse","text":"All of it",
                    "external":{"provider":"muse","always":true}}}
        """.utf8))
    #expect(card.handoff?.text == "All of it")
    #expect(card.handoff?.external == BotHandoffAsk.Outside(provider: .muse, always: true))
  }

  @Test func readsHowASignInGoes() throws {
    func phase(_ json: String) throws -> ExternalConnectState.Phase {
      let event = try HostEvent(
        json: JSONDecoder().decode(
          JSONValue.self, from: Data(#"{"type":"bot.externalConnect","state":{"connectId":"c",\#(json)}}"#.utf8)))
      guard case .externalConnect(let state) = event else { throw CancellationError() }
      return state.phase
    }
    #expect(try phase(#""phase":"preparing","percent":null"#) == .preparing(percent: nil))
    #expect(try phase(#""phase":"preparing","percent":40"#) == .preparing(percent: 40))
    #expect(try phase(#""phase":"waiting","url":null"#) == .waiting)
    #expect(try phase(#""phase":"connected","botId":"b"# + "\"") == .connected(botId: "b"))
    #expect(try phase(#""phase":"duplicate","botId":"b"# + "\"") == .duplicate(botId: "b"))
    #expect(
      try phase(#""phase":"failed","reason":"wrong_key","message":"No"# + "\"") == .failed(.wrongKey, message: "No"))
    #expect(try phase(#""phase":"failed","reason":"later","message":"No"# + "\"") == .failed(.failed, message: "No"))
    // A step this version does not know is on the way, not an end.
    #expect(try phase(#""phase":"later""#) == .checking)
  }
}
