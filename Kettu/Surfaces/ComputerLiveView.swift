import KettuKit
import SwiftUI

/// Full Computer live surface pushed from the Workbench `Computer` tile (`g6-live/computer*.html`).
/// Shows the app window currently used by the session's agent with outer orange halo, live status,
/// privacy notice, tap-guard bubble, separated `Stop` / `Take over` / `Hand back` controls, and the
/// `Not in use` empty state with last-used app and D2 owner-editable Computer use switch.
struct ComputerLiveView: View {
  let session: SessionModel

  @State private var switching = false
  @State private var tapBubbleLocation: CGPoint?
  @State private var lastUsedApp: String?
  @State private var lastStoppedAt: Date?
  @State private var computerUseEnabled: Bool?
  @State private var togglingSetting = false
  @State private var keyboardOpen = false
  @State private var typedText = ""
  @State private var toast: MarketToast?
  @FocusState private var typingFocused: Bool

  private var host: HostModel { session.host }
  private var sessionId: String { session.id }
  private var agentName: String { session.agentName }
  private var computer: ComputerUse? { session.session?.computer }
  private var heldByYou: Bool { computer?.heldByYou == true }
  private var isAgentUsing: Bool { computer != nil && !heldByYou }

  private var appDisplayName: String {
    if let app = computer?.app, !app.isEmpty { return app }
    return String(localized: "an app")
  }

  var body: some View {
    Group {
      if let computer {
        activeView(computer)
      } else {
        idleView
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .overlay(alignment: .bottom) {
      if let toast {
        MarketToastView(toast: toast) { self.toast = nil }
          .padding(.bottom, 84)
          .transition(.move(edge: .bottom).combined(with: .opacity))
          .task(id: toast.id) {
            try? await Task.sleep(for: .seconds(2.5))
            self.toast = nil
          }
      }
    }
    .animation(.easeOut(duration: 0.2), value: toast)
    .panelPage(Text("Computer"), subtitle: host.displayName, gradient: false)
    .toolbar {
      if heldByYou {
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            withAnimation(.snappy(duration: 0.2)) {
              keyboardOpen.toggle()
              typingFocused = keyboardOpen
            }
          } label: {
            Label("Type in window", image: .keyboard)
          }
        }
      }
    }
    .task {
      await loadComputerUseSetting()
      if let app = computer?.app, !app.isEmpty { lastUsedApp = app }
    }
    .onChange(of: computer) { old, next in
      if let app = next?.app, !app.isEmpty {
        lastUsedApp = app
      } else if old != nil && next == nil {
        lastStoppedAt = .now
        keyboardOpen = false
        tapBubbleLocation = nil
      }
    }
  }

  // MARK: Active computer use

  private func activeView(_ computer: ComputerUse) -> some View {
    VStack(spacing: 0) {
      // Context row: app badge + app name + Live pill
      HStack(spacing: 8) {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .fill(Palette.primaryBg)
          .frame(width: 26, height: 26)
          .overlay {
            Image(icon: .apps).font(Typography.icon(14)).foregroundStyle(Palette.primaryInk)
          }
        Text(verbatim: appDisplayName)
          .font(Typography.scaled(15, .semibold, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        if let action = computer.action, !action.isEmpty {
          Text(verbatim: action == "read" ? String(localized: "Reading window") : String(localized: "Operating"))
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
        }
        Spacer(minLength: 8)
        LiveStatusPill(blue: heldByYou)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 10)
      .background(Palette.app)
      .overlay(alignment: .bottom) { Rectangle().fill(Palette.lineSubtle).frame(height: 0.5) }

      GeometryReader { geo in
        ZStack {
          SurfaceDiagonalTray()

          VStack(spacing: 14) {
            Spacer(minLength: 10)
            windowFrame(computer)
              .padding(.horizontal, 16)
              .contentShape(Rectangle())
              .onTapGesture { location in
                if isAgentUsing {
                  withAnimation(.snappy(duration: 0.18)) {
                    tapBubbleLocation = CGPoint(
                      x: min(max(location.x, 130), max(130, geo.size.width - 130)),
                      y: min(max(location.y + 40, 80), max(80, geo.size.height - 90))
                    )
                  }
                } else {
                  tapBubbleLocation = nil
                }
              }

            // Status pill below window
            statusCapsule(computer)

            // Privacy note
            HStack(spacing: 6) {
              Image(icon: .eye).font(Typography.icon(14))
              Text("Only the window \(agentName) uses shows here. Your other windows stay out of it.")
                .multilineTextAlignment(.center)
            }
            .font(Typography.scaled(12.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .padding(.horizontal, 28)

            Spacer(minLength: 10)
          }

          if let loc = tapBubbleLocation, isAgentUsing {
            SurfaceTapGuardBubble(
              title: Text("\(agentName) is using \(appDisplayName)"),
              detail: Text("Take over to click and type in it yourself."),
              busy: switching,
              onTakeOver: {
                tapBubbleLocation = nil
                Task { await takeOver() }
              },
              onDismiss: {
                withAnimation(.easeOut(duration: 0.15)) { tapBubbleLocation = nil }
              }
            )
            .position(loc)
            .transition(.scale(scale: 0.92).combined(with: .opacity))
          }
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      VStack(spacing: 8) {
        if keyboardOpen && heldByYou {
          typingInputBar
        }
        if heldByYou {
          SurfaceOperatorCard(
            mode: .you(
              title: Text("You took over \(appDisplayName)"),
              subtitle: Text("\(agentName) is waiting"),
              busy: switching,
              onHandBack: { Task { await handBack() } }
            )
          )
        } else {
          SurfaceOperatorCard(
            mode: .agent(
              title: Text("\(agentName) is using \(appDisplayName)"),
              subtitle: Text("Take over to click and type in it yourself"),
              busy: switching,
              onStop: { Task { await stopUsing() } },
              onTakeOver: { Task { await takeOver() } }
            )
          )
        }
      }
    }
  }

  private func windowFrame(_ computer: ComputerUse) -> some View {
    VStack(spacing: 0) {
      // macOS-style window title bar
      HStack(spacing: 6) {
        Circle().fill(Color(hex: 0xFF5F57)).frame(width: 9, height: 9)
        Circle().fill(Color(hex: 0xFEBC2E)).frame(width: 9, height: 9)
        Circle().fill(Color(hex: 0x28C840)).frame(width: 9, height: 9)
        Spacer(minLength: 8)
        Text(verbatim: appDisplayName)
          .font(Typography.scaled(12, .medium, relativeTo: .caption))
          .foregroundStyle(Palette.ink2)
          .lineLimit(1)
        Spacer(minLength: 8)
        Color.clear.frame(width: 39, height: 1)
      }
      .padding(.horizontal, 12)
      .frame(height: 30)
      .background(Palette.subtle)
      .overlay(alignment: .bottom) { Rectangle().fill(Palette.lineSubtle).frame(height: 0.5) }

      // Graceful window status surface when host doesn't stream raw desktop frames
      ZStack {
        Palette.card
        VStack(spacing: 12) {
          if isAgentUsing {
            DotMatrix(phase: .chase, size: 22, tint: Palette.paneAgent)
            Text("\(agentName) is working in \(appDisplayName)")
              .font(Typography.scaled(15, .semibold, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink)
              .multilineTextAlignment(.center)
            Text("The window runs live on \(host.displayName).")
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(Palette.ink3)
              .multilineTextAlignment(.center)
          } else {
            Image(icon: .hand).font(Typography.icon(24)).foregroundStyle(Palette.paneYouInk)
            Text("You control \(appDisplayName) on \(host.displayName)")
              .font(Typography.scaled(15, .semibold, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink)
              .multilineTextAlignment(.center)
            Text("\(agentName)’s actions are paused until you hand it back.")
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(Palette.ink3)
              .multilineTextAlignment(.center)
          }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 36)

        if isAgentUsing {
          AgentPointerBadge(agentName: agentName)
            .offset(x: 68, y: 42)
        }
      }
      .frame(minHeight: 200)
    }
    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    .surfaceOuterHalo(active: isAgentUsing, radius: 16)
    .overlay {
      if !isAgentUsing {
        RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
      }
    }
    .shadow(color: .black.opacity(0.08), radius: 14, y: 4)
  }

  private func statusCapsule(_ computer: ComputerUse) -> some View {
    HStack(spacing: 7) {
      if heldByYou {
        Image(icon: .pause).font(Typography.icon(13)).foregroundStyle(Palette.ink3)
        Text("\(agentName) paused")
          .foregroundStyle(Palette.ink3)
      } else {
        DotMatrix(phase: .chase, size: 12, tint: Palette.paneAgent)
        Text(computer.action == "read" ? "Reading window" : "Using app")
          .fontWeight(.semibold)
          .foregroundStyle(Palette.ink)
        Text(verbatim: "· \(appDisplayName)")
          .foregroundStyle(Palette.ink3)
      }
    }
    .font(Typography.scaled(13, relativeTo: .footnote))
    .padding(.horizontal, 14)
    .frame(height: 32)
    .background(Palette.card, in: Capsule())
    .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 0.5))
    .shadow(color: .black.opacity(0.05), radius: 8, y: 2)
  }

  private var typingInputBar: some View {
    HStack(spacing: 8) {
      TextField("Type into \(appDisplayName)…", text: $typedText)
        .font(Typography.body)
        .focused($typingFocused)
        .submitLabel(.send)
        .onSubmit { sendTypedText() }
      Button {
        sendTypedText()
      } label: {
        Image(icon: .send)
          .font(Typography.icon(17))
          .foregroundStyle(typedText.isEmpty ? Palette.disabled : Palette.primaryInk)
          .frame(width: 34, height: 34)
      }
      .buttonStyle(.plain)
      .disabled(typedText.isEmpty)
    }
    .padding(.leading, 14)
    .padding(.trailing, 6)
    .frame(height: 44)
    .background(Palette.card, in: Capsule())
    .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 0.5))
    .padding(.horizontal, 12)
  }

  // MARK: Not in use (`computer-idle.html`)

  private var idleView: some View {
    ScrollView {
      VStack(spacing: 0) {
        VStack(spacing: 10) {
          Tile(icon: .cursor, size: .large, white: true)
          Text("\(agentName) isn’t using the computer")
            .font(Typography.scaled(18, .semibold, relativeTo: .headline))
            .foregroundStyle(Palette.ink)
            .padding(.top, 4)
          Text(
            "When an agent in this session uses an app on \(host.displayName), that one window shows here live, and you can take over."
          )
          .font(Typography.scaled(14, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink3)
          .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 36)
        .padding(.top, 76)

        VStack(spacing: 0) {
          if let lastUsedApp {
            HStack(spacing: 12) {
              Image(icon: .clock).font(Typography.icon(19)).foregroundStyle(Palette.iconInk)
              VStack(alignment: .leading, spacing: 2) {
                Text("Last used \(lastUsedApp)")
                  .font(Typography.body)
                  .foregroundStyle(Palette.ink)
                if let lastStoppedAt {
                  Text("Stopped using the computer at \(lastStoppedAt.formatted(date: .omitted, time: .shortened))")
                    .font(Typography.scaled(12.5, relativeTo: .footnote))
                    .foregroundStyle(Palette.ink3)
                }
              }
              Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, 48)
          }

          HStack(spacing: 12) {
            Image(icon: .cursor).font(Typography.icon(19)).foregroundStyle(Palette.iconInk)
            Text("Computer use on \(host.displayName)")
              .font(Typography.body)
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            Spacer(minLength: 8)
            if let enabled = computerUseEnabled {
              Toggle(
                "",
                isOn: Binding(
                  get: { enabled },
                  set: { next in Task { await toggleComputerUse(next) } }
                )
              )
              .labelsHidden()
              .toggleStyle(SoftToggleStyle())
              .disabled(togglingSetting || !host.state.isConnected)
            } else {
              NavigationLink {
                ComputerUsePage(host: host)
              } label: {
                HStack(spacing: 4) {
                  Text(host.admin.settings?.effectiveComputerUse.enabled == true ? "On" : "Off")
                    .font(Typography.scaled(14.5, relativeTo: .subheadline))
                    .foregroundStyle(Palette.ink3)
                  Image(icon: .chevronRight).font(Typography.icon(14)).foregroundStyle(Palette.faint)
                }
              }
              .buttonStyle(.plain)
            }
          }
          .padding(.horizontal, 16)
          .frame(minHeight: 50)
        }
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
        .padding(.horizontal, 16)
        .padding(.top, 28)

        Text(
          "Only one session uses the computer at a time. Its owner can change Computer use from here; the macOS permissions are set on the Mac itself."
        )
        .font(Typography.scaled(12.5, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22)
        .padding(.top, 10)
      }
      .padding(.bottom, 32)
    }
    .background(Palette.desk)
  }

  // MARK: Actions

  private func loadComputerUseSetting() async {
    guard host.state.isConnected else { return }
    if let settings = try? await host.client.hostSettings() {
      computerUseEnabled = settings.effectiveComputerUse.enabled
    } else if let cached = host.admin.settings {
      computerUseEnabled = cached.effectiveComputerUse.enabled
    }
  }

  private func toggleComputerUse(_ next: Bool) async {
    let previous = computerUseEnabled
    computerUseEnabled = next
    togglingSetting = true
    defer { togglingSetting = false }
    do {
      let updated = try await host.client.setComputerUseEnabled(next)
      computerUseEnabled = updated.effectiveComputerUse.enabled
    } catch {
      computerUseEnabled = previous
      toast = MarketToast(
        text: String(localized: "Change Computer use in Settings on \(host.displayName)."), ok: false)
    }
  }

  private func stopUsing() async {
    switching = true
    defer { switching = false }
    do {
      try await host.client.stopComputer(sessionId)
    } catch {
      toast = MarketToast(text: host.words(for: error) ?? error.localizedDescription, ok: false)
    }
  }

  private func takeOver() async {
    switching = true
    defer { switching = false }
    do {
      try await host.client.takeOverComputer(sessionId)
    } catch {
      toast = MarketToast(text: host.words(for: error) ?? error.localizedDescription, ok: false)
    }
  }

  private func handBack() async {
    switching = true
    defer { switching = false }
    do {
      try await host.client.handBackComputer(sessionId)
    } catch {
      toast = MarketToast(text: host.words(for: error) ?? error.localizedDescription, ok: false)
    }
  }

  private func sendTypedText() {
    let value = typedText
    guard !value.isEmpty else { return }
    typedText = ""
    Task {
      do {
        _ = try await host.client.channel.request(
          "computer.type", ["sessionId": .string(sessionId), "text": .string(value)])
      } catch let error as HostRequestError where error.unknownMethod {
        toast = MarketToast(
          text: String(localized: "Remote typing into desktop apps needs a newer Kettu on \(host.displayName)."),
          ok: false)
      } catch {
        toast = MarketToast(text: host.words(for: error) ?? error.localizedDescription, ok: false)
      }
    }
  }
}
