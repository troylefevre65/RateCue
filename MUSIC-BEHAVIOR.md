# How Apple Music behaves: what RateCue has seen

RateCue was built by watching what the Music app does and writing a rule for each thing it did. This page collects those observations in one place, arranged by Music's behavior. The [developer and engineer guide](DEVELOPER-ENGINEER.md) is arranged by how RateCue works, and it has the records, the timelines and the code behind every statement here. Each section ends with where to find them.

**What this rests on.**

- Observations made from Nov 27 to Dec 27, 2026, by one listener with one catalog.
- Two Macs. A Mac mini with a Schiit Eitr 2 (macOS 27.2 and 27.2.1, and 27.3 from Dec 14), where an item's decoder report came as the item began to sound. A MacBook Air playing through its own speakers (macOS 27.2.1, Music 1.7.2), where Music ran two players and reported the next item ahead.
- None of it comes from Apple's documentation, except where [section 11](#11-musics-own-volume) names a page of Apple's. The log records, tags and labels are Music's internals. They are not a published interface, and an update of Music or of macOS may change any of them.
- Most of the raw logs are gone. macOS kept Music's records for hours, and the log helper keeps its copy for 12 to 24. What remains is the guide's account, with excerpts, and the tests, which hold many records as Music logged them.
- A count is given wherever one was taken. "Seen once" means once.

Nothing here establishes bit-perfect playback. See [What RateCue does not claim](DEVELOPER-ENGINEER.md#what-ratecue-does-not-claim).

**Contents**

1. [Where Music says what it is playing](#1-where-music-says-what-it-is-playing)
2. [Queue items and their records](#2-queue-items-and-their-records)
3. [A label that is wrong](#3-a-label-that-is-wrong)
4. [A stream that changes inside a track](#4-a-stream-that-changes-inside-a-track)
5. [Two players](#5-two-players)
6. [Skips and steps back](#6-skips-and-steps-back)
7. [The scripting interface under pressure](#7-the-scripting-interface-under-pressure)
8. [Tracks Music does not stream](#8-tracks-music-does-not-stream)
9. [Dolby Atmos](#9-dolby-atmos)
10. [The Lossless panel](#10-the-lossless-panel)
11. [Music's own volume](#11-musics-own-volume)
12. [Music and a device that changes format](#12-music-and-a-device-that-changes-format)
13. [macOS between RateCue and Music](#13-macos-between-ratecue-and-music)
14. [Seen once, or not explained](#14-seen-once-or-not-explained)
15. [Not looked at, or nothing recorded](#15-not-looked-at-or-nothing-recorded)

## 1. Where Music says what it is playing

Three places, and none has the whole answer.

| Source | What it gives | What it lacks |
| --- | --- | --- |
| Scripting interface, read with Apple Events | Player state, the track's persistent ID, position, finish, sample rate, class, kind and location, and Music's own volume | No bit depth. It shows a new track later than the decoder starts to render it. |
| Unified log | For each queue item: the stream Music selected, the start of buffering, and the decoder's report with a sample rate and a bit depth. Skips and steps back. | No track identity, so a record is tied to a track by time. Titles are private fields. macOS lets only an administrator read the log. |
| Lossless panel in Now Playing, read through Accessibility | The format text Music shows the listener | An open panel can keep the format of the track before. A lossy track has no panel. |

RateCue shows a format as confirmed, in green, when the decoder's report for the track agrees with the stream Music selected for the item and with the sample rate the scripting interface gives. Anything less is an amber estimate. All three are Music's own account, cross-checked between separate parts of Music, and not an independent measurement.

Detail: [How RateCue reads Music](DEVELOPER-ENGINEER.md#how-ratecue-reads-music) and [The cross-check](DEVELOPER-ENGINEER.md#the-cross-check).

## 2. Queue items and their records

From the Mac mini, unless a line says otherwise.

- **Music tags each play of a queue item `I/XXX.NN`.** `XXX` is the item's place in the queue, and `NN` counts the items Music has made for that place. On Dec 10 (MacBook Air), 152 places had 280 items, every place began at `01`, and 75 of the 76 places with two or more items that reported gave one format throughout. The tag is not a track identifier, and it means nothing after Music is started again. Music also used an item's address again within minutes.
- **Music writes three records for an item.**

  | Record | When | What it says |
  | --- | --- | --- |
  | Stream selection, `fpfs_ReportVariantSwitchStart` | About a second after the track before starts: 0.7 and 0.9 s on Dec 5 | The stream chosen, such as `audio-alac-stereo-96000-24` |
  | Buffering start, `fpfs_StartTrackPlaying` | 11 to 24 s before a natural track change, and at the boundary for a skip | The stream again, and the player |
  | Decoder report, `fpfs_ReportAudioPlaybackThroughFigLog` | As the item begins to sound, and again on a resume, a restart or a change of stream | Sample rate, bit depth, codec and player |

- **The buffering start is two records, and the one that names the stream is sometimes missing.** Of the 71 items that played on Dec 4, 63 had both `playback switches` and `ordered rendering`, 7 had the second alone and 1 had neither. Over two days about one item in six had no stream named at buffering. The stream named at selection agreed with the report on all 69 of those. Over the month to Dec 27, of the 2,391 items that reported, 2,376 had `ordered rendering` and 2,225 had `playback switches`.
- **What Music buffers is what it renders.** Over two days and 398 track starts, the buffered stream matched the first decoder report for all 346 items that had both. A lossy report was never preceded by a lossless label.
- **A resume or a restart is reported, and the stream is not named again.** Music logged one decoder report and no label when a paused track was resumed or started over (Dec 5 and Dec 8).
- **The log holds these records for hours.** On Dec 5 the records of the afternoon before were gone by morning. On Dec 8 the player's records began at 7:45 AM.
- **A bit depth of zero is a lossy stream.** The codec codes seen in reports: `qlac` for lossless (75 items on Dec 6, each 16 or 24 bits), `qaac` for AAC (3 items, no depth) and `qc+3` for Dolby Atmos. An AAC selection was labelled `audio-stereo-128` with `mp4a.40.2`.
- **Depths reported.** Of 1,330 reports with a depth in the records of Nov 27 to Dec 4, 867 were 16-bit, 459 were 24-bit and 4 were 32-bit.
- **Music logs items that are not tracks.** It writes a selection, a buffering start and an ordering for each animated artwork clip its window shows, dozens within a few milliseconds (MacBook Air, Dec 10). Video items write `ordered rendering` every few seconds, and have no audio group.
- **Records reach a reader within milliseconds.** In a 15-minute capture `log stream` delivered each within 12 ms of its timestamp.
- **The variant is public in one record and private in its neighbour.** The "highest eligible alternate" record carries the same stream as a private field. The selection record above is public.

What RateCue does: it ties a report to a track by time, lets the selected stream stand in for a buffering start that names none, and keeps the labels it has read in a file, so that a restart of RateCue does not cost a track its green.

Detail: [Format: three records in the unified log](DEVELOPER-ENGINEER.md#format-three-records-in-the-unified-log), [The parser](DEVELOPER-ENGINEER.md#the-parser) and [Stream labels kept between runs](DEVELOPER-ENGINEER.md#stream-labels-kept-between-runs). Tests: `DecoderLifecycleTests.swift`, `KeptLabelsTests.swift`.

## 3. A label that is wrong

- **Music labelled a 32-bit stream as 16-bit.** On Dec 4 it selected `audio-alac-stereo-44100-16` and the decoder reported 44.1 kHz / 32-bit. The stream's logged bit rate was 2,307,880 bits per second. The 539 streams labelled 44.1 kHz / 16-bit had a median of 897,603, and a 32-bit stream is predicted from that to take 2,308,803. So the stream holds 32 bits a sample, and whether the low 16 hold music cannot be told from a bit rate.
- **It was seen twice.** A second such stream, with another bit rate, played on Dec 8. All four 32-bit reports of the first week were for the first one.
- **The Lossless panel read 16-bit for the second,** as the label does.

What RateCue does: a report the label does not back is never green. It is shown from the report as an estimate, `≈44.1 kHz / 32-bit`, and the device follows the report. A panel reading that disagrees with the decoder's report does not move the device.

Detail: [The cross-check](DEVELOPER-ENGINEER.md#the-cross-check). Tests: `RateCueTests.swift`.

## 4. A stream that changes inside a track

- **Music can begin a track on a lower stream and step up.** On Dec 4, on the first two tracks after a restart of the Mac, it began one as lossy AAC at 48 kHz and rendered 192 kHz / 24-bit eight seconds in, and began the next at 48 kHz / 24-bit and rendered 96 kHz / 24-bit 18 seconds in. The listener reports that the first track after Music is started usually begins this way. On Dec 15 one began on a lossy stream and read as lossless seven seconds in.
- **Its scripting sample rate is no reliable sign of the change.** On those two tracks it read 48 kHz for as long as each played. On Nov 27 and 29 it moved to the new rate about 12 s and 7 s before the decoder reported it.
- **Music drops to a lossy stream and comes back.** On the evening of Dec 10 (MacBook Air) it changed the stream nine times inside five tracks, to a lossy stream and back to the lossless one. Once it was slow to get a stream and selected `audio-stereo-128` for the item playing.
- **It goes down when the data comes too slowly, with seconds still in its buffer.** At 1:19:21 AM on Dec 26 (Mac mini on Wi-Fi, macOS 27.3.1), 4 min 50 s into a 192 kHz / 24-bit track, a request brought 16 KB and then nothing for about 0.3 seconds. Music logged `Try to switch down` with 4.5 Mbit/s measured, where that stream takes 5.6, and 9.6 seconds in its buffer. It chose `audio-stereo-256`, and its decoder reported AAC at 48 kHz 6.9 seconds later. It chose a 48 kHz / 24-bit stream 7.8 seconds after that and the 192 kHz one a third of a second later. The decoder reported 192 kHz 15.0 seconds after it had reported AAC, and never the stream between.
- **It does not do so often, and most tracks come back up.** By StreamWatch's record of the Mac mini from Nov 27 to Dec 26, 10 of the 2,227 items Music's decoder reported went from a lossless stream to a lossy one. Five of the ten changed sample rate with it. Eight were lossless again 0.7 to 20.2 seconds later. Two more items went to a lesser lossless stream.
- **The stream Music prepares is not always the one it plays.** At 4:51 PM on Dec 10 it had prepared a track as lossy, and a skip to that track selected and reported the lossless stream. That was 1 of the 64 commands that evening that led to a track with an earlier report.
- **Each change is a new decoder report from the item playing.**
- **When Music steps up, it had set the better stream aside as it prepared the item.** On Dec 18 (Mac mini) it prepared an item at 10:26:39 AM, 56 seconds after playback resumed from a 14-minute pause, with its own estimate of the connection at 8 Mbit/s. Its record of that choice lists five streams. Its `StartupScore` filter removed the 96 kHz / 24-bit one, and it selected 48 kHz / 24-bit. The track began in that stream at 10:30:36. Music measured 83 Mbit/s and switched to the 96 kHz stream 5.3 seconds in, and its decoder reported 96 kHz 13.4 seconds in. The record it logged at the switch has no `StartupScore` filter and lists only the stream it went to. It was the only one of the 18 such records for audio items that morning with a stream removed that way. The second track after a pause of 2 h 40 min had stepped up the same way at 9:11 AM, about 12 seconds in. Music's record of preparing that item was not in the log when it was read at 10:45.
- **The stream it starts in need not be lossless, and it can step up twice.** On Dec 23 (Mac mini), 2.5 seconds after it was told to play for the first time since a restart of the Mac, its record lists 13 streams. Five were given to `StartupScore`, which removed the 48 kHz / 24-bit and the 192 kHz / 24-bit one and left `audio-stereo-256`. The device began to play 0.9 seconds after that record. Music chose the 48 kHz lossless stream 1.1 seconds after the first choice and the 192 kHz one 1.1 seconds after that, each to begin 7.6 seconds into the track, and each with a record that lists only the stream it went to. Its decoder reported 192 kHz 8.5 seconds after its first report, and never the 48 kHz lossless stream.
- **It chooses again for an item that waits its turn, and can go down then.** On Dec 27 (Mac mini), while it was paused, it measured 2 Mbit/s and took the next item from the 96 kHz / 24-bit stream to the 48 kHz / 24-bit one. The filter that did it is `MeasuredBitrateCap`. The item began at 48 kHz once the music went on, hours later, and Music chose 96 kHz again 6 seconds in. Over the month to that day 12 tracks began in a lesser stream than Music had chosen for them before. Eight played on, and each went up again, 12.3 to 35.4 seconds in.
- **It steps up most at the start of a listening session.** By StreamWatch's record of the Mac mini from Nov 27 to Dec 18, the rate rose inside the track for 7 of the 30 tracks that were first or second in a session, and for 19 of the 1,161 later ones. A session here is playback after 30 minutes with no decoder report, and there were 15. For the ten tracks that reached 88.2 kHz or more that way, the decoder reported the full rate 8.0 to 35.4 seconds into the track, and within 18.5 seconds for nine.

What RateCue does: it asks Music's track rate once for each item. A later report of the same item at another rate is followed when it agrees with the stream Music switched the item to, so the device changes format inside the track. A drop to a lossy stream is the exception, in versions after 0.10.0. The report is shown, and the device is left as it is until the track is lossless again or the next one begins. Up to 0.10.0 the device went down and back up with the track, and was silent for about 0.7 seconds each time on Dec 26. **Switch for the Stream Music Steps Up To**, off by default, sets the device for the stream Music set aside when the track starts, and waits up to 45 seconds for Music to take it up. After 0.11.2 it does the same for a stream Music had chosen before and left. Over one afternoon with it on, Music set no stream aside. On Dec 23, with 0.9.3, Music set one aside for a track it began in a stream that is not lossless, which 0.9.3 does not act on: the device changed format 0.4 and 8.8 seconds into the track. Later versions act on it. A build of that change made the write at two such starts the same day, and at the start of a 192 kHz / 24-bit album the device changed once, 0.37 seconds into the track. Nobody has said how those starts sounded. On Dec 27, 0.11.2 set the device to 44.1 kHz / 16-bit for a track that began lossy, and Music stepped up to it 13.0 seconds in. No write has been made for a track that begins in a lesser lossless stream.

Detail: [Format: three records in the unified log](DEVELOPER-ENGINEER.md#format-three-records-in-the-unified-log), [Two players](DEVELOPER-ENGINEER.md#two-players-the-next-item-reports-early) and "Switching for the stream Music steps up to" under [MIDI Setup Switcher](DEVELOPER-ENGINEER.md#midi-setup-switcher). Tests: `TrackTransitionRegressionTests.swift`, under "Captured 2026-12-04", `StreamStepUpTests.swift`, `OnePlayerSkipTests.swift`, which has the records of Dec 27, and `StreamDropTests.swift`, which has those of Dec 26.

## 5. Two players

From the MacBook Air, Dec 10 and 11. The Mac mini has had one player in each of Music's 20 runs from Nov 27 to Dec 27. What makes Music run two players is not known. Its preferences on that Mac held `AutoMixFullSheetShown` and nothing that says which transition it uses.

- **Music keeps the next track ready on a second player, and logs its decoder report then.** The players are `P/DN` and `P/DN.2`. A report was seen four minutes before its track was heard. All 92 reports of one 73-minute stretch were on one or the other.
- **How a track starts decides what Music logs.**

  | The track | What Music logs | Times seen |
  | --- | --- | --- |
  | Started by hand: a skip, a step back to the track before, a choice in Music's window | Its item reports as it begins. The next track's item reports on the other player 0.2 to 6.7 s later. | 24 |
  | Started over, or resumed | Both items report again, the one playing first and the prepared one 17 to 53 ms later | 15, and 3 more where the item playing reported alone |
  | Played on from the one before | Nothing as it begins. The item after it reports a few seconds in, alone, on the player the track before used. | 9 |

- **An item keeps its player for as long as it exists.** A track started by hand gets a new item on the player of the item it replaced, even when Music already held an item prepared for that track. A track prepared as `I/JBI.01` is played as `I/JBI.02`.
- **Music mixes a track into the one before, and names the new one part-way through.** Of 32 tracks that followed one another on the evening of Dec 10, 31 were shown by the scripting interface 1.10 to 9.29 s after they began to sound, while the track before was still 0.61 to 4.90 s short of its end. The other began as the one before ended.
- **The position Music gives with a new track can be the old track's.** A track that had just begun was shown as 198.61 s in. Seen once.
- **When Music prepares the next item.** It selected a stream for it 0.57 to 1.25 s after the old item ended, for 30 of those 32 tracks, and reported it 0.98 to 5.52 s after that. Counted from the start of the track's sound, the report was seen from about 2 s to 20.38 s in.
- **A skip to the prepared track.** Over 77 skips, Music selected the new item's stream 0.01 to 0.53 s after the command and reported it 0.19 to 0.76 s after selecting it. Of 64 commands that led to a track whose earlier item had reported, 63 then reported the same format.
- **The buffering start says whether an item is to play.** It reads `desiredRate is 1.000000` for an item Music starts and `0.000000` for one it prepares behind it. Of 173 buffering starts on the morning of Dec 11, 142 gave the first and 31 the second.

What RateCue does: of the items that reported, only the two that hold the players are weighed. A track that plays on is given the item prepared for it. A skip to a prepared track is shown from the earlier item's report as soon as Music selects the same stream for the new one: replayed against that evening's log, this gave 63 readings ahead of the new item's report, and every one was the format the item then reported.

Detail: [Two players: the next item reports early](DEVELOPER-ENGINEER.md#two-players-the-next-item-reports-early). Tests: `TwoPlayerTests.swift`.

## 6. Skips and steps back

- **Music logs a command made in its window twice, within a millisecond.** That held for all 29 skips and all 12 steps back made in the window on Dec 5.

  | Command | Window's record | Player's record |
  | --- | --- | --- |
  | Skip | `play> cmd> skipNext command` | `play> mpc> cmd> skipNext` |
  | Step back to the item before | `play> cmd> goBack command` | `play> mpc> cmd> skipPrevious` |
  | Step back that starts the item over | `play> cmd> goBack command` | `play> mpc> cmd> setPosition` |

- **A command from outside the window is logged by the player alone.** Eleven were logged that way in one minute on Dec 5. Nothing in the log names the sender: that they came from the iTunes Remote app on iOS is the listener's report.
- **A track chosen in Music's window logs no command.**
- **With one player, a skip goes to the item Music had already made for the next track.** So that item is older than the command. What Music logs as it goes to it is `ordered rendering`, and mostly `playback switches` with a `desiredRate` of 1 just before it. Of 334 items it went to that way in the month to Dec 27 (Mac mini), 34 had no `playback switches`, and 13 had it with a `desiredRate` of 0 alone. The latter is what Music logs when it goes to an item while it is paused, and it logs no other start when it is told to play.
- **In a track's last seconds a skip goes to the item Music is buffering already,** and that one is heard at once. On Dec 26 (Mac mini) it was 78 ms after the command, with no record between the two.
- **The command comes before the item.** After a skip, the next item's buffering record followed by 193 to 264 ms and its first decoder report by 231 to 296 ms (18 skips, Dec 4).
- **A step back starts the item over or, in a track's first seconds, goes to the item before.** Of 19 on Dec 4, 11 started the item over, 7 went to the item before, and one came while Music was paused and nothing followed. For the 7, Music selected a stream for a new item 332 to 492 ms after the command and began to buffer it 283 to 423 ms after that.
- **After a step back Music queues the two tracks that follow, and nothing more when the nearer one begins.** It logs the two selections 7 to 11 ms apart, in either order: in 13 pairs the item made for the track left came second in eight and first in five. That item is the one that plays next. It did each of the seven times a skip followed.
- **An item queued again after a step back is buffered without its stream being named.** On Dec 4, three of the seven items that had `ordered rendering` alone were such items.
- **Music logs skips it does not act on.** On Dec 11 it logged seven skips in 1.8 s, started an item between them, and did not act on the last two. It took seven runs of quick skips to see this once.
- **Through a run of quick skips the scripting interface shows a track a moment after its item starts.** For a single skip it shows the track at the command.
- **Music counts a track's position from the command,** and can take most of a second to start the item: 0.94 s was seen.
- **Music answers nothing until the item skipped to has started.** A pause sent 2 to 3 ms after a skip reached Music 370 to 730 ms after the skip, a tenth of a second into the new track (three runs, Dec 4).
- **Or it answers with the track before.** Asked 0.87 s after a skip from 44.1 to 96 kHz, it gave the track before as playing, with 140.8 s to its end. The next one was heard 2.15 s after the skip (Mac mini, Dec 27, release 0.11.2).
- **A track with another sample rate takes about a second to start, and often more.** After a write on a skip or a step back that changed the device's rate, 44 of 93 first reports came later than a second after the command in the month to Dec 27 (Mac mini). Counting the writes that changed only the bit depth as well, 146 of 147 came within 1.52 s, and one after 3.72 s.

What RateCue does: it reads both records and takes two of one kind within 20 ms as one command. With **Switch Ahead of Track Change** on, it writes the next item's format when the command is logged, and neither pauses Music nor asks it anything first. It sets the device back when Music still names the track before four seconds later, in versions after 0.11.2; before that it did so after one second, and was wrong each of the 16 times in that month. An item made before a command is not taken for the track that follows, unless Music's own record says it is the item Music last started to play. With one player, the order to render the item is such a record, in versions after 0.11.2.

Detail: [MIDI Setup Switcher](DEVELOPER-ENGINEER.md#midi-setup-switcher), under **Switching on a skip**, **Switching on a step back** and **Commands from outside Music's window**, [Skips, traced](DEVELOPER-ENGINEER.md#skips-traced) and [One player](DEVELOPER-ENGINEER.md#one-player-a-skip-goes-to-the-item-already-made). Tests: `TrackTransitionRegressionTests.swift`, `TwoPlayerTests.swift`, `OnePlayerSkipTests.swift`, `PreparedChangeTests.swift`.

## 7. The scripting interface under pressure

- **A look takes about a tenth of a second,** and 0.2 to 0.3 s while Music is changing tracks. Each Apple Event takes about one display frame.
- **Music gives no answer while it changes the track it shows.**
- **About five seconds into a track, when Music prepares the next item, a look can fail or come back in part.** On Dec 11 a look took 528 ms where its neighbours took about 110, and came back playing, with the track and no sample rate. On Dec 4 the session log noted failed looks about 5 s after several track starts. On Dec 11 a look without a rate came on 3 of the 30 tracks that followed one another in the time the log and the recorder cover (from the message of commit `cf5a54f`). In the session log of Dec 15 (MacBook Air, 0.8.4), 1 of 31 natural track changes had one. That last count is not in the guide.
- **`player state` trails the player.** About 400 ms after a pause Music still answered playing.
- **After a pause near a track's end, everything Music answers trails for up to a quarter of a second.** Asked at once, it took 142 and 180 ms to answer `player state` and said playing. The first position it gave ran on past the track's end: 290.874 s of a track that ends at 290.826. After a pause that was applied to the next track, it still gave the track that had ended, at its end, 145 ms later, and the next track, paused, 70 ms after that (four pauses, Dec 20).
- **A paused Music does not keep `player position` up.** After a step back that Music carried out by moving to the track's start, the position still read 290.735 s five seconds later (once, Dec 20). A position set with `set player position` is given back at once, before the player has moved.
- **A read of `player position` takes about 4 ms while a track plays.** The median was 4.0 and 4.1 ms over 79 and 70 reads. The longest in a track's last seconds took 18.6 ms, and reads just after a jump took 145 to 334 ms (Dec 20).
- **Music does not answer while it follows a device's change of format.** That was most of the 369 to 612 ms after a pause at a track change (Dec 4).
- **The lookup of Music's process can come back empty for one pass while Music plays.** In the first collected records, 143 of 399 tracks showed that interruption.
- **The volume answers quickly.** Twenty-four reads of `sound volume` had a median of 2.7 ms and a longest of 78 ms.

What RateCue does: it sends each event with a 0.35-second timeout and never lets one raise a prompt. It reads the persistent ID twice and throws away a look that straddles a track change. It holds the reading before through a failed look, and keeps the rate of the look before when a look of the same track comes back without one. A record from Music's log ends a wait and does not spoil a look that is under way. After its own pause at a track's end it waits 150 ms before it asks Music anything, and goes by a position only when Music answers paused and gives that position twice.

Detail: [Playback state: Apple Events](DEVELOPER-ENGINEER.md#playback-state-apple-events), [A look Music answers in part](DEVELOPER-ENGINEER.md#a-look-music-answers-in-part) and [What ends a wait, and what spoils a look](DEVELOPER-ENGINEER.md#what-ends-a-wait-and-what-spoils-a-look). Tests: `MusicLogEvidenceTests.swift`.

## 8. Tracks Music does not stream

- **An uploaded or a bought file is played outside the streaming player,** and Music logs none of the three records for it (Dec 5). The scripting interface gives its sample rate, and its kind tells it from a catalog stream:

  | Cloud status | Kind, as Music gave it in English |
  | --- | --- |
  | Subscription, the Apple Music catalog | `Apple Music AAC audio file`, whichever stream Music chooses, lossless ones included |
  | Uploaded | `AAC audio file` |
  | Purchased | `Purchased AAC audio file` |

  The class does not tell them apart: an uploaded file and a catalog stream are both `shared track`.
- **Music plays some catalog tracks as a file.** One was seen on Dec 6: class `URL track`, with no sample rate, bit rate, kind or location. Music's file player logs records of its own for it: an audio queue with the codec and the rate, a pipeline record, and a report with the codec and no rate or depth. The codec was `paac` at 44,100 Hz.
- **Music uses a render pipeline's label again over time,** and made a new pipeline and queue for each of three plays of that track.
- **The file player reports an uploaded or a bought file too.** On Dec 24 (Mac mini, macOS 27.3.1, release 0.9.4) it reported a track of kind `AAC audio file` kept in the cloud library and two of kind `Purchased AAC audio file`, each as `paac`. The audio queue logged for the first, and for one of the other two, gave 44,100 Hz.
- **The file player schedules the end of an item and logs it.** The record is `bossScheduleReachedEndCallbackForTime: <0x…|I/DQV.01> called, endTime = 244.000`, a position in the item in seconds. It came within 20 ms of the item's report, for the three items whose records were kept, and again after a seek. Music also logs the record with `endTime = nan`: 2 ms before an item's report, and when the item ends. The address in it is not the one the file player's other records give the item. The tag is the same. Five items on Dec 24:

  | Item | Reported | End scheduled | The file player went on | That is |
  | --- | --- | --- | --- | --- |
  | `I/CLJ.01` | 9:45:54.034 AM | 228.840 s, and again at 9:46:16 after a seek to 192.00 s | 9:46:53.115 | After a seek |
  | `I/PIJ.01` | 10:02:09.722 | 270.013 s | 10:06:39.808 | 270.086 s after the report |
  | `I/DQV.01` | 10:17:06.258 | 244.000 s | 10:21:10.323 | 244.065 s after the report |
  | `I/LPS.01` | 11:13:08.582 | 388.800 s | 11:19:37.458 | 388.876 s after the report |
  | `I/EVO.01` | 11:19:27.903, while `I/LPS.01` played | 299.493 s | 11:24:36.954 | 299.496 s after `I/LPS.01` ended |

- **While its file player plays, Music buffers no streamed item.** It chose a stream for the item that followed 0.9 s after the report of `I/DQV.01`, and 0.8 s after `I/EVO.01` began. It built that item's audio queue, started to buffer it and reported it only when the file player had gone on: 0.09, 0.27 and 0.32 s after for the first, and 0.12, 0.45 and 0.50 s after for the second.
- **One file after another is prepared about ten seconds ahead.** 9.58 s before `I/LPS.01` ended the file player logged `playerfig_shouldBeginGaplessTransition: YES, because there is a next item`. It reported `I/EVO.01` 20 ms later and scheduled its end in the same millisecond. Where a streamed item followed it logged `NO, because there is no next item`, 11.90 and 10.18 s before it went on, and reported nothing ahead. The first was seen once and the second twice. RateCue does not read these two records.
- **At an item it cannot get, Music stops without a word.** On Dec 27 (Mac mini, macOS 27.3.1) Apple's server answered with an error when Music asked for a station's next item. Music played the track it had to its end, went on to that item, and paused there at 0:00. Told to play, it let go of the item and stopped with no track. The scripting interface says `paused`, as for a pause somebody asked for. Music's log has `reason: error` for the one and `reason: user` for the other. Two more silences in the month before had the same course in the playback records of that Mac, on Dec 6. Music's log of that day was gone.

What RateCue does: it shows the uploaded or bought file as `≈44.1 kHz / lossy` from its rate and kind, and the catalog file the same from the file player's three records joined by time. Neither moves the device. No panel read is sent for a track the file player reports as lossy. At the end of a track the file player plays, a write made ahead of the next track goes by the end the file player scheduled and by the stream Music queued: see [Music and a device that changes format](#12-music-and-a-device-that-changes-format). A report made up to 15 s before a track begins is taken as that track's.

Of a pause that Music makes by itself, versions after 0.11.2 say so in the session log and in `menu-status`, and do nothing about it.

Detail: [A track Music does not stream](DEVELOPER-ENGINEER.md#a-track-music-does-not-stream), [A catalog track Music plays as a file](DEVELOPER-ENGINEER.md#a-catalog-track-music-plays-as-a-file), [The end of a track the file player plays](DEVELOPER-ENGINEER.md#the-end-of-a-track-the-file-player-plays) and [When Music pauses by itself](DEVELOPER-ENGINEER.md#when-music-pauses-by-itself). Tests: `TrackKindTests.swift`, `FilePlayerReportTests.swift`, `MusicErrorPauseTests.swift`.

## 9. Dolby Atmos

From the MacBook Air's own speakers, Dec 10. Three such items were logged in 18 minutes.

- **A Dolby Atmos mix is a separate, lossy stream of the track.** Its label is `audio-atmos-<digits>` with `ec-3`, and it names no sample rate.
- **Its decoder report** gives the codec `qc+3`, 48,000 Hz, a bit depth of zero, 16 channels and `Rendition Multichannel`.
- **In the same stretch,** 25 reports of lossless items gave `qlac`, 2 channels and `Rendition Lossless`, and one AAC item gave `qaac` and `Rendition Stereo`.

What RateCue does: it shows `48 kHz / Dolby Atmos` in green when the label and the report's codec both say so, and never a bit depth. Nothing is switched ahead of such a track, because its label has no rate. The channel count and the rendition are not read: they say how Music plays the stream on the output in use, and one output has been seen.

Detail: [A track Music plays as Dolby Atmos](DEVELOPER-ENGINEER.md#a-track-music-plays-as-dolby-atmos). Tests: `DolbyAtmosTests.swift`.

## 10. The Lossless panel

- **The badge in Now Playing is the button `Music.nowPlaying.audioBadge`,** and the format is static text in the popover it opens.
- **An open panel can keep the format of the track before.** RateCue closes and reopens one to be sure of a fresh reading.
- **A lossy track has no panel.**
- **For the mislabelled stream of Dec 8 the panel gave the label's depth,** not the decoder's. See [A label that is wrong](#3-a-label-that-is-wrong).
- **The layout and the text were read in English only.**

What RateCue does: a panel reading is an amber estimate, ranks below a decoder report, and is superseded by one.

Detail: [Music panel estimates](DEVELOPER-ENGINEER.md#music-panel-estimates). Tests: `MusicPanelTests.swift`.

## 11. Music's own volume

- **Music's volume slider is a digital control,** `sound volume` in its scripting dictionary, 0 to 100, apart from the Mac's volume and the device's.
- **That it turns the samples down rests on two things, and no capture.** The Eitr 2 reports no volume control of its own to Core Audio, and the playback level was heard to change when the slider in the Remote app was moved.
- **The equalizer is in the scripting dictionary** (`EQ enabled`) and is not read. Sound Check and Sound Enhancer are not in it.

**Music levels the tracks of a station.** Seen on Dec 26 on the Mac mini, with macOS 27.3.1 and Music 1.7.3. What was seen is from Music's log, and [the guide](DEVELOPER-ENGINEER.md#musics-sound-check) has the evidence as a table.

- **It turns them down or up by itself, with Sound Check off in its settings.** Each track had a level of its own, from 0.355, which is 9 dB quieter, to 1.286, which is 2.2 dB louder. In playlists and albums that day every level was 1. The volume read 100 throughout. Now and then a station's track is left at 1 as well: six of 38 on Dec 27. That day one went down to 0.316, by 10 dB.
- **No setting is known that stops it.** Of the options Apple's guide lists for [Music's Playback settings](https://support.apple.com/guide/music/playback-settings-musdf855a1b/1.7/mac/27), one is for loudness, Sound Check: "Play all music and music videos at the same volume." Stations are not mentioned.
- **Apple gives the reason for Sound Check itself:** "to prevent jarring volume changes while a device is shuffling songs" ([Apple Digital Masters](https://www.apple.com/apple-music/apple-digital-masters/docs/apple-digital-masters.pdf), page 5). A station mixes albums that were mastered at very different loudness, so that is most likely why it is levelled. It is an inference. Apple's text does not say that a station has it with the setting off, and a playlist, which can mix albums just as much, was left alone.
- **The level goes by the track's own loudness.** For each of 28 tracks of that day it was the one that brings the track to −16 LUFS, by the loudness Music's log gave beside it. A quieter track was turned up only until its true peak stood at −1 dB.
- **The level can change inside a track.** Music sets Sound Check with the item it prepares next, and the item playing takes it at once. With a track put next in a station, the station's track was turned up within a second, three times out of three: by 4.7 dB and, on Dec 27, by 3.0 dB, with the track put next from a remote, and by 2.7 dB, with one put next by hand in Music's window. The station's first track after each of the three began at full level and was turned down inside the track, 0.4 to 1.4 seconds in, by 5.0, 5.5 and 7.0 dB.
- **A pause keeps the level.** In each of four pauses that a listener made on Dec 27, Music gave the track another audio queue 0.2 to 0.4 seconds after it was told to pause, with the level the track had beside it. In two of them that was on a new channel. Three times the track has been played on since, up to 85 seconds later, with no other level logged. Nobody has put a track next in a pause yet, so it is not known whether the paused track goes on louder then.
- **The log says whether a station plays.** From noon to 6:15 PM on Dec 27, with Sound Check off in the settings, the record Music writes at a change of track named `RadioStationTrack` 131 times out of 131 while a station played. In the half hour in which something else did, it was named in none of nine. The level's own record said `Sound Check on` 402 times out of 402 for the station, and `off` 8 times out of 8 for the rest.
- **The level is in the log before the track is heard.** Read for two hours of Dec 26 and two of Dec 27. An item that follows on the audio queue of the one before had its level 1.4 to 1.6 seconds before its decoder report, 20 times out of 20, also when it was the level that queue had already. One at another sample rate or bit depth gets a queue of its own ahead, and had its level 7 to 73 seconds before, 22 times out of 22. After a skip, a step back or a start by hand it came 0.03 to 0.11 seconds before the report.
- **What it costs depends on the depth the device is set to.** At 9:22 PM a station's 16-bit track played at 0.473, 6.5 dB down, with the device at 16 bits. Rounded to 16 bits, that is one bit less of the track, and at 0.355 it is one and a half. A device at 24 bits has eight bits of room below a 16-bit track. This is arithmetic, and nothing was captured.

**Music holds how loud each track was mastered.** Seen on Dec 27, on the same Mac.

- **It logs that beside the level,** 0.02 to 1.7 ms before it, 30 times out of 30: the track's loudness as a whole and at its loudest, its highest peak and the range of its loudness, and the same of its album. The names in the record are those of ITU-R BS.1770 and EBU R 128. Nobody has measured a track to compare.
- **It is there for a track left at 1 as well.** Four that were played with a level of 1 had it, and so did one of a playlist on Dec 24.
- **86 different tracks had it from noon to 4:09 PM,** most of them a station's: from −17.75 to −6 LUFS, with the highest peak 6.8 to 17.2 dB above that. Nine were at −9 LUFS or louder, and Music turned each of those down to between 45% and 32%. 23 had their peaks 14 dB or more above their loudness. 36 had a peak over full scale between two samples, by up to 2.6 dB.

What RateCue does: it reads the volume every two seconds and the level from Music's log and, while it is set to switch the device, warns when either is not 100%. It changes neither. In a pause the menu has no level, and `menu-status` goes on giving it, for a remote that is about to put a track next. What the log says of a station is not used: it comes together with the level, and the level says more. In its menu it shows how the track was mastered, and calls it the loudness war from −9 LUFS on. Where it sets the device's bit depth, the device has the track's own all the same, unless the listener has turned on **At Least 24 Bits When Music Changes the Level**.

Detail: [Music's digital volume](DEVELOPER-ENGINEER.md#musics-digital-volume), [Music's Sound Check](DEVELOPER-ENGINEER.md#musics-sound-check) and [How a track was mastered](DEVELOPER-ENGINEER.md#how-a-track-was-mastered). Tests: `MusicVolumeTests.swift`, `MusicLevelTests.swift`, `TrackMasterTests.swift`.

## 12. Music and a device that changes format

From the Mac mini and the Eitr 2, Dec 4 and 5, unless a line gives another day.

- **A track begins later than Music's position and finish predict.** Where Music was not paused first, the next track's decoder report came 138 to 184 ms after the predicted boundary. In the collected records the boundary fell within 0.25 s of the prediction for 251 of 259 uninterrupted natural changes.
- **A change of format takes the device about half a second.** Core Audio called the driver 214 to 223 ms after each of twelve requests, and finished the change about 0.3 s after that.
- **A device that changes after the track has begun is heard.** With the change finished 0.8 to 1.1 s into the track, the listener heard a stutter.
- **Music seems to hold an item back while the device changes ahead of it.** After a skip with the device written at the command, the item's first report came 567 to 681 ms after the command where only the bit depth changed, and 1,126 to 1,156 ms where the rate changed, against 231 to 296 ms over the 18 skips first measured on Dec 4. That is a reading of the figures, not something tested.
- **Music's log of one skip shows where it waited** (Dec 27, release 0.11.2, from 44.1 to 96 kHz, with the device changed twice before the item was heard). While the device was stopped, Music's attempts to start its output failed. It let go of the old item's audio queue 0.10 s after the device ran again, and made the new item's 0.11 s after that. The device stopped for the second change 0.10 s later, and Music ordered the item to render 0.34 s after it ran once more.
- **Paused for a switch, Music started again 270 to 366 ms after the pause,** in the three runs made once the write was scheduled as it is now. Two later ones took about 1.05 s.
- **A paused Music may stop its own output,** and it builds an audio queue again for the ending item.
- **Paused a little before a track's end and started again, Music plays the rest of the track and then changes track.** Eleven pauses made 144 to 183 ms before the end each left that much to play after the silence, and the next track began about a tenth of a second after the old one ended (Dec 20, release 0.9.1). At a change where the first track is a gapless one, with sound to its last sample, and the track after it does not continue it, the listener heard that as a stutter, and heard it again when the change was played again.
- **A pause in a track's last moments is applied to the next track.** Two pauses that reached Music about 20 ms before the end were applied after the track had ended: the first 43 ms after Music received it, 23 ms into the next track. Started again, Music went on from 0.13 s into that track. Pauses applied 67, 83, 93 and 99 ms before the end held the track (Dec 20).
- **A paused track moved to its end ends when Music is started.** Moved to its `finish` with `set player position`, the track ended 0.1 s after `play` with under a millisecond of it played, Music recorded that the item had played to its end, and the next track began from its start about 0.2 s after `play`. Music completed the move in 58 ms with the device as it was, and in 575 and 581 ms, a tenth of a second after the device's IO ran again, while the device changed format (one run and two, Dec 20).
- **For a streamed track, `finish` was the end of the track's audio, cut to the millisecond,** for the two looked at: 146.933 and 290.826 s, where Music's log put the last sample at 14105600/96000 and 1282545509/4410000, which are 146.9333 and 290.8266 s. So a track moved to its `finish` has under a millisecond left to play (Dec 20).
- **For a track the file player plays, `finish` is not always the end of the audio, and it was wrong both ways** (Dec 24, release 0.9.4). Music gave 242.200 s for `I/DQV.01`, which the file player scheduled to end at 244.000 s and played to there: RateCue's session log said the track before was 2.05 s past its end. For `I/LPS.01`, which the file player played to 388.800 s, the session log said the track before had 3.01 s left, so `finish` lay about 3 s past the end. For two bought files earlier that morning `finish` was right to within 0.2 s. What Music does with a player position past its own `finish` has not been tried.
- **After a track the file player played, the device changed inside the next track** (Dec 24, release 0.9.4). RateCue made no write ahead of that track, because Music was buffering nothing to write: see [Tracks Music does not stream](#8-tracks-music-does-not-stream). After `I/DQV.01` the device went from 44.1 kHz / 16-bit to 192 kHz / 24-bit 0.72 s into the next track and was silent for 0.70 s, which the listener heard. A change of bit depth alone was late in the same way: after `I/EVO.01` the device went from 16-bit to 24-bit at 44.1 kHz 0.84 s into the next track, and was stopped for 0.21 s.
- **With the write made ahead by the file player's end, the device changed before the next track** (Dec 25, release 0.10.0, one change). A file track at 44.1 kHz / 16-bit was followed by a streamed one at 44.1 kHz / 24-bit. The device stopped 0.75 s before Music started the next track and ran again 0.11 s later. It did not stop again in the 12 s after that.

What RateCue does: it writes the device at the logged command, or ahead of a predicted boundary, and confirms the write by the next item's decoder report. With **Pause Music While the Device Switches** it pauses Music a tenth of a second before the track's end, and once the device has changed it moves the held track to its end and starts Music, so that the rest of the old track does not play after the silence. It moves Music only when Music shows that it holds that track near its end. For a track the file player plays, the end is the one that player scheduled, and Music is not moved to it when it lies more than 0.05 s from Music's `finish`: Music is started where it stands and plays the tenth of a second that is left. On a device this has met one such track, whose two ends lay within 0.05 s, so Music was moved. Starting Music where it stands has not been tried.

Detail: [MIDI Setup Switcher](DEVELOPER-ENGINEER.md#midi-setup-switcher), under **Switching ahead after a track the file player plays**, **Pausing Music while the device switches** and **The pause at the track's end**. Tests: `TrackTransitionRegressionTests.swift`, `RateCueTests.swift`, `TrackEndHoldTests.swift`, `FilePlayerReportTests.swift`.

## 13. macOS between RateCue and Music

- **Only an administrator can read the system log.** From any other account `log stream` ends with `Must be admin to run 'stream' command`. RateCue's log helper relays Music's records to a root-owned file. A record that arrived alone was in that file 1.3 to 4.9 ms after Music logged it. One inside a burst of artwork records waited 55 to 125 ms.
- **No log-privacy profile is needed.** RateCue reads only fields Music logs as public. It was checked with such a profile installed and with it removed.
- **Automation.** A look never raises a prompt. Error −1743 is Automation denied.
- **macOS 27.3 moved the Accessibility permission.** RateCue's access is given under **System & App Protection Override**, for one controlled app at a time or for the whole Mac. With Music at **Ask First**, macOS held RateCue's first message to Music for a question, answered it with error −25211, and still reported RateCue as trusted. It showed one alert for five requests (Mac mini, Dec 15).
- **An update of RateCue and the access.** Of two updates that changed the signature on the Mac mini on Dec 14, the first lost the access and the second kept it. The guide's reading, which is not a finding: the record that names Music is what carried it over. On Dec 16, 0.8.5 replaced 0.8.4 on the MacBook Air with the same signature: looks were answered, and macOS reported Accessibility access as enabled. No panel read had run when that was checked, and this one is not in the guide. On Dec 18, 0.9.0 replaced 0.8.5 on the Mac mini in two updates with the same signature, and the access was kept through both. On Dec 20, 0.9.1 replaced 0.9.0 there with the same signature, and the access was kept. The system log was read at the time: `tccd` answered no for its entry under `kTCCServiceAccessibility`, which still holds the code hashes of 0.8.3, and yes for the record under `kTCCServiceAccessibilityPerTarget`. That fits the guide's reading. On Dec 21, 0.9.2 replaced 0.9.1 there, and on Dec 23, 0.9.3 replaced 0.9.2, with the same signature each time. The access was kept both times, and `tccd` gave the same two answers. That evening 0.9.4 replaced 0.9.3 there with another signature, the Developer ID's, and the access was kept. It was kept again on Dec 24 and Dec 25, when 0.9.5 and 0.10.0 followed with the signature of 0.9.4.

Detail: [The log helper](DEVELOPER-ENGINEER.md#the-log-helper) and [Music panel estimates](DEVELOPER-ENGINEER.md#music-panel-estimates). Tests: `MusicLogHelperTests.swift`, `MusicPanelTests.swift`.

## 14. Seen once, or not explained

The last five are not in the guide. Each says what it rests on.

- **A skip for which Music had the item ready.** Music logged `ordered rendering` for the next item 236 ms before a skip and reported it 101 ms after, where the other skips to a track of another format took over a second. Why is not known (Dec 5).
- **Two `skipNext` records with no window record,** at 11:25 and 14:07 on Dec 5. What sent them is not known.
- **Two slow resumes.** With the pause on, two changes from 96 kHz / 24-bit to 44.1 kHz / 16-bit took about 1.05 s to resume, where most took about 0.4 s (Dec 4).
- **A slower readback after a restart of the Mac.** The device showed its new format about 0.3 s after a write, where it had been about 0.1 s (Dec 4).
- **Two slow changes of stream.** RateCue showed seven of the nine of Dec 10 within 104 to 165 ms of Music's report, and two after 548 and 553 ms. Nothing in Music's records sets those two apart.
- **A streamed track with no sample rate in the scripting interface.** It read `— / —` for the 12 s it was on, though the decoder had reported it as 44.1 kHz / 16-bit (Dec 11). RateCue looks for a report only once it has Music's track rate.
- **The first look at a track Music had not prepared.** After a skip, two tracks were shown 0.00 and 0.07 s in with no rate, and read as unknown for a moment (Dec 11).
- **A launch that found no format for 73 seconds** (8:42 PM, Dec 10). The explanation, a track shown more than 4.1 s in, is inferred from its neighbours and was not seen.
- **A restart of RateCue during a 44.1 kHz / 24-bit track** left that track without a depth until it ended (Dec 4). Why the read of the log missed was not recorded.
- **A skip that read confirmed and then as an estimate for about a second** (MacBook Air, Dec 15, 0.8.4). From the session log. No recorder was running.
- **A look that failed with Music stopped.** Error −1712, an Apple Event that timed out, at 3:33 AM on Dec 16. Once, in the session log.
- **The first track after Music is started.** See [A stream that changes inside a track](#4-a-stream-that-changes-inside-a-track). The listener's report, and one timing.
- **An item that began 1.3 s after a step back.** RateCue gave up the write it had made on the step back after a second, as for a track change that had not happened, put the device back, and set it again from the decoder's report. Once, on Dec 20, with the step back sent as an Apple Event one second after Music was started. From the session log.
- **A track that kept no format after RateCue was started.** Music was paused on an item it had made 21 minutes before. RateCue was started, and the track was moved to 20 s before its end and played. Music logged the item's decoder report twice, and RateCue showed no format until the track ended. Once, on Dec 20. From the session log and Music's log, and not explained.

## 15. Not looked at, or nothing recorded

- **Outputs.** Only the Eitr 2 and a MacBook Air's own speakers. Not AirPlay, Bluetooth, AirPods or headphones, where Music may report another rendition or codec for a Dolby Atmos track.
- **Virtual devices and processing in the path.** A room-correction or equalizer program that installs a virtual output, such as Dirac Live Processor, with Music playing to it and the program playing to the DAC. From the source, RateCue shows the track's format, and the switcher writes nothing and says nothing: with the DAC chosen Music's route is not the DAC, and a virtual device is not one RateCue writes to. With the virtual device chosen, the status line compares the track with that device, not with the DAC behind it. Never tried. Aggregate and multi-output devices likewise.
- **Transitions.** Which of Music's settings makes it run two players, and how crossfading changes what it logs.
- **Kinds of track.** Radio, and stations but for the level Music gives their tracks. A music video played as a track. A downloaded track, a Dolby Atmos one among them. A matched file. An MP3, or an Apple Lossless, AIFF or WAV file. Only `paac` has been seen in a file player's report.
- **Queues.** A queue changed while an item is prepared. The last track of a queue, after which Music prepares nothing. A track chosen in Music's window while RateCue holds no item for it. Shuffle and repeat.
- **Remote commands.** The keyboard's media keys and Control Center. Only the iTunes Remote app was tried.
- **Music's processing.** What Sound Enhancer and the equalizer do to the samples, and a capture of what the volume and Sound Check do.
- **The loudness of other tracks.** Whether Music has it for one its file player plays, for a Dolby Atmos mix and for a track of the listener's own.
- **What else Music levels.** The tracks that Autoplay adds after an album or a playlist, which mix albums as a station does: none was played on the evening of Dec 26. Live radio. Sound Check on in the settings: what Music logs then, whether it gives a whole album one level, which Apple's text says it can, and whether a track put next changes the level of the one that plays.
- **Languages.** Music's kinds and the panel's text were read in English only.
- **Versions.** macOS other than 27.2 to 27.3. The Music version was read on one Mac.
- **macOS 27.3.** What follows **Not Now**, the question on a later day, **Override System Protections**, and a first grant with no earlier entry for RateCue.
- **A device at a two-player track change.** No DAC was connected to the Mac that runs two players.

## Where the rest is

- [Developer and engineer guide](DEVELOPER-ENGINEER.md): every observation above at full length.
- [Changelog](CHANGELOG.md): each fix, with the case that prompted it.
- [`Tests/RateCueTests`](Tests/RateCueTests): one case to a test, many of them from records as Music logged them.
- The pull requests and release notes on GitHub: the evidence behind each change, and what each release had and had not seen.
