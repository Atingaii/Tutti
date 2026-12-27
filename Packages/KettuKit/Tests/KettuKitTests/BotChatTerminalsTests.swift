import Testing

@testable import KettuKit

@Suite struct BotChatTerminalsTests {
  @Test func aStartedChatHasAnEntryToItsOwnTerminals() {
    #expect(BotChatTerminals.session(ofChat: "chat-1", allowed: true, online: true) == "chat-1")
  }

  @Test func noEntryWithoutAChatThatStarted() {
    #expect(BotChatTerminals.session(ofChat: nil, allowed: true, online: true) == nil)
    #expect(BotChatTerminals.session(ofChat: "", allowed: true, online: true) == nil)
  }

  @Test func noEntryWhereTheComputerKeepsItsTerminalsOrIsAway() {
    #expect(BotChatTerminals.session(ofChat: "chat-1", allowed: false, online: true) == nil)
    #expect(BotChatTerminals.session(ofChat: "chat-1", allowed: true, online: false) == nil)
  }

  @Test func theColumnTakesTheSessionOfTheChatShownBesideIt() {
    let shown = ShownBotChat(hostId: "mac", botId: "helper", sessionId: "chat-2")
    #expect(shown.session(hostId: "mac", botId: "helper") == "chat-2")
    #expect(shown.session(hostId: "mac", botId: "other") == nil)
    #expect(shown.session(hostId: "pc", botId: "helper") == nil)
  }

  @Test func onlyTheOverviewsPageStartsNoTerminalByItself() {
    #expect(!SurfacesFocus.startsTerminal(.chatTerminals))
    #expect(!SurfacesFocus.startsTerminal(.device))
    #expect(SurfacesFocus.startsTerminal(.terminal))
    #expect(SurfacesFocus.startsTerminal(nil))
  }

  @Test func theOverviewsPageShowsATerminalOrNothing() {
    #expect(SurfacesFocus.chatTerminal(among: ["a", "b"], last: "b") == "b")
    #expect(SurfacesFocus.chatTerminal(among: ["a", "b"], last: "gone") == "a")
    #expect(SurfacesFocus.chatTerminal(among: ["a", "b"], last: nil) == "a")
    #expect(SurfacesFocus.chatTerminal(among: [], last: "gone") == nil)
  }
}
