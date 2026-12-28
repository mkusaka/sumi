# Release readiness

This is an engineering checklist, not a certification. Keep the release blocked until the following evidence exists for the candidate revision.

## Blocking checks

- Run make verify on the minimum and current supported macOS versions. Confirm the UI suite launches in a logged-in GUI session. Record tool versions and measured job durations before deciding on a cache strategy.
- Run the isolated device tests. Manually cover multiple displays with different scale factors, fullscreen Spaces, permission denial and revocation, global key collisions, drag destinations, focus preservation and rapid captures. See Capture.md.
- Verify 100 screenshots without loss, a 10,000-item library and 60 minutes of 1080p recording. Test all four microphone/system-audio combinations. Check A/V drift stays within 100 ms.
- Create a 20-second demo from 30 seconds by removing two seconds at each end and six in the middle. Inspect caption timing, zoom focus and decoded output in portrait and landscape.
- Test storage exhaustion, interrupted writes, recovery, stale rendered files and version migration. Protect originals on export. Recovery currently verifies playability and decodes one frame, not the full recording.
- Validate VoiceOver, keyboard navigation, text input, localization, first launch, upgrade, rollback and uninstall. Sign and notarize the exact DMG tested before publication. No automated publishing is enabled.

## Implementation notes and remaining refinements

- The app currently uses one target organized by concern. Move pure models into packages and finish strict Swift 6 concurrency checking after the first macOS build.
- Styling is currently separate for images and video. Add shared named presets, arbitrary background colors and configurable preview duration and placement.
- The video editor supports one middle cut and one shared timed caption/zoom interval. Add multiple segments, export progress, a visual timeline, unsaved-change prompts and optional cursor tracking in later iterations.
- Profile full-resolution image editing and history startup. Move interactive rendering off the UI thread and replace the startup index rebuild with incremental reconciliation if needed.
- Add user-visible handling for unplayable partial recordings and abandoned empty capture directories. Storage cleanup currently requires explicit confirmation.
- Add Japanese localization and original app artwork. Repository documentation and source remain English.
- Run device checks only from reviewed revisions in an isolated environment. Set up a separate private automation repository for scheduled device testing. Keep the public workflow restricted to hosted runners.
