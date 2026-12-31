# Repeat this test

A short film shows a DAC's own lights as RateCue takes it from 44.1 to 192 kHz and back. This page has what you need to see the same with your Mac and your DAC, and what may come out differently.

You need two songs, one at 44.1 kHz and one at 192 kHz, and a USB or Thunderbolt DAC that takes both rates and shows which one it has.

## What was used

| | |
| --- | --- |
| Filmed | Dec 30, 2026, in one take. RateCue made both changes itself |
| RateCue | 0.11.6 (build 44) |
| Mac and macOS | Mac mini with M2 and 8 GB (Mac14,3), macOS 27.3.1 (26C91) |
| DAC | The Mac by USB to a Schiit Eitr 2, and from there to one Schiit Yggdrasil, whose lights are in the film |
| RateCue's settings | **MIDI Setup Switcher** and **Match Bit Depth** on, **Switch Ahead of Track Change** at **At the Predicted Track End**. Three more were on that are off unless you turn them on: **Pause Music While the Device Switches**, **Switch for the Stream Music Steps Up To**, and **At Least 24 Bits When Music Changes the Level**. RateCue does not pause Music for a skip or a step back, with that option or without it |
| Music's settings | **Lossless audio** on, streaming at the highest quality, **Sound Check** off. The songs were streamed |

The two songs, both from Apple Music in the United States:

| | Song | Artist | Album, exact edition | Format |
| --- | --- | --- | --- | --- |
| First | Diamond Girl | Seals & Crofts | *Still to come* | 44.1 kHz / 16-bit |
| Second | All Mixed Up | The Cars | *Still to come* | 192 kHz / 24-bit |

**The edition matters.** Apple Music can have the same song on several albums, in different formats, and can replace a file at any time. Before you begin, play each song and look at **Track Format** in RateCue's menu. If it says something else than the table, choose another edition or another song. Any pair at these two rates tests the same thing. If you have bought one of the songs, Music may play your copy instead, at another rate.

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
5. Go back to the first. Once some seconds of a song have played, Music's button for the previous song starts the *same* song over, so press it twice. In the film the two presses were 0.57 s apart.
6. Do it again, as often as you have patience for. One change says little about the next one.

## Every change between the rates

Two songs show two changes. With one song for each rate you can go through all of them, and this order makes every change from one rate to another exactly once, each by one skip:

| Rates | Changes | Order, in kHz |
| --- | --- | --- |
| Four | 12 | 44.1, 192, 96, 192, 48, 192, 44.1, 96, 48, 96, 44.1, 48, 44.1 |
| Five | 20 | 44.1, 192, 96, 192, 88.2, 192, 48, 192, 44.1, 96, 88.2, 96, 48, 96, 44.1, 88.2, 48, 88.2, 44.1, 48, 44.1 |
| Six | 30 | 44.1, 192, 176.4, 192, 96, 192, 88.2, 192, 48, 192, 44.1, 176.4, 96, 176.4, 88.2, 176.4, 48, 176.4, 44.1, 96, 88.2, 96, 48, 96, 44.1, 88.2, 48, 88.2, 44.1, 48, 44.1 |

Put the songs in a playlist in that order, each as often as it comes, with shuffle off. Leave out a rate that your DAC does not take.

The songs used here, one for each rate: *still to come, with artist, album edition and format.*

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

On the step back the times count from the second press, the one that went to the song before. The film and the log were joined afterwards, to about 0.1 s.

**Why the step back takes longer.** On a skip the next song is already prepared, and RateCue has its format when Music logs the command. On a step back Music makes a new item for the song before, and RateCue waits until Music has selected that item's stream. The guide for developers has [the wait on earlier steps back](DEVELOPER-ENGINEER.md#midi-setup-switcher), 332 to 492 ms over seven of them on Dec 4, 2026.

**Over 20 changes each way,** the same evening, with the two songs of the film. Each cell has the smallest, the middle and the largest value, in ms since Music logged the command:

| | 44.1 to 192 kHz, on a skip (20) | 192 to 44.1 kHz, on a step back (20) |
| --- | --- | --- |
| RateCue decided | 1 / 2 / 5 | 286 / 333.5 / 544 |
| RateCue sent the new format | 13 / 17.5 / 22 | 292 / 340.5 / 557 |
| macOS confirmed it | 161 / 222 / 239 | 502 / 558.5 / 768 |
| Music's decoder reported the song | 95 / 104 / 117 | 1,142 / 1,204.5 / 1,429 |

- **All 40 went right.** RateCue set the DAC ahead of the song each time, and Music's decoder then reported the format that had been set.
- **The DAC's lights were not filmed in this run,** so how long they were dark is known for the two changes of the film alone.
- **A script gave the commands,** `next track` and `previous track`, one change every 12 seconds. A step back is two commands 0.6 s apart, and the times count from the second.
- **Every change of the run is counted.** Before it came a try that stopped after one command, because the script had given Music a queue of one song, and a few single commands to try the mended script. Those are not among the 40.

<details><summary>All 40, in ms since Music logged the command</summary>

| No. | Command | Decided | Sent | Confirmed | Decoder |
| --- | --- | --- | --- | --- | --- |
| 1 | skip | 2 | 14 | 217 | 108 |
| 2 | step back | 329 | 338 | 557 | 1203 |
| 3 | skip | 2 | 17 | 221 | 103 |
| 4 | step back | 325 | 333 | 541 | 1190 |
| 5 | skip | 2 | 22 | 239 | 114 |
| 6 | step back | 434 | 443 | 650 | 1289 |
| 7 | skip | 2 | 19 | 229 | 95 |
| 8 | step back | 333 | 340 | 563 | 1199 |
| 9 | skip | 2 | 17 | 228 | 104 |
| 10 | step back | 307 | 314 | 523 | 1167 |
| 11 | skip | 4 | 18 | 222 | 117 |
| 12 | step back | 329 | 337 | 543 | 1206 |
| 13 | skip | 2 | 19 | 218 | 104 |
| 14 | step back | 339 | 347 | 567 | 1245 |
| 15 | skip | 2 | 18 | 223 | 104 |
| 16 | step back | 305 | 313 | 523 | 1201 |
| 17 | skip | 1 | 13 | 225 | 104 |
| 18 | step back | 334 | 341 | 562 | 1238 |
| 19 | skip | 2 | 21 | 161 | 105 |
| 20 | step back | 294 | 302 | 519 | 1142 |
| 21 | skip | 1 | 15 | 211 | 108 |
| 22 | step back | 303 | 310 | 544 | 1200 |
| 23 | skip | 3 | 22 | 168 | 110 |
| 24 | step back | 437 | 447 | 682 | 1311 |
| 25 | skip | 2 | 20 | 235 | 102 |
| 26 | step back | 342 | 351 | 560 | 1218 |
| 27 | skip | 3 | 16 | 222 | 105 |
| 28 | step back | 295 | 303 | 509 | 1152 |
| 29 | skip | 2 | 14 | 183 | 106 |
| 30 | step back | 351 | 359 | 580 | 1206 |
| 31 | skip | 2 | 21 | 225 | 98 |
| 32 | step back | 286 | 292 | 502 | 1186 |
| 33 | skip | 1 | 15 | 235 | 111 |
| 34 | step back | 335 | 343 | 557 | 1193 |
| 35 | skip | 1 | 13 | 220 | 101 |
| 36 | step back | 353 | 362 | 572 | 1219 |
| 37 | skip | 1 | 17 | 224 | 104 |
| 38 | step back | 373 | 382 | 593 | 1243 |
| 39 | skip | 5 | 18 | 221 | 99 |
| 40 | step back | 544 | 557 | 768 | 1429 |

</details>

**Over every change between the rates, twice, and 10 steps back:** *still to come, with the smallest, the middle and the largest value of each, and every change counted.*

## What should be the same for you, and what may not

- **The rates should match,** if Music serves you the formats in the table and your DAC takes them.
- **The times will differ.** How long a DAC is dark or silent is its own doing, and the rest depends on the Mac, on macOS and on Music. These are the numbers of one Mac and one DAC, and no promise for another.
- **The film shows no sound quality.** It shows which rate the DAC was set to and when, and nothing about whether a difference can be heard.

If yours comes out differently, it is worth telling: [open an issue](https://github.com/troylefevre65/RateCue/issues) with your Mac, macOS, DAC and that line of the log. Issues are public, so leave out what you would rather keep to yourself.
