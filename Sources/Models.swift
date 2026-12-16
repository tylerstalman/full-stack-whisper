import AppKit
import CryptoKit
import SwiftUI

enum Model: String, CaseIterable {
  case turbo = "Turbo.bin"
  case large = "Large.bin"
  case editor = "Editor.gguf"
  static var selected: Model { defaults.bool(forKey: "large") ? .large : .turbo }
  var title: String {
    switch self {
    case .turbo: return "Whisper Turbo"
    case .large: return "Whisper Large v3"
    case .editor: return "Qwen3 Editor"
    }
  }
  var detail: String {
    switch self {
    case .turbo: return "Fast everyday dictation"
    case .large: return "More time for tricky phrases and names"
    case .editor: return "Optional local rewrites and editing commands"
    }
  }
  var bytes: Int64 {
    switch self {
    case .turbo: return 574_041_195
    case .large: return 1_081_140_203
    case .editor: return 2_497_281_120
    }
  }
  var size: String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
  var digest: String {
    switch self {
    case .turbo: return "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2"
    case .large: return "d75795ecff3f83b5faa89d1900604ad8c780abd5739fae406de19f23ecd98ad1"
    case .editor: return "3605803b982cb64aead44f6c1b2ae36e3acdb41d8e46c8a94c6533bc4c67e597"
    }
  }
  var remote: URL {
    let whisper =
      "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/"
    switch self {
    case .turbo: return URL(string: whisper + "ggml-large-v3-turbo-q5_0.bin")!
    case .large: return URL(string: whisper + "ggml-large-v3-q5_0.bin")!
    case .editor:
      return URL(
        string:
          "https://huggingface.co/unsloth/Qwen3-4B-Instruct-2507-GGUF/resolve/a06e946bb6b655725eafa393f4a9745d460374c9/Qwen3-4B-Instruct-2507-Q4_K_M.gguf"
      )!
    }
  }
  static let directory = URL.applicationSupportDirectory.appending(
    path: "Full Stack Whisper/Models", directoryHint: .isDirectory)
  var location: URL {
    let bundled = Bundle.main.bundleURL.appending(path: "Contents/Resources")
      .appendingPathComponent(rawValue)
    if FileManager.default.fileExists(atPath: bundled.path) { return bundled }
    return Self.directory.appendingPathComponent(rawValue)
  }
  var ready: Bool { (try? location.resourceValues(forKeys: [.fileSizeKey]).fileSize) == Int(bytes) }

  // Stream large files through SHA-256 before installing them. The temporary
  // copy and destination share a directory, so an interruption cannot expose a partial file.
  func install(_ source: URL, importing: Bool, into directory: URL = Model.directory) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: directory, withIntermediateDirectories: true)
    let staged = directory.appendingPathComponent(UUID().uuidString + ".partial")
    defer { try? fm.removeItem(at: staged) }
    if importing {
      try fm.copyItem(at: source, to: staged)
    } else {
      try fm.moveItem(at: source, to: staged)
    }
    guard try staged.resourceValues(forKeys: [.fileSizeKey]).fileSize == Int(bytes) else {
      throw ModelError.integrity
    }
    let file = try FileHandle(forReadingFrom: staged)
    defer { try? file.close() }
    var hash = SHA256()
    while let chunk = try file.read(upToCount: 2 * 1024 * 1024), !chunk.isEmpty {
      hash.update(data: chunk)
    }
    guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == digest else {
      throw ModelError.integrity
    }
    let target = directory.appendingPathComponent(rawValue)
    if fm.fileExists(atPath: target.path) {
      _ = try fm.replaceItemAt(target, withItemAt: staged)
    } else {
      try fm.moveItem(at: staged, to: target)
    }
  }
}

enum ModelError: LocalizedError {
  case integrity, network
  var errorDescription: String? {
    switch self {
    case .integrity: return "The file didn’t match the expected model. Try downloading it again."
    case .network: return "Model download unavailable. Try again or import a verified file."
    }
  }
}

final class ModelStore: ObservableObject {
  @Published private(set) var busy: Model?
  @Published private(set) var fraction = 0.0
  @Published private(set) var verifying = false
  @Published var error = ""
  var onInstall: ((Model) -> Void)?
  private var task: URLSessionDownloadTask?
  private var progress: Timer?
  private let session = URLSession(configuration: .ephemeral)
  func load(_ model: Model, file: URL? = nil) {
    guard busy == nil else { return }
    busy = model
    error = ""
    fraction = 0
    verifying = file != nil
    let install: (URL?, URLResponse?, Error?) -> Void = { [weak self] url, response, problem in
      do {
        if let problem { throw problem }
        guard let url, file != nil || (response as? HTTPURLResponse)?.statusCode == 200 else {
          throw ModelError.network
        }
        DispatchQueue.main.async { self?.verifying = true }
        try model.install(url, importing: file != nil)
        DispatchQueue.main.async { self?.finish(model, nil) }
      } catch { DispatchQueue.main.async { self?.finish(model, error) } }
    }
    if let file {
      DispatchQueue.global(qos: .userInitiated).async { install(file, nil, nil) }
      return
    }
    task = session.downloadTask(with: model.remote, completionHandler: install)
    progress = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
      guard let self, let task = self.task else { return }
      self.fraction = min(1, Double(task.countOfBytesReceived) / Double(model.bytes))
    }
    task?.resume()
  }
  func cancel() { task?.cancel() }
  private func finish(_ model: Model, _ failure: Error?) {
    progress?.invalidate()
    progress = nil
    task = nil
    verifying = false
    busy = nil
    if let failure {
      if (failure as? URLError)?.code != .cancelled { error = failure.localizedDescription }
    } else {
      onInstall?(model)
    }
  }
}

struct ModelsView: View {
  @ObservedObject var c: Controller
  @ObservedObject var store: ModelStore
  @AppStorage("large") var large = false

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(Model.selected.ready ? "On-device models" : "Choose a speech model").font(.title2.bold())
      Text("Start with Turbo for speed or Large v3 for accuracy. You only need one.")
        .foregroundStyle(.secondary)
      ForEach(Model.allCases, id: \.self) { model in
        HStack(spacing: 14) {
          Image(systemName: model == .editor ? "pencil.line" : "waveform")
            .font(.title2).foregroundStyle(heritageOrange).frame(width: 28)
          VStack(alignment: .leading, spacing: 5) {
            Text(model.title).font(.headline)
            Text(model.detail).foregroundStyle(.secondary)
          }
          Spacer()
          if store.busy == model {
            if store.verifying {
              ProgressView().controlSize(.small)
              Text("Verifying…")
            } else {
              VStack {
                ProgressView(value: store.fraction).frame(width: 90)
                Text("\(Int(store.fraction * 100))%").monospacedDigit().font(.caption)
              }
              Button("Cancel") { store.cancel() }
            }
          } else if model.ready {
            if model == .editor || (large ? Model.large : Model.turbo) == model {
              Label(model == .editor ? "Installed" : "In use", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.mint)
            } else {
              Button("Use model") {
                c.select(model)
                c.tab = 0
              }.disabled(c.active)
            }
          } else {
            Button("Get \(model.size)") { store.load(model) }.buttonStyle(.borderedProminent)
              .disabled(store.busy != nil || c.active)
          }
        }.padding(16).frame(minHeight: 77).background(panel, in: RoundedRectangle(cornerRadius: 15))
      }
      if !store.error.isEmpty { Text(store.error).foregroundStyle(heritageOrange).lineLimit(2) }
      Text(
        "Downloads come from Hugging Face and are verified before installation. Dictation and editing run on your Mac."
      ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      Menu("Import a model file…") {
        ForEach(Model.allCases, id: \.self) { model in
          Button(model.title) {
            let panel = NSOpenPanel()
            panel.message = "Choose " + model.remote.lastPathComponent
            if panel.runModal() == .OK, let file = panel.url { store.load(model, file: file) }
          }
        }
      }.fixedSize().disabled(store.busy != nil || c.active)
      Spacer(minLength: 0)
    }
  }
}

struct EditorSetup: View {
  @ObservedObject var c: Controller
  @ObservedObject var store: ModelStore
  var body: some View {
    if Model.editor.ready {
      StudioView(c: c)
    } else {
      VStack(spacing: 16) {
        Spacer()
        Image(systemName: "pencil.line").font(.largeTitle).foregroundStyle(heritageOrange)
        Text("Edit your draft locally").font(.title2.bold())
        Text(
          "Download Qwen3 to polish text, make lists or rewrite a selection.\nDictation works without this optional model."
        ).multilineTextAlignment(.center).foregroundStyle(.secondary)
        Button(store.busy == .editor ? "View download" : "Get the editor model") {
          c.tab = Controller.modelsTab
        }.buttonStyle(.borderedProminent)
        Spacer()
      }.frame(maxWidth: .infinity)
    }
  }
}
