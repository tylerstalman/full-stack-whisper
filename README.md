<p align="center"><img src="docs/icon.png" width="108" alt=""></p>
<h1 align="center">Full Stack Whisper</h1>
<p align="center">Hold Fn, talk, and let go to type. Local English dictation for Apple silicon Macs.</p>
<p align="center"><strong><a href="https://github.com/tylerstalman/full-stack-whisper/releases/latest">Download for Mac</a></strong> · <a href="#quick-start">Quick start</a> · <a href="#contribute">Contribute</a></p>

Full Stack Whisper lives in the menu bar. Use it in Messages, a browser, email or your favorite writing app. It uses Whisper on your Mac and includes vocabulary for creators, including Full Stack Creator, Tyler Stalman and David Altizer. Edit the vocabulary or start fresh. No subscription, API key or account required.

## Quick start

1. **Check your Mac.** This build requires an Apple silicon Mac (M1 or newer) with macOS 26 or later. Download the app ZIP under [Releases](https://github.com/tylerstalman/full-stack-whisper/releases/latest), unzip it and drag **Full Stack Whisper** into **Applications**.
2. **Open the app.** This preview is ad hoc signed and has no Apple notarization. If macOS cannot verify the developer, check the source and release checksum first. If you trust the download, follow [Apple’s instructions](https://support.apple.com/en-us/102445) under **System Settings → Privacy & Security → Open Anyway**. Keep system protections enabled. A managed Mac may require administrator approval.
3. **Pick one speech model.** In **Models**, choose **Whisper Turbo** for speed or **Whisper Large v3** for accuracy. The app verifies the download and opens **Dictate**. The editor is optional.
4. **Enable Microphone and Accessibility** in Dictate. Accessibility allows the Fn shortcut and insertion in other apps. On some systems the switch appears under **Device Control and Data Access**. If needed, quit from the waveform menu and reopen the installed copy. Quit any other app using the same Fn shortcut.
5. **Try it.** Click in a text field, hold **Fn / Globe**, say “Send David the Full Stack Creator edit,” then release. For hands-free use, press **Fn + Space** to start and again to finish. **Esc** cancels. Nothing presses Send for you.

Close the window to keep the menu bar app running. Click the waveform to reopen it. Use **Settings** to change the shortcut, run at login, or choose the MacBook mic when using a Studio Display with the lid open.

## Everyday use

| Action | How |
| --- | --- |
| Practice in a web editor | Click **Test browser paste**. Try the plain and rich text fields on the local practice page. |
| Recover a missed paste | Click the intended field and press **Control + Command + V**. **Control + Command + C** copies the last result. |
| Use Messages | Click the **message body** before dictating. A detected conversation change keeps the text in Recents. |
| Edit a selection | **Control + Command + E** opens the selection in Editor. Download Qwen3 for edits, then choose a preset or dictate an instruction. Review before copying. |
| Add names and phrases | Open **Vocabulary**. The first 48 lines, up to 600 UTF-8 bytes, guide recognition. Add custom snippets and teach corrections in Recents. |
| Make a list | Say “bullet point cut the intro, next bullet mix the audio.” Say “new paragraph” to start a paragraph with cleanup enabled. |
| Preserve exact phrasing | Choose **Raw** to skip cleanup and snippet expansion. **Auto** adapts to supported chat and mail apps. Select a style manually for websites. |

## Models and privacy

Downloads come from Hugging Face only when requested. Files are verified against pinned SHA-256 hashes in [Models.swift](Sources/Models.swift) and stored in `~/Library/Application Support/Full Stack Whisper/Models`. If the download fails, use **Import a model file** with the matching file below. Once installed, recognition and editing work offline.

| Model | Size | Use |
| --- | ---: | --- |
| [Whisper Turbo Q5](https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-large-v3-turbo-q5_0.bin) | 574 MB | Fast dictation |
| [Whisper Large v3 Q5](https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-large-v3-q5_0.bin) | 1.08 GB | More demanding dictation |
| [Qwen3 4B Instruct 2507 Q4_K_M](https://huggingface.co/unsloth/Qwen3-4B-Instruct-2507-GGUF/resolve/a06e946bb6b655725eafa393f4a9745d460374c9/Qwen3-4B-Instruct-2507-Q4_K_M.gguf) | 2.5 GB | Optional editing |

The microphone is off between takes. Audio stays in memory, with a ten-minute limit per take. During pauses the app starts recognition early and checks for continued speech before insertion. Recording never sends voice or text to a transcription service. The model weights are unmodified. Personalization uses editable spelling and vocabulary hints.

Scratchpad, Editor and the last 20 dictations are held in memory until quit. Settings, corrections and snippets persist locally. Accessibility inspects focus and allows paste. The app temporarily uses the clipboard and attempts to restore it. Clipboard managers and receiving apps may retain text. Avoid secrets. Check names, numbers and important edits before sending.

## Contribute

Fork the repo, make a branch and open a pull request. Include your macOS version, chip and the steps to reproduce or verify the change. Please keep private recordings, transcripts, credentials, model files and build products out of Git.

### Build from source

On an Apple silicon Mac with Xcode 26 or newer, the macOS SDK and Homebrew installed, run these commands from the repository root.

```sh
brew install whisper.cpp llama.cpp ggml libomp
bash build.sh
open "build/Full Stack Whisper.app"
```

The script bundles native libraries, checks dependencies, signs locally and runs offline checks. Use a clean build folder when changing toolchains. The release was built with whisper.cpp 1.9.5, llama.cpp 0.8.0, ggml 0.28.0 and libomp 23.1.4. Homebrew updates may change their ABIs. Use matching libraries across both helpers.

Run `"build/Full Stack Whisper.app/Contents/MacOS/FullStackWhisper" --self-test` to repeat the fixture-free checks. Test a fresh model download, both shortcuts, cancel, a changed focus, a blank unsent Messages draft and the practice page before shipping changes to dictation. A local rebuild may require granting permissions again.

Speech runs through [whisper.cpp](https://github.com/ggml-org/whisper.cpp). Editing runs through [llama.cpp](https://github.com/ggml-org/llama.cpp). Dependency license notices for these engines, ggml and LLVM OpenMP are in the app’s Resources folder. Model weights come from their respective publishers and are separate from the release.
