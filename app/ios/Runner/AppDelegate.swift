import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "org.rustnote/file_share",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "shareFile" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let arguments = call.arguments as? [String: Any],
            let path = arguments["path"] as? String,
            let presenter = UIApplication.shared.connectedScenes
              .compactMap({ scene in
                (scene as? UIWindowScene)?.windows.first(where: \.isKeyWindow)?.rootViewController
              }).first,
            presenter.presentedViewController == nil
      else {
        result(FlutterError(code: "share_failed", message: nil, details: nil))
        return
      }
      let controller = UIActivityViewController(
        activityItems: [URL(fileURLWithPath: path)], applicationActivities: nil
      )
      if let popover = controller.popoverPresentationController,
         let view = presenter.view {
        let rect = CGRect(
          x: arguments["x"] as? Double ?? 0, y: arguments["y"] as? Double ?? 0,
          width: arguments["width"] as? Double ?? 0, height: arguments["height"] as? Double ?? 0
        ).intersection(view.bounds)
        popover.sourceView = view
        popover.sourceRect = rect.isEmpty
          ? CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
          : rect
      }
      controller.completionWithItemsHandler = { _, _, _, error in
        if let error {
          result(FlutterError(code: "share_failed", message: error.localizedDescription, details: nil))
        } else {
          result(nil)
        }
      }
      presenter.present(controller, animated: true)
    }
  }
}
