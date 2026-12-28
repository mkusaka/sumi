# Release readiness

This is an engineering checklist, not a certification. Keep the release blocked until the following evidence exists for the candidate revision.

## Blocking checks

- Run make verify on the minimum and current supported macOS versions. Confirm the UI suite launches in a logged-in GUI session. Record tool versions and measured job durations before deciding on a cache strategy.
- Run the isolated device tests. Manually cover multiple displays with different scale factors, fullscreen Spaces, permission denial and revocation, global key collisions, drag destinations, focus preservation and rapid captures. See Capture.md.
- Verify 100 screenshots without loss, a 10,000-item library and 60 minutes of 1080p recording. Test all four microphone/system-audio combinations. Check A/V drift stays within 100 ms.
- Create a 20-second demo from 30 seconds by removing two seconds at each end and six in the middle. Inspect caption timing, zoom focus and decoded output in portrait and landscape.
- Test storage exhaustion, interrupted writes, recovery, stale rendered files and version migration. Protect originals on export. Recovery currently verifies playability and decodes one frame, not the full recording.
- Validate VoiceOver, keyboard navigation, text input, localization, first launch, upgrade, rollback and uninstall. Sign and notarize the exact DMG tested before publication. No automated publishing is enabled.

## Automated evidence and gaps

- Verify runs Release compilation, core, app and UI tests on macOS 15. The second job uses the current hosted macOS image for synthetic workloads and ad hoc packaging. Confirm the OS and Xcode versions in the run log. Run the full suite separately on the current release.
- The synthetic workloads exercise 100 image renders, 10,000 history entries and two decoded demo exports. These measure processing and persistence independently of real capture hardware. Record timings before setting performance budgets.
- Exercise interrupted-recording recovery in Settings and confirm unplayable originals remain accessible in Finder. Confirm cancellations leave no empty directories.

## Follow-up work

- Continue strict concurrency adoption at the app boundary. Profile full-resolution edits and history startup on target hardware.
- Extend the single cut and shared caption/zoom interval to multiple segments. Evaluate cursor tracking and shared image/video style presets.
- Complete localization and original app artwork. Keep repository documentation and source in English.
- Run device checks only from reviewed revisions in a separate private automation repository. Keep the public workflow restricted to hosted runners.
