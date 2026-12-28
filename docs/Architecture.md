# Architecture

Sumi runs in a single menu bar process. Capture, rendering and persistence use Apple frameworks and SQLite. The local Swift package has no third-party dependencies.

## Boundaries

- **SumiCore** owns geometry, preview placement and capture transitions. Keep AppKit windows, ScreenCaptureKit objects and file access out of this package. A generic recording handle allows the transition tests to use simple values.
- **SumiApp** coordinates UI actions on the main actor. WindowRegistry manages editor lifetimes. Acquire the session before awaiting permission, selection or recording startup. Stop consumes the recording handle exactly once. Remain in finalization until the recording has finished writing.
- **Capture** adapts display, region and window selection to ScreenCaptureKit. Keep coordinate conversions in CaptureGeometry and cover mixed-scale and negative-origin displays.
- **Library** owns local capture directories. HistoryIndex reconciles SQLite metadata against originals. The index contains identifiers, timestamps and media kinds. Treat damaged indexes, unknown future schemas and inaccessible files as distinct cases.
- **ImageRecipe and VideoPlan** describe edits. ImageRender flattens image edits. VideoRender builds the composition and VideoFrame draws effects. Video times refer to the source. Convert composition time back to source time when applying effects after a cut.
- **ShareService** coordinates preview and history exports. Clip snapshots the recipe into a staging directory. Check the revision again before replacing rendered media or publishing a copy. Reject destinations inside the library. Keep temporary output beside the destination for replacement.

## Data lifecycle

Each capture gets a UUID directory. Keep the original PNG or MP4 unchanged during edits. Store edits in project.json. Rendered copies are disposable. A missing recipe means an unedited capture. An unreadable or malformed recipe must stop sharing, since falling back to an original can expose redacted content.

Recording starts in pending.mp4. Recovery checks interrupted recordings at startup. Preserve undecodable media and offer Reveal in Finder. Only discard an abandoned directory if it is empty. The clipboard and files exported outside the library have independent lifetimes.

## Verification boundaries

Use package tests for deterministic transitions and geometry. Use hosted XCTest for file, SQLite, media and rendering behavior. Use UI tests for user-visible workflows with synthetic captures. The benchmark scheme checks larger inputs and decoded pixels. Real permissions, audio routing, Spaces and capture timing require the [device suite](DeviceTests.md) and [manual checks](Capture.md).
