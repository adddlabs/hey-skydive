#!/bin/bash
set -euo pipefail
if [[ $# -gt 1 || (${1:-} != "" && ${1:-} != --install) ]]; then
  echo 'Usage: ./build.sh [--install]' >&2; exit 2
fi
cd "$(dirname "$0")"
if [[ -d /Library/Developer/CommandLineTools ]]; then
  export DEVELOPER_DIR=/Library/Developer/CommandLineTools
fi
[[ $(uname -m) == arm64 ]] || { echo 'Apple silicon required'; exit 1; }
mkdir -p .build
cd .build
fetch() {
  local path=$1 hash=$2 url=$3
  if [[ ! -f "$path" ]]; then
    curl -fsSL --retry 3 "$url" -o "$path.part"
    echo "$hash  $path.part" | shasum -a 256 -c -
    mv "$path.part" "$path"
  fi
  echo "$hash  $path" | shasum -a 256 -c -
}
sherpa=https://github.com/k2-fsa/sherpa-onnx/releases/download
source=https://raw.githubusercontent.com/k2-fsa/sherpa-onnx/v1.12.39
ort=https://raw.githubusercontent.com/microsoft/onnxruntime/v1.24.4
fetch lib.tar.bz2 c3c1fbdd3fd5d5e705e8c16be03e1da38901753ce4a989a9ceb1f6c6eceedb7d \
 "$sherpa/v1.12.39/sherpa-onnx-v1.12.39-osx-arm64-static-no-tts-lib.tar.bz2"
fetch model.tar.bz2 f170013b4716e41b62b9bfd809687c207cef798ef9bc6534d524e17af9b6561a \
 "$sherpa/kws-models/sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01.tar.bz2"
fetch c-api.h 437b1279047877167d8fadc74a60d47f3df514d703fdac1c1b6851da9bc2fdb4 "$source/sherpa-onnx/c-api/c-api.h"
fetch k2-fsa.license cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30 "$source/LICENSE"
fetch microsoft.license 2f07c72751aed99790b8a4869cf2311df85a860b22ded05fa22803587a48922c "$ort/LICENSE"
fetch ThirdPartyNotices.txt 0e07b95f3a8d6230037707c5c4a2b554d12c4cb67369669ac255635528ffcee2 "$ort/ThirdPartyNotices.txt"
# Never link stray archives or sign files left by a previous build.
work=$(mktemp -d "$PWD/stage.XXXXXXXX")
cleanup() {
  if [[ "$work" == "$PWD"/stage.* && -d "$work" ]]; then
    find "$work" -depth -delete
  fi
}
trap cleanup EXIT
for item in lib model; do
  mkdir "$work/$item"
  tar -xjf "$item.tar.bz2" -C "$work/$item" --strip-components 1
done
name="Hey Skydive.app"
app="$work/$name"
res="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$res"
cp ../Sources/Info.plist "$app/Contents/"
for part in encoder decoder joiner; do cp "$work"/model/"$part"-*-64.onnx "$res/$part.onnx"; done
cp "$work"/model/{tokens.txt,README.md} k2-fsa.license microsoft.license ThirdPartyNotices.txt "$res/"
flags=(-std=c++17 -O2 -mmacosx-version-min=14.2 -I../Sources -I. -Wl,-dead_strip)
libs=("$work"/lib/lib/*.a -framework Foundation -framework Accelerate -framework CoreML)
clang++ "${flags[@]}" ../Tests/check.cpp "${libs[@]}" -o check
clang++ "${flags[@]}" -fobjc-arc -Wall ../Sources/*.mm "${libs[@]}" \
  -framework Cocoa -framework ApplicationServices -framework AVFoundation -framework CoreMedia -framework CoreAudio -framework SoundAnalysis \
  -lsqlite3 -framework IOKit -framework Security -framework ServiceManagement -o "$app/Contents/MacOS/HeySkydive"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
if [[ -L "$name" || ( -e "$name" && ! -f "$name/Contents/MacOS/HeySkydive" ) ]]; then
  echo "Unexpected build destination: $name" >&2; exit 1
fi
if [[ -e "$name" ]]; then mv "$name" "$work/previous.app"; fi
mv "$app" "$name"
app="$name"
if [[ ${1:-} == --install ]]; then
  dest="$HOME/Applications/$app"
  if pgrep -x HeySkydive >/dev/null; then echo 'Quit Hey Skydive before updating.'; exit 1; fi
  if [[ -e "$dest" ]] && [[ $(plutil -extract CFBundleIdentifier raw "$dest/Contents/Info.plist") != local.voicecomputer.HeySkydive ]]; then
    echo "Another app is already at $dest"; exit 1
  fi
  mkdir -p "$HOME/Applications"
  if [[ -L "$dest" ]]; then echo 'Refusing to overwrite a symbolic link.' >&2; exit 1; fi
  staging=$(mktemp -d "$HOME/Applications/.hey-skydive.XXXXXXXX")
  ditto "$app" "$staging/$app"
  codesign --verify --strict "$staging/$app"
  if [[ -e "$dest" ]]; then mv "$dest" "$staging/previous.app"; fi
  if ! mv "$staging/$app" "$dest"; then
    if [[ -d "$staging/previous.app" ]]; then mv "$staging/previous.app" "$dest"; fi
    exit 1
  fi
  if [[ -d "$staging/previous.app" ]]; then
    mkdir -p "$HOME/.Trash"
    mv "$staging/previous.app" "$HOME/.Trash/Hey Skydive-${staging##*.}.app"
  fi
  rmdir "$staging"
  open "$dest"
fi
