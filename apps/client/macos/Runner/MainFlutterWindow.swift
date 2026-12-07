import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    // Keep the minimum content size in sync with the Windows runner.
    self.contentMinSize = NSSize(width: 380, height: 560)

    RegisterGeneratedPlugins(registry: flutterViewController)
    // состояние VPN для виджетов (apple/Runner/WidgetChannel.swift)
    WidgetChannel.register(with: flutterViewController.engine.binaryMessenger)
    let updates = FlutterMethodChannel(name: "astat/updates", binaryMessenger: flutterViewController.engine.binaryMessenger)
    updates.setMethodCallHandler { call, result in
      guard call.method == "install" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let args = call.arguments as? [String: Any], let path = args["path"] as? String else {
        result(FlutterError(code: "update", message: "Установщик не найден", details: nil))
        return
      }
      installUpdate(from: URL(fileURLWithPath: path), result: result)
    }

    super.awakeFromNib()
  }
}

private func installUpdate(from image: URL, result: @escaping FlutterResult) {
  DispatchQueue.global(qos: .userInitiated).async {
    do {
      let destination = try replaceApplication(from: image)
      DispatchQueue.main.async {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: destination, configuration: configuration) { _, error in
          DispatchQueue.main.async {
            if error != nil {
              result(FlutterError(code: "update", message: "Обновление установлено. Откройте AstatVPN заново.", details: nil))
              return
            }
            result(nil)
            NSApp.terminate(nil)
          }
        }
      }
    } catch {
      DispatchQueue.main.async {
        result(FlutterError(code: "update", message: "Не удалось заменить приложение. Установщик сохранён в папке «Загрузки».", details: nil))
      }
    }
  }
}

private func replaceApplication(from image: URL) throws -> URL {
  let files = FileManager.default
  let current = Bundle.main
  let destination = current.bundleURL.resolvingSymlinksInPath()
  let staging = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
  defer { try? files.removeItem(at: staging) }
  let mount = staging.appendingPathComponent("volume", isDirectory: true)
  try files.createDirectory(at: mount, withIntermediateDirectories: false)
  try runUpdateTool("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-mountpoint", mount.path, image.path])
  defer { try? runUpdateTool("/usr/bin/hdiutil", ["detach", mount.path]) }

  let source = mount.appendingPathComponent("AstatVPN.app", isDirectory: true)
  guard let replacement = Bundle(url: source), replacement.bundleIdentifier == current.bundleIdentifier,
    let version = replacement.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
    let installed = current.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
    let newBuild = Int(version), let oldBuild = Int(installed), newBuild > oldBuild else {
    throw CocoaError(.fileReadCorruptFile)
  }
  let stagedApp = staging.appendingPathComponent("AstatVPN.app", isDirectory: true)
  try runUpdateTool("/usr/bin/ditto", [source.path, stagedApp.path])
  try runUpdateTool("/usr/bin/codesign", ["--verify", "--deep", "--strict", stagedApp.path])
  _ = try files.replaceItemAt(destination, withItemAt: stagedApp, backupItemName: nil, options: .usingNewMetadataOnly)
  return destination
}

private func runUpdateTool(_ executable: String, _ arguments: [String]) throws {
  let process = Process()
  process.executableURL = URL(fileURLWithPath: executable)
  process.arguments = arguments
  process.standardOutput = FileHandle.nullDevice
  process.standardError = FileHandle.nullDevice
  try process.run()
  process.waitUntilExit()
  guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
}
