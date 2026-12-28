# Capture checks on macOS

Use a dedicated test account and synthetic windows. Keep private screens, permission dialogs, file paths and raw recordings out of the repository and CI logs. Record only the OS and build versions, display configuration, test IDs, results and sanitized diagnostics.

## Still images

1. **CAP-01** Deny Screen Recording permission. Invoke region capture and check that Sumi reports the failure, continues to open history and releases the shortcut. Enable access in System Settings, restart if prompted, and retry.
2. **CAP-02** Arrange two displays at different scales with the secondary display left of or above the primary display. Put a contrasting test grid on each. Select a known rectangle on each screen, in all four drag directions. Verify native pixel dimensions and each edge against the grid. Drag across a display boundary and confirm the capture stops at the starting display's edge.
3. **CAP-03** With overlapping synthetic windows, enter region capture and press Space. Check the frontmost matching window is highlighted. Toggle back, then cancel with Escape. Verify no capture was saved. Repeat with a right-click and with an external display disconnected during selection.
4. **CAP-04** Select a window by clicking its exposed title bar. Check its contents, including the part occluded by another window, without neighboring pixels. Verify that window styling applies once and native shadows are absent in the original.
5. **CAP-05** Trigger repeated captures while typing in a separate app, including in a full-screen Space. Verify that typing continues in that app after selection. Check that overlays, selection instructions and previous previews do not appear in the result.

## Recordings

1. **REC-01** Record a synthetic animation with a synchronized visual flash and audio pulse. Run region, display and window modes with both audio sources off, system audio only, microphone only and both on. Use headphones to avoid capturing speaker output in microphone tests. Check the expected sources in the saved recording, including the silent case.
2. **REC-02** Deny microphone access. Verify recording with a microphone fails clearly and that silent recording still works. Restore access and retry. Check Sumi does not request microphone access for silent recordings.
3. **REC-03** Stop a recording immediately after starting, then repeat normally. Check that a playable recording appears only after finalization or a clear error appears. Stop via the operating system and verify that another capture can start.
4. **REC-04** Close the target window or disconnect the target display mid-recording. Confirm no unrelated display is recorded. Check error recovery and retention of previously saved items.
5. **REC-05** Capture an hour of a 1080p test source at 30 fps on the reference machine. Decode the first and last ten seconds and check for continuous playback and audio drift under 100 ms. Record peak memory and file size.

## Follow-up measurements

- Verify cursor movement and hit testing when a target window moves during selection. Window geometry and stacking are sampled when selection starts.
- Check aspect ratios of very tall and very wide recordings against hardware encoder limits.
- Check the recording state transition when the source disappears during startup. Stream startup and first encoded frame may occur at different times.
