import SwiftUI
import UIKit

/// The app's icon: the default fox-orange Kettu, five plain versions, nine origami variants,
/// and four of a fox curled into its tail.
enum AppIconChoice: String, CaseIterable, Identifiable {
  case kettu, ink, paper, orangeFlat, inkSheets, paperSheets
  case origamiKettu, origamiWarm, origamiOrange, origamiInk, origamiPaper, origamiNight
  case origamiSage, origamiIndigo, origamiRose
  case curledWarm, curledNight, curledSnow, curledInk

  static let classicCases: [AppIconChoice] = [
    .kettu, .ink, .paper, .orangeFlat, .inkSheets, .paperSheets,
  ]

  static let origamiCases: [AppIconChoice] = [
    .origamiKettu, .origamiWarm, .origamiOrange,
    .origamiInk, .origamiPaper, .origamiNight,
    .origamiSage, .origamiIndigo, .origamiRose,
  ]

  static let curledCases: [AppIconChoice] = [
    .curledWarm, .curledNight, .curledSnow, .curledInk,
  ]

  var id: String { rawValue }

  /// The one iOS shows now.
  static var current: AppIconChoice {
    allCases.first { $0.alternateName == UIApplication.shared.alternateIconName } ?? .kettu
  }

  /// The alternate icon's name in the asset catalog; nil for the primary one.
  var alternateName: String? {
    switch self {
    case .kettu: nil
    case .ink: "AppIcon-Ink"
    case .paper: "AppIcon-Paper"
    case .orangeFlat: "AppIcon-OrangeFlat"
    case .inkSheets: "AppIcon-InkSheets"
    case .paperSheets: "AppIcon-PaperSheets"
    case .origamiKettu: "AppIcon-OrigamiKettu"
    case .origamiWarm: "AppIcon-OrigamiWarm"
    case .origamiOrange: "AppIcon-OrigamiOrange"
    case .origamiInk: "AppIcon-OrigamiInk"
    case .origamiPaper: "AppIcon-OrigamiPaper"
    case .origamiNight: "AppIcon-OrigamiNight"
    case .origamiSage: "AppIcon-OrigamiSage"
    case .origamiIndigo: "AppIcon-OrigamiIndigo"
    case .origamiRose: "AppIcon-OrigamiRose"
    case .curledWarm: "AppIcon-CurledWarm"
    case .curledNight: "AppIcon-CurledNight"
    case .curledSnow: "AppIcon-CurledSnow"
    case .curledInk: "AppIcon-CurledInk"
    }
  }

  var name: String {
    switch self {
    case .kettu: "Tutti"
    case .ink: String(localized: "Ink")
    case .paper: String(localized: "Paper")
    case .orangeFlat: String(localized: "Orange Flat")
    case .inkSheets: String(localized: "Ink Sheets")
    case .paperSheets: String(localized: "Paper Sheets")
    case .origamiKettu: String(localized: "Origami Tutti")
    case .origamiWarm: String(localized: "Origami Warm")
    case .origamiOrange: String(localized: "Origami Orange")
    case .origamiInk: String(localized: "Origami Ink")
    case .origamiPaper: String(localized: "Origami Paper")
    case .origamiNight: String(localized: "Origami Night")
    case .origamiSage: String(localized: "Origami Sage")
    case .origamiIndigo: String(localized: "Origami Indigo")
    case .origamiRose: String(localized: "Origami Rose")
    case .curledWarm: String(localized: "Curled Warm")
    case .curledNight: String(localized: "Curled Night")
    case .curledSnow: String(localized: "Curled Snow")
    case .curledInk: String(localized: "Curled Ink")
    }
  }

  /// A small copy to show, since iOS gives no image of an app icon.
  var preview: Image {
    switch self {
    case .kettu: Image(.appIconPreviewKettu)
    case .ink: Image(.appIconPreviewInk)
    case .paper: Image(.appIconPreviewPaper)
    case .orangeFlat: Image(.appIconPreviewOrangeFlat)
    case .inkSheets: Image(.appIconPreviewInkSheets)
    case .paperSheets: Image(.appIconPreviewPaperSheets)
    case .origamiKettu: Image(.appIconPreviewOrigamiKettu)
    case .origamiWarm: Image(.appIconPreviewOrigamiWarm)
    case .origamiOrange: Image(.appIconPreviewOrigamiOrange)
    case .origamiInk: Image(.appIconPreviewOrigamiInk)
    case .origamiPaper: Image(.appIconPreviewOrigamiPaper)
    case .origamiNight: Image(.appIconPreviewOrigamiNight)
    case .origamiSage: Image(.appIconPreviewOrigamiSage)
    case .origamiIndigo: Image(.appIconPreviewOrigamiIndigo)
    case .origamiRose: Image(.appIconPreviewOrigamiRose)
    case .curledWarm: Image(.appIconPreviewCurledWarm)
    case .curledNight: Image(.appIconPreviewCurledNight)
    case .curledSnow: Image(.appIconPreviewCurledSnow)
    case .curledInk: Image(.appIconPreviewCurledInk)
    }
  }
}

/// Picks the app's icon across the Classic, Origami and Curled Fox sets, the chosen one ringed and checked.
/// iOS confirms each change with a notice of its own.
struct AppIconView: View {
  @State private var choice = AppIconChoice.current
  @State private var failure: String?

  var body: some View {
    Form {
      Section {
        grid(AppIconChoice.classicCases)
      } header: {
        Text("Classic")
      }
      Section {
        grid(AppIconChoice.origamiCases)
      } header: {
        Text("Origami")
      }
      Section {
        grid(AppIconChoice.curledCases, columns: 2)
      } header: {
        Text("Curled Fox")
      } footer: {
        FormFootnoteMark {
          Text(
            "Tutti follows the Home Screen's dark and tinted icon styles. The other icons stay as they are.")
          Text(
            "It changes on the Home Screen, in the App Switcher and on notifications at once. iOS shows a short notice."
          )
          .padding(.top, 2)
        }
      }
    }
    .formPage(Text("App icon"), subtitle: Text("On this \(UIDevice.current.model)"))
    .failureAlert($failure, title: "Couldn't change the icon")
  }

  private func grid(_ items: [AppIconChoice], columns: Int = 3) -> some View {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 20) {
      ForEach(items) { cell($0) }
    }
    .formRowInsets(EdgeInsets(top: 22, leading: 12, bottom: 18, trailing: 12))
  }

  private func cell(_ item: AppIconChoice) -> some View {
    let chosen = item == choice
    let shape = RoundedRectangle(cornerRadius: 19, style: .continuous)
    return Button {
      pick(item)
    } label: {
      VStack(spacing: 9) {
        item.preview
          .resizable()
          .frame(width: 78, height: 78)
          .clipShape(shape)
          // An edge on both grounds: the Ink icon is nearly the dark card's color.
          .overlay(shape.strokeBorder(Color(light: 0x000000, 0.12, dark: 0xFFFFFF, 0.16), lineWidth: 0.5))
          .shadow(color: .black.opacity(0.18), radius: 6, y: 5)
          .padding(3)
          .overlay {
            if chosen {
              RoundedRectangle(cornerRadius: 22, style: .continuous)
                .inset(by: -2)
                .strokeBorder(Palette.control, lineWidth: 2)
            }
          }
        HStack(spacing: 4) {
          if chosen {
            Image(icon: .check).font(Typography.icon(15, .semibold)).foregroundStyle(Palette.control)
          }
          Text(verbatim: item.name)
            .fontWeight(chosen ? .medium : .regular)
            .foregroundStyle(chosen ? Palette.ink : Palette.ink2)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .font(Typography.scaled(13.5, relativeTo: .footnote))
        .frame(height: 18)
      }
      .frame(maxWidth: .infinity)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(item.name)
    .accessibilityAddTraits(chosen ? .isSelected : [])
  }

  private func pick(_ item: AppIconChoice) {
    guard item != choice else { return }
    Task {
      do {
        try await UIApplication.shared.setAlternateIconName(item.alternateName)
        withAnimation(.snappy) { choice = item }
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}
