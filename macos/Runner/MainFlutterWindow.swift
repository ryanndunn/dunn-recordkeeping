import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    registerBrowserChannel(flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }

  /// Opens web pages in Google Chrome (where the business Google account
  /// is signed in) instead of the default browser. Answers false when
  /// Chrome isn't installed, so the app falls back to the default browser.
  private func registerBrowserChannel(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "dunn_record_keeping/browser", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "openInChrome" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let text = call.arguments as? String,
        let url = URL(string: text),
        let chrome = NSWorkspace.shared.urlForApplication(
          withBundleIdentifier: "com.google.Chrome")
      else {
        result(false)
        return
      }
      NSWorkspace.shared.open(
        [url], withApplicationAt: chrome,
        configuration: NSWorkspace.OpenConfiguration()
      ) { _, error in
        DispatchQueue.main.async { result(error == nil) }
      }
    }
  }
}
