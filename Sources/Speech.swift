import AVFoundation
import Cocoa

let starter = """
  Tyler Stalman
  David Altizer
  Full Stack Creator
  The Stalman Podcast
  Final Cut Pro
  DaVinci Resolve
  Lightroom
  Riverside
  YouTube
  ChatGPT
  Blackmagic
  Lumix
  Sony
  ISO
  LUTs
  FaceTime
  AirPods
  MacBook Pro
  Hasselblad
  Fujifilm
  RØDE
  ProRes
  SwiftUI
  Codex
  Full Stack Whisper
  """
let fixes = """
  Tyler Stallman = Tyler Stalman
  fullstack creator = Full Stack Creator
  full-stack creator = Full Stack Creator
  David Altiser = David Altizer
  Da Vinci Resolve = DaVinci Resolve
  light room classic = Lightroom Classic
  chat g p t = ChatGPT
  B roll = B-roll
  A roll = A-roll
  """
func clean(_ raw: String, words: String, rules: String, polish: Bool) -> String {
  var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
  func sub(_ pat: String, _ val: String) {
    s = s.replacingOccurrences(of: pat, with: val, options: [.regularExpression, .caseInsensitive])
  }
  if polish {
    sub(#"(?<!\w)(?:u+m+|u+h+|erm+|uhm+)(?!\w)[,.]?\s*"#, "")
    sub(#"\b(I|we|the|a|and|to|my|you|it|is)(?:,?\s+\1)+\b"#, "$1")
    sub(#"[,.;]?\s*\bnew paragraph\b[,.]?\s*"#, "\n\n")
    sub(#"[,.;]?\s*\bnew line\b[,.]?\s*"#, "\n")
    sub(#"[ \t]+([.,?!])"#, "$1")
    sub(#"[ \t]{2,}"#, " ")
    s = s.trimmingCharacters(in: .whitespacesAndNewlines)
    if let c = s.first, c.isLowercase,
      !["iPhone", "iPad", "macOS", "iOS", "iCloud", "iMessage"].contains(where: s.hasPrefix)
    {
      s = c.uppercased() + s.dropFirst()
    }
  }
  func replace(_ lhs: String, _ rhs: String) {
    guard !lhs.isEmpty else { return }
    sub(
      "(?<![\\w])" + NSRegularExpression.escapedPattern(for: lhs) + "(?![\\w])",
      NSRegularExpression.escapedTemplate(for: rhs))
  }
  for l in rules.split(separator: "\n") {
    let pair = l.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
    if pair.count == 2 { replace(pair[0], pair[1]) }
  }
  for word in words.split(separator: "\n") {
    let w = word.trimmingCharacters(in: .whitespaces)
    replace(w, w)
  }
  return s
}

final class Worker {
  var process: Process?
  var input: FileHandle!, output: FileHandle!
  let queue = DispatchQueue(label: "fm.fullstackcreator.whisper.listen", qos: .userInitiated)
  var currentLarge = false
  func start(_ cpu: Bool = false, large: Bool = false) throws {
    currentLarge = large
    let p = Process()
    let i = Pipe()
    let o = Pipe()
    let root = Bundle.main.bundleURL.appendingPathComponent("Contents")
    p.executableURL = root.appendingPathComponent("MacOS/Listen")
    p.arguments =
      [
        (large ? Model.large : Model.turbo).location.path,
        root.appendingPathComponent("Frameworks").path,
      ] + (cpu ? ["cpu"] : [])
    p.standardInput = i
    p.standardOutput = o
    p.standardError = FileHandle.nullDevice
    try p.run()
    input = i.fileHandleForWriting
    output = o.fileHandleForReading
    process = p
  }
  func decode(
    _ samples: [Float], _ words: String, cpu: Bool = false, large: Bool = false,
    preview: EarlyPass? = nil
  ) throws
    -> String
  {
    do {
      if process?.isRunning == true && large != currentLarge {
        input.closeFile()
        process = nil
      }
      if process?.isRunning != true { try start(cpu, large: large) }
      let prompt = Data(
        (words.split(separator: "\n").prefix(48).joined(separator: ", ") + ".").utf8.prefix(600))
      if preview?.cancelled == true { return "" }
      let length = UInt32(samples.count) | (preview == nil ? 0 : 0x8000_0000)
      var packet = [length, UInt32(prompt.count)].withUnsafeBytes { Data($0) }
      packet.append(prompt)
      samples.withUnsafeBytes { packet.append(contentsOf: $0) }
      try input.write(contentsOf: packet)
      preview?.attach(input)
      defer { preview?.detach() }
      let header = output.readData(ofLength: 4)
      guard header.count == 4 else { throw CocoaError(.fileReadUnknown) }
      let size = Int(header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
      guard size < 1_000_000 else { throw CocoaError(.fileReadCorruptFile) }
      let body = output.readData(ofLength: size)
      guard body.count == size else { throw CocoaError(.fileReadUnknown) }
      return String(decoding: body, as: UTF8.self)
    } catch {
      if process?.isRunning == true { process?.terminate() }
      process = nil
      if preview != nil { throw error }
      if !cpu { return try decode(samples, words, cpu: true, large: large) }
      throw error
    }
  }
}

final class Recording {
  // Compatibility path for devices that do not expose mono Float32 via HAL.
  private var engine: AVAudioEngine?
  private var stopped = false
  private var first: UInt64 = 0, last: UInt64 = 0
  var cancelled: Bool {
    get {
      lock.lock()
      defer { lock.unlock() }
      return stopped
    }
    set {
      lock.lock()
      stopped = newValue
      lock.unlock()
    }
  }
  let lock = NSLock()
  var preparation: Preparation?
  var samples = [Float]()
  var meter: Float = 0
  var rate = 0.0
  func start() throws {
    let engine = AVAudioEngine()
    self.engine = engine
    let node = engine.inputNode
    let fmt = node.outputFormat(forBus: 0)
    guard fmt.channelCount > 0, fmt.sampleRate > 0, fmt.commonFormat == .pcmFormatFloat32 else {
      throw CocoaError(.fileReadUnknown)
    }
    rate = fmt.sampleRate
    node.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [weak self] buffer, _ in
      guard let self, let data = buffer.floatChannelData?[0] else { return }
      let block = UnsafeBufferPointer(start: data, count: Int(buffer.frameLength))
      lock.lock()
      defer { lock.unlock() }
      guard !stopped else { return }
      last = DispatchTime.now().uptimeNanoseconds
      if first == 0 { first = last }
      if samples.count < Int(rate * 600) { samples.append(contentsOf: block) }
      meter = min(
        1, sqrt(block.reduce(Float.zero) { $0 + $1 * $1 } / Float(max(1, block.count))) * 10)
    }
    try engine.start()
  }
  func readMeter() -> (Float, UInt64, UInt64) {
    lock.lock()
    defer { lock.unlock() }
    return (meter, first, last)
  }
  func stop() {
    engine?.stop()
    engine?.inputNode.removeTap(onBus: 0)
    engine = nil
  }
  func audio() -> [Float] {
    lock.lock()
    defer { lock.unlock() }
    return Recording.resample(samples, rate: rate)
  }
  static func resample(_ samples: [Float], rate: Double) -> [Float] {
    guard !samples.isEmpty,
      let src = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
      let dst = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1),
      let converter = AVAudioConverter(from: src, to: dst),
      let a = AVAudioPCMBuffer(pcmFormat: src, frameCapacity: UInt32(samples.count)),
      let b = AVAudioPCMBuffer(
        pcmFormat: dst, frameCapacity: UInt32(Double(samples.count) * 16000 / rate) + 1024)
    else { return [] }
    a.frameLength = a.frameCapacity
    a.floatChannelData![0].update(from: samples, count: samples.count)
    var sent = false
    let result = converter.convert(to: b, error: nil) { _, flag in
      if sent {
        flag.pointee = .endOfStream
        return nil
      }
      sent = true
      flag.pointee = .haveData
      return a
    }
    guard result != .error else { return [] }
    return Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)))
  }
}
