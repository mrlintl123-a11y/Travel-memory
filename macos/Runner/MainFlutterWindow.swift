import Cocoa
import FlutterMacOS
import Photos

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    registerPhotoLibraryMetadataChannel(flutterViewController: flutterViewController)

    super.awakeFromNib()
  }

  private func registerPhotoLibraryMetadataChannel(flutterViewController: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: "travel_mate/photo_library_metadata",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "assetMetadata" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard
        let arguments = call.arguments as? [String: Any],
        let id = arguments["id"] as? String
      else {
        result(FlutterError(
          code: "invalid_arguments",
          message: "Missing PHAsset localIdentifier.",
          details: nil))
        return
      }

      let assets = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil)
      guard let asset = assets.firstObject else {
        result(nil)
        return
      }

      var metadata: [String: Any] = [
        "width": asset.pixelWidth,
        "height": asset.pixelHeight
      ]
      if let location = asset.location {
        metadata["lat"] = location.coordinate.latitude
        metadata["lng"] = location.coordinate.longitude
      }
      if let creationDate = asset.creationDate {
        metadata["takenAtMs"] = Int(creationDate.timeIntervalSince1970 * 1000)
      }
      result(metadata)
    }
  }
}
