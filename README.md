# RateCue

<p align="center">
  <img src="Branding/RateCue-Icon-1024.png" alt="RateCue icon" width="160">
</p>

<p align="center"><strong>See what Apple Music is really playing, and keep your DAC in step with it.</strong></p>

<p align="center">
  <a href="https://github.com/troylefevre65/RateCue/actions/workflows/check.yml"><img src="https://github.com/troylefevre65/RateCue/actions/workflows/check.yml/badge.svg" alt="macOS checks"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0--only-blue.svg" alt="License: GPL-3.0-only"></a>
  <img src="https://img.shields.io/badge/macOS-15%2B-lightgrey.svg" alt="macOS 15 or later">
  <a href="CHANGELOG.md"><img src="https://img.shields.io/badge/version-0.2.1-informational.svg" alt="Version 0.2.1"></a>
</p>

RateCue is a macOS menu bar app and command-line toolkit for Apple Music listeners with an external DAC. It shows the sample rate and bit depth of the track that is playing, says how it knows, shows the format of the track that comes next, and can set the DAC to match.

### Get the preview

1. Download `RateCue-0.2.1.zip` from the [0.2.1 release](https://github.com/troylefevre65/RateCue/releases/tag/v0.2.1) and unzip it. It runs on Apple silicon and Intel Macs.
2. Move **RateCue** to your Applications folder and open it.
3. macOS will refuse the first launch, because this preview is not notarized by Apple. Open **System Settings → Privacy & Security**, scroll to the message about RateCue, and click **Open Anyway**. This is needed once.
4. Start Music, click RateCue in the menu bar, and turn on **Monitor Apple Music**. Allow the Automation prompt.

That is all for seeing what is playing. Having the DAC follow the music is optional and off until you turn it on: choose your DAC under **Select Output Device**, then enable **MIDI Setup Switcher** in the same menu. Requires macOS 15 or later.

The [installation guide](INSTALL.md) covers the permissions macOS asks for, updating and uninstalling.

### At a glance

- **The format in plain words.** `96 kHz / 24-bit` in the menu bar: green when Music's own decoder confirms it, amber with `≈` when it is an estimate.
- **What comes next.** Music buffers the next track early; RateCue shows the format it chose before the track starts.
- **A DAC that follows the music.** The experimental MIDI Setup Switcher sets the device's sample rate and bit depth when the track's format changes, optionally just ahead of the track change.
- **Evidence you can inspect.** Every reading names its source. Track format, device setting, output route and bit-perfect status are never mixed up.
- **Scriptable.** The same executable is a CLI with JSON output, built for repeatable checks.

RateCue is for listeners who want to know what they are hearing, and for developers and hardware reviewers who want evidence instead of one opaque indicator. It is the spiritual successor to [LosslessSwitcher](https://github.com/vincentneo/LosslessSwitcher), written from scratch. [How RateCue compares](COMPARISON.md) sets it beside LosslessSwitcher and nine other projects.

**Status: development preview (0.2.1).** RateCue has been exercised on one Mac (macOS 27.2) with one DAC. Switching for streamed tracks is experimental and off by default. No output configuration is qualified for the separate Auto Switch path, and no sensor profile is calibrated. Nothing here establishes bit-perfect playback. The build is not sandboxed or notarized. See the [changelog](CHANGELOG.md) for what each version adds.

## What the display means

| Display | Meaning |
| --- | --- |
| Green `96 kHz / 24-bit` | **Confirmed.** For a streamed track, Music's decoder reported this format for the track, it matches the variant Music selected for the track, and its rate matches the one Music's scripting interface gives. For an authorized local file, the file header agrees with Music's track rate. |
| Green `44.1 kHz / lossy` | Confirmed in the same way, for a lossy stream. There is a rate and no source bit depth. |
| Amber `≈96 kHz / 24-bit` | **Estimate.** A decoder report RateCue could not corroborate, usually because the track was already playing when RateCue started, or a snapshot of Music's Lossless panel. |
| Amber `≈96 kHz / —` | Only Music's reported sample rate is available. The bit depth is unknown and is not guessed. |
| Neutral `— / —` | No current source format is available. |

Green describes the format Music is decoding. It is Music's own account, cross-checked between separate parts of Music. It is not an independent measurement, and no color says anything about the samples that reach the DAC.

The cross-check is what earns the green. Stream selection and rendering are separate parts of Music, and each logs the format on its own. In two days of collected records (macOS 27.2), the variant chosen at buffering matched the format the decoder then reported for all 346 items that had both. The ALAC codec's own description of the stream was logged alongside 173 of them and included the same format each time. A lossy report was never preceded by a lossless variant. Music logs no buffering record for about one item in six; the variant it logged when it queued the item then stands in, and it agreed with the report on all 69 such items. Those are observations on one Mac and one listener's catalog. A track for which RateCue saw neither record stays amber.

Under the green there is still the correlated bit-depth model, which you see when a reading is amber. It starts from provisional, uncalibrated rate-conditioned priors (44.1 kHz: 70% 16-bit / 30% 24-bit; 88.2/96/176.4 kHz: 30% / 70%; 192 kHz: 5% / 95%; otherwise 50% / 50%), then updates the candidate probabilities with bounded evidence likelihood weights. Music panel and Music log/decoder observations share one independence family, so only the strongest non-conflicting weight from that family is multiplied; duplicate influences remain visible with zero log-odds effect. Accepted observations persist only within the unchanged playback context. A candidate is published only when accepted evidence exists, its posterior is at least 90%, and no conflict exists. These model outputs are not calibrated confidence claims.

The menu's **Status** line says how the selected device relates to a confirmed track format: **Device matches the track format**, or the two formats when they differ. For an estimate it says **Track format estimated**. Neither a device's configured rate nor a DAC LED establishes source bit depth.

### Current detection baseline

While **Monitor Apple Music** is on, RateCue follows three records that Music
writes to the unified log for each queue item, through one long-running
`log stream` child process:

| Record | When Music writes it | What RateCue takes from it |
| --- | --- | --- |
| Variant selection | About a second after the previous track starts | The lossless format Music selected for the next item (**Up Next**, "queued") |
| Buffering start | Typically 11–24 seconds before a natural track change; at the boundary for a skip | The variant Music actually chose (**Up Next**, "buffered") |
| Decoder report | At the audible boundary, and again on resume, restart or a change of rendition | The rendered rate and bit depth. Shown in green once it agrees with the variant above and with Music's track rate |

A decoder report belongs to the track Music's scripting interface shows when
the item's first report coincides with that track's estimated start, or when
the item was already recorded as that track's. An item recorded for one track
is never evidence for another. Two unclaimed items too close to tell apart are
withheld when they disagree. A report whose rate differs from Music's track
rate is not published; Music can show the rate of a rendition it is still
buffering. A zero-depth report marks a lossy rendition and leaves depth
unknown. All of this is unverified correlation evidence, not source-format
proof.

Replaying two days of this build's own collected records (398 track starts,
macOS 27.2) through the tracker: it gave the same depth as the previous build
on all 326 tracks where both had one, supplied evidence for 65 tracks that
build left unknown for their whole length, and withheld 5 tracks that Music
had actually played as lossy but were shown as 16-bit. For 2 tracks the
capture did not contain the decoder report. The buffered variant matched the
first decoder report for all 346 items that had one and went on to play. In a 15-minute live
capture the stream delivered each record within 12 ms of its log timestamp;
the previous build published depth a median 0.94 s after the boundary. Those
are measurements on one Mac, one DAC and one listener's catalog, not a
qualification.

In the first minutes of the running menu app, depth was published 131–169 ms
after RateCue first saw each new track, across natural changes, skips and a
resume. That is not the delay from the audible boundary: RateCue still waits
for Music's scripting interface to show the new track, which lags the decoder
report. On the one natural change timed against the log, the result was on
screen at most 1.2 s after the report. For the observed format change, the
device write began in the second after the report.

The stream child used 3.4 s of CPU and about 2 MB of memory over that
15-minute capture; the cost it adds to the system log daemon was not measured.
**No log-privacy profile is needed.** Some tools ask you to install a configuration profile that stops macOS writing `<private>` in place of certain log fields, because they match tracks by title and Music logs the title as a private field. RateCue reads only fields Music logs as public: the item tag, the sample rate and bit depth in the decoder report, and the variant in the buffering and selection records. It does not use titles at all. RateCue was developed on a Mac with such a profile installed and then checked with it removed: macOS hid the private fields again within minutes, and the track changes that followed were confirmed as before, including a change of bit depth that the switcher followed. [With or without a log-privacy profile](INSTALL.md#with-or-without-a-log-privacy-profile) sets the two cases side by side.

When the stream is unavailable, or for a track that began before the stream
did, RateCue falls back to bounded `log show` reads around the estimated
start, as before. With the stream live it no longer runs a log query for each
track.

Two faults behind most lost depths in the collected data are fixed. The
lookup of the Music process can come back empty for one pass while Music is
playing; RateCue treated that as Music quitting, discarded the playback
context, and often could not rebuild it (143 of 399 tracks showed that
interruption). It now keeps following a process the kernel still reports as
Music. And the experimental panel reader, once depth was lost, operated
Music's Lossless panel about every 4.5 seconds for the rest of the track; it
now backs off. The experimental LLM and MCP helper are not on the detection
or switching path.

## Build and run

Most people should [get the preview](#get-the-preview). To build it yourself: `sh Packaging/package-release.sh` produces a versioned `RateCue-<version>.zip` and its SHA-256 checksum under `dist/`, which is how the release download is made.

Requires macOS 15 or later, Xcode 16 or later with its command-line tools selected, and Swift 6 or later. Music is needed for live playback tests, not the automated test suite. A DAC is optional for monitoring and required only for relevant hardware trials.

```sh
sh Scripts/check.sh
```

This validates the packaging plists, runs the Swift tests, then builds and verifies `dist/RateCue.app`. When available, it uses the `RateCue Local Development` code-signing identity so macOS permission grants remain stable across rebuilds; setting `DAMON_SIGN_IDENTITY` selects another identity. On a machine without either identity, it falls back to ad-hoc signing and rebuild permissions may change. The development build is not sandboxed or notarized. Quit the old app before opening the rebuilt bundle. The bundle identifier (`org.damon.BitStreamManager`) remains unchanged for preference compatibility; the CLI executable is named `RateCue`.

Set `RATECUE_BUILD_DIR` when running the check to build and verify a separate
bundle without replacing an existing app.

Open RateCue from Finder, start Music, and enable **Monitor Apple Music** in the menu bar. Handle the macOS Automation prompt if shown. Select a preferred output under **Select Output Device**; RateCue remembers its UID but does not change the system output route. For local-file source-format evidence, open **Advanced Diagnostics** and choose **Choose Authorized Local Audio**.

## Music panel estimates

For a manual estimate, open Music's Lossless panel on the current track and choose **Music Evidence → Read Open Music Lossless Panel…**. Alternatively, choose **Music Evidence → Read Fresh Music Lossless Panel…**, then manually open the badge when RateCue prompts you. The timed fresh-panel workflow has timed out in a live trial. Both manual checks only read the interface. An open panel can retain the previous track's format, and even a newly opened panel is not proven to describe the delivered rendition.

For experimental automatic estimates, enable **Music Evidence → Automatically Read Music Panel (Experimental)**. Leave Music's Now Playing view available. After a two-second grace period following playback, route, or reported-rate changes, RateCue opens and reads a closed Lossless panel, or closes and reopens an existing panel to establish freshness, including while Music is active. Decoder lookup continues independently; a later attributable decoder result supersedes the panel estimate. RateCue restores the open state when a panel was already open. While depth remains unknown, it tries again after 2 seconds, then 4, 8 and so on up to a minute; when the panel could be read and shows no bit depth, it waits two minutes, because that will not change within the track. Existing snapshots remain visible until those changes invalidate them. Turning off monitoring or automatic panel reading cancels an in-flight automatic read, which can leave the panel closed or open during an interrupted interaction. Failed checks appear under **Advanced Diagnostics**.

Panel reading requires Accessibility access and a recognizable Music Now Playing layout and ALAC format text. It may fail with other layouts or localizations. If depth is omitted, ambiguous, or conflicts with Music's track rate, RateCue leaves it unknown. Panel estimates stay amber and never authorize device changes. Live automatic snapshots have been displayed, but same-rate 16/24-bit attribution has not been independently qualified.

Use **Music Evidence → Accessibility Access…** to check or request access for the running build. In **System Settings → Privacy & Security**, the setting is called **Device Control and Data Access** on the test Mac; other macOS versions may call it **Accessibility**. The app can read Music's interface, and the optional automatic reader also interacts with its panel.

## Command line

The bundled executable is also a CLI:

```sh
ratecue=./dist/RateCue.app/Contents/MacOS/RateCue
"$ratecue" --version
"$ratecue" --help
"$ratecue" devices
"$ratecue" status
"$ratecue" menu-status
"$ratecue" probe-format
```

| Command | Purpose and effects |
| --- | --- |
| `devices`, `--diagnose` | List output capabilities, including the output stream's current bit depth and the depths it can take at the current rate; `devices` returns JSON. Neither changes audio settings. |
| `config show`, `config set ...` | Read or change RateCue preferences, not the system output route. The experimental panel option is set in the menu. |
| `config set --midi-setup-switcher on\|off` | Enable the separate experimental Core Audio format switcher for current RateCue decoder/panel candidates. |
| `config set --midi-match-bit-depth on\|off` | Let that switcher also set the output stream's bit depth (default on). |
| `config set --midi-switch-ahead off\|<0...1000>` | Experimental: write the next track's buffered format this many milliseconds before the predicted track end (default off). |
| `authorize-music` | Explicitly request Music Automation permission for the CLI launcher. Music must already be running. |
| `status`, `check --rate <Hz> --depth <bits> [--device <uid-or-name>]` | Read a fresh qualified source and route observation. Amber menu estimates are not included. `check` returns 0 for a match, 1 for mismatch or unavailable evidence, and 2 for invalid invocation. |
| `menu-status` | Read the running menu app's latest title, 16/24-bit posterior probabilities, evidence state, candidate, provenance, conflict/prior flags, and automatic-panel status from a local atomic JSON snapshot. It does not interact with Music or audio hardware. |
| `developer status` | Read typed StreamWatch collector, agent, model and report status. Requires Developer Mode. |
| `developer control <collector|agent> <start|stop|restart>` | Start, stop or restart an already-installed user StreamWatch LaunchAgent. Requires Developer Mode. |
| `developer model list` | List the models saved for the StreamWatch agent, where each one runs, and which is in use. Never prints a key. |
| `developer model add --name <name> --url <endpoint> --model <id>` | Save a model. `--key-stdin` reads an API key from standard input; `--disable-thinking on`, `--cycle-pause <seconds>`; `--allow-internet` is required for a hosted endpoint. |
| `developer model use <name>` | Point the agent at a saved model and restart it if it is running. `--allow-internet` is required for a hosted endpoint. |
| `developer model models <name>` | List the models that endpoint offers. |
| `developer model remove <name>` | Delete a saved model and its key. The one in use cannot be removed. |
| `decoder-status [--last <seconds>]` | Read Music's decoder lifecycles from the unified log: the most recent decoder report and the buffered or queued next format. It does not interact with Music or audio hardware, and does not attribute the report to a track. |
| `probe-format [--panel\|--fresh-panel]` | Read unqualified Music evidence without changing playback or the device. `--panel` reads an open panel; `--fresh-panel` waits for the user to open it. |
| `playback <play\|pause\|next>` | Send a Music playback command. |
| `--make-qualification-kit <new-folder>`, `--make-fixtures <new-folder>` | Generate synthetic audio files in a new directory. The qualification kit also compares each ALAC file with its PCM reference. |
| `test-fixture --kit <folder> [--device <uid-or-name>] [--allow-interrupt]` | Play and check a known local fixture. It can alter Music's playback and queue but does not write the DAC rate. |
| `test-switch --kit <folder> --device <uid-or-name> --allow-rate-write` | Play fixtures and change the selected device rate in an explicitly authorized hardware trial. It attempts, but cannot guarantee, a guarded return to baseline. |
| `--compare-pcm <reference> <candidate> [--offset-frames <N>]` | Compare complete stereo sample windows offline without opening Music or an audio device. |

The `menu-status` payload is versioned and reproducible. Additive fields report the decoder feed state (`decoderFeed`), the buffered or queued next format (`upcoming`), the preferred device's rate and bit depth, and the MIDI Setup Switcher's last status. It includes the schema/model versions, millisecond timings from the current playback observation boundary for rate and published-depth detection, prior percentages, unrounded 24-bit posterior, and ordered contributions—including the rate prior—showing every influence, candidate, strength label, provisional likelihood ratio, and signed log-odds effect. Redundant same-family evidence is retained diagnostically with a zero effect. **Advanced Diagnostics → Copy Diagnostics** renders the same timing and contribution data rather than a summary-only subset.

### Experimental first-track diagnostic pilot

For a deliberately opted-in capture, launch a built menu executable **without
arguments** with `RATECUE_FIRST_TRACK_TRACE=1` in its environment. This does not
enable Music monitoring, permissions, panel interaction, or switching. Do not
launch a second menu instance; use the trace-enabled build only when ready.
The default remains off.

The pilot keeps only redacted observations in memory. While nothing is playing
it holds a rolling pre-roll (64 events or 30 seconds), so the app can idle
indefinitely before playback. From the first accepted playing sample it keeps
up to 512 events or 120 seconds.

Launch through LaunchServices so macOS attributes permissions to RateCue, then
let the CLI do the rest:

```sh
open --env RATECUE_FIRST_TRACK_TRACE=1 dist/RateCue.app
"$ratecue" first-track-trace capture first-track.json   # restarts capture, waits for playback
```

`capture` waits up to ten minutes (`--timeout-s`) for playback to start and
cover the deadline, then writes the trace and prints its assessment. Start
playback yourself, or with `"$ratecue" playback play` when Music has something
queued. `first-track-trace restart`, `stop` and `export [<file>]` do the
steps separately; the first track after a restart stays buffered until the
next restart, so it can be exported later.

The same actions are in the menu: **Advanced Diagnostics → Copy First-Track
Trace (Experimental)** copies JSON to the clipboard, **Restart First-Track
Capture** drops the buffer and waits for the next playback start, and
**Delete First-Track Trace / Stop Capture** drops the buffer; app exit also
deletes it. Remove the launch flag to disable future capture. Clipboard history
and saved exports must be deleted separately; no trace is automatically saved.

Offline assessment requires no running menu app, Music, hardware, or model:

```sh
"$ratecue" assess-first-track first-track.json --deadline-ms 10000
```

It reports separate outcomes and delays for Music's reported rate, the computed
display depth and device alignment, plus indexed observed facts, never an
invented root cause. Add `--timeline` for a compact row-per-event rendering.
The deadline starts at the first accepted playing observation after **capture
start**, not independently observed playback onset; captures started mid-track
are not actual listening-session-first-track cases. A trace that ends before
the deadline remains inconclusive. Late outcomes are retrospective.
This pilot is a diagnostic prerequisite, **not an agent evaluation**;
live resource overhead and diagnostic usefulness are unmeasured.
See the [trace contract](MCP-SPECIFICATION.md#implemented-first-track-observation-pilot-experimental)
and [remaining pilot gates](MCP-PLAN.md#implemented-prerequisite-and-next-gates).

### Automating the menu app

Every menu function has a CLI entry point, so scripts and test harnesses never
need the menu or the clipboard. Commands that need the running app talk to it
over a local request/response channel:

```sh
"$ratecue" app diagnostics             # the Copy Diagnostics text, plus access state
"$ratecue" app qualification-snapshot  # the Qualification Snapshot as JSON
"$ratecue" app logs                    # the session log
"$ratecue" app login-item [status|on|off]
"$ratecue" app quit
"$ratecue" config set --auto-read-panel on|off --camera-verification on|off --relay-verification on|off
"$ratecue" --credits
```

The verification options do not request camera or microphone access; grant
that in the menu first. Any process running as you can use this channel, just
as it can run the CLI. The full function-to-command table is in the
[automation interface](MCP-SPECIFICATION.md#automation-interface).

### Developer Mode

Developer Mode is off by default. Enable it explicitly with:

```sh
"$ratecue" config set --developer-mode on
"$ratecue" developer status
```

Open **Advanced Diagnostics → Developer Mode** to inspect the existing
StreamWatch collector and agent LaunchAgents, configured model, endpoint
health, report/database age and aggregate observation/cycle/finding counts.
The panel can start, stop or restart either LaunchAgent and open or copy the
current report/status.

#### Choosing the agent's model

**Developer Mode → Agent Model** lists the models the StreamWatch agent can
use, with the one in use checked. Select another and RateCue rewrites the
model settings in `~/streamwatch/agent.env`, restarts the agent if it was
running, and asks the new endpoint whether it offers that model. The settings
the agent had when you first open the menu are saved as the first entry, so
switching away from them loses nothing.

**Add Model…** takes any server that speaks the OpenAI chat-completions
protocol. Starting points are included for Ollama, LM Studio and a llama.cpp
server on this Mac, and for Claude, OpenAI and OpenRouter. **List Models**
asks the endpoint what it serves, so you can pick a model instead of typing
its name.

```sh
# A local server: nothing to confirm, no key.
"$ratecue" developer model add --name "Ollama" \
  --url http://127.0.0.1:11434/v1 --model qwen3:14b
"$ratecue" developer model use "Ollama"

# A hosted model: the key is read from standard input, never from an argument.
pbpaste | "$ratecue" developer model add --name "Claude" \
  --url https://api.anthropic.com/v1 --model claude-opus-5-5 \
  --key-stdin --allow-internet
"$ratecue" developer model use "Claude" --allow-internet

# Claude with your Anthropic CLI login in place of a key (run 'ant auth login' first).
"$ratecue" developer model add --name "Claude Haiku" \
  --url https://api.anthropic.com/v1 --model claude-haiku-5-5 \
  --anthropic-login --allow-internet
```

A model on this Mac or your local network keeps everything the agent reads at
home. A hosted model does not, so RateCue treats it differently:

- **You confirm it each time**, in the menu or with `--allow-internet`, after
  being told what is sent and what it can cost.
- **Less is sent.** The agent's working context goes to the provider: playback
  times and formats, audio device details, RateCue source code and the web
  pages it reads. Titles, artists, albums and track identifiers are withheld
  as always. For a hosted model the agent also keeps only the playback and
  audio parts of Music's log and drops the rest, which on a Mac with a
  log-privacy profile holds account identifiers and addresses. RateCue refuses
  to select a hosted model if the installed agent is too old to do that.
- **Spending is bounded by the pause between research cycles.** A hosted model
  starts at 15 minutes, which is at most 96 cycles a day; with the agent's
  default limits one cycle is at most about 170,000 input and 57,000 output
  tokens. Lengthen the pause to spend less, or stop the agent.
- **The key is kept in your login Keychain**, and is written into
  `agent.env`, which only you can read, while that model is in use. Switching
  back to a local model takes it out of the file. Keys are never shown in
  status output, the diagnostics or the automation interface.
- **Or no key at all, for Claude.** With **Sign in with my Anthropic CLI login**
  (`--anthropic-login`), the agent asks the Anthropic CLI for a short-lived
  token each time it needs one and nothing secret is written to `agent.env`.
  The login is the one `ant auth login` creates. It expires eventually; the
  agent then stops and says so until you log in again. Anthropic intends that
  login for development on your own Mac, which is what this is.
- **The endpoint is checked only when you ask.** The status line for a local
  model refreshes by itself; a hosted one is asked on **Check Model Endpoint**
  and when you select it.
- An endpoint on the internet must use `https`.

The OpenAI and OpenRouter starting points are addresses and have not been run
here with a real key. Claude has been reached with an Anthropic login as far
as its billing check. The agent adapts when an endpoint rejects a
request option it does not support, and stops instead of retrying when a key
is refused.

RateCue does not install StreamWatch, start or load a model, download weights,
or alter LLM/GPU settings. It controls only existing user LaunchAgents and does
not expose the configured endpoint URL or local report/database paths in
status JSON. The feature remains separate from playback detection and
switching.

### MIDI Setup Switcher

The experimental **MIDI Setup Switcher** is separate from the existing
qualified-local-file Auto Switch engine. When enabled, it accepts a current
RateCue decoder report or a fresh matching Music-panel reading for an
unqualified catalog track and may change the selected Core Audio device's
format before a short deadline.

```sh
"$ratecue" config set --midi-setup-switcher on
```

**Bit depth.** With **Match Bit Depth** on (the default), the switcher writes
one of the physical formats the device advertises for its output stream, which
sets the sample rate and the bit depth together, as Audio MIDI Setup's Format
menu does. A change of depth at the same rate (44.1 kHz 16-bit to 24-bit, for
example) now triggers a write. The source depth is used when the device offers
it at that rate; otherwise the narrowest wider depth, which carries the samples
unchanged; otherwise the widest available. The stream keeps its channel count
and mixing mode. A device with no or several output streams, or a stream that
cannot be written, stays rate-only, as does evidence without a depth.
**Advanced Diagnostics** shows the device's current format and the depths it
offers. Such writes have been observed on hardware: on November 29, 2026 a
Schiit Eitr 2 went from 44.1 kHz / 16-bit to 96 kHz / 24-bit and back at
natural track changes, and several times between 16-bit and 24-bit at an
unchanged 44.1 kHz. Each was confirmed by RateCue's readback and continuity
check, and the first of each kind by a separate read of the device afterwards.

**Deadlines.** A decoder candidate must be written within two seconds of the
decoder report that began the format, and half a second of RateCue seeing it;
a panel candidate within four seconds of the playback boundary. Late candidates
are recorded but do not write. Because a change of rendition inside a track has
its own decoder report, a hi-res track that starts at 48 kHz and steps up to
192 kHz a few seconds later is now followed. The selected device must be
stable, route-confirmed, writable and exclusive to Music, and the track, rate
and route must remain unchanged through readback. A write is skipped when the
device already has the requested format.

**Switching ahead of the track change.** Off by default. Music buffers the
next track early and logs the variant it chose, and a track that plays to its
end finishes when its position reaches its stop time. With this option the
switcher writes the buffered format at the predicted boundary, or 150, 300 or
500 ms before it, so the device has reconfigured when the next track begins:

```sh
"$ratecue" config set --midi-switch-ahead 300
```

A write before the boundary cuts into the end of the current track by the
lead plus the device's own switching time. The write happens before Music
shows the next track, so it is confirmed afterwards by that track's decoder
report; a different report leads to a normal corrective write. If the track
change does not happen, because the listener seeks back for example, RateCue
restores the previous format. A skip is never predicted: its buffering record
arrives with its decoder report. In the recorded data the boundary fell within
0.25 s of the prediction for 251 of 259 uninterrupted natural transitions.
This option has not been run against hardware.

This module does not qualify catalog source format.

### Experimental MCP adapter

The optional separately launched helper is
`dist/RateCue.app/Contents/MacOS/RateCueMCP`. Configure that fixed bundle
executable as a stdio MCP server in a compatible host; no arguments or
environment override are needed. The helper does not start RateCue or Music.
Remove the host configuration to disable it; rebuilding, moving, or removing
the app can break the configured path.

By default the helper offers five read-only tools:

- `ratecue_get_diagnostics`: the redacted menu snapshot.
- `ratecue_get_settings`: on/off preferences; device and local-audio choices
  only as present or absent.
- `ratecue_get_qualification_snapshot`: playback state, displayed source rate
  and depth, preferred device rate.
- `ratecue_get_first_track_assessment`: delays, facts, rule hypothesis and
  timeline for the current first-track capture.
- `ratecue_get_streamwatch_status`: typed collector, agent and model status
  when Developer Mode is enabled.

Launching the helper with `RATECUE_MCP_ALLOW_CONTROL=1` adds five control
tools: `ratecue_playback` (play, pause, next), `ratecue_set_preference`
(Monitor Music, Auto Switch, MIDI Setup Switcher, Show Rate, Show Depth, Developer Mode),
`ratecue_restart_first_track_capture`, `ratecue_stop_first_track_capture`,
and `ratecue_streamwatch_control` (start, stop or restart one existing
StreamWatch LaunchAgent when Developer Mode is enabled).
No tool writes audio hardware, selects a device, or returns device names,
paths, titles or free-form text. Leave control off for a model-driven host
unless you accept that a model can misuse it.

Scripts can call the helper without a model:

```sh
python3 Scripts/mcp-call.py list
python3 Scripts/mcp-call.py ratecue_get_first_track_assessment '{"deadlineMilliseconds": 10000}'
python3 Scripts/mcp-call.py --control ratecue_playback '{"command": "pause"}'
```

The helper supports MCP versions `2025-11-25` and `2025-06-18`; for another
requested version it offers `2025-11-25` and the client must decide
compatibility. The diagnostics tool reads only the standard menu snapshot,
not `RATECUE_DIAGNOSTICS_DIR`. Missing, stale, future-dated, unsafe,
unsupported, or inconsistent snapshots produce errors. Correlated depth is
unverified and scores are uncalibrated; there is no transition history or
benchmark data.

The file and process checks do not authenticate a same-user writer or rule
out PID reuse. Stdio does not make the host, model, transcript storage, or
other tools private or offline; verify them separately. No model is bundled.
This adapter and its integration are experimental:
host compatibility, live privacy, resource budgets and diagnostic usefulness
have not been qualified. See the [adapter contract](MCP-SPECIFICATION.md#first-release-scope)
and [development plan](MCP-PLAN.md).

#### Local agent experiment

Ollama and its models are separate from the app and are not automatically
started. With a trusted local Ollama installation and a model installed, start
the service in one terminal:

```sh
OLLAMA_HOST=127.0.0.1:11434 OLLAMA_NO_CLOUD=1 OLLAMA_NUM_PARALLEL=1 ollama serve
```

In another terminal, with the RateCue menu app already running:

```sh
python3 Scripts/local-agent.py 'Call ratecue_get_diagnostics now and explain only supported observations.'
```

By default the development host uses the loopback Ollama API, launches the bundled
read-only MCP helper, and asks the model to call its one tool. It prefers the
standard `dist/RateCue.app` helper; if absent, it uses the separately built
`dist/LocalAgentPilot/RateCue.app` helper. Build either with
`sh Packaging/build-app.sh` or `RATECUE_BUILD_DIR=dist/LocalAgentPilot sh Packaging/build-app.sh`;
each command replaces the app bundle at its selected destination, so quit
that app first. Stop the foreground Ollama service with Ctrl-C when finished.
For a trace explicitly copied and saved by the user, offline analysis is:

```sh
python3 Scripts/local-agent.py --trace first-track.json --deadline-ms 10000
```

Add `--model <name>` to try another installed model. The host runs the fixed
bundled CLI's bounded, validated offline assessment and sends only its typed
assessment and timeline—not the file or its path—to the local model. It prints:

- `ruleHypothesis`: one label from a closed list of delay mechanisms, chosen by
  a documented decision list applied mechanically.
- `agentHypothesis`: the model's label, the timeline rows it says it found,
  and `misread`, the rows it got wrong when checked against the timeline.

Both labels are hypotheses consistent with the trace, not proven causes.
Use the deterministic assessment as a starting point, not a verified
explanation. On synthetic traces with a known injected mechanism, the best
model tested on the M2 scored 11 of 30; the remote 27B model scored 18 of 30
without thinking, and a frontier model given the same cases scored 30 of 30.
This does not establish accuracy on real playback. Reproduce the local run with:

```sh
python3 Scripts/evaluate-agent.py --split heldout --per-category 3 --models qwen3:4b,phi4-mini
```

To run the model on another machine you control, add `--server` to either
script, and `--api openai` when that server speaks the OpenAI-compatible API
(llama.cpp, LM Studio and similar) instead of Ollama's own:

```sh
python3 Scripts/evaluate-agent.py --split heldout --per-category 3 \
    --server http://model-host.local:8080 --api openai --models MODEL_NAME
python3 Scripts/local-agent.py --trace first-track.json --server http://model-host.local:8080 --api openai --model MODEL_NAME
```

RateCue, the MCP helper and the trace stay on this Mac; only the typed
assessment and timeline, or the redacted snapshot, are sent, and the script
prints a note naming the destination. Use `--max-tokens` for models that
think before answering, and `RATECUE_LLM_API_KEY` if the server needs a key.
The OpenAI-compatible path sends the `chat_template_kwargs.enable_thinking`
extension; the server must support or ignore that extension. In the
evaluation script, append `+think` to a model name to enable thinking.
Such servers usually have no authentication of their own: limit them to
this Mac's address in the other machine's firewall.

To check against a frontier model, export the unlabeled cases, have that model
answer them, and score its answers with the same row checks. RateCue ships no
network client or credentials; where the files go is your choice.

```sh
python3 Scripts/evaluate-agent.py --split heldout --per-category 3 --export-cases cases/
python3 Scripts/evaluate-agent.py --split heldout --per-category 3 --score-answers cases/frontier.jsonl
python3 Scripts/local-agent.py --trace first-track.json --export-prompt prompt.json   # one real trace
python3 Scripts/local-agent.py --trace first-track.json --check-answer answer.json
```

The exported prompt for a real trace contains only the typed assessment and
timeline: numbers and enumerated words, no titles, device names or paths.

See the [evaluation results](MCP-PLAN.md#synthetic-trace-reading-evaluation).
This path does not use MCP, collect the trace, or control playback. Results
may include retrospective after-deadline outcomes and are not suitable for
blinded accuracy scoring. Localhost does not authenticate a pre-existing
service; use a trusted service and verify its configuration. Live performance
and offline behavior have not been qualified.

While Music is monitored, RateCue performs bounded unified-log backfill attempts per playback epoch. It starts with two fast queries, then uses widening 250 ms, 750 ms, 1.5 s, 3 s, 6 s, and 12 s retry gaps so late decoder records are not mistaken for missing evidence. It requires current Music/Core Media decoder reports to match playback timing and reported rate; process failures use longer backoff. Lifecycles too close in time to tell apart prevent attribution only when they report different depths, and a lifecycle RateCue already attributed to a different track is not reused for the next one, so pressing Back twice no longer leaves the depth blank. A queued item that Music starts early is accepted once its decoder report arrives at the playback boundary. These timing heuristics do not prove track identity: in particular, a stale playback position immediately after a skip can misplace the lifecycle anchor. A pause or idle interval retains the current track's original decoder-lifecycle anchor so resuming does not shift the log query by paused wall-clock time; a replay from the beginning resets it. The parser is versioned and replay-tested, and accepted log evidence appears as `decoderLog` with its actual contribution.

For reproducible local input, generate the kit in a **new** directory:

```sh
"$ratecue" --make-qualification-kit dist/QualificationKit
"$ratecue" --compare-pcm \
  dist/QualificationKit/PCM/Damon-96000Hz-24bit.wav \
  dist/QualificationKit/ALAC/Damon-96000Hz-24bit.m4a
```

See the [test plan](PLAN.md#cli-configuration-and-tests) for configuration syntax, permission setup, trial preconditions, exit codes, and examples. CLI device and configuration output can contain device UIDs or local paths; redact it before sharing.

## Troubleshooting

- **Music Automation denied:** grant access under **Privacy & Security → Automation**. The bundled app and terminal-launched CLI may require separate grants; `authorize-music` requests access for the CLI.
- **Accessibility enabled but RateCue reports denied:** check **Music Evidence → Accessibility Access…** for the running build. Development builds should use the persistent `RateCue Local Development` signing identity; if a different identity was used, restore that identity before reauthorizing the exact `RateCue.app`.
- **Automatic depth waits or shows `—`:** Music must be playing with Now Playing available. The automatic reader can reopen an open panel or briefly open a closed panel, even while Music is active. Check **Advanced Diagnostics** for failures.
- **Preferred device unavailable or route unconfirmed:** reconnect or select the intended device and check Music's actual output. RateCue does not silently select a replacement or reroute audio.
- **Sensors unavailable:** camera and microphone verification requires a valid calibrated profile and separate permission; the packaged profile list is empty.

Use **Advanced Diagnostics → Copy Diagnostics** for a status summary designed to omit track titles, paths, and device identifiers. **Advanced Diagnostics → Qualification Snapshot…** can copy or save a separate JSON report of qualified source evidence and output names; it does not include amber estimates. Review reports and system error text for sensitive information before sharing. Development builds have no configured updater.

## Versions and development

The app and bundled CLI use `CFBundleShortVersionString` and `CFBundleVersion` in [`Packaging/Info.plist`](Packaging/Info.plist). About and `"$ratecue" --version` read the same values. Update both deliberately for a release; the build scripts do not increment them and have no independent version numbers. Script changes are tracked with the project revision.

The menu's **About RateCue**, **Help**, and **Credits** entries show the installed version and build, usage and build guidance, and project attribution.

## Project guide

- [Installing RateCue](INSTALL.md): download, first launch, permissions, updating and uninstalling.
- [How RateCue compares](COMPARISON.md): what it does differently from LosslessSwitcher and other rate switchers, and where they are ahead.
- [Specification](SPECIFICATION.md): observable behavior, confidence model, privacy boundaries, and release criteria.
- [Development and test plan](PLAN.md): CLI cookbook, lab procedures, measured results, and outstanding qualification gates.
- [Proposed local agent and MCP adapter](MCP-SPECIFICATION.md): staged evaluation of diagnostics and format estimation, with a [development plan](MCP-PLAN.md).
- [Contributing](CONTRIBUTING.md): development workflow and what to include in a report or proposed change.
- [Security policy](SECURITY.md) and [code of conduct](CODE_OF_CONDUCT.md): private vulnerability reporting and participation expectations.

## License and credits

Copyright © 2026 the RateCue contributors. RateCue is free software, licensed under the [GNU General Public License, version 3 only](LICENSE) (`GPL-3.0-only`), and comes with no warranty. Every source file carries an SPDX identifier.

RateCue is a separate clean-room project inspired by [LosslessSwitcher 3.0-beta1](https://github.com/vincentneo/LosslessSwitcher/releases/tag/3.0-beta1), by **Vincent Neo and the LosslessSwitcher contributors**, who showed that Apple Music's sample rate could be followed from the system log and a DAC switched to match. See [NOTICE](NOTICE) for the exact upstream revision, its license, and the full attribution. RateCue bundles no third-party code.

[StreamWatch](https://github.com/troylefevre65/StreamWatch) is the companion research collector whose records shaped the detection in this release.

RateCue is not affiliated with or endorsed by Apple or the LosslessSwitcher project. Apple Music is a trademark of Apple Inc.
