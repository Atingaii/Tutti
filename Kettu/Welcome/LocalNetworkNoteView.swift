import SwiftUI

/// Why Kettu asks for the local network, shown once before the first direct connection, since iOS
/// asks without saying why and a denied prompt is hard to undo.
struct LocalNetworkNoteView: View {
  let onContinue: () -> Void

  var body: some View {
    StartPage {
      VStack(alignment: .leading, spacing: 0) {
        StartHead(
          title: Text("Find computers on this network"),
          detail: Text(
            "To connect without the relay, Tutti talks to your computer directly on this Wi-Fi or VPN. iOS will ask to allow that next."
          ))
        StartPoint(
          icon: .wifi, title: Text("Why it matters"),
          detail: Text(
            "iOS asks only once and does not say why. If it is denied, direct connections fail and the switch is in iOS Settings › Tutti › Local Network."
          )
        )
        .padding(.horizontal, 24)
        .padding(.top, 26)
      }
    } actions: {
      Button("Continue", action: onContinue).buttonStyle(.primary(.large, fill: true))
    }
    .kettuNavigationTitle(Text("Local network"))
    .navigationBarTitleDisplayMode(.inline)
    .kettuProtectedSurface()
  }
}
