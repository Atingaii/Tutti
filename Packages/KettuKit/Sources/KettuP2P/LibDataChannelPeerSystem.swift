import Foundation
import KettuKit
import Synchronization
import libdatachannel
import os

// Swift 6.2 `Sendable` bridge around `libdatachannel`'s C API (`rtc.h`), implementing `PeerSystem`,
// `PeerConnection`, and `PeerDataChannel` for both iOS and macOS with zero TURN servers.

private enum LibDataChannelRegistry {
  static let logger = Logger(subsystem: "sh.kettu.ios", category: "p2p")
  /// Dedicated serial queue for `rtcDelete*` teardown so handles are never deleted synchronously
  /// inside a libdatachannel C++ callback thread.
  static let teardownQueue = DispatchQueue(label: "sh.kettu.libdatachannel.teardown")
  static let initialized: Void = {
    rtcInitLogger(RTC_LOG_NONE, nil)
    _ = rtcPreload()
  }()

  static let peers = Mutex<[Int32: LibDataChannelPeerConnection]>([:])
  static let channels = Mutex<[Int32: LibDataChannelDataChannel]>([:])
}

/// WebRTC DataChannel / ICE backend powered by `libdatachannel` (`v0.25.0`, MPL-2.0).
public final class LibDataChannelPeerSystem: PeerSystem {
  private let stunProvider: @Sendable () async -> [String]

  public init(stunServers: @escaping @Sendable () async -> [String]) {
    _ = LibDataChannelRegistry.initialized
    self.stunProvider = stunServers
  }

  public func stunServers() async -> [String] {
    await stunProvider()
  }

  public func createPeerConnection(iceServers: [String]) throws -> any PeerConnection {
    _ = LibDataChannelRegistry.initialized
    return try LibDataChannelPeerConnection(iceServers: iceServers)
  }
}

/// Thread-safe `libdatachannel` `PeerConnection` wrapper.
final class LibDataChannelPeerConnection: PeerConnection {
  private struct State {
    var connectionState: PeerConnectionState = .new
    var iceConnectionState: PeerIceState = .new
    var localDescription: PeerSessionDescription?
    var closed = false
    var onLocalDescription: (@Sendable (PeerSessionDescription) -> Void)?
    var onIceCandidate: (@Sendable (PeerIceCandidate) -> Void)?
    var onDataChannel: (@Sendable (any PeerDataChannel) -> Void)?
    var onConnectionStateChange: (@Sendable (PeerConnectionState) -> Void)?
    var onIceStateChange: (@Sendable (PeerIceState) -> Void)?
    var pendingLocalDescriptions: [PeerSessionDescription] = []
    var pendingCandidates: [PeerIceCandidate] = []
    var pendingChannels: [LibDataChannelDataChannel] = []
  }

  private let id: Int32
  private let state = Mutex(State())

  init(iceServers: [String]) throws {
    let filteredStun = P2PValidation.selectStunServers(iceServers)
    let cStrings: [UnsafeMutablePointer<CChar>?] = filteredStun.map { strdup($0) }
    defer {
      for ptr in cStrings { free(ptr) }
    }
    var config = rtcConfiguration()
    config.iceTransportPolicy = RTC_TRANSPORT_POLICY_ALL
    config.disableAutoNegotiation = false
    config.maxMessageSize = 262_144

    let pcId: Int32 = cStrings.withUnsafeBufferPointer { buffer in
      if !buffer.isEmpty {
        config.iceServers = UnsafeMutablePointer(mutating: buffer.baseAddress).map {
          UnsafeMutableRawPointer($0).assumingMemoryBound(to: UnsafePointer<CChar>?.self)
        }
        config.iceServersCount = Int32(buffer.count)
      }
      return rtcCreatePeerConnection(&config)
    }

    guard pcId >= 0 else {
      throw P2pPunchError(reason: .unsupported, message: "rtcCreatePeerConnection failed (\(pcId))")
    }
    self.id = pcId
    LibDataChannelRegistry.peers.withLock { $0[pcId] = self }

    rtcSetLocalDescriptionCallback(pcId) { pc, sdpPtr, typePtr, _ in
      guard let sdpPtr, let typePtr,
        let peer = LibDataChannelRegistry.peers.withLock({ $0[pc] })
      else { return }
      let sdp = String(cString: sdpPtr)
      let typeStr = String(cString: typePtr).lowercased()
      guard let kind = PeerSessionDescription.Kind(rawValue: typeStr) else { return }
      peer.handleLocalDescription(PeerSessionDescription(type: kind, sdp: sdp))
    }

    rtcSetLocalCandidateCallback(pcId) { pc, candPtr, midPtr, _ in
      guard let candPtr, let midPtr,
        let peer = LibDataChannelRegistry.peers.withLock({ $0[pc] })
      else { return }
      let cand = P2PValidation.normalizeCandidateLine(String(cString: candPtr))
      let mid = String(cString: midPtr)
      guard !cand.isEmpty else { return }
      peer.handleLocalCandidate(PeerIceCandidate(candidate: cand, sdpMid: mid))
    }

    rtcSetStateChangeCallback(pcId) { pc, nextState, _ in
      guard let peer = LibDataChannelRegistry.peers.withLock({ $0[pc] }) else { return }
      peer.handleConnectionState(LibDataChannelPeerConnection.mapConnectionState(nextState))
    }

    rtcSetIceStateChangeCallback(pcId) { pc, nextIceState, _ in
      guard let peer = LibDataChannelRegistry.peers.withLock({ $0[pc] }) else { return }
      peer.handleIceState(LibDataChannelPeerConnection.mapIceState(nextIceState))
    }

    rtcSetDataChannelCallback(pcId) { pc, dcId, _ in
      guard let peer = LibDataChannelRegistry.peers.withLock({ $0[pc] }) else {
        LibDataChannelRegistry.teardownQueue.async {
          _ = rtcClose(dcId)
          _ = rtcDeleteDataChannel(dcId)
        }
        return
      }
      let channel = LibDataChannelDataChannel(id: dcId)
      peer.handleIncomingDataChannel(channel)
    }
  }

  deinit {
    close()
  }

  var connectionState: PeerConnectionState {
    state.withLock { $0.connectionState }
  }

  var iceConnectionState: PeerIceState {
    state.withLock { $0.iceConnectionState }
  }

  var localDescription: PeerSessionDescription? {
    state.withLock { $0.localDescription }
  }

  func setCallbacks(
    onLocalDescription: (@Sendable (PeerSessionDescription) -> Void)?,
    onIceCandidate: (@Sendable (PeerIceCandidate) -> Void)?,
    onDataChannel: (@Sendable (any PeerDataChannel) -> Void)?,
    onConnectionStateChange: (@Sendable (PeerConnectionState) -> Void)?,
    onIceStateChange: (@Sendable (PeerIceState) -> Void)?
  ) {
    let flushed = state.withLock {
      state -> ([PeerSessionDescription], [PeerIceCandidate], [LibDataChannelDataChannel]) in
      state.onLocalDescription = onLocalDescription
      state.onIceCandidate = onIceCandidate
      state.onDataChannel = onDataChannel
      state.onConnectionStateChange = onConnectionStateChange
      state.onIceStateChange = onIceStateChange

      let descs = onLocalDescription != nil ? state.pendingLocalDescriptions : []
      if onLocalDescription != nil { state.pendingLocalDescriptions.removeAll() }

      let cands = onIceCandidate != nil ? state.pendingCandidates : []
      if onIceCandidate != nil { state.pendingCandidates.removeAll() }

      let channels = onDataChannel != nil ? state.pendingChannels : []
      if onDataChannel != nil { state.pendingChannels.removeAll() }

      return (descs, cands, channels)
    }
    if let onLocalDescription {
      for desc in flushed.0 { onLocalDescription(desc) }
    }
    if let onIceCandidate {
      for cand in flushed.1 { onIceCandidate(cand) }
    }
    if let onDataChannel {
      for ch in flushed.2 { onDataChannel(ch) }
    }
  }

  func createDataChannel(label: String, ordered: Bool) throws -> any PeerDataChannel {
    guard !state.withLock({ $0.closed }) else {
      throw P2pPunchError(reason: .closed, message: "PeerConnection is closed")
    }
    var dcInit = rtcDataChannelInit()
    dcInit.reliability.unordered = !ordered
    dcInit.reliability.unreliable = false
    let dcId = label.withCString { cLabel in
      rtcCreateDataChannelEx(id, cLabel, &dcInit)
    }
    guard dcId >= 0 else {
      throw P2pPunchError(reason: .iceFailed, message: "rtcCreateDataChannelEx failed (\(dcId))")
    }
    return LibDataChannelDataChannel(id: dcId, knownLabel: label)
  }

  func setLocalDescription(type: PeerSessionDescription.Kind) throws {
    guard !state.withLock({ $0.closed }) else { return }
    let rc = type.rawValue.withCString { rtcSetLocalDescription(id, $0) }
    if rc < 0 && rc != RTC_ERR_NOT_AVAIL {
      // With auto-negotiation enabled, libdatachannel may have already generated the description.
      if localDescription == nil {
        throw P2pPunchError(reason: .iceFailed, message: "rtcSetLocalDescription failed (\(rc))")
      }
    }
  }

  func setRemoteDescription(_ description: PeerSessionDescription) throws {
    guard !state.withLock({ $0.closed }) else {
      throw P2pPunchError(reason: .closed, message: "PeerConnection is closed")
    }
    let rc = description.sdp.withCString { cSdp in
      description.type.rawValue.withCString { cType in
        rtcSetRemoteDescription(id, cSdp, cType)
      }
    }
    guard rc == RTC_ERR_SUCCESS else {
      throw P2pPunchError(reason: .iceFailed, message: "rtcSetRemoteDescription failed (\(rc))")
    }
  }

  func addIceCandidate(_ candidate: PeerIceCandidate) throws {
    guard !state.withLock({ $0.closed }) else { return }
    let rc = candidate.candidate.withCString { cCand in
      candidate.sdpMid.withCString { cMid in
        rtcAddRemoteCandidate(id, cCand, cMid)
      }
    }
    if rc < 0 {
      LibDataChannelRegistry.logger.debug("Ignoring rejected remote ICE candidate (rc=\(rc))")
    }
  }

  func close() {
    let shouldDelete = state.withLock { state -> Bool in
      if state.closed { return false }
      state.closed = true
      state.connectionState = .closed
      state.iceConnectionState = .closed
      state.onLocalDescription = nil
      state.onIceCandidate = nil
      state.onDataChannel = nil
      state.onConnectionStateChange = nil
      state.onIceStateChange = nil
      state.pendingLocalDescriptions.removeAll()
      state.pendingCandidates.removeAll()
      let orphanChannels = state.pendingChannels
      state.pendingChannels.removeAll()
      for ch in orphanChannels { ch.close() }
      return true
    }
    guard shouldDelete else { return }
    LibDataChannelRegistry.peers.withLock { _ = $0.removeValue(forKey: id) }
    let pcId = id
    LibDataChannelRegistry.teardownQueue.async {
      _ = rtcClosePeerConnection(pcId)
      _ = rtcDeletePeerConnection(pcId)
    }
  }

  private func handleLocalDescription(_ desc: PeerSessionDescription) {
    let callback = state.withLock { state -> (@Sendable (PeerSessionDescription) -> Void)? in
      guard !state.closed else { return nil }
      state.localDescription = desc
      if let cb = state.onLocalDescription { return cb }
      state.pendingLocalDescriptions.append(desc)
      return nil
    }
    callback?(desc)
  }

  private func handleLocalCandidate(_ cand: PeerIceCandidate) {
    let callback = state.withLock { state -> (@Sendable (PeerIceCandidate) -> Void)? in
      guard !state.closed else { return nil }
      if let cb = state.onIceCandidate { return cb }
      state.pendingCandidates.append(cand)
      return nil
    }
    callback?(cand)
  }

  private func handleConnectionState(_ next: PeerConnectionState) {
    let callback = state.withLock { state -> (@Sendable (PeerConnectionState) -> Void)? in
      guard !state.closed else { return nil }
      state.connectionState = next
      return state.onConnectionStateChange
    }
    callback?(next)
  }

  private func handleIceState(_ next: PeerIceState) {
    let callback = state.withLock { state -> (@Sendable (PeerIceState) -> Void)? in
      guard !state.closed else { return nil }
      state.iceConnectionState = next
      return state.onIceStateChange
    }
    callback?(next)
  }

  private func handleIncomingDataChannel(_ channel: LibDataChannelDataChannel) {
    let callback = state.withLock { state -> (@Sendable (any PeerDataChannel) -> Void)? in
      guard !state.closed else { return nil }
      if let cb = state.onDataChannel { return cb }
      state.pendingChannels.append(channel)
      return nil
    }
    if let callback {
      callback(channel)
    } else if state.withLock({ $0.closed }) {
      channel.close()
    }
  }

  private static func mapConnectionState(_ raw: rtcState) -> PeerConnectionState {
    switch raw {
    case RTC_NEW: .new
    case RTC_CONNECTING: .connecting
    case RTC_CONNECTED: .connected
    case RTC_DISCONNECTED: .disconnected
    case RTC_FAILED: .failed
    case RTC_CLOSED: .closed
    default: .new
    }
  }

  private static func mapIceState(_ raw: rtcIceState) -> PeerIceState {
    switch raw {
    case RTC_ICE_NEW: .new
    case RTC_ICE_CHECKING: .checking
    case RTC_ICE_CONNECTED: .connected
    case RTC_ICE_COMPLETED: .completed
    case RTC_ICE_FAILED: .failed
    case RTC_ICE_DISCONNECTED: .disconnected
    case RTC_ICE_CLOSED: .closed
    default: .new
    }
  }
}

/// Thread-safe `libdatachannel` `DataChannel` wrapper buffering early frames until `onMessage` is attached.
final class LibDataChannelDataChannel: PeerDataChannel {
  private struct State {
    var open = false
    var closed = false
    var onOpen: (@Sendable () -> Void)?
    var onMessage: (@Sendable (Data) -> Void)?
    var onClose: (@Sendable () -> Void)?
    var onError: (@Sendable (String) -> Void)?
    var onBufferedAmountLow: (@Sendable () -> Void)?
    var pendingMessages: [Data] = []
  }

  private let id: Int32
  let label: String
  private let state: Mutex<State>

  init(id: Int32, knownLabel: String? = nil) {
    self.id = id
    if let knownLabel {
      self.label = knownLabel
    } else {
      var buf = [CChar](repeating: 0, count: 128)
      let len = rtcGetDataChannelLabel(id, &buf, Int32(buf.count))
      if len > 0 {
        let bytes = buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        self.label = String(decoding: bytes, as: UTF8.self)
      } else {
        self.label = ""
      }
    }
    let initiallyOpen = rtcIsOpen(id)
    let initiallyClosed = rtcIsClosed(id)
    self.state = Mutex(State(open: initiallyOpen, closed: initiallyClosed))
    LibDataChannelRegistry.channels.withLock { $0[id] = self }

    rtcSetOpenCallback(id) { dc, _ in
      guard let ch = LibDataChannelRegistry.channels.withLock({ $0[dc] }) else { return }
      ch.handleOpen()
    }
    rtcSetClosedCallback(id) { dc, _ in
      guard let ch = LibDataChannelRegistry.channels.withLock({ $0[dc] }) else { return }
      ch.handleClose()
    }
    rtcSetErrorCallback(id) { dc, errPtr, _ in
      guard let ch = LibDataChannelRegistry.channels.withLock({ $0[dc] }) else { return }
      let msg = errPtr.map { String(cString: $0) } ?? "DataChannel error"
      ch.handleError(msg)
    }
    rtcSetMessageCallback(id) { dc, msgPtr, size, _ in
      // libdatachannel uses size >= 0 for binary messages and size < 0 for null-terminated strings.
      guard size >= 0, let ch = LibDataChannelRegistry.channels.withLock({ $0[dc] }) else { return }
      let payload = size == 0 || msgPtr == nil ? Data() : Data(bytes: msgPtr!, count: Int(size))
      ch.handleMessage(payload)
    }
    rtcSetBufferedAmountLowCallback(id) { dc, _ in
      guard let ch = LibDataChannelRegistry.channels.withLock({ $0[dc] }) else { return }
      ch.handleBufferedAmountLow()
    }
  }

  deinit {
    close()
  }

  var isOpen: Bool {
    state.withLock { !$0.closed && $0.open } || (!state.withLock({ $0.closed }) && rtcIsOpen(id))
  }

  var isClosed: Bool {
    state.withLock { $0.closed } || rtcIsClosed(id)
  }

  var bufferedAmount: Int {
    guard !state.withLock({ $0.closed }) else { return 0 }
    let value = rtcGetBufferedAmount(id)
    return value > 0 ? Int(value) : 0
  }

  func setBufferedAmountLowThreshold(_ bytes: Int) {
    guard !state.withLock({ $0.closed }) else { return }
    _ = rtcSetBufferedAmountLowThreshold(id, Int32(max(0, min(bytes, Int(Int32.max)))))
  }

  func setCallbacks(
    onOpen: (@Sendable () -> Void)?,
    onMessage: (@Sendable (Data) -> Void)?,
    onClose: (@Sendable () -> Void)?,
    onError: (@Sendable (String) -> Void)?,
    onBufferedAmountLow: (@Sendable () -> Void)?
  ) {
    let flushed = state.withLock { state -> [Data] in
      state.onOpen = onOpen
      state.onMessage = onMessage
      state.onClose = onClose
      state.onError = onError
      state.onBufferedAmountLow = onBufferedAmountLow
      guard onMessage != nil, !state.pendingMessages.isEmpty else { return [] }
      let list = state.pendingMessages
      state.pendingMessages.removeAll()
      return list
    }
    if let onMessage {
      for chunk in flushed { onMessage(chunk) }
    }
  }

  func send(_ data: Data) throws {
    guard !state.withLock({ $0.closed }) else { throw TransportError.closed }
    let rc: Int32
    if data.isEmpty {
      var dummy: CChar = 0
      rc = withUnsafePointer(to: &dummy) { ptr in
        rtcSendMessage(id, ptr, 0)
      }
    } else {
      rc = data.withUnsafeBytes { raw in
        guard let base = raw.baseAddress else { return RTC_ERR_INVALID }
        return rtcSendMessage(id, base.assumingMemoryBound(to: CChar.self), Int32(data.count))
      }
    }
    guard rc == RTC_ERR_SUCCESS else {
      throw TransportError.closed
    }
  }

  func close() {
    let shouldDelete = state.withLock { state -> Bool in
      if state.closed { return false }
      state.closed = true
      state.open = false
      state.onOpen = nil
      state.onMessage = nil
      state.onClose = nil
      state.onError = nil
      state.onBufferedAmountLow = nil
      state.pendingMessages.removeAll()
      return true
    }
    guard shouldDelete else { return }
    LibDataChannelRegistry.channels.withLock { _ = $0.removeValue(forKey: id) }
    let dcId = id
    LibDataChannelRegistry.teardownQueue.async {
      _ = rtcClose(dcId)
      _ = rtcDeleteDataChannel(dcId)
    }
  }

  private func handleOpen() {
    let cb = state.withLock { state -> (@Sendable () -> Void)? in
      guard !state.closed else { return nil }
      state.open = true
      return state.onOpen
    }
    cb?()
  }

  private func handleClose() {
    let cb = state.withLock { state -> (@Sendable () -> Void)? in
      guard !state.closed else { return nil }
      state.open = false
      return state.onClose
    }
    cb?()
  }

  private func handleError(_ msg: String) {
    let cb = state.withLock { state -> (@Sendable (String) -> Void)? in
      guard !state.closed else { return nil }
      return state.onError
    }
    cb?(msg)
  }

  private func handleMessage(_ data: Data) {
    let cb = state.withLock { state -> (@Sendable (Data) -> Void)? in
      guard !state.closed else { return nil }
      if let handler = state.onMessage { return handler }
      state.pendingMessages.append(data)
      return nil
    }
    cb?(data)
  }

  private func handleBufferedAmountLow() {
    let cb = state.withLock { state -> (@Sendable () -> Void)? in
      guard !state.closed else { return nil }
      return state.onBufferedAmountLow
    }
    cb?()
  }
}
