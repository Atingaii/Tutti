import Foundation
import Testing

@testable import KettuKit

@Suite("Notification Sounds & Live Activity Sound Gating")
struct NotificationSoundTests {
  private let hostId = "abcdefghijklmnopqrstuvwxyz"

  // MARK: - Preset Resolution & Theme Override Precedence

  @Test func builtInDefaultPresetsMatchDesktopMapping() {
    let prefs = NotificationSoundPreferences()
    let emptyTheme = ThemeNotificationSoundsSnapshot()

    #expect(prefs.liveActivitySoundEnabled == true)
    #expect(prefs.resolvedSound(for: .approval, themeSounds: emptyTheme) == .named("kettu-sound-glass.caf"))
    #expect(prefs.resolvedSound(for: .turnEnded, themeSounds: emptyTheme) == .named("kettu-sound-pop.caf"))
    #expect(prefs.resolvedSound(for: .error, themeSounds: emptyTheme) == .named("kettu-sound-basso.caf"))
    #expect(prefs.resolvedSound(for: .bot, themeSounds: emptyTheme) == .named("kettu-sound-tink.caf"))
    #expect(prefs.resolvedSound(for: .subtask, themeSounds: emptyTheme) == .silent)

    #expect(
      prefs.apnsSoundMap(themeSounds: emptyTheme) == [
        "approval": "kettu-sound-glass.caf",
        "turnEnded": "kettu-sound-pop.caf",
        "error": "kettu-sound-basso.caf",
        "bot": "kettu-sound-tink.caf",
        "subtask": "none",
      ])
    #expect(KettuNotificationSoundPreset.builtInTones == [.glass, .pop, .tink, .chime, .basso])
    #expect(KettuNotificationSoundPreset.system.apnsSoundToken == "default")
    #expect(KettuNotificationSoundPreset.muted.apnsSoundToken == "none")
  }

  @Test func themeSoundsApplyByDefaultAndPerCategoryUserOverridesWin() {
    let theme = ThemeNotificationSoundsSnapshot(
      themeId: "arcade-theme",
      files: [
        "approval": "kettu-theme-approval-abc123.caf",
        "turnEnded": "kettu-theme-turnEnded-def456.wav",
        "error": "../unsafe-escape.wav",
        "bot": "kettu-theme-bot-112233.wav",
        "subtask": "kettu-theme-subtask-445566.wav",
      ])

    var prefs = NotificationSoundPreferences()
    // Without user overrides, every safe theme slot follows the theme; invalid path falls back to built-in default.
    #expect(prefs.resolvedSound(for: .approval, themeSounds: theme) == .named("kettu-theme-approval-abc123.caf"))
    #expect(prefs.resolvedSound(for: .turnEnded, themeSounds: theme) == .named("kettu-theme-turnEnded-def456.wav"))
    #expect(prefs.resolvedSound(for: .error, themeSounds: theme) == .named("kettu-sound-basso.caf"))
    #expect(prefs.resolvedSound(for: .bot, themeSounds: theme) == .named("kettu-theme-bot-112233.wav"))
    #expect(prefs.resolvedSound(for: .subtask, themeSounds: theme) == .named("kettu-theme-subtask-445566.wav"))

    // Manual override on individual slots beats the active theme while untouched slots still follow the theme.
    prefs.setOverride(.chime, for: .approval)
    prefs.setOverride(.system, for: .turnEnded)
    prefs.setOverride(.muted, for: .bot)
    #expect(prefs.hasAnyOverride == true)
    #expect(prefs.resolvedSound(for: .approval, themeSounds: theme) == .named("kettu-sound-chime.caf"))
    #expect(prefs.resolvedSound(for: .turnEnded, themeSounds: theme) == .systemDefault)
    #expect(prefs.resolvedSound(for: .bot, themeSounds: theme) == .silent)
    #expect(prefs.resolvedSound(for: .subtask, themeSounds: theme) == .named("kettu-theme-subtask-445566.wav"))

    // Clearing a single override returns only that category to the theme sound.
    prefs.setOverride(nil, for: .approval)
    #expect(prefs.resolvedSound(for: .approval, themeSounds: theme) == .named("kettu-theme-approval-abc123.caf"))
    #expect(prefs.resolvedSound(for: .turnEnded, themeSounds: theme) == .systemDefault)

    // Resetting all overrides restores full theme following.
    prefs.resetOverrides()
    #expect(prefs.hasAnyOverride == false)
    #expect(prefs.resolvedSound(for: .turnEnded, themeSounds: theme) == .named("kettu-theme-turnEnded-def456.wav"))
    #expect(prefs.resolvedSound(for: .bot, themeSounds: theme) == .named("kettu-theme-bot-112233.wav"))
  }

  // MARK: - Push Notification Sound Resolution & Security Preservation

  @Test func pushResolverHandlesAllFiveCategoriesPlanLimitsAndSecurityNotices() {
    var prefs = NotificationSoundPreferences()
    for scenario in KettuNotificationSoundScenario.allCases {
      prefs.setOverride(.muted, for: scenario)
    }
    let theme = ThemeNotificationSoundsSnapshot(
      themeId: "custom-theme",
      files: [
        "approval": "kettu-theme-approval-aaa111.wav",
        "error": "kettu-theme-error-bbb222.wav",
      ])

    // Even when every category is muted and a theme is active, device pairing & security notices
    // always remain on the iOS system default sound.
    let deviceReq = PushNotice(
      host: hostId, hostName: "Studio", tag: "dev-req", kind: .deviceRequest,
      requestId: "42", soundScenario: .approval)
    let reqDecision = NotificationSoundResolver.resolvePushNotification(
      notice: deviceReq, baseInterruptionLevel: .timeSensitive, isStale: false,
      preferences: prefs, themeSounds: theme)
    #expect(reqDecision.sound == .systemDefault)
    #expect(reqDecision.interruptionLevel == .timeSensitive)
    #expect(reqDecision.scenario == nil)

    let deviceJoined = PushNotice(
      host: hostId, hostName: "Studio", tag: "dev-join", kind: .deviceJoined,
      deviceId: "iphone-2", soundScenario: .turnEnded)
    let joinedDecision = NotificationSoundResolver.resolvePushNotification(
      notice: deviceJoined, baseInterruptionLevel: .active, isStale: false,
      preferences: prefs, themeSounds: theme)
    #expect(joinedDecision.sound == .systemDefault)
    #expect(joinedDecision.interruptionLevel == .active)
    #expect(joinedDecision.scenario == nil)

    // Plan limit "warning" / "reset" / nil keep system default; "reached" maps to `.error`.
    let defaultPrefs = NotificationSoundPreferences()
    let warningLimit = PushNotice(
      host: hostId, hostName: "Studio", tag: "lim-w", kind: .planLimit,
      agentId: "claude-code", limitLevel: "warning")
    let warningDecision = NotificationSoundResolver.resolvePushNotification(
      notice: warningLimit, baseInterruptionLevel: .active, isStale: false,
      preferences: defaultPrefs, themeSounds: ThemeNotificationSoundsSnapshot())
    #expect(warningDecision.sound == .systemDefault)
    #expect(warningDecision.scenario == nil)

    let reachedLimit = PushNotice(
      host: hostId, hostName: "Studio", tag: "lim-r", kind: .planLimit,
      agentId: "claude-code", limitLevel: "reached")
    let reachedDecision = NotificationSoundResolver.resolvePushNotification(
      notice: reachedLimit, baseInterruptionLevel: .timeSensitive, isStale: false,
      preferences: defaultPrefs, themeSounds: ThemeNotificationSoundsSnapshot())
    #expect(reachedDecision.sound == .named("kettu-sound-basso.caf"))
    #expect(reachedDecision.interruptionLevel == .timeSensitive)
    #expect(reachedDecision.scenario == .error)

    // Bot and subtask turn completions resolve via explicit scenario or local session origin.
    let botTurn = PushNotice(
      host: hostId, hostName: "Studio", tag: "bot-1", kind: .turnEnded, sessionId: "s-bot")
    let botDecision = NotificationSoundResolver.resolvePushNotification(
      notice: botTurn, baseInterruptionLevel: .active, isStale: false,
      preferences: defaultPrefs, themeSounds: ThemeNotificationSoundsSnapshot(),
      sessionOrigin: .botMain)
    #expect(botDecision.scenario == .bot)
    #expect(botDecision.sound == .named("kettu-sound-tink.caf"))

    let childTurn = PushNotice(
      host: hostId, hostName: "Studio", tag: "child-1", kind: .turnEnded, sessionId: "s-child")
    let childDecision = NotificationSoundResolver.resolvePushNotification(
      notice: childTurn, baseInterruptionLevel: .active, isStale: false,
      preferences: defaultPrefs, themeSounds: ThemeNotificationSoundsSnapshot(),
      sessionOrigin: .user, hasParentSession: true)
    #expect(childDecision.scenario == .subtask)
    #expect(childDecision.sound == .silent)
  }

  @Test func routineEndedPromotesPassiveOnlyWhenAudibleAndFresh() {
    let routine = PushNotice(
      host: hostId, hostName: "Studio", tag: "r-1", kind: .routineEnded, sessionId: "s-routine")
    let emptyTheme = ThemeNotificationSoundsSnapshot()

    // Default `.subtask` is `.muted`, so routine completion stays silent and `.passive`.
    let defaultPrefs = NotificationSoundPreferences()
    let silentDecision = NotificationSoundResolver.resolvePushNotification(
      notice: routine, baseInterruptionLevel: .passive, isStale: false,
      preferences: defaultPrefs, themeSounds: emptyTheme)
    #expect(silentDecision.sound == .silent)
    #expect(silentDecision.interruptionLevel == .passive)

    // When the user explicitly selects a tone for `.subtask`, fresh routine completion promotes to `.active`.
    var enabledPrefs = NotificationSoundPreferences()
    enabledPrefs.setOverride(.tink, for: .subtask)
    let audibleDecision = NotificationSoundResolver.resolvePushNotification(
      notice: routine, baseInterruptionLevel: .passive, isStale: false,
      preferences: enabledPrefs, themeSounds: emptyTheme)
    #expect(audibleDecision.sound == .named("kettu-sound-tink.caf"))
    #expect(audibleDecision.interruptionLevel == .active)

    // Stale delayed notifications always remain silent and `.passive` even when configured audible.
    let staleDecision = NotificationSoundResolver.resolvePushNotification(
      notice: routine, baseInterruptionLevel: .passive, isStale: true,
      preferences: enabledPrefs, themeSounds: emptyTheme)
    #expect(staleDecision.sound == .silent)
    #expect(staleDecision.interruptionLevel == .passive)
  }

  // MARK: - Live Activity State-Transition Sound Gating & Deduplication

  @Test func liveActivityGateStaysSilentWhileRunningAndAlertsOnKeyTransitions() {
    var gate = LiveActivitySoundGate()
    let prefs = NotificationSoundPreferences()
    let theme = ThemeNotificationSoundsSnapshot()
    let ledger = NotificationSoundLedger()
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    let running = LiveActivitySoundState(kind: .running, host: hostId, sessionId: "s1", agentId: "codex")
    // Initial running seed stays silent.
    #expect(
      gate.evaluate(
        next: running, existingDisplayed: nil, preferences: prefs, themeSounds: theme,
        ledger: ledger, isAppActive: true, isFocusedSession: false, now: t0) == .silent)
    // Repeated running progress refreshes remain strictly silent.
    #expect(
      gate.evaluate(
        next: running, existingDisplayed: running, preferences: prefs, themeSounds: theme,
        ledger: ledger, isAppActive: true, isFocusedSession: false, now: t0.addingTimeInterval(5)) == .silent)

    // Transition running -> waiting fires approval sound (`glass`).
    let waiting1 = LiveActivitySoundState(
      kind: .waiting, host: hostId, sessionId: "s1", agentId: "codex",
      requestId: "req-1", waitingCount: 1, scenario: .approval)
    let waitDecision = gate.evaluate(
      next: waiting1, existingDisplayed: running, preferences: prefs, themeSounds: theme,
      ledger: ledger, isAppActive: true, isFocusedSession: false, now: t0.addingTimeInterval(10))
    #expect(
      waitDecision
        == .alert(
          scenario: .approval,
          sound: .named("kettu-sound-glass.caf"),
          dedupeKey: NotificationSoundDedupeKey(specific: "perm:\(hostId):s1:req-1", broad: "perm-session:\(hostId):s1")
        ))

    // Duplicate sync of the same waiting request does not ring twice.
    #expect(
      gate.evaluate(
        next: waiting1, existingDisplayed: waiting1, preferences: prefs, themeSounds: theme,
        ledger: ledger, isAppActive: true, isFocusedSession: false, now: t0.addingTimeInterval(12)) == .silent)

    // Second request increases waitingCount -> rings again.
    let waiting2 = LiveActivitySoundState(
      kind: .waiting, host: hostId, sessionId: "s1", agentId: "codex",
      requestId: "req-2", waitingCount: 2, scenario: .approval)
    if case .alert(let scenario, let sound, _) = gate.evaluate(
      next: waiting2, existingDisplayed: waiting1, preferences: prefs, themeSounds: theme,
      ledger: ledger, isAppActive: true, isFocusedSession: false, now: t0.addingTimeInterval(15))
    {
      #expect(scenario == .approval)
      #expect(sound == .named("kettu-sound-glass.caf"))
    } else {
      Issue.record("Expected alert when a new waiting request increases waitingCount")
    }

    // Answering req-2 drops waitingCount back to 1 (unseen req-3 already queued behind it) -> stays silent.
    let waitingDecreased = LiveActivitySoundState(
      kind: .waiting, host: hostId, sessionId: "s1", agentId: "codex",
      requestId: "req-3", waitingCount: 1, scenario: .approval)
    #expect(
      gate.evaluate(
        next: waitingDecreased, existingDisplayed: waiting2, preferences: prefs, themeSounds: theme,
        ledger: ledger, isAppActive: true, isFocusedSession: false, now: t0.addingTimeInterval(18)) == .silent)

    // Transition back to running -> silent; then running -> ended (turn finished) -> fires `pop`.
    #expect(
      gate.evaluate(
        next: running, existingDisplayed: waitingDecreased, preferences: prefs, themeSounds: theme,
        ledger: ledger, isAppActive: true, isFocusedSession: false, now: t0.addingTimeInterval(20)) == .silent)

    let ended = LiveActivitySoundState(
      kind: .ended, host: hostId, sessionId: "s1", agentId: "codex",
      dismissKey: "ended:h1:s1:100", scenario: .turnEnded)
    if case .alert(let scenario, let sound, _) = gate.evaluate(
      next: ended, existingDisplayed: running, preferences: prefs, themeSounds: theme,
      ledger: ledger, isAppActive: true, isFocusedSession: false, now: t0.addingTimeInterval(25))
    {
      #expect(scenario == .turnEnded)
      #expect(sound == .named("kettu-sound-pop.caf"))
    } else {
      Issue.record("Expected alert on running -> ended transition")
    }

    // Transition to error and limit both use `.error` scenario (`basso`).
    let errored = LiveActivitySoundState(
      kind: .error, host: hostId, sessionId: "s2", agentId: "codex",
      dismissKey: "error:h1:s2:200", scenario: .error)
    if case .alert(let scenario, let sound, _) = gate.evaluate(
      next: errored, existingDisplayed: ended, preferences: prefs, themeSounds: theme,
      ledger: ledger, isAppActive: true, isFocusedSession: false, now: t0.addingTimeInterval(30))
    {
      #expect(scenario == .error)
      #expect(sound == .named("kettu-sound-basso.caf"))
    } else {
      Issue.record("Expected alert on error transition")
    }

    let limit = LiveActivitySoundState(
      kind: .limit, host: hostId, agentId: "claude-code",
      dismissKey: "limit:h1:claude-code:300", scenario: .error)
    if case .alert(let scenario, let sound, _) = gate.evaluate(
      next: limit, existingDisplayed: errored, preferences: prefs, themeSounds: theme,
      ledger: ledger, isAppActive: true, isFocusedSession: false, now: t0.addingTimeInterval(35))
    {
      #expect(scenario == .error)
      #expect(sound == .named("kettu-sound-basso.caf"))
    } else {
      Issue.record("Expected alert on limit transition")
    }
  }

  @Test func liveActivityGateHonorsToggleFocusedSessionMutedAndColdSeed() {
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    let theme = ThemeNotificationSoundsSnapshot()
    let ledger = NotificationSoundLedger()
    let running = LiveActivitySoundState(kind: .running, host: hostId, sessionId: "s1")
    let ended = LiveActivitySoundState(
      kind: .ended, host: hostId, sessionId: "s1", dismissKey: "ended:h1:s1:1", scenario: .turnEnded)

    // 1. Live Activity sound toggle OFF suppresses every transition.
    var gateOff = LiveActivitySoundGate()
    let disabledPrefs = NotificationSoundPreferences(liveActivitySoundEnabled: false)
    _ = gateOff.evaluate(
      next: running, existingDisplayed: nil, preferences: disabledPrefs, themeSounds: theme,
      ledger: ledger, isAppActive: true, isFocusedSession: false, now: t0)
    #expect(
      gateOff.evaluate(
        next: ended, existingDisplayed: running, preferences: disabledPrefs, themeSounds: theme,
        ledger: ledger, isAppActive: true, isFocusedSession: false, now: t0.addingTimeInterval(5)) == .silent)

    // 2. Actively focused session in foreground suppresses sound, while inactive/backgrounded app alerts.
    var gateFocus = LiveActivitySoundGate()
    let prefs = NotificationSoundPreferences()
    _ = gateFocus.evaluate(
      next: running, existingDisplayed: nil, preferences: prefs, themeSounds: theme,
      ledger: ledger, isAppActive: true, isFocusedSession: true, now: t0)
    #expect(
      gateFocus.evaluate(
        next: ended, existingDisplayed: running, preferences: prefs, themeSounds: theme,
        ledger: ledger, isAppActive: true, isFocusedSession: true, now: t0.addingTimeInterval(5)) == .silent)

    let ended2 = LiveActivitySoundState(
      kind: .ended, host: hostId, sessionId: "s1", dismissKey: "ended:h1:s1:2", scenario: .turnEnded)
    if case .alert(let scenario, _, _) = gateFocus.evaluate(
      next: ended2, existingDisplayed: running, preferences: prefs, themeSounds: theme,
      ledger: ledger, isAppActive: false, isFocusedSession: true, now: t0.addingTimeInterval(10))
    {
      #expect(scenario == .turnEnded)
    } else {
      Issue.record("Expected alert when app is inactive/backgrounded even if session was focused")
    }

    // 3. Subtask ended stays silent by default (`.muted`), and Bot ended fires `.bot` (`tink`).
    var gateScenarios = LiveActivitySoundGate()
    _ = gateScenarios.evaluate(
      next: running, existingDisplayed: nil, preferences: prefs, themeSounds: theme,
      ledger: ledger, isAppActive: true, isFocusedSession: false, now: t0)
    let subtaskEnded = LiveActivitySoundState(
      kind: .ended, host: hostId, sessionId: "sub1", dismissKey: "ended:h1:sub1:1", scenario: .subtask)
    #expect(
      gateScenarios.evaluate(
        next: subtaskEnded, existingDisplayed: running, preferences: prefs, themeSounds: theme,
        ledger: ledger, isAppActive: true, isFocusedSession: false, now: t0.addingTimeInterval(5)) == .silent)

    let botEnded = LiveActivitySoundState(
      kind: .ended, host: hostId, sessionId: "bot1", dismissKey: "ended:h1:bot1:1", scenario: .bot)
    if case .alert(let scenario, let sound, _) = gateScenarios.evaluate(
      next: botEnded, existingDisplayed: subtaskEnded, preferences: prefs, themeSounds: theme,
      ledger: ledger, isAppActive: true, isFocusedSession: false, now: t0.addingTimeInterval(10))
    {
      #expect(scenario == .bot)
      #expect(sound == .named("kettu-sound-tink.caf"))
    } else {
      Issue.record("Expected Bot ended Live Activity to use `.bot` (`tink`) sound")
    }

    // 4. Cold-launch hydration and foreground return never re-ring an already-displayed activity.
    var gateSeed = LiveActivitySoundGate()
    let existingWaiting = LiveActivitySoundState(
      kind: .waiting, host: hostId, sessionId: "s1", requestId: "req-existing", waitingCount: 1)
    #expect(
      gateSeed.evaluate(
        next: existingWaiting, existingDisplayed: existingWaiting, preferences: prefs, themeSounds: theme,
        ledger: ledger, isAppActive: true, isFocusedSession: false, now: t0) == .silent)

    gateSeed.resetForForegroundHandover()
    #expect(
      gateSeed.evaluate(
        next: existingWaiting, existingDisplayed: existingWaiting, preferences: prefs, themeSounds: theme,
        ledger: ledger, isAppActive: true, isFocusedSession: false, now: t0.addingTimeInterval(20)) == .silent)

    // Waiting request hydration (nil requestId -> hydrated requestId at same count) does not double-ring.
    var gateHydrate = LiveActivitySoundGate()
    _ = gateHydrate.evaluate(
      next: running, existingDisplayed: nil, preferences: prefs, themeSounds: theme,
      ledger: ledger, isAppActive: true, isFocusedSession: false, now: t0)
    let waitingNoReq = LiveActivitySoundState(
      kind: .waiting, host: hostId, sessionId: "s1", requestId: nil, waitingCount: 1)
    if case .alert = gateHydrate.evaluate(
      next: waitingNoReq, existingDisplayed: running, preferences: prefs, themeSounds: theme,
      ledger: ledger, isAppActive: true, isFocusedSession: false, now: t0.addingTimeInterval(2))
    {
      // Expected initial alert.
    } else {
      Issue.record("Expected initial waiting alert before requestId hydration")
    }
    let waitingHydrated = LiveActivitySoundState(
      kind: .waiting, host: hostId, sessionId: "s1", requestId: "req-1", waitingCount: 1)
    #expect(
      gateHydrate.evaluate(
        next: waitingHydrated, existingDisplayed: waitingNoReq, preferences: prefs, themeSounds: theme,
        ledger: ledger, isAppActive: true, isFocusedSession: false, now: t0.addingTimeInterval(3)) == .silent)
  }

  @Test func crossChannelDedupeLedgerPreventsDoubleRingWithoutBlockingDistinctRequests() {
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    let prefs = NotificationSoundPreferences()
    let theme = ThemeNotificationSoundsSnapshot()
    let running = LiveActivitySoundState(kind: .running, host: hostId, sessionId: "s1")

    // Regular push notification sounded for req-1.
    let pushNotice1 = PushNotice(
      host: hostId, hostName: "Studio", tag: "p1", kind: .permission, sessionId: "s1", requestId: "req-1")
    let pushKey1 = NotificationSoundDedupeKey(notice: pushNotice1)!
    var ledger = NotificationSoundLedger()
    ledger.record(pushKey1, source: .push, now: t0)

    // A push entry does NOT register as `.liveActivity`, so foreground willPresent won't self-suppress.
    #expect(ledger.containsMatch(for: pushKey1, from: .push, now: t0.addingTimeInterval(1)) == true)
    #expect(ledger.containsMatch(for: pushKey1, from: .liveActivity, now: t0.addingTimeInterval(1)) == false)

    // Live Activity transitioning to the same req-1 within the window is suppressed.
    var gate = LiveActivitySoundGate()
    _ = gate.evaluate(
      next: running, existingDisplayed: nil, preferences: prefs, themeSounds: theme,
      ledger: ledger, isAppActive: true, isFocusedSession: false, now: t0)
    let waiting1 = LiveActivitySoundState(
      kind: .waiting, host: hostId, sessionId: "s1", requestId: "req-1", waitingCount: 1)
    #expect(
      gate.evaluate(
        next: waiting1, existingDisplayed: running, preferences: prefs, themeSounds: theme,
        ledger: ledger, isAppActive: true, isFocusedSession: false, now: t0.addingTimeInterval(2)) == .silent)

    // A distinct second request (req-2) in the same session 3s later is NOT suppressed.
    let waiting2 = LiveActivitySoundState(
      kind: .waiting, host: hostId, sessionId: "s1", requestId: "req-2", waitingCount: 2)
    if case .alert(_, _, let dedupeKey2) = gate.evaluate(
      next: waiting2, existingDisplayed: waiting1, preferences: prefs, themeSounds: theme,
      ledger: ledger, isAppActive: true, isFocusedSession: false, now: t0.addingTimeInterval(3))
    {
      // Recording Live Activity alert suppresses a subsequent foreground push for req-2.
      ledger.record(dedupeKey2!, source: .liveActivity, now: t0.addingTimeInterval(3))
      let pushNotice2 = PushNotice(
        host: hostId, hostName: "Studio", tag: "p2", kind: .permission, sessionId: "s1", requestId: "req-2")
      #expect(
        ledger.containsMatch(
          for: NotificationSoundDedupeKey(notice: pushNotice2)!,
          from: .liveActivity,
          now: t0.addingTimeInterval(5)) == true)
    } else {
      Issue.record("Expected distinct request req-2 to alert despite earlier req-1 push")
    }

    // Redacted Live Activity without requestId still deduplicates against the broad session key.
    let redactedKey = NotificationSoundDedupeKey(
      liveActivity: LiveActivitySoundState(
        kind: .waiting, host: hostId, sessionId: "s1", requestId: nil, waitingCount: 1))!
    #expect(ledger.containsMatch(for: redactedKey, from: .push, now: t0.addingTimeInterval(5)) == true)

    // Entries expire cleanly past the 30s dedupe window.
    #expect(
      ledger.containsMatch(
        for: pushKey1, from: .push, now: t0.addingTimeInterval(NotificationSoundLedger.defaultWindow + 1))
        == false)
  }

  // MARK: - Persistence & Wire Serialization

  @Test func soundPreferencesAndLedgerPersistThroughAppGroupFiles() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kettu-sound-tests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }

    var prefs = NotificationSoundPreferences(liveActivitySoundEnabled: false)
    prefs.setOverride(.chime, for: .approval)
    prefs.setOverride(.system, for: .error)
    prefs.setOverride(.muted, for: .turnEnded)

    let prefsFile = AppGroupFile.notificationSounds(in: dir)
    try prefsFile.write(prefs)
    let loaded = try #require(prefsFile.read())
    #expect(loaded == prefs)

    // Corrupt/partial JSON drops invalid entries instead of failing whole file decode.
    let partialJSON = Data(
      """
      {
        "overrides": {
          "approval": "chime",
          "unknownScenario": "glass",
          "error": "invalidPreset"
        }
      }
      """.utf8)
    let resilient = try JSONDecoder().decode(NotificationSoundPreferences.self, from: partialJSON)
    #expect(resilient.liveActivitySoundEnabled == true)
    #expect(resilient.override(for: .approval) == .chime)
    #expect(resilient.override(for: .error) == nil)
    #expect(resilient.overrides.count == 1)

    // Ledger persists, merges, prunes, and bounds size.
    let ledgerFile = AppGroupFile.notificationSoundLedger(in: dir)
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    var ledger = NotificationSoundLedger()
    for i in 0..<(NotificationSoundLedger.maxEntries + 8) {
      ledger.record(
        NotificationSoundDedupeKey(broad: "ended:\(hostId):s-\(i)"),
        source: .push,
        now: now.addingTimeInterval(Double(i) * 0.1))
    }
    try ledgerFile.write(ledger)
    let loadedLedger = try #require(ledgerFile.read())
    #expect(loadedLedger.entries.count == NotificationSoundLedger.maxEntries)
  }

  @Test func hostNotificationUpdateSerializesSoundSettingsAndPushNoticePreservesLimitLevel() throws {
    let soundMap = NotificationSoundPreferences().apnsSoundMap(themeSounds: ThemeNotificationSoundsSnapshot())
    let update = NotificationsUpdate(
      liveActivityProgress: true,
      liveActivitySound: false,
      liveActivitySounds: soundMap)
    let json = update.json
    #expect(json["choices"]?["liveActivitySound"] == .bool(false))
    #expect(json["choices"]?["liveActivitySounds"]?["approval"] == .string("kettu-sound-glass.caf"))
    #expect(json["choices"]?["liveActivitySounds"]?["subtask"] == .string("none"))

    // Legacy host choices without new fields still decode cleanly.
    let legacyJSON = Data(
      """
      {
        "permission": true,
        "turnEnded": true,
        "errors": true,
        "routines": false,
        "onlyAway": true,
        "details": true,
        "muted": []
      }
      """.utf8)
    let legacyChoices = try JSONDecoder().decode(NotificationChoices.self, from: legacyJSON)
    #expect(legacyChoices.liveActivitySound == nil)
    #expect(legacyChoices.liveActivitySounds == nil)

    // Newer host choices echoing sound fields decode cleanly.
    let modernJSON = Data(
      """
      {
        "permission": true,
        "turnEnded": true,
        "errors": true,
        "routines": false,
        "onlyAway": true,
        "details": true,
        "muted": [],
        "liveActivitySound": false,
        "liveActivitySounds": { "approval": "kettu-sound-chime.caf", "subtask": "none" }
      }
      """.utf8)
    let modernChoices = try JSONDecoder().decode(NotificationChoices.self, from: modernJSON)
    #expect(modernChoices.liveActivitySound == false)
    #expect(modernChoices.liveActivitySounds == ["approval": "kettu-sound-chime.caf", "subtask": "none"])

    // PushContent carries limitLevel into PushNotice and survives userInfo round-trip.
    let limitContent = try #require(
      PushContent.unsealed([
        "v": 1,
        "host": .string(hostId),
        "hostName": "Studio Mac",
        "at": 1_700_000_000_000,
        "tag": "limit-reached-1",
        "kind": "plan-limit",
        "agentId": "claude-code",
        "limitLevel": "reached",
      ]))
    let notice = try #require(PushNotice(limitContent))
    #expect(notice.limitLevel == "reached")
    let restored = try #require(PushNotice(userInfo: notice.userInfo))
    #expect(restored.limitLevel == "reached")
    #expect(KettuNotificationSoundScenario.scenario(for: restored) == .error)
  }
}
