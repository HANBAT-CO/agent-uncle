import Flutter
import UIKit
import UserNotifications
import Vision
import ImageIO

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var addressSearchPlugin: AddressSearchPlugin?
  private let orderOCRQueue = DispatchQueue(label: "agent_uncle.order_ocr", qos: .userInitiated)
  private var nativeMediaPicker: NativeMediaPicker?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    PushNotifications.shared.install()
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "PushNotifications") {
      PushNotifications.shared.attach(registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "OrderPhotoOCR") {
      let channel = FlutterMethodChannel(name: "agent_uncle/order_photo_ocr", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { [weak self] call, result in
        let reread = call.method == "rereadUnits"
        let local = call.method == "screenText" || reread
        guard call.method == "addresses" || local else {
          result(FlutterMethodNotImplemented)
          return
        }
        let args = call.arguments as? [String: Any]
        guard let self, #available(iOS 16.0, *),
              let data = (args?["bytes"] as? FlutterStandardTypedData)?.data,
              data.count <= 10 * 1024 * 1024 else {
          if local {
            result(FlutterError(code: "unsupported", message: nil, details: nil))
          } else {
            result([])
          }
          return
        }
        if local {
          // 사용자가 선택한 로컬 검토 전용이다. 서버 힌트와 섞지 않는다.
          let regions = args?["regions"] as? [[String: Double]] ?? []
          self.orderOCRQueue.async {
            autoreleasepool {
              do {
                let payload: Data
                if reread {
                  payload = try JSONEncoder().encode(OrderTextReader.rereadUnits(data, regions: regions))
                } else {
                  payload = try JSONEncoder().encode(OrderTextReader.read(data))
                }
                let text = String(decoding: payload, as: UTF8.self)
                DispatchQueue.main.async { result(text) }
              } catch {
                DispatchQueue.main.async {
                  result(FlutterError(code: "image", message: nil, details: nil))
                }
              }
            }
          }
          return
        }
        guard let catalog = args?["catalog"] as? [String], !catalog.isEmpty else {
          result([])
          return
        }
        let expires = DispatchTime.now() + .milliseconds(1800)
        self.orderOCRQueue.async {
          let hints = DispatchTime.now() < expires ? Self.orderPhotoAddresses(data, catalog) : []
          DispatchQueue.main.async { result(hints) }
        }
      }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AppRelease") {
      let channel = FlutterMethodChannel(name: "agent_uncle/app_release", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        if call.method == "info" {
          result([
            "platform": "ios",
            "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
            "buildNumber": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
          ])
          return
        }
        guard call.method == "openStore" else {
          result(FlutterMethodNotImplemented)
          return
        }
        guard let arguments = call.arguments as? [String: Any],
              let rawURL = arguments["url"] as? String,
              let url = URL(string: rawURL), url.scheme == "https", url.host == "apps.apple.com",
              url.user == nil, url.password == nil, url.port == nil, url.fragment == nil,
              url.path.range(of: #"/id[0-9]+$"#, options: .regularExpression) != nil else {
          result(false)
          return
        }
        UIApplication.shared.open(url, options: [:]) { opened in result(opened) }
      }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "LegalDocuments") {
      let channel = FlutterMethodChannel(name: "agent_uncle/legal_documents", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        guard call.method == "open" else {
          result(FlutterMethodNotImplemented)
          return
        }
        guard let arguments = call.arguments as? [String: Any],
              let rawURL = arguments["url"] as? String,
              ["https://www.the-saena.ai/terms", "https://www.the-saena.ai/privacy"].contains(rawURL),
              let url = URL(string: rawURL) else {
          result(false)
          return
        }
        UIApplication.shared.open(url, options: [:]) { opened in
          result(opened)
        }
      }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "TdsLiquidGlassHost") {
      TdsLiquidGlassHost.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AddressSearchPlugin") {
      addressSearchPlugin = AddressSearchPlugin.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "NativeMediaPicker") {
      nativeMediaPicker = NativeMediaPicker.register(with: registrar)
    }
  }

  // Keep raw OCR entirely on-device. Only high-confidence address tokens and
  // quantized positions leave the native layer; no file identity is consumed.
  @available(iOS 16.0, *)
  private static func orderPhotoAddresses(_ data: Data, _ catalog: [String]) -> [[String: Any]] {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          (props[kCGImagePropertyOrientation] as? Int ?? 1) == 1,
          let w = props[kCGImagePropertyPixelWidth] as? Int,
          let h = props[kCGImagePropertyPixelHeight] as? Int,
          w > 0, h > 0, w <= 40_000_000 / h,
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 3000,
            kCGImageSourceShouldCacheImmediately: true,
          ] as CFDictionary),
          let pattern = try? NSRegularExpression(
            pattern: #"(?<![A-Z0-9])(?:B[1-9]|[1-9]|지하[1-9])(?:\s*층\s*|\s*-\s*|\s+)[A-Z가-힣]?\s*-?\s*[0-9]{1,4}(?:호)?(?![0-9])"#,
            options: .caseInsensitive
          ) else { return [] }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["ko-KR", "en-US"]
    request.usesLanguageCorrection = false
    do { try VNImageRequestHandler(cgImage: image, options: [:]).perform([request]) }
    catch { return [] }
    var output: [[String: Any]] = []
    for line in (request.results ?? []).sorted(by: { $0.boundingBox.midY > $1.boundingBox.midY }) {
      guard output.count < 32, line.boundingBox.minY > 0.04, line.boundingBox.maxY < 0.97,
            let candidate = line.topCandidates(1).first, candidate.confidence >= 0.86 else { continue }
      let text = candidate.string.precomposedStringWithCompatibilityMapping.uppercased()
      let compact = text.filter { !$0.isWhitespace }
      guard catalog.contains(where: { compact.contains($0) }),
            ["대납", "픽업", "반품", "교환", "취소", "방문", "추가"].contains(where: { text.contains($0) }) else { continue }
      // Multi-address lines are left to the existing image model path.
      let hits = pattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
      guard hits.count == 1, let hit = hits.first,
            let span = Range(hit.range, in: text) else { continue }
      let box = (try? candidate.boundingBox(for: span))?.boundingBox ?? line.boundingBox
      guard box.width > 0, box.height > 0 else { continue }
      let x = Int((box.midX * 1000).rounded()), y = Int(((1 - box.midY) * 1000).rounded())
      guard (0...1000).contains(x), (0...1000).contains(y) else { continue }
      output.append(["address": String(text[span]), "x": x, "y": y])
    }
    return output
  }

  override func applicationWillTerminate(_ application: UIApplication) {
    addressSearchPlugin?.dispose()
    addressSearchPlugin = nil
    nativeMediaPicker?.dispose()
    nativeMediaPicker = nil
    super.applicationWillTerminate(application)
  }

  override func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    PushNotifications.shared.registered(deviceToken)
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }
  override func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
    PushNotifications.shared.registrationError()
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
  }
  override func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
    // 전경에서는 기존 Realtime 알림함과 배지만 갱신한다.
    PushNotifications.shared.changed()
    completionHandler([])
  }
  override func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void) {
    PushNotifications.shared.capture(response.notification.request.content.userInfo)
    completionHandler()
  }
}
