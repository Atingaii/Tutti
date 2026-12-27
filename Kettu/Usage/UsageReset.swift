import KettuKit
import SwiftUI

/// The confirmation before a reset is spent: which one goes, the first to run out chosen. A spend
/// that failed says why and is tried again with the same request, so a computer never spends two.
struct UsageResetDrawer: View {
  let card: QuotaCard
  /// Says what the spend did once it worked.
  let done: (String) -> Void
  @Environment(AppModel.self) private var app
  @Environment(\.putAway) private var putAway
  @State private var chosen: String?
  /// One per credit chosen, kept across tries.
  @State private var requestId = UUID()
  @State private var spending = false
  @State private var failure: String?
  /// The account's mark, drawn to stand in the sentence.
  @State private var mark: Image?
  @Environment(\.displayScale) private var displayScale
  @Environment(\.colorScheme) private var scheme

  private var resets: AccountResets? { card.card.resets }
  private var credits: [PlanResets.Credit] { resets?.each ?? [] }
  private var host: HostModel? { resets.flatMap { app.host($0.hostId) } }

  var body: some View {
    VStack(spacing: 0) {
      UsageDrawerHead(title: Text("Use a reset?")) { EmptyView() }
      VStack(alignment: .leading, spacing: 0) {
        Text("The usage windows for \(who) restart immediately.")
          .font(Typography.scaled(15.5, relativeTo: .callout)).lineSpacing(3).foregroundStyle(Palette.ink2)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 4).padding(.bottom, 14)
        VStack(spacing: 0) {
          ForEach(Array(credits.enumerated()), id: \.element.id) { index, credit in row(credit, index) }
        }
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        if let failure {
          Text(verbatim: failure).font(Typography.scaled(13.5, relativeTo: .footnote)).foregroundStyle(Palette.usageBad)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4).padding(.top, 10)
        }
        Button {
          Task { await spend() }
        } label: {
          (failure == nil ? Text("Use this reset") : Text("Try again"))
            .font(Typography.scaled(17, .medium, relativeTo: .headline)).foregroundStyle(Palette.primaryInk)
            .opacity(spending ? 0 : 1)
            .overlay { if spending { ProgressView() } }
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Palette.control.opacity(0.18), in: Capsule())
        }
        .buttonStyle(PressScale(scale: 0.98))
        .disabled(spending || chosen == nil || host?.state.isConnected != true)
        .padding(.top, 16)
        (host?.state.isConnected == true
          ? Text("A used reset can’t be taken back.") : Text("The computer is offline, so none can be used now."))
          .font(Typography.scaled(13.5, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
          .multilineTextAlignment(.center)
          .frame(maxWidth: .infinity)
          .padding(.top, 12).padding(.bottom, 14)
      }
      .padding(.horizontal, 16)
    }
    .drawerHeight(.fit)
    .onAppear { chosen = chosen ?? credits.first?.id }
    .task(id: scheme) {
      let drawing = ImageRenderer(
        content: AgentMark(card.card.agentId, size: 17).environment(\.colorScheme, scheme))
      drawing.scale = displayScale
      mark = drawing.uiImage.map(Image.init(uiImage:))
    }
    .sensoryFeedback(.selection, trigger: chosen)
  }

  private var who: Text {
    let name = Text(verbatim: card.name).fontWeight(.semibold).foregroundStyle(Palette.ink)
    return mark.map { Text("\(Text($0).baselineOffset(-2.5)) \(name)") } ?? name
  }

  private func row(_ credit: PlanResets.Credit, _ index: Int) -> some View {
    let on = chosen == credit.id
    return Button {
      guard chosen != credit.id else { return }
      chosen = credit.id
      requestId = UUID()
      failure = nil
    } label: {
      HStack(spacing: 12) {
        Circle().fill(on ? Palette.control : .clear)
          .strokeBorder(on ? .clear : Palette.lineStrong, lineWidth: 1.5)
          .overlay { if on { Circle().fill(.white).frame(width: 8, height: 8) } }
          .frame(width: 20, height: 20)
        VStack(alignment: .leading, spacing: 0) {
          (credit.until.map { Text("Expires \(UsageFormat.monthDayTime($0))") } ?? Text("Doesn’t expire"))
            .font(Typography.scaled(16, .medium, relativeTo: .callout)).tracking(-0.24).foregroundStyle(Palette.ink)
          if index == 0, credits.count > 1 {
            Text("Runs out first").font(Typography.facts).foregroundStyle(Palette.ink3)
          }
        }
        .monospacedDigit()
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 16).padding(.vertical, 7)
      .frame(minHeight: 56)
      .overlay(alignment: .top) { if index > 0 { Rectangle().fill(Palette.line).frame(height: 0.5) } }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(spending)
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  private func spend() async {
    guard let resets, let host, let chosen else { return }
    spending = true
    defer { spending = false }
    do {
      switch try await host.client.spendReset(resets.agentId, creditId: chosen, requestId: requestId) {
      case .reset:
        _ = try? await host.client.refreshLimits(resets.agentId, force: true)
        done(String(localized: "Reset used: \(card.name)’s windows started again."))
        putAway()
      case .nothingToReset: failure = String(localized: "\(card.name) had nothing to reset.")
      case .noCredit: failure = String(localized: "That reset is no longer available.")
      case .alreadyRedeemed: failure = String(localized: "That reset was already used.")
      case .other: failure = String(localized: "The reset was not used.")
      }
    } catch {
      failure = String(localized: "Couldn't use the reset: \(error.localizedDescription)")
    }
  }
}
