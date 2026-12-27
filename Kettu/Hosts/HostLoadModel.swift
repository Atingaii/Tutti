import KettuKit
import Observation
import SwiftUI
import os

/// A host's load while something on screen follows it: the latest reading and the ones since the
/// watch began, kept only in memory. The watch's lease is renewed while anything follows, and it
/// ends, with what it read, soon after the last one leaves.
@Observable
final class HostLoadModel {
  /// The latest reading, while something follows the host.
  private(set) var live: LiveLoad?

  @ObservationIgnored private unowned let host: HostModel
  @ObservationIgnored private var followers = 0
  @ObservationIgnored private var renewing: Task<Void, Never>?
  @ObservationIgnored private var releasing: Task<Void, Never>?
  @ObservationIgnored private var warned = false

  init(host: HostModel) {
    self.host = host
  }

  /// The host reads its load; an older one has none of it, and shows nothing of it.
  var offered: Bool { host.features.contains(HostLoadProtocol.feature) }

  /// The reading to show, while the host is connected.
  var shownLive: LiveLoad? { host.state.isConnected && offered ? live : nil }

  /// Follows the host's load until the calling task is cancelled.
  func follow() async {
    guard offered, host.state.isConnected else { return }
    releasing?.cancel()
    releasing = nil
    followers += 1
    if followers == 1 { ask() }
    if renewing == nil {
      renewing = Task { [weak self] in
        while !Task.isCancelled {
          try? await Task.sleep(for: .seconds(HostLoadProtocol.renew))
          guard !Task.isCancelled else { return }
          self?.ask()
        }
      }
    }
    while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
    followers -= 1
    guard followers == 0 else { return }
    // A page that replaces another starts following before the one it covers stops.
    releasing = Task { [weak self] in
      try? await Task.sleep(for: .seconds(1))
      guard !Task.isCancelled else { return }
      self?.release()
    }
  }

  private func release() {
    guard followers == 0 else { return }
    renewing?.cancel()
    renewing = nil
    live = nil
    guard host.state.isConnected else { return }
    let client = host.client
    Task { try? await client.unwatchLoad() }
  }

  private func ask() {
    guard host.state.isConnected else { return }
    let client = host.client
    Task { [weak self] in
      do {
        let answer = try await client.watchLoad()
        guard let self, self.followers > 0 else { return }
        self.take(answer.load)
        self.warned = false
      } catch {
        self?.failed(error)
      }
    }
  }

  private func take(_ load: HostLoad) {
    if var updated = live {
      updated.receive(load)
      live = updated
    } else {
      live = LiveLoad(load)
    }
  }

  private func failed(_ error: any Error) {
    guard !warned else { return }
    warned = true
    Logger.load.error("Could not read a host's load: \(error.localizedDescription)")
  }

  /// A new connection, or one the host kept through a drop: a watch the old one held is asked
  /// again, since its lease may have run out meanwhile.
  func connected() {
    guard offered else {
      live = nil
      return
    }
    if followers > 0 { ask() }
  }

  /// One of the host's events, if it is a reading.
  func receive(_ json: JSONValue) {
    guard followers > 0, let load = HostLoad(event: json) else { return }
    take(load)
  }
}

extension Logger {
  static let load = Logger(subsystem: "cn.sparkon.tutti.ios", category: "load")
}

extension View {
  /// Follows the host's load while this is on screen and the app in front.
  func followsLoad(_ host: HostModel) -> some View {
    modifier(FollowsLoad(host: host))
  }
}

private struct FollowsLoad: ViewModifier {
  let host: HostModel
  @Environment(\.scenePhase) private var phase

  func body(content: Content) -> some View {
    let on = phase == .active && host.state.isConnected && host.load.offered
    // Which computer, too: a view can go on to show another one without being made anew.
    let followed = on ? ObjectIdentifier(host) : nil
    content.task(id: followed) {
      guard followed != nil else { return }
      await host.load.follow()
    }
  }
}
