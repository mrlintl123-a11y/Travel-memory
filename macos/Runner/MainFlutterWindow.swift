import Cocoa
import FlutterMacOS
import MapKit
import Photos

/// Owns one native reverse-geocoding request from start to finish.
///
/// `CLGeocoder` cancels an in-flight request when it is reused. Keeping a
/// dedicated instance per Flutter call prevents a later batch item from
/// cancelling the previous item and guarantees that Flutter receives exactly
/// one terminal result, including when Core Location never calls back.
private final class ReverseGeocodingRequest {
  let geocoder = CLGeocoder()

  private let lock = NSLock()
  private let result: FlutterResult
  private var didFinish = false
  private var timeoutWorkItem: DispatchWorkItem?

  init(result: @escaping FlutterResult) {
    self.result = result
  }

  func startTimeout(after seconds: TimeInterval = 12) {
    let workItem = DispatchWorkItem { [weak self] in
      self?.finishTimeout()
    }
    lock.lock()
    timeoutWorkItem = workItem
    lock.unlock()
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: workItem)
  }

  func finish(_ value: Any?) {
    guard let callback = takeResult() else { return }
    callback(value)
  }

  private func finishTimeout() {
    guard let callback = takeResult() else { return }
    geocoder.cancelGeocode()
    callback(FlutterError(
      code: "timeout",
      message: "地点服务请求超时，请稍后重试",
      details: [
        "provider": "apple_clgeocoder",
        "domain": "TravelMateGeocoding",
        "nativeCode": "native_timeout"
      ]))
  }

  private func takeResult() -> FlutterResult? {
    lock.lock()
    defer { lock.unlock() }
    guard !didFinish else { return nil }
    didFinish = true
    timeoutWorkItem?.cancel()
    timeoutWorkItem = nil
    return result
  }
}

/// Gives MKLocalSearch the same exactly-once and timeout guarantees as reverse
/// geocoding. A Dart timeout alone cannot cancel native MapKit work, which can
/// otherwise overlap a later alias query and trigger provider throttling.
private final class PlaceSearchRequest {
  let search: MKLocalSearch

  private let lock = NSLock()
  private let result: FlutterResult
  private var didFinish = false
  private var timeoutWorkItem: DispatchWorkItem?

  init(search: MKLocalSearch, result: @escaping FlutterResult) {
    self.search = search
    self.result = result
  }

  func startTimeout(after seconds: TimeInterval = 12) {
    let workItem = DispatchWorkItem { [weak self] in
      self?.finishTimeout()
    }
    lock.lock()
    timeoutWorkItem = workItem
    lock.unlock()
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: workItem)
  }

  func finish(_ value: Any?) {
    guard let callback = takeResult() else { return }
    callback(value)
  }

  private func finishTimeout() {
    guard let callback = takeResult() else { return }
    search.cancel()
    callback(FlutterError(
      code: "timeout",
      message: "地点搜索请求超时，请稍后重试",
      details: [
        "provider": "apple_mapkit",
        "domain": "TravelMateGeocoding",
        "nativeCode": "native_search_timeout"
      ]))
  }

  private func takeResult() -> FlutterResult? {
    lock.lock()
    defer { lock.unlock() }
    guard !didFinish else { return nil }
    didFinish = true
    timeoutWorkItem?.cancel()
    timeoutWorkItem = nil
    return result
  }
}

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    registerPhotoLibraryMetadataChannel(flutterViewController: flutterViewController)
    registerGeocodingChannel(flutterViewController: flutterViewController)

    super.awakeFromNib()
  }

  private func registerGeocodingChannel(flutterViewController: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: "travel_mate/geocoding",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterError(code: "unavailable", message: "Geocoding service unavailable.", details: nil))
        return
      }
      switch call.method {
      case "searchPlaces":
        self.searchPlaces(call.arguments, result: result)
      case "reverseGeocode":
        self.reverseGeocode(call.arguments, result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func searchPlaces(_ arguments: Any?, result: @escaping FlutterResult) {
    guard
      let arguments = arguments as? [String: Any],
      let query = arguments["query"] as? String,
      !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else {
      result(FlutterError(code: "invalid_arguments", message: "Missing place query.", details: nil))
      return
    }
    let limit = max(1, min(arguments["limit"] as? Int ?? 8, 20))
    let request = MKLocalSearch.Request()
    request.naturalLanguageQuery = query
    request.resultTypes = [.pointOfInterest, .address]
    if let region = searchRegion(arguments) {
      request.region = region
    }
    let search = MKLocalSearch(request: request)
    let searchRequest = PlaceSearchRequest(search: search, result: result)
    searchRequest.startTimeout()
    search.start { [weak self] response, error in
      guard let self else {
        searchRequest.finish(FlutterError(
          code: "service_unavailable",
          message: "地点搜索暂时不可用",
          details: [
            "provider": "apple_mapkit",
            "domain": "TravelMateGeocoding",
            "nativeCode": "window_released"
          ]))
        return
      }
      if let error {
        searchRequest.finish(self.geocodingFlutterError(error, operation: "search"))
        return
      }
      let values = (response?.mapItems ?? []).prefix(limit).map { item in
        self.placemarkMap(
          id: "apple:\(item.placemark.coordinate.latitude),\(item.placemark.coordinate.longitude):\(item.name ?? "place")",
          preferredName: item.name,
          placemark: item.placemark,
          provider: "apple_mapkit",
          fallbackLatitude: item.placemark.coordinate.latitude,
          fallbackLongitude: item.placemark.coordinate.longitude)
      }
      searchRequest.finish(Array(values))
    }
  }

  private func searchRegion(_ arguments: [String: Any]) -> MKCoordinateRegion? {
    let scope = arguments["scope"] as? String ?? "global"
    // An explicit country selection must win over a possibly stale or rough
    // photo coordinate. Proximity is a hint only for the default global mode.
    if scope == "global",
       let latitude = arguments["nearLat"] as? Double,
       let longitude = arguments["nearLng"] as? Double,
       (-90.0...90.0).contains(latitude),
       (-180.0...180.0).contains(longitude),
       !(latitude == 0 && longitude == 0) {
      return MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
        latitudinalMeters: 250_000,
        longitudinalMeters: 250_000)
    }
    switch scope {
    case "mainlandChina":
      return MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 35.5, longitude: 104.0),
        span: MKCoordinateSpan(latitudeDelta: 37, longitudeDelta: 63))
    case "japan":
      return MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 36.2, longitude: 138.2),
        span: MKCoordinateSpan(latitudeDelta: 22, longitudeDelta: 26))
    case "australia":
      return MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: -26.5, longitude: 134.0),
        span: MKCoordinateSpan(latitudeDelta: 36, longitudeDelta: 46))
    case "unitedStates":
      return MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 39.5, longitude: -98.5),
        span: MKCoordinateSpan(latitudeDelta: 47, longitudeDelta: 95))
    default:
      return nil
    }
  }

  private func reverseGeocode(_ arguments: Any?, result: @escaping FlutterResult) {
    guard
      let arguments = arguments as? [String: Any],
      let latitude = arguments["lat"] as? Double,
      let longitude = arguments["lng"] as? Double,
      (-90.0...90.0).contains(latitude),
      (-180.0...180.0).contains(longitude),
      !(latitude == 0 && longitude == 0)
    else {
      result(FlutterError(code: "invalid_arguments", message: "Invalid coordinates.", details: nil))
      return
    }
    let location = CLLocation(latitude: latitude, longitude: longitude)
    let request = ReverseGeocodingRequest(result: result)
    request.startTimeout()
    completeReverseGeocode(
      request: request,
      location: location,
      latitude: latitude,
      longitude: longitude,
      localeIdentifier: "zh_CN",
      allowLocaleFallback: true)
  }

  private func completeReverseGeocode(
    request: ReverseGeocodingRequest,
    location: CLLocation,
    latitude: Double,
    longitude: Double,
    localeIdentifier: String,
    allowLocaleFallback: Bool
  ) {
    request.geocoder.reverseGeocodeLocation(
      location,
      preferredLocale: Locale(identifier: localeIdentifier)) { [weak self] placemarks, error in
        guard let self else {
          request.finish(FlutterError(
            code: "service_unavailable",
            message: "地点服务暂时不可用",
            details: [
              "provider": "apple_clgeocoder",
              "domain": "TravelMateGeocoding",
              "nativeCode": "window_released"
            ]))
          return
        }
        if let placemark = placemarks?.first {
          request.finish(self.placemarkMap(
            id: "apple:\(latitude),\(longitude)",
            preferredName: placemark.name,
            placemark: placemark,
            provider: "apple_clgeocoder",
            fallbackLatitude: latitude,
            fallbackLongitude: longitude))
          return
        }
        let noResult = self.isNoGeocodingResult(error) ||
          (error == nil && (placemarks?.isEmpty ?? true))
        if allowLocaleFallback && noResult {
          self.completeReverseGeocode(
            request: request,
            location: location,
            latitude: latitude,
            longitude: longitude,
            localeIdentifier: "en_US",
            allowLocaleFallback: false)
          return
        }
        if !allowLocaleFallback && noResult {
          if let error {
            request.finish(self.geocodingFlutterError(error, operation: "reverse"))
          } else {
            request.finish(self.emptyGeocodingResultError())
          }
          return
        }
        if let error {
          request.finish(self.geocodingFlutterError(error, operation: "reverse"))
          return
        }
        request.finish(self.emptyGeocodingResultError())
      }
  }

  private func emptyGeocodingResultError() -> FlutterError {
    return FlutterError(
      code: "no_result",
      message: "未找到该坐标对应的地区",
      details: [
        "provider": "apple_clgeocoder",
        "domain": "TravelMateGeocoding",
        "nativeCode": "empty_result"
      ])
  }

  private func isNoGeocodingResult(_ error: Error?) -> Bool {
    guard let error else { return false }
    let native = error as NSError
    return native.domain == kCLErrorDomain &&
      CLError.Code(rawValue: native.code) == .geocodeFoundNoResult
  }

  private func geocodingFlutterError(_ error: Error, operation: String) -> FlutterError {
    let native = error as NSError
    let provider = operation == "search" ? "apple_mapkit" : "apple_clgeocoder"
    let details: [String: Any] = [
      "provider": provider,
      "domain": native.domain,
      "nativeCode": native.code,
      "nativeMessage": String(native.localizedDescription.prefix(240))
    ]
    if native.domain == kCLErrorDomain,
       let code = CLError.Code(rawValue: native.code) {
      switch code {
      case .network:
        return FlutterError(code: "network_unavailable", message: "网络连接失败", details: details)
      case .geocodeFoundNoResult:
        return FlutterError(code: "no_result", message: "未找到该坐标对应的地区", details: details)
      case .geocodeCanceled:
        return FlutterError(code: "request_cancelled", message: "地点识别请求已取消", details: details)
      case .geocodeFoundPartialResult:
        return FlutterError(code: "partial_result", message: "地点服务只返回了不完整结果，请重试", details: details)
      case .denied:
        return FlutterError(code: "permission_denied", message: "系统地点服务不可用", details: details)
      default:
        return FlutterError(code: "service_unavailable", message: "地点服务暂时不可用", details: details)
      }
    }
    if native.domain == MKError.errorDomain,
       native.code >= 0,
       let code = MKError.Code(rawValue: UInt(native.code)) {
      switch code {
      case .loadingThrottled:
        return FlutterError(code: "rate_limited", message: "请求过于频繁，请稍后重试", details: details)
      case .directionsNotFound, .placemarkNotFound:
        return FlutterError(code: "no_result", message: "没有找到匹配地点", details: details)
      case .serverFailure:
        return FlutterError(code: "service_unavailable", message: "地点服务暂时不可用", details: details)
      default:
        return FlutterError(code: "search_failed", message: "地点搜索失败，请稍后重试", details: details)
      }
    }
    return FlutterError(
      code: operation == "search" ? "search_failed" : "service_unavailable",
      message: operation == "search" ? "地点搜索失败，请稍后重试" : "地点服务暂时不可用",
      details: details)
  }

  private func placemarkMap(
    id: String,
    preferredName: String?,
    placemark: CLPlacemark,
    provider: String,
    fallbackLatitude: Double,
    fallbackLongitude: Double
  ) -> [String: Any] {
    let city = placemark.locality ?? placemark.subAdministrativeArea
    let district = placemark.subLocality
    let name = preferredName ?? placemark.name ?? city ?? placemark.administrativeArea ?? placemark.country ?? "地点"
    let addressParts = [
      placemark.name,
      placemark.thoroughfare,
      placemark.subLocality,
      placemark.locality,
      placemark.subAdministrativeArea,
      placemark.administrativeArea,
      placemark.country
    ].compactMap { value -> String? in
      guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
      return value
    }
    var uniqueParts: [String] = []
    for part in addressParts where !uniqueParts.contains(part) {
      uniqueParts.append(part)
    }
    var value: [String: Any] = [
      "id": id,
      "name": name,
      "lat": placemark.location?.coordinate.latitude ?? fallbackLatitude,
      "lng": placemark.location?.coordinate.longitude ?? fallbackLongitude,
      "address": uniqueParts.joined(separator: " · "),
      "provider": provider,
      "coordinateSystem": "wgs84"
    ]
    if let country = placemark.country { value["country"] = country }
    if let countryCode = placemark.isoCountryCode { value["countryCode"] = countryCode }
    if let administrativeArea = placemark.administrativeArea {
      value["administrativeArea"] = administrativeArea
    }
    if let subAdministrativeArea = placemark.subAdministrativeArea {
      value["subAdministrativeArea"] = subAdministrativeArea
    }
    if let city { value["city"] = city }
    if let district { value["district"] = district }
    return value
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
