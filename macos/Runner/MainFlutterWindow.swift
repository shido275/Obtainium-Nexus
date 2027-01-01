import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow, NSWindowDelegate {
  private var trayChannel: FlutterMethodChannel?
  private var statusItem: NSStatusItem?
  private var trayEnabled = false
  private var trayShowTitle = "Show Obtainium Nexus"
  private var trayQuitTitle = "Quit Obtainium Nexus"

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.title = "Obtainium Nexus"
    self.contentMinSize = NSSize(width: 800, height: 600)
    self.delegate = self

    RegisterGeneratedPlugins(registry: flutterViewController)

    let channel = FlutterMethodChannel(
      name: "io.github.shido275.obtainiumnexus/desktop_tray",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(false)
        return
      }
      switch call.method {
      case "setEnabled":
        let args = call.arguments as? [String: Any]
        let enabled = args?["enabled"] as? Bool ?? false
        if let show = args?["showLabel"] as? String, !show.isEmpty {
          self.trayShowTitle = show
        }
        if let quit = args?["quitLabel"] as? String, !quit.isEmpty {
          self.trayQuitTitle = quit
        }
        if enabled {
          result(self.enableTray())
        } else {
          self.disableTray()
          result(true)
        }
      case "showWindow":
        self.showFromTray()
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.trayChannel = channel

    super.awakeFromNib()
  }

  private var trayActive: Bool {
    return trayEnabled && statusItem != nil
  }

  private func enableTray() -> Bool {
    if statusItem != nil {
      trayEnabled = true
      updateTrayMenu()
      return true
    }
    guard
      let appIcon = NSImage(named: NSImage.applicationIconName),
      let icon = appIcon.copy() as? NSImage
    else {
      return false
    }
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    guard let button = item.button else {
      NSStatusBar.system.removeStatusItem(item)
      return false
    }
    icon.size = NSSize(width: 18, height: 18)
    icon.isTemplate = false
    button.image = icon
    button.toolTip = "Obtainium Nexus"
    statusItem = item
    trayEnabled = true
    updateTrayMenu()
    return true
  }

  private func updateTrayMenu() {
    guard let item = statusItem else {
      return
    }
    let menu = NSMenu()
    let showItem = NSMenuItem(
      title: trayShowTitle, action: #selector(showFromTrayAction), keyEquivalent: ""
    )
    showItem.target = self
    menu.addItem(showItem)
    menu.addItem(NSMenuItem.separator())
    let quitItem = NSMenuItem(
      title: trayQuitTitle, action: #selector(quitFromTrayAction), keyEquivalent: ""
    )
    quitItem.target = self
    menu.addItem(quitItem)
    item.menu = menu
  }

  private func disableTray() {
    trayEnabled = false
    if let item = statusItem {
      NSStatusBar.system.removeStatusItem(item)
      statusItem = nil
    }
  }

  @objc private func showFromTrayAction() {
    showFromTray()
  }

  @objc private func quitFromTrayAction() {
    disableTray()
    NSApp.terminate(nil)
  }

  private func showFromTray() {
    if isMiniaturized {
      deminiaturize(nil)
    }
    makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  override func miniaturize(_ sender: Any?) {
    if trayActive {
      orderOut(nil)
      return
    }
    super.miniaturize(sender)
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if trayActive {
      orderOut(nil)
      return false
    }
    return true
  }
}
