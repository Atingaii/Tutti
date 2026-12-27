import AppIntents
import KettuKit
import SwiftUI

/// Sends a message to a Bot's main chat and, when it answers soon, reads the answer out.
struct MessageBotIntent: AppIntent {
  static let title: LocalizedStringResource = "Message a Bot"
  static let description = IntentDescription("Send a message to one of your Bots, and hear what it says.")
  static let openAppWhenRun = false
  static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

  @Parameter(title: "Bot", requestValueDialog: "Which Bot?") var bot: BotChoice
  @Parameter(
    title: "Message", inputOptions: String.IntentInputOptions(multiline: true), requestValueDialog: "What should I say?"
  )
  var message: String

  static var parameterSummary: some ParameterSummary { Summary("Send \(\.$message) to \(\.$bot)") }

  @MainActor
  func perform() async throws -> some IntentResult & ReturnsValue<String?> & ProvidesDialog & ShowsSnippetView {
    let answer = try await HostActions.message(bot, message)
    let dialog: IntentDialog =
      answer.map { "\($0)" } ?? "Sent to \(bot.name). Its answer will be in Tutti."
    return .result(
      value: answer, dialog: dialog,
      view: BotSnippetView(key: bot.id, name: bot.name, sent: message, answer: answer))
  }
}

/// Starts a session in a project without opening Kettu.
struct StartSessionIntent: AppIntent {
  static let title: LocalizedStringResource = "Start a session"
  static let description = IntentDescription(
    "Start a session in a project with a first message. It uses the agent you last used there.")
  static let openAppWhenRun = false
  static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

  @Parameter(title: "Project", requestValueDialog: "In which project?") var project: ProjectChoice
  @Parameter(
    title: "Message", inputOptions: String.IntentInputOptions(multiline: true),
    requestValueDialog: "What should it do?")
  var message: String

  static var parameterSummary: some ParameterSummary { Summary("Start a session in \(\.$project) with \(\.$message)") }

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    try await HostActions.start(message, in: project)
    return .result(dialog: "Started in \(project.name).")
  }
}

/// Says how a project is going: who waits, who works, what is done.
struct ProjectSessionsIntent: AppIntent {
  static let title: LocalizedStringResource = "Get a project's sessions"
  static let description = IntentDescription("See what needs you, what is working and what is done in a project.")
  static let openAppWhenRun = false

  @Parameter(title: "Project", requestValueDialog: "Which project?") var project: ProjectChoice

  static var parameterSummary: some ParameterSummary { Summary("Get the sessions in \(\.$project)") }

  @MainActor
  func perform() async throws -> some IntentResult & ReturnsValue<[String]> & ProvidesDialog & ShowsSnippetView {
    try await AppLock.authorizeBackgroundIntent(reason: String(localized: "View sessions in \(project.name)"))
    guard let card = Glance.sessions()?.projects?.first(where: { $0.id == project.id }) else {
      throw HostActions.Failure.gone(project.name)
    }
    let dialog: IntentDialog =
      if card.needs == 1 {
        "1 needs you in \(card.name), and \(card.working) working."
      } else if card.needs > 0 {
        "\(card.needs) need you in \(card.name), and \(card.working) working."
      } else if card.working > 0 {
        "\(card.working) working in \(card.name). Nothing needs you."
      } else if card.unread > 0 {
        "\(card.unread) to read in \(card.name). Nothing is working."
      } else {
        "\(card.name) is quiet."
      }
    return .result(value: card.rows.map(\.spokenLine), dialog: dialog, view: ProjectSnippetView(project: card))
  }
}

/// What the actions do on a computer, through the connection a notification's answer uses.
@MainActor
enum HostActions {
  enum Failure: LocalizedError {
    case gone(String), offline(String), unsure(String)

    /// Why a message did not go, or that it may have.
    init(_ error: any Error, to name: String) {
      self = PendingSend.mayHaveArrived(error) ? .unsure(name) : .offline(name)
    }

    var errorDescription: String? {
      switch self {
      case .gone(let name): String(localized: "Tutti can't find \(name). Open Tutti once, then try again.")
      case .offline(let name): String(localized: "\(name) didn't answer. Check that its computer is on.")
      case .unsure(let name):
        String(
          localized: "\(name) didn't answer, so your message may have arrived. Look in Tutti before you send it again.")
      }
    }
  }

  /// How long an action waits for a Bot's answer; iOS ends it at 30 seconds.
  private nonisolated static let answerWithin: Duration = .seconds(18)

  static func message(_ bot: BotChoice, _ text: String) async throws -> String? {
    try await AppLock.authorizeBackgroundIntent(reason: String(localized: "Message \(bot.name)"))
    let place = bot.id.split(separator: "/", maxSplits: 1).map(String.init)
    guard place.count == 2, let signingId = signingId(place[0]) else { throw Failure.gone(bot.name) }
    let botId = place[1]
    do {
      return try await BackgroundResponder.sendMessage(
        signingHostId: signingId, app: NotificationsModel.shared.app, timeout: .seconds(27), to: botId
      ) { client, _ in
        let sent = try await client.sendBotMain(botId: botId, text: text)
        return await answer(in: sent.sessionId, client: client)
      }
    } catch {
      throw Failure(error, to: bot.name)
    }
  }

  static func start(_ text: String, in project: ProjectChoice) async throws {
    try await AppLock.authorizeBackgroundIntent(reason: String(localized: "Start a session in \(project.name)"))
    let place = project.id.split(separator: "\n", maxSplits: 1).map(String.init)
    let choices = AppGroup.container.flatMap { AppGroupFile.shareChoices(in: $0).read() }
    guard place.count == 2, let signingId = signingId(place[0]),
      let agentId = choices?.agentId(hostId: place[0], projectPath: place[1], projectName: project.name)
    else { throw Failure.gone(project.name) }
    let path = place[1]
    do {
      _ = try await BackgroundResponder.sendMessage(
        signingHostId: signingId, app: NotificationsModel.shared.app, timeout: .seconds(25), to: path
      ) { client, _ in
        try await client.createSession(agentId: agentId, projectPath: path, prompt: [.text(text)]).id
      }
    } catch {
      throw Failure(error, to: project.name)
    }
  }

  private static func signingId(_ hostId: String) -> String? {
    (NotificationsModel.shared.app?.knownHosts ?? KnownHostStore()).hosts.first { $0.id == hostId }?.signingId
  }

  /// What the Bot said to the last message once its turn ends; nil when it takes longer.
  private nonisolated static func answer(in sessionId: String, client: HostClient) async -> String? {
    let end = ContinuousClock.now + answerWithin
    while ContinuousClock.now < end {
      try? await Task.sleep(for: .seconds(1.5))
      guard let snapshot = try? await client.snapshot(sessionId), let thread = try? await ThreadState.reading(snapshot)
      else { continue }
      guard !thread.session.status.isRunning else { continue }
      for id in thread.order.reversed() {
        switch thread.byId[id] {
        case .agent(let entry) where !entry.markdown.isEmpty: return plain(ReplyCard.plain(entry.markdown))
        case .user: return nil
        default: continue
        }
      }
    }
    return nil
  }

  private nonisolated static func plain(_ markdown: String) -> String {
    let words =
      (try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
      .map { String($0.characters) } ?? markdown
    return String(words.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
  }
}

extension SessionsSnapshot.Row {
  /// The session and how it is, in one line for a shortcut to read out or show.
  nonisolated var spokenLine: String {
    if waits { return String(localized: "\(title): needs you") }
    if failed == true { return String(localized: "\(title): stopped") }
    if endedAt == nil { return String(localized: "\(title): working") }
    return String(localized: "\(title): done")
  }
}
