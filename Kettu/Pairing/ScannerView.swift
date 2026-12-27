import AVFoundation
import KettuKit
import SwiftUI
import os

/// The scanner: the camera full screen with a frame for the computer's code, where to find the
/// code on the computer, and the pairing link pasted instead. Dark in both themes, as a camera view
/// reads best; reading a code starts pairing at once.
struct ScannerView: View {
  @Bindable var model: PairingModel
  let close: () -> Void
  @State private var camera = CameraAccess.checking
  @State private var torch = false
  @State private var showsManualEntry = false
  @State private var manualInput = ""

  var body: some View {
    ZStack {
      ViewerPalette.background.ignoresSafeArea()
      switch camera {
      case .ready:
        QRScanner(scans: model.scans, paused: !model.takesCodes) { model.read($0) }
          .ignoresSafeArea()
          .accessibilityLabel("Camera")
        ScanFrame()
      case .denied, .unsupported, .checking:
        EmptyView()
      }
    }
    .overlay(alignment: .top) { topBar }
    .overlay { guide }
    .overlay(alignment: .bottom) { bottomBar }
    .ignoresSafeArea(.keyboard, edges: .bottom)
    .environment(\.colorScheme, .dark)
    .kettuVerticalBarDisabled()
    .task { camera = await CameraAccess.request() }
    .onChange(of: torch) { Torch.set(torch) }
    .onDisappear { if torch { Torch.set(false) } }
    .localNetworkNote(isPresented: $model.showsLocalNetworkNote) { model.continueAfterLocalNetworkNote() }
    .alert("Enter pairing code", isPresented: $showsManualEntry) {
      TextField("K7M9-P4X2 or https://kettu.sh/pair#…", text: $manualInput)
        .autocorrectionDisabled()
        .textInputAutocapitalization(.characters)
      Button("Cancel", role: .cancel) {
        manualInput = ""
      }
      Button("Connect") {
        let submitted = manualInput
        manualInput = ""
        model.read(submitted)
      }
    } message: {
      Text("Enter the 8-character code or pairing link shown in Add device or `kettu pair`.")
    }
  }

  private var topBar: some View {
    HStack {
      Button(action: close) {
        Image(icon: .close).font(Typography.icon(20)).frame(width: 44, height: 44)
      }
      .kettuGlass(in: Circle(), interactive: true, fallback: .darkOverlay)
      .accessibilityLabel("Close")
      Spacer()
      if camera == .ready && Torch.available {
        Button {
          torch.toggle()
        } label: {
          Image(systemName: torch ? "flashlight.on.fill" : "flashlight.off.fill")
            .font(.system(size: 17, weight: .medium))
            .frame(width: 44, height: 44)
        }
        .kettuGlass(
          in: Circle(), interactive: true, tint: torch ? .white.opacity(0.35) : nil, fallback: .darkOverlay
        )
        .accessibilityLabel("Flashlight")
        .accessibilityAddTraits(torch ? .isSelected : [])
      }
    }
    .foregroundStyle(ViewerPalette.text)
    .padding(.horizontal, 20)
    .padding(.top, 4)
    .kettuClearsWindowControls()
  }

  /// What to scan, under the frame, and where the code is on the computer.
  private var guide: some View {
    GeometryReader { proxy in
      VStack(spacing: 6) {
        if camera == .denied || camera == .unsupported {
          Image(icon: .camera).font(Typography.icon(28)).foregroundStyle(ViewerPalette.secondary).padding(
            .bottom, 4)
        }
        Text("Scan the code on your computer")
          .font(.title3.weight(.bold))
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityAddTraits(.isHeader)
        Text("On the computer, open Tutti and go to")
          .font(.subheadline)
          .foregroundStyle(.white.opacity(0.75))
        CodePath().padding(.top, 4)
        if camera == .denied || camera == .unsupported {
          Text(
            camera == .denied
              ? "Tutti may not use the camera. Allow it in Settings › Apps › Tutti, or paste the link from Add device instead."
              : "This device has no camera that can read the code, so paste the link from Add device instead."
          )
          .font(.subheadline)
          .foregroundStyle(ViewerPalette.secondary)
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.top, 4)
        }
      }
      .foregroundStyle(ViewerPalette.text)
      .padding(.horizontal, 28)
      .padding(.leading, proxy.safeAreaInsets.leading)
      .padding(.trailing, proxy.safeAreaInsets.trailing)
      .frame(maxWidth: 480)
      .frame(maxWidth: .infinity)
      .offset(
        y: camera == .ready
          ? ScanFrame.frame(in: proxy.size).maxY + (proxy.size.height < 740 ? 16 : 30)
          : proxy.size.height * (proxy.size.height < 740 ? 0.24 : 0.3)
      )
    }
    .ignoresSafeArea()
  }

  private var bottomBar: some View {
    VStack(spacing: 14) {
      if model.notACode {
        Label {
          Text(
            "That isn't a Tutti pairing code or link. Enter an 8-character code (such as K7M9-P4X2) or a kettu.sh/pair link."
          )
        } icon: {
          Image(icon: .link)
        }
        .font(.subheadline)
        .foregroundStyle(ViewerPalette.text)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: 480)
        .kettuGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), fallback: .darkOverlay)
      }
      HStack(spacing: 12) {
        Button {
          manualInput = ""
          showsManualEntry = true
        } label: {
          Label("Enter code", systemImage: "keyboard")
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .disabled(!model.takesCodes)

        PasteButton(payloadType: String.self) { texts in
          Task { @MainActor in model.read(texts.first ?? "") }
        }
        .labelStyle(.titleAndIcon)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .disabled(!model.takesCodes)
      }
    }
    .padding(.horizontal, 16)
    .padding(.bottom, 12)
  }
}

/// Where the code is in Kettu on the computer, on a glass chip.
private struct CodePath: View {
  var body: some View {
    HStack(spacing: 5) {
      Text("Settings")
      Image(icon: .chevronRight).font(Typography.icon(13)).opacity(0.7)
      Text("Remote access")
      Image(icon: .chevronRight).font(Typography.icon(13)).opacity(0.7)
      Text("Add device")
    }
    .font(.footnote)
    .lineLimit(1)
    .minimumScaleFactor(0.8)
    .padding(.horizontal, 11)
    .frame(minHeight: 28)
    .background(.white.opacity(0.16), in: Capsule())
    .accessibilityElement(children: .combine)
  }
}

/// The camera's flashlight, which the scanner's session leaves to the app.
private enum Torch {
  static var available: Bool { AVCaptureDevice.default(for: .video)?.hasTorch == true }

  static func set(_ on: Bool) {
    guard let device = AVCaptureDevice.default(for: .video), device.hasTorch else { return }
    do {
      try device.lockForConfiguration()
      device.torchMode = on ? .on : .off
      device.unlockForConfiguration()
    } catch {
      Logger(subsystem: "cn.sparkon.tutti.ios", category: "pairing").error(
        "The flashlight did not change: \(error.localizedDescription)")
    }
  }
}

/// The frame the code goes in, with the camera dimmed around it.
private struct ScanFrame: View {
  /// Where the frame sits on a screen of `size`, safe areas included.
  static func frame(in size: CGSize) -> CGRect {
    let short = size.height < 740
    let side = min(size.width * 0.62, size.height * (short ? 0.34 : 0.42), 280)
    let centerY = size.height * (short ? 0.36 : 0.45)
    return CGRect(x: (size.width - side) / 2, y: centerY - side / 2, width: side, height: side)
  }

  var body: some View {
    GeometryReader { proxy in
      let frame = Self.frame(in: proxy.size)
      let side = frame.width
      ZStack {
        Path { path in
          path.addRect(CGRect(origin: .zero, size: proxy.size))
          path.addRoundedRect(in: frame, cornerSize: CGSize(width: 12, height: 12))
        }
        .fill(ViewerPalette.background.opacity(0.38), style: FillStyle(eoFill: true))
        FrameCorners()
          .stroke(ViewerPalette.text, style: StrokeStyle(lineWidth: 3, lineCap: .round))
          .frame(width: side, height: side)
          .position(x: frame.midX, y: frame.midY)
      }
    }
    .ignoresSafeArea()
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

/// Four rounded corners of a square.
private nonisolated struct FrameCorners: Shape {
  func path(in rect: CGRect) -> Path {
    let length: CGFloat = 26
    let radius: CGFloat = 10
    var path = Path()
    for (x, y) in [(rect.minX, rect.minY), (rect.maxX, rect.minY), (rect.maxX, rect.maxY), (rect.minX, rect.maxY)] {
      let dx: CGFloat = x == rect.minX ? 1 : -1
      let dy: CGFloat = y == rect.minY ? 1 : -1
      path.move(to: CGPoint(x: x, y: y + dy * length))
      path.addLine(to: CGPoint(x: x, y: y + dy * radius))
      path.addQuadCurve(to: CGPoint(x: x + dx * radius, y: y), control: CGPoint(x: x, y: y))
      path.addLine(to: CGPoint(x: x + dx * length, y: y))
    }
    return path
  }
}
