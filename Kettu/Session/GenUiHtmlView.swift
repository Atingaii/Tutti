import KettuKit
import SwiftUI
import UIKit
import WebKit

/// Sandboxed `WKWebView` renderer for Tier-2 `mode == "html"` GenUI micro-apps.
/// Enforces a strict Content Security Policy, blocks external navigation, injects Kettu light/dark
/// theme tokens, exposes `window.kettuGenUi` over `WKScriptMessageHandler`, and auto-sizes within
/// `160...600pt`.
struct GenUiHtmlView: View {
  let entryId: String
  let html: String
  let state: GenUiState
  let readOnly: Bool
  let isSettled: Bool
  let initialHeight: Int?
  let onStatePatch: (GenUiState) -> Void
  let onSubmit: (String, String?, String?, GenUiState?, GenUiState?) -> Void
  let onDismiss: () -> Void

  @Environment(\.colorScheme) private var colorScheme
  @State private var measuredHeight: CGFloat

  private static let minHeight: CGFloat = 160
  private static let maxHeight: CGFloat = 600

  init(
    entryId: String, html: String, state: GenUiState, readOnly: Bool, isSettled: Bool = false, initialHeight: Int?,
    onStatePatch: @escaping (GenUiState) -> Void,
    onSubmit: @escaping (String, String?, String?, GenUiState?, GenUiState?) -> Void,
    onDismiss: @escaping () -> Void
  ) {
    self.entryId = entryId
    self.html = html
    self.state = state
    self.readOnly = readOnly
    self.isSettled = isSettled
    self.initialHeight = initialHeight
    self.onStatePatch = onStatePatch
    self.onSubmit = onSubmit
    self.onDismiss = onDismiss
    let start = CGFloat(initialHeight ?? 320)
    _measuredHeight = State(initialValue: min(Self.maxHeight, max(Self.minHeight, start)))
  }

  var body: some View {
    GenUiWebViewRepresentable(
      entryId: entryId,
      html: html,
      state: state,
      readOnly: readOnly,
      isSettled: isSettled,
      isDark: colorScheme == .dark,
      onResize: { next in
        let clamped = min(Self.maxHeight, max(Self.minHeight, next))
        if abs(clamped - measuredHeight) > 1 {
          measuredHeight = clamped
        }
      },
      onStatePatch: onStatePatch,
      onSubmit: onSubmit,
      onDismiss: onDismiss
    )
    .frame(maxWidth: .infinity)
    .frame(height: measuredHeight)
    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
  }
}

/// Weak proxy preventing `WKUserContentController` from retaining the coordinator.
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
  weak var delegate: (any WKScriptMessageHandler)?

  init(_ delegate: any WKScriptMessageHandler) {
    self.delegate = delegate
  }

  func userContentController(
    _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
  ) {
    delegate?.userContentController(userContentController, didReceive: message)
  }
}

private final class GenUiSchemeHandler: NSObject, WKURLSchemeHandler {
  let origin = UUID().uuidString.lowercased()
  var document = ""

  func url(revision: Int) -> URL {
    URL(string: "\(GenUiHtmlSandbox.scheme)://\(origin)/?v=\(revision)")!
  }

  func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
    guard let url = task.request.url else { return }
    let isDocument =
      url.scheme == GenUiHtmlSandbox.scheme && url.host == origin && (url.path == "/" || url.path.isEmpty)
    let status = isDocument ? 200 : 404
    let body = isDocument ? Data(document.utf8) : Data()
    var headers = GenUiHtmlSandbox.responseHeaders
    headers["Content-Type"] = isDocument ? "text/html; charset=utf-8" : "text/plain; charset=utf-8"
    guard
      let response = HTTPURLResponse(
        url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)
    else { return }
    task.didReceive(response)
    task.didReceive(body)
    task.didFinish()
  }

  func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}

private struct GenUiWebViewRepresentable: UIViewRepresentable {
  let entryId: String
  let html: String
  let state: GenUiState
  let readOnly: Bool
  let isSettled: Bool
  let isDark: Bool
  let onResize: (CGFloat) -> Void
  let onStatePatch: (GenUiState) -> Void
  let onSubmit: (String, String?, String?, GenUiState?, GenUiState?) -> Void
  let onDismiss: () -> Void

  static let bridgeName = "kettuGenUi"
  private static var rulesTask: Task<WKContentRuleList?, Never>?

  private static func ruleList() async -> WKContentRuleList? {
    if let rulesTask { return await rulesTask.value }
    let task = Task { () -> WKContentRuleList? in
      let json = GenUiHtmlSandbox.contentRuleListJSON()
      return try? await WKContentRuleListStore.default()?.compileContentRuleList(
        forIdentifier: "genui-strict", encodedContentRuleList: json)
    }
    rulesTask = task
    let compiled = await task.value
    if compiled == nil { rulesTask = nil }
    return compiled
  }

  func makeCoordinator() -> Coordinator {
    Coordinator(parent: self)
  }

  func makeUIView(context: Context) -> UIView {
    let holder = UIView()
    holder.backgroundColor = .clear
    let coordinator = context.coordinator
    coordinator.setupTask = Task { @MainActor in
      // Without the compiled rule list the card stays blank rather than loading unguarded.
      guard let rules = await Self.ruleList(), !Task.isCancelled, !coordinator.dismantled else { return }
      let configuration = WKWebViewConfiguration()
      configuration.websiteDataStore = .nonPersistent()
      configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
      configuration.preferences.isElementFullscreenEnabled = false
      configuration.preferences.isFraudulentWebsiteWarningEnabled = false
      configuration.mediaTypesRequiringUserActionForPlayback = .all
      configuration.allowsInlineMediaPlayback = true
      configuration.allowsAirPlayForMediaPlayback = false
      configuration.allowsPictureInPictureMediaPlayback = false
      configuration.dataDetectorTypes = []
      configuration.setURLSchemeHandler(coordinator.schemeHandler, forURLScheme: GenUiHtmlSandbox.scheme)

      let controller = configuration.userContentController
      controller.add(rules)
      controller.add(WeakScriptMessageHandler(coordinator), name: Self.bridgeName)
      controller.addUserScript(
        WKUserScript(
          source: Self.disablePeerConnectionsScript, injectionTime: .atDocumentStart, forMainFrameOnly: false)
      )

      let webView = WKWebView(frame: holder.bounds, configuration: configuration)
      webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      webView.navigationDelegate = coordinator
      webView.uiDelegate = coordinator
      webView.isOpaque = false
      webView.backgroundColor = .clear
      webView.scrollView.backgroundColor = .clear
      webView.scrollView.bounces = false
      webView.scrollView.isScrollEnabled = true
      webView.allowsLinkPreview = false
      webView.allowsBackForwardNavigationGestures = false
      webView.isInspectable = false
      webView.isFindInteractionEnabled = false

      holder.addSubview(webView)
      coordinator.webView = webView
      let current = coordinator.parent
      coordinator.load(
        html: current.html, state: current.state, readOnly: current.readOnly || current.isSettled,
        isDark: current.isDark, into: webView)
    }
    return holder
  }

  func updateUIView(_ holder: UIView, context: Context) {
    let coordinator = context.coordinator
    coordinator.parent = self
    guard let webView = coordinator.webView else { return }
    let effectiveReadOnly = readOnly || isSettled

    if coordinator.loadedHtml != html {
      coordinator.load(html: html, state: state, readOnly: effectiveReadOnly, isDark: isDark, into: webView)
      return
    }

    if coordinator.lastIsDark != isDark || coordinator.lastReadOnly != effectiveReadOnly
      || coordinator.lastState != state
    {
      coordinator.pushHostUpdate(state: state, readOnly: effectiveReadOnly, isDark: isDark, to: webView)
    }
  }

  static func dismantleUIView(_ holder: UIView, coordinator: Coordinator) {
    coordinator.dismantled = true
    coordinator.setupTask?.cancel()
    coordinator.setupTask = nil
    if let webView = coordinator.webView {
      webView.configuration.userContentController.removeScriptMessageHandler(forName: bridgeName)
      webView.navigationDelegate = nil
      webView.uiDelegate = nil
      coordinator.webView = nil
    }
  }

  // MARK: - Sandbox Security & Document Assembly

  /// Disables WebRTC APIs that bypass CSP/navigation checks.
  private static let disablePeerConnectionsScript = """
    ['RTCPeerConnection', 'webkitRTCPeerConnection', 'RTCDataChannel', 'RTCIceCandidate',
     'RTCSessionDescription', 'RTCRtpSender', 'RTCRtpReceiver', 'RTCRtpTransceiver'].forEach(function (name) {
      try { Object.defineProperty(window, name, { value: undefined, writable: false, configurable: false }); } catch (e) {}
    });
    """

  private static let strictCSP = GenUiHtmlSandbox.strictCSP

  private static func themeCSS(isDark: Bool) -> String {
    if isDark {
      return """
        :root {
          color-scheme: dark;
          --bg-app: #141416;
          --bg-desk: #0e0e10;
          --bg-surface: #212124;
          --bg-subtle: #2a2a2d;
          --bg-raised: #333336;
          --bg-code-block: #1b1b1f;
          --text-primary: #e9e9ea;
          --text-secondary: #ababad;
          --text-tertiary: #98989b;
          --border-default: rgba(255, 255, 255, 0.12);
          --border-subtle: rgba(255, 255, 255, 0.08);
          --border-strong: rgba(255, 255, 255, 0.18);
          --focus: #5b9aff;
          --primary-bg: rgba(91, 154, 255, 0.16);
          --primary-foreground: #a3c6ff;
          --attention: #fb8a55;
          --attention-dot: #fa6e28;
          --success: #6fbf8f;
          --success-tint: #1c2b25;
          --warning: #d9b463;
          --warning-tint: #2d281c;
          --danger: #ea8a7d;
          --danger-tint: #2d2022;
          --font-sans: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
          --font-mono: ui-monospace, SFMono-Regular, Menlo, monospace;
        }
        """
    }
    return """
      :root {
        color-scheme: light;
        --bg-app: #ffffff;
        --bg-desk: #f6f6f7;
        --bg-surface: #ffffff;
        --bg-subtle: #f4f4f5;
        --bg-raised: #ffffff;
        --bg-code-block: #f5f5f7;
        --text-primary: #1f1f1f;
        --text-secondary: #5c5c5c;
        --text-tertiary: #6e6e6e;
        --border-default: rgba(0, 0, 0, 0.10);
        --border-subtle: rgba(0, 0, 0, 0.06);
        --border-strong: rgba(0, 0, 0, 0.16);
        --focus: #0060e2;
        --primary-bg: rgba(0, 96, 226, 0.09);
        --primary-foreground: #0a59cc;
        --attention: #c2410c;
        --attention-dot: #fa5615;
        --success: #2e7550;
        --success-tint: #eaf1ed;
        --warning: #936600;
        --warning-tint: #f9f4e6;
        --danger: #ac3b2d;
        --danger-tint: #faf3f2;
        --font-sans: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
        --font-mono: ui-monospace, SFMono-Regular, Menlo, monospace;
      }
      """
  }

  private static func encodedJSON(_ value: JSONValue) -> String {
    guard let data = try? JSONEncoder().encode(value),
      let text = String(data: data, encoding: .utf8)
    else { return "{}" }
    // Prevent script breakout inside inline `<script>` blocks.
    return text.replacingOccurrences(of: "<", with: "\\u003c")
      .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
      .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
  }

  private static func bridgeScript(state: GenUiState, readOnly: Bool, isDark: Bool) -> String {
    let stateJSON = encodedJSON(.object(state.jsonObject))
    let theme = isDark ? "dark" : "light"
    let ro = readOnly ? "true" : "false"
    return """
      (function() {
        var currentState = \(stateJSON);
        var currentTheme = '\(theme)';
        var currentReadOnly = \(ro);
        var stateListeners = [];
        var themeListeners = [];

        function cloneState(src) {
          var out = {};
          if (!src || typeof src !== 'object') return out;
          var keys = Object.keys(src);
          for (var i = 0; i < keys.length; i++) {
            var k = keys[i];
            var v = src[k];
            out[k] = Array.isArray(v) ? v.slice() : v;
          }
          return out;
        }

        function post(msg) {
          try {
            if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(bridgeName)) {
              window.webkit.messageHandlers.\(bridgeName).postMessage(msg);
            }
          } catch (e) {}
        }

        function notifyState() {
          var snap = cloneState(currentState);
          api.state = snap;
          for (var i = 0; i < stateListeners.length; i++) {
            try { stateListeners[i](cloneState(currentState)); } catch (e) {}
          }
        }

        function notifyTheme() {
          api.theme = currentTheme;
          document.documentElement.dataset.theme = currentTheme;
          for (var i = 0; i < themeListeners.length; i++) {
            try { themeListeners[i](currentTheme); } catch (e) {}
          }
        }

        var api = {
          state: cloneState(currentState),
          theme: currentTheme,
          readOnly: currentReadOnly,
          getState: function() {
            return cloneState(currentState);
          },
          setState: function(patch) {
            if (currentReadOnly || !patch || typeof patch !== 'object') return;
            var keys = Object.keys(patch);
            for (var i = 0; i < keys.length; i++) {
              currentState[keys[i]] = patch[keys[i]];
            }
            notifyState();
            post({ type: 'setState', patch: patch });
          },
          submit: function(action, opts) {
            if (currentReadOnly || typeof action !== 'string' || !action) return;
            var o = opts && typeof opts === 'object' ? opts : {};
            post({
              type: 'submit',
              action: action,
              label: typeof o.label === 'string' ? o.label : null,
              summary: typeof o.summary === 'string' ? o.summary : null,
              state: o.state && typeof o.state === 'object' ? o.state : cloneState(currentState),
              payload: o.payload && typeof o.payload === 'object' ? o.payload : null
            });
          },
          dismiss: function() {
            if (currentReadOnly) return;
            post({ type: 'dismiss' });
          },
          resize: function(h) {
            var n = Number(h);
            if (Number.isFinite(n) && n > 0) {
              post({ type: 'resize', height: Math.round(n) });
            }
          },
          onStateChange: function(fn) {
            if (typeof fn !== 'function') return function() {};
            stateListeners.push(fn);
            return function() {
              stateListeners = stateListeners.filter(function(f) { return f !== fn; });
            };
          },
          onThemeChange: function(fn) {
            if (typeof fn !== 'function') return function() {};
            themeListeners.push(fn);
            return function() {
              themeListeners = themeListeners.filter(function(f) { return f !== fn; });
            };
          }
        };

        window.kettuGenUi = api;
        document.documentElement.dataset.theme = currentTheme;

        window.__kettuGenUiHostUpdate = function(update) {
          if (!update || typeof update !== 'object') return;
          if (typeof update.readOnly === 'boolean') {
            currentReadOnly = update.readOnly;
            api.readOnly = currentReadOnly;
          }
          if (typeof update.theme === 'string' && update.theme !== currentTheme) {
            currentTheme = update.theme;
            if (typeof update.themeCss === 'string') {
              var styleEl = document.getElementById('kettu-genui-theme');
              if (styleEl) styleEl.textContent = update.themeCss;
            }
            notifyTheme();
          }
          if (update.state && typeof update.state === 'object') {
            currentState = cloneState(update.state);
            notifyState();
          }
        };

        var lastMeasured = 0;
        function measure() {
          var body = document.body;
          var doc = document.documentElement;
          if (!body || !doc) return;
          var h = Math.max(body.scrollHeight || 0, body.offsetHeight || 0, doc.scrollHeight || 0);
          if (h > 0 && Math.abs(h - lastMeasured) > 2) {
            lastMeasured = h;
            post({ type: 'resize', height: Math.ceil(h) });
          }
        }

        window.addEventListener('DOMContentLoaded', function() {
          measure();
          if (typeof ResizeObserver !== 'undefined' && document.body) {
            new ResizeObserver(measure).observe(document.body);
          }
        });
        window.addEventListener('load', measure);
      })();
      """
  }

  static func buildDocument(html: String, state: GenUiState, readOnly: Bool, isDark: Bool) -> String {
    let headInject = """
      <meta charset="utf-8" />
      <meta http-equiv="Content-Security-Policy" content="\(strictCSP)" />
      <meta http-equiv="x-dns-prefetch-control" content="off" />
      <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0" />
      <style id="kettu-genui-theme">\(themeCSS(isDark: isDark))</style>
      <style>
        *, *::before, *::after { box-sizing: border-box; }
        html, body {
          margin: 0;
          padding: 0;
          background: transparent;
          color: var(--text-primary);
          font-family: var(--font-sans);
          font-size: 14px;
          line-height: 1.45;
          -webkit-text-size-adjust: 100%;
        }
      </style>
      <script>\(bridgeScript(state: state, readOnly: readOnly, isDark: isDark))</script>
      """

    return GenUiHtmlSandbox.assembleDocument(html: html, headMarkup: headInject, isDark: isDark)
  }

  // MARK: - Coordinator

  final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    var parent: GenUiWebViewRepresentable
    let schemeHandler = GenUiSchemeHandler()
    weak var webView: WKWebView?
    var setupTask: Task<Void, Never>?
    var dismantled = false
    var loadedHtml: String?
    var lastState: GenUiState = [:]
    var lastReadOnly = false
    var lastIsDark = false
    private var loadRevision = 0
    private var initialLoadCompleted = false

    init(parent: GenUiWebViewRepresentable) {
      self.parent = parent
    }

    func load(html: String, state: GenUiState, readOnly: Bool, isDark: Bool, into webView: WKWebView) {
      loadedHtml = html
      lastState = state
      lastReadOnly = readOnly
      lastIsDark = isDark
      initialLoadCompleted = false
      loadRevision += 1
      schemeHandler.document = GenUiWebViewRepresentable.buildDocument(
        html: html, state: state, readOnly: readOnly, isDark: isDark)
      webView.load(URLRequest(url: schemeHandler.url(revision: loadRevision)))
    }

    func pushHostUpdate(state: GenUiState, readOnly: Bool, isDark: Bool, to webView: WKWebView) {
      let stateChanged = state != lastState
      let themeChanged = isDark != lastIsDark
      lastState = state
      lastReadOnly = readOnly
      lastIsDark = isDark

      var payload: JSONObject = ["readOnly": .bool(readOnly)]
      if stateChanged {
        payload["state"] = .object(state.jsonObject)
      }
      if themeChanged {
        payload["theme"] = .string(isDark ? "dark" : "light")
        payload["themeCss"] = .string(GenUiWebViewRepresentable.themeCSS(isDark: isDark))
      }
      let encoded = GenUiWebViewRepresentable.encodedJSON(.object(payload))
      webView.evaluateJavaScript(
        "window.__kettuGenUiHostUpdate && window.__kettuGenUiHostUpdate(\(encoded));",
        completionHandler: nil)
    }

    // MARK: WKNavigationDelegate

    func webView(
      _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
      decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
      // Allow only the initial main-frame document load on this card's own origin.
      if !initialLoadCompleted, navigationAction.navigationType == .other,
        navigationAction.targetFrame?.isMainFrame == true,
        let url = navigationAction.request.url,
        url.scheme == GenUiHtmlSandbox.scheme,
        url.host == schemeHandler.origin,
        url.path == "/" || url.path.isEmpty
      {
        decisionHandler(.allow)
        return
      }
      decisionHandler(.cancel)
    }

    func webView(
      _ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
      decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void
    ) {
      decisionHandler(navigationResponse.canShowMIMEType ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
      initialLoadCompleted = true
    }

    // MARK: WKUIDelegate

    func webView(
      _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
      for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
      nil
    }

    func webView(
      _ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
      initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
      decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
      decisionHandler(.deny)
    }

    func webView(
      _ webView: WKWebView, requestDeviceOrientationAndMotionPermissionFor origin: WKSecurityOrigin,
      initiatedByFrame frame: WKFrameInfo,
      decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
      decisionHandler(.deny)
    }

    // MARK: WKScriptMessageHandler

    func userContentController(
      _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
    ) {
      guard message.name == GenUiWebViewRepresentable.bridgeName,
        let body = message.body as? [String: Any],
        let type = body["type"] as? String,
        GenUiHtmlSandbox.allowsBridgeMessage(
          type: type, readOnly: parent.readOnly, isSettled: parent.isSettled,
          isMainFrame: message.frameInfo.isMainFrame)
      else { return }

      switch type {
      case "resize":
        if let height = (body["height"] as? NSNumber)?.doubleValue, height.isFinite, height > 0 {
          parent.onResize(CGFloat(height))
        }

      case "setState":
        guard let rawPatch = body["patch"] as? [String: Any],
          let data = try? JSONSerialization.data(withJSONObject: rawPatch),
          let parsed = try? JSONValue(parsing: data),
          case .object(let obj) = parsed
        else { return }
        let patch = GenUiState(genUiJSONObject: obj)
        if !patch.isEmpty {
          for (key, value) in patch { lastState[key] = value }
          parent.onStatePatch(patch)
        }

      case "submit":
        guard let action = body["action"] as? String, !action.isEmpty else { return }
        let label = body["label"] as? String
        let summary = body["summary"] as? String
        let submittedState = Self.decodeState(body["state"])
        let submittedPayload = Self.decodeState(body["payload"])
        parent.onSubmit(action, label, summary, submittedState, submittedPayload)

      case "dismiss":
        parent.onDismiss()

      default:
        break
      }
    }

    private static func decodeState(_ raw: Any?) -> GenUiState? {
      guard let dict = raw as? [String: Any],
        let data = try? JSONSerialization.data(withJSONObject: dict),
        let parsed = try? JSONValue(parsing: data),
        case .object(let obj) = parsed
      else { return nil }
      return GenUiState(genUiJSONObject: obj)
    }
  }
}
