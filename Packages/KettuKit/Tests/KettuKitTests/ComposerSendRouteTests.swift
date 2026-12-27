import Testing

@testable import KettuKit

@Suite struct ComposerSendRouteTests {
  @Test func tellsASideQuestionFromAMessage() {
    #expect(
      ComposerSendRoute.isSideQuestion(
        trimmedText: "/btw what changed?",
        hasSideChat: true,
        sessionCommands: []
      )
    )
    #expect(
      !ComposerSendRoute.isSideQuestion(
        trimmedText: "/btw what changed?",
        hasSideChat: false,
        sessionCommands: []
      )
    )
    #expect(
      !ComposerSendRoute.isSideQuestion(
        trimmedText: "/btw what changed?",
        hasSideChat: true,
        sessionCommands: [SlashCommand(name: "btw", description: "Agent btw")]
      )
    )
    #expect(
      !ComposerSendRoute.isSideQuestion(
        trimmedText: "btw not a slash command",
        hasSideChat: true,
        sessionCommands: []
      )
    )
  }

  @Test func resolvesIdleRunningBackgroundAndCommentedSends() {
    // Normal idle send goes through `sessions.prompt`.
    #expect(
      ComposerSendRoute.resolve(
        isActivelyRunning: false,
        isWaitingBackground: false,
        hasComments: false,
        runningMode: .queue,
        supportsSteering: true
      ) == .prompt
    )

    // Active running respects runningMode and agent steering capability.
    #expect(
      ComposerSendRoute.resolve(
        isActivelyRunning: true,
        isWaitingBackground: false,
        hasComments: false,
        runningMode: .steer,
        supportsSteering: true
      ) == .queueAndSteer
    )
    #expect(
      ComposerSendRoute.resolve(
        isActivelyRunning: true,
        isWaitingBackground: false,
        hasComments: false,
        runningMode: .steer,
        supportsSteering: false
      ) == .queue(optimistic: false)
    )
    #expect(
      ComposerSendRoute.resolve(
        isActivelyRunning: true,
        isWaitingBackground: false,
        hasComments: false,
        runningMode: .queue,
        supportsSteering: true
      ) == .queue(optimistic: false)
    )

    // Idle commented or background-waiting sends use optimistic `sessions.queue`.
    #expect(
      ComposerSendRoute.resolve(
        isActivelyRunning: false,
        isWaitingBackground: false,
        hasComments: true,
        runningMode: .queue,
        supportsSteering: false
      ) == .queue(optimistic: true)
    )
    #expect(
      ComposerSendRoute.resolve(
        isActivelyRunning: false,
        isWaitingBackground: true,
        hasComments: false,
        runningMode: .queue,
        supportsSteering: false
      ) == .queue(optimistic: true)
    )
  }
}
