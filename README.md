<p align="center"><img src="docs/icon.png" width="128" alt="MenuMote icon"></p>

<h1 align="center">MenuMote</h1>

<p align="center">An Apple TV remote that lives in your Mac's menu bar and Control Center.</p>

<p align="center"><a href="../../releases/latest"><b>⬇︎ Download the latest release</b></a></p>

---

Click the MenuMote button in the menu bar (or Control Center) and a remote drops down — no app window,
no focus stealing. It talks to your Apple TV directly over your local network, the same way the
iPhone's Apple TV remote does.

## Features
- **Control Center & menu bar button** — add it like any built-in control.
- **Siri Remote–style layout** — clickpad, Back, TV/Home, Play/Pause, volume, mute, power (wake/sleep). Hold buttons for long-press actions.
- **Trackpad gestures** over the clickpad
  - two-finger swipe → move up/down/left/right (right-click the remote → **Swipe Sensitivity** to adjust)
  - tap → select
  - two-finger swipe in from the left edge → back
- **Keyboard** — arrows, Return (select), Esc/⌫ (back), Space (play/pause), H (home), +/− (volume), M (mute).
- **Multiple Apple TVs** — pick which one from the menu at the top.
- **Open at Login** and other options — right-click the remote.

## Install
1. Download `MenuMote-x.y.z.zip` from [Releases](../../releases/latest), unzip, and move **MenuMote.app** to Applications.
2. Open it. If macOS says it can't verify the developer, go to **System Settings → Privacy & Security** and click **Open Anyway**.
3. Allow local network access when asked.
4. **Control Center → Edit Controls → MenuMote**, then drag it into the menu bar if you like.
5. Pick your Apple TV, click **Continue**, and type the code shown on your TV.

Requires **macOS 26** or later.

## Build from source
Requires Xcode 26+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
xcodegen generate
xcodebuild -project MenuMote.xcodeproj -scheme MenuMote -configuration Release -destination generic/platform=macOS -derivedDataPath build build
open build/Build/Products/Release/MenuMote.app
```

Set `DEVELOPMENT_TEAM` in `project.yml` to your own team ID to sign it yourself.

## Releasing
```bash
scripts/release.sh 1.0.0
```
Bumps the version, builds, signs (Developer ID + notarization when available), tags, and publishes a GitHub Release.

## How it works
- `Control/` — a WidgetKit `ControlWidgetButton` that runs `OpenRemoteIntent` without bringing the app forward.
- `App/Views/` — the remote and the first-run setup window.
- `App/PopoverPanel.swift` — a non-activating, popover-style panel so your current window keeps focus.
- `App/Companion/` — a from-scratch Swift implementation of Apple's Companion protocol: OPACK, TLV8,
  SRP-6a pair-setup, Curve25519 pair-verify, ChaCha20-Poly1305 framing, and HID button events.
- Pairing keys are stored in your Keychain.

Protocol details were worked out with help from the excellent [pyatv](https://github.com/postlund/pyatv) project.

---
MenuMote is not affiliated with or endorsed by Apple Inc. Apple TV is a trademark of Apple Inc.
