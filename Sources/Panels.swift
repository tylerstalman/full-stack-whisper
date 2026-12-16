import SwiftUI

struct DictionaryView: View {
  @ObservedObject var c: Controller
  @Binding var words: String
  @Binding var rules: String
  @State private var mode = 0
  @State private var chosen: UUID?
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("Your vocabulary").font(.title2.bold())
        Spacer()
        Picker("", selection: $mode) {
          Text("Words & fixes").tag(0)
          Text("Snippets").tag(1)
        }.pickerStyle(.segmented).frame(width: 235)
      }
      if mode == 0 {
        Text("Put important names first. Add a correction when you hear the same mistake twice.")
          .foregroundStyle(.secondary)
        HStack(spacing: 14) {
          VStack(alignment: .leading, spacing: 8) {
            Text("Names").bold()
            box($words)
            Text("The first 48 guide recognition.").font(.caption).foregroundStyle(.secondary)
          }
          VStack(alignment: .leading, spacing: 8) {
            Text("Heard = written").bold()
            box($rules)
            Text("One correction per line. Changes save here.").font(.caption).foregroundStyle(
              .secondary)
          }
        }
      } else {
        Text("Say a short phrase to insert a link, signature or longer block of text.")
          .foregroundStyle(.secondary)
        HStack(alignment: .top, spacing: 14) {
          VStack {
            ScrollView {
              ForEach(c.snippets) { sn in
                Button {
                  chosen = sn.id
                } label: {
                  Text(sn.cue.isEmpty ? "New snippet" : sn.cue).lineLimit(1).padding(10).frame(
                    maxWidth: .infinity, alignment: .leading
                  ).background(
                    (chosen ?? c.snippets.first?.id) == sn.id ? heritageOrange.opacity(0.15) : panel,
                    in: RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(.plain)
              }
            }
            Button("＋ Add snippet") {
              let sn = Snippet(cue: "", body: "")
              c.snippets.append(sn)
              chosen = sn.id
            }
          }.frame(width: 198)
          if let i = c.snippets.firstIndex(where: { $0.id == (chosen ?? c.snippets.first?.id) }) {
            VStack(alignment: .leading, spacing: 10) {
              Text("When I say").bold()
              TextField("A unique phrase", text: $c.snippets[i].cue).textFieldStyle(.roundedBorder)
              Text("Insert").bold()
              box($c.snippets[i].body)
              HStack {
                Button("Remove") {
                  chosen = nil
                  c.snippets.remove(at: i)
                }
                Spacer()
                if c.snippets.filter({ $0.cue.lowercased() == c.snippets[i].cue.lowercased() })
                  .count > 1
                {
                  Text("Duplicate cue • last match wins").foregroundStyle(heritageOrange)
                }
              }
            }.id(c.snippets[i].id)
          } else {
            Text("Add a snippet to start.").foregroundStyle(.secondary)
          }
        }
      }
    }
  }
  func box(_ value: Binding<String>) -> some View {
    TextEditor(text: value).font(.system(size: 14)).scrollContentBackground(.hidden).padding(10)
      .background(panel, in: RoundedRectangle(cornerRadius: 12))
  }
}
struct RecentView: View {
  @ObservedObject var c: Controller
  @State private var filter = ""
  @State private var original = Set<UUID>()
  @State private var heard = ""
  @State private var written = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Recents").font(.title2.bold())
        Spacer()
        TextField("Search this session", text: $filter).textFieldStyle(.roundedBorder).frame(
          width: 208)
        Button("Clear") {
          c.history = []
          original.removeAll()
        }.disabled(c.history.isEmpty)
      }
      Text("Last 20 in memory. Quit to forget.  ⌃⌘V pastes the latest dictation.").foregroundStyle(
        .secondary)
      if c.history.isEmpty {
        Spacer()
        Text("Dictations will appear here.").foregroundStyle(.secondary).frame(maxWidth: .infinity)
        Spacer()
      } else {
        ScrollView {
          LazyVStack(spacing: 10) {
            ForEach(
              c.history.filter {
                filter.isEmpty
                  || ($0.text + " " + $0.raw + " " + $0.app).localizedCaseInsensitiveContains(
                    filter)
              }
            ) { entry in
              let value = original.contains(entry.id) ? entry.raw : entry.text
              VStack(alignment: .leading, spacing: 10) {
                HStack {
                  Text(entry.app).bold()
                  Text(entry.date, style: .time).foregroundStyle(.secondary)
                  Spacer()
                  if entry.text != entry.raw {
                    Button(original.contains(entry.id) ? "Show result" : "Show original") {
                      if original.contains(entry.id) {
                        original.remove(entry.id)
                      } else {
                        original.insert(entry.id)
                      }
                    }
                  }
                  Button("Edit") { c.openEditor(value) }
                  Button("Copy") {
                    copyText(value)
                    c.toast("Copied")
                  }
                }.controlSize(.small)
                Text(value).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
              }.padding(14).background(panel, in: RoundedRectangle(cornerRadius: 14))
            }
          }
        }
      }
      Divider()
      HStack {
        Text("Teach a fix").bold()
        TextField("Heard", text: $heard)
        Image(systemName: "arrow.right").foregroundStyle(.secondary)
        TextField("Write instead", text: $written)
        Button("Remember") {
          let old = defaults.string(forKey: "rules") ?? fixes
          defaults.set(old + "\n" + heard + " = " + written, forKey: "rules")
          heard = ""
          written = ""
          c.toast("Correction saved")
        }.disabled(
          heard.trimmingCharacters(in: .whitespaces).isEmpty || written.isEmpty
            || heard.contains("="))
      }.textFieldStyle(.roundedBorder)
    }
  }
}

struct StudioView: View {
  @ObservedObject var c: Controller
  @State private var prompt = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("Local editor").font(.title2.bold())
        Spacer()
        Text("Qwen3 4B").font(.caption.bold()).foregroundStyle(heritageOrange)
      }
      Text(
        "Bring selected text here with ⌃⌘E, or paste a draft below. With a draft in place, hold Fn and say how to change it. Review the result before copying."
      ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      HStack {
        ForEach(Revision.allCases, id: \.self) { rev in
          Button(rev.rawValue) { c.revise(rev.instruction) }
        }
      }.disabled(c.writing || c.draft.isEmpty)
      TextEditor(text: $c.draft).font(.system(size: 16)).scrollContentBackground(.hidden).padding(
        12
      ).background(panel, in: RoundedRectangle(cornerRadius: 14)).disabled(c.writing)
      HStack {
        TextField("Try “Keep the timecodes and make this more direct”", text: $prompt)
          .textFieldStyle(.roundedBorder).onSubmit { c.revise(prompt) }
        Button("Apply") { c.revise(prompt) }.disabled(
          prompt.isEmpty || c.draft.isEmpty || c.writing)
      }
      HStack {
        if c.writing { ProgressView().controlSize(.small) }
        Text(c.editStatus).foregroundStyle(.secondary).lineLimit(2)
        Spacer()
        Button("Compare") {
          let t = c.draft
          c.draft = c.before
          c.before = t
          c.editStatus = "Swapped versions."
        }.disabled(c.before.isEmpty || c.before == c.draft || c.writing)
        Button("Clear") {
          c.draft = ""
          c.before = ""
          c.editStatus = ""
          prompt = ""
        }.disabled(c.writing)
        Button("Copy draft") {
          copyText(c.draft)
          c.toast("Draft copied")
        }.disabled(c.draft.isEmpty || c.writing).buttonStyle(.borderedProminent).foregroundStyle(
          .black)
      }
    }
  }
}
