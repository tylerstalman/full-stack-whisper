import AVFoundation
import Carbon.HIToolbox
import Cocoa
import ServiceManagement
import SwiftUI

let defaults = UserDefaults.standard
let keys = ["Fn + Space", "⌃ ⇧ Space", "⌥ ⇧ D", "⌃ ⌥ D"]
let combinations = [
  (kVK_Space, controlKey | shiftKey), (kVK_Space, controlKey | shiftKey),
  (kVK_ANSI_D, optionKey | shiftKey), (kVK_ANSI_D, controlKey | optionKey),
]
func register(_ id: UInt32, _ key: Int, _ mods: Int) -> EventHotKeyRef? {
  var ref: EventHotKeyRef?
  RegisterEventHotKey(
    UInt32(key), UInt32(mods), EventHotKeyID(signature: 0x5457_4D43, id: id),
    GetApplicationEventTarget(), 0, &ref)
  return ref
}
func copyText(_ s: String) {
  let p = NSPasteboard.general
  p.clearContents()
  p.setString(s, forType: .string)
}
func focus() -> AXUIElement? {
  var obj: CFTypeRef?
  let system = AXUIElementCreateSystemWide()
  AXUIElementSetMessagingTimeout(system, 0.10)
  guard AXIsProcessTrusted(),
    AXUIElementCopyAttributeValue(
      system, kAXFocusedUIElementAttribute as CFString, &obj) == .success,
    let obj
  else { return nil }
  let focused = obj as! AXUIElement
  AXUIElementSetMessagingTimeout(focused, 0.10)
  return focused
}
func secure(_ el: AXUIElement?) -> Bool {
  guard let el else { return false }
  var val: CFTypeRef?
  AXUIElementCopyAttributeValue(el, kAXSubroleAttribute as CFString, &val)
  return val as? String == "AXSecureTextField"
}
func isBrowser(_ id: String?) -> Bool {
  guard let id = id?.lowercased() else { return false }
  return [
    "com.apple.safari", "com.google.chrome", "org.mozilla.firefox", "com.microsoft.edgemac",
    "com.brave.browser", "company.thebrowser.browser", "company.thebrowser.dia", "com.openai.atlas",
    "com.vivaldi.vivaldi", "com.operasoftware.opera", "org.chromium.chromium",
    "app.zen-browser.zen", "com.duckduckgo.macos.browser", "com.kagi.kagimacOS".lowercased(),
  ].contains(where: id.hasPrefix)
}
func isMessages(_ id: String?) -> Bool {
  switch id?.lowercased() {
  case "com.apple.mobilesms", "com.apple.ichat": return true
  default: return false
  }
}

// Messages can replace its empty placeholder with a new accessibility object.
// Compare the composer and conversation, without reading the draft or transcript.
struct MessageTarget: Equatable {
  let window: String
  let help: String
  var identified: Bool { !window.isEmpty || !help.isEmpty }
  static func read(_ field: AXUIElement?, pid: pid_t) -> MessageTarget? {
    guard let field else { return nil }
    func attr(_ el: AXUIElement, _ key: String) -> CFTypeRef? {
      var value: CFTypeRef?
      guard AXUIElementCopyAttributeValue(el, key as CFString, &value) == .success else {
        return nil
      }
      return value
    }
    var owner: pid_t = 0
    guard AXUIElementGetPid(field, &owner) == .success, owner == pid,
      attr(field, kAXIdentifierAttribute) as? String == "messageBodyField"
    else { return nil }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.1)
    var title = ""
    if let window = attr(app, kAXFocusedWindowAttribute) {
      let focused = window as! AXUIElement
      AXUIElementSetMessagingTimeout(focused, 0.1)
      title = attr(focused, kAXTitleAttribute) as? String ?? ""
    }
    return MessageTarget(window: title, help: attr(field, kAXHelpAttribute) as? String ?? "")
  }
  static func matches(_ before: MessageTarget?, _ after: MessageTarget?, sameField: Bool) -> Bool {
    guard let before, let after, before == after else { return false }
    return sameField || before.identified
  }
}

func insert(_ s: String, into el: AXUIElement?, nativePaste: Bool) -> Bool {
  // Native paste updates the Messages draft model and browser input events.
  // A direct selected-text write can report success without updating the composer.
  if !nativePaste, let el,
    AXUIElementSetAttributeValue(el, kAXSelectedTextAttribute as CFString, s as CFString)
      == .success
  {
    return true
  }
  guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: true),
    let up = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: false)
  else { return false }
  let pb = NSPasteboard.general
  let old = (pb.pasteboardItems ?? []).map { item in
    let new = NSPasteboardItem()
    for type in item.types {
      if let data = item.data(forType: type) { new.setData(data, forType: type) }
    }
    return new
  }
  copyText(s)
  let count = pb.changeCount
  down.flags = .maskCommand
  up.flags = .maskCommand
  down.post(tap: .cgSessionEventTap)
  up.post(tap: .cgSessionEventTap)
  DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
    guard count == pb.changeCount else { return }
    pb.clearContents()
    if !old.isEmpty { pb.writeObjects(old) }
  }
  return true
}
final class Controller: NSObject, ObservableObject, NSApplicationDelegate {
  @Published var phase = "Ready"
  @Published var mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
  @Published var access = AXIsProcessTrusted()
  @Published var shortcut = defaults.integer(forKey: "shortcut")
  @Published var globeReady = false
  var globeTap: CFMachPort?
  var gesture = GlobeGesture()
  let microphone = AudioPath()
  @Published var firstAudioMS: Int?
  @Published var lastDeliveryMS: Int?
  @Published var laptopMic = false
  @Published var quickMacMic = defaults.bool(forKey: "quickMacMic") {
    didSet {
      defaults.set(quickMacMic, forKey: "quickMacMic")
      microphone.configure(mic, force: true)
    }
  }
  var pressedAt: UInt64 = 0
  var currentKeys: String { shortcut == 0 && !globeReady ? keys[1] : keys[shortcut] }
  @Published var registered = false
  @Published var history = [Clip]()
  @Published var snippets = Snippet.load() {
    didSet {
      if let data = try? JSONEncoder().encode(snippets) { defaults.set(data, forKey: "snippets") }
    }
  }
  @Published var writing = false
  @Published var draft = ""
  @Published var before = ""
  @Published var editStatus = ""
  var revisionID = UUID()
  let localWriter = LocalWriter()
  var pasteKey: EventHotKeyRef?, copyKey: EventHotKeyRef?, editKey: EventHotKeyRef?
  var destination = "", bundle = ""
  var style: Style = .natural
  var large = false
  var readiness: String {
    if phase != "Ready" { return phase }
    if !Model.selected.ready { return "Choose a speech model" }
    if !mic { return "Microphone off" }
    if !registered { return "Shortcut unavailable" }
    if !access { return "Manual paste" }
    return "Ready"
  }
  @Published var level = Float(0)
  @Published var seconds = 0
  @Published var scratch = ""
  static let modelsTab = 4
  let models = ModelStore()
  @Published var tab = 0
  @Published var login = SMAppService.mainApp.status == .enabled
  @Published var notice = ""
  let worker = Worker()
  var window: NSWindow!, hud: NSPanel!, item: NSStatusItem!
  var key: EventHotKeyRef?, escape: EventHotKeyRef?
  var capture: Recording?
  var target: pid_t = 0
  var element: AXUIElement?
  var messageTarget: MessageTarget?
  var began = Date(), held = false, busy = false, generation = 0
  private var hide: Task<Void, Never>?
  @Published private(set) var fading = false
  private(set) var confirmation = false
  var listening: Bool { capture != nil }
  var active: Bool { listening || busy }
  func applicationDidFinishLaunching(_ notification: Notification) {
    if CommandLine.arguments.contains("--browser-test") {
      browserTest()
      DispatchQueue.main.asyncAfter(deadline: .now() + 8) { NSApp.terminate(nil) }
      return
    }
    microphone.routeChanged = { [weak self] on in
      self?.laptopMic = on
      self?.firstAudioMS = nil
    }
    microphone.installObservers()
    microphone.configure(mic)
    if !Model.selected.ready {
      if Model.large.ready || Model.turbo.ready {
        defaults.set(Model.large.ready, forKey: "large")
      } else {
        tab = Controller.modelsTab
      }
    }
    if Model.selected.ready { warmSpeech() }
    models.onInstall = { [weak self] model in
      guard let self, model != .editor, !self.active else { return }
      self.select(model)
      self.tab = 0
      self.show()
    }
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    icon()
    let menu = NSMenu()
    for (name, action) in [
      ("Full Stack Whisper…", #selector(show)), ("Copy Last Dictation", #selector(copyLast)),
      ("Quit Full Stack Whisper", #selector(quit)),
    ] {
      let entry = menu.addItem(withTitle: name, action: action, keyEquivalent: "")
      entry.target = self
    }
    item.menu = menu
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 710, height: 640),
      styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered,
      defer: false)
    window.title = "Full Stack Whisper"
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.isMovableByWindowBackground = true
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = NSHostingView(rootView: Home(c: self))
    window.center()
    hud = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 310, height: 62),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    hud.isFloatingPanel = true
    hud.level = .statusBar
    hud.backgroundColor = .clear
    hud.isOpaque = false
    hud.hasShadow = false
    hud.animationBehavior = .none
    hud.hidesOnDeactivate = false
    hud.ignoresMouseEvents = true
    hud.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    hud.contentView = NSHostingView(rootView: Overlay(c: self))
    var events = [
      EventTypeSpec(
        eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
      EventTypeSpec(
        eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
    ]
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, _ in
        var id = EventHotKeyID()
        GetEventParameter(
          event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
          MemoryLayout<EventHotKeyID>.size, nil, &id)
        let down = GetEventKind(event) == kEventHotKeyPressed
        if id.id >= 3 {
          let code = id.id
          if !down {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { controller.recover(code) }
          }
          return noErr
        }
        if id.id == 2 { if down { controller.cancel() } } else { controller.press(down) }
        return noErr
      }, 2, &events, nil, nil)
    setupRecovery()
    bind(shortcut)
    Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      guard let self else { return }
      let a = AXIsProcessTrusted()
      let m = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
      if self.access != a {
        self.access = a
        if self.shortcut == 0 { self.bind(0) }
      }
      if self.mic != m {
        self.mic = m
        if !m && self.listening { self.cancel() }
      }
      self.microphone.configure(m)
    }
    if !Model.selected.ready || !mic || !access || !registered || !defaults.bool(forKey: "opened") {
      show()
    }
    defaults.set(true, forKey: "opened")
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    show()
    return true
  }
  func applicationWillTerminate(_ n: Notification) {
    microphone.shutdown()
    worker.queue.async {
      if self.worker.process?.isRunning == true { self.worker.process?.terminate() }
    }
  }
  @objc func show() {
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }
  @objc func quit() { NSApp.terminate(nil) }
  @objc func copyLast() {
    if let last = history.first {
      copyText(last.text)
      toast("Copied")
    } else {
      toast("No recent dictation")
    }
  }
  func icon() {
    item.button?.image = NSImage(
      systemSymbolName: listening ? "record.circle.fill" : "waveform",
      accessibilityDescription: "Full Stack Whisper")
  }
  func bind(_ index: Int) {
    guard combinations.indices.contains(index) else {
      bind(0)
      return
    }
    if let key {
      UnregisterEventHotKey(key)
      self.key = nil
    }
    if let tap = globeTap {
      CFMachPortInvalidate(tap)
      globeTap = nil
    }
    gesture = GlobeGesture()
    globeReady = false
    shortcut = index
    defaults.set(index, forKey: "shortcut")
    if index == 0 && attachGlobe() {
      globeReady = true
      registered = true
      return
    }
    let pair = combinations[index]
    key = register(1, pair.0, pair.1)
    registered = key != nil
  }
  func browserTest() {
    guard let url = Bundle.main.url(forResource: "Try", withExtension: "html") else { return }
    let marker =
      "test-" + String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(10))
    let targetURL = FileManager.default.temporaryDirectory.appendingPathComponent(
      "Full-Stack-Whisper-" + marker + ".html")
    do {
      let template = try String(contentsOf: url, encoding: .utf8)
      let page = template.replacingOccurrences(
        of: "Browser test</title>", with: "Browser test " + marker + "</title>")
      try page.write(to: targetURL, atomically: true, encoding: .utf8)
    } catch {
      toast("Couldn’t open test page")
      return
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 600) {
      try? FileManager.default.removeItem(at: targetURL)
    }
    NSWorkspace.shared.open(targetURL)
    if AXIsProcessTrusted() { probePage(marker, attempts: 25) }
  }
  func permission(_ audio: Bool) {
    if audio && AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
      AVCaptureDevice.requestAccess(for: .audio) { v in DispatchQueue.main.async { self.mic = v } }
      return
    }
    if !audio {
      _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }
    NSWorkspace.shared.open(
      URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_"
          + (audio ? "Microphone" : "Accessibility"))!)
  }
  func press(_ down: Bool) {
    if down {
      if held || busy { return }
      if listening {
        finish()
        return
      }
      start()
      held = listening
    } else if held {
      held = false
      if listening && Date().timeIntervalSince(began) > 0.38 { finish() }
    }
  }
  func present(confirmation: Bool = false) {
    // An immediate second take must never inherit the previous take's fade or dismissal.
    hide?.cancel()
    hide = nil
    self.confirmation = confirmation
    fading = false
    if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
      ?? NSScreen.main
    {
      hud.setFrameOrigin(
        NSPoint(x: screen.visibleFrame.midX - 155, y: screen.visibleFrame.minY + 36))
    }
    hud.orderFrontRegardless()
  }
  func toast(_ msg: String, confirmation: Bool = false) {
    guard !active else { return }
    phase = msg
    present(confirmation: confirmation)
    hide = Task { @MainActor [weak self] in
      do {
        if confirmation {
          try await Task.sleep(for: .milliseconds(350))
          if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            withAnimation(.easeOut(duration: 0.15)) { self?.fading = true }
            try await Task.sleep(for: .milliseconds(150))
          }
        } else {
          try await Task.sleep(for: .milliseconds(2200))
        }
        try Task.checkCancellation()
        self?.hud.orderOut(nil)
        self?.phase = "Ready"
      } catch { /* A new presentation superseded this one. */  }
    }
  }
  func warmSpeech() {
    let quality = Model.selected == .large
    worker.queue.async {
      if self.worker.process?.isRunning == true {
        if self.worker.currentLarge == quality { return }
        self.worker.input.closeFile()
        self.worker.process = nil
      }
      try? self.worker.start(large: quality)
    }
  }
  func select(_ model: Model) {
    guard !active, model != .editor else { return }
    guard model.ready else {
      tab = Self.modelsTab
      return
    }
    defaults.set(model == .large, forKey: "large")
    warmSpeech()
  }
  func start(at keyTime: UInt64 = DispatchTime.now().uptimeNanoseconds) {
    guard !active else { return }
    guard Model.selected.ready else {
      tab = Self.modelsTab
      show()
      return
    }
    guard mic else {
      show()
      permission(true)
      return
    }
    guard !IsSecureEventInputEnabled() else {
      toast("Secure input • paused")
      return
    }
    let r = Recording()
    large = defaults.bool(forKey: "large")
    r.preparation = Preparation(
      worker, words: defaults.string(forKey: "words") ?? starter, large: large)
    capture = r
    let now = DispatchTime.now().uptimeNanoseconds
    pressedAt = keyTime > 0 && keyTime <= now && now - keyTime < 10_000_000_000 ? keyTime : now
    // Dispatch hardware start before looking up the destination, dictionary or UI.
    microphone.begin(r, at: pressedAt) { [weak self, weak r] power, latency, failed in
      guard let self, let r, self.capture === r else { return }
      if failed {
        self.cancel("Check your microphone")
        return
      }
      if let latency {
        self.firstAudioMS = Int(latency.rounded())
        self.phase = "Listening"
      }
      self.level = power
      let elapsed = Int(Date().timeIntervalSince(self.began))
      if self.seconds != elapsed { self.seconds = elapsed }
      if elapsed >= 600 { self.finish() }
    }
    began = Date()
    seconds = 0
    level = 0
    phase = "Starting"
    notice = ""
    let app = NSWorkspace.shared.frontmostApplication
    target = app?.processIdentifier ?? -1
    destination = app?.localizedName ?? "Dictation"
    bundle = app?.bundleIdentifier ?? ""
    style = Style.pick(
      Style(rawValue: defaults.string(forKey: "style") ?? "") ?? .automatic, app: bundle)
    element = nil
    messageTarget = nil
    icon()
    present()
    escape = register(2, kVK_Escape, 0)
    if target != getpid() {
      // Bound calls to an unresponsive app. Input starts in parallel.
      element = focus()
      if secure(element) || IsSecureEventInputEnabled() {
        cancel("Secure input • paused")
        return
      }
      if isMessages(bundle) { messageTarget = MessageTarget.read(element, pid: target) }
    }
  }
  func releaseKey() {
    if let escape {
      UnregisterEventHotKey(escape)
      self.escape = nil
    }
  }
  func cancel(_ message: String = "Cancelled") {
    guard active else { return }
    messageTarget = nil
    generation += 1
    if let capture { microphone.end(capture) }
    capture = nil
    busy = false
    held = false
    releaseKey()
    icon()
    toast(message)
  }
  func finish(at released: UInt64 = DispatchTime.now().uptimeNanoseconds) {
    guard let rec = capture else { return }
    let now = DispatchTime.now().uptimeNanoseconds
    let started =
      released > 0 && released <= now && now - released < 10_000_000_000 ? released : now
    let ready = DispatchGroup()
    ready.enter()
    microphone.end(rec) { ready.leave() }
    capture = nil
    busy = true
    held = false
    icon()
    phase = "Transcribing"
    let token = generation
    let words = defaults.string(forKey: "words") ?? starter
    let rules = defaults.string(forKey: "rules") ?? fixes
    let polish = (defaults.object(forKey: "polish") as? Bool ?? true) && style != .raw
    let quality = large
    ready.notify(queue: worker.queue) {
      let result = try? rec.preparation?.result(rec, words: words, large: quality)
      DispatchQueue.main.async {
        guard self.generation == token else { return }
        self.busy = false
        defer { self.messageTarget = nil }
        self.releaseKey()
        guard let result else {
          self.toast("Engine error • try again")
          return
        }
        let raw = result.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = raw.lowercased().trimmingCharacters(
          in: .punctuationCharacters.union(.whitespacesAndNewlines))
        if ["🎵", "🎶", "♪"].contains(raw)
          || ["[music]", "(music)", "[silence]", "[applause]"].contains(raw.lowercased())
          || normalized.isEmpty && !raw.isEmpty
        {
          self.toast("No speech detected")
          return
        }
        let edited =
          self.style == .raw ? raw : clean(raw, words: words, rules: rules, polish: polish)
        let text = spokenFormat(edited, style: self.style, snippets: self.snippets)
        guard !text.isEmpty else {
          self.toast("No speech detected")
          return
        }
        self.deliver(text, raw: raw)
        if self.confirmation {
          self.lastDeliveryMS = Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000)
        } else {
          self.lastDeliveryMS = nil
        }
      }
    }
  }
  func deliver(_ text: String, raw: String) {
    history = Array(([Clip(text: text, raw: raw, app: destination)] + history).prefix(20))
    let same = NSWorkspace.shared.frontmostApplication?.processIdentifier == target
    if target == getpid() && tab == 0 && same {
      scratch += (scratch.isEmpty ? "" : " ") + text
      toast("Added to scratchpad", confirmation: true)
      return
    }
    if same && target == getpid() && tab == 3 {
      if !writing && !draft.isEmpty { revise(text) } else if !writing { draft = text }
      toast("Editor • see preview")
      return
    }
    let now = focus()
    let messages = isMessages(bundle)
    let sameField = element != nil && now != nil && CFEqual(element!, now!)
    var changed = element != nil && !sameField
    if messages && same {
      let current = MessageTarget.read(now, pid: target)
      if messageTarget != nil || current != nil {
        changed = !MessageTarget.matches(messageTarget, current, sameField: sameField)
      } else {
        // Never paste a body into a recipient field or an unidentified control.
        changed = true
      }
    }
    if !same || secure(now) || IsSecureEventInputEnabled() || changed {
      toast(pasteKey != nil ? "Focus changed • ⌃⌘V" : "Focus changed • Recents")
      return
    }
    let nativePaste = messages || isBrowser(bundle)
    if AXIsProcessTrusted() && (!nativePaste || (element != nil && now != nil))
      && insert(text, into: now, nativePaste: nativePaste)
    {
      toast(nativePaste ? "Paste sent" : "Done", confirmation: true)
      return
    }
    copyText(text)
    toast("Copied • press ⌘V")
  }
}
signal(SIGPIPE, SIG_IGN)
if CommandLine.arguments.dropFirst().first == "--self-test" {
  try selfTest(CommandLine.arguments.dropFirst(2).first)
  exit(0)
}
let app = NSApplication.shared
let controller = Controller()
app.delegate = controller
app.setActivationPolicy(.accessory)
let main = NSMenu()
let edit = NSMenu()
main.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
for (title, selector, k) in [
  ("Undo", "undo:", "z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"),
  ("Select All", "selectAll:", "a"), ("Close", "performClose:", "w"),
] {
  edit.addItem(withTitle: title, action: NSSelectorFromString(selector), keyEquivalent: k)
}
app.mainMenu = main
app.run()
