import Carbon.HIToolbox
import Cocoa

// Only the physical Globe key starts a gesture. Arrows and F keys also carry
// maskSecondaryFn, so checking the flag alone would capture ordinary typing.
struct GlobeGesture {
  enum Action: Equatable { case arm, lock, release, stop, abort }
  var down = false
  var space = false
  var pending = false
  var stopping = false
  mutating func handle(
    _ type: CGEventType, _ code: Int, _ flags: CGEventFlags,
    active: Bool, repeating: Bool = false
  ) -> (Bool, Action?) {
    let modified = !flags.intersection([.maskCommand, .maskShift, .maskControl, .maskAlternate])
      .isEmpty
    if type == .flagsChanged && code == kVK_Function {
      if flags.contains(.maskSecondaryFn) {
        guard !down else { return (true, nil) }
        guard !modified else { return (false, nil) }
        down = true
        pending = true
        stopping = active
        return (true, active ? nil : .arm)
      }
      guard down else { return (false, nil) }
      down = false
      defer {
        pending = false
        stopping = false
      }
      return (true, pending ? (stopping ? .stop : .release) : nil)
    }
    if code == kVK_Space && space {
      if type == .keyUp { space = false }
      return (true, nil)
    }
    if active && type == .keyDown && code == kVK_Escape {
      pending = false
      return (true, .abort)
    }
    guard down && pending else { return (false, nil) }
    if type == .keyDown && code == kVK_Space && !modified && !repeating {
      space = true
      pending = false
      return (true, stopping ? .stop : .lock)
    }
    if type == .keyDown || (type == .flagsChanged && modified) {
      pending = false
      return (false, stopping ? nil : .abort)
    }
    return (false, nil)
  }
}

extension Controller {
  func attachGlobe() -> Bool {
    guard AXIsProcessTrusted() else { return false }
    let mask = [CGEventType.flagsChanged, .keyDown, .keyUp].reduce(CGEventMask(0)) {
      $0 | (1 << $1.rawValue)
    }
    guard
      let tap = CGEvent.tapCreate(
        tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
        eventsOfInterest: mask,
        callback: { _, type, event, _ in
          let c = controller
          if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            c.gesture = GlobeGesture()
            if let t = c.globeTap { CGEvent.tapEnable(tap: t, enable: true) }
            DispatchQueue.main.async {
              if c.listening { c.cancel() }
            }
            return Unmanaged.passUnretained(event)
          }
          let key = Int(event.getIntegerValueField(.keyboardEventKeycode))
          guard
            c.gesture.down || c.gesture.space || key == kVK_Function
              || (key == kVK_Escape && c.active)
          else { return Unmanaged.passUnretained(event) }
          let (consume, action) = c.gesture.handle(
            type, key, event.flags, active: c.listening,
            repeating: event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
          if let action {
            let time = event.timestamp
            DispatchQueue.main.async { c.globeAction(action, at: time) }
          }
          return consume ? nil : Unmanaged.passUnretained(event)
        }, userInfo: nil)
    else { return false }
    globeTap = tap
    let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    return true
  }
  func globeAction(_ action: GlobeGesture.Action, at time: UInt64) {
    guard globeTap != nil else { return }
    if busy && action != .abort { return }
    switch action {
    case .arm:
      start(at: time)
    case .lock:
      if !listening { start(at: time) }
    case .release:
      if listening {
        if Date().timeIntervalSince(began) < 0.18 { cancel() } else { finish(at: time) }
      }
    case .stop:
      if listening { finish(at: time) }
    case .abort:
      cancel()
    }
  }
}
