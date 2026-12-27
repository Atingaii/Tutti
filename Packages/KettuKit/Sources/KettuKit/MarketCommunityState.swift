import Foundation

/// Query scope for paginated Kettu Marketplace directory reads.
public struct CommunityScope: Hashable, Sendable {
  public var kind: String?
  public var query: String?
  public var category: String?
  public var publisher: String?
  public var sort: MarketDirectorySort

  public init(
    kind: String? = nil, query: String? = nil, category: String? = nil, publisher: String? = nil,
    sort: MarketDirectorySort = .popular
  ) {
    self.kind = kind
    self.query = query
    self.category = category
    self.publisher = publisher
    self.sort = sort
  }
}

/// The directory's pages read so far for one scope.
public struct CommunityPages: Equatable, Sendable {
  public var signedIn: Bool
  public var items: [CommunityItem]
  public var yours: [CommunityItem]
  public var next: String?
  public var loading: Bool
  public var read: Bool
  public var error: String?
  public var moreError: String?
  private var generation = 0

  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.signedIn == rhs.signedIn && lhs.items == rhs.items && lhs.yours == rhs.yours && lhs.next == rhs.next
      && lhs.loading == rhs.loading && lhs.read == rhs.read && lhs.error == rhs.error
      && lhs.moreError == rhs.moreError
  }

  public init(
    signedIn: Bool = true, items: [CommunityItem] = [], yours: [CommunityItem] = [], next: String? = nil,
    loading: Bool = false, read: Bool = false, error: String? = nil, moreError: String? = nil
  ) {
    self.signedIn = signedIn
    self.items = items
    self.yours = yours
    self.next = next
    self.loading = loading
    self.read = read
    self.error = error
    self.moreError = moreError
  }

  /// Starts reading the first page of this scope, returning a token to pass on completion or `nil`
  /// when the scope is already loaded without error or currently loading (unless refreshing).
  public mutating func beginLoad(refresh: Bool) -> Int? {
    if !refresh, (read && error == nil) || loading { return nil }
    generation += 1
    loading = true
    error = nil
    return generation
  }

  /// Applies a fetched first page for `token`. When the host reports an upstream error with no
  /// items, preserves any previously read items and avoids marking an unread scope as read.
  public mutating func finishLoad(token: Int, page: CommunityDirectory) {
    guard token == generation else { return }
    loading = false
    let pageError = page.error?.trimmingCharacters(in: .whitespacesAndNewlines)
    let normalizedError = pageError?.isEmpty == true ? nil : pageError
    if let normalizedError, page.items.isEmpty, page.yours.isEmpty {
      error = normalizedError
      return
    }
    signedIn = page.signedIn
    items = page.items
    yours = page.yours
    next = page.next
    read = true
    error = normalizedError
    moreError = nil
  }

  /// Records a failed first-page load for `token`: keeps previously read content on refresh
  /// failure, and leaves an unread scope unread so reconnecting or revisiting retries it.
  public mutating func failLoad(token: Int, error message: String) {
    guard token == generation else { return }
    loading = false
    error = message
  }

  /// Ends a cancelled first-page load for `token` without recording an error or marking an unread
  /// scope read.
  public mutating func cancelLoad(token: Int) {
    guard token == generation else { return }
    loading = false
  }

  /// Starts loading the next page of this scope, returning the current generation token and cursor,
  /// or `nil` when there is no next page or a load is already in flight.
  public mutating func beginMore() -> (token: Int, cursor: String)? {
    guard let cursor = next, !loading else { return nil }
    loading = true
    moreError = nil
    return (generation, cursor)
  }

  /// Appends a fetched next page for `token`; ignored if a newer first-page refresh superseded it.
  public mutating func finishMore(token: Int, page: CommunityDirectory) {
    guard token == generation else { return }
    loading = false
    let pageError = page.error?.trimmingCharacters(in: .whitespacesAndNewlines)
    let normalizedError = pageError?.isEmpty == true ? nil : pageError
    if let normalizedError, page.items.isEmpty {
      moreError = normalizedError
      return
    }
    let seen = Set(items.map(\.id))
    items += page.items.filter { !seen.contains($0.id) }
    next = page.next
    moreError = normalizedError
  }

  /// Records a failed pagination load for `token`; ignored if a newer refresh superseded it.
  public mutating func failMore(token: Int, error message: String) {
    guard token == generation else { return }
    loading = false
    moreError = message
  }

  /// Ends a cancelled pagination load for `token` without leaving an error; ignored if superseded.
  public mutating func cancelMore(token: Int) {
    guard token == generation else { return }
    loading = false
  }

  /// Plans which scopes to refresh and which stale search scopes to drop on pull-to-refresh
  /// without discarding previously loaded pages before the refresh succeeds.
  public static func refreshPlan(
    existing: some Collection<CommunityScope>, active: CommunityScope
  ) -> (refresh: [CommunityScope], drop: [CommunityScope]) {
    var refresh: [CommunityScope] = []
    var drop: [CommunityScope] = []
    for scope in existing {
      if scope.query == nil {
        refresh.append(scope)
      } else if scope != active {
        drop.append(scope)
      }
    }
    if !refresh.contains(active) { refresh.append(active) }
    return (refresh, drop)
  }
}

/// Load state for the host's Marketplace account check (`market.account`).
public struct MarketAccountLoadState: Equatable, Sendable {
  public var account: MarketAccount?
  public var loaded: Bool
  public var loading: Bool
  public var error: String?
  private var generation = 0

  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.account == rhs.account && lhs.loaded == rhs.loaded && lhs.loading == rhs.loading
      && lhs.error == rhs.error
  }

  public init(
    account: MarketAccount? = nil, loaded: Bool = false, loading: Bool = false, error: String? = nil
  ) {
    self.account = account
    self.loaded = loaded
    self.loading = loading
    self.error = error
  }

  /// Starts an account check, returning a token to pass on completion or `nil` when already loaded
  /// without error or in flight (unless refreshing).
  public mutating func beginLoad(refresh: Bool) -> Int? {
    if !refresh, (loaded && error == nil) || loading { return nil }
    generation += 1
    loading = true
    error = nil
    return generation
  }

  /// Applies a completed account answer (`nil` means confirmed signed out). Returns `false` if the
  /// request was superseded by a newer one.
  public mutating func finishLoad(token: Int, account: MarketAccount?) -> Bool {
    guard token == generation else { return false }
    self.account = account
    loaded = true
    loading = false
    error = nil
    return true
  }

  /// Records a failed account check: keeps an already-loaded account visible alongside the error,
  /// and leaves `loaded` false when no account has been read so reconnect or revisit retries.
  public mutating func failLoad(token: Int, error message: String) {
    guard token == generation else { return }
    loading = false
    error = message
    if account == nil { loaded = false }
  }

  /// Ends a cancelled account check without recording an error or marking it loaded.
  public mutating func cancelLoad(token: Int) {
    guard token == generation else { return }
    loading = false
  }
}
