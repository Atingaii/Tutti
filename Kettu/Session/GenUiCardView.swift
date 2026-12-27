import KettuKit
import SwiftUI
import UIKit

/// Native SwiftUI presentation shell for an in-session Generative Interactive UI (GenUI) card.
/// Strictly adheres to Style A: pure neutral card surface (`Palette.card`), `0.5pt` neutral
/// hairline border, zero left accent stripe, quiet `7pt` fox-orange breathing dot while waiting,
/// and a compact recessed gray summary bar once submitted or dismissed.
struct GenUiCardView: View {
  let entry: GenUiEntry
  let model: SessionModel

  @Environment(\.openInPlace) private var openInPlace
  @Environment(AppModel.self) private var app
  @State private var draftState: GenUiState
  @State private var busy = false
  @State private var errorMessage: String?
  @State private var expanded = false
  @State private var promotedArtifactId: String?
  @State private var promoting = false
  @State private var saveTask: Task<Void, Never>?

  init(entry: GenUiEntry, model: SessionModel) {
    self.entry = entry
    self.model = model
    _draftState = State(initialValue: entry.state)
  }

  private var readOnly: Bool { entry.isSettled }
  private var isWaiting: Bool { entry.status == .waiting }
  private var connected: Bool { model.host.state.isConnected }
  private var effectiveArtifactId: String? { promotedArtifactId ?? entry.artifactId }

  private var canReset: Bool {
    guard !readOnly, let initial = entry.initialState else { return false }
    return draftState != initial
  }

  private var renderContext: GenUiRenderContext {
    GenUiRenderContext(
      state: draftState,
      readOnly: readOnly || !connected,
      busy: busy,
      onChange: { key, value in handleFieldChange(key: key, value: value) },
      onButton: { button in handleButton(button) }
    )
  }

  var body: some View {
    Group {
      if entry.isSettled {
        settledBar
      } else {
        activeCard
      }
    }
    .onChange(of: entry.state) { _, nextRemote in
      // Sync local state when the agent updates the card in place via `render_ui(id, patchState)`.
      if draftState != nextRemote {
        draftState = nextRemote
      }
    }
    .onDisappear {
      saveTask?.cancel()
      saveTask = nil
    }
  }

  // MARK: - Settled Compact Recessed Gray Summary Bar

  private var settledBar: some View {
    let isSubmitted = entry.status == .submitted
    let summaryText: String =
      if isSubmitted {
        entry.submission?.summary
          ?? entry.submission?.label
          ?? entry.submission?.action
          ?? String(localized: "Submitted")
      } else {
        String(localized: "Dismissed")
      }
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

    return VStack(alignment: .leading, spacing: 0) {
      Button {
        openInPlace { expanded.toggle() }
      } label: {
        HStack(spacing: 8) {
          Image(icon: isSubmitted ? .checkCircle : .xCircle)
            .font(Typography.icon(15))
            .foregroundStyle(isSubmitted ? Palette.ok : Palette.ink3)
            .accessibilityHidden(true)
          Text(verbatim: entry.title)
            .threadFont(13, .medium, relativeTo: .footnote)
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          Text(verbatim: "·")
            .foregroundStyle(Palette.ink3)
          Text(verbatim: summaryText)
            .threadFont(13, relativeTo: .footnote)
            .foregroundStyle(Palette.ink2)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
          HStack(spacing: 3) {
            Text(expanded ? "Hide" : "Details")
            Image(icon: expanded ? .chevronDown : .chevronRight)
              .font(Typography.icon(11))
          }
          .threadFont(12, relativeTo: .caption)
          .foregroundStyle(Palette.ink3)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityValue(expanded ? Text("Expanded") : Text("Collapsed"))

      if expanded {
        Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
        VStack(alignment: .leading, spacing: 10) {
          if entry.mode == .html, let html = entry.html {
            GenUiHtmlView(
              entryId: entry.id, html: html, state: draftState, readOnly: true, isSettled: entry.isSettled,
              initialHeight: entry.height, onStatePatch: { _ in }, onSubmit: { _, _, _, _, _ in },
              onDismiss: {})
            if let artifactId = effectiveArtifactId {
              Button {
                app.open(.artifact(hostId: model.host.id, id: artifactId, sheet: nil))
              } label: {
                Label("Open artifact", image: .artifacts)
              }
              .buttonStyle(KettuButtonStyle(kind: .secondary, size: .small))
            }
          } else if let spec = entry.spec {
            GenUiNodeListView(nodes: spec.body, ctx: renderContext)
          } else if let fallback = entry.fallbackMarkdown, !fallback.isEmpty {
            Text(verbatim: fallback)
              .threadFont(13, relativeTo: .footnote)
              .foregroundStyle(Palette.ink2)
          }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Palette.card)
      }
    }
    .background(Palette.codeBlock, in: shape)
    .overlay(shape.strokeBorder(Palette.lineSubtle, lineWidth: 0.5))
    .clipShape(shape)
  }

  // MARK: - Style A Active / Waiting Card

  private var activeCard: some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    let footerActions = entry.spec?.footer?.actions ?? []
    let footerSummary: String? = entry.spec?.footer?.summaryTemplate.map {
      GenUiEvaluator.interpolate($0, state: draftState)
    }
    let showFooter = !footerActions.isEmpty || (footerSummary?.isEmpty == false) || isWaiting

    return VStack(alignment: .leading, spacing: 0) {
      // Header
      HStack(alignment: .top, spacing: 10) {
        VStack(alignment: .leading, spacing: 3) {
          Text(verbatim: entry.title)
            .threadFont(15, .semibold, relativeTo: .callout)
            .foregroundStyle(Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
          if let subtitle = entry.spec?.subtitle, !subtitle.isEmpty {
            Text(verbatim: GenUiEvaluator.interpolate(subtitle, state: draftState))
              .threadFont(13, relativeTo: .footnote)
              .foregroundStyle(Palette.ink2)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        HStack(spacing: 8) {
          if isWaiting {
            HStack(spacing: 6) {
              GenUiWaitingDot()
              Text("Waiting for input")
                .threadFont(12, .medium, relativeTo: .caption)
                .foregroundStyle(Palette.att)
                .lineLimit(1)
            }
          }
          if entry.mode == .html {
            promoteButton
          }
          if canReset {
            Button {
              handleReset()
            } label: {
              Image(icon: .rotate)
                .font(Typography.icon(14))
                .foregroundStyle(Palette.iconInk)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(busy || !connected)
            .accessibilityLabel(Text("Reset"))
          }
        }
      }
      .padding(.horizontal, 14)
      .padding(.top, 13)
      .padding(.bottom, 10)

      // Body
      VStack(alignment: .leading, spacing: 11) {
        if entry.mode == .html, let html = entry.html, !html.isEmpty {
          GenUiHtmlView(
            entryId: entry.id,
            html: html,
            state: draftState,
            readOnly: readOnly || !connected,
            isSettled: entry.isSettled,
            initialHeight: entry.height,
            onStatePatch: { patch in handleStatePatch(patch) },
            onSubmit: { action, label, summary, submittedState, payload in
              handleHtmlSubmit(
                action: action, label: label, summary: summary,
                state: submittedState ?? draftState, payload: payload)
            },
            onDismiss: { handleDismiss() }
          )
        } else if let spec = entry.spec {
          GenUiNodeListView(nodes: spec.body, ctx: renderContext)
        } else if let fallback = entry.fallbackMarkdown, !fallback.isEmpty {
          Text(verbatim: fallback)
            .threadFont(13.5, relativeTo: .footnote)
            .foregroundStyle(Palette.ink2)
        }
      }
      .padding(.horizontal, 14)
      .padding(.bottom, 13)

      if let errorMessage, !errorMessage.isEmpty {
        let errShape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Text(verbatim: errorMessage)
          .threadFont(12.5, relativeTo: .caption)
          .foregroundStyle(Palette.danger)
          .padding(.horizontal, 10)
          .padding(.vertical, 8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(Palette.dangerTint, in: errShape)
          .overlay(errShape.strokeBorder(Palette.dangerBorder, lineWidth: 0.5))
          .padding(.horizontal, 14)
          .padding(.bottom, 10)
      }

      if showFooter {
        Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
        HStack(alignment: .center, spacing: 10) {
          if isWaiting {
            Button {
              handleDismiss()
            } label: {
              Text("Dismiss")
            }
            .buttonStyle(KettuButtonStyle(kind: .ghost, size: .small))
            .disabled(busy || !connected)
          } else if let footerSummary, !footerSummary.isEmpty {
            Text(verbatim: footerSummary)
              .threadFont(12.5, relativeTo: .caption)
              .monospacedDigit()
              .foregroundStyle(Palette.ink2)
              .lineLimit(1)
              .truncationMode(.tail)
          }

          Spacer(minLength: 4)

          if isWaiting, let footerSummary, !footerSummary.isEmpty {
            Text(verbatim: footerSummary)
              .threadFont(12.5, relativeTo: .caption)
              .monospacedDigit()
              .foregroundStyle(Palette.ink2)
              .lineLimit(1)
          }

          ForEach(Array(footerActions.enumerated()), id: \.offset) { _, btn in
            GenUiButtonView(button: btn, ctx: renderContext)
          }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Palette.subtle.opacity(0.45))
      }
    }
    .background(Palette.card, in: shape)
    .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
    .clipShape(shape)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(verbatim: entry.title))
  }

  private var promoteButton: some View {
    Button {
      if let artifactId = effectiveArtifactId {
        app.open(.artifact(hostId: model.host.id, id: artifactId, sheet: nil))
      } else {
        handlePromote()
      }
    } label: {
      HStack(spacing: 4) {
        if promoting {
          ProgressView().controlSize(.mini)
        } else {
          Image(icon: effectiveArtifactId != nil ? .external : .artifacts)
            .font(Typography.icon(13))
        }
        Text(effectiveArtifactId != nil ? "Open artifact" : "Save artifact")
          .threadFont(12, .medium, relativeTo: .caption)
          .lineLimit(1)
      }
      .foregroundStyle(Palette.ink2)
      .padding(.horizontal, 8)
      .frame(height: 26)
      .background(Palette.subtle, in: Capsule())
    }
    .buttonStyle(.plain)
    .disabled(promoting || (!connected && effectiveArtifactId == nil))
  }

  // MARK: - Actions & Debounced State Sync

  private func scheduleSave(_ nextState: GenUiState) {
    saveTask?.cancel()
    guard connected else { return }
    saveTask = Task {
      try? await Task.sleep(for: .milliseconds(400))
      guard !Task.isCancelled else { return }
      await model.genUiSaveState(entryId: entry.id, state: nextState)
    }
  }

  private func handleFieldChange(key: String, value: GenUiValue) {
    guard !readOnly, connected else { return }
    errorMessage = nil
    draftState[key] = value
    scheduleSave(draftState)
  }

  private func handleStatePatch(_ patch: GenUiState) {
    guard !readOnly, connected else { return }
    errorMessage = nil
    for (key, value) in patch {
      draftState[key] = value
    }
    scheduleSave(draftState)
  }

  private func handleReset() {
    guard !readOnly, connected else { return }
    let base = entry.initialState ?? entry.state
    draftState = base
    errorMessage = nil
    scheduleSave(base)
  }

  private func handleButton(_ button: GenUiButtonNode) {
    let behavior = button.behavior ?? .submit
    switch behavior {
    case .reset:
      handleReset()
    case .copy:
      let text: String
      if let expr = button.copyExpr {
        text = GenUiEvaluator.evaluate(expr, state: draftState)?.displayString ?? ""
      } else if let copyText = button.copyText {
        text = GenUiEvaluator.interpolate(copyText, state: draftState)
      } else {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        text =
          (try? String(decoding: encoder.encode(JSONValue.object(draftState.jsonObject)), as: UTF8.self))
          ?? "{}"
      }
      UIPasteboard.general.string = text
      model.flash(String(localized: "Copied"))
    case .submit:
      guard !readOnly, !busy, connected else { return }
      saveTask?.cancel()
      saveTask = nil
      busy = true
      errorMessage = nil
      let summarySource = button.summaryTemplate ?? entry.spec?.footer?.summaryTemplate
      let summary = summarySource.map {
        GenUiEvaluator.interpolate($0, state: draftState).trimmingCharacters(in: .whitespacesAndNewlines)
      }
      let label = GenUiEvaluator.interpolate(button.label, state: draftState)
      let stateSnapshot = draftState
      Task {
        defer { busy = false }
        do {
          try await model.genUiSubmit(
            entryId: entry.id,
            action: button.actionId,
            label: label,
            summary: summary?.isEmpty == true ? nil : summary,
            state: stateSnapshot,
            payload: nil)
        } catch {
          errorMessage = model.host.words(for: error) ?? error.localizedDescription
        }
      }
    }
  }

  private func handleHtmlSubmit(
    action: String, label: String?, summary: String?, state: GenUiState, payload: GenUiState?
  ) {
    guard !readOnly, !busy, connected else { return }
    saveTask?.cancel()
    saveTask = nil
    busy = true
    errorMessage = nil
    Task {
      defer { busy = false }
      do {
        try await model.genUiSubmit(
          entryId: entry.id,
          action: action,
          label: label,
          summary: summary,
          state: state,
          payload: payload)
      } catch {
        errorMessage = model.host.words(for: error) ?? error.localizedDescription
      }
    }
  }

  private func handleDismiss() {
    guard !readOnly, !busy, connected else { return }
    saveTask?.cancel()
    saveTask = nil
    busy = true
    errorMessage = nil
    Task {
      defer { busy = false }
      do {
        try await model.genUiDismiss(entryId: entry.id)
      } catch {
        errorMessage = model.host.words(for: error) ?? error.localizedDescription
      }
    }
  }

  private func handlePromote() {
    guard !promoting, connected else { return }
    promoting = true
    errorMessage = nil
    Task {
      defer { promoting = false }
      do {
        let result = try await model.genUiPromote(entryId: entry.id)
        promotedArtifactId = result.artifactId
        app.open(.artifact(hostId: model.host.id, id: result.artifactId, sheet: nil))
      } catch {
        errorMessage = model.host.words(for: error) ?? error.localizedDescription
      }
    }
  }
}

/// Quiet 7pt fox-orange breathing dot for Style A blocking GenUI wait state.
private struct GenUiWaitingDot: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var pulsing = false

  var body: some View {
    Circle()
      .fill(Palette.attDot)
      .frame(width: 7, height: 7)
      .background {
        Circle()
          .fill(Palette.attDot.opacity(pulsing ? 0.08 : 0.22))
          .frame(width: 13, height: 13)
          .scaleEffect(pulsing ? 1.18 : 0.92)
      }
      .frame(width: 13, height: 13)
      .opacity(pulsing ? 0.65 : 1)
      .onAppear {
        guard !reduceMotion else { return }
        withAnimation(.easeInOut(duration: 1.9).repeatForever(autoreverses: true)) {
          pulsing = true
        }
      }
      .accessibilityHidden(true)
  }
}

/// Quiet semantic action line rendered inside user turns in place of raw JSON passive GenUI bubbles.
struct GenUiActionRow: View {
  let notice: GenUiActionNotice
  @Environment(\.openInPlace) private var openInPlace
  @State private var open = false

  private var formattedPayload: String {
    var obj: JSONObject = [
      "action": .string(notice.action),
      "state": .object(notice.state.jsonObject),
    ]
    if let payload = notice.payload {
      obj["payload"] = .object(payload)
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return (try? String(decoding: encoder.encode(JSONValue.object(obj)), as: UTF8.self)) ?? "{}"
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
    VStack(alignment: .trailing, spacing: 6) {
      HStack(spacing: 7) {
        Image(icon: .checkCircle)
          .font(Typography.icon(14))
          .foregroundStyle(Palette.ok)
          .accessibilityHidden(true)
        Text(verbatim: notice.title)
          .threadFont(13, .medium, relativeTo: .footnote)
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Text(verbatim: "·")
          .foregroundStyle(Palette.ink3)
        Text(verbatim: notice.summary)
          .threadFont(13, relativeTo: .footnote)
          .foregroundStyle(Palette.ink2)
          .lineLimit(2)
          .multilineTextAlignment(.leading)
        Button {
          openInPlace { open.toggle() }
        } label: {
          HStack(spacing: 2) {
            Text(open ? "Hide" : "Parameters")
            Image(icon: open ? .chevronDown : .chevronRight)
              .font(Typography.icon(11))
          }
          .threadFont(12, relativeTo: .caption)
          .foregroundStyle(Palette.ink3)
          .padding(.horizontal, 4)
          .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
      }
      .padding(.horizontal, 11)
      .padding(.vertical, 7)
      .background(Palette.codeBlock, in: shape)
      .overlay(shape.strokeBorder(Palette.lineSubtle, lineWidth: 0.5))

      if open {
        let boxShape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        ScrollView(.horizontal, showsIndicators: false) {
          Text(verbatim: formattedPayload)
            .font(Typography.mono(11.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink2)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.codeBlock, in: boxShape)
        .overlay(boxShape.strokeBorder(Palette.lineSubtle, lineWidth: 0.5))
      }
    }
    .frame(maxWidth: .infinity, alignment: .trailing)
  }
}
