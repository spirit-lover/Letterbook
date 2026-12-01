import Flutter
import UIKit
import PhotosUI
import Security
import UniformTypeIdentifiers
import ImageIO

@main
@objc class AppDelegate: FlutterAppDelegate, UIDocumentPickerDelegate, PHPickerViewControllerDelegate {
  private var pending: FlutterResult?
  private let service = "letterbook.model.v1"

  /// Connects iOS-only features to the shared Flutter screens.
  override func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    guard let controller = window?.rootViewController as? FlutterViewController else {
      return super.application(application, didFinishLaunchingWithOptions: options)
    }
    let channel = FlutterMethodChannel(name: "com.personalnotes.letterbook/device", binaryMessenger: controller.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in self?.handle(call, result: result) }
    return super.application(application, didFinishLaunchingWithOptions: options)
  }

  /// Sends each system request through a single picker or a Keychain operation.
  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "readConfig", "writeConfig": keychain(call, result: result)
    case "clearConfigs":
      let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
      let status = SecItemDelete(query as CFDictionary)
      if status == errSecSuccess || status == errSecItemNotFound { result(true) }
      else { result(failure("无法清理设备钥匙串。")) }
    case "openURL":
      guard let text = call.arguments as? String, let url = URL(string: text),
            ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else {
        result(failure("链接无效。")); return
      }
      UIApplication.shared.open(url) { ok in if ok { result(true) } else { result(self.failure("无法打开这个链接。")) } }
    case "pickChatScreenshots", "pickJSON":
      guard pending == nil, let root = window?.rootViewController else {
        result(failure("请先完成当前文件操作。")); return
      }
      pending = result
      if call.method == "pickChatScreenshots" {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 0
        if #available(iOS 15, *) { config.selection = .ordered }
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        root.present(picker, animated: true)
      } else {
        var types: [UTType] = [.json, .plainText, .text]
        if let jsonl = UTType(filenameExtension: "jsonl") { types.append(jsonl) }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.delegate = self
        root.present(picker, animated: true)
      }
    default: result(FlutterMethodNotImplemented)
    }
  }

  /// 每项功能或服务商使用独立钥匙串账户；旧版未带功能名的调用仍兼容读取。
  private func keychain(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let fields = call.arguments as? [String: String]
    var account = "endpoint"
    if let fields = fields {
      guard let feature = fields["feature"], !feature.isEmpty else {
        result(failure("缺少功能标识。")); return
      }
      account = "endpoint." + feature
    }
    let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service, kSecAttrAccount as String: account]
    if call.method == "readConfig" {
      var query = base
      query[kSecReturnData as String] = true
      query[kSecMatchLimit as String] = kSecMatchLimitOne
      var item: CFTypeRef?
      let status = SecItemCopyMatching(query as CFDictionary, &item)
      if status == errSecItemNotFound { result(nil); return }
      guard status == errSecSuccess, let data = item as? Data else { result(failure("无法读取设备钥匙串。")); return }
      result(String(data: data, encoding: .utf8))
    } else {
      guard let text = fields?["value"] ?? (call.arguments as? String) else { result(failure("模型配置无效。")); return }
      if text.isEmpty {
        let status = SecItemDelete(base as CFDictionary)
        if status == errSecSuccess || status == errSecItemNotFound { result(true) }
        else { result(failure("无法清除设备钥匙串条目。")) }
        return
      }
      let data = Data(text.utf8)
      let update = [kSecValueData as String: data] as CFDictionary
      var status = SecItemUpdate(base as CFDictionary, update)
      if status == errSecItemNotFound {
        var item = base
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        status = SecItemAdd(item as CFDictionary, nil)
      }
      if status == errSecSuccess { result(true) } else { result(failure("无法保存到设备钥匙串。")) }
    }
  }

  /// Canceling a document picker returns without changing any notebook.
  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish(nil) }

  /// 后台队列读取 JSON / JSONL / TXT 文件，并在传过桥接通道前预先剥离超长内嵌 Base64 媒体。
  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let url = urls.first else { finish(nil); return }
    DispatchQueue.global(qos: .userInitiated).async {
      let access = url.startAccessingSecurityScopedResource()
      defer { if access { url.stopAccessingSecurityScopedResource() } }
      do {
        let raw = try String(contentsOf: url, encoding: .utf8)
        let cleaned = raw.replacingOccurrences(
          of: "data:(?:image|audio|video)/[a-zA-Z0-9.+-]+;base64,[A-Za-z0-9+/=\\r\\n]{64,}",
          with: "[图片]",
          options: .regularExpression
        )
        let payload: [String: String] = ["name": url.lastPathComponent, "content": cleaned]
        DispatchQueue.main.async { self.finish(payload) }
      } catch {
        DispatchQueue.main.async { self.finish(self.failure("无法读取 UTF-8 导出文件，请确认文件未加密且编码为 UTF-8。")) }
      }
    }
  }

  /// 按系统选图顺序逐张解码，只同时处理一张原图；取消时返回空列表。
  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true)
    var images = [FlutterStandardTypedData]()
    func loadNext(_ index: Int) {
      guard index < results.count else { finish(images); return }
      results[index].itemProvider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, _ in
        let jpeg: Data? = autoreleasepool {
          let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 3200]
          guard let url = url, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
          return UIImage(cgImage: image).jpegData(compressionQuality: 0.92)
        }
        DispatchQueue.main.async {
          guard let jpeg = jpeg else { self.finish(self.failure("无法读取第 \(index + 1) 张截图，请重新选择。")); return }
          images.append(FlutterStandardTypedData(bytes: jpeg))
          loadNext(index + 1)
        }
      }
    }
    loadNext(0)
  }

  /// Sends a readable error to Flutter without leaking file contents or credentials.
  private func failure(_ text: String) -> FlutterError { FlutterError(code: "device", message: text, details: nil) }

  /// Completes one outstanding picker operation.
  private func finish(_ value: Any?) {
    let callback = pending
    pending = nil
    callback?(value)
  }
}
