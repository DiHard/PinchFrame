<div align="center">

<img src="docs/images/icon.svg" width="128" height="128" alt="PinchFrame icon">

# PinchFrame

Region screenshots and screen recording for Mac, right from the menu bar.

[![Download for Mac](https://img.shields.io/badge/Download_for_Mac-5468EC?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/DiHard/PinchFrame/releases/latest/download/PinchFrame.dmg)

[![Version](https://img.shields.io/github/v/release/DiHard/PinchFrame?label=version&color=5468EC)](https://github.com/DiHard/PinchFrame/releases/latest)
[![macOS 15+](https://img.shields.io/badge/macOS-15%2B-555555)](#requirements)
[![License: MIT](https://img.shields.io/badge/license-MIT-555555)](LICENSE)

[Русская версия](README.ru.md)

</div>

PinchFrame is a lightweight, native macOS menu-bar app for fast region screenshots, quick annotations, and region screen recording — built in Swift for Apple silicon with zero third-party runtime dependencies.

Instead of hunting for tiny resize handles, PinchFrame lets you drag any edge or corner of the selection frame, move it from the inside, or fine-tune it right on your Mac trackpad with two-finger pinch and edge-swipe gestures.

## Features

- **Effortless selection frame**
  - Drag any edge or corner to resize; drag anywhere inside to move.
  - Pinch with two fingers on a trackpad to scale the entire frame around its center.
  - Hover over an edge and swipe across it with two fingers to nudge just that edge.
  - Press the arrow keys to move the frame pixel by pixel, or hold `⇧` to move it faster.
  - Multi-display and Retina (1× / 2×) aware, with a live pixel-dimension badge.
- **Built-in screenshot annotations**
  - Arrow, straight line, rectangle, semi-transparent highlighter, and text.
  - 7 ink colors (red, orange, yellow, green, blue, white, black) and step-by-step undo (`⌘Z`).
  - Copy directly to the clipboard as PNG (`⌘C`) or save to disk (`⌘S`).
- **Region video recording**
  - Records the selected region to H.264 MP4 (up to 4K, 30 fps) using Apple's `ScreenCaptureKit`.
  - Optional microphone voice recording right from the capture toolbar.
  - Captures a subtle cursor glow and click-ring highlight in the recorded video while keeping recording controls hidden from the output.
  - Instant preview window after stopping: play back, copy the MP4 file to the clipboard (`⌘C`) to paste into Finder or messaging apps, or save (`⌘S`).
- **Fast, unobtrusive, and local**
  - Lives in the menu bar (`LSUIElement`) and keeps your active app's focus intact during capture.
  - Global shortcut `⌘⇧9` with automatic fallback to `⌥⌘⇧9` if `⌘⇧9` is taken.
  - Optional launch at login via `SMAppService`.
  - English and Russian interface that follows your Mac's language.
  - No cloud uploads, no accounts, no telemetry.
  - Updates itself from GitHub when you agree. It goes online for nothing else, and you can turn the automatic check off.

## Install

1. Download [**PinchFrame.dmg**](https://github.com/DiHard/PinchFrame/releases/latest/download/PinchFrame.dmg), open it and drag PinchFrame to **Applications**.
2. Open PinchFrame from Applications. It is not notarized by Apple, so macOS says that it could not verify the app. Click **Done**, not *Move to Trash*.
3. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to the message about PinchFrame. Confirm with your password.
4. The PinchFrame icon appears in the menu bar. Press **⌘⇧9** and allow screen recording when macOS asks.

### Updates

When a new version is out, a dot appears in the PinchFrame icon. Right-click the icon and choose **Update to…**: PinchFrame shows what is new, downloads the version, checks its signature, replaces itself and restarts. macOS does not ask for permissions or **Open Anyway** again.

PinchFrame asks GitHub about new versions at launch and every six hours. To stop these checks, turn off **Check for Updates Automatically** in the same menu.

Version 0.3.0 cannot update itself: download the new version once and replace the old one in Applications.

## How It Works

### Taking a Screenshot

1. Press **⌘⇧9** or left-click the PinchFrame viewfinder icon in the menu bar.
   On first capture, macOS will ask for **Screen Recording** permission in System Settings.
2. Click and drag to select a region on any display.
   - Drag any side or corner to resize, or drag the interior to reposition.
   - Pinch with two fingers on the trackpad to shrink or expand the frame.
   - Point at a single edge and scroll across it with two fingers to adjust that edge precisely.
   - Press the arrow keys to move the frame by one pixel, or hold **⇧** to move it faster.
3. Optionally pick an annotation tool (arrow, line, rectangle, highlighter, text) and ink color from the floating toolbar.
4. Press **⌘C** (or click Copy) to copy the PNG to the clipboard, **⌘S** to save a PNG file, or **Esc** to cancel.

### Recording a Video

1. Press **⌘⇧9** and select the area you want to record.
2. Toggle the **Voice** checkbox on the toolbar to include or skip microphone audio (macOS will request **Microphone** permission the first time).
3. Click the camera icon or press **⌘R** to start recording. A red outline marks the capture area, a floating timer shows elapsed time, and your pointer gets a soft glow (with a ring on click) in the video.
4. Stop recording by clicking **Stop**, clicking the red stop icon in the menu bar, or pressing **⌘⇧9** again (or **⌥⌘⇧9** if using the fallback shortcut).
5. In the preview window, press **⌘S** to save the MP4 or **⌘C** to copy the video file to the clipboard. Press **Esc** to discard after confirmation.

> Clipboard copies of video point to a temporary file managed by PinchFrame until the next copy or app exit. Save the MP4 if you want to keep it permanently.

### Shortcuts & Controls

| Action | Shortcut / Gesture |
|---|---|
| Start capture / Stop recording | `⌘⇧9` (fallback `⌥⌘⇧9`) or left-click menu bar icon |
| Open menu bar menu (launch at login, updates, quit) | Right-click or Control-click menu bar icon |
| Scale selection frame | Two-finger pinch on trackpad |
| Nudge a single frame edge | Hover edge + two-finger swipe across it |
| Move the frame by one pixel | Arrow keys |
| Move the frame faster | `⇧` + arrow keys |
| Undo last annotation | `⌘Z` |
| Start video recording | `⌘R` |
| Copy screenshot (PNG) or video (MP4 file) | `⌘C` |
| Save screenshot (PNG) or video (MP4) | `⌘S` |
| Cancel capture / Close preview | `Esc` |

## Requirements

- Mac with Apple silicon (`arm64`)
- macOS 15.0 or later

## Building from Source

You need Xcode with Swift 6 support. Clone the repository and run the build script from the repository root:

```sh
python3 -B Native/build.py
open Native/PinchFrame.app
```

By default, `Native/build.py` builds a Release bundle signed ad hoc (`-`), verifies the signature, and atomically installs `Native/PinchFrame.app`. Such a copy refuses updates from GitHub, because they are signed with another certificate.

### Keeping macOS Permissions Across Rebuilds

Ad-hoc signatures change on every rebuild, which causes macOS to ask for Screen Recording and Microphone permissions again. To keep permissions across rebuilds, sign with a persistent local certificate from your Keychain:

```sh
PINCHFRAME_SIGN_IDENTITY="Your Local Signing Certificate" \
PINCHFRAME_SIGN_CERT_HASH="<optional-sha1-fingerprint>" \
python3 -B Native/build.py
```

### Direct `xcodebuild`

You can also build directly without Python:

```sh
xcodebuild -project Native/PinchFrame.xcodeproj -scheme PinchFrame \
  -configuration Release -destination 'generic/platform=macOS' \
  -derivedDataPath Native/DerivedData CODE_SIGN_IDENTITY=- build
open Native/DerivedData/Build/Products/Release/PinchFrame.app
```

## Testing & Quality Checks

Run the standalone geometry, PNG export, and annotation alignment check (1× and 2× scale):

```sh
sh Native/Tests/check.sh
```

The repository also includes a full quality pipeline (Xcode Swift Testing suite on synthetic frames, formatting, SwiftLint, Periphery, Ruff, basedpyright, architecture boundary checks, and diff coverage):

```sh
make setup
make check
```

All automated tests run on synthetic frames and isolated pasteboards — they do not request screen permissions, open system dialogs, or touch your running app.

## Architecture

The app is a single Xcode target split into folders. Each folder uses only the ones listed for it, and `make arch` checks that:

- `Native/Sources/Geometry` — Pure `CoreGraphics` geometry for hit-testing edges/corners, drag/pinch/scroll resizing, and pixel-exact cropping. Uses no other folder and compiles standalone.
- `Native/Sources/Shared` — Dialogs, the base panel with the palette, and temporary file cleanup. Uses no other folder.
- `Native/Sources/Capture` — Multi-display capture via `ScreenCaptureKit`, selection overlay, trackpad gestures, vector annotations, floating toolbar, PNG rendering, and clipboard. Uses `Geometry` and `Shared`.
- `Native/Sources/Video` — `SCRecordingOutput` video recording, cursor highlight overlay, live timer, and `AVPlayerView` preview. Uses `Geometry`, `Shared`, and `Capture`.
- `Native/Sources/Update` — Check for new GitHub releases, signature verification, and replacement of the installed app. Uses `Shared`.
- `Native/Sources/App` — Menu-bar entry point, login item, permissions, Carbon global hotkeys, and the session that leads from selection to recording and preview. Uses all of them.
- `Native/Sources/Resources` — App icon, `Info.plist`, entitlements, and the Russian translation of the interface; the English texts live in the code.
- `Native/Installer` — Layout and background of the disk image window.

## License

PinchFrame is released under the [MIT License](LICENSE).
