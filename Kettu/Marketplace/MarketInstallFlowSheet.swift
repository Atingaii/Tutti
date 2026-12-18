import KettuKit
import SwiftUI

/// Unified rounded bottom sheet for installing an MCP server that needs sign-in or setup:
/// transitions cleanly through Configure -> Wait for sign-in (browser or device code) -> Ready.
struct MarketInstallFlowSheet: View {
  let model: MarketplaceModel
  let server: CatalogServer?
  let kept: MarketServer?
  /// Skips the Configure step when reconnecting an already-installed server.
  var startImmediately = false

  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL

  @State private var allAgents = true
  @State private var chosenAgents: Set<String> = []
  @State private var selectedHostId: String
  @State private var values: [String: String] = [:]
  @State private var localReady: ReadySummary?
  @State private var copiedCode = false
  @State private var copiedLink = false
  @State private var copiedTryPrompt = false
  @State private var reopeningBrowser = false
  @State private var reopenFallbackToCopy = false
  @State private var reopenFeedbackCount = 0
  @State private var reopenedNotice = false
  @State private var altModel: MarketplaceModel?

  private struct ReadySummary: Equatable {
    let title: String
    let account: String?
    let audience: String
    let hostId: String
    let hostName: String
  }

  init(model: MarketplaceModel, server: CatalogServer?, kept: MarketServer?, startImmediately: Bool = false) {
    self.model = model
    self.server = server
    self.kept = kept
    self.startImmediately = startImmediately
    _selectedHostId = State(initialValue: model.host.id)
  }

  private var activeModel: MarketplaceModel {
    if let altModel, altModel.host.id == selectedHostId { return altModel }
    return model
  }

  private var targetHost: HostModel {
    app.host(selectedHostId) ?? model.host
  }

  private var serverId: String { server?.id ?? kept?.id ?? "" }
  private var title: String { server?.shownTitle(locale: WorkflowLocale.code) ?? kept?.title ?? "" }
  private var spec: McpSpec? { server?.spec ?? kept?.spec }
  private var oauthFlow: String? { spec?.oauthFlow }

  private var connectState: ConnectFlow.Phase? {
    guard let flow = activeModel.connecting, flow.serverId == serverId else { return nil }
    return flow.phase
  }

  var body: some View {
    Group {
      if let ready = localReady {
        readyView(ready)
      } else if case .ready(let account)? = connectState {
        readyView(
          ReadySummary(
            title: title,
            account: account,
            audience: audiencePhrase(for: selectedMarketAgents),
            hostId: targetHost.id,
            hostName: targetHost.displayName))
      } else if let connectState {
        waitingView(connectState)
      } else {
        configureView
      }
    }
    .onAppear {
      syncAgentsFromActiveHost()
      if startImmediately {
        startConnect()
      }
    }
    .onChange(of: selectedHostId) { _, newId in
      if newId == model.host.id {
        altModel = nil
      } else if let other = app.host(newId) {
        let created = MarketplaceModel(host: other)
        altModel = created
        Task { await created.loadKept() }
      }
      syncAgentsFromActiveHost()
    }
  }

  // MARK: Step 1 — Configure

  private var configureView: some View {
    VStack(alignment: .leading, spacing: 14) {
      header(title: String(localized: "Install \(title)"))

      whoCanUseSection

      installOnSection

      if let inputs = spec?.inputs, !inputs.isEmpty {
        inputsSection(inputs)
      }

      if let flow = oauthFlow {
        oauthNotice(flow: flow)
      }

      MarketBlueCapsuleButton(
        title: primaryButtonTitle,
        busy: activeModel.busy.contains(serverId),
        disabled: !canContinue
      ) {
        submitConfigure()
      }
      .padding(.top, 2)
    }
  }

  private var whoCanUseSection: some View {
    VStack(alignment: .leading, spacing: 6) {
      sectionCaption("Who can use it")
      MarketSheetCard {
        choiceRow(
          title: Text("All your agents"),
          subtitle: allAgentsSubtitle,
          selected: allAgents
        ) {
          withAnimation(.snappy) { allAgents = true }
        }
        choiceRow(
          title: Text("Only some agents"),
          subtitle: String(localized: "Pick which ones"),
          selected: !allAgents
        ) {
          withAnimation(.snappy) { allAgents = false }
        }
        if !allAgents {
          ForEach(activeAgents, id: \.id) { agent in
            Button {
              if chosenAgents.contains(agent.id) {
                chosenAgents.remove(agent.id)
              } else {
                chosenAgents.insert(agent.id)
              }
            } label: {
              HStack(spacing: 12) {
                AgentMark(agent.id, size: 19).frame(width: 22)
                Text(verbatim: agent.name)
                  .font(Typography.scaled(15, relativeTo: .callout))
                  .foregroundStyle(Palette.ink)
                Spacer(minLength: 8)
                MarketCheckbox(on: chosenAgents.contains(agent.id))
              }
              .frame(minHeight: 46)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }
        }
      }
    }
  }

  private var installOnSection: some View {
    let onlineHosts = app.hosts.filter { $0.state.isConnected }
    return VStack(alignment: .leading, spacing: 6) {
      sectionCaption("Install on")
      MarketSheetCard {
        if onlineHosts.count > 1 {
          Menu {
            ForEach(onlineHosts) { item in
              Button {
                selectedHostId = item.id
              } label: {
                Text(item.displayName)
                Image(host: item.info)
              }
            }
          } label: {
            hostPickerRow(canSwitch: true)
          }
          .buttonStyle(.plain)
        } else {
          hostPickerRow(canSwitch: false)
        }
      }
    }
  }

  private func hostPickerRow(canSwitch: Bool) -> some View {
    HStack(spacing: 12) {
      HostIcon(targetHost.info, size: 18, relativeTo: .callout)
        .foregroundStyle(Palette.ink2)
        .frame(width: 24)
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: targetHost.displayName)
          .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
        HStack(spacing: 5) {
          Circle()
            .fill(targetHost.state.isConnected ? Palette.online : Palette.faint)
            .frame(width: 7, height: 7)
          Text(targetHost.state.isConnected ? "Online" : "Offline")
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
        }
      }
      Spacer(minLength: 8)
      if canSwitch {
        Image(icon: .chevronDown)
          .font(Typography.icon(13, .semibold))
          .foregroundStyle(Palette.ink3)
      }
    }
    .frame(minHeight: 52)
    .contentShape(Rectangle())
  }

  private func inputsSection(_ inputs: [McpInput]) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      sectionCaption("Configuration")
      MarketSheetCard {
        ForEach(inputs, id: \.name) { input in
          MarketField(
            input: input,
            value: Binding(get: { values[input.name] ?? "" }, set: { values[input.name] = $0 })
          )
          .padding(.vertical, 8)
        }
      }
      Text("Kept in \(targetHost.displayName)'s keychain. Not stored on this iPhone.")
        .font(Typography.scaled(12, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
        .padding(.horizontal, 4)
    }
  }

  private func oauthNotice(flow: String) -> some View {
    HStack(alignment: .top, spacing: 10) {
      if flow == "device" {
        Image(icon: .key)
          .font(Typography.icon(16, .medium))
          .foregroundStyle(Palette.primaryInk)
          .padding(.top, 1)
      } else {
        HostIcon(targetHost.info, size: 16, relativeTo: .subheadline)
          .foregroundStyle(Palette.primaryInk)
          .padding(.top, 1)
      }
      Text(
        flow == "device"
          ? String(localized: "Next, you'll get a short code to enter at \(title).")
          : String(
            localized:
              "Next, \(title) will open in a browser on \(targetHost.displayName) to sign in. Finish there, then come back here."
          )
      )
      .font(Typography.scaled(13.5, relativeTo: .footnote))
      .foregroundStyle(Palette.primaryInk)
      .fixedSize(horizontal: false, vertical: true)
    }
    .padding(.horizontal, 13)
    .padding(.vertical, 11)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Palette.primaryBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
  }

  // MARK: Step 2 — Waiting for sign-in

  private func waitingView(_ phase: ConnectFlow.Phase) -> some View {
    VStack(spacing: 16) {
      header(
        title: oauthFlow != nil
          ? String(localized: "Sign in to \(title)")
          : String(localized: "Install \(title)"))

      switch phase {
      case .waiting(.device(_, let code, let uri, let expiresAt)):
        deviceWaitingContent(code: code, uri: uri, expiresAt: expiresAt)
      case .waiting(.browser(let loginId, let url, let openedOnHost)):
        browserWaitingContent(loginId: loginId, url: url, openedOnHost: openedOnHost)
      case .starting, .waiting:
        startingBrowserWaitingContent
      case .failed(let why):
        failedContent(why: why)
      case .ready:
        EmptyView()
      }
    }
  }

  /// 等待宿主机返回 OAuth 授权地址时的过渡态。
  private var startingBrowserWaitingContent: some View {
    VStack(spacing: 16) {
      Circle()
        .fill(Palette.primaryBg)
        .frame(width: 72, height: 72)
        .overlay {
          HostIcon(targetHost.info, size: 30, relativeTo: .title2)
            .foregroundStyle(Palette.control)
        }

      VStack(spacing: 6) {
        Text("Finish on \(targetHost.displayName)")
          .font(Typography.scaled(22, .bold, relativeTo: .title3))
          .foregroundStyle(Palette.ink)
          .multilineTextAlignment(.center)
        Text("Opening \(title) in your browser on \(targetHost.displayName)…")
          .font(Typography.scaled(14.5, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink2)
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(.horizontal, 8)

      HStack(spacing: 12) {
        DotMatrix(phase: .chase, size: 16, tint: Palette.control)
          .frame(width: 24)
        VStack(alignment: .leading, spacing: 2) {
          Text("Starting sign-in")
            .font(Typography.scaled(15, .semibold, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
          Text("This screen will update as soon as you're done.")
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
        }
        Spacer(minLength: 0)
      }
      .padding(14)
      .hairlineCard(radius: 16)

      MarketGrayCapsuleButton(title: Text(cancelButtonTitle), tint: Palette.ink2) {
        Task { await activeModel.cancelConnect() }
        dismiss()
      }
      .padding(.top, 4)
    }
  }

  /// 远程宿主机浏览器 OAuth 等待页：宿主机已拉起浏览器时主推再次打开，无法自动打开时主推复制链接。
  private func browserWaitingContent(loginId: String, url: String, openedOnHost: Bool?) -> some View {
    let effectivelyOpened = (openedOnHost == true) && !reopenFallbackToCopy
    let domain = MarketOAuthBrowserState.displayDomain(for: url)

    return VStack(spacing: 16) {
      Circle()
        .fill(Palette.primaryBg)
        .frame(width: 72, height: 72)
        .overlay {
          HostIcon(targetHost.info, size: 30, relativeTo: .title2)
            .foregroundStyle(Palette.control)
        }

      VStack(spacing: 6) {
        Text("Finish on \(targetHost.displayName)")
          .font(Typography.scaled(22, .bold, relativeTo: .title3))
          .foregroundStyle(Palette.ink)
          .multilineTextAlignment(.center)
        Text(verbatim: browserWaitingSubtitle(effectivelyOpened: effectivelyOpened, domain: domain))
          .font(Typography.scaled(14.5, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink2)
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(.horizontal, 8)

      HStack(spacing: 12) {
        DotMatrix(phase: .chase, size: 16, tint: Palette.control)
          .frame(width: 24)
        VStack(alignment: .leading, spacing: 2) {
          Text(reopenedNotice ? "Opened on \(targetHost.displayName)" : "Waiting for the sign-in")
            .font(Typography.scaled(15, .semibold, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
          Text("This screen will update as soon as you're done.")
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
        }
        Spacer(minLength: 0)
      }
      .padding(14)
      .hairlineCard(radius: 16)

      VStack(spacing: 8) {
        if effectivelyOpened {
          MarketBlueCapsuleButton(
            title: domain.map { Text("Open \($0) again") } ?? Text("Open sign-in page again"),
            icon: .external,
            busy: reopeningBrowser
          ) {
            reopenOnHost(loginId: loginId, url: url)
          }
          .sensoryFeedback(.success, trigger: reopenFeedbackCount)

          if !url.isEmpty {
            MarketGrayCapsuleButton(
              title: Text(copiedLink ? "Copied sign-in link" : "Copy sign-in link"),
              icon: copiedLink ? .check : .copy
            ) {
              UIPasteboard.general.string = url
              copiedLink = true
            }
            .sensoryFeedback(.success, trigger: copiedLink)
          }
        } else if !url.isEmpty {
          MarketBlueCapsuleButton(
            title: Text(copiedLink ? "Copied sign-in link" : "Copy sign-in link"),
            icon: copiedLink ? .check : .copy
          ) {
            UIPasteboard.general.string = url
            copiedLink = true
          }
          .sensoryFeedback(.success, trigger: copiedLink)
        }

        MarketGrayCapsuleButton(title: Text(cancelButtonTitle), tint: Palette.ink2) {
          Task { await activeModel.cancelConnect() }
          dismiss()
        }
      }
      .padding(.top, 4)
    }
  }

  private func browserWaitingSubtitle(effectivelyOpened: Bool, domain: String?) -> String {
    if effectivelyOpened {
      if let domain {
        return String(
          localized:
            "\(domain) opened in your browser on \(targetHost.displayName). Finish signing in there to continue."
        )
      }
      return String(
        localized: "Opened in your browser on \(targetHost.displayName). Finish signing in there to continue.")
    }
    return String(
      localized:
        "Couldn't open a browser automatically on \(targetHost.displayName). Copy the sign-in link and open it in a browser on \(targetHost.displayName)."
    )
  }

  private func reopenOnHost(loginId: String, url: String) {
    guard !reopeningBrowser else { return }
    reopeningBrowser = true
    Task {
      defer { reopeningBrowser = false }
      switch await activeModel.openConnectOnHost(loginId: loginId) {
      case .opened:
        reopenFeedbackCount += 1
        reopenedNotice = true
      case .fallbackToCopy:
        if !url.isEmpty {
          UIPasteboard.general.string = url
          copiedLink = true
        }
        withAnimation(.snappy) {
          reopenFallbackToCopy = true
        }
      case .ended:
        await activeModel.expireConnect(serverId: serverId)
      }
    }
  }

  private func deviceWaitingContent(code: String, uri: String, expiresAt: Double) -> some View {
    let expiryDate = Date(timeIntervalSince1970: expiresAt / 1000)
    return VStack(spacing: 14) {
      VStack(spacing: 6) {
        Text("Enter this code at \(title)")
          .font(Typography.scaled(22, .bold, relativeTo: .title3))
          .foregroundStyle(Palette.ink)
        Text("Open \(Self.shortHost(uri)) and paste the code below.")
          .font(Typography.scaled(14, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink2)
          .multilineTextAlignment(.center)
      }

      Text(verbatim: code)
        .font(Typography.mono(32, relativeTo: .largeTitle, weight: .semibold))
        .tracking(2)
        .foregroundStyle(Palette.ink)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

      TimelineView(.periodic(from: .now, by: 30)) { context in
        let remaining = Int(ceil(expiryDate.timeIntervalSince(context.date) / 60))
        VStack(spacing: 4) {
          HStack(spacing: 8) {
            DotMatrix(phase: .chase, size: 14, tint: Palette.control)
            Text("Waiting for \(title)…")
              .font(Typography.scaled(14, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink3)
          }
          if expiresAt > 0 {
            Text(
              remaining > 0
                ? String(localized: "Code expires in ^[\(remaining) minute](inflect: true)")
                : String(localized: "Code expired")
            )
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(remaining > 0 ? Palette.ink3 : Palette.warning)
            .monospacedDigit()
          }
        }
      }

      HStack(spacing: 10) {
        MarketGrayCapsuleButton(
          title: Text(copiedCode ? "Copied" : "Copy code"),
          icon: copiedCode ? .check : .copy
        ) {
          UIPasteboard.general.string = code
          copiedCode = true
        }
        MarketBlueCapsuleButton(title: Text("Open \(title)"), icon: .external) {
          if let url = URL(string: uri) { openURL(url) }
        }
      }
      .sensoryFeedback(.success, trigger: copiedCode)

      MarketGrayCapsuleButton(title: Text(cancelButtonTitle), tint: Palette.ink2) {
        Task { await activeModel.cancelConnect() }
        dismiss()
      }
    }
  }

  private func failedContent(why: String) -> some View {
    VStack(spacing: 14) {
      Banner(tone: .bad, icon: .alertCircle) {
        VStack(alignment: .leading, spacing: 2) {
          Text("It didn't connect").fontWeight(.medium)
          Text(verbatim: why).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
        }
      }
      MarketBlueCapsuleButton(title: oauthFlow == "device" ? Text("Get a new code") : Text("Try again")) {
        startConnect()
      }
      MarketGrayCapsuleButton(title: Text(cancelButtonTitle), tint: Palette.ink2) {
        Task { await activeModel.cancelConnect() }
        dismiss()
      }
    }
  }

  // MARK: Step 3 — Ready

  private func readyView(_ summary: ReadySummary) -> some View {
    let tryPrompt = String(localized: "Use \(summary.title) to help with this project")
    return VStack(spacing: 16) {
      header(title: String(localized: "Installed"))

      Circle()
        .fill(Palette.successTint)
        .frame(width: 72, height: 72)
        .overlay {
          Image(icon: .check)
            .font(Typography.icon(30, .bold))
            .foregroundStyle(Palette.online)
        }

      VStack(spacing: 6) {
        Text("\(summary.title) is ready")
          .font(Typography.scaled(24, .bold, relativeTo: .title2))
          .foregroundStyle(Palette.ink)
          .multilineTextAlignment(.center)
        Text(readySubtitle(summary))
          .font(Typography.scaled(14.5, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink2)
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(.horizontal, 8)

      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 8) {
          Text("Try it")
            .font(Typography.scaled(11.5, .semibold, relativeTo: .caption2))
            .tracking(0.4)
            .textCase(.uppercase)
            .foregroundStyle(Palette.ink3)
          Spacer(minLength: 8)
          Button {
            UIPasteboard.general.string = tryPrompt
            copiedTryPrompt = true
          } label: {
            HStack(spacing: 4) {
              Image(icon: copiedTryPrompt ? .check : .copy)
                .font(Typography.icon(12, .semibold))
              Text(copiedTryPrompt ? "Copied" : "Copy")
                .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
            }
            .foregroundStyle(copiedTryPrompt ? Palette.success : Palette.control)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Palette.subtle, in: Capsule())
          }
          .buttonStyle(.plain)
          .sensoryFeedback(.success, trigger: copiedTryPrompt)
        }
        Text(verbatim: "“\(tryPrompt)”")
          .font(Typography.scaled(14.5, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .hairlineCard(radius: 16)

      VStack(spacing: 8) {
        MarketBlueCapsuleButton(title: Text("Try it in a new session"), icon: .newSession) {
          activeModel.connecting = nil
          dismiss()
          app.startNewSession(NewSessionTarget(hostId: summary.hostId, draft: tryPrompt))
        }
        MarketGrayCapsuleButton(title: Text("Done")) {
          activeModel.connecting = nil
          dismiss()
        }
      }
      .padding(.top, 4)
    }
  }

  // MARK: Shared sheet chrome & actions

  private func header(title: String) -> some View {
    HStack {
      SheetCloseButton()
      Spacer(minLength: 8)
      if !title.isEmpty {
        Text(verbatim: title)
          .font(Typography.navTitle)
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
      }
      Spacer(minLength: 8)
      // Balances the close button so the title stays optically centered.
      Color.clear.frame(width: 32, height: 32)
    }
    .padding(.top, 14)
    .padding(.bottom, 2)
  }

  private func sectionCaption(_ text: LocalizedStringKey) -> some View {
    Text(text)
      .font(Typography.scaled(12, .semibold, relativeTo: .caption2))
      .tracking(0.4)
      .textCase(.uppercase)
      .foregroundStyle(Palette.ink3)
      .padding(.horizontal, 4)
  }

  private func choiceRow(title: Text, subtitle: String, selected: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          title
            .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
          Text(verbatim: subtitle)
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
        }
        Spacer(minLength: 8)
        if selected {
          Image(icon: .check)
            .font(Typography.icon(17, .semibold))
            .foregroundStyle(Palette.control)
        }
      }
      .frame(minHeight: 54)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private var activeAgents: [AgentStatus] {
    activeModel.agents
  }

  private var allAgentsSubtitle: String {
    let names = activeAgents.prefix(2).map(\.name)
    if names.isEmpty { return String(localized: "Current and future agents") }
    return String(localized: "\(names.joined(separator: ", ")), and future agents")
  }

  private var selectedMarketAgents: MarketAgents {
    if allAgents { return .all }
    let allIds = activeAgents.map(\.id)
    return Set(allIds).isSubset(of: chosenAgents) ? .all : .some(allIds.filter(chosenAgents.contains))
  }

  private var canContinue: Bool {
    guard targetHost.state.isConnected else { return false }
    if !allAgents && chosenAgents.isEmpty { return false }
    if let inputs = spec?.inputs {
      let missing = inputs.contains {
        $0.required && (values[$0.name] ?? "").trimmingCharacters(in: .whitespaces).isEmpty
      }
      if missing { return false }
    }
    return true
  }

  private var primaryButtonTitle: Text {
    if let flow = oauthFlow {
      return flow == "device"
        ? Text("Continue")
        : Text("Continue on \(targetHost.displayName)")
    }
    return Text("Install")
  }

  private func submitConfigure() {
    if oauthFlow != nil {
      startConnect()
      return
    }
    guard let server else { return }
    let chosen = selectedMarketAgents
    let trimmed = values.mapValues { $0.trimmingCharacters(in: .whitespaces) }
    Task {
      let ok = await activeModel.installServer(server, agents: chosen, values: trimmed, announce: false)
      if ok {
        await activeModel.loadCommunityInstalled(refresh: true)
        localReady = ReadySummary(
          title: title,
          account: nil,
          audience: audiencePhrase(for: chosen),
          hostId: targetHost.id,
          hostName: targetHost.displayName)
      }
    }
  }

  private var cancelButtonTitle: LocalizedStringKey {
    kept != nil ? "Cancel" : "Cancel install"
  }

  private func startConnect() {
    reopeningBrowser = false
    reopenFallbackToCopy = false
    reopenedNotice = false
    copiedLink = false
    copiedCode = false
    let chosen = kept?.agents ?? selectedMarketAgents
    Task {
      if activeModel !== model {
        Task { await activeModel.open() }
      }
      await activeModel.connect(server, kept: kept, agents: chosen, showReady: true)
    }
  }

  private func syncAgentsFromActiveHost() {
    chosenAgents = Set(activeAgents.map(\.id))
  }

  private func audiencePhrase(for agents: MarketAgents) -> String {
    switch agents {
    case .all: String(localized: "all your agents")
    case .some(let ids):
      ids.isEmpty
        ? String(localized: "no agents")
        : ids.map(targetHost.agentName).formatted(.list(type: .and))
    }
  }

  private func readySubtitle(_ summary: ReadySummary) -> String {
    if let account = summary.account, !account.isEmpty {
      return String(localized: "Signed in as \(account) · available to \(summary.audience) on \(summary.hostName).")
    }
    return String(localized: "Available to \(summary.audience) on \(summary.hostName).")
  }

  private static func shortHost(_ uri: String) -> String {
    guard let url = URL(string: uri), let host = url.host() else { return uri }
    let path = url.path() == "/" ? "" : url.path()
    return host + path
  }
}
