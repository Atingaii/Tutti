import KettuKit
import SwiftUI

/// The confirmation before a rate-limit reset is spent: what goes back to 0%, which credit goes,
/// the soonest to run out first, and Use reset. A failed spend says why and can be tried again
/// with the same request, so the host never spends two.
struct UsageResetSheet: View {
  let card: PlanCard
  let title: String
  /// Says what the spend did once it worked.
  let done: (String) -> Void
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var chosen: String?
  /// One per credit chosen, kept across tries.
  @State private var requestId = UUID()
  @State private var spending = false
  @State private var failure: String?
  @State private var height: CGFloat = 420

  private var resets: AccountResets? { card.resets }
  private var credits: [PlanResets.Credit] { resets?.each ?? [] }
  private var host: HostModel? { resets.flatMap { app.host($0.hostId) } }

  var body: some View {
    let now = Date.now.timeIntervalSince1970 * 1000
    VStack(alignment: .leading, spacing: 0) {
      SheetHeader(title: Text("Use a rate-limit reset"), note: Text(verbatim: accountLine))
      VStack(alignment: .leading, spacing: 0) {
        lead(now: now)
          .padding(.horizontal, 6)
          .padding(.top, 2)
        Text("Which reset")
          .font(Typography.scaled(13, .medium, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .padding(.horizontal, 6)
          .padding(.top, 14)
          .padding(.bottom, 6)
          .accessibilityAddTraits(.isHeader)
        VStack(spacing: 0) {
          ForEach(Array(credits.enumerated()), id: \.element.id) { index, credit in
            row(credit, soonest: index == 0, first: index == 0, now: now)
          }
        }
        .raised(.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        if let failure {
          Text(verbatim: failure)
            .font(Typography.scaled(13, relativeTo: .footnote))
            .foregroundStyle(Palette.dangerStrong)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 6)
            .padding(.top, 10)
        }
      }
      .padding(.horizontal, 16)
      SheetFooter {
        Button("Cancel") { dismiss() }
          .buttonStyle(.secondary(.large, fill: true))
        Button {
          Task { await spend() }
        } label: {
          if spending {
            ProgressView().controlSize(.small)
          } else {
            Label {
              Text(failure == nil ? "Use reset" : "Try again")
            } icon: {
              Image(icon: .repeat)
            }
          }
        }
        .buttonStyle(.primary(.large, fill: true))
        .disabled(spending || chosen == nil || host?.state.isConnected != true)
      }
      .padding(.top, 6)
    }
    .fixedSize(horizontal: false, vertical: true)
    .onGeometryChange(for: CGFloat.self) {
      GeometrySafety.nonNegativeFinite($0.size.height)
    } action: { measured in
      guard measured > 0, GeometrySafety.valueChangedMeaningfully(from: height, to: measured) else { return }
      height = measured
    }
    .presentationDetents([.height(GeometrySafety.detentHeight(height, fallback: 420))])
    .kettuSheet()
    .interactiveDismissDisabled(spending)
    .onAppear { chosen = chosen ?? credits.first?.id }
    #if DEBUG
      .task {
        // The gallery's frames of a spend that failed, and of one that worked.
        guard UsageGallery.isOn, ["reset-failed", "reset-done"].contains(UsageGallery.stage) else { return }
        try? await Task.sleep(for: .seconds(1))
        await spend()
      }
    #endif
  }

  private var agentTitle: String {
    resets.flatMap { app.host($0.hostId)?.harnessName($0.agentId) } ?? title
  }

  /// "Codex", the agent the account is signed in to, with the account's email.
  private var accountLine: String {
    let harness = resets.flatMap { app.host($0.hostId)?.harnessName($0.agentId) }
    return [harness, card.email].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
  }

  /// What starts over: each window at its share, the fullest first.
  private func lead(now: Double) -> some View {
    let windows = card.limits.cardWindows(now: now).sorted { $0.percent > $1.percent }
    let names = windows.map { window in
      let name = window.limit.windowName
      let lower = name.prefix(1).lowercased() + name.dropFirst()
      return String(localized: "\(lower) at \(UsageFormat.wholePercent(Double(window.percent)))")
    }
    let list =
      (try? AttributedString(markdown: names.map { "**\($0)**" }.formatted(.list(type: .and))))
      ?? AttributedString(names.formatted(.list(type: .and)))
    let agent = agentTitle
    return Group {
      if names.isEmpty {
        Text("\(agent)’s usage windows start over now. This can’t be undone.")
      } else {
        Text("\(agent)’s usage windows start over now: \(Text(list)) go back to 0%. This can’t be undone.")
      }
    }
    .font(Typography.scaled(15, relativeTo: .subheadline))
    .foregroundStyle(Palette.ink2)
    .lineSpacing(3)
    .fixedSize(horizontal: false, vertical: true)
  }

  private func row(_ credit: PlanResets.Credit, soonest: Bool, first: Bool, now: Double) -> some View {
    let on = chosen == credit.id
    return Button {
      guard chosen != credit.id else { return }
      chosen = credit.id
      requestId = UUID()
      failure = nil
    } label: {
      HStack(spacing: 11) {
        Circle()
          .fill(on ? Palette.control : .clear)
          .strokeBorder(on ? .clear : Palette.lineStrong, lineWidth: 1.5)
          .overlay { if on { Circle().fill(.white).frame(width: 8, height: 8) } }
          .frame(width: 20, height: 20)
        VStack(alignment: .leading, spacing: 1) {
          if let until = credit.until {
            Text("Expires \(UsageFormat.monthDayTime(until))")
          } else {
            Text("Doesn't expire")
          }
          Group {
            if let until = credit.until {
              soonest
                ? Text("Soonest · in \(UsageFormat.daysLeft(until - now))")
                : Text("in \(UsageFormat.daysLeft(until - now))")
            } else if soonest {
              Text("Soonest")
            }
          }
          .font(Typography.scaled(12.5, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
        }
        .font(Typography.scaled(15.5, relativeTo: .callout))
        .foregroundStyle(Palette.ink)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 7)
      .frame(minHeight: 44)
      .contentShape(Rectangle())
      .overlay(alignment: .top) {
        if !first { Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 46) }
      }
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
      let code = try await host.client.spendReset(resets.agentId, creditId: chosen, requestId: requestId)
      switch code {
      case .reset:
        _ = try? await host.client.refreshLimits(resets.agentId)
        done(String(localized: "Reset used: the usage windows of \(agentTitle) started again."))
        dismiss()
      case .nothingToReset: failure = String(localized: "\(agentTitle) had nothing to reset.")
      case .noCredit: failure = String(localized: "That reset is no longer available.")
      case .alreadyRedeemed: failure = String(localized: "That reset was already used.")
      case .other: failure = String(localized: "The reset was not used.")
      }
    } catch {
      failure = String(localized: "Couldn't use the reset: \(error.localizedDescription)")
    }
  }
}
