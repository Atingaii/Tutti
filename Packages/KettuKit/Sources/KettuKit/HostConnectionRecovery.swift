import Foundation

/// Coordinates a host's displayed `ConnectionState`, monotonic reload generations, and manual retry.
/// Lists that cannot be read never change what is shown of the connection: only the channel says
/// whether the host is reached.
public struct HostConnectionRecovery: Equatable, Sendable {
  /// The recovery action `HostModel.retry()` should take for the current connection and reload state.
  public enum RetryAction: Equatable, Sendable {
    /// No recovery needed (for example, the host is already connected and healthy).
    case none
    /// Wake an offline or backing-off `RemoteChannel` (`remote.retry()`) without disturbing any live session.
    case retryTransport
    /// Tear down an active `RemoteChannel` session and dial fresh (`remote.reconnect()`).
    case reconnectTransport
    /// Read the base lists again on the connection there is, which everything on screen goes on using.
    case reloadInPlace(generation: Int)
  }

  /// State shown to the UI (`HostModel.state`), as the underlying `HostChannel` last reported it.
  public private(set) var displayedState: ConnectionState = .connecting
  /// Monotonic counter invalidating stale reload tasks across disconnects, reconnects, and retries.
  public private(set) var reloadGeneration = 0
  /// True while the current connection still needs a successful base-list reload (for example after
  /// a non-resumed connect or a reload failure, so a subsequent resumed reconnect still syncs).
  public private(set) var needsReload = false
  /// The last reload of this connection ended without all of the lists, so Retry has something to do.
  public private(set) var lacksLists = false

  public init() {}

  /// Applies a `.state(...)` message from the underlying channel.
  /// Returns the new reload generation when the caller must start a full reload, or `nil` when no
  /// reload is needed (either disconnected or a clean resume whose initial reload already succeeded).
  @discardableResult
  public mutating func channelStateChanged(_ next: ConnectionState, resuming: Bool) -> Int? {
    displayedState = next
    lacksLists = false
    guard next == .connected else {
      reloadGeneration += 1
      return nil
    }
    if !resuming || needsReload {
      needsReload = true
      reloadGeneration += 1
      return reloadGeneration
    }
    return nil
  }

  /// Whether `generation` is still the active reload for a currently connected host.
  public func isCurrentReload(_ generation: Int) -> Bool {
    reloadGeneration == generation && displayedState == .connected
  }

  /// Marks `generation`'s reload complete if it is still current.
  /// Returns `false` when the reload was superseded or the host is no longer connected.
  @discardableResult
  public mutating func reloadSucceeded(generation: Int) -> Bool {
    guard isCurrentReload(generation) else { return false }
    needsReload = false
    return true
  }

  /// Marks `generation`'s reload as ended without all of the lists, if it is still current. The host
  /// stays connected, and the lists are read again on Retry or the next connection.
  @discardableResult
  public mutating func reloadFailed(generation: Int) -> Bool {
    guard isCurrentReload(generation) else { return false }
    needsReload = true
    lacksLists = true
    return true
  }

  /// Resolves what `HostModel.retry()` should execute.
  /// - Parameters:
  ///   - hasRemote: Whether the host is backed by a `RemoteChannel`.
  ///   - forceReconnect: True when the user explicitly requests reconnect after an update restart timeout.
  public mutating func retry(hasRemote: Bool, forceReconnect: Bool = false) -> RetryAction {
    guard displayedState == .connected else { return hasRemote ? .retryTransport : .none }
    if hasRemote && forceReconnect { return .reconnectTransport }
    guard lacksLists else { return .none }
    lacksLists = false
    reloadGeneration += 1
    return .reloadInPlace(generation: reloadGeneration)
  }

  /// Invalidates any in-flight reload when the host model stops.
  public mutating func stop() {
    reloadGeneration += 1
  }
}
