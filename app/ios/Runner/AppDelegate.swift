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
    let document = FlutterMethodChannel(
      name: "org.rustnote/document",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    document.setMethodCallHandler { call, result in
      guard call.method == "renderPdf",
            let arguments = call.arguments as? [String: Any],
            let source = arguments["source"] as? String,
            let directory = arguments["directory"] as? String,
            let remaining = arguments["remaining"] as? Int else {
        result(FlutterMethodNotImplemented)
        return
      }
      DispatchQueue.global(qos: .userInitiated).async {
        do {
          let dimensions = try renderPdf(source, directory, remaining)
          DispatchQueue.main.async { result(dimensions) }
        } catch {
          DispatchQueue.main.async { result(FlutterError(code: "invalid_pdf", message: nil, details: nil)) }
        }
      }
    }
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
        activityItems: (arguments["paths"] as? [String] ?? [path]).map { URL(fileURLWithPath: $0) }, applicationActivities: nil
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

private func renderPdf(_ source: String, _ directory: String, _ remaining: Int) throws -> [[Double]] {
  let invalid = CocoaError(.fileReadCorruptFile)
  guard let pdf = CGPDFDocument(URL(fileURLWithPath: source) as CFURL),
        pdf.isUnlocked, pdf.numberOfPages > 0, pdf.numberOfPages <= remaining else { throw invalid }
  let format = UIGraphicsImageRendererFormat()
  format.scale = 1
  format.opaque = true
  var dimensions: [[Double]] = []
  for index in 0..<pdf.numberOfPages {
    try autoreleasepool {
      guard let page = pdf.page(at: index + 1) else { throw invalid }
      let box = page.getBoxRect(.cropBox).intersection(page.getBoxRect(.mediaBox))
      let scale = 1599 / max(box.width, box.height)
      let rotated = page.rotationAngle % 180 != 0
      let points = CGSize(width: rotated ? box.height : box.width,
                          height: rotated ? box.width : box.height)
      dimensions.append([Double(points.width), Double(points.height)])
      let size = CGSize(width: points.width * scale, height: points.height * scale)
      guard size.width >= 1, size.height >= 1, size.width <= 1600, size.height <= 1600 else {
        throw invalid
      }
      let bounds = CGRect(origin: .zero, size: size)
      let data = UIGraphicsImageRenderer(size: size, format: format).pngData { renderer in
        let context = renderer.cgContext
        context.setFillColor(UIColor.white.cgColor)
        context.fill(bounds)
        context.translateBy(x: 0, y: size.height)
        // Core Graphics centers smaller pages without enlarging them. Resolve
        // crop and rotation in page points, then scale to the output pixels.
        context.scaleBy(x: scale, y: -scale)
        context.concatenate(page.getDrawingTransform(
          .cropBox, rect: CGRect(origin: .zero, size: points), rotate: 0, preserveAspectRatio: true
        ))
        context.drawPDFPage(page)
      }
      try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(index).png"))
    }
  }
  return dimensions
}
