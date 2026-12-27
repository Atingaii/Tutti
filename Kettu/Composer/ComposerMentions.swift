import KettuKit
import SwiftUI

/// An `@` word at the caret: where its `@` is and what follows up to the caret, in UTF-16 units.
struct MentionQuery: Equatable {
  let start: Int
  let query: String

  /// Maximum backward scan distance when checking for an active `@` mention so huge single-line
  /// pastes without whitespace never scan tens of thousands of characters per keystroke.
  private static let maxScanUnits = 512

  /// The mention at the caret, when its word starts with `@`.
  static func at(_ text: String, caret: Int) -> MentionQuery? {
    let string = text as NSString
    guard caret > 0, caret <= string.length else { return nil }
    let whitespace = CharacterSet.whitespacesAndNewlines
    let floorIndex = max(0, caret - maxScanUnits)
    var start = caret
    while start > floorIndex {
      let codeUnit = string.character(at: start - 1)
      if let scalar = UnicodeScalar(codeUnit), whitespace.contains(scalar) { break }
      start -= 1
    }
    guard start < caret else { return nil }
    let firstUnit = string.character(at: start)
    guard firstUnit == 0x40 || firstUnit == 0xFF20 else { return nil }
    // Ensure the `@` stands at start of text or after whitespace (not mid-token past `floorIndex`).
    if start > 0 {
      let prevUnit = string.character(at: start - 1)
      guard let prevScalar = UnicodeScalar(prevUnit), whitespace.contains(prevScalar) else { return nil }
    }
    return MentionQuery(
      start: start, query: string.substring(with: NSRange(location: start + 1, length: caret - start - 1)))
  }

  /// The text with the mention replaced by `@name `, and the caret after it. Only what was typed
  /// up to the caret is replaced, so nothing after it is lost.
  func replaced(in text: String, with name: String) -> (text: String, caret: Int) {
    let string = text as NSString
    let before = string.substring(to: start) + "@" + name
    let after = string.substring(from: min(string.length, start + 1 + (query as NSString).length))
    let next = after.hasPrefix(" ") ? before + after : before + " " + after
    return (next, (before as NSString).length + 1)
  }

  /// The text with `@` put at the caret, at the start of a word, and the caret after it.
  static func insert(in text: String, at caret: Int) -> (text: String, caret: Int) {
    let string = text as NSString
    let at = min(caret, string.length)
    let before = string.substring(to: at)
    let sign = before.isEmpty || before.last?.isWhitespace == true ? "@" : " @"
    return (before + sign + string.substring(from: at), (before as NSString).length + (sign as NSString).length)
  }
}

/// The mention list over the composer while an `@` word is typed: other sessions and Bots, the files
/// the session used and the project's, its browser tabs, terminals and devices, and what plugins
/// offer.
struct MentionList: View {
  /// The session being written to, whose computer has the sessions and Bots; none while starting one.
  var model: SessionModel?
  var query = ""
  let rows: [MentionRow]
  let loading: Bool
  /// The session's open desktop browser tabs that match, under the files.
  var browserTabs: [SessionBrowserTab] = []
  /// The session's terminals and devices that match, under the browser tabs.
  var resources: [SessionResource] = []
  /// What the plugins' `@` sources found, a group each, under the rest.
  var plugins: [PluginMentionGroup] = []
  let pick: (MentionRow) -> Void
  /// Puts a word that says it all in the text, such as a session's or a Bot's.
  var write: (String) -> Void = { _ in }
  var pickBrowserTab: (SessionBrowserTab) -> Void = { _ in }
  var pickResource: (SessionResource) -> Void = { _ in }
  var pickPlugin: (PluginMentionGroup, PluginMentionItem) -> Void = { _, _ in }

  var body: some View {
    let sessions = model?.sessionsToMention(query) ?? []
    let bots = model?.botsToMention(query) ?? []
    let hasMatches =
      !sessions.isEmpty || !bots.isEmpty || !rows.isEmpty || !browserTabs.isEmpty || !resources.isEmpty
      || plugins.contains { !$0.items.isEmpty }
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        if !hasMatches {
          Group {
            if loading {
              ProgressView().frame(maxWidth: .infinity)
            } else {
              Text("Nothing matches").foregroundStyle(Palette.ink3)
            }
          }
          .font(.subheadline)
          .padding(12)
        }
        if !sessions.isEmpty { heading(Text("Sessions")) }
        ForEach(sessions) { summary in
          Button {
            write(String(SessionMentionDraft.token(summary.id).dropFirst()))
          } label: {
            HStack(spacing: 10) {
              AgentMark(summary.agentId, size: 18).frame(width: 20)
              VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: summary.shownTitle).font(Typography.scaled(16, relativeTo: .callout))
                  .foregroundStyle(Palette.ink)
                Text(verbatim: model?.mentionNote(summary) ?? "").font(Typography.scaled(12.5, relativeTo: .caption))
                  .foregroundStyle(Palette.ink3)
              }
              .lineLimit(1)
              Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
          }
          .buttonStyle(MenuCardRowStyle())
        }
        if !bots.isEmpty { heading(Text("Bots")) }
        ForEach(bots) { bot in
          Button {
            write(bot.handle)
          } label: {
            HStack(spacing: 10) {
              BotAvatarView(
                avatar: bot.avatar, size: 22, status: nil, host: model?.host, botId: bot.id, fallbackName: bot.name,
                ground: Palette.card
              )
              .frame(width: 22)
              Text(verbatim: bot.name).font(Typography.scaled(16, relativeTo: .callout)).foregroundStyle(Palette.ink)
              Spacer(minLength: 8)
              Text(verbatim: "@\(bot.handle)").font(Typography.scaled(14, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink3)
            }
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
          }
          .buttonStyle(MenuCardRowStyle())
        }
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
          if index == 0, row.used { heading(Text("Used in this session")) }
          if !row.used, index == 0 || rows[index - 1].used { heading(Text("Files")) }
          Button {
            pick(row)
          } label: {
            HStack(spacing: 10) {
              Group {
                if row.folder {
                  Image(icon: .folder).font(Typography.icon(15.5)).foregroundStyle(Palette.folder)
                } else {
                  FileMark(name: FilePath.name(row.path))
                }
              }
              .frame(width: 20)
              Text(verbatim: FilePath.name(row.path)).font(Typography.scaled(16, relativeTo: .callout)).foregroundStyle(
                Palette.ink
              )
              .lineLimit(1).layoutPriority(1)
              Spacer(minLength: 6)
              let folder = FilePath.folder(row.path)
              if !folder.isEmpty {
                Text(verbatim: folder).font(Typography.mono(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3)
                  .lineLimit(1).truncationMode(.head)
              }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
          }
          .buttonStyle(MenuCardRowStyle())
        }
        if !browserTabs.isEmpty { heading(Text("Browser tabs")) }
        ForEach(browserTabs) { tab in
          Button {
            pickBrowserTab(tab)
          } label: {
            HStack(spacing: 9) {
              Image(icon: .browser).font(Typography.icon(15.5))
                .foregroundStyle(Palette.ink2).frame(width: Typography.iconSpace(18))
              VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: tab.displayName).font(.system(size: 15)).foregroundStyle(Palette.ink).lineLimit(1)
                if let subtitle = tab.subtitle {
                  Text(verbatim: subtitle).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1)
                    .truncationMode(.middle)
                }
              }
              Spacer(minLength: 6)
              if tab.active {
                Circle().fill(Palette.online).frame(width: 6, height: 6)
                  .accessibilityHidden(true)
              }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, tab.subtitle == nil ? 0 : 4)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
          }
          .buttonStyle(MenuCardRowStyle())
          .accessibilityElement(children: .combine)
          .accessibilityLabel(browserTabLabel(tab))
        }
        if !resources.isEmpty { heading(Text("In this session")) }
        ForEach(resources) { resource in
          Button {
            pickResource(resource)
          } label: {
            HStack(spacing: 9) {
              Image(icon: resourceIcon(resource.kind)).font(Typography.icon(15.5))
                .foregroundStyle(Palette.ink2).frame(width: Typography.iconSpace(18))
              Text(verbatim: resource.name).font(.system(size: 15)).foregroundStyle(Palette.ink).lineLimit(1)
              Spacer(minLength: 6)
              Group {
                switch resource.kind {
                case .terminal:
                  resource.byUser ? Text("Terminal · opened by you") : Text("Terminal")
                case .device:
                  Text("Device")
                case .page:
                  Text("Page")
                }
              }
              .font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
          }
          .buttonStyle(MenuCardRowStyle())
        }
        PluginMentionSection(groups: plugins, pick: pickPlugin)
      }
      .padding(6)
    }
    .scrollBounceBehavior(.basedOnSize)
    .frame(maxHeight: 300)
    .fixedSize(horizontal: false, vertical: true)
    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    .background(Palette.raised.opacity(0.72), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    .kettuGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    .shadow(color: .black.opacity(0.12), radius: 20, y: 6)
  }

  private func heading(_ text: Text) -> some View {
    text.font(Typography.facts).foregroundStyle(Palette.ink3)
      .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 4)
  }

  private func resourceIcon(_ kind: SessionResource.Kind) -> ImageResource {
    switch kind {
    case .terminal: .terminal
    case .device: .phone
    case .page: .browser
    }
  }

  private func browserTabLabel(_ tab: SessionBrowserTab) -> Text {
    var parts = [tab.displayName]
    if let subtitle = tab.subtitle { parts.append(subtitle) }
    if tab.active { parts.append(String(localized: "Active")) }
    return Text(verbatim: parts.joined(separator: ", "))
  }
}

extension SessionModel {
  /// The computer's other sessions a message here can name, those of this project first and the
  /// latest before older ones. A Bot's chat names none: what it may read is its grants' to say.
  func sessionsToMention(_ query: String) -> [SessionSummary] {
    guard session?.origin != .botMain else { return [] }
    let words = query.lowercased()
    let project = projectPath
    return host.summaries.values
      .filter { other in
        other.origin == .user && other.parentId == nil && other.archivedAt == nil && other.id != id
          && (words.isEmpty || other.shownTitle.lowercased().contains(words))
      }
      .sorted { a, b in
        let (mine, theirs) = (a.projectPath == project, b.projectPath == project)
        return mine != theirs ? mine : a.updatedAt > b.updatedAt
      }
      .prefix(words.isEmpty ? 3 : 5).map(\.self)
  }

  /// The computer's Bots a message here can hand work to by their handle.
  func botsToMention(_ query: String) -> [BotView] {
    let words = query.lowercased()
    return host.bots
      .filter { bot in
        !bot.paused && !bot.handle.isEmpty
          && (words.isEmpty || bot.name.lowercased().contains(words) || bot.handle.lowercased().contains(words))
      }
      .prefix(words.isEmpty ? 2 : 4).map(\.self)
  }

  /// Where a session is and how it stands, under its title in the list.
  func mentionNote(_ summary: SessionSummary) -> String {
    let place = summary.scratch ? String(localized: "No project") : host.projectName(summary.projectPath)
    if summary.status.isRunning { return "\(place) \u{00B7} \(String(localized: "Running"))" }
    let at = Date(timeIntervalSince1970: summary.updatedAt / 1000)
    let time =
      Calendar.current.isDateInToday(at)
      ? at.formatted(date: .omitted, time: .shortened)
      : at.addingTimeInterval(host.clock.offset / 1000).formatted(.relative(presentation: .named))
    return "\(place) \u{00B7} \(time)"
  }
}

extension HostModel {
  /// A draft as it goes, its session words written out for the agent.
  func namingSessions(in text: String) -> String {
    SessionMentionDraft.write(text) { id in
      summary(id).map { found in
        let project = found.scratch ? "" : found.projectPath
        return (
          SessionMention(
            sessionId: id, projectPath: project, projectName: found.scratch ? "" : projectName(project),
            title: found.shownTitle), found.status.rawValue
        )
      }
    }
  }
}

/// A terminal, browser tab or device of the session that a message can mention, which lets the agent use it.
struct SessionResource: Identifiable, Hashable {
  enum Kind: Hashable { case terminal, device, page }

  let id: String
  let name: String
  let kind: Kind
  /// A terminal or browser tab the user opened, not the agent.
  var byUser = false

  init(id: String, name: String, kind: Kind, byUser: Bool = false) {
    self.id = id
    self.name = name
    self.kind = kind
    self.byUser = byUser
  }

  init(browserTab tab: SessionBrowserTab) {
    self.init(id: tab.id, name: tab.displayName, kind: .page, byUser: tab.by == .user)
  }

  var ref: ContentRef {
    switch kind {
    case .terminal: .terminal(id: id, name: name)
    case .device: .device(id: id, name: name)
    case .page: .page(tabId: id, name: name)
    }
  }

  var token: String {
    let prefix =
      switch kind {
      case .terminal: "terminal"
      case .device: "device"
      case .page: "page"
      }
    return DraftAttachments.surfaceToken(kind: prefix, id: id)
  }

  /// The session's terminals and devices whose name holds `query`.
  @MainActor static func of(_ model: SessionModel, matching query: String) -> [SessionResource] {
    var found: [SessionResource] = []
    if let terminals = TerminalsModel.of(model.host) {
      for info in terminals.terminals(in: nil) where info.sessionId == model.id && info.exitCode == nil {
        found.append(
          SessionResource(id: info.id, name: terminals.name(info), kind: .terminal, byUser: info.owner == nil))
      }
    }
    for device in MobileDevicesModel.of(model.host).devices(of: model.id) {
      found.append(SessionResource(id: device.id, name: device.name, kind: .device))
    }
    let words = query.lowercased()
    return words.isEmpty ? found : found.filter { $0.name.lowercased().contains(words) }
  }
}

/// Browsing the session's sent messages in the composer: which one the box holds, and the draft
/// it replaced, put back on leaving.
struct InputHistory: Equatable {
  /// The draft before the first message was brought in.
  let draft: String
  /// The message in the box, by its entry.
  var entryId: String
  /// What it says, so typing in it ends the browsing and keeps the text as a draft.
  var text: String

  /// The messages that can come back: sent by the user, with words, oldest first.
  static func messages(_ entries: [ThreadEntry]) -> [(id: String, text: String)] {
    timed(entries).map { ($0.id, $0.text) }
  }

  /// The same, with when each was sent where the host says.
  static func timed(_ entries: [ThreadEntry]) -> [(id: String, text: String, at: Double?)] {
    entries.compactMap { entry in
      guard case .user(let user) = entry, let text = text(of: user) else { return nil }
      return (user.id, text, user.at)
    }
  }

  /// What a message can bring back: its words, when the user sent it and it has some.
  static func text(of user: UserEntry) -> String? {
    guard user.from == nil, user.kettu != true, user.approval != true else { return nil }
    let text = SessionMentions.visibleText(user.content.plainText)
    return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
  }
}

/// History's line on the box's upper edge: which message of how many, and older, newer and close.
struct HistoryHeader: View {
  let index: Int
  let count: Int
  /// The host has messages before the first one read.
  let hasOlder: Bool
  let older: () -> Void
  let newer: () -> Void
  let close: () -> Void

  var body: some View {
    HStack(spacing: 6) {
      Image(icon: .history).font(Typography.icon(14))
      Text("History \(Text(verbatim: "\(index)/\(count)").monospacedDigit())")
      Spacer(minLength: 0)
      HStack(spacing: 2) {
        button(.chevronUp, Text("Older message"), action: older).disabled(index <= 1 && !hasOlder)
        button(.chevronDown, Text("Newer message"), action: newer)
        button(.close, Text("Back to your draft"), action: close)
      }
      .font(Typography.icon(15))
      .foregroundStyle(.secondary)
    }
    .font(.system(size: 12.5))
    .foregroundStyle(.tertiary)
    .padding(.leading, 8)
    .padding(.bottom, -6)
  }

  private func button(_ icon: ImageResource, _ label: Text, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(icon: icon).frame(width: 34, height: 28).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label)
  }
}
