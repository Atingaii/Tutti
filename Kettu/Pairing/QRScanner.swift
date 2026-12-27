import AVFoundation
import SwiftUI
import VisionKit
import os

/// Whether the scanner can use the camera.
enum CameraAccess {
  case checking
  case ready
  /// The user or a profile does not let Kettu use the camera.
  case denied
  /// No camera that reads codes, as on the simulator.
  case unsupported

  /// Asks for the camera the first time it is needed.
  static func request() async -> CameraAccess {
    guard DataScannerViewController.isSupported else { return .unsupported }
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .authorized: break
    case .notDetermined:
      guard await AVCaptureDevice.requestAccess(for: .video) else { return .denied }
    default: return .denied
    }
    return DataScannerViewController.isAvailable ? .ready : .denied
  }
}

/// VisionKit's live scanner, reading QR codes only; Kettu draws its own frame over it.
struct QRScanner: UIViewControllerRepresentable {
  /// Changing it starts scanning over, so a code that stayed in view is read again.
  var scans: Int
  /// Pauses recognition while a scanned code is already being processed or covered by a sheet.
  var paused = false
  var found: (String) -> Void

  func makeCoordinator() -> Coordinator { Coordinator(found: found) }

  func makeUIViewController(context: Context) -> DataScannerViewController {
    let scanner = DataScannerViewController(
      recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced, recognizesMultipleItems: false,
      isHighFrameRateTrackingEnabled: false, isPinchToZoomEnabled: true, isGuidanceEnabled: false,
      isHighlightingEnabled: false)
    scanner.delegate = context.coordinator
    return scanner
  }

  func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
    context.coordinator.found = found
    context.coordinator.paused = paused
    if paused {
      if scanner.isScanning { scanner.stopScanning() }
      return
    }
    if context.coordinator.scans != scans {
      context.coordinator.scans = scans
      scanner.stopScanning()
    }
    guard !scanner.isScanning else { return }
    do {
      try scanner.startScanning()
    } catch {
      Logger(subsystem: "cn.sparkon.tutti.ios", category: "pairing").error(
        "The scanner did not start: \(error.localizedDescription)")
    }
  }

  static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
    coordinator.paused = true
    scanner.delegate = nil
    scanner.stopScanning()
  }

  final class Coordinator: NSObject, DataScannerViewControllerDelegate {
    var found: (String) -> Void
    var scans = 0
    var paused = false

    init(found: @escaping (String) -> Void) {
      self.found = found
    }

    func dataScanner(
      _ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]
    ) {
      guard !paused else { return }
      for case .barcode(let code) in addedItems {
        if let text = code.payloadStringValue {
          found(text)
          break
        }
      }
    }
  }
}
