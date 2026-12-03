import AuthenticationServices
import Cocoa
import FlutterMacOS
import WebKit
import webview_flutter_wkwebview

class MainFlutterWindow: NSWindow, ASWebAuthenticationPresentationContextProviding {
  private var webAuthSession: ASWebAuthenticationSession?

  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    return self
  }
  private var wakeObserver: NSObjectProtocol?
  private weak var activeStoreView: WKWebView?
  private var storeKeys: Any?

  override func awakeFromNib() {
    // Flutter does not forward macOS launch arguments to Dart by default.
    let project = FlutterDartProject()
    project.dartEntrypointArguments = ProcessInfo.processInfo.arguments.filter {
      $0.hasPrefix("--skilldeck-")
    }
    let flutterViewController = FlutterViewController(project: project)
    let windowFrame = self.frame
    // AppKit paints this surface whenever Flutter has nothing to show: before
    // the first frame, during a live resize, and on restore. The stock value is
    // black, which read as a flash of black at every launch. Matching
    // AppColors.canvas keeps those moments the colour of the App itself.
    let canvas = NSColor(srgbRed: 0xEB / 255.0, green: 0xEB / 255.0, blue: 0xEC / 255.0, alpha: 1)
    self.backgroundColor = canvas
    flutterViewController.backgroundColor = canvas
    self.contentViewController = flutterViewController
    // Launch fully transparent so the empty window is not visible while `main`
    // opens stores and builds the first frame; Dart restores the opacity once
    // there is UI to see, and `AppDelegate` restores it regardless if Dart
    // never gets that far. The window stays *displayed* the whole time — hiding
    // it outright would stop AppKit from loading the content view, and the
    // Flutter engine would never start.
    self.alphaValue = 0
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    (NSApp.delegate as? AppDelegate)?.bindStoreLinks(
      to: flutterViewController.engine.binaryMessenger
    )

    FlutterMethodChannel(
      name: "skilldeck/store_web_view",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    ).setMethodCallHandler { [weak self, weak flutterViewController] call, result in
      guard call.method == "configure" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let self, let flutterViewController,
            let values = call.arguments as? [String: Any],
            let identifier = values["id"] as? Int64,
            let dark = values["dark"] as? Bool,
            let active = values["active"] as? Bool,
            let radius = values["radius"] as? Double,
            let view = FWFWebViewFlutterWKWebViewExternalAPI.webView(
              forIdentifier: identifier, withPluginRegistry: flutterViewController
            ) else {
        result(FlutterError(code: "store_view_unavailable", message: nil, details: nil))
        return
      }
      view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
      view.wantsLayer = true
      view.layer?.cornerRadius = radius
      view.layer?.masksToBounds = true
      if active || self.activeStoreView === view {
        self.activeStoreView = active ? view : nil
      }
      result(nil)
    }

    storeKeys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self, event.window === self,
            let view = self.activeStoreView,
            !view.isHiddenOrHasHiddenAncestor,
            event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command
      else { return event }
      switch event.charactersIgnoringModifiers {
      case "[": view.goBack()
      case "]": view.goForward()
      default: return event
      }
      return nil
    }

    let cloudLifecycle = FlutterMethodChannel(
      name: "skilldeck/cloud_lifecycle",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didWakeNotification,
      object: nil,
      queue: .main
    ) { _ in
      cloudLifecycle.invokeMethod("wake", arguments: nil)
    }

    FlutterMethodChannel(
      name: "skilldeck/web_auth",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    ).setMethodCallHandler { [weak self] call, result in
      guard call.method == "authenticate" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let self = self else {
        result(FlutterError(code: "unavailable", message: nil, details: nil))
        return
      }
      guard self.webAuthSession == nil else {
        result(FlutterError(code: "busy", message: nil, details: nil))
        return
      }
      guard let arguments = call.arguments as? [String: Any],
            let rawURL = arguments["url"] as? String,
            let url = URL(string: rawURL),
            let scheme = arguments["callbackScheme"] as? String else {
        result(FlutterError(code: "unavailable", message: nil, details: nil))
        return
      }
      let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) {
        [weak self] callback, error in
        DispatchQueue.main.async {
          self?.webAuthSession = nil
          if let error = error {
            let nativeError = error as NSError
            if nativeError.domain == ASWebAuthenticationSessionError.errorDomain &&
                nativeError.code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
              result(nil)
            } else {
              result(FlutterError(code: "unavailable", message: nil, details: nil))
            }
          } else if let callback = callback {
            result(callback.absoluteString)
          } else {
            result(FlutterError(code: "unavailable", message: nil, details: nil))
          }
        }
      }
      session.prefersEphemeralWebBrowserSession = true
      session.presentationContextProvider = self
      self.webAuthSession = session
      if !session.start() {
        self.webAuthSession = nil
        result(FlutterError(code: "unavailable", message: nil, details: nil))
      }
    }

    // A command-line approval needs the user without taking their keyboard:
    // bounce the Dock icon rather than activating the App.
    FlutterMethodChannel(
      name: "skilldeck/window_attention",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    ).setMethodCallHandler { call, result in
      guard call.method == "request" else {
        result(FlutterMethodNotImplemented)
        return
      }
      NSApp.requestUserAttention(.informationalRequest)
      result(nil)
    }

    super.awakeFromNib()
  }

  deinit {
    if let storeKeys { NSEvent.removeMonitor(storeKeys) }
    if let observer = wakeObserver {
      NSWorkspace.shared.notificationCenter.removeObserver(observer)
    }
  }
}
