# Sumi

Sumi is a local-first screen capture and editing app for macOS 15 or later. Capture a window with padding and a soft shadow, annotate a screenshot or trim a recording into a short product demo.

**Development status:** pre-release. Signed distribution checks and device testing are required before the first release. See [release readiness](docs/Readiness.md).

## Build

Use a Mac with Xcode 16 or newer, the macOS 15 SDK or newer, Python 3 and Homebrew. Select the Xcode developer directory before building.

```sh
make bootstrap
make build
open .build/Build/Products/Release/Sumi.app
```

For development, run `make project` and open the generated Sumi.xcodeproj. Change project.yml instead of editing generated files. The app uses Swift 5 language mode with the Swift 6 toolchain. The local SumiCore package uses Swift 6 mode. See [architecture](docs/Architecture.md).

## Capture

Grant screen recording access in System Settings when prompted and relaunch if needed. Microphone and system audio are opt-in. The menu bar icon opens capture commands and becomes a stop control while recording.

| Default keys | Action |
| --- | --- |
| Control-Shift-2 | Start or stop display recording |
| Control-Shift-3 | Capture the display under the pointer |
| Control-Shift-4 | Select a region, press Space for a window or Escape to cancel |
| Control-Shift-5 | Open the capture menu |
| Control-Shift-6 | Open history |

To use Command-Shift shortcuts, first disable conflicting shortcuts in System Settings → Keyboard → Keyboard Shortcuts → Screenshots. Select the matching profile in Sumi Settings. To switch back, turn that profile off and restore system shortcuts manually.

- Double-click a preview or history thumbnail to edit. Drag a preview into another app, or use Copy or Save. Closing a preview keeps the capture. Settings control the preview corner and timeout.
- Window screenshots start with padding equal to 8% of the shorter edge. Turn this off in Settings. Image changes save locally as you edit. Use Redact for sensitive content and inspect the flattened export before sharing.
- The video editor uses seconds on the original timeline. Set the trim points, optionally remove a middle section, choose framing, then add a timed caption and zoom. Valid changes save automatically. Scrub the source timeline to place effects. Export MP4 renders the result and shows progress.
- Settings → Manage Storage previews cleanup by age or size. Removal permanently deletes the selected originals and edits. Exported copies outside the library remain.

## Privacy

Sumi stores media and edits in its Application Support directory, with a SQLite index. It does not require a service, account, analytics or network uploads. Originals remain unredacted until deleted. System clipboard sharing, third-party drop destinations and synchronized export folders are outside Sumi's control.

## Verify

```sh
make format
make verify
```

Verification includes the public-file scan, SwiftFormat, SwiftLint, Release build, unit and integration tests, and fixture-based UI tests. Run the core suite with `swift test --package-path Packages/SumiCore`. Run app suites with `make test` or `make e2e`. UI tests require a logged-in graphical session. See [device tests](docs/DeviceTests.md) for real display recording tests on a dedicated Mac. Never attach private captures or unfiltered test bundles to public issues.

Pushes to main and manual runs also execute `make benchmarks` and a local DMG build on the current macOS runner. These checks use synthetic media and need no screen recording permission or signing secrets.

[Capture checks](docs/Capture.md) · [Packaging](docs/Release.md) · [MIT license](LICENSE)
