# Hey Skydive

Leaving Skydive listening between questions [counts toward your usage](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac), even in silence. Hey Skydive lets you restart voice without reaching for the keyboard.

Tell Skydive **“stop listening”** when you’re done. When you need it again, say **“Computer”** and wait for the mic to turn on.

This unofficial Mac menu bar app keeps listening locally for the wake word. The helper processes microphone buffers in memory. Other voices can trigger it. Choose **Pause Listening** from the menu bar dot to turn off the helper’s mic.

## Skydive microphone indicator

This fork of [Hey Skydive](https://github.com/casperamy/hey-skydive) replaces the waveform with a dot that tracks Skydive’s microphone. Hover or open the menu to check both Skydive and the local wake word.

| Menu bar | Meaning |
| --- | --- |
| Bright green dot | Skydive reports active audio input or offers a Stop Voice or Mute control. |
| Smaller gray dot | Skydive appears idle or closed. The local wake word may still be listening. |
| Amber ring | A start is pending or the helper cannot confirm the microphone state. Check Skydive directly. |

The dot updates about once a second while the desktop is unlocked, even when wake detection is paused. To prevent a new voice session while away, pause the helper and stop Skydive voice separately.

## Weekly allowance and session usage

The number beside the dot is the weekly allowance remaining. It turns orange below 25% and red below 10%. Open the menu for reset times, the five-hour allowance when available, the last successful refresh and **Refresh Usage**.

| Example | Meaning |
| --- | --- |
| Gray dot · 78% | 78% of the week remains. |
| Green dot · 78% · — | Listening started. Waiting for two readings. |
| Green dot · 76% · −2% | The account used 2% of the weekly allowance since the first listening reading. |

The counter measures the change in the shared allowance. Concurrent ChatGPT and Codex tasks can contribute. Whole-percent reporting can hide small changes and updates may arrive late. This cannot identify Skydive-only costs or measure purchased credits.

The helper checks at session boundaries, every minute while listening and every five minutes while idle. A dash means the reading is unavailable. [Details and privacy](docs/guide.md#usage-readings).

## Usage History

Open the menu bar dot to see the last session’s duration and percentage of the weekly allowance used. Choose **Usage History…** for a chronological log with the latest session first, including any current session. Times and measured percentages stay on this Mac. Recording begins with version 1.6. [How measurements work](docs/guide.md#usage-history).

## Reducing false starts in 1.7

**Require a pause around “Computer”** is enabled by default for that wake word. Say it on its own and wait for green before your command. Turn the option off in the menu to restore the previous behavior. The filter can miss intentional calls and cannot tell who spoke.

In **Usage History…**, select a session to see the associated detection and choose **Mark False Activation** or undo the flag. The **Activations** tab also shows attempts the helper blocked. This local log includes timestamps, the selected phrase, input device name, sensitivity, timing measurements and the outcome. No audio or transcripts are stored. [Details and limitations](docs/guide.md#activation-history).

## Optional five-minute auto-stop

Select **Stop listening after 5 min without speech** from the menu bar dot. This is off by default. The helper uses its selected microphone and Apple Sound Analysis locally while Skydive listens. Speech restarts the countdown in the menu. After five minutes without detected speech the helper looks for **Stop Voice**, **Stop Voice Mode** or **Stop Listening**. It never falls back to Mute, Stop Skydive or Quit. Check the menu if the dot remains green or amber. Other tasks may still use your allowance.

Nearby voices and speaker audio can reset the timer. Pausing the helper, locking the screen or losing audio interrupts monitoring. Check the dot before leaving your Mac. [Limitations and privacy](docs/guide.md#auto-stop).

## Install

You’ll need an Apple silicon Mac, macOS 14.2+, Apple Command Line Tools, and Skydive set up in ChatGPT with English controls.

```sh
git clone https://github.com/adddlabs/hey-skydive.git hey-skydive-indicator
cd hey-skydive-indicator
./build.sh --install
```

Keep ChatGPT open. Choose **Enable Listening** and allow **Microphone** and **Accessibility** when prompted.

[Setup and privacy](docs/guide.md) · [Tests](docs/testing.md) · [MIT license](LICENSE) · [Third-party notices](THIRD_PARTY.md)
