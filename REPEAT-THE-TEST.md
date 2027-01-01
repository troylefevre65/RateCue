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

| | Song | Artist | Album | Format |
| --- | --- | --- | --- | --- |
| First | Diamond Girl | Seals & Crofts | *Diamond Girl* | 44.1 kHz / 16-bit |
| Second | All Mixed Up | The Cars | *The Cars*, 1978 | 192 kHz / 24-bit |

**The edition matters.** Apple Music can have the same song on several albums, in different formats, and can replace a file at any time. Before you begin, play each song and look at **Track Format** in RateCue's menu. If it says something else than the table, choose another edition or another song. Any pair at these two rates tests the same thing. If you have bought one of the songs, Music may play your copy instead, at another rate.

## Set up

1. In Music's settings, under **Playback**, turn on **Lossless audio** and choose **High Resolution Lossless** for streaming.
2. [Install RateCue](INSTALL.md) and turn on **Monitor Apple Music**. RateCue confirms a format from Music's records in the system log, and macOS lets only an administrator account read that log. From a standard account, install the [log helper](INSTALL.md#the-log-helper-for-an-account-that-is-not-an-administrator) first. Without it every format stays an amber estimate, and you may see no change at the DAC.
3. Choose your DAC under **Select Output Device**, and let Music play to it.
4. Turn on **MIDI Setup Switcher** and leave **Match Bit Depth** on.
5. Under **Switch Ahead of Track Change** choose **At the Predicted Track End**, as in the film, to have the device set on a skip before the new song starts. Without it RateCue waits for Music's decoder, and the change comes a moment into the song.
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

The songs used here, one for each rate, all streamed from Apple Music in the United States and played first to see what they decode to:

| Format | Song | Artist | Album |
| --- | --- | --- | --- |
| 44.1 kHz / 16-bit | Diamond Girl | Seals & Crofts | *Diamond Girl* |
| 48 kHz / 24-bit | Anti-Hero | Taylor Swift | *Midnights*, 2022 |
| 88.2 kHz / 24-bit | The Rising | Bruce Springsteen | *The Rising*, 2002 |
| 96 kHz / 24-bit | Like a Rolling Stone | Bob Dylan | *Highway 61 Revisited*, 1965 |
| 176.4 kHz / 24-bit | Blue Rondo à la Turk | The Dave Brubeck Quartet | *Time Out*, 1959 |
| 192 kHz / 24-bit | All Mixed Up | The Cars | *The Cars*, 1978 |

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

On Dec 30, 2026, on the one Mac and DAC above. Every cell of a table with three numbers has the smallest, the middle and the largest value.

**Three runs, 161 changes. RateCue set the new format ahead of Music's decoder at 160 of them. At one, macOS refused the write,** and RateCue set the format about a second later, once the song had begun.

| Run | Changes | Right |
| --- | --- | --- |
| Two songs, 44.1 and 192 kHz | 40 | 40 |
| Six rates, not filmed, stopped to begin again with the camera | 41 | 40 |
| Six rates, filmed from end to end | 80 | 80 |

The refused one was a skip from 88.2 to 96 kHz. RateCue's log says "Core Audio rejected the format write". Why is not known. The same change went right both times in the filmed run. One step back is not counted, because the run was stopped in the middle of it.

### Six rates, filmed

Every one of the 30 changes between two of the six rates, at least twice each. In ms since Music logged the command:

| | Skip (70) | Step back (10) |
| --- | --- | --- |
| RateCue decided | 1 / 2 / 16 | 298 / 411.5 / 606 |
| RateCue sent the new format | 9 / 18.5 / 38 | 306 / 420 / 616 |
| macOS confirmed it | 207 / 227.5 / 305 | 512 / 633 / 829 |
| Music's decoder reported the song | 95 / 870 / 965 | 1,176 / 1,292 / 1,522 |
| From the old rate's lights to the new rate's, by the film | 0.88 / 0.92 / 1.25 s | 0.88 / 1.17 / 1.21 s |

- **The DAC's own lights showed the right rate after all 80.** This film has 24 pictures a second, so the times of the lights are no finer than 0.04 s.
- **The lights took about 0.9 s at 40 of the changes and about 1.2 s at the other 40,** with nothing in between. Why is not known.
- **At four changes the lights showed another rate for about a quarter of a second** before the new one: 176.4 kHz at changes 6 and 8, 44.1 at 17 and 88.2 at 72. At change 80 the new rate's lights came on, went dark for 0.8 s and came back. Why is not known either.
- **Music's decoder reported the song after about 0.1 s on every skip from *Diamond Girl* to *All Mixed Up*,** and after about 0.9 s on all other skips. Why is not known.
- **Two to four of each change are too few** to say that one change is quicker than another.

<details><summary>All 80. The lights in seconds, all else in ms since Music logged the command</summary>

| No. | Command | From | To | Decided | Sent | Confirmed | Decoder | Lights |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | skip | 44.1/16 | 192/24 | 4 | 38 | 244 | 98 | 0.88 |
| 2 | skip | 192/24 | 176.4/24 | 1 | 18 | 222 | 867 | 1.17 |
| 3 | skip | 176.4/24 | 192/24 | 1 | 16 | 224 | 859 | 1.17 |
| 4 | skip | 192/24 | 96/24 | 2 | 16 | 228 | 868 | 0.92 |
| 5 | skip | 96/24 | 192/24 | 2 | 20 | 228 | 908 | 0.88 |
| 6 | skip | 192/24 | 88.2/24 | 1 | 19 | 229 | 870 | 1.21 |
| 7 | skip | 88.2/24 | 192/24 | 3 | 20 | 236 | 871 | 1.17 |
| 8 | skip | 192/24 | 48/24 | 3 | 26 | 231 | 884 | 1.21 |
| 9 | skip | 48/24 | 192/24 | 2 | 16 | 234 | 870 | 0.92 |
| 10 | skip | 192/24 | 44.1/16 | 1 | 17 | 227 | 876 | 1.17 |
| 11 | skip | 44.1/16 | 176.4/24 | 1 | 17 | 224 | 867 | 0.88 |
| 12 | skip | 176.4/24 | 96/24 | 1 | 19 | 302 | 965 | 0.92 |
| 13 | skip | 96/24 | 176.4/24 | 2 | 16 | 227 | 861 | 1.17 |
| 14 | skip | 176.4/24 | 88.2/24 | 1 | 18 | 222 | 865 | 1.17 |
| 15 | skip | 88.2/24 | 176.4/24 | 1 | 15 | 219 | 865 | 1.21 |
| 16 | skip | 176.4/24 | 48/24 | 2 | 20 | 223 | 868 | 0.88 |
| 17 | skip | 48/24 | 176.4/24 | 3 | 22 | 228 | 870 | 1.21 |
| 18 | skip | 176.4/24 | 44.1/16 | 5 | 28 | 235 | 878 | 1.17 |
| 19 | skip | 44.1/16 | 96/24 | 1 | 18 | 219 | 869 | 0.92 |
| 20 | skip | 96/24 | 88.2/24 | 2 | 19 | 231 | 873 | 1.17 |
| 21 | skip | 88.2/24 | 96/24 | 8 | 32 | 243 | 884 | 0.92 |
| 22 | skip | 96/24 | 48/24 | 6 | 20 | 232 | 871 | 0.88 |
| 23 | skip | 48/24 | 96/24 | 2 | 18 | 305 | 938 | 0.88 |
| 24 | skip | 96/24 | 44.1/16 | 2 | 20 | 233 | 878 | 0.88 |
| 25 | skip | 44.1/16 | 88.2/24 | 3 | 20 | 233 | 871 | 0.88 |
| 26 | skip | 88.2/24 | 48/24 | 6 | 19 | 223 | 873 | 1.17 |
| 27 | skip | 48/24 | 88.2/24 | 4 | 23 | 233 | 912 | 0.88 |
| 28 | skip | 88.2/24 | 44.1/16 | 2 | 17 | 226 | 874 | 0.92 |
| 29 | skip | 44.1/16 | 48/24 | 2 | 17 | 223 | 869 | 0.88 |
| 30 | skip | 48/24 | 44.1/16 | 2 | 16 | 220 | 871 | 0.88 |
| 31 | skip | 44.1/16 | 192/24 | 2 | 21 | 223 | 95 | 0.88 |
| 32 | skip | 192/24 | 176.4/24 | 2 | 16 | 228 | 862 | 1.17 |
| 33 | skip | 176.4/24 | 192/24 | 3 | 20 | 236 | 865 | 1.17 |
| 34 | skip | 192/24 | 96/24 | 1 | 20 | 226 | 906 | 1.17 |
| 35 | skip | 96/24 | 192/24 | 3 | 22 | 232 | 870 | 1.17 |
| 36 | skip | 192/24 | 88.2/24 | 3 | 22 | 229 | 875 | 1.17 |
| 37 | skip | 88.2/24 | 192/24 | 6 | 29 | 237 | 876 | 1.17 |
| 38 | skip | 192/24 | 48/24 | 7 | 24 | 232 | 877 | 0.92 |
| 39 | skip | 48/24 | 192/24 | 3 | 20 | 219 | 870 | 0.88 |
| 40 | skip | 192/24 | 44.1/16 | 2 | 20 | 222 | 881 | 1.17 |
| 41 | skip | 44.1/16 | 176.4/24 | 1 | 17 | 242 | 871 | 0.88 |
| 42 | step back | 176.4/24 | 44.1/16 | 298 | 306 | 512 | 1207 | 1.21 |
| 43 | step back | 44.1/16 | 192/24 | 484 | 493 | 709 | 1358 | 0.88 |
| 44 | step back | 192/24 | 48/24 | 339 | 347 | 557 | 1226 | 1.17 |
| 45 | step back | 48/24 | 192/24 | 526 | 538 | 745 | 1402 | 0.88 |
| 46 | step back | 192/24 | 88.2/24 | 309 | 318 | 519 | 1184 | 1.17 |
| 47 | step back | 88.2/24 | 192/24 | 576 | 585 | 802 | 1437 | 0.88 |
| 48 | step back | 192/24 | 96/24 | 325 | 334 | 542 | 1176 | 1.21 |
| 49 | step back | 96/24 | 192/24 | 603 | 615 | 818 | 1476 | 1.17 |
| 50 | step back | 192/24 | 176.4/24 | 335 | 341 | 554 | 1217 | 1.17 |
| 51 | step back | 176.4/24 | 192/24 | 606 | 616 | 829 | 1522 | 1.17 |
| 52 | skip | 192/24 | 176.4/24 | 1 | 16 | 228 | 869 | 1.21 |
| 53 | skip | 176.4/24 | 192/24 | 2 | 18 | 225 | 862 | 0.88 |
| 54 | skip | 192/24 | 96/24 | 1 | 16 | 221 | 868 | 1.17 |
| 55 | skip | 96/24 | 192/24 | 4 | 19 | 222 | 865 | 1.17 |
| 56 | skip | 192/24 | 88.2/24 | 3 | 14 | 229 | 865 | 1.17 |
| 57 | skip | 88.2/24 | 192/24 | 2 | 15 | 217 | 859 | 0.88 |
| 58 | skip | 192/24 | 48/24 | 1 | 14 | 221 | 893 | 1.17 |
| 59 | skip | 48/24 | 192/24 | 3 | 19 | 226 | 868 | 0.88 |
| 60 | skip | 192/24 | 44.1/16 | 2 | 15 | 222 | 874 | 1.17 |
| 61 | skip | 44.1/16 | 176.4/24 | 3 | 20 | 225 | 863 | 0.88 |
| 62 | skip | 176.4/24 | 96/24 | 2 | 16 | 220 | 861 | 0.88 |
| 63 | skip | 96/24 | 176.4/24 | 2 | 14 | 218 | 861 | 1.17 |
| 64 | skip | 176.4/24 | 88.2/24 | 4 | 16 | 224 | 862 | 1.17 |
| 65 | skip | 88.2/24 | 176.4/24 | 1 | 13 | 212 | 857 | 1.17 |
| 66 | skip | 176.4/24 | 48/24 | 2 | 9 | 207 | 858 | 1.17 |
| 67 | skip | 48/24 | 176.4/24 | 2 | 15 | 214 | 863 | 0.88 |
| 68 | skip | 176.4/24 | 44.1/16 | 6 | 18 | 229 | 874 | 0.92 |
| 69 | skip | 44.1/16 | 96/24 | 3 | 16 | 219 | 866 | 0.92 |
| 70 | skip | 96/24 | 88.2/24 | 5 | 21 | 231 | 874 | 0.88 |
| 71 | skip | 88.2/24 | 96/24 | 3 | 16 | 226 | 867 | 0.88 |
| 72 | skip | 96/24 | 48/24 | 16 | 28 | 222 | 872 | 1.21 |
| 73 | skip | 48/24 | 96/24 | 4 | 21 | 238 | 871 | 1.17 |
| 74 | skip | 96/24 | 44.1/16 | 2 | 19 | 236 | 873 | 0.92 |
| 75 | skip | 44.1/16 | 88.2/24 | 5 | 21 | 234 | 873 | 0.92 |
| 76 | skip | 88.2/24 | 48/24 | 4 | 22 | 235 | 877 | 0.92 |
| 77 | skip | 48/24 | 88.2/24 | 5 | 19 | 240 | 869 | 0.92 |
| 78 | skip | 88.2/24 | 44.1/16 | 1 | 16 | 221 | 873 | 0.92 |
| 79 | skip | 44.1/16 | 48/24 | 4 | 16 | 228 | 873 | 0.92 |
| 80 | skip | 48/24 | 44.1/16 | 2 | 15 | 276 | 915 | 1.25 |

</details>

### In the short film

One change each way:

| | 44.1 to 192 kHz, on a skip | 192 to 44.1 kHz, on a step back |
| --- | --- | --- |
| RateCue decided, after Music logged the command | 1 ms | 364 ms |
| RateCue sent the new format | 9 ms | 371 ms |
| macOS confirmed it | 213 ms | 583 ms |
| Music's decoder reported the song | 103 ms | 1,236 ms |
| The DAC's lights were dark for | 0.87 s | 0.78 s |

On the step back the times count from the second press, the one that went to the song before. The film and the log were joined afterwards, to about 0.1 s.

**Why the step back takes longer.** On a skip the next song is already prepared, and RateCue has its format when Music logs the command. On a step back Music makes a new item for the song before, and RateCue waits until Music has selected that item's stream. The guide for developers has [the wait on earlier steps back](DEVELOPER-ENGINEER.md#midi-setup-switcher), 332 to 492 ms over seven of them on Dec 4, 2026.

### The two songs, 20 changes each way

In ms since Music logged the command:

| | 44.1 to 192 kHz, on a skip (20) | 192 to 44.1 kHz, on a step back (20) |
| --- | --- | --- |
| RateCue decided | 1 / 2 / 5 | 286 / 333.5 / 544 |
| RateCue sent the new format | 13 / 17.5 / 22 | 292 / 340.5 / 557 |
| macOS confirmed it | 161 / 222 / 239 | 502 / 558.5 / 768 |
| Music's decoder reported the song | 95 / 104 / 117 | 1,142 / 1,204.5 / 1,429 |

- **All 40 went right.** RateCue sent the new format each time before Music's decoder reported the song, and the decoder then reported the format that had been sent. On the 20 skips macOS confirmed the format only after the decoder's report, by up to 134 ms.
- **The DAC's lights were not filmed in this run.**
- **A script gave the commands** in this run and in the ones over six rates, `next track` and `previous track`, one change every 12 seconds. A step back is two commands 0.6 s apart, and the times count from the second.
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

## What should be the same for you, and what may not

- **The rates should match,** if Music serves you the formats in the table and your DAC takes them.
- **The times will differ.** How long a DAC is dark or silent is its own doing, and the rest depends on the Mac, on macOS and on Music. These are the numbers of one Mac and one DAC, and no promise for another.
- **The film shows no sound quality.** It shows which rate the DAC was set to and when, and nothing about whether a difference can be heard.

If yours comes out differently, it is worth telling: [open an issue](https://github.com/troylefevre65/RateCue/issues) with your Mac, macOS, DAC and that line of the log. Issues are public, so leave out what you would rather keep to yourself.
