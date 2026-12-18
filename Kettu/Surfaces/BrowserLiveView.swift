import KettuKit
import SwiftUI
import UIKit

/// Full Browser live surface pushed from the Workbench `Browser` tile (`g6-live/browser*.html`).
/// Displays session tabs with 9-dot agent indicators, Back/Forward/Address/Reload toolbar,
/// `All tabs` sheet, scaled page canvas with inner orange glow while the agent operates it,
/// `•••` menu (`Page size`, `Reload`, `Reference in conversation`, `Open in browser`, `Copy link`,
/// `Stop <Agent> using it`, `Close tab`), purple `"Asks you to sign in"` banner, tap-guard bubble,
/// and unified `SurfaceOperatorCard`.
struct BrowserLiveView: View {
  let session: SessionModel

  @State private var selectedTabId: String?
  @State private var allTabsOpen = false
  @State private var pageSize: BrowserPageSizePreset = .desktop
  @State private var addressText = ""
  @State private var editingAddress = false
  @State private var localControlOverride: [String: SessionBrowserTab.Control] = [:]
  @State private var tapBubbleLocation: CGPoint?
  @State private var switching = false
  @State private var toast: MarketToast?
  @FocusState private var addressFocused: Bool
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL

  private var host: HostModel { session.host }
  private var sessionId: String { session.id }
  private var agentName: String { session.agentName }
  private var tabs: [SessionBrowserTab] { host.browserTabs.tabs(for: sessionId) }

  private var currentTab: SessionBrowserTab? {
    if let selectedTabId, let found = tabs.first(where: { $0.id == selectedTabId }) {
      return found
    }
    return tabs.first(where: \.active) ?? tabs.first
  }

  /// Effective control state for `tab`: server-reported `control`, local override when taken over,
  /// or inferred from pending ask entries / agent turn activity.
  private func effectiveControl(for tab: SessionBrowserTab) -> SessionBrowserTab.Control {
    if let override = localControlOverride[tab.id] { return override }
    if let control = tab.control, control != .other { return control }
    if askPrompt(for: tab) != nil { return .asks }
    if tab.active, tab.by == .agent || tab.allowed, session.session?.isActivelyRunning == true {
      return .agent
    }
    return .idle
  }

  /// Resolves an active sign-in / step-asked-of-you prompt for `tab` from either the tab metadata
  /// or the session's open requests.
  private func askPrompt(for tab: SessionBrowserTab) -> SessionBrowserTab.AskPrompt? {
    if let asks = tab.asks { return asks }
    for request in session.openRequests {
      if case .control(let ask) = request, ask.surface == .browser {
        let promptTitle: String =
          switch ask.step {
          case .signIn:
            if let target = ask.target, !target.isEmpty {
              String(localized: "Sign in to \(target)")
            } else {
              String(localized: "Sign in")
            }
          case .code: String(localized: "Enter a verification code")
          case .check: String(localized: "Complete the check")
          case .other: ask.target ?? String(localized: "Action needed")
          }
        return SessionBrowserTab.AskPrompt(entryId: ask.id, title: promptTitle, reason: ask.reason)
      }
    }
    return nil
  }

  private var currentControl: SessionBrowserTab.Control {
    currentTab.map(effectiveControl(for:)) ?? .idle
  }

  private var isAgentUsingCurrent: Bool { currentControl == .agent }
  private var isAskingCurrent: Bool { currentControl == .asks }
  private var isYouCurrent: Bool { currentControl == .you }

  private var effectivePreset: BrowserPageSizePreset {
    if let vp = currentTab?.viewport?.name, let preset = BrowserPageSizePreset(rawValue: vp) {
      return preset
    }
    if currentTab?.viewport?.mobile == true {
      return (currentTab?.viewport?.width ?? 0) >= 600 ? .tablet : .phone
    }
    return pageSize
  }

  var body: some View {
    VStack(spacing: 0) {
      if !tabs.isEmpty {
        tabsRow
      }
      addressBar
      if let tab = currentTab, let prompt = askPrompt(for: tab), isAskingCurrent {
        askBanner(prompt)
      }
      stage
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .background(Palette.app)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if let tab = currentTab {
        operatorCard(for: tab)
      }
    }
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
    .panelPage(
      Text("Browser"),
      subtitle: session.folder.map { host.projectName($0) }
        ?? session.summary.map { host.projectName($0.projectPath) },
      gradient: false
    )
    .toolbar {
      if let tab = currentTab {
        ToolbarItem(placement: .topBarTrailing) { moreMenu(tab) }
      }
    }
    .sheet(isPresented: $allTabsOpen) {
      BrowserAllTabsSheet(
        sessionTitle: session.session?.title ?? session.summary?.title ?? String(localized: "Browser"),
        agentName: agentName,
        tabs: tabs,
        currentTabId: currentTab?.id,
        controlFor: effectiveControl(for:),
        onSelect: { tab in
          allTabsOpen = false
          selectTab(tab)
        },
        onReference: { tab in
          allTabsOpen = false
          reference(tab)
        },
        onOpenExternal: { url in
          _ = LinkConfirmation.shared.ask(url)
        },
        onCopyLink: { raw in
          UIPasteboard.general.string = raw
          toast = MarketToast(text: String(localized: "Copied the link"), ok: true)
        },
        onClose: { tab in
          Task { await closeTab(tab) }
        },
        onNewTab: {
          allTabsOpen = false
          Task { await openNewTab() }
        }
      )
    }
    .task {
      _ = await host.refreshBrowserTabs(for: sessionId)
      syncAddress()
      await loadFavicons()
    }
    .onChange(of: currentTab?.id) {
      tapBubbleLocation = nil
      syncAddress()
    }
    .onChange(of: currentTab?.url) {
      if !addressFocused { syncAddress() }
    }
    .onChange(of: tabs.compactMap(\.webURL)) {
      Task { await loadFavicons() }
    }
  }

  // MARK: Tabs bar (`.ptabs`)

  private var tabsRow: some View {
    HStack(spacing: 4) {
      ScrollViewReader { proxy in
        ScrollView(.horizontal) {
          HStack(spacing: 4) {
            ForEach(tabs) { tab in
              browserTabPill(tab).id(tab.id)
            }
          }
          .padding(.leading, 12)
          .padding(.trailing, 4)
        }
        .scrollIndicators(.hidden)
        .onChange(of: currentTab?.id) { _, id in
          if let id { withAnimation { proxy.scrollTo(id) } }
        }
      }

      Button {
        allTabsOpen = true
      } label: {
        Text(verbatim: "\(tabs.count)")
          .font(Typography.scaled(12.5, .semibold, relativeTo: .caption).monospacedDigit())
          .foregroundStyle(allTabsOpen ? Palette.primaryInk : Palette.ink2)
          .frame(minWidth: 26, minHeight: 26)
          .padding(.horizontal, 4)
          .background(allTabsOpen ? Palette.primaryBg : Palette.subtle, in: Circle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text("All tabs, \(tabs.count)"))

      Button {
        Task { await openNewTab() }
      } label: {
        Image(icon: .plus)
          .font(Typography.icon(18))
          .foregroundStyle(Palette.iconInk)
          .frame(width: 32, height: 32)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .padding(.trailing, 10)
      .accessibilityLabel("New tab")
    }
    .frame(height: 40)
  }

  private func browserTabPill(_ tab: SessionBrowserTab) -> some View {
    let selected = currentTab?.id == tab.id
    let control = effectiveControl(for: tab)
    let state: SurfaceTabState =
      switch control {
      case .agent: .agent
      case .asks: .asks
      case .you: .you
      case .idle, .other: selected ? .on : .plain
      }
    return Button {
      selectTab(tab)
    } label: {
      SurfaceTab(
        icon: .browser,
        name: tab.displayName,
        state: state,
        favicon: tab.webURL.flatMap { SiteIcons.shared.icon(for: $0) }
      )
    }
    .buttonStyle(.plain)
    .contextMenu { tabContextMenu(tab) }
    .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
  }

  // MARK: Address toolbar

  private var addressBar: some View {
    let disabled = isAgentUsingCurrent || tabs.isEmpty
    return HStack(spacing: 6) {
      Button {
        Task { await sendBrowserAction("back") }
      } label: {
        Image(icon: .arrowLeft)
          .font(Typography.icon(18))
          .foregroundStyle(disabled || currentTab?.canGoBack == false ? Palette.disabled : Palette.iconInk)
          .frame(width: 32, height: 34)
      }
      .buttonStyle(.plain)
      .disabled(disabled || currentTab?.canGoBack == false)
      .accessibilityLabel("Back")

      Button {
        Task { await sendBrowserAction("forward") }
      } label: {
        Image(icon: .arrowRight)
          .font(Typography.icon(18))
          .foregroundStyle(disabled || currentTab?.canGoForward == false ? Palette.disabled : Palette.iconInk)
          .frame(width: 32, height: 34)
      }
      .buttonStyle(.plain)
      .disabled(disabled || currentTab?.canGoForward == false)
      .accessibilityLabel("Forward")

      HStack(spacing: 6) {
        Image(icon: tabs.isEmpty ? .search : .lock)
          .font(Typography.icon(13))
          .foregroundStyle(disabled ? Palette.disabled : Palette.ink3)
        TextField(
          "Enter an address",
          text: $addressText,
          prompt: Text("Enter an address").foregroundStyle(Palette.faint)
        )
        .font(Typography.scaled(14, relativeTo: .subheadline))
        .foregroundStyle(disabled ? Palette.ink3 : Palette.ink)
        .keyboardType(.URL)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .submitLabel(.go)
        .focused($addressFocused)
        .disabled(isAgentUsingCurrent)
        .onSubmit {
          Task { await submitAddress() }
        }
        if addressFocused && !addressText.isEmpty {
          Button {
            addressText = ""
          } label: {
            Image(icon: .xCircle).font(Typography.icon(14)).foregroundStyle(Palette.faint)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Clear")
        }
      }
      .padding(.horizontal, 10)
      .frame(height: 36)
      .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
      .overlay {
        if addressFocused {
          RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Palette.control, lineWidth: 1.5)
        }
      }
      .opacity(isAgentUsingCurrent ? 0.65 : 1)

      Button {
        Task { await reloadCurrentTab() }
      } label: {
        Image(icon: .refresh)
          .font(Typography.icon(17))
          .foregroundStyle(disabled ? Palette.disabled : Palette.iconInk)
          .frame(width: 32, height: 34)
      }
      .buttonStyle(.plain)
      .disabled(disabled)
      .accessibilityLabel("Reload")
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .overlay(alignment: .bottom) { Rectangle().fill(Palette.lineSubtle).frame(height: 0.5) }
  }

  // MARK: Ask banner (purple)

  private func askBanner(_ prompt: SessionBrowserTab.AskPrompt) -> some View {
    HStack(alignment: .top, spacing: 10) {
      Image(icon: .key)
        .font(Typography.icon(17))
        .foregroundStyle(Palette.paneAsksInk)
        .padding(.top, 1)
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: prompt.title)
          .font(Typography.scaled(14, .semibold, relativeTo: .subheadline))
          .foregroundStyle(Palette.paneAsksInk)
        if let reason = prompt.reason, !reason.isEmpty {
          Text(verbatim: "“\(reason)”")
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.paneAsksInk.opacity(0.85))
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .background(Palette.violetTint)
    .overlay(alignment: .bottom) { Rectangle().fill(Palette.paneAsks.opacity(0.2)).frame(height: 0.5) }
  }

  // MARK: Stage

  @ViewBuilder private var stage: some View {
    if let tab = currentTab {
      GeometryReader { geo in
        let preset = effectivePreset
        let isFixed = preset != .desktop || tab.viewport != nil
        let viewportW = Double(tab.viewport?.width ?? preset.width)
        let viewportH = Double(tab.viewport?.height ?? preset.height)
        let fit = BrowserViewportFit.fit(
          viewportWidth: viewportW,
          viewportHeight: viewportH,
          containerWidth: max(120, Double(geo.size.width) - 32),
          containerHeight: max(120, Double(geo.size.height) - (isFixed ? 54 : 0))
        )

        ZStack {
          if isFixed {
            SurfaceDiagonalTray()
          } else {
            Palette.app
          }

          VStack(spacing: 8) {
            pageCanvas(tab: tab, fixedFrame: isFixed)
              .frame(
                width: isFixed ? CGFloat(fit.width) : geo.size.width,
                height: isFixed ? CGFloat(fit.height) : geo.size.height
              )
              .clipShape(RoundedRectangle(cornerRadius: isFixed ? 14 : 0, style: .continuous))
              .overlay {
                if isAgentUsingCurrent {
                  SurfaceInnerGlow(radius: isFixed ? 14 : 0)
                } else if isFixed {
                  RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Palette.line, lineWidth: 0.5)
                }
              }
              .shadow(color: isFixed ? .black.opacity(0.08) : .clear, radius: 14, y: 4)
              .contentShape(Rectangle())
              .onTapGesture { location in
                if isAgentUsingCurrent {
                  withAnimation(.snappy(duration: 0.18)) {
                    tapBubbleLocation = CGPoint(
                      x: min(max(location.x, 130), max(130, geo.size.width - 130)),
                      y: min(max(location.y + 44, 72), max(72, geo.size.height - 96))
                    )
                  }
                } else {
                  tapBubbleLocation = nil
                }
              }

            if isFixed {
              HStack(spacing: 5) {
                Image(icon: preset == .tablet ? .tablet : preset == .phone ? .phone : .computer)
                  .font(Typography.icon(13))
                Text(verbatim: "\(Int(viewportW)) \u{00D7} \(Int(viewportH)) \u{00B7} \(fit.percent)%")
                  .monospacedDigit()
              }
              .font(Typography.scaled(12, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
            }
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)

          if let loc = tapBubbleLocation, isAgentUsingCurrent {
            SurfaceTapGuardBubble(
              title: Text("\(agentName) is using this tab"),
              detail: Text("Take over to click and type here."),
              busy: switching,
              onTakeOver: {
                tapBubbleLocation = nil
                Task { await takeOver(tab) }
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
    } else {
      emptyState
    }
  }

  /// Renders the page surface inside the browser frame. Displays rich live tab status and
  /// interactive controls gracefully when remote hosts do not stream raw browser video frames.
  private func pageCanvas(tab: SessionBrowserTab, fixedFrame: Bool) -> some View {
    ZStack {
      Palette.card
      VStack(spacing: 14) {
        HStack(spacing: 10) {
          Group {
            if let url = tab.webURL, let icon = SiteIcons.shared.icon(for: url) {
              Image(uiImage: icon).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
              Image(icon: .browser).font(Typography.icon(20)).foregroundStyle(Palette.primaryInk)
            }
          }
          .frame(width: 28, height: 28)
          .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: tab.displayName)
              .font(Typography.scaled(15, .semibold, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            if let address = tab.shortAddress {
              Text(verbatim: address)
                .font(Typography.mono(12, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
                .truncationMode(.middle)
            }
          }
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Palette.subtle.opacity(0.6))
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.lineSubtle).frame(height: 0.5) }

        Spacer(minLength: 8)

        VStack(spacing: 10) {
          if tab.released {
            Image(icon: .moon).font(Typography.icon(28)).foregroundStyle(Palette.ink3)
            Text("Released to save memory")
              .font(Typography.scaled(15, .semibold, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink)
            Text("Select or reload this tab in Kettu on \(host.displayName) to wake it.")
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(Palette.ink3)
              .multilineTextAlignment(.center)
          } else {
            if isAgentUsingCurrent {
              DotMatrix(phase: .chase, size: 22, tint: Palette.paneAgent)
              Text("\(agentName) is viewing this page on \(host.displayName)")
                .font(Typography.scaled(14.5, .medium, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink)
                .multilineTextAlignment(.center)
            } else if isAskingCurrent {
              Image(icon: .key).font(Typography.icon(26)).foregroundStyle(Palette.paneAsksInk)
              Text("Complete this step, then press Done")
                .font(Typography.scaled(14.5, .medium, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink)
                .multilineTextAlignment(.center)
            } else {
              Image(icon: .globe).font(Typography.icon(26)).foregroundStyle(Palette.ink3)
              Text("Open in Kettu’s browser on \(host.displayName)")
                .font(Typography.scaled(14.5, .medium, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink)
                .multilineTextAlignment(.center)
            }

            HStack(spacing: 8) {
              Button {
                reference(tab)
              } label: {
                Label("Reference", image: .chatAdd)
              }
              .buttonStyle(.secondary(.small, pill: true))

              if let url = tab.webURL {
                Button {
                  _ = LinkConfirmation.shared.ask(url)
                } label: {
                  Label("Open here", image: .external)
                }
                .buttonStyle(.secondary(.small, pill: true))
              }
            }
            .padding(.top, 4)
          }
        }
        .padding(.horizontal, 20)

        Spacer(minLength: 16)
      }
      .overlay(alignment: .center) {
        if isAgentUsingCurrent {
          AgentPointerBadge(agentName: agentName)
            .offset(x: fixedFrame ? 36 : 56, y: 52)
        }
      }
    }
  }

  // MARK: Empty state (`browser-empty.html`)

  private var emptyState: some View {
    VStack(spacing: 0) {
      Spacer()
      VStack(spacing: 10) {
        Tile(icon: .globe, size: .large)
        Text("No page open")
          .font(Typography.scaled(18, .semibold, relativeTo: .headline))
          .foregroundStyle(Palette.ink)
          .padding(.top, 4)
        Text("Pages \(agentName) opens show here too, with the sign-ins you make or bring into this browser.")
          .font(Typography.scaled(14, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink3)
          .multilineTextAlignment(.center)
        Button {
          Task { await openNewTab() }
        } label: {
          Label("New tab", image: .plus)
        }
        .buttonStyle(.secondary(pill: true))
        .padding(.top, 6)
      }
      .padding(.horizontal, 36)
      Spacer()
      Text("The browser runs in Kettu on \(host.displayName).")
        .font(Typography.scaled(12.5, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .padding(.bottom, 18)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  // MARK: Bottom operator card

  @ViewBuilder private func operatorCard(for tab: SessionBrowserTab) -> some View {
    switch effectiveControl(for: tab) {
    case .agent:
      SurfaceOperatorCard(
        mode: .agent(
          title: Text("\(agentName) is using this tab"),
          subtitle: Text("Take over to tap and type here yourself"),
          busy: switching,
          onStop: { Task { await stopTurn() } },
          onTakeOver: { Task { await takeOver(tab) } }
        )
      )
    case .asks:
      let prompt = askPrompt(for: tab)
      SurfaceOperatorCard(
        mode: .asks(
          title: Text("Sign in here, then press Done"),
          subtitle: Text("\(agentName) is waiting for you"),
          busy: switching,
          onSkip: { Task { await answerAsk(prompt, done: false) } },
          onDone: { Task { await answerAsk(prompt, done: true) } }
        )
      )
    case .you:
      SurfaceOperatorCard(
        mode: .you(
          title: Text("You have this tab"),
          subtitle: Text("\(agentName) is waiting"),
          busy: switching,
          onHandBack: { Task { await handBack(tab) } }
        )
      )
    case .idle, .other:
      EmptyView()
    }
  }

  // MARK: More menu (`browser-menu.html`)

  private func moreMenu(_ tab: SessionBrowserTab) -> some View {
    Menu {
      Section("Page size") {
        Button {
          setPageSize(.desktop, for: tab)
        } label: {
          Label {
            Text("Desktop")
            Text("Fits the panel")
          } icon: {
            Image(icon: effectivePreset == .desktop ? .check : .computer)
          }
        }
        .disabled(isAgentUsingCurrent)

        Button {
          setPageSize(.tablet, for: tab)
        } label: {
          Label {
            Text("Tablet")
            Text(verbatim: BrowserPageSizePreset.tablet.dimensionsText)
          } icon: {
            Image(icon: effectivePreset == .tablet ? .check : .tablet)
          }
        }
        .disabled(isAgentUsingCurrent)

        Button {
          setPageSize(.phone, for: tab)
        } label: {
          Label {
            Text("Phone")
            Text(verbatim: BrowserPageSizePreset.phone.dimensionsText)
          } icon: {
            Image(icon: effectivePreset == .phone ? .check : .phone)
          }
        }
        .disabled(isAgentUsingCurrent)
      }

      Section {
        Button {
          Task { await reloadCurrentTab() }
        } label: {
          Label("Reload", image: .refresh)
        }
        Button {
          reference(tab)
        } label: {
          Label("Reference in conversation", image: .chatAdd)
        }
        if let url = tab.webURL {
          Button {
            _ = LinkConfirmation.shared.ask(url)
          } label: {
            Label("Open in browser", image: .external)
          }
        }
        if let raw = tab.url, !raw.isEmpty {
          Button {
            UIPasteboard.general.string = raw
            toast = MarketToast(text: String(localized: "Copied the link"), ok: true)
          } label: {
            Label("Copy link", image: .copy)
          }
        }
      }

      Section {
        if tab.by == .user && tab.allowed {
          Button {
            Task { await revokeAccess(tab) }
          } label: {
            Label("Stop \(agentName) using it", image: .unavailable)
          }
        }
        Button(role: .destructive) {
          Task { await closeTab(tab) }
        } label: {
          Label("Close tab", image: .close)
        }
      }
    } label: {
      Label("More", image: .more)
    }
    .menuOrder(.fixed)
  }

  @ViewBuilder private func tabContextMenu(_ tab: SessionBrowserTab) -> some View {
    Button {
      reference(tab)
    } label: {
      Label("Reference in conversation", image: .chatAdd)
    }
    if let url = tab.webURL {
      Button {
        _ = LinkConfirmation.shared.ask(url)
      } label: {
        Label("Open in browser", image: .external)
      }
    }
    if let raw = tab.url, !raw.isEmpty {
      Button {
        UIPasteboard.general.string = raw
        toast = MarketToast(text: String(localized: "Copied the link"), ok: true)
      } label: {
        Label("Copy link", image: .copy)
      }
    }
    Button(role: .destructive) {
      Task { await closeTab(tab) }
    } label: {
      Label("Close tab", image: .close)
    }
  }

  // MARK: Actions

  private func syncAddress() {
    addressText = currentTab?.shortAddress ?? currentTab?.url ?? ""
  }

  private func loadFavicons() async {
    let urls = tabs.compactMap(\.webURL)
    if !urls.isEmpty { await SiteIcons.shared.load(urls) }
  }

  private func selectTab(_ tab: SessionBrowserTab) {
    selectedTabId = tab.id
    Task {
      try? await host.client.browserSelectTab(sessionId, tabId: tab.id)
    }
  }

  private func reference(_ tab: SessionBrowserTab) {
    let resource = SessionResource(browserTab: tab)
    session.attachments.attachSurface(resource.ref, token: resource.token)
    let draft = session.draft
    let space = draft.isEmpty || draft.last?.isWhitespace == true ? "" : " "
    session.draft = draft + space + resource.token + " "
    dismiss()
  }

  private func stopTurn() async {
    switching = true
    defer { switching = false }
    do {
      try await host.client.cancel(sessionId)
    } catch {
      toast = MarketToast(text: host.words(for: error) ?? error.localizedDescription, ok: false)
    }
  }

  private func takeOver(_ tab: SessionBrowserTab) async {
    switching = true
    defer { switching = false }
    do {
      try await host.client.browserTakeOver(sessionId, tabId: tab.id)
      localControlOverride[tab.id] = .you
    } catch let error as HostRequestError where error.unknownMethod {
      localControlOverride[tab.id] = .you
      toast = MarketToast(
        text: String(localized: "Live browser control needs a newer Kettu on \(host.displayName)."), ok: false)
    } catch {
      toast = MarketToast(text: host.words(for: error) ?? error.localizedDescription, ok: false)
    }
  }

  private func handBack(_ tab: SessionBrowserTab) async {
    switching = true
    defer { switching = false }
    do {
      try await host.client.browserHandBack(sessionId)
      localControlOverride.removeValue(forKey: tab.id)
    } catch let error as HostRequestError where error.unknownMethod {
      localControlOverride.removeValue(forKey: tab.id)
    } catch {
      toast = MarketToast(text: host.words(for: error) ?? error.localizedDescription, ok: false)
    }
  }

  private func answerAsk(_ prompt: SessionBrowserTab.AskPrompt?, done: Bool) async {
    guard let entryId = prompt?.entryId else {
      if let tab = currentTab { localControlOverride.removeValue(forKey: tab.id) }
      return
    }
    switching = true
    defer { switching = false }
    do {
      try await host.client.answerControlAsk(sessionId: sessionId, entryId: entryId, done: done)
      if let tab = currentTab { localControlOverride.removeValue(forKey: tab.id) }
    } catch {
      toast = MarketToast(text: host.words(for: error) ?? error.localizedDescription, ok: false)
    }
  }

  private func setPageSize(_ preset: BrowserPageSizePreset, for tab: SessionBrowserTab) {
    pageSize = preset
    Task {
      try? await host.client.browserSetPageSize(sessionId, tabId: tab.id, preset: preset)
    }
  }

  private func submitAddress() async {
    let raw = addressText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !raw.isEmpty else { return }
    let normalized = raw.contains("://") ? raw : "https://\(raw)"
    addressFocused = false
    if let tab = currentTab {
      do {
        try await host.client.browserNavigate(sessionId, tabId: tab.id, url: normalized)
        _ = await host.refreshBrowserTabs(for: sessionId)
      } catch let error as HostRequestError where error.unknownMethod {
        toast = MarketToast(
          text: String(localized: "Navigating from phone needs a newer Kettu on \(host.displayName)."), ok: false)
      } catch {
        toast = MarketToast(text: host.words(for: error) ?? error.localizedDescription, ok: false)
      }
    } else {
      await openNewTab(url: normalized)
    }
  }

  private func reloadCurrentTab() async {
    guard let tab = currentTab else { return }
    do {
      try await host.client.browserReload(sessionId, tabId: tab.id)
      _ = await host.refreshBrowserTabs(for: sessionId)
    } catch let error as HostRequestError where error.unknownMethod {
      _ = await host.refreshBrowserTabs(for: sessionId)
    } catch {
      toast = MarketToast(text: host.words(for: error) ?? error.localizedDescription, ok: false)
    }
  }

  private func openNewTab(url: String? = nil) async {
    do {
      try await host.client.browserNewTab(sessionId, url: url)
      _ = await host.refreshBrowserTabs(for: sessionId)
    } catch let error as HostRequestError where error.unknownMethod {
      toast = MarketToast(
        text: String(localized: "Opening new browser tabs from phone needs a newer Kettu on \(host.displayName)."),
        ok: false)
    } catch {
      toast = MarketToast(text: host.words(for: error) ?? error.localizedDescription, ok: false)
    }
  }

  private func closeTab(_ tab: SessionBrowserTab) async {
    do {
      try await host.client.browserCloseTab(sessionId, tabId: tab.id)
      _ = await host.refreshBrowserTabs(for: sessionId)
    } catch let error as HostRequestError where error.unknownMethod {
      toast = MarketToast(
        text: String(localized: "Closing tabs from phone needs a newer Kettu on \(host.displayName)."), ok: false)
    } catch {
      toast = MarketToast(text: host.words(for: error) ?? error.localizedDescription, ok: false)
    }
  }

  private func revokeAccess(_ tab: SessionBrowserTab) async {
    do {
      try await host.client.browserRevokeAccess(sessionId, tabId: tab.id)
      _ = await host.refreshBrowserTabs(for: sessionId)
    } catch let error as HostRequestError where error.unknownMethod {
      toast = MarketToast(
        text: String(localized: "Revoking tab access needs a newer Kettu on \(host.displayName)."), ok: false)
    } catch {
      toast = MarketToast(text: host.words(for: error) ?? error.localizedDescription, ok: false)
    }
  }

  private func sendBrowserAction(_ kind: String) async {
    guard let tab = currentTab else { return }
    do {
      _ = try await host.client.channel.request(
        "browser.\(kind)", ["sessionId": .string(sessionId), "tabId": .string(tab.id)])
      _ = await host.refreshBrowserTabs(for: sessionId)
    } catch let error as HostRequestError where error.unknownMethod {
      toast = MarketToast(
        text: String(localized: "Browser navigation needs a newer Kettu on \(host.displayName)."), ok: false)
    } catch {
      toast = MarketToast(text: host.words(for: error) ?? error.localizedDescription, ok: false)
    }
  }
}

/// `All tabs` sheet grouped into `Opened by <Agent>` and `Opened by you` (`g6-live/browser-tabs.html`).
private struct BrowserAllTabsSheet: View {
  let sessionTitle: String
  let agentName: String
  let tabs: [SessionBrowserTab]
  let currentTabId: String?
  let controlFor: (SessionBrowserTab) -> SessionBrowserTab.Control
  let onSelect: (SessionBrowserTab) -> Void
  let onReference: (SessionBrowserTab) -> Void
  let onOpenExternal: (URL) -> Void
  let onCopyLink: (String) -> Void
  let onClose: (SessionBrowserTab) -> Void
  let onNewTab: () -> Void

  private var agentTabs: [SessionBrowserTab] { tabs.filter { $0.by == .agent } }
  private var userTabs: [SessionBrowserTab] { tabs.filter { $0.by != .agent } }

  var body: some View {
    FittedSheet {
      SheetHeader(
        title: Text("All tabs"),
        note: Text("^[\(tabs.count) tab](inflect: true) · \(sessionTitle)")
      )
    } content: {
      VStack(alignment: .leading, spacing: 0) {
        if !agentTabs.isEmpty {
          sectionLabel(Text("Opened by \(agentName)"))
          tabGroup(agentTabs, includeNewTab: false)
        }
        sectionLabel(Text("Opened by you"))
        tabGroup(userTabs, includeNewTab: true)

        Text("Tap a tab to show it. Touch and hold one to reference it in the conversation, copy its link or close it.")
          .font(Typography.scaled(12.5, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .padding(.horizontal, 20)
          .padding(.top, 10)
          .padding(.bottom, 16)
      }
    }
  }

  private func sectionLabel(_ text: Text) -> some View {
    text
      .font(Typography.section)
      .foregroundStyle(Palette.ink3)
      .padding(.horizontal, 20)
      .padding(.top, 14)
      .padding(.bottom, 6)
  }

  private func tabGroup(_ items: [SessionBrowserTab], includeNewTab: Bool) -> some View {
    VStack(spacing: 0) {
      ForEach(Array(items.enumerated()), id: \.element.id) { idx, tab in
        if idx > 0 {
          Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, 54)
        }
        row(tab)
      }
      if includeNewTab {
        if !items.isEmpty {
          Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, 54)
        }
        Button(action: onNewTab) {
          HStack(spacing: 12) {
            Image(icon: .plus)
              .font(Typography.icon(19))
              .foregroundStyle(Palette.primaryInk)
              .frame(width: 28, height: 28)
            Text("New tab")
              .font(Typography.body.weight(.medium))
              .foregroundStyle(Palette.primaryInk)
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 14)
          .frame(minHeight: 50)
          .contentShape(Rectangle())
        }
        .buttonStyle(PanelRowStyle())
      }
    }
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
    .padding(.horizontal, 16)
  }

  private func row(_ tab: SessionBrowserTab) -> some View {
    let selected = tab.id == currentTabId
    let control = controlFor(tab)
    return Button {
      onSelect(tab)
    } label: {
      HStack(spacing: 12) {
        Group {
          if control == .agent {
            Circle().fill(Palette.attTint)
              .frame(width: 28, height: 28)
              .overlay { DotMatrix(phase: .chase, size: 13, tint: Palette.paneAgent) }
          } else if control == .asks {
            Circle().fill(Palette.violetTint)
              .frame(width: 28, height: 28)
              .overlay { DotMatrix(phase: .chase, size: 13, tint: Palette.paneAsks) }
          } else if let url = tab.webURL, let icon = SiteIcons.shared.icon(for: url) {
            Image(uiImage: icon).resizable().scaledToFit()
              .frame(width: 22, height: 22)
              .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
              .frame(width: 28, height: 28)
          } else {
            Image(icon: tab.released ? .link : .browser)
              .font(Typography.icon(17))
              .foregroundStyle(Palette.iconInk)
              .frame(width: 28, height: 28)
              .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
          }
        }

        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: tab.displayName)
            .font(Typography.body.weight(selected ? .semibold : .regular))
            .foregroundStyle(tab.released ? Palette.ink3 : Palette.ink)
            .lineLimit(1)
          tabMeta(tab, control: control)
            .font(Typography.scaled(12.5, relativeTo: .footnote))
            .lineLimit(1)
        }
        Spacer(minLength: 8)
        if selected {
          Image(icon: .check).font(Typography.icon(16)).foregroundStyle(Palette.control)
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .frame(minHeight: 54)
      .opacity(tab.released ? 0.65 : 1)
      .contentShape(Rectangle())
    }
    .buttonStyle(PanelRowStyle(selected: selected))
    .contextMenu {
      Button {
        onReference(tab)
      } label: {
        Label("Reference in conversation", image: .chatAdd)
      }
      if let url = tab.webURL {
        Button {
          onOpenExternal(url)
        } label: {
          Label("Open in browser", image: .external)
        }
      }
      if let raw = tab.url, !raw.isEmpty {
        Button {
          onCopyLink(raw)
        } label: {
          Label("Copy link", image: .copy)
        }
      }
      Button(role: .destructive) {
        onClose(tab)
      } label: {
        Label("Close tab", image: .close)
      }
    }
  }

  @ViewBuilder private func tabMeta(_ tab: SessionBrowserTab, control: SessionBrowserTab.Control) -> some View {
    let address = tab.shortAddress ?? ""
    if control == .agent {
      Text(
        "\(Text(verbatim: address).foregroundStyle(Palette.ink3))\(address.isEmpty ? Text(verbatim: "") : Text(verbatim: " · ").foregroundStyle(Palette.faint))\(Text("\(agentName) is using it").foregroundStyle(Palette.att))"
      )
    } else if tab.released {
      Text(
        "\(Text(verbatim: address).foregroundStyle(Palette.ink3))\(address.isEmpty ? Text(verbatim: "") : Text(verbatim: " · ").foregroundStyle(Palette.faint))\(Text("Released to save memory").foregroundStyle(Palette.ink3))"
      )
    } else if tab.by == .user && tab.allowed {
      Text(
        "\(Text(verbatim: address).foregroundStyle(Palette.ink3))\(address.isEmpty ? Text(verbatim: "") : Text(verbatim: " · ").foregroundStyle(Palette.faint))\(Text("\(agentName) can use it").foregroundStyle(Palette.ink3))"
      )
    } else {
      Text(verbatim: address).foregroundStyle(Palette.ink3)
    }
  }
}
