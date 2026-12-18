# What the tests cover

The following results come from the upstream project on a single Apple silicon Mac running macOS 26.1. These are synthetic regression checks, not an estimate of accuracy across people or rooms.

## Reproduce

Run `./build.sh` and `./Tests/run.sh` from the project root. The script generates 270 local WAV files with six macOS voices and caches them in `.build/trials`. It runs each clip through two phrase settings twice, first clean and then with attenuation, synthetic reflections and noise. It uses Balanced sensitivity. Voice availability and synthesis can vary across macOS versions.

| Test | Clean | Simulated room |
| --- | ---: | ---: |
| “Computer” detected | 6/6 | 6/6 |
| False activations on “computers,” “compute,” “commuter” | 4/18 | 4/18 |
| Other clips triggering “Computer” | 0/246 | 0/246 |
| “Hey Sky” detected | 18/18 | 18/18 |
| “Hey Sky” followed immediately by a command | 12/12 | 10/12 |
| Activations on similar phrases including “Hey Skydive” | 27/54 | 29/54 |
| Other clips triggering “Hey Sky” | 0/186 | 0/186 |

The earlier “Computer” detector fired on 13 of the 18 similar clips in each condition. Competing token sequences and a slightly longer wait for the word ending reduced that to four. All four remaining false triggers were “computers.” These same six voices informed the tuning. An additional informal check with four other synthetic voices detected “Computer” in three of four clean clips and one of four noisy clips. Speaking clearly and leaving a pause after the wake word helps separate it from the next command. Speech containing the actual word can activate the helper.

[Voice control tests](../Tests/voice.mm) cover start and stop labels, hidden panels, visible controls, unknown states, expired requests, stale detections, permission loss, changed sessions, inactive desktops and duplicate suppression. They send no events to Skydive. They include a regression check for an active Stop Voice control when per-process audio looks idle. The separate live checks below require an installed copy.

## Live checks before relying on a build

Use a non-sensitive desktop and a quiet room. The following checks need a Mac with Skydive access.

1. Minimize Skydive, say “Computer,” then pause. Confirm voice starts. If the panel opens in text mode, check the last result in the dot menu. The helper must never press a keyboard shortcut.
2. While Skydive listens, check the helper menu for **Wake word paused**. Saying “Computer” again should leave the panel alone. Skydive can still hear your speech.
3. Tell Skydive “stop listening.” Wait for the dot to turn gray and the menu to report **Wake word ready**, then repeat step 1. If the helper remains paused, Skydive may still hold the audio stream.
4. Check that **Pause Listening**, quitting ChatGPT, locking the Mac and disconnecting a pinned input each stop detection. Test again after resuming.
5. Try normal conversation and background TV. If you see unwanted activations, change sensitivity, pick a different phrase or pause the helper.
6. Choose **Pause Listening**. Start and stop voice manually in Skydive. Verify that the dot still switches between green and gray while wake detection stays paused.
7. Check that unreadable controls with Skydive open and no direct input evidence produce an amber ring. Verify the tooltip and menu bar label with VoiceOver.

The app checks the voice controls and microphone input. A text-only task can still be active while the mic is off. The local helper cannot confirm that a particular voice command was understood or that usage has ended.

## Local integration diagnostics

An explicit launch with `--diagnostics` writes the current listener status, a classification of the voice control and the most recent result to local user defaults. Normal quit clears these fields. The optional `--test-voice` launch argument requests one real activation once capture is ready during the first eight seconds. It requires prior setup and all the usual permission and state checks. Neither option is used at login.

## Usage tests for version 1.4

The standalone test uses synthetic account readings and a local mock process. It does not start the menu bar app or open the microphone.

```sh
mkdir -p .build
clang++ -std=c++17 -fobjc-arc Tests/usage.mm -framework Foundation -framework Security -o .build/usage-test
.build/usage-test
```

Optional checks on a Mac with ChatGPT installed use `CHECK_CLI_SIGNATURE=1 .build/usage-test` to validate the CLI signature or `CHECK_LIVE_USAGE=1 .build/usage-test` to fetch current percentages with a signed-in account.

For a live UI check, compare the weekly number to Settings → Usage. Verify that the second field appears on activation, populates at the next successful refresh, and clears when voice stops. Check that the gray dot still shows the weekly number. Verify that **Refresh Usage** updates the timestamp without changing microphone state.

## Auto-stop checks for version 1.5.1

The offline clock tests in `Tests/run.sh` cover the five-minute threshold, speech resets and missing or delayed frames. To exercise the Apple classifier as well, pass a 16 kHz mono speech WAV to `.build/speech-test` after compiling it. The classifier check feeds 305 seconds of generated silence, the supplied speech and three seconds of silence. Neither test opens the microphone.

For a live check, enable auto-stop on a quiet, unlocked Mac with the same input selected in both apps. Start Skydive and verify that speech resets the countdown near expiry. Leave the room quiet for five minutes and check for a gray dot and a return to wake-word detection. Only explicit voice-stop controls qualify. A Mute-only UI must keep listening with a warning. An Unmute-only response after a press must not turn the indicator gray or rearm wake detection. Disable auto-stop and confirm the countdown stops. Live testing uses account allowance.

## Session history checks for version 1.6

Run the following offline. Tests use a temporary database and synthetic allowance readings.

```sh
mkdir -p .build
clang++ -std=c++17 -fobjc-arc -ISources Tests/history.mm Sources/History.mm -framework Foundation -lsqlite3 -o .build/history-test
.build/history-test
```

Open **Usage History…** before the first session and check the empty state. During the next normal voice session verify the duration advances, then stop and check the final row and menu summary agree. Reopen the window after restarting the helper to check persistence. No new session should appear from opening history or refreshing while idle.

## Activation checks for version 1.7

```sh
mkdir -p .build
clang++ -std=c++17 -fobjc-arc -ISources Tests/activations.mm Sources/History.mm -framework Foundation -lsqlite3 -o .build/activation-test
.build/activation-test
```

The offline tests cover the pause boundary, continuous speech, sibilance, a 1.6 database upgrade, blocked attempts, matched requests, stale and cancelled requests, flags, restarts and undo. The test optionally takes a 1.6 database path and works on a temporary copy. All rows added by the test are synthetic.

After building, pass your own 16 kHz mono WAVs to `.build/check ".build/Hey Skydive.app/Contents/Resources" 0 0 clip.wav`. Compare against `NO_PAUSE_CHECK=1` and repeat with `ROOM=1`. Set `TRACE_WAKE=1` to print filter decisions and timings. During normal use, check that a blocked match has no new session, a normal start has a linked entry, and flags can be undone after reopening the window. A live start uses account allowance.
