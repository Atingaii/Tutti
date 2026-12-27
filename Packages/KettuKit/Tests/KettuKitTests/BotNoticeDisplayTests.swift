import Foundation
import Testing

@testable import KettuKit

@Suite("Bot notice display normalization")
struct BotNoticeDisplayTests {
  private func makeJob(title: String, projectName: String = "Kettu") -> BotReceiptJob {
    BotReceiptJob(
      requestId: "req-1",
      title: title,
      agentId: "claude-code",
      targetHostId: nil,
      targetHostName: "Mac",
      projectPath: "/repo",
      projectName: projectName,
      branch: nil,
      sessionId: "sess-1",
      status: .delivered
    )
  }

  private func makeEntry(
    sourceKind: BotRequestSourceKind,
    sourceLabel: String,
    senderLabel: String? = nil,
    asked: String = "",
    jobTitle: String = "",
    projectName: String = "Kettu"
  ) -> BotNoticeEntry {
    BotNoticeEntry(
      id: "e-notice-1",
      botId: "bot-1",
      requestId: "req-1",
      sourceKind: sourceKind,
      sourceLabel: sourceLabel,
      senderLabel: senderLabel,
      asked: asked,
      job: makeJob(title: jobTitle, projectName: projectName)
    )
  }

  @Test func fallsBackToConciseRoutineLabelForLongCjkPromptAndDeduplicatesHeader() {
    let prompt = "回顾过去一周对代码库所做的改动，找出反复需要打补丁的部分，评估这些问题是否有更深层次的架构原因，然后提出"
    let entry = makeEntry(
      sourceKind: .routine,
      sourceLabel: prompt,
      senderLabel: prompt,
      asked: prompt,
      jobTitle: prompt
    )

    let localized = BotNoticeDisplay.resolve(entry: entry, routineFallbackLabel: "定时任务")
    #expect(localized.badgeLabel == "定时任务")
    #expect(localized.senderLabel == nil)
    #expect(localized.asked == prompt)
    #expect(localized.jobTitle == prompt)

    let defaultFallback = BotNoticeDisplay.resolve(entry: entry)
    #expect(defaultFallback.badgeLabel == nil)
    #expect(defaultFallback.senderLabel == nil)
    #expect(defaultFallback.asked == prompt)
  }

  @Test func fallsBackToConciseRoutineLabelForLongEnglishPrompt() {
    let prompt = "Review all changes made to the codebase over the past week and propose architectural refactors"
    let entry = makeEntry(
      sourceKind: .routine,
      sourceLabel: prompt,
      senderLabel: prompt,
      asked: prompt,
      jobTitle: prompt
    )

    let display = BotNoticeDisplay.resolve(entry: entry, routineFallbackLabel: "Routine")
    #expect(display.badgeLabel == "Routine")
    #expect(display.senderLabel == nil)
    #expect(display.asked == prompt)
    #expect(display.jobTitle == prompt)
  }

  @Test func preservesLegitimateShortRoutineNamesAndSuppressesRedundantTriplication() {
    let englishEntry = makeEntry(
      sourceKind: .routine,
      sourceLabel: "Weekly PR stale digest",
      senderLabel: "Weekly PR stale digest",
      asked: "Weekly PR stale digest",
      jobTitle: "Weekly PR stale digest"
    )
    let english = BotNoticeDisplay.resolve(entry: englishEntry, routineFallbackLabel: "Routine")
    #expect(english.badgeLabel == "Weekly PR stale digest")
    #expect(english.senderLabel == nil)
    #expect(english.asked == nil)
    #expect(english.jobTitle == "Weekly PR stale digest")

    let cjkEntry = makeEntry(
      sourceKind: .routine,
      sourceLabel: "每周代码库架构巡检",
      senderLabel: "每周代码库架构巡检",
      asked: "每周代码库架构巡检",
      jobTitle: "每周代码库架构巡检"
    )
    let cjk = BotNoticeDisplay.resolve(entry: cjkEntry, routineFallbackLabel: "定时任务")
    #expect(cjk.badgeLabel == "每周代码库架构巡检")
    #expect(cjk.senderLabel == nil)
    #expect(cjk.asked == nil)
    #expect(cjk.jobTitle == "每周代码库架构巡检")
  }

  @Test func keepsDistinctPromptBodyForShortRoutineName() {
    let entry = makeEntry(
      sourceKind: .routine,
      sourceLabel: "Nightly CI triage",
      senderLabel: "Nightly CI triage",
      asked: "Inspect failing workflows and summarize regressions",
      jobTitle: "Nightly CI triage"
    )
    let display = BotNoticeDisplay.resolve(entry: entry, routineFallbackLabel: "Routine")
    #expect(display.badgeLabel == "Nightly CI triage")
    #expect(display.senderLabel == nil)
    #expect(display.asked == "Inspect failing workflows and summarize regressions")
    #expect(display.jobTitle == "Nightly CI triage")
  }

  @Test func treatsMultilineAndEmptyRoutineLabelsAsFallbackCandidates() {
    let multiline = makeEntry(
      sourceKind: .routine,
      sourceLabel: "Step 1\nStep 2",
      senderLabel: "Step 1\nStep 2",
      asked: "Step 1\nStep 2",
      jobTitle: "Step 1\nStep 2"
    )
    let multiDisplay = BotNoticeDisplay.resolve(entry: multiline, routineFallbackLabel: "Routine")
    #expect(multiDisplay.badgeLabel == "Routine")
    #expect(multiDisplay.senderLabel == nil)
    #expect(multiDisplay.asked == "Step 1\nStep 2")
    #expect(multiDisplay.jobTitle == "Step 1 Step 2")

    let empty = makeEntry(
      sourceKind: .routine,
      sourceLabel: "   \n\t ",
      senderLabel: nil,
      asked: "Check nightly build",
      jobTitle: "Check nightly build"
    )
    let emptyDisplay = BotNoticeDisplay.resolve(entry: empty, routineFallbackLabel: "Routine")
    #expect(emptyDisplay.badgeLabel == "Routine")
    #expect(emptyDisplay.senderLabel == nil)
    #expect(emptyDisplay.asked == "Check nightly build")
    #expect(emptyDisplay.jobTitle == "Check nightly build")
  }

  @Test func preservesDistinctRoutineSenderAndHandlesWebhookAndChannelNotices() {
    let routineWithTriggerer = makeEntry(
      sourceKind: .routine,
      sourceLabel: "Nightly CI",
      senderLabel: "Alice",
      asked: "Run smoke suite",
      jobTitle: "Nightly CI"
    )
    let rtDisplay = BotNoticeDisplay.resolve(entry: routineWithTriggerer, routineFallbackLabel: "Routine")
    #expect(rtDisplay.badgeLabel == "Nightly CI")
    #expect(rtDisplay.senderLabel == "Alice")
    #expect(rtDisplay.asked == "Run smoke suite")

    let webhookDistinctSender = makeEntry(
      sourceKind: .webhook,
      sourceLabel: "Sentry",
      senderLabel: "sentry-bot",
      asked: "Crash spike in production",
      jobTitle: "Investigate crash"
    )
    let whDistinct = BotNoticeDisplay.resolve(entry: webhookDistinctSender)
    #expect(whDistinct.badgeLabel == "Sentry")
    #expect(whDistinct.senderLabel == "sentry-bot")
    #expect(whDistinct.asked == "Crash spike in production")
    #expect(whDistinct.jobTitle == "Investigate crash")

    let webhookDuplicateSender = makeEntry(
      sourceKind: .webhook,
      sourceLabel: "Deploy Hook",
      senderLabel: "deploy hook",
      asked: "Verify staging rollout",
      jobTitle: "Deploy Hook"
    )
    let whDup = BotNoticeDisplay.resolve(entry: webhookDuplicateSender)
    #expect(whDup.badgeLabel == "Deploy Hook")
    #expect(whDup.senderLabel == nil)
    #expect(whDup.asked == "Verify staging rollout")

    let channelNotice = makeEntry(
      sourceKind: .channel,
      sourceLabel: "  Telegram  ",
      senderLabel: "Alice",
      asked: "Fix iOS layout overflow",
      jobTitle: "Fix iOS layout overflow"
    )
    let chDisplay = BotNoticeDisplay.resolve(entry: channelNotice)
    #expect(chDisplay.badgeLabel == "Telegram")
    #expect(chDisplay.senderLabel == "Alice")
    #expect(chDisplay.asked == "Fix iOS layout overflow")
    #expect(chDisplay.jobTitle == "Fix iOS layout overflow")

    let fallbackProjectTitle = makeEntry(
      sourceKind: .channel,
      sourceLabel: "   ",
      senderLabel: "Bob",
      asked: "   ",
      jobTitle: "  \n ",
      projectName: "kettu-ios"
    )
    let fbDisplay = BotNoticeDisplay.resolve(entry: fallbackProjectTitle)
    #expect(fbDisplay.badgeLabel == nil)
    #expect(fbDisplay.senderLabel == "Bob")
    #expect(fbDisplay.asked == nil)
    #expect(fbDisplay.jobTitle == "kettu-ios")
  }

  @Test func normalizesSingleLineTextAndCountsWeightedDisplayUnits() {
    #expect(BotNoticeDisplay.singleLineText(nil) == nil)
    #expect(BotNoticeDisplay.singleLineText("  \n\t ") == nil)
    #expect(BotNoticeDisplay.singleLineText("\n  Nightly\t  CI  \nSecond line") == "Nightly CI")
    #expect(BotNoticeDisplay.collapsedText("  First\n  Second\tThird ") == "First Second Third")

    #expect(BotNoticeDisplay.displayUnits(of: "TG") == 2)
    #expect(BotNoticeDisplay.displayUnits(of: "Nightly CI") == 10)
    #expect(BotNoticeDisplay.displayUnits(of: "定时任务") == 8)
    #expect(BotNoticeDisplay.displayUnits(of: "CI 巡检") == 7)
    #expect(BotNoticeDisplay.displayUnits(of: "👨‍👩‍👧‍👦") == 2)
  }
}
