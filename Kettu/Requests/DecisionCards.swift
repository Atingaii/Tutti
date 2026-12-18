import KettuKit
import SwiftUI
import UIKit
import WebKit

// MARK: - Visual Decision Preview Loader & Renderer

/// Shared in-memory cache for decoded decision option blob images.
private final class DecisionImageCache: @unchecked Sendable {
  static let shared = DecisionImageCache()
  private let cache: NSCache<NSString, UIImage> = {
    let c = NSCache<NSString, UIImage>()
    c.countLimit = 48
    return c
  }()

  func image(for key: String) -> UIImage? {
    cache.object(forKey: key as NSString)
  }

  func store(_ image: UIImage, for key: String) {
    cache.setObject(image, forKey: key as NSString)
  }
}

/// Renders a single decision option's preview (session blob image, artifact thumbnail, inline HTML,
/// or clean labeled fallback placeholder).
struct DecisionPreviewView: View {
  let option: DecisionOption
  let letter: String?
  let sessionId: String
  let host: HostModel
  var fallbackImage: DecisionFallbackImage? = nil
  var compact: Bool = false

  @State private var image: UIImage?
  @State private var loadedHTML: String?
  @State private var artifact: ArtifactSummary?
  @State private var loading = false

  private var blobId: String? {
    option.preview?.imageBlobHash ?? fallbackImage?.blobId
  }

  private var artifactId: String? {
    option.preview?.artifactReference?.artifactId
  }

  private var htmlBlobId: String? {
    option.preview?.htmlBlobHash
  }

  private var inlineHTML: String? {
    option.preview?.inlineHTML ?? loadedHTML
  }

  var body: some View {
    ZStack {
      Palette.subtle
      if let image {
        Image(uiImage: image)
          .resizable()
          .scaledToFit()
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if let inlineHTML {
        DecisionHTMLPreview(html: inlineHTML)
          .allowsHitTesting(false)
      } else if let artifact {
        ArtifactThumbnail(host: host, artifact: artifact)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if loading {
        ProgressView().controlSize(compact ? .mini : .small)
      } else {
        VStack(spacing: compact ? 2 : 5) {
          Text(verbatim: option.isCurrent ? String(localized: "Current") : (letter ?? String(option.label.prefix(1))))
            .font(Typography.scaled(compact ? 11 : 16, .semibold, relativeTo: compact ? .caption2 : .headline))
            .foregroundStyle(option.isCurrent ? Palette.ink2 : Palette.primaryInk)
          if !compact {
            Text(verbatim: option.label)
              .font(Typography.scaled(12, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .lineLimit(2)
              .multilineTextAlignment(.center)
              .padding(.horizontal, 8)
          }
        }
      }
    }
    .clipped()
    .task(id: "\(sessionId):\(blobId ?? ""):\(htmlBlobId ?? ""):\(artifactId ?? "")") {
      await loadPreview()
    }
  }

  private func loadPreview() async {
    if let inlineData = fallbackImage?.inlineImageData, blobId == nil,
      let decoded = UIImage(data: inlineData)
    {
      image = decoded
      return
    }
    if let blobId {
      let cacheKey = "\(host.id):\(sessionId):\(blobId)"
      if let cached = DecisionImageCache.shared.image(for: cacheKey) {
        image = cached
        return
      }
      loading = true
      defer { loading = false }
      if let loaded = try? await host.client.blob(sessionId, hash: blobId),
        let decoded = UIImage(data: loaded.bytes)
      {
        DecisionImageCache.shared.store(decoded, for: cacheKey)
        image = decoded
        return
      }
    }
    if let htmlBlobId, option.preview?.inlineHTML == nil {
      loading = true
      defer { loading = false }
      if let loaded = try? await host.client.blob(sessionId, hash: htmlBlobId),
        let html = String(data: loaded.bytes, encoding: .utf8), !html.isEmpty
      {
        loadedHTML = html
        return
      }
    }
    if let artifactId {
      loading = true
      defer { loading = false }
      if let list = try? await host.client.artifacts() {
        artifact = list.first { $0.id == artifactId }
      }
    }
  }
}

/// Non-interactive sandboxed HTML preview for `.html` decision options.
private struct DecisionHTMLPreview: UIViewRepresentable {
  let html: String

  func makeUIView(context: Context) -> WKWebView {
    let config = WKWebViewConfiguration()
    config.defaultWebpagePreferences.allowsContentJavaScript = false
    let webView = WKWebView(frame: .zero, configuration: config)
    webView.isOpaque = false
    webView.backgroundColor = .clear
    webView.scrollView.isScrollEnabled = false
    webView.isUserInteractionEnabled = false
    return webView
  }

  func updateUIView(_ webView: WKWebView, context: Context) {
    let doc = """
      <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
      <style>html,body{margin:0;padding:8px;background:transparent;font-family:-apple-system,sans-serif;overflow:hidden;display:flex;align-items:center;justify-content:center;min-height:100%;box-sizing:border-box;}</style>
      </head><body>\(html)</body></html>
      """
    webView.loadHTMLString(doc, baseURL: nil)
  }
}

// MARK: - Compact Thread Card (`g5-requests/decision.html`)

/// Compact decision card inside the conversation thread while waiting: agent attribution, title,
/// horizontal option thumbnail strip synced with `RequestDrafts`, and `Enlarge to compare`.
struct DecisionThreadCard: View {
  let entry: DecisionEntry
  let model: SessionModel

  @State private var comparing = false
  @Environment(\.answersInDock) private var answersInDock

  private var ordered: [DecisionOption] { entry.orderedOptions }

  private var selectedOptionId: String {
    model.requestDrafts.decisionOption(for: entry)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 11) {
      HStack(spacing: 8) {
        AgentMark(model.agentId ?? model.summary?.agentId ?? "", size: 18)
        Text("\(Text(verbatim: model.agentName).fontWeight(.semibold)) asks you to pick")
          .threadFont(14, relativeTo: .subheadline)
          .foregroundStyle(Palette.ink2)
          .lineLimit(1)
        Spacer(minLength: 4)
        Text("\(ordered.count) options")
          .threadFont(12.5, relativeTo: .caption)
          .foregroundStyle(Palette.ink3)
          .fixedSize()
      }

      if !entry.title.isEmpty {
        Text(verbatim: entry.title)
          .threadFont(16, .semibold, relativeTo: .callout)
          .foregroundStyle(Palette.ink)
          .fixedSize(horizontal: false, vertical: true)
      }

      if let prompt = entry.prompt, !prompt.isEmpty {
        Text(verbatim: prompt)
          .threadFont(14, relativeTo: .subheadline)
          .foregroundStyle(Palette.ink2)
          .fixedSize(horizontal: false, vertical: true)
      }

      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          ForEach(Array(ordered.enumerated()), id: \.element.id) { idx, option in
            let selected = option.id == selectedOptionId
            let letter = entry.optionLetter(for: option.id)
            let fallback = entry.fallbackImage(for: option, at: idx)
            Button {
              model.requestDrafts.decisionSelection[entry.id] = option.id
            } label: {
              VStack(alignment: .leading, spacing: 5) {
                DecisionPreviewView(
                  option: option, letter: letter, sessionId: model.id, host: model.host, fallbackImage: fallback
                )
                .frame(width: 112, height: 74)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                  RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Palette.control : Palette.line, lineWidth: selected ? 2 : 0.5)
                )

                HStack(spacing: 4) {
                  if option.isCurrent {
                    Text("Current")
                      .fontWeight(.semibold)
                      .foregroundStyle(Palette.ink)
                  } else {
                    if let letter {
                      Text(verbatim: letter)
                        .fontWeight(.semibold)
                        .foregroundStyle(selected ? Palette.control : Palette.ink)
                    }
                    Text(verbatim: option.label)
                      .foregroundStyle(Palette.ink2)
                  }
                }
                .font(Typography.scaled(12, relativeTo: .caption))
                .lineLimit(1)
                .frame(width: 112, alignment: .leading)
              }
            }
            .buttonStyle(.plain)
          }
        }
      }

      Button {
        comparing = true
      } label: {
        HStack(spacing: 6) {
          Image(icon: .expand).font(Typography.icon(14))
          Text("Enlarge to compare")
        }
        .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
        .foregroundStyle(Palette.primaryInk)
      }
      .buttonStyle(.plain)

      if !answersInDock || !entry.blocking {
        DecisionInlineActions(entry: entry, model: model)
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .requestCard()
    .waitingCard(true)
    .sheet(isPresented: $comparing) {
      DecisionCompareSheet(entry: entry, model: model)
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text("Decision request"))
  }
}

/// Inline fallback buttons used only when `answersInDock` is false (e.g. inside sub-agents).
private struct DecisionInlineActions: View {
  let entry: DecisionEntry
  let model: SessionModel

  var body: some View {
    let ordered = entry.orderedOptions
    let selectedId = model.requestDrafts.decisionOption(for: entry)
    let selectedOption = ordered.first { $0.id == selectedId } ?? ordered.first
    let pickLabel = selectedOption.map { entry.shortLabel(for: $0) } ?? ""
    HStack(spacing: 8) {
      Button("None of these") {
        model.answerer.decision(entry.id, kind: .none, optionId: nil, note: nil)
      }
      .buttonStyle(.secondary(.small, fill: true))

      Button("Pick \(pickLabel) and go") {
        model.answerer.decision(entry.id, kind: .pick, optionId: selectedOption?.id, note: nil)
      }
      .buttonStyle(.primary(.small, fill: true))
      .disabled(selectedOption == nil)
    }
    .disabled(!model.host.state.isConnected)
    .padding(.top, 2)
  }
}

// MARK: - Bottom Dock (`g5-requests/decision.html`)

/// Bottom dock for a waiting visual decision request: radio list (`Current` first, `Recommended`
/// pill, blue `then` note on the selected option), optional note field, `Pick <Label> and go`,
/// `None of these`, and `Ask for another version`, plus `Compare` opening `DecisionCompareSheet`.
struct DecisionDock: View {
  let entry: DecisionEntry
  let model: SessionModel
  var replyInstead: (() -> Void)? = nil

  @State private var comparing = false
  @State private var answered = 0
  @FocusState private var noteFocused: Bool

  private var ordered: [DecisionOption] { entry.orderedOptions }

  private var selectedOptionId: String {
    model.requestDrafts.decisionOption(for: entry)
  }

  private var selectedOption: DecisionOption? {
    ordered.first { $0.id == selectedOptionId } ?? ordered.first
  }

  private var noteBinding: Binding<String> {
    Binding(
      get: { model.requestDrafts.decisionNotes[entry.id] ?? "" },
      set: { model.requestDrafts.decisionNotes[entry.id] = $0 }
    )
  }

  var body: some View {
    AnswerDock(waiting: true) {
      DockHead(icon: .shapes) {
        Text("Pick an option")
          .fontWeight(.medium)
          .foregroundStyle(Palette.ink)
      } trail: {
        HStack(spacing: 8) {
          Button {
            comparing = true
          } label: {
            HStack(spacing: 4) {
              Image(icon: .expand).font(Typography.icon(13))
              Text("Compare")
            }
            .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
            .foregroundStyle(Palette.primaryInk)
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(Palette.primaryBg, in: Capsule())
          }
          .buttonStyle(.plain)

          if let replyInstead {
            Button(action: replyInstead) {
              Image(icon: .keyboard)
                .font(Typography.icon(16))
                .foregroundStyle(Palette.ink2)
                .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Reply instead")
          }
        }
      }
    } content: {
      DockScroll {
        VStack(alignment: .leading, spacing: 6) {
          ForEach(Array(ordered.enumerated()), id: \.element.id) { idx, option in
            DecisionOptionRow(
              option: option,
              letter: entry.optionLetter(for: option.id),
              selected: option.id == selectedOptionId,
              sessionId: model.id,
              host: model.host,
              fallbackImage: entry.fallbackImage(for: option, at: idx)
            ) {
              model.requestDrafts.decisionSelection[entry.id] = option.id
            }
          }

          TextField("Anything else? (optional) It goes with your choice…", text: noteBinding, axis: .vertical)
            .lineLimit(1...3)
            .font(Typography.scaled(14, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink)
            .focused($noteFocused)
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(noteFocused ? Palette.control : Palette.lineSubtle, lineWidth: noteFocused ? 1.2 : 0.5)
            )
            .padding(.top, 4)
        }
      }
    } actions: {
      let pickLabel = selectedOption.map { entry.shortLabel(for: $0) } ?? ""
      DockActions {
        Button {
          submit(kind: .pick, optionId: selectedOption?.id)
        } label: {
          Label {
            Text("Pick \(pickLabel) and go")
          } icon: {
            Image(icon: .check)
          }
        }
        .buttonStyle(.dock(.primary))
        .tint(Palette.primaryInk)
        .disabled(selectedOption == nil)
      } others: {
        Button {
          submit(kind: .none, optionId: nil)
        } label: {
          Label {
            Text("None of these")
          } icon: {
            Image(icon: .close).foregroundStyle(Palette.dangerStrong)
          }
        }
        .buttonStyle(.dock(.secondary))
        .tint(Palette.ink)

        Button {
          let trimmed = noteBinding.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
          if trimmed.isEmpty {
            noteFocused = true
          } else {
            submit(kind: .revise, optionId: selectedOption?.id)
          }
        } label: {
          Label {
            Text("Ask for another version")
          } icon: {
            Image(icon: .edit).foregroundStyle(Palette.ink2)
          }
        }
        .buttonStyle(.dock(.secondary))
        .tint(Palette.ink)
      }
    }
    .disabled(!model.host.state.isConnected)
    .sensoryFeedback(.success, trigger: answered)
    .sheet(isPresented: $comparing) {
      DecisionCompareSheet(entry: entry, model: model)
    }
  }

  private func submit(kind: DecisionAnswerKind, optionId: String?) {
    noteFocused = false
    answered += 1
    let note = noteBinding.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
    model.answerer.decision(entry.id, kind: kind, optionId: optionId, note: note.isEmpty ? nil : note)
  }
}

/// Shared selectable option row used in both `DecisionDock` and `DecisionCompareSheet`.
private struct DecisionOptionRow: View {
  let option: DecisionOption
  let letter: String?
  let selected: Bool
  let sessionId: String
  let host: HostModel
  var fallbackImage: DecisionFallbackImage? = nil
  let select: () -> Void

  private var heading: String {
    if option.isCurrent { return option.label.isEmpty ? String(localized: "Current") : option.label }
    if let letter { return "\(letter) · \(option.label)" }
    return option.label
  }

  var body: some View {
    Button(action: select) {
      HStack(alignment: .top, spacing: 10) {
        ChoiceMark(multi: false, on: selected)
          .padding(.top, 4)

        DecisionPreviewView(
          option: option, letter: letter, sessionId: sessionId, host: host,
          fallbackImage: fallbackImage, compact: true
        )
        .frame(width: 34, height: 26)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .strokeBorder(Palette.lineSubtle, lineWidth: 0.5)
        )
        .padding(.top, 1)

        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(verbatim: heading)
              .font(Typography.scaled(14.5, .semibold, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            if option.recommended == true {
              Pill(Text("Recommended"), tone: .blue)
            }
          }

          if !option.summary.isEmpty {
            Text(verbatim: option.summary)
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(Palette.ink2)
              .fixedSize(horizontal: false, vertical: true)
          }

          if selected, let thenText = option.then, !thenText.isEmpty {
            Text(verbatim: thenText)
              .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
              .foregroundStyle(Palette.primaryInk)
              .fixedSize(horizontal: false, vertical: true)
              .padding(.top, 2)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .background(
        selected ? Palette.primaryBg.opacity(0.55) : Palette.card,
        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .strokeBorder(selected ? Palette.control.opacity(0.6) : Palette.lineSubtle, lineWidth: selected ? 1 : 0.5)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

// MARK: - Enlarge to Compare Sheet (`g5-requests/decision-compare.html`)

/// Full-screen comparison sheet supporting `Swipe`, `Side by side`, and `Flip` modes, option pair
/// selector, `Open in artifact`, and direct `Pick <Label> and go` confirmation.
struct DecisionCompareSheet: View {
  let entry: DecisionEntry
  let model: SessionModel

  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss

  @State private var mode: DecisionCompareMode
  @State private var leftId: String
  @State private var rightId: String
  @State private var splitRatio: CGFloat = 0.5
  @State private var showingRightInFlip = true

  init(entry: DecisionEntry, model: SessionModel) {
    self.entry = entry
    self.model = model
    let ordered = entry.orderedOptions
    let selected = model.requestDrafts.decisionOption(for: entry)
    let first = ordered.first?.id ?? ""
    let second =
      ordered.first(where: { $0.id == selected && $0.id != first })?.id
      ?? ordered.dropFirst().first?.id
      ?? first
    _mode = State(initialValue: entry.compare)
    _leftId = State(initialValue: first)
    _rightId = State(initialValue: second)
  }

  private var ordered: [DecisionOption] { entry.orderedOptions }

  private var selectedOptionId: String {
    model.requestDrafts.decisionOption(for: entry)
  }

  private var selectedOption: DecisionOption? {
    ordered.first { $0.id == selectedOptionId } ?? ordered.first
  }

  private var leftOption: DecisionOption? {
    ordered.first { $0.id == leftId } ?? ordered.first
  }

  private var rightOption: DecisionOption? {
    ordered.first { $0.id == rightId } ?? ordered.dropFirst().first ?? ordered.first
  }

  private var artifactTarget: (artifactId: String, version: Int?)? {
    entry.artifactPreview(preferredOptionId: selectedOption?.id)
  }

  private func pairLabel(_ option: DecisionOption) -> String {
    if option.isCurrent { return option.label.isEmpty ? String(localized: "Current") : option.label }
    return entry.optionLetter(for: option.id) ?? option.label
  }

  private func fullTag(_ option: DecisionOption) -> String {
    if option.isCurrent { return option.label.isEmpty ? String(localized: "Current") : option.label }
    if let letter = entry.optionLetter(for: option.id) { return "\(letter) · \(option.label)" }
    return option.label
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      // Sheet header
      HStack(spacing: 10) {
        VStack(alignment: .leading, spacing: 1) {
          Text("Compare")
            .font(Typography.navTitle)
            .foregroundStyle(Palette.ink)
          if !entry.title.isEmpty {
            Text(verbatim: entry.title)
              .font(Typography.facts)
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
        }
        Spacer(minLength: 0)
        SheetCloseButton()
      }
      .padding(.leading, 20)
      .padding(.trailing, 16)
      .padding(.top, 18)
      .padding(.bottom, 10)

      // Mode selector + pair picker
      HStack(spacing: 10) {
        Segmented(selection: $mode, options: DecisionCompareMode.allCases, small: true) { item in
          switch item {
          case .swipe: Text("Swipe")
          case .side: Text("Side by side")
          case .flip: Text("Flip")
          }
        }

        if ordered.count >= 2, let leftOption, let rightOption {
          Menu {
            ForEach(allPairs, id: \.id) { pair in
              Button {
                leftId = pair.left.id
                rightId = pair.right.id
              } label: {
                let text = "\(pairLabel(pair.left)) → \(pairLabel(pair.right))"
                if pair.left.id == leftId && pair.right.id == rightId {
                  Label(text, image: .check)
                } else {
                  Text(verbatim: text)
                }
              }
            }
          } label: {
            HStack(spacing: 4) {
              Text(verbatim: pairLabel(leftOption))
              Image(icon: .arrowRight).font(Typography.icon(11))
              Text(verbatim: pairLabel(rightOption))
              Image(icon: .chevronDown).font(Typography.icon(11)).foregroundStyle(Palette.ink3)
            }
            .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(Palette.subtle, in: Capsule())
          }
          .menuOrder(.fixed)
          .fixedSize()
        }
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 12)

      // Comparison stage
      comparisonStage
        .frame(height: 240)
        .padding(.horizontal, 16)

      // Option list below stage
      ScrollView {
        VStack(spacing: 6) {
          ForEach(Array(ordered.enumerated()), id: \.element.id) { idx, option in
            DecisionOptionRow(
              option: option,
              letter: entry.optionLetter(for: option.id),
              selected: option.id == selectedOptionId,
              sessionId: model.id,
              host: model.host,
              fallbackImage: entry.fallbackImage(for: option, at: idx)
            ) {
              model.requestDrafts.decisionSelection[entry.id] = option.id
              if option.id != leftId { rightId = option.id }
            }
          }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
      }

      // Footer: Open in artifact + Pick <Label> and go
      HStack(spacing: 12) {
        if let target = artifactTarget {
          Button {
            dismiss()
            app.open(.artifact(hostId: model.host.id, id: target.artifactId, sheet: nil))
          } label: {
            HStack(spacing: 5) {
              Image(icon: .external).font(Typography.icon(14))
              Text("Open in artifact")
            }
            .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
            .foregroundStyle(Palette.primaryInk)
          }
          .buttonStyle(.plain)
        }

        Spacer(minLength: 8)

        if let selectedOption {
          Button {
            let note = (model.requestDrafts.decisionNotes[entry.id] ?? "")
              .trimmingCharacters(in: .whitespacesAndNewlines)
            model.answerer.decision(
              entry.id, kind: .pick, optionId: selectedOption.id, note: note.isEmpty ? nil : note)
            dismiss()
          } label: {
            Label {
              Text("Pick \(entry.shortLabel(for: selectedOption)) and go")
            } icon: {
              Image(icon: .check)
            }
          }
          .buttonStyle(.primary(.large))
          .disabled(!model.host.state.isConnected)
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
    }
    .background(Palette.app)
    .presentationDetents([.large])
    .presentationDragIndicator(.visible)
  }

  private struct Pair: Identifiable {
    let left: DecisionOption
    let right: DecisionOption
    var id: String { "\(left.id):\(right.id)" }
  }

  private var allPairs: [Pair] {
    var out: [Pair] = []
    for i in ordered.indices {
      for j in ordered.indices where j > i {
        out.append(Pair(left: ordered[i], right: ordered[j]))
      }
    }
    return out
  }

  @ViewBuilder
  private var comparisonStage: some View {
    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    if let leftOption, let rightOption {
      switch mode {
      case .swipe:
        GeometryReader { geo in
          let w = max(1, geo.size.width)
          let h = max(1, geo.size.height)
          let splitX = w * splitRatio
          ZStack {
            // Right option full background
            DecisionPreviewView(
              option: rightOption, letter: entry.optionLetter(for: rightOption.id),
              sessionId: model.id, host: model.host
            )
            .frame(width: w, height: h)

            // Left option clipped to [0, splitX]
            DecisionPreviewView(
              option: leftOption, letter: entry.optionLetter(for: leftOption.id),
              sessionId: model.id, host: model.host
            )
            .frame(width: w, height: h)
            .mask(alignment: .leading) {
              Rectangle().frame(width: splitX)
            }

            // Vertical divider + knob
            Rectangle()
              .fill(Color.white.opacity(0.95))
              .frame(width: 2, height: h)
              .shadow(color: .black.opacity(0.25), radius: 2)
              .position(x: splitX, y: h / 2)

            Circle()
              .fill(Palette.card)
              .frame(width: 30, height: 30)
              .overlay {
                Image(icon: .upDown)
                  .font(Typography.icon(13, .semibold))
                  .foregroundStyle(Palette.ink)
                  .rotationEffect(.degrees(90))
              }
              .shadow(color: .black.opacity(0.2), radius: 4, y: 1)
              .position(x: splitX, y: h / 2)

            // Corner tags
            VStack {
              Spacer()
              HStack {
                stageBadge(fullTag(leftOption))
                Spacer()
                stageBadge(fullTag(rightOption))
              }
              .padding(10)
            }
          }
          .contentShape(Rectangle())
          .gesture(
            DragGesture(minimumDistance: 0).onChanged { value in
              splitRatio = min(0.92, max(0.08, value.location.x / w))
            }
          )
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))

      case .side:
        HStack(spacing: 8) {
          sidePane(leftOption)
          sidePane(rightOption)
        }

      case .flip:
        let active = showingRightInFlip ? rightOption : leftOption
        let other = showingRightInFlip ? leftOption : rightOption
        Button {
          withAnimation(.easeInOut(duration: 0.16)) { showingRightInFlip.toggle() }
        } label: {
          ZStack {
            DecisionPreviewView(
              option: active, letter: entry.optionLetter(for: active.id),
              sessionId: model.id, host: model.host
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack {
              Spacer()
              HStack {
                stageBadge(fullTag(active))
                Spacer()
                stageBadge(String(localized: "Tap to flip to \(pairLabel(other))"))
              }
              .padding(10)
            }
          }
          .clipShape(shape)
          .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
      }
    }
  }

  private func sidePane(_ option: DecisionOption) -> some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    return ZStack(alignment: .bottomLeading) {
      DecisionPreviewView(
        option: option, letter: entry.optionLetter(for: option.id),
        sessionId: model.id, host: model.host
      )
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      stageBadge(fullTag(option))
        .padding(8)
    }
    .clipShape(shape)
    .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
  }

  private func stageBadge(_ text: String) -> some View {
    Text(verbatim: text)
      .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
      .foregroundStyle(Palette.ink)
      .lineLimit(1)
      .padding(.horizontal, 8)
      .padding(.vertical, 4)
      .background(.ultraThinMaterial, in: Capsule())
      .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 0.5))
  }
}

// MARK: - Answered Done Line (`g5-requests/answered.html`)

/// Single-line settled record for an answered, withdrawn, or expired visual decision entry:
/// `"Picked A · Branch badge"` with optional Undo during the grace window.
struct DecisionDoneLine: View {
  let entry: DecisionEntry
  let model: SessionModel

  @State private var undoing = false

  private var pickedOption: DecisionOption? {
    guard let id = entry.answer?.optionId else { return nil }
    return entry.options.first { $0.id == id }
  }

  private var mark: AnsweredMark {
    switch entry.status {
    case .answered:
      switch entry.answer?.kind {
      case .pick?: return .ok
      case .revise?: return .quiet(.edit)
      case .none?: return .no
      case nil: return .ok
      }
    case .expired:
      return .quiet(.clock)
    case .withdrawn:
      return .quiet(.minusCircle)
    case .waiting:
      return .quiet(.clock)
    }
  }

  private var answerTitle: String {
    switch entry.status {
    case .answered:
      switch entry.answer?.kind {
      case .pick?:
        if let opt = pickedOption {
          return String(localized: "Picked \(entry.shortLabel(for: opt))")
        }
        if let label = entry.answer?.optionLabel, !label.isEmpty {
          return String(localized: "Picked \(label)")
        }
        return String(localized: "Picked an option")
      case .revise?:
        return String(localized: "Asked for another version")
      case .none?:
        return String(localized: "None of these")
      case nil:
        return String(localized: "Answered")
      }
    case .expired:
      return String(localized: "Decision expired")
    case .withdrawn:
      return String(localized: "Decision withdrawn")
    case .waiting:
      return String(localized: "Waiting for your choice")
    }
  }

  private var subject: String? {
    if entry.status == .answered, entry.answer?.kind == .pick, let opt = pickedOption {
      if !opt.isCurrent && !opt.label.isEmpty { return opt.label }
      if !opt.summary.isEmpty { return opt.summary }
    }
    if let note = entry.answer?.note, !note.isEmpty { return note }
    if !entry.title.isEmpty { return entry.title }
    return nil
  }

  private var deviceName: String? {
    guard let dev = entry.answer?.device, let name = dev.name, !name.isEmpty,
      name != model.host.deviceName
    else { return nil }
    return name
  }

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { context in
      let nowMs = context.date.timeIntervalSince1970 * 1000
      let canUndo = entry.canUndo(nowMs: nowMs)
      DoneLine(
        mark: mark,
        answer: answerTitle,
        device: deviceName,
        subjectText: subject.map { Text(verbatim: $0) }
      ) {
        if canUndo {
          LineButton(title: Text("Undo"), busy: undoing) {
            undoing = true
            Task {
              defer { undoing = false }
              _ = try? await model.host.client.undoDecision(model.id, entryId: entry.id)
            }
          }
          .disabled(!model.host.state.isConnected)
        }
      }
    }
  }
}
