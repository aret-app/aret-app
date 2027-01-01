import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var freeRecording: FreeRecording?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AretFreeRecording")
    if let registrar {
      freeRecording = FreeRecording(messenger: registrar.messenger())
      let messenger = registrar.messenger()
      if #available(iOS 26.0, *) {
        registrar.register(TabFactory(messenger), withId: "aret/tabs")
        FlutterMethodChannel(name: "aret/tabs", binaryMessenger: messenger)
          .setMethodCallHandler { _, result in result(true) }
      }
      FlutterEventChannel(name: "aret/reduceTransparency", binaryMessenger: registrar.messenger())
        .setStreamHandler(TransparencyObserver())
    }
  }
}

private final class TransparencyObserver: NSObject, FlutterStreamHandler {
  private var observer: NSObjectProtocol?

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    observer = NotificationCenter.default.addObserver(
      forName: UIAccessibility.reduceTransparencyStatusDidChangeNotification,
      object: nil, queue: .main
    ) { _ in events(UIAccessibility.isReduceTransparencyEnabled) }
    events(UIAccessibility.isReduceTransparencyEnabled)
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    if let observer { NotificationCenter.default.removeObserver(observer) }
    observer = nil
    return nil
  }
}

/// UIKit owns the glass, tracking and release gesture. Flutter owns navigation.
@available(iOS 26.0, *)
private final class TabFactory: NSObject, FlutterPlatformViewFactory {
  let messenger: FlutterBinaryMessenger
  init(_ messenger: FlutterBinaryMessenger) { self.messenger = messenger }

  func createArgsCodec() -> (FlutterMessageCodec & NSObjectProtocol) {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(withFrame frame: CGRect, viewIdentifier id: Int64, arguments args: Any?) -> FlutterPlatformView {
    NativeTabs(frame, channel: FlutterMethodChannel(name: "aret/tabs/\(id)", binaryMessenger: messenger), args: args)
  }
}

@available(iOS 26.0, *)
private final class NativeTabs: NSObject, FlutterPlatformView, UITabBarDelegate {
  private let bar: UITabBar
  private let channel: FlutterMethodChannel
  private var titles = [String]()

  init(_ frame: CGRect, channel: FlutterMethodChannel, args: Any?) {
    bar = UITabBar(frame: frame)
    self.channel = channel
    super.init()
    bar.delegate = self
    update(args)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.update(call.arguments)
      result(nil)
    }
  }

  deinit { channel.setMethodCallHandler(nil) }
  func view() -> UIView { bar }

  private func update(_ args: Any?) {
    guard let state = args as? [String: Any], let labels = state["labels"] as? [String],
          let selected = state["active"] as? Int, let tint = state["accent"] as? Int,
          labels.count == 5, labels.indices.contains(selected) else { return }
    bar.overrideUserInterfaceStyle = state["dark"] as? Bool == true ? .dark : .light
    bar.tintColor = UIColor(red: CGFloat(tint >> 16 & 255) / 255,
                            green: CGFloat(tint >> 8 & 255) / 255,
                            blue: CGFloat(tint & 255) / 255, alpha: 1)
    if titles != labels {
      titles = labels
      let symbols = ["map", "point.topleft.down.to.point.bottomright.curvepath", "record.circle", "waveform.path.ecg", "person"]
      bar.items = labels.enumerated().map { index, label in
        UITabBarItem(title: label, image: UIImage(systemName: symbols[index]), tag: index)
      }
    }
    bar.items?[2].isEnabled = state["supported"] as? Bool == true
    if bar.selectedItem?.tag != selected { bar.selectedItem = bar.items?[selected] }
  }

  func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) {
    channel.invokeMethod("select", arguments: item.tag)
  }
}
