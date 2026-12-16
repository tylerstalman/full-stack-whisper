import AVFoundation
import Cocoa
import CoreAudio

// A take owns the samples until the decoder is finished. The prepared audio unit
// owns no recording between takes and is stopped outside an explicit gesture.
final class AudioPath {
  private let io = DispatchQueue(label: "fm.fullstackcreator.whisper.mic", qos: .userInteractive)
  private var input: OpaquePointer?
  private var device: AudioDeviceID = 0
  private var rate = 0.0
  private var live: Recording?
  private var pump: DispatchSourceTimer?
  private var tmp = [Float](repeating: 0, count: 8192)
  private var level: Float = 0
  private var firstReported = false
  private var fallback = false
  private var lastBlock: UInt64 = 0
  private var invalid = false
  private var allowPrepare = false
  var routeChanged: ((Bool) -> Void)?
  private var overridden = false
  private var systemDevice: AudioDeviceID = 0
  private func displayRoute(_ laptop: Bool) {
    guard laptop != overridden else { return }
    overridden = laptop
    DispatchQueue.main.async { [weak self] in self?.routeChanged?(laptop) }
  }

  private func current() -> (AudioDeviceID, Double) {
    var dev: AudioDeviceID = 0
    var size = UInt32(MemoryLayout.size(ofValue: dev))
    var prop = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
    guard
      AudioObjectGetPropertyData(
        AudioObjectID(kAudioObjectSystemObject), &prop, 0, nil, &size, &dev) == 0, dev != 0
    else { return (0, 0) }
    systemDevice = dev
    dev = twPreferredInput(dev, UserDefaults.standard.bool(forKey: "quickMacMic") ? 1 : 0)
    prop.mSelector = kAudioDevicePropertyNominalSampleRate
    var rate = 0.0
    size = UInt32(MemoryLayout.size(ofValue: rate))
    AudioObjectGetPropertyData(dev, &prop, 0, nil, &size, &rate)
    return (dev, rate)
  }
  private func dispose() {
    if let input { twDestroy(input) }
    input = nil
    device = 0
    rate = 0
  }
  private func prepare() {
    guard live == nil else { return }
    if !allowPrepare {
      dispose()
      return
    }
    let (dev, hz) = current()
    if input != nil && dev == device && hz == rate && !invalid { return }
    dispose()
    invalid = false
    if dev != 0 {
      input = twPrepare(dev)
      device = dev
      rate = hz
      if let input, twRunning(input) != 0 { dispose() }
    }
    displayRoute(input != nil && device != systemDevice)
  }
  func configure(_ enabled: Bool, force: Bool = false) {
    io.async {
      self.allowPrepare = enabled
      if force { self.invalid = true }
      self.prepare()
    }
  }
  func installObservers() {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
    AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, io) {
      [weak self] _, _ in
      self?.invalid = true
      self?.prepare()
    }
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
    ) { [weak self] _ in
      self?.configure(AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, force: true)
    }
  }
  private func drain(_ take: Recording) {
    guard !fallback, let input else { return }
    while true {
      let count = tmp.withUnsafeMutableBufferPointer {
        Int(twRead(input, $0.baseAddress!, UInt32($0.count)))
      }
      guard count > 0 else { break }
      let block = tmp.prefix(count)
      take.samples.append(contentsOf: block)
      level = min(1, sqrt(block.reduce(Float.zero) { $0 + $1 * $1 } / Float(count)) * 10)
      lastBlock = DispatchTime.now().uptimeNanoseconds
    }
  }
  func begin(
    _ take: Recording, at pressed: UInt64, report: @escaping (Float, Double?, Bool) -> Void
  ) {
    io.async { [self] in
      guard !take.cancelled, self.live == nil else { return }
      self.allowPrepare = true
      if self.input == nil || self.invalid
        || self.overridden && twPreferredInput(self.systemDevice, 1) != self.device
      {
        self.prepare()
      }
      guard !take.cancelled else { return }
      self.live = take
      self.fallback = true
      self.level = 0
      self.firstReported = false
      if let input = self.input {
        take.rate = twRate(input)
        if twStart(input) == 0 { self.fallback = false } else { self.dispose() }
      }
      if self.fallback {
        self.displayRoute(false)
        guard !take.cancelled else { return }
        do { try take.start() } catch {
          self.live = nil
          DispatchQueue.main.async { report(0, nil, true) }
          return
        }
      }
      self.lastBlock = DispatchTime.now().uptimeNanoseconds
      let timer = DispatchSource.makeTimerSource(queue: self.io)
      self.pump = timer
      timer.schedule(deadline: .now(), repeating: .milliseconds(12), leeway: .milliseconds(1))
      timer.setEventHandler { [weak self] in
        guard let self, self.live === take, !take.cancelled else { return }
        self.drain(take)
        if !self.fallback { take.preparation?.observe(take.samples, rate: take.rate) }
        let first: UInt64
        if self.fallback {
          let (l, t, latest) = take.readMeter()
          self.level = l
          first = t
          self.lastBlock = max(self.lastBlock, latest)
        } else if let input = self.input {
          let ticks = twFirst(input)
          first = ticks == 0 ? 0 : UInt64(AVAudioTime.seconds(forHostTime: ticks) * 1e9)
        } else {
          return
        }
        let now = DispatchTime.now().uptimeNanoseconds
        let failed =
          (self.input.map { twFailed($0) != 0 } ?? false) || now - self.lastBlock > 2_000_000_000
        let latency: Double? =
          first > 0 && !self.firstReported ? Double(max(pressed, first) - pressed) / 1e6 : nil
        if latency != nil { self.firstReported = true }
        let value = self.level
        if failed {
          self.pump?.cancel()
          self.invalid = true
        }
        if failed || latency != nil || now / 40_000_000 != (now - 12_000_000) / 40_000_000 {
          DispatchQueue.main.async { report(value, latency, failed) }
        }
      }
      timer.resume()
    }
  }
  private func close(_ take: Recording, then done: (() -> Void)? = nil) {
    guard live === take else {
      done?()
      return
    }
    pump?.cancel()
    pump = nil
    if fallback {
      take.stop()
    } else if let input {
      twStop(input)
      drain(take)
      if twRunning(input) != 0 { invalid = true }
    }
    if done == nil {
      take.preparation?.cancel()
    } else if !fallback {
      take.preparation?.observe(take.samples, rate: take.rate, final: true)
    }
    // Final audio is immutable. Let recognition run alongside hardware teardown.
    done?()
    tmp.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
    live = nil
    // Drop all sample storage, including the real-time queue. Allocate a
    // fresh stopped unit in the background for the next press.
    dispose()
  }
  func end(_ take: Recording, then done: (() -> Void)? = nil) {
    take.cancelled = true
    io.async {
      self.close(take, then: done)
      self.prepare()
    }
  }
  func shutdown() {
    io.sync {
      allowPrepare = false
      if let live { close(live) }
      dispose()
    }
  }
}
