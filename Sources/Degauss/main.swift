import AppKit
import Carbon.HIToolbox
import CoreMedia
import ScreenCaptureKit
import ServiceManagement

// A menu bar app. Opening it, opening it again, its menu and Control-Option-
// Shift-Command-D all press the degauss button.

private let icon = """
  <svg width="18" height="18" viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg">
  <path d="M6.5 4V12.5C6.5 15.54 8.96 18 12 18C15.04 18 17.5 15.54 17.5 12.5V4H13.5V12.5C13.5 13.33 12.83 14 12 14C11.17 14 10.5 13.33 10.5 12.5V4H6.5ZM6.5 8H10.5M13.5 8H17.5" fill="none" stroke="black" stroke-width="1.6" stroke-linejoin="round"/>
  <path d="M3.5 21L20.5 2.5" fill="none" stroke="black" stroke-width="1.6" stroke-linecap="round"/>
  </svg>
  """

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate, SCRecordingOutputDelegate {
  private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  private let coil = NSMenuItem(title: "", action: nil, keyEquivalent: "")
  private let login = NSMenuItem(title: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
  private var hotKey: EventHotKeyRef?
  private var busy = false

  func applicationDidFinishLaunching(_ notification: Notification) {
    let image = NSImage(data: Data(icon.utf8))!
    image.isTemplate = true
    item.button?.image = image
    item.button?.toolTip = "Degauss"

    let menu = NSMenu()
    menu.delegate = self
    let button = NSMenuItem(title: "Degauss", action: #selector(press), keyEquivalent: "d")
    button.keyEquivalentModifierMask = [.control, .option, .shift, .command]
    menu.addItem(button)
    menu.addItem(coil)
    menu.addItem(.separator())
    menu.addItem(login)
    menu.addItem(NSMenuItem(title: "Quit Degauss", action: #selector(NSApp.terminate), keyEquivalent: "q"))
    item.menu = menu

    var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, _, app in
        Unmanaged<App>.fromOpaque(app!).takeUnretainedValue().press()
        return noErr
      }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), nil)
    registerHotKey()
    DistributedNotificationCenter.default().addObserver(
      self, selector: #selector(registerHotKey),
      name: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil)

    press()
  }

  // Hot keys name a key, not a letter, so this finds the key that types "d"
  // in the current layout, such as H on a QWERTY keyboard set to Dvorak.
  @objc private func registerHotKey() {
    var code = UInt32(kVK_ANSI_D)
    let source = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
    if let data = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) {
      let layout = CFDataGetBytePtr(Unmanaged<CFData>.fromOpaque(data).takeUnretainedValue())!
      code = (0..<128).first { key in
        var dead: UInt32 = 0
        var length = 0
        var typed = [UniChar](repeating: 0, count: 4)
        UCKeyTranslate(
          UnsafeRawPointer(layout).assumingMemoryBound(to: UCKeyboardLayout.self), UInt16(key),
          UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
          &dead, typed.count, &length, &typed)
        return length == 1 && typed[0] == UniChar(("d" as Unicode.Scalar).value)
      } ?? code
    }
    if let hotKey { UnregisterEventHotKey(hotKey) }
    RegisterEventHotKey(
      code, UInt32(controlKey | optionKey | shiftKey | cmdKey),
      EventHotKeyID(signature: OSType(0x4447_5353), id: 1), GetApplicationEventTarget(), 0, &hotKey)
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    press()
    return false
  }

  func menuWillOpen(_ menu: NSMenu) {
    let strength = coilStrength()
    coil.title =
      strength > 0.95
      ? "Coil is cold"
      : "Coil is warm: \(Int((strength * 100).rounded()))% strength"
    login.state = SMAppService.mainApp.status == .enabled ? .on : .off
  }

  @objc private func toggleLogin() {
    if SMAppService.mainApp.status == .enabled {
      try? SMAppService.mainApp.unregister()
    } else {
      try? SMAppService.mainApp.register()
    }
  }

  // Like the button on a monitor, it does nothing until the relay opens.
  @objc func press() {
    guard !busy else { return }
    busy = true
    Task { @MainActor in
      defer { busy = false }
      if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        let cycle = energize()
        hum(cycle)()
        try? await Task.sleep(for: .seconds(cycle.seconds))
        return
      }
      guard CGPreflightScreenCaptureAccess() else {
        askForScreenRecording()
        return
      }
      do {
        // Capture only lists an app once it has windows, and the tubes' own
        // windows have to stay out of what they draw.
        let tubes = NSScreen.screens.map(Tube.init)
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let me = content.applications.filter { $0.processID == getpid() }
        try await withThrowingTaskGroup(of: Void.self) { group in
          for tube in tubes { group.addTask { try await tube.warmUp(content, excluding: me) } }
          try await group.waitForAll()
        }
        let recording = try await record(content)
        let cycle = energize()
        let sound = hum(cycle)
        let closed = ProcessInfo.processInfo.systemUptime
        sound()
        for tube in tubes { tube.degauss(cycle, closed: closed) }
        try? await Task.sleep(for: .seconds(cycle.seconds))
        for tube in tubes { tube.stop() }
        try? await Task.sleep(for: .seconds(0.5))
        try await recording?.stopCapture()
      } catch {
        NSLog("Degauss: \(error)")
        askForScreenRecording()
      }
    }
  }

  // `--record <folder>` films the main display, degauss included, on every
  // press.
  private func record(_ content: SCShareableContent) async throws -> SCStream? {
    guard let flag = CommandLine.arguments.firstIndex(of: "--record"),
      CommandLine.arguments.indices.contains(flag + 1),
      let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() })
    else { return nil }
    let folder = URL(fileURLWithPath: CommandLine.arguments[flag + 1])
    let configuration = SCStreamConfiguration()
    configuration.width = display.width
    configuration.height = display.height
    configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
    configuration.capturesAudio = true
    let stream = SCStream(
      filter: SCContentFilter(display: display, excludingWindows: []), configuration: configuration, delegate: nil)
    let output = SCRecordingOutputConfiguration()
    output.outputURL = folder.appendingPathComponent("degauss-\(Int(Date().timeIntervalSince1970)).mov")
    output.outputFileType = .mov
    try stream.addRecordingOutput(SCRecordingOutput(configuration: output, delegate: self))
    try await stream.startCapture()
    try? await Task.sleep(for: .seconds(0.3))
    return stream
  }

  private func askForScreenRecording() {
    CGRequestScreenCaptureAccess()
    let alert = NSAlert()
    alert.messageText = "Degauss needs to see the screen"
    alert.informativeText =
      "Turn on Degauss in System Settings > Privacy & Security > Screen & System Audio Recording, then quit and open Degauss again."
    alert.addButton(withTitle: "Open System Settings")
    alert.addButton(withTitle: "Later")
    NSApp.activate()
    if alert.runModal() == .alertFirstButtonReturn {
      NSWorkspace.shared.open(
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }
  }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
