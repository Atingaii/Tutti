import AuthenticationServices
import KettuKit
import Observation
import SwiftUI

/// One pairing, from a scanned or pasted code to the host's answer. The connection it makes is
/// the host's channel once the host adds this device.
@Observable
final class PairingModel {
  enum Step {
    case scanning
    /// A code was read, and the device is reaching the host at the code's addresses.
    case connecting
    /// The handshake is done, and the host is asking its owner to verify the 6-digit code.
    case confirming(code: String)
    case failed(PairingError)
    case added(HostModel)
  }

  private(set) var step = Step.scanning
  /// The last text read was no pairing code.
  private(set) var notACode = false
  /// The local network note, shown once before the first direct connection.
  var showsLocalNetworkNote = false
  /// Goes up whenever scanning starts over, so a code still in view is read again.
  private(set) var scans = 0

  @ObservationIgnored let app: AppModel
  /// The code being paired with, kept for trying it again.
  private(set) var code: PairingCode?
  /// A pending 8-character short code kept so Retry can re-attempt redemption after network errors.
  private var pendingShortCode: String?
  @ObservationIgnored private var task: Task<Void, Never>?

  init(app: AppModel) {
    self.app = app
  }

  #if DEBUG
    /// A gallery's step, in place of a pairing.
    func showGallery(_ step: Step) { self.step = step }
  #endif

  /// Whether a code read now starts pairing: while scanning, or after a pairing failed, and not
  /// while the local-network explanation sheet is covering the scanner.
  var takesCodes: Bool {
    guard !showsLocalNetworkNote else { return false }
    switch step {
    case .scanning, .failed: return true
    case .connecting, .confirming, .added: return false
    }
  }

  /// A text a scan, paste, or manual entry gave: either a full pairing link or an 8-character code.
  func read(_ text: String) {
    guard takesCodes else { return }
    if let code = PairingCode(link: text) {
      pendingShortCode = nil
      start(code: code)
      return
    }
    if let shortCode = ShortPairingCode.normalize(text) {
      notACode = false
      code = nil
      pendingShortCode = shortCode
      redeemShortCode(shortCode)
      return
    }
    notACode = true
  }

  private func start(code: PairingCode) {
    notACode = false
    self.code = code
    // A code with relays alone never connects on the local network.
    if app.localNetworkNoteShown || code.addresses.isEmpty {
      connect()
    } else {
      showsLocalNetworkNote = true
    }
  }

  private func redeemShortCode(_ shortCode: String) {
    task?.cancel()
    step = .connecting
    let base = app.account.services.account
    task = Task { [weak self] in
      do {
        let resolved = try await ShortPairingCode.redeem(shortCode, base: base)
        guard let self, !Task.isCancelled else { return }
        self.pendingShortCode = nil
        self.start(code: resolved)
      } catch is CancellationError {
        // Cancelled while looking up the short code.
      } catch let error as ShortPairingCode.RedeemError {
        guard let self, !Task.isCancelled else { return }
        switch error {
        case .invalid:
          self.pendingShortCode = nil
          self.notACode = true
          self.step = .scanning
        case .notFound:
          self.pendingShortCode = nil
          self.step = .failed(.codeNotValid)
        case .rateLimited, .unreachable:
          self.step = .failed(.unreachable)
        }
      } catch {
        guard let self, !Task.isCancelled else { return }
        self.step = .failed(.unreachable)
      }
    }
  }

  func continueAfterLocalNetworkNote() {
    app.markLocalNetworkNoteShown()
    showsLocalNetworkNote = false
    connect()
  }

  /// Pairs again with the same code, or re-attempts short-code redemption.
  func retry() {
    if code != nil {
      connect()
    } else if let pendingShortCode {
      redeemShortCode(pendingShortCode)
    }
  }

  /// Signs in to Kettu, as a code with relays alone needs, then pairs again with the same code.
  func signIn(using session: WebAuthenticationSession) {
    Task {
      if await app.account.signIn(using: session).account != nil { connect() }
    }
  }

  /// Signs out of this account and in to the computer's, then pairs again with the same code.
  func switchAccount(using session: WebAuthenticationSession) {
    Task {
      await app.account.signOut()
      if await app.account.signIn(using: session).account != nil { connect() }
    }
  }

  func scanAgain() {
    cancel()
    code = nil
    pendingShortCode = nil
    notACode = false
    step = .scanning
    scans += 1
  }

  /// Closes a pairing in progress, which frees the code on the host for another try.
  func cancel() {
    task?.cancel()
    task = nil
  }

  private func confirming(code: String) {
    if case .connecting = step { step = .confirming(code: code) }
  }

  private func connect() {
    guard let code else { return }
    task?.cancel()
    step = .connecting
    let expectedHostId = KnownHost(name: "", publicKey: code.hostKey, addresses: []).id
    let alreadyKnown = app.knownHosts.hosts.contains { $0.id == expectedHostId }
    let channel = app.pairingChannel(code)
    let confirming: @Sendable (String) -> Void = { [weak self] verificationCode in
      guard let self else { return }
      Task { @MainActor in self.confirming(code: verificationCode) }
    }
    task = Task { [weak self] in
      do {
        let host = try await channel.pair(confirming: confirming)
        guard let self else { return await channel.stop() }
        if let snapshot = await channel.latestAttachSnapshot, app.needsDaemonAccountAttach(snapshot) {
          let mode: DaemonDelegationMode = alreadyKnown ? .existing : .new
          let outcome = await app.attachDaemonAccount(on: channel, snapshot: snapshot, mode: mode)
          func rollback() async {
            if !alreadyKnown {
              if let devId = snapshot.deviceId {
                try? await HostClient(channel: channel).removeDevice(devId)
              }
              try? app.knownHosts.remove(host.id)
            }
            await channel.stop()
          }
          switch outcome {
          case .deviceLimit(let devices, let maxDevices):
            await rollback()
            step = .failed(.deviceLimit(devices: devices, maxDevices: maxDevices))
            return
          case .otherAccount:
            await rollback()
            step = .failed(.closing(.otherAccount))
            return
          case .failed:
            if !alreadyKnown {
              await rollback()
              step = .failed(.unreachable)
              return
            }
          case .attached, .notNeeded:
            break
          }
        }
        let latestHost = await channel.host
        step = .added(app.added(latestHost, on: channel))
      } catch let error as PairingError {
        self?.step = .failed(error)
      } catch {
        // Cancelled: the scanner closed, or the user scans again.
      }
    }
  }
}
