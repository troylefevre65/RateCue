# How RateCue compares

Apple Music on the Mac plays Lossless and Hi-Res Lossless at 44.1 to 192 kHz, and leaves the output device at whatever rate it was last set to. Everything else is resampled to that rate without a word. A small family of projects exists to fix this. This page says where RateCue sits among them, what it does differently, and where the others are ahead.

It was compiled on 29 November 2026 from each project's own README or product page, linked below. Those projects move quickly, so check the source before relying on a detail here. What the page says of RateCue was gone through again on 28 December 2026, for 0.11.4. Corrections are welcome as an [issue](https://github.com/troylefevre65/RateCue/issues).

## The short version

- **RateCue tells you how it knows.** A format is green only when separate parts of Music agree on it, amber when it is an estimate, and a dash when it is unknown. Most tools show one number.
- **It knows what is coming.** Music buffers the next track early and logs the format it chose. RateCue shows that before the track starts.
- **It treats bit depth as part of the format.** The depth comes from the same decoder record as the rate, and the device is not set narrower than the source while it offers anything as wide.
- **It stays out of the audio.** No driver, no tap, no exclusive lock. It reads, and what it changes you could change yourself: the device's format in Audio MIDI Setup, once you turn that on, and the device that macOS plays its alerts through. As it ships it does not pause your music either. One option, off by default, does so while the device switches.
- **It is the youngest and least proven of the group.** One Mac with a DAC and one without, a notarized download only since 0.9.4, and no bit-perfect claim.

## Four ways to solve the problem

The projects differ most in what they put between Music and the DAC.

| Approach | What sits between Music and the DAC | What it costs | Examples |
| --- | --- | --- | --- |
| **Follow and set** | Nothing. The tool reads the track's format and sets the device's sample rate. | The device changes after the track has started, so the first moment plays at the old rate. | LosslessSwitcher, SyncHz, apple-music-sample-rate-switcher, **RateCue** |
| **Follow, set and hold** | Nothing, but the tool controls playback: it pauses Music while the DAC relocks, then plays the track from its start. | A silence at each change of rate, and a tool that presses pause for you. | Seamless Rate Switcher |
| **Take over the output path** | The tool itself. Music plays to a virtual device or into a tap, and the tool plays the samples to the DAC, often holding it exclusively. | A driver install or a capture permission, sometimes other apps shut out of the DAC, and a new component that every sample passes through. | Nativerate's Exclusive Mode, LosslessCompanion's Hog mode, and the EQ and volume stages of SyncHz, Hertzwise, HiFi Companion and MusEQ |
| **Replace the player** | A different player altogether. | Apple Music's catalog is not available in it. | Audirvana, Roon; mac2roon bridges Music into Roon through a virtual device |

RateCue is firmly in the first row as it ships, and means to stay there. One beta option, off by default, borrows the pause of the second row for the moment a track ends. Matching a DAC to a track is a matter of changing one setting at the right moment. Standing a driver between Music and the DAC to do it is eating cereal with a shovel.

That is a judgment about RateCue's goal, not about theirs. The tools in the third row take over the path to get things RateCue does not attempt: an exclusively held, integer-format output that can be shown to be bit-exact, no wrong-rate audio at the start of a track, or an equalizer. If you want those, a shovel is the right tool. See [where the others are ahead](#where-the-others-are-ahead).

## The projects

| Project | License and state | How it learns the format | What it does | In the audio path? |
| --- | --- | --- | --- | --- |
| [LosslessSwitcher](https://github.com/vincentneo/LosslessSwitcher) | GPL-3.0. Since 2022, about 2,000 stars, downloadable releases for macOS 11.4 onward. | Music's records in the system log, read through `OSLog`. Uses the private MediaRemote framework for track changes. | Sets the device's sample rate "as soon as possible". Bit depth switching exists but "will reduce detection accuracy, hence, it is not recommended". | No |
| [SyncHz](https://github.com/jcongaku/SyncHz) | MIT. macOS 15+, releases, not notarized. | Tails the system log and "locks one only after enough evidence"; MediaRemote where available; AppleScript as fallback. | Sets the sample rate within about a second. Adds a headphone EQ that reads AutoEq and PEQdB presets. | Only with the EQ on, through a muted process tap. Off, it is "out of the signal path entirely". |
| [Hertzwise](https://github.com/zeetabit/Hertzwise) | MIT. Built on SyncHz. macOS 15+, not notarized. | As SyncHz for Apple Music; Core Audio's log records for Tidal. | Rate switching for Apple Music and Tidal, plus a volume stage and EQ per output device. | With volume or EQ in use, through one muted process tap per device. |
| [HiFi Companion](https://github.com/SirReal7808/hifi-companion) | MIT. macOS 14.2+, signed and notarized, updates itself. | Tails the Core Audio log and cross-checks the playing track with AppleScript. | Sets sample rate and bit depth at each track change, only while Music is the only app using the DAC. Its main feature is a system-wide parametric EQ. | For the EQ, through a process tap. |
| [Seamless Rate Switcher](https://github.com/blancgoat/seamless-rate-switcher) | GPL-3.0. Apple Silicon, tested on macOS 27, unsigned. | Music's internal logs. | Sets the sample rate, and pauses Music until the DAC has finished switching, then plays the track from the beginning. | No, but it controls playback. |
| [apple-music-sample-rate-switcher](https://github.com/brucew/apple-music-sample-rate-switcher) | No license stated. A small daemon. | `log stream`, woken by Music's player notifications; remembers each track's rate for repeat plays. | Sets the sample rate about 500–700 ms after playback starts. | No |
| [Nativerate](https://github.com/dizzysound/Nativerate) | GPL-3.0. Began as a LosslessSwitcher fork. macOS 15+, ad-hoc signed. | Music's logs through `OSLog`. | Two modes. Switching, as upstream. Exclusive Mode, off by default, to "take over the output path": Music plays to a virtual device (a HAL plug-in) and Nativerate plays to the hogged DAC in its integer format, pausing Music at a change of rate "so no track starts at the wrong rate". | In Exclusive Mode, yes. The driver install needs an administrator password and restarts audio. |
| [LosslessCompanion](https://github.com/Talon-Lee/LosslessCompanion) | GPL-3.0. macOS 26+, build from source. | Not stated in its README. | A companion player. Local files play exclusively with a checksum after every track; for streams the DAC's rate follows the song, and Hog mode bridges Music through a virtual device (adapted from BlackHole) into the exclusively held DAC. | In Hog mode, yes. Installing the device restarts `coreaudiod`. |
| [MusEQ](https://museq-app.com/bit-perfect-apple-music) | Commercial subscription. Source and license not stated. macOS 14+. | Not stated. | Says it switches the device "before the next sample plays", uses exclusive-mode Core Audio "when possible", and adds a headphone EQ. States no virtual driver. No measurements are published. | With the EQ on, by its own description. How it reaches exclusive mode is not stated. |
| [Windows Lossless Switcher](https://github.com/jordanmgibson/WindowsLosslessSwitcher) | GPL-3.0. Windows. | Looks the track up in Apple Music's web catalog; falls back to the cached file. | Sets the Windows playback device's format. | No |
| **RateCue** | GPL-3.0-only. macOS 15+, development preview, a download for each release, signed with a Developer ID and notarized from 0.9.4. | Follows Music's decoder records through `log stream`, attributes each to a track, and cross-checks it against the variant Music buffered and Music's own track rate. | Shows the format with its certainty and the next track's format, and says how a track was mastered and what Music does to its level. Optionally sets the device's sample rate and bit depth, guarded and with readback. | No |

Also in the family: [Spectrum Scope](https://github.com/en96321/Spectrum-Scope), a spectrum visualizer with a rate switcher built in; forks of LosslessSwitcher for [macOS 27](https://github.com/cchen7/LosslessSwitcher) and for [Tidal](https://github.com/smrichards/LosslessSwitcher-TIDAL); and [mac2roon](https://github.com/diro/mac2roon), which streams Music into a Roon zone.

## What RateCue does differently

### It says how it knows

Every tool here reads an undocumented record from the system log and trusts it. RateCue separates what it has confirmed from what it is guessing, and shows the difference.

- **Green** means Music's decoder reported the format for this track, the report matches the variant Music selected for the track, and its rate matches the one Music's scripting interface gives.
- **Amber with `≈`** means an estimate: a report that could not be cross-checked, or only Music's stated rate.
- **`—`** means unknown. RateCue does not fill a gap with a likely value.
- **`lossy`** marks a stream with no source bit depth, in place of a depth borrowed from somewhere else.

The track's format, the device's setting, the route Music is actually playing to, and bit-perfect status are four separate facts in RateCue, and it never shows one in place of another.

### It follows the decoder, not the track change

Music starts buffering the next item well before it plays: typically 11 to 24 seconds early, and several minutes in the longest case recorded. A format record logged then belongs to the next track, not the current one. RateCue ties each format to its track by the decoder's report at the audible boundary, and keeps that association through pauses, seeks, restarts and changes of output route. It also follows a change of rendition inside a track, as when a Hi-Res track starts at 48 kHz and steps up to 192 kHz a few seconds in.

### It knows what comes next

Because it reads the buffering record, RateCue shows the next track's format as **Up Next** before the track starts, and can optionally set the device at the predicted end of the current track instead of after the next one begins. None of the READMEs surveyed describes showing the next track's format. MusEQ says it switches "before the next sample plays" without saying how.

### Bit depth is part of the format

RateCue takes the bit depth from the same decoder record as the rate, and cross-checks both. When it sets the device, it writes one of the formats the device itself advertises, so rate and depth change together. It uses the source depth when the device offers it, otherwise the narrowest wider one, which carries the samples unchanged. It never picks a narrower one while a wider one is available. One option, off by default, selects at least 24 bits for a track whose level Music changes, to reduce the risk of losing precision.

### It stays out of the audio

In normal use RateCue asks for one permission: Automation, to read what Music is playing. It installs no driver, creates no virtual or aggregate device, taps no audio, takes no exclusive lock on the DAC, and sends Music no playback commands. It needs no microphone or audio-recording permission, because no audio passes through it. Like every log-reading tool here, it needs an account that can read the system log, in practice an administrator. For a standard account RateCue has [a log helper](INSTALL.md#the-log-helper-for-an-account-that-is-not-an-administrator), which takes an administrator's password to install.

Two optional features go further. Both are in beta and off by default:

- **Pause Music While the Device Switches** sends Music commands: a pause about a tenth of a second before a track ends, and a play once the device has changed. In between it moves Music to the end of that track as a rule, so that the rest of it is not heard after the silence.
- **Automatically Read Music Panel** needs Accessibility access, and opens Music's Lossless panel to read it.

Otherwise Music gets a playback command from RateCue only when you ask for one, at the command line or through the MCP control tool.

One option that is on by default changes a setting of macOS's: **Keep Alerts Off the Output Device** sends alerts and sound effects to the Mac's own speakers where they would come out of your DAC. You can turn it off.

It uses no private frameworks. LosslessSwitcher, SyncHz and Hertzwise use MediaRemote, which Apple does not publish, for track changes.

It needs no log-privacy profile. LosslessSwitcher's 3.0 beta asks for one, because it matches tracks by title and Music logs the title as a private field. RateCue reads only fields Music logs as public, and does not use titles.

### It is careful about writing to your DAC

Switching is off by default. When it is on, RateCue writes only when Music is confirmed playing to the selected device, that device is a wired external one, no other app is playing to it, and the evidence is fresh. It then reads the device back and checks that playback continued. Evidence that arrives late changes nothing. Whatever it did, it says so in a log you can read.

### It measures itself

RateCue has a companion, [StreamWatch](https://github.com/troylefevre65/StreamWatch), that records every track on a listening Mac and compares what each method said. The way RateCue ties a format to its track was replayed against two days of those records, 398 track starts, before it shipped in November 2026, and the [developer and engineer guide](DEVELOPER-ENGINEER.md#format-three-records-in-the-unified-log) and [plan](PLAN.md) publish the numbers, including the misses. The same executable is a command-line tool with JSON output, so anyone can check a claim.

## Where the others are ahead

- **Maturity and reach.** LosslessSwitcher has four years of use on many Macs and DACs. RateCue is a development preview that has run on two Macs, one of them with a DAC.
- **Installation.** HiFi Companion ships signed, notarized builds that update themselves. LosslessSwitcher, SyncHz, Hertzwise and Nativerate ship downloads. RateCue ships a download for each preview release, signed with a Developer ID and notarized from 0.9.4, and it does not update itself.
- **Proof of bit-perfect output.** Nativerate reports a digital loopback test in which every sample matched, and LosslessCompanion reports a stream matching the local file sample for sample apart from Music's fade-in at the start. RateCue makes no bit-perfect claim. Green describes what Music is decoding, not what reaches the DAC.
- **The first moment of a track.** As it ships, RateCue sets the device after the decoder reports, so the device is still at the old format as the track begins. Its switch-ahead option, off by default, closes that gap: it sets the device just before a track ends, and as soon as Music is told to skip or to go back. It is in beta and has run on one interface, a Schiit Eitr 2. Seamless Rate Switcher, and Nativerate in Exclusive Mode, remove the gap today by pausing Music while the DAC switches. RateCue has a beta option that does the same for the write it makes before a track ends; it has run on the same interface.
- **Older macOS.** LosslessSwitcher runs from macOS 11.4. RateCue needs macOS 15.
- **Features outside RateCue's scope.** Headphone EQ (SyncHz, Hertzwise, HiFi Companion, MusEQ), Tidal (Hertzwise), a local-file player (LosslessCompanion), a script hook on each rate change (LosslessSwitcher, Nativerate; the developer guide shows [a loop that does the same from outside RateCue](DEVELOPER-ENGINEER.md#run-a-script-when-the-device-format-changes)), many languages (SyncHz), and Windows (Windows Lossless Switcher).

## Choosing

- You want something proven that just works: **LosslessSwitcher**.
- You want a headphone EQ as well: **SyncHz**, **Hertzwise** or **HiFi Companion**.
- You want an exclusively held DAC and a bit-perfect check, and accept a driver: **Nativerate**.
- You want no wrong-rate audio at the start of a track, and accept pauses: **Seamless Rate Switcher**.
- You want to see what Music is really decoding and how sure the tool is, have the DAC follow rate and bit depth, and keep everything else about your audio exactly as it was: **RateCue**.

## About this page

Each description comes from the linked project's own documentation as it stood on the date above. Where a project does not say something, this page says "not stated". RateCue was inspired by LosslessSwitcher and credits it in [NOTICE](NOTICE). It shares no code with any project listed here, and is not affiliated with any of them or with Apple.
