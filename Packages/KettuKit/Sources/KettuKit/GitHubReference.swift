import Foundation

/// A GitHub pull request or issue a reply names, by the canonical URL the host accepts for
/// `git.pullRequest`, `git.issue` and `git.watchReferences`.
public struct GitHubReference: Hashable, Sendable {
  public enum Kind: Sendable {
    case pull, issue
  }

  public var kind: Kind
  public var owner: String
  public var repo: String
  public var number: Int

  public init?(kind: Kind, owner: String, repo: String, number: Int) {
    guard number > 0, Self.isOwner(owner), Self.isRepository(repo) else { return nil }
    self.kind = kind
    self.owner = owner
    self.repo = repo
    self.number = number
  }

  /// The pull request or issue a github.com link points into, such as its files tab or one of its
  /// comments; nil for any other link.
  public init?(link: URL) {
    guard link.scheme == "https", link.port == nil, link.user() == nil, link.password() == nil,
      let host = link.host(), host == "github.com" || host == "www.github.com"
    else { return nil }
    let parts = link.path().split(separator: "/", omittingEmptySubsequences: false).dropFirst()
    guard parts.count >= 4 else { return nil }
    let (owner, repo, kind, digits) = (parts[1], parts[2], parts[3], parts[4])
    guard kind == "pull" || kind == "issues", digits.count <= 15, digits.allSatisfy(\.isASCII),
      digits.allSatisfy(\.isNumber), let number = Int(digits)
    else { return nil }
    self.init(kind: kind == "pull" ? .pull : .issue, owner: String(owner), repo: String(repo), number: number)
  }

  public var url: String {
    "https://github.com/\(owner)/\(repo)/\(kind == .pull ? "pull" : "issues")/\(number)"
  }

  /// `#12` in the project's own repository, else `owner/repo#12`.
  public func short(in repository: GitStatus.GitHubRepository? = nil) -> String {
    isIn(repository) ? "#\(number)" : "\(owner)/\(repo)#\(number)"
  }

  public func isIn(_ repository: GitStatus.GitHubRepository?) -> Bool {
    guard let repository else { return false }
    return repository.owner.lowercased() == owner.lowercased() && repository.repo.lowercased() == repo.lowercased()
  }

  /// Whether both name the same number of the same repository: GitHub serves a pull request under
  /// its issue address too.
  public func names(_ other: GitHubReference) -> Bool {
    number == other.number && owner.lowercased() == other.owner.lowercased()
      && repo.lowercased() == other.repo.lowercased()
  }

  /// `owner/repo#12` or `#12`, not inside a word, a path or an entity such as `&#12;`.
  private static let mention = try! NSRegularExpression(
    pattern: #"(?<![\w/&#.-])(?:([A-Za-z0-9][A-Za-z0-9-]{0,38})/([\w.-]{1,100}))?#(\d{1,9})(?![\w-])"#)

  /// The references written in prose: `owner/repo#12` anywhere, and `#12` when the project's own
  /// repository is on github.com. Each is an issue address, which GitHub answers with a pull
  /// request when the number is one.
  public static func mentions(in text: String, repository: GitStatus.GitHubRepository?) -> [(
    range: Range<String.Index>, reference: GitHubReference
  )] {
    let whole = NSRange(text.startIndex..., in: text)
    return mention.matches(in: text, range: whole).compactMap { match in
      guard let range = Range(match.range, in: text), let digits = Range(match.range(at: 3), in: text),
        let number = Int(text[digits])
      else { return nil }
      var owner = repository?.owner
      var repo = repository?.repo
      if let named = Range(match.range(at: 1), in: text), let name = Range(match.range(at: 2), in: text) {
        owner = String(text[named])
        repo = String(text[name])
      }
      guard let owner, let repo,
        let reference = GitHubReference(kind: .issue, owner: owner, repo: repo, number: number)
      else { return nil }
      return (range, reference)
    }
  }

  private static func isOwner(_ name: String) -> Bool {
    guard let first = name.first, first.isASCII, first.isLetter || first.isNumber, name.count <= 100 else {
      return false
    }
    return name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "_-".contains($0)) }
  }

  private static func isRepository(_ name: String) -> Bool {
    guard !name.isEmpty, name.count <= 100, name != ".", name != "..", name.first != "-" else { return false }
    return name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "_.-".contains($0)) }
  }
}

/// A GitHub issue as gh describes it.
public struct GitHubIssue: Codable, Hashable, Sendable {
  /// `completed` and `notPlanned` are the two ways GitHub closes an issue.
  public enum State: String, Codable, Sendable {
    case open, completed
    case notPlanned = "not_planned"

    public init(from decoder: any Decoder) throws {
      self = State(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .open
    }
  }

  public struct Label: Codable, Hashable, Sendable {
    public var name: String
    /// Six hex digits, as GitHub keeps them.
    public var color: String
  }

  /// The pull request that closed it.
  public struct ClosedBy: Codable, Hashable, Sendable {
    public var url: String
    public var number: Int
    public var state: PullRequest.State
  }

  public var url: String
  public var owner: String
  public var repo: String
  public var number: Int
  public var title: String
  public var state: State
  public var author: PullRequest.Author?
  /// The first few.
  public var labels: [Label]
  public var labelCount: Int
  public var comments: Int
  public var createdAt: Double
  public var closedAt: Double?
  public var closedBy: ClosedBy?
}

/// What an issue address turned out to be.
public enum IssueLookup: Decodable, Hashable, Sendable {
  case issue(GitHubIssue)
  case pull(PullRequest)

  private enum CodingKeys: String, CodingKey {
    case kind, issue, pullRequest
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    switch try container.decode(String.self, forKey: .kind) {
    case "pull": self = .pull(try container.decode(PullRequest.self, forKey: .pullRequest))
    default: self = .issue(try container.decode(GitHubIssue.self, forKey: .issue))
    }
  }
}

/// The host's `git.reference`: a watched reference whose details changed.
public struct ReferenceChange: Sendable {
  public var url: String
  public var found: IssueLookup

  /// Nil for any other event, or one that does not decode.
  public init?(json: JSONValue) {
    guard json["type"]?.stringValue == "git.reference", let url = json["url"]?.stringValue,
      let found = try? (json["found"] ?? .null).decode(as: IssueLookup.self)
    else { return nil }
    self.url = url
    self.found = found
  }
}
