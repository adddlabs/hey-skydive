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

The dot updates about once a second while the desktop is unlocked, even when wake detection is paused. It cannot measure credits or detect usage from typed tasks. To prevent a new voice session while away, pause the helper and mute Skydive separately.

## Install

You’ll need an Apple silicon Mac, macOS 14.2+, Apple Command Line Tools, and Skydive set up in ChatGPT with English controls.

```sh
git clone https://github.com/adddlabs/hey-skydive.git hey-skydive-indicator
cd hey-skydive-indicator
./build.sh --install
```

Keep ChatGPT open. Choose **Enable Listening** and allow **Microphone** and **Accessibility** when prompted.

[Setup and privacy](docs/guide.md) · [Tests](docs/testing.md) · [MIT license](LICENSE) · [Third-party notices](THIRD_PARTY.md)
