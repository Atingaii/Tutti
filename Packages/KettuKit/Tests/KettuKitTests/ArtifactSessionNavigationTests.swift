import Testing

@testable import KettuKit

@Suite struct ArtifactSessionNavigationTests {
  @Test func resolvesRegularSessionTarget() {
    let target = ArtifactSessionNavigation.resolveTarget(
      hostId: "h1",
      sessionId: "s1",
      isBotMain: false
    )
    #expect(target == .session(hostId: "h1", sessionId: "s1"))
  }

  @Test func resolvesBotMainDefaultAndParallelChatTargets() {
    let defaultTarget = ArtifactSessionNavigation.resolveTarget(
      hostId: "work-host",
      sessionId: "s-bot-main",
      isBotMain: true,
      botHomeHostId: "home-host",
      botId: "bot-1",
      botChatId: "main",
      isDefaultBotChat: true
    )
    #expect(defaultTarget == .bot(hostId: "home-host", botId: "bot-1"))

    let parallelTarget = ArtifactSessionNavigation.resolveTarget(
      hostId: "work-host",
      sessionId: "s-bot-chat-2",
      isBotMain: true,
      botHomeHostId: "home-host",
      botId: "bot-1",
      botChatId: "chat-2",
      isDefaultBotChat: false
    )
    #expect(parallelTarget == .botChat(hostId: "home-host", botId: "bot-1", chatId: "chat-2"))
  }

  @Test func fallsBackToSessionWhenBotIdIsUnavailable() {
    let target = ArtifactSessionNavigation.resolveTarget(
      hostId: "h1",
      sessionId: "s1",
      isBotMain: true,
      botHomeHostId: nil,
      botId: nil
    )
    #expect(target == .session(hostId: "h1", sessionId: "s1"))
  }

  @Test func popsBackWhenTargetSessionIsDirectlyBelowArtifact() {
    let action = ArtifactSessionNavigation.plan(
      target: .session(hostId: "h1", sessionId: "s1"),
      currentPath: [.session(hostId: "h1", sessionId: "s1"), .other],
      hasBackButton: true
    )
    #expect(action == .popBack)
  }

  @Test func popsBackWhenTargetSessionMatchesSplitSelection() {
    let popAction = ArtifactSessionNavigation.plan(
      target: .session(hostId: "h1", sessionId: "s1"),
      currentPath: [.other],
      splitSelection: (hostId: "h1", sessionId: "s1"),
      hasBackButton: true
    )
    #expect(popAction == .popBack)

    // When another screen (e.g. a session panel) sits between split selection and the artifact,
    // popping once would not reveal the session, so push instead.
    let pushAction = ArtifactSessionNavigation.plan(
      target: .session(hostId: "h1", sessionId: "s1"),
      currentPath: [.other, .other],
      splitSelection: (hostId: "h1", sessionId: "s1"),
      hasBackButton: true
    )
    #expect(pushAction == .push(.session(hostId: "h1", sessionId: "s1")))
  }

  @Test func matchesBotAndDefaultBotChatRoutesEquivalently() {
    let popBotOverChat = ArtifactSessionNavigation.plan(
      target: .bot(hostId: "h1", botId: "b1"),
      currentPath: [.botChat(hostId: "h1", botId: "b1", chatId: "main"), .other],
      defaultBotChatId: "main",
      hasBackButton: true
    )
    #expect(popBotOverChat == .popBack)

    let popChatOverBot = ArtifactSessionNavigation.plan(
      target: .botChat(hostId: "h1", botId: "b1", chatId: "main"),
      currentPath: [.bot(hostId: "h1", botId: "b1"), .other],
      defaultBotChatId: "main",
      hasBackButton: true
    )
    #expect(popChatOverBot == .popBack)

    let pushDifferentChat = ArtifactSessionNavigation.plan(
      target: .bot(hostId: "h1", botId: "b1"),
      currentPath: [.botChat(hostId: "h1", botId: "b1", chatId: "chat-2"), .other],
      defaultBotChatId: "main",
      hasBackButton: true
    )
    #expect(pushDifferentChat == .push(.bot(hostId: "h1", botId: "b1")))
  }

  @Test func pushesWhenOpenedFromLibraryDifferentSessionOrWithoutBackButton() {
    let fromLibrary = ArtifactSessionNavigation.plan(
      target: .session(hostId: "h1", sessionId: "s1"),
      currentPath: [.other],
      hasBackButton: true
    )
    #expect(fromLibrary == .push(.session(hostId: "h1", sessionId: "s1")))

    let fromDifferentSession = ArtifactSessionNavigation.plan(
      target: .session(hostId: "h1", sessionId: "s1"),
      currentPath: [.session(hostId: "h1", sessionId: "s2"), .other],
      hasBackButton: true
    )
    #expect(fromDifferentSession == .push(.session(hostId: "h1", sessionId: "s1")))

    let noBackButton = ArtifactSessionNavigation.plan(
      target: .session(hostId: "h1", sessionId: "s1"),
      currentPath: [.session(hostId: "h1", sessionId: "s1"), .other],
      hasBackButton: false
    )
    #expect(noBackButton == .push(.session(hostId: "h1", sessionId: "s1")))
  }
}
