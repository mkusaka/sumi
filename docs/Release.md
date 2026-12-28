# Packaging Sumi

Use a clean, trusted checkout on a dedicated Mac. Keep signing keys, provisioning files, personal media and test results outside the repository. Never expose credentials to a pull request or a workflow that checks out unreviewed changes.

## Local smoke test

Run `make bootstrap`, `make verify`, then `bash Scripts/package.sh --local`. This creates an ad hoc signed disk image marked `-local` in the ignored `.build/releases` directory. Use it on the build Mac only. The script never publishes a release.

## Developer ID release

1. Review the full commit, including build scripts and dependencies. Confirm the exact commit passed CI. Use a clean checkout, a dedicated signing Keychain, an installed Developer ID Application certificate and its private key.
2. Set the public version and monotonic build number in `project.yml` before tagging. Verify the version packaged in the application matches the tag.
3. Create a notary profile interactively with `xcrun notarytool store-credentials`. Provide the profile name as `SUMI_NOTARY_PROFILE`, full certificate label as `SUMI_SIGNING_IDENTITY`, and team identifier as `SUMI_TEAM_ID` in the local process environment. Never paste credentials into tracked files or enable shell tracing.
4. Run `make verify` and `bash Scripts/package.sh --release`. The script archives with hardened runtime, grants the audio input entitlement, checks signatures, submits the app and disk image to Apple, staples each ticket and checks Gatekeeper acceptance. Packaging requires internet access. Capturing and editing do not.
5. Inspect the output in `.build/releases`. Run `shasum -a 256 -c *.sha256` from that directory. Never publish a local candidate, signing logs, the Keychain, derived data or a test result bundle.

## Release gate

On clean test accounts on the minimum supported and current macOS versions, test the exact signed disk image. Verify a fresh install and an upgrade from the previous candidate. Confirm the permission prompts, standard shortcut handoff, actual screen and window captures, a video with audio, editing, export and retained history. Verify denied access and recovery. Run the device suite when available and record its results against the commit and artifact checksum. Do not publish if a required run is missing or failed.

Publish only the verified disk image, matching checksum and reviewed release notes from the tagged commit. Keep the previous verified binary and a pre-upgrade project backup for recovery. Withhold a broken release and preserve user data until recovery has been tested.
