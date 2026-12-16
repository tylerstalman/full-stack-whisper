import Foundation

// One cancellable request on the existing recognizer. The marker is sent only
// after the entire packet is written, and before the next request can start.
final class EarlyPass {
  let end: Int
  private let lock = NSLock()
  private var pipe: FileHandle?
  private var invalid = false
  var text: String?  // worker.queue only
  init(end: Int) { self.end = end }
  var cancelled: Bool { lock.withLock { invalid } }
  func attach(_ handle: FileHandle) {
    lock.withLock {
      if invalid { try? handle.write(contentsOf: Data(count: 8)) } else { pipe = handle }
    }
  }
  func detach() { lock.withLock { pipe = nil } }
  func cancel() {
    lock.withLock {
      if let pipe { try? pipe.write(contentsOf: Data(count: 8)) }
      pipe = nil
      invalid = true
    }
  }
}

// Owned by the microphone's serial queue until final drain. No work on the
// Core Audio callback, no live insertion, no disk or inter-take audio cache.
final class Preparation {
  let worker: Worker
  let words: String
  let large: Bool
  private var cursor = 0
  private var lastSound = 0
  private var lastTry = -1
  private var loudest: Float = 0
  private var speechFrames = 0
  private var pending: EarlyPass?
  private var sections: [EarlyPass] = []
  private var offset: Int { sections.last?.end ?? 0 }

  init(_ worker: Worker, words: String, large: Bool) {
    self.worker = worker
    self.words = words
    self.large = large
  }

  func cancel() {
    pending?.cancel()
    for pass in sections { pass.cancel() }
  }

  func observe(_ samples: [Float], rate: Double, final: Bool = false) {
    guard rate >= 8000 else { return }
    let block = Int(rate / 100)
    while samples.count - cursor >= block || (final && cursor < samples.count) {
      let end = min(samples.count, cursor + block)
      var energy: Float = 0
      var peak: Float = 0
      for v in samples[cursor..<end] {
        energy += v * v
        peak = max(peak, abs(v))
      }
      let rms = sqrt(energy / Float(end - cursor))
      // Quiet rooms only. Err on the side of redoing the complete take for
      // noise, weak consonants, or a last syllable in a partial 10 ms frame.
      let threshold = min(0.001, max(0.00008, loudest * 0.012))
      if rms > threshold || peak > threshold * 3.5 {
        if let pass = pending {
          // Keep long sections only across a substantial break. At finish
          // also require sentence punctuation and a meaningful continuation.
          if Double(cursor - lastSound) >= rate * 0.56,
            Double(pass.end - offset) >= rate * 12
          {
            sections.append(pass)
            speechFrames = 0
            loudest = 0
          } else {
            pass.cancel()
          }
          pending = nil
        }
        if peak >= 0.003 { speechFrames += 1 }
        loudest = max(loudest, rms)
        lastSound = end
      }
      cursor = end
    }
    guard !final, pending == nil, speechFrames >= 16,
      Double(cursor - lastSound) >= rate * 0.08,
      Double(cursor - offset) >= rate * 0.55,
      Double(cursor - offset) <= rate * 75,
      lastTry < 0 || Double(cursor - lastTry) >= rate * 1.2
    else { return }
    let pass = EarlyPass(end: cursor)
    pending = pass
    lastTry = cursor
    let slice = Array(samples[offset..<cursor])
    worker.queue.async { [worker, words, large] in
      guard !pass.cancelled else { return }
      let audio = Recording.resample(slice, rate: rate)
      guard !pass.cancelled, !audio.isEmpty else { return }
      pass.text = try? worker.decode(audio, words, large: large, preview: pass)
    }
  }

  // Run on worker.queue after the audio queue has validated the final frame.
  // The original recording is always available for a full-quality retry.
  func result(_ take: Recording, words finalWords: String, large finalLarge: Bool) throws -> String
  {
    func original() throws -> String {
      try worker.decode(take.audio(), finalWords, large: finalLarge)
    }
    guard words == finalWords, large == finalLarge else { return try original() }
    var sentences = [String]()
    for pass in sections {
      guard let text = pass.text?.trimmingCharacters(in: .whitespacesAndNewlines),
        let last = text.last, ".!?".contains(last), text.split(separator: " ").count >= 4
      else { return try original() }
      sentences.append(text)
    }
    if !sections.isEmpty && (speechFrames < 45 || Double(lastSound - offset) < take.rate * 2.0) {
      return try original()
    }
    var tail = pending?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if tail.isEmpty || !tail.contains(where: { $0.isLetter || $0.isNumber }) {
      guard !sections.isEmpty else { return try original() }
      let audio = Recording.resample(Array(take.samples[offset...]), rate: take.rate)
      tail = try worker.decode(audio, words, large: large).trimmingCharacters(
        in: .whitespacesAndNewlines)
      if !tail.contains(where: { $0.isLetter || $0.isNumber }) { return try original() }
    }
    return (sentences + [tail]).joined(separator: " ")
  }
}
