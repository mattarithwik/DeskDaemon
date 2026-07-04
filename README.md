# DeskDaemon

Control macOS with hand gestures. DeskDaemon watches your webcam, recognizes hand poses on-device with Apple Vision, and triggers local actions such as keyboard shortcuts, media keys, and system commands.

Everything runs locally on your Mac. Camera frames are never uploaded.

## Features

- Menu bar app with start/stop capture, settings, and diagnostics
- 20+ configurable gestures (open palm, pinch, swipes, thumbs up/down, and more)
- Actions include keyboard shortcuts, media keys, Mission Control, window snapping, and opening apps
- Bindings are disabled by default until you explicitly enable them
- Diagnostics view for frame rate, detection latency, and recent events

## Requirements

- macOS 14.0 or later
- A Mac with a built-in or external camera
- Xcode 16+ (or Swift 6 toolchain)
- Camera permission and Accessibility permission (required for real actions)

## Quick start

### 1. Clone the repository

```bash
git clone https://github.com/mattarithwik/DeskDaemon.git
cd DeskDaemon
```

### 2. (Recommended) Install a local codesign certificate

Accessibility permission is tied to the signed app binary. A stable local identity helps avoid re-granting access after rebuilds:

```bash
./Scripts/install-local-codesign-cert.sh
```

### 3. Build the app

```bash
./Scripts/build-app.sh
```

This produces `.build/DeskDaemon.app`.

### 4. Run the app

```bash
open .build/DeskDaemon.app
```

### 5. Grant permissions and configure bindings

1. Click the hand icon in the menu bar.
2. Open **Settings → Permissions** and grant **Camera** and **Accessibility**.
3. Open **Settings → Bindings** and enable gestures with the actions you want.
4. Click **Start Capture** from the menu bar.

Use **Diagnostics** to confirm gestures are detected before enabling destructive actions.

## Development

Run tests:

```bash
swift test
```

Run the binary directly (without the `.app` bundle):

```bash
swift build -c debug --product DeskDaemon
.build/debug/DeskDaemon
```

The `.app` bundle is preferred because it includes the camera usage description in `Info.plist`.

## Configuration

Settings are stored at:

```
~/Library/Application Support/DeskDaemon/settings.json
```

Optional build environment variable:

| Variable | Purpose |
|----------|---------|
| `DESKDAEMON_CODESIGN_IDENTITY` | Override the codesign identity used by `Scripts/build-app.sh` |

## Project structure

```
DeskDaemon/
├── Package.swift              # Swift Package Manager manifest
├── Scripts/
│   ├── build-app.sh           # Build + bundle + codesign
│   └── install-local-codesign-cert.sh
├── Sources/
│   ├── DeskDaemonApp/         # Menu bar UI and app shell
│   └── DeskDaemonCore/        # Camera, Vision, gestures, actions
└── Tests/
    └── DeskDaemonCoreTests/
```

## Privacy

DeskDaemon processes camera frames entirely on your Mac. No network access, no cloud services, and no telemetry.
