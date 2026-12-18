#!/bin/bash
# Render speech directly to WAV files, and test the voice state machine offline.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -d /Library/Developer/CommandLineTools ]]; then
  export DEVELOPER_DIR=/Library/Developer/CommandLineTools
fi
mkdir -p .build
clang++ -std=c++17 -fobjc-arc -ISources Tests/speech.mm Sources/SpeechMonitor.mm \
  -framework Foundation -framework AVFoundation -framework CoreMedia -framework SoundAnalysis -o .build/speech-test
.build/speech-test
clang++ -std=c++17 -fobjc-arc Tests/usage.mm -framework Foundation -framework Security -o .build/usage-test
.build/usage-test
clang++ -std=c++17 -fobjc-arc -ISources Tests/history.mm Sources/History.mm -framework Foundation -lsqlite3 -o .build/history-test
.build/history-test
clang++ -std=c++17 -fobjc-arc -ISources Tests/activations.mm Sources/History.mm -framework Foundation -lsqlite3 -o .build/activation-test
.build/activation-test
[[ -x .build/check && .build/check -nt Sources/Detector.hpp && .build/check -nt Tests/check.cpp ]] || ./build.sh
clang++ -std=c++17 -fobjc-arc -ISources Tests/voice.mm -framework Cocoa -framework CoreAudio -o .build/voice-test
.build/voice-test

folder=.build/trials
mkdir -p "$folder"
voices=(Samantha Daniel Rishi Karen 'Eddy (English (US))' 'Flo (English (US))')
clips=()
render() {
  local rate="$1" phrase="$2" wav
  local options=()
  if [[ -n "$rate" ]]; then options=(-r "$rate"); fi
  wav="$folder/${voice%% *}$rate-$phrase.wav"
  if [[ ! -s "$wav" ]]; then
    say -v "$voice" ${options[@]+"${options[@]}"} -o "$wav" --file-format=WAVE --data-format=LEI16@16000 "$phrase"
  fi
  clips+=("$wav")
}
for voice in "${voices[@]}"; do
  for phrase in 'Computer' 'Jarvis' 'Hey Sky' 'Hey Skydive' 'Skydive' 'Computers' 'commuter' 'compute' 'Hey Scott' 'Hey guys' 'hey Skype' 'garbage' 'the service' 'harvest' 'I use my laptop' 'I need a new monitor' 'Could you open my calendar?' 'the sky is blue' 'Can you help me with this?'; do
    render '' "$phrase"
  done
  for rate in 155 225; do
    for phrase in 'Hey Sky' 'Hey guys' 'Hey Scott' 'Hey Skype' 'Hey Siri' 'Hey Sky, open my messages' 'this guy' 'the sky' 'Hi Sky' 'hey, can you' 'this guy is here' 'thanks guys' 'Hey Kai'; do
      render "$rate" "$phrase"
    done
  done
done
for mode in clean room; do
  if [[ $mode == room ]]; then export ROOM=1; else unset ROOM; fi
  echo "Testing $mode"
  resources=".build/Hey Skydive.app/Contents/Resources"
  .build/check "$resources" 0 0 "${clips[@]}" | tee ".build/computer-$mode.txt" | \
    awk -v total="${#clips[@]}" '
      /-Computer\.wav$/ { heard+=$1; wake++; next }
      /-(Computers|compute|commuter)\.wav$/ { similar+=$1; near++; next }
      { other+=$1; negatives++ }
      END {
        printf "Computer %d/%d, similar triggers %d/%d, other triggers %d/%d\n",
               heard,wake,similar,near,other,negatives
        exit (NR != total || wake != 6 || heard < wake-1 || other > 0 || similar > 6)
      }'
  .build/check "$resources" 1 0 "${clips[@]}" | tee ".build/final$mode.txt" | \
    awk -v total="${#clips[@]}" '
      /-Hey Sky\.wav$/ { heard+=$1; wake++; next }
      /-Hey Sky, / { command+=$1; prompts++; next }
      /-(Hey Sky[dD]ive|Hi Sky|Hey Scott|[Hh]ey Skype)\.wav$/ { similar+=$1; near++; next }
      { other+=$1; negatives++ }
      END {
        printf "Hey Sky %d/%d, with command %d/%d, soundalike triggers %d/%d, other triggers %d/%d\n",
               heard,wake,command,prompts,similar,near,other,negatives
        exit (NR != total || heard < wake-1 || command < prompts-3 || other > 0 || similar > 30)
      }'
done
