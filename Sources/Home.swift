import ServiceManagement
import SwiftUI

let heritageOrange = Color(.sRGB, red: 217 / 255, green: 96 / 255, blue: 18 / 255)
let ink = Color(red: 0.084, green: 0.084, blue: 0.09)
let panel = Color.white.opacity(0.055)
struct Wave: View {
  var power: Float
  var live: Bool
  var compact = false
  var body: some View {
    HStack(spacing: compact ? 2 : 3) {
      ForEach(0..<17, id: \.self) { i in
        let v = [4, 9, 16, 8, 19, 31, 15, 24, 38, 24, 12, 28, 18, 9, 15, 8, 4][i]
        Capsule().fill(heritageOrange).frame(
          width: compact ? 2.5 : 3,
          height: CGFloat(v) * (compact ? 0.60 : 1) * (live ? 0.15 + CGFloat(power) : 1))
      }
    }.frame(height: compact ? 28 : 44).animation(.linear(duration: 0.07), value: power)
  }
}
struct Overlay: View {
  @ObservedObject var c: Controller
  @Environment(\.accessibilityReduceTransparency) private var solid
  @Environment(\.colorSchemeContrast) private var contrast

  var body: some View {
    let brief = c.confirmation
    HStack(spacing: brief ? 5 : 10) {
      if c.listening {
        Wave(power: c.level, live: true, compact: true)
      } else if c.active {
        ProgressView().controlSize(.small)
      } else if brief {
        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
          .foregroundStyle(heritageOrange)
      } else {
        Image(systemName: "waveform").foregroundStyle(heritageOrange)
      }
      Text(c.phase).lineLimit(1).minimumScaleFactor(0.9)
      if c.listening {
        Text(String(format: "%d:%02d", c.seconds / 60, c.seconds % 60))
          .monospacedDigit().foregroundStyle(.white.opacity(0.88))
      }
    }
    .font(.system(size: brief ? 12 : 13, weight: .semibold))
    .foregroundStyle(.white)
    .shadow(color: .black.opacity(0.35), radius: 1, y: 0.5)
    .padding(.horizontal, brief ? 12 : 16)
    .frame(height: brief ? 30 : 40)
    .background {
      if solid || contrast == .increased {
        Capsule().fill(ink).overlay(Capsule().strokeBorder(.white.opacity(0.45)))
      } else {
        // Keep the glass confined to the pill, with a dark scrim for light documents.
        Capsule().fill(.black.opacity(0.48)).glassEffect(.clear, in: Capsule())
      }
    }
    .opacity(c.fading ? 0 : 1)
    .frame(width: 310, height: 62)
    .preferredColorScheme(.dark)
  }
}
struct Home: View {
  @ObservedObject var c: Controller
  @AppStorage("words") var words = starter
  @AppStorage("rules") var rules = fixes
  @AppStorage("polish") var polish = true
  @AppStorage("style") var style = Style.automatic.rawValue
  @AppStorage("large") var large = false
  func label(_ s: String) -> some View {
    Text(s.uppercased()).tracking(1.3).font(.system(size: 10, weight: .bold)).foregroundStyle(
      .secondary)
  }
  func permission(_ title: String, _ granted: Bool, _ audio: Bool) -> some View {
    HStack(spacing: 10) {
      Image(systemName: granted ? "checkmark.circle.fill" : (audio ? "mic.fill" : "keyboard"))
        .foregroundStyle(granted ? .mint : heritageOrange).frame(width: 20)
      VStack(alignment: .leading, spacing: 3) {
        Text(title).fontWeight(.medium)
        Text(
          audio
            ? (c.firstAudioMS.map { "First audio in \($0) ms" } ?? "Off between takes")
            : (c.lastDeliveryMS.map { "Last send in \($0) ms" } ?? "Type in other apps")
        ).font(.caption).foregroundStyle(
          .secondary)
      }
      Spacer()
      if !granted { Button("Enable") { c.permission(audio) }.controlSize(.small) }
    }.padding(14).background(panel, in: RoundedRectangle(cornerRadius: 13))
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack(spacing: 10) {
        Image(systemName: "waveform").font(.system(size: 23, weight: .bold)).foregroundStyle(heritageOrange)
        Text("Full Stack Whisper").font(.system(size: 22, weight: .semibold, design: .rounded))
        Spacer()
        Circle().fill(c.active ? heritageOrange : Color.mint).frame(width: 7, height: 7)
        Text(c.listening ? "Mic active" : "On device").foregroundStyle(.secondary).fontWeight(
          .medium)
      }
      HStack(spacing: 4) {
        ForEach(0..<6, id: \.self) { i in
          Button {
            c.tab = i
          } label: {
            Text(["Dictate", "Vocabulary", "Recents", "Editor", "Models", "Settings"][i])
              .fontWeight(.medium)
              .foregroundStyle(i == c.tab ? Color.black : Color.white.opacity(0.72)).frame(
                maxWidth: .infinity
              ).padding(.vertical, 8).background(i == c.tab ? heritageOrange : .clear, in: Capsule())
          }.buttonStyle(.plain)
        }
      }.padding(4).background(panel, in: Capsule())
      switch c.tab {
      case 0:
        HStack(spacing: 12) {
          permission(c.laptopMic ? "MacBook microphone" : "System microphone", c.mic, true)
          permission("Accessibility", c.access, false)
        }
        VStack(alignment: .leading, spacing: 13) {
          HStack {
            label(c.registered ? "Global shortcut" : "Shortcut unavailable • change in Settings")
            Spacer()
            Text(c.readiness).foregroundStyle(heritageOrange).fontWeight(.medium)
          }
          HStack(spacing: 8) {
            ForEach(c.currentKeys.components(separatedBy: " "), id: \.self) { k in
              Text(k).font(.system(size: 19, weight: .medium, design: .rounded)).padding(
                .horizontal, 14
              ).frame(height: 42).background(
                .white.opacity(0.09), in: RoundedRectangle(cornerRadius: 9)
              ).overlay(RoundedRectangle(cornerRadius: 9).stroke(.white.opacity(0.12)))
            }
            Spacer()
            Wave(power: c.level, live: c.listening)
          }
          Text(
            c.globeReady
              ? "Hold Fn to talk. Press Fn + Space to start or stop hands-free. Esc cancels."
              : c.shortcut == 0
                ? (c.access
                  ? "Fn unavailable. Use this backup shortcut or reopen Full Stack Whisper."
                  : "Enable Accessibility for Fn and automatic paste. Until then, use ⌘V.")
                : "Hold to talk, or tap once to start and again to finish. Esc cancels."
          )
          .foregroundStyle(.secondary)
        }.padding(19).background(panel, in: RoundedRectangle(cornerRadius: 16))
        HStack {
          Picker("Style", selection: $style) {
            ForEach(Style.allCases, id: \.self) { v in Text(v.rawValue).tag(v.rawValue) }
          }.frame(width: 190)
          Spacer()
          if Model.selected.ready {
            Picker(
              "Model", selection: Binding(get: { large }, set: { c.select($0 ? .large : .turbo) })
            ) {
              Text("Turbo").tag(false)
              Text("Large v3").tag(true)
            }.pickerStyle(.segmented).frame(width: 220).disabled(c.active)
          } else {
            Button("Get a speech model") { c.tab = Controller.modelsTab }
          }
        }
        HStack {
          label("Scratchpad")
          Button("Test browser paste ↗") { c.browserTest() }.controlSize(.small).disabled(c.active)
          Spacer()
          if !c.scratch.isEmpty {
            Button("Edit") { c.openEditor(c.scratch) }
            Button("Copy") {
              copyText(c.scratch)
              c.toast("Copied")
            }
            Button("Clear") { c.scratch = "" }
          }
          Button(c.listening ? "Finish" : "Test microphone") {
            if c.listening { c.finish() } else { c.start() }
          }.disabled(c.busy).controlSize(.small)
        }.frame(height: 20)
        ZStack(alignment: .topLeading) {
          if c.scratch.isEmpty {
            Text("Try “Send David the Full Stack Creator edit.”").foregroundStyle(.secondary)
              .padding(.leading, 5).padding(.top, 1)
          }
          TextEditor(text: $c.scratch).scrollContentBackground(.hidden).font(.system(size: 15))
        }.padding(12).background(panel, in: RoundedRectangle(cornerRadius: 12))
      case 1:
        DictionaryView(c: c, words: $words, rules: $rules)
      case 2:
        RecentView(c: c)
      case 3:
        if Model.editor.ready { StudioView(c: c) } else { EditorSetup(c: c, store: c.models) }
      case Controller.modelsTab:
        ModelsView(c: c, store: c.models)
      default:
        VStack(alignment: .leading, spacing: 11) {
          HStack {
            Text("Dictation shortcut")
            Spacer()
            Picker("", selection: Binding(get: { c.shortcut }, set: { c.bind($0) })) {
              ForEach(0..<keys.count, id: \.self) { i in
                Text(i == 0 ? "Fn / Fn + Space" : keys[i]).tag(i)
              }
            }.frame(width: 165).disabled(c.active)
          }
          if !c.registered {
            Text("Shortcut unavailable. Choose another.").foregroundStyle(heritageOrange)
          }
          Divider()
          Toggle("Use the faster MacBook mic with Studio Display", isOn: $c.quickMacMic).disabled(
            c.active)
          Text("Only when the lid is open. Other apps keep their microphone.").foregroundStyle(
            .secondary)
          Divider()
          Toggle("Clean up fillers and simple repetitions", isOn: $polish)
          Text("Say “new line” or “new paragraph” to format text when cleanup is on.")
            .foregroundStyle(.secondary)
          Divider()
          Toggle(
            "Open at login",
            isOn: Binding(
              get: { c.login },
              set: { on in
                do {
                  if on {
                    try SMAppService.mainApp.register()
                  } else {
                    try SMAppService.mainApp.unregister()
                  }
                  c.notice = ""
                } catch { c.notice = error.localizedDescription }
                c.login = SMAppService.mainApp.status == .enabled
                if SMAppService.mainApp.status == .requiresApproval {
                  c.notice = "Approve Full Stack Whisper in System Settings → Login Items."
                }
              }))
          if !c.notice.isEmpty { Text(c.notice).foregroundStyle(heritageOrange) }
        }.toggleStyle(.switch).padding(18).background(panel, in: RoundedRectangle(cornerRadius: 16))
        HStack {
          label("Recovery")
          Spacer()
          Text(c.pasteKey == nil ? "Paste unavailable" : "⌃⌘V  Paste last")
          Spacer()
          Text(c.copyKey == nil ? "Copy unavailable" : "⌃⌘C  Copy last")
          Spacer()
          Text(c.editKey == nil ? "Edit unavailable" : "⌃⌘E  Edit selection")
        }
        Text(
          "Auto uses Message in Messages and Slack, Email in Mail and Outlook, and Natural elsewhere. Raw skips corrections and snippets. Edit notes puts timecodes on separate lines."
        ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        label("Whisper  •  English     /     Qwen3 4B  •  Local editor")
        Text(
          "Microphone off between takes. Up to 10 minutes per take. Closing this window keeps the waveform in your menu bar."
        ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Spacer()
        Button("Quit Full Stack Whisper") { c.quit() }
      }
    }.padding(.horizontal, 28).padding(.top, 42).padding(.bottom, 26).frame(
      width: 710, height: 640, alignment: .topLeading
    ).background(ink).ignoresSafeArea().preferredColorScheme(.dark).tint(heritageOrange)
  }
  func editor(_ value: Binding<String>) -> some View {
    TextEditor(text: value).font(.system(size: 13, design: .monospaced)).scrollContentBackground(
      .hidden
    ).padding(10).background(panel, in: RoundedRectangle(cornerRadius: 12))
  }
}
