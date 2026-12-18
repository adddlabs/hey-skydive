# Using Hey Skydive

[OpenAI says background listening counts toward usage](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac). Hey Skydive lets you stop voice between conversations and restart it hands-free. Any usage savings are unmeasured.

> **Two different listeners.** When you say “stop listening,” you're talking to Skydive. The helper can still use your mic. To stop the helper too, choose **Pause Listening** from its menu bar dot or quit it.

## Try it

1. With ChatGPT open and Skydive minimized, say **“Computer”** once. Pause until you see the Skydive mic turn on.
2. Ask a question. While Skydive shows Stop Voice or reports active audio input, the dot turns bright green and the helper pauses wake detection.
3. Tell Skydive **“stop listening.”** Once Skydive returns to its idle voice state, the helper starts listening for the wake word again. The dot should turn gray. Check the menu for **Wake word ready** before the next request. An amber ring means the microphone state is unconfirmed.

There are no simulated keystrokes. [VoiceControl.mm](../Sources/VoiceControl.mm) uses macOS Accessibility to find an explicit Start Voice or unmute control in Skydive. If needed, it asks macOS to reopen the Skydive app. It checks the target process and input activity again before acting. One wake can make at most one start request. It then waits up to four seconds for Skydive to expose a stop or mute control or report active audio input. If no confirmation arrives, it reports the uncertainty without clicking again.

## Before installing

- Use an Apple silicon Mac with Apple Command Line Tools. The build targets macOS 14.2 or newer. Development and testing used macOS 26.1. Skydive has its own [availability and setup requirements](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac).
- Open Skydive in ChatGPT once, complete its microphone setup, and leave ChatGPT running. Your keyboard shortcut can be set to anything.
- The helper matches English control labels. On an unsupported build or another language it may be unable to find Start Voice. If the control is missing, the helper leaves the frontmost app alone.
- Read [how the microphone and permissions work](#privacy-and-permissions). This app can activate from another voice or a recording. Keep it paused around sensitive conversations.

## Build from source

Download this repository and open Terminal in the project directory. Install Apple's command line tools with `xcode-select --install` if needed. Inspect [the build script](../build.sh) before running it.

```sh
./build.sh --install
```

The script fetches pinned dependencies over HTTPS, checks their SHA-256 hashes, builds locally and opens `~/Applications/Hey Skydive.app`. The app is ad hoc signed on your Mac. There is no prebuilt, notarized download. You can run `./build.sh` alone to compile without installing or opening anything.

On first launch, choose **Enable Listening** or **Keep Paused**. With ChatGPT running, grant the helper **Microphone** and **Accessibility** in System Settings → Privacy & Security when prompted. Quit and reopen the helper if it still shows a pending permission. An update may require you to remove the previous Hey Skydive entry from Accessibility and add the new copy. **Open at Login** is optional.

## Controls

<img src="wake-word.png" alt="Wake Word menu showing Computer selected, plus Hey Sky, Jarvis, Skydive and Hey Skydive" width="150" align="right">

- **Wake Word** selects one of five phrases. “Computer” is the default. “Computers” and ordinary sentences containing the word can trigger it.
- **Sensitivity** lets you trade missed words against false triggers. Start with Balanced.
- **Microphone** defaults to the built-in mic with the lid open and the system's default external mic when closed. [Apple disconnects the built-in mic when the lid closes](https://support.apple.com/guide/security/hardware-microphone-disconnect-secbbd20b00b/web). Pin an input to prevent automatic switching.
- **Test Start Voice** runs the same start request without speaking. Use it only when you want to activate Skydive. The menu shows the last result. Allow two seconds between attempts.

To uninstall, disable **Open at Login**, quit from the menu bar dot, delete the app and remove its permission entries.

## Auto-stop

Choose **Stop listening after 5 min without speech** to enable this optional feature. While the dot is green and the helper is enabled, the helper uses its selected microphone for local [Apple Sound Analysis](https://developer.apple.com/documentation/soundanalysis). It pauses wake-word detection during that time. Audio stays in memory. No transcript or recording is created by the helper.

Check the countdown in the menu or hover over the dot. Talking, whispering, singing or voices from a speaker can reset it. The classifier cannot identify the speaker and can miss quiet speech. Make sure the helper and Skydive hear the same microphone.

After 300 seconds of analyzed audio without detected speech, the helper looks for **Stop Voice**, **Stop Voice Mode** or **Stop Listening**. It skips Mute, Switch to Typing, Stop Skydive and Quit. If none of the supported controls is available, it keeps monitoring and shows a warning in the menu.

After one press, the helper waits for idle audio input and an enabled Start Voice, Start Voice Mode or Start Listening control, or for Skydive to close with idle input. An Unmute label alone cannot confirm a stop. While confirmation is pending, wake-word detection stays suspended. If the dot stays green or amber, check Skydive directly. The dot cannot confirm that account usage has stopped. Tasks can continue after voice stops.

This option defaults to off. Version 1.5.1 does not inherit the older auto-mute setting.

**Pause Listening** suspends both wake detection and auto-stop. Locking the Mac, sleep, changing microphones, losing the audio stream or losing permissions interrupts the timer. If leaving the Mac unattended, stop Skydive voice directly and pause the helper.

## Usage readings

While the desktop is unlocked, the helper requests the signed-in account’s allowance through the [Codex app server](https://developers.openai.com/codex/app-server/). The request runs in the background even if wake-word detection is paused. It launches the OpenAI-signed Codex executable bundled in ChatGPT under `/Applications` and asks for `account/rateLimits/read`. The CLI may contact OpenAI using its existing sign-in. The helper does not read credentials, request a reset or send audio in this lookup. Raw allowance readings stay in memory. The helper saves a summary of each listening session locally.

A missing CLI, an unexpected signature, a failed request or a missing weekly window produces a dash. Compare the result with ChatGPT Settings → Usage for the same account. The update interval runs from the start of each request. Use **Refresh Usage** for an earlier reading.

A new listening session starts with a fresh reading, ignoring the previous idle sample. The second reading shows the drop in the weekly allowance as a percentage of the full weekly allowance. A short session can finish before two readings arrive. The counter disappears when voice stops. Locking, sleep, switching users or losing the microphone state for five seconds ends the measurement. A weekly reset starts a new baseline.

## Usage History

Open the menu bar dot for **Last session** and select **Usage History…** for start and end times, duration, the percentage of the weekly allowance used across the account and measurement status. The first weekly reading after activation sets the baseline. The idle refresh immediately after a confirmed stop finishes the measurement, including for sessions under a minute. A new session invalidates any outstanding stop refresh.

- **0%** means there was no visible change at whole-percent precision. A dash means there were too few comparable readings. Other activity on the account can contribute, and delayed charges can be missed.
- **Partial** means a reading at a boundary was unavailable, superseded or separated by a reset. Measured portions on either side of a reset are added without subtracting across the reset.
- **Interrupted** means observation ended without a confirmed stop. Examples include locking the Mac, losing microphone status, or quitting the helper. An unexpected exit preserves the most recent checkpoint, normally within 30 seconds. A later observation starts a separate row.

History starts with version 1.6. The helper stores times, duration, measured percentage and status in `~/Library/Application Support/Hey Skydive/Sessions.sqlite` until removed. It stores no account identifier, audio, transcripts or task details. The log covers this Mac user across sign-ins. Quit Hey Skydive before removing the database to clear history.

## Activation history

Starting with 1.7, **Usage History… → Activations** shows wake-word matches and test attempts received by the helper, including attempts blocked before voice starts. Select a row for its local detection time, selected phrase, microphone name, sensitivity and result. The time refers to the audio callback that detected the match. It is displayed to milliseconds, with accuracy limited by audio buffering and inference. Token span measures elapsed time between the model’s first and last token estimates. It does not measure confidence. A dash indicates a missing or inapplicable measurement.

A session is associated with a helper request only when Skydive starts within four seconds after the helper submits Start Voice. This timing is evidence of a possible link. Simultaneous manual starts can still be misattributed. Other sessions, including those predating the update, show **Other / unknown**. The menu test and developer voice test share the test path. A flag marks a recorded session for later review and can be undone. Flags do not change the detector or remove usage. These details share the same local database and retention as session history. No audio, command text or transcript is added.

With **Require a pause around “Computer”** enabled, a local filter checks for approximately 140 ms of quiet before the utterance and 150 ms after it. It uses the sound level of recent 10 ms frames and checks for a sustained hiss near the ending, such as the final S in “computers.” The quiet measurements are estimates from a rolling 1.8 second window. Noise, reverberation, fast speech or an unusually long word can affect results. An isolated word spoken by someone else or a recording can still activate voice. Disable the option to restore 1.6 detection. Other wake words are unchanged.

## Privacy and permissions

The helper processes microphone buffers in memory with [sherpa-onnx](https://k2-fsa.github.io/sherpa/onnx/kws/index.html). It doesn't save audio, transcribe conversations, send audio over the network or read screen contents. Preferences such as the selected microphone and phrase are stored on this Mac. ChatGPT handles the session after activation under its own settings and data policies.

Accessibility is a broad system permission. This helper uses it to read Skydive’s Session menu and relevant button labels and invoke a voice-start action or an optional stop-voice action. It checks ChatGPT, the login session, current input device and permissions first. It suspends listening when ChatGPT closes or the session locks or sleeps.

[Core Audio activity](../Sources/SkydiveState.h) indicates an active input stream. It cannot prove whether Skydive is interpreting particular speech. The helper checks Skydive and its agent separately from other apps. macOS can attribute a stream to a shared system service, so the helper also uses Skydive’s own Session menu and named buttons. If an audio query fails, it waits. It never treats another app’s use of the mic as evidence that Skydive is listening. A text-only task with the mic off can still be switched to voice. If an update changes the process identifier, labels or audio behavior, the handoff may fail.

## Development

```sh
./Tests/run.sh
```

Tests exercise voice-state decisions and local synthetic speech from macOS `say`. They do not open the microphone. See [test results and live checks](testing.md) for the known false triggers and what still needs real-world testing.

[MIT license](../LICENSE) for the helper. See [third-party dependencies](../THIRD_PARTY.md) for the libraries and model downloaded at build time.
