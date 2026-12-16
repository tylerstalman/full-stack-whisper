import Carbon.HIToolbox
import Cocoa
import Foundation

struct Clip: Identifiable {
  let id = UUID()
  let text: String
  let raw: String
  let app: String
  let date = Date()
}
struct Snippet: Identifiable, Codable, Equatable {
  var id = UUID()
  var cue: String
  var body: String
  static let initial = [
    Snippet(cue: "Full Stack Creator link", body: "https://fullstackcreator.fm")
  ]
  static func load() -> [Snippet] {
    guard let data = defaults.data(forKey: "snippets"),
      let saved = try? JSONDecoder().decode([Snippet].self, from: data)
    else { return initial }
    return saved
  }
  static func expand(_ input: String, using snippets: [Snippet]) -> String {
    var s = input
    var lookup = [String: String]()
    for sn in snippets {
      let cue = sn.cue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      if !cue.isEmpty && !sn.body.isEmpty { lookup[cue] = sn.body }
    }
    guard !lookup.isEmpty else { return s }
    let words = lookup.keys.sorted { $0.count > $1.count }.map(NSRegularExpression.escapedPattern)
      .joined(separator: "|")
    guard let re = try? NSRegularExpression(pattern: "(?i)(?<![\\w])(" + words + ")(?![\\w])")
    else { return s }
    let matches = re.matches(in: s, range: NSRange(s.startIndex..., in: s))
    for match in matches.reversed() {
      guard let range = Range(match.range, in: s), let body = lookup[s[range].lowercased()] else {
        continue
      }
      if matches.count == 1
        && s.trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
          .lowercased() == s[range].lowercased()
      {
        return body
      }
      s.replaceSubrange(range, with: body)
    }
    return s
  }
}

enum Style: String, CaseIterable {
  case automatic = "Auto"
  case natural = "Natural"
  case casual = "Message"
  case mail = "Email"
  case notes = "Edit notes"
  case raw = "Raw"
  static func pick(_ preferred: Style, app: String) -> Style {
    if preferred != .automatic { return preferred }
    if isMessages(app) { return .casual }
    switch app.lowercased() {
    case "com.apple.mail", "com.microsoft.outlook", "com.readdle.smartemail-macos": return .mail
    case "net.whatsapp.whatsapp", "com.tinyspeck.slackmacgap",
      "ru.keepcoder.telegram":
      return .casual
    default: return .natural
    }
  }
}
func spokenFormat(_ value: String, style: Style, snippets: [Snippet]) -> String {
  if style == .raw { return value }
  var s = value
  func sub(_ pattern: String, _ replacement: String) {
    s = s.replacingOccurrences(
      of: pattern, with: replacement, options: [.regularExpression, .caseInsensitive])
  }
  // Handle explicit corrections only for bounded pairs of times, counts and days.
  for token in [
    #"(?:Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday|today|tomorrow)"#,
    #"(?:\d{1,4}(?::\d\d)?(?: ?[ap]\.?m\.?)?|one|two|three|four|five|six|seven|eight|nine|ten)"#,
  ] {
    sub(
      #"\b"# + token + #"[.,]?\s+(?:no,?\s+)?(?:actually|sorry|I mean|make that)[,]?\s+("# + token
        + #")\b"#, "$1")
  }
  sub(#"\b(?:Staulman|Staalman|Stallman) Podcast\b"#, "Stalman Podcast")
  sub(#"\bTyler (?:Staulman|Staalman)\b"#, "Tyler Stalman")
  sub(#"\b(?:(?:new |next )?bullet point|next bullet)\b[:,.]*\s*"#, "\n• ")
  if s.range(of: #"(?i)\b(?:number one|number 1)\b"#, options: .regularExpression) != nil
    && s.range(of: #"(?i)\bnumber (two|2)\b"#, options: .regularExpression) != nil
  {
    for (i, word) in [
      "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
    ].enumerated() {
      sub(
        "\\bnumber (?:" + word + "|" + String(i + 1) + ")\\b[.:,]?\\s*", "\n" + String(i + 1) + ". "
      )
    }
  }
  sub(#"\s*,\s*\n([•\d])"#, "\n$1")
  if style == .mail {
    sub(#"^((?:Hi|Hey|Hello) [\p{L}’'-]+),[ ]+"#, "$1,\n\n")

  }
  if style == .notes {
    sub(#"\b(?:at )?(\d{1,2}:[0-5]\d)[,.:]?\s+"#, "\n$1  ")
    sub(#"\bnext note\b[,.:]?\s*"#, "\n• ")
    sub(#"•\s*\n(\d{1,2}:)"#, "$1")
  }
  sub(#"[ \t]+\n"#, "\n")
  s = s.trimmingCharacters(in: .whitespacesAndNewlines)
  if style == .casual && s.hasSuffix(".") && !s.contains("\n") && !s.dropLast().contains(".")
    && s.count < 110
  {
    s.removeLast()
  }
  return Snippet.expand(s, using: snippets)
}

enum Revision: String, CaseIterable {
  case polish = "Polish"
  case short = "Shorten"
  case list = "Checklist"
  case email = "Email"
  case notes = "Edit notes"
  var instruction: String {
    switch self {
    case .polish:
      return
        "Remove filler and repeated phrasing. Resolve explicit self-corrections by retaining only the final intention. Fix grammar and punctuation. Keep the wording conversational."
    case .short:
      return
        "Rewrite more concisely. Cut repetition and windup. Keep all actionable requests and details. Keep the same point of view."
    case .list:
      return
        "Convert the transcript into a plain text checklist. One task per line, beginning with a dash and space. No heading or explanation."
    case .email:
      return
        "Format as a concise friendly email with short paragraphs. Only include a greeting or signature if already present. No subject line."
    case .notes:
      return
        "Turn this into brief video edit instructions. One instruction per line. Keep every timecode, shot name and constraint exactly. Use plain language, no introduction."
    }
  }
}
final class LocalWriter {
  let queue = DispatchQueue(label: "fm.fullstackcreator.whisper.editor", qos: .userInitiated)
  private var worker: Process?
  private var writer: FileHandle!, reader: FileHandle!
  private var idle: DispatchWorkItem?
  func stop() {
    if let worker, worker.isRunning { worker.terminate() }
    worker = nil
  }
  func run(_ s: String, _ instruction: String) throws -> String {
    let err = CocoaError(.fileReadUnknown)
    idle?.cancel()
    if worker?.isRunning != true {
      let p = Process()
      let i = Pipe()
      let o = Pipe()
      let root = Bundle.main.bundleURL.appendingPathComponent("Contents")
      p.executableURL = root.appendingPathComponent("MacOS/Writer")
      p.arguments = [
        Model.editor.location.path,
        root.appendingPathComponent("Frameworks").path,
      ]
      p.standardInput = i
      p.standardOutput = o
      p.standardError = FileHandle.nullDevice
      try p.run()
      writer = i.fileHandleForWriting
      reader = o.fileHandleForReading
      worker = p
    }
    let proc = worker!
    let timeout = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + 50, execute: timeout)
    defer {
      timeout.cancel()
      let release = DispatchWorkItem { [weak self] in self?.stop() }
      idle = release
      queue.asyncAfter(deadline: .now() + 120, execute: release)
    }
    do {
      for part in [instruction, s] {
        let data = Data(part.replacingOccurrences(of: "<|", with: "< |").utf8)
        guard data.count <= 65536 else { throw err }
        var packet = withUnsafeBytes(of: UInt32(data.count)) { Data($0) }
        packet.append(data)
        try writer.write(contentsOf: packet)
      }
      let h = reader.readData(ofLength: 4)
      guard h.count == 4 else { throw err }
      let n = Int(h.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
      guard n > 0 && n < 65536 else { throw err }
      let data = reader.readData(ofLength: n)
      guard data.count == n, let text = String(data: data, encoding: .utf8), !text.isEmpty else {
        throw err
      }
      return text.trimmingCharacters(in: .whitespacesAndNewlines)
    } catch {
      stop()
      throw error
    }
  }
}

extension Controller {
  func setupRecovery() {
    pasteKey = register(3, kVK_ANSI_V, controlKey | cmdKey)
    copyKey = register(4, kVK_ANSI_C, controlKey | cmdKey)
    editKey = register(5, kVK_ANSI_E, controlKey | cmdKey)
  }
  func recover(_ id: UInt32) {
    guard !active else { return }
    if id == 4 {
      copyLast()
      return
    }
    let el = focus()
    guard !secure(el), !IsSecureEventInputEnabled() else {
      toast("Secure input • paused")
      return
    }
    if id == 5 {
      var value: CFTypeRef?
      guard let el,
        AXUIElementCopyAttributeValue(el, kAXSelectedTextAttribute as CFString, &value) == .success,
        let selected = value as? String, !selected.isEmpty
      else {
        toast("Select text to edit")
        return
      }
      openEditor(selected)
      return
    }
    guard let last = history.first else {
      toast("No recent dictation")
      return
    }
    if NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() && tab == 0 {
      scratch += (scratch.isEmpty ? "" : " ") + last.text
      return
    }
    if let app = NSWorkspace.shared.frontmostApplication, isMessages(app.bundleIdentifier),
      MessageTarget.read(el, pid: app.processIdentifier) == nil
    {
      toast("Click the message box first")
      return
    }
    guard AXIsProcessTrusted(), el != nil, insert(last.text, into: el, nativePaste: true) else {
      copyLast()
      return
    }
    toast("Paste sent", confirmation: true)
  }
  func openEditor(_ input: String) {
    guard !input.isEmpty else { return }
    revisionID = UUID()
    draft = input
    before = input
    writing = false
    editStatus = ""
    tab = 3
    show()
  }
  func revise(_ prompt: String) {
    guard Model.editor.ready else {
      tab = Controller.modelsTab
      return
    }
    let s = draft
    guard !s.isEmpty, !writing, !prompt.isEmpty else { return }
    guard s.utf8.count < 5800, prompt.utf8.count < 600 else {
      editStatus = "Shorten the selection or instruction first."
      return
    }
    let token = UUID()
    revisionID = token
    writing = true
    editStatus = "Editing on this Mac…"
    localWriter.queue.async {
      let result = try? self.localWriter.run(s, prompt)
      DispatchQueue.main.async {
        guard token == self.revisionID else { return }
        self.writing = false
        guard let result else {
          self.editStatus = "Couldn’t finish. Try a shorter selection."
          return
        }
        self.before = s
        self.draft = result
        self.editStatus = result == s ? "No changes suggested." : "Review before copying."
      }
    }
  }
}

extension Controller {
  // Only the fresh local test page may receive this fixed sample. Never use history.
  func probePage(_ marker: String, attempts: Int) {
    guard attempts > 0, !active else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
      guard !self.active else { return }
      func attr(_ el: AXUIElement, _ key: String) -> CFTypeRef? {
        var obj: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, key as CFString, &obj) == .success else {
          return nil
        }
        return obj
      }
      guard let app = NSWorkspace.shared.frontmostApplication, isBrowser(app.bundleIdentifier),
        let window = attr(
          AXUIElementCreateApplication(app.processIdentifier), kAXFocusedWindowAttribute),
        let title = attr(window as! AXUIElement, kAXTitleAttribute) as? String,
        title.contains("Full Stack Whisper • Browser test " + marker),
        let field = focus(), attr(field, kAXRoleAttribute) as? String == "AXTextField",
        attr(field, kAXValueAttribute) as? String == "",
        attr(field, kAXPlaceholderValueAttribute) as? String
          == "Try “Full Stack Creator with David Altizer”"
          || attr(field, kAXTitleAttribute) as? String == "Single line · like a search bar",
        !secure(field), !IsSecureEventInputEnabled()
      else {
        self.probePage(marker, attempts: attempts - 1)
        return
      }
      _ = insert("Full Stack Whisper is ready.", into: field, nativePaste: true)
    }
  }
}
