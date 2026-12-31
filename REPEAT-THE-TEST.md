# Repeat this test

A short film shows a DAC's own lights as RateCue takes it from 44.1 to 192 kHz and back. This page has what you need to see the same with your Mac and your DAC, and what may come out differently.

You need two songs, one at 44.1 kHz and one at 192 kHz, and a USB or Thunderbolt DAC that takes both rates and shows which one it has.

## What was used

| | |
| --- | --- |
| Filmed | Dec 30, 2026, in one take. RateCue made both changes itself |
| RateCue | 0.11.6 |
| Mac and macOS | *Still to come from the Mac that was filmed* |
| DAC | One Schiit Yggdrasil. *What is between it and the Mac is still to come* |
| RateCue's settings | *Still to come* |
| Music's settings | *Still to come* |

The two songs, both from Apple Music in the United States:

| | Song | Artist | Album, exact edition | Format |
| --- | --- | --- | --- | --- |
| First | Diamond Girl | Seals & Crofts | *Still to come* | 44.1 kHz / 16-bit |
| Second | All Mixed Up | The Cars | *Still to come* | 192 kHz / 24-bit |

**The edition matters.** Apple Music can have the same song on several albums, in different formats, and can replace a file at any time. Before you begin, play each song and look at **Track Format** in RateCue's menu. If it says something else than the table, choose another edition or another song. Any pair at these two rates tests the same thing.

## Set up

1. In Music's settings, under **Playback**, turn on **Lossless audio** and choose **Hi-Res Lossless** for streaming.
2. [Install RateCue](INSTALL.md) and turn on **Monitor Apple Music**.
3. Choose your DAC under **Select Output Device**, and let Music play to it.
4. Turn on **MIDI Setup Switcher** and leave **Match Bit Depth** on.
5. Turn on **Switch Ahead of Track Change** to have the device set on a skip before the new song starts. Without it RateCue waits for Music's decoder, and the change comes a moment into the song.
6. Quit other apps that play to the DAC or change its rate. RateCue does not write to a device that another app plays to.

Both of RateCue's switching options are in beta and off until you turn them on. **Your DAC is silent for a moment at each change.** Begin with the amplifier turned down.

## Do it

1. Make a playlist with the two songs, the one at 44.1 kHz first, and turn shuffle off.
2. Point a camera at the DAC's lights, fixed in place. 60 pictures a second show the dark time to about 0.02 s, 30 to about 0.03 s.
3. Play the first song for 10 seconds or more.
4. Skip to the second. Wait 10 seconds or more.
5. Go back to the first. Music may need the button twice: the first press can go to the start of the song that plays.
6. Do it again, as often as you have patience for. One change says little about the next one.

## Read the result

**The rate** is on the DAC. Many show a number. The Yggdrasil lights two lamps together: "44" and "x1" for 44.1 kHz, "48" and "x4" for 192 kHz. Such lights show the rate and not the bit depth.

**The dark time** is in your film: count the pictures from the first one with no light to the first one with the new lights, and divide by the pictures in a second.

**What RateCue did** is in its log, under **Advanced Diagnostics → Logs…**. With **Switch Ahead of Track Change** on, a skip or a step back leaves a line with "predicted switch timing" in it:

| In the line | What it is |
| --- | --- |
| `decided … ms after Music logged it` | From Music's own log of the command to RateCue's decision |
| `write started` | When RateCue sent the new format to macOS, counted from the decision |
| `readback` | When macOS gave the new format back, counted from the decision |
| `decoder report` | When Music's decoder reported the new song, counted from the decision |

To count from the command, add the first number to each of the others.

## What came out here

**In the film,** one change each way:

| | 44.1 to 192 kHz, on a skip | 192 to 44.1 kHz, on a step back |
| --- | --- | --- |
| RateCue decided, after Music logged the command | 1 ms | 364 ms |
| RateCue sent the new format | 9 ms | 371 ms |
| macOS confirmed it | 213 ms | 583 ms |
| Music's decoder reported the song | 103 ms | 1,236 ms |
| The DAC's lights were dark for | 0.87 s | 0.78 s |

The film and the log were joined afterwards, to about 0.1 s.

**Over 20 changes each way:** *still to come, with the smallest, the middle and the largest value of each, and every change counted.*

## What should be the same for you, and what may not

- **The rates should match,** if Music serves you the formats in the table and your DAC takes them.
- **The times will differ.** How long a DAC is dark or silent is its own doing, and the rest depends on the Mac, on macOS and on Music. These are the numbers of one Mac and one DAC, and no promise for another.
- **The film shows no sound quality.** It shows which rate the DAC was set to and when, and nothing about whether a difference can be heard.

If yours comes out differently, it is worth telling: [open an issue](https://github.com/troylefevre65/RateCue/issues) with your Mac, macOS, DAC and that line of the log. Issues are public, so leave out what you would rather keep to yourself.
