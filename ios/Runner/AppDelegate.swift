import Flutter
import UIKit
import PhotosUI
import Security
import UniformTypeIdentifiers
import ImageIO

@main
@objc class AppDelegate: FlutterAppDelegate, UIDocumentPickerDelegate, PHPickerViewControllerDelegate {
  private var pending: FlutterResult?
  private var exporting: URL?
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
    case "openURL":
      guard let text = call.arguments as? String, let url = URL(string: text),
            ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else {
        result(failure("链接无效。")); return
      }
      UIApplication.shared.open(url) { ok in if ok { result(true) } else { result(self.failure("无法打开这个链接。")) } }
    case "pickChatScreenshots", "pickJSON", "saveJSON":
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
        let picker: UIDocumentPickerViewController
        if call.method == "saveJSON" {
          guard let json = call.arguments as? String else { finish(failure("备份内容无效。")); return }
          let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
          do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            exporting = folder
            let file = folder.appendingPathComponent("记得-手帐备份.json")
            try Data(json.utf8).write(to: file, options: [.atomic, .completeFileProtection])
            picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
          } catch { finish(failure("无法创建备份文件。")); return }
        } else {
          picker = UIDocumentPickerViewController(forOpeningContentTypes: [.json, .plainText], asCopy: true)
        }
        picker.delegate = self
        root.present(picker, animated: true)
      }
    default: result(FlutterMethodNotImplemented)
    }
  }

  /// 每项功能使用独立钥匙串账户；旧版未带功能名的调用仍使用原有条目。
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

  /// Reads user-selected files off the UI thread.
  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    if exporting != nil { finish(true); return }
    guard let url = urls.first else { finish(nil); return }
    DispatchQueue.global(qos: .userInitiated).async {
      let access = url.startAccessingSecurityScopedResource()
      defer { if access { url.stopAccessingSecurityScopedResource() } }
      do {
        let text = try String(contentsOf: url, encoding: .utf8)
        DispatchQueue.main.async { self.finish(text) }
      } catch { DispatchQueue.main.async { self.finish(self.failure("无法读取 UTF-8 JSON 文件。")) } }
    }
  }

  /// 按系统选图顺序逐张解码，只同时处理一张原图；取消时返回空列表。
  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true)
    var images = [FlutterStandardTypedData]()
    /// 文件提供者的临时 URL 仅在回调内有效，转码后再在主线程推进下一张。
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

  /// Completes one outstanding picker operation and removes only its private temporary export.
  private func finish(_ value: Any?) {
    let callback = pending
    pending = nil
    if let folder = exporting { try? FileManager.default.removeItem(at: folder); exporting = nil }
    callback?(value)
  }
}

