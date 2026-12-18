import Foundation

/// Coordinates on-demand host device list polling (`devices.watchList` / `devices.unwatchList`)
/// across one or more foreground views:
/// - Reference-counts active consumers by token (`UUID`) so overlapping transitions never send a
///   premature `devices.unwatchList`.
/// - Serializes RPC calls so concurrent tasks never reorder watch/unwatch state on the host.
/// - Re-sends `devices.watchList` after `devices.restarted` or a new non-resume connection while
///   at least one consumer is still on screen.
/// - Preserves host watch state across a resumed connection unless visibility changed while offline
///   or a prior sync failed.
@MainActor
public final class MobileDeviceListWatcher {
  private enum Synced: Equatable {
    case unknown
    case sent(Bool)
  }

  private let devices: MobileDeviceClient
  private var consumers: Set<UUID> = []
  private var connected = false
  private var synced: Synced = .sent(false)
  private var generation = 0
  private var resetEpoch = 0
  private var syncTail: Task<Void, Never>?

  public init(devices: MobileDeviceClient) {
    self.devices = devices
  }

  /// True while at least one foreground view is retaining the host's device list.
  public var isWatching: Bool { !consumers.isEmpty }

  /// True while `token` currently holds a watch claim.
  public func isRetained(_ token: UUID) -> Bool {
    consumers.contains(token)
  }

  /// Registers `token` as an active device list consumer and sends `devices.watchList` if needed.
  public func retain(_ token: UUID) {
    consumers.insert(token)
    syncIfNeeded()
  }

  /// Releases `token`'s claim and sends `devices.unwatchList` once no consumers remain.
  public func release(_ token: UUID) {
    consumers.remove(token)
    syncIfNeeded()
  }

  /// Pauses sending while the host connection is down until reconnect or resume.
  public func disconnected() {
    connected = false
  }

  /// Called on a fresh non-resume host connection where the host starts with list watching off:
  /// resets the synced state to `false` and immediately re-sends `devices.watchList` if watched.
  public func reconnected() {
    connected = true
    resetEpoch += 1
    generation += 1
    synced = .sent(false)
    syncIfNeeded()
  }

  /// Called when an existing connection resumes:
  /// keeps the host's preserved watch state unless visibility changed while offline or a prior
  /// watch/unwatch RPC failed.
  public func resumed() {
    connected = true
    syncIfNeeded()
  }

  /// Called when the host emits `devices.restarted`, indicating the device port reset and dropped
  /// its watch registration: re-sends `devices.watchList` if any view is currently watching.
  public func onDevicesRestarted() {
    resetEpoch += 1
    generation += 1
    synced = .sent(false)
    syncIfNeeded()
  }

  /// Waits until all queued `devices.watchList` / `devices.unwatchList` RPCs settle.
  func flush() async {
    while let tail = syncTail {
      await tail.value
      if syncTail == tail { break }
    }
  }

  private func syncIfNeeded() {
    guard connected else { return }
    let wantWatching = !consumers.isEmpty
    guard synced != .sent(wantWatching) else { return }
    synced = .sent(wantWatching)
    generation += 1
    let currentGen = generation
    let epoch = resetEpoch
    let previous = syncTail
    let devices = devices
    syncTail = Task { @MainActor [weak self] in
      _ = await previous?.value
      guard self?.resetEpoch == epoch else { return }
      do {
        if wantWatching {
          try await devices.watchList()
        } else {
          try await devices.unwatchList()
        }
      } catch {
        if let self, self.generation == currentGen {
          self.synced = .unknown
        }
      }
    }
  }
}
