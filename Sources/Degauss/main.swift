import AppKit
import Carbon.HIToolbox
import CoreMedia
import ScreenCaptureKit
import ServiceManagement

// A menu bar app. Opening it, opening it again, its menu and Control-Option-
// Shift-Command-D all press the degauss button. Its menu and Control-Option-
// Shift-Command-M turn the cursor into a magnet.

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
  private let magnet = NSMenuItem(title: "Magnet Cursor", action: #selector(toggleMagnet), keyEquivalent: "m")
  private var hotKeys: [EventHotKeyRef?] = []
  private var busy = false
  private var tubes: [Tube] = []
  private var lit: Task<Void, Error>?
  private var recording: SCStream?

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
    magnet.keyEquivalentModifierMask = [.control, .option, .shift, .command]
    menu.addItem(magnet)
    menu.addItem(.separator())
    menu.addItem(login)
    menu.addItem(NSMenuItem(title: "Quit Degauss", action: #selector(NSApp.terminate), keyEquivalent: "q"))
    item.menu = menu

    var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, app in
        var key = EventHotKeyID()
        GetEventParameter(
          event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
          MemoryLayout<EventHotKeyID>.size, nil, &key)
        let app = Unmanaged<App>.fromOpaque(app!).takeUnretainedValue()
        if key.id == 2 { app.toggleMagnet() } else { app.press() }
        return noErr
      }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), nil)
    registerHotKeys()
    DistributedNotificationCenter.default().addObserver(
      self, selector: #selector(registerHotKeys),
      name: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil)

    press()
  }

  // Hot keys name a key, not a letter, so this finds the keys that type "d"
  // and "m" in the current layout, such as H for "d" on a QWERTY keyboard set
  // to Dvorak.
  @objc private func registerHotKeys() {
    let source = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
    let data = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
    let layout = data.map { CFDataGetBytePtr(Unmanaged<CFData>.fromOpaque($0).takeUnretainedValue())! }
    func key(typing letter: Unicode.Scalar, else fallback: Int) -> UInt32 {
      guard let layout else { return UInt32(fallback) }
      return (0..<128).first { key in
        var dead: UInt32 = 0
        var length = 0
        var typed = [UniChar](repeating: 0, count: 4)
        UCKeyTranslate(
          UnsafeRawPointer(layout).assumingMemoryBound(to: UCKeyboardLayout.self), UInt16(key),
          UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
          &dead, typed.count, &length, &typed)
        return length == 1 && typed[0] == UniChar(letter.value)
      }.map(UInt32.init) ?? UInt32(fallback)
    }
    for hotKey in hotKeys { UnregisterEventHotKey(hotKey) }
    hotKeys = [key(typing: "d", else: kVK_ANSI_D), key(typing: "m", else: kVK_ANSI_M)].enumerated().map { id, code in
      var hotKey: EventHotKeyRef?
      RegisterEventHotKey(
        code, UInt32(controlKey | optionKey | shiftKey | cmdKey),
        EventHotKeyID(signature: OSType(0x4447_5353), id: UInt32(id + 1)), GetApplicationEventTarget(), 0, &hotKey)
      return hotKey
    }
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
      defer {
        busy = false
        darkenIfIdle()
      }
      if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && tubes.isEmpty {
        let cycle = energize()
        hum(cycle)()
        try? await Task.sleep(for: .seconds(cycle.seconds))
        return
      }
      do {
        try await light()
        let cycle = energize()
        let sound = hum(cycle)
        let closed = ProcessInfo.processInfo.systemUptime
        sound()
        for tube in tubes { tube.degauss(cycle, closed: closed) }
        try? await Task.sleep(for: .seconds(cycle.seconds))
        for tube in tubes { tube.settle() }
      } catch {
        NSLog("Degauss: \(error)")
      }
    }
  }

  @objc func toggleMagnet() {
    magnet.state = magnet.state == .on ? .off : .on
    Task { @MainActor in
      if magnet.state == .on {
        do { try await light() } catch {
          magnet.state = .off
          return
        }
      }
      for tube in tubes { tube.magnet = magnet.state == .on }
      if magnet.state == .off { try? await Task.sleep(for: .seconds(moveSeconds)) }
      darkenIfIdle()
    }
  }

  // Puts a tube over every display, once.
  private func light() async throws {
    if lit == nil {
      lit = Task { @MainActor in
        guard CGPreflightScreenCaptureAccess() else {
          askForScreenRecording()
          throw CancellationError()
        }
        do {
          // Capture only lists the tubes' windows once they exist, and they
          // have to stay out of what they draw.
          let tubes = NSScreen.screens.map(Tube.init)
          self.tubes = tubes
          let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
          let own = content.windows.filter { window in tubes.contains { $0.windowID == window.windowID } }
          try await withThrowingTaskGroup(of: Void.self) { group in
            for tube in tubes { group.addTask { try await tube.warmUp(content, excluding: own) } }
            try await group.waitForAll()
          }
          for tube in tubes { tube.start() }
          recording = try await record()
        } catch {
          askForScreenRecording()
          throw error
        }
      }
    }
    do {
      try await lit!.value
    } catch {
      darken()
      throw error
    }
  }

  // Tubes stay up while the magnet is on or has left blotches.
  private func darkenIfIdle() {
    if !busy && magnet.state == .off && !tubes.contains(where: \.magnetized) { darken() }
  }

  private func darken() {
    recording?.stopCapture { _ in }
    recording = nil
    for tube in tubes { tube.stop() }
    tubes = []
    lit = nil
  }

  // `--record <folder>` films the main display whenever the tubes are up.
  private func record() async throws -> SCStream? {
    guard let flag = CommandLine.arguments.firstIndex(of: "--record"),
      CommandLine.arguments.indices.contains(flag + 1)
    else { return nil }
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() })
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
