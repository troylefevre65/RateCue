# RateCue

<p align="center">
  <img src="Branding/RateCue-Icon-1024.png" alt="RateCue icon" width="160">
</p>

<p align="center"><strong>The right sample rate, on cue.</strong></p>

<p align="center">See what Apple Music is really playing, and keep your DAC in step with it.</p>

<p align="center">
  <a href="https://github.com/troylefevre65/RateCue/actions/workflows/check.yml"><img src="https://github.com/troylefevre65/RateCue/actions/workflows/check.yml/badge.svg" alt="macOS checks"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0--only-blue.svg" alt="License: GPL-3.0-only"></a>
  <img src="https://img.shields.io/badge/macOS-15%2B-lightgrey.svg" alt="macOS 15 or later">
  <a href="https://github.com/troylefevre65/RateCue/releases"><img src="https://img.shields.io/github/v/release/troylefevre65/RateCue?include_prereleases&amp;label=version&amp;color=informational" alt="The newest version that is out"></a>
</p>

<p align="center">
  <img src="Branding/RateCue-Menu.png" alt="The menu of RateCue 0.11.6 on macOS. The menu bar shows RateCue's mark, a waveform joined to a target ring, then 96 kHz / 24-bit in green and a violet arrow that points down. The menu says that the format is confirmed by Music's decoder, how loud the track was mastered, which format comes next, that the DAC matches the track, and that Music turns this track down to 61%, so that 23.3 of its 24 bits get through. Below are the settings, with MIDI Setup Switcher turned on." width="522">
</p>

<p align="center"><em>The menu of 0.11.6. Green says that Music's decoder confirmed the format, and the Status line says that the DAC is set to match it. The violet arrow says that Music itself turns this track down. Several options are turned on. Of those ticked here, only <strong>Match Bit Depth</strong> and <strong>Keep Alerts Off the Output Device</strong> are on by default.</em></p>

RateCue is a macOS menu bar app and command-line toolkit for Apple Music listeners with an external DAC. It shows the sample rate and bit depth of the track that is playing, says how it knows, shows the format of the track that comes next, and can set the DAC to match.

### Get the preview

1. Open [the releases](https://github.com/troylefevre65/RateCue/releases). The newest is at the top. Under **Assets**, download its `RateCue-<version>.zip`, and unzip it. It runs on Apple silicon and Intel Macs.
2. Move **RateCue** to your Applications folder and open it.
3. macOS asks once whether to open RateCue, because it was downloaded. Confirm. From 0.9.4 the download is signed with a Developer ID and notarized by Apple. A download before 0.9.4 is not, and macOS refuses its first launch: see [If something goes wrong](INSTALL.md#if-something-goes-wrong).
4. Start Music, click RateCue in the menu bar, and turn on **Monitor Apple Music**. Allow the Automation prompt.

**Updating from 0.9.3 or earlier?** 0.9.4 has a new signature, so macOS may ask again for the access you gave before. Your settings are kept. See [Updating](INSTALL.md#updating).

**Updating from 0.4.1 or earlier?** RateCue has had a new identifier since 0.5.0, so macOS asks again for the access you gave before. Your settings are kept. See [Updating to 0.5.0](INSTALL.md#updating-to-050-from-an-earlier-version).

That is all for seeing what is playing. Having the DAC follow the music is optional and off until you turn it on: choose your DAC under **Select Output Device**, then enable **MIDI Setup Switcher** in the same menu. Requires macOS 15 or later.

The [installation guide](INSTALL.md) covers the permissions macOS asks for, updating and uninstalling.

### At a glance

- **The format in plain words.** `96 kHz / 24-bit` in the menu bar: green when Music's own decoder confirms it, amber with `≈` when it is an estimate.
- **What comes next.** Music buffers the next track early; RateCue shows the format it chose before the track starts.
- **A DAC that follows the music.** The MIDI Setup Switcher, in beta, sets the device's sample rate and bit depth when the track's format changes, optionally [just ahead of the track change](FAQ.md#does-switch-ahead-wait-for-a-gap-between-songs).
- **Evidence you can inspect.** Every reading names its source. Track format, device setting, output route and bit-perfect status are never mixed up.
- **Scriptable.** The same executable is a CLI with JSON output, built for repeatable checks.
- **A remote, if you want one.** [RateCue Remote](https://github.com/troylefevre65/RateCue-Remote) is a separate project of mine, and a development preview too. From a phone or a tablet you control Music on the Mac, search Apple Music, and see the format that RateCue shows. RateCue works without it.

RateCue is for listeners who want to know what they are hearing, and for developers and hardware reviewers who want evidence instead of one opaque indicator. It is the spiritual successor to [LosslessSwitcher](https://github.com/vincentneo/LosslessSwitcher), written from scratch. [How RateCue compares](COMPARISON.md) sets it beside LosslessSwitcher and nine other projects.

**Status: development preview.** RateCue has been exercised on one Mac with one DAC, and on a MacBook Air playing through its own speakers, from a standard account, on macOS 27.2 to 27.3.1. The log helper, Dolby Atmos and Music's two players were worked out on the second, where no device has been switched. Switching for streamed tracks is in beta and off by default. No output configuration is qualified for the separate Auto Switch path. Nothing here establishes bit-perfect playback. The app is not sandboxed. From 0.9.4 the download is signed with a Developer ID and notarized by Apple. See the [changelog](CHANGELOG.md) for what each version adds.

## What the display means

The menu bar item is RateCue's mark, the waveform and target ring from its icon, followed by the format of the track that is playing. The mark is in the icon's colors while **Monitor Apple Music** is on, and those colors never change: green and amber belong to the format beside it. **Display Options → Show RateCue Mark** takes the mark away, and the format stands alone.

| Display | Meaning |
| --- | --- |
| Green `96 kHz / 24-bit` | **Confirmed.** For a streamed track, Music's decoder reported this format for the track, it matches the variant Music selected for the track, and its rate matches the one Music's scripting interface gives. For an authorized local file, the file header agrees with Music's track rate. |
| Green `44.1 kHz / lossy` | Confirmed in the same way, for a lossy stream. There is a rate and no source bit depth. |
| Green `48 kHz / Dolby Atmos` | Confirmed in the same way, for a track Music is playing as its Dolby Atmos mix. Dolby Atmos is a lossy stream, so there is a rate and no source bit depth, and Music plays it in place of the track's lossless stereo stream. The menu has the line **Music Is Playing the Dolby Atmos Mix, Not Lossless…**, which says where Music decides between the two. |
| Amber `≈96 kHz / 24-bit` | **Estimate.** A decoder report RateCue could not corroborate, usually because RateCue was not running when Music queued the track, or a snapshot of Music's Lossless panel. |
| Amber `≈44.1 kHz / 32-bit` | **Estimate, because Music's own records disagree.** The decoder reports one format and the label of the stream Music selected says another. RateCue shows what the decoder reports, in amber, and **Copy Diagnostics** gives both. |
| Amber `≈44.1 kHz / lossy` | **Estimate, for a track that is not a stream.** Music plays some tracks outside its streaming player, such as a file you uploaded or bought, and logs no decoder report for them. When Music describes the file as AAC or MP3, RateCue shows that. A catalog track can also reach your Mac as an AAC file. Music then gives no sample rate for it, and RateCue shows the codec and the rate from the record Music's file player writes when it starts the track. |
| Amber `≈96 kHz / —` | Only Music's reported sample rate is available. The bit depth is unknown and is not guessed. |
| Neutral `— / —` | A track is playing and RateCue has no format for it. |
| The mark and `RateCue` | There is no format to show: nothing is playing, or you have hidden both the sample rate and the bit depth. While **Monitor Apple Music** is off the item is dimmed and the mark has no color. |

Green describes the format Music is decoding. It is Music's own account, cross-checked between separate parts of Music. It is not an independent measurement, and no color says anything about the samples that reach the DAC.

**Music's digital volume below full scale.** Music has a volume control of its own, separate from the Mac's volume. It is a digital control: below 100% it turns the music down by making every sample smaller, before the audio reaches the device. The format still matches, and the device is no longer sent the samples Music decoded. The smaller samples may need more precision than the recording's bit depth. On a device set to that depth the quietest detail can be lost, and the music sits closer to the DAC's own noise. While one of RateCue's switching options is on, such as **MIDI Setup Switcher**, RateCue then puts a red `⚠` at the left of its menu bar item, before its own mark, and its menu says **⚠ Music's Digital Volume Is at 70%…**, until the volume is back at full scale. Rest the pointer on that line for the reason in brief. While RateCue only shows the format it gives no warning: the format it shows is still the track's. The format's color stays as it was, because the format is still the track's. RateCue reads Music's volume and never changes it. Full scale is no claim about the samples either: RateCue does not read Music's equalizer or Sound Enhancer. [Music's digital volume](DEVELOPER-ENGINEER.md#musics-digital-volume) says what this rests on and what has not been measured.

**A track Music turns down or up by itself.** Music can even out the loudness of tracks, which it calls Sound Check. It multiplies every sample of a track by a number that goes by the track's loudness: most are turned down, a quiet one can be turned up. That is what a volume control does, and Music's slider stays where it is. Music does it while Sound Check is on in its settings. **To the tracks of a station it did it with Sound Check off too,** on the Mac where this was looked at. A station mixes albums of very different loudness, which is most likely why. Under the same rule as for the volume, only while one of RateCue's switching options is on, RateCue puts a violet arrow after the format in the menu bar, `↓` or `↑`, and a line in its menu such as **↓ Music Turns This Track Down to 58%…**. It is not the red `⚠`: that stands for something you can put right, as the volume slider is. With both at once both are shown, and the menu has a line for each. RateCue reads this from Music's log and changes nothing in Music. With Sound Check off, a track played from its album or from a playlist was left alone. [Music's Sound Check](DEVELOPER-ENGINEER.md#musics-sound-check) has the rule Music goes by, and what has not been checked.

**What that costs in bits.** By arithmetic, every 6 dB down is one bit of your device's. With the device at the 16 bits of a 16-bit track, some of them no longer get through, and the line says how many do: **↓ Music Turns This Track Down to 32%: 14.3 of 16 Bits Get Through…**. A device at 24 bits has room for all 16, and then the line says nothing of bits. The number is worked out from the level in Music's log, and nobody has measured it at a DAC. **At Least 24 Bits When Music Changes the Level**, under **Match Bit Depth**, gives the device that room.

**How loud the track was mastered.** Bits and sample rate are not all you pay for. A track can be made louder than it comes out by itself: as a rule its peaks are pressed down, and everything else is brought up to them. What is pressed out is not in the file, and no sample rate and no bit depth gives it back. For years records were made louder and louder that way, which is known as the loudness war. RateCue's menu has a line on it under **Track Format**:

| Line | Meaning |
| --- | --- |
| **Loudness War: −6.0 LUFS, Peaks Only 6.8 dB Above Its Average…** | The track is at −9 LUFS or louder. LUFS says how loud a whole track is on average, and closer to 0 is louder. Music brings a station's tracks to −16. |
| **Dynamic Master: −17.3 LUFS, Peaks 16.9 dB Above Its Average…** | The peaks were left far above the average, by 14 dB or more, and far above the loudest passage as well. |
| **Mastered at −12.8 LUFS, Peaks 11.8 dB Above Its Average…** | Neither. |

Of 86 tracks that one listener heard in an afternoon, most of them from a station, nine were the first and 23 the second. Choose the line for what it means. The numbers are Music's own, and RateCue measures nothing. They say how much room the peaks have, and not how that came about: a steady sound has small peaks by nature. Nor do they say anything about the music, or about how good the master is otherwise. The line is about the recording and not about your Mac, so there is nothing to put right, and it changes no format, no color and no device. Another edition of the same album can be mastered differently, and this tells them apart. [How a track was mastered](DEVELOPER-ENGINEER.md#how-a-track-was-mastered) has the evidence, and why the lines are drawn where they are.

A reading turns green only when separate parts of Music agree on it: the stream Music selected for the item, the format its decoder then reported, and the track's sample rate. Anything less stays amber, and a bit depth RateCue does not know is not guessed. When the cues disagree, RateCue shows the best information it has, as an estimate. [How a format is confirmed](DEVELOPER-ENGINEER.md#how-a-format-is-confirmed) gives the cross-check, the counts behind it, and the bit-depth model that produces the amber estimates.

The menu's **Status** line says how the selected device relates to a confirmed track format: **Device matches the track format**, or the two formats when they differ, with the reason when RateCue holds the device at another one on purpose. A device that has the track's sample rate and another bit depth, because it offers no other or because **Match Bit Depth** is off, is not said to match: the line gives both depths. For an estimate it says **Track format estimated**. Neither a device's configured rate nor a DAC LED establishes source bit depth.

## How it works

While **Monitor Apple Music** is on, RateCue follows three records that Music writes to the macOS system log for every item in its queue: the format it selects when it queues the item, the format it chooses when it starts buffering, and the format its decoder reports when the item starts to play. The first two are what **Up Next** shows. The third is the reading in the menu bar.

RateCue is not in the audio path. It installs no driver, creates no virtual device and opens no audio stream. It reads what Music says and, if you turn switching on, changes the device's format setting.

**No log-privacy profile is needed.** RateCue reads only fields Music logs as public, and it does not use track titles. [With or without a log-privacy profile](INSTALL.md#with-or-without-a-log-privacy-profile) sets the two cases side by side.

[How RateCue reads Music](DEVELOPER-ENGINEER.md#how-ratecue-reads-music) has the records, the rules that tie a record to a track, and the measurements.

## Let your DAC follow the music

Optional, in beta, and off until you turn it on. Choose your DAC under **Select Output Device**, then enable **MIDI Setup Switcher**. When a track's format differs from the device's setting, RateCue changes the setting, as you would by hand in Audio MIDI Setup, and reads the device back to confirm it. With **Match Bit Depth** on (the default) it sets the bit depth along with the sample rate. **At Least 24 Bits When Music Changes the Level**, off by default, is for the tracks Music turns down or up by itself, as it does with a station's. Their samples may then need more precision than the recording's bit depth, so with the option on RateCue selects at least 24-bit output for them where the device offers it, to reduce the risk of losing some. That is the reason for the option and no finding: nobody has compared the two at a DAC. The device is then not at the track's own bit depth. A track Music leaves alone keeps its own.

**Where the other choices are.** **Match Bit Depth**, **At Least 24 Bits When Music Changes the Level**, **Switch Ahead of Track Change** and **Switch for the Stream Music Steps Up To** stand in the menu right beneath **MIDI Setup Switcher**, and only while it is on. Until then the menu does not show them. **Pause Music While the Device Switches** is the last choice in Switch Ahead's own list.

RateCue writes only to a USB or Thunderbolt device that Music is confirmed to be playing to and that no other app is playing to, and only within a short deadline of learning the format. Evidence that arrives late changes nothing. What you switch yourself acts at once: turn **MIDI Setup Switcher** or **Match Bit Depth** on while a track plays, or the 24-bit option on or off, and the device is set for that track there and then, with a moment of silence. **Switch Ahead of Track Change**, off by default, sets the next track's format just before the current track ends, and as soon as Music is told to skip to the next track or go back to the one before. **Pause Music While the Device Switches**, also off by default, pauses Music a tenth of a second before the track ends for that write and starts it at the next track when the device reports the new format, so nothing plays while the device changes; the cost is the silence, about a second when the sample rate changes, and that last tenth of a second of the track. A write made on a skip or on going back does not pause Music. **Switch for the Stream Music Steps Up To**, off by default, is for a track Music starts in a lesser stream than the best one it lists, as it can when its own estimate of the connection is low: RateCue sets the device for the best stream when the track starts, so the device does not change format when Music switches to that stream some seconds in. Until then those seconds are converted to the device's rate, and if Music has not switched 45 seconds in, RateCue sets the device to the stream the track is playing in. From 0.4.1 on that also covers a command that reaches Music from outside its window, such as one made in the iTunes Remote app on iOS; 0.4.0 covered a command made in Music's window only. All three options are in beta. The first two have been timed on one interface, a Schiit Eitr 2: Switch Ahead at natural track changes, on skips and on going back, and the pause at natural track changes. The third made its first two writes on that Mac on Dec 23, 2026, each for the first track played after Music was reopened: at the second the device changed once, 0.37 seconds into the track, and Music's decoder reported the stream it was set for 8.4 seconds in.

[MIDI Setup Switcher](DEVELOPER-ENGINEER.md#midi-setup-switcher) has the rules, the deadlines and what has been observed on a DAC.

## Keep alerts off your DAC

macOS plays its alerts and sound effects, such as the error sound, through one device. When that device is the DAC you chose under **Select Output Device**, they come out of your hi-fi with the music. **Keep Alerts Off the Output Device** sends them to the Mac's own speakers instead. It is on by default, and you can turn it off in the menu.

It changes one macOS setting: the one Audio MIDI Setup shows as **Play Alerts and Sound Effects Through This Device**, and System Settings as **Play sound effects through**. macOS has no "off" for that setting, only a choice of device, so RateCue chooses the Mac's built-in output. Where Music plays is a different setting, and RateCue does not change it.

- **When it acts.** Only when alerts are playing through the device you chose in RateCue and that device is not the Mac's built-in output. Alerts that play through any other device are left there.
- **It keeps doing so.** If alerts are sent to the chosen device again, by you or by macOS, RateCue moves them again. To hear alerts through that device, turn the option off.
- **It puts nothing back.** Turning the option off, choosing another device or quitting RateCue leaves alerts where they are. To move them yourself, use Audio MIDI Setup or System Settings.
- **A Mac with no built-in output.** RateCue changes nothing, and **Advanced Diagnostics → Copy Diagnostics** says so.

Each change is written to **Advanced Diagnostics → Logs…**. [Keep Alerts Off the Output Device](DEVELOPER-ENGINEER.md#keep-alerts-off-the-output-device) has the rules and what has been checked.

## Music panel estimates

RateCue can also read the format Music shows in its own Lossless panel. **Music Evidence → Read Open Music Lossless Panel…** reads a panel you have opened. **Music Evidence → Automatically Read Music Panel (Beta)** opens the panel and reads it for you. Both need Accessibility access, which **Music Evidence → Accessibility Access…** checks, and a panel reading always stays amber. On macOS 27.3 that access is given in System Settings, for Music only. From 0.9.4 **Accessibility Access…** has **Open System Settings** there, which opens the place, where it had **Request Access** before, which did not lead there: see [Accessibility access on macOS 27.3](INSTALL.md#accessibility-access-on-macos-273).

[Music panel estimates](DEVELOPER-ENGINEER.md#music-panel-estimates) describes the timing, the limits and what can go wrong.

## Command line

The app's executable is also a command-line tool with JSON output, for scripts and repeatable checks:

```sh
ratecue=/Applications/RateCue.app/Contents/MacOS/RateCue
"$ratecue" --help
"$ratecue" devices          # output devices, their rates and bit depths
"$ratecue" menu-status      # what the menu app is showing, and the evidence behind it
"$ratecue" decoder-status   # what Music is rendering and what it has buffered next
"$ratecue" menu-tooltips    # what each row of the menu says, and the command that does the same
```

The [command reference](DEVELOPER-ENGINEER.md#command-line) lists every command and says which ones change anything. If you ran a script with LosslessSwitcher's **Select Script…**, [Run a script when the device format changes](DEVELOPER-ENGINEER.md#run-a-script-when-the-device-format-changes) shows how to run the same script from `menu-status`. CLI device and configuration output can contain device UIDs or local paths; redact it before sharing.

Two short scripts show what `menu-status` is for. Both only read: neither changes a setting or what is playing. They use `jq`, which macOS includes.

**What is playing, in one line.** Save it as a script, or bind it to a key or a status line:

```sh
#!/bin/sh
# What is playing, in one line: the track's format, how sure RateCue is, the device, and what is next.
ratecue=/Applications/RateCue.app/Contents/MacOS/RateCue
status=$("$ratecue" menu-status 2>/dev/null) || { echo "RateCue is not running"; exit 1; }
printf '%s' "$status" | jq -r '
    def format(rate; depth): "\(rate / 1000) kHz / \(if depth then "\(depth)-bit" else "—" end)";
    if .displayRateHz == null then "No format to show"
    else
        (if .displayDolbyAtmos then "\(.displayRateHz / 1000) kHz / Dolby Atmos"
         elif .displayLossy then "\(.displayRateHz / 1000) kHz / lossy" else format(.displayRateHz; .displayBitDepth) end)
        + (if .certaintyLevel == "decoderConfirmed" or .certaintyLevel == "verified" then ", confirmed" else ", an estimate" end)
        + (if .deviceRateHz then "  |  device " + format(.deviceRateHz; .deviceBitDepth) else "" end)
        + (if .upcoming then "  |  next " + format(.upcoming.rateHz; .upcoming.bitDepth)
           elif .upcomingDolbyAtmos then "  |  next Dolby Atmos" else "" end)
    end'
```

It prints a line such as `44.1 kHz / 24-bit, confirmed  |  device 44.1 kHz / 24-bit  |  next 44.1 kHz / 16-bit`.

**Watch for anything that changes the audio.** Leave this running in a Terminal window. It says when Music's volume is below full, when Music turns the track down or up by itself, when another rate switcher is running, when macOS plays alerts through your output device, and when the device is not at the rate of a confirmed track or is at a lower bit depth. It says `all clear` when that has passed:

```sh
#!/bin/sh
# Says when something stands between the track and the DAC, and when it has gone. It looks every two
# seconds and speaks only when what it finds has held for two looks, so a track change does not set it off.
ratecue=/Applications/RateCue.app/Contents/MacOS/RateCue
previous=
reported=
while sleep 2; do
    found=$("$ratecue" menu-status 2>/dev/null | jq -r '
        select(.playbackState == "playing") |
        (.certaintyLevel == "decoderConfirmed" or .certaintyLevel == "verified") as $confirmed |
        [ (select(.musicVolume != null and .musicVolume < 100)
              | "Music volume is at \(.musicVolume)%, so Music is scaling every sample"),
          (select(.soundCheckLevel != null and .soundCheckLevel != 100)
              | "Music plays this track at \(.soundCheckLevel)% to even out its loudness"),
          (.otherRateSwitchers // [] | select(length > 0)
              | "\(join(" and ")) is running and can change the device too"),
          (select(.alertsOnOutputDevice == true)
              | "macOS plays alerts through the output device"),
          (select($confirmed and .deviceRateHz != null and .deviceRateHz != .displayRateHz)
              | "the device is at \(.deviceRateHz / 1000) kHz for a \(.displayRateHz / 1000) kHz track"),
          (select($confirmed and .deviceBitDepth != null and .displayBitDepth != null and .deviceBitDepth < .displayBitDepth)
              | "the device is at \(.deviceBitDepth)-bit for a \(.displayBitDepth)-bit track")
        ] | join("; ")')
    if [ "$found" != "$previous" ]; then previous=$found; continue; fi
    [ "$found" = "$reported" ] && continue
    reported=$found
    echo "$(date '+%H:%M:%S')  ${found:-all clear}"
done
```

[More scripts that read `menu-status`](DEVELOPER-ENGINEER.md#more-scripts-that-read-menu-status) has three more: a listening log, a count of how much of what you played was hi-res, and a record of how early the device switched. It also says what has been run of all five.

## Build and run

Most people should [get the preview](#get-the-preview). To build RateCue yourself you need macOS 15 or later, Xcode 16 or later with its command-line tools selected, and Swift 6 or later.

```sh
sh Scripts/check.sh
```

This runs the tests, then builds and verifies `dist/RateCue.app`. Quit the old app before opening the rebuilt bundle. [Build, test and package](DEVELOPER-ENGINEER.md#build-test-and-package) covers signing, packaging a release, and building without replacing a running app.

Open RateCue from Finder, start Music, and enable **Monitor Apple Music** in the menu bar. Handle the macOS Automation prompt if shown. Rest the pointer on any row of the menu for a sentence on what it shows or does. Select a preferred output under **Select Output Device**; RateCue remembers its UID but does not change the system output route. If macOS is playing alerts and sound effects through that device, RateCue sends them to the Mac's built-in output: see [Keep alerts off your DAC](#keep-alerts-off-your-dac). For local-file source-format evidence, open **Advanced Diagnostics** and choose **Choose Authorized Local Audio**.

## For developers and engineers

[RateCue for developers and engineers](DEVELOPER-ENGINEER.md) is the technical companion to this page:

- the architecture, the code map and the refresh loop;
- the Apple Events, log records and Core Audio properties RateCue reads, and the three properties it writes;
- how a format is confirmed, with the measurements and the bit-depth model;
- the full command reference and the automation interface;
- Developer Mode, RateCue Remote's helper in the menu, the experimental MCP adapter and the local agent experiment;
- building, signing, testing and packaging.

## Troubleshooting

- **RateCue will not open from an account that is not an administrator:** when macOS asks for credentials, enter an administrator's name and password. If RateCue still does not open, open it once from an administrator account on the same Mac and approve it there, then open it from your own account. On Dec 5, 2026, on a MacBook Air, the 0.4.1 download did not open from a standard account after macOS asked for credentials and they were entered, perhaps incorrectly, and it opened from that account once it had been opened from an administrator account. [If something goes wrong](INSTALL.md#if-something-goes-wrong) in the installation guide has the steps and what is not known.
- **Every track stays an amber estimate, and the menu says `⚠ Formats Stay Estimates: This Account Is Not an Administrator…`:** RateCue confirms a format from the records Music writes to the system log, and macOS lets only an administrator account read that log. From a standard account RateCue shows Music's own rate and an estimate of the bit depth, and never turns green. Choose that line in the menu for the two ways to change it. **Install Log Helper…** adds a system service that keeps Music's decoder records in a file RateCue can read; macOS asks for an administrator's name and password once, and your account stays a standard one. Or an administrator turns on **Allow this user to administer this computer** for your account in **System Settings → Users & Groups**, and you log out and in. The [installation guide](INSTALL.md#the-log-helper-for-an-account-that-is-not-an-administrator) says what the helper adds to the Mac and how to remove it. Seen on Dec 10, 2026 with 0.7.0 on a MacBook Air running macOS 27.2.1.
- **Music Automation denied:** grant access under **Privacy & Security → Automation**. The bundled app and terminal-launched CLI may require separate grants; `authorize-music` requests access for the CLI.
- **Accessibility enabled but RateCue reports denied:** check **Music Evidence → Accessibility Access…** for the running build. Development builds should use the persistent `RateCue Local Development` signing identity; if a different identity was used, restore that identity before reauthorizing the exact `RateCue.app`.
- **Request Access shows nothing, or the Accessibility list in System Settings is empty (macOS 27.3):** RateCue is given access under **Privacy & Security → System & App Protection Override**, for Music only. An update of RateCue can need it given again. From 0.9.4 RateCue opens that pane from **Music Evidence → Accessibility Access…**, and its menu says `⚠ Panel Reader Has No Access to Music: Give Access…` while the automatic reader is on without the access. [INSTALL.md](INSTALL.md#accessibility-access-on-macos-273) has the steps.
- **macOS asks whether RateCue may temporarily control Music (macOS 27.3):** RateCue is reading Music's Lossless panel, and Music is at **Ask First** for it. **Allow Until Tomorrow** lets it read. Until you answer, RateCue says `macOS has not let RateCue reach Music`, from 0.8.5, in the session log, under **Advanced Diagnostics**, and in **Music Evidence → Accessibility Access…**. [INSTALL.md](INSTALL.md#accessibility-access-on-macos-273) says what the question means and how to stop it.
- **Amber for a track or two after RateCue starts:** this is expected the first time RateCue runs, and whenever it was not running when Music queued the track. RateCue turns a reading green by checking Music's decoder report against the stream label Music logged before the track played, and Music logs that label once. A track queued while RateCue was not running has no label RateCue can read, and often the next track has none either. Those tracks show what the decoder reports, as an amber estimate, and green returns with the first track Music queues while RateCue runs. Restarting RateCue does not lose the labels: it keeps the ones it has read and reads them back. If a track RateCue had seen queued is amber after a restart, resume it or start it over, and it turns green when Music reports it again. [Known behavior: estimates after RateCue starts](DEVELOPER-ENGINEER.md#known-behavior-estimates-after-ratecue-starts) has timed examples.
- **Automatic depth waits or shows `—`:** Music must be playing with Now Playing available. The automatic reader can reopen an open panel or briefly open a closed panel, even while Music is active. Check **Advanced Diagnostics** for failures. For a track Music plays as a lossy file it reads **Not read**: such a track has no Lossless panel.
- **A track reads `Dolby Atmos` where you expected a bit depth:** Music is playing the track's Dolby Atmos mix, which is a lossy stream, in place of its lossless stereo stream. Music decides that with its own Dolby Atmos setting, in its settings under **Playback**: turned off, Music plays the stereo stream. The menu line **Music Is Playing the Dolby Atmos Mix, Not Lossless…** says the same. RateCue does not change Music's settings.
- **`⚠ Music's Digital Volume Is at 70%…` in the menu:** Music's own volume control is below full scale, and Music makes every sample smaller before the audio reaches the device. Pause the music and turn your DAC or amplifier down first, because full scale is louder, and it is so at once. Then set the slider in Music's window to full, play, and set the listening level on your DAC or amplifier. If nothing after Music has a volume control of its own, leave the slider where the music is comfortable. RateCue does not change Music's volume.
- **`↓ Music Turns This Track Down to 58%…` in the menu, and a violet arrow in the menu bar:** Music evens out the loudness of tracks and makes every sample of this one smaller before the audio reaches the device. Its volume slider does not show it. If **Sound Check** is on in Music's settings, under **Playback**, turn it off. If it is off, the track is most likely a station's: Music evens those out all the same, and RateCue knows of no setting that stops it. Played from its album or from a playlist, the track is left alone. With `14.3 of 16 Bits Get Through` in the line, the device by arithmetic has too few bits to keep all of the track's: **At Least 24 Bits When Music Changes the Level**, under **Match Bit Depth**, gives it more.
- **`Loudness War: −6.0 LUFS…` in the menu:** the track was mastered that loud, which as a rule is done by pressing its peaks down. It is in the recording, and no setting on your Mac changes it. Another edition of the album may be mastered differently.
- **The device is at 24 bits for a 16-bit track:** with **At Least 24 Bits When Music Changes the Level** on, RateCue gives the device that for a track Music turns down or up. The menu's status line then says `with room for Music's changes of level`. By arithmetic the 16 bits of a track fit into 24 whole. A track Music leaves alone has its own bit depth. Up to 0.11.2 the device stays at 24 bits for that one too, until the sample rate changes. Turn the option off, and the device takes the track's own depth at once, with a moment of silence. 0.11.1 waits for the next track with that, and 0.11.0 does all of this without the option.
- **`⚠ LosslessSwitcher Is Running…` in the menu:** LosslessSwitcher changes the device's sample rate too. With RateCue's MIDI Setup Switcher on as well, each can undo the other's change. Use one of them. RateCue does not quit other apps.
- **A stutter when you skip tracks from the iTunes Remote app:** this is how 0.4.0 behaves, and 0.4.1 changes it. With **MIDI Setup Switcher** and **Switch Ahead of Track Change** on, RateCue sets the device for a skip before the next track starts, because Music logs the command about a fifth of a second ahead. Music's window logs only the commands made in it, and that is the record 0.4.0 reads. So in 0.4.0, when you skip or go back from the iTunes Remote app on an iPhone or iPad to a track of a different format, the device changes after the track has begun, and the sound breaks for a moment within the first second. Skipping in Music's window on the Mac avoids it. From 0.4.1 on RateCue reads the record Music's player logs for every skip and step back, wherever it comes from. In three listening runs on one DAC before the release, 34 of 42 such commands were set ahead of the track. Five of the others were skips forward made after going back a track, and that is corrected. Three are limits that remain: twice the second of two steps back made within a second, where Music plays the track about a third of a second after choosing it and the device takes about half a second, and once a skip to a track that Music began a tenth of a second after the command. On those the device still changes within the track's first second. [MIDI Setup Switcher](DEVELOPER-ENGINEER.md#midi-setup-switcher) has the measurements, under **Commands from outside Music's window**.
- **Two short silences some seconds apart, in the middle of a track:** Music's data came too slowly, so it went down to a lossy stream and back up again. With **MIDI Setup Switcher** on, RateCue up to 0.10.0 sets the device for each, and a DAC is silent for most of a second while it changes format. Later versions leave the device as it is until the track is lossless again or ends. The drop itself is Music's answer to the connection, and a network cable in place of Wi-Fi can help with that.
- **Preferred device unavailable or route unconfirmed:** reconnect or select the intended device and check Music's actual output. RateCue does not silently select a replacement or reroute audio.

Use **Advanced Diagnostics → Copy Diagnostics** for a status summary designed to omit track titles, paths, and device identifiers. **Advanced Diagnostics** also shows how much of the processor and of memory RateCue itself is using. **Advanced Diagnostics → Qualification Snapshot…** can copy or save a separate JSON report of qualified source evidence and output names; it does not include amber estimates. Review reports and system error text for sensitive information before sharing. Development builds have no configured updater.

## Project guide

- [Installing RateCue](INSTALL.md): download, first launch, permissions, updating and uninstalling.
- [FAQ](FAQ.md): short answers to common questions about the display, switching, gapless albums and permissions.
- [Repeat this test](REPEAT-THE-TEST.md): the film of a DAC going from 44.1 to 192 kHz and back, what came of every change between six sample rates, and what you need to see the same with yours.
- [How RateCue compares](COMPARISON.md): what it does differently from LosslessSwitcher and other rate switchers, and where they are ahead.
- [For developers and engineers](DEVELOPER-ENGINEER.md): the architecture, detection and confirmation in detail, Core Audio reads and writes, the command reference, Developer Mode, RateCue Remote's helper and the MCP adapter.
- [How Apple Music behaves](MUSIC-BEHAVIOR.md): what RateCue has seen Music do, in one page: each behavior with its dates and counts, what was seen once or never explained, and what was never looked at.
- [Specification](SPECIFICATION.md): observable behavior, confidence model, privacy boundaries, and release criteria.
- [Development and test plan](PLAN.md): CLI cookbook, lab procedures, measured results, and outstanding qualification gates.
- [Proposed local agent and MCP adapter](MCP-SPECIFICATION.md): staged evaluation of diagnostics and format estimation, with a [development plan](MCP-PLAN.md).
- [Proposed support bundle](SUPPORT-BUNDLE-SPECIFICATION.md): a file a listener can export when asking for help, what it holds, what it never holds, and what a tool must check before reading one. Not implemented.
- [Contributing](CONTRIBUTING.md): development workflow and what to include in a report or proposed change.
- [Security policy](SECURITY.md) and [code of conduct](CODE_OF_CONDUCT.md): private vulnerability reporting and participation expectations.

## License and credits

Copyright © 2026 the RateCue contributors. RateCue is free software, licensed under the [GNU General Public License, version 3 only](LICENSE) (`GPL-3.0-only`), and comes with no warranty. Every source file carries an SPDX identifier.

RateCue is a separate clean-room project inspired by [LosslessSwitcher 3.0-beta1](https://github.com/vincentneo/LosslessSwitcher/releases/tag/3.0-beta1), by **Vincent Neo and the LosslessSwitcher contributors**, who showed that Apple Music's sample rate could be followed from the system log and a DAC switched to match. See [NOTICE](NOTICE) for the exact upstream revision, its license, and the full attribution. RateCue bundles no third-party code.

[StreamWatch](https://github.com/troylefevre65/StreamWatch) is the companion research collector whose records shaped the detection in this release.

RateCue is not affiliated with or endorsed by Apple or the LosslessSwitcher project. Apple Music is a trademark of Apple Inc.
