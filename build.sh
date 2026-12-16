#!/bin/bash
# Run with bash on Apple silicon. All output stays inside build/.
set -euo pipefail
cd "$(dirname "$0")"
[[ "$(uname -m)" == arm64 ]] || { echo "Use an Apple silicon Mac without Rosetta."; exit 1; }
export MACOSX_DEPLOYMENT_TARGET=26.0
mkdir -p build
tmp=$(mktemp -d "$PWD/build/compile.XXXXXXXX")
app="$tmp/Full Stack Whisper.app"
d="$app/Contents"
f="$d/Frameworks"
r="$d/Resources"
mkdir -p "$d/MacOS" "$f" "$r"
brewroot=$(brew --prefix)
w="$brewroot/opt/whisper.cpp"
l="$brewroot/opt/llama.cpp"
g="$brewroot/opt/ggml"
o="$brewroot/opt/libomp"
for component in "$w" "$l" "$g" "$o"; do
  [[ -d "$component" ]] || { echo "Missing $component. See README.md"; exit 1; }
done
cp -L "$w/lib/libwhisper.1.dylib" "$l/lib/libllama.0.dylib" "$g/lib/libggml.0.dylib" "$g/lib/libggml-base.0.dylib" "$g"/libexec/*.so "$o/lib/libomp.dylib" "$f/"
cp "$w/LICENSE" "$r/WhisperCPP.txt"
cp "$l/LICENSE" "$r/llama.txt"
cp "$g/LICENSE" "$r/GGML.txt"
cp "$o/LICENSE.TXT" "$r/OpenMP.txt"
cp Sources/{Try.html,FullStackWhisper.icns} "$r/"
cp Sources/Info.plist "$d/"
cpp=(-O3 -std=c++17 -arch arm64)
libs=(-I"$g/include" -L"$g/lib" -lggml -lggml-base -Wl,-rpath,@executable_path/../Frameworks)
clang++ "${cpp[@]}" -I"$w/include" Sources/Engine.cpp -L"$w/lib" -lwhisper "${libs[@]}" -o "$d/MacOS/Listen"
clang++ "${cpp[@]}" -I"$l/include" Sources/Writer.cpp -L"$l/lib" -lllama "${libs[@]}" -o "$d/MacOS/Writer"
sign="${SIGN_IDENTITY:--}"
for bin in "$f"/* "$d/MacOS/Listen" "$d/MacOS/Writer"; do
  chmod u+w "$bin"
  if [[ "$bin" == *.dylib ]]; then
    install_name_tool -id "@rpath/$(basename "$bin")" "$bin" 2>/dev/null
  fi
  while read -r dep; do
    [[ -f "$f/$(basename "$dep")" ]] || { echo "Unbundled dependency $dep"; exit 1; }
    install_name_tool -change "$dep" "@rpath/$(basename "$dep")" "$bin" 2>/dev/null
  done < <(otool -L "$bin" | awk '/^\t\/(opt|usr\/local)\//{print $1}')
  codesign -fs "$sign" "$bin" 2>/dev/null
done
clang++ "${cpp[@]}" -c Sources/Input.cpp -o "$tmp/Input.o"
swiftc -target arm64-apple-macosx26.0 -import-objc-header Sources/Input.h \
  -module-cache-path "$PWD/build/Modules" -O -swift-version 5 Sources/*.swift \
  -Xlinker "$tmp/Input.o" -lc++ -framework IOKit -framework CoreAudio -framework AudioToolbox \
  -o "$d/MacOS/FullStackWhisper"
for bin in "$d"/MacOS/* "$f"/*; do
  while read -r dep; do
    case "$dep" in
      /System/*|/usr/lib/*) ;;
      @rpath/*) [[ -f "$f/${dep#@rpath/}" || "$dep" == @rpath/libswift* ]] || { echo "Missing $dep"; exit 1; } ;;
      *) echo "Nonportable dependency $dep"; exit 1 ;;
    esac
  done < <(otool -L "$bin" | awk '/^\t/{print $1}')
done
codesign --force --sign "$sign" "$app"
codesign --verify --deep --strict "$app"
"$d/MacOS/FullStackWhisper" --self-test
if [[ -e 'build/Full Stack Whisper.app' ]]; then
  mv 'build/Full Stack Whisper.app' "$tmp/previous.build"
fi
mv "$app" build/
echo "Built build/Full Stack Whisper.app"
