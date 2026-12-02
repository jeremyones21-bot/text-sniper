# Text Sniper

A small macOS menu-bar utility that copies text off your screen. Press **Cmd+Shift+2**, drag a box over any text, and Text Sniper reads it with Apple's on-device Vision framework and puts it on your clipboard.

Built August 2026, open-sourced December 2026.

## Features

- Global hotkey (Cmd+Shift+2) that works in any app
- Drag-to-select overlay; press Esc to cancel
- On-device OCR with Apple Vision, so nothing leaves your Mac
- Options to keep or flatten line breaks and to play a sound on copy
- Optional launch at login
- Runs in the menu bar with no Dock icon

## Download

Download [Text-Sniper-1.0.dmg](https://github.com/jeremyones21-bot/text-sniper/releases/latest/download/Text-Sniper-1.0.dmg), open it, and drag the app to Applications. It is signed with a Developer ID and notarized by Apple.

## Requirements

- macOS 14 or later
- Xcode command line tools (`xcode-select --install`) to build
- Screen Recording permission, which macOS asks for on first use

## Build and install

```sh
git clone https://github.com/jeremyones21-bot/text-sniper.git
cd text-sniper
./build.sh
```

The script compiles the app with `swiftc`, generates the icon from `icongen.swift`, signs the bundle (with an Apple Development identity if you have one, otherwise ad-hoc), and installs it to `/Applications`.

If macOS asks again for Screen Recording permission after a rebuild, that is expected with ad-hoc signing.

## How it works

The whole app is a single Swift file, `Sources/main.swift`:

- `RegisterEventHotKey` (Carbon) for the global hotkey
- A full-screen selection overlay
- ScreenCaptureKit to grab the selected region
- `VNRecognizeTextRequest` (Vision) to read the text, sorted top to bottom and left to right
- `NSPasteboard` to copy the result

## License

MIT. See [LICENSE](LICENSE).
