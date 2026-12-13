import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate, UIPencilInteractionDelegate {
  private var stylus: FlutterMethodChannel?

  override func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    guard let controller = (scene as? UIWindowScene)?.windows
      .compactMap({ $0.rootViewController as? FlutterViewController }).first else { return }
    stylus = FlutterMethodChannel(
      name: "org.rustnote/stylus", binaryMessenger: controller.binaryMessenger)
    inbox = FlutterMethodChannel(name: "org.rustnote/inbox", binaryMessenger: controller.binaryMessenger)
    inbox?.setMethodCallHandler { [weak self] call, result in
      guard call.method == "take", let directory = call.arguments as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let self, !self.files.isEmpty else { result(nil); return }
      let url = self.files.removeFirst()
      DispatchQueue.global(qos: .userInitiated).async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
          let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
          guard let size, size <= 64 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
          let copy = URL(fileURLWithPath: directory).appendingPathComponent("source." + url.pathExtension)
          try FileManager.default.copyItem(at: url, to: copy)
          DispatchQueue.main.async { result(["name": url.lastPathComponent, "path": copy.path]) }
        } catch {
          DispatchQueue.main.async { result(FlutterError(code: "open_failed", message: nil, details: nil)) }
        }
      }
    }
    receive(connectionOptions.urlContexts)
    let pencil = UIPencilInteraction()
    pencil.delegate = self
    controller.view.addInteraction(pencil)
  }

  private var inbox: FlutterMethodChannel?
  private var files: [URL] = []

  override func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
    receive(contexts)
  }

  private func receive(_ contexts: Set<UIOpenURLContext>) {
    for item in contexts where item.url.isFileURL &&
      ["pdf", "pptx"].contains(item.url.pathExtension.lowercased()) {
      files.append(item.url)
    }
    if !files.isEmpty { inbox?.invokeMethod("available", arguments: nil) }
  }

  @available(iOS 17.5, *)
  func pencilInteraction(_ interaction: UIPencilInteraction,
                         didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
    switch squeeze.phase {
    case .began:
      let action = UIPencilInteraction.preferredSqueezeAction
      guard action != .ignore && action != .runSystemShortcut else { return }
      stylus?.invokeMethod("squeeze", arguments: true)
    case .ended, .cancelled:
      stylus?.invokeMethod("squeeze", arguments: false)
    default:
      break
    }
  }

  func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
    if UIPencilInteraction.preferredTapAction == .switchEraser {
      stylus?.invokeMethod("toggleEraser", arguments: nil)
    }
  }
}
