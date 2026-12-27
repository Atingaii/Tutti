import KettuKit
import SwiftUI

extension BotCard {
  /// How it is, in a word or two.
  var stateText: Text {
    switch state {
    case .needsYou: Text("Needs you")
    case .stopped: Text("Stopped")
    case .working: working > 1 ? Text("Working on \(working)") : Text("Working")
    case .done: Text("Done")
    case .paused: Text("Paused")
    case .free: Text("Free")
    case .offline: hostName.map { Text("\($0) is offline") } ?? Text("Offline")
    }
  }

  /// The line under it.
  func detail(now: Date) -> Text? {
    switch state {
    case .offline: since.map { Text("Since \(CardTime.since($0, now: now))") }
    default: line.flatMap { $0.isEmpty ? nil : Text(verbatim: $0) }
    }
  }
}

/// The ground a Bot's card is made of: its avatar's own color, gray while it cannot work, or the
/// picture's upper color when the avatar fills the card.
struct BotGround: View {
  let bot: BotCard?
  @Environment(\.faces) private var faces
  @Environment(\.colorScheme) private var scheme

  static func colors(_ bot: BotCard?, face: BotFace?, dark: Bool) -> [Color] {
    guard let bot, let face, bot.state != .offline else {
      return dark ? [Color(hex: 0x2A2A2E), Color(hex: 0x1C1C1F)] : [Color(hex: 0xF7F7F8), Color(hex: 0xE4E4E8)]
    }
    if face.shape == .picture, let top = face.tops?[bot.mood.rawValue] ?? face.tops?[BotMood.idle.rawValue] {
      return [Color(top), Color(top)]
    }
    let ends = face.isNight == true ? face.color.nightGround : face.color.ground(dark: dark)
    return ends.map { Color($0) }
  }

  var body: some View {
    LinearGradient(
      colors: Self.colors(bot, face: faces.face(bot?.id), dark: scheme == .dark), startPoint: UnitPoint(x: 0.37, y: 0),
      endPoint: UnitPoint(x: 0.63, y: 1))
  }
}

extension Color {
  init(_ color: CardColor) {
    self.init(.sRGB, red: color.red, green: color.green, blue: color.blue)
  }
}

/// Dark words on a light card, light ones on a dark one, whatever the phone's mode.
private struct OnBotGround: ViewModifier {
  let face: BotFace?
  @Environment(\.inks) private var inks
  @Environment(\.colorScheme) private var scheme

  func body(content: Content) -> some View {
    let dark = scheme == .dark || face?.shape == .picture || face?.isNight == true
    content
      .environment(\.inks, inks.isWhite ? inks : CardInks(kind: .onColor))
      .environment(\.colorScheme, dark ? .dark : .light)
  }
}

private struct BotCardLine: View {
  let bot: BotCard
  var size: CGFloat = 14
  /// Follows the state, such as how long it waits.
  var more: String?
  @Environment(\.inks) private var inks

  var body: some View {
    HStack(spacing: 5) {
      if bot.state == .working { StillDots(size: 12) }
      (more.map { bot.stateText + Text(verbatim: " · \($0)") } ?? bot.stateText)
        .cardText(.state, size: size, ink: ink)
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }
    .frame(height: 18)
  }

  private var ink: Color {
    switch bot.state {
    case .needsYou: inks.hot
    case .stopped: inks.danger
    default: inks.second
    }
  }
}

/// One Bot, small: its name, how it is, and its face looking out of the corner.
struct BotSmallCard: View {
  let bot: BotCard
  @Environment(\.faces) private var faces
  @Environment(\.cardDate) private var now

  var body: some View {
    let face = faces.face(bot.id)
    CardCanvas(size: .small) {
      if face?.shape == .picture { filled } else { standing(face) }
    }
    .modifier(OnBotGround(face: face))
    .accessibilityElement(children: .combine)
  }

  private func standing(_ face: BotFace?) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        Text(verbatim: bot.name).cardText(.name).lineLimit(1)
        Spacer(minLength: 0)
        if bot.state == .done { ReadMark() }
      }
      .frame(height: 21)
      BotCardLine(bot: bot)
      bot.detail(now: now)?.cardText(.small).lineLimit(1).padding(.top, 1)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 15)
    .padding(.top, 14)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(alignment: .bottomTrailing) {
      if face?.shape == .figure {
        FaceView(key: bot.id, mood: bot.mood, size: 122).offset(x: 4, y: 13)
      } else {
        FaceView(key: bot.id, mood: bot.mood, size: 113).offset(x: 1.5, y: 1.5)
      }
    }
  }

  private var filled: some View {
    VStack(alignment: .leading, spacing: 0) {
      Spacer(minLength: 0)
      HStack(spacing: 6) {
        Text(verbatim: bot.name).cardText(.name).lineLimit(1)
        if bot.state == .done { ReadMark() }
      }
      .frame(height: 21)
      BotCardLine(bot: bot)
    }
    .padding(.horizontal, 15)
    .padding(.bottom, 13)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    .background(alignment: .bottom) {
      LinearGradient(colors: [.black.opacity(0), .black.opacity(0.62)], startPoint: .top, endPoint: .bottom)
        .frame(height: 96)
    }
    .background { PictureFill(bot: bot) }
  }
}

/// A picture that fills its card.
private struct PictureFill: View {
  let bot: BotCard
  @Environment(\.faces) private var faces
  @Environment(\.inks) private var inks

  var body: some View {
    if let image = faces.image(bot.id, bot.mood, white: inks.isWhite, points: 170) {
      Image(uiImage: image).resizable().interpolation(.high).scaledToFill()
    }
  }
}

/// One Bot, medium: who it is on the left, what it asks, does or said on the right.
struct BotMediumCard: View {
  let bot: BotCard
  @Environment(\.faces) private var faces
  @Environment(\.cardDate) private var now

  var body: some View {
    let face = faces.face(bot.id)
    CardCanvas(size: .medium) {
      ZStack(alignment: .topLeading) {
        FaceView(key: bot.id, mood: bot.mood, size: 126)
          .offset(x: face?.shape == .figure ? -1 : 0, y: face?.shape == .figure ? 14 : 2)
          .frame(maxHeight: .infinity, alignment: .bottom)
        VStack(alignment: .leading, spacing: 0) {
          HStack(spacing: 6) {
            Text(verbatim: bot.name).cardText(.name).lineLimit(1)
            if bot.state == .done { ReadMark() }
          }
          .frame(height: 21)
          BotCardLine(bot: bot)
        }
        .frame(width: 112, alignment: .leading)
        .padding(.leading, 15)
        .padding(.top, 14)
        right.padding(EdgeInsets(top: 14, leading: 130, bottom: 14, trailing: 15))
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    .modifier(OnBotGround(face: face))
  }

  @ViewBuilder private var right: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let request = bot.request {
        let fit = request.commandFit(maxLines: 3, availableWidth: AskedSubject.CardCommandFit.widgetBotMediumWidth)
        RequestWords(
          row: request, title: 16, line: 13, codeLines: fit.fitsWhole ? fit.lines : 1, fitsWhole: fit.fitsWhole)
        Spacer(minLength: 4)
        InlineAnswers(row: request, allowsInline: fit.fitsWhole, gap: 6, font: 14.5)
      } else {
        if bot.state == .working, !bot.jobs.isEmpty {
          VStack(spacing: 0) {
            ForEach(bot.jobs.prefix(2)) { job in JobRow(row: job) }
          }
          .padding(.top, -3)
        } else if let said = bot.said ?? bot.line {
          Text(verbatim: said).font(.system(size: 15)).tracking(-0.2).lineSpacing(1.5)
            .modifier(InkText())
            .lineLimit(4)
        } else {
          bot.detail(now: now)?.cardText(.small, size: 15)
        }
        Spacer(minLength: 4)
        WriteField(bot: bot)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

/// One Bot, large: who it is, what it last said, what it has out, and a way to write to it.
struct BotLargeCard: View {
  let bot: BotCard
  @Environment(\.faces) private var faces
  @Environment(\.inks) private var inks
  @Environment(\.cardDate) private var now

  var body: some View {
    CardCanvas(size: .large) {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 4) {
          FaceView(key: bot.id, mood: bot.mood, size: 104)
          VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: bot.name).cardText(.name, size: 21).lineLimit(1)
            BotCardLine(bot: bot, size: 15, more: more)
          }
        }
        .frame(height: 92)
        .padding(.top, -6)
        .padding(.leading, -8)
        if let request = bot.request {
          asking(request)
        } else {
          talking
        }
      }
      .padding(16)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    .modifier(OnBotGround(face: faces.face(bot.id)))
  }

  private var more: String? {
    switch bot.state {
    case .needsYou, .stopped: bot.since.map { CardTime.ago($0, now: now) }
    case .working: bot.hostName
    default: nil
    }
  }

  @ViewBuilder private func asking(_ request: SessionsSnapshot.Row) -> some View {
    let fit = request.commandFit(maxLines: 2, availableWidth: AskedSubject.CardCommandFit.widgetBotLargeWidth)
    VStack(alignment: .leading, spacing: 0) {
      RequestWords(
        row: request, title: 17, line: 14, lines: 2, codeLines: fit.fitsWhole ? fit.lines : 1,
        fitsWhole: fit.fitsWhole)
      Spacer(minLength: 10)
      InlineAnswers(row: request, allowsInline: fit.fitsWhole)
    }
    .padding(14)
    .frame(height: 168)
    .modifier(Sheet())
    .padding(.top, 10)
    Spacer(minLength: 4)
    ForEach(bot.jobs.filter { $0.id != request.id }.prefix(2)) { job in JobRow(row: job) }
  }

  @ViewBuilder private var talking: some View {
    if let said = bot.said ?? bot.line {
      Text(verbatim: said).font(.system(size: 15)).tracking(-0.2).lineSpacing(2)
        .modifier(InkText())
        .lineLimit(bot.jobs.isEmpty ? 8 : 4)
        .padding(.top, 6)
        .padding(.horizontal, 2)
    } else {
      bot.detail(now: now)?.cardText(.small, size: 15).padding(.top, 6).padding(.horizontal, 2)
    }
    if !bot.jobs.isEmpty {
      VStack(spacing: 0) {
        ForEach(bot.jobs.prefix(2)) { job in
          if job.id != bot.jobs.first?.id { Hairline() }
          JobRow(row: job, height: 50)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 6)
      .modifier(Sheet())
      .padding(.top, 14)
    }
    Spacer(minLength: 4)
    WriteField(bot: bot, height: 44)
  }
}

private struct InkText: ViewModifier {
  @Environment(\.inks) private var inks
  func body(content: Content) -> some View { content.foregroundStyle(inks.ink) }
}

private struct Sheet: ViewModifier {
  @Environment(\.inks) private var inks
  func body(content: Content) -> some View {
    content.frame(maxWidth: .infinity, alignment: .leading)
      .background(inks.sheet, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
  }
}

/// What a request asks, why, and where it runs.
struct RequestWords: View {
  let row: SessionsSnapshot.Row
  let title: CGFloat
  let line: CGFloat
  var lines = 1
  /// The lines a command may take, when not `lines`: one that is allowed from here is drawn whole.
  var codeLines: Int?
  var fitsWhole = false
  @Environment(\.inks) private var inks

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(verbatim: row.heading).cardText(.title, size: title).lineLimit(row.command == nil ? 2 : lines)
      if let command = row.command {
        Text(verbatim: command).cardText(
          row.isCodeRequest ? .code : .small, size: row.isCodeRequest ? nil : line
        )
        .lineLimit(row.isCodeRequest ? codeLines ?? lines : lines)
        .minimumScaleFactor(row.commandScale(fitsWhole: fitsWhole))
        .padding(.top, 3)
      }
      if let caution = row.caution {
        Text(verbatim: caution).cardText(.caution).lineLimit(1).padding(.top, 3)
      }
      HStack(spacing: 8) {
        if let project = row.projectName { FolderName(name: project, repo: row.projectIsRepo == true) }
        if let computer = row.hostName { ComputerName(name: computer, platform: row.platform) }
      }
      .padding(.top, 5)
    }
  }
}

/// A Bot's job: the agent's mark, the session and its project, and how it goes.
struct JobRow: View {
  let row: SessionsSnapshot.Row
  var height: CGFloat = 38
  @Environment(\.inks) private var inks

  var body: some View {
    Link(destination: row.url) {
      HStack(spacing: 9) {
        RowLead(row: row, size: 19).frame(width: 20)
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: row.title).font(.system(size: 14, weight: .medium)).tracking(-0.2).foregroundStyle(inks.ink)
            .lineLimit(1)
          if let project = row.projectName {
            FolderName(name: project, repo: row.projectIsRepo == true, mark: 13, font: 12)
          } else if let computer = row.hostName {
            ComputerName(name: computer, platform: row.platform, font: 12)
          }
        }
        Spacer(minLength: 0)
        RowEnd(row: row)
      }
      .frame(height: height)
      .contentShape(Rectangle())
    }
  }
}

/// The way into a Bot's chat with the keyboard up.
struct WriteField: View {
  let bot: BotCard
  var height: CGFloat = 36
  @Environment(\.inks) private var inks

  var body: some View {
    Link(destination: bot.writeURL) {
      HStack {
        Text("Message \(bot.name)…").lineLimit(1)
        Spacer(minLength: 0)
      }
      .font(.system(size: height > 40 ? 16 : 15))
      .foregroundStyle(inks.third)
      .padding(.horizontal, 14)
      .frame(height: height)
      .background(inks.sheet, in: Capsule())
      .contentShape(Capsule())
    }
  }
}

/// Up to four Bots side by side, each on its own color.
struct BotsMediumCard: View {
  let bots: [BotCard]

  var body: some View {
    CardCanvas(size: .medium) {
      BotTiles(bots: bots).padding(14)
    }
  }
}

struct BotTiles: View {
  let bots: [BotCard]

  var body: some View {
    HStack(spacing: 8) {
      ForEach(bots.prefix(4)) { bot in
        Link(destination: bot.url) { BotTile(bot: bot) }
      }
      ForEach(0..<max(0, 4 - bots.count), id: \.self) { _ in Color.clear }
    }
    .frame(height: 142)
  }
}

private struct BotTile: View {
  let bot: BotCard
  @Environment(\.faces) private var faces
  @Environment(\.inks) private var inks
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let face = faces.face(bot.id)
    BotTileWords(bot: bot)
      .padding(.top, 11)
      .padding(.horizontal, 8)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      .background(alignment: .bottom) {
        FaceView(key: bot.id, mood: bot.mood, size: face?.shape == .figure ? 92 : 80)
          .offset(y: face?.shape == .figure ? 8 : -6)
      }
      .overlay(alignment: .topTrailing) {
        if bot.state == .done { ReadMark().padding(6) }
      }
      .modifier(OnBotGround(face: face))
      .background {
        if inks.isWhite { Color.white.opacity(0.11) } else { BotGround(bot: bot) }
      }
      .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
      .accessibilityElement(children: .combine)
  }
}

private struct BotTileWords: View {
  let bot: BotCard
  @Environment(\.inks) private var inks

  var body: some View {
    VStack(spacing: 1) {
      Text(verbatim: bot.name).font(.system(size: 14.5, weight: .semibold)).tracking(-0.2).foregroundStyle(inks.ink)
      short.font(.system(size: 12, weight: bot.state == .needsYou ? .medium : .regular))
        .foregroundStyle(bot.state == .needsYou ? inks.hot : bot.state == .stopped ? inks.danger : inks.second)
        .minimumScaleFactor(0.8)
    }
    .lineLimit(1)
  }

  private var short: Text {
    switch bot.state {
    case .offline: Text("Offline")
    case .working: Text("Working")
    default: bot.stateText
    }
  }
}

/// Up to four Bots, one under the other, with a line on each.
struct BotsLargeCard: View {
  let bots: [BotCard]

  var body: some View {
    CardCanvas(size: .large) {
      VStack(spacing: 0) {
        ForEach(bots.prefix(4)) { bot in
          if bot.id != bots.first?.id { Hairline() }
          Link(destination: bot.url) { BotCardRow(bot: bot) }
        }
        Spacer(minLength: 0)
      }
      .padding(16)
    }
  }
}

private struct BotCardRow: View {
  let bot: BotCard
  @Environment(\.inks) private var inks
  @Environment(\.cardDate) private var now

  var body: some View {
    HStack(spacing: 8) {
      FaceView(key: bot.id, mood: bot.mood, size: 78).padding(.leading, -6)
      VStack(alignment: .leading, spacing: 0) {
        Text(verbatim: bot.name).cardText(.name).frame(height: 21)
        bot.stateText.cardText(
          .state, ink: bot.state == .needsYou ? inks.hot : bot.state == .stopped ? inks.danger : inks.second)
        bot.detail(now: now)?.cardText(.small)
      }
      .lineLimit(1)
      Spacer(minLength: 0)
      switch bot.state {
      case .needsYou, .stopped: WaitMark()
      case .done: ReadMark()
      case .working: StillDots()
      case .free: if let since = bot.since { Text(verbatim: CardTime.ago(since, now: now)).cardText(.faint) }
      case .paused, .offline: Image(icon: .pause).font(.system(size: 14)).foregroundStyle(inks.third)
      }
    }
    .frame(height: 86.5)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }
}
