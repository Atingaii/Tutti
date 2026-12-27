import KettuKit
import SwiftUI

extension EnvironmentValues {
  /// The host's pull requests and issues, which a reply on a session's page draws its references
  /// from; nil elsewhere, where a GitHub link stays a link.
  @Entry var githubReferences: GitHubReferences?
}

/// What gh said a reference is.
enum ReferenceFound: Hashable {
  case pull(PullRequest)
  case issue(GitHubIssue)

  init(_ lookup: IssueLookup) {
    switch lookup {
    case .pull(let pr): self = .pull(pr)
    case .issue(let issue): self = .issue(issue)
    }
  }

  var title: String {
    switch self {
    case .pull(let pr): pr.title
    case .issue(let issue): issue.title
    }
  }

  /// Merged or closed, which the host reads no more.
  var isSettled: Bool {
    switch self {
    case .pull(let pr): pr.state == .merged || pr.state == .closed
    case .issue(let issue): issue.state != .open
    }
  }
}

/// The pull requests and issues a host's replies name, as its gh describes them. A reference is
/// read when its reply first comes on screen, and while it stays there the host keeps an open one
/// current, as the desktop's window has it.
@MainActor @Observable
final class GitHubReferences {
  /// By the reference's own URL, each observed on its own: an issue address that turned out to be
  /// a pull request keeps it.
  @ObservationIgnored let found = ObservedByKey<String, ReferenceFound>()
  /// Each project's repository on github.com, which a bare `#12` names.
  private(set) var repositories: [String: GitStatus.GitHubRepository] = [:]

  @ObservationIgnored private unowned let host: HostModel
  @ObservationIgnored private var loading: Set<String> = []
  @ObservationIgnored private var failedAt: [String: Date] = [:]
  @ObservationIgnored private var readProjects: Set<String> = []
  @ObservationIgnored private var shown: [String: (reference: GitHubReference, count: Int)] = [:]
  @ObservationIgnored private var sent = ""
  @ObservationIgnored private var syncing = false
  @ObservationIgnored private var foreground = true

  /// The host follows this many for one connection.
  private static let watched = 60
  private static let retryAfter: TimeInterval = 60

  init(host: HostModel) {
    self.host = host
  }

  /// A reply with these references came on screen; `hide` when it leaves.
  func show(_ references: [GitHubReference]) {
    for reference in references {
      shown[reference.url, default: (reference, 0)].count += 1
      load(reference)
    }
    scheduleSync()
  }

  func hide(_ references: [GitHubReference]) {
    for reference in references {
      guard let entry = shown[reference.url] else { continue }
      shown[reference.url] = entry.count > 1 ? (entry.reference, entry.count - 1) : nil
    }
    scheduleSync()
  }

  /// Reads the project's repository once for each connection. Reading the status has the host
  /// watch the project for this connection, as a window of the desktop does for every project.
  func needRepository(_ projectPath: String) {
    guard readProjects.insert(projectPath).inserted else { return }
    Task {
      guard let status = try? await host.client.gitStatus(projectPath) else {
        readProjects.remove(projectPath)
        return
      }
      repositories[projectPath] = status.remote?.github
    }
  }

  /// Reads a reference once without watching it, as for a link typed in the composer.
  func read(_ reference: GitHubReference) { load(reference) }

  /// What the sheet read, so the reference under it agrees with it.
  func learned(_ url: String, _ value: ReferenceFound) {
    if found[url] != value { found[url] = value }
    scheduleSync()
  }

  func receive(_ json: JSONValue) {
    guard let change = ReferenceChange(json: json) else { return }
    learned(change.url, ReferenceFound(change.found))
  }

  /// The host forgot what this connection watched, and what it could not read may read now.
  func connected() {
    failedAt = [:]
    readProjects = Set(repositories.keys)
    for entry in shown.values { load(entry.reference) }
    sync(again: true)
  }

  /// Nothing is on screen in the background; back in front the host reads the stale ones at once.
  func setForeground(_ foreground: Bool) {
    self.foreground = foreground
    sync(again: foreground)
  }

  private func load(_ reference: GitHubReference) {
    let url = reference.url
    guard found[url] == nil, !loading.contains(url) else { return }
    if let failed = failedAt[url], Date.now.timeIntervalSince(failed) < Self.retryAfter { return }
    loading.insert(url)
    Task {
      do {
        switch reference.kind {
        case .pull: found[url] = .pull(try await host.client.pullRequest(url: url))
        case .issue: found[url] = ReferenceFound(try await host.client.issue(url: url))
        }
        failedAt[url] = nil
      } catch {
        // Not readable now: no gh, signed out, private or gone. It stays gray and reads again later.
        failedAt[url] = .now
      }
      loading.remove(url)
      scheduleSync()
    }
  }

  // Scrolling shows and hides many at once, so one request carries the settled set.
  private func scheduleSync() {
    guard !syncing else { return }
    syncing = true
    Task {
      try? await Task.sleep(for: .milliseconds(300))
      syncing = false
      sync(again: false)
    }
  }

  /// Sends the shown references that are still open; `again` sends them though they did not
  /// change, which has the host read the stale ones at once.
  private func sync(again: Bool) {
    let urls =
      foreground ? Array(shown.keys.filter { found[$0]?.isSettled != true }.sorted().prefix(Self.watched)) : []
    let key = urls.joined(separator: "\n")
    guard key != sent || (again && !key.isEmpty) else { return }
    sent = key
    Task { try? await host.client.watchReferences(urls) }
  }
}

/// How a reference draws in a reply: its state's icon in GitHub's colors, gray until gh answered.
struct ReferenceLook {
  var icon: ImageResource
  var color: Color

  /// The title after a bare address, cut so a reference never takes over its line.
  private static let titleCharacters = 48

  init(_ reference: GitHubReference, found: ReferenceFound?, session: PullRequestRef?) {
    switch found {
    case .pull(let pr):
      icon = PullRequestLook.icon(pr.state.rawValue)
      color = PullRequestLook.color(pr.state.rawValue)
    case .issue(let issue):
      (icon, color) = Self.issue(issue.state)
    case nil:
      // The session's own pull request, whose state its row already carries.
      if let session, let own = URL(string: session.url).flatMap(GitHubReference.init(link:)), own.names(reference) {
        icon = PullRequestLook.icon(session.state)
        color = PullRequestLook.color(session.state)
      } else {
        icon = reference.kind == .pull ? .pr : .dot
        color = Palette.ink3
      }
    }
  }

  /// Open is a circle with a dot, done a check and not planned a slash, so shape tells them apart too.
  static func issue(_ state: GitHubIssue.State) -> (icon: ImageResource, color: Color) {
    switch state {
    case .open: (.dot, Palette.ghOpen)
    case .completed: (.checkCircle, Palette.ghMerged)
    case .notPlanned: (.unavailable, Palette.ghDraft)
    }
  }

  static func clipped(_ title: String) -> String {
    title.count > titleCharacters ? title.prefix(titleCharacters - 1) + "…" : title
  }
}

/// What a reply's text needs to draw its references.
struct ReferenceContext {
  /// What the host read of each reference, looked up by the reference a text names.
  var table: GitHubReferences?
  /// The project's own repository, which a bare `#12` names and whose references drop its name.
  var repository: GitStatus.GitHubRepository?
  /// The session's pull request.
  var session: PullRequestRef?
  /// False outside a session's page, where GitHub links stay links.
  var enabled = false

  /// The reference a link names, how it looks, and for a bare address the words that replace it:
  /// the short form and, once read, the title.
  func reference(
    _ url: URL, text: String, lookups: ReplyLookups? = nil
  ) -> (look: ReferenceLook, short: String?, title: String?)? {
    guard enabled, let reference = GitHubReference(link: url) else { return nil }
    lookups?.references.append(reference.url)
    let known = table?.found[reference.url]
    let look = ReferenceLook(reference, found: known, session: session)
    // An address written out, which the agent gave no words of its own.
    let bare = URL(string: text.trimmingCharacters(in: .whitespaces)).flatMap(GitHubReference.init(link:)) == reference
    guard bare else { return (look, nil, nil) }
    return (look, reference.short(in: repository), known.map { ReferenceLook.clipped($0.title) })
  }

  /// Links the references written in prose, `owner/repo#12` and `#12`, outside code and links.
  /// Walks `text` and `out` with an incremental forward cursor so huge messages with thousands of
  /// runs stay strictly O(N).
  func linkingMentions(in text: AttributedString) -> AttributedString {
    guard enabled, text.characters.contains("#") else { return text }
    var out = text
    var updates: [(Range<AttributedString.Index>, URL)] = []
    var srcCursor = text.startIndex
    var outCursor = out.startIndex

    for run in text.runs {
      let gap = text.characters.distance(from: srcCursor, to: run.range.lowerBound)
      if gap > 0 {
        outCursor = out.characters.index(outCursor, offsetBy: gap)
      }
      let runLength = text.characters.distance(from: run.range.lowerBound, to: run.range.upperBound)
      let outRunEnd = out.characters.index(outCursor, offsetBy: runLength)

      if run.link == nil && run.inlinePresentationIntent?.contains(.code) != true {
        let piece = String(text[run.range].characters)
        if piece.contains("#") {
          var pieceCursor = piece.startIndex
          var attrCursor = outCursor
          for mention in GitHubReference.mentions(in: piece, repository: repository) {
            guard let url = URL(string: mention.reference.url) else { continue }
            let skip = piece.distance(from: pieceCursor, to: mention.range.lowerBound)
            let length = piece.distance(from: mention.range.lowerBound, to: mention.range.upperBound)
            let start = out.characters.index(attrCursor, offsetBy: skip)
            let end = out.characters.index(start, offsetBy: length)
            updates.append((start..<end, url))
            pieceCursor = mention.range.upperBound
            attrCursor = end
          }
        }
      }

      srcCursor = run.range.upperBound
      outCursor = outRunEnd
    }

    guard !updates.isEmpty else { return text }
    for (range, url) in updates {
      out[range].link = url
    }
    return out
  }

  /// The references a block of text names, links and mentions alike.
  func references(in text: AttributedString) -> [GitHubReference] {
    guard enabled else { return [] }
    return text.runs.compactMap { $0.link.flatMap(GitHubReference.init(link:)) }
  }
}
