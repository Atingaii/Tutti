import KettuKit
import SwiftUI

/// Signing in to a server that keeps an account: starts it on the computer, shows the code or
/// where the browser waits, and says when it is ready. Installed first when it is new there.
struct MarketSignInView: View {
  let model: MarketplaceModel
  let server: CatalogServer?
  let kept: MarketServer?
  /// Who gets a server that is installed by this.
  var agents: MarketAgents = .all
  /// Which of several computers this is, each of which signs in on its own.
  var step: (at: Int, of: Int)?
  /// Called in place of the ready page, to go on with the next computer.
  var next: (() -> Void)?

  @Environment(AppModel.self) private var app
  @Environment(\.putAway) private var putAway
  @Environment(\.openURL) private var openURL

  @State private var copiedCode = false
  @State private var copiedLink = false
  @State private var copiedTryPrompt = false
  @State private var reopeningBrowser = false
  @State private var reopenFallbackToCopy = false
  @State private var reopenFeedbackCount = 0
  @State private var reopenedNotice = false

  private struct ReadySummary: Equatable {
    let title: String
    let account: String?
    let audience: String
    let hostId: String
    let hostName: String
  }

  private var host: HostModel { model.host }
  private var serverId: String { server?.id ?? kept?.id ?? "" }
  private var title: String { server?.shownTitle(locale: WorkflowLocale.code) ?? kept?.title ?? "" }
  private var oauthFlow: String? { (server?.spec ?? kept?.spec)?.oauthFlow }

  private var phase: ConnectFlow.Phase {
    guard let flow = model.connecting, flow.serverId == serverId else { return .starting }
    return flow.phase
  }

  var body: some View {
    Group {
      if case .ready(let account) = phase {
        if next == nil {
          readyView(
            ReadySummary(
              title: title, account: account, audience: audiencePhrase(for: kept?.agents ?? agents),
              hostId: host.id, hostName: host.displayName))
        } else {
          waitingView(.starting)
        }
      } else {
        waitingView(phase)
      }
    }
    .onAppear { startConnect() }
    .onChange(of: phase) { _, now in
      guard case .ready = now, let next else { return }
      model.connecting = nil
      next()
    }
    // The sign-in's end comes with the computer's events.
    .task { await model.followInstalled() }
  }

  // MARK: Waiting

  private func waitingView(_ phase: ConnectFlow.Phase) -> some View {
    VStack(spacing: 16) {
      header(
        title: String(localized: "Sign in to \(title)"),
        note: step.map { String(localized: "\(host.displayName), computer \($0.at) of \($0.of)") })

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
          HostIcon(host.info, size: 30, relativeTo: .title2)
            .foregroundStyle(Palette.control)
        }

      VStack(spacing: 6) {
        Text("Finish on \(host.displayName)")
          .font(Typography.scaled(22, .bold, relativeTo: .title3))
          .foregroundStyle(Palette.ink)
          .multilineTextAlignment(.center)
        Text("Opening \(title) in your browser on \(host.displayName)…")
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
        Task { await model.cancelConnect() }
        putAway()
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
          HostIcon(host.info, size: 30, relativeTo: .title2)
            .foregroundStyle(Palette.control)
        }

      VStack(spacing: 6) {
        Text("Finish on \(host.displayName)")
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
          Text(reopenedNotice ? "Opened on \(host.displayName)" : "Waiting for the sign-in")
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
          Task { await model.cancelConnect() }
          putAway()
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
            "\(domain) opened in your browser on \(host.displayName). Finish signing in there to continue."
        )
      }
      return String(
        localized: "Opened in your browser on \(host.displayName). Finish signing in there to continue.")
    }
    return String(
      localized:
        "Couldn't open a browser automatically on \(host.displayName). Copy the sign-in link and open it in a browser on \(host.displayName)."
    )
  }

  private func reopenOnHost(loginId: String, url: String) {
    guard !reopeningBrowser else { return }
    reopeningBrowser = true
    Task {
      defer { reopeningBrowser = false }
      switch await model.openConnectOnHost(loginId: loginId) {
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
        await model.expireConnect(serverId: serverId)
      }
    }
  }

  private func deviceWaitingContent(code: String, uri: String, expiresAt: Double) -> some View {
    let expiryDate = Date(timeIntervalSince1970: host.clock.local(expiresAt) / 1000)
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
                ? String(counted: "Code expires in ^[\(remaining) minute](inflect: true)")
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
          SensitiveClipboard.copy(code)
          copiedCode = true
        }
        MarketBlueCapsuleButton(title: Text("Open \(title)"), icon: .external) {
          if let url = URL(string: uri) { openURL(url) }
        }
      }
      .sensoryFeedback(.success, trigger: copiedCode)

      if copiedCode {
        Text("Copied on this device · clears in 60 seconds.")
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink2)
          .multilineTextAlignment(.center)
      }

      MarketGrayCapsuleButton(title: Text(cancelButtonTitle), tint: Palette.ink2) {
        Task { await model.cancelConnect() }
        putAway()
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
        Task { await model.cancelConnect() }
        putAway()
      }
    }
  }

  // MARK: Ready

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
          model.connecting = nil
          putAway()
          app.startNewSession(NewSessionTarget(hostId: summary.hostId, draft: tryPrompt))
        }
        MarketGrayCapsuleButton(title: Text("Done")) {
          model.connecting = nil
          putAway()
        }
      }
      .padding(.top, 4)
    }
  }

  // MARK: Shared parts and actions

  private func header(title: String, note: String? = nil) -> some View {
    VStack(spacing: 0) {
      DrawerBar(title: Text(verbatim: title)).padding(.horizontal, -20)
      if let note {
        Text(verbatim: note).font(Typography.scaled(13.5, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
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
    Task { await model.connect(server, kept: kept, agents: kept?.agents ?? agents, showReady: true) }
  }

  private func audiencePhrase(for agents: MarketAgents) -> String {
    switch agents {
    case .all: String(localized: "all your agents")
    case .some(let ids):
      ids.isEmpty
        ? String(localized: "no agents")
        : ids.map(host.agentName).formatted(.list(type: .and))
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
