import KettuKit
import SwiftUI

extension EnvironmentValues {
  @Entry var openPullRequest: OpenPullRequestAction?
}

/// Opens a GitHub pull request or issue link in the pull request sheet; false leaves the link to
/// the system. The screen that sets it keeps one sheet, so every action is the same.
struct OpenPullRequestAction: Equatable {
  let handler: (URL) -> Bool

  func callAsFunction(_ url: URL) -> Bool { handler(url) }

  static func == (_: Self, _: Self) -> Bool { true }
}

/// A pull request or an issue the sheet shows, by its URL.
struct PullRequestTarget: Identifiable, Hashable {
  let url: String
  /// An issue's address, which GitHub answers with a pull request when the number is one.
  var issue = false
  var id: String { url }
}

/// The desktop's hover card for a pull request or an issue, as a sheet at its natural height: the
/// card, then Copy reference and Open on GitHub. Opened from a reference in a reply, the session's
/// pull request in the bar, or the card in Changes.
struct PullRequestSheet: View {
  let host: HostModel
  let target: PullRequestTarget
  /// Already read, as the Changes page has it; the sheet reads it again for the latest state.
  var known: PullRequest?

  @State private var pr: PullRequest?
  @State private var issue: GitHubIssue?
  /// The pull request that closed the issue, once its line was tapped.
  @State private var shown: String?
  @State private var failure: Failure?
  @State private var height: CGFloat = 320
  @State private var confirming = false
  @State private var copied = false
  /// GitHub pictures by login, as the host found them.
  @State private var avatars: [String: URL] = [:]
  @Environment(\.openURL) private var openURL

  private enum Failure: Equatable {
    case ghMissing, ghSignedOut, other(String)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let pr = pr ?? known {
        PullRequestCard(pr: pr, avatar: pr.author.flatMap { avatars[$0.login] })
        actions(reference: "\(pr.owner)/\(pr.repo)#\(pr.number)")
      } else if let issue {
        IssueCard(issue: issue, avatar: issue.author.flatMap { avatars[$0.login] }) { closing in
          pr = nil
          self.issue = nil
          Task { await load(url: closing) }
        }
        actions(reference: "\(issue.owner)/\(issue.repo)#\(issue.number)")
      } else if let failure {
        unreadable(failure)
      } else {
        ProgressView().frame(maxWidth: .infinity, minHeight: 160)
      }
    }
    .padding(.horizontal, 20)
    .padding(.top, 24)
    .padding(.bottom, 12)
    .frame(maxWidth: .infinity, alignment: .top)
    .onGeometryChange(for: CGFloat.self) {
      GeometrySafety.nonNegativeFinite($0.size.height)
    } action: { measured in
      guard measured > 0, GeometrySafety.valueChangedMeaningfully(from: height, to: measured) else { return }
      height = measured
    }
    .presentationDetents([.height(GeometrySafety.detentHeight(height, fallback: 320))])
    .presentationDragIndicator(.visible)
    .presentationBackground(Palette.card)
    .presentationCornerRadius(26)
    .task { await load() }
    .task(id: authorLogin) {
      // An older host has no pictures; the initial stays.
      guard let login = authorLogin, avatars[login] == nil,
        let link = try? await host.client.avatarUrl(login: login), let url = URL(string: link)
      else { return }
      avatars[login] = url
    }
    .alert("Open this link?", isPresented: $confirming) {
      Button("Open") { if let url = URL(string: shown ?? target.url) { openURL(url) } }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(verbatim: shown ?? target.url)
    }
  }

  private var authorLogin: String? { (pr ?? known)?.author?.login ?? issue?.author?.login }

  private func actions(reference: String) -> some View {
    HStack(spacing: 8) {
      Button {
        UIPasteboard.general.string = reference
        copied = true
      } label: {
        Label {
          copied ? Text("Copied") : Text("Copy reference")
        } icon: {
          Image(icon: copied ? .check : .copy).font(Typography.icon(15.5))
            .accessibilityHidden(true)
        }
      }
      .buttonStyle(.secondary(.regular, fill: true))
      .sensoryFeedback(.success, trigger: copied) { _, new in new }
      Button {
        confirming = true
      } label: {
        Label {
          Text("Open on GitHub")
        } icon: {
          Image(icon: .external).font(Typography.icon(15.5)).accessibilityHidden(true)
        }
      }
      .buttonStyle(.primary(.regular, fill: true))
    }
    .labelStyle(.titleAndIcon)
    .padding(.top, 22)
  }

  /// Reads the target, or the pull request that closed the issue shown when its line is tapped.
  private func load(url: String? = nil) async {
    do {
      if let url {
        shown = url
        pr = try await host.client.pullRequest(url: url)
      } else if target.issue {
        switch try await host.client.issue(url: target.url) {
        case .issue(let issue): self.issue = issue
        case .pull(let pr): self.pr = pr
        }
      } else {
        pr = try await host.client.pullRequest(url: target.url)
      }
      if url == nil, let found = pr.map(ReferenceFound.pull) ?? issue.map(ReferenceFound.issue) {
        host.references.learned(target.url, found)
      }
      failure = nil
    } catch {
      guard known == nil else { return }
      switch (try? await host.client.gitTools())?.gh.state {
      case .notInstalled: failure = .ghMissing
      case .signedOut: failure = .ghSignedOut
      default: if let words = host.words(for: error) { failure = .other(words) }
      }
    }
  }

  /// Not readable yet: why, how to fix it on the computer, and Retry.
  private func unreadable(_ failure: Failure) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Image(icon: target.issue ? .dot : .pr)
          .font(Typography.icon(16)).accessibilityHidden(true)
          .foregroundStyle(Palette.ink3)
        Text(
          verbatim: URL(string: shown ?? target.url).flatMap(GitHubReference.init(link:)).map {
            "\($0.owner)/\($0.repo) #\($0.number)"
          } ?? target.url
        )
        .font(.system(size: 13.5))
        .foregroundStyle(Palette.ink3)
      }
      Group { target.issue && shown == nil ? Text("Can't read this issue") : Text("Can't read this pull request") }
        .font(.system(size: 19, weight: .semibold))
        .foregroundStyle(Palette.ink)
        .padding(.top, 6)
      Group {
        switch failure {
        case .ghMissing:
          if target.issue {
            Text("Install the GitHub CLI (gh) on \(host.displayName) to see issues here.")
          } else {
            Text("Install the GitHub CLI (gh) on \(host.displayName) to see pull requests here.")
          }
        case .ghSignedOut:
          Text("Sign in to the GitHub CLI on \(host.displayName) with gh auth login.")
        case .other(let message):
          Text(message)
        }
      }
      .font(.system(size: 14.5))
      .foregroundStyle(Palette.ink2)
      HStack(spacing: 8) {
        Button("Retry") {
          self.failure = nil
          Task { await load(url: shown) }
        }
        .buttonStyle(.secondary(.regular, fill: true))
        Button {
          confirming = true
        } label: {
          Label {
            Text("Open on GitHub")
          } icon: {
            Image(icon: .external).font(Typography.icon(15.5)).accessibilityHidden(true)
          }
        }
        .buttonStyle(.primary(.regular, fill: true))
      }
      .labelStyle(.titleAndIcon)
      .padding(.top, 16)
    }
  }
}

/// A pull request as the desktop's hover card draws it: the state pill in GitHub's color, the
/// number and when, the title, head and base, each check and what blocks merging, then the author
/// and its size.
struct PullRequestCard: View {
  let pr: PullRequest
  /// The author's GitHub picture, once the host found it.
  var avatar: URL?

  /// Checks shown before the rest are counted.
  private static let shownChecks = 6

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        pill
        Text(verbatim: "\(pr.owner)/\(pr.repo) #\(pr.number)")
          .lineLimit(1)
        Spacer(minLength: 6)
        Text(verbatim: when).lineLimit(1)
      }
      .font(.system(size: 13.5))
      .foregroundStyle(Palette.ink3)
      Text(pr.title)
        .font(.system(size: 19, weight: .semibold))
        .tracking(-0.15)
        .foregroundStyle(Palette.ink)
        .lineSpacing(3)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 10)
        .padding(.bottom, 4)
      Text(verbatim: "\(pr.head) → \(pr.base)")
        .font(Typography.mono(13, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
        .lineLimit(1)
        .truncationMode(.middle)
      if !pr.checks.runs.isEmpty || blocker != nil {
        VStack(alignment: .leading, spacing: 5) {
          ForEach(Array(pr.checks.runs.prefix(Self.shownChecks).enumerated()), id: \.offset) { _, run in
            CheckRow(run: run)
          }
          if pr.checks.runs.count > Self.shownChecks {
            Text("\(pr.checks.runs.count - Self.shownChecks) more checks")
              .font(.system(size: 13.5))
              .foregroundStyle(Palette.ink3)
              .padding(.leading, 23)
          }
          if let blocker {
            HStack(spacing: 6) {
              Image(icon: .alert).font(Typography.icon(14))
                .accessibilityHidden(true)
              blocker
            }
            .font(.system(size: 13.5))
            .foregroundStyle(Palette.warning)
          }
        }
        .padding(.top, 8)
        .overlay(alignment: .top) { Rectangle().fill(Palette.lineSubtle).frame(height: 0.5) }
        .padding(.top, 9)
      }
      HStack(spacing: 7) {
        if let author = pr.author { AuthorLine(author: author, avatar: avatar) }
        Spacer(minLength: 6)
        if let additions = pr.additions, let deletions = pr.deletions {
          HStack(spacing: 6) {
            Text(verbatim: "+\(additions)").foregroundStyle(Palette.ok)
            Text(verbatim: "−\(deletions)").foregroundStyle(Palette.dangerStrong)
            if let files = pr.changedFiles {
              Text("^[\(files) file](inflect: true)").foregroundStyle(Palette.ink3)
            }
          }
          .font(Typography.mono(13, relativeTo: .caption).weight(.medium))
        }
      }
      .font(.system(size: 13.5))
      .foregroundStyle(Palette.ink3)
      .padding(.top, 16)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }

  private var pill: some View {
    let color = PullRequestLook.color(pr.state.rawValue)
    return HStack(spacing: 4) {
      Image(icon: PullRequestLook.icon(pr.state.rawValue)).font(Typography.icon(13))
        .accessibilityHidden(true)
      Text(stateName)
    }
    .font(.system(size: 13, weight: .semibold))
    .foregroundStyle(color)
    .padding(.horizontal, 9)
    .frame(height: 25)
    .background(color.opacity(pr.state == .draft ? 0.15 : 0.13), in: Capsule())
  }

  private var stateName: LocalizedStringKey {
    switch pr.state {
    case .open: "Open (state)"
    case .draft: "Draft"
    case .merged: "Merged"
    case .closed: "Closed"
    case .other: "Pull request"
    }
  }

  /// How long ago it was merged, closed or opened.
  private var when: String {
    Date(timeIntervalSince1970: (pr.mergedAt ?? pr.closedAt ?? pr.createdAt) / 1000)
      .formatted(.relative(presentation: .named, unitsStyle: .abbreviated))
  }

  /// What still keeps an open pull request from merging.
  private var blocker: Text? {
    guard pr.state == .open || pr.state == .draft else { return nil }
    if pr.mergeable == .conflicting { return Text("Has conflicts with \(pr.base)") }
    switch pr.review {
    case .changesRequested: return Text("Changes requested")
    case .reviewRequired: return Text("Waiting for a review")
    default: break
    }
    if pr.checks.state == .failing { return Text("Checks are failing") }
    if pr.mergeable == .blocked { return Text("Blocked by the branch's rules") }
    return nil
  }
}

/// An issue as the desktop's hover card draws it: the state pill in GitHub's color, the number and
/// when, the title, the pull request that closed it, its labels, then the author and the comments.
struct IssueCard: View {
  let issue: GitHubIssue
  /// The author's GitHub picture, once the host found it.
  var avatar: URL?
  /// Opens the pull request that closed it.
  let open: (String) -> Void

  /// Labels shown before the rest are counted.
  private static let shownLabels = 3

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        pill
        Text(verbatim: "\(issue.owner)/\(issue.repo) #\(issue.number)")
          .lineLimit(1)
        Spacer(minLength: 6)
        Text(verbatim: when).lineLimit(1)
      }
      .font(.system(size: 13.5))
      .foregroundStyle(Palette.ink3)
      Text(issue.title)
        .font(.system(size: 19, weight: .semibold))
        .tracking(-0.15)
        .foregroundStyle(Palette.ink)
        .lineSpacing(3)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 10)
        .padding(.bottom, 4)
      if let closedBy = issue.closedBy {
        Button {
          open(closedBy.url)
        } label: {
          HStack(spacing: 5) {
            Text("Closed by")
            Image(icon: PullRequestLook.icon(closedBy.state.rawValue)).font(Typography.icon(13))
              .foregroundStyle(PullRequestLook.color(closedBy.state.rawValue))
              .accessibilityHidden(true)
            Text(verbatim: "#\(closedBy.number)").foregroundStyle(Palette.ink).underline(color: Palette.lineStrong)
          }
          .font(.system(size: 14.5))
          .foregroundStyle(Palette.ink2)
          .frame(minHeight: 32)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
      if !issue.labels.isEmpty {
        HStack(spacing: 6) {
          ForEach(issue.labels.prefix(Self.shownLabels), id: \.name) { label in
            let color = Color(hex: UInt32(label.color, radix: 16) ?? 0x8B949E)
            HStack(spacing: 5) {
              Circle().fill(color).frame(width: 7, height: 7)
              Text(label.name).lineLimit(1)
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Palette.ink2)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 0.5))
          }
          if issue.labelCount > Self.shownLabels {
            Text(verbatim: "+\(issue.labelCount - Self.shownLabels)").font(.system(size: 13)).foregroundStyle(
              Palette.ink3)
          }
        }
        .padding(.top, 8)
      }
      HStack(spacing: 7) {
        if let author = issue.author { AuthorLine(author: author, avatar: avatar) }
        Spacer(minLength: 6)
        HStack(spacing: 4) {
          Image(icon: .chat).font(Typography.icon(14)).accessibilityHidden(true)
          Text(verbatim: "\(issue.comments)").font(Typography.mono(13, relativeTo: .caption).weight(.medium))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("^[\(issue.comments) comment](inflect: true)"))
      }
      .font(.system(size: 13.5))
      .foregroundStyle(Palette.ink3)
      .padding(.top, 16)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var pill: some View {
    let look = ReferenceLook.issue(issue.state)
    return HStack(spacing: 4) {
      Image(icon: look.icon).font(Typography.icon(13)).accessibilityHidden(true)
      Text(stateName)
    }
    .font(.system(size: 13, weight: .semibold))
    .foregroundStyle(look.color)
    .padding(.horizontal, 9)
    .frame(height: 25)
    .background(look.color.opacity(issue.state == .notPlanned ? 0.15 : 0.13), in: Capsule())
  }

  private var stateName: LocalizedStringKey {
    switch issue.state {
    case .open: "Open (state)"
    case .completed: "Closed"
    case .notPlanned: "Not planned"
    }
  }

  /// How long ago it was closed or opened.
  private var when: String {
    Date(timeIntervalSince1970: (issue.closedAt ?? issue.createdAt) / 1000)
      .formatted(.relative(presentation: .named, unitsStyle: .abbreviated))
  }
}

/// The author as the desktop's card shows them: the GitHub picture, the name, then the login when
/// it differs.
private struct AuthorLine: View {
  let author: PullRequest.Author
  let avatar: URL?

  var body: some View {
    HStack(spacing: 8) {
      AccountAvatar(name: author.login, url: avatar, size: 24)
      Text(verbatim: name).font(.system(size: 15, weight: .medium)).foregroundStyle(Palette.ink).lineLimit(1)
      if name != author.login {
        Text(verbatim: author.login).foregroundStyle(Palette.ink3).lineLimit(1)
      }
    }
  }

  private var name: String {
    guard let name = author.name, !name.isEmpty else { return author.login }
    return name
  }
}

/// One check: passed, running or failed, its name, and how long it took.
private struct CheckRow: View {
  let run: PullRequest.CheckRun

  var body: some View {
    HStack(spacing: 8) {
      mark.frame(width: 15, height: 15)
      Text(run.name).lineLimit(1).foregroundStyle(Palette.ink2)
      Spacer(minLength: 6)
      Text(verbatim: end).font(.system(size: 13)).foregroundStyle(Palette.ink3)
    }
    .font(.system(size: 14.5))
  }

  @ViewBuilder private var mark: some View {
    switch run.outcome {
    case .passed:
      Circle().fill(Palette.ok).overlay {
        Image(icon: .check).font(Typography.icon(11)).accessibilityHidden(true)
          .foregroundStyle(.white)
      }
    case .failed:
      Circle().fill(Palette.dangerStrong).overlay {
        Text(verbatim: "!").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
      }
    case .pending:
      Circle()
        .trim(from: 0, to: 0.75)
        .stroke(Palette.limitWarn, lineWidth: 2)
        .padding(1)
    }
  }

  private var end: String {
    switch run.outcome {
    case .pending: return String(localized: "running")
    case .failed: return String(localized: "failed")
    case .passed:
      guard let start = run.startedAt, let done = run.completedAt, done >= start else { return "" }
      return Duration.seconds((done - start) / 1000).formatted(
        .units(allowed: [.hours, .minutes, .seconds], width: .narrow))
    }
  }
}
