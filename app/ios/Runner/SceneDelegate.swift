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
    let pencil = UIPencilInteraction()
    pencil.delegate = self
    controller.view.addInteraction(pencil)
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
