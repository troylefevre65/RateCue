# Contributing to RateCue

Use macOS 15 or later with a Swift 6 toolchain. The contributor checks do not need a Music subscription, Automation permission, or external hardware.

1. Create a topic branch: `git switch -c your-topic`.
2. Reproduce the behavior and add a focused regression test when changing format detection, transport, or alignment.
3. Run `sh Scripts/check.sh` from the repository root. Use `swift test --filter '<test-name>'` for focused iteration. The full check rebuilds and signs `dist/RateCue.app` with the stable local `RateCue Local Development` identity when available; set `RATECUE_SIGN_IDENTITY` for a different identity. Otherwise it warns and falls back to ad-hoc signing.
4. Share the change with its purpose, test results, and any remaining live test conditions. Keep unrelated edits in separate commits.

If hosted on GitHub, the [macOS workflow](.github/workflows/check.yml) runs the same checks once for each pull request. A push starts none, so a commit pushed straight to `main` is not checked there: start the workflow by hand from the Actions page, or with `gh workflow run check.yml`.

## Code map

The [developer and engineer guide](DEVELOPER-ENGINEER.md#code-map) maps the files inside each of these.

| Path | Responsibility |
| --- | --- |
| [`Sources/RateCue`](Sources/RateCue) | Menu bar, preferences, and user-facing diagnostics. |
| [`Sources/RateCuePlatform`](Sources/RateCuePlatform) | Public macOS interfaces, CLI commands, fixture generation, and device readback. |
| [`Sources/RateCuePolicy`](Sources/RateCuePolicy) | Testable evidence ranking and rate-write decisions. |
| [`Tests/RateCueTests`](Tests/RateCueTests) | Regression tests and synthetic format controls. |

## Evidence and reporting

- Keep estimates out of the write path. Review the [confidence model](SPECIFICATION.md#4-confidence-model) before adding a new evidence source. Use public, documented interfaces and permitted UI observations; do not depend on private frameworks. Music's system-log records are used only through the versioned, bounded parser the [specification](SPECIFICATION.md#5-privacy-and-clean-room-boundaries) allows: add a record there, with a captured example in a test, before relying on it.
- A panel snapshot is not independent proof of the active rendition, even when newly opened or when its rate agrees with Music's track rate. Exercise same-rate 16/24-bit transitions, stale panels, missing values, interruptions, and focus changes; count unknown and stale outcomes separately from successful reads.
- For a live test report, include the macOS version, build revision, output model and connection type, playback source, expected format, observed format, and the minimal reproduction steps. Distinguish a simulated result, a live device readback, and a digital sample comparison.
- Keep the reason for a design apart from what was observed, in the app's own texts as in the documents. Say what an option does. Say why it may help as a reason, with words such as *may* and *to reduce the risk of*. Say that something was seen only where it was, with the device, the date and the version, and call arithmetic arithmetic. A readback shows what a device is set to. It shows nothing of the samples that reach it, or of how they sound.
- Redact track identifiers, personal file paths, device UIDs, credentials, and sensitive system error text. Do not commit Music downloads, live recordings, generated app bundles, or signing material. Generate the synthetic fixtures locally as described in the [test plan](PLAN.md#repeatable-live-trial).

## Versioning and packaging

The app and CLI read the product version and build from [`Packaging/Info.plist`](Packaging/Info.plist). Update those fields deliberately for releases; none of the packaging scripts auto-increments them or has a separate version number. Scripts are versioned with the project revision. `RATECUE_SIGN_IDENTITY` optionally selects a signing identity; the preferred default is the local `RateCue Local Development` identity, with ad-hoc fallback. Do not commit signing identities or credentials. Signing alone does not make a build sandboxed or notarized. [`Packaging/notarize-release.sh`](Packaging/notarize-release.sh) makes a notarized release on a Mac that holds a Developer ID; the signer's name and team are never written into this repository.

RateCue contributions use the repository's [GPL-3.0-only license](LICENSE). Submit only work you have the right to license. Keep third-party names, notices, and source attribution with any material you are authorized to redistribute. See [NOTICE](NOTICE) for LosslessSwitcher credit and provenance.
