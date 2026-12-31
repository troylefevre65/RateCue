# RateCue for developers and engineers

This is the technical companion to the [README](README.md). The README says what RateCue shows and how to use it. This page says how it works: which interfaces it reads, how a format comes to be shown as confirmed, exactly what it writes to an audio device and when, and how to build, script and extend it.

It describes the 0.11.6 development preview. The measurements are from one Mac (macOS 27.2), one DAC and one listener's catalog. Those for the log helper, Dolby Atmos and Music's two players, all added in 0.8.0, are from a MacBook Air (macOS 27.2.1) playing through its own speakers, and say so. They are observations, not a qualification, and nothing here establishes bit-perfect playback: see [What RateCue does not claim](#what-ratecue-does-not-claim).

Commands on this page use the CLI inside a locally built bundle. For an installed copy, use `/Applications/RateCue.app/Contents/MacOS/RateCue` instead.

```sh
ratecue=./dist/RateCue.app/Contents/MacOS/RateCue
```

**Contents**

- [Architecture](#architecture)
- [How RateCue reads Music](#how-ratecue-reads-music)
- [How a format is confirmed](#how-a-format-is-confirmed)
- [Core Audio: what RateCue reads and writes](#core-audio-what-ratecue-reads-and-writes)
- [Command line](#command-line)
- [Checking for updates](#checking-for-updates)
- [Presentation Mode](#presentation-mode)
- [Keep Alerts Off the Output Device](#keep-alerts-off-the-output-device)
- [Other rate switchers](#other-rate-switchers)
- [Music's digital volume](#musics-digital-volume)
- [Music's Sound Check](#musics-sound-check)
- [How a track was mastered](#how-a-track-was-mastered)
- [When Music pauses by itself](#when-music-pauses-by-itself)
- [Processor and memory use](#processor-and-memory-use)
- [Developer Mode](#developer-mode)
- [RateCue Remote's helper](#ratecue-remotes-helper)
- [Experimental MCP adapter](#experimental-mcp-adapter)
- [Build, test and package](#build-test-and-package)
- [Related documents](#related-documents)

## Architecture

RateCue is one Swift package ([`Package.swift`](Package.swift)) with no third-party dependencies. The package is named `RateCue`; the products are `RateCue` and `RateCueMCP`.

`Damon` and `BitStreamManager` are the project's earlier names, and as names they are deprecated: nothing new should use them ([issue #37](https://github.com/troylefevre65/RateCue/issues/37)). The package, the targets and their folders, the types, the entitlements file and the Info.plist keys that carried `Damon` now carry `RateCue`, and from 0.5.0 so does the bundle identifier. Three things still carry an earlier name, each so that something made by an earlier build keeps working:

- **The earlier bundle identifier**, `org.damon.BitStreamManager`, as `AppIdentity.earlierBundleIdentifier`. It is read for one thing: the preferences saved under it (see [The bundle identifier](#the-bundle-identifier) below).
- **`DAMON_SIGN_IDENTITY`.** The build script reads `RATECUE_SIGN_IDENTITY`. When that is not set it still reads the earlier variable, with a warning, and is to stop doing so after one release.
- **Qualification kits made by an earlier build**, whose files are named `Damon-<rate>Hz-<depth>bit`. A new kit's files are named `RateCue-<rate>Hz-<depth>bit`, and `test-fixture` and `test-switch` take either.

| Target | Kind | Depends on | Holds |
| --- | --- | --- | --- |
| `RateCuePolicy` | Library | Foundation only | The decisions, with no macOS interfaces: which evidence wins, the bit-depth model, when a device write is allowed, and how a transition is verified. All of it runs in unit tests without Music or hardware. |
| `RateCuePlatform` | Library | `RateCuePolicy` | The macOS side: Apple Events to Music, the log parser and feed, Core Audio, the Accessibility panel reader, the MIDI Setup Switcher, settings, the CLI, and the snapshot and request channels. |
| `RateCue` | Executable `RateCue` | Both libraries | The menu bar app (AppKit) and the process entry point. |
| `RateCueMCPCore` | Library | `RateCuePlatform` | The MCP server and its tools. |
| `RateCueMCP` | Executable | `RateCueMCPCore`, `RateCuePlatform` | A thin entry point that starts the server on standard input and output. |
| `RateCueTests` | Tests | The three libraries | Regression tests and synthetic controls, written with Swift Testing. |

### The bundle identifier

The identifier is `org.ratecue.RateCue`. It is written in two places, [`Packaging/Info.plist`](Packaging/Info.plist) and `AppIdentity.bundleIdentifier` ([`AppIdentity.swift`](Sources/RateCuePlatform/AppIdentity.swift)), and a test fails when they differ. Four things follow from it:

- **The preferences domain.** The app, the CLI and the MCP helper all read and write `org.ratecue.RateCue` through `SettingsStore`.
- **The request notification**, `org.ratecue.RateCue.appRequest`.
- **The snapshot check.** A reader of `menu-status.json` trusts it only when the process that wrote it is a running application with this identifier. macOS's list of running applications now and then has nobody at that number for a moment while RateCue runs. Then the kernel is asked what the process runs, and RateCue's executable counts (`AppIdentity.isMenuApp`).
- **What macOS keeps for the app.** Automation and Accessibility grants, the Launch at Login registration and Keychain access are all tied to the identifier and the signature. Changing either makes macOS treat RateCue as a different app. The downloads 0.8.0 to 0.8.3 were built on a Mac without the signing identity and are signed ad hoc. The signature of each is its own code hashes and no two share one: the Accessibility grant given to 0.8.2 [was not taken for 0.8.3](#music-panel-estimates). The downloads up to 0.7.0, and those from 0.8.4 to 0.9.3, carry the `RateCue Local Development` identity. Their designated requirement is the identifier and that certificate, the same from one to the next. Updates between them, from 0.8.4 to 0.8.5, from 0.8.5 to 0.9.0, from 0.9.0 to 0.9.1, from 0.9.1 to 0.9.2 and from 0.9.2 to 0.9.3, [kept the Accessibility access](#music-panel-estimates) on macOS 27.3. The downloads from 0.9.4 on are signed with a Developer ID and notarized, which is another signature: macOS may take 0.9.4 for a program it has not met and want the access given again. A change of signature does not always lose a grant there: the Accessibility access given to 0.8.3 under **System & App Protection Override** [was kept for 0.8.4](#music-panel-estimates), and it was kept again when 0.9.4 replaced 0.9.3. The updates from 0.9.4 to 0.9.5 and from 0.9.5 to 0.10.0 left the signature alone and kept the access.

Until 0.5.0 the identifier was `org.damon.BitStreamManager`. Changing it cost every listener their grants once, and it should not be done again.

**Preferences saved by an earlier build are copied, once.** `SettingsStore.adoptEarlierPreferences()` copies each key the earlier domain has and the current one lacks, then writes `preferencesAdoptedFrom` in the current domain so that it is not done again. It runs before the first read or write of a `SettingsStore` in any process, so the CLI and the MCP helper adopt as the app does, whichever runs first. The app also calls it at start-up and writes one line to the session log when keys were copied. The copy takes every key, including the few the app keeps outside `SettingsStore`, such as `updateCheckedAt`. A key already set under the current identifier is kept, and the earlier domain is left as it was, so a build before 0.5.0 still finds its own preferences.

What is not carried over, because macOS does not allow it: the Automation and Accessibility grants and the Launch at Login registration. [INSTALL.md](INSTALL.md#updating-to-050-from-an-earlier-version) tells a listener what to do. A build before 0.5.0 and a later one can run at the same time, since macOS sees two apps; RateCue does not detect that.

### One executable, two modes

`RateCue` is both the menu bar app and the CLI ([`Sources/RateCue/main.swift`](Sources/RateCue/main.swift)). Launched with no arguments it becomes an accessory application (`LSUIElement`, no Dock icon) and runs the menu. With arguments it runs one command and exits: fixture generation, `--compare-pcm` and `--diagnose` are handled directly, and everything else by `RateCueCLI.run`. A `-psn_` argument from LaunchServices is ignored, so a launch from Finder still starts the menu.

### Processes and local channels

```
Music.app
  ├─ Apple Events (get) ──────────────▶ RateCue: state, track ID, position, reported rate
  ├─ unified log ─▶ log stream child ─▶ RateCue: queued, buffered and rendered formats
  └─ plays to ─▶ Core Audio device ─▶ DAC
                    ▲
                    └─ RateCue: property reads and listeners, and two guarded property writes

RateCue menu app
  ├─ writes  ~/Library/Application Support/RateCue/menu-status.json ─▶ CLI, RateCueMCP, StreamWatch
  ├─ keeps   ~/Library/Application Support/RateCue/stream-labels.json ─▶ its own next run
  └─ answers requests (distributed notification + one response file) ◀─ CLI, RateCueMCP
```

- **Music.** RateCue reads Music with Apple Events addressed to its process ID. It sends a playback command when a client asks for one (the `playback` command, the MCP control tool), during a fixture trial, and with **Pause Music While the Device Switches** on: a pause just before a track ends, as a rule a move to that track's end, and a play once the device has changed. At no other time.
- **The unified log.** While **Monitor Apple Music** is on, the app keeps one `/usr/bin/log stream --style ndjson` child with a fixed predicate. Bounded `log show` reads fill gaps.
- **Core Audio.** Property reads and listeners on the system, device, stream and process objects. Three properties are ever written: two set a device's format, behind the guards in [Writing a format](#writing-a-format), and one chooses the device for alerts and sound effects ([Keep Alerts Off the Output Device](#keep-alerts-off-the-output-device)). RateCue does no audio input or output.
- **The snapshot.** The app writes `menu-status.json` atomically. `menu-status`, the MCP helper and [StreamWatch](https://github.com/troylefevre65/StreamWatch) read it.
- **The kept labels.** The app writes `stream-labels.json` as Music names the variants of its items, and reads it back when it starts. Nothing else reads it. See [Stream labels kept between runs](#stream-labels-kept-between-runs).
- **The request channel.** A client posts a distributed notification naming an allowlisted action, and the app answers in one owner-only file. See [How the channels work](#how-the-channels-work).
- **Other apps.** RateCue reads the list of running apps to see whether LosslessSwitcher is among them, and only reports it. See [Other rate switchers](#other-rate-switchers).
- **Its own cost.** RateCue reads the system's accounting for itself and for the processes it started, and shows it in **Advanced Diagnostics**. See [Processor and memory use](#processor-and-memory-use).
- **The display.** With **Presentation Mode** on, one power assertion against display sleep while Music plays. See [Presentation Mode](#presentation-mode).
- **The network.** One request, to GitHub, for the list of RateCue's releases, and only when the listener asks or has turned on the daily check. See [Checking for updates](#checking-for-updates). Developer Mode's model checks are the only other use.

### The refresh loop

The menu app runs one loop on the main actor: observe, decide, wait. How long it waits depends on what is happening.

| Situation | Wait before the next pass |
| --- | --- |
| A qualified alignment write is in flight | 50 ms |
| Music is playing | 300 ms |
| Monitoring is on and there is a playback context, but nothing is playing | 500 ms |
| Otherwise | 1 s |
| A log backfill probe is due within 300 ms | Until the probe, and at least 20 ms |
| Playing, and a track change is being held or a decoder item began in the last 2 s that no track has claimed | At most 40 ms |
| There is no playback to go by, since Music gave no answer, and a decoder item began in the last 2 s that no track has claimed | At most 40 ms |
| A predictive switch is active | At most 100 ms |
| A predicted write time is set, and the sample in hand will be no older than 0.45 s by then | Until that time. The write is then decided on that sample, without reading Music again |
| A predicted write time is set further off | Until a sample begun then would be in hand 30 ms before that time, and at least 15 ms |

The wait ends at once when a Core Audio property listener fires or a decoder record that marks a start arrives: a skip or a step back, or the first record of an item starting. See [What ends a wait, and what spoils a look](#what-ends-a-wait-and-what-spoils-a-look). Calls that can block (Apple Events, log reads, device writes, panel reads) run in detached tasks, and their results are applied back on the main actor.

### What ends a wait, and what spoils a look

Asking Music what is playing takes about a tenth of a second, in a detached task, and 0.2 to 0.3 seconds while Music is changing tracks. Something can arrive while the question is out, and what becomes of the answer depends on what arrived (`AudioRefreshGate` in [`AudioChangeMonitor.swift`](Sources/RateCuePlatform/AudioChangeMonitor.swift)).

- **A change in what the look reads spoils it** (`signal()`). The answer is thrown away and the question is asked again. That is what a Core Audio listener does, and a changed setting, and the end of a device write: the device, the route and Music's state are read together, and must belong together.
- **A record from Music's log does not** (`nudge()`). It ends the wait, the look under way stands, and the next look follows it at once. The answer is what Music showed when it was asked. When that is the moment before the record, nothing changes and the next look is already due. When it is the track the record is about, a look taken in its place could only say the same thing later.

Through 0.8.1 a record that marks a start spoiled the look too, on the reasoning that the answer may describe the moment before. [The skips traced on Dec 11, 2026](#skips-traced) are what that cost. The other things that end a wait spoil a look as they did: the end of a read of Music's log or of its panel, a change in the state of the decoder feed, and an application coming to the front while **Automatically Read Music Panel** is on. They were not what the traced skips lost their looks to, and were left alone.

Which records end a wait was settled in 0.8.1. Through 0.8.0 every decoder record the tracker took was such a signal, and Music logs the start of one item in several: the start of buffering, the order to render and the report, within a few hundredths of a second, and then the same for the item it prepares behind it. A track started by hand threw away two or three answers in a row.

`ItemStartWatch` in [`MusicLogEvidence.swift`](Sources/RateCuePlatform/MusicLogEvidence.swift) tells the first record of an item starting from those that follow within a second. `takeDecoderEvents` then says what is asked for, and the app's `receiveDecoderEvents` signals it, as follows.

| Record | What it does |
| --- | --- |
| A skip or a step back | Ends the wait. |
| The first record of an item starting | The same. |
| A later record of the same start | Ends the wait when no look is under way. A look under way began after the first record, or is followed at once by one that did. |
| Any record of the item Music holds ready behind the one playing (`isPreparedItem`) | Nothing. No track starts when Music prepares an item. |
| The stream Music selects for the item a skip or a step back led to (`isItemGoneTo`) | Ends the wait, whether or not a look is under way. Music may already have reported that track: see [a skip to a track Music had prepared](#two-players-the-next-item-reports-early). A look begun at the command can come back with nothing, because Music changes the track it shows at about that moment, and the look that follows it has the track and this record. |
| Any other queueing record | Nothing, as before. |

An item that has started and has no track yet still brings the 40 ms passes of the table above, so a look that came back a moment too early is followed at once.

**What it was costing.** On Dec 10, 2026, with 0.8.0 on a MacBook Air, five tracks reached by a skip showed their bit depth 116, 381, 385, 498 and 820 ms after RateCue first saw them, and the session log gave 0.49 to 0.76 seconds between one look that was kept and the next. For a skip at 6:49:09 PM Music logged the start of buffering at 9.615 and the report at 9.641. With this change and the one for [an item a skip led to](#two-players-the-next-item-reports-early), two skips at 7:04 PM showed it 115 and 117 ms after: the first look that showed the new track already had its report, so no amber reading came first.

Two was too few. Twenty more skips were timed at 7:55 PM with that build. Eleven showed their bit depth 112 to 119 ms after RateCue first saw the track. Nine took 139 to 685 ms, behind an amber reading, and for those nothing was being thrown away: Music had shown the track before the item it made for it had reported. For a skip at 7:58:09.508 PM it selected the new item's stream at 9.722, began to buffer it at 9.963 and reported it at 10.369. RateCue first saw the track at about 9.8 and showed its depth 685 ms later. The listener put it this way: tracks that play on are quick, and it is the skips ahead that lag. The rule for [a skip to a track Music had prepared](#two-players-the-next-item-reports-early) came from those nine.

#### Skips, traced

The rule for a skip to a track Music had prepared went out in 0.8.1 checked against Music's log and not against the clock. On Dec 11, 2026 it was timed, with a build of `main` at `042df45` on the same MacBook Air: 12 skips made in Music's window at 8:05 AM and 10 at 8:39 AM, each timed from Music's record of the command to the write of RateCue's status file. One of the 22 went to a track RateCue had no format for, and is left out of the table.

| | Skips | Format shown after the command | Music's own report of the new item |
| --- | --- | --- | --- |
| Quick | 14 of 21 | 207 to 360 ms | 30 to 461 ms later |
| Slow | 7 of 21 | 475 to 677 ms | 91 to 323 ms earlier |

No amber reading came first in any of them: the look that first showed the track had its format. So the rule does what it was made for in the quick ones, and the slow ones were slow in seeing the track at all. In the first set the session log gave 0.75 to 1.03 seconds since the look before for the four slow ones, and 0.36 to 0.67 for seven of the eight quick ones.

The second set was recorded with the app's own trace of its looks ([Beta first-track diagnostic pilot](#beta-first-track-diagnostic-pilot)), which holds two minutes, so it was exported and restarted every 30 seconds. A trace was placed on the clock of Music's log by its display events, which fall at the writes of the status file. In milliseconds after the command:

| Skip | Looks: began, in hand, what became of it | Music: selected, started, reported |
| --- | --- | --- |
| 8:39:37.058 AM, slow | +3 to +182, thrown away. +184 to +437, thrown away. +439 to +551, used | +130, +395, +431 |
| 8:40:22.924 AM, slow | 0 to +231, thrown away. +233 to +387, thrown away. +390 to +503, used | +124, +298, +325 |
| 8:40:35.891 AM, slow | −85 to +95, thrown away. +95 to +368, thrown away. +370 to +485, used | +144, +325, +361 |
| 8:39:51.658 AM, quick | +3 to +201, used | +138, +436, +498 |
| 8:40:07.891 AM, quick | +2 to +320, used | +265, +661, +713 |
| 8:40:32.157 AM, quick | +2 to +236, used | +189, +440, +468 |

RateCue began a look two or three milliseconds after the command in every one, as it is meant to. In the quick ones Music answered it 0.2 to 0.3 seconds later with the new track, and the format was on display a few milliseconds after that. In the slow ones that look was thrown away as it came back, and so was the one after it, and each cost what Music took to answer: 0.15 to 0.27 seconds. The trace has that a look was thrown away and not why. By the rules of 0.8.1 two of Music's records spoil a look: a command, and the first record of an item starting. The second look was under way when Music logged the start in all three, and in the quick ones the start came after the first look was in hand. The first look was under way when the command came in one of the three, where it had begun at −85 ms. In the other two it began at the command, and nothing else that spoils a look was logged before it was in hand. The likely cause is the command itself: Music logs a command made in its window twice, in the same millisecond, and when the two records reach RateCue separately the second spoils the look begun on the first. A step back at 8:39:22 AM, which Music logged once, had its first look used. In the fourth slow skip of that set (8:39:44.624 AM) the trace was being restarted. Its look at +96 ms came back with nothing, the reading before was kept, and the next look was not made until Music logged the start, at +353 ms.

A record from Music's log no longer spoils a look, and the stream Music selects for the item a skip led to asks for a look even when one is under way. By the trace, the three slow skips above would have had the track at their second look, in hand at +368 to +437 ms, where they had it at +485 to +551. The first look of one of them, in hand at +231 ms, may already have shown it.

**What the spoiling had been guarding.** The first build with that change was run at 9:32 AM, and the listener made runs of skips: 22 in 4.4 seconds at the last. Through such a run Music's scripting interface shows a track a moment after its item starts, not at the command. Music started `I/UHQ.01` at 9:35:41.537 and `I/TMP.01`, for the track it settled on, at 9:35:42.362, reporting it at 42.392. A look begun at 42.154 came back with nothing at 42.427, because Music changed the track it showed in between, and the reading before was kept, as it is for any look Music does not answer. That pass then gave the report that had just arrived to the track seen before, and recorded the item as that track's. The look begun at 42.436 came back with the track that was playing, and nothing was left for it: it read `≈44.1 kHz / —` until the listener moved on. 0.8.1 would have thrown the first of those looks away, since Music logged a start while it was under way, and recorded nothing. Two rules now do what the spoiling did there, and no more:

- **A pass whose look came back with nothing applies no decoder evidence.** Music gives no answer while it changes the track it shows, which is when a report is most likely to have just arrived.
- **An item is recorded as a track's only by a look that began after Music logged the item starting** (`Evidence.mayBeRecorded`, with the first record of the start from `ItemStartWatch.startLogged`, or the report when RateCue did not see the start arrive). A look that was under way then may show the report, and the look that follows it records the item. An item that no track has claimed keeps the passes 40 ms apart, so that look comes at once.

Music's records alone cannot say which of the two tracks such an item is. Both were reached by a skip in the same second, and the tracker gives the item to either (`anItemIsRecordedOnlyByALookThatBeganAfterMusicLoggedItStarting`). A look that began after the start and still came back with the track before records it wrongly. Through 0.11.5 the item was then lost to its own track, which stayed an estimate, and the device was not set for it. **The next look finds it out:** it has another track, no command has come since, and by its position that track began no more than half a second after the item did. The item is let go of (`releaseItemGoneTo`), and that look records it for the track that plays. How long Music took to go there does not count: on a slow connection the next track can come many seconds after the skip. A track that is over three seconds in is left out, because Music can give the position of the track before for one look after it shows the new one. The made-up device found this on two skips made 0.25 seconds apart, with a Music that shows a track 0.11 seconds after it has started its item. One skip was enough where the next track was slow to come. With a Music that shows a track 0.2 seconds after it has started its item, that was so in 0.11.5 from 1.4 seconds on, counted from the skip to Music's order for the item. The development Mac's review found that. Neither has been seen with the real Music: in the run above, the track was shown within 0.065 seconds of that start.

**A position does not always tell when a track began.** The listener can have moved along the new track as it began, or skipped to it in a pause. Then the looks tell: the item is let go of as well when it began no more than half a second before the last look that showed the track before playing, however long ago that was. Neither rule does for the other. Where Music names the new track late, the looks still show the one before when the item has long begun. Of 1,200 made-up rows of two to five quick deeds with a Music that gives a name 0.4 to 1.2 s late, 147 ended wrong with the first rule alone, 504 with the second alone, and 78 with both.

That run is not a timing of the change: two of its skips stood alone, and both had the track 0.31 and 0.32 seconds after the command, with no look thrown away. The status file is no clock for this build. It is written at most every 0.25 seconds, so when looks follow one another at once it can show a change a quarter of a second after the menu did, and the trace's display events are used.

With the two rules in, a run at 9:52 AM had five skips made one at a time and seven runs of 6 to 50 skips or steps back. Three of the five went to tracks RateCue had a format for, and showed it 245, 257 and 259 ms after the command, from the look begun at the command. The other two went to the track Music gives no sample rate for. No look was thrown away for a record from Music's log, in this run or the one before. Each of the seven runs ended with a confirmed reading for the track Music settled on, and none with an estimate. For six it was the right one, shown 29 to 517 ms after Music reported that track's item. Five skips are few: of the 21 timed before the change, 14 were as quick.

**A wrong reading after a run of skips.** The seventh ended on the wrong format, shown as confirmed, and not because of the change to the looks. Music logged seven skips from 9:55:08.388 to 9:55:10.188 AM. It selected `I/VHC.01` at 9.912, started it at 10.261 and reported it at 10.289 as 44.1 kHz / 16-bit: it did not act on the skips it logged at 9.921 and 10.188. It then prepared `I/XEZ.01` behind that item, and reported it at 11.345 as 24-bit. RateCue showed `44.1 kHz / 24-bit` from 9:55:11.466 until the listener stepped back at 9:55:23.888, when Music started `I/VHC.01` over. The tracker holds that an item made before a command is not what plays after it (`supersededByCommand`), and that the first item Music makes after the command is the track's (`itemGoneTo`). Both fail when Music logs a command and does not act on it. Those records put through the tracker by themselves give nothing once `I/VHC.01` has reported and `I/XEZ.01` once that has, whatever the looks were, so 0.8.1 does the same.

Music's own records say which item it meant to play. The buffering start of `I/VHC.01` at 10.261 reads `playback switches; startTime nan desiredRate is 1.000000`. `I/XEZ.01` has no such record, and the items Music prepared behind others in those minutes have it with `desiredRate is 0.000000`: `I/QCO.01` at 9:52:37.236, `I/BEI.01` at 9:54:43.869, `I/BJI.01` at 9:55:48.374 and `I/OON.01` at 9:55:58.849. Of the 173 buffering starts of audio items in the log helper's files for that morning, 142 gave 1.000000 and 31 gave 0.000000. An item Music has prepared gives 1.000000 in a later buffering start, once it is playing and Music changes its stream. The parser now reads that (`MusicDecoderEvent.plays`, parser version 10), and the tracker keeps when Music last started an item to play. An item made before a command is no longer left by that command when it is the item Music has last started to play since, and that item is the one the command led to, ahead of the first item made after the command. With that, the records above give `I/VHC.01` at 16-bit from its own report and keep it once `I/XEZ.01` has reported (`anItemMusicStartsToPlayAfterASkipItDidNotActOnIsTheTracks`). An item Music started before a command and reported just after it is left as before (`anItemMusicStartedBeforeASkipIsStillSetAsideByIt`).

What this does not cover: a command Music logs after it has started the item and then does not act on. The item is then older than the command and was started before it, as an item Music lets go of is, and nothing in its records tells the two apart until Music starts another item or does not. It has not been seen. With one player RateCue waits for that, 1.5 seconds: see [One player](#one-player-a-skip-goes-to-the-item-already-made). Nor is a change of stream in the item playing that Music logs in the moment between a skip and the start of the item it goes to: that item would be taken for the track until the new one starts. And with two players a buffering start that gives no `desiredRate` leaves the rules as they were. With one player, Music's order to render the item says the same: see [One player](#one-player-a-skip-goes-to-the-item-already-made). The fix was checked against the records of that one run, and not by making Music do it again: it took seven runs of quick skips to see it once.

Two other things were seen in those minutes and are not part of this. The tenth skip of the second set went to a track for which Music's scripting interface gave no sample rate. RateCue showed `— / —` for the 12 seconds that track was on, though Music's decoder had reported it as 44.1 kHz / 16-bit: a first confirmation needs Music's track rate, and without one the report is not looked for (`currentDecoderEvidence`). That is the skip left out of the table. RateCue first showed the track 490 ms after the command, after two looks thrown away like the others. And the log helper moved its file aside at 8:40:57 AM, when the file was four hours old and held 1 MB. The daemon counts characters towards its 8 MB limit, and moving the file aside for its age, as it had at 4:48 AM with 7.4 MB in it, does not set that count back. The file moved aside at 4:48 AM was replaced, so the records kept went back four hours and not twelve.

**How a change of track was seen.** Each one puts a line in the session log (`TrackChangeTiming`): what was left of the track before by Music's position, how far into the new track Music was when it first showed it, and how long RateCue had gone without looking.

```
Track change seen: the track before had 2.08 s left; this one was 2.47 s in; 0.43 s since the last look.
```

That line is from 6:55:55 PM on Dec 10, 2026, for a track that played on from the one before with Music running two players. Music showed the new track two and a half seconds after it had begun, while the track before still had two seconds to run: the two overlap, and Music's scripting interface names the new one part of the way through. At 7:02:01 PM the new track was 6.76 seconds in and the one before had 4.65 seconds left. Nothing RateCue does can show such a track sooner than Music does. Asking more often as a track neared its end was tried and taken out again: it began 1.2 seconds before the end, and Music had already changed track by then.

**One working-out for each pass.** The display, the status line, the switcher and the status file each ask for the decoder evidence of the track showing, some of them twice. It is now worked out once for each sample of Music and each state of the tracker (`DecoderEvidenceMemo`, keyed on `DecoderLifecycleTracker.revision`).

### The menu bar item

The item is an `NSStatusItem` whose button carries an image and a title ([`main.swift`](Sources/RateCue/main.swift), `updateButton()`).

- **The image** is RateCue's mark: the waveform from the left of the app icon, joined by a line to the target ring from its right. [`MenuBarBrand.swift`](Sources/RateCuePlatform/MenuBarBrand.swift) draws it in code, 34 by 16 points. The icon's own picture is not used, because it is unreadable at that size. The icon's four tall bars, between its waveform and its ring, are left out.
- **The waveform** keeps the icon's eleven bars. Their heights were measured in [`Branding/RateCue-Icon-1024.png`](Branding/RateCue-Icon-1024.png): 24, 53, 94, 147, 203, 283, 207, 145, 93, 49 and 24 pixels. In the mark they are 1, 2.5, 4.5, 7, 10, 14, 10, 7, 4.5, 2.5 and 1 points: the same proportions, made symmetric, and rounded to half points so that the ends are sharp on a Retina display. Each bar is 1 point wide with 1 point between bars, the narrowest that stays sharp. In the icon the bars and the spaces between them narrow toward the ends; in the mark they do not.
- **Its colors.** While **Monitor Apple Music** is on, the mark is in the icon's colors, read from the same file: the waveform runs from one cyan at the bottom of the mark to another at its top, and the line, ring, dot and ticks are one gold. `updateButton()` reads the button's `effectiveAppearance` on every pass and picks the set made for a dark or a light bar; the image is replaced only when the style changes. While monitoring is off, the mark is a template image, which has no color of its own: macOS draws it in the menu bar's color and dims it with the button.

  | Part | Dark menu bar (the icon's colors) | Light menu bar |
  | --- | --- | --- |
  | Waveform, bottom to top | `#00D6FE` to `#2FFAFE` | `#007FB4` to `#00A6D8` |
  | Line, ring, dot and ticks | `#FEC130` | `#C08F00` |

  The light set is not from the icon. The icon's cyan all but vanishes on a light bar, so each color there is a darker one of the same hue. The mark's colors never follow the reading: green and amber belong to the title. The target is gold, not the orange of an estimate, and on a light bar it was moved further from that orange for the same reason.
- **The mark can be switched off,** with **Display Options → Show RateCue Mark** or `config set --show-mark off`. The title then stands alone. An item with nothing in it could not be clicked, and the option is in its menu, so with an empty title the mark is drawn whatever the option says (`MenuBarBrand.showsMark`). The title is never empty as RateCue is built.
- **The title** comes from `FormatDisplay.statusBarTitle`. While a track plays and at least one field is switched on, it is the format, with `—` for a field that is not known. Otherwise it is `MenuBarBrand.idleName`, which is `RateCue`.
- **Two marks** say more than the format, each in its own place, and both are shown when both are due:

  | Mark | Where | What it stands for | Dark menu bar | Light menu bar |
  | --- | --- | --- | --- | --- |
  | `⚠` | At the left, before RateCue's mark | Something the listener can put right: a failed or refused device write and, while RateCue is set to switch, another rate switcher running and [Music's digital volume](#musics-digital-volume) below full scale. | `#FF453A` | `#D70015` |
  | `↓` or `↑` | At the right, after the format | Music turns the track down or up by itself, while RateCue is set to switch: [Music's Sound Check](#musics-sound-check). | `#C4A7FF` | `#6B3FC9` |

  Until 0.10.2 there was the `⚠` alone, in the bar's text color. With a station playing it would have stood there for most of the tracks, and said nothing any more about what can be put right. The two differ in shape as well as in color, for a listener who does not tell those colors apart, and VoiceOver reads the arrow in words, as `Music turns this track down.` The violet is the one RateCue Remote shows the level in. 0.11.0 has the arrow at the left too, in the place of the `⚠`, and shows one of them. The owner asked for it at the right, where RateCue Remote has it.

  The `⚠` is drawn in the same image as RateCue's mark, 4 points from it, so that the mark and the format stay together, and it is part of the template when the mark has no color. The image is then 15 points wider with the font of macOS 27.3, and with RateCue's mark switched off it is the `⚠` alone. The arrow is the last character of the title (`MenuBarBrand.title`), in the semibold weight of the menu bar's font, because it is thin beside the digits otherwise. From 0.4.0, which added RateCue's mark, until 0.6.0 the `⚠` was the first character of the title and so stood between the mark and the format. `menu-status` gives the item as text in `menuTitle`: the `⚠` first, then the title with its arrow (`MenuBarBrand.itemText`).
- **Dimming.** `appearsDisabled` is set while **Monitor Apple Music** is off. The item still opens its menu.

| State | Menu bar |
| --- | --- |
| **Monitor Apple Music** off | One-color mark and `RateCue`, dimmed |
| Monitoring, and Music is closed, paused or stopped | Colored mark and `RateCue` |
| A track is playing, both fields hidden | Colored mark and `RateCue` |
| A track is playing, format known | Colored mark and the format, green or amber |
| A track is playing, nothing known | Colored mark and `— / —` |
| A track is playing that Music turns down or up, while RateCue is set to switch | The same, then `↓` or `↑` |
| Any of these, with a warning | `⚠`, then the same |
| Any of these, with **Show RateCue Mark** off | The same without the mark |

Two values in `MenuBarBrand` decide the look. To show the mark alone in the first three states, set `idleName` to `nil`: the title is then empty and the button shows its image only. To draw the mark in the menu bar's own color in every state, set `inColor` to `false`. Nothing else changes, and the tests pin both answers of each ([`MenuBarBrandTests.swift`](Tests/RateCueTests/MenuBarBrandTests.swift)).

`menuTitle` in `menu-status` is the title, without the mark. It reads `RateCue` where it read `— / —` before the mark was added. A reader that wants the format should take `displayRateHz` and the fields beside it, which do not depend on the title's wording. `certainty` is wording too, for a person to read: what the format on display rests on, or `Unknown source format`. Where there is none because RateCue asks Music nothing, or because macOS does not let it, it gives that reason (`FormatDisplay.certaintyForOthers`), since whoever reads it at a remote has no menu beside it. A program goes by `certaintyLevel`. VoiceOver reads the format and its certainty, or the name and the reason there is no format, such as `RateCue. Music monitoring is off.`

**What has been checked, and what has not.** The title, the arrow, the spoken label, the shape of the mark, its colors, when it has them and when it is shown are tested. The mark was rendered from this code and looked at on light and dark backgrounds beside text in the menu bar's font. That rendering is a drawing of the item, not the item. Two earlier forms of the mark, with the icon's four tall bars in place of its waveform, were loaded in the app on Dec 5, 2026, on a dark menu bar: first in one color, then in the icon's colors. The mark with the waveform was loaded the same day at 12:39:44 PM, also on a dark menu bar, and is the one that was kept. A light menu bar has not been tried at all, so the choice between the two sets from `effectiveAppearance` is untested there. On Dec 26, 2026 the item was drawn from this code in eight forms, with and without the `⚠`, the arrow and RateCue's mark, and looked at on a dark and a light background. 0.11.0 showed the violet arrow in the running app that evening, at the left. After the format it has not been seen there, nor has the item without RateCue's mark.

### Code map

| Path | What it does |
| --- | --- |
| [`Sources/RateCuePolicy/Policy.swift`](Sources/RateCuePolicy/Policy.swift) | `Confidence` (source ranking), `BitDepthCorrelationEngine` (the amber estimate) and `AlignmentMachine` (the qualified Auto Switch path). |
| [`Sources/RateCuePlatform/MusicObserver.swift`](Sources/RateCuePlatform/MusicObserver.swift) | Apple Events to Music: state, track identity, position, reported rate and file location; transport commands; header inspection of an authorized local file. |
| [`Sources/RateCuePlatform/MusicProcess.swift`](Sources/RateCuePlatform/MusicProcess.swift), [`RunningProgram.swift`](Sources/RateCuePlatform/RunningProgram.swift) | Keeps following the Music process across lookups that come back empty for a moment, by what the kernel says the process runs. Where RateCue has Music's process already, it asks the kernel alone. The identity of one run of Music: its process identifier and when it started. |
| [`Sources/RateCuePlatform/DecoderLifecycle.swift`](Sources/RateCuePlatform/DecoderLifecycle.swift) | The parser for the three log records, the lifecycle tracker, the labels it keeps between runs, and the `log stream` feed. |
| [`Sources/RateCuePlatform/StreamStepUp.swift`](Sources/RateCuePlatform/StreamStepUp.swift) | The record Music logs when it chooses a stream for an item: the stream chosen, the better stream it set aside to start the item sooner, and the wait for Music to step up to that one. |
| [`Sources/RateCuePlatform/TrackEndHold.swift`](Sources/RateCuePlatform/TrackEndHold.swift) | Where Music is paused for a device switch made at a track's end, and what becomes of the part of the track that is left. |
| [`Sources/RateCuePlatform/MusicVolume.swift`](Sources/RateCuePlatform/MusicVolume.swift) | Music's own volume, as its scripting dictionary gives it, and the warning when it is below full scale. |
| [`Sources/RateCuePlatform/MusicLevel.swift`](Sources/RateCuePlatform/MusicLevel.swift) | The level Music gives a track by Sound Check: which item a level in its log belongs to, and the warning when it is not 100%. |
| [`Sources/RateCuePlatform/PausedTrack.swift`](Sources/RateCuePlatform/PausedTrack.swift) | Which of Music's items the current track is while Music is paused in it, so that `menu-status` can go on giving its level. |
| [`Sources/RateCuePlatform/LevelBits.swift`](Sources/RateCuePlatform/LevelBits.swift) | How many of a track's bits get through to the device while Music turns the track down. |
| [`Sources/RateCuePlatform/TrackMaster.swift`](Sources/RateCuePlatform/TrackMaster.swift) | How a track was mastered, by the loudness and the peak Music has of it: what is called the loudness war, what a dynamic master, and the words for both. |
| [`Sources/RateCuePlatform/DeviceMatch.swift`](Sources/RateCuePlatform/DeviceMatch.swift) | Whether the device has the format of the track on display, why it may differ with nothing wrong, and the words for it on the **Status** line. |
| [`Sources/RateCuePlatform/DepthRoom.swift`](Sources/RateCuePlatform/DepthRoom.swift) | With its option on, the bit depth a device is given for a track whose level Music changes, and when it has the track's own. |
| [`Sources/RateCuePlatform/ListenersChoice.swift`](Sources/RateCuePlatform/ListenersChoice.swift) | The listener's click on an option that says what the device is given, until the device has been set by it. |
| [`Sources/RateCuePlatform/DecoderLabelStore.swift`](Sources/RateCuePlatform/DecoderLabelStore.swift) | The file of stream labels kept from one run to the next. |
| [`Sources/RateCuePlatform/MusicLogEvidence.swift`](Sources/RateCuePlatform/MusicLogEvidence.swift) | Bounded `log show` backfill and its retry timing, and the read of the log for the time RateCue was not running. |
| [`Sources/RateCuePlatform/MusicLogAccess.swift`](Sources/RateCuePlatform/MusicLogAccess.swift) | Why the `log` tool refused, and where this account reads Music's records: the system log or the log helper's file. |
| [`Sources/RateCuePlatform/MusicLogHelper.swift`](Sources/RateCuePlatform/MusicLogHelper.swift) | The log helper: the launch daemon's program, the scripts that install and remove it, the check that its file is root's, and the read of the records it kept. |
| [`Sources/RateCuePlatform/MusicFormatPanel.swift`](Sources/RateCuePlatform/MusicFormatPanel.swift) | The Accessibility reader for Music's Lossless panel. |
| [`Sources/RateCuePlatform/FormatDisplay.swift`](Sources/RateCuePlatform/FormatDisplay.swift) | What the menu bar shows: confirmed, estimate or unknown, and the name when there is no format to show. Also the note for a track Music plays as [Dolby Atmos](#a-track-music-plays-as-dolby-atmos). |
| [`Sources/RateCuePlatform/MenuBarBrand.swift`](Sources/RateCuePlatform/MenuBarBrand.swift) | The mark in the menu bar, drawn in code: the icon's waveform and target ring, its colors for a dark and a light bar, when it has them, when it is shown, and whether the name stands beside it. The warning mark at its left, and the arrow after the format. |
| [`Sources/RateCuePlatform/TrackKind.swift`](Sources/RateCuePlatform/TrackKind.swift) | What Music's description of a track's file says about its codec, for a track with no decoder report. |
| [`Sources/RateCuePlatform/FilePlayerReport.swift`](Sources/RateCuePlatform/FilePlayerReport.swift) | What Music's file player logs about an item it plays: the codec and the rate, for a track Music's scripting interface gives no rate for. |
| [`Sources/RateCuePlatform/AudioHardware.swift`](Sources/RateCuePlatform/AudioHardware.swift) | Core Audio device, stream and process reads, and the three write functions. |
| [`Sources/RateCuePlatform/CoreAudioCalls.swift`](Sources/RateCuePlatform/CoreAudioCalls.swift) | The four calls to Core Audio that `AudioHardware` makes, and its clock. The program has one value of it, which hands each call on. A test gives a made-up device in its place: see [A made-up device](#a-made-up-device). |
| [`Sources/RateCuePlatform/AudioChangeMonitor.swift`](Sources/RateCuePlatform/AudioChangeMonitor.swift) | Core Audio property listeners and the gate that wakes the refresh loop. |
| [`Sources/RateCuePlatform/MIDISetupSwitcher.swift`](Sources/RateCuePlatform/MIDISetupSwitcher.swift) | The beta switcher: decision, deadline, write, readback, continuity check and predictive timing. |
| [`Sources/RateCuePlatform/SwitcherHost.swift`](Sources/RateCuePlatform/SwitcherHost.swift) | What the MIDI Setup Switcher needs of the program it runs in: the clocks, the options, what the last look found, what Music's log said, and somebody to have a write made. The menu app is one such host, and the tests have another. |
| [`SwitcherHost+Switching.swift`](Sources/RateCuePlatform/SwitcherHost+Switching.swift) | When the MIDI Setup Switcher writes the device's format, and the writes **Switch Ahead of Track Change** makes before a boundary, on a skip and on a step back. |
| [`SwitcherHost+Looks.swift`](Sources/RateCuePlatform/SwitcherHost+Looks.swift) | What a look at Music and the device means for the switcher: what the look is taken as, when a new epoch begins, in which order the evidence is weighed, when to look again, and what a changed option asks for. |
| [`SwitcherHost+Evidence.swift`](Sources/RateCuePlatform/SwitcherHost+Evidence.swift) | What Music's log says of the track that plays, as far as the switcher goes by it: which records are the track's, when its report reaches the switcher, and where the track ends. |
| [`SwitcherHost+Display.swift`](Sources/RateCuePlatform/SwitcherHost+Display.swift) | What RateCue says of the track and of the device: which report of Music's is shown as confirmed, and whether the device has the track's format. |
| [`Sources/RateCuePlatform/PredictiveSwitch.swift`](Sources/RateCuePlatform/PredictiveSwitch.swift) | What becomes of a format written ahead of a track change: confirmed, superseded, cancelled, or given back, and to which device. |
| [`Sources/RateCuePlatform/PlaybackSample.swift`](Sources/RateCuePlatform/PlaybackSample.swift), [`RateConfirmation.swift`](Sources/RateCuePlatform/RateConfirmation.swift) | One combined observation of playback, route and devices; readback polling after a write. |
| [`Sources/RateCuePlatform/SwitchTrial.swift`](Sources/RateCuePlatform/SwitchTrial.swift), [`QualificationFixtures.swift`](Sources/RateCuePlatform/QualificationFixtures.swift), [`PCMComparison.swift`](Sources/RateCuePlatform/PCMComparison.swift) | Hardware trials, synthetic fixtures, and offline sample comparison. |
| [`Sources/RateCuePlatform/MenuDiagnostics.swift`](Sources/RateCuePlatform/MenuDiagnostics.swift), [`AppExchange.swift`](Sources/RateCuePlatform/AppExchange.swift) | The `menu-status.json` snapshot and the request and response channel. |
| [`Sources/RateCuePlatform/MenuToolTips.swift`](Sources/RateCuePlatform/MenuToolTips.swift) | What each row of the menu shows when the pointer rests on it: by the action's name for a row that starts something, and by a `Line` for a row that shows something or opens a submenu. |
| [`Sources/RateCuePlatform/MenuCommands.swift`](Sources/RateCuePlatform/MenuCommands.swift) | The command that does what each menu action does, as `RateCue --help` writes it, and what `menu-tooltips` prints. |
| [`Sources/RateCuePlatform/FirstTrackDiagnostics.swift`](Sources/RateCuePlatform/FirstTrackDiagnostics.swift) | The first-track trace recorder, its assessment and timeline. |
| [`Sources/RateCuePlatform/SettingsStore.swift`](Sources/RateCuePlatform/SettingsStore.swift), [`AppInformation.swift`](Sources/RateCuePlatform/AppInformation.swift), [`LinkedStart.swift`](Sources/RateCuePlatform/LinkedStart.swift) | Preferences, in the `org.ratecue.RateCue` domain; version and build; [a start through a link](#command-line). |
| [`Sources/RateCuePlatform/UpdateCheck.swift`](Sources/RateCuePlatform/UpdateCheck.swift) | The check for a newer release: the request to GitHub, version comparison, the daily schedule and the wording of the result. |
| [`Sources/RateCuePlatform/PresentationMode.swift`](Sources/RateCuePlatform/PresentationMode.swift), [`OtherRateSwitchers.swift`](Sources/RateCuePlatform/OtherRateSwitchers.swift) | Keeping the display awake while Music plays; recognising LosslessSwitcher among the running apps and wording the warning. |
| [`Sources/RateCuePlatform/AlertsOutput.swift`](Sources/RateCuePlatform/AlertsOutput.swift) | Keep Alerts Off the Output Device: when alerts and sound effects are sent to the Mac's built-in output, and the wording of the result. |
| [`Sources/RateCuePlatform/ResourceUse.swift`](Sources/RateCuePlatform/ResourceUse.swift) | What RateCue and the processes it started use of the processor and of memory, for **Advanced Diagnostics**. |
| [`Sources/RateCuePlatform/RateCueCLI.swift`](Sources/RateCuePlatform/RateCueCLI.swift) | Every CLI command. |
| [`Sources/RateCuePlatform/StreamWatchDeveloper.swift`](Sources/RateCuePlatform/StreamWatchDeveloper.swift), [`StreamWatchModels.swift`](Sources/RateCuePlatform/StreamWatchModels.swift) | Developer Mode: LaunchAgent status and control, saved models, keys in the Keychain. |
| [`Sources/RateCuePlatform/RemoteHelper.swift`](Sources/RateCuePlatform/RemoteHelper.swift), [`RemotePairingWindow.swift`](Sources/RateCuePlatform/RemotePairingWindow.swift), [`RemotePairingCard.swift`](Sources/RateCuePlatform/RemotePairingCard.swift) | [RateCue Remote's helper](#ratecue-remotes-helper): its status, remotes and pairing through the helper's own command, its LaunchAgent, the pairing window and what it shows. |
| [`Sources/RateCuePlatform/StreamWatchStatusText.swift`](Sources/RateCuePlatform/StreamWatchStatusText.swift) | The wording for StreamWatch status, shared by the Developer Mode menu, its alerts, the session log and the CLI, and where its report and its page of the week's masters are. |
| [`Sources/RateCue/main.swift`](Sources/RateCue/main.swift) | `RateCueApp`: its state, start-up, the refresh loop, and the wiring between evidence, display and switching. After the class, the dispatch of CLI commands and the start of the app. |
| [`RateCueApp+Switcher.swift`](Sources/RateCue/RateCueApp+Switcher.swift) | The app as the switcher's host: the clocks, and one guarded write at a time off the main actor, against Music and the device. |
| [`RateCueApp+DecoderEvidence.swift`](Sources/RateCue/RateCueApp+DecoderEvidence.swift), [`RateCueApp+MusicPanel.swift`](Sources/RateCue/RateCueApp+MusicPanel.swift) | The feed of Music's decoder records, the read of its log and the track's kind; the reads of Music's Lossless panel. |
| [`RateCueApp+KeptLabels.swift`](Sources/RateCue/RateCueApp+KeptLabels.swift) | Reading the kept stream labels back, reading Music's log for the time RateCue was not following it, and writing the labels as they change. |
| [`RateCueApp+Menu.swift`](Sources/RateCue/RateCueApp+Menu.swift), [`RateCueApp+Options.swift`](Sources/RateCue/RateCueApp+Options.swift) | The menu, built each time it opens; the items that change an option. Each row is added by one of three `append` helpers, and each gives it a tooltip. |
| [`RateCueApp+Diagnostics.swift`](Sources/RateCue/RateCueApp+Diagnostics.swift) | The first-track trace, the `menu-status.json` snapshot, **Copy Diagnostics**, the log and the qualification snapshot. |
| [`RateCueApp+DeveloperMode.swift`](Sources/RateCue/RateCueApp+DeveloperMode.swift), [`RateCueApp+Updates.swift`](Sources/RateCue/RateCueApp+Updates.swift), [`RateCueApp+About.swift`](Sources/RateCue/RateCueApp+About.swift) | Developer Mode; the check for a newer release; About, Help and Credits. |
| [`RateCueApp+Remote.swift`](Sources/RateCue/RateCueApp+Remote.swift) | The **RateCue Remote** submenu, and what its items do. |
| [`Sources/RateCue/ModelEditor.swift`](Sources/RateCue/ModelEditor.swift) | The Add Model form. |
| [`Sources/RateCueMCPCore`](Sources/RateCueMCPCore) | `Server.swift` (protocol), `Tools.swift` (the tool surface), `Snapshot.swift` (validated snapshot output). |
| [`Scripts`](Scripts) | `check.sh` (the full check), `virtual-dac.sh`, `virtual-dac-cases.py`, `moments/count-the-moments.py` and `time-music-answers.js` ([the made-up device](#a-made-up-device)), `mcp-call.py`, `local-agent.py` and `evaluate-agent.py` (the agent experiment). |
| [`Packaging`](Packaging) | `build-app.sh`, `package-release.sh`, `notarize-release.sh`, `Info.plist` and the entitlements. |

`RateCueApp` is one class written in thirteen files, in the folder `Sources/RateCue`. The split moved its code and changed none of it.

- **State stays in `main.swift`.** Swift allows a stored property only in the class's own declaration, so every one is declared there. The other files are extensions and hold methods and computed properties.
- **A member is `private` unless another file uses it.** Swift has no access level for "this class, in any file", so a member that two files share is visible to the whole app target. Keep a new member `private` until a second file needs it.
- **A new file is named `RateCueApp+<Concern>.swift`.** [`InterfaceParityTests`](Tests/RateCueTests/InterfaceParityTests.swift) finds the menu's actions in `main.swift` and in the files so named. A menu item added in a file named otherwise is not checked for a command or for a tooltip.
- **What decides about the device is not here.** The MIDI Setup Switcher was part of this class up to 0.11.5, where no test could reach it but through the functions it called. It is in `RateCuePlatform` since, as extensions of the protocol `SwitcherHost`, and this class is its host. What it needs of the app it asks for by that protocol. What RateCue says of the track and of the device went there too, so that a test can hold it against what is so. The move changed none of what it does: apart from the names of the clocks and of the calls the host answers, the text is the same.
- **A menu item needs a command.** Its handler gets a line in `MenuCommands.actions`, with the command as `--help` writes it. The test fails when a handler has no line there, and when a line names a command that `--help` does not have.
- **A menu item needs a tooltip.** A row that starts something gets its text from `MenuToolTips.actions`, by the name of its handler, and the same test fails when a handler has no line there. A row that only shows something names a `MenuToolTips.Line`, or passes the text itself when it is worked out with the row's own. The rows are made in the `append` helpers and nowhere else, which the test also holds.
- **A line of the menu that shows a state needs a field.** The test reads the actions and not what the rows show. A state that a row or the session log gives in words, and no command gives as a value, is one an assistant cannot read: the MCP tools pass on no free text. The wait for a stream Music set aside was such a state in 0.9.0. Look for the field by hand when a row is added, and give the MCP tool the same.

## How RateCue reads Music

### Playback state: Apple Events

RateCue asks Music for a small set of properties with raw Apple Events sent to Music's process ID ([`MusicObserver.swift`](Sources/RateCuePlatform/MusicObserver.swift)). It compiles no AppleScript and uses no private framework. Each read is a `core`/`getd` event on a property specifier from Music's scripting dictionary.

| Property | Code | Used for |
| --- | --- | --- |
| Player state | `pPlS` | Playing, paused or stopped. |
| Current track | `pTrk` | The object the track properties are read from. |
| Persistent ID | `pPIS` | Track identity. In a pause it is the only property of the track that is read, and only [the level](#musics-sound-check) goes by it. |
| Player position | `pPos` | Placing the track's start and predicting its end. |
| Sample rate | `pSRt` | Music's reported rate for the track. |
| Finish | `pStp` | The position at which Music stops playing the track, for the predicted boundary. |
| Class and location | `pcls`, `pLoc` | The file behind a file track (`cFlT`), for header inspection. |
| Kind | `pKnd` | Music's description of the track's file, read once for a track that has no decoder report. See [A track Music does not stream](#a-track-music-does-not-stream). |
| Sound volume | `pVol` | Music's own volume, 0 to 100. It belongs to the application and not to a track, and is read every two seconds, apart from the playback sample. See [Music's digital volume](#musics-digital-volume). |

Events are sent with `.neverInteract` and a 0.35-second timeout, so a background read never raises a permission prompt. Only the **Monitor Apple Music** toggle and `authorize-music` ask. Error −1743 is reported as Automation denied. A read that straddles a track change is thrown away: the persistent ID is read twice and the state again, and if either moved, the observation fails and the next pass tries again.

#### A look Music answers in part

The state and the persistent ID must be answered, or the look fails. The position, the sample rate and the finish are each asked for with `try?`: an event that times out, or an answer that is not a number above zero, leaves that one value empty and the look goes on. A look that fails outright is covered by `TransientPlaybackObservationHold`, which keeps the look before for up to two passes. A look that comes back with the track and no rate was not covered by anything.

It happens where the failed looks do, about five seconds into a track, when Music prepares the item it plays next. On Dec 11, 2026, with 0.8.2 and the trace of the looks running, a Dolby Atmos track began at 2:24:39 PM:

| Time | What |
| --- | --- |
| 2:24:44.002 | Music selects the stream of the next item, `I/IPZ.01`. |
| 44.112 to 44.640 | A look, 528 ms where those around it took about 110: playing, the same track, no rate. One event at its 0.35-second timeout would account for most of the extra. |
| 44.642 | A new epoch, because the rate differs from the look before. The display has no rate: `— / —`. |
| 44.690 to 44.809 | The next look, with 48 kHz again. Another new epoch, and the confirmed reading is back at 44.815. |
| 44.961 to 45.043 | Music builds the next item's audio queue and reports it. |

Each of the two epochs resets what is tied to one: the panel read, the search of Music's log, `playbackBoundary` and the MIDI Setup Switcher's last attempt. The second gives the switcher a format that began a moment ago, which is inside its 2-second window. With the device already at that format `MIDISetupSwitcher.decide` has nothing to write. That has not been tried with a DAC.

`Playback.keepingRate(of:)` in [`MusicObserver.swift`](Sources/RateCuePlatform/MusicObserver.swift) is the rule: a look that is playing, shows the track the look before showed playing, and has no rate, takes the rate of the look before. `PlaybackSample.collect` applies it before a local file is weighed, since `LocalRendition.inspect` fails a file for which Music gives no rate, and marks the sample `rateKept`. The app passes the look before only when it came from the same Music process, and writes one line to the session log for a run of such looks. The rule goes by what the look holds and not by why: the trace does not say whether the event timed out or was answered with nothing, and either way the rate is a property of the track that Music gave a moment before. A rate Music does give, the same or another, always stands. The trace records the sample after the rule, so such a look now shows there with its rate, and the session log line is what marks it.

Not covered: the first look of a track. A skip to a track Music had not prepared showed it 0.00 and 0.07 seconds in at 2:00:58 PM and 2:01:05 PM that day, with `Unknown Format` in the session log before the confirmed reading in the same second. There is no look of that track to keep a rate from, and holding the track before on the screen would put off the moment RateCue sees the change, which the rules for a skip count from. The position and the finish are not kept either: a look without them places no start and predicts no end, and the next one does.

Music's scripting interface gives a sample rate and no bit depth, and it shows a new track later than the decoder starts rendering it. Both gaps are why the log matters.

### Format: three records in the unified log

While **Monitor Apple Music** is on, RateCue follows three records that Music
writes to the unified log for each queue item, through one long-running
`log stream` child process:

| Record | When Music writes it | What RateCue takes from it |
| --- | --- | --- |
| Variant selection | About a second after the previous track starts | The lossless format Music selected for the next item (**Up Next**, "queued") |
| Buffering start | Typically 11–24 seconds before a natural track change; at the boundary for a skip | The variant Music actually chose (**Up Next**, "buffered"). When Music's record names none, the variant it last chose for the item. And which item a skip went to: see [One player](#one-player-a-skip-goes-to-the-item-already-made) |
| Decoder report | At the audible boundary, and again on resume, restart or a change of rendition | The rendered rate and bit depth. Shown in green once it agrees with the variant above and with Music's track rate |
| Skip command | When Music is told to skip to the next item, about 200 ms before that item starts | Nothing about a format: the moment to write the format already queued for the next item, with **Switch Ahead of Track Change** on |
| Step back command | When Music is told to go back, before it restarts the item playing or queues the item before it | Nothing about a format: the variant selection that follows it within a second is for the item about to play |
| Stream choice | A millisecond before a variant selection: as Music prepares an item, and again when it switches the item to another stream | The stream chosen and, when Music set a better lossless stream aside to start the item sooner, that stream (**Up Next**, "Music set aside"). See "Switching for the stream Music steps up to" under [MIDI Setup Switcher](#midi-setup-switcher) |

A decoder report belongs to the track Music's scripting interface shows when
the item's first report coincides with that track's estimated start, or when
the item was already recorded as that track's. An item recorded for one track
is never evidence for another. Two unclaimed items too close to tell apart are
withheld when they disagree, with one exception. Pausing Music just before a
track change makes the ending track report again about a quarter of a second
before the next one, and a RateCue that was restarted during that next track
did not see the ending track begin, so it cannot set it aside. Once the track
has been showing for 5 s, the item that was buffered at least a second before
it reported, in the variant it then reported, and whose first report follows
every report of the others, is taken as the track's. An item started on the
spot, as in a skip, never qualifies. A zero-depth report marks a lossy
rendition and leaves depth unknown. All of this is unverified correlation
evidence, not source-format proof.

Music writes two records when it starts to buffer an item, in the same
millisecond or two: one that names the variant (`playback switches`) and one
that orders the item's rendering (`ordered rendering for track N`). It does
not always write the first. Of the 71 items that played on December 4, 2026,
63 had both before their first report, 7 had the second alone and 1 had
neither. Four of the 7 were started by a skip. The other three were buffered
16 to 24 s ahead, two after a seek to near the end of the track before and
one before a natural change, and all three were items Music had queued again
after the listener went back a track. The tracker used to ignore the second
record, so those three never counted as buffered, **Switch Ahead of Track
Change** did not arm, and the device changed after each had begun: on the two
looked at, Core Audio logged RateCue's request 438 ms and 706 ms after the
decoder report. The second record is now read. Before an item's first report
it marks the start of buffering, and when no record naming a variant comes
within a quarter of a second of it, the variant Music last chose for the
item stands in: the one named at an earlier buffering start, or else the one
logged at queueing. A lossy choice is left as it is. After the first report
the same record marks a seek, a pause or a restart, and is set aside. Video
items write it too, every few seconds; an item Music never queued with an
audio variant is not followed.

Music's track rate is asked once for each item, when the item is first
confirmed for a track. Until then a report whose rate differs from it is not
published. After that, a report of the same item at another rate is followed
when it agrees with the variant Music switched the item to, because Music's
track rate is not a reliable sign of a change inside an item. On November 27
and 29, 2026 it moved to the new rate about 12 s and 7 s before the decoder
reported it, so for those seconds it named a rendition that was still
buffering. On
December 4, 2026, on the first two tracks after a restart of the Mac, it did
not move at all. Music began the first track as lossy AAC at 48 kHz and
rendered 192 kHz / 24-bit eight seconds in; it began the second at
48 kHz / 24-bit and rendered 96 kHz / 24-bit 18 s in. Its track rate read
48 kHz for as long as each track played, 21 s and 13 s after those reports.
RateCue as it then was showed an amber estimate and left the device at 48 kHz.
A new play of the same track is a new item, and Music's track rate is asked
again.

It is asked at each look until it has agreed. Up to 0.11.5 it was asked only
when a report was weighed, which happens once for each report. A look that was
already on its way as Music logged the item's start weighs the report, and may
not record the item as the track's (`mayBeRecorded`). Such an item was never
vouched for, and a better stream inside it was not followed, unless something
had been written for the track in the meantime: then its report is weighed
again. Found with [the made-up device](#a-made-up-device) on December 28, 2026.

The report that agrees need not be the one of the stream that plays now. Music
can go on to a better stream before any look has come back since the item began,
and leave its track rate at that of the first. The stream it began in then
vouches for the item, where Music had selected that one for it (`hasPlayed`). Up
to 0.11.5 a better stream that came in a track's first quarter of a second was
not followed for as long as the track played. The made-up device found this on
December 29, 2026, and it has not been seen with the real Music. Of the 2,566
items that Music reported in StreamWatch's records from November 28 to December
28, 2026, 60 went on to another stream, the first of them 7.1 s after its first
report.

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
Music. And the beta panel reader, once depth was lost, operated
Music's Lossless panel about every 4.5 seconds for the rest of the track; it
now backs off. The experimental LLM and MCP helper are not on the detection
or switching path.

### The parser

The parser is `MusicDecoderEventParser` in [`DecoderLifecycle.swift`](Sources/RateCuePlatform/DecoderLifecycle.swift), version 16. The stream is started with this predicate and nothing wider:

```
process == "Music" AND (eventMessage CONTAINS "fpfs_StartTrackPlaying"
    OR eventMessage CONTAINS "fpfs_ReportAudioPlaybackThroughFigLog"
    OR eventMessage CONTAINS "fpfs_ReportVariantSwitchStart"
    OR eventMessage CONTAINS "itemfig_ReportAudioPlaybackThroughFigLog"
    OR eventMessage CONTAINS "itemfig_createRenderTriplesForAudio"
    OR eventMessage CONTAINS "Creating AudioQueue with format"
    OR eventMessage CONTAINS "bossScheduleReachedEndCallbackForTime"
    OR eventMessage CONTAINS "fasb_log: ["
    OR eventMessage CONTAINS ", Sound Check o"
    OR eventMessage CONTAINS "Loudness Info Dictionary"
    OR eventMessage CONTAINS "reason: error - identifier:PlaybackStopForError_"
    OR eventMessage == "play> cmd> skipNext command"
    OR eventMessage == "play> cmd> goBack command"
    OR eventMessage == "play> mpc> cmd> skipNext"
    OR eventMessage == "play> mpc> cmd> skipPrevious")
```

| Record | Recognized by | What is extracted |
| --- | --- | --- |
| Variant selection | `fpfs_ReportVariantSwitchStart` | The item, written `<0x…> I/XXX.NN:`, and the variant after `] to [`, written `AudioGroup audio-alac-stereo-<rate>-<depth>]`. Any other `audio-` group is a lossy selection. One written `AudioGroup audio-atmos-<digits>] [ec-3]` is a lossy selection that names a [Dolby Atmos](#a-track-music-plays-as-dolby-atmos) stream. |
| Buffering start | `fpfs_StartTrackPlaying` together with `playback switches` | The lifecycle tag `<0x…\|I/XXX.NN>`, the same `AudioGroup` variant, and the player before the tag, written `[0x…\|P/DN.2]`. See [Two players](#two-players-the-next-item-reports-early). |
| Ordered rendering | `fpfs_StartTrackPlaying` together with `ordered rendering for track`, and without `playback switches` | The lifecycle tag only. It names no variant. |
| Decoder report | `fpfs_ReportAudioPlaybackThroughFigLog` | The lifecycle tag, the player before it, and `[SampleRate N] [BitDepth N]`. For a report with no lossless depth, also whether `[AudioFormat … is decodable]` gives the codec `qc+3`, Music's code for a Dolby Atmos stream. |
| Skip command | The whole message `play> cmd> skipNext command`, which Music's window logs, or `play> mpc> cmd> skipNext`, which its player logs | Only its time, and which of the two records it is. It names no item and carries no track metadata. |
| Step back command | The whole message `play> cmd> goBack command`, from the window, or `play> mpc> cmd> skipPrevious`, from the player when Music goes to the item before | Only its time and which record it is, likewise. |
| File player report, file player pipeline and audio queue | `itemfig_ReportAudioPlaybackThroughFigLog`, `itemfig_createRenderTriplesForAudio` and `Creating AudioQueue with format` | What Music's file player says about an item it plays. See [A catalog track Music plays as a file](#a-catalog-track-music-plays-as-a-file). They are kept apart from the items of the streaming player. |
| File player's scheduled end | `bossScheduleReachedEndCallbackForTime` | The item's tag alone, `I/XXX.NN`, and `endTime = N`, the position in the item at which the file player stops playing it. A record with `endTime = nan` is no end. See [The end of a track the file player plays](#the-end-of-a-track-the-file-player-plays). |
| Level of an audio channel | `, Sound Check o`, for `on` or `off` | The channel's address, `ionc@0x…`, and `scalar N`, the number its samples are multiplied by. It names no item, and is not read when the channel renders offline or the record gives an error. The thread that logged it ties it to an item. See [Music's Sound Check](#musics-sound-check). |
| Loudness of a track | `Loudness Info Dictionary` | From the part `main loudness parameters`: the loudness of the track, that of its loudest three seconds, and its highest peak. It names no item, and is not read without a loudness that a track can have. The level that follows it on the same thread ties it to one. See [How a track was mastered](#how-a-track-was-mastered). |
| Pause for an error | `reason: error - identifier:PlaybackStopForError_` together with `STATE MACHINE: Received user event: UserEvent.pause ` | Only its time. It names no item and carries no track metadata. See [When Music pauses by itself](#when-music-pauses-by-itself). |

- **The lifecycle tag** identifies one play of one queue item in this run of Music. It is not a track identifier, which is why a record has to be tied to a track by time.
- **Bounds.** A rate outside 8,000–768,000 Hz is rejected. The lossless depths are 16, 20, 24 and 32. A report with any other depth, in practice zero, is a lossy rendition: the rate stands and the depth is unknown. A video item has no audio group, and a lossless group the parser does not recognize is unknown, not lossy.
- **Sizes.** A message longer than 8,192 bytes is ignored, and a stream line longer than 256 KiB is discarded.
- **Why this selection record.** A neighbouring "highest eligible alternate" record carries the same information for most items, but Music logs its variant as a private field. The one RateCue reads is logged as public.
- **The corroborating variant** is the last one chosen no later than a quarter of a second after the current format began rendering: the buffering record when there is one, and the queueing record otherwise. A buffering start that named no variant carries the variant chosen before it, so it corroborates no more than the queueing record did.
- **Restarts.** If the stream child exits it is restarted after 2 seconds, doubling to 32. A stream that ran for more than 30 seconds starts again from 2.
- **Two records of one command.** Music's window logs a command made in it, and Music's player logs the same command within a millisecond. A command that reaches Music from outside its window, such as a skip made in the iTunes Remote app on iOS, is logged by the player alone. The parser reads both records, and `TransportCommandWatch` in [`MIDISetupSwitcher.swift`](Sources/RateCuePlatform/MIDISetupSwitcher.swift) takes two records of one kind, one from each, no more than 20 ms apart, as one command. The player's record of a step back that restarts the item playing, `play> mpc> cmd> setPosition`, is not read: nothing changes format. Version 5 of the parser, in 0.4.0 and before, read the window's records only. [MIDI Setup Switcher](#midi-setup-switcher) has what that cost and what was measured, under **Commands from outside Music's window**.

To rely on a new record, add it to the [specification](SPECIFICATION.md#5-privacy-and-clean-room-boundaries) first, with a captured example in a test, as [CONTRIBUTING](CONTRIBUTING.md#evidence-and-reporting) asks.

### Backfill from `log show`

While Music is monitored, RateCue performs bounded unified-log backfill attempts per playback epoch. It starts with two fast queries, then uses widening 250 ms, 750 ms, 1.5 s, 3 s, 6 s, and 12 s retry gaps so late decoder records are not mistaken for missing evidence. It requires current Music/Core Media decoder reports to match playback timing and reported rate; process failures use longer backoff. Lifecycles too close in time to tell apart prevent attribution only when they report different formats, in rate or in depth, and a lifecycle RateCue already attributed to a different track is not reused for the next one, so pressing Back twice no longer leaves the depth blank. A queued item that Music starts early is accepted once its decoder report arrives at the playback boundary. These timing heuristics do not prove track identity: in particular, a stale playback position immediately after a skip can misplace the lifecycle anchor. A pause or idle interval retains the current track's original decoder-lifecycle anchor so resuming does not shift the log query by paused wall-clock time; a replay from the beginning resets it. The parser is versioned and replay-tested, and accepted log evidence appears as `decoderLog` with its actual contribution.

The probe timing is `MusicLogProbeTiming` in [`MusicLogEvidence.swift`](Sources/RateCuePlatform/MusicLogEvidence.swift): at most eight attempts for one playback epoch.

### The log helper

macOS lets only a member of the `admin` group read the system log: from any other account `log stream` ends at once with `Must be admin to run 'stream' command`, and `log show` with `Could not open local log store: Operation not permitted`. `MusicLogAccess` in [`MusicLogAccess.swift`](Sources/RateCuePlatform/MusicLogAccess.swift) reads what the tool wrote to standard error and gives that as the reason. Without a helper such an account gets estimates only.

The helper is in [`MusicLogHelper.swift`](Sources/RateCuePlatform/MusicLogHelper.swift). It is one launch daemon, `org.ratecue.logfeed`, whose property list holds its whole program: `/bin/sh -c` and the text `daemonScript` returns. That program

1. makes `/Library/Application Support/RateCue` and the file `decoder-feed.ndjson` in it, with a umask of 022;
2. runs `/usr/bin/log stream --style ndjson` with `MusicDecoderEventParser.predicate`, the predicate RateCue's own stream uses, and appends each line it prints to the file, opening the file by name for each line;
3. in the background, every ten minutes, moves the file to `decoder-feed.previous.ndjson` once it is 12 hours old, and deletes that file once the last record in it is 12 hours old. Both ages are wall-clock times read from the file, so a Mac that sleeps or restarts keeps to them. A record is on disk for 12 to 24 hours;
4. moves the file aside at once when it has written 8,388,608 characters to it, so that no amount of logging fills the disk: the two files together stay near 16 MB.

It is written to these rules:

- **No input.** The daemon reads nothing but the output of `log`. No argument, file, socket or environment variable that an account controls reaches it, and the installation passes the property list inside the script it runs, so nothing an account can write is read as root.
- **A record is data.** A line is read with `IFS= read -r` and written with `printf '%s\n'`, so nothing in a record is expanded or run. A test sends a record holding a quote, a backslash, `$HOME` and a backquoted command through the daemon and expects it unchanged.
- **Root-owned and read-only to others.** The folder is `root:wheel` 755 and the files are 644. The installation refuses a folder that is a symbolic link and removes whatever is where the files will be before the daemon starts. RateCue reads the file only if root owns it and its folder and neither is writable by group or others (`feedIsTrusted`): a record in it then counts as one Music logged, exactly as a record from `log stream` does.
- **Every tool by its full path**, in the daemon and in both scripts.
- **Nothing RateCue can run as root afterwards.** There is no `sudo` rule and no privileged service that takes requests. Installing and removing go through `do shell script … with administrator privileges`, run by `/usr/bin/osascript`: macOS shows its own dialog and RateCue is given neither the name nor the password. Run as root already, as under `sudo`, the scripts are run as they are.

Where RateCue reads is decided by `MusicLogAccess.source()` each time the feed starts and each time the log is read: an administrator account reads the system log, and any other account reads the helper's file when it is there and trusted. The feed then runs `/usr/bin/tail -n 0 -F` on the file in place of `log stream`; `-F` follows the file through its being moved aside. The read of earlier records (`MusicLogEvidenceReader`) takes the lines of both files that fall in the stretch of time it would have asked `log show` for and gives them to the same parsers as one array. It reads the file from its end and stops at the first record older than the stretch, since what is asked for is nearly always the last minute of a file that holds hours. Only the time of a record is looked at on the way, and a record that is kept is decoded as before. Reading from the start, as 0.8.0 did, took 176 ms for the last minute of a 4.6 MB file and 237 ms for the last fifteen; from the end it takes 11 ms and 49 ms. A feed that was refused the log looks again at its next retry, and the menu restarts it as soon as an installation or a removal ends.

**Whether the service is still running.** The file exists whether or not anything writes it, and `tail -F` is content to wait, so a stopped service would read as a live feed that is quiet. While the feed follows the helper's file, the refresh loop calls `refreshLogHelperWatch` in [`RateCueApp+LogHelper.swift`](Sources/RateCue/RateCueApp+LogHelper.swift), which keeps a `MusicLogHelper.Watch`:

- The first look asks launchd (`launchctl print system/org.ratecue.logfeed`) and keeps the service's process identifier.
- Each later look sends that process signal 0, which is sent to nothing: root's process answers "not permitted" while it exists and "no such process" once it is gone. No process is started while the answer is the first.
- When the process is gone, launchd is asked again, and every 15 seconds for as long as the service is not running.
- A service that is not running puts **⚠ The Log Helper Is Not Running…** in the menu, a line in the session log, `logHelper` `notRunning` in `menu-status`, and ends the stretch the kept stream labels count as followed. A service that runs again, or runs as another process than before, was away in between: RateCue says so in the session log and restarts the feed, so that the feed's "live since" is the start of an unbroken stretch.

`logHelper` is `running` or `notRunning` in `menu-status` and in the MCP tool `ratecue_get_format` while RateCue reads through the helper. It is absent from `menu-status`, and null in the tool, for an account that reads the system log itself. Of this, the running app has shown `running` and the service's process identifier. A stopped service has been put only to the watch in the tests, since stopping the real one takes an administrator: the menu line, the log lines and the restart of the feed have not been seen in the running app.

**A helper installed by an earlier release relays that release's records.** The predicate is written into the daemon's property list when the helper is installed, and the daemon runs with it until the helper is installed again. A record the parser has learned since does not reach such an account. The latest are how [a track was mastered](#how-a-track-was-mastered), which version 16 reads, the pause [Music makes by itself](#when-music-pauses-by-itself), which version 15 reads, the level of [Music's Sound Check](#musics-sound-check), which version 14 reads, and the scheduled end of a file player's item, which version 13 reads. `log-helper install` installs the helper again, and so do **Remove Log Helper…** and then **Install Log Helper…** in the menu. RateCue does not compare the installed predicate with its own, so nothing says that the helper is the older one. What an older helper costs is in the section for each record. `decoder-status` shows whether three of the four arrive: `latestReport` has `master` when the loudness does and `soundCheckLevel` when the level does, and `latestFilePlayerReport` has `scheduledEndSeconds` when the scheduled end does. Nothing shows it for the pause, which is rare. No helper has been installed again for any of the four.

The names, for a script or an administrator: the property list is `/Library/LaunchDaemons/org.ratecue.logfeed.plist`, and `launchctl print system/org.ratecue.logfeed` shows the service. `RateCue log-helper script install` and `script remove` print what is run.

**What has been checked, and what has not.** On Dec 10, 2026, on a MacBook Air with macOS 27.2.1, from a standard account: the daemon's program was run as written with a stand-in for `log` and moved its file aside and deleted the one before; the installation and the removal were run as written against a folder of their own with stand-ins for `chown` and `launchctl`; the installation script came through `osascript` to a shell unchanged; `tail -F` delivered an appended line in under a millisecond and followed the file through a move; and the feed read such a file from its end and through a move. The tests are in [`MusicLogHelperTests.swift`](Tests/RateCueTests/MusicLogHelperTests.swift). The helper was then installed from the menu on that Mac. `launchctl print system/org.ratecue.logfeed` showed the service running as root with one run and no exit, the property list and the file were `root:wheel` 644 in a folder that is 755, and RateCue started `tail -F` on the file in the second the installation ended. A track Music queued after that read `44.1 kHz / 16-bit`, `Confirmed by Music's decoder`, and `decoder-status` gave the same lifecycles from the file. Over 172 records, one that arrived alone was in the file 1.3 to 4.9 ms after the time Music logged it, decoder reports among them. Music also logs a queue record, a buffering start and an ordering for each animated artwork clip its window shows, dozens within a few milliseconds, and those reached the file 55 to 125 ms after they were logged: the first of a burst was already about 60 ms late, and each one after it about a millisecond later than the one before, which is what the shell's `read` costs for a record. A track's record that falls inside such a burst waits with it. Not tried: a restart of the Mac, launchd restarting the service, the file being moved aside on a running service after 12 hours, the removal on that Mac, and what macOS showed for the new background item.

### Music panel estimates

For a manual estimate, open Music's Lossless panel on the current track and choose **Music Evidence → Read Open Music Lossless Panel…**. Alternatively, choose **Music Evidence → Read Fresh Music Lossless Panel…**, then manually open the badge when RateCue prompts you. The timed fresh-panel workflow has timed out in a live trial. Both manual checks only read the interface. An open panel can retain the previous track's format, and even a newly opened panel is not proven to describe the delivered rendition.

For beta automatic estimates, enable **Music Evidence → Automatically Read Music Panel (Beta)**. Leave Music's Now Playing view available. After a two-second grace period following playback, route, or reported-rate changes, which is not waited when Music gives no sample rate for the track, RateCue opens and reads a closed Lossless panel, or closes and reopens an existing panel to establish freshness, including while Music is active. Decoder lookup continues independently; a later attributable decoder result supersedes the panel estimate. No read is sent for [a catalog track Music plays as a lossy file](#a-catalog-track-music-plays-as-a-file), which has no Lossless panel. RateCue restores the open state when a panel was already open. While depth remains unknown, it tries again after 2 seconds, then 4, 8 and so on up to a minute; when the panel could be read and shows no bit depth, it waits two minutes, because that will not change within the track. Existing snapshots remain visible until those changes invalidate them. Turning off monitoring or automatic panel reading cancels an in-flight automatic read, which can leave the panel closed or open during an interrupted interaction. Failed checks appear under **Advanced Diagnostics**.

Panel reading requires Accessibility access and a recognizable Music Now Playing layout and ALAC format text. It may fail with other layouts or localizations. If depth is omitted, ambiguous, or conflicts with Music's track rate, RateCue leaves it unknown. Panel estimates stay amber and never authorize a write on the Auto Switch path. The separate [MIDI Setup Switcher](#midi-setup-switcher), when it is on, does accept a fresh panel reading that agrees with Music's track rate. Live automatic snapshots have been displayed, but same-rate 16/24-bit attribution has not been independently qualified.

Use **Music Evidence → Accessibility Access…** to check the access of the running build, and to request it or, from macOS 27.3, to open System Settings where it is given. The app can read Music's interface, and the optional automatic reader also interacts with its panel.

**Where the setting is.** Before macOS 27.3, **System Settings → Privacy & Security** called it **Device Control and Data Access** on the test Mac; other macOS versions may call it **Accessibility**. macOS 27.3 has two lists, going by the text of its settings pane. **Accessibility** holds only apps with an Accessibility designation, such as screen readers. **System & App Protection Override** holds the rest, RateCue among them, and gives access for one controlled app at a time or for the whole Mac. The prompt and the notification macOS has for this permission still carry the title **Device Control and Data Access**. [INSTALL.md](INSTALL.md#accessibility-access-on-macos-273) has the steps for a listener.

**Seen on Dec 14, 2026**, with 0.8.3 on a Mac mini updated that morning from macOS 27.2.1 (26B131) to 27.3 (26C62). 0.8.3 had replaced 0.8.2 at 2:11 PM, and the diagnostics said `Accessibility access: not enabled`.

- macOS still held the entry for 0.8.2. `tccd` logged `Failed to match existing code requirement for subject org.ratecue.RateCue and service kTCCServiceAccessibility`, with the two code hashes of 0.8.2 as the requirement it held and the two of 0.8.3 as what it found.
- **Request Access** was chosen at 2:36:12 PM and at 2:39:12 PM, and nothing appeared. It calls `AXIsProcessTrustedWithOptions` with the prompt option and does nothing else. The agent that shows the prompt, `universalAccessAuthWarn`, logged each request as accepted, then `phase=notEntitled` and `phase=recentlyDenied via=bundle`, and showed no window.
- **Privacy & Security → Accessibility** was empty. The pane logged `Found 0 real accessibility apps of 294 installed apps`.
- The listener removed RateCue's entry in System Settings at 2:51:04 PM and added RateCue again at 2:52:35 PM, with **Choose Apps** and not **Override System Protections**, and with Music at **Ask First**. `tccd` recorded a `Delete` for `kTCCServiceAccessibility`, then a `Modify` for `kTCCServiceAccessibilityPerTarget` and one for `kTCCServiceAccessibility`.
- From then on `AXIsProcessTrusted()` was true. macOS logged `event=trusted` with `result=1 access=ask records=1` for RateCue at 2:54:47 PM, and the diagnostics said `Accessibility access: enabled`.

**Seen later on Dec 14, 2026, when 0.8.4 replaced 0.8.3** on the same Mac, at 4:20 PM. 0.8.3 is signed ad hoc and 0.8.4 carries the `RateCue Local Development` identity, so the designated requirement changed from two code hashes to the identifier and the certificate.

- The diagnostics said `Accessibility access: enabled` at the first reading, seconds after launch, and still at 3:01 PM on Dec 15 in the same process. Nothing had been removed or added in System Settings.
- `tccd` logged the mismatch again, at 4:20:33 PM: `Failed to match existing code requirement for subject org.ratecue.RateCue and service kTCCServiceAccessibility`, with the two code hashes of 0.8.3 as the requirement it held and the identifier and certificate of 0.8.4 as what it found. It answered that request with `authValue=0`.
- Five milliseconds later the per-app client in RateCue logged `event=trusted` with `result=1 access=ask calls=2 records=1`. `AXIsProcessTrusted()` was true although the entry under `kTCCServiceAccessibility` did not match.
- RateCue's looks at Music were answered from the first, at 4:20:29 PM, with Music stopped. A look never raises a prompt and fails when consent is missing, so the Automation grant was taken for 0.8.4 too. This is the development Mac, where builds with the same identity have run before, and that result may not carry to another Mac.
- The settings were the same as before the update.

A reading of this, not a finding: the record that names Music, under `kTCCServiceAccessibilityPerTarget`, is what made RateCue trusted, and macOS took it for 0.8.4 without the code requirement of 0.8.3. The entry for 0.8.2 had no such record: at its removal `tccd` logged a `Delete` for `kTCCServiceAccessibility` alone. Music was stopped from the update until that reading on Dec 15. The first Accessibility message to Music on that access came a quarter of an hour later, and macOS held it for a question.

**Seen on Dec 15, 2026: the question macOS asks at Ask First.** Music began to play at 3:16:48 PM, with 0.8.4 running since the update and Music at **Ask First** for it. The automatic reader made its first panel read a second later.

- At 3:16:49.817 PM RateCue sent `AXUIElementCopyAttributeValue` for Music's windows. Music's side of the per-app system logged `event=decision` with `branch=perApp right=askEveryTime decision=undecided approval=denied`, and `universalAccessAuthWarn` logged `event=route` with `srcReason=enrolledPerTarget dstAccess=ask result=ask`.
- The alert was shown at 3:16:50.876 PM: **Allow “RateCue.app” to temporarily control “Music.app”?**, with the text *This will allow “RateCue.app” to access everything in “Music.app” and control it as you would until tomorrow. You can manage this at any time in Privacy & Security settings.* and the buttons **Not Now** and **Allow Until Tomorrow**.
- RateCue's call came back with `-25211`, `kAXErrorAPIDisabled`. The session log has `Automatic panel read: Music Accessibility attribute AXWindows failed (error -25211). Next check in 2 s.` five times from 3:16:49 PM to 3:16:57 PM, the reader trying again after 2 or 4 seconds. macOS showed one alert for them: it logged the second request as `why=alreadyAsking` and a later one as `sent=none reason=dedupe`.
- `AXIsProcessTrusted()` was true at each attempt, with `access=ask`: the reader got past its own check and failed at the first message.
- At 3:17:00 PM Music's decoder confirmed the track at 44.1 kHz / 16-bit, and the session log has no panel read after that.
- The alert was answered at 3:17:52 PM. A first click, two seconds before, was logged as `action=guardIgnored`, and the next as `action=allowOnce allowed=1`. `universalAccessAuthWarn` wrote the per-target record and read it back as `allowedForSessionTime`.
- At 3:19:40 PM the Privacy & Security pane asked for authentication, and at 3:19:55 PM `tccd` recorded a `Modify` for `kTCCServiceAccessibilityPerTarget`. From then on the per-app client reported `access=allowed`. That fits the Music entry being changed from **Ask First** to **Always**, which the pane's text has as the other choice and confirms with *Allow “RateCue.app” to override system protections so it can control “Music.app” at any time?* The pane itself was not seen.
- At the next track RateCue's messages were answered. At 3:22:07.584 PM Music's side logged `event=decision` with `right=allowed decision=allowedForThisApp approval=cached`. The reader got as far as Music's Now Playing view at 3:22:07 PM and at 3:22:10 PM, with `Music's Lossless badge is missing or ambiguous`, and at 3:22:13 PM the session log has `MIDI Setup Switcher: Music's panel reads 96 kHz / 24-bit; the device follows the decoder's report of 48 kHz`. That is the first panel read seen on macOS 27.3.

What 0.8.4 did not do: it took `-25211` for one more failed read and said nothing of a question being open. With no access given, `AXIsProcessTrusted()` is false and the reader says `Accessibility access is not enabled`. With the question open it is true, and in 0.8.4 the failure read like a fault in Music's interface. A listener who missed the alert saw only the retries. The reader now tells the two apart: see **When macOS withholds a read**, below.

**Seen later on Dec 15, 2026, when 0.8.5 replaced 0.8.4** on the same Mac, at 4:16 PM, from the published download. Both carry the `RateCue Local Development` identity, and `codesign` gave the same designated requirement for the two. It is the first update seen on macOS 27.3 that left the signature as it was. Music had been at **Always** for RateCue since 3:19 PM, and was playing.

- 0.8.4 was quit at 4:16:04 PM, and 0.8.5 was started in the same second. The diagnostics said `Accessibility access: enabled` at the first reading, ten seconds later, and still at 9:00 AM on Dec 18 in the same process. Nothing was given again.
- `tccd` logged the mismatch a third time, at 4:16:14.641 PM: `Failed to match existing code requirement for subject org.ratecue.RateCue and service kTCCServiceAccessibility`. It answered that request with `authValue=0`. Which requirement it held was not read this time. If it was still the two code hashes of 0.8.3, as on Dec 14, this update was no test of that entry: 0.8.4 and 0.8.5 fail it alike.
- Four milliseconds later the per-app client in RateCue logged `event=trusted` with `result=1 access=allowed calls=1 records=1`. After the update to 0.8.4 it had been `access=ask`. The change of the Music entry to **Always** came through the update with the access. On Dec 18 the client logged `result=1 access=allowed` again, from its cache.
- RateCue's looks at Music were answered from the first, with no Automation prompt. Music played through the update. The session log has `Track format estimated` at 4:16:05 PM, `MIDI Setup Switcher: Device already at 44.1 kHz / 16-bit; no change needed.` at 4:16:07 PM, and at 4:16:09 PM that Music's log was read for the one second RateCue had not been following it.
- The settings were the same as before the update, and Launch at Login was off before and after.
- `app diagnostics` had `"musicAccessWithheld": false`, then and on Dec 18.

What this shows, and what it does not. The access came through an update that left the signature alone, which is the outcome the shared signature led one to expect. It does not show that the signature is why. The update of Dec 14 changed the signature and kept the access too, and `tccd` found its own entry not to match in both. Both fit the reading above, that the record naming Music carries the access. No panel read has been seen with 0.8.5. On Dec 18 the session log reached back to the night before and had none, and the system log no longer had its lines of Dec 15. So whether Music answers an Accessibility message from 0.8.5 has not been seen: macOS reports the access as allowed, as it did before the read of 3:22 PM.

**Seen on Dec 18, 2026, when 0.9.0 replaced 0.8.5** on the same Mac, in two updates. At 11:28 AM a build of the 0.9.0 source replaced the 0.8.5 download. It was made before the version was changed and calls itself 0.8.5 (build 16). At 10:07 PM the 0.9.0 archive replaced that build, a minute before the same archive was published. All three carry the `RateCue Local Development` identity, and `codesign` gave the same designated requirement for each. Music has been at **Always** for RateCue since Dec 15.

- The first update. 0.8.5 was quit at 11:27:57 AM and the build was started a second later, with Music playing. The diagnostics said `Accessibility access: enabled` at the first reading, 17 seconds after the start, with `"musicAccessWithheld": false`. RateCue's looks at Music were answered from the first, with no Automation prompt: four seconds after the start the status was `Device already at 44.1 kHz / 16-bit; no change needed.`
- The second update. The build was quit at 10:07:13 PM and 0.9.0 was started in the same second, with Music paused. The session log has `Music paused` at 10:07:14 PM, so Music answered here too, and at 10:07:18 PM that Music's log was read for the one second RateCue had not been following it. The diagnostics said `Accessibility access: enabled` twenty seconds after the start, and still at 8:38 AM on Dec 19 in the same process, with `"musicAccessWithheld": false` both times.
- At that reading on Dec 19, at 8:38:48 AM, the per-app client in RateCue logged `event=trusted` with `result=1 access=allowed`, from its cache (`cached=1`).
- What `tccd` logged at the two updates was not read. The system log was searched on the morning of Dec 19, from 8:30 AM on Dec 18. It had no line from `tccd` about RateCue's Accessibility entry, and no record from the per-app client in RateCue before the one above. Whether none was written or none was kept cannot be told: the oldest line it had from `tccd` naming `kTCCServiceAccessibility`, for any app, was from 7:58 AM on Dec 19.
- The settings were the same before and after each update, but for **Switch for the Stream Music Steps Up To**, which was turned on at the first. Launch at Login was off throughout.

What this adds. Two more updates left the signature alone and kept the access, and they show no more than the update of Dec 15 did. No panel read has been seen with either build, so whether Music answers an Accessibility message from 0.9.0 has not been seen.

**Seen on Dec 20, 2026, when 0.9.1 replaced 0.9.0** on the same Mac, from the published download. Both carry the `RateCue Local Development` identity, and `codesign` gave the same designated requirement for the two. Music was paused, and has been at **Always** for RateCue since Dec 15. This time the system log was read three minutes after the update, and it had the lines from `tccd`.

- 0.9.0 was quit at 1:28:34 PM and 0.9.1 was started at 1:28:39 PM. The session log has `Music paused` in that second, and at 1:28:44 PM that Music's log was read for the 6 s RateCue was not following it.
- Automation. At 1:28:39.639 PM Music asked `tccd` whether RateCue might send to it: a `TCCAccessRequestIndirect` for `kTCCServiceAppleEvents`, which gave RateCue's requirement as the identifier and the certificate. `tccd` logged `target Requirements match` and `indirect object Requirements match`, and answered `result=true` 40 ms later, with `authValue: 2`. No prompt came between.
- Accessibility, at the first reading of the diagnostics, 19 seconds after the start. At 1:28:58.379 PM RateCue's check reached `tccd` as a `TCCAccessRequest` for `kTCCServiceAccessibility`. `tccd` logged the mismatch, the fourth time it has been read: `Failed to match existing code requirement for subject org.ratecue.RateCue and service kTCCServiceAccessibility`, with two code hashes as the requirement it held and the identifier and certificate of 0.9.1 as what it found. It answered `authValue=0` and `result=false`. The two hashes are those of the 0.8.3 download, one for each architecture: `codesign` gives the same two for that archive. The entry is the one made on Dec 14.
- One millisecond later RateCue sent `TCCAccessGetFineGrainedStatus` for `kTCCServiceAccessibilityPerTarget`. `tccd` answered `result=true` at 1:28:58.394 PM, with `TCCD_MSG_HAS_MAIN_RECORD_KEY`, `TCCD_MSG_HAS_FINE_GRAINED_RECORD_KEY` and `TCCD_MSG_HAS_RECORD_WITH_RIGHT_KEY` all true. It logged no check of a code requirement for that request.
- In the same millisecond the per-app client in RateCue logged `event=trusted` with `result=1 access=allowed calls=1 records=1`, and not from its cache (`cached=0`). The diagnostics said `Accessibility access: enabled` with `"musicAccessWithheld": false`. They said the same at 1:32 PM, when the client answered from its cache.
- The 18 settings that `config show` gives were the same before and after. Launch at Login was off before and after.

What this adds.

- The entry under `kTCCServiceAccessibility` still holds the code hashes of 0.8.3. It held them on Dec 14 and holds them now, no build since has matched it, and every update since has kept the access. So the updates from 0.8.4 on were no test of that entry, which the part for Dec 15 left open.
- The two answers of `tccd` are in the log together for the first time: no for `kTCCServiceAccessibility` and yes for `kTCCServiceAccessibilityPerTarget`, three milliseconds apart, with RateCue trusted. Until now the guide had the mismatch, the client's line, and the reading given after the update to 0.8.4, that the per-target record is what makes RateCue trusted. The answer `tccd` gave for that record now stands beside them.
- For Automation `tccd` logged that the requirements matched. It is the one place where the log shows a check of the signature passing. What `tccd` does there for a download with another signature has not been read.
- It does not show why the per-target record is taken for a new build. `tccd` logged no requirement for it. Since that record was made on Dec 14 it has come through one update that changed the signature and four that did not.
- No panel read has been seen with 0.9.1, so whether Music answers an Accessibility message from it has not been seen.

**Seen on Dec 21 and Dec 23, 2026, when 0.9.2 replaced 0.9.1 and 0.9.3 replaced 0.9.2** on the same Mac, each from the published download. All three carry the `RateCue Local Development` identity, and `codesign` gave the 0.9.3 archive the designated requirement of the installed 0.9.2. Music was paused both times. The system log was read within minutes of each update. The lines of Dec 23 were kept. Those of Dec 21 were not: what is here was written down on Dec 23 from what was read that morning.

- Dec 21. 0.9.1 was quit at 7:54:14 AM and 0.9.2 was started at 7:54:19 AM. The session log has `Music paused` at 7:54:20 AM. `tccd` handled the request for `kTCCServiceAppleEvents` at 7:54:19.997 AM with `authValue: 2`. At the first reading of the diagnostics, 19 seconds after the start, `tccd` logged `Failed to match existing code requirement for subject org.ratecue.RateCue and service kTCCServiceAccessibility` at 7:54:38.779 AM and answered `authValue=0`. Its answer for the per-target record had `TCCD_MSG_HAS_FINE_GRAINED_RECORD_KEY` true, and at 7:54:38.784 AM the per-app client in RateCue logged `event=trusted` with `result=1 access=allowed calls=1 records=1` and `cached=0`. The diagnostics said that access was enabled, with `"musicAccessWithheld": false`. The 18 settings that `config show` gives were the same before and after.
- Dec 23. 0.9.2 was quit at 2:32:43 PM and 0.9.3 was started at 2:32:44 PM. The session log has `Music paused` in that second, and at 2:32:48 PM that Music's log was read for the 1 s RateCue was not following it.
- Automation on Dec 23. At 2:32:44.710 PM Music asked `tccd` whether RateCue might send to it: a `TCCAccessRequestIndirect` for `kTCCServiceAppleEvents`. `tccd` logged `target Requirements match` and `indirect object Requirements match`, and answered `result=true` 55 ms later, with `authValue: 2`. No prompt came between.
- Accessibility on Dec 23, at the first reading of the diagnostics, 15 seconds after the start. At 2:32:59.478 PM RateCue's check reached `tccd` as a `TCCAccessRequest` for `kTCCServiceAccessibility`. `tccd` logged the mismatch again, with the same two code hashes as the requirement it held and the identifier and certificate of 0.9.3 as what it found, and answered `authValue=0`. `codesign` was asked that day for the 0.8.3 archive once more and gave those two hashes, one for each architecture.
- A millisecond after that answer RateCue sent `TCCAccessGetFineGrainedStatus` for `kTCCServiceAccessibilityPerTarget`. `tccd` answered `result=true` at 2:32:59.490 PM, with `TCCD_MSG_HAS_MAIN_RECORD_KEY`, `TCCD_MSG_HAS_FINE_GRAINED_RECORD_KEY` and `TCCD_MSG_HAS_RECORD_WITH_RIGHT_KEY` all true. It logged no check of a code requirement for that request.
- In the same millisecond the per-app client in RateCue logged `event=trusted` with `result=1 access=allowed calls=1 records=1`, and not from its cache (`cached=0`). The diagnostics said `Accessibility access: enabled` with `"musicAccessWithheld": false`.
- The 18 settings that `config show` gives were the same before and after.

What this adds. Two more updates left the signature alone and kept the access, and they show what the update of Dec 20 showed and no more. The entry under `kTCCServiceAccessibility` still holds the code hashes of 0.8.3, `tccd` answers no for it and yes for the per-target record, and RateCue is trusted. Since that record was made on Dec 14 it has come through one update that changed the signature and six that did not. No panel read has been seen with 0.9.2 or 0.9.3.

**Seen on Dec 23, 24 and 25, 2026, when 0.9.4 replaced 0.9.3, 0.9.5 replaced 0.9.4 and 0.10.0 replaced 0.9.5** on the same Mac, by then with macOS 27.3.1, each from the published download. 0.9.4 is the first that is signed with a Developer ID, so the first of these changed the signature. The other two left it alone: `codesign` gave each new archive the designated requirement of the installed app.

- Dec 23. 0.9.4 was started at 8:02:12 PM, and the session log has `Music paused` in that second. At the first reading of the diagnostics, 51 seconds after the start, access was enabled, with `"musicAccessWithheld": false`. The listener was asked for no click and told of none. `tccd` had a line for `kTCCServiceAccessibility` at 8:02:13.674 PM and one for `kTCCServiceAccessibilityPerTarget` at 8:04:43.766 PM. What it answered in them was not read.
- Dec 24. 0.9.4 was quit at 12:35:27 PM and 0.9.5 was started a second later, with Music playing. The first diagnostics said the same. macOS's log has the per-app access as allowed at 12:35:31 PM, and no request that prompted from the quit on.
- Dec 25. 0.9.5 was quit at 11:07:09 AM and 0.10.0 was started a second later, with Music playing. The first diagnostics said the same. macOS's log has the per-app access as allowed at 11:07:13 AM, and no `AUTHREQ_PROMPTING` line from the quit on.
- What `config show` gives was the same before and after each, but for the two settings 0.10.0 no longer has.

What this adds. The access came through a second change of the signature, which 0.9.4's notes had said not to expect. It fits the reading that the record naming Music carries the access: since that record was made it has come through two updates that changed the signature and eight that did not. Whether the panel reader reads Music's panel with these three was not looked at. A MacBook Air with macOS 27.3.1 kept its access through the last two of these updates, from a standard account.

**Seen on Dec 23, 2026, on a second Mac: macOS 27.3.1 puts no question.** A MacBook Air (`Mac16,12`) running macOS 27.3.1 (26C91), from a standard account. At 5:12 PM `tccutil reset All org.ratecue.RateCue` removed what macOS held for RateCue, and a build of `main` signed with a Developer ID replaced 0.9.3. It reported `Accessibility access: not enabled`, with automatic panel reading on. Trial builds of the same source then asked macOS in each way found, and none of that asking was kept.

- **Request Access** showed nothing, and the listener did not find RateCue in the list of **System & App Protection Override**.
- `AXIsProcessTrustedWithOptions` with the prompt option returned false and brought up no window in each form: with no application named; with Music named under `kAXTrustedCheckOptionTargetBundleIdentifier`, an option the macOS 27.3 SDK adds, as one identifier and as a list; in the background as RateCue started; with RateCue in front and a window of its own as the key window, at 5:42 PM; and with the pane of System Settings open, at 5:44 PM. The windows on screen were listed with `CGWindowListCopyWindowInfo` before and after. The only new one was the trial's own.
- A message to Music's interface without the access, sent by a trial at 5:28 PM, was answered with `kAXErrorAPIDisabled` (`-25211`). No window followed it.
- Xcode 27.3 lists no `Info.plist` key and no entitlement for this access. The agent that would show the question, `universalAccessAuthWarn`, has the name `com.apple.developer.assistive-technology` in its program text, beside the `notEntitled` it logged on Dec 14. Xcode's lists do not have that entitlement. By its name it is for assistive software, which RateCue is not.
- macOS keeps a list of the apps that asked: `defaults read com.apple.universalaccess axAuthWarnRecentlyDeniedApplications`. It held one entry, with RateCue's identifier, `RateCue.app`, its path, `kTCCServiceAccessibility` and a time, `lastDeniedAt`. The time moved when a newly started RateCue first called `AXIsProcessTrusted()`: at 6:02:22 PM, and after another start at 7:09:48 PM. On that second start it was read 6 seconds after the launch and before the call, and had not moved. It did not move at a later call by the same process, 65 minutes after its first. It did not move when the running RateCue asked with the prompt option, with Music named at 7:10:02 PM and with no application named at 7:10:22 PM.
- The privacy pane of System Settings has text for a section of its add menu named **Recently Requested**, and a log line for adding "a recently denied app". Not seen on screen: that menu, or RateCue in it.
- A trial's **Open System Settings** was used at 5:59 PM with the address `x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AccessibilityApps`, and the listener found System Settings at the Accessibility list, which does not hold RateCue. With `?Privacy_Accessibility`, sent from a terminal at 6:03 PM, the listener found it at **System & App Protection Override**.

What this adds. On macOS 27.3.1 RateCue cannot have macOS ask, with or without an earlier entry, and cannot give itself the access. What is left to it is to say that the access is missing, to open the pane, to list the steps, and to notice the access when it comes. It does those from 0.9.4: see **What RateCue says**. The access was not given on that Mac on that day, so the steps in System Settings and the alert that reports the access have been read in the source and in the tests, and not seen there.

**What has been checked, and what has not.** That one grant, those updates and that one question, on that Mac. One panel read has been seen on macOS 27.3, with the access reported as allowed. 0.8.4 made it, and none has been seen with 0.8.5, 0.9.0, 0.9.1, 0.9.2 or 0.9.3. Not yet seen: a read after **Allow Until Tomorrow** alone; what follows **Not Now**; and the question on a later day. **Request Access** on macOS 27.3 with no earlier entry for RateCue was tried on Dec 23 on a second Mac, and macOS showed nothing. Not seen either: **Override System Protections**. The records of the per-app system are in the log subsystem `com.apple.accessibility.per-app-access`, and on that Mac they begin after the update: the same agent took a request at 11:17 AM, on 27.2.1, and wrote none.

**What RateCue says.** `MusicFormatPanel.accessibilityGuidance(for:)` takes the macOS version and gives the text shown in the **Accessibility Access…** alert, in the manual panel check, and in the error of `probe-format`. From macOS 27.3 it names **System & App Protection Override** and the steps: remove RateCue if it is listed, add it, **Choose Apps**, add Music. Before 27.3 it names **Device Control and Data Access** or **Accessibility**, as it did. The alert says that macOS may show nothing after **Request Access**, and that the access is then given in System Settings. Through 0.9.3 **Request Access** was all the alert offered, and RateCue did not open System Settings. A test holds both texts.

From 0.9.4, where `MusicFormatPanel.givesAccessInSettingsOnly` is true, which is macOS 27.3 and later, `showAccessibilityAccess()` shows another alert, **RateCue needs access to Music's interface**, with the steps of `MusicFormatPanel.accessSteps(for:)` and the button **Open System Settings**. The button opens `MusicFormatPanel.accessSettingsURL` and starts `watchForMusicAccess()`. That calls `AXIsProcessTrusted()` every 2 seconds for 10 minutes. When the answer turns true it writes `macOS now lets RateCue use Music's interface.` to the session log and shows **RateCue has access to Music's interface**. RateCue does not ask macOS there: on Dec 23 the asking brought up nothing and changed nothing. While automatic panel reading is on and `AXIsProcessTrusted()` is false, the menu has `MusicFormatPanel.accessMissingMenuTitle`, and that line opens the same alert. Before macOS 27.3 the alert and **Request Access** are as they were. A test holds the address, the steps for each macOS and the menu line. The alert was shown by a trial build on Dec 23 and its button was used once, with an address that was then corrected. The watch has not been seen to end in access.

**When macOS withholds a read.** Added in 0.8.5. `inspect(pid:)` sends Music nothing unless `AXIsProcessTrusted()` is true, so `kAXErrorAPIDisabled` (`-25211`) in answer to a message is macOS refusing that message, and not a missing permission. `attributeFailure(_:status:)` marks it. Both inspections then return `MusicFormatPanel.Result.accessWithheld` where they returned `.unavailable`, and the automatic reader throws `AutomaticError.accessWithheld` wherever it meets one: at its first look, after it pressed the badge, at the press or the dismissal itself (`actionFailure(_:)`), and while it confirms that the panel closed. A refusal is not tried again within a read. Between reads the delays are what they were, 2 s doubling to 60 s. On Dec 15 macOS showed one alert for five requests, so the retries do not multiply the question, and the first read after the answer is how RateCue learns of it.

The text takes the macOS version, as the guidance does:

- From 27.3, the one-line form is `macOS has not let RateCue reach Music. It may be waiting for your answer to its question about RateCue and Music.` It goes to the session log, followed by `Next check in N s.`, and to the **Automatic depth** line under **Advanced Diagnostics**.
- The longer form, `accessWithheldGuidance(for:)`, names the question, **Allow Until Tomorrow**, and the change from **Ask First** to **Always**. **Read Open Music Lossless Panel…** and the error of `probe-format --fresh-panel` use it. `probe-format --panel` gives the panel status `accessWithheld`. Both are run from a terminal, and macOS counts their messages as the terminal's, so what it refuses there is the terminal.
- Before 27.3 macOS asks no question. The texts there name the error and the place in System Settings, and say to remove RateCue and add it again. No refusal has been seen on those versions.

The app keeps the time of the last refused read in `musicAccessWithheldAt`. `MusicFormatPanel.accessWithheld(afterReadEndingWith:)` decides what a finished read does to it. A read that got another answer from Music's interface clears it, whether the read succeeded or failed some other way. A read cut short by something else leaves it, since that can come before any answer: Music gone, the track changed, the read cancelled. While it is set and macOS reports RateCue as trusted:

- **Accessibility Access…** shows *macOS has not let RateCue reach Music*, with the longer text and the time of that read.
- The diagnostics line reads `Accessibility access: enabled, but macOS withheld the last panel read from Music (3:16:57 PM)`. The day is added when it is not today.
- `app diagnostics` has `"musicAccessWithheld": true`.

When it is not set, the alert that says access is enabled adds, from 27.3, that macOS may still ask before a panel read.

The alert and the diagnostics send Music nothing. A message from there could make macOS ask again, when the listener only asked what RateCue knows. So the state is as old as the last read. On Dec 15 the last refused read was at 3:16:57 PM, the question was answered at 3:17:52 PM, and the next panel read was at 3:22:07 PM. A build with this change would have said *withheld* for the four minutes between the answer and that read, with the time of the read it went by.

`ratecue_get_app_info` gave `accessibilityAccess` alone in 0.8.5 and 0.9.0, which is what macOS reports, and said nothing of a refused read. Since 0.9.1 it also gives `musicAccessWithheld`, the same value as `app diagnostics` has. It is null when the running app is older than 0.8.5 and does not say.

Not seen: any of this text in the app. On the Mac where macOS asked, Music has been at **Always** since 3:19 PM on Dec 15, and macOS refuses nothing there. 0.8.5 ran there from 4:16 PM that day until Dec 18, 0.9.0 until Dec 20, 0.9.1 until Dec 21, 0.9.2 until Dec 23, and 0.9.3 has since, with `musicAccessWithheld` false at each reading. The tests hold the classification, the reader's handling of a refusal at each step, and the texts for both sides of 27.3. Whether macOS gives `-25211` after **Not Now**, or on a later day before it asks again, is not known. The one-line text says *may be waiting* for that reason.

The reader ([`MusicFormatPanel.swift`](Sources/RateCuePlatform/MusicFormatPanel.swift)) walks Music's Accessibility tree for the button identified as `Music.nowPlaying.audioBadge`, presses it, and reads the static text of the popover that opens. Each Accessibility message has a 0.35-second timeout.

## How a format is confirmed

There are two layers. A **confirmation** is what turns the reading green: Music's decoder report for the track, corroborated by the variant Music chose for the item and by the rate its scripting interface gives. The **bit-depth model** is what produces an amber estimate when that corroboration is missing. The meanings of the colors are in the README's [What the display means](README.md#what-the-display-means).

### The cross-check

The cross-check is what earns the green. Stream selection and rendering are separate parts of Music, and each logs the format on its own. In two days of collected records (macOS 27.2), the variant chosen at buffering matched the format the decoder then reported for all 346 items that had both. The ALAC codec's own description of the stream was logged alongside 173 of them and included the same format each time. A lossy report was never preceded by a lossless variant. Music logs no record naming the variant at buffering for about one item in six; the variant it logged when it queued the item then stands in, and it agreed with the report on all 69 such items. Those are observations on one Mac and one listener's catalog. A track for which RateCue saw neither record stays amber.

**When the cross-check fails.** The first item for which the two records disagreed was seen on Dec 4, 2026. Music selected the variant labelled `audio-alac-stereo-44100-16`, and the decoder reported 44.1 kHz / 32-bit. Its bit rate says the label is the one that is wrong. Apple's published ALAC encoder compresses the top 16 bits of a sample and writes the rest as they are: one byte for a 24-bit stream, two for a 32-bit one ([`ALACEncoder.cpp`](https://github.com/macosforge/alac/blob/master/codec/ALACEncoder.cpp), `bytesShifted`). At 44.1 kHz stereo each such byte costs 705,600 bits per second. Against the average bit rates Music logged on this Mac from Nov 27 to Dec 4, 2026:

| Stream | Streams | Predicted, bits per second | Logged |
| --- | --- | --- | --- |
| Labelled 44.1 kHz / 16-bit | 539 | — | 897,603 (median) |
| Labelled 44.1 kHz / 24-bit | 115 | 1,603,203 | 1,600,878 (median) |
| That item, as 32-bit | 1 | 2,308,803 | 2,307,880 |

So the stream holds 32 bits a sample. Whether the low 16 hold music, noise or zeros cannot be told from a bit rate, because they are stored as they are in every case. Of 1,330 decoder reports with a depth, 867 were 16-bit, 459 were 24-bit, and 4 were 32-bit, all four for that item.

A second such stream was seen on Dec 8, 2026. At 7:03:31 PM Music selected a variant labelled `audio-alac-stereo-44100-16` with an average bit rate of 2,332,229 bits per second, and when the item began at 7:07:23 PM the decoder reported 44.1 kHz / 32-bit. The ten other streams labelled 44.1 kHz / 16-bit that evening had a median of 937,476, and the ten labelled 44.1 kHz / 24-bit a median of 1,710,256. Its bit rate is not that of the Dec 4 item, so it is another stream. Whether it is another track is not known: Music's tag for an item means nothing after Music is started again.

What RateCue did with it, from the session log and `menu-status`:

| Time | What happened |
| --- | --- |
| 7:03:31 PM | The label was read. No write was made ahead of the track, because the device was already at 44.1 kHz / 16-bit. |
| 7:07:23 PM | The decoder's report. The menu read `≈44.1 kHz / 32-bit`, `decoderReported`, and **MIDI Setup Switcher** began a write to 32-bit from the report. |
| 7:07:24 PM | The device was at 44.1 kHz / 32-bit. |
| 7:07:58 PM | The automatic read of Music's Lossless panel gave 16-bit, as the label does. The bit-depth model put 16-bit at 90%. The display stayed on the decoder's report, and the switcher logged `Switch deadline passed for 44.1 kHz / 16-bit; late evidence was not applied`. |

The evidence line read `decoder 44100 Hz / 32-bit at 7:07:23 PM; shown as an estimate: the stream's label says 44.1 kHz / 16-bit`. The label had been read by the running app, not kept from an earlier run.

Music reported the same track three more times that evening, and twice the device was written a second time. These rows are from the `menu-status` snapshots the StreamWatch collector saved. The session log of that run was not kept: the app was restarted at 7:17:39 PM.

| Time | Decoder report | Device |
| --- | --- | --- |
| 7:14:15 PM | 32-bit, on a resume | 32-bit |
| 7:15:43 PM | 32-bit, reported again at 7:15:42 PM | 32-bit, `Device set to 44.1 kHz / 32-bit.` |
| 7:15:45 PM | The same | 16-bit, `Device set to 44.1 kHz / 16-bit.`, in the first snapshot to hold the panel's reading |
| 7:17:10 PM | 32-bit, for a new item after a step back, reported at 7:17:09 PM | 32-bit |
| 7:17:22 PM | The same | 16-bit, again in the first snapshot to hold the panel's reading |

The menu read `≈44.1 kHz / 32-bit` throughout. At 7:15:45 PM the panel's reading came inside the four seconds in which a panel candidate may write, and the switcher wrote it: a second write two seconds into the track, to the depth the label gives. At 7:07:58 PM the reading had come too late to write. That was a fault. On the display the decoder's report outranks a panel snapshot, and since 0.7.0 the device follows the same order: **a panel reading that disagrees with the decoder's report for the track does not move the device**. The session log then has `MIDI Setup Switcher: Music's panel reads 44.1 kHz / 16-bit; the device follows the decoder's report of 44.1 kHz / 32-bit.` The rule is `maySwitch(to:decoderReport:)` in [`MIDISetupSwitcher.swift`](Sources/RateCuePlatform/MIDISetupSwitcher.swift), and it is tested.

It was seen in the running app the same evening, when the track was started over with the changed build:

| Time | What happened |
| --- | --- |
| 7:25:36 PM | The decoder's report, 44.1 kHz / 32-bit. |
| 7:25:37 PM | The switcher wrote 32-bit from the report: `Device set to 44.1 kHz / 32-bit.` |
| 7:25:39 PM | The panel's reading, 16-bit, three seconds into the track and so inside its four. The session log had the line above, and no write followed. |
| 7:26:04 PM | The device was still at 44.1 kHz / 32-bit, and the menu read `≈44.1 kHz / 32-bit`. |

The rule for a disagreement is that **the best information is shown as an estimate**. Nothing is confirmed, and nothing known is left out:

- A report the label does not back is never green. That is unchanged.
- A 16- or 24-bit report goes to the bit-depth model below as direct evidence, and is shown in amber as the model's estimate. That is unchanged too.
- A report at a depth the model does not weigh, such as 32-bit, or of a rendition that is not lossless, is shown from the report itself: `≈44.1 kHz / 32-bit`, with the certainty **Music's decoder report, unconfirmed** (`decoderReported` in `menu-status`). Until this change the depth was left out, and the menu read `≈44.1 kHz / —`. The code is `UnconfirmedDecoderReport` in [`FormatDisplay.swift`](Sources/RateCuePlatform/FormatDisplay.swift).
- It ranks below a confirmed format and above a panel snapshot and the model's estimate. Music's track rate must agree with it, as for a confirmation.
- The decoder evidence line in **Copy Diagnostics** and `menu-status` gives both cues: `decoder 44100 Hz / 32-bit at 2:01:00 PM; shown as an estimate: the stream's label says 44.1 kHz / 16-bit`. When no label was seen it says so.

**MIDI Setup Switcher** acts on the decoder's report whether or not the label backs it, as before, so the device was and is set to 32-bit for that item where the device offers it. A panel reading that says otherwise does not set it back.

One kind of disagreement still leaves the depth out: when accepted evidence inside the bit-depth model points both ways, 16-bit and 24-bit, the model publishes no candidate. See [The bit-depth model](#the-bit-depth-model).

### The bit-depth model

Under the green there is still the correlated bit-depth model, which you see when a reading is amber. It starts from provisional, uncalibrated rate-conditioned priors (44.1 kHz: 70% 16-bit / 30% 24-bit; 88.2/96/176.4 kHz: 30% / 70%; 192 kHz: 5% / 95%; otherwise 50% / 50%), then updates the candidate probabilities with bounded evidence likelihood weights. Music panel and Music log/decoder observations share one independence family, so only the strongest non-conflicting weight from that family is multiplied; duplicate influences remain visible with zero log-odds effect. Accepted observations persist only within the unchanged playback context. A candidate is published only when accepted evidence exists, its posterior is at least 90%, and no conflict exists. These model outputs are not calibrated confidence claims.

In code this is `BitDepthCorrelationEngine` in [`Policy.swift`](Sources/RateCuePolicy/Policy.swift), model version 2:

- **Two candidates.** The model decides between 16-bit and 24-bit, in log-odds.
- **Strengths are likelihood ratios.** An observation is weak (2), moderate (4), strong (9) or direct (36), and that number multiplies the odds for its candidate. A decoder report attributed to the track is direct. A panel reading is moderate.
- **Independence families.** The panel, the log and the decoder are one family, `music`, because they are all Music's account. A local file's header is another. Only the strongest observation in a family moves the odds, and when the strongest ones in a family disagree, the family contributes nothing. The others stay in the output with an effect of zero.
- **Lifetime.** An observation counts for 2 seconds unless it is marked as persisting for its context, which is the playback epoch, the track and the route. The engine holds at most 16.
- **Publication.** A candidate is published at a posterior of 0.9 or more, with evidence present and no observation for the other candidate.

A worked example at 44.1 kHz, where the prior is 70% 16-bit. A 24-bit decoder report multiplies the odds for 24-bit by 36: 30:70 becomes 1080:70, a posterior of 93.9%, and 24-bit is published. A 24-bit panel reading on its own multiplies them by 4: 120:70, or 63.2%, and nothing is published.

<p align="center">
  <img src="Branding/RateCue-Advanced-Diagnostics.png" alt="The Advanced Diagnostics menu of RateCue 0.11.6 for a 96 kHz / 24-bit track. It lists a depth prior of 16-bit 30% / 24-bit 70%, a rate-prior influence with log-odds +0.847, a decoder-log influence with likelihood ratio 36 and log-odds +3.584, and a result of 16-bit 1% / 24-bit 99%. Below are the device's bit depths, the processor time and memory that RateCue takes, and commands for the logs and the diagnostics." width="629">
</p>

**Advanced Diagnostics** shows the same arithmetic for the track that is playing. In this capture of a 96 kHz / 24-bit track, taken with 0.11.6, the rate prior contributes log-odds of +0.847 for 24-bit, which is ln(70/30), and the decoder report contributes +3.584, which is ln 36. Their sum, 4.431, is a 24-bit probability of 98.8%, shown as 16-bit 1% / 24-bit 99%.

`menu-status` prints the prior, each contribution and the unrounded posterior, so any reading can be recomputed by hand. The [specification](SPECIFICATION.md#4-confidence-model) has the rules the model must keep.

### A track Music does not stream

Not every track is a stream. Music played a file the listener had uploaded, and later one the listener had bought, outside its streaming player, and logged none of the three records for either. RateCue is left with the track rate from Music's scripting interface. A matched file may be played the same way; that was not checked.

**Observed on Dec 5, 2026.** A track that began at 10:45:52 AM read `≈44.1 kHz / —`, **Music-reported rate, unverified**. Music gave it as class `shared track`, kind `AAC audio file`, cloud status `uploaded`, 256 kbps. In the log, the item before it stopped at 10:45:52 (`fpfs_StopPlayingItem`) and the item after it was created at 10:45:53 (`fpfs_CreatePlaybackItem`), and no item was logged for the track itself. Catalog streams come as `shared track` too, so the class does not tell the two apart. The kind does:

| Cloud status | Kind, as Music gave it on this Mac |
| --- | --- |
| Subscription (the Apple Music catalog) | `Apple Music AAC audio file` |
| Uploaded | `AAC audio file` |
| Purchased | `Purchased AAC audio file` |
| Unknown | `AAC audio file` |

The rule is the one for disagreeing cues: **the best information is shown as an estimate**, and a field is not left blank when a cue gives it a value. So such a track now reads `≈44.1 kHz / lossy`, with the certainty **Music's track rate and file kind, unverified** (`trackKind` in `menu-status`).

- **What a kind is taken to mean** (`TrackKind` in [`TrackKind.swift`](Sources/RateCuePlatform/TrackKind.swift)). A kind that names AAC or MP3 is lossy. One that names Apple Lossless, AIFF or WAV is lossless, and gives no bit depth, so the depth stays `—`. A catalog item reads `Apple Music AAC audio file` whichever stream Music chooses for it, lossless ones included, so that kind says nothing and is not used. The text is in the language Music runs in; the codec names are what is matched, and they were checked in English only.
- **When it is read.** Once for a track, after the search for a decoder report has ended without one and only while the display would otherwise show the rate alone. It costs three Apple Events: the persistent ID, the kind, and the persistent ID again. A stream has its report within about a second of starting, so the kind is not read for one.
- **Where it ranks.** Below everything else: a confirmed format, an unconfirmed decoder report, a panel snapshot and the model's estimate all outrank it. If Music streams a track of such a kind after all and logs a decoder report, the report is what is shown.
- **Where it shows.** The session log has one line, `Track kind: AAC audio file; shown as lossy, an estimate from Music's description of the file`. **Copy Diagnostics** has the same as **Track kind**, and `menu-status` carries Music's own text, `AAC audio file`, as `trackKind`. `probe-format` prints the kind for any playing track.

**MIDI Setup Switcher** does not act on it. It acts on a decoder report or a fresh panel reading, and such a track has neither, so the device stays at the format of the track before. What the switcher does at the end of such a track, for the track that follows, is in [The end of a track the file player plays](#the-end-of-a-track-the-file-player-plays).

**What has been checked, and what has not.** The kinds in the table were read from Music on Dec 5, 2026, and `probe-format` from this build printed `Apple Music AAC audio file` for a catalog track that was playing. The classification, the display and its rank are tested ([`TrackKindTests.swift`](Tests/RateCueTests/TrackKindTests.swift)). A matched file and an MP3 were not in the library to read.

**Seen in the app on Dec 5, 2026**, with the build of `fb8059d`, for a bought file. A track of kind `Purchased AAC audio file` was playing and read `≈44.1 kHz / —`. Music's log had no item for it: the item before it stopped at 11:00:49.6 AM, and the next item, created at 11:00:50.9, began to play at 11:05:20.6. RateCue was started at 11:04:22 with that track playing. At 11:04:54, when its search of the log had ended without a report, it read the kind, logged `Track kind: Purchased AAC audio file; shown as lossy, an estimate from Music's description of the file`, and showed `≈44.1 kHz / lossy`, `trackKind` in `menu-status`. The next track, a catalog stream, was confirmed at `44.1 kHz / 16-bit` at 11:05:35. Not yet seen: an uploaded file with this build, and how soon the kind is read for a track that begins while RateCue is running.

### A catalog track Music plays as a file

Music does not stream every catalog track either. **Observed on Dec 6, 2026**, with 0.5.0 on macOS 27.2.1. A catalog track began at 5:55:03 PM and read `— / —`, **Unknown source format**, for its whole length. Music gave it as class `URL track`, with no sample rate, no bit rate, no kind and no location. So there was no track rate to show, and the kind was not read: it is read only for a track that is shown from its rate. The track before it and the one queued after it were lossless streams and read as usual.

Music played it with its file player, so none of the three records above was logged for it. The file player logs records of its own, at the default level and in public fields:

| Record | Recognized by | What is extracted |
| --- | --- | --- |
| Audio queue | `Creating AudioQueue with format` | The label of a render pipeline, written `RP/XX.NN`, the codec's four-character code, and `sampleRate:N`. Music logs one for every item of either player. It names no item. |
| File player pipeline | `itemfig_createRenderTriplesForAudio` | The lifecycle tag, and the label of the audio render pipeline made for the item. |
| File player report | `itemfig_ReportAudioPlaybackThroughFigLog` | The lifecycle tag and `[AudioFormat xxxx]`. Unlike the streaming player's report it has no `[SampleRate N] [BitDepth N]`. |

The three, as Music logged them for that track, with pointers shortened:

```
17:55:02.725  <<<< FAQ >>>> subaq_buildCAAudioQueue: [0x…:0x…] RP/NC.01 Creating AudioQueue with format:'paac', framesPerPacket:1024, sampleRate:44100, releasePlayResourceForFormatChange:0 …
17:55:02.736  <<<< FigFilePlayer >>>> itemfig_createRenderTriplesForAudio: <0x766c511400|I/IHY.01> created new audio render pipeline 0x… RP/NC.01
17:55:03.285  <<<< FigFilePlayer >>>> itemfig_ReportAudioPlaybackThroughFigLog: [QE Critical][0x…|P/NC]: <0x766c511400|I/IHY.01>: [AudioFormat paac] [AudioChannels 2] …
```

So such a track now reads `≈44.1 kHz / lossy`, with the certainty **Music's file player report, unverified** (`filePlayer` in `menu-status`).

- **How the three are joined** (`FilePlayerTracker` in [`FilePlayerReport.swift`](Sources/RateCuePlatform/FilePlayerReport.swift)). The report names the item and the codec. The pipeline record names the same item and a pipeline. The audio queue with that pipeline's label, logged within a second of the pipeline record, gives the rate, and it is taken only if it names the codec the item reported. Music uses a label again over time: the streaming player had an `RP/NC.01` of its own hours earlier. That is why the queue has to be close to the pipeline record. With any of the three missing there is no rate, and nothing is shown.
- **How it is tied to the track.** By time, as a decoder report is: the report lies within 3 seconds of the estimated start of the track. Failing that, a report logged up to 15 seconds before that start is taken, because the file player reports an item ahead when it follows another of its own: see [The end of a track the file player plays](#the-end-of-a-track-the-file-player-plays). Once recorded as the track's it stays so through a pause, a seek and a restart. Two reports too close to tell apart that differ in format are withheld.
- **What a code is taken to mean** (`AudioCodecCode`). `paac`, `qaac`, `aac`, `aach`, `aacp` and `.mp3` are lossy. `alac`, `qlac`, `lpcm` and `flac` are lossless, and the report gives no bit depth, so the depth stays `—`. Any other code shows the rate alone. Only `paac` has been seen in a file player report. `qaac` and `qlac` are the streaming player's codes, and its reports of Dec 6 bear them out: no depth for the 3 `qaac` items, 16 or 24 bits for the 75 `qlac` items. The rest are Core Audio's codes for the same codecs.
- **When it is used.** Only when Music's scripting interface gives no rate for the track. A file with a rate is shown as before, from its rate and its kind. A qualified local file and a panel snapshot outrank it.
- **When RateCue starts in the middle of such a track**, or the stream drops the report, the log is read once, 3 seconds into the track, for 30 seconds either side of the estimated start.
- **Where it shows.** The session log has one line, `File player: paac at 44100 Hz; shown as lossy, an estimate from Music's file player report`. **Copy Diagnostics** has the same as **File player**, and its **Decoder evidence** line reads `None: Music plays this track with its file player, which logs no decoder report.` `menu-status` carries the code as `filePlayerCodec`, and `decoder-status` prints the most recent file player report as `latestFilePlayerReport`, with `scheduledEndSeconds` when the end scheduled for that item was read.

**MIDI Setup Switcher** takes no format from it. `FilePlayerTracker` is kept apart from `DecoderLifecycleTracker`, which is what the switcher reads for a format, and that tracker sets these records aside. The device stays at the format of the track before. One thing from the file player does reach the switcher: the end it scheduled for the item, which says when a write made ahead of the next track is due. That is the next section.

**The automatic panel read is not sent** for such a track when its report names a lossy code (`FilePlayerCue.rulesOutLosslessPanel`, used at the top of `scheduleAutomaticPanelRead` in [`RateCueApp+MusicPanel.swift`](Sources/RateCue/RateCueApp+MusicPanel.swift)). Music shows its Lossless panel for a lossless rendition, so there is none to open. The rule holds with or without the audio queue's rate, because it rests on the code alone. A read that began before the report arrived is cancelled. **Automatic depth**, under **Advanced Diagnostics** and in **Copy Diagnostics**, then reads `Not read: Music plays this track as a lossy file (paac), which has no Lossless panel.` A lossless code keeps the read, because the panel could give the bit depth the report lacks, and so does a code RateCue does not know. A panel snapshot already held for the track is left as it is.

What this replaces is in the session log of Dec 6, 2026. With `≈44.1 kHz / lossy` already on display, the reader tried again after 2, 4, 8, 16 and 32 seconds and then every 60 seconds while the track was current. Each attempt was refused, because Accessibility access was not enabled at the time. With access, an attempt on a track that has no Lossless badge presses nothing: it searches Music's window for the badge for up to 3 seconds and fails. That is read from `automaticRead` and has not been seen in the app.

The rule is tested ([`FilePlayerReportTests.swift`](Tests/RateCueTests/FilePlayerReportTests.swift)). Its use in the app is not: the app target has no tests. Not yet seen in the app: such a track playing with Accessibility access enabled and the automatic read switched on.

**What has been checked, and what has not.** The three records were captured from Music on Dec 6, 2026 for one track, and are in the tests as logged ([`FilePlayerReportTests.swift`](Tests/RateCueTests/FilePlayerReportTests.swift)). `decoder-status` from this build, run against Music's log that evening, printed that track's report as `paac`, lossy, 44,100 Hz. The parser, the join, the tie to a track, the display and its rank are tested.

**Seen in the app on Dec 6, 2026**, with this change built on `286199e`. RateCue was started at 6:25:35 PM with the same track playing again, 358 seconds in. It read `— / —` for five seconds. At 6:25:40, after its one read of the log, it logged `File player: paac at 44100 Hz; shown as lossy, an estimate from Music's file player report` and showed `≈44.1 kHz / lossy`, `filePlayer` in `menu-status`. The next track, a catalog stream, was confirmed at `44.1 kHz / 16-bit` at 6:25:48. The listener then stepped back to the track. It read `≈44.1 kHz / lossy` from 6:27:35, the moment it became current: RateCue still held the report recorded for the track on the play before, and Music's report for the new play was logged at 6:27:37. A seek at 6:32:09 left the display as it was. Music made a new pipeline and a new queue for each of the three plays that day, `RP/NC.01`, `RP/NC.02` and `RP/NC.03`.

Not yet seen: such a track played for the first time while RateCue is running, when only the stream delivers the report; a second such track straight after the first; and any code but `paac`. A file that has a rate, an uploaded one and bought ones, was seen in the file player's report on Dec 24, 2026, and so were two such files one after the other: the next section has them. What RateCue showed for those tracks was not recorded.

**Also in Music's log, and not used.** Music builds an audio queue for every item of its streaming player as well, and Core Audio's Apple Lossless decoder logs a line of its own when it is made: `ACAppleLosslessDecoder.cpp:681 (0x…) Input format: 2 ch, 88200 Hz, alac (0x00000003) from 24-bit source, 4096 frames/packet`. That is a statement of the rate and the bit depth from the decoder itself, apart from the stream's label and the player's report. Neither record names an item, and the streaming player's record of the pipeline it makes for an item, `fpfs_createAudioRenderChain`, logs the pipeline's name as a private field. So these could be tied to an item by time alone. Tried on the records of Dec 6, 2026, taking the latest queue of the same player before an item's first report: the queue's rate differed from the report's for 19 of the 76 streamed items that had one. Music builds a queue well ahead of a track change, and builds one again for the ending item when Music is paused for a device switch. These records are not read for a streamed track.

### The end of a track the file player plays

Music plays an uploaded or a bought file with its file player too. It gives a rate for such a track, so the track is shown from its rate and its kind, and the file player's report is not what the display rests on. The report is logged all the same, and one more of that player's records says where the track ends.

**Seen on Dec 24, 2026**, with 0.9.4 on a Mac mini with macOS 27.3.1, in Music's log. The file player played five items that morning. One was of kind `AAC audio file`, kept in the cloud library, and two were of kind `Purchased AAC audio file`: it reported each of those three as `paac`. With each report it logged the end it had scheduled for the item:

| Record | Recognized by | What is extracted |
| --- | --- | --- |
| File player's scheduled end | `bossScheduleReachedEndCallbackForTime` | The item's tag alone, written `I/XXX.NN`, and `endTime = N`, a position in the item in seconds. |

As Music logged it for one item, with the item's report between:

```
10:17:06.256  <<<< Boss >>>> bossScheduleReachedEndCallbackForTime: <0x7862f59000|I/DQV.01> called, endTime = nan
10:17:06.258  <<<< FigFilePlayer >>>> itemfig_ReportAudioPlaybackThroughFigLog: [QE Critical][0x…|P/AV]: <0x7860123200|I/DQV.01>: [AudioFormat paac] [AudioChannels 2] …
10:17:06.278  <<<< Boss >>>> bossScheduleReachedEndCallbackForRate: <0x7862f59000|I/DQV.01> endTime is duration 244.000
10:17:06.278  <<<< Boss >>>> bossScheduleReachedEndCallbackForTime: <0x7862f59000|I/DQV.01> called, endTime = 244.000
10:21:10.326  <<<< Boss >>>> bossScheduleReachedEndCallbackForTime: <0x7862f59000|I/DQV.01> called, endTime = nan
```

- **What is read.** The `…ForTime` record that gives a number. `endTime = nan` is no end: Music logs it before it gives the end, and when the item ends. The `…ForRate` record beside it gives the same time, and the predicate does not ask for it. An end of zero, or of more than a day, is ignored.
- **The item is named by its tag alone.** The address in the record, `0x7862f59000`, is not the one the file player's other records give the item, `0x7860123200`. So `FilePlayerTracker` joins the end to a report by the tag, `I/DQV.01`, and by time, because Music uses a tag again: the end has to be logged no more than 3 seconds before the item's first report, and before a later item with the same tag is reported. One end is held for a tag, the latest, since the file player schedules the end again after a seek. The tracker keeps 16.
- **The file player plays to the end it scheduled.** The five items, by Music's log:

  | Item | Reported | End scheduled | The file player went on to the next item | That is |
  | --- | --- | --- | --- | --- |
  | `I/CLJ.01` | 9:45:54.034 AM | 228.840 s, and again at 9:46:16.085 and 9:46:16.201 after a seek to 192.00 s | 9:46:53.115 | After a seek |
  | `I/PIJ.01` | 10:02:09.722 | 270.013 s | 10:06:39.808 | 270.086 s after the report |
  | `I/DQV.01` | 10:17:06.258 | 244.000 s | 10:21:10.323 | 244.065 s after the report |
  | `I/LPS.01` | 11:13:08.582 | 388.800 s | 11:19:37.458 | 388.876 s after the report |
  | `I/EVO.01` | 11:19:27.903 | 299.493 s | 11:24:36.954 | 299.496 s after `I/LPS.01` ended |

- **Music's `finish` for such a track is not always that end.** For `I/DQV.01` Music gave a duration and a `finish` of 242.200 s, 1.80 s short of it, and RateCue's session log said at the change that the track before was 2.05 s past its end. For `I/LPS.01` the session log said the track before had 3.01 s left, so `finish` lay about 3 s past the end. For two bought files earlier that morning `finish` was right to within 0.2 s.
- **Music buffers no streamed item while its file player plays.** A streamed item followed `I/DQV.01` and `I/EVO.01`. Music chose a stream for it 0.9 s after the report of the first and 0.8 s after the second began, with the selection record it logs for any item. It built that item's audio queue 0.09 and 0.12 s after the file player had gone on, logged the start of its buffering 0.27 and 0.45 s after, and its decoder report 0.32 and 0.50 s after. So `upcoming` in `DecoderLifecycleTracker` gave such an item as `queued` for the whole of the file track, and never as `prebuffered`.
- **One file after another is reported ahead.** `I/EVO.01` followed `I/LPS.01`. 9.58 s before the file player went on, it logged `playerfig_shouldBeginGaplessTransition: YES, because there is a next item`, and 20 ms later it reported `I/EVO.01` and scheduled its end, in the same millisecond. That item began to play 9.56 s after its report, and the records kept show no second report of it. Where a streamed item followed, the file player logged `NO, because there is no next item`, 11.90 and 10.18 s before it went on, and reported nothing ahead. The two `playerfig_shouldBeginGaplessTransition` records are not read.
- **So a report made ahead is taken as its track's** (`reportMadeAhead` in `FilePlayerTracker`). When no unclaimed report lies within 3 seconds of a track's estimated start, the newest unclaimed one logged up to 15 seconds before that start is taken. The newest, because a report made ahead for an item Music then did not go on to is older than the report of the item it played. A report made next after the track's own is not taken: it is of the item that follows, and it would otherwise be claimed by a track that is started again in its last seconds. Before this, the second of two such tracks had no report, and so no end. For a track Music gives no rate for it had no estimate either, which is how [A catalog track Music plays as a file](#a-catalog-track-music-plays-as-a-file) is shown. That case, two such tracks in a row, has not been seen.

What RateCue does with the end is under [MIDI Setup Switcher](#midi-setup-switcher), in **Switching ahead after a track the file player plays** and **Pausing Music while the device switches**.

**What has been checked, and what has not.** The records of `I/DQV.01`, `I/LPS.01` and `I/EVO.01` are in the tests as Music logged them ([`FilePlayerReportTests.swift`](Tests/RateCueTests/FilePlayerReportTests.swift)), and the reading, the join and the tie to a track are tested against them. All of it was read from Music's log after the fact. Not seen: the record delivered by RateCue's live stream or by the [log helper](#the-log-helper), which has to be installed again to ask for it; any of this in the running app; and a track that is paused and resumed, for which the end is the one scheduled before the pause unless Music schedules it again.

### A track Music plays as Dolby Atmos

**Seen in the app on Dec 10, 2026**, on a MacBook Air with macOS 27.2.1 playing through its own speakers. A track that has a Dolby Atmos mix read `48 kHz / lossy` in green. That was true and said too little: nothing told the listener which lossy stream it was, or why a track from a lossless catalog had no bit depth. Music's records for the item, as logged:

```
fpfs_ReportVariantSwitchStart: [0x7c44444000]: <0x7c3b94aa00> I/IST.01: (244): starting switch up from
    [<FigAlternate( 0):[0x0] [Pathway (null)] [Score 0.000]>] to [<FigAlternate( 3):[0x7c43ba2a80]
    [Peak/Avg 771234/770146] [AudioOnly] [AudioGroup audio-atmos-2768] [ec-3] [StableID …]>]
fpfs_StartTrackPlaying: [QE Critical][0x7c44444000|P/DN.2]: <0x7c3b94aa00|I/IST.01>: (244): playback switches; …
    Variant [<FigAlternate( 3):[0x7c43ba2a80] [Peak/Avg 771234/770146] [AudioOnly] [AudioGroup audio-atmos-2768] [ec-3] …>]
fpfs_ReportAudioPlaybackThroughFigLog: [QE Critical][0x7c44444000|P/DN.2]: <0x7c3b94aa00|I/IST.01>:
    [AudioFormat qc+3 is  decodable] [AudioChannels 16] [Spatialization Eligible yes]
    [Client permits multi: yes, stereo: no] [Spatialization yes] [StereoSpatialization no]
    [Rendition Multichannel] [SampleRate 48000] [BitDepth 0] [Immersive rendering no]
```

Three such items were logged in 18 minutes. Each had the selection and the report as above. Two had the buffering start; for the third Music named no stream when it buffered the item, as it does for about one item in six. In the same 22 minutes of the log, 25 reports of lossless items gave `qlac`, 2 channels and `[Rendition Lossless]`, and one report of an AAC item gave `qaac` and `[Rendition Stereo]`. An AAC selection was labelled `[AudioGroup audio-stereo-128] [mp4a.40.2]`. `ec-3` in the Dolby Atmos label is the name of Dolby Digital Plus, the codec Dolby Atmos music is delivered in.

So such a track now reads `48 kHz / Dolby Atmos`. The rules:

- **What says Dolby Atmos.** In a selection or a buffering start, a label written `AudioGroup audio-atmos-<digits>] [ec-3]`. In a report, the codec `qc+3` (`MusicDecoderEventParser.atmosCodec`) beside a bit depth that is not a lossless one. The parser sets `atmos` on the record it already makes for each, `queuedLossy`, `prebufferedLossy` or `reported`, so a Dolby Atmos stream is still a lossy one everywhere that asks only that. The report's channel count and its `Rendition` are not read. The rendition says how Music plays the stream on the output in use, and it has been seen for one output.
- **Both records, for the name in green.** `Evidence.dolbyAtmos` in [`DecoderLifecycle.swift`](Sources/RateCuePlatform/DecoderLifecycle.swift) is true for a corroborated report when the label says Dolby Atmos and the report's codec does. The cross-check itself is unchanged: a lossy label still corroborates a lossy report.
- **One record, and the two disagree: `lossy`.** A label that names another lossy stream under a `qc+3` report, or a Dolby Atmos label over a report with another codec, leaves the display as it was, `48 kHz / lossy` in green. **Decoder evidence** then ends `shown as lossy:` and says which record said what (`Evidence.dolbyAtmosDisagreement`). This is where an output that makes Music report another codec will show up.
- **The report alone, as an estimate.** A `qc+3` report whose label was not seen, or whose label is of a lossless stream, is not corroborated. It is shown from the report, as any such report is: `≈48 kHz / Dolby Atmos` in amber.
- **No bit depth, ever.** `DecoderConfirmation` and `UnconfirmedDecoderReport` drop the name from a report that has a depth, and `FormatOutput` refuses a snapshot that names Dolby Atmos without `lossy`.
- **The device.** The report has a rate and no depth, so `considerMIDISetupSwitch` is given no depth and `MIDISetupSwitcher.decide` manages the nominal rate alone. That path is the one every lossy report already took. Nothing is switched ahead of a Dolby Atmos track: its label has no rate, so `upcoming(now:)` is nil for it and the device is set when the track reports.
- **Up Next.** `nextSelection` in the tracker weighs a Dolby Atmos selection with the lossless ones, by the same rules, so the item Music selected last is the one given. `upcoming(now:)` gives a lossless variant and `upcomingDolbyAtmos(now:)` a Dolby Atmos stream, and at most one is not nil. The menu reads `Up Next: ≈Dolby Atmos (queued)` or `Dolby Atmos (buffered)`. Before this, a Dolby Atmos item queued behind a lossless one left the lossless one on show if it was still unplayed. Any other lossy selection names nothing to show, and it takes the place all the same: once Music has selected such a stream for an item last, nothing is given as next, and nothing is written ahead. Through 0.11.5 the item that had been next before it went on being given, as when a track that is not lossless is put next. In StreamWatch's records from Nov 28 to Dec 28, 2026, put through the tracker, that was so for 20 of the 2,555 items Music reported, 19 of them among the 53 that were not lossless: another item was held to be next, in another format. For those nothing is given now. For the others the answer is what it was.
- **Kept labels.** A Dolby Atmos selection is written to `stream-labels.json` with `"atmos": true`. A file an earlier build wrote has no mark, and a selection read back from it is lossy with no name.
- **The note.** While the display names Dolby Atmos, the menu has the line **Music Is Playing the Dolby Atmos Mix, Not Lossless…** (`DolbyAtmosNote` in [`FormatDisplay.swift`](Sources/RateCuePlatform/FormatDisplay.swift)). It says that Music plays this stream in place of the lossless one and that Music's own Dolby Atmos setting decides it. It is not a warning and has no `⚠`: the format shown is right.
- **Where else it shows.** `menu-status` carries `displayDolbyAtmos`, with `displayLossy` still true, and `upcomingDolbyAtmos`, `prebuffered` or `queued`, in place of `upcoming`. `ratecue_get_format` returns them as `dolbyAtmos` and `upcomingDolbyAtmos`. `decoder-status` has `dolbyAtmos` in `latestReport` and its own `upcomingDolbyAtmos`. **Copy Diagnostics** reads `Decoder evidence: decoder 48000 Hz, Dolby Atmos, at …`.

**What has been checked, and what has not.** The three records are in the tests as logged ([`DolbyAtmosTests.swift`](Tests/RateCueTests/DolbyAtmosTests.swift)), with the AAC item's records from the same session as the stream that must stay `lossy`. The tracker, the display, **Up Next**, the kept labels and the status fields are tested from those. Not checked, because no record of it has been captured: headphones, AirPods and any output other than a MacBook's own speakers, where Music may report another rendition or another codec; a Dolby Atmos track that was downloaded, which Music may play with its file player, whose codes are not read for this; a change between the lossless stream and the Dolby Atmos stream inside one track; and macOS versions other than 27.2.1. The note names Music's Dolby Atmos setting as earlier versions of Music had it. Music 1.7.2 on this Mac has the words `Dolby Atmos`, `Automatic`, `Off` and `Lossless Audio` in its own text; where the setting sits in its Settings window was not read. The display and `menu-status` were seen for a Dolby Atmos track on Dec 10, 2026, as [Two players](#two-players-the-next-item-reports-early) records. The menu line and its note were not looked at.

### Two players: the next item reports early

**Seen in the app on Dec 10, 2026**, on a MacBook Air with macOS 27.2.1. Tracks the listener started read green. Tracks that played on from the one before read `≈44.1 kHz / —`, with **Decoder evidence** `No rate-consistent decoder report for the current track.` Some tracks started by hand were amber too, and so was a Dolby Atmos track that was started over.

Music's records showed why. On this Mac Music runs two players, named `P/DN` and `P/DN.2` in its reports. One plays the current item. The other holds the item Music has prepared to play next, and Music logs that item's decoder report when it prepares it, not when it is heard:

```
17:18:53.268  play> cmd> skipNext command
17:18:53.392  I/FRH.02  selected   audio-alac-stereo-48000-24
17:18:53.841  I/FRH.02  report     P/DN     48000 / 24      the track skipped to
17:18:59.676  I/DDU.01  selected   audio-alac-stereo-44100-16
17:19:00.497  I/DDU.01  report     P/DN.2   44100 / 16      the next track, 6.7 s later
17:23:05      Music's scripting interface shows the next track. Music logs nothing.
17:23:10.462  I/GWU.01  selected   audio-alac-stereo-44100-16
17:23:11.121  I/GWU.01  report     P/DN     44100 / 16      the track after that
```

RateCue ties a report to a track by its time: an item reports as its track begins. Here the report came four minutes before the track, so nothing qualified. The log of that day, from 4:49 PM to 6:02 PM, has 92 decoder reports, every one on `P/DN` or `P/DN.2`:

- **A track started by hand**, with a skip, a step back to the track before, or a choice in Music's window. Its item reported as it began, and the next track's item reported on the other player 0.2 to 6.7 seconds later. That happened 24 times. When the second report came before RateCue had recorded the first as the track's, the two were too close to tell apart and, in different formats, both were withheld.
- **A track started over or resumed.** Both items reported again, the one playing first and the prepared one 17 to 53 ms later. That happened 15 times, one of them when Music changed the stream of the item playing in the middle of a track. Three more times the item playing reported again by itself.
- **A track that played on from the one before.** Music logged nothing as it began. The item of the track after it reported a few seconds in, by itself, on the player the track before had used. That happened 9 times. RateCue's own log gives the time of the track change for two of them: the report came about 6 seconds in for one and about 4 for the other. Later that evening one came about 2 seconds in, which is inside the 3 seconds RateCue allows around a track's start.

An item kept its player for as long as it existed. A track started by hand got a new item on the player of the item it replaced, even when Music already held an item prepared for that track.

The rules are in `DecoderLifecycleTracker.evidence` and `preparedItem` in [`DecoderLifecycle.swift`](Sources/RateCuePlatform/DecoderLifecycle.swift). The parser reads the player from each report and buffering start (`MusicDecoderEvent.player`), and each item keeps the one it reported on.

- **Only the two items that hold the players are weighed.** An item is gone once another item has reported on its player: Music replaced it. Several skips made one after another leave a row of such items, each of which reported within the tolerance of the track the skips end on.
- **The first of two.** Of the two that hold the players, when both qualify for a track, the one that reported first is the track's. The other is the item prepared behind it and is set aside.
- **A skip or a step back ends what was playing.** An item whose report is older than Music's latest such command is not taken for a track. Music then makes a new item, or reports the same one again as it starts it over. Music's scripting interface can show the track gone to before that item reports, and for that half second the item of the step before still holds the player.
- **A command that takes Music to another item leaves every item made before it.** A skip does, and so does a step back that Music's player logs, which goes to the item before. A step back that only its window logs starts the item playing over, and does not. An item that is started over before any look has recorded it is taken by the report that follows the command. Through 0.11.5 its first report counted, which is older than the command, and a step back in the first moments of the queue's first track left that track without a format. An item is as old as the first record RateCue holds of it, which is its selection. Music can still report such an item a moment after the command, as it lets go of what the step before had led to: at 6:24:12 PM it reported one 24 ms after the command. That item is not taken for a track, and one recorded as a track's gives way to the item that reports at the start. One exception comes from Music's own record. Music also logs commands it does not act on, and its buffering start says whether an item is to play: `desiredRate is 1.000000` for the item it starts, `desiredRate is 0.000000` for one it prepares behind it (`MusicDecoderEvent.plays`). The item Music has last started to play since the command is not left by it, whenever Music made it, and is the item the command led to (`itemStartedToPlay`). See [a wrong reading after a run of skips](#skips-traced). With one player that is no exception but the rule: see [One player](#one-player-a-skip-goes-to-the-item-already-made).
- **An item that reports once the track is under way, and is not answered, is the one prepared next.** The item playing is answered: within seconds of its report the other player's item reports too, a newly prepared one or the same one again. So an item that first reports more than 0.75 seconds after the estimated start is taken only when the other player's item has reported after it. This is what keeps the item Music prepares a few seconds into a track from being taken for that track.
- **The item a skip led to needs no answer.** Music counts a track's position from the command and can take most of a second to start the item. At 6:57:47 PM it reported the item 0.94 seconds after the skip, and the rule above held it back until Music's position had been set again, 1051 ms after RateCue first saw the track. The first item Music makes after the command that began a track is that track's, and is taken when it reports.
- **A skip to a track Music had prepared has that track's report already.** Music names an item `I/XXX.NN`. `XXX` is the item's place in the queue, and `NN` counts the items Music has made for that place. In the log of Dec 10, 2026, from 4:49 PM to 8:19 PM, 152 places had 280 items between them, every place began at `01`, and each further item was one higher. A place is one track: of the 76 places with two or more items that reported, 75 reported one format throughout, where two places taken at random reported the same format 54 times in 100. So when a skip leads to the track Music had prepared as `I/JBI.01`, the item Music makes is `I/JBI.02`, and what `I/JBI.01` reported is that track's stream. Music shows the track at the command. Over the 77 skips in that log it selected the new item's stream 0.01 to 0.53 seconds after the command, 0.16 in the middle case, and reported the item 0.19 to 0.76 seconds after selecting it, 0.30 in the middle case. RateCue showed an amber estimate until that report. Now the earlier item's report is given for the track from the moment Music selects a stream for the new item, when that stream is the one the report gives: the same rate and bit depth, or for a stream that is not lossless the same kind, lossy or Dolby Atmos (`earlierItemOfSameEntry`). The earlier item must have a label that backs its own report, as any confirmed item must, no track may have claimed it, and it must still hold one of Music's two players, which is what makes it the item Music has prepared. It is not recorded as the track's (`attributable` is false): the reading is worked out at each look until the new item reports, and the track is then that item's alone, as before. A prepared item goes on holding its player for some seconds after such a skip and reports again behind the item playing when the track is resumed, so an item recorded as the track's would have competed with the track's own.
- **That rule is for two players only.** With one player Music reports an item only as it plays, so nothing is reported ahead. And after going back there, Music makes an item for the track it left, which is next (the comment on `nextSelection` has this from the first Mac's records), so an item made after the command is not known to be for the track gone to, and an earlier report of its place could be of the wrong track. The rule therefore asks that two players have reported, and that the earlier item still holds its own. In the two-player log every one of the 107 commands that were followed by more than one new item had the first of them report first: 64 skips and 43 steps back.
- **The check on the selection decides one skip in 64.** That evening 132 commands led to a new item. For 64 of them an earlier item of the same place had reported, and 63 times the new item then reported the same format. The other was at 4:51:06 PM: Music had prepared the track as a lossy stream (`qaac`, 44.1 kHz), and the skip to it selected and reported the lossless one, 44.1 kHz / 16-bit. Its selection does not name the earlier report, so it waits for its own. For another 64 nothing of that place had reported, as in the second of two quick skips or a skip in a track's first seconds, before Music has prepared the next one. Those wait for the report as before, and four items were skipped past before they reported at all.
- **The pair marks a start.** A report that the other player's item follows within a quarter of a second is the first of such a pair. It qualifies its item at the estimated start of the track whether or not it is the item's first report, which is what a track started over needs.
- **A track keeps its item.** While the item recorded as the track's still holds its player, nothing that reports on the other player is taken in its place. A new item on its own player is the track played again, as before. An item recorded as the track's that Music has since replaced gives way to an item that reports at the start, wherever the two lie to the estimate of it.
- **A resume is that of the track that was resumed.** Music reports an item again as its track is resumed, and RateCue takes an item that reports near the resume for that track's. The next track can begin within moments of it, while Music still names the one before. So once the track's own item has reported near the resume, no other is taken for having done so (`ownAnswersResume`). Which of the two lies nearer does not tell them apart: the resume is noted as a look comes back, and is as late as that look was long. A track that was skipped to in the pause and moved along there reports near the resume too, and far from where its position has it begin. RateCue knows it by the looks in the pause (`pausedIn`). Up to 0.11.5 both could end with no format for the track. They were found with [the made-up device](#a-made-up-device) on Dec 28, 2026, and neither has been seen with the real Music.
- **A track for which nothing is left is given the item prepared for it.** Of the two items that held Music's players when the track began, that is the one no track has claimed, when a track has claimed the other and the prepared one reported after that one began. It is taken once Music's own position for the track reaches 0.75 seconds (`preparedItemSettleTime`), by the start that position gives and not by the first sight of the track, which can come before its audio. It is then recorded as the track's. Its format is timed from the start of the track, not from its report, so the switcher's deadline runs from when the format began to be heard.
- **When no track has claimed either item**, as after RateCue starts, the times decide. Two items that began to report within 8 seconds of each other (`preparedFollowTime`) began as a track started by hand and the item prepared behind it do, and the second is the prepared one. Otherwise RateCue must have seen the track before begin: the item playing had begun to report by then, and the prepared one began once that track was under way. Failing both, the item Music prepares next settles it. When one item, and only one, began to report between 0.75 and 45 seconds into this track (`preparedNextDelay`), on the player of the item that had been playing, and nothing answered it within 8 seconds (`preparedFollowTime`), then the track changed without a command and the other item is the one playing. An answer is the other player's item reporting a moment later, as it does behind a track started by hand. A report from it minutes later is the item playing reporting again, when the track is resumed or Music changes its stream, and does not count. That is what gives a format to the track playing when RateCue starts. The seconds are counted by Music's own position for the track, which starts when the track begins to sound. Music mixes a track into the one before it and shows the new one only when the old one has ended. At 8:44:01 PM it showed a track that was already 5.21 seconds in, with the one before 4.78 seconds from its end, and it reported the item it prepared next 8.48 seconds after that: 13.69 seconds in. At 8:54:38 PM it showed one that was 13.03 seconds in, and reported the next item 7.35 seconds later: 20.38 seconds in. The limit was 12 seconds until then, from reports seen 2 to 7 seconds after Music showed a track, and is now about twice the longest seen.
- **A track started by hand is not given a prepared item by the two rules above.** Its own item reports as it starts, and until then the only report it can have is the one its own place in the queue already has, by the rule for a skip to a track Music had prepared. Nothing is taken by these two when Music logged a skip or a step back within the tolerance of the start, when Music has made an item since that has not reported yet, or when another item has reported on the prepared item's player since.
- **A track that followed the end of the one before is not waited for.** The two waits above are for a track started by hand: the 0.75 seconds give its own item time to report, and an item Music has made and not yet reported may be its own. Both also hold back a track that simply came next, when it begins as the one before ends and is not mixed into it. Music selects a stream for the item it prepares next once the old item has ended: 0.57 to 1.25 seconds after that end for 30 of the 32 tracks that followed one another on the evening of Dec 10, 2026, 0.75 in the middle case, which is about when the new track's position passes 0.75. It reported that item 0.98 to 5.52 seconds after selecting it, 1.46 in the middle case. So such a track had its format only when that report came. Music's records do not say how a track began, but RateCue's own look at Music does: it has where the track before stood. `TrackChangeTiming.followedTheEnd` is true when that track, by its last position carried to the look that first shows the next one, was within 0.25 seconds of its end or past it (`endTolerance`), and RateCue had seen it playing no more than a second before (`longestGap`, which allows for one look Music refused). Such a track was not cut short by another. For the one that follows it, `DecoderLifecycleTracker.preparedItemStart` gives a start to look from at the first sight, whatever the position, and `preparedItem` does not wait for an item Music first selected after that start (`PreparedItemContext.followedEnd`): that is the item it prepares next. An item selected in the three seconds before the start is waited for as before, since the queue may have been changed in the track's last moments, and a skip or a step back within the tolerance of the start still rules the prepared item out. The app keeps what it saw of the arrival in `trackArrival` until playback next changes in any way, a route change and a position set back to the start included.
- **The position Music gives with a new track can be the old track's.** Music can show a new track before it resets the position. The start `MusicPlaybackLogAnchor` keeps already allows for that: a track has not begun before the last look that showed another one playing or, since 0.11.6, paused. The look for the track's evidence did not: it took the position as the track's and placed the start by it, 198.61 seconds back in the change logged, where nothing had been prepared for it. `TrackChangeTiming.positionIsOfTrackBefore` is true when the position given with the first sight of a track is within half a second of where the track before had got to (`carriedPositionTolerance`) and is more than the time since the last look, which a track that began after that look cannot have reached. For that one look the track is taken to have given no position, and its start is the last moment the track before was seen playing.
- **Up Next** is the prepared item, with the format its decoder reported, as `(buffered)`. It is given while a track has claimed the item playing and the prepared one has reported since that one began. A skip or a step back makes a new item, which is next from its selection as before.
- **Switch Ahead is not used for a prepared item.** A write made ahead of a track is settled by the first decoder report of the item it was made for, and a prepared item reported long before. So with two players nothing is written ahead of such a track. What is written at its start depends on when Music shows it. The switcher's deadline for a decoder report is 2 seconds from when the format began, and the two changes of track that were timed on Dec 10, 2026 were shown by Music 2.5 and 6.8 seconds after the track began to sound, while the track before was still ending. A write would have been refused as too late for both. A track that begins as the one before ends is shown as it begins. By the rule for a track that followed the end, it has its format at that first sight, inside the 2 seconds, so the switcher can write at its start. For the one logged it could not have: that format came 6.2 seconds on. No such write has been made, since no DAC was connected. `Upcoming.reported` marks such an item, and `considerPredictiveSwitch` and `considerSkipSwitch` leave it alone.
- **The first read of the log** for a tracker now goes back 15 minutes (`DecoderLabelStore.maximumGap`) from the estimated start of the track, so that the tracker holds the items on both players. Reads after it cover 30 seconds on either side, as before.
- **Where it shows.** **Decoder evidence** ends `when Music prepared the item ahead of this track`, and the time before it is the time of the report. After a skip to a prepared track it reads that way for the fraction of a second until the new item reports, and then gives that report's time. Nothing in `menu-status` or the MCP tools changed: such a track is `decoderConfirmed` like any other, and a prepared item is an `upcoming` with stage `prebuffered`.

With one player, or with records that name no player, none of these rules applies and attribution is as it was, but for the rule about a command, which goes by the order in which Music made and started its items. Every earlier test passes unchanged, apart from the parser's records now carrying the player.

**Seen in the app after the change**, the same evening. RateCue was started at 6:01:34 PM during a track that had been started over at 5:55:40. It read `44.1 kHz / 16-bit` in green at once, from the pair of reports at 5:55:40, with `Up next: 44.1 kHz / 24-bit (buffered)`. At 6:01:55 the next track showed and the reading went to `44.1 kHz / 24-bit` in green, with **Decoder evidence** `decoder 44100 Hz / 24-bit at 5:55:40 PM, when Music prepared the item ahead of this track`. Music selected the item after it at 6:01:57.8 and reported it at 6:01:58.7, and **Up Next** read `44.1 kHz / 16-bit (buffered)` a second later. At 6:04:54 a skip started a 44.1 kHz / 24-bit track whose item reported at 6:04:54.889, and the item prepared behind it reported 160 ms later at 44.1 kHz / 16-bit. The reading was `44.1 kHz / 24-bit` in green within a second, with `Up next: 44.1 kHz / 16-bit (buffered)`. 

The first Dolby Atmos track played after the change showed a fault in it. The track was reached at 6:08:57 PM by four steps back in three seconds. Six items had reported within the tolerance of its start, four of them replaced on their own players before it, and the rule for the first of two took one of those four: **Decoder evidence** read `Decoder reports 44100 Hz; Music's track rate is 48000 Hz`, and the track stayed `≈48 kHz / —`. The rule that only the two holders are weighed was added then, with that sequence as a test. The same track, reached again at 6:11:03 by two steps back, read `48 kHz / Dolby Atmos` in green, with **Decoder evidence** `decoder 48000 Hz, Dolby Atmos, at 6:11:03 PM`, `Up next: 44.1 kHz / 16-bit (buffered)`, and `displayLossy` and `displayDolbyAtmos` both true in `menu-status`. Music's records for it: the Dolby Atmos item reported on `P/DN.2` at 6:11:03.721 and the item behind it on `P/DN` 139 ms later.

That reading came from Music's log read after a relaunch. Followed live, the fault was still there. At 6:14:28, after four more steps back in four seconds, RateCue again read `Decoder reports 44100 Hz; Music's track rate is 48000 Hz`. Music's scripting interface had shown the Dolby Atmos track about half a second before its item reported, and RateCue had taken the item of the step before, which still held the player then, and kept it. The rule about Music's latest command was added for the first half of that, and the rule that a replaced item gives way for the second. With them in place: at 6:18:17 the Dolby Atmos track ended and the track after it read `44.1 kHz / 16-bit` in green from the item prepared for it, and at 6:20:38 a step back to the Dolby Atmos track read `48 kHz / Dolby Atmos` in green, with **Decoder evidence** moving to the new item's report at 6:20:39 a second later. On that last step the track already had an item recorded from an earlier play, so the case that failed at 6:14, a track with none, has been run in the tests and not seen again in the app.

The track change at 6:18:17 also showed that Music can prepare the next item two seconds into a track. The rule about an item that is not answered was added for that, from the records of that change.

At 6:23:49 PM the listener made 14 skips in 13 seconds and, a little later, 14 steps back in 12, ending on a Dolby Atmos track. RateCue had been started two minutes before and held no record of the tracks skipped through. The reading was taken three times a second and held against Music's records. Each format shown agreed with the item Music reported for that step, two tracks that were on show for under a second had none, and the Dolby Atmos track read `48 kHz / Dolby Atmos` in green at 6:24:23. One reading was right by chance. At 6:24:12 the track gone to was tied to the item Music had selected for the step before, which reported 24 ms after the command; both were 44.1 kHz / 16-bit. The rule about items made before a command came from that.

**The rule for a skip to a prepared track, held against the log.** The 2,443 records of Music's player in the log of Dec 10, 2026, 4:49 PM to 8:19 PM, were put through the parser and the tracker in order, and the tracker was asked for the track's evidence after each record that followed one of the 132 skips and steps back to another item. It gave 63 readings ahead of the new item's report, every one after a skip and none after a step back, each from the item of the same place in the queue that still held Music's other player, 123 to 254 ms after the command and 164 in the middle case: 49 at 44.1 kHz / 16-bit, 7 at 44.1 kHz / 24-bit, 4 at 48 kHz / 24-bit and 3 Dolby Atmos. Every one was the format the new item then reported, 0.19 to 0.76 seconds later and 0.30 in the middle case. For the other 69 it gave nothing ahead of the item's own report. Fifty-eight of those items reported before the next command, the one skipped to at 4:51:06 PM among them, and 11 were left by a further command first, four of which never reported. After each of the 121 reports that came before a further command, the track's evidence was the new item's own. The replay had no track identities: it does not show the condition that no track has claimed the earlier item, which the tests cover, or how soon the running app looks.

**A launch that found no format.** RateCue was started at 8:42:48 PM during a track that had played on from one that had itself played on, and read `≈44.1 kHz / —` for 73 seconds, until the next track. Music's records were all there: the item playing had reported at 8:35:42 PM, and the item prepared next at 8:40:37.634 PM, which was 7.88 seconds after Music first showed the track. How far into the track Music's position was at that moment went with the process that saw it. The session log has it for the two tracks after: the figures in the rule above. Replayed from the log, a launch during either finds nothing with the limit at 12 seconds and finds the track's own item with it at 45, and both replays are tests. The launch at 8:42:48 PM is explained the same way if its track was more than 4.1 seconds in when Music showed it. That is inferred, not seen: the four tracks the session log has a figure for that evening were 1.21, 2.53, 5.21 and 13.03 seconds in. The read of the log at launch was not the cause: it is sent once, nothing cancels it while RateCue runs, and the status line it left says it was read.

**A launch after the item playing had reported again.** The archive built with that change was about to be installed at 9:04 PM when Music changed the stream of the track playing, from the lossy one it had prepared to lossless, and the item reported again at 9:04:00.567 PM. Replayed from the log, a launch after that found nothing: the rule took that report for an answer to the item prepared next, which had reported 4 minutes 47 seconds before it. A track that is paused and resumed reports the same way. An answer is now looked for only within 8 seconds. Replayed with that, a launch during each of the five tracks from 8:44 PM to 9:04 PM, by the start the session log gives for each, finds the track's own item, and for the last of them both before and after its stream changed. The records of that track are a test.

**A change of track that took six seconds.** The published 0.8.1 then ran from 9:13 PM to 11:38 PM with a recorder noting each change of its status file, and 32 tracks followed one another without a command: 25 at 44.1 kHz / 16-bit, two at 44.1 kHz / 24-bit, three Dolby Atmos and two lossy. Thirty-one were confirmed 79 to 134 ms after RateCue first saw them, 109 in the middle case. Each had been mixed into the track before: Music showed it 1.10 to 9.29 seconds in, with the one before still 0.61 to 4.90 seconds short of its end. The one at 9:56:25 PM took 6,196 ms, and its line in the session log reads `Track change seen: the track before was 0.15 s past its end; this one was 198.61 s in; 0.43 s since the last look.` The Dolby Atmos track before it had played out, and the position was that track's. Music's records: the item for the new track had been reported at 9:53:14.716 PM on `P/DN.2`, 4.5 seconds after Music showed the Dolby Atmos track. Music selected the item it prepares next at 9:56:25.945 PM, 0.48 seconds after RateCue first saw the track, and reported it at 9:56:31.463 PM on `P/DN`. It was slow to get the stream: at 9:56:30.688 PM it selected the stream labelled `audio-stereo-128` for the item playing, in place of the lossless one. RateCue's first look gave nothing because that position put the track's start more than three minutes back, and from the selection on the tracker held an item made since the start and not reported, which it waits for. The format showed 197 ms after that item's report.

The evening was replayed to be sure of that. Music's records from 15 minutes before the launch were put through the parser and the tracker in order, and for each track the app's looks were stepped 0.42 seconds apart from the first sight the recorder has, with the position counted on from the one in the session log, each look asking the tracker what `decoderEvidence` asks and recording the item as the app does. The replay has what the session log and the recorder kept, which is the first sight of each track to the millisecond and its position then. The position at the looks after the first is counted, not read, and how soon a record reaches the app is assumed, so it was run five ways: the 9:56:25 PM track 0.15 or 0.70 seconds in at its first sight, records reaching the app at once or 50 ms on, and that first sight coming one look late. With the rules of 0.8.1, four of the five give that track its item at the look after Music reported the next one, 6.0 to 6.4 seconds on, as the app did. The fifth gives it at the second look, 0.5 seconds on: with the track 0.70 seconds in and records 50 ms late, that look falls 10 ms before Music's selection of the next item reaches the tracker. With the two rules above, all five give it at the first look, the one with the late first sight among them, where the next item has already been selected. Every other track, and the track playing at launch, has the item the app showed, at the first look, in all ten runs: none of them came within 0.25 seconds of the end of the one before.

The same recorder has nine changes of stream that Music made inside five tracks that evening, to a lossy stream and back to the lossless one. RateCue showed seven of them 104 to 165 ms after Music's report, and two 548 and 553 ms after. Why those two were slower is not known: nothing in Music's records sets them apart.

**What has been checked, and what has not.** The records above are in the tests as logged ([`TwoPlayerTests.swift`](Tests/RateCueTests/TwoPlayerTests.swift)), and the rest of each rule is tested from events built to the times in the log. Not checked: a device being switched at such a track change, which needs a wired DAC and was not connected, and which the timing above says would not happen; an item Music prepares within 0.75 seconds of a track change, which would be taken for the track; a track chosen in Music's window, which logs no command, while RateCue has no item for it; a queue changed while an item is prepared; RateCue started during a track that was chosen in Music's window as the last of its queue and then moved forward in, where that track's own item, the only one to report since the start Music's position then gives, would pass for the item prepared next and the other of the two would be taken (the wider limit makes that 45 seconds of moving forward where it was 12); the rule for a track that followed the end of the one before, in the app: one such change was logged, and the rule has been run on its records and in the replay; a track started by hand in the last moments of another, which that rule takes for one that followed the end until the track's own item reports (`aTrackStartedByHandAsTheOneBeforeEndedGetsItsOwnItemOnceThatReports` has what the tracker then does, built and not logged), and for which **MIDI Setup Switcher**, when it is on, would write the device from the prepared track's format and then refuse the right one as too late, when that comes more than 2 seconds after the track's own item reported; a change in which Music sets the position back before it shows the next track, where RateCue sees the old track near its start and not at its end, so that the next one is waited for as before; and what makes Music run two players. The setting is not known. Music's preferences on this Mac held `AutoMixFullSheetShown`, and nothing that says which transition it uses. The track playing when RateCue starts was an estimate in 0.8.0 when it played on from a track that had itself played on. It is given its item once Music has prepared the next one, a few seconds in, and stays an estimate if RateCue starts and Music prepares nothing: at the end of a queue, for one. So is the track after it when the first read does not reach the report of the item playing, which is more than 15 minutes back for a long track.

### One player: a skip goes to the item already made

**Heard on Dec 27, 2026**, on a Mac mini with macOS 27.3.1 and Music 1.7.3, with RateCue 0.11.2: two breaks in the music, 4 and 10 seconds after a skip. Both were the device changing format, with 0.70 seconds of silence each by Core Audio's log. One change would have done.

```
00:57:16.167  I/LGU.01  selected   audio-alac-stereo-96000-24     the next track
03:43:01.522  I/LGU.01  selected   audio-alac-stereo-48000-24     chosen again, while Music is paused
12:00:31.627  I/PFB.01  report     P/AU     44100 / 16            the music goes on
12:00:34.984  play> mpc> cmd> skipNext
12:00:35.440  I/LGU.01  ordered rendering
12:00:35.479  I/LGU.01  report     P/AU     48000 / 24
12:00:36.256  I/FEX.01  selected   audio-stereo-256               the track after it
12:00:38.566  the device goes to 48 kHz, by Music's panel
12:00:41.438  I/LGU.01  selected   audio-alac-stereo-96000-24
12:00:44.801  the device goes to 96 kHz, by Music's panel
12:00:48.685  I/LGU.01  report     P/AU     96000 / 24
```

On this Mac Music runs one player, as it has in each of its 20 runs since Nov 27, 2026. It makes the item for the next track about a second into the one playing, and a skip goes to that item, which is older than the command. RateCue holds that a command leaves every item made before it, unless Music has started the item to play since, by a record that reads `desiredRate is 1.000000`. For `I/LGU.01` Music logged no such record. So its report was given to no track, and the device followed the panel, seconds later and once for each stream.

Music leaves that record out now and then. By StreamWatch's record of that Mac from Nov 27 to Dec 27, 2026, for the 2,391 items Music reported:

| Record before the item's first report | Items |
| --- | --- |
| `ordered rendering` | 2,376 |
| `playback switches` with `desiredRate` 1 | 2,180 |
| `playback switches` with `desiredRate` 0, and never 1 | 45 |
| No `playback switches` | 166 |

The rules are in `DecoderLifecycleTracker` (`itemStartedToPlay`, `itemBuffered`, `runsOnePlayer`), and hold while every item Music has reported was on one and the same player:

- **The order to render an item says that Music goes to it.** One player buffers nothing behind the item playing until 11 to 24 seconds before its end. So the item Music has last ordered since a command is the one the command led to, or one that has followed it since. With two players Music also orders the item it prepares behind the one playing. The order then does not say which of the two is to be heard, and is not used.
- **Music gives a `desiredRate` of 0 for an item it goes to while it is paused,** and logs no other start when it is told to play. The order counts for those as well.
- **A skip in the last seconds of a track goes to the item Music has begun to buffer.** That one was ordered before the command and is heard at once: 78 ms after the skip, on Dec 26, 2026. It is the track's unless Music has ordered another since, and when it was ordered behind a track that had begun: the item that the command before had led to had reported by then. Otherwise Music was still going to the item when it was told to go on, as in a row of quick skips. It lets go of it, and may report it once as it does. The tracker keeps the times of the last 64 commands for this, and says nothing of a time before the first of them.
- **A command logged more than three seconds before Music ordered the item says nothing against it** (`startTolerance`). It led to the item playing, or Music did not act on it. In five hours of the log of Dec 28, 2026 there were 22 skips, and Music ordered the item each went to 0.19 to 1.16 seconds after the command. Through 0.11.5 a skip that Music had logged and not acted on, at any time in a track, hid what a skip in that track's last seconds went to: RateCue gave the new track no report, and the device stayed at the format of the one before. The made-up device found it.
- **Nor does one logged just before the order, once the item has waited for more than three seconds.** An item that Music goes to is heard a moment after its order. One that still waits after three seconds was buffered behind the item playing. So Music did not act on the command before its order, and a skip now goes to that item.
- **An item that first reports more than three seconds after a command is not one that the command left** (`supersededByCommand`). One player reports an item as it is heard, and lets go of one within moments of the command. So the item is that of a track which has followed by itself, and Music did not act on the command. Up to 0.11.5 it was set aside where something else looked like what the command had led to: the item that was playing, which Music starts to play once more when its stream changes, or nothing, after a second command that Music did not act on. That track had no report then, and the device stayed at the format of the one before. The made-up device found this too, and the one above.

- **A command that nothing has come of within 1.5 seconds is one that Music did not act on** (`ordersWithin`, `lastItemChange(asOf:)`). Music orders the item it goes to within about a second. In the 146 skips and steps back from Dec 4 to 29, 2026 whose order is in StreamWatch's record of the Mac mini, it took 1.35 seconds at the most. Where Music had buffered the item already, it is heard at once, and its report takes the place of the order. So the item heard before such a command is still the track's. And where the item reported after a command that may have left it, and no other has been ordered since, that command led to it (`itemBuffered`). Up to 0.11.5 a skip that Music ignored in a track's first moments, before RateCue had weighed the track, hid the track's report for as long as it played. So did one ignored less than three seconds before the next item was buffered, with a second skip less than three seconds after that. The made-up device found both. The device is set up to two seconds into the track then, as late as it is set at all. Music can take longer on a slow connection: a command whose order comes within three seconds counts again from then on.

**What it had cost.** Of the tracks played for 12 seconds or more from Dec 10 to 27, 2026, whose item Music had reported, RateCue had confirmed 921 eight seconds later, and 14 not. Five of the 14 were this: the skip above, three skips made while Music was paused, and one track that simply followed the one before it, long after a command. After two of the three the device stayed at the rate of the track before, 96 kHz for a 48 kHz track and 176.4 kHz for a 44.1 kHz one. For the other nine the stream's label was wrong, Music gave no rate, or the row was not of a track played.

**Held against a month's records.** The 33,267 records StreamWatch has of that player, from Nov 27 to Dec 27, 2026, were put through the tracker with a command written in where the third column says, and the tracker was asked for the track's evidence 0.1 seconds after the item's report:

| The item | Items | A command written in | Is the track's, 0.11.2 | Is the track's, now |
| --- | --- | --- | --- | --- |
| Made seconds before Music went to it | 357 | 0.2 s before Music ordered it | 300 | 357 |
| Buffered well ahead of its report | 1,289 | 0.1 s before its report | none | 1,289 |
| The same | 1,289 | Soon after Music made it, long before the order | 1,187 | 1,289 |
| Made seconds before Music went to it, and left again | 357 | The first as above, and another 0.02 s before its report | none | none |

The commands are made up. The items and their records are Music's.

**What has been checked, and what has not.** The records of the skip above, of one made while Music was paused, and of the skip in a track's last seconds are in the tests as logged ([`OnePlayerSkipTests.swift`](Tests/RateCueTests/OnePlayerSkipTests.swift)). None of it has been seen in the running app yet. Not covered: a Mac on which Music runs two players, where a start without a `desiredRate` leaves the rules as they were, and a command that Music did not act on is not told from one that it did.

### Known behavior: estimates after RateCue starts

Start RateCue while Music has a track playing or paused, and that track can show as an amber estimate, and so can the one after it. This is expected, and it follows from what RateCue is. It gathers the cues Music gives about a track and correlates them. It has no reading of the format of its own:

- Music names an item's variant when it queues the item and when it starts buffering it, both before the item plays. In the two runs below it did not name it again when the track was resumed or started over.
- By [the cross-check](#the-cross-check), a decoder report without that label stays amber.
- Music's log does not hold the label for long. On Dec 5, 2026 the records of the afternoon before were gone by morning. On Dec 8 the player's records began at 7:45 AM.

So a RateCue that was not running when Music named a variant has two places to find it:

- **The log.** At launch the [backfill](#backfill-from-log-show) reads the log from 15 minutes before where the track should have started to 30 seconds after, and for 30 seconds on either side on every read after the first. The start is the time now less the track's position. That misses when the track did not play straight through from its start.
- **The file an earlier run kept.** See [Stream labels kept between runs](#stream-labels-kept-between-runs). With it, restarting RateCue no longer costs a track its green.

What is still amber:

- **A track Music queued while RateCue was not running.** That is the track playing or paused the first time RateCue is run, and usually the one after it, which Music queues about a second after a track begins. Green returns at the first track whose label Music logs while RateCue runs.
- **A track that was paused or moved within before a restart, until Music reports it again.** No decoder report is kept, and the backfill looks where the track should have started. Resume the track or start it over, and Music reports it. The kept label then confirms that report.

Both runs below were made before the labels were kept.

**Observed on Dec 5, 2026.** RateCue was restarted at 9:35:44 AM during a 44.1 kHz / 16-bit track that the run before had shown in green. The track had been paused at 4:31:02 PM the day before, 89 seconds in, and resumed at 9:34:37 AM.

| Time | What Music logged | What RateCue showed |
| --- | --- | --- |
| 9:34:37 AM | Resume: one decoder report for the item, 44.1 kHz / 16-bit. No record naming a variant. | Green `44.1 kHz / 16-bit` (the earlier run) |
| 9:35:44 AM | Nothing. RateCue was restarted. | By 9:36:01 AM, `≈44.1 kHz / 16-bit` from Music's panel; `No current rate-consistent decoder format event in backfill.` |
| 9:36:17 AM | A go-back command, then `ordered rendering` and a report of 44.1 kHz / 16-bit for the same item. No variant. | `≈44.1 kHz / 16-bit`, **Correlated bit depth, unverified** |
| 9:40:07 AM | `ordered rendering` for the next item. No variant. | |
| 9:40:21 AM | That item's report, 44.1 kHz / 16-bit. | `≈44.1 kHz / 16-bit`, as above |
| 9:40:22 AM | The item after it is queued: `audio-alac-stereo-96000-24`. | |
| 9:43:41 AM | That item starts buffering, with the same variant named. | |
| 9:43:58 AM | Its report, 96 kHz / 24-bit. | Green `96 kHz / 24-bit` |

- **The playing track.** The backfill read from about 9:32:40 to 9:33:40 AM, around 9:33:10, which is 9:35:44 less the position of 154 seconds. Music's only record for the item that morning was the report at 9:34:37, and it names no variant. The label was logged the afternoon before. By the morning the log no longer held that afternoon's decoder records: a query for 4:20 to 4:32 PM, when three tracks had started, returned none. So a deeper read of the log would not have found it either.
- **The track after it.** Music queued the two later items 0.7 and 0.9 seconds after the track before each began. By that pattern it queued this one when the paused track began, at 4:29:33 PM the day before, for the earlier run to see. That morning it logged only `ordered rendering` and the report.
- **What the estimates said.** Both read `≈44.1 kHz / 16-bit`, which is what the decoder reported. A 16-bit report without a label goes to [the bit-depth model](#the-bit-depth-model) as direct evidence. The evidence line read `decoder 44100 Hz / 16-bit at 9:36:17 AM; shown as an estimate: the stream's label was not seen`.
- **The device.** It was already at 44.1 kHz / 16-bit, so nothing had to be written for either track. At 9:43:58 AM it was set to 96 kHz / 24-bit ahead of the track change, decided 169 ms before the predicted boundary.

**What has not been observed.** A track without a label that needs a change of device format. [MIDI Setup Switcher](#midi-setup-switcher) acts on the decoder's report with or without the label. **Switch Ahead of Track Change** needs the variant Music queued or buffered, so by its rules the write for such a track would come after the track's report, not before the track. On Dec 4, 2026 a restart during a 44.1 kHz / 24-bit track left that track at `≈44.1 kHz / —` until it ended; why the backfill missed was not recorded.

By the rules of the next section, the labels the earlier run held on Dec 5 would have confirmed the report of 9:36:17 AM and the next track's report at 9:40:21 AM. That is what the rules give, not something that was seen.

**Observed on Dec 8, 2026.** RateCue was restarted at 5:37:09 PM while Music sat paused 117 seconds into a 44.1 kHz / 24-bit track.

| Time | What Music logged for its audio player | What RateCue showed |
| --- | --- | --- |
| 5:41:38 PM | A play command, then one decoder report for the item, 44.1 kHz / 24-bit. No record naming a variant. | `≈44.1 kHz / 24-bit`, **Correlated bit depth, unverified** |
| 5:43:57 PM | A go-back command, `ordered rendering`, and the same report. No variant. | The same |
| 5:48:00 PM | A go-back command and the same report. No variant. | The same |

- **The label.** Music's log held none for the item. Its player records began at 7:45 AM, and at 9:01 AM the item already stood at 117.67 seconds.
- **The track after it.** Music queued nothing for its audio player after the restart, so the menu had no **Up Next** either.
- **What came of it.** This run is why the labels are now kept.

### Stream labels kept between runs

RateCue keeps the labels it has read in `~/Library/Application Support/RateCue/stream-labels.json` and reads them back when it starts. This was added in 0.7.0. The labels and the rules for them are `DecoderLabels` and `DecoderLifecycleTracker.restore` in [`DecoderLifecycle.swift`](Sources/RateCuePlatform/DecoderLifecycle.swift). The file is [`DecoderLabelStore.swift`](Sources/RateCuePlatform/DecoderLabelStore.swift), and the app's side is [`RateCueApp+KeptLabels.swift`](Sources/RateCue/RateCueApp+KeptLabels.swift).

**What the file holds.** For each of up to 48 queue items:

- Music's tag for the item;
- the variants Music named when it queued the item and when it started buffering it, each with its time;
- when the item began to play, if it had.

With them it names the Music process the tags belong to, by process identifier and start time, and gives when the file was written and from when RateCue had followed Music's log without a break. It holds no decoder report, no track identifier and no title. A stand-in for a buffering start that named no variant is not kept, because it repeats a selection that is.

**When it is written and read.** RateCue writes the file atomically when the labels change, when it quits, and when **Monitor Apple Music** is turned off. It reads it once for each tracker: at launch, and when monitoring is turned back on. A tag means nothing outside the Music process that made it, so the file is read back only when Music's process identifier and start time are the ones it names. A file for another run of Music is removed.

**A kept label backs a report. It is never one.** The rule for green is unchanged: both records, for the same item. What changed is where the label may come from.

- Music's log is the source either way. The file stands in for the part of the log that Music no longer holds.
- The decoder report must be one this run reads, from the live stream or the backfill. A format is confirmed only by what Music says it is rendering now.
- The item is matched by its tag. A RateCue that was never restarted relies on the same thing for as long as Music runs.
- A record this run reads for itself replaces the kept copy of it.
- When a kept label confirms a report, the decoder evidence line says so: `decoder 44100 Hz / 24-bit at 5:41:38 PM; the stream's label was kept from an earlier run of RateCue`.

**What plays next is held to more.** **Up Next** and **Switch Ahead of Track Change** act on what Music selected most recently, and a kept label cannot say that Music selected nothing since. So a kept label says what is next only when Music's log has been followed without a break since Music made it:

- Once the live stream has run for 3 seconds, RateCue reads Music's log for the time it was not following it, in one `log show` that starts two seconds before the file was written. It does this when that time is 15 minutes or less, the age past which a variant Music buffered no longer counts as next.
- When the read succeeds, the kept labels made since the earlier run began following the log count toward what is next. The file carries that time forward, so this holds through any number of restarts. A stream that fails and starts again begins a new stretch, and the file is not written while the stream is down.
- When RateCue was away longer, or the read fails twice, kept labels back a report and nothing more. **Up Next** then appears as it did before, when Music next names a variant.
- A stand-in made from a kept label is as current as that label.
- An item that had begun to play before the restart is never offered as next from kept records. Its reports were not kept, so there is nothing to hold a variant against.

**How long a variant counts as next.** One Music is buffering counts for 15 minutes. One it queued counts for as long as that run of Music lasts, because Music goes on to the same item however long it was paused. Up to 0.11.2 it was an hour. After a longer pause **Up Next** was then empty until Music named a variant again, and a skip found nothing to prepare the device for. In a month's records of one Mac, thirteen items began when Music had last queued one more than an hour before. Four were reached by a skip, and each was the item queued. Of the other nine, six were too, one was the paused item itself, made anew, with the queued one after it, and two were something else the listener had chosen. When the 15 minutes run out for an item Music is buffering, as when Music is paused in the last seconds of a track, **Up Next** stays empty until Music names a variant again.

**Limits on what is read back.** A file over 1 MiB, or one with another version number, is not read. At most 48 items are read, the most recent, and at most 8 selections of each kind for an item. A tag over 64 bytes is dropped, and so is a selection with a rate outside 8,000 to 768,000 Hz or a depth other than 16, 20, 24 or 32.

**Where to look.** **Copy Diagnostics** has a **Kept stream labels** line: how many items still hold a label this run has not read for itself, and what became of the read of Music's log. The session log has a line when labels are read back, when the log for the time away is read or is not, and when a file for another run of Music is discarded.

The same is given as values, for a script or an assistant. `menu-status` carries `labelFromEarlierRun`, true when the confirmed format on display rests on a kept label, and `keptStreamLabels`, absent when no item rests on one. Its `items` is the count on the **Kept stream labels** line. Its `use` is `awaitingLog` until Music's log for the time away has been read, `reportAndNext` once it has, and `reportOnly` when the time was too long or the read failed. The MCP tool `ratecue_get_format` returns both. It refuses a snapshot that says a display rests on a kept label when the display is not a decoder confirmation or no kept label is held.

`decoder-status` does not read the file. It answers from Music's log alone, so for an item whose label only the file holds it shows the decoder report and no format for what is next.

**What has been checked, and what has not.** [`KeptLabelsTests.swift`](Tests/RateCueTests/KeptLabelsTests.swift) covers the rules above, with the Dec 8 run as its first case. On Dec 8, 2026 the built app was started four times against a file made for the running Music process, holding one item in the device's own format:

| The file | What the app did |
| --- | --- |
| Written 6 seconds before | Read the item back, read Music's log for the 7 seconds it had been away, and showed the item as **Up Next**. |
| As the app itself wrote it on quitting | The same, for the 1 second it had been away. |
| Written two hours before | Read the item back and did not offer it as next. |
| Naming another start time for Music | Discarded the file. |

Music was stopped during those four. The same evening it was tried in a listening session, with Music paused in the third track it had played:

| Time | What happened | What RateCue showed |
| --- | --- | --- |
| 6:32:21 PM | RateCue was restarted. It read back the labels of 4 items and read Music's log for the 1 second it had been away. | **Up Next** `≈44.1 kHz / 24-bit (queued)`, from the kept label of the item Music had queued at 6:30:23 PM. **Track Format** `— / —`. |
| 6:33:49 PM | A play command, then one decoder report for the playing item, 44.1 kHz / 24-bit. Music named no variant. | Green `44.1 kHz / 24-bit`, **Confirmed by Music's decoder**. Depth detection read 137 ms. |
| 6:34:54 PM | A go-back command, `ordered rendering` and the same report. No variant. | Still green. The session log has no line for a change of status. |
| 6:34:59 PM | The same again. | Still green. |

The evidence line read `decoder 44100 Hz / 24-bit at 6:33:49 PM; the stream's label was kept from an earlier run of RateCue`. Those are the sequences that gave an amber estimate at 5:41:38 PM and 5:43:57 PM.

The values were read from the app at 6:57 PM, after a restart at 6:57:05 PM with a track playing. Music's last decoder report for it was at 6:56:50 PM. Nothing was paused or skipped after the restart.

| Time | `menu-status` |
| --- | --- |
| 6:57:07 PM | `certaintyLevel` `estimated`, `labelFromEarlierRun` false, `keptStreamLabels` with `items` 15 and `use` `awaitingLog`. No `upcoming`. |
| 6:57:19 PM | `certaintyLevel` `decoderConfirmed`, `labelFromEarlierRun` true, `keptStreamLabels` with `items` 15 and `use` `reportAndNext`, and `upcoming` at 44.1 kHz / 24-bit, queued. |

The session log has the read of Music's log at 6:57:09 PM. The report behind the confirmation was Music's of 6:56:50 PM, which this run read from the log after it started. `ratecue_get_format`, called through `Scripts/mcp-call.py` at 6:57:19 PM, returned the same three values, and **Copy Diagnostics** read `15 items read back from an earlier run`. `switchesDevice` was true, with **MIDI Setup Switcher** on.

Not yet seen in the running app: a kept label that a report disagrees with, `use` reading `reportOnly`, and `switchesDevice` reading false.

In the same session Music used an item's address again within minutes: `0x767d444000` was `I/TIX.01` and then `I/GQT.02`. A tag carries both the address and the label, and those two tags differ.

## Core Audio: what RateCue reads and writes

### Reading devices and the route

Every read is a property read on a HAL object ([`AudioHardware.swift`](Sources/RateCuePlatform/AudioHardware.swift)).

| Object | Property | Why |
| --- | --- | --- |
| System | `kAudioHardwarePropertyDevices` | The device list. A device is listed when it has an output stream and `kAudioDevicePropertyDeviceIsAlive` is set. |
| Device | `kAudioDevicePropertyDeviceUID`, `kAudioObjectPropertyName`, `kAudioDevicePropertyTransportType` | Identity, and whether the device is USB or Thunderbolt, or the Mac's built-in output. |
| System | `kAudioHardwarePropertyDefaultSystemOutputDevice` | The device macOS plays alerts and sound effects through, for [Keep Alerts Off the Output Device](#keep-alerts-off-the-output-device). |
| Device | `kAudioDevicePropertyNominalSampleRate`, `kAudioDevicePropertyAvailableNominalSampleRates` | The current rate, the rates the device can take, and whether the rate can be set. |
| Device | `kAudioDevicePropertyStreams`, output scope | The output stream. Bit depth belongs to the stream, so a device with no output stream, or several, is managed by rate only. |
| Stream | `kAudioStreamPropertyPhysicalFormat`, `kAudioStreamPropertyAvailablePhysicalFormats` | The format the stream presents to the hardware, and the formats the device advertises for it. |
| System | `kAudioHardwarePropertyProcessObjectList` | The audio process objects. |
| Process | `kAudioProcessPropertyPID`, `kAudioProcessPropertyBundleID`, `kAudioProcessPropertyIsRunningOutput`, `kAudioProcessPropertyDevices` | Which devices Music is playing to, and whether another process is playing to the same one. |

**Route confirmation.** The selected device is route-confirmed when the set of devices that Music's process objects are running output on is exactly that device. It is exclusive to Music when, in addition, no other process with running output lists it. RateCue never changes the route and never picks a replacement device. The device for alerts and sound effects is a separate setting, with its own section: [Keep Alerts Off the Output Device](#keep-alerts-off-the-output-device).

**While a device goes to another format, Music plays to none.** Core Audio takes Music's process off the device as the change begins, tells of it, and gives it back later. On December 28, 2026, with macOS 27.3.1 and a USB DAC, that took 94 to 710 ms at 13 changes. Four were made on a skip, and for the other nine RateCue had paused Music. At all but one Music was back within 12 ms of the new format's being told. At that one, from 44.1 to 96 kHz on a skip, it was back after 94 ms, and the format was told after 715. So Music can be back well before the format is there. A look in that time finds no route. Up to 0.11.5 it counted as another one: RateCue gave up the write that had brought it about, found the old format when Music was back, and wrote again. A made-up device whose change begins anew with each write was written to eight times in a row. A write made ahead of a track is not given up for its route, so this took **Switch Ahead of Track Change** off. While a write is under way, a look that finds Music playing to no device goes on with the route of the look before, unless it shows other playback too (`lostRouteToSwitch`). No session log of the real RateCue that was kept shows the fault. One case is left: a device that still gives its old format when RateCue has stopped waiting for it, half a second after the decision, with Music off it for longer than that. It can be written to once more. It took a made-up device that needs a second or more.

**Change notifications.** [`AudioChangeMonitor.swift`](Sources/RateCuePlatform/AudioChangeMonitor.swift) installs property listeners on the device list, the default output device and the process list; on the selected device's rate, liveness and available rates; and on the device list and running state of Music's process objects. If a listener cannot be installed, periodic monitoring continues.

### Writing a format

There are three write sites in the code base, all calls to `AudioObjectSetPropertyData`. Two write a device's format and are described here. The third, `AudioHardware.setAlertsOutput`, chooses the device for alerts and sound effects and changes no format: see [Keep Alerts Off the Output Device](#keep-alerts-off-the-output-device).

| Function | Property | Effect |
| --- | --- | --- |
| `AudioHardware.setRate` | `kAudioDevicePropertyNominalSampleRate`, on the device | The sample rate only. |
| `AudioHardware.setPhysicalFormat` | `kAudioStreamPropertyPhysicalFormat`, on the device's single output stream | One advertised physical format: the sample rate and the bit depth in one reconfiguration. |

Both format functions check the following again at the moment of the write, and refuse if any of it fails:

- Music is the only process with running output on the device.
- The device's UID is still the one that was observed.
- The transport is USB or Thunderbolt.
- The rate is one the device offers, and the property can be set.
- The device's current rate still equals the observation the decision was made from. For a format write, so does its current physical format.
- The deadline has not passed.

A format write also requires that the device has exactly one output stream, the one that was observed, that the stream's format can be set, and that the requested format is among those the stream advertises at that moment. A write that would change nothing is not sent.

**Which format.** `OutputDevice.physicalFormatPlan` considers only integer linear PCM entries with the stream's current channel count and mixing mode. It takes the source depth when the device offers it at that rate, otherwise the narrowest wider depth, otherwise the widest. What is written is the advertised entry itself at the requested rate, so RateCue never constructs a format the device did not offer.

**After the write.** A `noErr` status means the HAL accepted the request, not that the device changed, so every write is followed by a readback. `kAudioHardwareNotReadyError` is treated as transient, and any other status as a failure.

**A device that answers late.** While a device starts, Core Audio keeps a question about its format waiting. After a change of depth alone the Schiit Eitr 2 started again within 8 ms. After a change of rate it took 0.57 s, by Core Audio's own log of Dec 26, 2026. The change itself had taken 0.12 to 0.14 s before that. A question that falls into the moment between the two is answered at once. One that misses it is answered when the device has started, which is about a second after the decision and half a second after the switcher's deadline.

Through 0.11.1 RateCue took such an answer for none, whatever it said. By the records of the [StreamWatch](https://github.com/troylefevre65/StreamWatch) collector on that Mac, from Dec 4 to 26, 2026:

| Decided ahead of a track | Switches | Counted as not completed |
| --- | --- | --- |
| Changes of rate | 353 | 52 |
| Changes of depth alone | 296 | 0 |

In 51 of the 52 the device had taken the format, by the next record, which is of 2 to 15 seconds after the decision. In 47 of these RateCue itself says there that no change is needed. The other one is of Dec 4, 2026.

So `MIDISetupSwitcher` goes by when it asked. An answer that has the format counts when it was asked for before the deadline, and it is the last one that is. One asked for after it, or one with another format, confirms nothing, as before. It matters for more than a line in the log. When the next track does not come after all, the device is given back the format of the one that plays on, and RateCue does that only for a switch that it knows was made. Music's pause around the write is no longer and no shorter for it: it lasted until the late answer before, too.

### MIDI Setup Switcher

The beta **MIDI Setup Switcher** is separate from the existing
qualified-local-file Auto Switch engine. When enabled, it accepts a current
RateCue decoder report or a fresh matching Music-panel reading for an
unqualified catalog track and may change the selected Core Audio device's
format before a short deadline. Turned on while a track plays, it sets the
device for that track at once.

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

**Room for Music's changes of level.** Off by default, and it needs **Match Bit
Depth**. In the menu it is **At Least 24 Bits When Music Changes the Level**:

```sh
"$ratecue" config set --midi-depth-room on
```

With the option on, a track that Music turns down or up gives the device at least
24 bits: the next depth the device offers from there up, or its widest. Music
does that by [Sound Check](#musics-sound-check), as with a station's tracks, or
by [its volume slider](#musics-digital-volume). The code is
[`DepthRoom.swift`](Sources/RateCuePlatform/DepthRoom.swift), and
`MIDISetupSwitcher.decide` goes by it.

- **The reason for it.** Music multiplies every sample of such a track, and the
  new samples may need more precision than the recording's bit depth has. On a
  device at that depth some of it can be lost, and the option is there to reduce
  that risk. By arithmetic a 16-bit track at the lowest level seen is 1.7 bits
  short on a device at 16 bits, and at 24 bits it has eight to spare.
- **What was seen.** On Dec 27, 2026, from 4:43 to 6:14 PM, 21 tracks at 16 bits
  played on the Mac mini with RateCue 0.11.3 and the option on. RateCue read the
  Schiit Eitr 2 back at 24 bits for 16 of the 17 whose level Music changed, and
  at 16 bits for the four it left alone. The 17th was skipped to from a track
  that Music had left alone, so the device was not changed for it. After one
  other skip, to a track that Music leaves alone, the device went from 24 bits to
  16 when that track was 0.4 seconds in. All of that is what the device was set
  to.
- **What nobody has seen.** The samples that reach a device were not captured, how
  Music rounds is not known, and the two settings were not compared by ear. The
  app's own texts say what the option does and what it is for, and claim no gain.

It is off because RateCue is there to confirm that the device has the format of
the track, and with the option on it has not. 0.11.0 has no such option and does
this for everybody. With it off the device has each track's own depth, as up to
0.10.2. A device that an earlier run of RateCue left at 24 bits takes the track's
own with the next one. A track that is playing is not broken into for that: its
[deadline](#midi-setup-switcher) has passed.

A click on it [acts at once](#midi-setup-switcher), as with the two options
above it. Turned off, it gives the device the playing track's own depth. Turned
on, it gives the device the room, where Music changes the level of that track.

With the option on:

- **RateCue by itself breaks into no track to give the room.** A DAC is silent for
  a moment while it changes format, and for most of a second when its rate
  changes. That much is certain, and a loss that can be heard is not. The device
  is given the room along with a change that is due anyway, or ahead of a track,
  as [switching ahead](#midi-setup-switcher) does. When a report finds the device
  at the track's own format, `decide` answers `roomLater` and nothing is written.
- **A track whose level Music leaves alone has its own depth,** as it has with the
  option off. The bits would do nothing for it, and the device would not be at
  the format that is confirmed. The listener asked for this on Dec 27, 2026: up
  to 0.11.2 the device keeps the room for every track at the same rate, until
  another change is due. `isLeftAlone` says so to `decide`, which then goes on as
  without the option, with the same deadline.
- **Which level counts.** The track's own, when its decoder report is weighed.
  Ahead of a track it is the one Music has set for that item: on the audio queue
  made for it (`level(prepared:)`), or on the queue that is playing, where the
  item follows on that (`level(following:endingAt:)`). Music logs the second kind
  1.4 to 1.6 seconds before the item is reported. The write is decided 0.35
  seconds before the predicted end, or up to one second with **Pause Music While
  the Device Switches** off, and that is in time.
- **After a skip, a step back or a start by hand** Music has set no level yet when
  the write ahead is decided. It is taken to go on as it does with the track
  that is playing. Where the level then turns out to be 100%, the device takes
  the track's own depth in its first moment. After a skip to another sample rate
  that is a second change, soon after the first. So it is after a skip from a
  track that Music changes and the device has no room for.
- **While a level is not known** a device that has the room keeps it. Once the
  track has been reported, a level that is not known gives none.
- **A track that Music changed keeps the room to its end.** Once another track is
  put next, Music leaves the level of the playing one alone, and the stream of
  that one can be reported anew later on. That is no reason to break into it.
- **A station's first track after one put next** can begin at 100% and be turned
  down a second in, as [the evidence](#musics-sound-check) has it. That one track
  is then played at its own depth, without the room.
- **A level that is wrong** can cost the device bits it did not need, or one track
  its room. It comes from Music's log and is no more than evidence. So it chooses
  no rate, and no depth below the track's own.

The status line reads `Device is at 44.1 kHz / 24-bit, with room for Music's
changes of level; track is 44.1 kHz / 16-bit`, and the session log has `(the
track is 16-bit; the rest is room for Music's changes of level)` beside the
device's format. `deviceBitDepth` in `menu-status` is then higher than
`displayBitDepth`, which is no fault, `depthRoom` is true for as long as that is
so, and `deviceMatch` is `onPurpose`. With the option off `depthRoom` is absent,
and a difference is a mismatch. The option counts as off while **Match Bit
Depth** is off.

What it comes to, by the formats of 938 tracks that played on the Mac mini from
Nov 29 to Dec 26, 2026, 642 of them at 16 bits, in 19 sittings that are each
taken to begin with the device at 16 bits:

| Had every track been levelled | Changes of the device's format | Of those, for the depth alone | 16-bit tracks with the device at 16 bits |
| --- | --- | --- | --- |
| Each track gives its own depth, with the option off | 437 | 204 | 642 |
| With the option and **Switch Ahead** on | 251 | 18 | 14 |

This is arithmetic on the order of the formats. Music's own records of two hours
of Dec 26 and two of Dec 27, 2026, most of them a station, were run through the
same code as well, with the levels they have, for a device that was only
computed. Of the 74 items 51 were at 16 bits and had a level in the records, and
Music left 15 of those alone:

| 74 items, by their own levels | Changes of the device's format | Of those, once the item had begun | 16-bit items left alone, with the device at 16 bits | 16-bit items Music changed, with the device at 24 bits |
| --- | --- | --- | --- | --- |
| With the option off | 35 | 0 | 15 of 15 | 0 of 36 |
| With it on, as up to 0.11.2 | 16 | 0 | 2 of 15 | 36 of 36 |
| With it on, as it is now | 32 | 4 | 15 of 15 | 34 of 36 |

So the device changes about as often as with the option off. Of the four changes
once an item had begun, two came after a skip and two with an item started by
hand. The two items without the room are a station started by hand while the
device was at 16 bits. The level was known ahead for each item that followed
another by itself, 40 of them, and was the one it then played at.

The rules are tested with made-up tracks
([`DepthRoomTests.swift`](Tests/RateCueTests/DepthRoomTests.swift)), and the
level of an item that is prepared with Music's records of Dec 26. The part in
the app, which passes the level on and words the lines, has no test.

A DAC has been set by it for four tracks of a station, a Schiit Eitr 2 on Dec 26,
2026, by 0.11.0 between 10:43 and 11:00 PM. The first was playing, at 65%, when
RateCue was started, and the device was left at 16 bits for the rest of it.
Ahead of the second, at 53%, it was given 24 bits. RateCue paused Music for 0.79
seconds between the two, and the device was stopped for 0.11 of them. The next
two, 24-bit at 67% and 16-bit at 65%, took no change, where each would have
without the room. Nothing was changed inside a track.

The option was turned on and off in the running app on Dec 27, 2026, with 0.11.1.
On, at a change of track at 12:06:16 AM, it left the device at 24 bits for a
16-bit track, and `deviceMatch` was `onPurpose`. With it off, RateCue gave the
device 16 bits ahead of the next track, at 12:09:38 AM. By Core Audio's log the
device was stopped for 0.14 seconds, for a change of depth alone.

**What the listener switches acts at once.** Three options say what the device is
given for the track that plays: **MIDI Setup Switcher** and **Match Bit Depth**
when they are turned on, and **At Least 24 Bits When Music Changes the Level**
when it is turned on or off. A change of one of them in the middle of a track
sets the device for that track there and then. It is a request, so it does not
matter how long ago the track began. 0.11.1 waits for the next track with all
three. A listener who had turned the 24-bit option off in the middle of a track,
on Dec 27, 2026, had the device at 24 bits for a 16-bit track until its end, with
the menu saying so. The code is
[`ListenersChoice.swift`](Sources/RateCuePlatform/ListenersChoice.swift):

- **It is remembered until a track has been weighed by it,** and not timed. While
  Music is paused there is no evidence to weigh, and the change is made when the
  music goes on, or with the track that plays then. A stream that Music dropped
  the track to leaves the device as it is, and the choice stands until the
  lossless one is back.
- **In the last two seconds of a track the next one gets it.** A write ahead of a
  track is decided up to a second before the end. To set the device back for the
  track that ends, and forward again for the next, would be two breaks for
  nothing.
- **The write has two seconds from the look that weighs it.** What RateCue learns
  of a track by itself has half a second. Everything else that a write is held to
  stays: Music has to be playing the same track to the same device.
- **It goes by the decoder's report.** A reading of Music's panel can come minutes
  after the click, and would break into the track then.
- **To turn the switcher or Match Bit Depth off asks for nothing.** RateCue then
  leaves the device, or its bit depth, as it is.
- **A write that is under way, or stands ahead of the next track, is cancelled**
  when the switcher or **Match Bit Depth** is turned off, and when the time of
  **Switch Ahead of Track Change** is changed. When **Match Bit Depth** is turned
  on or the 24-bit option is changed, that write is let finish, and the track is
  weighed by the new setting after it.
- **To open RateCue is no click.** With the options on already, a track that is
  under way when RateCue starts is left alone, as after an update of RateCue. Up
  to 0.11.3 it was not always so: see **Opened in the middle of a track** below.

The session log then has `Switching to 44.1 kHz / 16-bit from decoder evidence,
as the option was changed…`. The rules are tested with made-up tracks
([`ListenersChoiceTests.swift`](Tests/RateCueTests/ListenersChoiceTests.swift)).

Three such clicks have been seen in the running app, all of them on the 24-bit
option, with 0.11.2 on Dec 27, 2026, and each inside a 44.1 kHz / 16-bit track:

- **Turned on** at 12:19:35 PM, 11 seconds into a track that Music played at 49%.
  The session log has that line, for 24 bits, in the same second. By Core Audio's
  log the device was told to change at 12:19:35.879, stopped at 35.889 and ran
  again at 36.011: 0.12 seconds of silence. `deviceMatch` was `onPurpose` by
  12:19:36.253.
- **Turned off** at 12:58:38 PM, with the device at 24 bits, 237 seconds into a
  track that Music played at 100%. The session log has the line for 16 bits. The
  device was told to change at 12:58:38.561, stopped at 38.577 and ran again at
  38.700: 0.12 seconds of silence. `deviceMatch` was `matches` by 12:58:39.508.
- **Turned on again** at about 1:21:38 PM, in a track that Music played at 100%.
  The device stayed at 16 bits, as it is meant to for such a track.

The other two options turned on, and a click while Music is paused, have not been
seen there yet.

**Opened in the middle of a track.** On Dec 27, 2026, RateCue was updated from
0.11.2 to 0.11.3 while a station's 16-bit track played at 52%, with the 24-bit
option on and the device at 24 bits. Three seconds after it was opened, at
3:47:47 PM, it gave the device 16 bits "from panel evidence", and the device was
silent for 0.11 seconds in the middle of the track. Music's log gave the track's
level a second later, and with it the reason to leave the device alone. Two
things were wrong, and both are mended:

- **The first look counted as the track's beginning.** A reading of Music's panel
  has no time of its own, and RateCue has not read Music's log yet when it is
  opened. `PanelBoundary` now takes the beginning from Music's position for a
  track that was playing when RateCue saw none before it, and the four seconds
  have long passed then. A track that begins as RateCue is opened is still set,
  and so is a device that is connected or chosen in the middle of one, or that
  Music is sent to. A pause of the track is no such thing. Where Music plays to is
  known only while it plays, so the route it has after a pause is held against
  the last one it had before.
- **RateCue did not know that it had given the device the room.** The format, the
  rate and the device it gave it to are kept now in RateCue's preferences, as
  `midiSetupDepthRoomGiven`, for as long as the option is on. A device that is
  still at that format when RateCue is opened has the room. That also covers a
  track that was paused as RateCue was opened. As it goes on, Music reports it
  anew and logs no level with that: four times out of four on Dec 27.
- **RateCue forgot it as it prepared the device for a track that did not come.**
  With **Switch Ahead of Track Change** on, a skip that Music ignores has the
  device set for the next track, and set back some seconds later. The room was
  weighed for the next track by then, so `deviceMatch` said `differs` where the
  extra bits were RateCue's own. `PreparedDevice` keeps the room now that the
  device had, and gives it back with the format. Found with
  [the made-up device](#a-made-up-device) on December 28, 2026.

The rules are tested with that evening's formats
([`OpenedInATrackTests.swift`](Tests/RateCueTests/OpenedInATrackTests.swift)). The
case has not come up in the running app yet. 0.11.4 was opened in the middle of a
track on the same Mac, at 8:59 PM that day, and left the device alone. But that
track was at 24 bits itself, as the device was, so there was nothing to set.

**Deadlines.** A decoder candidate must be written within two seconds of the
decoder report that began the format, and half a second of RateCue seeing it;
a panel candidate within four seconds of the playback boundary, which is the look
that first showed the track, or the one that found another device. Late candidates
are recorded but do not write. Nor does a panel candidate write that
disagrees with the decoder's report for the track: the report outranks the panel
([The cross-check](#the-cross-check)). What the listener asks for by a click is
no late candidate, and has two seconds from the look that weighs it. Because a change of rendition inside a track has
its own decoder report, a hi-res track that starts at 48 kHz and steps up to
192 kHz a few seconds later is now followed, whether or not Music's track rate
shows the change. The selected device must be
stable, route-confirmed, writable and exclusive to Music, and the track, rate
and route must remain unchanged through readback. A write is skipped when the
device already has the requested format.

**When Music drops the track to a lossy stream.** Music goes down to a lossy
stream when a track's data comes too slowly, and back up when it can. Both
ways the decoder reports a new rate inside the track. Through 0.10.0 the
switcher followed both, and a DAC is silent while it changes format. On
Dec 26, 2026 that was 0.69 seconds on the way down from 192 kHz to 48 kHz and
0.70 seconds on the way back, 15 seconds later, on a Schiit Eitr 2. The device
is now left as it is. `Evidence.droppedFrom` in
[`DecoderLifecycle.swift`](Sources/RateCuePlatform/DecoderLifecycle.swift) is
the lossless stream the item was last heard in, while its latest report is of
one that is neither lossless nor Dolby Atmos. `MIDISetupSwitcher.decide` then
answers `streamDropped` and makes no request, whatever format the device has.
The next report of another kind is weighed as any other: when Music returns to
the stream it left, the device already has that format and nothing is written.

The rule is for a drop inside a track. An item that begins in a lossy stream
is set for as before, since the device would otherwise stay at the format of
the track before it. So is one that went down while Music was still preparing
it on its other player: of what such an item reported before its track began,
only the last is heard. A track started over in a lossy stream after it was
lossless counts as dropped, and Music steps up from there. A drop during the
wait for a better stream, which is described further down, leaves the device
at the format of that stream.

macOS converts the lossy stream to the device's rate for as long as the drop
lasts, which is to the end of the track when Music does not go back up. There
is no time limit, because a limit would only move the break. The status line
reads `Device was left at 192 kHz / 24-bit; Music dropped the track to 48 kHz /
lossy`, and the session log `Music dropped the track to a lossy stream at
48 kHz; the device was left at 192 kHz / 24-bit.` For the same time
`menu-status` and `ratecue_get_format` give `droppedFrom`, with `rateHz` and
`bitDepth` of the lossless stream. It says what Music did, so it is there with
the switcher off as well.

What has been checked, and what has not. The tests replay Music's records of
Dec 26 ([`StreamDropTests.swift`](Tests/RateCueTests/StreamDropTests.swift)):
with the rule nothing is written, and without it 48 kHz and then 192 kHz. The
part in the app, which passes the drop on and words the two lines, has no
test. No drop has been met by a build with the rule. A drop to a lesser
lossless stream is followed as before: StreamWatch's record of 30 days has two
of those, and ten to a lossy stream.

**Switching ahead of the track change.** Off by default. Music buffers the
next track early and logs the variant it chose, and a track that plays to its
end finishes when its position reaches its stop time. With this option the
switcher writes the buffered format at the predicted boundary, or 150, 300 or
500 ms before it, so the device has reconfigured when the next track begins:

```sh
"$ratecue" config set --midi-switch-ahead 300
```

A write before the boundary starts the device's own switching that long
before the track ends. The end of the current track loses at most the lead,
and any switching time beyond the lead falls in the next track. The write
happens before Music shows the next track, so it is confirmed afterwards by
that track's decoder report; a different report leads to a normal corrective
write. If the track change does not happen, because the listener seeks back
for example, RateCue restores the previous format, a second after the write at
the earliest. It does so only on the device it wrote to, and only while a look
begun after the write finds it at what was written. A device that somebody has
set since, in Audio MIDI Setup for example, is left as it is. When another
output device is chosen meanwhile, the write is settled at once: the former
device is left as it is, and the one chosen is weighed for the track that plays.
`PredictiveSwitch.resolution` decides all of this, and up to 0.11.4 neither was
looked at. A write on a skip or a step back is given longer, for the reason
under **When a skip is taken to have come to nothing** below. In the recorded data the
boundary fell within 0.25 s of the prediction for 251 of 259 uninterrupted
natural transitions. In a first informal run against a DAC with a 150 ms lead,
the switch landed inside the next track instead of before it. The runs of
Dec 4, 2026 below measured that and found the cause: the decision and the
write were both late. The longer leads have not been run.

One predicted write was recorded by chance, on the Schiit Eitr 2 on
November 29, 2026 (local times). The device was at 96 kHz / 24-bit and the
next track was 44.1 kHz / 16-bit. Music's decoder reported the next track at
22:31:00.576. The snapshot StreamWatch saved at 22:31:01.208 already showed
that track in the menu, the device still at 96 kHz / 24-bit, and the status
"Preparing 44.1 kHz / 16-bit for the next track, -114 ms before its predicted
start…": RateCue decided to write 114 ms after the boundary it had predicted.
The row saved at 22:31:02.242 showed the device at 44.1 kHz / 16-bit. The lead
setting at the time was not recorded. The 114 ms is taken when RateCue decides
to write. Before the write itself the switcher reads Music and the device
again, so the write is later still, by a time that is not recorded.

**Switching ahead after a track the file player plays.** Part of the same
option. While its file player plays, Music buffers no streamed item, so there
is no buffered format to write at the end of such a track, and the `finish`
Music gives for it is not always where its audio ends:
[The end of a track the file player plays](#the-end-of-a-track-the-file-player-plays)
has the records. On Dec 24, 2026, with 0.9.4 on the Mac mini, that left the
device to change inside the next track twice. After one such track it went
from 44.1 kHz / 16-bit to 192 kHz / 24-bit 0.72 s into the next track and was
silent for 0.70 s, and the listener heard it. After another it went from
16-bit to 24-bit at 44.1 kHz 0.84 s into the next track, and was stopped for
0.21 s.

So at the end of a track for which the file player's report is recorded as
the track's and carries a scheduled end, two things are different. The rule
is `PredictedTrackEnd` in
[`MIDISetupSwitcher.swift`](Sources/RateCuePlatform/MIDISetupSwitcher.swift).

- The predicted boundary is taken from the end the file player scheduled, in
  place of `finish`. For the first track above Music gave 242.200 s and the
  file player 244.000 s, so by `finish` the boundary fell 1.8 s before the
  file ended.
- The format written is that of the item Music has queued, when Music queued
  it after the file player reported the track. Music chose a stream for the
  next item 0.9 s and 0.8 s into the two tracks. An item queued before the
  report was queued behind some earlier track, and is not taken.

The file player's end is used only while Music's streaming player has
reported no item since the file player's report: an older report is of an
earlier play of the track. Without a scheduled end nothing is different. The
boundary is by `finish`, and only an item Music is buffering is written
ahead. That is where an account stands whose [log helper](#the-log-helper)
was installed before version 13 of the parser, until the helper is installed
again. The write is confirmed or corrected by the next item's decoder report,
as any write made ahead is. The session log's line about how far the track
before stood from its end when the next one showed, from `TrackChangeTiming`,
still goes by `finish`.

On Dec 25, 2026, with 0.10.0 on the Mac mini, one write was made by this
rule. A track at 44.1 kHz / 16-bit that the file player played was followed by
a streamed one at 44.1 kHz / 24-bit. By the log of `coreaudiod` the device
stopped 0.75 s before Music started the next track (`fpfs_StartTrackPlaying`)
and ran again 0.11 s later, and it did not stop again in the 12 s after that.
The write was confirmed.

The rule is tested against the records of the two tracks of Dec 24 as Music
logged them
([`FilePlayerReportTests.swift`](Tests/RateCueTests/FilePlayerReportTests.swift)).
The part in the app, which hands the end to the timing and to the pause, has
no test. Not seen: a change of sample rate at such an end; an item Music
queued in one stream and then started in another, which its decoder report would
correct inside the track; a queue changed during such a track, so that the
item queued is no longer what follows; and a file track followed by another
file track with this rule in place. In the records kept of Dec 24 the
streaming player queued the item that followed such a pair 0.8 s after the
second file began.

**Switching on a skip.** Part of the same option. A skip cannot be predicted
from the track's position, and the buffering record of the track skipped to
arrives with its decoder report, 32 to 43 ms before it over 16 skips. A
switcher that waits for that report changes the device after the track has
begun. On the three skips between 16-bit and 24-bit recorded on the Eitr 2 on
Dec 4, 2026, Core Audio logged RateCue's request 352 to 531 ms after the
decoder report and its call to the driver 568 to 751 ms after the report, so
that much of the track played before the device changed under it.

Music logs the command first: `play> cmd> skipNext command`, a whole record
with nothing else in it. Over 18 skips on Dec 4, 2026 the next item's first
decoder report followed it by 231 to 296 ms, and its buffering record, which
Music logged for 16 of them, by 193 to 264 ms. Over 69 records the log stream
delivered each within 9 ms of
Music writing it, and half within 1 ms. So when that record arrives, and it
is no more than 100 ms old, the switcher writes the format Music queued or
buffered for the next item, through the same guards and confirmation as a
write at a predicted boundary, with two differences described below: it does
not pause Music, and it does not ask Music anything. The format Music logged at queueing was
the format of the item's first report for all 46 items that had both on that
day. If Music plays something else, that track's decoder report corrects the
device as before; if the track has not changed after four seconds, the previous
format is restored. A skip made before Music has queued anything after the current
item, going back, and choosing another track are not covered: the decoder
report decides.

The first form of this write went through the pause and the check that a
write at a predicted boundary uses, and ran three times on the Eitr 2 on
Dec 4, 2026. RateCue decided 2 to 3 ms after Music logged each skip. Music
then answered nothing until the item skipped to had started. It logged the
pause RateCue had asked for 370, 371 and 730 ms after the skip, which was
105 to 125 ms after that item's first decoder report. In the first two runs
Core Audio logged the request 369 and 370 ms after the skip and called the
driver 585 and 587 ms after it; the readback came after the half-second
deadline, so the write was recorded as not completed although the device had
changed. In the third the write itself was past the deadline and was
refused, and the decoder report changed the device 1.5 s after the skip. In
all three the new track started, was paused a tenth of a second in, and
started again: worse than no write at all.

So a write on a skip now waits for nothing from Music. It is not paused,
whatever **Pause Music While the Device Switches** says. Its check takes
Music's playback from the sample already in hand, which is no more than two
seconds old and showed Music playing, and reads the devices and Music's
route again from Core Audio, which answers at once. On the one skip looked
at, Core Audio logged nothing for the device between the skip and RateCue's
request, and Music's output was still running when Core Audio stopped it for
the change, so the route should be confirmed at that moment. Core Audio
called the driver 216 to 223 ms after each request on that day. A request
made a few milliseconds after the skip should therefore reach the driver
about when the next item starts, 200 to 300 ms after the skip as a rule,
and not half a second into it.

This form ran seven times on the Eitr 2 later on Dec 4, 2026, on skips between
44.1 kHz / 16-bit and 48 kHz or 192 kHz / 24-bit, in both directions. RateCue
decided 1 to 4 ms after Music logged the skip. The write started 8 to 11 ms
after the decision in six runs and 24 ms after it in one, and returned at 16
to 34 ms. The readback showed the new format at 309 to 360 ms. The item's
first decoder report came 967 to 1,168 ms after the decision and confirmed
all seven. Music logged the item's buffering at the usual time, 202 to 262 ms
after the skip, so the item began to render only after the device had
changed.

A fifth skip in that session, from 48 kHz / 24-bit to 44.1 kHz / 16-bit, was
not acted on. After a step back Music queues the two items that follow, not
one, and when the nearer of them begins it queues nothing more. The item
skipped to had been queued two minutes earlier, while the track before the
current one was playing, and the tracker took a queued item for the next one
only if Music queued it after the current item began. Now, when Music has
queued nothing in the 2 s since the current item began, an item it queued
while the item before was playing, and that has not played, is taken as next.

Which of the two is next was settled on Dec 5, 2026. One is an item Music
has just made for the track it left, and it is next. The other is the item
after that, which Music had queued before and now selects a variant for
again. Music logs the two selections 7 to 11 ms apart, in either order. In
13 pairs that day whose earlier queueing is in the record, the new item was
logged second in eight and first in five. A skip forward followed seven of
the 13, and the new item was the one that played each time. The tracker used
to take the later of the two, which was right only when the new item came
second. It now takes an item made since the item playing began before one
that was queued earlier and selected again. If RateCue started after that
earlier queueing and has no record of it, it cannot tell the two apart and
takes the later, as before.

One more thing kept a skip from being written. Each attempt at an early
write marks its item, so that the loop does not try a predicted boundary
again on every pass, and a skip was refused for an item so marked. An item
that RateCue had wrongly taken for the next on one skip, and that needed no
change of device then, was therefore passed over when it really was next. A
write on a command no longer sets or reads the mark. A second write while
one is in flight or standing is refused as before.

**When a skip is taken to have come to nothing.** In versions up to 0.11.2 the
rule for a track's predicted end held for a write on a command too: a second
after the write, with Music still naming the track before and more than 1.5 s
of it left, the previous format was restored. At a track's end that finds a
listener who moved the track back. After a skip the track before nearly always
has more than that left, and Music can go on naming it until the next one is
heard. The first reports of the seven runs above, 967 to 1,168 ms after the
decision, lay on both sides of that second.

On Dec 27, 2026 the listener heard it (Mac mini, Eitr 2, release 0.11.2, a skip
from 44.1 to 96 kHz). In seconds from the logged skip, by Music's, Core Audio's
and RateCue's logs: RateCue decided at 0.002; the device was stopped from 0.05
to 0.75; Music, asked at 0.87, named the track before with 140.8 s to its end;
RateCue restored 44.1 kHz, and the device was stopped from 1.06 to 1.75; the
item reported at 2.15; and the device was stopped for it once more from 2.63 to
3.32, half a second into the track. In the records of `menu-status` for the
month to that day, 16 of 208 writes on a command had ended as
`trackChangeDidNotHappen`, all of them changes of sample rate, and Music had
gone on to the next track in each of the 16.

So for a write on a command `PreparedChange.isNotComing` waits for a look at
Music that began more than four seconds after the moment the next track was
expected at. An older look that is the last one, because Music has answered
none since, counts for nothing. In that month 147 writes on a command were
followed by a first report of the item. Of these, 46 came more than a second
after the decision, and all but one within 1.52 s; that one came after 3.72 s.
Two things still settle the write before that. Music names another track. Or
the track before has begun anew, as when the skip is taken back before the next
track is heard: Music has made an item since the write, and reports it while it
names the track the write was made in
(`DecoderLifecycleTracker.began(_:madeAfter:)`). That report then decides what
the device needs, as another track's does.

On a slow connection the next track can take longer than those four seconds, and
Music answers nothing until it begins. The first look that Music answers again
can fall between the track's start and its name, and has the track before. After
one skip that does no harm, since the item the write was made for has reported by
then. After two, the device was prepared for a track that is never heard. Through
0.11.5 RateCue then gave it back what it had, just as the track after that one
began, and set it once more at the next look. So the track before is believed
only when Music has answered every look for a second
(`TransientPlaybackObservationHold.answersSince`). A Music that ignores a skip
goes on answering, and the device is given back as soon as before. The
development Mac's trial of the mends for 0.11.6 found this. 560 made-up
listeners with a slow connection had 26 such writes, and have none now. It has
not been seen with the real Music.

The price is a skip that Music logs and does not act on, which was seen once in
a run of quick skips. The track before then plays on for some four seconds in
the other format, not for one, before the device is set back. All of this is
checked by `PreparedChangeTests.swift`. None of it has been seen in the running
app yet.

**Switching on a step back.** Part of the same option. Music's Previous
command restarts the item playing or, in its first seconds, goes to the item
before it. Music logs the command either way: `play> cmd> goBack command`. Of
the 19 logged on Dec 4, 2026, 11 restarted the item playing, which needs no
change of format; one came while Music was paused and nothing followed it;
and 7 went to the item before. For each of those 7 Music made a new item, and
the first record after the command was that item's variant selection, 332 to
492 ms after the command. The item's buffering record followed the selection
by 283 to 423 ms, and its first decoder report by 320 to 394 ms in six and
873 ms in one. Before this, the decoder report changed the device after the
track had begun, as on a skip.

So a step back record that arrives within 100 ms is remembered for one
second. An item starting, or starting again, a skip, or a lossy selection
cancels it. An item starting does not cancel it when Music's player logged
the command, which it does only when Music goes to the item before: the item
starting is then the result of an earlier command. That was found on Dec 5,
2026, on two steps back made 0.6 s apart. The item the first led to started
108 ms after the second command, the watch ended there, and the device
changed 338 ms into the track the second led to. If the next record is the
variant selection of an item Music has only just made, queued once and never
buffered or played, and the tracker takes that item as next, its format is
written at once, through the path a skip uses: no pause, and no question to
Music. The same confirmation and correction follow.

That covers going back in the last seconds of a track too, when Music has
already begun to buffer the next one. An item that Music makes after that takes
the buffered one's place, here and under **Up Next**: the listener has changed
the queue, skipped or gone back. Up to 0.11.5 the buffered item stayed next
until Music had begun to buffer or to play another. A track put next after such
a buffering did not show, and **Switch Ahead of Track Change** could set the
device for the wrong one. In StreamWatch's records from November 28 to December
28, 2026, Music made an item after such a buffering 67 times, and the buffered
item was not the next to play in any of them.

This path ran twice on the Eitr 2 on Dec 4, 2026, once from 192 kHz / 24-bit
to 44.1 kHz / 16-bit and once the other way. Music logged the selection 522
and 417 ms after the command. Core Audio logged RateCue's request 18 and 13
ms after the selection and called the driver 217 and 215 ms after the
request, which was 84 and 78 ms before Music logged the item's buffering.
Core Audio finished the change 280 ms after calling the driver in both runs,
and the item's first decoder report came 456 and 452 ms after that and
confirmed both. In RateCue's own record the write started 10 and 6 ms after
the decision, and the readback showed the new format at 309 and 300 ms. The
listener described the result as perfect.

A step back also writes a line to the session log that reads worse than it
is: "Switch deadline passed for …; late evidence was not applied." The track
gone back to was played earlier in the session. Until its new item reports,
the only decoder evidence recorded for it is its earlier item's, whose
deadline is long past, and the switcher declines it, as it should.

**Commands from outside Music's window.** Part of the same option, from
0.4.1 on. Through 0.4.0 they were not covered, and it was heard. On Dec 5,
2026 the listener skipped forward and back from the iTunes Remote app on iOS,
with **Switch Ahead of Track Change** on, and reported that playback
stuttered where the sample rate changed. The records show why. Music logs a
command
made in its own window twice: the record RateCue reads, `play> cmd> skipNext
command` or `play> cmd> goBack command`, and within a millisecond a record
from its player. For a skip that is `play> mpc> cmd> skipNext`. For a step
back it is `play> mpc> cmd> skipPrevious` when Music goes to the item before,
and `play> mpc> cmd> setPosition` when it restarts the item playing. That
held for all 29 skips and all 12 steps back made in the window between 09:34
and 14:27 local time that day, which is what the log still held, 39 of them
right after a record of Music's transport buttons. For a command from the
Remote app Music logged the player's record alone, 11 times in the minute
from 14:19:27: `skipNext` five times, `skipPrevious` four times and
`setPosition` twice. RateCue's log stream then asked for the window's record
only, so it saw none of them, and each track was followed from its decoder
report, after it had begun.

Six of those commands led to a track of another format on the Eitr 2, three
from 44.1 kHz / 16-bit to 96 kHz / 24-bit and three back. In the table, the
decoder report is the item's first, in milliseconds after Music logged the
command. The last three columns are Core Audio's records, in milliseconds
after that report.

| Music's record | To | Decoder report | RateCue's request | Driver called | Change finished |
| --- | --- | --- | --- | --- | --- |
| `skipNext` at 14:19:39 | 96 kHz / 24-bit | 230 | +434 | +652 | +947 |
| `skipPrevious` at 14:19:45 | 44.1 kHz / 16-bit | 773 | +376 | +594 | +885 |
| `skipNext` at 14:19:58 | 96 kHz / 24-bit | 289 | +612 | +830 | +1,132 |
| `skipNext` at 14:20:05 | 44.1 kHz / 16-bit | 243 | +463 | +680 | +954 |
| `skipPrevious` at 14:20:22 | 96 kHz / 24-bit | 838 | +289 | +504 | +798 |
| `skipPrevious` at 14:20:26 | 44.1 kHz / 16-bit | 681 | +361 | +578 | +864 |

So half a second or more of each track played before the device changed
under it, and the change was finished 0.8 to 1.1 s into the track. That is
what was heard as a stutter, and it is what a skip in Music's window did
before Dec 4. For each of the six the session log reads "Switching to … from
decoder evidence…" and then "Playback, route or device format changed after
readback.": Core Audio finished the change, and the check of continuity that
follows a write made on decoder evidence did not pass. Which of the three it
saw change is not recorded. The other five commands restarted the item
playing or led to a track of the same format, and nothing was written.

Commands made in Music's window in the same session were prepared ahead. Two
skips between the same two formats, 18 and 30 seconds after the last of the
six, were decided 3 ms and 1 ms after Music logged them, and Core Audio
finished the two changes 619 and 625 ms before the item's first decoder
report. Between 09:34 and 14:27, 16 skips and steps back made in the window
led to a track of another format, and Core Audio finished every one of those
changes before the item's first decoder report, by 94 to 932 ms.

The player's record gives the same notice as the window's. On the five skips
from the Remote app, the buffering record of the item skipped to followed
`play> mpc> cmd> skipNext` by 192 to 248 ms. On the three steps back that
changed the format, Music logged the variant it selected for the item 346 to
413 ms after `play> mpc> cmd> skipPrevious`, and the item's buffering record
646 to 793 ms after it. These agree with the figures the window's commands
gave on Dec 4.

So RateCue now reads the player's two records as well: `play> mpc> cmd>
skipNext` as a skip, and `play> mpc> cmd> skipPrevious` as a step back to the
item before. Each goes through the path the window's record uses, with the
same limits and the same confirmation. A command made in the window is acted
on at the window's record, as before, and the player's record of it is set
aside as the same command. A command that only the player logged is marked
as one. The status line reads "… ms after Music logged the skip from outside
its window…", the timing line reads "on a skip from outside Music's window",
and `predictedSwitch` carries `commandOrigin`: `window` or `elsewhere`. That
is as far as detection goes. A search of that minute's log, Music's and
other processes', found nothing that names the sender: the records around a
command from the Remote app are of the same kinds as those around one made
in the window, less the window's own. So RateCue cannot tell the iTunes
Remote app from another remote control, and does not need to.

The records of that minute are replayed in
[`TrackTransitionRegressionTests.swift`](Tests/RateCueTests/TrackTransitionRegressionTests.swift),
under "Captured 2026-12-05". Each of the eight commands from the Remote app
that led to another item comes to a decision to write the format of the item
that then played, 192 ms or more before that item began to buffer on a skip
and 300 ms or more before it on a step back. The skip made in the window
after them comes to one decision, not two. The replay stops at the decision.

The write first ran against the Eitr 2 later that day, from 15:07: 19
commands from the Remote app that led to a track of another format, ten
skips and nine steps back, among 44.1 kHz / 16-bit, 44.1 kHz / 24-bit and
96 kHz / 24-bit. All nine steps back were prepared. Core Audio logged
RateCue's request 373 to 480 ms after Music logged the command, which is
when Music selected the item, and finished the change 69 to 537 ms before
the item's first decoder report. Five of the ten skips were prepared too:
the request came 15 to 27 ms after the command, and the change was finished
76 to 631 ms before the report.

The other five skips were heard as hiccups. The new record was read in time
for each; what failed was older. All five were skips forward made after a
step back, when Music has two items queued, and RateCue took the wrong one
for the next, as described under **Switching on a skip**. Twice the item it
took had the format the device already had, so nothing was written. Twice
the item was the right one and still nothing was written: it had been taken
on the skip before, and by the code's reading it was passed over for the
mark that left. In those four the device changed 369 to 481 ms after the
item's decoder report and finished 871 to 995 ms after it. Once RateCue
wrote the other item's format, 44.1 kHz / 24-bit, ahead of a 16-bit track,
and corrected it 478 ms after the report. StreamWatch's rows from those
moments show the format RateCue expected next, and it was the other item's
each time. Both faults are corrected in the same build, and the records of
that minute are replayed in the same test file.

The corrected build ran from 15:22 on the same day. Of 39 skips and steps
back from the Remote app, 16 led to a track of another format. All 12 such
skips were prepared: the request came 9 to 29 ms after the command. Where
only the bit depth changed, between 16 and 24 bits at 44.1 kHz, the item's
decoder report came 567 to 681 ms after the command and the change was
finished 67 to 86 ms before it. Where the rate changed, to and from 192 kHz,
the report came 1,126 to 1,156 ms after the command and the change was
finished 611 to 628 ms before it. Three of the four steps back were
prepared, 68 to 477 ms ahead of the report. The fourth was the second of two
steps back 0.6 s apart, described under **Switching on a step back**, and is
corrected in turn. Four of the skips forward followed a step back, and each
was prepared. In all four the item for the track left was the one Music
logged second, the order the old rule handled too, so the corrected rule has
not yet met, on a DAC, the order that failed.

The build with that correction ran from 15:39 on the same day: nine commands
from the Remote app, six skips and three steps back. Four of the five skips
to a track of another format were prepared, the request 20 to 26 ms after
the command and the change finished 616 to 621 ms before the report. So was
the first step back, 477 ms before. Two changes were not in time.

The first was again the second of two steps back, 555 ms apart, and it did
not turn on the correction: no item started between the command and the
selection. This time the first step led to a 96 kHz track. Its format was
written 397 ms after the command, and that write was still standing,
awaiting the decoder report of an item that never played, when Music
selected the second's item 784 ms after the second command. A second write
is refused while one stands, so the decoder report changed the device:
requested 346 ms after it and finished 849 ms after it. Music reported the
item playing 317 ms after selecting it, and 333 ms on the earlier occasion.
The device takes about half a second, so a write made at the selection
would still have ended some 0.2 s into the track. The records are replayed
in the same test file as far as the tracker and the watch go: they consider
the write at the selection.

The second was a skip forward 2.6 s after that track began. Music logged
`ordered rendering` for the next item 236 ms before it logged the skip, and
reported the item playing 101 ms after the skip, where the other skips to a
track of another format took 1,142 to 1,162 ms. RateCue asked for the change
22 ms after the command, and it finished 399 ms after the report. Why Music
had the item ready is not known. It was seen once.

So two limits remain for commands from outside the window and from within
it alike: a second command while the write for the first is in flight or
standing, and a track that Music plays sooner after the command than the
device can change. In this run, too, no step back was followed by Music
logging the new item first, so the corrected choice of the next item has
still not met, on a DAC, the order that failed. Nor has the correction for
an item starting between two steps back been exercised on one.

Not looked at: other ways of commanding Music from outside its window, such
as the keyboard's media keys and Control Center. Nothing in these records
names the sender; that the 11 came from the Remote app is the listener's
report. Two more `play> mpc> cmd> skipNext` records without a window record
were logged earlier that day, at 11:25 and 14:07, and what sent them is not
known. A change of bit depth alone was not among the six. It goes through the
same path.

**Pausing Music while the device switches.** Off by default, and it applies
only to a write made ahead of a predicted track change, not to one made on a
skip:

```sh
"$ratecue" config set --midi-switch-pause on
```

Without it, Music keeps playing while the device changes format, so whatever
plays in that time is lost. With it, the write is decided 350 ms before the
predicted end of the track, whatever the Switch Ahead time is. After the last
guard has passed, the switcher reads Music's position, waits until 108 ms of
the track are left, reading the position again as that moment nears, and
pauses Music, which stops about a tenth of a second before the track's end.
It makes the write. When the readback shows the new format, or the write
fails, it moves Music to the end of the track it holds, with
`set player position`, and starts it: Music then ends that track at once and
begins the next from its start. What was left of the ending track is not
played. The cost is that tenth of a second and the silence, and Music shows
as paused for that moment.

Music is moved only when it shows that it holds the ending track near its
end. It has to answer paused, with the ending track as its current track,
and give two positions at least 30 ms apart that agree within 15 ms and lie
between 10 ms and half a second short of the track's end. And its log must
have reported no item starting since the write was decided. A pause that
reaches Music in a track's last moments is applied to the next track, and
for a quarter of a second Music's answers can still describe the track that
ended; moved then, the next track would jump or end. When any of this fails,
Music is started where it is, as it was through 0.9.1. While such a write is
under way the app asks Music nothing else: Music answers one Apple Event at
a time, and a question that waits its turn would move the pause. The rules
are in [`TrackEndHold.swift`](Sources/RateCuePlatform/TrackEndHold.swift),
and **The pause at the track's end**, below, has what they rest on.

Nor is Music moved to an end that is not its own `finish`. After a track the
file player plays, the pause is aimed at the end that player scheduled. On
Dec 24, 2026 Music's `finish` lay 1.80 s short of that end for one track and
about 3 s past it for another. What Music does with a player position past
its own `finish`, or with one at an end well short of it, is not known. So
where the two lie more than 50 ms apart, to either side, Music is asked the
same questions and then started where it stands: it plays the tenth of a
second that is left and goes on to the next track by itself. The session
log's line for the write then reads `(by the end Music's file player
scheduled, 1.80 s after Music's finish), pausing Music at the track's end and
starting it where it stops…`, with `before` where the end lies short of
`finish`. The timing line has `and not moved to the end`, which is `notMoved`
in `menu-status`. Within 50 ms the two are taken for one end, the earlier of
them, and Music is moved to it as for any other track, so it is never given a
position past its own `finish`. That was the case at the write of Dec 25, 2026:
the outcome was `movedToEnd`, and the pause was 293 ms long. Starting Music
where it stands, for ends further apart, has not been tried on a device.

Before pausing, the switcher confirms that Music is
the only process playing to the device. A paused Music may stop its own
output, so the write that follows requires only that Music plays nowhere else
and that no other process plays to the device. Music answers `player state`
from a value that trails its player, so RateCue first waits for Music to show
the pause, then sends `play` once and reads the state until Music reports
playing. Music that was stopped in the meantime is left stopped. RateCue
cannot tell its own pause from one the listener makes in the track's last
third of a second, while it waits for the moment to pause, and will start
Music again in that case, at the next track. If Music does not answer, it
stays paused, the session log says so, and pressing Play continues. Whether
the DAC behind the interface has locked to the new rate by the time Music
resumes is not known.

The option ran four times on the Eitr 2 on Dec 4, 2026, before the change of
scheduling described below: the first, third, fourth and fifth runs of the
table there. In the first and third the pause reached Music after the next
track had begun, 17 ms and 128 ms after its decoder report, so the opening of
that track played before the silence. In the fourth and fifth it came before
the track change. A pause that comes before the track change leaves the rest
of the ending track to play after the silence. On the first run Music stayed
paused until Play was pressed: about 400 ms after the pause it still answered
playing, and the resume then in use took that answer and sent nothing. The
wait described above was added before the third run. From then on Music
started again by itself, and RateCue saw it playing 369 to 612 ms after the
pause. For most of that time Music did not answer Apple Events while it
followed the device's change of format at the track change. In the three runs
since the change of scheduling the pause came about a quarter of a second
before the track change, and Music was playing again 270 to 366 ms after it.

RateCue now times each predicted write. The snapshot's `predictedSwitch` holds
the last one until the next replaces it: the lead setting, the age of the
playback sample the boundary was predicted from, and, in milliseconds after
the decision to write, the predicted boundary, the start and the return of the
write, the first readback that showed the new format, and the next track's
decoder report, and with the pause option when Music paused and resumed, how
much of the ending track was left when it stopped
(`pausedBeforeEndMilliseconds`, by Music's position), and what became of the
pause (`pauseOutcome`: `movedToEnd`, `nextTrackStarted` or `notMoved`).
`pauseAimedAtTrackEnd` is true for such a write, which the lead setting does
not place. A
write that started after the decoder report landed inside the next track. A
write made on a skip or a step back also holds when Music logged the command
and `commandOrigin`: `window` when Music's window logged it, `elsewhere` when
only its player did. The same figures go to the session log as "predicted
switch timing" and to **Copy Diagnostics** as "Last predicted switch".

Five predicted writes were recorded on the Eitr 2 on Dec 4, 2026, with a
150 ms lead, before the change of scheduling described below. Each changed
only the bit depth at 44.1 kHz. Times are milliseconds after the decision to
write.

| Run | Predicted boundary | Write started | Readback | Decoder report | Music paused | Music resumed |
| --- | --- | --- | --- | --- | --- | --- |
| 1: 16-bit to 24-bit, pause on | +14 | +169 | +243 | +152 | +169 | Not until Play was pressed |
| 2: 16-bit to 24-bit, pause off | +184 | +115 | +220 | +350 | | |
| 3: 24-bit to 16-bit, pause on | +17 | +329 | +418 | +201 | +329 | +846 |
| 4: 16-bit to 24-bit, pause on | +76 | +139 | +231 | +306 | +139 | +508 |
| 5: 24-bit to 16-bit, pause on | +159 | +156 | +264 | +765 | +156 | +768 |

Where Music was not paused first, the next track's decoder report came 138 to
184 ms after the predicted boundary, so the track begins later than the
prediction says. Only the second write was complete before the next track
began: its readback came 130 ms ahead of the decoder report. The first and
third were decided 14 and 17 ms before the predicted boundary instead of 150,
and their writes started 17 and 128 ms after the decoder report. In the fourth
and fifth runs Music was paused before the next track began, which holds that
track back.

The lateness had two causes, and both were removed after these runs. The loop
used to wake when the write was due and then read Music afresh, which took
about 140 ms, so the decision was that much late unless a pass happened to end
at the right moment. It now decides at that moment on the sample it already
holds, and times the sample before so that it is in hand 30 ms earlier. And
the check before the write took a full sample of seven Apple Events, each
about one display frame, which came to between 115 and 329 ms. Before a
predicted write the switcher now reads only the player state and the track's
persistent ID, two Apple Events, and the track's sample rate when the ending
track is no longer the current one. The route and the device are read from
Core Audio as before.

Three writes were recorded after the change, on the same hardware on Dec 4,
2026, with the same lead and the pause on.

| Run | Predicted boundary | Write started | Readback | Decoder report | Music paused | Music resumed |
| --- | --- | --- | --- | --- | --- | --- |
| 6: 16-bit to 24-bit | +164 | +41 | +134 | +616 | +41 | +311 |
| 7: 24-bit to 16-bit | +168 | +69 | +169 | +660 | +69 | +420 |
| 8: 16-bit to 24-bit | +168 | +67 | +184 | +675 | +67 | +433 |

Each was decided 164 to 168 ms before the predicted boundary, and the check
before the write took 41 to 69 ms. The readback showed the new format 134 to
184 ms after the decision, and the next track's decoder report came 482 to 491
ms after that readback. In the sixth run Music received `play` 247 ms after
the pause, and its audio ran again about 0.3 s after it stopped. The last
quarter of a second of the ending track then played before the next track
began. No run has been made since the change with the pause off.

Nine more were recorded in a listening session later that day, after a
restart of the Mac, with the same settings. Four changed the sample rate
between 44.1 kHz and 96 kHz and five changed only the bit depth. Each was
decided 167 to 169 ms before the predicted boundary and confirmed by the next
track's decoder report. Music was paused, and the write started, 29 to 76 ms
after the decision. The readback showed the new format 355 to 397 ms after
the decision, about 0.3 s after the write where it had been about 0.1 s
before the restart; the cause is not known. Music was playing again 397 to
425 ms after the decision in seven runs, and 658 and 1,048 ms after it in the
other two. The next track's decoder report came 887 to 931 ms after the
decision where only the bit depth changed, and 1,195 to 1,284 ms after it
where the rate changed. The listener described these transitions as smooth.

**The pause at the track's end.** Through 0.9.1 the pause went out as soon as
the write was decided, the Switch Ahead time before the predicted end, and
Music was started again where it had stopped. On Dec 20, 2026, on the Mac
mini with the Eitr 2, with 0.9.1, a 150 ms lead and the pause on, the
listener heard a stutter at a change from a 96 kHz / 24-bit track to a
44.1 kHz / 16-bit one, played the change again and heard it again. The first
of the two tracks is a gapless one: on its album it runs on into the next
track, so it has sound to its last sample. Here another track followed it.
Music's log gives the same account of both:

| | First time | Played again |
| --- | --- | --- |
| Left of the track when the pause was applied | 163 ms | 147 ms |
| Silence, from the pause until Music's audio ran again | 0.86 s | 0.88 s |
| What was left then played, for | 0.16 s | 0.16 s |
| Gap before the next track began | 0.11 s | 0.11 s |

Nothing was logged as an overload or a dropout: Music played what the pause
had left. All eleven pauses RateCue made that afternoon left 144 to 183 ms of
the ending track to play after the silence, which lasted 346 to 385 ms where
only the bit depth changed and 855 to 882 ms where the rate changed.

It was reported at this one change. The listener's reading of why is that it
takes two things together: a change of rate or bit depth, and a gapless track
followed by a track that does not continue it. The records fit that. Every
one of the eleven changes left its part of the track to play, and a track
that ends in silence leaves a part that is silent. Between two tracks in one
format the device does not change and Music is not paused, so a gapless album
played through is not touched.

What Music does with a pause near a track's end was then measured with a
harness outside RateCue that sends Music the Apple Events RateCue sends,
between two 44.1 kHz / 16-bit tracks, so that the device did not change:

- A pause that reached Music about 20 ms before the track's end was applied
  43 ms later, 23 ms into the next track. Started again, Music went on from
  0.13 s into that track, so about a tenth of a second of it was skipped. A
  second pause aimed 20 ms before the end went the same way.
- Pauses applied 67 and 99 ms before the end held the track.
- A held track moved to its `finish` with `set player position` stayed
  paused there. The command returned in 3.4 ms, and Music logged the move as
  complete 58 ms after the command. On `play` Music ended the track 0.11 s
  later with under a millisecond of it played, recorded that the item had
  played to its end, and began the next track from its start about 0.2 s
  after `play`.
- Music's answers trail a pause. Asked at once, it took 142 and 180 ms to
  answer `player state` and said playing, and the first position it gave ran
  on past the track's end. After a pause that was applied to the next track
  it still gave the track that had ended, at its end, 145 ms later, and the
  next track, paused, 70 ms after that. A read of `player position` took
  about 4 ms, and up to 20 ms in a track's last seconds.
- `finish` was the end of the track's audio, cut to the millisecond, for both
  tracks looked at. Both were streamed. For a track Music's file player plays
  it is not always:
  [The end of a track the file player plays](#the-end-of-a-track-the-file-player-plays).

The same change of track was then played on a build of the source of 0.9.2,
which has the pause at the track's end:

```text
pause aimed at the track's end; decided 382 ms before the predicted boundary
from a sample 139 ms old; Music paused +323 ms, 88 ms before the track's end,
and moved to the end; write started +323 ms, returned +335 ms; readback
+552 ms; Music resumed +1326 ms; decoder report +1414 ms; confirmed
```

By Music's log the pause was applied 83 ms before the track's end. The move
to the end was asked for 317 ms after the pause, once the readback had shown
44.1 kHz / 16-bit. Music completed it 575 ms later, a tenth of a second after
the device's IO ran again, and took `play` at once. The ending track ended
0.1 s after that with under a millisecond of it played, and the next track
began from its start 1.10 s after the pause. In the two changes of the table
it began about 1.14 s after the pause, by way of the silence, the rest of the
ending track and the gap. So the change takes as long as it did, and is one
silence.

The listener then played the change once more on that build, from 12 s before
the first track's end:

```text
pause aimed at the track's end; decided 368 ms before the predicted boundary
from a sample 314 ms old; Music paused +311 ms, 93 ms before the track's end,
and moved to the end; write started +311 ms, returned +324 ms; readback
+516 ms; Music resumed +1267 ms; decoder report +1355 ms; confirmed
```

Music's log gives the same 93 ms. The move was asked for 308 ms after the
pause and completed 581 ms later, again a tenth of a second after the
device's IO ran again, and the next track began from its start 1.06 s after
the pause.

What is still played of the ending track is the part between `finish`, which
Music gives in whole milliseconds, and the last sample: a third of a
millisecond of this track.

A change of bit depth alone was seen with the pause at the track's end on
Dec 25, 2026, after a track Music's file player played: Music was moved to the
end, and the pause was 293 ms long.

Not seen with the pause at the track's end: a pause that came after the
track's end, which the tests hold from the harness's records; any change of
sample rate but this one, played twice; and a track whose `finish` is not
where its audio ends. Two such tracks were found
in the records of Dec 24, 2026, both played by Music's file player. No write
was made ahead of either, so Music was not paused. For such a track the pause
now goes by the file player's end and does not move Music to it, as above,
and that has not been tried.

Two limits remain. The record ends at the readback, which is Core Audio
reporting the new format; when the DAC behind the interface plays again is
not visible to RateCue. And StreamWatch still reads the device's sample rate
only every 10 seconds, and saves a row of RateCue's snapshot only when one of
the fields it tabulates changes. The device's format, the switcher's status
and `predictedSwitch` are not among those fields. A saved row holds the whole
snapshot, so the record is kept whenever a row is saved after the write
settles, which is usual in the seconds after a track change but not certain
until the collector saves a row when `predictedSwitch` changes.

**Switching for the stream Music steps up to.** Off by default, and it does
not need Switch Ahead:

```sh
"$ratecue" config set --midi-switch-step-up on
```

Music does not always start an item in the best stream it lists for it. When
its own estimate of the connection is low as it prepares the item, it chooses
a lesser stream that will start sooner, and switches to the best one once the
item is playing and it has measured the connection. The decoder then reports
a new rate inside the track, the switcher follows it, and the device changes
format while music plays. With this option the device is given the format of
the better stream when the track starts, and is already there when Music
steps up.

What Music logs. When it chooses a stream for an item it writes one long
record, in pieces of about a kilobyte, each headed `<<HLS-FASB>> fasb_log:
[0x761ca3ea00:I/VZU.01]` with the address of its selector and the item's
tag. The record lists the filters Music applied, each with the streams it let
through, then the streams on offer and the one left:

```
    Hw==      5 ->  5: |--> Leaf: [PassthroughFilter <MonitorPassThoughFilter: 0x…> priority: 601 Total Alternate 5]
    HQ==      5 ->  4: |--> Leaf: [FigSimpleAlternateFilter <StartupScore:0x…> priority:555 AudioOnly hasAudioScore]
    HQ==      4 ->  4: |--> Leaf: [FigSimpleAlternateFilter <HighestRankingScore:0x…> priority:460]
    BA==      4 ->  1: |--> Leaf: [FigSimpleAlternateFilter <FinalSelectionHighestBitRate:0x…> priority:200]
  …
    <FigAlternate( 1):[0x…] [Peak/Avg 3343118/3236423] [AudioOnly] [AudioGroup audio-alac-stereo-96000-24] [alac] [StableID …]>
    <FigAlternate( 2):[0x…] [Peak/Avg 1892549/1793886] [AudioOnly] [AudioGroup audio-alac-stereo-48000-24] [alac] [StableID …]>
```

The first field of a filter line is the set of streams it let through:
base64 of a number whose bit *n* stands for `FigAlternate( n)`, least
significant byte first. The record says so itself. `Hw==` is all five
streams, `HQ==` is all but stream 1, and `BA==` is stream 2 alone. Here
`StartupScore` removed stream 1, the 96 kHz one, and the last filter kept the
highest bit rate of what was left. Every field is one Music logs as public.
The record is not documented by Apple.

How RateCue reads it. `StreamChoiceAssembler` in
[`StreamStepUp.swift`](Sources/RateCuePlatform/StreamStepUp.swift) puts the
pieces together, from the one holding `<FigAlternateSelectionBoss:` to the
one ending `LOG COMPLETE`, and reads a record that leaves one stream of an
audio item. The stream Music is expected to go to is the one with the highest
peak bit rate among those `StartupScore` was given, because that is what the
last filter keeps once nothing is removed. It counts as set aside only when
`StartupScore` removed it, the count beside each filter agrees with its
streams, every stream the filter was given is in the list, and the stream is
lossless at a rate no lower than the one chosen. The record names the item by
its tag alone, so the tracker keeps the reading beside its items, and gives
it for an item only when the record was logged no more than a second before
the item's first record: Music logs it a millisecond before the selection
that makes the item, and uses a tag again over time. When Music switches the
item, it logs the record again with no `StartupScore` filter and only the
stream it went to. The tracker then holds nothing set aside, unless the stream
Music went to is a lossless one lesser than the stream set aside: that is a
step on the way, and what was set aside stands. On Dec 23, 2026 Music took an
item from `audio-stereo-256` to the 48 kHz lossless stream and then to the
192 kHz one it had set aside, 1.1 seconds apart. The stream Music chose to
start the item need not be lossless. Its label then gives no rate, and the
reading has the stream set aside with no chosen rate and depth. That is read
for `audio-stereo-256`, `audio-stereo-128` and `audio-HE-stereo-64` only. A
Dolby Atmos stream is not read that way, nor a `-binaural` or `-downmix`
stream made from that mix.

A stream Music had chosen before counts as set aside too. Music chooses again for
an item that waits its turn. On Dec 27, 2026, it had chosen the 96 kHz stream for
the next item, and chose again while it was paused. It had just measured 2 Mbit/s,
and its `MeasuredBitrateCap` filter left the 48 kHz stream as the best. That is not
`StartupScore`, which removes a stream so that the item starts sooner. The item
began at 48 kHz once the music went on, and Music went back to 96 kHz 6 seconds
in. The selections alone tell this (`streamLeft` in
[`DecoderLifecycle.swift`](Sources/RateCuePlatform/DecoderLifecycle.swift)): the
stream set aside is the best lossless one Music selected for the item before the
item began, when the last one it selected by then is a lesser one. It is asked for
only where the long record names nothing set aside. The selections are kept when
RateCue is restarted, and the long record is not. An item that begins in a Dolby
Atmos stream has none. Nor has one that Music has since taken to a stream that is
no step on the way back up. In a month's records of that Mac 12 tracks began in a
lesser stream than Music had selected for them before. Eight played on, and each
went up to it again, 12.3 to 35.4 seconds in. The listener left the other four
after 7 to 25 seconds. What the records do not say is why. A listener who lowers
the quality in Music's settings while an item waits its turn has it begin in the
lesser stream and stay there, with the device at the better one's format for the 45
seconds below.

Once Music has logged its choice of the stream
set aside, `setAside(for:)` gives nothing, and `stepUpTarget(for:)` still
gives the stream: the switcher asks the second, because an item's first
decoder report can be weighed after that record.

What the switcher does with it. For an item whose chosen stream is the one it
is about to play or has just reported, the format written is that of the
stream set aside: in the write Switch Ahead makes before the item, and in the
write made from the item's first decoder report. The guards and deadlines of
those writes are unchanged. When the device already has that format, nothing
is written. From then on `StepUpWait` holds the item. While the decoder
reports the stream the item began in, or a lossless stream between that one
and the stream set aside, the device stays where it is for up to
45 seconds from the item's start. When the decoder reports the stream set
aside, the wait ends and nothing is written. When it reports any other
stream, the wait ends and that report is applied as any other. When the 45
seconds run out, RateCue writes the format the decoder reports, under a
deadline that runs from that moment: a change inside the track. A reading of
Music's panel names the stream the track plays now, and does not set the device
back while the wait lasts. An item is
waited for once. The 45 seconds are from StreamWatch's record of the Mac mini
between Nov 27 and Dec 18, 2026: for the ten tracks that reached 88.2 kHz or
more by stepping up, the decoder reported the full rate 8.0 to 35.4 seconds
into the track, and within 18.5 seconds for nine.

Where it shows. **Up Next** adds `; Music set aside 96 kHz / 24-bit`, with
the option on or off. The session log has `Preparing 96 kHz / 24-bit (the
stream Music set aside; the track begins at 48 kHz / 24-bit) for the next
track…`, or `Switching to 96 kHz / 24-bit for the stream Music set aside; the
track began at 48 kHz / 24-bit…` for a write made from the decoder report,
then `Music stepped up to 96 kHz / 24-bit 13.4 s into the track; the device
was already set for it.` or `Music did not step up to 96 kHz / 24-bit within
45 s; the device follows the decoder.` While the wait lasts the status line
reads `Device is at 96 kHz / 24-bit for the stream Music set aside; track is
48 kHz / 24-bit`. The snapshot's `predictedSwitch` gains `startsAtRateHz` and
`startsAtBitDepth` for such a write, and its outcome is `confirmed` when the
track begins in either stream. **Copy Diagnostics** has the line **Switch for
the stream Music steps up to**. The display is not affected.

The same as values, for a script or an assistant. `menu-status` gives
`setAside` in `upcoming`, with `rateHz` and `bitDepth`, whenever **Up Next**
names a stream set aside. It gives `stepUpWait` for as long as the wait lasts:
`rateHz` and `bitDepth` of the stream the device is set for, and
`startsAtRateHz` and `startsAtBitDepth` of the stream the track began in.
`startsAtBitDepth` is absent when that stream is not lossless, and null in the
tool's answer. The
MCP tool `ratecue_get_format` returns both. They are new in 0.9.1. In 0.9.0 the
wait was given in words alone: the status line, the session log and
`midiSetupStatus` in `menu-status`. `ratecue_get_format` passes on no free
text, so it gave a 48 kHz track on a 96 kHz device with nothing to say that
was meant. `stepUpWait` is there from the write made for the item, which can
be up to a second before the track begins, and for that second the track on
display is still the one before.

```sh
"$ratecue" menu-status | jq '{track: .displayRateHz, device: .deviceRateHz, stepUpWait, next: .upcoming}'
```

What was seen, on a Mac mini with macOS 27.3 on Dec 18, 2026. Music prepared
the item `I/VZU.01` at 10:26:39 AM, 56 seconds after playback resumed from a
14-minute pause, and logged its estimate of the connection as 8,051 kbps. It
chose 48 kHz / 24-bit as above. The track began at 10:30:36. At 10:30:41,
5.3 seconds in, Music logged `Try to switch up` with 83 Mbit/s measured, and
`starting switch up` from the 48 kHz stream to the 96 kHz one. Its decoder
reported 96 kHz at 10:30:49, 13.4 seconds in, and RateCue changed the device
half a second later, which the listener heard. The second track after a pause
of 2 h 40 min had stepped up the same way at 9:11 AM, with the device changed
about 13 seconds in. Music's record of preparing that item was not in the log
when it was read at 10:45. Both of the first item's records are in
[`StreamChoiceFixtures.swift`](Tests/RateCueTests/StreamChoiceFixtures.swift)
as logged.

What has been checked, and what has not. The parser was run over a capture
of Music's log from 9:07 to 10:45 that morning, about 1,500 lines. It gave 18
records for audio items, one with a stream set aside, and nothing for the
records of video items, which Music logs for animated artwork. The
tests hold the reading, the tracker's keeping of it and the wait
([`StreamStepUpTests.swift`](Tests/RateCueTests/StreamStepUpTests.swift)).
No write for a stream set aside was made that day. A build of this source ran
with the option on from 11:28 AM on the same Mac: Music chose a
stream for 49 tracks before it was paused at 4:32 PM, and set none aside. The
first two writes were made on Dec 23, 2026, by a build that also takes a start
in a stream that is not lossless, at 5:14:18 PM and 5:17:16 PM, each for the
first track played after Music was reopened. At the second the device went
from 44.1 kHz / 16-bit to 192 kHz / 24-bit once, 0.37 seconds into the track,
and Music's decoder reported that stream 8.4 seconds in. Nobody has said how
either start sounded. On Dec 27, 2026, at 12:08:23 PM, 0.11.2 made one for a track
that began in a lossy stream at 44.1 kHz: 44.1 kHz / 16-bit, and Music stepped up to
it 13.0 seconds in. No write has been made for a track that begins in a lesser
lossless stream, and none yet for a stream Music had chosen before. The
part of the option that lives in the app, which chooses the format and ends
the wait, has no test. The rule for which stream Music goes to rests
on one item. How often Music sets a stream aside and does not step up is not
known. An account that reads Music's records through the
[log helper](#the-log-helper) needs the helper installed again, since the
helper asks the log for the records named when it was installed: `log-helper
install`.

**What the session of December 4, 2026 found.** Six things, in the order
they came up. The detail of each is in the paragraphs above.

| What was heard or seen | What the records showed | What changed |
| --- | --- | --- |
| Amber `≈` on the first two tracks after a restart of the Mac | Music began each on a lower variant and moved to 192 kHz and 96 kHz seconds in, while its scripting track rate stayed at 48 kHz | Music's track rate is asked once for each item. A later change inside the item is confirmed by the variant Music switched it to |
| A brief stutter on a skip to a track of another format | The decoder report came first, and Core Audio called the driver 568 to 751 ms into the track | The format queued for the next item is written when Music logs the skip, about 200 ms before the item starts |
| The first form of that write made skips worse | Music answered nothing until the item had started, and the pause reached it 105 to 125 ms into the track | A write made on one of Music's commands neither pauses Music nor asks it anything |
| Natural and fast-forwarded changes were interrupted after going back a track | For an item it had queued again after a step back, Music logged the start of buffering without naming a variant, so **Switch Ahead of Track Change** never armed | The record that orders rendering is read, and the variant Music queued stands in |
| In the log only: one skip after a step back changed the device late | Music had queued that item while the track before the current one played, and queued nothing after | Such an item is taken as next once 2 s have passed with nothing queued |
| Going back to the previous track changed the device after the track began | Music logs the variant it selects for that track 283 to 423 ms before the track starts to buffer | That format is written as soon as it is logged |

Each is replayed from the recorded log lines in
[`TrackTransitionRegressionTests.swift`](Tests/RateCueTests/TrackTransitionRegressionTests.swift),
under "Captured 2026-12-04".

Not settled by that session:

- Core Audio called the driver 214 to 223 ms after each of the twelve requests looked at. That wait is not RateCue's, and it sets how early a write has to be.
- Since the restart of the Mac the readback shows the new format about 0.3 s after the write, where it had been about 0.1 s. The cause is not known.
- With the pause on, two changes from 96 kHz / 24-bit to 44.1 kHz / 16-bit at natural boundaries each took about 1.05 s to resume, where most took about 0.4 s. The cause is not known.
- About 5 s after several track starts the session log shows "Holding current playback through transient Music observation failure". It predates this work and did not change the menu.
- Choosing another track by hand, a skip made before Music has queued anything after the current track, and going back in the last seconds of a track are still followed by the decoder report, after the track begins.
- No run has been made at a natural track change with **Switch Ahead of Track Change** on and the pause off since the change of scheduling.

Found since, on Dec 5, 2026: through 0.4.0 a skip or a step back made from the iTunes Remote app was also followed by the decoder report, after the track began, and playback stuttered where the format changed. From 0.4.1 on RateCue reads the record Music's player logs for such a command. **Commands from outside Music's window** above has the records.

This module does not qualify catalog source format.

In code ([`MIDISetupSwitcher.swift`](Sources/RateCuePlatform/MIDISetupSwitcher.swift)), `decide` returns one reason for every candidate: `disabled`, `unavailable`, `wrongTrack`, `routeUnconfirmed`, `unsupportedDevice`, `unsupportedRate`, `tooLate`, `alreadyAligned`, `streamDropped`, `roomLater` or `ready`. Only `ready` carries a write request. The type also declares `wrongRate`, which `decide` does not return. `unavailable` is a device that gives no format, as one may while it changes to another: the decoder's report is then weighed again at the next look, until there is an answer.

A write that has gone out cannot be called back. When the track changes while one is under way, as on a skip in a track's first quarter of a second, RateCue gives it up, and nothing that comes of it counts. The device can take that format all the same, a moment after the new track was weighed against the one it had before. Through 0.11.5 it then stayed at it for the whole of the new track, or that track's own write was refused because the device was no longer where RateCue had seen it. `LateWrite` remembers the format that was given up, for two seconds, and a look that finds the device at it has the track weighed again. The made-up device found this: with a Music that answers in 10 ms, on a skip made 140 to 190 ms into a track.

It remembers a write whose half second is over before the device is there, too. On such a skip Music gives no answer while it goes to the next track, so the write can go out with little of that half second left. A device that gives its old format until it has changed is there after it, and the next track has been held against the old format by then. Of 7,260 made-up skips in the first 0.6 s of a track, 210 left the device at the skipped track's format, all of them with a change that takes 0.3 s or longer. With the mend none does. This one came to light by putting faults into the switcher on purpose: with one of them no test failed any more, and once the case that was missing had been added, the switcher as it was failed too.

A write made ahead of a change of tracks has a second thing to put right. With **Switch Ahead of Track Change** on, a device that was set for the next track is set back where that track does not come: Music ignores a skip now and then, and a listener can move back in a track's last moments. That holds for a write that was confirmed. One that was not confirmed within its half second counted as not done, and a device that needs longer was at the next track's format a moment later all the same, for the rest of the track. So `LateWrite` also keeps what the device had before (`ahead`). From the look that finds the device at the new format, the write stands as a confirmed one does, and the same rules set the device back. The development Mac's review found this for a skip in a track's first moments, and a trial of the same skip later in the track showed the rest.

And it is set back only while the track plays, since nothing is written in a pause. Where the listener paused just as the device was to be set back, that was the end of it through 0.11.5, and the device had the next track's format once they pressed play. What was prepared now stays on record until something has been written, and the device is set back once the track plays on.

A write that was not made is another matter. Just before each write `MIDISetupSwitcher` asks Music and Core Audio once more, and writes nothing where Music gives no answer, plays to no device or has gone to another track. Through 0.11.5 the track counted as dealt with all the same. Where the next look showed it as before, on the same device, that device kept its old format for as long as the track played. Now the track is weighed again at that look, until its two seconds are over. The session log then has `Playback changed or the switch deadline expired.` and another `Switching to` after it. The development Mac's review found this with a made-up Music that had no device for 20 ms, or no answer, just then.

A Music that gives no answer for a moment as a track begins could cost the track its format, too. Two looks in a row that come to nothing are taken as the one before them (`TransientPlaybackObservationHold`). After a third there is no playback to go by, and through 0.11.5 RateCue then waited a second for the next look, however lately an item had begun. The first of the three can be the look in which the track changed, and a question waits 0.35 s for its answer, so three quarters of a second were enough. The look after that wait saw the track when its two seconds were as good as over, and the device kept its old format for as long as the track played. While an item has begun in the last 2 s that no track has claimed, the next look now comes after 40 ms at most there as well (`pace`).

The Mac with the DAC measured on Dec 29, 2026 how long the real Music takes. In ten minutes two of its answers took 0.83 s, about five and six seconds into a track, where nothing comes of it. A silence of that length just as a track begins has not been seen. The development Mac's review tried one with a made-up Music, at 25 moments from 0.4 s before a track began to 0.8 s after it, with RateCue's looks at eight places against the start and on two made-up devices, once where the track followed by itself and once after a skip. With **Switch Ahead of Track Change** off the device was wrong for the track in this many of the 800 cases:

| How long Music gave no answer | Just before this was mended | Now |
| --- | --- | --- |
| 0.5 s | 0 | 0 |
| 0.75 s | 14 | 0 |
| 0.83 s | 28 | 0 |
| 1.2 s | 202 | 0 |
| 1.5 s | 310 | 28 |
| 1.8 s | 388 | 196 |

What is left are silences that end when the two seconds are nearly over. With that option on, at 300 and at 500 ms, none of the cases went wrong, before or now.

After a skip that is taken back at once, Music starts the same track over, with another item. Through 0.11.5 two rules stood in the way of its format. When the position has gone back and an item has begun that no track has claimed, a look waits up to 1.5 s for Music to show another track (`trackChangeHold`). Here none comes, and with **Switch Ahead of Track Change** on the write for the track then missed its 2 s. So there is no wait where the item that began last is of the same entry of Music's queue as one recorded for the track (`beganAnew`). Nor is there one in the look after the first that showed the track, where that one had the position of the track before: the track has not gone back, it has only just come. And in a track's first half second the position has hardly moved, so the epoch is the one it was, and what had been done for the item before counted for the new one. An item that Music has made since the last attempt gets one of its own. The development Mac's review of the mends for 0.11.6 found both with made-up listeners, for a step back made within half a second of the skip.

A third thing stood in its way. A look between the two tracks can have the next one's name and no position with it. `MusicPlaybackLogAnchor` then kept the start of the first play for the track that begins anew, RateCue took that play's report, and found it too late to set the device. The start kept is over now as soon as another track is shown. The made-up device showed this at one moment in 50, once its Core Audio told of nothing that had not changed. It has not been seen with the real Music: none of the 78 changes of tracks in the session logs that one Mac kept from Dec 23 to 28, 2026, had such a look.

And the listener can move along the track just as it starts over. No look has seen it at its start then, and the position says nothing of when that was. RateCue went on by the item of the first play, and with **Switch Ahead of Track Change** on the device stayed at the next track's format until the track ended. The new item is of the same entry of Music's queue, and an entry is one track. So the first look that began after the item did records it as the track's, wherever the position is (`recordItemStartedAnew`). On a slow connection, where the next track had not begun at all, that also gives the device back as the track starts over, and not some seconds later. In one Mac's records of Nov 28 to Dec 28, 2026, a further item of an entry reported 54 times within three hours of the one before: each time at the same sample rate, and 51 times in the same format. In the other three one of the two was the lossy stream.

A look that waits for another track is taken as the one before it. So is one that Music does not answer, and one that finds Music paused by RateCue itself. That goes for what Music says. The devices are as the look itself found them (`PlaybackSample.with(outputs:)`), since RateCue can have set one in the meantime. Through 0.11.5 they were those of the look before, too. After two quick skips with **Switch Ahead of Track Change** on, RateCue could then find the device "already at" a format it had just left, and write nothing for the track.

The two seconds within which a track may set the device are its own, and not those of a pause. RateCue notes which stream of which item in Music's queue it has set the device for, or found that it need not (`answeredStream`). Until it has, the pauses it sees are taken off the time that the stream has had (`SeenPauses`): those in about the first third of a second of a track, or of a better stream inside one. A stream that has been dealt with stays so, and what somebody sets by hand in a pause is left.

A pause that RateCue did not see begin counts as time that was played. So the device is not changed for a track whose start RateCue reads in Music's log once it is opened, whether that track plays then or is paused.

Through 0.11.5 a pause of two seconds or more used the two seconds up, and any made-up device stayed at the format it had:

| Made-up trial | Wrong just before this was mended | Now |
| --- | --- | --- |
| 6,120 pauses and moves in a track's first second | 272, all with **Switch Ahead of Track Change** off | 0 |
| 1,386 skips in a track's first 0.4 s and a pause of four seconds soon after, with the option off | 143 | 0 |
| The same with the option on | 247 | 0 |
| 2,624 pauses about the moment at which Music goes on to another stream inside a track | 114 | 0 |
| 1,408 times two pauses of three seconds, one soon after the other, in a track's first moments | 512 | 0 |

With the option on, the skip has to come before Music has named the next track, so that RateCue has nothing to set the device for ahead of it. The made-up Music names it 0.6 s after a track begins.

**Several deeds in quick succession** found ten more faults: skips, steps back, moves along a track, a pause, a track put next, one within a fraction of a second of the other. RateCue then has one look between two of them, or none, and weighs what Music logged against what the last look had. The rules that mend them stand where they belong, in this section and in those on the decoder's records.

The timing constants not given above:

| Constant | Value |
| --- | --- |
| Readback polling after a write | Every 10 ms, until the deadline. An answer counts when it was asked for by then |
| Continuity check | Playback, route and device format observed again every 20 ms, and confirmed within 2 s of the readback |
| Time for a change the listener asks for by turning on **MIDI Setup Switcher** or **Match Bit Depth**, or by changing **At Least 24 Bits When Music Changes the Level** | 2 s from the look that weighs the track by it |
| Left of a track when such a change is left to the next one | Under 2 s |
| For how long a write that was given up is looked for on the device | 2 s |
| Youngest buffering record a prediction may use | 1 s; a younger one belongs to a skip |
| Oldest playback sample a prediction may use | 0.5 s |
| Oldest playback sample a predicted write is decided on without reading Music again | 0.45 s |
| Time the last sample is in hand before a predicted write is due | 30 ms |
| Longest lead before the predicted boundary | 1 s |
| Grace after the predicted boundary | 0.25 s |
| Oldest skip record a write is made on | 0.1 s |
| Furthest apart the window's and the player's record of one command may be | 20 ms |
| Oldest playback sample a skip is acted on | 2 s |
| Expected start of the track skipped to, after the skip record | 0.2 s |
| Latest variant selection taken as the result of a step back, after the command | 1 s |
| Expected start of the track gone back to, after its variant selection | 0.3 s |
| How long nothing must have been queued since the current item began before an item queued earlier is taken as next | 2 s |
| Furthest apart the end Music's file player scheduled and Music's `finish` may lie and be taken for one end | 50 ms; no measurement gives it |

The predicted boundary is the time of the playback sample plus what remains of the track, which is its finish position minus its player position. For a track Music's file player plays, the finish position is the end that player scheduled, when RateCue has read it.

### The qualified Auto Switch path

Separate from the switcher is the engine the [specification](SPECIFICATION.md#3-playback-device-selection-and-alignment) describes: `AlignmentMachine` in [`Policy.swift`](Sources/RateCuePolicy/Policy.swift). It writes the nominal rate only, and only for a qualified source format on an output configuration listed as qualified. That list, `RateCueQualifiedLocalOutputs` in [`Packaging/Info.plist`](Packaging/Info.plist), is empty in this preview, so no configuration is qualified: with Auto Switch on, the machine stops at **Monitor only — configuration not qualified** and does not write.

Its rules, for when a configuration is qualified:

- At most two attempts for one playback epoch and target rate.
- A deadline half a second after the first attempt, and no later than two seconds after the playback boundary.
- A write in flight is never raced by a second one. A timeout is not an acknowledgement from the HAL.
- A device that was aligned and then changes is reported as **Device rate changed externally**. It is not written again.

### What the DAC itself shows

RateCue reads back what the Mac has set the device to. It does not see which rate the DAC has locked to. Up to 0.9.5 it had sensors for that, a camera on the DAC's lights and a microphone near its relay, which no build could use because none had a calibrated profile. They are now [StreamWatch's](https://github.com/troylefevre65/StreamWatch/blob/main/DEVELOPER-ENGINEER.md#the-dac-sensors), and nothing they show reaches RateCue.

### What RateCue does not claim

- **It is not in the audio path.** RateCue opens no audio stream. It installs no driver, creates no virtual or aggregate device, registers no I/O callback and does not take exclusive (hog) access to a device.
- **A matched format is not bit-perfect.** RateCue aligns the device's configured format with the source's. It does not compare the samples that reach the DAC with the source's. As the [specification](SPECIFICATION.md#bit-perfect-claims) puts it, rate and lock checks cannot rule out volume scaling, mixing, DSP, or truncation.
- **Green is Music's own account.** It is cross-checked between separate parts of Music. It is not an independent measurement.
- **Four facts stay separate.** The track's format, the device's setting, the route Music is playing to and bit-perfect status are never shown in place of one another.

The only sample comparison in the code base is offline: `--compare-pcm` compares two files, as in [Qualification kit and PCM comparison](#qualification-kit-and-pcm-comparison).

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

RateCue and the MCP adapter can be started through a link, such as the one StreamWatch's installer makes at `~/streamwatch/ratecue`. macOS looks for a program's bundle around the path it was started by, and around a link it finds none. The program then starts itself again by its real path, in the same process and with the same arguments ([`LinkedStart.swift`](Sources/RateCuePlatform/LinkedStart.swift)). Up to 0.10.0 it went on without its bundle: `--version`, `version`, `credits` and `check-for-updates` ended with an error, and the MCP adapter gave its version as 0.0.0.

| Command | Purpose and effects |
| --- | --- |
| `devices`, `--diagnose` | List output capabilities, including the output stream's current bit depth and the depths it can take at the current rate; `devices` returns JSON, and marks the Mac's built-in output (`builtIn`) and the device macOS plays alerts and sound effects through (`playsAlerts`). Neither changes audio settings. |
| `config show`, `config set ...` | Read or change RateCue preferences, not the system output route. `--auto-read-panel` sets the beta panel option, which the menu has too. `--help` says what each option does. |
| `config set --midi-setup-switcher on\|off` | Enable the separate beta Core Audio format switcher for current RateCue decoder/panel candidates. Turned on, it acts at once, for the track that plays. |
| `config set --midi-match-bit-depth on\|off` | Let that switcher also set the output stream's bit depth (default on). Turned on, it acts at once, for the track that plays. |
| `config set --midi-depth-room on\|off` | With `--midi-match-bit-depth` on: give the device at least 24 bits when available for a track Music turns down or up, to reduce the risk of losing precision (default off). A change acts at once, for the track that plays. See **Room for Music's changes of level** under [MIDI Setup Switcher](#midi-setup-switcher). |
| `config set --midi-switch-ahead off\|<0...1000>` | Beta: write the next track's buffered format this many milliseconds before the predicted track end (default off). |
| `config set --midi-switch-pause on\|off` | Beta: pause Music a tenth of a second before the track ends for that write, wherever `--midi-switch-ahead` is set, and start it at the next track once the device has changed (default off). |
| `config set --midi-switch-step-up on\|off` | Beta: when Music starts a track in a lesser stream than the best it listed, set the device for the best one at the start of the track (default off). |
| `config set --show-mark on\|off` | Show RateCue's mark, the waveform and the ring, in the menu bar (default on). `--show-rate` and `--show-depth` do the same for the two halves of the format. |
| `config set --automatic-update-check on\|off` | Let the menu app ask GitHub once a day whether a newer release is published (default off). |
| `config set --presentation-mode on\|off` | Keep the display awake, and the screen saver away, while Music is playing (default off). It needs `--monitor-music on`. |
| `config set --keep-alerts-off-output on\|off` | When macOS plays alerts and sound effects through the device chosen with `--device`, send them to the Mac's built-in output (default on). See [Keep Alerts Off the Output Device](#keep-alerts-off-the-output-device). |
| `check-for-updates` | Ask GitHub for RateCue's releases and compare the newest with this version. Returns JSON. It makes one network request, and downloads and installs nothing. See [Checking for updates](#checking-for-updates). |
| `authorize-music` | Explicitly request Music Automation permission for the CLI launcher. Music must already be running. |
| `status`, `check --rate <Hz> --depth <bits> [--device <uid-or-name>] [--device-rate <Hz>]` | Read a fresh qualified source and route observation. `--device-rate` also checks the device's nominal rate. Amber menu estimates are not included. `check` returns 0 for a match, 1 for mismatch or unavailable evidence, and 2 for invalid invocation. Both carry `musicVolume`, [Music's own volume](#musics-digital-volume), read at that moment. |
| `menu-status` | Read the running menu app's latest title, 16/24-bit posterior probabilities, evidence state, candidate, provenance, conflict/prior flags, automatic-panel status, and the timing of the last predicted switch (`predictedSwitch`) from a local atomic JSON snapshot. It does not interact with Music or audio hardware. |
| `menu-tooltips` | Print, as JSON, what each row of the menu says when the pointer rests on it. `actions` has one entry for each thing a menu item can start: `action`, the name of its handler, `command`, the command that does the same as `--help` writes it, and `toolTip`. `rows` has one for each row that shows something or opens a submenu: `row` and `toolTip`. The texts are as they are written. A row that also says how things stand, or gives a device's identifier, adds that in the menu. It needs no running app and reads nothing. |
| `developer status` | Read typed StreamWatch collector, agent, model and report status. Requires Developer Mode. |
| `developer control <collector\|agent> <start\|stop\|restart>` | Start, stop or restart an already-installed user StreamWatch LaunchAgent. Requires Developer Mode. |
| `developer report [--open]` | Say where the StreamWatch report is, whether it can be read and how old it is, as JSON. `--open` opens it, as **Open StreamWatch Report** does, and returns 1 when it cannot. |
| `developer masters [--open]` | The same for StreamWatch's page of [the week's masters](#how-a-track-was-mastered), as **Open the Week's Masters** opens it. |
| `developer model check` | Ask the endpoint in use whether it answers and offers the model, as **Check Model Endpoint** does. Returns JSON with `readiness` (`ready`, `notConfigured`, `notChecked`, `keyRefused`, `unreachable`, `modelNotOffered`) and exits 0 only when it is `ready`. `notChecked` means the agent's settings name a model and no endpoint address, so there was nothing to ask. A hosted endpoint is asked too, because a person ran the command. |
| `developer model list` | List the models saved for the StreamWatch agent, where each one runs, and which is in use. Never prints a key. |
| `developer model add --name <name> --url <endpoint> --model <id>` | Save a model. `--key-stdin` reads an API key from standard input, and `--anthropic-login` signs in with the Anthropic CLI's login, with no key stored; `--disable-thinking on`, `--cycle-pause <seconds>`; `--allow-internet` is required for a hosted endpoint. |
| `developer model edit <name> [options]` | Change a saved model, as **Edit Model…** does: `--name <new-name>`, `--url`, `--model`, `--disable-thinking on\|off`, `--cycle-pause <seconds>`, and one of `--key-stdin`, `--clear-key` or `--anthropic-login`. Only what is named changes, but for the key: it stays with the host it was saved for, so `--url` to another host removes it, from 0.11.6 on, as **Edit Model…** does. The model in use is written to the agent's settings again and the agent is restarted if it is running. `--allow-internet` is required for a hosted endpoint. |
| `developer model use <name>` | Point the agent at a saved model and restart it if it is running. `--allow-internet` is required for a hosted endpoint. |
| `developer model models <name>` | List the models that endpoint offers. |
| `developer model remove <name>` | Delete a saved model and its key. The one in use cannot be removed. |
| `remote status` | Read [RateCue Remote's helper](#ratecue-remotes-helper): `installed`, `agentInstalled`, `loaded`, `running`, `pid`, and from the helper itself `interfaceFound`, `version`, `port`, `handsetCount` and `handsets`, which are the paired remotes, with `problem` when they could not be listed, in the helper's words. `interfaceFound` is absent for a helper that does not answer in JSON. `status` has it in the menu's words. `manageable` is false, with a `note` that says why, for a helper whose answers this RateCue does not read. It changes nothing. |
| `remote handsets` | List the paired remotes, which the commands call handsets: `id`, `name`, `pairedAt` and `connected`. |
| `remote pair` | Have the helper open a pairing for one remote, for two minutes. Prints `pairing`, with `code`, `check`, `seconds` and `link`, and then how it ended: `paired`, with the remote's `id` and `name`, or `closed`. Exits 0 when a remote paired and 1 when none did. A paired remote can control Music. |
| `remote forget <handset-id>` | Remove a paired remote. It does not ask first, as the menu does. |
| `remote control <start\|stop\|restart>` | Start, stop or restart the helper's already-installed user LaunchAgent, and print the status that follows. |
| `log-helper [status\|install\|remove]` | The [log helper](#the-log-helper), for an account that is not an administrator. `status` returns JSON: `installed`, `feedTrusted`, `daemon`, `accountIsAdministrator`, `source` (`systemLog` or `helper`), `lastWriteAt` and `feedPath`. `install` and `remove` ask macOS for an administrator's name and password, or run as they are when the command is run as root. |
| `log-helper script <install\|remove>` | Print exactly what `install` or `remove` runs as root. |
| `log-format` | Read the current Music format events from the unified log, as JSON. |
| `decoder-status [--last <seconds>]` | Read Music's decoder lifecycles from the unified log, for the last 900 seconds unless `--last` gives another number, 3600 at most: the most recent decoder report, with `dolbyAtmos` true when its item is a Dolby Atmos stream, the buffered or queued next format, or `upcomingDolbyAtmos` when what is next is such a stream, and the most recent item Music's file player reported, with `scheduledEndSeconds` when the end that player scheduled for it was read. Each of the two reports has `soundCheckLevel`, the level [Music's Sound Check](#musics-sound-check) gives the item, in percent, when it was read, and `master`, by which numbers [it was mastered](#how-a-track-was-mastered), when those were. The report and the next format each carry `setAside` when Music set a better stream aside for the item: its rate and depth, and those of the stream chosen. It does not interact with Music or audio hardware, and does not attribute the report to a track. |
| `probe-format [--panel\|--fresh-panel]` | Read unqualified Music evidence without changing playback or the device: the track's rate and kind as Music gives them, with `kindSaysLossy` when the kind names a codec. `--panel` reads an open panel; `--fresh-panel` waits for the user to open it. |
| `playback <play\|pause\|next>` | Send a Music playback command. |
| `--make-qualification-kit <new-folder>`, `--make-fixtures <new-folder>` | Generate synthetic audio files in a new directory. The qualification kit also compares each ALAC file with its PCM reference. |
| `test-fixture --kit <folder> [--device <uid-or-name>] [--allow-interrupt]` | Play and check a known local fixture. It can alter Music's playback and queue but does not write the DAC rate. |
| `test-switch --kit <folder> --device <uid-or-name> --allow-rate-write` | Play fixtures and change the selected device rate in an explicitly authorized hardware trial. It attempts, but cannot guarantee, a guarded return to baseline. |
| `--compare-pcm <reference> <candidate> [--offset-frames <N>]` | Compare complete stereo sample windows offline without opening Music or an audio device. |

The `menu-status` payload is versioned and reproducible. `availableUpdateVersion` is the version of a newer release when a [check for updates](#checking-for-updates) found one, the menu's "RateCue 0.3.1 Is Available…" line, and is absent otherwise. `displayKeptAwake` is true while [Presentation Mode](#presentation-mode) holds the display awake, `alertsOnOutputDevice` says whether macOS plays alerts and sound effects through the preferred device ([Keep Alerts Off the Output Device](#keep-alerts-off-the-output-device)), `otherRateSwitchers` names the [other rate switchers](#other-rate-switchers) that are running, `musicVolume` is [Music's own volume](#musics-digital-volume) from 0 to 100, absent when Music is not being read, `soundCheckLevel` is what [Music's Sound Check](#musics-sound-check) multiplies the current track's samples by, in percent, in a pause those of the track Music is paused in, absent when Music is stopped or the level is not known, `bitsKept` is how many of the track's bits get through to the device as that level leaves them, all of them included, absent when it is not known, `masterLoudness`, `masterLoudestPassage` and `masterTruePeak` say [how the track was mastered](#how-a-track-was-mastered), each absent when it is not known, `switchesDevice` is true while RateCue is set to change the device's format itself, which is when the warnings about another rate switcher, about Music's volume and about the track's level are shown, `labelFromEarlierRun` is true when the confirmed format on display rests on a [stream label kept from an earlier run](#stream-labels-kept-between-runs), `keptStreamLabels` gives how many items rest on such a label (`items`) and what the labels are used for (`use`: `awaitingLog`, `reportAndNext` or `reportOnly`), absent when there is none, and `resourceUse` holds RateCue's own [processor and memory use](#processor-and-memory-use). Additive fields report the decoder feed state (`decoderFeed`), the buffered or queued next format (`upcoming`, with `setAside` when Music set a better stream aside for it), the device kept at such a stream's format while RateCue waits for Music to step up to it (`stepUpWait`, absent at every other time; see [MIDI Setup Switcher](#midi-setup-switcher)), the lossless stream Music dropped the current track from while it plays the track in a lossy one (`droppedFrom`, absent at every other time), the device kept at more bits than the track because Music changes the level of its tracks (`depthRoom`, true or absent; see [MIDI Setup Switcher](#midi-setup-switcher)), the preferred device's rate and bit depth, whether that is [the format of the track](#whether-the-device-has-the-tracks-format) (`deviceMatch` and `deviceMatchText`), when Music [paused by itself](#when-music-pauses-by-itself) because it could not play an item (`pausedForErrorAt`, absent at every other time), and the MIDI Setup Switcher's last status. It includes the schema/model versions, millisecond timings from the current playback observation boundary for rate and published-depth detection, prior percentages, unrounded 24-bit posterior, and ordered contributions—including the rate prior—showing every influence, candidate, strength label, provisional likelihood ratio, and signed log-odds effect. Redundant same-family evidence is retained diagnostically with a zero effect. **Advanced Diagnostics → Copy Diagnostics** renders the same timing and contribution data rather than a summary-only subset.

See the [test plan](PLAN.md#cli-configuration-and-tests) for configuration syntax, permission setup, trial preconditions, exit codes, and examples. CLI device and configuration output can contain device UIDs or local paths; redact it before sharing.

### Whether the device has the track's format

This is what RateCue is there to confirm. The menu says it on its **Status** line, and `menu-status` gives it in two fields, as a value and in the same words ([`DeviceMatch.swift`](Sources/RateCuePlatform/DeviceMatch.swift)):

| `deviceMatch` | What it means | `deviceMatchText`, for example |
| --- | --- | --- |
| `matches` | The device has the track's sample rate and, with **Match Bit Depth** on, its bit depth. Where the device does not offer that depth, the one the switcher would choose counts: there is nothing to change. The words then give both depths. | `Device matches the track format`, or `Device has the track's sample rate, with 16 bits for the track's 24` |
| `onPurpose` | It has another format, and RateCue holds it there or leaves it there. | `Device was left at 96 kHz / 24-bit; Music dropped the track to 44.1 kHz / lossy` |
| `differs` | It has another format, and nothing RateCue does accounts for it. | `Device is at 44.1 kHz / 24-bit; track is 44.1 kHz / 16-bit` |

**The two formats do not tell you whether something is wrong.** `deviceRateHz` and `deviceBitDepth` can differ from `displayRateHz` and `displayBitDepth` on purpose: at the format of a stream Music set aside (`stepUpWait`), left as it was when Music dropped the track to a lossy stream (`droppedFrom`), or at more bits by an option (`depthRoom`). The three fields give the reason, and `deviceMatch` the answer.

**Whether the samples are changed on the way is another question.** At another sample rate they are converted, on purpose or not. A device with more bits than the track takes them as they are. The README's script that [watches for anything that changes the audio](README.md#command-line) asks that one, and compares the formats for it.

**At a change of track `differs` can stand for a moment,** and just before one, when RateCue sets the device ahead for the next track. Something that raises an alarm should wait a few seconds. RateCue sees no fault in it either while it is not set to switch (`switchesDevice`): the listener has the device's format in hand then.

Both fields are absent where RateCue does not say: with nothing playing, for a format that is not confirmed, with no device chosen, and while Music is not known to play to the chosen device and to nothing else. For a local file that RateCue verified they are there too, although the **Status** line then says what **Auto Switch** is doing.

They are tested, with the words ([`DeviceMatchTests.swift`](Tests/RateCueTests/DeviceMatchTests.swift)), and have not been seen in a snapshot the app wrote.

### Automating the menu app

Every menu function has a CLI entry point, so scripts and test harnesses never
need the menu or the clipboard. The rule is tested:
[`InterfaceParityTests`](Tests/RateCueTests/InterfaceParityTests.swift) reads the
menu's source, and fails when a menu item has no command listed for it or when
a listed command is missing from `RateCue --help`. It also fails when a line
of `--help` names a command or an option and does not say what it does.
`menu-tooltips` prints each menu action with its command and with what the
menu says of it. Commands that need the running app talk to it over a local
request/response channel:

```sh
"$ratecue" app diagnostics             # the Copy Diagnostics text, plus access state
"$ratecue" app qualification-snapshot  # the Qualification Snapshot as JSON
"$ratecue" app logs                    # the session log
"$ratecue" app login-item [status|on|off]
"$ratecue" app quit
"$ratecue" config set --auto-read-panel on|off
"$ratecue" --credits
```

**A menu item tells you what it did.** A setting shows its new state in the
menu. An item that only reads or checks something shows what it found when the
read ends, because the menu has closed by then: **Check Model Endpoint** and
**Refresh Status** in Developer Mode work this way. The items that start, stop
or restart a StreamWatch service, and those that restart or stop the
first-track capture, leave a line in the session log, whether the menu or a
command asked.

One menu function differs from its command on purpose. **Read Open Music
Lossless Panel…** asks you to confirm the reading before RateCue displays it,
because Music's panel can hold the previous track's format; `probe-format
--panel` prints the reading and does not put it in the menu bar. Any process
running as you can use this channel, just as it can run the CLI. The full
function-to-command table is in the
[automation interface](MCP-SPECIFICATION.md#automation-interface).

### Run a script when the device format changes

LosslessSwitcher has a **Select Script…** item in its **Scripting** menu: it runs a shell script you choose, with the sample rate in Hz as the first argument. People use it to load the filter set that matches the rate into an equalizer or room-correction program. RateCue has no such menu and runs nothing you give it. A script of your own can do the same by reading `menu-status`, which is how [StreamWatch](https://github.com/troylefevre65/StreamWatch) follows RateCue.

LosslessSwitcher's release notes describe the first argument only. Its source, as it stood on Dec 6, 2026, also passes the bit depth as a second argument when it has one, and runs the script each time it works out a track's format, which can be more than once for a track and with the same values.

`deviceRateHz` and `deviceBitDepth` in `menu-status` are the format of the device chosen under **Select Output Device**, as RateCue last read it from that device. They are a reading of the device, not an estimate of the track, so a script that acts on them acts on a change that has happened. While no device is chosen, or the chosen device is not connected, the snapshot has neither field. The app rewrites the snapshot when anything in it changes and at least every two seconds, and `menu-status` refuses one that is more than five seconds old or was not written by a running RateCue.

This loop calls a script with the same arguments, the sample rate in Hz and then the bit depth:

```sh
#!/bin/sh
# Usage: on-format-change.sh /path/to/your-script
# Runs your script with the device's sample rate in Hz as its first argument and its bit depth as the
# second, once at the start and then each time the device's format changes. The bit depth is left out
# when the device does not report one.
ratecue=/Applications/RateCue.app/Contents/MacOS/RateCue
[ -f "${1:-}" ] && [ -x "$1" ] || { echo "usage: $0 /path/to/your-script (an executable file)" >&2; exit 2; }
last=
while sleep 1; do
    status=$("$ratecue" menu-status 2>/dev/null) || continue
    rate=$(printf '%s' "$status" | plutil -extract deviceRateHz raw -o - - 2>/dev/null) || continue
    depth=$(printf '%s' "$status" | plutil -extract deviceBitDepth raw -o - - 2>/dev/null) || depth=
    [ "$rate $depth" = "$last" ] && continue
    last="$rate $depth"
    "$1" "$rate" ${depth:+"$depth"}
done
```

A script written for LosslessSwitcher receives the same arguments in the same order, so it needs no change. Run the loop in a terminal, or from a LaunchAgent of your own with `KeepAlive` so that it starts at login. While RateCue is not running, or the snapshot has no `deviceRateHz`, the loop waits and calls nothing.

What differs from LosslessSwitcher:

- The loop calls the script once when it starts, and after that only when the rate or the bit depth is different from the last call. LosslessSwitcher can call it again with the same values.
- The script runs in your own process, not inside RateCue. A script that is slow or fails cannot delay a switch.
- The loop notices a change up to a second after it happens, plus the time `menu-status` takes. A filter set loaded then is loaded after the device has changed, not before.
- A script that asks LosslessSwitcher for the rate through AppleScript addresses that app by name and has to be changed to call `menu-status`.

**What has been run.** On Dec 6, 2026 the loop was run on one Mac with macOS 27.2.1, against a development build of RateCue, for five minutes while Music played. It called a test script once, with `44100 16`; the device's format did not change during the run. `plutil` read the snapshot from standard input, and `deviceRateHz` was present while Music was playing and while it was paused. Four cases were run against stand-in snapshots, not a device: a change of format, a device that reports no bit depth, a snapshot with no device fields, and RateCue not running.

Not run: macOS versions before 27.2.1, **Monitor Apple Music** off, and RateCue with no device chosen or with the chosen device disconnected. What this section says about the last two comes from the code ([`PlaybackSample.swift`](Sources/RateCuePlatform/PlaybackSample.swift)): RateCue reads the output devices whether or not it is monitoring Music, and it fills the two fields only from a connected device whose identifier is the chosen one.

### More scripts that read `menu-status`

The README has two more scripts under [Command line](README.md#command-line): one prints what is playing in one line, and one watches for anything that changes the audio. Three more are here. All five only read: none changes a setting or what is playing. They use `jq`, which macOS includes at `/usr/bin/jq`.

Each reads the snapshot as the loop above does. `menu-status` fails while RateCue is not running, and the loops then wait and print nothing.

**A listening log.** One line of CSV for each track, with the format RateCue showed for it:

```sh
#!/bin/sh
# A listening log: one CSV line for each track, written once RateCue has confirmed the track's format,
# or after 15 seconds for a track it can only estimate. RateCue never gives out a title, so this asks
# Music for it, every five seconds.
# Usage: log.sh [file]     The file defaults to ~/Music/ratecue-log.csv.
ratecue=/Applications/RateCue.app/Contents/MacOS/RateCue
log=${1:-$HOME/Music/ratecue-log.csv}
[ -s "$log" ] || echo 'time,rate_hz,bit_depth,lossy,certainty,device_rate_hz,device_bit_depth,artist,album,title' > "$log"
current=
logged=
looks=0
while sleep 5; do
    pgrep -xq Music || continue          # asking a Music that is not running would open it
    track=$(osascript -e 'tell application "Music" to tell current track to return artist & tab & album & tab & name' 2>/dev/null) || continue
    if [ "$track" != "$current" ]; then current=$track; looks=0; continue; fi
    [ "$track" = "$logged" ] && continue
    looks=$((looks + 1))
    status=$("$ratecue" menu-status 2>/dev/null) || continue
    confirmed=$(printf '%s' "$status" | jq -r '.certaintyLevel == "decoderConfirmed" or .certaintyLevel == "verified"')
    [ "$confirmed" = true ] || [ "$looks" -ge 3 ] || continue
    printf '%s' "$status" | jq -r --arg track "$track" '
        select(.playbackState == "playing" and .displayRateHz != null) |
        [(now | strflocaltime("%Y-%m-%d %H:%M:%S")), .displayRateHz, .displayBitDepth, .displayLossy,
         .certaintyLevel, .deviceRateHz, .deviceBitDepth] + ($track | split("\t")) | @csv' >> "$log" && logged=$track
done
```

- The snapshot holds no title, artist or album, and no RateCue command gives one. The script asks Music for them with `osascript`, every five seconds. The first time, macOS asks whether Terminal may control Music.
- The file then says what you played and when. Look at it before you share it.
- A track is seen twice, five seconds apart, before its format is read, so that the format is that track's and not the one before it. The line is written as soon as the format is confirmed. For a track RateCue can only estimate, it is written 15 seconds after the track was first seen, with `certainty` saying which estimate it is.
- `pgrep` is there because asking a Music that is not running opens it.
- A track that plays twice in a row is logged once.
- The columns are `time`, `rate_hz`, `bit_depth`, `lossy`, `certainty`, `device_rate_hz`, `device_bit_depth`, `artist`, `album` and `title`. `certainty` is `certaintyLevel` from the snapshot. `bit_depth` is empty for a lossy track.

**How much of what you played was hi-res.** This counts the tracks in that log by resolution:

```sh
#!/bin/sh
# How much of what you played was hi-res? Counts the tracks in the listening log by resolution.
# Usage: summary.sh [file]
awk -F, 'NR > 1 {
    kind = $4 == "true" ? "Lossy" : $2 > 48000 ? "Hi-res lossless, above 48 kHz" \
         : $3 > 16 ? "Lossless, 24-bit" : "Lossless, 16-bit"
    count[kind]++; total++
} END {
    for (kind in count) printf "%5.1f%%  %4d  %s\n", 100 * count[kind] / total, count[kind], kind
}' "${1:-$HOME/Music/ratecue-log.csv}" | sort -rn
```

It reads only the first seven columns, which hold no commas, so a comma in a title does not mislead it. On a log of eight tracks it printed:

```
 37.5%     3  Lossless, 16-bit
 25.0%     2  Lossless, 24-bit
 25.0%     2  Hi-res lossless, above 48 kHz
 12.5%     1  Lossy
```

**How early the device switched.** With **Switch Ahead of Track Change (Beta)** on, RateCue writes the next track's format to the device shortly before the track ends, and `predictedSwitch` in the snapshot times the last such write ([MIDI Setup Switcher](#midi-setup-switcher)). This loop prints one line for each write once it is settled:

```sh
#!/bin/sh
# For tuning Switch Ahead of Track Change (Beta): one line for each early write, saying how long the
# device had been in the new format when the next track's audio began.
ratecue=/Applications/RateCue.app/Contents/MacOS/RateCue
last=
while sleep 2; do
    line=$("$ratecue" menu-status 2>/dev/null | jq -r '
        def format(rate; depth): "\(rate / 1000) kHz / \(if depth then "\(depth)-bit" else "—" end)";
        .predictedSwitch | select(. != null and .outcome != "writing" and .outcome != "awaitingDecoderReport") |
        (.decidedAt | fromdateiso8601 | strflocaltime("%H:%M:%S"))
        + "  lead \(.leadMilliseconds) ms  "
        + format(.deviceRateHzBefore; .deviceBitDepthBefore) + " to " + format(.predictedRateHz; .predictedBitDepth)
        + "  \(.outcome)"
        + (if .readbackMilliseconds != null and .decoderReportMilliseconds != null then
               (.decoderReportMilliseconds - .readbackMilliseconds) as $margin |
               "  device ready \($margin | fabs) ms \(if $margin >= 0 then "before" else "after" end) the track began"
           else "" end)')
    [ -n "$line" ] && [ "$line" != "$last" ] || continue
    last=$line
    echo "$line"
done
```

A line reads `18:59:51  lead 150 ms  44.1 kHz / 16-bit to 44.1 kHz / 24-bit  confirmed  device ready 493 ms before the track began`. The last figure is `decoderReportMilliseconds` less `readbackMilliseconds`: the time from the first read of the device that showed the new format to the next track's first decoder report. `before` means the device was in the new format when the track's audio began. The line has no such figure when either time is missing, as for a write that did not complete. `outcome` is one of `confirmed`, `differentFormat`, `notCompleted`, `superseded`, `trackChangeDidNotHappen` and `cancelled`.

**What has been run.** All five were run on Dec 8, 2026, on one Mac with macOS 27.2.1, against a development build of RateCue. Music was playing. Where the table says made-up snapshots, a stand-in for the command printed them.

| Script | Against the running app | From made-up snapshots |
| --- | --- | --- |
| One line | Printed `44.1 kHz / 24-bit, confirmed  \|  device 44.1 kHz / 24-bit  \|  next 44.1 kHz / 16-bit`. With `RATECUE_DIAGNOSTICS_DIR` naming an empty folder it printed `RateCue is not running` and returned 1. | `No format to show`, a lossy track, an estimate with no depth, and a device with no depth. |
| Watch | Printed nothing in 10 seconds, with nothing wrong. | Each of the five messages, then `all clear`. A device at another rate for one look was not reported, and an estimate was not compared with the device. |
| Listening log | 22 seconds: one line, for the track playing, confirmed at 16-bit. Then nearly six minutes from 7:07:17 PM, across a track change at 7:07:23 PM to the 32-bit item under [When the cross-check fails](#the-cross-check): its line was written at 7:07:43 PM with `decoderReported`, 44100 and 32. | A title holding a comma and a quotation mark was quoted as CSV requires. |
| Count | The one-line log of the first run. | The log of eight tracks shown above. |
| How early | The writes of 6:59:51 PM and 7:03:30 PM, each already settled when the loop began. The second read `device ready 480 ms before the track began`. | A device ready after the track began, a write that did not complete, a write still awaiting its report, which prints nothing, and a snapshot with no write. |

`jq` converts the times. Its conversion was compared with `date` for four dates in three time zones, among them the days the clocks change, and agreed on all twelve.

Not run: a write that settled while the last loop was running, a track logged as soon as it was confirmed after a track change, a lossy track in the log, Music not running, and macOS versions before 27.2.1.

### How the channels work

Two local mechanisms connect the running menu app to everything else.

**The snapshot.** The app writes `~/Library/Application Support/RateCue/menu-status.json` atomically ([`MenuDiagnostics.swift`](Sources/RateCuePlatform/MenuDiagnostics.swift)). Every reader refuses it unless all of this holds:

- Its schema version is 2.
- It is at most five seconds old and not dated in the future.
- The process ID inside it belongs to a running application whose bundle identifier is `org.ratecue.RateCue`. Where macOS's list of running applications has nobody at that number, the process runs RateCue's executable by the kernel's word.

The MCP helper's reader adds file checks: a regular file owned by the current user, opened without following a symbolic link, and no larger than 64 KiB.

`RATECUE_DIAGNOSTICS_DIR` moves the file for the app and for `menu-status`. The MCP helper's reader ignores that variable.

**Requests.** A client posts the distributed notification `org.ratecue.RateCue.appRequest` with an action, an optional argument and a request UUID ([`AppExchange.swift`](Sources/RateCuePlatform/AppExchange.swift)). The app accepts only these actions: `traceExport`, `traceRestart`, `traceStop`, `logs`, `diagnostics`, `qualificationSnapshot`, `loginItem`, `playback` and `quit`. Only `loginItem` and `playback` take an argument, each from a fixed list, so a request can never name a file.

The answer is one file, `app-response-<uuid>.json`, in the same directory. It is written with mode 0600, staged and then renamed into place, and limited to 256 KiB. The client polls for it every 50 ms for up to three seconds and deletes it after reading. The app removes responses older than a minute. Failures are fixed codes, never free text.

Neither mechanism authenticates the other side beyond the user account: any process running as you can read the snapshot and post a request.

### Beta first-track diagnostic pilot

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
Trace (Beta)** copies JSON to the clipboard, **Restart First-Track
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
See the [trace contract](MCP-SPECIFICATION.md#implemented-first-track-observation-pilot-beta)
and [remaining pilot gates](MCP-PLAN.md#implemented-prerequisite-and-next-gates).

### Qualification kit and PCM comparison

For reproducible local input, generate the kit in a **new** directory:

```sh
"$ratecue" --make-qualification-kit dist/QualificationKit
"$ratecue" --compare-pcm \
  dist/QualificationKit/PCM/RateCue-96000Hz-24bit.wav \
  dist/QualificationKit/ALAC/RateCue-96000Hz-24bit.m4a
```

## Checking for updates

RateCue can say whether a newer release is published. It cannot update itself: nothing is downloaded and nothing is installed. The code is [`UpdateCheck.swift`](Sources/RateCuePlatform/UpdateCheck.swift). It is new in 0.4.0.

**When it runs.** When the listener chooses **Check for Updates…**, when a script runs `check-for-updates`, and once a day while **Check for Updates Automatically** is on. That option is off by default, and the menu asks for confirmation before turning it on.

**The request.** One `GET` to GitHub's public API:

```
https://api.github.com/repos/troylefevre65/RateCue/releases?per_page=20
Accept: application/vnd.github+json
User-Agent: RateCue/<version>
Accept-Language: en
```

It is sent in an ephemeral `URLSession` with no cookie store, cache or credential store, and it times out after 15 seconds. It names the one language whatever the Mac is set to, from 0.11.6 on. GitHub sees the network address the request comes from and the running version. Nothing about the listener, Music, the library or the device is sent, and nothing but this request is sent to anyone. Outside Developer Mode it is the only network request RateCue makes.

**Why the list and not `releases/latest`.** GitHub's `releases/latest` leaves out pre-releases, and every RateCue preview is published as one. On December 4, 2026, with 0.2.1 and 0.3.0 published, it answered 404. So RateCue reads the list and chooses for itself.

**Choosing the newest.** From the list, RateCue keeps each entry that is not a draft and whose tag is a version: an optional `v`, then one to four whole numbers separated by dots, such as `v0.3.0`. A tag such as `nightly` or `v0.4.0-rc1` is passed over. The newest is the one with the highest version, compared number by number, so 0.10.0 is newer than 0.9.9 and 0.3 equals 0.3.0. The position of an entry in the list does not matter.

| Running version against the newest | Result |
| --- | --- |
| Older | A newer release is available |
| The same, or newer (a build from source ahead of the releases) | Up to date |
| No entry with a version for a tag | Up to date; no release is listed |

**The page it offers.** The address is built from the tag: `https://github.com/troylefevre65/RateCue/releases/tag/<tag>`. A tag that passed the test above holds only digits, dots and a leading `v`. The `html_url` in GitHub's answer is not used, so no address from the network is ever opened.

**Failures.** A check that fails says why and changes nothing.

| What happened | What RateCue reports |
| --- | --- |
| No connection, or no answer within 15 seconds | GitHub could not be reached, with the system's reason |
| HTTP 429, or 403 with `x-ratelimit-remaining: 0` | GitHub is limiting requests from this network |
| Any other status but 200 | The status |
| A 200 whose body is not a JSON list, or is over 4 MB | The answer was not a list of releases |
| A running version that is not a version, as in a bundle with an edited `Info.plist` | No request is made |

GitHub allows 60 requests an hour from one network address without an account. One check is one request.

**The automatic check.** It first runs 30 seconds after the option is turned on or the app starts, if a day has passed since the last answer. After an answer it waits 24 hours; after a failure, one hour. A check made by hand counts, so choosing **Check for Updates…** puts the next automatic one a day off, including one that was already waiting. The time of the last answer is kept in the app's preferences as `updateCheckedAt`. The time of the last failure is kept in memory only.

**What the listener sees.**

- After **Check for Updates…**: an alert with the result. When a newer release exists, its first button opens the release's page.
- After an automatic check: no alert.
- After either kind of check that finds a newer release, the menu gains a line, **RateCue \<version\> Is Available…**, which opens the same alert. The line shows the result of the last check that got an answer, and is gone when the app is quit.
- While a check is in flight, the menu shows **Checking for Updates…**.
- Every check adds one line to the session log, such as `Update check: 0.3.0 is up to date; the newest release is 0.3.0.`

**From the command line.**

```sh
"$ratecue" check-for-updates
```

```json
{
  "currentVersion" : "0.3.0",
  "newestVersion" : "0.3.0",
  "page" : "https:\/\/github.com\/troylefevre65\/RateCue\/releases\/tag\/v0.3.0",
  "updateAvailable" : false
}
```

It exits 0 when GitHub answered, whether or not there is an update, and 1 with a message when the check failed. It does not need the menu app to be running.

**What a release must do to be found.** Be published, not a draft, with a tag of the form `vX.Y.Z` that matches `CFBundleShortVersionString` in that build. Marking it a pre-release is fine.

## Presentation Mode

**Presentation Mode** keeps the display awake while Music is playing. With the display kept awake, macOS does not start the screen saver, and so the screen does not lock on its own. It is off by default, the menu asks before turning it on, and it is new in 0.4.0. The code is [`PresentationMode.swift`](Sources/RateCuePlatform/PresentationMode.swift).

**What it holds.** One power assertion, taken with `ProcessInfo.beginActivity(options: .idleDisplaySleepDisabled)`. `pmset -g assertions` lists it as:

```
PreventUserIdleDisplaySleep named: "RateCue Presentation Mode: Music is playing"
```

That is the assertion a video player holds. RateCue changes no system setting and sends no input events.

**When it holds it.** After every refresh, RateCue holds the assertion if all of these are true, and gives it up otherwise:

| Condition | Why |
| --- | --- |
| **Presentation Mode** is on | The listener's choice |
| **Monitor Apple Music** is on | It is how RateCue knows what Music is doing |
| Music is playing, or was seen playing less than 60 seconds ago | The 60 seconds cover a track change, a short pause, the pause RateCue makes around an early write, and a reading of Music that failed |

So when an album ends, or Music is paused for more than a minute, the display follows the system's settings again. The assertion is also given up when RateCue quits.

**Why the screen saver stays away.** The screen saver is started by `loginwindow`. Its program on macOS 27.2 carries the name `PreventUserIdleDisplaySleep` and the log message `PMNoDisplaySleepEnabled so do not launch screen saver`, beside `PMDisplaySleepIsBlocked IS blocked`. It also carries a managed setting, `DisableDisplaySleepBlockedForScreensaverLaunch`, by which an administrator can make the screen saver start anyway. That setting is not present on the development Mac.

**What has been checked, and what has not.** The assertion is taken and given back, once, and `pmset` lists it as a display-sleep assertion: a test does this for real ([`SessionOptionsTests.swift`](Tests/RateCueTests/SessionOptionsTests.swift)). In the running app on Dec 4, 2026, with the option turned on from the menu while Music played, `pmset -g assertions` listed `PreventUserIdleDisplaySleep` against RateCue with the reason above. The Mac has not yet been left idle for its screen saver delay (20 minutes on the development Mac) with Presentation Mode on, so the screen saver staying away is read from `loginwindow`, not yet watched. A report from macOS 12.1 on Apple's developer forum says a display-sleep assertion did not hold the screen saver off there.

**What it does not do.** It does not stop a screen lock the listener asks for, a hot corner, or sleep from closing a lid. It does not keep the Mac awake when Music is not playing.

`menu-status` carries `displayKeptAwake`, true while the assertion is held. The session log notes each time it is taken and given up.

## Keep Alerts Off the Output Device

**Keep Alerts Off the Output Device** sends macOS's alerts and sound effects to the Mac's built-in output when macOS is playing them through the device chosen under **Select Output Device**. It is on by default. The code is [`AlertsOutput.swift`](Sources/RateCuePlatform/AlertsOutput.swift).

**The setting it changes.** One: `kAudioHardwarePropertyDefaultSystemOutputDevice` on the system object, written by `AudioHardware.setAlertsOutput`. Audio MIDI Setup shows it as **Play Alerts and Sound Effects Through This Device**, and System Settings as **Play sound effects through**. macOS has no "off" for it, only a choice of device, so keeping alerts off one device means sending them to another. RateCue never writes the default output device, `kAudioHardwarePropertyDefaultOutputDevice`, so where Music plays is not changed. It changes no device's format, volume or mute for this.

**When it acts.** The refresh loop reads the alerts device with every sample, and `AlertsOutput.decide` gives one of these:

| Case | What RateCue does |
| --- | --- |
| The option is off | Nothing |
| No device is chosen, or the chosen device is not connected | Nothing |
| The chosen device is a built-in output (`kAudioDeviceTransportTypeBuiltIn`) | Nothing: alerts may play through the Mac's own output |
| Alerts play through a device other than the chosen one | Nothing, whichever device that is |
| macOS does not say which device plays alerts | Nothing |
| Alerts play through the chosen device, and the Mac has no built-in output | Nothing. The session log says so once for that device, and Copy Diagnostics says so for as long as it lasts |
| Alerts play through the chosen device, and the Mac has a built-in output | Sends alerts to the built-in output |

The decision is made on every pass, so it covers a device being chosen, RateCue starting, the chosen device reconnecting, the option being turned on, and alerts being sent to the chosen device again while RateCue runs, by a person or by macOS. To play alerts through the chosen device, turn the option off.

**Which built-in output.** A device whose transport is built-in. When there are several, such as speakers and a headphone socket in use, it is the speakers, which Apple silicon Macs give the UID `BuiltInSpeakerDevice`. Otherwise it is the first built-in output in the device list.

**The write.** `setAlertsOutput` checks that the target's UID is still the one that was observed, then writes. `AlertsOutput.move` reads the setting back for up to half a second. A refusal, or a write that macOS accepted without the setting changing, is written to the session log and is not tried again until the chosen device or the option changes. The write has none of the guards of a [format write](#writing-a-format): it changes no device's format, and it is made whether or not Music is playing.

**Nothing is put back.** RateCue does not record where alerts played before. Turning the option off, choosing another device or quitting RateCue leaves them where they are; otherwise they would return to the DAC whenever RateCue is not running. Audio MIDI Setup and System Settings move them by hand.

**Where it shows.** The session log notes each move. Copy Diagnostics has a `Keep alerts off the output device` line, and the menu item's tooltip says the same. `menu-status` carries `alertsOnOutputDevice`: true when alerts play through the chosen device, false when they play through another, and absent when no chosen device is connected or macOS did not say. `devices` marks the built-in output (`builtIn`) and the device that plays alerts (`playsAlerts`). The option is `config set --keep-alerts-off-output on|off`, and `ratecue_set_preference` can set it when control is allowed.

**What has been checked, and what has not.** On Dec 6, 2026, on a Mac mini running macOS 27.2.1 with a Schiit Eitr 2 chosen and Music playing to it, alerts were put on the Eitr 2 by hand and a separate process watched the setting:

| Case | Result |
| --- | --- |
| Alerts already on the Mac mini Speakers | Left alone; nothing in the session log |
| Alerts put on the Eitr 2 while RateCue ran | On the speakers 0.27 s later |
| The same with the option off | Still on the Eitr 2 after 4 s; `alertsOnOutputDevice` true |
| The option turned on with alerts on the Eitr 2 | On the speakers 0.12 s later |
| No device chosen | Still on the Eitr 2 after 3 s |
| The Eitr 2 chosen with alerts on it | On the speakers 0.35 s later |
| RateCue started with alerts on the Eitr 2 | On the speakers 0.51 s after it was opened |

RateCue reported Music playing, and the device at the same format, at every step. Not checked: the chosen device being unplugged and plugged in again, a Mac with no built-in output, a Mac with more than one built-in output, a refused write, and a chosen device that is wireless or a display. The decision for each of those is covered by [`AlertsOutputTests.swift`](Tests/RateCueTests/AlertsOutputTests.swift), not by a run on hardware.

**A note for anyone repeating the test.** Watch the setting from one process that stays running. The first attempt read it by starting a new process every 50 to 100 ms, and while that went on RateCue moved nothing; it moved the alerts as soon as the polling stopped. Each new audio client changes the list of audio processes, RateCue listens to that list, and the refresh loop discards a sample when an audio change arrives while it is being taken. That is the loop's existing behavior and affects every reading, not only this one.

## Other rate switchers

Two apps that each set the device's sample rate to follow Music will undo each other's work. RateCue looks for one it knows of and, while it is set to switch the device itself, warns of it. It does nothing else about it: it does not quit, pause or change the other app, and its own switching carries on as set. The code is [`OtherRateSwitchers.swift`](Sources/RateCuePlatform/OtherRateSwitchers.swift). It is new in 0.4.0.

**What is looked for.** The list holds one app:

| App | Recognised by |
| --- | --- |
| [LosslessSwitcher](https://github.com/vincentneo/LosslessSwitcher) | Bundle identifier `com.vincent-neo.LosslessSwitcher`, in any letter case, or an executable named `LosslessSwitcher` |

Both were read from LosslessSwitcher 3.0 as installed. The executable name is there for a copy built from source under another identifier. A name that only begins the same way, such as `LosslessSwitcherHelper`, is not a match.

**How.** Every five seconds, and each time the menu opens, RateCue reads the list of running apps from `NSWorkspace` and compares it with the list above. It reads only each app's bundle identifier and executable name.

**What the listener sees.** The warning is shown only while **MIDI Setup Switcher** or **Auto Switch Sample Rate** is on (`OtherRateSwitchers.warns`). With RateCue only showing the format there is no conflict, and so no mark and no line in the menu. From 0.4.0 to 0.6.0 only the mark depended on RateCue's switching: the line was in the menu whenever LosslessSwitcher ran, and with switching off its explanation said that the two were not in each other's way.

Auto Switch counts only in a build that offers it, which is one that lists a [qualified output](#the-qualified-auto-switch-path) (`RateCueSettings.switchesDevice`). This preview lists none: the menu has no **Auto Switch Sample Rate** item and the engine never writes, so here the rule comes down to **MIDI Setup Switcher**. From 0.4.0 to 0.6.0 the stored setting counted by itself. On a Mac where an earlier build had left it on, the mark stood in the menu bar whenever LosslessSwitcher ran, with **MIDI Setup Switcher** off and nothing in the menu to turn off.

- The warning mark `⚠` at the left of the menu bar item.
- A line in the menu under **Status**: **⚠ LosslessSwitcher Is Running…**. Choosing it explains the conflict and what to do.
- A paragraph in the confirmation for **MIDI Setup Switcher**, if LosslessSwitcher is running when it is turned on. This is where a listener who has not been switching learns of it.

Whether or not RateCue switches, the session log has a line when LosslessSwitcher starts and when it quits, `menu-status` carries `otherRateSwitchers`, the names of those running, and **Copy Diagnostics** has the same. `switchesDevice` in `menu-status` and in the MCP tool `ratecue_get_format` says whether RateCue's switching is on, and so whether the warning is shown.

**What has been checked, and what has not.** Matching is tested against LosslessSwitcher's identifiers ([`SessionOptionsTests.swift`](Tests/RateCueTests/SessionOptionsTests.swift)). It was run with LosslessSwitcher 3.0 open on Dec 4, 2026: RateCue was started while LosslessSwitcher ran, logged that it was running one second after launch, showed the warning mark and carried the name in `menu-status`, and logged that it was no longer running when it was quit 20 seconds later. That the mark and the menu line show only while RateCue switches is tested in the same file. The menu without its line, with LosslessSwitcher running and RateCue's switching off, has not been looked at in the running app. What the two apps do to a device when both switch has not been measured.

## Music's digital volume

Music has a volume control of its own: the slider in its window, which its scripting dictionary calls `sound volume`, from 0 to 100. It is separate from the Mac's volume and from any volume control on the device, and it is a digital control: below 100, Music turns the music down by making every sample smaller, before the audio reaches the device. The rate and bit depth still match, and the device is no longer sent the samples Music decoded. RateCue reads the volume and, while it is set to switch the device, warns when it is below full scale. It never changes it. The code is [`MusicVolume.swift`](Sources/RateCuePlatform/MusicVolume.swift). It was added in 0.6.0.

**When it is a warning.** Only while **MIDI Setup Switcher** is on, or **Auto Switch Sample Rate** in a build that offers it (`MusicVolume.warns`). It is the rule that [other rate switchers](#other-rate-switchers) follow, and that section says when Auto Switch counts. With both off, RateCue shows the track's format and says how it knows it, and Music's volume changes neither. With one on, the listener has asked RateCue to set the device to the track's format, and a volume below full scale then means the matched device is still not sent the samples Music decoded. In 0.6.0 the warning was shown whenever the volume was below full scale, whatever RateCue was set to do.

**Why full scale.** A digital volume control multiplies every sample by a number below one. This is what the menu line and its explanation tell the listener, and it is arithmetic, not a measurement made here:

- The products have to fit the device's bit depth, and what is smaller than its last bit can be lost. How much that costs depends on the room the device's format leaves below the track. A 16-bit track sent to a device set to 24 bits has eight bits of room. Sent to a device set to 16 bits it has none, and **Match Bit Depth** sets the device to the track's depth. An option that is off by default gives the device at least 24 bits while the volume is below 100: **Room for Music's changes of level**, under [MIDI Setup Switcher](#midi-setup-switcher).
- The DAC's own noise does not go down with the music, so the music sits closer to it.
- Whatever the room, the samples are no longer the ones Music decoded.

At 100 the multiplier should be one, and the control should then leave the samples alone.

**How.** One Apple Event, `pVol` on the application, every two seconds while **Monitor Apple Music** is on and Music answers, whether it is playing or not and whether or not RateCue switches. It is sent apart from the playback sample, which is taken several times a second and whose length counts at a track change. For the same reason the read waits while a track change is under way or a device write is due or in flight, for eight seconds at most. A reading is dropped when Music quits, when monitoring is turned off, and fifteen seconds after Music last gave one. A reply that is not a whole number from 0 to 100 is no reading, and is never taken for zero.

**What the listener sees**, while the volume is below 100 and RateCue is set to switch:

- The warning mark `⚠`, in red, at the left of the menu bar item, before RateCue's mark, where every warning's mark stands ([The menu bar item](#the-menu-bar-item)). The format keeps its color: green and amber say how sure RateCue is of the track's format, and that has not changed.
- A line in the menu under **Status**: **⚠ Music's Digital Volume Is at 70%…**. Resting the pointer on it says in three sentences why full scale matters to the sound. Choosing it says the same at more length, with what to do. The menu bar item's own tooltip gives the volume as well.

Whether or not RateCue switches, the session log has a line when the volume goes below full scale, and one when it is back. A move from one reduced volume to another has no line.

`menu-status` carries `musicVolume`, the MCP tool `ratecue_get_format` returns it, and **Copy Diagnostics** has a **Music digital volume** line. Each gives the value at full scale too, and with RateCue's switching off. `menuTitle` in `menu-status` begins with the `⚠` only while the warning is shown, and `switchesDevice` in `menu-status` and in `ratecue_get_format` says whether RateCue's switching is on: the warning is shown when it is true and `musicVolume` is below 100. `status` reads the volume from Music at that moment, without the menu app.

**What it does not cover.** Full scale is the one setting at which this control leaves the samples alone. It does not show that the samples reach the device unchanged. Music's equalizer is in the scripting dictionary (`EQ enabled`) and RateCue does not read it. Sound Check and Sound Enhancer are not in the dictionary. RateCue reads what Sound Check does to a track from Music's log, as [the next section](#musics-sound-check) says, and nothing of Sound Enhancer. What [SPECIFICATION.md](SPECIFICATION.md#bit-perfect-claims) says about bit-perfect claims stands.

**What has been checked, and what has not.** The rules and the wording are tested ([`MusicVolumeTests.swift`](Tests/RateCueTests/MusicVolumeTests.swift)), among them that there is no warning while RateCue only shows the format, and so is where the warning mark is drawn ([`MenuBarBrandTests.swift`](Tests/RateCueTests/MenuBarBrandTests.swift)). On Dec 6, 2026, on a Mac mini running macOS 27.2.1, `status` from this build read `musicVolume` as 100 while Music played: the property answers the Apple Event RateCue sends. One process then sent the same event 24 times, half a second apart. Every reply was 100, the median took 2.7 ms and the longest 78 ms. Both runs used a terminal's permission to control Music, not the app's.

The app was then run from an earlier build of this change, reading Music with its own permission, and Music's volume was moved by hand while a separate process read `menu-status` once a second:

| Time | What the app showed |
| --- | --- |
| 8:43:08 PM to 8:45:27 PM | `musicVolume` 100 and no warning mark |
| 8:45:28 PM | `musicVolume` 61, `menuTitle` `⚠ 44.1 kHz / 16-bit`, and a line in the session log that the volume was at 61%, below full |
| 8:45:31 PM | `musicVolume` 58, the mark still shown, and no further line in the log |
| 8:45:53 PM | `musicVolume` 100 and no mark. The log noted the return to full at 8:45:52 PM |

At 58 the format was still green, **Confirmed by Music's decoder**, **Status** read **Device matches the track format**, Copy Diagnostics gave 58%, and an AppleScript read of `sound volume` gave 58 as well. That build said `Music's volume` where this one says `Music's digital volume`, had no text for the pointer, and drew the `⚠` between RateCue's mark and the format.

The app was run again from this build, and the volume was moved by hand again. The session log read `Music's digital volume is at 61%, below full scale. Music turns the audio down before it reaches the output device.` at 8:58:20 PM, `Music's digital volume is back at full scale.` at 8:58:24 PM, the first line again, at 70%, at 8:58:48 PM, and the second again at 8:59:32 PM, when `menuTitle` lost its `⚠`. At 70, `menuTitle` was `⚠ 44.1 kHz / 16-bit`, the format was still green, Copy Diagnostics read `Music digital volume: 70%, below full scale`, and an AppleScript read of `sound volume` gave 70. Not checked:

- The app with RateCue's switching off. Every run above was made with a build that warned whatever RateCue was set to do, and whether **MIDI Setup Switcher** was on in them was not recorded. That a reduced volume then puts no mark in the menu bar and no line in the menu is tested as a rule, and has not been seen in the running app.
- By a process, anything drawn in the menu bar or the menu: where the `⚠` stands, the line in the menu, the text shown when the pointer rests on it, and the explanation it opens. None of them is in `menu-status`, the session log or Copy Diagnostics.
- A read while Music is paused or stopped.
- What the read adds to RateCue's processor use, and whether it lengthens a playback sample taken at the same moment.
- That the slider in the iTunes Remote app moves this property.
- With a capture or a measurement, that the samples at the device change below 100 and do not at 100, and what Music does when it rounds them. That Music turns the audio down rests on two things. The device chosen on that Mac, a Schiit Eitr 2, reports no volume control of its own to Core Audio, only mute. And with Music playing to it, the playback level was heard to change when the Remote app's slider was moved. Nothing was captured.

## Music's Sound Check

Music can even out the loudness of tracks, which it calls Sound Check. It gives each track a level, and multiplies every sample of the track by it before the audio reaches the device. [Its volume control](#musics-digital-volume) does the same to every track, and does not show this: it read 100 all through the day on which this was found. RateCue reads the level from Music's log and, while it is set to switch the device, warns when it is not 100%. It changes nothing in Music. The code is [`MusicLevel.swift`](Sources/RateCuePlatform/MusicLevel.swift).

**When Music does it.** While **Sound Check** is on in its settings, under **Playback**, by what that setting is for. And to the tracks of a station while it is off: that is what was seen on Dec 26, 2026, on a Mac mini with macOS 27.3.1 and Music 1.7.3. In playlists and albums every level was 1 that day.

**No setting is known that stops it for a station.** Apple's guide lists the options of [Music's Playback settings](https://support.apple.com/guide/music/playback-settings-musdf855a1b/1.7/mac/27). One of them is for loudness, Sound Check, and all it says of that is "Play all music and music videos at the same volume." Stations are not mentioned. Read on Dec 26, 2026, in the guide for macOS 27.

**The evidence.** From the log of that Mac mini, with a Schiit Eitr 2, on Dec 26, 2026, and for the last two lines on Dec 27:

| What was played | What the log had |
| --- | --- |
| Playlists and albums, in the afternoon | 77 levels, each of them 1 |
| A station, 28 tracks | A level of its own for each track, from 0.355 to 1.286 |
| A track put next from a handset while the station played | The level of the track that was playing went from 0.579 to 1, which is 4.7 dB up, 0.4 seconds after `queue> inserting 1 items after`. The listener heard it |
| Seven minutes later, a track put next by hand in Music's own window | From 0.729 to 1, which is 2.7 dB up |
| The station's first track after each of the two | It began at 1 and was turned down inside the track: once 0.6 seconds in, by 5.0 dB, and once 1.4 seconds in, by 5.5 dB |
| A track put next from a remote while the station played, on Dec 27 at 9:01 PM | From 0.708 to 1, which is 3.0 dB up, 0.76 seconds after the command |
| The station's first track after it, at 9:09 PM | It began at 1 and was turned down to 0.447, by 7.0 dB, 0.36 seconds in |

What else could have done it on Dec 26 was looked at and was not there. Music's volume stood at 100. Its crossfade, AutoMix and equalizer were off. In those minutes the device neither stopped nor changed its format. And it is not the work of RateCue Remote, which put the first of the two tracks next, since a track put next by hand did the same.

**Why Music does it.** For Sound Check, Apple says so itself, in [Apple Digital Masters](https://www.apple.com/apple-music/apple-digital-masters/docs/apple-digital-masters.pdf), its public brief for mastering engineers. The level is there "to prevent jarring volume changes while a device is shuffling songs" (page 5). The same page says that it can go by the album and not by the song, so that an album keeps the differences in volume that it was made with, and that a track mastered loud can sound weaker when it is played at a lower volume.

A station mixes albums that were mastered at very different loudness, and a listener would reach for the volume at every other track. So that is most likely why a station is levelled. It is inferred, and two things speak for caution: Apple's text does not say that a station has it with the setting off, and a playlist, which can mix albums just as much, was left alone.

**By what rule.** Beside each level, Music's log gives the loudness and the peak that Music holds for the track. For each of 28 tracks of that day the level was the one that brings the track to −16 LUFS, to the three decimals the log has. A track that is quieter than that is turned up, and only until its true peak stands at −1 dB, so one with a loud moment in it stays at 1. The levels ran from 0.355, which is 9 dB quieter, to 1.286, which is 2.2 dB louder. On Dec 27 it was so for 28 more, and the loudest track of that day, at −6 LUFS, was turned down to 0.316, which is 10 dB. RateCue takes the level Music sets and works none out. What it says of the loudness and the peak is in [the next section](#how-a-track-was-mastered).

**What it does to the samples** is what a digital volume control does: see **Why full scale** in the section before. By arithmetic the products have to fit the depth the device is set to, and the music comes closer to its last bit by as much as it is turned down:

| Level | Change | In bits |
| --- | --- | --- |
| 0.316, the lowest seen, on Dec 27 | 10.0 dB down | 1.7 fewer |
| 0.355, the lowest of the 28 tracks | 9.0 dB down | 1.5 fewer |
| 0.473, a 16-bit track of 9:22 PM | 6.5 dB down | 1.1 fewer |
| 0.579, the track in which it was first heard | 4.7 dB down | 0.8 fewer |
| 1 | none | none |
| 1.286, the highest | 2.2 dB up | none fewer |

- **A device at 16 bits** has no room below a 16-bit track, so this comes off the track's own 16. It is what happens with **Match Bit Depth** on, which sets the device to the track's depth. On that Mac mini it is on. The 16-bit track at 0.473 played with the device at 16 bits, and of the status records since Nov 29 with a 16-bit track and the device at 44.1 kHz, 1,346 have the device at 16 bits and 34 at more.
- **A device at 24 bits** has eight bits of room below a 16-bit track, and the rounding stays below anything the track has. From a 24-bit track the same fraction of a bit comes off 24.
- **Nothing should be clipped.** A quiet track is turned up only until its true peak stands at −1 dB.
- **RateCue does not choose the depth by the level,** unless the listener asks for it. It shows the arrow, and the device has the track's own format, which is what RateCue is there to confirm. With **At Least 24 Bits When Music Changes the Level** on, such a track gives the device at least 24 bits: **Room for Music's changes of level**, under [MIDI Setup Switcher](#midi-setup-switcher), has when it does and when it leaves the device alone.

**How many bits get through** is worked out from that, by `LevelBits` ([`LevelBits.swift`](Sources/RateCuePlatform/LevelBits.swift)): the device's bits less one for every 6.02 dB down, or the track's own where that is fewer. A 16-bit track at 0.316 keeps 14.3 of its 16 bits on a device at 16 bits, and all of them on one at 24. A track that Music leaves alone or turns up loses none that the device has, and the line in the menu says nothing of its bits. The number is not given for a lossy track, which has no bits of its own, while Music's own volume is below full scale, which takes more off, while the device differs from the track with nothing to account for it, and where one of the numbers is not known. RateCue Remote has the same rule.

This is arithmetic. How Music rounds, and whether it adds dither, is not known, and nothing was captured.

**Could it be undone?** The listener asked on Dec 26, 2026, whether RateCue could apply the opposite factor, if it knew the number exactly.

- **How well the number is known.** Music's log gives it to three decimals. The levels that turn a track down lie on steps of a quarter of a decibel, as did all 26 different ones in one Mac's records by Dec 27, 2026, so the full number can be worked out from the three decimals: 0.579 is −4.75 dB, or 0.578762. A track that is turned up goes by its peak and lies on no such step.
- **How well it would have to be known.** By arithmetic, with noise as loud as such tracks are and Music's product kept as a 32-bit float: divided by the full number and rounded to 16 bits, every sample of a 16-bit track came back. Divided by the three decimals, 52 to 95 of 100 came back wrong, by up to 17 steps. For loudness alone three decimals are plenty.
- **RateCue does not do it and is not meant to.** Nothing it can set makes Music louder than full scale. It would have to take Music's sound in, change it and play it itself. [SPECIFICATION.md](SPECIFICATION.md) rules that out twice, as DSP and as the inspection of a protected stream. And Music changes the level inside a track now and then: undone a moment late, that moment is up to 10 dB too loud.

**How it is read.** Core Audio logs each level from inside Music's process, in a public field:

```
MEMixerChannel.cpp:4988  ionc@0x7744ba5400 offline false, Sound Check on, flags 0x0, err 0, scalar 0.613
```

`scalar` is the number, and `ionc@` the audio channel it was set for. The record names no item. `MusicLevelTracker` works out which channel an item plays on from the records around it:

| The item | Its channel |
| --- | --- |
| Has an audio queue of its own: after a skip, a seek or a pause, and when the sample rate changes | The channel whose level Music's streaming player logged within a millisecond before it logged the item's start, from the same thread. |
| Is played by Music's file player | The same, with the level a millisecond after the record of the item's pipeline. |
| Follows on the queue of the item before, at the same rate | That item's channel, on the same player. No level stands beside such a start. The channel gets the new item's level 1.4 to 1.6 seconds before the item is reported, also when it stays the same, and RateCue shows it from then on. |
| Is the first RateCue knows of, and follows on a queue | The only channel whose level was set in the three seconds before its report. With two such channels the level is not known. |

- **The newest level is not always the one that is heard.** When the next item needs another sample rate, Music makes its queue 15 to 21 seconds ahead, and as the change comes a last short one for the end of the item playing. So the level is always that of the item's channel, and never simply the last one logged.
- **The level can change inside a track.** Music sets Sound Check with the item it prepares next, and the item playing takes it at once. So a track that is put next in a station turns up the one that is playing, and the station's next track is turned down after it has begun, as the evidence above has it. That is Music's doing with or without RateCue: a listener heard it, and this is how it was found.
- **Animated covers.** Music logs a start for each one its window shows, in the words it uses for an item. No level stands beside those, and they are passed over.
- **Opened in the middle of a track,** RateCue reads the log from fifteen minutes before that track began. The format trackers get the records up to 30 seconds after its start, as before, and the level is read on to the moment of the read, since Music may have changed it at any time in the track.

**When it is a warning.** Under the rule for Music's volume (`MusicLevel.warns`): only while RateCue is set to switch the device. A level that rounds to 100% counts as 100%. Where Music's log did not say, or Music's track rate does not agree with the decoder's report, the level is not known and there is no warning.

**What the listener sees**, while the level is not 100% and RateCue is set to switch:

- An arrow after the format in the menu bar, `↓` or `↑`, in violet, where RateCue Remote has it with the number. It is not the `⚠`, which is for what the listener can put right, such as Music's volume slider: with a station nothing is known that stops this. The listener asked for the difference on the day it was found. The format keeps its color. **With a station playing, most of its tracks have an arrow.** With both at once both are shown, and the menu has a line for each.
- A line in the menu under **Status**: **↓ Music Turns This Track Down to 58%…**, or **↑ Music Turns This Track Up to 129%…**. Where fewer than all of the track's bits get through to the device, it says how many: **↓ Music Turns This Track Down to 32%: 14.3 of 16 Bits Get Through…**. Resting the pointer on it says in three sentences what Music does. Choosing it says the same at more length, with the number, the difference in decibels and when Music leaves a track alone. The menu bar item's own tooltip gives the level as well.

Whether or not RateCue switches, the session log has a line when Music begins to change the level and one when it stops. From one track of a station to the next there is none.

`menu-status` carries `soundCheckLevel`, in percent like `musicVolume`: 58 for the 0.579 in the log. The MCP tool `ratecue_get_format` returns it, `decoder-status` gives it for the latest item of either player, and **Copy Diagnostics** has the lines **Level of the track, by Music's Sound Check** and **Bits of the track at the device**. `bitsKept` beside it is the number of bits that get through: 14.3 for the 16-bit track at 32%, and 16 for one that Music leaves alone. It is absent only when it is not known, so a reader need not guess what its absence means. While a track plays, the line in the menu is shown when `switchesDevice` is true and `soundCheckLevel` is there and not 100. `menuTitle` then ends with the arrow, and begins with the `⚠` when a warning is due as well.

**In a pause** the menu has no format and no level, and `menu-status` goes on giving `soundCheckLevel`. It is for a program that is about to put a track next in a station, which makes the current track louder: RateCue Remote asks the listener first, and has to know by how much for a track that is paused as well.

- **Which item the paused track is.** RateCue finds the item of a track by the position of one that plays, so in a pause it cannot look for it. `PausedTrack` ([`PausedTrack.swift`](Sources/RateCuePlatform/PausedTrack.swift)) keeps the item found last with the persistent ID of its track, and holds it for as long as Music names the same track in the pause. After a skip made in a pause Music names another. So it does where it [paused by itself](#when-music-pauses-by-itself) at a track it could not play. `soundCheckLevel` is absent then.
- **Which level it has.** When somebody pauses, Music gives the item another audio queue, with a level beside it, and goes on with that one. It reports the item there only when it plays again. So in a pause the level is that of the queue made last for the item (`level(paused:)`), and one that changes there meanwhile is given at once.
- **What it costs.** One Apple Event more for each look at Music in a pause, of which there are two a second. While a track plays nothing more is asked.

**What it does not cover.** An account that reads through the [log helper](#the-log-helper) needs the helper installed again: one installed before version 14 of the parser does not relay the record, and the level is then not known. A level of 100% does not show that the samples reach the device unchanged: Music's volume, its equalizer and Sound Enhancer stand apart from it.

**How to look again.** An update of Music or of macOS may change any of this. It takes a station, an album, a playlist and a few minutes, from an account that can read the log. In what this command prints, `soundCheckLevel` in `latestReport` is the level of the streamed item that reported last, in percent. For a file on the Mac it stands in `latestFilePlayerReport`:

```sh
"$ratecue" decoder-status
```

1. In Music's settings, under **Playback**, see that **Sound Check** is off, and whether there is an option for stations now.
2. Play a station, and read the level in each of about five tracks. On Dec 26, 2026, most were not at 100. A single track at 100 says little, since a track can be that loud by itself.
3. Turn the amplifier down. Then put a track next while the station plays. The track that is playing went to 100 within a second, which was up to 4.7 dB louder.
4. Play an album, and then a playlist. Each track was at 100.
5. Let an album run out with Autoplay on, and read the level of what follows. Nobody has yet.

Where the format is confirmed and `soundCheckLevel` is missing, Music writes the record in another way than it did, or not at all. The tests named below have the records as they were.

**What has been checked, and what has not.** The records are in the tests as Music logged them ([`MusicLevelTests.swift`](Tests/RateCueTests/MusicLevelTests.swift)), with the change of rate, the change inside a track and the file player's item. Music's log from 6:34 PM to 7:43 PM on Dec 26, 2026, with 66 levels and the reports of 19 items, was put through the tracker. Every item had its level when it was reported, and every change came when a separate reading of the log has it. `decoder-status` from this build gave 97 for a track that was playing that evening. On Dec 27, 2026, `menu-status` of 0.11.4 had the level of four tracks in a row as Music's log has it, and the change inside each of two of them. The records of a pause of 85 seconds on Dec 27, 2026, are in the tests too, and what goes for a paused track has tests of its own ([`PausedTrackTests.swift`](Tests/RateCueTests/PausedTrackTests.swift)). Not checked:

- The running app: 0.11.0 showed the arrow on Dec 26, 2026, at the left of the item. After the format it has not been seen on a screen, nor have the line in the menu, the text for the pointer and the explanation.
- The level that `menu-status` gives in a pause, in the running app. And what a track put next does to the level of a paused one: the test for that has a made-up record.
- Sound Check on in Music's settings. That Music then does this to every track is the setting's meaning, and was not tried. Nor is it known whether a whole album is then given one level, or what a track put next does to the one that plays.
- What Autoplay adds after an album or a playlist, and live radio. Autoplay mixes albums as a station does.
- Another Mac, and any macOS but 27.3.1. Where Music does not log this record the level is not known, and nothing is shown.
- Music running two players, as when it crossfades. Tested with made-up records only.
- With a capture, that the samples at the device are the decoded ones times this number.

## How a track was mastered

A record can be made louder than it comes out by itself, and for years each was made louder than the last. That race is called the loudness war. The listener asked on Dec 27, 2026, that RateCue call it out, after Music had turned a track down to 32%. Beside each level, Music's log has what it takes to do that. RateCue shows it in a line under **Track Format** and changes nothing by it. The code is [`TrackMaster.swift`](Sources/RateCuePlatform/TrackMaster.swift).

**What a loud master costs.** No sample can be larger than full scale. To make a track louder than its highest peak allows, the peaks are pressed down and all the rest is brought up to them. What was pressed out is not in the file. A higher sample rate or more bits do not give it back, and nor does playing the track at a lower volume. Apple's brief for mastering engineers, [Apple Digital Masters](https://www.apple.com/apple-music/apple-digital-masters/docs/apple-digital-masters.pdf), says it so (page 4): trying to make a track louder than full scale allows "results in distortion caused by clipping and a loss in dynamic range". It names "the loudness wars" on the same page, and says that some feel the sound of loudness "can be an appropriate artistic choice for particular songs or albums". That is how such a master is made as a rule. The numbers of one track do not show that it was done to that one, and RateCue's words keep the two apart.

**The numbers are Music's own.** Core Audio logs from inside Music's process, in a public field, what Music holds of a track's loudness. This is the track's own part of such a record, of Dec 27, 2026:

```
AudioFormatCommon.cpp:308   Loudness Info Dictionary {
    …
    "main loudness parameters" =     {
        "aa ebu loudness range" = 16;
        "aa ebu max momentary loudness" = "-2";
        "aa ebu max short-term loudness" = "-2.5";
        "aa ebu top of loudness range" = "-2.75";
        "aa itu loudness" = "-6";
        "aa itu sample peak" = 0;
        "aa itu true peak" = "0.84375";
    };
    "media kind" = Music;
}
```

RateCue reads three of them. The album has a part of its own in the record, which is passed over:

| In the record | What it is | In steps of |
| --- | --- | --- |
| `aa itu loudness` | How loud the whole track is on average, in LUFS, by the measure of [ITU-R BS.1770](https://www.itu.int/rec/R-REC-BS.1770). Closer to 0 is louder. | 0.25 |
| `aa ebu max short-term loudness` | How loud its loudest three seconds are, in LUFS: the short-term loudness of [EBU Tech 3341](https://tech.ebu.ch/docs/tech/tech3341.pdf) | 0.25 |
| `aa itu true peak` | Its highest peak, in dB from full scale, with those between two samples. So it can stand above 0. | 1/32 |

What they are is taken from their names, which are those of the two standards. The first agrees with what Music does by it: the [level it sets](#musics-sound-check) is the one that brings this loudness to −16 LUFS. Nobody has measured a track to compare.

**What RateCue says.**

| Line in the menu | When |
| --- | --- |
| **Loudness War: −6.0 LUFS, Peaks Only 6.8 dB Above Its Average…** | The loudness is −9 LUFS or more |
| **Dynamic Master: −17.3 LUFS, Peaks 16.9 dB Above Its Average…** | The highest peak stands 14 dB or more above the loudness, and 8 dB or more above that of the loudest three seconds |
| **Mastered at −12.8 LUFS, Peaks 11.8 dB Above Its Average…** | Neither |

Choosing the line says the same at more length, with the loudest three seconds and what a loud master costs. The tooltip of the menu bar item names a master of the first two kinds. The menu bar itself does not change, and nor does any format, color or device. The line is there whether or not RateCue switches, because it is about the recording and not about this Mac: nothing in it can be put right here.

The two distances count as they are shown, with one decimal. Music's peaks lie 1/32 dB apart, so a master can stand 13.97 dB above its average. That is written 14.0, and it counts as 14.

**Why these three numbers.** No standard draws them. They are a choice, made with RateCue Remote, which has the same:

- **−9 LUFS** is 7 dB louder than the −16 LUFS to which Music brings the tracks of a station, so Music turns such a track down to 45% or less there.
- **14 dB above the average.** The distance is known as the peak-to-loudness ratio, which [EBU Tech 3343](https://tech.ebu.ch/docs/tech/tech3343.pdf) calls "a measure of micro-dynamics" (page 28). 14 dB is also the room that the K-14 scale of the mastering engineer Bob Katz leaves above its average. [A maker of meters](https://www.meterplugs.com/blog/2016/10/14/k-system-metering-101.html) gives that scale for most pop, rock and country.
- **8 dB above the loudest three seconds.** The average counts the quiet passages too, so a track that has some can stand far below its peaks and still be pressed flat wherever it is loud. The same maker [gives 8 dB](https://www.meterplugs.com/blog/2017/05/18/crest-factor-psr-and-plr.html) as the least that the mastering engineer Ian Shepherd advises for the loudest parts of a song.

**What was heard on one afternoon.** From noon to 4:09 PM on Dec 27, 2026, Music's log on the Mac mini had this record for 86 different tracks, most of them a station's:

| Master | Tracks | Loudness, in LUFS | Highest peak above it, in dB | Above the loudest three seconds, in dB |
| --- | --- | --- | --- | --- |
| Loudness war | 9 | −9.0 to −6.0 | 6.8 to 8.6 | 3.3 to 6.4 |
| Dynamic | 23 | −17.75 to −13.75 | 14.0 to 17.2 | 9.1 to 14.1 |
| Neither | 54 | −14.75 to −9.25 | 9.0 to 13.9 | 5.2 to 11.5 |

- **Every one of the nine** was turned down, to between 45% and 32%.
- **The loudest,** at −6 LUFS, is the track in the record above. At its loudest it is at −2.5 LUFS, 3.3 dB under its highest peak. It has quiet passages too, or its average would stand higher yet.
- **None of the 23** was dynamic by its average alone.
- **36 of the 86** have a peak over full scale between two samples, by up to 2.6 dB. What a DAC makes of that is up to the DAC.

**What the numbers do not say.**

- **How good the master is otherwise,** or the music.
- **Whether anything was pressed down at all.** A steady sound has small peaks by nature.
- **How much is left in the loudest three seconds.** The highest peak of the track need not lie in them. Where it does not, it is less.

**Which track they belong to.** The record names no item. It comes 0.02 to 1.7 ms before the level Music sets for the same track, from the same thread and with neither of the two records between, 30 times out of 30. So `MusicLevelTracker` keeps it with that level, and ties the level to an item as [Music's Sound Check](#musics-sound-check) has it. An item has the numbers its first level came with. A level that comes later, inside the track, is there for another item that Music prepares, and brings that one's numbers.

`menu-status` carries `masterLoudness`, `masterLoudestPassage` and `masterTruePeak`, as Music has them and not rounded. Each is absent when it is not known. `decoder-status` gives them for the latest item of either player, as `loudness`, `loudestPassage` and `truePeak` in `master`. The MCP tool `ratecue_get_format` returns the three, and **Copy Diagnostics** has the line **Master of the track**.

**Over a week.** [StreamWatch](https://github.com/troylefevre65/StreamWatch) stores these numbers for every play since its 0.5.0, and makes a page of the last seven days: the loudest masters, the most dynamic ones, and what Music turned each of them to. The page names the tracks, so it stays on the Mac that plays. **Advanced Diagnostics → Developer Mode → Open the Week's Masters** opens it, and `developer masters` says where it is. The MCP adapter says nothing of it.

**What it does not cover.** An account that reads through the [log helper](#the-log-helper) needs the helper installed again: one installed before version 16 of the parser does not relay the record.

**How to look again.** An update of Music or of macOS may change the record. `latestReport` in this command has `master` when it was read for the streamed item that reported last:

```sh
"$ratecue" decoder-status
```

**What has been checked, and what has not.** The record above is in the tests as Music logged it, with that of its album ([`TrackMasterTests.swift`](Tests/RateCueTests/TrackMasterTests.swift)). `decoder-status` from this build gave a track that was playing that afternoon the same three numbers as a separate reading of the log. So did `menu-status` of 0.11.4 for each of the first four tracks after it was installed on a Mac mini on Dec 27, 2026. One of them was at −9.0 LUFS, with a true peak of −0.72, and Music turned it down to 45%. Not checked:

- The running app: the line in the menu and its explanation, on a screen.
- The numbers themselves, against a measurement of a track.
- An item Music's file player plays, a Dolby Atmos mix, and a track of the listener's own: whether Music has the numbers for those.
- Another Mac, and any macOS but 27.3.1. Where Music does not log this record there is no line.

## When Music pauses by itself

On Dec 27, 2026, a station stopped between two tracks and stood there. Nothing on the screen said why, and to Music's scripting interface it was `paused`, as for any pause. Music's log has the reason. This is from a Mac mini with macOS 27.3.1 and Music 1.7.3:

1. As a track began, Music asked Apple's store for the station's item after it. The server answered with an error.
2. Music played the track to its end, went on to that item all the same, and paused there at 0:00. That was five and a half minutes after the error.
3. Told to play, it let go of the item and stopped, with no track.

**How it is told from a pause somebody asked for.** Music logs a pause as an order to its player, and the order has a reason:

```
[PL:AAAAAAAAA] STATE MACHINE: Received user event: UserEvent.pause - fadeOut:0.0s - reason: error - identifier:PlaybackStopForError_<a UUID> in state: NaturalTransitionState
[PL:AAAAAAAAA] STATE MACHINE: Received user event: UserEvent.pause - fadeOut:0.0s - reason: user - identifier:<a UUID> in state: PlayingState
```

The first is Music's own. The second is one that was asked for. RateCue's four of that afternoon, made while the device changed, all read so, and so did a pause of the listener's the night before, which did not come through the scripting interface. Music logs four more records of the same order, as it carries it out and watches it. The parser takes the one above and passes over those.

**What RateCue does about it: it says so.** It starts nothing and skips nothing. `MusicErrorPause` ([`MusicErrorPause.swift`](Sources/RateCuePlatform/MusicErrorPause.swift)) holds the time of the record:

- **The session log** has the line `Music paused by itself: its log gives an error as the reason`.
- **`menu-status`** has `pausedForErrorAt`, the time of the record, and is written at once. `playbackState` beside it is `paused`.
- **It ends** when RateCue finds Music playing, or stopped with no track, when Music logs a skip or a step back, and when Music is started anew. A look that began less than a second after the record does not count, since it can still have found the track before. Neither does one that Music did not answer.
- **A RateCue that is opened while Music stands there** does not know of it. Only the live stream counts, and not what is read back from the log.

**What it is for.** The listener wants RateCue Remote's helper to go on to the next track by itself in this case, and in no other. A helper that went by `paused` alone could undo a pause of the listener's. By this field it cannot.

**To see whether a silence was one of these,** within some hours, from an account that can read the log:

```sh
/usr/bin/log show --last 1h --predicate 'process == "Music" AND eventMessage CONTAINS "PlaybackStopForError"'
```

**What it does not cover.** An account that reads through the [log helper](#the-log-helper) needs the helper installed again: one installed before version 15 of the parser does not relay the record.

**What has been checked, and what has not.** The five records of Dec 27 are in the tests as Music logged them, with the player's name and the identifiers made up, and one of a pause that was asked for ([`MusicErrorPauseTests.swift`](Tests/RateCueTests/MusicErrorPauseTests.swift)). Not checked:

- The running app. This was written after that error, and none has come since.
- Whether a skip gets Music on from there.
- What Music logs with no network, for an item that has been withdrawn, and on another Mac.

## Processor and memory use

**Advanced Diagnostics** has two lines for what RateCue itself costs the Mac. They are new in 0.4.0. The code is [`ResourceUse.swift`](Sources/RateCuePlatform/ResourceUse.swift).

```
Processor: 2.9% of one core over the last minute (app 2.7%, helpers 0.2%); 3.1% since launch
Memory: 29 MB (app 26 MB, helpers 3.1 MB)
```

**What is counted.**

- **The app** is the RateCue process, the row named RateCue in Activity Monitor.
- **Helpers** are the processes RateCue started. While **Monitor Apple Music** is on there is one that stays: the `log stream` child that reads Music's decoder records. A `log show` that fills a gap runs for a moment now and then. Activity Monitor lists them as `log`. With monitoring off there is no helper, and the lines leave the split out.
- **Not counted:** work other processes do because RateCue asked. Music answers RateCue's Apple Events, the system's log service filters Music's records for the `log stream`, and `coreaudiod` carries out a format write. None of that can be told apart from the rest of what those processes do.

**How to read the figures.**

| Figure | Meaning |
| --- | --- |
| `2.9% of one core` | Processor time used, as a share of the time that passed. 100% is one core kept busy. It is the scale of **% CPU** in Activity Monitor and `top`. |
| `over the last minute` | From the oldest sample in the last 60 seconds to the newest. In the first minute after launch the line says how long it covers, such as `over the last 25 seconds`. Before two samples three seconds apart it says `measuring`. |
| `since launch` | All the processor time of the app and its helpers, over the time the Mac has been awake since the app started. Launch is in it. |
| `Memory` | The memory charged to the process: the **Memory** column in Activity Monitor, MEM in `top`. A megabyte is 1,048,576 bytes, as in `top`. Helpers that have ended hold none. |

Pointing at either line shows the app's resident memory and the most memory it has held. **Copy Diagnostics** has both lines with those two figures, and the names of the helpers.

**How it is measured.** The refresh loop takes a sample every five seconds, and the menu takes one as it opens. A sample is three reads: `proc_pid_rusage` with `RUSAGE_INFO_V4` for the app, the same for each child that `proc_listchildpids` lists, and `getrusage(RUSAGE_CHILDREN)` for the children that have ended. The meter keeps the samples of the last minute.

Two details matter:

- `proc_pid_rusage` gives processor time in the units of the Mac's clock, not in nanoseconds. On Apple silicon a unit is 125/3 ns. Read as nanoseconds, the figure comes out some forty times too small. RateCue converts with `mach_timebase_info`, and a test compares the result with `getrusage`.
- When a helper ends, there is a moment in which it is no longer listed and not yet counted among the ended. A sample taken then shows less helper time than the one before. The meter uses that sample's memory and leaves its processor time out, so nothing is lost or counted twice.

Neither clock runs while the Mac sleeps.

**`menu-status`** carries the same figures as `resourceUse`:

| Field | Meaning |
| --- | --- |
| `processorPercent` | App and helpers, over the last `processorWindowSeconds`. Absent until measured. |
| `appProcessorPercent`, `helperProcessorPercent` | The two parts of it. |
| `processorPercentSinceLaunch` | App and helpers since the app started. |
| `memoryBytes` | App and running helpers. |
| `appMemoryBytes`, `helperMemoryBytes` | The two parts of it. |
| `appResidentBytes`, `appPeakMemoryBytes` | The app's resident memory, and the most memory it has held. |
| `helperProcesses` | The names of the helpers that are running. |

The fields are not part of what makes RateCue rewrite the snapshot, so they change with it and do not cause a write of their own. The snapshot is rewritten at least every two seconds while the app runs.

**Against the specification.** The [specification](SPECIFICATION.md#6-release-acceptance-criteria) limits RateCue to 1% of one core and 50 MB resident when idle, and 3% and 80 MB resident during normal playback. `processorPercent` and `appResidentBytes` are the figures to hold against those.

**What has been checked, and what has not.** The reader was run from outside against the app on Dec 4, 2026, while it played a 44.1 kHz / 16-bit album with **MIDI Setup Switcher**, **Switch Ahead of Track Change** and Presentation Mode on:

| Measure | RateCue | `log` |
| --- | --- | --- |
| This reader, over 25 s | 2.69% of one core, 25.8 MB | 0.25%, 3.1 MB |
| `top`, over 5 s, straight after | 2.6%, 26M | 0.2%, 3136K |
| This reader, over 90 s, six minutes later | 3.81%, 27.1 MB | 0.23%, 3.1 MB |
| Since launch, 15 minutes | 3.30% | 0.30% |

The reader agrees with `top`. The app's resident memory was 41.7 MB at the end, inside the 80 MB allowed during playback. The processor figures are another matter: with the helper, the 15 minutes since launch come to 3.6% of one core, which is over the 3% the specification allows during playback. These are spot samples on one Mac, taken while this session's own `menu-status` and `app logs` commands were being answered by the app, and they include launch and track changes. They are not a qualification run, and what the processor time goes on has not been looked into.

Tests check the units against `getrusage`, follow a real child process from start to end, and cover the meter and the wording ([`ResourceUseTests.swift`](Tests/RateCueTests/ResourceUseTests.swift)).

**Readings in the app, and what Developer Mode costs.** The table above counts the app and its `log` child, which is all the outside reader followed. The lines count every process the app starts, so they read higher while Developer Mode is on: its status refresh starts short-lived processes every five seconds. `sqlite3` and `curl` were seen among the app's children, and the code also runs `launchctl print`. With the build loaded in the app the same day and a 44.1 kHz / 16-bit album playing, Developer Mode was turned off and on again from the command line, and `menu-status` gave these figures, each over the minute before:

| Developer Mode | Window ending | App and helpers | App | Helpers |
| --- | --- | --- | --- | --- |
| On | 3:15:03 PM | 3.93% | 3.01% | 0.91% |
| On | 3:16:14 PM | 3.65% | 2.69% | 0.96% |
| Off | 3:17:22 PM | 2.50% | 2.27% | 0.23% |
| Off, with a track change at 3:17:46 PM | 3:18:30 PM | 3.06% | 2.50% | 0.55% |
| On | 3:19:38 PM | 3.68% | 2.70% | 0.98% |

Without a track change in the window, Developer Mode on averaged 3.75% of one core and Developer Mode off read 2.50%, inside the 3% the specification allows during playback. The difference is about 1.2 points: 0.7 in the helpers and 0.5 in the app, which starts them and reads their output. That rests on one clean minute with Developer Mode off. With it off, only the `log` child was seen. Memory stayed between 25.8 and 28.0 MB throughout. The first minute after launch, which had a format switch in it, read 5.96%.

The two lines in the menu itself have not been compared with `menu-status`.

**On a second Mac, before and after the evidence was worked out once a pass.** On Dec 10, 2026, on a MacBook Air with macOS 27.2.1 reading through the log helper, with Music playing and a script reading `menu-status` four times a second, 0.8.0 read 3.5% of one core over a minute without a track change and 4.4% over a minute with skips in it. A six-second sample of the app, taken with `sample`, showed the pass itself in 54 of its samples: the working-out of the decoder evidence was in 15 and that of the two items that hold Music's players in 16. With that done once for each sample of Music and each state of the tracker, a second six-second sample had the pass in 24, with one each for those two, and the lines read 2.5% and 3.0% over two later minutes. The rest is the asking of Music itself, which this change leaves as it was.

## Developer Mode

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

Each item reports what it did:

| Menu item | What you see | Command |
| --- | --- | --- |
| **Check Model Endpoint** | An alert when the check ends: **The model endpoint is ready**, **did not answer**, **refused the API key**, or **The endpoint does not offer the model**, with the model's name and where it runs. Also a line in the session log. A hosted endpoint is asked. Choosing the model already in use under **Agent Model** does the same. | `developer model check` |
| **Refresh Status** | An alert with the five status rows as they are after a full read. | `developer status` |
| **Start**, **Stop**, **Restart** Collector or Agent | The status rows change, and the session log gets a line such as `StreamWatch collector: restart requested; now running (PID 412)`. A failure shows an alert. | `developer control` |
| **Open StreamWatch Report** | The report opens; an alert if it has not been written. | `developer report --open` |
| **Open the Week's Masters** | StreamWatch's page of [how the tracks of the last seven days were mastered](#how-a-track-was-mastered) opens. While there is none an alert says when it comes. | `developer masters --open` |
| **Copy Developer Status** | The status JSON is on the clipboard. | `developer status` |

Before this, **Check Model Endpoint** and **Refresh Status** both refreshed the
rows of a menu that had already closed, so choosing them showed nothing. If a
status read is already under way when you choose one, the check runs when that
read ends. The wording is in
[`StreamWatchStatusText.swift`](Sources/RateCuePlatform/StreamWatchStatusText.swift),
so the menu, the alert, the log and the command say the same thing.

<p align="center">
  <img src="Branding/RateCue-Developer-Mode.png" alt="The Developer Mode menu of RateCue 0.11.6. It shows the StreamWatch collector running and the agent stopped, the model in use, whose endpoint cannot be reached, the report's age, and counts of observed tracks, cycles and findings. Below are commands to stop and restart the collector, to start and restart the agent, to choose its model and check the model's endpoint, to open StreamWatch's report and the week's masters, to copy the status and to refresh it." width="408">
</p>

<p align="center"><em>Developer Mode in 0.11.6, with the collector running and the agent stopped. The blue line is only where the pointer was.</em></p>

Control goes through `launchctl` and nothing else ([`StreamWatchDeveloper.swift`](Sources/RateCuePlatform/StreamWatchDeveloper.swift)). The two services are `com.streamwatch.collector` and `com.streamwatch.agent`. StreamWatch's optional [DAC sensors](https://github.com/troylefevre65/StreamWatch/blob/main/DEVELOPER-ENGINEER.md#the-dac-sensors) are a third, `com.streamwatch.sensors`, which RateCue does not show or control. Start is `launchctl bootstrap gui/<uid>` with the property list in `~/Library/LaunchAgents`, stop is `launchctl bootout`, and status comes from `launchctl print`. launchd answers `bootout` while the program is still ending, and refuses to load the service again before it is gone (`Bootstrap failed: 5: Input/output error`), so a stop and a restart wait for that, ten seconds at the most. On Dec 25, 2026, with macOS 27.3.1, a trial program that took a second to end was gone 1.15 seconds after `bootout`, and one that never ended was killed after 5.16.

### Choosing the agent's model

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

# Change a saved model, then ask its endpoint whether it is ready.
"$ratecue" developer model edit "Ollama" --model qwen3:30b --cycle-pause 60
"$ratecue" developer model check && echo ready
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

## RateCue Remote's helper

RateCue Remote is a separate program, public since Dec 24, 2026 as a development preview, at [github.com/troylefevre65/RateCue-Remote](https://github.com/troylefevre65/RateCue-Remote). Its helper is a background app on the Mac that lets a paired remote on the home network control Music, a phone, a tablet or an Apple TV with its app, and it has its own user LaunchAgent, `org.ratecue.remote.helper`. RateCue shows that helper and manages it, and is not needed by it. The **RateCue Remote** row is in the menu when the helper's app is in `~/Applications` or `/Applications`, and otherwise nothing of this is shown or run.

```sh
"$ratecue" remote status
"$ratecue" remote control restart
```

| Menu item | What you see | Command |
| --- | --- | --- |
| The status rows | **Helper:** running, with its version and port, or stopped. **Remotes:** how many are paired and how many of those are connected, and then a row for each. The helper is asked when the **RateCue Remote** submenu opens, and not when RateCue's menu does. Until it has answered, the rows are those of the last time. | `remote status`, `remote handsets` |
| **Pair a Remote…** | A window with the QR code a phone or a tablet reads with its camera, the twelve digits that can be typed instead, as on an Apple TV, and the check number for an app that takes only the first six of them. With a helper up to 0.3.16 there are only those six. The last line says that the window waits. When a remote has paired, or the pairing has closed, that is all the window says, with the remote's name, and below it the check number once more in large digits. The session log gets `RateCue Remote helper: a remote was paired`. | `remote pair` |
| **Remove a Remote** | A question that names the remote. After **Remove** it is no longer in the menu, and the session log gets `RateCue Remote helper: a remote was removed`. | `remote forget <handset-id>` |
| **Stop Helper**, **Start Helper**, **Restart Helper** | The status rows change, and the session log gets a line such as `RateCue Remote helper: restart requested; now running (0.2.0), port 47826`. A failure shows an alert. | `remote control` |

**How RateCue asks.** It runs the helper's own command, `ratecue-remote-helper`, from inside the helper's app, with `--json`, and reads the one JSON object on each line ([`RemoteHelper.swift`](Sources/RateCuePlatform/RemoteHelper.swift)). That command talks to the helper on this Mac alone. RateCue opens no connection, holds no key of the helper's, and reads none of its files. Start, stop and restart are `launchctl bootstrap`, `kickstart` and `bootout` on the helper's LaunchAgent, as [Developer Mode](#developer-mode) has them for the StreamWatch services. After a start RateCue waits, five seconds at the most, until the helper itself says that it runs. A stop and a restart wait, ten seconds at the most, for launchd to let the old one go.

**When RateCue asks.** Asked for its remotes, the helper looks at Music, as it does for a remote that connects. So RateCue asks only when the **RateCue Remote** submenu is opened, after a remote was paired or removed, after a pairing was closed or could not be opened, and for a `remote status` or `remote handsets` command. Opening RateCue's menu runs nothing of the helper's: it looks for the helper's app, and that is all. The helper's own `status` reads the helper's files and does not reach the helper, and it is the only thing asked after a start, a stop or a restart.

**Which helper RateCue manages.** Every answer carries `interface`, a number the helper raises when a field leaves or changes its meaning. RateCue reads interface 1. A helper built before it answered in JSON prints sentences for `--json` and acts on the rest of the command, so RateCue asks every helper `status` first, and asks nothing more of one that does not answer with an interface it knows. Such a helper is shown as running or stopped by what launchd says, with a row that says it is older, or newer, than RateCue can manage. It can still be started and stopped.

**The pairing window** is an ordinary window and not an alert: the menu bar app goes on with its work behind it ([`RemotePairingWindow.swift`](Sources/RateCuePlatform/RemotePairingWindow.swift)). It opens in the click on the menu, and has the helper asked after that. macOS lets a menu bar app come to the front in the click, and leaves it in the background once it has waited for something first. The window is a panel, which leaves the screen while its app is in the background unless it is told not to. This one is told not to, and is ordered before the other apps' windows whether RateCue came to the front or not. Whatever the helper answers is in the window, also when it cannot open a pairing. The helper keeps a pairing open for two minutes and for one remote, and has no way to close one early. Closing the window stops RateCue following the pairing and does not end it. The item in the menu, chosen again with the window still there, brings it forward while its pairing is open, and opens the next pairing in it once that one has ended. The QR code is drawn black on white with a quiet margin in a light or a dark window, at two pixels to the point and a whole number of pixels to the module ([`RemotePairingCard.swift`](Sources/RateCuePlatform/RemotePairingCard.swift)). Its picture is 320 points wide, five points to the module, for phones whose main camera is not sharp from nearby. The digits are the helper's, as `digits` beside the `code` they begin with. The last six say which certificate the helper has, so an app that takes all twelve knows its Mac by itself. Where a helper gives no such twelve, the code alone is shown. When the pairing has ended, the QR code and the digits are taken away. After a remote paired, the check number stands alone, in the size the digits had: a remote that took only the first six asks for it then, and must be told that it is the same before it keeps the pairing.

**What is kept and logged.** Nothing is kept. The session log has the lines above, and no remote's name or identifier. `menu-status` and the diagnostics carry nothing of the helper. The `remote` commands print the remotes' names and identifiers, so redact their output before sharing it.

Seen on Dec 26, 2026, with RateCue 0.10.1 and helper 0.3.12: the row, and the pairing window with real pairings in it, by the QR code and by the typed code. It took two clicks then, which is mended since, and the window as it is now, with twelve digits, has not been seen in the running app. It was drawn off the screen on Dec 27, light and dark, and the digits have their line to themselves. The tests hold that it comes forward before the helper is asked, what it shows, and that the code reads back as the link. The MCP adapter has no tool for the helper: [the table of functions](MCP-SPECIFICATION.md#automation-interface) lists what the command line and the menu have of it.

## Experimental MCP adapter

The optional separately launched helper is
`dist/RateCue.app/Contents/MacOS/RateCueMCP`. Configure that fixed bundle
executable as a stdio MCP server in a compatible host; no arguments or
environment override are needed. The helper does not start RateCue or Music.
Remove the host configuration to disable it; rebuilding, moving, or removing
the app can break the configured path.

By default the helper offers seven read-only tools:

- `ratecue_get_format`: the format on display (rate, depth or lossy, and
  whether a lossy stream is Dolby Atmos), its certainty level and whether it is
  confirmed or an estimate, the next track's buffered or queued format, with a
  better stream Music set aside for it, or that it is a Dolby Atmos stream, the
  device's format, the stream the device is kept at while RateCue waits for
  Music to step up to it (`stepUpWait`), the lossless stream Music dropped the
  track from while it plays a lossy one (`droppedFrom`), whether an option keeps
  the device at more bits than the track (`depthRoom`), whether the device has
  the track's format by RateCue's own answer (`deviceMatch`), which other rate
  switchers are running, Music's own volume, the level Music's Sound Check gives
  the track (`soundCheckLevel`) and how many of its bits get through to the
  device then (`bitsKept`), how the track was mastered (`masterLoudness`,
  `masterLoudestPassage`, `masterTruePeak`), whether RateCue is set to change the
  device itself, whether a confirmation rests on a stream label kept from an earlier
  run, and RateCue's processor and memory use.
- `ratecue_get_diagnostics`: the redacted menu snapshot, with the bit-depth
  model's scores.
- `ratecue_get_settings`: every on/off preference and the Switch Ahead lead;
  device and local-audio choices only as present or absent.
- `ratecue_get_app_info`: the version, the version of a newer release when a
  check the app made found one, the Launch at Login state, whether the app
  has Accessibility access, and whether macOS refused its last read of Music's
  window all the same (`musicAccessWithheld`). It makes no network request.
- `ratecue_get_qualification_snapshot`: playback state, displayed source rate
  and depth, preferred device rate.
- `ratecue_get_first_track_assessment`: delays, facts, rule hypothesis and
  timeline for the current first-track capture.
- `ratecue_get_streamwatch_status`: typed collector, agent and model status
  when Developer Mode is enabled.

Launching the helper with `RATECUE_MCP_ALLOW_CONTROL=1` adds seven control
tools: `ratecue_playback` (play, pause, next), `ratecue_set_preference`
(Monitor Music, Auto Switch, MIDI Setup Switcher, Match Bit Depth, At Least 24
Bits When Music Changes the Level, Pause Music While the Device Switches, Switch for the Stream Music Steps Up To, Keep Alerts
Off the Output Device, Show Rate, Show Depth, Show RateCue Mark),
`ratecue_set_switch_ahead` (the Switch Ahead lead in milliseconds, or null for
off), `ratecue_set_launch_at_login`,
`ratecue_restart_first_track_capture`, `ratecue_stop_first_track_capture`,
and `ratecue_streamwatch_control` (start, stop or restart one existing
StreamWatch LaunchAgent when Developer Mode is enabled).
No tool writes audio hardware, selects a device, or returns device names,
paths, titles or free-form text. A control tool can set what the CLI can,
apart from what the [automation interface](MCP-SPECIFICATION.md#automation-interface)
lists with its reason: identifiers and paths, options that operate Music's
interface or capture hardware, Presentation Mode and the automatic update
check (a person confirms those), Developer Mode (it is the condition for the
StreamWatch tools, so it is turned on only at the Mac), network requests,
model endpoints and keys, and Quit. Leave control off for a model-driven host
unless you accept that a model can misuse it.

Scripts can call the helper without a model:

```sh
python3 Scripts/mcp-call.py list
python3 Scripts/mcp-call.py ratecue_get_first_track_assessment '{"deadlineMilliseconds": 10000}'
python3 Scripts/mcp-call.py --control ratecue_playback '{"command": "pause"}'
```

The helper supports MCP versions `2025-11-25` and `2025-06-18`; for another
requested version it offers `2025-11-25` and the client must decide
compatibility. It does not speak `2026-07-28`, which has no `initialize`: a
client that speaks that version alone cannot use it. One that speaks an
earlier one as well asks `server/discover` first, gets an error here, and
[goes on with `initialize`](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/stdio).

The diagnostics tool reads only the standard menu snapshot, not
`RATECUE_DIAGNOSTICS_DIR`. Missing, stale, future-dated, unsafe,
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

The transport is JSON-RPC 2.0, one message per line, on standard input and output ([`Server.swift`](Sources/RateCueMCPCore/Server.swift)). The server answers `initialize`, `ping`, `tools/list` and `tools/call`, and accepts the `notifications/initialized` and `notifications/cancelled` notifications. Its answer to `initialize` gives `serverInfo.version` as the app's version, the one `RateCue --version` prints; a helper started outside the app bundle reports `0.0.0`. A line longer than 64 KiB is answered with an error and not parsed.

### Local agent experiment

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

## Build, test and package

Requires macOS 15 or later, Xcode 16 or later with its command-line tools selected, and Swift 6 or later. Music is needed for live playback tests, not the automated test suite. A DAC is optional for monitoring and required only for relevant hardware trials.

```sh
sh Scripts/check.sh
```

This validates the packaging plists, runs the Swift tests, then builds and verifies `dist/RateCue.app`. When available, it uses the `RateCue Local Development` code-signing identity so macOS permission grants remain stable across rebuilds; setting `RATECUE_SIGN_IDENTITY` selects another identity. On a machine without either identity, it falls back to ad-hoc signing and rebuild permissions may change. The development build is not sandboxed or notarized. Quit the old app before opening the rebuilt bundle. The bundle identifier is `org.ratecue.RateCue` (see [The bundle identifier](#the-bundle-identifier)); the CLI executable is named `RateCue`.

Set `RATECUE_BUILD_DIR` when running the check to build and verify a separate
bundle without replacing an existing app.

`Scripts/check.sh` runs these steps in order and stops at the first failure:

1. `plutil -lint` on `Packaging/Info.plist` and the entitlements.
2. `swift test`.
3. The Python tests for the local agent script (`Tests/test_local_agent.py`).
4. `Packaging/build-app.sh`, which builds and signs the bundle.
5. Checks on the built bundle: the MCP helper is present and executable, `--help` runs, `--version` prints the name, version and build from `Info.plist`, the MCP helper answers `initialize` with that same version, and the bundled `LICENSE` and `NOTICE` match the repository's.

**The build.** `build-app.sh` makes one universal release build for `arm64` and `x86_64` and fails if either binary lacks an architecture. It assembles the bundle in a staging directory, generates the icon set from [`Branding/RateCue-Icon-1024.png`](Branding/RateCue-Icon-1024.png), signs the MCP helper and then the bundle with the hardened runtime, and only then replaces the previous bundle.

**Entitlements.** [`Packaging/RateCue.entitlements`](Packaging/RateCue.entitlements) requests Apple Events automation and nothing else. The builds up to 0.9.5 also had the camera and audio input, for the sensors that are now StreamWatch's. The build is not sandboxed.

**Packaging a release.** `sh Packaging/package-release.sh` builds the bundle, then writes a versioned `RateCue-<version>.zip` and its SHA-256 checksum under `dist/`. That is how the release downloads up to 0.9.3 were made. Like `build-app.sh`, it signs with `RateCue Local Development` when the Mac holds that identity, and ad hoc when it does not. It is not notarized. From 0.9.4 the download is made by `Packaging/notarize-release.sh`, which is next.

**A notarized release.** `sh Packaging/notarize-release.sh` is for the Mac that holds a Developer ID. It looks for one Developer ID Application identity in the keychain and for a `notarytool` keychain profile, `ratecue-notary` unless `RATECUE_NOTARY_PROFILE` names another, and stops before the build when either is missing. It then runs `build-app.sh` with that identity, checks that both programs carry the hardened runtime and a secure timestamp, sends an archive of the app to Apple with `notarytool submit --wait`, staples Apple's ticket to the app, asks Gatekeeper with `spctl`, and writes `RateCue-<version>.zip` and its checksum from the stapled app. The app is then taken out of that archive and verified once more. Apple's log of the submission is kept beside the archive as `RateCue-<version>-notary.log`. When Apple or Gatekeeper refuses, no archive is left.

The identity is handed to `codesign` by the SHA-1 fingerprint of its certificate. With several Developer ID identities in the keychain, as after a renewal, `RATECUE_SIGN_IDENTITY` gives the fingerprint of the one to use. The certificate carries the signer's name and team, and so does every signed copy, where `codesign -dvv` shows them. The script prints neither, and neither belongs in this repository. The profile is made once on that Mac with `xcrun notarytool store-credentials`, which asks for an app-specific password and keeps it in the keychain.

The script was first run against Apple's service on Dec 23, 2026, on a MacBook Air with a Developer ID in its keychain and the profile that `RATECUE_NOTARY_PROFILE` named. Apple accepted a trial build of `main` after 27 minutes, with no issue in its log, and `spctl` answered `source=Notarized Developer ID`. 0.9.4 is the first download made with it. [The changelog](CHANGELOG.md) has what was checked.

**First launch of the download on a second Mac.** On Dec 5, 2026 the 0.4.1 archive was downloaded on a MacBook Air, in a standard account, one that is not an administrator. These documents record no earlier launch of the download on a Mac other than the development Mac. From that account macOS asked for credentials. They were entered, and RateCue did not open. Whether they were entered correctly is not known, and no second attempt was made: the next step was a switch to an administrator account on the same Mac. RateCue was opened there, and from then on it opened from the standard account too. The [installation guide](INSTALL.md#if-something-goes-wrong) tells a reader with a standard account to enter an administrator's name and password when asked, and to open RateCue from an administrator account if that does not work.

The observation fits an approval that needs an administrator's rights and is kept for the whole Mac, not for one account. Neither is documented in what was read. Apple's [Mac User Guide](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac) says of **Open Anyway**, "Enter your login password, then click OK", and that the app "is saved as an exception to your security settings". It does not say what an account that is not an administrator must enter, or whether the exception covers every account. Not known: the MacBook Air's processor and version of macOS, at which step macOS asked for the credentials and how it worded the request, whether credentials entered correctly would have been enough, and whether removing the download flag with `xattr` would have worked from the standard account. Nothing was measured on that Mac.

**Continuous integration.** The [macOS workflow](.github/workflows/check.yml) runs `sh Scripts/check.sh` on a `macos-15` runner once for each pull request, on the change as it would be merged. It can also be started by hand, from the Actions page or with `gh workflow run check.yml`. A push starts none. Until Dec 23, 2026 a push started one too, and a change was checked three times: for its branch, for its pull request and for `main` after the merge. GitHub cancels a job that has found no macOS runner after 15 minutes and reports the run as failed, with no step run. On Dec 23 that happened to the run for `main` after three merges of four. A run that ended so shows no steps and the annotation "The job was not acquired by Runner of type hosted even after multiple attempts", and says nothing about the code.

### Tests

The Swift tests need no Music subscription, Automation permission or audio hardware. Use `swift test --filter '<test-name>'` for one test.

A test that needs settings makes a [`TestDomain`](Tests/RateCueTests/TestDomain.swift), a preference domain in a temporary folder, and removes it when it ends. A domain with a plain name leaves an empty file in `~/Library/Preferences` after it is removed.

| File | Covers |
| --- | --- |
| [`VirtualDACTests.swift`](Tests/RateCueTests/VirtualDAC/VirtualDACTests.swift), [`VirtualDACFaultTests.swift`](Tests/RateCueTests/VirtualDAC/VirtualDACFaultTests.swift), [`VirtualDACListenerTests.swift`](Tests/RateCueTests/VirtualDAC/VirtualDACListenerTests.swift), [`VirtualDACSkipTests.swift`](Tests/RateCueTests/VirtualDAC/VirtualDACSkipTests.swift), [`VirtualDACQuickDeedTests.swift`](Tests/RateCueTests/VirtualDAC/VirtualDACQuickDeedTests.swift), [`VirtualDACSweepTests.swift`](Tests/RateCueTests/VirtualDAC/VirtualDACSweepTests.swift) | The switcher as a whole against [a made-up device](#a-made-up-device): the first cases of issue #132; what is done and said when the device does not do as it is told, is gone, or is not RateCue's to set; what a listener does and Music does by itself: skips, one soon after the other, in a track's first moments, taken back at once, or with a track that is slow to come, a step back, a pause, a track put next, several of these within a second, an option turned on or off, another stream or another level; 40 cases made from seeds, and that a seed gives the same run each time. |
| [`RateCueTests.swift`](Tests/RateCueTests/RateCueTests.swift) | The broad suite: evidence ranking, the bit-depth model, alignment, the display, Apple Event construction, transport, fixtures, the switcher, the `check` command and switch trials. |
| [`DecoderLifecycleTests.swift`](Tests/RateCueTests/DecoderLifecycleTests.swift) | The parser and the lifecycle tracker. |
| [`StreamDropTests.swift`](Tests/RateCueTests/StreamDropTests.swift) | A track Music drops to a lossy stream and takes back up, from Music's records of Dec 26, 2026, with no track metadata: what counts as a drop, that the device is left as it is, and `droppedFrom` in the snapshot and in `ratecue_get_format`. |
| [`StreamStepUpTests.swift`](Tests/RateCueTests/StreamStepUpTests.swift) | Switch for the Stream Music Steps Up To: the record Music logs when it chooses a stream, what the tracker keeps of it, and the wait for Music to take up the stream it set aside. [`StreamChoiceFixtures.swift`](Tests/RateCueTests/StreamChoiceFixtures.swift) has the records Music logged for one item, with no track metadata. |
| [`PredictiveSwitchTests.swift`](Tests/RateCueTests/PredictiveSwitchTests.swift) | What becomes of a format written ahead of a track change: when the device gets back what it had, that another device never does, nor one that somebody else has set since, and that nothing is written once the switcher was turned off while the pause waits. |
| [`TrackEndHoldTests.swift`](Tests/RateCueTests/TrackEndHoldTests.swift) | Pause Music While the Device Switches, at a track's end: when the pause goes out, when Music is moved to the end of the track it holds, and that it is not moved to an end that is not its own `finish`. |
| [`MusicLogHelperTests.swift`](Tests/RateCueTests/MusicLogHelperTests.swift) | The log helper: what is installed as root, what the daemon does, and how RateCue reads its file, with stand-ins for `log`, `chown` and `launchctl`. Nothing in it runs as root. |
| [`KeptLabelsTests.swift`](Tests/RateCueTests/KeptLabelsTests.swift) | The stream labels kept between runs: what is kept, what a label read back may do, the file, and the values `menu-status` and the MCP tool `ratecue_get_format` give for them. |
| [`TrackTransitionRegressionTests.swift`](Tests/RateCueTests/TrackTransitionRegressionTests.swift) | Track transitions (skips, steps back, replays, early buffering, a track that changes format after a cold start), replayed from log lines shaped like Music's. The sequences recorded on Dec 4, 2026 are under "Captured 2026-12-04". |
| [`MusicLogEvidenceTests.swift`](Tests/RateCueTests/MusicLogEvidenceTests.swift) | The `log show` backfill and its probe timing. |
| [`MusicPanelTests.swift`](Tests/RateCueTests/MusicPanelTests.swift) | The panel reader and automatic reads, without Music. |
| [`AudioChangeMonitorTests.swift`](Tests/RateCueTests/AudioChangeMonitorTests.swift) | Listener bookkeeping and the refresh gate, with a substitute driver. |
| [`FirstTrackDiagnosticsTests.swift`](Tests/RateCueTests/FirstTrackDiagnosticsTests.swift) | The trace recorder and its assessment. |
| [`MCPAdapterTests.swift`](Tests/RateCueTests/MCPAdapterTests.swift) | The MCP server and tools. |
| [`MCPSchemaTests.swift`](Tests/RateCueTests/MCPSchemaTests.swift) | An answer of each MCP tool against the output schema the same tool gives out, with an app that knows nothing and with one that knows all that is asked. |
| [`NoFormatReasonTests.swift`](Tests/RateCueTests/NoFormatReasonTests.swift) | The reason `menu-status` gives where there is no format. |
| [`InterfaceParityTests.swift`](Tests/RateCueTests/InterfaceParityTests.swift) | The rule that every menu action has a command: the menu's source is read and each action is checked against `MenuCommands` and `RateCue --help`. The rule that every row of the menu has a tooltip, held the same way. That every command and option in `--help` says what it does, and what `menu-tooltips` prints. Also the wording of the Developer Mode results, `developer report`, `developer masters`, and the MCP tools for the displayed format, the app information and the settings a control tool may change. |
| [`SessionOptionsTests.swift`](Tests/RateCueTests/SessionOptionsTests.swift) | Presentation Mode: when the display is kept awake, and that the assertion is really taken and given back. The LosslessSwitcher warning: recognition, wording, that it shows only while RateCue switches, and when Auto Switch counts as switching. Both fields in `menu-status`. |
| [`AlertsOutputTests.swift`](Tests/RateCueTests/AlertsOutputTests.swift) | Keep Alerts Off the Output Device: each case in which alerts are moved or left alone, which built-in output is chosen, the option's default and its `config set` flag, a write refused for a device that is gone, the wording, and the field in `menu-status`. |
| [`MusicVolumeTests.swift`](Tests/RateCueTests/MusicVolumeTests.swift) | Music's digital volume: which replies count as a reading, when the warning shows and what it says, the text for the pointer, the session log lines, when Music is asked, and the field in `menu-status` and in `ratecue_get_format`. |
| [`DepthRoomTests.swift`](Tests/RateCueTests/DepthRoomTests.swift) | The bit depth a device is given for a track whose level Music changes: that it takes an option, which is off by default, and that the device has each track's own depth without it, when it is given, that RateCue by itself breaks into no track for it, how long the device keeps it and what ends that, that a track whose level Music leaves alone has its own depth, ahead of it and after a skip, devices that offer other depths, that nothing changes where no level is changed or the depth is not set, what the session log says, and the field in `menu-status` and in `ratecue_get_format`. |
| [`ListenersChoiceTests.swift`](Tests/RateCueTests/ListenersChoiceTests.swift) | The listener's click on an option that says what the device is given: that each of the three sets the device for the track that plays, that no other option does, nor turning the switcher or **Match Bit Depth** off, nor opening RateCue, that the click is not lost while Music is paused or plays a stream it dropped the track to, that a track in its last two seconds is left to the next one, how long the write has, that it is held to the guards of every other and goes by the decoder's report, and what becomes of a write that is under way. |
| [`OpenedInATrackTests.swift`](Tests/RateCueTests/OpenedInATrackTests.swift) | RateCue opened in the middle of a track: from when a reading of Music's panel counts, for a track that plays already, for a pause of it, for the one after it, one that has just begun and one that was paused, and for a device found in the middle; and that the room for Music's changes of level outlives a restart, for that device at that format alone. |
| [`DeviceMatchTests.swift`](Tests/RateCueTests/DeviceMatchTests.swift) | Whether the device has the format of the track: a match, a difference and the three that are on purpose, each with its words, what counts with **Match Bit Depth** off and on a device that does not offer the track's depth, every case in which RateCue does not say, and the fields in `menu-status` and in `ratecue_get_format`. |
| [`MusicLevelTests.swift`](Tests/RateCueTests/MusicLevelTests.swift) | The level Music gives a track by Sound Check: the record as logged and what is not one, which item it belongs to at a skip, a seek, a change of rate and a track that follows on the same queue, a change inside a track, the queue that a pause gives it, when the arrow and the line show and what they say, the session log lines, and the field in `menu-status` and in `ratecue_get_format`. |
| [`PausedTrackTests.swift`](Tests/RateCueTests/PausedTrackTests.swift) | Which item the current track is in a pause: the one it had while it played, none for another track, and none where Music names no track. |
| [`TrackMasterTests.swift`](Tests/RateCueTests/TrackMasterTests.swift) | How a track was mastered: the record as Music logged it and what is not one, that it tells nothing of a format, which item it belongs to when the next one is prepared or another is put next, what is called the loudness war and what a dynamic master, the words, the bits that get through to a device while Music turns a track down, and the fields in `menu-status` and in `ratecue_get_format`. |
| [`ResourceUseTests.swift`](Tests/RateCueTests/ResourceUseTests.swift) | Processor and memory use: the units against `getrusage`, a real child process followed from start to end, the one-minute meter, the wording, and the field in `menu-status`. |
| [`TrackKindTests.swift`](Tests/RateCueTests/TrackKindTests.swift) | A track with no decoder report: what each kind Music gives is taken to mean, the `lossy` estimate and its rank below all other evidence, and the fields in `probe-format` and `menu-status`. |
| [`FilePlayerReportTests.swift`](Tests/RateCueTests/FilePlayerReportTests.swift) | A track Music gives no rate for: the file player's three records as Music logged them, the join that gives the rate, the tie to a track, what each codec code is taken to mean, the estimate and its rank below all other evidence, the rule that a lossy file leaves no Lossless panel to read, and the fields in `menu-status` and `ratecue_get_format`. The end of a track the file player plays: the record of the end it scheduled, as Music logged it on Dec 24, 2026, the item it belongs to, the report made ahead for the second of two such tracks, which end a write made ahead goes by and which queued item it takes, and where the boundary then falls. |
| [`DolbyAtmosTests.swift`](Tests/RateCueTests/DolbyAtmosTests.swift) | A track Music plays as its Dolby Atmos mix: the item's three records as Music logged them, what leaves a stream `lossy` with no name, the name given by label and report together and by the report alone, the display with no bit depth, **Up Next**, the mark in the kept labels, and the fields in `menu-status` and in `ratecue_get_format`. |
| [`TwoPlayerTests.swift`](Tests/RateCueTests/TwoPlayerTests.swift) | Music running two players: the player read from a report, a track that plays on given the item prepared for it, from the records as Music logged them, every case in which a prepared item is not taken, the first of two items that report together, a track started over, a run of skips and steps back, the track playing at launch, **Up Next** from a prepared item, the start of the track before, which record of a start calls for a new look at Music, and the timing of a change of track. |
| [`MenuBarBrandTests.swift`](Tests/RateCueTests/MenuBarBrandTests.swift) | The menu bar item: the name when nothing is playing or both fields are hidden, `— / —` only while a track plays, the mark alone when the name is dropped, what VoiceOver reads, the warning mark to the left of RateCue's mark and the arrow after the format, each in its own color and told from the other by shape and by color, both at once, the item with the mark switched off and that it is never empty, the option, and the mark: the waveform's bars against the heights measured in the icon, then the mark drawn into a bitmap and checked point by point for its shape, its colors on a dark and a light bar, and that it has color only while monitoring is on. |
| [`UpdateCheckTests.swift`](Tests/RateCueTests/UpdateCheckTests.swift) | The update check, without the network: version parsing and comparison, the request, the choice of the newest release from GitHub's list as it was on Dec 4, 2026, failures, the daily schedule and the wording. |
| [`StreamWatchModelsTests.swift`](Tests/RateCueTests/StreamWatchModelsTests.swift), [`AppInformationTests.swift`](Tests/RateCueTests/AppInformationTests.swift) | Saved models and keys; version reporting. |
| [`RemoteHelperTests.swift`](Tests/RateCueTests/RemoteHelperTests.swift) | RateCue Remote's helper, with a stand-in for its command and for `launchctl`: how it is shown running, stopped, started by hand, older and newer than RateCue reads; that nothing but `status` is asked of a helper RateCue cannot manage; start, stop and restart, and what is waited for; a pairing followed from the command's lines to its end, and one that is no longer followed; the pairing window, which comes forward before the helper is asked, shows a refusal, follows a pairing to its end, opens the next one after that and not before, and opens none once it is closed; its texts before and after; the QR code read back from its picture; and what the command line refuses. |
| [`StreamWatchControlTests.swift`](Tests/RateCueTests/StreamWatchControlTests.swift) | Stopping and restarting a StreamWatch service, with a stand-in for launchd that takes its time to let a program go. |
| [`LinkedStartTests.swift`](Tests/RateCueTests/LinkedStartTests.swift) | When a program that was started through a link starts itself again. `Scripts/check.sh` does it with both programs of the built app. |
| [`AppIdentityTests.swift`](Tests/RateCueTests/AppIdentityTests.swift) | The bundle identifier: that `Packaging/Info.plist` carries the one the code checks, that a menu app is still taken for running when macOS's list leaves it out for a moment, that preferences saved under the earlier identifier are copied once, and the log line that says how many were copied. |
| [`Tests/test_local_agent.py`](Tests/test_local_agent.py) | The local agent script. |

#### A made-up device

The tests in [`VirtualDAC`](Tests/RateCueTests/VirtualDAC) run RateCue's own switcher, from Music's records and the looks at it to the write and its readback, with no Core Audio, no Music and no device ([issue #132](https://github.com/troylefevre65/RateCue/issues/132)). `VirtualHardware` answers the calls of `CoreAudioCalls` for devices whose profiles are made up. `VirtualMusic` plays a queue, logs what Music logs and answers what Music is asked, at the moments given in the comments of the code. `VirtualHost` has the app's loop around the switcher. `VirtualClock` stands for time: nothing waits for real, and the same inputs give the same run.

What a device is to have is worked out from its profile in `VirtualBench`, and not by RateCue's code. A profile is no product, and a case that passes says nothing of one. Nor is the made-up Music the real one: it does what was seen of Music on one Mac.

Core Audio tells RateCue when Music's output begins to run or stops and when it goes to other devices, and RateCue throws away the look it is making then. What the real one tells was seen on one Mac, with macOS 27.3.1 and a USB DAC, on the evening of Dec 28, 2026:

- **At 12 changes of track at which the DAC kept its format,** seven of them skips, it told nothing. The made-up one tells nothing there either, but for about a quarter of the cases from seeds, in which it tells at each start of a track. The first form of these tests knew only that, and it hid faults.
- **At 13 changes of the DAC's format** Music had no device for a while, and both ends of that were told ([the times](#reading-devices-and-the-route)). The made-up one gives it back after about a tenth of a second, or in four of ten cases from seeds once the change is over.

**To run them:**

```sh
swift test --filter VirtualDAC             # the written cases and 40 seeds, as in Scripts/check.sh
sh Scripts/virtual-dac.sh                  # a sweep: 2,000 changes of streams, from seed 1
sh Scripts/virtual-dac.sh 5000 1000        # 5,000 of them, from seed 1000
sh Scripts/virtual-dac.sh quick plain 200  # 200 cases of quick deeds
sh Scripts/virtual-dac.sh replay cases.jsonl
```

**Before a release,** on the commit that ships, both sweeps are run: `sh Scripts/virtual-dac.sh 2000 1` and `sh Scripts/virtual-dac.sh 2000 1000`. Nothing may be wrong in them, and nothing different the second time. Then `python3 Scripts/moments/count-the-moments.py .` goes through some 26,000 moments at which a second deed follows the first, one by one, and has to end with 0.

A sweep runs each case twice and says whether both runs were the same, to the microsecond. Its report goes to the terminal and, as text and JSON, to `.build/virtual-dac`: the revision, the seeds, what became of the changes on each profile, how long the device took, and for each fault the smallest case that still has it. The exit code is 0 only when all held that must hold.

**A case** is one line of JSON: a device, RateCue's options, a queue of tracks, and what is done and when, in seconds after the first track is heard. A seed gives one. So does a hand:

```json
{"name": "a skip", "profile": "Per-rate", "startsAt": {"rate": 48000, "depth": 24}, "options": {"switcher": true, "matchBitDepth": true, "atLeast24Bits": false, "lead": 300, "hold": false}, "tracks": [{"stream": {"rate": 44100, "depth": 16}, "length": 40}, {"stream": {"rate": 96000, "depth": 24}, "length": 40}], "acts": [{"at": 12.5, "deed": "skip"}], "timing": {}}
```

`VirtualScenario.swift` has the deeds and what else a case can say, and `VirtualDevice.swift` the profiles. Music's log and the device are two inputs that know nothing of each other: what a track is comes from the queue alone.

**Quick deeds.** A seed of the sweep leaves 4 to 45 seconds between two things, which is time enough for all that RateCue waits for. Both sweeps passed while faults were there that 0.11.6 mends: cases like these found them, the count of moments, and the development Mac's own rounds of cases. `quick` makes cases in which two to five things come within moments of each other, five times in each ([`VirtualQuickDeeds.swift`](Tests/RateCueTests/VirtualDAC/VirtualQuickDeeds.swift)):

| Kind | What comes on the heels of what |
| --- | --- |
| `plain` | What a listener does with Music: a skip, a step back, a pause, a move along the track, a track put next |
| `labels` | The same, and now and then Music's log names another stream for a track than the one it plays in |
| `options` | Clicks in RateCue as well |
| `device` | The device goes and comes back, Music plays to another one for a while, or somebody sets the device by hand |
| `ignored` | Music ignores a skip now and then |

They are judged more strictly than the others: a device that is left at another format is wrong there also where RateCue has said that it came too late.

**Known failures.** Eight cases are known in which RateCue leaves the made-up device wrong, or shows less of a track than it could. All were found by made-up cases: the first three by `quick`, the next four by rounds of cases that the development Mac made for 0.11.6, and the eighth by the cases for that version's last mend. Each takes deeds within moments of each other, a Music that is slower than a seed makes it, or one that gives no answer for longer than a seed has it. None was seen with the real Music, and whether the real Music brings one about has not been tried. No release waits for them, and they stay recorded here until they are mended.

The cases are the lines of [`virtual-dac-known-failures.jsonl`](Tests/virtual-dac-known-failures.jsonl), each as small as it could be made. A case that is judged strictly ends 14 seconds after its last deed, and the table says how things stand then. `sh Scripts/virtual-dac.sh replay Tests/virtual-dac-known-failures.jsonl strict` shows them, and ends with 1 as long as one is left. [`VirtualDACKnownFailureTests.swift`](Tests/RateCueTests/VirtualDAC/VirtualDACKnownFailureTests.swift) runs each as a known issue, so the full check passes with them. It fails when a case comes right, and when one goes wrong in another way than its line says under `wrong`. Then the line and its row here are changed, or go.

| Case | What is done | What goes wrong |
| --- | --- | --- |
| `quick deeds, plain 3410, smaller` | **Switch Ahead of Track Change** at 500 ms and **Pause Music While the Device Switches** are on. A skip 0.2 s before a track's end, a step back 0.19 s after it, and a skip 0.77 s after that | The device is left at 176.4 kHz / 24 bits, the format of the track before, under a track of 192 kHz / 24 bits. The session log says "Switch deadline passed" |
| `quick deeds, options 1488, smaller` | **Switch Ahead of Track Change** at 0 ms and **Pause Music While the Device Switches** are on. A step back 0.33 s before a track's end, and **Match Bit Depth** turned off 0.25 s after it | The device is left at 48 kHz / 16 bits, the format of the track that follows, under the track that plays again at 96 kHz / 24 bits. The session log says "Switch deadline passed" |
| `quick deeds, plain 8175, smaller` | Three skips in the first two seconds of a track that began by itself: the second 0.69 s after the first, the third 0.023 s after the second | 1.6 s after the last skip the device is set to 88.2 kHz / 24 bits, the format of the track that the first skip led to and the second left |
| `rightAfterSkip 361` | A skip, and a move along the new track 0.35 s after it | The device stays at 44.1 kHz / 16 bits, the format of the track before, under a track of 192 kHz / 24 bits, and the session log does not say why. RateCue shows the rate without the bit depth |
| `rightAfterSkip 736` | A skip, and a move along the new track 0.77 s after it | The device has the track's format, 88.2 kHz / 24 bits, and RateCue does not show that format as confirmed |
| `lateNames 100` | Music names a new track 1.18 s after it begins, where a seed has it take 0.12 s at most. Two skips 0.99 s apart, and a move along the track 1.04 s after the second | The device stays at 44.1 kHz / 16 bits, the format of the first track, under the third at 192 kHz / 24 bits, and the session log does not say why. RateCue shows the rate without the bit depth |
| `earlySlowAnswers 0` | Nothing is done. Music takes 0.12 s for each answer, where a seed has it take 0.03 s at most, and the first track has another rate than the device | The device is not set: it stays at 48 kHz / 24 bits under a track of 44.1 kHz / 24 bits. The session log says "Playback changed or the switch deadline expired." and "Switch deadline passed" |
| `no answer as a track begins, 1.5 s` | Nothing is done, and **Switch Ahead of Track Change** is off. A track of another format follows by itself, and Music gives no answer for 1.5 s, from 0.3 s after that track begins | The device is not set: it stays at 44.1 kHz / 16 bits, the format of the track before, under a track of 96 kHz / 24 bits. The session log says "Switch deadline passed" |

**The track after.** Where deeds leave the device at another format, in the first, second, fourth and sixth row, that lasts for the one track: the next track sets the device right again. So it does in the last row, where a silence of Music left it there. That is of Dec 29, 2026, with each case run on to the end of its queue and one more track of another format behind it. In the second row the next track gets its rate alone, since the case itself turns **Match Bit Depth** off. In the seventh row nothing is ever written, as that case's Music is slow all the time.

**The row with slow answers has a sharp edge.** Before it writes, RateCue looks at Music once more. That look asks seven questions and has to be through within half a second, so by arithmetic no write comes about where each answer takes 0.072 seconds or more. The development Mac tried it with the made-up device on Dec 29, 2026: in 144 cases with answers of 0.015 to 0.070 seconds nothing was wrong, and in 240 cases from 0.075 seconds on not one change of rate reached the device, with **Switch Ahead of Track Change** or without it. `osascript -l JavaScript Scripts/time-music-answers.js` asks the real Music those seven questions once a second and says how long it took, with questions only. On the Mac with the DAC, with macOS 27.3.1 and RateCue 0.11.5, 600 looks from 5:10 PM on that day took 0.105 seconds in the middle and 0.121 seconds at 99 of 100, and the longest answer of a look took 17.5 ms in the middle and 32 ms at 99 of 100. Three answers of the 4,200 took 0.19, 0.83 and 0.83 seconds, and the two looks with an answer of 0.83 seconds took 0.92 seconds, more than the half second. Those two began about six and about five seconds after their tracks began, and the third within a second of its track's start, each give or take a second. They came at two of the three tracks that began in that time. Other programs asked Music then as well, one of them started anew seconds before the first of the three, and tests ran on that Mac at a low priority. What a single slow look does to a write was not seen there: the device had the rate of both tracks already.

**The row with no answer is a narrow one.** Since 0.11.6 RateCue asks again at once while a track has begun that it has not seen, and where its look just before a write gets no answer, it tries again until two seconds into the track. What is left was counted with the made-up device on Dec 29, 2026: a track of 96 kHz / 24 bits after one of 44.1 kHz / 16 bits, and a Music that gives no answer from one of 25 moments, 0.05 s apart, with the track's beginning at eight places between two of RateCue's looks. That is 200 cases for each length of the silence, judged strictly. Where the track follows by itself, the moments go from 0.4 s before it begins to 0.8 s after it. With **Switch Ahead of Track Change** off the device was left at the old format in none of the 200 for a silence of 0.83 s and of 1.2 s, in 6 for 1.5 s and in 48 for 1.8 s. Where a skip brings the track, the moments go from the skip to 1.2 s after it, and the track begins 0.26 s after the skip: none, none, 8 and 40. In all 14 with 1.5 s the silence begins 0.2 to 0.3 s after the track does. With the option at 150 ms and at 300 ms nothing was wrong in any of the 3,200 cases. The development Mac's own count for the mend, with other cases, is in [pull request 148](https://github.com/troylefevre65/RateCue/pull/148).

With the real Music a look that comes to nothing as a track begins is common, and that is all that was seen of this row. On the Mac with the DAC, with macOS 27.3.1, RateCue 0.11.6 and the option at 150 ms, the session log of 47 minutes from 6:22 PM on Dec 29, 2026, has "Holding current playback through transient Music observation failure" 17 times, each near a change of track: within a second of 8 of the 13 changes, and once more four to seven seconds into 8 of them. Two such looks in a row came once and three never, and the device had each track's format. How long Music gave no answer each time was not measured. Three session logs of 0.11.5 from that Mac, of Dec 28 and 29, have the line within a second of 24 of 37 changes.

**Music has one player here.** So it did on the Mac with the DAC. In the mode with [two players](#two-players-the-next-item-reports-early) no case runs here, and no device has been switched. That mode is not qualified.

**What must hold,** in every case and at every write:

- The switcher is on, the device is the one chosen, wired and played to by Music alone, and what is written is advertised, in the channels and the mixing mode that the device has.
- Something called for the write: a track that begins or is about to, another stream inside one, a command, an option. It is for a stream of that moment, by what Music's log names or by what is heard, or it gives the device back what it had before it was prepared for a track that did not come.
- A track that had its time ends with the device at its format, by one write. There are two where Music's log had named another stream, and where the room of **At Least 24 Bits When Music Changes the Level** was given ahead for a track that Music then leaves alone. For one reason alone the same format may be written once more: when Music gives a new track's name for a moment with the position of the track before, RateCue takes the next position for another start of the track. The report counts how often a format was written once more, on a device that refuses a write or ignores it too.
- A stretch in which nothing happens is held as well, once there was time for all that RateCue waits for, however crowded the time before it was. The device has the stream's format, or RateCue has said why not. The stream's own format is shown as confirmed. What is said of the device follows from the stream, the device and the options. The report counts these stretches.
- What RateCue says is so. A format shown as confirmed is the one that is heard. The format given for the device is the one it has. A device that is said to match a format, to be set to it or to be prepared for it has it.
- Music plays on after a write that held it.
- RateCue asks Core Audio nothing that the made-up device does not know, and has nothing under way once it was quit.

**What became of a change** is one of these. A report counts them for each profile:

| Outcome | What it is |
| --- | --- |
| `ready` | The device had been set for the stream before it was heard |
| `set` | It was set while the stream was heard already |
| `alreadyThere` | It had the format, and nothing was written |
| `left` | It is not RateCue's to set, cannot be set to that, or is left on purpose, and nothing was written |
| `failed` | The device was made to refuse, to ignore the write or to go elsewhere |
| `late` | It was not set in time in a run of changes, and the session log says so |
| `overtaken` | Something else came before there was time to tell |
| `unknown` | Music logged a skip in the first second of a track, or on its way to it, and did not carry it out. RateCue then cannot tell which track plays, and leaves the device, or has it ready for the next track for some four seconds. [Skips, traced](#skips-traced) has why. Or the track followed another one by itself within 0.75 seconds of that one's start, as it does when that one is moved to its end as it begins. RateCue withholds the reports of both (`competingMargin`), and shows the rate as unverified |

**What StreamWatch recorded** can be put through the same:

```sh
python3 Scripts/virtual-dac-cases.py > my-cases.jsonl
sh Scripts/virtual-dac.sh replay my-cases.jsonl
```

The script takes the order of the tracks, their formats and when each was left, and no title, name, identifier or date. The lengths are still those of what was played: keep the file off public pages.

### Versions

The app and bundled CLI use `CFBundleShortVersionString` and `CFBundleVersion` in [`Packaging/Info.plist`](Packaging/Info.plist). About and `"$ratecue" --version` read the same values. Update both deliberately for a release; the build scripts do not increment them and have no independent version numbers. The release's tag must be `v` followed by the same version, or [the update check](#checking-for-updates) will not find it. Script changes are tracked with the project revision.

The menu's **About RateCue**, **Help**, and **Credits** entries show the installed version and build, usage and build guidance, and project attribution.

## Related documents

- [How Apple Music behaves](MUSIC-BEHAVIOR.md): the observations on this page in short, arranged by Music's behavior, with what was seen once or never explained and what was never looked at.
- [Specification](SPECIFICATION.md): the required behavior, the confidence model, the privacy boundaries and the release criteria.
- [Development and test plan](PLAN.md): the CLI cookbook, lab procedures, measured results and outstanding qualification gates.
- [Local agent and MCP adapter specification](MCP-SPECIFICATION.md) and its [development plan](MCP-PLAN.md).
- [How RateCue compares](COMPARISON.md): the same problem as other projects solve it.
- [Contributing](CONTRIBUTING.md): the workflow, and what a report or a change should include.
- [StreamWatch for developers and engineers](https://github.com/troylefevre65/StreamWatch/blob/main/DEVELOPER-ENGINEER.md): the collector and research agent whose records shaped this detection.
