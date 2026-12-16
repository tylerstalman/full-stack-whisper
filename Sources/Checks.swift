import AVFoundation
import Carbon.HIToolbox
import Cocoa
import Foundation

func selfTest(_ path: String?) throws {
  for mask in Int32(0)..<16 {
    precondition((twPreferLaptop(mask & 1, mask & 2, mask & 4, mask & 8) != 0) == (mask == 15))
  }
  print("Mic preference, lid, Studio Display and device availability tests passed")
  precondition(twBufferTest() == 0)
  print("Idle discard, first frame, buffer wrap and stop tests passed")
  let composer = MessageTarget(window: "A", help: "A")
  let other = MessageTarget(window: "B", help: "B")
  precondition(isMessages("com.apple.MobileSMS") && isMessages("com.apple.iChat"))
  precondition(!isMessages("com.apple.mail"))
  precondition(Style.pick(.automatic, app: "com.apple.MobileSMS") == .casual)
  precondition(MessageTarget.matches(composer, composer, sameField: false))
  precondition(!MessageTarget.matches(composer, other, sameField: true))
  precondition(!MessageTarget.matches(nil, nil, sameField: true))
  precondition(!MessageTarget.matches(composer, nil, sameField: false))
  print("Messages identity, style, composer replacement and conversation switch checks passed")
  let snippets = Snippet.initial
  let samples = [
    ("Meet Thursday, actually Friday at 3.", "Meet Friday at 3."),
    ("Full Stack Creator link.", "https://fullstackcreator.fm"),
    ("Number one, cut. Number two, mix.", "1. cut.\n2. mix."),
    ("Bullet point audio, next bullet camera", "• audio\n• camera"),
    ("The Staulman Podcast", "The Stalman Podcast"),
    ("I actually like it.", "I actually like it."),
    ("I need to know what number one means.", "I need to know what number one means."),
  ]
  for (s, want) in samples {
    let got = spokenFormat(s, style: .natural, snippets: snippets)
    precondition(got == want, "Got: \(got)")
  }
  precondition(
    spokenFormat("Hi David, great work.", style: .mail, snippets: []) == "Hi David,\n\ngreat work.")
  precondition(
    spokenFormat("My email signature.", style: .natural, snippets: snippets)
      == "My email signature.")
  precondition(spokenFormat("Nice.", style: .casual, snippets: []) == "Nice")
  print("Styles, snippets, list and correction checks passed")
  var g = GlobeGesture()
  let fn = CGEventFlags.maskSecondaryFn
  func press(
    _ type: CGEventType, _ key: Int, _ flags: CGEventFlags, _ listening: Bool, _ consume: Bool,
    _ action: GlobeGesture.Action?
  ) {
    let result = g.handle(type, key, flags, active: listening)
    precondition(result.0 == consume && result.1 == action)
  }
  press(.keyDown, kVK_LeftArrow, fn, false, false, nil)
  press(.flagsChanged, kVK_Function, fn, false, true, .arm)
  press(.flagsChanged, kVK_Function, [], true, true, .release)
  for recording in [false, true] {
    press(.flagsChanged, kVK_Function, fn, recording, true, recording ? nil : .arm)
    press(.keyDown, kVK_Space, fn, recording, true, recording ? .stop : .lock)
    press(.keyDown, kVK_Space, fn, true, true, nil)
    press(.flagsChanged, kVK_Function, [], true, true, nil)
    press(.keyUp, kVK_Space, [], true, true, nil)
  }
  press(.flagsChanged, kVK_Function, fn, false, true, .arm)
  press(.keyDown, kVK_RightArrow, fn, true, false, .abort)
  press(.flagsChanged, kVK_Function, [], false, true, nil)
  press(.keyDown, kVK_Space, [], false, false, nil)
  press(.keyDown, kVK_Escape, [], true, true, .abort)
  precondition(
    isBrowser("com.apple.Safari") && isBrowser("com.google.Chrome")
      && !isBrowser("com.apple.TextEdit"))
  print(
    "Fn hold, Fn-Space lock and stop, repeat suppression, unrelated keys, Esc and browser routing passed"
  )
  let tests = [
    (
      "Um, send Tyler Stallman the fullstack creator edit.",
      "Send Tyler Stalman the Full Stack Creator edit."
    ),
    ("I I want to keep it really, really quiet.", "I want to keep it really, really quiet."),
    ("One, new line, two, new paragraph, three.", "One\ntwo\n\nthree."),
    ("Um, I use Da Vinci Resolve.", "I use DaVinci Resolve."),
    ("iPhone and macOS", "iPhone and macOS"),
  ]
  for (input, expected) in tests {
    let got = clean(input, words: starter, rules: fixes, polish: true)
    precondition(got == expected, "Got: \(got)")
  }
  precondition(clean("Um, hello.", words: "", rules: "", polish: false) == "Um, hello.")
  precondition(Model.allCases.allSatisfy { $0.digest.count == 64 && $0.remote.scheme == "https" })
  print("Vocabulary, privacy defaults and model manifest passed")
  guard let path else { return }
  let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
  let format = file.processingFormat
  let rec = Recording()
  let worker = Worker()
  rec.rate = format.sampleRate
  file.framePosition = Int64(rec.rate * 21.5)
  let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(rec.rate * 9.3))!
  try file.read(into: buf)
  rec.samples = Array(
    UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength)))
  let audio = rec.audio()
  precondition(audio.count > 140000)
  let s = try worker.decode(audio, starter)
  let text = clean(s, words: starter, rules: fixes, polish: true)
  print(text)
  precondition(text.contains("Full Stack Creator") && text.contains("David Altizer"))
  let silence = try worker.decode(Array(repeating: Float.zero, count: 32000), starter)
  precondition(silence.isEmpty)
  let full = try worker.decode(audio, starter, large: true)
  precondition(full.contains("David Altizer"))
  let again = try worker.decode(audio, starter, large: false)
  precondition(again.contains("David Altizer"))
  let editor = LocalWriter()
  let question = try editor.run("Can you make it a little bit louder?", Revision.polish.instruction)
  print("Question test", question)
  let tasks = try editor.run(
    "Cut the first shot, fix the music and then export the edit.", Revision.list.instruction)
  print("Tasks", tasks)
  precondition(question.hasSuffix("?") && tasks.split(separator: "\n").count >= 3)
  precondition(
    spokenFormat("At 0:22, hold. Next note, at 1:32, cut.", style: .notes, snippets: []).contains(
      "1:32  cut."))
  precondition(tasks.lowercased().contains("music") && tasks.lowercased().contains("export"))
  editor.stop()
  worker.input.closeFile()
  print("Speech, silence, formatting and vocabulary passed")
}
