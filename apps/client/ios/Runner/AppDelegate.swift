import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var vpn: VpnChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // связь экрана с системным VPN (apple/Runner/VpnChannel.swift)
    vpn = VpnChannel.register(with: engineBridge.applicationRegistrar.messenger())
    // состояние VPN для виджетов на рабочем столе (apple/Widget/WidgetState.swift)
    AstatWidgetSync.shared.start()
    // список серверов для большого виджета (apple/Runner/WidgetChannel.swift)
    WidgetChannel.register(with: engineBridge.applicationRegistrar.messenger())
  }
}
