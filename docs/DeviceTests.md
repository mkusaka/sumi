# Real screen capture tests

These tests exercise macOS global shortcuts, ScreenCaptureKit, the preview panel and the editors. Unlike the fixture-based UI tests, they **capture the active display**. They are intentionally absent from the default Xcode project and GitHub-hosted pull request checks.

## Prepare a Mac

1. Use a dedicated, logged-in macOS 15 or newer test account on an isolated Mac. Sign out of messaging and sync services. Close unrelated windows, disable notifications and show synthetic content only. Keep the screen unlocked for the full run. Use the default keyboard layout and ensure Control-Shift-2 and Control-Shift-3 are free.
2. Install Xcode and XcodeGen. Use a clean, reviewed revision. Do not run untrusted pull request code on a runner with recording privileges. Do not put signing credentials or production data on the test machine.
3. Build the Debug app and allow Screen & System Audio Recording for Sumi in System Settings. Allow UI automation for the test runner if prompted. Relaunch after permission changes. A new build may require granting permission again. Disable system audio and microphone recording in Sumi for these two tests.
4. Close Xcode before invoking the script. It temporarily generates the device scheme in the ignored project, then restores the ordinary project on exit. Avoid concurrent builds in this checkout.

## Run

```sh
SUMI_DEVICE_TESTS=1 bash Scripts/test-device.sh
```

The script runs the following XCUITests serially with fresh library IDs.

- **Display** sends Control-Shift-3, opens the thumbnail, then verifies that the captured image can be reopened after a relaunch.
- **Recording** sends Control-Shift-2, checks that recording remains active, sends the shortcut again to stop, and opens the video from the preview panel.

Both tests decode the resulting files, check for a single media folder per action and remove their isolated temporary library on exit. If the test process crashes, reset the test account before running again.

Treat a permission prompt, skipped test or missing result as a failed device run. Check that both tests executed. Xcode result bundles can contain screen images even when tests pass. Keep them on the isolated machine, remove them after triage and reset the test account between builds. Publish only a sanitized status, the tested revision and OS version.

These smoke tests do not cover the entire release matrix. See [Capture checks](Capture.md) for other capture modes, microphone combinations, denied permissions, multiple displays and extended recordings.
