# RateCue support bundle: proposed specification

Status: proposed. Nothing in this document is implemented. It defines observable behavior and acceptance criteria for a file a listener can export when asking for help, and the minimum any tool must do before it reads one. The [product specification](./SPECIFICATION.md) remains authoritative for RateCue; where the two disagree, that one wins and this one is corrected.

## 1. Purpose and scope

A listener reports a problem: a stutter at a track change, the wrong format on display, a DAC that did not follow. Today the developer can ask for **Copy Diagnostics**, which is one moment in text, or ask the listener to install StreamWatch, which needs Python, a LaunchAgent, a remote login and a model server. The first is too little and the second is too much.

A support bundle is the middle: one file, written by RateCue alone, holding what RateCue observed and did over a bounded stretch of listening. The listener reads it, decides whether to send it, and sends it by their own means. The developer imports it into an analysis store and examines it there, with whatever tools and models the developer has. The listener's Mac runs no model, no collector and no extra service.

In scope:

- a recording that RateCue keeps in memory while the listener has it turned on;
- the bundle file: its container, its contents field by field, and its limits;
- what a bundle never holds;
- what an importer must check before any of it is used.

Non-goals: telemetry, automatic or scheduled export, upload of any kind, crash reporting, a qualification report, and a replacement for the StreamWatch collector. The collector records more, including Music's log lines, for research on a Mac the researcher controls. A bundle is deliberately narrower, because it leaves the listener's Mac.

## 2. Terms

- **Support recording**: the bounded, in-memory record RateCue keeps while **Record for Support** is on.
- **Support bundle**: the file exported from RateCue. It holds a snapshot of the present and, when a recording exists, the recording.
- **Named string**: one of the few values in a bundle that is text from outside RateCue. Section 6 lists every one.
- **Importer**: any tool that reads a bundle. It is not part of RateCue.
- **Case**: one imported bundle in an analysis store.

## 3. What the listener does

All of this is in **Advanced Diagnostics**, as [section 2 of the product specification](./SPECIFICATION.md#2-menu-bar-and-settings) requires of diagnostic tools.

1. **Export Support Bundle…** is always available. With no recording it writes a snapshot: the environment, the devices, the settings and the present state. This needs nothing turned on beforehand.
2. **Record for Support** is default-off. Turning it on requires a confirmation that states what will be recorded, what will not, that nothing leaves the Mac until the listener exports and sends a file, and when the recording ends by itself. If **Monitor Apple Music** is off, the confirmation says that only device changes will be recorded until it is turned on. Recording does not require Developer Mode.
3. While recording, **Mark This Moment** offers a fixed list: **Stutter or Dropout**, **Format Changed Late**, **Wrong Format Shown**, **Silence**, **Something Else**. A mark records the kind and the time. It takes no typed text; the listener's own account belongs in their message, not in the bundle.
4. **Export Support Bundle…** first shows a summary: the period covered, the number of records of each kind, every named string that will be written, the list of what is not included, and the file's size. The listener then chooses where to save. After saving, RateCue shows the file's SHA-256, so that the listener can quote it and the developer can confirm which file arrived. The summary says that a file attached to a public issue can be downloaded by anyone.
5. **Leave Device Names Out** is a choice in that summary. With it, each device name is written as `Device 1`, `Device 2` and so on.
6. **Discard Support Recording** drops the recording at once and turns recording off.

RateCue never sends, uploads or attaches a bundle, and never opens a network connection for one. Outside Developer Mode the update check stays the only use RateCue makes of the network.

Every item above has a command-line entry point through the app control channel, held to the menu by the same test as the rest:

```
RateCue support status
RateCue support start [--window 30m|2h|8h]
RateCue support stop
RateCue support mark stutter|late|wrongFormat|silence|other
RateCue support export <file> [--omit-device-names]
RateCue support discard
```

`support start` prints the statement the confirmation shows. The automation interface (MCP) offers no tool that starts a recording, marks, exports or discards. Like Presentation Mode and the automatic update check, these are for a person to do. A read-only status may say whether a recording is in progress.

## 4. Limits and retention

| Limit | Value |
| --- | --- |
| Period kept | The most recent 2 hours by default; 30 minutes or 8 hours by choice. |
| Records kept | At most 20,000. |
| Marks | At most 200 in one recording. |
| Devices described | At most 32. |
| Recording ends by itself | 24 hours after it was turned on. |
| Exported file | At most 4 MiB. |
| Named string | At most 64 characters, with control characters removed. |

- When a limit on period or records is reached, the oldest records are dropped and the count of dropped records is kept. A bundle says how many were dropped and why.
- When the records kept would exceed the file limit, the export drops the oldest first, says so in the summary, and records the count.
- The recording lives in memory only. Recording alone writes nothing to disk. Quitting RateCue, or RateCue ending for any other reason, drops it. A problem that ends RateCue is therefore not captured; macOS's own crash report is the record of that.
- A saved bundle, a copy the listener sent, and a copy an importer made have separate lives. Discarding the recording deletes none of them.
- Recording adds no query, wait or write to Music, to the log, or to an audio device, and nothing it holds feeds the display, the confidence model or any decision to write. It observes what the monitor already does. Playback and display observations are recorded when they change, with a playback record at least once a minute while Music plays.

## 5. The bundle file

One UTF-8 JSON document, written with sorted keys and line breaks so that a person can read it in any text editor. It is not an archive and contains no other file. The suggested name is `RateCue-Support-<date>-<first eight characters of the bundle identifier>.json`.

An abridged example, with `...` where fields are left out:

```json
{
  "about": "A RateCue support bundle: what RateCue observed and did, with no track titles. See SUPPORT-BUNDLE-SPECIFICATION.md.",
  "bundleFormat": { "major": 1, "minor": 0 },
  "bundleID": "1f3a9c2e-6c1b-4d5e-9a57-0b6f2f0c8d11",
  "createdAt": "2026-12-06T20:41:07Z",
  "notIncluded": ["trackTitles", "artists", "albums", "..."],
  "environment": { "ratecueVersion": "1.2.3", "macOSVersion": "27.2.1", "...": "..." },
  "devices": [ { "index": 1, "name": "Eitr 2", "transport": "usb", "...": "..." } ],
  "present": { "displayRateHz": 44100, "displayBitDepth": 16, "...": "..." },
  "recording": {
    "startedAt": "2026-12-06T19:05:44Z",
    "window": "2h",
    "droppedRecords": 0,
    "records": [
      { "seq": 1, "atMilliseconds": 0, "type": "playback", "state": "playing", "item": 1, "...": "..." },
      { "seq": 2, "atMilliseconds": 412, "type": "decoder", "kind": "reported", "lifecycle": 1, "rateHz": 44100, "bitDepth": 16 },
      { "seq": 3, "atMilliseconds": 96510, "type": "mark", "kind": "stutter", "from": "menu" }
    ]
  }
}
```

- `bundleID` is a random identifier made at export. It is derived from nothing on the Mac.
- `createdAt` and `recording.startedAt` are UTC, to the second, with no time zone. Every record carries `atMilliseconds`, counted from the first record kept on the monotonic clock, and `seq`, which rises by one.
- `recording` is null when there was no recording.
- `notIncluded` is the fixed list in section 7, so that the file states its own limits.
- `bundleFormat.major` changes when a reader of the earlier format would misread the file. `minor` changes when fields or record types are added. A field is never reused with a new meaning.
- The export is validated against this specification before it is written. A bundle that fails is not written, and the listener is told.
- A bundle carries no signature. Anyone can edit one. It is diagnostic evidence from an unauthenticated source, and section 9 treats it so.

## 6. Contents

The bundle is an allow-list. A value not named in this section is not written, and a test holds this section and the encoder together. Apart from the named strings, every value is a number, a boolean, a timestamp, or a word from a fixed list defined here.

**Named strings.** These are the only text from outside RateCue:

| Field | What it is | Rule |
| --- | --- | --- |
| `devices[].name` | The audio device's name as Core Audio gives it | Shown in the export summary; replaced by `Device <n>` on request. A name the listener gave an aggregate device is theirs to check. |
| `environment.hardwareModel` | The Mac's model identifier, such as `Mac14,3` | Written only when it matches letters, digits and one comma. |
| `environment.otherRateSwitchers[]` | Names from RateCue's own list of known apps | Never a name RateCue does not already know. |

### Environment

| Field | Values |
| --- | --- |
| `ratecueVersion`, `ratecueBuild`, `distribution` | Version and build; `release` or `localBuild` |
| `macOSVersion`, `macOSBuild`, `architecture`, `hardwareModel` | As the system reports; `arm64` or `x86_64` |
| `logPrivacyProfile` | `installed`, `notInstalled` or `unknown` |
| `permissions` | For Music automation, Accessibility, camera and microphone: `granted`, `denied` or `notDetermined` |
| `settings` | Each on/off setting in RateCue's menu, by its settings name, and the Switch Ahead lead in milliseconds or null |
| `preferredDeviceSelected`, `localFileAuthorized` | Booleans. Neither the device's identifier nor the file's path is written. |
| `otherRateSwitchers` | See named strings |

Developer Mode appears only as a boolean. No endpoint, model name, key or agent setting is written.

### Devices

One entry per output device at export, and a `device` record when one changes during a recording.

| Field | Values |
| --- | --- |
| `index` | A small number given in order of first appearance in this bundle |
| `name` | Named string |
| `transport` | `builtIn`, `usb`, `thunderbolt`, `hdmi`, `displayPort`, `bluetooth`, `airPlay`, `aggregate`, `virtual` or `other` |
| `isPreferred`, `isMusicOutput` | Booleans |
| `nominalRateHz`, `physicalFormat` | Current rate; current format as rate, bit depth, channels and whether mixable |
| `availableRates`, `physicalFormats` | What the device advertises: rate ranges, and formats as rate range, bit depth, channels, mixable and integer |
| `isRateSettable`, `isPhysicalFormatSettable` | Booleans |

### Present state

The typed fields of RateCue's status snapshot: playback state, the displayed rate, depth and lossy flag, `certaintyLevel`, `publicationStatus`, the correlated depth with its priors and posteriors, the conflict and evidence flags, the upcoming item's stage and format, the decoder feed's state, the device's rate and depth, the last predicted switch, and resource use. The menu title, status sentences, the process identifier and Music's description of a track's file are not written; the last is reduced to `lossy`, `lossless` or `unknown`.

### Records

| `type` | Fields beyond `seq` and `atMilliseconds` |
| --- | --- |
| `playback` | `state` (`playing`, `paused`, `stopped`, `unavailable`); `item`; `positionMilliseconds`; `durationMilliseconds`; `trackRateHz`; `fileKind` (`lossy`, `lossless`, `unknown`); `reason` (`change`, `heartbeat`) |
| `decoder` | `kind` (`queued`, `queuedLossy`, `prebuffered`, `prebufferedLossy`, `orderedRendering`, `reported`, `skipRequested`, `backRequested`); `lifecycle`; `rateHz`; `bitDepth`; `fromPlayer`; `logOffsetMilliseconds` |
| `display` | The displayed rate, depth and lossy flag; `certaintyLevel`; `publicationStatus`; correlated depth and posteriors; conflict and evidence flags; `upcoming`; detection times in milliseconds |
| `device` | `index`; `event` (`formatChanged`, `routeChanged`, `appeared`, `disappeared`); the format after the change |
| `switch` | `trigger` (`predictedBoundary`, `skip`, `back`, `decoderReport`, `panel`, `qualified`); target and prior formats; `commandOrigin` (`window`, `elsewhere`); every offset of the predicted-switch record, in milliseconds from the decision; `paused`, and for a pause aimed at the track's end `pausedBeforeEndMilliseconds` and `pauseOutcome` (`movedToEnd`, `nextTrackStarted`, `notMoved`); `outcome`, with the values the status snapshot already defines |
| `health` | `component` (`decoderFeed`, `musicEvents`, `panel`, `device`, `recording`); `code` from a fixed list; `count` |
| `resource` | Processor percentages and memory in bytes, once a minute |
| `mark` | `kind` (`stutter`, `late`, `wrongFormat`, `silence`, `other`); `from` (`menu`, `cli`) |

- `item` stands for a track and `lifecycle` for one play of one queue item. Each is a small number given in order of first appearance in this bundle. The identifiers they stand for are never written, and the table that relates them is dropped with the recording. The same track played twice in one recording has the same `item`; nothing relates it to another bundle or to the catalog.
- `logOffsetMilliseconds` is the time on Music's log record, relative to the wall-clock time of the first record kept. Wall-clock jumps are not measured. It must not be compared causally with `atMilliseconds`.
- A `health` record carries a code, never the system's error text.

## 7. What a bundle never holds, and what it can still show

Never written, whatever the settings and whatever Music logs:

- track titles, artists, albums, artwork and lyrics;
- Music's identifiers for tracks, playlists and the library;
- anything about an Apple Account or subscription;
- log text, from Music or any other process, including on a Mac with a log-privacy profile installed;
- audio and video, from any source;
- file and folder paths, the user name, the computer name, host names and network addresses;
- a device's unique identifier or serial number;
- API keys, model endpoints, model names and agent settings;
- the clipboard, and anything from another app beyond the name of a known rate switcher.

A bundle is not anonymous. It shows:

- when Music was playing during the period, to the second, in UTC;
- the length of each track and the order they played in. A run of track lengths can identify an album to someone who looks for it;
- the Mac's model and macOS version, and the names of its audio devices unless left out;
- which RateCue options were on.

The export summary says this in plain words. The timing is the subject of most reports, so it is kept at full precision.

## 8. Relation to RateCue's other exports

| Export | What it is | After this |
| --- | --- | --- |
| **Copy Diagnostics** | One moment, as text for a person | Unchanged |
| **Qualification Snapshot…** | One moment of qualified evidence, as JSON | Unchanged |
| **Copy First-Track Trace (Beta)** | Up to 512 events over two minutes from the first played track, behind a launch flag | Unchanged; its bounds, its validation before export and its rule that collection persists nothing are the precedent for sections 4 and 5 |
| `menu-status` | The live snapshot, for scripts on the same Mac | Unchanged; the bundle takes its typed fields through its own allow-list and is not a copy of it |

## 9. Importing a bundle

A bundle arrives from a stranger and its contents may reach a model's prompt. An importer must:

1. Refuse a file over 4 MiB before parsing it, and read nothing else: no archive, no path, no address in the file is followed, and nothing in it is executed.
2. Refuse a file that is not one JSON object, or whose `bundleFormat.major` it does not know.
3. Check every value it keeps against section 6: type, range, membership of the fixed list, and for named strings the length and character rules. A record that fails is dropped and counted. A value the importer does not know, in a format it does know, is ignored and counted.
4. Check that `seq` rises by one and `atMilliseconds` never falls, and that the counts agree with what the file says of itself.
5. Record the case: the file's SHA-256, `bundleID`, the format, the time of import, the importer's version, and the counts of records kept, dropped and ignored. Importing the same file twice makes one case.
6. Tag every imported row with its case. A row from a bundle is never merged with rows the store's own collector observed.
7. Give a model numbers and fixed words only. A named string is shown to a person; a model is given the device's `index` and `transport` in its place, unless the person running the analysis chooses otherwise for that case.
8. Keep what a model concludes apart from what the bundle recorded, with the model's name and whether a person has verified it. A conclusion never overwrites a record.

For StreamWatch, bundle records correspond to the collector's tables as follows. The correspondence is informative; the importer's design is StreamWatch's.

| Bundle | Collector table | What the bundle lacks |
| --- | --- | --- |
| `playback` | `playback_events` | `name`, `artist`, `album`, `persistent_id` |
| `decoder` | `lifecycle_events`, `queue_predictions`, `format_events` | `raw_message`; the lifecycle tag itself |
| `display`, present state | `ratecue_status` | `menu_title`, `raw_json`, `pid` |
| `devices`, `device` | `device_state` | `raw_json` |
| `health` | `collector_health` | Message text |
| `switch`, `mark`, `resource` | None | |

## 10. What a bundle does not establish

- It is RateCue's account of what it saw and did. It is not an independent record of what Music played or what the DAC received.
- Decoder records are Music's own log, read by a parser that ignores what it does not recognize. A missing record is not evidence that nothing happened.
- Every time in it is when RateCue recorded a callback, not when a sound was heard.
- A mark is when the listener chose the item, some time after what they heard.
- Nothing in it establishes bit-perfect playback, or the absence of it.
- It is not authenticated. Section 5 applies.

## 11. Acceptance criteria

| Criterion | Requirement |
| --- | --- |
| No identity | With a distinct sentinel placed in every text source RateCue can read (track name, artist, album, track identifier, a log line as written with a log-privacy profile, device identifier, file path, user name, host name, model endpoint, API key), an exported bundle contains none of them. |
| Allow-list | The set of keys and fixed words the encoder can write equals the set in section 6, checked by a test that fails when either changes alone. |
| No effect | For a replayed sequence of observations, the display, the confidence model's outputs and every device write are identical with recording on and off. |
| Resource limits | With a recording at its limits, RateCue stays inside the idle and normal-playback limits of [section 6 of the product specification](./SPECIFICATION.md#6-release-acceptance-criteria). |
| Bounds | No recording exceeds a limit in section 4. Each limit, when reached, is reported in the bundle. |
| Validation | An invalid bundle is never written. Export of a full recording completes within one second and does not hold up the menu. |
| Nothing kept | Recording writes no file. After **Discard**, after the 24-hour end and after quitting, no record remains in memory or on disk. |
| No network | Recording and export open no network connection. |
| Parity | Each menu item in section 3 and its command do the same, under the existing parity test. The automation interface exposes none of them. |
| Round trip | A bundle exported by RateCue imports with no record dropped or ignored. |
| Hostile input | The importer refuses or drops, as section 9 requires, each of: an oversized file, an unknown major format, a non-object, text where a number belongs, a number out of range, a word outside its list, a named string too long or with control characters, `seq` out of order, and a count that disagrees. None of them reaches a model. |

## 12. Stages

1. **Snapshot bundle.** Export with no recording: environment, devices, present state. The allow-list, the validation and the no-identity test come first, on the smallest surface.
2. **Recording and marks.** Sections 3 and 4 in full.
3. **Importer.** In StreamWatch, with the case table and section 9.
4. **Analysis store.** Recording which model wrote a finding and whether a person verified it, across cases. This needs its own specification.

Each stage ships only when its rows of section 11 pass. A stage that has run on one Mac says so.

## 13. Open questions

These are decisions for the project's owner. Each has a proposed answer in the text above.

1. **Where a listener sends a bundle.** An attachment to a public issue is public. A private route would need to exist before the summary can name one.
2. **Device names.** Proposed: written by default, with **Leave Device Names Out**. The alternative is the reverse.
3. **Period and persistence.** Proposed: 2 hours by default, 8 at most, in memory only. Keeping a recording across a restart would capture more and would mean a file on disk.
4. **Typed notes on a mark.** Proposed: none.
5. **Track lengths.** Proposed: full precision, disclosed. Coarsening them would weaken the album fingerprint and the timing analysis together.
6. **Consolidation.** Proposed: the bundle sits beside Copy Diagnostics and the Qualification Snapshot. Folding them into it is a later question.
7. **Where the importer lives.** Proposed: StreamWatch.
