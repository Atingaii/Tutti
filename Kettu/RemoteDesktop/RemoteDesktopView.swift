import KettuKit
import SwiftUI
import UIKit

/// A computer's screen, full screen: its picture, its name with how fast it comes over the top,
/// and what the fingers do under it.
struct RemoteDesktopView: View {
  let host: HostModel
  let onClose: () -> Void

  @Environment(\.scenePhase) private var scenePhase
  @State private var stream: RemoteDesktopStream
  @State private var touchMode: RemoteDesktopTouchMode = .platformDefault
  @State private var viewport = RemoteDesktopViewport()
  @State private var bare = false
  @State private var imeBarVisible = false
  @State private var showingDiagnostics = false
  @State private var orientationToken = UUID()

  init(host: HostModel, onClose: @escaping () -> Void) {
    self.host = host
    self.onClose = onClose
    _stream = State(initialValue: RemoteDesktopStream(host: host))
  }

  var body: some View {
    ZStack {
      Color(red: 0.043, green: 0.047, blue: 0.055).ignoresSafeArea()

      RemoteDesktopCanvasView(
        stream: stream,
        touchMode: touchMode,
        pictureSize: stream.pictureSize,
        fallbackImage: stream.fallbackImage,
        usingJpegFallback: stream.usingJpegFallback,
        cursor: stream.cursor,
        cursorIncluded: stream.cursorIncluded,
        canControl: stream.canControl,
        hasStickyModifiers: stream.stickyModifiers.hasActiveModifiers,
        viewport: $viewport
      )
      .ignoresSafeArea()

      if !stream.hasRenderedFrame || stream.phase.isEnded || !stream.connectionState.isConnected {
        stateOverlay
      }

      VStack(spacing: 8) {
        topBar
        if showingDiagnostics {
          diagnosticsHUDCard
            .padding(.horizontal, 16)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
        bannersStack
        Spacer(minLength: 0)
        if !stream.phase.isEnded {
          RemoteDesktopToolbar(
            stream: stream, touchMode: $touchMode, bare: bare, imeBarVisible: $imeBarVisible)
        }
      }
      .padding(.top, 4)
      .animation(.snappy(duration: 0.22), value: showingDiagnostics)
      .animation(.snappy(duration: 0.22), value: bare)
    }
    .popHost()
    .preferredColorScheme(.dark)
    .statusBarHidden(true)
    .kettuVerticalBarDisabled()
    .onAppear {
      OrientationLock.allowLandscape(orientationToken)
      UIApplication.shared.isIdleTimerDisabled = true
      stream.start()
      stream.setSceneActive(scenePhase == .active)
    }
    .onDisappear {
      stream.stop()
      UIApplication.shared.isIdleTimerDisabled = false
      OrientationLock.disallowLandscape(orientationToken)
    }
    .onChange(of: scenePhase) { _, next in
      stream.setSceneActive(next == .active)
    }
    .onChange(of: stream.activeDisplayIndex) { _, _ in
      viewport.reset()
    }
  }

  // MARK: - Top bar

  private var topBar: some View {
    ZStack {
      if !bare {
        VStack(spacing: 2) {
          Text(verbatim: host.displayName)
            .font(Typography.scaled(17, .semibold, relativeTo: .headline))
            .foregroundStyle(.white)
            .lineLimit(1)
          HStack(spacing: 5) {
            Circle().fill(connectionDotColor).frame(width: 6, height: 6)
            Text(
              verbatim: metricsLine ?? (stream.phase.isEnded ? String(localized: "Not connected") : host.statusLabel)
            )
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.62))
            .lineLimit(1)
          }
        }
        .padding(.horizontal, 64)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
      }
      HStack {
        if !bare { GlassButton(.close, label: "Close", action: disconnectAndClose) }
        Spacer(minLength: 0)
        PopButton(items: moreItems) {
          Image(icon: .more).font(Typography.icon(20)).foregroundStyle(.white)
            .frame(width: 42, height: 42)
            .kettuGlass(in: Capsule(), interactive: true, fallback: .darkOverlay)
        }
        .opacity(bare ? 0.6 : 1)
        .accessibilityLabel("More")
      }
    }
    .padding(.horizontal, 16)
    .kettuClearsWindowControls()
  }

  private func moreItems() -> [PopItem] {
    let qualities: [(RemoteDesktopQuality, String)] = [
      (.auto, String(localized: "Auto")), (.smooth, String(localized: "Smooth")),
      (.crisp, String(localized: "Crisp")), (.native, String(localized: "Native")),
    ]
    let watching = stream.touchLocked || stream.mode == .view
    var items: [PopItem] = [
      .more(
        String(localized: "Quality"), icon: .sliders, value: qualities.first { $0.0 == stream.quality }?.1,
        qualities.map { quality, name in
          .row(name, on: stream.quality == quality) { stream.setQuality(quality) }
        }),
      .row(String(localized: "Only watch"), icon: .eye, on: watching) {
        if stream.controlledByAnotherDevice { stream.takeOver() } else { stream.setTouchLocked(!stream.touchLocked) }
      },
    ]
    if stream.canControl {
      items.append(.row(String(localized: "Switch app"), icon: .apps) { stream.sendMacro(.switchApp) })
    }
    if viewport.scale > 1.01 {
      items.append(.row(String(localized: "Fit the whole screen"), icon: .fit) { viewport.reset() })
    }
    if !OrientationLock.supportsFreeRotation() {
      items.append(
        .row(String(localized: "Rotate screen"), icon: .screenRotate) { OrientationLock.toggleOrientation() })
    }
    items.append(.line)
    items.append(
      .row(String(localized: "Connection details"), icon: .activity, on: showingDiagnostics) {
        showingDiagnostics.toggle()
      })
    items.append(
      .row(bare ? String(localized: "Show controls") : String(localized: "Hide controls"), icon: .expand) {
        imeBarVisible = false
        bare.toggle()
      })
    return items
  }

  // MARK: - Diagnostics HUD Card

  private var diagnosticsHUDCard: some View {
    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    return VStack(alignment: .leading, spacing: 10) {
      HStack {
        HStack(spacing: 6) {
          Image(icon: .activity)
            .font(Typography.icon(13.5, .semibold))
            .foregroundStyle(Palette.switchOn)
          Text("Connection details")
            .font(Typography.scaled(13, .semibold, relativeTo: .footnote))
            .foregroundStyle(.white)
        }
        Spacer()
        Button {
          showingDiagnostics = false
        } label: {
          Image(icon: .close)
            .font(Typography.icon(14, .semibold))
            .foregroundStyle(.white.opacity(0.72))
            .frame(width: 44, height: 30)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
      }

      LazyVGrid(
        columns: [
          GridItem(.flexible(), spacing: 10, alignment: .leading),
          GridItem(.flexible(), spacing: 10, alignment: .leading),
        ],
        spacing: 8
      ) {
        diagnosticCell(label: "Way", value: routeDisplayName(stream.routeKind))
        diagnosticCell(label: "Round trip", value: formatMs(stream.displayRttMs))
        diagnosticCell(label: "Encode", value: formatEncodeCell())
        diagnosticCell(label: "Decode", value: formatMs(stream.displayDecodeMs))
        diagnosticCell(label: "Pictures a second", value: formatFps(stream.displayFps))
        diagnosticCell(label: "Bitrate", value: formatBitrate(stream.displayBitrateBps))
        diagnosticCell(label: "Room for", value: formatBitrate(stream.displayEstimatedBandwidthBps))
        diagnosticCell(label: "Resolution", value: formatResolution())
        diagnosticCell(label: "Full pictures a minute", value: "\(stream.displayIdrPerMin)")
        diagnosticCell(label: "Dropped pictures", value: "\(stream.displayDroppedFrames)")
      }

      Divider().overlay(Color.white.opacity(0.14))

      HStack {
        Text("Draw the pointer here")
          .font(Typography.scaled(12, .medium, relativeTo: .caption))
          .foregroundStyle(.white.opacity(0.86))
        Spacer()
        Toggle(
          "",
          isOn: Binding(
            get: { stream.localCursorEnabled },
            set: { stream.setLocalCursor($0) }
          )
        )
        .labelsHidden()
        .tint(Palette.switchOn)
        .scaleEffect(0.82, anchor: .trailing)
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .frame(maxWidth: 340, alignment: .leading)
    .kettuGlass(in: shape, interactive: true, fallback: .darkOverlay)
    .overlay(shape.strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75))
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func diagnosticCell(label: LocalizedStringKey, value: String) -> some View {
    VStack(alignment: .leading, spacing: 1.5) {
      Text(label)
        .font(Typography.scaled(10.5, .medium, relativeTo: .caption2))
        .foregroundStyle(.white.opacity(0.58))
      Text(verbatim: value)
        .font(Typography.mono(12, relativeTo: .caption))
        .foregroundStyle(.white.opacity(0.95))
        .lineLimit(1)
    }
  }

  // MARK: - Read-Only Takeover, Agent & Host Notice Banners

  @ViewBuilder private var bannersStack: some View {
    VStack(spacing: 6) {
      if let agent = stream.agentOperator, !stream.phase.isEnded {
        agentOperatorBanner(agent)
          .transition(.move(edge: .top).combined(with: .opacity))
      }

      if stream.mode == .view, stream.viewerId != nil, !stream.phase.isEnded {
        readOnlyBanner
          .transition(.move(edge: .top).combined(with: .opacity))
      }

      if let notice = stream.notice, !stream.phase.isEnded || notice.code.staysAfterEnd {
        noticeBanner(notice)
          .transition(.move(edge: .top).combined(with: .opacity))
      }
    }
    .padding(.horizontal, 12)
    .animation(.snappy(duration: 0.24), value: stream.mode)
    .animation(.snappy(duration: 0.24), value: stream.activeController?.viewerId)
    .animation(.snappy(duration: 0.24), value: stream.agentOperator?.sessionId)
    .animation(.snappy(duration: 0.24), value: stream.notice?.id)
  }

  private func agentOperatorBanner(_ agent: RemoteDesktopAgentOperator) -> some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    return HStack(spacing: 10) {
      Image(icon: .bot)
        .font(Typography.icon(15, .semibold))
        .foregroundStyle(Palette.switchOn)

      Text("\(agent.agentName) is using this computer. Touch anything to pause it.")
        .font(Typography.scaled(12.5, .medium, relativeTo: .footnote))
        .foregroundStyle(.white.opacity(0.95))
        .lineLimit(2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 9)
    .kettuGlass(in: shape, interactive: false, tint: Palette.switchOn.opacity(0.16), fallback: .darkOverlay)
    .overlay(shape.strokeBorder(Palette.switchOn.opacity(0.5), lineWidth: 0.8))
  }

  private var readOnlyBanner: some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    return HStack(spacing: 10) {
      Image(icon: .eye)
        .font(Typography.icon(15, .semibold))
        .foregroundStyle(Palette.paneYou)

      Group {
        if let controller = stream.activeController, stream.controlledByAnotherDevice {
          let name = controller.deviceName.isEmpty ? String(localized: "Another device") : controller.deviceName
          Text("\(name) is in control. You are watching.")
        } else {
          Text("You are only watching.")
        }
      }
      .font(Typography.scaled(13, .medium, relativeTo: .footnote))
      .foregroundStyle(.white.opacity(0.95))
      .lineLimit(2)
      .frame(maxWidth: .infinity, alignment: .leading)

      Button {
        if stream.controlledByAnotherDevice {
          stream.takeOver()
        } else {
          stream.setTouchLocked(false)
        }
      } label: {
        HStack(spacing: 5) {
          if stream.isTakingOver {
            ProgressView().controlSize(.mini).tint(.white)
          }
          Text(
            stream.controlledByAnotherDevice
              ? "Take over" : LocalizedStringResource("Remote control: Control", defaultValue: "Control")
          )
          .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(Palette.paneYou, in: Capsule())
      }
      .buttonStyle(.plain)
      .disabled(stream.isTakingOver)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 9)
    .kettuGlass(in: shape, interactive: true, tint: Palette.paneYou.opacity(0.18), fallback: .darkOverlay)
    .overlay(shape.strokeBorder(Palette.paneYou.opacity(0.55), lineWidth: 0.8))
  }

  private func noticeBanner(_ notice: RemoteDesktopStream.Notice) -> some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    let accent = Color(red: 0.96, green: 0.72, blue: 0.22)
    return HStack(spacing: 10) {
      Image(icon: .alert)
        .font(Typography.icon(15, .semibold))
        .foregroundStyle(accent)

      Text(verbatim: noticeText(notice))
        .font(Typography.scaled(12.5, .medium, relativeTo: .footnote))
        .foregroundStyle(.white.opacity(0.95))
        .lineLimit(8)
        .frame(maxWidth: .infinity, alignment: .leading)

      Button {
        stream.dismissNotice()
      } label: {
        Image(icon: .close)
          .font(Typography.icon(12, .semibold))
          .foregroundStyle(.white.opacity(0.75))
          .frame(width: 24, height: 24)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Dismiss notice")
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 9)
    .kettuGlass(in: shape, interactive: false, tint: accent.opacity(0.16), fallback: .darkOverlay)
    .overlay(shape.strokeBorder(accent.opacity(0.55), lineWidth: 0.8))
  }

  // MARK: - Connection / Restriction / Ended Overlay

  @ViewBuilder private var stateOverlay: some View {
    let cardShape = RoundedRectangle(cornerRadius: 20, style: .continuous)
    VStack(spacing: 12) {
      if !stream.connectionState.isConnected {
        ProgressView().tint(.white)
        Text(verbatim: host.statusLabel)
          .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
          .foregroundStyle(.white)
          .multilineTextAlignment(.center)
      } else {
        switch stream.phase {
        case .connecting:
          ProgressView().tint(.white)
          Text("Connecting to \(host.displayName)…")
            .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)

        case .connectingP2p:
          ProgressView().tint(.white)
          Text("Finding a direct way to \(host.displayName)…")
            .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)

        case .reconnectingP2p:
          ProgressView().tint(.white)
          Text("The direct way dropped. Finding it again…")
            .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)

        case .paused:
          Image(icon: .pause)
            .font(Typography.icon(24, .medium))
            .foregroundStyle(.white.opacity(0.85))
          Text("Paused")
            .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
            .foregroundStyle(.white)

        case .live:
          EmptyView()

        case .restricted(let info):
          restrictionContent(info)

        case .closed(let reason, _):
          Image(icon: .unavailable)
            .font(Typography.icon(24, .medium))
            .foregroundStyle(.white.opacity(0.85))
          Text(verbatim: closeReasonText(reason))
            .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
          endedButtons(retryLabel: "Reconnect")

        case .failed(let message):
          Image(icon: .alertCircle)
            .font(Typography.icon(24, .medium))
            .foregroundStyle(Palette.dangerStrong)
          Text(verbatim: message.isEmpty ? String(localized: "Could not open the screen.") : message)
            .font(Typography.scaled(14.5, .medium, relativeTo: .subheadline))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
          endedButtons(retryLabel: "Reconnect")
        }
      }
    }
    .padding(.horizontal, 22)
    .padding(.vertical, 18)
    .frame(maxWidth: isRestrictedPhase ? 350 : 300)
    .kettuGlass(in: cardShape, interactive: true, fallback: .darkOverlay)
  }

  private var isRestrictedPhase: Bool {
    if case .restricted = stream.phase { return true }
    return false
  }

  private func restrictionContent(_ info: RemoteDesktopStream.RestrictionInfo) -> some View {
    VStack(spacing: 10) {
      Image(icon: .shield)
        .font(Typography.icon(26, .semibold))
        .foregroundStyle(Palette.limitWarn)

      Text("The free relays don’t carry a screen")
        .font(Typography.scaled(15.5, .semibold, relativeTo: .subheadline))
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)

      if let diagnosis = p2pDiagnosisText(for: info.p2pReason) {
        Text(verbatim: diagnosis)
          .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
          .foregroundStyle(Palette.limitWarn)
          .multilineTextAlignment(.leading)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 10)
          .padding(.vertical, 8)
          .background(Palette.limitWarn.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      }

      VStack(alignment: .leading, spacing: 5) {
        Text("Any of these works:")
          .font(Typography.scaled(12, .semibold, relativeTo: .caption))
          .foregroundStyle(.white.opacity(0.9))
        guidanceRow("Join the same Wi-Fi, or a VPN to it.")
        guidanceRow("Turn on the official relay on the computer.")
        guidanceRow("Add a relay of your own.")
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.top, 2)

      endedButtons(retryLabel: "Retry")
    }
  }

  private func guidanceRow(_ text: LocalizedStringKey) -> some View {
    HStack(alignment: .top, spacing: 6) {
      Text(verbatim: "•")
        .font(Typography.scaled(12, .semibold, relativeTo: .caption))
        .foregroundStyle(.white.opacity(0.65))
      Text(text)
        .font(Typography.scaled(12, .regular, relativeTo: .caption))
        .foregroundStyle(.white.opacity(0.78))
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func endedButtons(retryLabel: LocalizedStringKey) -> some View {
    HStack(spacing: 10) {
      Button("Close") {
        disconnectAndClose()
      }
      .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
      .foregroundStyle(.white.opacity(0.9))
      .padding(.horizontal, 16)
      .frame(height: 44)
      .background(Color.white.opacity(0.14), in: Capsule())
      .buttonStyle(.plain)

      Button(retryLabel) {
        stream.reconnect(bypassBackoff: true)
      }
      .font(Typography.scaled(14, .semibold, relativeTo: .subheadline))
      .foregroundStyle(.white)
      .padding(.horizontal, 16)
      .frame(height: 44)
      .background(Palette.switchOn, in: Capsule())
      .buttonStyle(.plain)
    }
    .padding(.top, 4)
  }

  // MARK: - Formatting & Copy Helpers

  private var connectionDotColor: Color {
    if !stream.connectionState.isConnected { return Palette.limitWarn }
    switch stream.phase {
    case .live: return Palette.online
    case .connecting, .connectingP2p, .reconnectingP2p, .paused: return Palette.limitWarn
    case .restricted: return Palette.limitWarn
    case .closed, .failed: return Palette.dangerStrong
    }
  }

  private var metricsLine: String? {
    let connecting = [.connecting, .connectingP2p, .reconnectingP2p].contains(stream.phase)
    return RemoteDesktopMetricsLine.text(
      ended: stream.phase.isEnded, rttMs: stream.displayRttMs, decodeMs: stream.displayDecodeMs, fps: stream.displayFps,
      connecting: connecting ? String(localized: "Connecting…") : nil, jpeg: stream.usingJpegFallback)
  }

  private func routeDisplayName(_ route: RemoteDesktopRouteKind?) -> String {
    switch route {
    case .lanDirect: String(localized: "Local network")
    case .direct: String(localized: "Direct")
    case .p2p: String(localized: "Direct")
    case .ownRelay: String(localized: "Own relay")
    case .officialRelay: String(localized: "Official relay")
    case .ssh: "SSH"
    case .local: String(localized: "Local")
    case .relay: String(localized: "Relay")
    case nil: "—"
    }
  }

  private func formatMs(_ value: Double?) -> String {
    guard let value, value.isFinite, value >= 0 else { return "—" }
    return String(format: "%.0f ms", max(0, value.rounded()))
  }

  private func formatFps(_ value: Double?) -> String {
    guard let value, value.isFinite, value > 0 else { return "—" }
    return String(format: "%.0f fps", value.rounded())
  }

  private func formatBitrate(_ bps: Double?) -> String {
    guard let bps, bps.isFinite, bps > 0 else { return "—" }
    if bps >= 1_000_000 {
      return String(format: "%.1f Mbps", bps / 1_000_000)
    }
    return String(format: "%.0f Kbps", bps / 1_000)
  }

  private func formatEncodeCell() -> String {
    let hwLabel = stream.displayHardwareEncoded ? String(localized: "HW") : String(localized: "SW")
    if let ms = stream.displayEncodeMs {
      return "\(hwLabel) · \(String(format: "%.0f ms", ms.rounded()))"
    }
    return hwLabel
  }

  private func formatResolution() -> String {
    if let stats = stream.sessionStats, stats.width > 0, stats.height > 0 {
      return "\(stats.width)×\(stats.height)"
    }
    if let size = stream.pictureSize, size.width > 0, size.height > 0 {
      return "\(Int(size.width))×\(Int(size.height))"
    }
    return "—"
  }

  private func p2pDiagnosisText(for reason: P2pFailureReason?) -> String? {
    switch reason {
    case .symmetricNat:
      return String(
        localized:
          "This network gives each connection another address, so no direct way gets through."
      )
    case .udpBlocked:
      return String(
        localized:
          "A firewall on this network blocks direct connections."
      )
    case .timeout:
      return String(localized: "The two sides did not reach each other in time.")
    case .iceFailed:
      return String(localized: "No direct way between this device and the computer was found.")
    case .rateLimited:
      return String(localized: "Too many tries at once. Wait a moment and try again.")
    case .unsupported:
      return String(
        localized:
          "One side is too old for a direct way. Update Tutti on both."
      )
    case .closed, nil:
      return nil
    }
  }

  private func noticeText(_ notice: RemoteDesktopStream.Notice) -> String {
    switch notice.code {
    case .uipiBlocked:
      if !notice.message.isEmpty { return notice.message }
      return String(
        localized: "An elevated administrator window is blocking remote input on \(host.displayName)."
      )
    case .permissionLost:
      if !notice.message.isEmpty { return notice.message }
      return String(
        localized: "Screen Recording or Accessibility permission was revoked on \(host.displayName)."
      )
    case .encoderFallback:
      if !notice.message.isEmpty { return notice.message }
      return String(localized: "Switched to compatibility video mode.")
    case .screenSaverViewOnly:
      return String(
        localized:
          "The screen saver on \(host.displayName) is on. This device only watches, so Tutti leaves it on. Turn off Only watch to close it, or wait: the picture appears by itself when it ends."
      )
    case .screenSaverProtected:
      return String(
        localized:
          "The screen saver on \(host.displayName) is on and asks for a sign-in there, so Tutti can’t close it. The picture appears by itself once someone signs in."
      )
    case .screenSaverActive:
      return String(
        localized:
          "The screen saver on \(host.displayName) is on and Tutti couldn’t close it. The picture appears by itself when it ends."
      )
    case .screenLocked:
      return String(localized: "\(host.displayName) is locked. Unlock it at the computer itself.")
    case .displayWaiting:
      return String(localized: "Waiting for this display's picture…")
    case .unknown where !notice.isOwn:
      return String(
        localized: "The computer sent a notice this version of the app doesn't know yet. Update the app to see it.")
    case .uipiCleared, .screenSaverCleared, .screenUnlocked, .displayReady, .unknown:
      return notice.message
    }
  }

  private func closeReasonText(_ reason: RemoteDesktopCloseReason) -> String {
    switch reason {
    case .hostDisconnected:
      String(localized: "Disconnected from \(host.displayName).")
    case .kickedByOwner:
      String(localized: "It was ended on \(host.displayName).")
    case .pluginStopped:
      String(localized: "Its screen stopped being shared on \(host.displayName).")
    case .disabled:
      String(localized: "Remote Desktop was turned off on \(host.displayName).")
    case .unknown:
      String(localized: "The connection ended.")
    }
  }

  private func disconnectAndClose() {
    stream.stop()
    onClose()
  }
}
