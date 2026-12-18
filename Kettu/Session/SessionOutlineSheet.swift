import KettuKit
import SwiftUI
import UIKit

/// Searchable Outline sheet opened from the session title menu (`g3-session/outline.html`):
/// numbered user messages with timestamps, live search filter, tap to jump, long-press to copy prompt.
struct SessionOutlineSheet: View {
  let rows: [OutlineRow]
  let currentEntryId: String?
  let messageTime: (String) -> Double?
  let jump: (OutlineRow) -> Void
  let copiedPrompt: () -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var query = ""

  private var indexedRows: [(number: Int, row: OutlineRow)] {
    let all = rows.enumerated().map { ($0.offset + 1, $0.element) }
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return all }
    let words = trimmed.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
    return all.filter { _, row in
      let haystack = "\(row.text)\n\(row.body ?? "")".lowercased()
      return words.allSatisfy { haystack.contains($0) }
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      searchField
        .padding(.horizontal, 16)
        .padding(.bottom, 10)

      if rows.isEmpty {
        ContentUnavailableView {
          Label("No messages yet", image: .outline)
        } description: {
          Text("Your prompts in this session will appear here.")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if indexedRows.isEmpty {
        ContentUnavailableView {
          Label("No matching messages", image: .search)
        } description: {
          Text("Try a different filter.")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView {
          VStack(spacing: 0) {
            VStack(spacing: 0) {
              ForEach(Array(indexedRows.enumerated()), id: \.element.row.id) { offset, item in
                if offset > 0 {
                  Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 42)
                }
                outlineRow(number: item.number, row: item.row)
              }
            }
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
            .padding(.horizontal, 16)

            Text("Tap a message to jump to it. Hold one to copy the prompt.")
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .padding(.horizontal, 22)
              .padding(.top, 10)
              .padding(.bottom, 20)
              .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
        .scrollDismissesKeyboard(.interactively)
      }
    }
    .background(Palette.app)
    .presentationDetents([.medium, .large])
    .presentationDragIndicator(.visible)
  }

  private var header: some View {
    HStack(spacing: 10) {
      Image(icon: .outline)
        .font(Typography.icon(20))
        .foregroundStyle(Palette.ink2)
      VStack(alignment: .leading, spacing: 1) {
        Text("Outline")
          .font(Typography.navTitle)
          .foregroundStyle(Palette.ink)
        Text("\(rows.count) messages · yours, top to bottom")
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
      }
      Spacer(minLength: 0)
      SheetCloseButton()
    }
    .padding(.leading, 20)
    .padding(.trailing, 16)
    .padding(.top, 18)
    .padding(.bottom, 12)
  }

  private var searchField: some View {
    HStack(spacing: 8) {
      Image(icon: .search)
        .font(Typography.icon(15))
        .foregroundStyle(Palette.ink3)
      TextField("Filter messages", text: $query)
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink)
        .submitLabel(.search)
      if !query.isEmpty {
        Button {
          query = ""
        } label: {
          Image(icon: .close)
            .font(Typography.icon(13))
            .foregroundStyle(Palette.ink3)
            .frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Clear filter")
      }
    }
    .padding(.horizontal, 12)
    .frame(height: 38)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
  }

  private func outlineRow(number: Int, row: OutlineRow) -> some View {
    let active = row.entryId == currentEntryId
    let timestamp = row.at ?? messageTime(row.entryId)
    return Button {
      dismiss()
      jump(row)
    } label: {
      HStack(spacing: 10) {
        Text(number, format: .number)
          .font(Typography.scaled(12.5, .medium, relativeTo: .caption).monospacedDigit())
          .foregroundStyle(active ? Palette.control : Palette.ink3)
          .frame(width: 22, alignment: .trailing)

        Text(verbatim: row.text)
          .font(Typography.scaled(15, active ? .medium : .regular, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .lineLimit(2)
          .multilineTextAlignment(.leading)
          .frame(maxWidth: .infinity, alignment: .leading)

        if let timestamp {
          Text(verbatim: Self.formatTime(timestamp))
            .font(Typography.scaled(12.5, relativeTo: .caption).monospacedDigit())
            .foregroundStyle(Palette.ink3)
            .fixedSize()
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 11)
      .background(active ? Palette.selected.opacity(0.6) : .clear)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .contextMenu {
      Button {
        UIPasteboard.general.string = row.body ?? row.text
        copiedPrompt()
      } label: {
        Label("Copy prompt", image: .copy)
      }
    }
  }

  private static func formatTime(_ ms: Double) -> String {
    let date = Date(timeIntervalSince1970: ms / 1000)
    if Calendar.current.isDateInToday(date) {
      return date.formatted(date: .omitted, time: .shortened)
    }
    if Calendar.current.dateComponents([.day], from: date, to: .now).day ?? 99 < 7 {
      return date.formatted(.dateTime.weekday(.abbreviated))
    }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }
}
