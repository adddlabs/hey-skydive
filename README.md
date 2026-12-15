# Hey Skydive

Leaving Skydive listening between questions [counts toward your usage](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac), even in silence. Hey Skydive lets you restart voice without reaching for the keyboard.

Tell Skydive **“stop listening”** when you’re done. When you need it again, say **“Computer”** and wait for the mic to turn on.

This unofficial Mac menu bar app keeps listening locally for the wake word. It never saves or uploads audio. Other voices can trigger it. Choose **Pause Listening** in the waveform menu to turn off the helper’s mic.

## Install

You’ll need an Apple silicon Mac, macOS 14.2+, Apple Command Line Tools, and Skydive set up in ChatGPT with English controls.

```sh
git clone https://github.com/casperamy/hey-skydive.git
cd hey-skydive
./build.sh --install
```

Keep ChatGPT open. Choose **Enable Listening** and allow **Microphone** and **Accessibility** when prompted.

[Setup and privacy](docs/guide.md) · [Tests](docs/testing.md) · [MIT license](LICENSE) · [Third-party notices](THIRD_PARTY.md)
