import AppIntents
import KettuKit
import SwiftUI
import WidgetKit

// Control Center, the Lock Screen's two corners and the side button. The system draws a control
// from a symbol and two lines, so a Bot is its name here, not its face.

/// How many requests wait; opens the first of them.
struct RequestsControlWidget: ControlWidget {
  static let kind = "cn.sparkon.tutti.ios.control.requests"

  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: Self.kind, provider: RequestsControlProvider()) { needs in
      ControlWidgetButton(action: OpenWaitingRequestsControlIntent()) {
        Label {
          needs == 0 ? Text("All clear") : Text("\(needs) need you")
          Text(verbatim: "Tutti")
        } icon: {
          Image(icon: needs == 0 ? .checkCircle : .hand)
        }
      }
      .tint(Palette.fox)
    }
    .displayName("What needs you")
    .description("How many requests wait for you. Opens the first one.")
  }
}

struct NewSessionControlWidget: ControlWidget {
  static let kind = "cn.sparkon.tutti.ios.control.new-session"

  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: Self.kind) {
      ControlWidgetButton(action: OpenNewSessionControlIntent()) {
        Label {
          Text("New session")
        } icon: {
          Image(icon: .newSession)
        }
      }
      .tint(Palette.fox)
    }
    .displayName("New session")
    .description("Start a new session in Tutti.")
  }
}

/// One Bot and how it is; opens its chat.
struct BotControlWidget: ControlWidget {
  static let kind = "cn.sparkon.tutti.ios.control.bot"

  var body: some ControlWidgetConfiguration {
    AppIntentControlConfiguration(kind: Self.kind, provider: BotControlProvider()) { bot in
      ControlWidgetButton(action: OpenBotControlIntent(bot?.url)) {
        Label {
          Text(verbatim: bot?.name ?? String(localized: "Bot"))
          if let bot { bot.stateText }
        } icon: {
          Image(icon: .bot)
        }
      }
      .tint(Palette.fox)
    }
    .displayName("Bot")
    .description("Talk to a Bot.")
    .promptsForUserConfiguration()
  }
}

/// A new session in one project.
struct ProjectControlWidget: ControlWidget {
  static let kind = "cn.sparkon.tutti.ios.control.project"

  var body: some ControlWidgetConfiguration {
    AppIntentControlConfiguration(kind: Self.kind, provider: ProjectControlProvider()) { project in
      ControlWidgetButton(action: OpenProjectControlIntent(project?.newSessionURL)) {
        Label {
          Text("New session")
          if let project { Text(verbatim: project.name) }
        } icon: {
          Image(icon: .folder)
        }
      }
      .tint(Palette.fox)
    }
    .displayName("New session in a project")
    .description("Start a session in the project you pick.")
    .promptsForUserConfiguration()
  }
}

nonisolated struct RequestsControlProvider: ControlValueProvider {
  var previewValue: Int { 3 }
  func currentValue() async throws -> Int { Glance.sessions()?.needs ?? 0 }
}

struct BotControlConfiguration: ControlConfigurationIntent {
  static let title: LocalizedStringResource = "Bot"
  @Parameter(title: "Bot") var bot: BotChoice?
  init() {}
}

nonisolated struct BotControlProvider: AppIntentControlValueProvider {
  func previewValue(configuration: BotControlConfiguration) -> BotCard? { nil }
  func currentValue(configuration: BotControlConfiguration) async throws -> BotCard? {
    let bots = Glance.sessions()?.bots ?? []
    guard let bot = await configuration.bot else { return BotCard.ordered(bots).first }
    return bots.first { $0.id == bot.id }
  }
}

struct ProjectControlConfiguration: ControlConfigurationIntent {
  static let title: LocalizedStringResource = "Project"
  @Parameter(title: "Project") var project: ProjectChoice?
  init() {}
}

nonisolated struct ProjectControlProvider: AppIntentControlValueProvider {
  func previewValue(configuration: ProjectControlConfiguration) -> ProjectCard? { nil }
  func currentValue(configuration: ProjectControlConfiguration) async throws -> ProjectCard? {
    let projects = Glance.sessions()?.projects ?? []
    guard let project = await configuration.project else { return ProjectCard.ordered(projects).first }
    return projects.first { $0.id == project.id }
  }
}

struct OpenWaitingRequestsControlIntent: AppIntent {
  static let title: LocalizedStringResource = "Open what needs you"
  static let isDiscoverable = false

  func perform() async throws -> some IntentResult & OpensIntent {
    .result(opensIntent: OpenURLIntent(Glance.sessions()?.rows.first(where: \.waits)?.url ?? CardLink.home))
  }
}

struct OpenNewSessionControlIntent: AppIntent {
  static let title: LocalizedStringResource = "New session"
  static let isDiscoverable = false

  func perform() async throws -> some IntentResult & OpensIntent {
    .result(opensIntent: OpenURLIntent(CardLink.newSession))
  }
}

struct OpenBotControlIntent: AppIntent {
  static let title: LocalizedStringResource = "Open a Bot"
  static let isDiscoverable = false

  @Parameter(title: "Link") var link: URL?

  init() {}
  init(_ link: URL?) { self.link = link }

  func perform() async throws -> some IntentResult & OpensIntent {
    .result(opensIntent: OpenURLIntent(link ?? CardLink.home))
  }
}

struct OpenProjectControlIntent: AppIntent {
  static let title: LocalizedStringResource = "New session in a project"
  static let isDiscoverable = false

  @Parameter(title: "Link") var link: URL?

  init() {}
  init(_ link: URL?) { self.link = link }

  func perform() async throws -> some IntentResult & OpensIntent {
    .result(opensIntent: OpenURLIntent(link ?? CardLink.newSession))
  }
}
