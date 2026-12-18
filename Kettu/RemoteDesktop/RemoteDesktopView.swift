import KettuKit
import SwiftUI
import UIKit

/// Full-screen native VideoToolbox Remote Desktop viewer for a paired desktop host.
struct RemoteDesktopView: View {
  let host: HostModel
  let onClose: () -> Void

  @Environment(\.scenePhase) private var scenePhase
  @State private var stream: RemoteDesktopStream
  @State private var touchMode: RemoteDesktopTouchMode = .platformDefault
  @State private var viewport = RemoteDesktopViewport()
  @State private var toolbarCollapsed = false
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
      Color.black.ignoresSafeArea()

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
        topHUD
        if showingDiagnostics {
          diagnosticsHUDCard
            .padding(.horizontal, 12)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
        bannersStack
        Spacer(minLength: 0)
        RemoteDesktopToolbar(
          stream: stream,
          touchMode: $touchMode,
          collapsed: $toolbarCollapsed,
          imeBarVisible: $imeBarVisible,
          viewport: $viewport,
          onDisconnect: disconnectAndClose
        )
      }
      .padding(.top, 4)
      .animation(.snappy(duration: 0.22), value: showingDiagnostics)
    }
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
  }

  // MARK: - Top Compact HUD

  private var topHUD: some View {
    HStack(spacing: 8) {
      hostStatusChip

      Spacer(minLength: 4)

      if stream.displays.count > 1 {
        displaySwitcherChip
      }

      touchModeChip
    }
    .padding(.horizontal, 12)
  }

  private var hostStatusChip: some View {
    Button {
      showingDiagnostics.toggle()
    } label: {
      HStack(spacing: 7) {
        Circle()
          .fill(connectionDotColor)
          .frame(width: 7.5, height: 7.5)
        VStack(alignment: .leading, spacing: 0.5) {
          HStack(spacing: 5) {
            Text(verbatim: host.displayName)
              .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
              .foregroundStyle(.white)
              .lineLimit(1)
            if let badge = shortRouteBadge(stream.routeKind) {
              Text(verbatim: badge)
                .font(Typography.mono(9.5, relativeTo: .caption2))
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Color.white.opacity(0.15), in: Capsule())
            }
          }
          if let metricsLine {
            Text(verbatim: metricsLine)
              .font(Typography.mono(10.5, relativeTo: .caption2))
              .foregroundStyle(.white.opacity(0.74))
              .lineLimit(1)
          }
        }
        Image(icon: .activity)
          .font(Typography.icon(11.5, .semibold))
          .foregroundStyle(showingDiagnostics ? Palette.switchOn : .white.opacity(0.65))
      }
      .padding(.horizontal, 11)
      .padding(.vertical, 6)
      .kettuGlass(in: Capsule(), interactive: true, fallback: .darkOverlay)
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Stream diagnostics")
  }

  private var displaySwitcherChip: some View {
    let total = stream.displays.count
    let activePos = (stream.displays.firstIndex { $0.index == stream.activeDisplayIndex } ?? 0) + 1
    return Menu {
      ForEach(stream.displays) { display in
        Button {
          stream.selectDisplay(display.index)
        } label: {
          let label = display.name.isEmpty ? String(localized: "Display \(display.index + 1)") : display.name
          let res = display.width > 0 && display.height > 0 ? " (\(display.width)×\(display.height))" : ""
          if display.index == stream.activeDisplayIndex {
            Label("\(label)\(res)", image: .check)
          } else {
            Text(verbatim: "\(label)\(res)")
          }
        }
      }
    } label: {
      HStack(spacing: 5) {
        if stream.isSwitchingDisplay {
          ProgressView().controlSize(.mini).tint(.white)
        } else {
          Image(icon: .computer)
            .font(Typography.icon(12.5, .medium))
        }
        Text("Display \(activePos)/\(total)")
          .font(Typography.scaled(12, .medium, relativeTo: .caption))
          .monospacedDigit()
      }
      .foregroundStyle(.white.opacity(0.95))
      .padding(.horizontal, 10)
      .frame(height: 32)
      .kettuGlass(in: Capsule(), interactive: true, fallback: .darkOverlay)
    }
    .menuOrder(.fixed)
  }

  private var touchModeChip: some View {
    Button {
      touchMode = touchMode == .trackpad ? .direct : .trackpad
    } label: {
      HStack(spacing: 4) {
        Image(icon: touchMode == .trackpad ? .cursor : .hand)
          .font(Typography.icon(12, .medium))
        Text(touchMode == .trackpad ? "Trackpad" : "Direct")
          .font(Typography.scaled(12, .medium, relativeTo: .caption))
      }
      .foregroundStyle(.white.opacity(0.95))
      .padding(.horizontal, 10)
      .frame(height: 32)
      .kettuGlass(in: Capsule(), interactive: true, fallback: .darkOverlay)
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Touch mode")
    .accessibilityValue(touchMode == .trackpad ? String(localized: "Trackpad") : String(localized: "Direct"))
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
          Text("Stream diagnostics")
            .font(Typography.scaled(13, .semibold, relativeTo: .footnote))
            .foregroundStyle(.white)
        }
        Spacer()
        Button {
          showingDiagnostics = false
        } label: {
          Image(icon: .close)
            .font(Typography.icon(12, .semibold))
            .foregroundStyle(.white.opacity(0.72))
            .frame(width: 24, height: 24)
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
        diagnosticCell(label: "Transport", value: routeDisplayName(stream.routeKind))
        diagnosticCell(label: "E2E RTT", value: formatMs(stream.displayRttMs))
        diagnosticCell(label: "Encode", value: formatEncodeCell())
        diagnosticCell(label: "Decode", value: formatMs(stream.displayDecodeMs))
        diagnosticCell(label: "Frame rate", value: formatFps(stream.displayFps))
        diagnosticCell(label: "Bitrate", value: formatBitrate(stream.displayBitrateBps))
        diagnosticCell(label: "Est. bandwidth", value: formatBitrate(stream.displayEstimatedBandwidthBps))
        diagnosticCell(label: "Resolution", value: formatResolution())
        diagnosticCell(label: "IDR / min", value: "\(stream.displayIdrPerMin)")
        diagnosticCell(label: "Dropped frames", value: "\(stream.displayDroppedFrames)")
      }

      Divider().overlay(Color.white.opacity(0.14))

      HStack {
        Text("Local cursor")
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

      if let notice = stream.notice {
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

      Text("\(agent.agentName) is using Computer Use on this computer. Taking control will pause the agent.")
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
          Text("Currently viewing read-only · \(name) is controlling")
        } else {
          Text("Currently viewing read-only")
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
          Text(stream.controlledByAnotherDevice ? "Take Over" : "Control")
            .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .frame(height: 28)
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
        .lineLimit(3)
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
          Text("Establishing direct P2P connection to \(host.displayName)…")
            .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)

        case .reconnectingP2p:
          ProgressView().tint(.white)
          Text("Direct P2P connection dropped. Reconnecting P2P…")
            .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)

        case .paused:
          Image(icon: .pause)
            .font(Typography.icon(24, .medium))
            .foregroundStyle(.white.opacity(0.85))
          Text("Stream paused")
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
          Text(verbatim: message.isEmpty ? String(localized: "Unable to open remote desktop.") : message)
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

      Text("Direct, P2P, or Supported Relay Required")
        .font(Typography.scaled(15.5, .semibold, relativeTo: .subheadline))
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)

      Text("The Community Sponsored Pool and main relay do not carry Remote Desktop video traffic.")
        .font(Typography.scaled(13, .regular, relativeTo: .footnote))
        .foregroundStyle(.white.opacity(0.82))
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
        Text("How to connect:")
          .font(Typography.scaled(12, .semibold, relativeTo: .caption))
          .foregroundStyle(.white.opacity(0.9))
        guidanceRow("Connect on the same LAN or over a VPN for direct access.")
        guidanceRow("Enable Official Relay (Pro) on the host for cross-network streaming.")
        guidanceRow("Deploy a self-hosted kettu-relay for unlimited private Remote Desktop streaming.")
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
      .frame(height: 36)
      .background(Color.white.opacity(0.14), in: Capsule())
      .buttonStyle(.plain)

      Button(retryLabel) {
        stream.reconnect(bypassBackoff: true)
      }
      .font(Typography.scaled(14, .semibold, relativeTo: .subheadline))
      .foregroundStyle(.white)
      .padding(.horizontal, 16)
      .frame(height: 36)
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
    var parts: [String] = []
    if let rtt = stream.displayRttMs {
      parts.append(String(format: "%.0f ms", max(1, rtt.rounded())))
    } else if let decode = stream.displayDecodeMs {
      parts.append(String(format: "%.0f ms", max(1, decode.rounded())))
    }
    if let fps = stream.displayFps, fps > 0 {
      parts.append(String(format: "%.0f fps", fps.rounded()))
    } else if stream.phase == .connecting || stream.phase == .connectingP2p || stream.phase == .reconnectingP2p {
      parts.append(String(localized: "Connecting…"))
    }
    if stream.usingJpegFallback {
      parts.append("JPEG")
    }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }

  private func shortRouteBadge(_ route: RemoteDesktopRouteKind?) -> String? {
    switch route {
    case .lanDirect: String(localized: "LAN")
    case .direct: String(localized: "Direct")
    case .p2p: "P2P"
    case .ownRelay: String(localized: "Own Relay")
    case .officialRelay: String(localized: "Official Relay")
    case .ssh: "SSH"
    case .local: String(localized: "Local")
    case .relay: String(localized: "Relay")
    case nil: nil
    }
  }

  private func routeDisplayName(_ route: RemoteDesktopRouteKind?) -> String {
    switch route {
    case .lanDirect: String(localized: "LAN Direct")
    case .direct: String(localized: "Direct")
    case .p2p: String(localized: "P2P Direct")
    case .ownRelay: String(localized: "Self-Hosted Relay")
    case .officialRelay: String(localized: "Official Relay (Pro)")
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
          "Symmetric NAT detected on this network (external port mappings vary across STUN servers), preventing direct P2P hole-punching."
      )
    case .udpBlocked:
      return String(
        localized:
          "UDP traffic appears to be blocked by a firewall or network policy (no STUN responses were received)."
      )
    case .timeout:
      return String(localized: "Direct P2P connection timed out before both sides could reach each other.")
    case .iceFailed:
      return String(localized: "Could not establish a direct P2P path between this device and the host.")
    case .rateLimited:
      return String(localized: "Too many P2P attempts in a short period. Wait a moment and try again.")
    case .unsupported:
      return String(
        localized:
          "Direct P2P is unavailable on this host or client. Update Tutti on both sides or use another direct path."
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
    case .unknown:
      return notice.message
    }
  }

  private func closeReasonText(_ reason: RemoteDesktopCloseReason) -> String {
    switch reason {
    case .hostDisconnected:
      String(localized: "Disconnected from \(host.displayName).")
    case .kickedByOwner:
      String(localized: "Session was ended on \(host.displayName).")
    case .pluginStopped:
      String(localized: "Remote desktop stopped on \(host.displayName).")
    case .disabled:
      String(localized: "Remote desktop was turned off on \(host.displayName).")
    case .unknown:
      String(localized: "Remote desktop session ended.")
    }
  }

  private func disconnectAndClose() {
    stream.stop()
    onClose()
  }
}
