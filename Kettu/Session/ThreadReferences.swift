import KettuKit
import SwiftUI
import UIKit

extension EnvironmentValues {
  /// Finds the sessions and Bot requests a thread's text names; nil outside a thread, where a
  /// `kettu://` link and an id stay as they are.
  @Entry var threadRefs: ThreadRefDirectory?
}

/// A part of a reference put into a text before it is drawn. The text carries what it shows, so a
/// text kept for reuse is made again only when a reference in it reads differently.
nonisolated struct ThreadRefPart: Hashable, Sendable {
  enum Role: Hashable, Sendable {
    /// The live status mark, with the state in words for VoiceOver.
    case mark(ThreadRefMark, spoken: String)
    /// The session icon of a session the user referenced.
    case icon
    /// The OS platform icon of a computer the user referenced.
    case hostIcon(platform: String)
    case title
    /// Computer display name on an inline computer chip.
    case hostName
    /// Said quietly after the title: the project, the computer, or that it is not listed.
    case detail
  }

  var role: Role
  /// Archived, or on a computer that is offline.
  var dim = false
  /// Set on the parts of one session in a sent message, which draws them on a chip.
  var chip: Int?
}

nonisolated enum ThreadRefAttribute: AttributedStringKey {
  typealias Value = ThreadRefPart
  static let name = "KettuThreadRef"
}

/// The sessions and computers a sent message references and the project its thread is in.
struct SentSessions {
  let mentions: SessionMentions?
  let hosts: ParsedHostMentionsPrompt?
  var projectPath: String?

  var hostsById: [String: HostMentionRef] { hosts?.hostsById ?? [:] }

  /// Restores any placed session markers and computer tokens back to readable text (e.g. for code
  /// blocks, quote lines, or outside a thread).
  func restored(_ text: String) -> String {
    let afterSessions = mentions?.restored(text) ?? text
    guard let hosts else { return afterSessions }
    return HostMentionPrompt.expandTokens(in: afterSessions, hostsById: hosts.hostsById)
  }

  /// A message's Markdown with its sessions' and computers' places, without the trailing blocks
  /// that list them for the agent.
  static func read(_ message: String, in projectPath: String?) -> (markdown: String, sent: SentSessions?) {
    let sessionMentions = SessionMentions(message)
    let afterSessions = sessionMentions?.text ?? message
    let hostMentions = HostMentionPrompt.split(afterSessions)
    let afterHosts = hostMentions?.text ?? afterSessions
    guard sessionMentions != nil || hostMentions != nil else { return (message, nil) }
    let placedSessions: SessionMentions? = sessionMentions.map {
      var copy = $0
      copy.text = afterHosts
      return copy
    }
    let shown = placedSessions?.placed ?? afterHosts
    return (shown, SentSessions(mentions: placedSessions, hosts: hostMentions, projectPath: projectPath))
  }
}

/// The records a thread on one computer can name: what this device already lists of every paired
/// computer, the thread's own first. It never asks a computer about an id.
final class ThreadRefDirectory {
  private unowned let host: HostModel

  init(host: HostModel) { self.host = host }

  private var hosts: [HostModel] {
    [host] + (host.app?.hosts.filter { $0.id != host.id } ?? [])
  }

  private func computer(_ id: String?) -> HostModel? { id.flatMap { id in hosts.first { $0.id == id } } }

  func find(_ target: ThreadRefTarget) -> ThreadRefRecord? {
    ThreadRefs.find(
      target,
      in: hosts.map { host in
        ThreadRefSource(
          id: host.id, hostIds: Set([host.id, host.relayId].compactMap(\.self)), session: { host.summary($0) },
          request: { host.botRequest($0) }, work: { host.botRequest(ofSession: $0) })
      })
  }

  // MARK: Opening

  /// Opens the session or the job a link names, when this device lists it, or the artifact one
  /// names, whose viewer says so when the computer has none. The link is an agent's: it can lead
  /// to such a page and do nothing else.
  func open(_ url: URL) -> Bool {
    if let id = Artifacts.id(link: url.absoluteString), let app = host.app {
      Self.dismissSheets()
      app.open(.artifact(hostId: host.id, id: id, sheet: nil))
      return true
    }
    guard let target = ThreadRefs.parse(link: url.absoluteString), let record = find(target), let app = host.app else {
      return false
    }
    if let session = record.session, let computer = computer(record.hostId) {
      Self.dismissSheets()
      let ref = SessionRef(hostId: computer.id, sessionId: session.id)
      if session.isBotMain, let owner = session.bot, let found = app.resolveBot(for: owner, fallbackHost: computer),
        let chat = found.bot.chats?.first(where: { $0.sessionId == session.id })
      {
        app.open(.botChat(BotChatRoute(hostId: found.host.id, botId: found.bot.id, chatId: chat.id)))
      } else {
        app.open(ref, regular: app.regular)
      }
      return true
    }
    if let request = record.request, let home = record.homeId {
      Self.dismissSheets()
      app.open(.botTask(hostId: home, botId: request.botId, requestId: request.id))
      return true
    }
    return false
  }

  /// A page opens under a sheet, such as the whole message, so the sheet makes way.
  private static func dismissSheets() {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let scene = scenes.first { $0.activationState == .foregroundActive }
    guard let root = scene?.keyWindow?.rootViewController, root.presentedViewController != nil else { return }
    root.dismiss(animated: true)
  }

  // MARK: Putting references into a text

  /// The text with each reference to a listed record put in place of its link or its id, and each
  /// session of a sent message in its place.
  func linking(_ text: AttributedString, sent: SentSessions? = nil) -> AttributedString {
    let runs = Array(text.runs)
    guard runs.contains(where: { Self.mayName($0, in: text, sent: sent) }) else { return text }
    var out = AttributedString()
    var chips = 0
    var index = 0
    while index < runs.count {
      let run = runs[index]
      index += 1
      if let link = run.link {
        guard let target = ThreadRefs.parse(link: link.absoluteString) else {
          out += text[run.range]
          continue
        }
        // Words of several styles are one link in as many runs.
        var end = run.range.upperBound
        while index < runs.count, runs[index].link == link {
          end = runs[index].range.upperBound
          index += 1
        }
        out += reference(target, words: AttributedString(text[run.range.lowerBound..<end]))
        continue
      }
      let string = String(text[run.range].characters)
      let code = run.inlinePresentationIntent?.contains(.code) == true
      if code, let target = ThreadRefs.parse(inlineCode: string), let record = find(target) {
        out += reference(target, record, words: nil, base: run.attributes)
      } else if let sent,
        let pieces = sent.mentions?.pieces(of: string)
          ?? (sent.hosts != nil && string.contains("[[host:") ? [.words(string)] : nil)
      {
        guard !code else {
          out += AttributedString(sent.restored(string), attributes: run.attributes)
          continue
        }
        let hostsById = sent.hostsById
        for piece in pieces {
          switch piece {
          case .words(let words):
            out += linkingHosts(in: words, hostsById: hostsById, chips: &chips, base: run.attributes)
          case .session(let at):
            if let session = sent.mentions?.sessions[at] {
              out += mention(session, in: sent.projectPath, chip: chips, base: run.attributes)
              chips += 1
            }
          }
        }
      } else {
        out += text[run.range]
      }
    }
    return out
  }

  /// Told apart cheaply, since every text of a thread is asked at each drawing.
  private static func mayName(_ run: AttributedString.Runs.Run, in text: AttributedString, sent: SentSessions?) -> Bool
  {
    if let link = run.link { return link.scheme == "kettu" }
    guard sent == nil else { return true }
    guard run.inlinePresentationIntent?.contains(.code) == true else { return false }
    return ThreadRefs.parse(inlineCode: String(text[run.range].characters)) != nil
  }

  private func reference(_ target: ThreadRefTarget, words: AttributedString) -> AttributedString {
    let label = String(words.characters)
    let base = words.runs.first?.attributes ?? AttributeContainer()
    if let record = find(target) {
      return reference(target, record, words: ThreadRefs.isBare(label: label, of: target) ? nil : words, base: base)
    }
    // Not on this device's lists: the words stay, open nothing and say so once the lists are read.
    var plain = label.allSatisfy(\.isWhitespace) ? AttributedString(target.id, attributes: base) : words
    plain.link = nil
    guard host.loaded else { return plain }
    var quiet = base
    quiet.link = nil
    quiet[ThreadRefAttribute.self] = ThreadRefPart(role: .detail)
    return plain + AttributedString(" · " + String(localized: "not listed"), attributes: quiet)
  }

  private func reference(
    _ target: ThreadRefTarget, _ record: ThreadRefRecord, words: AttributedString?, base: AttributeContainer
  ) -> AttributedString {
    let computer = computer(record.hostId)
    let mark = record.mark
    let part = ThreadRefPart(role: .title, dim: record.archived || computer?.state.isConnected != true)
    var base = base
    base.link = URL(string: target.link)
    base.inlinePresentationIntent?.remove(.code)

    var out = Self.piece("\u{FFFC}", .mark(mark, spoken: Self.state(record, mark)), part, base)
    if var words {
      words.link = base.link
      words[ThreadRefAttribute.self] = part
      for run in words.runs where run.inlinePresentationIntent?.contains(.code) == true {
        words[run.range].inlinePresentationIntent?.remove(.code)
      }
      out += words
    } else {
      out += Self.piece(ReferenceLook.clipped(title(record)), .title, part, base)
    }
    if record.hostId != host.id, let name = hostName(record) { out += Self.piece(" · " + name, .detail, part, base) }
    return out
  }

  /// A session of a sent message: its icon and title, its project when that is another than the
  /// thread's, and its computer when that is another. One off the lists keeps the title it was sent
  /// with and opens nothing.
  private func mention(
    _ session: SessionMention, in projectPath: String?, chip: Int, base: AttributeContainer
  ) -> AttributedString {
    let record = find(session.target)
    let part = ThreadRefPart(role: .title, dim: record == nil, chip: chip)
    var base = base
    base.link = record == nil ? nil : URL(string: session.target.link)
    let title = record?.session?.title.flatMap { $0.isEmpty ? nil : $0 } ?? session.title
    var details: [String] = []
    let elsewhere = record.map { $0.hostId != host.id } ?? (session.hostId != nil)
    if !session.projectPath.isEmpty, elsewhere || session.projectPath != projectPath {
      details.append(computer(record?.hostId)?.projectName(session.projectPath) ?? session.projectName)
    }
    if elsewhere, let name = record.flatMap(hostName) ?? session.hostName { details.append(name) }
    return Self.piece("\u{FFFC}", .icon, part, base) + Self.piece(ReferenceLook.clipped(title), .title, part, base)
      + (details.isEmpty
        ? AttributedString() : Self.piece(" · " + details.joined(separator: " · "), .detail, part, base))
  }

  /// Replaces resolved `[[host:<id>]]` tokens inside a plain text stretch with inline computer
  /// chip parts (OS mark + computer name).
  private func linkingHosts(
    in text: String,
    hostsById: [String: HostMentionRef],
    chips: inout Int,
    base: AttributeContainer
  ) -> AttributedString {
    guard !hostsById.isEmpty else { return AttributedString(text, attributes: base) }
    let tokens = HostMentionPrompt.findTokens(in: text) { hostsById[$0] }
    guard !tokens.isEmpty else { return AttributedString(text, attributes: base) }
    var out = AttributedString()
    var cursor = text.startIndex
    for token in tokens {
      if cursor < token.range.lowerBound {
        out += AttributedString(String(text[cursor..<token.range.lowerBound]), attributes: base)
      }
      var chipBase = base
      chipBase.link = nil
      let part = ThreadRefPart(role: .hostName, dim: false, chip: chips)
      out += Self.piece("\u{FFFC}", .hostIcon(platform: token.host.platform), part, chipBase)
      out += Self.piece(ReferenceLook.clipped(token.host.name), .hostName, part, chipBase)
      chips += 1
      cursor = token.range.upperBound
    }
    if cursor < text.endIndex {
      out += AttributedString(String(text[cursor..<text.endIndex]), attributes: base)
    }
    return out
  }

  private static func piece(
    _ text: String, _ role: ThreadRefPart.Role, _ part: ThreadRefPart, _ base: AttributeContainer
  ) -> AttributedString {
    var attributes = base
    var part = part
    part.role = role
    attributes[ThreadRefAttribute.self] = part
    return AttributedString(text, attributes: attributes)
  }

  // MARK: Words

  private func title(_ record: ThreadRefRecord) -> String {
    let title = record.session.map(\.shownTitle) ?? record.request?.title ?? ""
    return title.isEmpty ? record.request?.projectName ?? "" : title.replacing("\n", with: " ")
  }

  private func hostName(_ record: ThreadRefRecord) -> String? {
    computer(record.hostId)?.displayName ?? record.request.map(\.targetHostName).flatMap { $0.isEmpty ? nil : $0 }
  }

  private static func state(_ record: ThreadRefRecord, _ mark: ThreadRefMark) -> String {
    // Delivered work that waits for a choice needs the user, whatever its own status says.
    if let request = record.request, mark != .waiting { return BotV2Labels.requestStatusLabel(request.status).text }
    return mark.label
  }

  /// What a long press shows of the record a link names.
  func card(_ url: URL) -> ThreadRefCard? {
    guard let target = ThreadRefs.parse(link: url.absoluteString), let record = find(target) else { return nil }
    let computer = computer(record.hostId)
    let session = record.session
    let request = record.request
    let bot = (request?.botId ?? session?.bot?.botId).flatMap { id in
      computer?.bot(id)?.name ?? self.computer(record.homeId)?.bot(id)?.name ?? session?.bot?.botName
    }
    let project: String? =
      if let session {
        session.scratch ? String(localized: "No project") : computer?.projectName(session.projectPath)
      } else {
        request?.projectName
      }
    let agentId = session?.agentId ?? request?.agentId ?? ""
    let modelId = session?.model ?? request?.model
    let model = modelId.map { computer?.modelTitle($0, agentId: agentId).words ?? $0 }
    let state: [String?] = [
      Self.state(record, record.mark), record.archived ? String(localized: "Archived") : nil,
      computer?.state.isConnected == true ? nil : String(localized: "Computer offline"),
    ]
    let lines = [[project, bot, hostName(record)], [computer?.agentName(agentId), model]]
    return ThreadRefCard(
      id: target.id, link: target.link, mark: record.mark, title: title(record), state: Self.joined(state),
      agentId: agentId, place: Self.joined(lines[0]), agent: Self.joined(lines[1]))
  }

  private static func joined(_ words: [String?]) -> String {
    words.compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
  }
}

extension ThreadRefMark {
  var label: String {
    switch self {
    case .waiting: String(localized: "Needs you")
    case .queued: String(localized: "Queued")
    case .running: String(localized: "Running")
    case .background: String(localized: "Still running in background")
    case .interrupted: String(localized: "Interrupted by restart")
    case .failed: String(localized: "Failed")
    case .done: String(localized: "Done")
    case .idle: String(localized: "Idle")
    }
  }

  private static var images: [String: UIImage] = [:]

  /// The mark on a square that goes with text of `points`: a dot, a ring, the nine dots, three in
  /// a row, a circled mark, a triangle, a check or a small dot, so each is told apart without color.
  func image(points: CGFloat, dark: Bool) -> (image: UIImage, key: String) {
    let side = (points * 0.92).rounded()
    let key = "ref:\(rawValue):\(side):\(dark)"
    if let known = Self.images[key] { return (known, key) }
    let traits = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
    let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
      draw(side: side, traits: traits)
    }
    if Self.images.count > 64 { Self.images.removeAll() }
    Self.images[key] = image
    return (image, key)
  }

  private func draw(side: CGFloat, traits: UITraitCollection) {
    let color = { (color: Color) in UIColor(color).resolvedColor(with: traits) }
    func dot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> UIBezierPath {
      UIBezierPath(
        ovalIn: CGRect(x: x * side, y: y * side, width: 0, height: 0).insetBy(dx: -radius * side, dy: -radius * side))
    }
    func symbol(_ icon: ImageResource, _ ink: Color) {
      let image = UIImage(resource: icon).applyingSymbolConfiguration(.init(pointSize: side))?
        .withTintColor(color(ink), renderingMode: .alwaysOriginal)
      guard let image, image.size.width > 0, image.size.height > 0 else { return }
      let scale = min(side / image.size.width, side / image.size.height, 1)
      let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
      image.draw(in: CGRect(origin: CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2), size: size))
    }
    switch self {
    case .waiting:
      color(Palette.attDot).setFill()
      dot(0.5, 0.5, 0.32).fill()
    case .queued:
      color(Palette.ink3).setStroke()
      let ring = dot(0.5, 0.5, 0.28)
      ring.lineWidth = side * 0.11
      ring.stroke()
    case .running:
      color(Palette.fox).setFill()
      for index in 0..<9 { dot(0.17 + CGFloat(index % 3) * 0.33, 0.17 + CGFloat(index / 3) * 0.33, 0.115).fill() }
    case .background:
      color(Palette.ink3).setFill()
      for index in 0..<3 { dot(0.15 + CGFloat(index) * 0.35, 0.5, 0.125).fill() }
    case .interrupted: symbol(.alertCircle, Palette.warning)
    case .failed: symbol(.alert, Palette.danger)
    case .done: symbol(.check, Palette.ink3)
    case .idle:
      color(Palette.ink3).setFill()
      dot(0.5, 0.5, 0.19).fill()
    }
  }
}

// MARK: - Drawing

extension ReplyAttributes {
  /// A part of a reference in the selectable reply, `attributes` those of the text around it.
  func threadRef(
    _ part: ThreadRefPart, _ string: String, link: URL?, attributes: [NSAttributedString.Key: Any]
  ) -> NSAttributedString {
    var attributes = attributes
    attributes[.link] = link
    switch part.role {
    case .mark(let mark, let spoken):
      let (image, key) = mark.image(points: font.pointSize, dark: traits.userInterfaceStyle == .dark)
      let attachment = KeyedTextAttachment(image: image, cacheKey: key + spoken)
      attachment.accessibilityLabel = spoken + ", "
      attachment.bounds = CGRect(
        x: 0, y: (font.capHeight - image.size.height) / 2, width: image.size.width, height: image.size.height)
      let out = NSMutableAttributedString(attachment: attachment)
      // No line ends between the mark and its title.
      out.append(NSAttributedString(string: "\u{202F}"))
      attributes[.link] = nil
      out.addAttributes(attributes, range: NSRange(location: 0, length: out.length))
      return out
    case .icon:
      let out = NSMutableAttributedString(attributedString: symbol(.chat, Palette.ink3, tag: "chat"))
      out.append(NSAttributedString(string: "\u{202F}", attributes: attributes))
      return out
    case .hostIcon(let platform):
      let tint = UIColor(Palette.control).resolvedColor(with: traits)
      let image = UIImage.hostPlatformMark(platform, size: (font.pointSize * 0.85).rounded(), tint: tint)
      let attachment = KeyedTextAttachment(
        image: image, cacheKey: "host:\(platform):\(font.pointSize):\(traits.userInterfaceStyle.rawValue)")
      attachment.bounds = CGRect(
        x: 0, y: (font.capHeight - image.size.height) / 2, width: image.size.width, height: image.size.height)
      let out = NSMutableAttributedString(attachment: attachment)
      out.append(NSAttributedString(string: "\u{202F}", attributes: attributes))
      attributes[.link] = nil
      out.addAttributes(attributes, range: NSRange(location: 0, length: out.length))
      return out
    case .hostName:
      attributes[.foregroundColor] = UIColor(Palette.ink)
      attributes[.font] = UIFont.systemFont(ofSize: font.pointSize, weight: .medium)
      return NSAttributedString(string: string, attributes: attributes)
    case .title, .detail:
      let quiet = part.role == .detail
      attributes[.foregroundColor] = UIColor(quiet ? Palette.ink3 : part.dim ? Palette.ink2 : Palette.ink)
      if link != nil {
        attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
        attributes[.underlineColor] = UIColor(Palette.lineStrong)
      }
      return NSAttributedString(string: string, attributes: attributes)
    }
  }
}

extension ThreadRefPart {
  /// The part in text that is not selectable, such as a table's cell in a preview or a sent message.
  @MainActor func text(_ piece: AttributedString, points: CGFloat, dark: Bool) -> Text {
    switch role {
    case .mark(let mark, let spoken):
      let image = mark.image(points: points, dark: dark).image
      guard let drawn = image.cgImage else { return Text(verbatim: "") }
      let picture = Image(decorative: drawn, scale: image.scale)
      return Text("\(Text(picture).baselineOffset(-points * 0.1).accessibilityLabel(Text(verbatim: spoken)))\u{202F}")
    case .icon:
      let icon = Text(Image(icon: .chat)).font(Typography.icon(14)).foregroundStyle(Palette.ink3)
      return Text("\(icon)\u{00A0}")
    case .hostIcon(let platform):
      let icon = Text(Image(hostPlatform: platform, size: 13.5)).baselineOffset(-2).foregroundStyle(Palette.control)
      return Text("\(icon)\u{00A0}")
    case .hostName:
      var piece = piece
      piece.foregroundColor = Palette.threadInk
      return Text(piece).fontWeight(.medium)
    case .title, .detail:
      var piece = piece
      piece.foregroundColor = role == .detail ? Palette.ink3 : dim ? Palette.ink2 : Palette.ink
      if piece.link != nil, chip == nil {
        piece.underlineStyle = Text.LineStyle(pattern: .solid, color: Palette.lineStrong)
      }
      return Text(piece)
    }
  }
}

/// A long press on a reference: the whole title, where it runs, its model, its state and its id.
struct ThreadRefCard: View {
  let id: String
  let link: String
  let mark: ThreadRefMark
  let title: String
  let state: String
  let agentId: String
  let place: String
  let agent: String
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 6) {
        Image(uiImage: mark.image(points: 14, dark: colorScheme == .dark).image).accessibilityHidden(true)
        Text(verbatim: state)
      }
      Text(verbatim: title).font(.callout.weight(.semibold)).foregroundStyle(Palette.ink)
      if !place.isEmpty { Text(verbatim: place) }
      if !agent.isEmpty {
        HStack(spacing: 6) {
          AgentMark(agentId, size: 14)
          Text(verbatim: agent)
        }
      }
      Text(verbatim: id).font(.caption.monospaced())
    }
    .font(.footnote)
    .foregroundStyle(Palette.ink2)
    .multilineTextAlignment(.leading)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(14)
    .background(Palette.card)
  }

  /// The card as the preview a text item's menu shows, no wider than `width`.
  func preview(width: CGFloat) -> UIView {
    let view = UIHostingConfiguration { self }.margins(.all, 0).makeContentView()
    let fitted = view.systemLayoutSizeFitting(
      CGSize(width: width, height: 0), withHorizontalFittingPriority: .required,
      verticalFittingPriority: .fittingSizeLevel)
    view.frame = CGRect(x: 0, y: 0, width: width, height: fitted.height)
    return view
  }
}
