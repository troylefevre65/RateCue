# Changelog

Notable changes to RateCue. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/). RateCue is a development preview: a minor version may change behavior.

## [Unreleased]

### Changed

- **For developers: the made-up device has cases of quick deeds, and what is known to fail there is recorded.** `sh Scripts/virtual-dac.sh quick` makes cases in which two to five things come within moments of each other, and judges them more strictly than a sweep's. Seven cases in which RateCue leaves the made-up device wrong, or shows less of a track than it could, are in `Tests/virtual-dac-known-failures.jsonl` and in [the engineer's guide](DEVELOPER-ENGINEER.md#a-made-up-device) under "Known failures", and a test tells when one comes right. None was seen with the real Music. The count of moments that is run before a release is in `Scripts/moments`. Nothing of what RateCue does has changed.

## [0.11.6] - 2026-12-29

After some skips and pauses, several quick ones in a row among them, and where a track began while the device was still changing for the one before, the device could stay at another track's format for the whole of the track. RateCue follows those tracks now, and a better stream that Music goes on to inside a track. A device that is slow to change is set once for a track, where it could be set several times. The code that decides about the device can be tested as a whole, against a made-up device. The update from 0.11.5 keeps the signature, and the log helper stays as it is. The build number goes from 42 to 43.

### Changed

- **For developers: the MIDI Setup Switcher can be tested as a whole.** The code that decides about the device was part of the menu app, where no test reaches. It is in the library `RateCuePlatform` now, and the app is its host (`SwitcherHost`). The move changed nothing of what RateCue does. A test can run it against a made-up device and a made-up Music, on a clock of its own, with no DAC and no Music on the Mac ([issue #132](https://github.com/troylefevre65/RateCue/issues/132)). `sh Scripts/virtual-dac.sh` makes thousands of cases from seeds, or takes what StreamWatch recorded, and reports what became of each. The [developer and engineer guide](DEVELOPER-ENGINEER.md#a-made-up-device) says how.
- **What macOS asks about Music says all that RateCue can do with it.** With **Pause Music While the Device Switches** on, RateCue pauses Music and starts it again. And it can play, pause or skip when you tell it to, from its command line or through a program you allow to control it. The question said that only in part. RateCue does nothing new with Music.
- **The update check names one language.** Its request to GitHub carries `Accept-Language: en`, whatever the Mac is set to. It goes on sending the running version, and nothing of Music, the device or the Mac.
- **For developers: a saved API key stays with its host.** `developer model edit --url` to another host removes the key that is saved for the model, as **Edit Model…** does. Give the new host its own with `--key-stdin`.

### Fixed

Faults of the MIDI Setup Switcher. With most of these, the output device could stay at another format than the track's for as long as the track played. With the others it was set more often than it had to be, or only what RateCue showed was wrong.

- **A track that begins while the device still changes for the one before is followed.** Some devices give no format while they change it. Music's log says once what a track is, and RateCue weighed that once. RateCue now weighs the track again at its next looks, until the device answers. A device that answers later than two seconds into the track is left as it is until the next one, and the session log says so.
- **A skip in a track's first moments no longer leaves the device at that track's format.** The write for it can reach the device after RateCue has turned to the track you skipped to. A device that needs about a third of a second or more to change can also be there after RateCue has stopped waiting for it. RateCue now looks for both, for two seconds, and sets the device for the track that plays.
- **A track that is not lossless takes its place when you put it next.** RateCue went on taking the track that had been next before for the next one. It gave that one's format under **Up Next**, and with **Switch Ahead of Track Change** on it set the device for it, and then for the track that came. Now it gives nothing there and sets nothing ahead, since Music's log has no format for such a track until it plays.
- **A skip near the end of a track is followed when Music has ignored one before.** Music logs a skip now and then and plays on. After one of those, a skip in the same track's last seconds went to a track that RateCue had no confirmed format for, and it left the device as it was.
- **The last of a few quick skips is followed.** Through a run of quick skips Music shows a track a moment after it has started it. A look between the two had RateCue take the new track's format for the track before, and none was left for the track itself.
- **A track that is slow to come after a skip is followed.** Where the next track began more than about a second and a half after the skip, as it can on a slow connection, one skip was enough for the same thing.
- **A skip that you take back at once leaves the track its format.** Step back within half a second of a skip, and Music starts the same track over. With **Switch Ahead of Track Change** on, the device had been set for the next track by then, and RateCue came back too late to set it again. In a track's first half second it did not set it again with that option off either. And where RateCue looked just as Music was between the two tracks, or you moved along the track just as it started over, it went by the first start of the track that started over, and came too late for that reason.
- **A better stream inside a track is followed.** Music can begin a track with one stream and go on to a better one some seconds in. When RateCue's first look at the track came before Music had logged its start, and the device had the right format already, RateCue did not take the better stream for that track's. The device stayed as it was, and the format turned amber.
- **A track that begins within three seconds after you press play again is followed.** RateCue could take its format for that of the track you had paused. Then it had none for the track itself.
- **A pause in a track's first moments no longer leaves the device as it was.** RateCue sets the device within two seconds of a track's start, and it counted the seconds of a pause. Where you paused in about the first third of a second, before RateCue had set the device, and pressed play some seconds later, the device kept the format of the track before. With **Switch Ahead of Track Change** on, it took two quick skips and then the pause. A pause just as Music went on to a better stream inside a track did the same.
- **A track that you skip to and move along in while Music is paused is followed when you press play.** RateCue looked for its format at the moment when the track would have begun, and not at the moment when you pressed play.
- **The next track is followed when Music has ignored a skip shortly before it.** Where Music ignored a skip near the end of a track, and then changed that track's stream or ignored a second skip, RateCue took the next track's format for that of something you had skipped past. It had none for the track itself.
- **A track is followed where RateCue cannot set the device at the first try.** Just before it sets the device, RateCue asks Music once more what plays, and to which device. Where Music gave no answer at that moment, or played to no device, RateCue left the device as it was, and did not come back to it while the track played. It now tries again, until two seconds into the track.
- **A device that is slow to change is set back, too, when the next track does not come.** With **Switch Ahead of Track Change** on, RateCue sets the device for the next track before that begins. It sets it back where the track does not come, since Music ignored the skip or you moved back in the track's last moments. A device that needs more than half a second was not there yet when RateCue stopped waiting for it. RateCue then took it for not set, and it stayed at the next track's format for the rest of the track.
- **Several quick skips, steps back and moves in a row are followed.** You skip to a track and move along it as it begins, step back in the first moments of the first track in the queue, or skip just after you have pressed play again. After each of these RateCue could take the new track's format for that of the track before, or wait for another track that did not come. The track itself then had no confirmed format.
- **A better stream that comes at the very start of a track is followed.** RateCue had not looked at Music since the track began, and could not tell that the better stream was that track's.
- **A pause does not keep the device at the next track's format.** With **Switch Ahead of Track Change** on, RateCue sets the device back where the next track does not come. Where you paused just then it set nothing, and did not come back to it when you pressed play.
- **The device is not set back just as the next track begins.** With **Switch Ahead of Track Change** on, that could happen after two quick skips on a slow connection. Music gave no answer until the track began, more than four seconds later, and its first answer still named the track before. RateCue took that for a skip that Music had ignored. It set the device back, and then set it again for the track. Now it waits until Music has been answering for a second.
- **What the device has is read anew at each look.** After two quick skips with **Switch Ahead of Track Change** on, RateCue could go by a format that it had just changed itself. It said that the device was at the track's format already, and left it at another.
- **A track that you put next is what comes next, also near the end of a track.** Once Music had begun to buffer the next track, RateCue went on giving that one under **Up Next** when you put another one before it. With **Switch Ahead of Track Change** on it could set the device for the wrong track first. And where you go back to the track before from the last seconds of a track, the device is set for it before you hear it.
- **A track is followed where Music ignores a skip in its first moments.** Music logs such a skip like any other, and plays on. RateCue went on waiting for the track that it was to lead to. The one that played had no confirmed format for as long as it played, and the device could stay at the format of the track before. The same came of a skip that Music ignored shortly before it began to buffer the next track, where another skip followed within three seconds. A skip after which Music has turned to no other track for a second and a half now counts as ignored.
- **A device that needs longer to change is set once.** While a device goes to another format, Music plays to none for a moment. RateCue took that for another output. It gave up the write it had just made, and made it again when Music was back, for as long as the device still had the old format. Each time can be another short silence. It took a device that needs longer than about a tenth of a second, with **Switch Ahead of Track Change** off, as it is unless you turn it on. One case is left: a device that needs a second or more can be written to again. The [developer and engineer guide](DEVELOPER-ENGINEER.md#reading-devices-and-the-route) says when.
- **A device that is set back has its extra bits on purpose.** With **At Least 24 Bits When Music Changes the Level** and **Switch Ahead of Track Change** on, RateCue sets the device for a track that then may not come, and sets it back. After that it said that the device differs from the track, where the extra bits were its own.

The made-up device found all of them, and no listener has reported one. Music's log has left a trace of two. For 19 of the 53 tracks that were not lossless in a month's records of one Mac, RateCue had held another one to be next. And 67 times in that month Music made an item for another track after it had begun to buffer the next one.

## [0.11.5] - 2026-12-28

RateCue no longer writes a format after you have turned MIDI Setup Switcher off, or chosen another output device, at the last moment. It no longer says that a device with fewer bits matches the track. It tells you to turn the amplifier down before you set Music's volume to full scale. And it says why there is no format when the reason is RateCue's own. The update from 0.11.4 keeps the signature, and the log helper stays as it is. The build number goes from 41 to 42.

### Added

- **`menu-status` says why there is no format when the reason is RateCue's own.** With **Monitor Apple Music** off, `certainty` reads `Monitor Apple Music is off in RateCue`. Where macOS does not let RateCue ask Music, it reads `macOS does not let RateCue ask Music what plays`. Up to 0.11.4 both read `Unknown source format`, as a track does whose format is not known yet. A person at a remote sees these words and nothing of RateCue's menu, so they could not tell what to turn on. `certaintyLevel` is `unknown` as before, and it is what a script goes by.

### Changed

- **Turn the amplifier down first, says RateCue now, and then set Music's volume to full scale.** The line that begins `⚠ Music's Digital Volume` told you to set the slider in Music's window to full, and so did the FAQ and the README. None of them said that the music is louder at once. The tooltip and the explanation have the order now: pause, turn your DAC or amplifier down, set the slider, play. If nothing after Music has a volume control of its own, leave the slider where the music is comfortable.
- **The [comparison page](COMPARISON.md) no longer promises more than RateCue does.** It said that RateCue does not pause your music and sends Music no commands. With **Pause Music While the Device Switches** on it does; that option is in beta and off by default. The page names it now, and the one for 24 bits, the one that keeps alerts off your DAC, and the log helper for a standard account. The [developer and engineer guide](DEVELOPER-ENGINEER.md) says the same of the commands. What RateCue does is as it was.

### Fixed

- **Two MCP tools left out what they did not know.** `ratecue_get_streamwatch_status` and `ratecue_streamwatch_control` say in their output schema that every field is there. For a StreamWatch service that is not installed or does not run they gave no process number, and some more were missing. An assistant's host that checks an answer against the schema refuses such an answer whole. Those fields are null now, as they are in the other tools.
- **A device with fewer bits than the track is no longer said to match it.** A 24-bit track on a device that offers 16 bits had **Status** read **Device matches the track format**, and so had any depth with **Match Bit Depth** off. It now reads, for example, `Device has the track's sample rate, with 16 bits for the track's 24`. `deviceMatchText` in `menu-status` and the remotes give the same words. `deviceMatch` is `matches` as before, since there is nothing for RateCue to change.
- **A device you switched off or away from is no longer written to at the last moment.** With **Pause Music While the Device Switches** on, the pause waits for the end of the track, for up to 0.45 s. When MIDI Setup Switcher was turned off in that time, or another device chosen, RateCue wrote the format all the same. It now asks once more after the pause, writes nothing, and starts Music again.
- **A track change that does not come gives nothing back to the wrong device.** RateCue sets the device ahead of the next track, and back when that track does not come. If another output device was chosen in between, it gave that one the format the first had had. And a format that you had set by hand meanwhile, in Audio MIDI Setup, was written over. Now only the device that RateCue set is set back, and only while it still has what RateCue wrote.

The last three were found in a review of the code on Dec 28, 2026, and no listener has reported one of them. All of this but the wording of the pages is checked by tests. One of them holds an answer of each of the 14 tools to the schema that the tool gives out. **None of it had been seen in the running app when it was released.**

Seen since the release. On Dec 28, 2026, the 0.11.5 download replaced 0.11.4 on a MacBook Air and on a Mac mini, both with macOS 27.3.1, and macOS kept what it had allowed 0.11.4. On the Mac mini the update took one second, inside a track, no setting changed, and the device was not set again for it.

## [0.11.4] - 2026-12-27

RateCue calls out the loudness war, and says what Music's changes of level cost in bits. To open it in the middle of a track no longer changes the device. It gives a remote what it needs to ask before a song put next makes the music louder. The update from 0.11.3 keeps the signature. **An account that reads through the log helper** installs it once more for the first of these, and all else works without it. The build number goes from 40 to 41.

### Added

- **The menu says how the track was mastered,** in a line under **Track Format**. A track can be made louder than it comes out by itself, as a rule by pressing its peaks down and bringing up the rest. What that takes is not in the file, and no sample rate and no bit depth gives it back. Music has the loudness and the highest peak of each track in its log. By these the line is one of three:
  - **Loudness War: −6.0 LUFS, Peaks Only 6.8 dB Above Its Average…** for a track at −9 LUFS or louder. A station's track that loud is turned down to 45% or less by Music.
  - **Dynamic Master: −17.3 LUFS, Peaks 16.9 dB Above Its Average…** for one whose peaks stand 14 dB or more above its average, and 8 dB or more above its loudest three seconds.
  - **Mastered at −12.8 LUFS, Peaks 11.8 dB Above Its Average…** for any other.
  - **Choose the line** for what it means and what a loud master costs. The tooltip of the menu bar item names the first two. The menu bar itself is as it was, and so are the format, its color and the device.
  - **Of 86 tracks** that one listener heard on the afternoon of Dec 27, 2026, nine were the first and 23 the second.
- **The line for a track that Music turns down says what that costs:** **↓ Music Turns This Track Down to 32%: 14.3 of 16 Bits Get Through…**. By arithmetic, every 6 dB down is one bit of the device's. With the device at 24 bits a 16-bit track has room for all of its own, and then nothing is said of bits.
- **The week's masters, by name:** **Advanced Diagnostics → Developer Mode → Open the Week's Masters** opens a page that StreamWatch makes after 0.4.0. It has the loudest masters of the last seven days and the most dynamic ones, with what Music turned each of them to. `developer masters --open` does the same. The page names what was played, so it stays on the Mac that plays, and the MCP tools say nothing of it.
- **For scripts:** `menu-status` and `ratecue_get_format` have `masterLoudness`, `masterLoudestPassage`, `masterTruePeak` and `bitsKept`. The last is there whenever RateCue knows it, 16 for a 16-bit track that loses nothing. `decoder-status` has `master` for the latest item of either player, and its `parserVersion` is 16. RateCue Remote's helper can take them from there.
- **`menu-status` gives the level of the track in a pause too,** in `soundCheckLevel`. Up to 0.11.3 it is there only while a track plays. A song put next in a station makes the current track louder, by 10 dB for one that Music had turned down to 32%, by arithmetic. RateCue Remote is to ask before it does that, and now has the number for a paused track as well. The menu shows no level in a pause, as before.
- **The FAQ says why the music gets louder [when you put a song next](FAQ.md#why-did-the-music-get-louder-when-i-put-a-song-next)** while a station plays, by how much, and that [the station can begin loud](FAQ.md#why-does-the-station-start-loud-after-the-song-i-put-next) after it. In Music's own window nothing asks you first.

### Changed

- **The reason for an option is no longer told as if it had been measured.** The tooltip of **At Least 24 Bits When Music Changes the Level** said that with it nothing of a 16-bit track is rounded away, and Help, the README and the FAQ said much the same. That is arithmetic, and nobody has seen it at a DAC. They now say what the option does, why it may help, and that Music's changes of level *may* need more precision than the recording's bit depth. The FAQ has [what was seen of it and what was not](FAQ.md#has-anyone-seen-the-24-bit-option-work). The texts on Music's own volume and on loud masters keep the two apart as well. What RateCue does is as it was.

### Fixed

- **Opening RateCue in the middle of a track no longer changes the device.** 0.11.2 set out to leave such a track alone, and 0.11.3 broke into one as it was installed on Dec 27, 2026. With **At Least 24 Bits When Music Changes the Level** on, the device had 24 bits for a 16-bit track. Three seconds after it was opened, RateCue read the track's 16 bits from Music's panel and gave the device those, with 0.11 seconds of silence. A panel reading counts from the track's own beginning now, and not from the moment RateCue is opened. And RateCue remembers from one run to the next that it gave the device those bits. The next track is set as always.

All of this is checked by tests, with Music's own record of the loudest of those 86 tracks among them. **None of it had been seen in the running app when it was released.**

Seen since the release. On Dec 27, 2026, the 0.11.4 download replaced 0.11.3 on a MacBook Air and on a Mac mini, both with macOS 27.3.1, and macOS kept what it had allowed 0.11.3. No setting changed on either. On the Mac mini the update took one second, inside a station's track, and Music played on through it.

- **How each track was mastered:** `menu-status` had it for the first four tracks there as Music's log has it. The third was the first of the loudness war, at −9.0 LUFS, with 22.8 of its 24 bits at the device by the arithmetic. StreamWatch's page named that one. The first dynamic master came at 9:17 PM that evening, at −17.0 LUFS with its highest peak 16.8 dB above that.
- **The level of a paused track:** `menu-status` kept it in each of the first four pauses.
- **A song put next made the music louder, as [the FAQ](FAQ.md#why-did-the-music-get-louder-when-i-put-a-song-next) says.** The track that was playing went from 71% to 100%, which is 3.0 dB up. The station's next track began at 100%, and went down by 7.0 dB after 0.4 seconds.
- **Not seen yet:** the new lines and texts on a screen, and RateCue opened in the middle of a 16-bit track that has the device at 24 bits.

## [0.11.3] - 2026-12-27

A skip sets the device once, and in time. With the 24-bit option on, a track that Music leaves alone has its own bit depth. What pairs with RateCue Remote's helper is called a remote, and twelve digits pair it with nothing left to compare. And `menu-status` says when Music has paused for an error of its own. The update from 0.11.2 keeps the signature. **An account that reads through the log helper** installs it once more for that last one, and all else works without it. The build number goes from 39 to 40.

### Fixed

- **A slow skip could change the device three times.** Heard on Dec 27, 2026, as a break half a second into the track. RateCue gives the device the next track's format as soon as Music logs a skip. One second later it asked whether the skip had come to anything, and where Music still named the track before, it set the device back. That held the next track up further, and once it had begun the device changed again. Music can take more than a second to start a track with another sample rate. On the Mac where this was looked at, RateCue had set the device back on 16 of 208 skips and steps back in the month to that day, and Music had gone on to the next track each time. It waits four seconds now.
  - **A skip taken back before the next track is heard** is not waited for. The device follows the track that begins anew as soon as that one is heard.
- **A skip could change the device twice, seconds into the track.** Heard on Dec 27, 2026, as two breaks of 0.7 seconds, 4 and 10 seconds after a skip. Where Music runs one player, a skip goes to an item it has made before. Music mostly logs that it starts that item to play, and left that record out for about one such item in seven. RateCue then gave Music's decoder report to no track, and the device followed the reading of Music's panel, seconds later. Music's order to render the item counts as well now, which is there for nearly every item.
  - **A skip made while Music is paused** had the same fault in another form: the track stayed unconfirmed, and the device could stay at the rate of the track before. On the Mac where this was looked at, that was so three times from Dec 10 to 27.
  - **A skip in the last seconds of a track** goes to the item Music is buffering already. That one is taken for the track now.
- **After a long pause, a skip finds the device's next format again.** An item Music had queued more than an hour before no longer counted as the next one, so **Up Next** was empty and nothing was written ahead. Music goes on to the same item however long it was paused.
- **A reading of Music's panel no longer sets the device back** while **Switch for the Stream Music Steps Up To (Beta)** keeps it at the better stream's format.

### Changed

- **At Least 24 Bits When Music Changes the Level: a track Music leaves alone has its own bit depth.** With the option on, 0.11.2 leaves the device at 24 bits until another change is due, so a 16-bit track that Music plays at its own level has a device at 24 bits too. The bits do nothing for such a track, and RateCue is there to confirm that the device has the track's format. It has it now.
  - **Between two tracks,** with **Switch Ahead of Track Change** on, the device is set before the second one begins. Music's log has the level of that one in time.
  - **After a skip or a step back,** and for a track you start by hand, the level is known only as the track begins. The device then changes in the track's first moment, with a short silence. For a Schiit Eitr 2 that went from 24 to 16 bits, Core Audio's log has 0.14 seconds.
  - **The device changes more often for it:** by Music's records of 74 tracks on two days, and for a device that was only computed, 32 times in place of 16. With the option off it is 35.
  - **A track that Music turns down or up** has its 24 bits as before, and to its end. RateCue by itself still breaks into no track to give them. While the level is not known, the device stays as it is.
- **Switch for the Stream Music Steps Up To (Beta)** knows another way in which Music starts a track below its best stream. Music also chooses a stream anew for a track that waits its turn. While it was paused on Dec 27, it took the next track down from 96 to 48 kHz after one slow moment of the connection, and back up 6 seconds into the track. With the option on, the device is given the better stream's format when such a track starts, and **Up Next** names it after `Music set aside`.
- **What pairs with RateCue Remote's helper is called a remote now, and not a handset.** It can be an Apple TV or a tablet as well as a phone. In the **RateCue Remote** menu the rows are **Pair a Remote…**, **Remove a Remote** and **Remotes:**, and the pairing window, the questions, the tool tips and the session log have the same word. The window says where the code is typed: "Or type this code in the app, as on an Apple TV". Nothing else changes: the `remote handsets` and `remote forget <handset-id>` commands and the names in their JSON are as they were, and what is paired stays paired.
- **The pairing window shows twelve digits to type, and leaves nothing to compare.** The check number was the same at every pairing, since it was made from the helper's certificate alone. With a helper after 0.3.16 the last six of the twelve digits say which Mac is meant, and are others each time. An app that takes all twelve sends the code to that Mac and to no other. The check number is there for an older app, which takes the first six alone and still asks for it. With an older helper the window is as it was.
  - **`remote pair`** prints them as `digits`. The help of the `remote` commands says remote where it said handset.

### Added

- **`menu-status` says when Music has paused by itself,** in `pausedForErrorAt`. When Music cannot get a station's next track from Apple, it plays the one it has to its end, goes on to the next, and stands there at 0:00 without a word. That happened three times in a month on the Mac where this was looked at. Music's scripting interface says `paused`, as for a pause of yours, and its log tells the two apart. RateCue says so there and in the session log, and does nothing about it. It is for RateCue Remote, whose helper can then go on to the next track and never undo a pause of yours.
  - **An account that reads through the log helper** needs the helper installed once more for this field. An older one does not relay the record, and all else works as before.

All of this is checked by tests, with Music's own records of three such skips and of one such pause among them. **None of it had been seen in the running app when it was released.**

Seen since the release. On Dec 27, 2026, the 0.11.3 download replaced 0.11.2 on a MacBook Air and on a Mac mini, both with macOS 27.3.1, and macOS kept what it had allowed 0.11.2. On the Mac mini it changed the device in the middle of the track that was playing, which 0.11.4 mends.

- **A skip changed the device no more often than it should.** One listener made 26 skips on the Mac mini between 3:52 and 8:43 PM that day, to tracks at 44.1, 96 and 192 kHz. By Core Audio's log the device was changed after ten of them, beginning 0.03 to 0.06 seconds after the skip and so ahead of the track. After one of the ten there was a second change, 1.5 seconds after the skip. That is the one described above, for a track that Music leaves alone. RateCue reported the device at the format it is meant to have for each of the 26 tracks.
- **A track that Music leaves alone had its own bit depth,** four times out of four in an hour and a half with the option on. The FAQ has [what was seen of the option](FAQ.md#has-anyone-seen-the-24-bit-option-work).
- **Not seen yet:** a pause that Music makes for an error of its own, and the pairing window with its twelve digits.

## [0.11.2] - 2026-12-27

What you switch acts at once, in the middle of a track too. A device that answers late is no longer taken for one that did not switch, and `menu-status` no longer takes RateCue for closed now and then while it runs. The update from 0.11.1 keeps the signature. **The log helper stays as it is,** unless it was installed before 0.11.0: then install it once more. The build number goes from 38 to 39.

### Changed

- **What you switch acts at once, for the track that plays.** 0.11.1 waits for the next track, so that a device stood at another format than the one you had just asked for until the track's end. The device is silent for a moment while it changes. For a Schiit Eitr 2 that went from 24 to 16 bits at an unchanged rate, Core Audio's log has 0.14 seconds. A change of sample rate takes most of a second.
  - **MIDI Setup Switcher,** turned on, gives the device the track's format.
  - **Match Bit Depth,** turned on, gives it the track's bit depth.
  - **At Least 24 Bits When Music Changes the Level,** turned off, gives it the track's own bit depth. Turned on, it gives it 24 bits where Music turns the track down or up.
  - **With Music paused,** the change is made when the music goes on.
  - **In the last two seconds of a track** it is left to the next one, which the device may be set for already.
  - **By itself RateCue still breaks into no track for it.** With the options on already, opening RateCue in the middle of a track leaves that track alone, as does an update. Turning **MIDI Setup Switcher** or **Match Bit Depth** off leaves the device as it is.
  - **For scripts,** `config set` with `--midi-setup-switcher`, `--midi-match-bit-depth` or `--midi-depth-room`, and `ratecue_set_preference`, do the same as the click.

### Fixed

- **A device that answers late is no longer taken for one that did not switch.** After a change of sample rate a DAC starts again, and Core Audio keeps a question about its format waiting for that long. The answer, the right one, then came half a second after the deadline, and RateCue said `Predicted switch did not complete: Device format was not confirmed within the MIDI switch deadline.` On the Mac where this was looked at, that was so for 52 of the 649 switches decided ahead of a track from Dec 4 to 26, 2026, all of them changes of rate. In 51 of the 52 the device had taken the format. An answer now counts when it was asked for before the deadline. The session log and `predictedSwitch` in `menu-status` say what happened. And when the next track does not come after all, the device goes back to the format of the one that plays on, which a switch taken for not completed left undone. What is written to a device, and when, did not change, nor how long Music is paused for it.
- **`menu-status` and the MCP adapter no longer say now and then that RateCue is not running while it is.** They ask macOS whether the process that wrote the snapshot is RateCue, and macOS's list of running applications leaves a program out for a moment that runs all the while. On the Mac where this was looked at, on Dec 27, 2026, it left RateCue out of one look in about 2,200. A script that asks every second, such as the README's, then took RateCue for closed. Such a look is checked at the kernel now, as RateCue has long done for Music.
- **An automatic reading of Music's panel is no longer broken off by such a look.** With **Automatically Read Music Panel (Beta)** on, RateCue asks the same list for Music at every step of a reading. One look that missed it ended the reading with "Music's Now Playing view is unavailable.", and between the opening and the closing it left Music's Lossless panel open. The kernel is asked now, here and in the look after a write of **Auto Switch Sample Rate**. A click on **Monitor Apple Music** and the `playback` command go by the Music that RateCue follows already.

All of this is checked by tests. **None of it had been seen in the running app when it was released.** Seen since: on Dec 27, 2026, **At Least 24 Bits When Music Changes the Level** was turned on 11 seconds into a 16-bit track that Music played at 49%. The device went to 24 bits in the same second, with 0.12 seconds of silence by Core Audio's log. Turned off in the middle of another 16-bit track, it gave the device 16 bits again in the same second, with as short a silence.

## [0.11.1] - 2026-12-27

The device has the track's own bit depth again: 0.11.0 gave it at least 24 bits for every track of a station, and that is an option now, and off. The violet arrow stands after the format, and RateCue's mark in the menu bar can be switched off. The update from 0.11.0 keeps the signature. **The log helper stays as it is,** unless it was installed before 0.11.0: then install it once more. The build number goes from 37 to 38.

### Added

- **RateCue's mark in the menu bar can be switched off,** with **Display Options → Show RateCue Mark**. The format then stands alone, or the name `RateCue` when there is no format to show, and a warning still has its red `⚠`. For scripts, `config set --show-mark on|off`, and `showMark` in `ratecue_get_settings` and `ratecue_set_preference`.
- **`menu-status` says whether the device has the format of the track,** in `deviceMatch`: `matches`, `differs`, or `onPurpose` while RateCue holds the device at another format or leaves it there. The two formats beside it cannot tell the last two apart. `deviceMatchText` has the same in the words of the menu's **Status** line, such as `Device matches the track format`. Both are absent where RateCue does not say: with nothing playing, for an estimate, and while Music is not known to play to the chosen device. `ratecue_get_format` has `deviceMatch`. It is there for RateCue Remote, which can show it once its helper passes it on.

### Changed

- **The device has the track's own bit depth again, whatever Music does to the track's level.** 0.11.0 gives it at least 24 bits for a track Music turns down or up. So every 16-bit track of a station played on a device at 24 bits, and RateCue is there to confirm that the two are the same. That is an option now, and off: **At Least 24 Bits When Music Changes the Level**, under **Match Bit Depth**.
  - **Off, the device is set as 0.10.2 set it.** RateCue goes on showing when Music turns a track down or up.
  - **On, it does what 0.11.0 does** for a track Music turns down or up, and with Music's own volume slider below full: at least 24 bits, given between two tracks and not while one plays, and kept for the tracks that follow at the same rate. Nothing of a 16-bit track is rounded away then, and the device is not at the track's own depth. It needs **Match Bit Depth**.
  - **A device that 0.11.0 left at 24 bits** takes the track's own depth with the next track, and not inside the one that plays.
  - **For scripts,** `config set --midi-depth-room on|off`, and `midiDepthRoom` in `ratecue_get_settings` and `ratecue_set_preference`. `menu-status` and `ratecue_get_format` have `depthRoom`, which is true while the option keeps the device at more bits than the track, so that such a difference can be told from a mismatch.
- **The violet arrow stands after the format,** as in `44.1 kHz / 16-bit ↓`, where RateCue Remote has it. 0.11.0 puts it at the left, in the place of the red `⚠`, and shows one of the two. Each has a place of its own now, so with Music's volume slider below full while a station plays, both are shown. For scripts, `menuTitle` in `menu-status` ends with the arrow.

All of this is checked by tests. **None of it has been seen in the running app yet.** With the option for more bits off, 1,080,000 decisions about a device were compared with those 0.10.2 makes, and all were the same.

## [0.11.0] - 2026-12-26

RateCue says when Music itself turns a track down or up, marks that apart from what you can put right, and gives the device no fewer than 24 bits for such a track. Music does this to the tracks of a station, with Sound Check off in its settings too. The update from 0.10.2 keeps the signature. **An account that uses the log helper installs it once more after the update:** an earlier one does not relay the record that all of this rests on. The build number goes from 36 to 37.

### Added

- **RateCue says when Music itself turns a track down or up.** Music evens out the loudness of tracks, which it calls Sound Check: it multiplies every sample of a track by a number that goes by the track's loudness. Its volume control does not show it, and RateCue's warning about that volume stayed silent. While RateCue is set to switch the device, a violet arrow now stands at the left of the menu bar item, `↓` or `↑`, and the menu says **↓ Music Turns This Track Down to 58%…**, or **↑ Music Turns This Track Up to 129%…**. Choosing the line says what Music does, by how many decibels, and when it leaves a track alone.
  - **Whoever plays a station will see it for most tracks.** Music does this to a station's tracks with Sound Check off in its settings too, and no setting is known that stops it. Played from its album or from a playlist, with Sound Check off, a track is left alone.
  - **For scripts,** `menu-status` and the MCP adapter's `ratecue_get_format` have `soundCheckLevel`, in percent, whether or not RateCue switches, and `decoder-status` has it for the latest item. Copy Diagnostics has a line, and the session log says when Music begins to change the level and when it stops. The README's script that watches for anything that changes the audio names it as well.
  - **An account that reads through the log helper** needs the helper installed again. An older one does not relay the record this rests on. RateCue then gives no warning, as before.
  - The format on display and its color do not change. What the device is given does, under **Changed**.
  - **What was found is written down in full:** what Music did and when, why it most likely does it, what it costs at 16 and at 24 bits, and how to look again after an update of Music. It is in [How Apple Music behaves](MUSIC-BEHAVIOR.md#11-musics-own-volume), in the [guide](DEVELOPER-ENGINEER.md#musics-sound-check) and in short in the [FAQ](FAQ.md#why-does-music-do-that-to-a-station).

  Found on Dec 26, 2026, on a Mac mini with macOS 27.3.1. A track was put next while a station played, and the station's track got 4.7 dB louder in the same second: Music had switched its Sound Check off for both. For each of 28 tracks of that day the number was the one that brings the track to −16 LUFS, and a quieter track was turned up only until its peak stood at −1 dB. Checked by tests with Music's records, and with 69 minutes of its log put through the new reading: each of the 19 tracks had its level when it began. **Not yet seen in the running app,** and not tried with Sound Check on.

### Changed

- **The warning mark `⚠` in the menu bar is red, and stands for what you can put right:** Music's volume slider below full scale, another app that switches the device, a device write that failed. What Music does to a station's tracks by itself has the violet arrow, so that the two are told apart at a glance, by shape and by color. With both at once the `⚠` is shown, and the menu has both lines. The mark took the bar's own color before. For scripts, `menuTitle` in `menu-status` begins with `↓` or `↑` for such a track.
- **A track whose level Music changes gives the device at least 24 bits.** What Music multiplies is rounded to the depth the device is set to, and **Match Bit Depth** set it to 16 bits for a 16-bit track. A station's track that Music turned down to 47% lost a bit of its 16 that way. At 24 bits the rounding stays below anything such a track holds. The same goes for Music's own volume slider below full.
  - **No track is broken into for it.** A DAC is silent for most of a second while it changes format. So the device is given the room along with a change that is due anyway, or ahead of a track with **Switch Ahead of Track Change** on, and never while a track plays.
  - **It keeps the room** for the tracks that follow at the same rate, until another change is due. A station's 16- and 24-bit tracks at one rate no longer change the device between them.
  - A track Music leaves alone is given its own depth, as before. In albums and playlists, with Sound Check off, nothing changes.

  Checked by tests. By the formats of 938 tracks of four weeks on one Mac, 642 of them at 16 bits, a listener whose every track is levelled would have had 251 changes of the device in place of 437, and 14 of the 16-bit tracks with the device at 16 bits. That is arithmetic. **Not yet tried with a DAC.**

Seen since the release. On Dec 26, 2026, the 0.11.0 download replaced 0.10.2 on a MacBook Air and on a Mac mini, both with macOS 27.3.1, and macOS kept what it had allowed 0.10.2. No setting changed on either. On the Mac mini the update took one second, inside a station's track, and Music played on through it.

- **The track that was playing had its level a second after the start,** read back from Music's log: 65%, with `↓` in the menu's title. The three after it had theirs as they began: 53, 67 and 65%. With Music's slider below full the title had `⚠` in place of the arrow, and the arrow again at full. A tablet with RateCue Remote showed the levels of the first three.
- **The DAC was given 24 bits once,** ahead of the second track, with 0.79 seconds of silence between the two. The two tracks after that, at 24 and at 16 bits, took no change. Nothing changed inside a track.
- **Every 16-bit track of the station then played on a DAC at 24 bits,** which defeats what RateCue is there to confirm. 0.11.1 makes it an option, and off.

## [0.10.2] - 2026-12-26

Repairs for pairing a handset with RateCue Remote, and nothing else. **Pair a Handset…** shows its window at the first click, where it took two. Once a handset has paired, the check number stands alone in large digits, so that no other number is taken for it. The next handset can be paired without closing the window first. The update from 0.10.1 keeps the signature, and the log helper stays as it is. The build number goes from 35 to 36.

### Changed

- **Once a handset has paired, the pairing window shows the check number alone, in large digits.** The QR code and the six-digit code are gone then, as they are when the two minutes have run out: nobody can use them any more. A handset that paired by the typed code asks for the check number at that moment, and keeps the pairing only when the person there says that the two are the same. The window still had the code in large digits, and the check number, which has six digits too, in a line of small text above the last. Whoever compared the large one found a difference, and the handset kept nothing, while the Mac said that it had paired.

  That may be what happened on Dec 26, 2026 with 0.10.1: a new handset paired by the typed code and never connected. It tried the used-up pairing twice more, was then removed at the Mac, and paired at once by a new QR code. What its screen said was not seen.

- **Once a pairing has ended, Pair a Handset… opens the next one.** The window stays after that, with how the pairing ended, until it is closed. Choosing the item again only brought that window forward, so the next handset took a close and one more choice. The next pairing now opens in the same window, and the menu says **Pairing a Handset…** only while one is open. The session log has its line about a paired handset when the handset pairs, and not when the window is closed.

  Checked by tests, and with a small program and a made-up helper: two pairings one after the other in one window, on the screen both times. **Not yet clicked in the running app.**

### Fixed

- **Pair a Handset… shows its window at the first click.** The window came up only when the item was chosen a second time. RateCue asked the helper how it stands before it opened the window, and by then macOS no longer took that for a part of the click: RateCue stayed in the background. The window is of a kind that leaves the screen while its app is in the background, so there was nothing to see, and the two minutes of the pairing had begun. The window now opens in the click, says that it asks the helper, and shows the code when the helper has answered.
  - It stands before the windows of the other apps also when macOS keeps RateCue in the background, and it stays on the screen when another app is brought to the front. Before, it was gone then.
  - A helper that cannot open a pairing, as one that is stopped, is answered in that window. It was an alert.

  Read in macOS's log on Dec 26, 2026, with 0.10.1 on a Mac mini with macOS 27.3.1: the window was ordered off the screen 10 milliseconds after the first click had opened it, and RateCue came to the front with the second click, eight seconds later. Checked by tests that the window comes forward before the helper is asked, and that it does not leave with its app. On that Mac a trial app in the background showed such a window as 0.10.1 opened it, not at all, and as it is opened now, before the windows of the app in front. **Not yet clicked in the running app.**

Seen since the release. On Dec 26, 2026, the 0.10.2 download replaced 0.10.1 on a MacBook Air and on a Mac mini, both with macOS 27.3.1, and macOS kept what it had allowed 0.10.1. No setting changed on either. On the Mac mini the update took one second, inside a track, and Music played on through it. **The first click on Pair a Handset… was enough there:** RateCue came to the front, its window was on the screen 0.07 seconds later, and it stayed until it was closed. Still not seen: a second pairing in the same window, after a handset has paired.

## [0.10.1] - 2026-12-26

Four repairs, a larger QR code for pairing a handset, and a FAQ. One repair is heard: when Music takes a track down to a lossy stream and back up, the device is left as it is, where it was silent twice. The other three are for those who use StreamWatch and for developers. The update from 0.10.0 keeps the signature, and the log helper stays as it is. **That first repair had not met its case on a device when this was released.** Music goes down when the connection fails it, which cannot be asked of it. The build number goes from 34 to 35.

### Added

- [FAQ](FAQ.md): 23 short answers, about the display, switching a DAC, gapless albums, other apps and permissions. It came of the first questions to RateCue's thread on the MacRumors forums. Nothing in the app changes.

### Changed

- **The QR code for pairing a handset is drawn larger,** 320 points wide where it was 240, and its window is 40 points wider. The main camera of a large new phone is sharp only from some 20 to 24 cm on. From there the code on a MacBook's display was small enough to be missed, and nearer by it was blurred.

  Checked with pictures made to look as such a camera sees a MacBook's display, forty codes at each distance, read by two of Apple's readers. At the old size `CIDetector` read 25 to 27 of the forty from 20 to 24 cm and 5 at 30 cm, and Vision 39 or 40 and then 31. At the new one each read 36 or more at every distance from 18 to 30 cm. The figures for the lens are estimates, and no real camera was tried.

### Fixed

- **When Music drops a track to a lossy stream, the device stays as it is.** Music goes down to a lossy stream when a track's data comes too slowly, and back up when it can. **MIDI Setup Switcher** followed it both ways. A DAC is silent for most of a second while it changes format, so that was two breaks inside the track. The device is now left alone until the track is lossless again or the next one begins.
  - Heard on Dec 26, 2026, with 0.10.0 on a Mac mini with macOS 27.3.1. Inside a 192 kHz / 24-bit track the device was silent for 0.69 seconds at 1:19:29 AM, when it went to 48 kHz for the AAC stream, and for 0.70 seconds at 1:19:44, when it went back. Music's clock ran on through both, so that much of the music was missing. By StreamWatch's record of that Mac, 10 tracks in 30 days went down this way, and for three of them the device changed format.
  - **What it costs.** macOS converts those seconds of the lossy stream to the device's sample rate. If Music does not go back up, it does so to the end of the track.
  - **Where it shows.** The status line reads `Device was left at 192 kHz / 24-bit; Music dropped the track to 48 kHz / lossy`, and the session log has a line. The track's own format is shown as before. For scripts, `menu-status` and the MCP adapter's `ratecue_get_format` have `droppedFrom`, the rate and bit depth of the lossless stream, for as long as the track plays in the lossy one.
  - **What does not change.** A track that begins in a lossy stream has the device set for that stream, and set again when Music steps up. **Switch for the Stream Music Steps Up To** is for those. A track that goes to a lesser lossless stream, or to Dolby Atmos, is followed as before.

  Checked by tests, with Music's records of that track: with the rule nothing is written, and without it the two changes that were heard. Not covered: **not yet tried on a device.** Music drops a track when the connection fails it, which cannot be asked of it. A drop to a lesser lossless stream still moves the device; the same record has two of those.

- **Started through a link, RateCue finds its own app.** StreamWatch's installer makes such a link, `~/streamwatch/ratecue`, and its research agent asks RateCue through it. macOS looks for a program's bundle around the path it was started by, and around a link it finds none. `--version`, `version`, `credits` and `check-for-updates` then ended with an error, as with `The app bundle is missing CFBundleName.`, and the MCP adapter gave its version as 0.0.0. Every other command that was tried answered as it does by its own path. Both programs now start themselves again by their real path, in the same process and with the same arguments.

  Seen on Dec 25, 2026, with 0.10.0 on a Mac mini, and the same on a MacBook Air. Checked with the built app: `sh Scripts/check.sh` now starts both programs by their own path and through a link.

- **Restarting a StreamWatch service waits until the old one is gone.** launchd answers a stop while the program is still ending, and refuses to start the service again before it is gone: `Bootstrap failed: 5: Input/output error`. RateCue waited one second. The collector looks once a second whether it was told to end, so that could be too short, and the collector would have stayed stopped. **Restart Collector**, **Restart Agent**, a change of the agent's model, `developer control` and the MCP adapter's `ratecue_streamwatch_control` now ask launchd every 0.2 seconds whether the service is gone, for ten seconds at the most. A stop waits in the same way, so that the status it gives says stopped.
  - **In the MCP adapter,** `ratecue_streamwatch_control` has 15 seconds for its answer, where it had 8. A start or a stop that launchd refuses is answered with `macOS did not start or stop the StreamWatch service.` It was answered with a sentence about the menu's snapshot, which had nothing to do with it.
  - **The wait for RateCue Remote's helper is ten seconds too,** where it was five. launchd kills a program that has not ended after five seconds, which is a moment too late for a wait of five.

  Not seen in RateCue: StreamWatch's installer, which did not wait at all, met the fault on Dec 25, 2026. Measured on that day with macOS 27.3.1 and two trial programs: one that took a second to end was gone 1.15 seconds after the stop, and one that never ended after 5.16. The tests use a stand-in for launchd that behaves so.

- **For developers: the tests leave no files in `~/Library/Preferences`.** The tests that need settings took a preference domain with a name of its own and removed it when they ended. macOS keeps an empty file for such a domain, and writes it again when it is deleted straight away. On Dec 25, 2026 there were 1,379 of them on one Mac. The settings of a test are now in a temporary folder, which goes with the test. The files that earlier runs left are named `RateCue.tests.*.plist`. They are empty, and they can be deleted.

  Checked by a full run of `sh Scripts/check.sh`: the folder had as many files after it as before. Nothing in the app is changed.

Seen since the release. On Dec 26, 2026, the 0.10.1 download replaced 0.10.0 on a MacBook Air and on a Mac mini, both with macOS 27.3.1, and macOS kept what it had allowed 0.10.0. On the MacBook Air RateCue reported the Accessibility access as enabled and nothing withheld by Music. On the Mac mini macOS asked nothing, and Music played on through the update, for which RateCue was away for one second. No setting changed on either.

**The first repair met its case on the DAC that evening, with 0.10.2, which has it as it is here.** On the Mac mini a 96 kHz / 24-bit track went down to a lossy stream at 8:15:54 PM and stayed on it for 15 seconds. The device was at 96 kHz before, during and after, and macOS's log has no stop of it around that time. How those seconds sounded is not known.

## [0.10.0] - 2026-12-25

One thing is taken out, and nothing is new: the checks of a DAC by camera and microphone are StreamWatch's now, and RateCue no longer has the two entitlements they needed. The minor version goes up because two options of `config set` and two settings are gone. The update from 0.9.5 keeps the signature, and the log helper stays as it is. **Whether macOS keeps what it allowed 0.9.5 had not been seen when this was released.** The build number goes from 33 to 34.

### Removed

- **The checks of a DAC by camera and microphone, which are now [StreamWatch's](https://github.com/troylefevre65/StreamWatch/blob/main/DEVELOPER-ENGINEER.md#the-dac-sensors).** They were to confirm the rate a DAC had locked to, by its lights and by the click of its relay. They needed a profile calibrated for that DAC and no build had one, so the **Verification** submenu said **No calibrated profile for the preferred device** and offered nothing to turn on. Every build was entitled to the camera and the microphone all the same ([#34](https://github.com/troylefevre65/RateCue/issues/34)). This replaces the decision of Dec 6, 2026, by which the two entitlements were to stay.
  - **RateCue is entitled to send Apple Events, which is how it reads Music, and to nothing else.** `codesign -d --entitlements - RateCue.app` shows that one entry. The two texts that would have asked for the camera and the microphone are gone as well.
  - **In the menu,** the **Verification** submenu is gone. Its other line, **Digital sample integrity not established**, is under **Advanced Diagnostics**.
  - **For scripts:** `config set` refuses `--camera-verification` and `--relay-verification` as unknown options. `config show` and the MCP adapter's `ratecue_get_settings` no longer have `cameraVerification` and `relayVerification`.
  - **What does not change.** No format on display and no write to a device ever rested on the sensors.

  Checked on a universal release build made from this source: its entitlements, its usage texts, the two refused options and the two outputs. Not covered: an update from 0.9.5. macOS is expected to keep what it allowed RateCue, because the signature stays the same, and that has not been seen.

Seen since the release. On Dec 25, 2026, the 0.10.0 download replaced 0.9.5 on a MacBook Air and on a Mac mini, both with macOS 27.3.1, and macOS kept what it had allowed 0.9.5. At the first reading on each, RateCue reported the Accessibility access as enabled and nothing withheld by Music. Nothing was given again, and the settings were kept, but for the two that are gone. Music was stopped on the MacBook Air. On the Mac mini it played through the update, and macOS's log has no request that prompted. [INSTALL.md](INSTALL.md#updating) lists the updates seen on macOS 27.3.

## [0.9.5] - 2026-12-24

One fix, for a fault heard that day. **Nothing of it had been tried on a device when this was released:** the tests use the records Music logged for the fault, and the entry below says what is still to be heard. The update from 0.9.4 keeps the signature. An account that uses the log helper runs `RateCue log-helper install` once more after it, as the entry says. The build number goes from 31 to 33: build 32 was a trial build of the same source.

### Fixed

- **After a track Music plays with its file player, the device changed format inside the next track.** Music plays an uploaded or a bought file with its file player, not its streaming player. **Switch Ahead of Track Change** wrote nothing at the end of such a track, and the device was set from the next track's decoder report, after that track had begun.
  - Heard on Dec 24, 2026, with 0.9.4 on a Mac mini with macOS 27.3.1. At 10:21 AM, after a track of kind `AAC audio file` kept in the cloud library, the device went from 44.1 kHz / 16-bit to 192 kHz / 24-bit 0.72 seconds into the next track, and was silent for 0.70 seconds. The records of 11:24 AM show the same after two tracks of kind `Purchased AAC audio file` played one after the other: the device went from 16-bit to 24-bit at 44.1 kHz 0.84 seconds into the streamed track that followed, and was stopped for 0.21 seconds.
  - **Music buffers no streamed track while its file player plays.** It chooses a stream for the track that follows about a second into the file, 0.9 and 0.8 seconds in for these two, and begins to buffer that track when the file has ended. Switch Ahead wrote only the format of a track Music was buffering, so it had nothing to write.
  - **The `finish` Music gives for such a track is not always where its audio ends.** For the first track Music gave 242.200 seconds, and its file player played to 244.000. For the first of the two bought files it was the other way: RateCue's session log said the track before had 3.01 seconds left when the next began, so `finish` lay about 3 seconds past the end. For two bought files played earlier that morning it was right to within 0.2 seconds.
  - **RateCue now reads the end the file player schedules for an item.** Music logs it when the file player reports the item, and again after a seek, as `bossScheduleReachedEndCallbackForTime: <0x…|I/DQV.01> called, endTime = 244.000`. Four items played through that morning. Their scheduled ends were 244.000, 270.013, 388.800 and 299.493 seconds, and the file player went on to the next item 244.065, 270.086, 388.876 and 299.496 seconds after it began them.
  - **At the end of such a track, when that end is known,** Switch Ahead times its write by the end the file player scheduled, in place of `finish`, and makes it for the track Music has queued. It takes a queued track only when Music queued it after the file player reported the track playing: one queued before that was queued behind some earlier track. For the track of 10:21 AM that puts the predicted boundary on the file's end, where `finish` put it 1.8 seconds early.
  - **With Pause Music While the Device Switches,** Music is paused a tenth of a second before that end. Where the file player's end and Music's `finish` lie more than 0.05 seconds apart, to either side, Music is not then moved to the end. It is started where it stands, plays the tenth of a second that is left, and goes on to the next track by itself. What Music does when it is given a position past its own `finish`, or one at an end that lies well short of it, is not known, and this way it is not asked. The session log's line for the write says which end was used, and for that track would read `… before its predicted start (by the end Music's file player scheduled, 1.80 s after Music's finish), pausing Music at the track's end and starting it where it stops…`. Its timing line then has `and not moved to the end`, which is `notMoved` in `menu-status`. Within 0.05 seconds the two are taken for one end, the earlier of them, and Music is moved to it as for any other track.
  - **One file track after another.** The file player reports the second of two such tracks while the first still plays: 9.56 seconds before the second began, the one time this was seen. RateCue took a report as a track's only within 3 seconds of the track's start, so the second track had no report and no end. A report made up to 15 seconds before a track's start, which no track has claimed, is now taken as that track's. The same report is what a track Music gives no rate for is shown from, so the second of two such tracks now has that estimate too. That has not been seen.
  - **What does not change.** A track with no scheduled end is treated as it was, and so is every streamed track. An account that reads Music's records through the log helper gets the new record only once the helper has been installed again, since the helper asks the log for the records named when it was installed: `log-helper install` on the command line, or **Remove Log Helper…** and then **Install Log Helper…** under **Music Evidence → Log Helper…**. Until then nothing changes after a file track. Nothing in RateCue says that an installed helper is the older one.
  - For scripts: `decoder-status` gives `parserVersion` 13, and `latestFilePlayerReport` has `scheduledEndSeconds` when the end was read. An account that reads through the log helper can tell from that field whether its helper relays the record.

  Checked by tests, against the records of both cases as Music logged them: the reading of the record, which end is used and which track is taken, the boundary for the track of 10:21 AM, the report made ahead for the second of two tracks, and a pause that does not move Music.

  Not covered: **not yet tried on a device.** No write has been made by these rules, and the record has been read from Music's log after the fact, not from the live stream. Whether Music takes a player position past its own `finish` is not known, and the pause avoids asking. How the last tenth of a second of a file sounds when it is played after the silence has not been heard: on Dec 20, 2026, with 0.9.1, eleven pauses each left 144 to 183 ms to play that way, and the listener reported a stutter at one of those changes. A file track followed by another file track has been seen in Music's log and not tried with the change. A track Music queued in one stream and then starts in another gets a second change, from its decoder report, inside the track.

Seen since the release. **On Dec 25, 2026, at 11:21 AM, the change met its case on the Mac mini with the DAC, and the device had the next track's format before that track began.** That was with 0.10.0, which has the change as it is here, and macOS 27.3.1. A track Music played with its file player, at 44.1 kHz / 16-bit, was followed by a streamed one at 44.1 kHz / 24-bit. The device stopped 0.75 seconds before Music started the next track, and ran again 0.11 seconds later. It did not stop again in the 12 seconds after that, and the write was confirmed. The pause was 293 ms long, and Music was moved to the track's end (`movedToEnd`), so the file player's end and Music's `finish` were within 0.05 seconds of each other. How it sounded was not noted. Still not seen: a change of sample rate at such an end, which keeps the device silent for longer; a track whose two ends lie further apart, where Music is started where it stands; and one file track after another.

The update itself: on Dec 24, 2026, the 0.9.5 download replaced 0.9.4 on that Mac mini and on a MacBook Air, and macOS kept what it had allowed 0.9.4 on both.

## [0.9.4] - 2026-12-23

### Changed

- **The download is signed with a Developer ID and notarized by Apple.** 0.9.4 is the first that is. The downloads up to 0.9.3 were not notarized, and macOS refused their first launch until **Open Anyway** was clicked in System Settings. For this one macOS asks once whether to open an app that was downloaded.
  - **The signature changes with it,** so macOS takes 0.9.4 for a program it has not met. After the update macOS may ask again whether RateCue may control Music, and the access to Music's interface has to be given again for the panel readers, which the next entry is for. Settings are kept, and so is the log helper.
  - The archive is made by `Packaging/notarize-release.sh`. It leaves no archive unless Apple accepted the app, Apple's ticket is stapled to it and Gatekeeper's assessment passes. It was first run against Apple's service on Dec 23, 2026, when Apple accepted a trial build after 27 minutes.
  - The build number goes from 20 to 31. The numbers between were trial builds on the development Mac, and none was given out.

  Seen on Dec 23, 2026, on a MacBook Air with macOS 27.3.1, where a build signed this way replaced 0.9.3: the log helper's feed stayed live and the login item stayed on. macOS's record for RateCue was reset before that install, so it does not show what the update alone does to the access. Not seen: the first launch of the download from Finder.

- **On macOS 27.3, RateCue opens System Settings where its access to Music's interface is given.** macOS 27.3 shows no question when an app asks for Accessibility access, so **Request Access** did nothing there. On macOS 27.3 and later, **Music Evidence → Accessibility Access…** now has **Open System Settings**. It opens **Privacy & Security → System & App Protection Override**, and the alert lists what to do there: remove RateCue if it is listed, add it, select **Choose Apps**, add Music.
  - While **Automatically Read Music Panel** is on and macOS does not let RateCue use Music's interface, the menu has the line `⚠ Panel Reader Has No Access to Music: Give Access…`, which opens the same alert. Before, nothing in the menu said so. An update that changes RateCue's signature, as this one does, can leave RateCue without the access until it is given again.
  - After it has opened System Settings, RateCue looks every two seconds for ten minutes, and shows **RateCue has access to Music's interface** when macOS reports the access. The session log has a line for the opening and a line for the access.
  - Before macOS 27.3 the alert and **Request Access** are as they were.

  Checked by tests: the address, the steps for each macOS, and the menu line's text. On Dec 23, 2026, on a MacBook Air running macOS 27.3.1, the address brought System Settings to **System & App Protection Override**. Not seen: the access given after the button, and the alert that reports it. RateCue cannot give itself this access, and cannot have macOS 27.3 ask for it: [Music panel estimates](DEVELOPER-ENGINEER.md#music-panel-estimates) has what was tried on that day.

### Fixed

- **Switch for the Stream Music Steps Up To did nothing for a track Music begins in a stream that is not lossless.** Music can begin a track in its 256 kbit/s stream with a lossless stream set aside, and step up to that some seconds in. The listener reports that the first track after Music is started usually begins this way. RateCue took a stream as set aside only when the stream Music chose in its place was lossless, so with the option on the device still changed format inside such a track.
  - Seen on Dec 23, 2026, with 0.9.3 on a Mac mini with macOS 27.3.1, on the first track played after a restart of the Mac, with the option on and the device at 44.1 kHz / 16-bit. Music's record of its choice, logged at 4:40:40 PM, shows its `StartupScore` filter removing the 48 kHz and the 192 kHz lossless stream and leaving the 256 kbit/s one. The device began to play 0.9 seconds later. RateCue set it to 48 kHz 0.4 seconds into the track, from the decoder's first report, and to 192 kHz / 24-bit 8.8 seconds into the track, when the decoder reported that stream. The device was silent for 0.7 seconds each time, and the listener heard both.
  - The device is now set for the stream set aside from the track's first decoder report, as it is for a track that begins in a lesser lossless stream. For that track it is one change, 0.4 seconds in, where there were two. Until Music steps up, the stream it plays is converted to the device's rate, as the option's text says.
  - Music took that track through a third stream on the way. It chose the 48 kHz lossless stream 1.1 seconds after its first choice, and the 192 kHz one 1.1 seconds after that, and each of those records sets nothing aside. Until now RateCue dropped what was set aside at the first record of that kind, and here it came 0.15 seconds after the decoder's first report, before that report was weighed. What Music set aside now stands while its later choices for the item are lossless streams no better than that one, and the wait goes on when the decoder reports such a stream. On that track the decoder never did: it went from the first stream to 192 kHz.
  - `stepUpWait` in `menu-status` has no `startsAtBitDepth` for such a track, and `ratecue_get_format` gives it as null. `setAside` in `decoder-status` has no `chosenRateHz` and no `chosenBitDepth` for it, and `parserVersion` is 12.

  - A track counts as one that begins so when Music chose `audio-stereo-256`, `audio-stereo-128` or `audio-HE-stereo-64` for it. Nothing is set aside for a track Music begins in a Dolby Atmos stream, or in one of the `-binaural` and `-downmix` streams made from that mix.

  Tried on Dec 23 on that Mac, with a build of this change running in place of 0.9.3 for ten minutes, as the change stood before the `-binaural` and `-downmix` streams were left out. Two tracks started after Music was reopened each began in the 256 kbit/s stream, and RateCue made a write for the stream set aside at each, at 5:14:18 PM and 5:17:16 PM. The second was the first track of a 192 kHz / 24-bit album, with the device at 44.1 kHz / 16-bit: the device changed once, 0.37 seconds into the track, and was silent for 0.69 seconds. Music's decoder reported 192 kHz / 24-bit 8.4 seconds into the track, and the device did not change again. At the first, the stream set aside had the rate the track began at, 44.1 kHz, and 0.9.3 would have changed the device once there too, so it shows the write and not a change saved.

  Not covered: nobody has said how either start sounded. No write has been made for a track that begins in a lesser lossless stream. The reading of Music's record is checked against the one it logged for that track, which is in the tests as logged, and what the tracker and the wait do with it against the times above. The change that remains, 0.4 seconds into the first track, is the device going from the format it was left at to the track's: RateCue learns the format of a track that starts from a stop when Music's decoder reports it, and by then the device plays.

Seen since the release. On Dec 23, 2026, the 0.9.4 download replaced 0.9.3 on a Mac mini with macOS 27.3.1, and the Accessibility access was kept, although the signature changed. RateCue reported the access as enabled at its first reading, with nothing given again. Music was read from the first second, and the settings were kept. [INSTALL.md](INSTALL.md#updating) lists the updates seen on macOS 27.3.

## [0.9.3] - 2026-12-23

### Added

- **RateCue Remote's helper in the menu.** RateCue Remote is a separate program, not yet released: a helper on the Mac that lets a paired handset on the home network control Music. When that helper's app is installed, the menu has a **RateCue Remote** row. Without it the row is not there, and nothing else in RateCue changes.
  - The row shows whether the helper runs, its version and port, and the paired handsets with which of them are connected. The helper is asked when the row's submenu is opened, and not each time RateCue's menu is: asked for its handsets, the helper looks at Music.
  - **Pair a Handset…** has the helper open a pairing and shows it in a window: the QR code a handset reads with its camera, the six-digit code to type instead, and the check number. The window says when a handset has paired, and when the two minutes have run out. Before 0.9.3 a pairing was opened in Terminal.
  - **Remove Handset** removes a paired handset, after asking. **Stop Helper**, **Start Helper** and **Restart Helper** control the helper's user LaunchAgent with `launchctl`, as Developer Mode does for the StreamWatch services.
  - `remote status`, `remote handsets`, `remote pair`, `remote forget <handset-id>` and `remote control <start|stop|restart>` do the same from the command line.
  - The helper stays a program of its own. RateCue runs the helper's own command and reads its JSON answers, and opens no connection itself. A helper too old to answer in JSON is shown as running or stopped and can be started and stopped, and RateCue asks it nothing else. The session log says that the helper was started or stopped and that a handset was paired or removed, and names no handset.

  Checked by tests, with a stand-in for the helper's command and for `launchctl`, and the QR code by reading it back from the picture. `remote status` and `remote handsets` were run against a helper installed on a Mac mini, which is of the older kind: it was shown as running, and `handsets` was refused in words. [RateCue Remote's helper](DEVELOPER-ENGINEER.md#ratecue-remotes-helper) has how it works.

  Not seen: the row and the pairing window in the running app, and a pairing made through RateCue with a helper that answers in JSON and a handset.

- **For developers: a release that Apple notarizes.** `Packaging/notarize-release.sh` builds the app signed with a Developer ID, sends it to Apple's notary service, staples Apple's ticket to the app, and writes the archive and its checksum as `Packaging/package-release.sh` does. It takes a Developer ID Application certificate with its private key in the Mac's keychain, and a `notarytool` keychain profile. Both are on one Mac and in no repository. No release has been made with it, and the downloads are not notarized yet.
  - With a Developer ID, `Packaging/build-app.sh` asks Apple's timestamp server for a secure timestamp, which Apple requires of what it notarizes. Every other build is signed as before and needs no network.
  - `RATECUE_SIGN_IDENTITY` takes the SHA-1 fingerprint of a certificate as well as an identity's name. The fingerprint tells apart two certificates with one name, as a renewed one and the one before it are.
  - The script prints neither the signer's name nor the team, and writes neither to a file. Both are in the certificate, and so in every signed copy.

  Checked on a Mac with no Developer ID, where the script stops at its first look into the keychain, before the build. Checked there too by seven runs with stand-ins for `security`, `codesign`, `notarytool`, `stapler` and `spctl`: accepted, refused by Apple, refused by Gatekeeper, no identity, two identities, one of two chosen with a profile that does not sign in, and a named identity that is not a Developer ID. A refusal left no archive. An ordinary build on that Mac was signed ad hoc with the hardened runtime, as before.

  Not run: with a Developer ID, and against Apple's service. The words the script looks for in what `notarytool`, `codesign` and `spctl` answer were written down with no answer of theirs to look at.

Seen since the release. On Dec 23, 2026, the 0.9.3 download replaced 0.9.2 on a Mac mini with macOS 27.3, and the Accessibility access was kept. The two share a signature, and Music was paused. RateCue reported the access as enabled at its first reading, with nothing given again. Music was read without a new Automation prompt, and the settings were kept. The system log was read at the time and has what it had on Dec 20: macOS answered no for the entry it made for 0.8.3, which no build since has matched, and yes for its record under `kTCCServiceAccessibilityPerTarget`. No panel read has been seen with 0.9.3. [INSTALL.md](INSTALL.md#updating) lists the updates seen on macOS 27.3, and the [developer guide](DEVELOPER-ENGINEER.md#music-panel-estimates) has what macOS logged.

## [0.9.2] - 2026-12-20

### Fixed

- **With Pause Music While the Device Switches, the end of a track is no longer played after the silence.** RateCue paused Music as soon as it decided to change the device, the **Switch Ahead** time before the track's end, and started it again where it had stopped. So the rest of the track played after the silence, 144 to 183 ms of it over eleven changes on Dec 20, and the next track began a tenth of a second after that. It was heard as a stutter at one change, and heard again when that change was played again. The listener's reading is that it takes two things together: a change of rate or bit depth, and a gapless track, which has sound to its last sample, followed by a track that does not continue it. The records fit that: every one of the eleven changes left its part of the track to play, and between two tracks in one format the device does not change and Music is not paused.
  - Music is now paused a tenth of a second before the track's end, by its own position, wherever **Switch Ahead of Track Change** is set. The change is decided 350 ms before the predicted end, to leave time for that.
  - Once the device reports the new format, Music is moved to the end of the track it holds and started. It ends that track at once and begins the next from its start. What was left of the ending track is not played.
  - Music is moved only when it shows that it holds the ending track near its end, and its log has reported no item starting. A pause that reaches Music in a track's last moments is applied to the next track, and Music is then started where it is, as before.
  - While such a change is under way RateCue asks Music nothing else, so that no other question delays the pause.
  - The session log and `predictedSwitch` in `menu-status` say where Music stopped and what became of the pause: `pauseAimedAtTrackEnd`, `pausedBeforeEndMilliseconds`, and `pauseOutcome`, which is `movedToEnd`, `nextTrackStarted` or `notMoved`.
  - The question asked on turning the option on, the texts of the two menu rows, Help and `RateCue --help` describe the pause as it now is.

  Checked on one change of track played twice, the second time by the listener, from 96 kHz / 24-bit to 44.1 kHz / 16-bit on a Mac mini with a Schiit Eitr 2: Music stopped 83 and 93 ms before the track's end, and the next track began from its start 1.10 and 1.06 s later with under a millisecond of the old track in between. With the stutter it had taken about 1.14 s. [The pause at the track's end](DEVELOPER-ENGINEER.md#midi-setup-switcher) has the records.

  Not covered: any other change of track; a change of bit depth alone; a pause that comes after the track's end, in the app itself, where the tests hold what Music answered when that was made to happen from outside RateCue; and what the DAC does.

Seen since the release. On Dec 21, 2026, the 0.9.2 download replaced 0.9.1 on a Mac mini with macOS 27.3, and the Accessibility access was kept. The two share a signature, and Music was paused. RateCue reported the access as enabled at its first reading, with nothing given again. Music was read without a new Automation prompt, and the settings were kept. The system log was read at the time and gave the two answers it gave on Dec 20. This was written down on Dec 23, from what was read on Dec 21. No panel read has been seen with 0.9.2. [INSTALL.md](INSTALL.md#updating) lists the updates seen on macOS 27.3, and the [developer guide](DEVELOPER-ENGINEER.md#music-panel-estimates) has what macOS logged.

## [0.9.1] - 2026-12-20

### Added

- **Something to read on every row of the menu.** Rest the pointer on a row and it says what the row shows, or what choosing it does. Until now only a few rows did: some of the warnings, the devices, **Keep Alerts Off the Output Device**, **Log Helper…**, and the processor and memory lines. The options under **MIDI Setup Switcher** had nothing, **Switch for the Stream Music Steps Up To** among them.
  - A row that is dimmed keeps its text.
  - **Keep Alerts Off the Output Device**, **Presentation Mode** and **Launch at Login** say what they are for and then how things stand. **Presentation Mode** used to have a text only while it was on.
  - A device under **Select Output Device** says what choosing it does, and still gives its identifier.
  - The texts are in [`MenuToolTips.swift`](Sources/RateCuePlatform/MenuToolTips.swift). A test fails when a menu item is added without one, and the menu's code can no longer add a row without a text.

  Not covered: the new texts have not been seen on screen. The app builds with them and the tests pass.
- **The wait for a stream Music set aside, as values.** With **Switch for the Stream Music Steps Up To** on, RateCue can keep the device at the format of a stream Music has not yet switched to, for up to 45 seconds of a track. In 0.9.0 that is said in words alone: the status line, the session log, and `midiSetupStatus` in `menu-status`. The MCP tool `ratecue_get_format` passes on no free text, so an assistant would read a 48 kHz track on a 96 kHz device with nothing to say it is meant.
  - `menu-status` now gives `stepUpWait` for as long as the wait lasts: `rateHz` and `bitDepth` of the stream the device is set for, and `startsAtRateHz` and `startsAtBitDepth` of the stream the track began in. It is absent at every other time.
  - `upcoming` in `menu-status` gives `setAside`, the better stream Music set aside for the next track, whenever **Up Next** names one.
  - `ratecue_get_format` returns both, and refuses a stream set aside that is no better than the one beside it.
- **`menu-tooltips`**, a command that prints what each row of the menu says when the pointer rests on it, as JSON. A row that starts something comes with the command that does the same. It needs no running app.

  Not covered: `stepUpWait` and `setAside` have not been seen in a snapshot the app wrote, because Music has set no stream aside on the one Mac where the option is on. The tests hold what is written for a wait and for a stream set aside, and what the tool returns and refuses.

### Changed

- **`ratecue_get_app_info` says when macOS refused the last read of Music.** It gave `accessibilityAccess` alone, which is what macOS reports. On macOS 27.3 macOS can report the access as given and still refuse every read of Music's window, while its question about RateCue and Music is unanswered. An assistant would then be told the access is on. The tool now also gives `musicAccessWithheld`, as `app diagnostics` has since 0.8.5. It is null when the running app is older than that and does not say.
- **`RateCue --help` says what every command and option does.** Six options of `config set` had nothing beside them: `--device`, `--local-audio` and `--clear-local-audio`, `--monitor-music`, `--auto-switch`, `--show-rate` and `--show-depth`. So did `developer model add` and `--compare-pcm`. A test now fails when a line of `--help` names a command or an option and does not say what it does.
- The table of menu actions and their commands moved from the tests to [`MenuCommands.swift`](Sources/RateCuePlatform/MenuCommands.swift), where `menu-tooltips` reads it. The test that holds the menu to it is as it was.

Seen since the release. On Dec 20, 2026, the 0.9.1 download replaced 0.9.0 on a Mac mini with macOS 27.3, and the Accessibility access was kept. The two share a signature, and Music was paused. RateCue reported the access as enabled at its first reading, with nothing given again. Music was read without a new Automation prompt, and the settings were kept. The system log was read at the time. macOS answered no for the entry it made for 0.8.3, which no build since has matched, and yes for its record under `kTCCServiceAccessibilityPerTarget`. No panel read has been seen with 0.9.1. [INSTALL.md](INSTALL.md#updating) lists the updates seen on macOS 27.3, and the [developer guide](DEVELOPER-ENGINEER.md#music-panel-estimates) has what macOS logged.

## [0.9.0] - 2026-12-18

### Added

- **Switch for the Stream Music Steps Up To (Beta)**, a new option under **MIDI Setup Switcher**, off by default. Music can start a track in a lesser stream than the best one it lists for the track, and switch to the best one some seconds in. The device then changes format inside the track, which can be heard. With the option on, RateCue sets the device for the best stream when the track starts, so the device does not change when Music steps up.
  - **What RateCue reads.** When Music chooses a stream for an item, it logs the streams on offer, the filters it applied and what each let through. When its `StartupScore` filter removed the stream with the highest bit rate, and that stream is lossless, RateCue takes it as set aside. On Dec 18, 2026, on a Mac mini with macOS 27.3, Music prepared an item while its own estimate of the connection read 8 Mbit/s, and chose the 48 kHz / 24-bit stream over the 96 kHz / 24-bit one. The track began four minutes later in the 48 kHz stream. Music switched it to the 96 kHz stream 5.3 seconds in, having measured 83 Mbit/s, its decoder reported 96 kHz 13.4 seconds in, and the device changed half a second after that.
  - **What it costs.** Until Music steps up, it plays the lesser stream into a device set for the better one, so those seconds are converted to the device's rate. If Music's decoder still reports the lesser stream 45 seconds into the track, RateCue sets the device to that stream's format, which is a change inside the track. The display is not affected: it shows what Music's decoder reports.
  - **Where it shows.** **Up Next** adds `; Music set aside 96 kHz / 24-bit` to an item Music set a better stream aside for, with the option on or off. The status line and the session log say when the device is set for such a stream, when Music stepped up, and when the wait ran out. `decoder-status` gives `setAside` for the item playing and for the one that is next, and `parserVersion` 11.
  - `config set --midi-switch-step-up on|off`, and `midiSwitchStepUp` in `ratecue_get_settings` and `ratecue_set_preference`. Turning it on in the menu asks for a confirmation.

  Not covered: no write for a stream set aside has been made or heard. A build of this source ran with the option on from 11:28 AM that day, on the same Mac. Music chose a stream for 49 tracks before it was paused at 4:32 PM and set none aside, so the option had nothing to act on. The reading of Music's record has been checked against the item above, whose two records are in the tests as logged, and against the 18 records Music logged for audio items between 9:11 and 10:42 that morning: that item's was the only one with a stream set aside. How often Music sets a stream aside and then does not step up is not known. A log helper installed by an earlier version does not ask Music's log for this record, and the option does nothing through it: run `log-helper install` again.

  The download is signed as 0.8.4 and 0.8.5 are, with the `RateCue Local Development` identity, so an update from either leaves the signature as it was.

  Seen since the release. On Dec 18, 2026, 0.9.0 replaced 0.8.5 on that Mac mini in two updates, and the Accessibility access was kept through both. A build of this source replaced the 0.8.5 download at 11:28 AM, and the 0.9.0 download replaced that build at 10:07 PM. All three share a signature. Each time RateCue reported the access as enabled at its first reading, with nothing given again, and it still did at 8:38 AM on Dec 19, when macOS reported the access as allowed. Music was read without a new Automation prompt, and the settings were kept. Music played through the first update: RateCue was off for about a second, found the device already at the track's format and changed nothing. Music was paused for the second. No panel read has been seen with 0.9.0. [INSTALL.md](INSTALL.md#updating) lists the updates seen on macOS 27.3, and the [developer guide](DEVELOPER-ENGINEER.md#music-panel-estimates) has what was read from macOS.
- [How Apple Music behaves](MUSIC-BEHAVIOR.md): what RateCue has seen Music do, in one page, arranged by Music's behavior and not by how RateCue works. Each section gives the observations with their dates and counts, what RateCue does about them, and where the developer guide and the tests have the rest. It ends with what was seen once or never explained, and what was never looked at. Nothing in the app changes.

## [0.8.5] - 2026-12-15

### Fixed

- **RateCue says when macOS has not let it reach Music.** On macOS 27.3, with Music at **Ask First** for RateCue, macOS asks before a panel read: **Allow “RateCue.app” to temporarily control “Music.app”?** Until the question is answered, macOS refuses RateCue's messages to Music and still reports Accessibility access as enabled. 0.8.4 logged each refusal as `Automatic panel read: Music Accessibility attribute AXWindows failed (error -25211)`, and its **Accessibility Access…** said that access was enabled. A listener who missed the question had nothing in RateCue to point to it. Now:
  - The session log and the **Automatic depth** line under **Advanced Diagnostics** say `macOS has not let RateCue reach Music. It may be waiting for your answer to its question about RateCue and Music.`
  - **Music Evidence → Accessibility Access…** says *macOS has not let RateCue reach Music* when the last panel read was refused, with what to do: answer the question with **Allow Until Tomorrow**, or change Music from **Ask First** to **Always** under **System & App Protection Override**. It gives the time of that read. When no read has been refused, it says on macOS 27.3 that macOS may still ask before a panel read.
  - **Read Open Music Lossless Panel…** and `probe-format` say it too, and `probe-format --panel` gives the panel status `accessWithheld`.
  - Copy Diagnostics and `app diagnostics` say `Accessibility access: enabled, but macOS withheld the last panel read from Music`, with the time. `app diagnostics` also has `musicAccessWithheld`, true or false.
- RateCue goes by its last panel read and sends Music nothing more to find out. It learns of your answer at the next panel read, so **Accessibility Access…** can still say that macOS has not let it reach Music for some minutes after you answered. The reader tries again as often as it did.
- Before macOS 27.3, where macOS asks no such question, the same refusal has its own text, with the error and the place in System Settings. No case of it has been seen there.

The download is signed as 0.8.4 is, with the `RateCue Local Development` identity. An update from 0.8.4 leaves the signature as it was, and the access given to 0.8.4 should stand. That has not been seen: no update between two downloads that share a signature has been made on macOS 27.3.

Not covered: none of this text has been seen in the app. On the one Mac where macOS asked the question, Music has been at **Always** for RateCue since, and macOS refuses nothing there. The tests hold the refusal as the reader meets it, and each text. Whether macOS gives the same error after **Not Now**, or on a later day before it asks again, is not known, and the text says *may be waiting* for that reason. `ratecue_get_app_info` gives `accessibilityAccess` as macOS reports it, as before.

Seen since the release. On Dec 15, 2026, 0.8.5 replaced 0.8.4 on that Mac mini, from the download, and the access was kept. It is the first update seen on macOS 27.3 between two downloads that share a signature. RateCue reported the access as enabled ten seconds after it started, with nothing given again, and still did on Dec 18 in the same process. macOS reported the access as allowed, as it had since the Music entry was changed to **Always** an hour before. Music was read without a new Automation prompt, and the settings were kept. Music played through the update: RateCue was off for about a second, found the device already at the track's format and changed nothing. No panel read has been seen with 0.8.5, and none of the new text. [INSTALL.md](INSTALL.md#updating) lists the three updates seen on macOS 27.3, and the [developer guide](DEVELOPER-ENGINEER.md#music-panel-estimates) has what macOS logged.

## [0.8.4] - 2026-12-14

### Changed

- **On macOS 27.3, RateCue names the place where its Accessibility access is given.** macOS 27.3 moved this permission. **System Settings → Privacy & Security → Accessibility** now holds only apps with an Accessibility designation, such as screen readers. RateCue is given access under **Privacy & Security → System & App Protection Override**, for the apps it may control, and it needs Music only. The **Accessibility Access…** alert, the manual panel check and `probe-format` named **Device Control and Data Access** or **Accessibility**, and on macOS 27.3 RateCue is in neither. From macOS 27.3 they now name **System & App Protection Override** and give the steps. On earlier versions the text is as it was.
- The alert said that **Request Access** lets macOS show its permission prompt. It now says that macOS may show nothing, and that the access is then given in System Settings. **Request Access** does what it did: RateCue does not open System Settings.
- [INSTALL.md](INSTALL.md#accessibility-access-on-macos-273) has the steps, and says what an update of RateCue has done to the access.
- **The download carries the `RateCue Local Development` signing identity again**, as the downloads up to 0.7.0 do. 0.8.0 to 0.8.3 were built on a Mac that does not hold it, and each is signed ad hoc with a signature of its own. An update to 0.8.4 from one of those changes the signature once more, and macOS may ask again for Automation and for Accessibility access. The download is still not notarized.

Found on Dec 14, 2026, with 0.8.3 on a Mac mini updated that day from macOS 27.2.1 to 27.3. 0.8.3 had replaced 0.8.2, and macOS did not take the access given to 0.8.2 for it. **Request Access** was chosen twice and macOS showed nothing. The Accessibility list in System Settings was empty. RateCue was removed from **System & App Protection Override** and added again with **Choose Apps** and Music, and RateCue then reported the access as enabled.

Not covered: a panel read has not been seen since, with Music at **Ask First**, and macOS may ask before one. **Request Access** has not been tried on macOS 27.3 on a Mac with no earlier entry for RateCue. The new text has been read in the tests and not yet in the app's own alert. A program built the way the app is built was given `27.3.0` as the macOS version on that Mac, which is what the app chooses the text by. An update between two downloads that carry the same signing identity has not been seen on macOS 27.3.

Seen since the release, and a correction. This entry first said that Accessibility access is given again after an update to 0.8.4 from 0.8.0 to 0.8.3. On Dec 14, 2026, 0.8.4 replaced 0.8.3 on that Mac mini, and the access was kept. It had been given to 0.8.3 under **System & App Protection Override**, with Music as the app to control. RateCue reported it as enabled with nothing removed or added again, and still did a day later. Music was read without a new Automation prompt, and the settings were kept. 0.8.4 then ran as the menu bar app for 23 hours with Music stopped.

On Dec 15 at 3:16 PM Music played. 0.8.4 showed the track's format, confirmed by Music's decoder about 11 seconds in, and set the device from 96 kHz / 24-bit to 44.1 kHz and then to 16-bit. Its first panel read, a second into the track, brought up a question from macOS: **Allow “RateCue.app” to temporarily control “Music.app”?**, with **Not Now** and **Allow Until Tomorrow**. That is what **Ask First** means for the Music entry. The panel reads failed with error -25211 while the question was open, and RateCue said nothing of a question. It was answered with **Allow Until Tomorrow**, and the Music entry was then changed in System Settings, after which macOS reported the access as allowed. At the next track, at 3:22 PM, the panel was read: the session log has `Music's panel reads 96 kHz / 24-bit`. That is the first panel read seen on macOS 27.3. [INSTALL.md](INSTALL.md#accessibility-access-on-macos-273) says what to do with the question.

## [0.8.3] - 2026-12-14

### Fixed

- **A blank reading for a moment, a few seconds into a track.** About five seconds into a track Music prepares the item it plays next, and for that moment it is slow to answer RateCue. A look at Music is seven questions. Music can leave the one for the track's sample rate unanswered and answer the rest: playing, the same track, no rate. RateCue read that as a change in what was playing. The menu showed `— / —` until the next look, the session log had `Unknown Format`, and the confirmed reading came back with the look after. Each of the two looks began the track over as far as RateCue's own bookkeeping goes: the panel read, the search of Music's log and the time the format is counted from. A look that shows the same track as the one before, and has no rate, now keeps the rate Music gave for that track. The session log says so once: `Music left the track's sample rate unanswered in one look; kept the rate it gave before`.
- With **MIDI Setup Switcher** on, the second of those looks gave the switcher a format that had just begun, inside the 2 seconds in which it writes. When the device was already at that format there was nothing to write. This has not been seen with a DAC connected, in either form.

Found on Dec 11, 2026, with 0.8.2 on a MacBook Air with macOS 27.2.1. The session log had `Unknown Format` about five seconds after a track began at 12:39:57 PM and at 1:59:40 PM, each followed in the same second by the reading it had replaced. A third was caught with RateCue's own trace of its looks running. A Dolby Atmos track began at 2:24:39 PM. Music selected the stream of the item it played next at 2:24:44.002. The look begun at 44.112 took 528 ms, where the ones around it took about 110, and came back playing with no rate. The menu showed `— / —` from 44.645 to 44.815, when the next look had the rate again. That is three of the 30 tracks that followed one another without a command in the time the session log and the recorder cover, 12:23 PM to 1:59 PM and 2:08 PM to 2:32 PM. The fix has since met its case in the app, once. On Dec 13, with a build of this change, the session log covers 31 tracks that followed one another without a command, from 9:44 AM to 11:55 AM. At 10:32:56 AM, five seconds after a change of track, it has the line above. It has no `Unknown Format`, and each of the 31 readings agrees with Music's report of the item playing.

Not covered: a skip to a track Music has not prepared can show that track before Music has a rate for it, and there is no earlier look of the same track to keep one from. On two of nine skips at 2:00 PM that day the menu was blank for a moment before the confirmed reading. A look Music leaves the position or the finish out of is also read as it comes.

## [0.8.2] - 2026-12-11

### Changed

- **A track that begins as the one before ends shows its bit depth at once.** With Music running two players, RateCue gives a track that plays on the item Music prepared for it, and it has held that back in two cases, so that a track started by hand is not given another track's item: until Music's own position puts the track 0.75 seconds in, and for as long as Music has made an item it has not yet reported, which may be the track's own. A track Music mixes into the one before is shown seconds in and waits for neither. A track that begins as the one before ends waits for both. Music makes the item it prepares next within about a second of the old one ending, and RateCue then waited for that item's report. Music took 1.0 to 2.9 seconds over that report for 30 of the 32 tracks of one evening, and 4.2 and 5.5 seconds for the other two. RateCue now notes how a track came to be showing. When the track before had played to its end by its own position, to within a quarter of a second, the track followed it in the queue. It is given the item Music had prepared at the first sight of it, and an item Music makes after it began is the one it prepares next.
- A skip, a step back, a track started while another is part-way through, and a track with an item Music made in the three seconds before it began are read as before.
- In the look that first shows a track, Music can still give the position of the one before. The session log had `this one was 198.61 s in` for a track that had just begun. RateCue took that for the track's position and looked for its start more than three minutes back. It now sets that position aside for that one look.
- With **MIDI Setup Switcher** on, the switcher can act on such a track at its start. It writes only within 2 seconds of a format beginning. A format given at the first sight of the track is inside that, and the one logged, given 6.2 seconds on, was not. This has not been tried with a DAC connected.

Found on Dec 10, 2026, with 0.8.1 running from 9:13 PM to 11:38 PM on a MacBook Air with macOS 27.2.1. Thirty-two tracks followed one another without a command. Thirty-one showed their format 79 to 134 ms after RateCue first saw them, 109 in the middle case. The one at 9:56:25 PM showed an amber `≈44.1 kHz / —` for 6.2 seconds: the Dolby Atmos track before it had played out with nothing mixed into it, and Music, slow to get the stream, took 5.5 seconds to report the item it prepared next. Music's records and RateCue's readings for the evening were then replayed through the same code, with a look every 0.42 seconds as the app makes them, five times over for what the session log did not keep: how far into that track Music was, and how soon a record reaches RateCue. The rules of 0.8.1 give that track its format only after Music's report in four of the five, 6.0 to 6.4 seconds on, and the other 31 at the first look. With this change all 32 have it at the first look in all five. It has been run in that replay and in the tests. In the app it has not met its case: such a change of track came once in 32. One track since has followed the very end of another, at 10:14:42 AM on Dec 11, and was read at once, but Music showed that one 1.12 seconds in, which the rules of 0.8.1 read at once too.

What it risks: a track started by hand in the last half second or so of another looks, for one look, like a track that followed its end. It is then shown with the format of the track Music had prepared, when Music gives both the same sample rate, until its own item reports, which after a skip has taken up to a second. If that report comes on the other of Music's two players, the wrong format stays until Music has prepared the item behind it too, which has taken up to 6.7 seconds. With **MIDI Setup Switcher** on, the device would be written from that format too, and the switcher refuses the right one as too late when it comes more than 2 seconds after the track's own item reported.

- **A skip is not held up by Music's own records.** RateCue looks at Music the moment Music logs a skip, and Music takes 0.2 to 0.3 seconds to answer while it changes track. When another record from Music's log arrived in that time, RateCue threw the answer away and asked again, on the reasoning that the answer might describe the moment before. Music logs a skip made in its window twice, and then the start of the new item, so the second answer was often thrown away too, and the format came with the third. An answer that was under way when a record arrived is now kept, and RateCue asks again at once. A look is still thrown away when the audio device, the route or a setting changes under it. Two rules guard what throwing the answer away had guarded: an item Music has just started is recorded as a track's only by a look that began after Music logged the start, and a look Music does not answer hands out no report. Without them, the first build with this change left the last track of a run of 22 skips reading an amber `≈44.1 kHz / —`: Music's report had been given to the track showing a moment before.

Timed on Dec 11, 2026, on the same MacBook Air and before this change: 22 skips made by hand in Music's window, one of them to a track RateCue had no format for. Of the other 21, 14 showed the new format 207 to 360 ms after the skip, ahead of Music's own report of the new item, and 7 took 475 to 677 ms. None showed an amber reading first. RateCue's own trace of its looks at Music, kept for ten of them, has the slow ones: a look begun within 3 ms of the skip, thrown away as Music answered it, and the next one thrown away too, 0.15 to 0.27 seconds each. With the change, a run had five skips made one at a time. Three went to tracks RateCue had a format for and showed it 245, 257 and 259 ms after the skip. Five are few: 14 of the 21 before were as quick. Seven runs of 6 to 50 quick skips or steps back each ended with a confirmed reading.

One of those seven readings was wrong, for a reason that is in 0.8.1 too: see Fixed, below.

For scripts, `decoder-status` now gives `parserVersion` 10: the parser reads one more field of Music's record of an item starting, for the fix below.

### Fixed

- **The wrong format, shown as confirmed, after a run of quick skips.** Music logs every skip, and through a run of them it does not act on each one. After seven skips in 1.8 seconds it started an item it had selected before the last two, a 16-bit one, and played it. RateCue holds that an item Music made before a skip is not what plays after it, so it set that item aside and took the next item Music made, the 24-bit one it prepared behind, for the track's. It showed `44.1 kHz / 24-bit` in green for 12 seconds, until the listener stepped back and Music started the 16-bit item over. Music's record of an item starting says whether the item is to play (`desiredRate is 1.000000`) or is only being prepared (`0.000000`). RateCue now reads that: the item Music has last started to play since a skip is the track's, whenever Music made it.

Found on Dec 11, 2026, in one of seven runs of quick skips made to press the app, and checked against Music's records of that run, which are now a test. It was not made to happen again. A skip Music logs after it has started the item, and does not act on, is not covered: nothing in Music's records tells that item from one it is letting go of.

## [0.8.1] - 2026-12-10

### Changed

- **The bit depth of a track you start shows sooner.** Music logs the start of a track in several records within a few hundredths of a second, and then the same for the track it prepares behind it. RateCue asks Music what is playing when a record arrives, and until now every one of those records made it throw away the answer it was waiting for and ask again, two or three times over. Now only the first record of a start does. The rest leave the answer alone, and the records of the track Music holds ready, which starts nothing, are not acted on at all.
- **A track reached by a skip no longer waits to be answered.** 0.8.0 holds back an item that first reports more than 0.75 seconds into a track until the other of Music's players reports, so that the item Music prepares next is not taken for the track. Music counts a track's position from the skip and can take most of a second to start the item, so the track's own item was sometimes held back the same way. The first item Music makes after the command that began a track is now taken as that track's when it reports.
- **A skip to the next track has its bit depth sooner.** Music prepares the next track a few seconds into the one playing, and its decoder reports that track then. A skip to it makes Music start the track afresh: Music shows it at once, and reports it again about half a second after the skip, up to a full second. Until that second report RateCue showed an amber `≈44.1 kHz / —`. It now gives the track the report Music already made for it, as soon as Music selects the same stream for the fresh start, which is about 0.3 seconds before the second report and can be 0.8. When Music selects another stream, RateCue waits for the report as before. A skip made before Music has prepared anything for the track it goes to also waits: the second of two quick skips, or a skip in a track's first seconds. This is for Music running two players, as on the Mac it was timed on. With one player Music reports nothing ahead, and nothing changes.
- **The track playing when RateCue starts.** When that track had played on from one that had itself played on, RateCue had nothing to tell it which of Music's two items was playing, and showed an amber estimate until the next track. The item Music prepares a few seconds into a track now settles it: the track gets its format at launch, or within those few seconds. RateCue looks for that item up to 45 seconds into the track by Music's own position. Music mixes a track into the one before and shows it late: one was 13 seconds in when Music showed it, and its next item was reported 20.4 seconds in. With a limit of 12 seconds, a launch at 8:42 PM found no format until the next track. And a track that has reported again since Music prepared the next one, because it was paused and resumed or Music changed its stream, is still given its format: that later report was taken for a sign that the track had been started by hand.
- **Less work for each reading.** RateCue worked out the decoder evidence for the track showing several times in every pass, for the display, the status line, the switcher and the status file. It now does so once. A report of the track Music holds ready no longer brings two seconds of 0.04-second passes. With Music playing on a MacBook Air, RateCue used 2.5% to 3.0% of one core over a minute where 0.8.0 used 3.5% to 4.4%, which is back at the 3% the specification allows.
- **The log helper's file is read from its end.** A read looked at every record in the file, which holds up to a day, to find the last minute. Reading back from the end and stopping at the first record that is too old took 11 ms where it took 176 ms, for a 4.6 MB file.

Timed on a MacBook Air with macOS 27.2.1 on Dec 10, 2026. With 0.8.0, five tracks reached by a skip showed their bit depth 116, 381, 385, 498 and 820 ms after RateCue first saw them. A sixth, with the first of these changes and not the second, took 1051 ms, which is how the second was found. With both, two skips showed it 115 and 117 ms after: with the track, and with no amber reading first. Twenty more showed that two were too few: eleven took 112 to 119 ms, and nine took 139 to 685 ms behind an amber reading, because Music had shown the track before reporting it. The third change is for those. A track that played on showed its depth 95 to 118 ms after RateCue first saw it, before and after.

The third change was held against Music's log for the evening, 4:49 PM to 8:19 PM. Music logged 132 skips and steps back that led it to start a track afresh. For 64 of them it had reported the track before, and 63 times the new report gave the same format. The one that differed had been prepared as a lossy stream and was then selected and played lossless, which is the case RateCue waits for. For 64 Music had reported nothing for the track yet, and four were skipped past before they reported. Those records were then put through RateCue's own reading of them: 63 tracks, all reached by a skip, had their format 0.19 to 0.76 seconds before Music's new report, 0.30 in the middle case, and each was the format that report then gave.

- The session log has a line for each change of track that says how RateCue came to see it: `Track change seen: the track before had 2.08 s left; this one was 2.47 s in; 0.43 s since the last look.` That one is of a track that played on. Music showed it 2.5 seconds after it began to sound, while the one before was still ending, and another 6.8 seconds after. RateCue cannot show such a track sooner than Music does.

## [0.8.0] - 2026-12-10

### Added

- **Log helper**, for an account that is not an administrator. macOS lets only an administrator account read the system log, where Music writes the records RateCue confirms a format from, so from a standard account every reading was an amber estimate. The helper is a system service, `org.ratecue.logfeed`, that runs Apple's `log` tool with RateCue's own filter for Music and keeps the matching records in `/Library/Application Support/RateCue/decoder-feed.ndjson`. RateCue follows that file in place of the log, and readings turn green as they do for an administrator. The account stays a standard one.
- It is off until you install it. The menu line **⚠ Formats Stay Estimates: This Account Is Not an Administrator…** now opens the choice between the helper and an administrator account, and **Music Evidence → Log Helper…** shows whether the helper is installed and installs or removes it. macOS asks for an administrator's name and password in its own dialog. RateCue is not given them.
- What the helper is, for anyone deciding whether to install it. The service runs as root and takes no input: nothing RateCue or any account does changes what it runs. Its whole program is in the one property list in `/Library/LaunchDaemons`, and `RateCue log-helper script install` prints exactly what the installation runs. The records say when Music started, buffered and skipped a track and in what format, and hold no title. Any account on the Mac can read the file, only root can change it, a record is kept for 12 to 24 hours, and the two files together stay near 16 MB at most. RateCue reads the file only when root owns it and nobody else can write it.
- For scripts: `log-helper [status|install|remove]` and `log-helper script <install|remove>` on the command line. `install` and `remove` ask macOS for the administrator, or run as they are under `sudo` from an administrator account. **Copy Diagnostics** has a **Log helper** line, and its **Decoder feed** line ends `through the log helper` when that is where the records come from.
- RateCue notices when the helper's service stops. The helper's file is there whether or not anything is writing it, so a stopped service would otherwise look like a live feed that happens to be quiet. While RateCue reads through the helper it checks that the service is still the process it was. When it is not, the menu has the line **⚠ The Log Helper Is Not Running…**, which opens **Log Helper…** with **Install Log Helper Again…** to start it, the session log says so, and the **Decoder feed** and **Log helper** lines of **Copy Diagnostics** say so. When the service runs again, RateCue starts following the file afresh, because what Music logged in between is not in it. For scripts and assistants: `logHelper` in `menu-status` and in the MCP tool `ratecue_get_format` is `running` or `notRunning` while RateCue reads through the helper, and absent, or null in the tool, otherwise. Looking costs one signal that sends nothing; launchd is asked only when that process is gone, and then every 15 seconds until the service runs.
- An administrator account does not use the helper: it reads the system log itself, as before, whether or not the helper is installed.
- **Dolby Atmos is named.** A track Music plays as its Dolby Atmos mix now reads `48 kHz / Dolby Atmos` where it read `48 kHz / lossy`. Dolby Atmos is a separate, lossy stream of the track, and Music plays it in place of the lossless stereo stream when its own Dolby Atmos setting allows, so a track you expected to be lossless can have a sample rate and no bit depth. The name is in green when two of Music's records agree on it, the label of the stream Music selected and the codec in its decoder's report, and in amber with `≈` when only the report was read. When the two name different lossy streams the display stays `lossy`, and **Copy Diagnostics** says which record said what.
- While such a track plays, the menu has the line **Music Is Playing the Dolby Atmos Mix, Not Lossless…**. It opens a note on what that means and on the setting in Music that decides it. RateCue does not change Music's settings.
- **Up Next** names a Dolby Atmos track: `≈Dolby Atmos (queued)`, then `Dolby Atmos (buffered)`. It gives no rate, because Music's label for the stream has none. Until now such a track was left out of **Up Next**, and a lossless track queued before it could be shown in its place.
- A Dolby Atmos track never shows a bit depth. With **MIDI Setup Switcher** on, RateCue sets the device's sample rate for it when the track starts and leaves the device's bit depth alone, as it does for any lossy stream. It does not switch ahead of the track change for one.
- For scripts and assistants: `displayDolbyAtmos` and `upcomingDolbyAtmos` in `menu-status`, and `dolbyAtmos` and `upcomingDolbyAtmos` in the MCP tool `ratecue_get_format`. `displayLossy` and `lossy` stay true for a Dolby Atmos track, so a script that reads only those behaves as before. `decoder-status` has `dolbyAtmos` in `latestReport`, and `upcomingDolbyAtmos`.

Dolby Atmos is recognized from the records Music logged for three tracks on Dec 10, 2026, on a MacBook Air with macOS 27.2.1 playing through its own speakers. A Dolby Atmos track read `48 kHz / Dolby Atmos` in green in the running app that evening. Headphones, AirPods and a downloaded Dolby Atmos track have not been tried. If Music reports such a track differently there, it reads `lossy` as before.

The log helper was installed once, on Dec 10, 2026, from the menu of a standard account on a MacBook Air with macOS 27.2.1. The service ran as root, the file was root's and readable, RateCue began to follow it as the installation ended, and a track queued after that read `44.1 kHz / 16-bit`, confirmed by Music's decoder. A record that arrived alone was in the file 1.3 to 4.9 ms after Music logged it. Records that arrived dozens at a time, which Music logs for the animated artwork in its window, took up to 125 ms. Not tried: a restart of the Mac, the file being moved aside after 12 hours on a running service, and the removal.

### Fixed

- **Tracks that play on from the one before are confirmed when Music runs two players.** On some Macs Music keeps the next track ready on a second player and logs its decoder report then, a few seconds into the track before, and logs nothing when the track is heard. RateCue ties a report to a track by its time, so such a track found no report and stayed an amber estimate such as `≈44.1 kHz / —`, however long it played. Only a track you started yourself turned green. RateCue now reads which player each report is from, and gives a track that begins with no report the item Music prepared for it. Timed on four such tracks, that was 95 to 118 ms after RateCue first saw the track, and it looks about every 0.4 seconds. **Copy Diagnostics** says so: `decoder 44100 Hz / 24-bit at 5:55:40 PM, when Music prepared the item ahead of this track`.
- A track you start, resume or start over while Music has the next one prepared. Both items report within a moment of each other, the one playing first. RateCue took the two for rivals and, when their formats differed, showed neither: a Dolby Atmos track followed by a lossless one read `≈48 kHz / —`. The first of the two is now the track's, and the other is the item prepared behind it. An item Music has replaced on its own player is no longer weighed at all, so a track reached by several skips in a row is not given one of the items skipped past. Nor is an item that reported before Music's latest skip or step back, or one Music made before a command that took it to another track: Music can show the track gone to half a second before that track's own item reports, and can report the item it is leaving a moment after the command. And an item that first reports once a track is under way, with no report from the other player after it, is the one Music prepared next and is not taken for the track.
- **Up Next** with two players. The prepared item had already reported, so RateCue took it for an item that was playing and showed nothing as next. It is now shown as `44.1 kHz / 24-bit (buffered)`, with the format its decoder reported.
- With **MIDI Setup Switcher** on, a track that plays on from the one before now has a decoder report tied to it, which the switcher can act on. Until now none was. Whether the device is then set depends on Music. The switcher writes only within 2 seconds of a format beginning, and Music showed the two such tracks that were timed 2.5 and 6.8 seconds after they began to sound, while the track before was still ending. For both, the write would have been refused as too late. **Switch Ahead of Track Change** is not used for a prepared item: its write is settled by the item's first decoder report, and that came long before. This has not been tried with a DAC connected.
- When RateCue starts, its first read of Music's log goes back 15 minutes, where it went back 30 seconds, so that it knows the items on both of Music's players. The track playing at that moment can still be an amber estimate when it played on from the one before.
- RateCue now says when it cannot confirm a format because the account is not an administrator. macOS lets only an administrator account read the system log, and that log is where RateCue reads Music's decoder reports. From a standard account every track stayed an amber estimate such as `≈44.1 kHz / —`, the read of Music's log said only that it had "failed or timed out", and the decoder feed said "The log stream ended." and tried again without end. The menu now has the line **⚠ Formats Stay Estimates: This Account Is Not an Administrator…** while that is the cause, and **Advanced Diagnostics**, **Copy Diagnostics**, the session log and `logEvidenceStatus` in `menu-status` give the same reason. For any other refusal they give what the `log` tool said. From a standard account the readings are still estimates until the log helper, above, is installed. Seen on a MacBook Air with macOS 27.2.1 and 0.7.0.

The two-player rules apply only when Music's records name two players. With one player a report is tied to its track as before. The records are those of one MacBook Air with macOS 27.2.1 on Dec 10, 2026: 92 decoder reports in 73 minutes, among them 24 tracks started by hand with the next track's item reporting behind them, and 9 tracks that played on. That evening, with the change in place, a track that played on turned green within about two seconds of Music showing it. Which of Music's settings makes it use two players is not known.

## [0.7.0] - 2026-12-08

### Added

- RateCue keeps the stream labels it has read and reads them back when it is restarted. A track that was in Music's queue before the restart now turns green as soon as Music reports it again: at once for a track that has played straight through, and otherwise when you resume it or start it over. Until now such a track stayed an amber estimate until it ended, however often it was resumed or started over, and the track after it was often amber too. Music logs a stream's label once, before the track plays, and RateCue held the labels only while it ran. The rule for green has not changed: Music's decoder report must agree with the label, and the report must be one the running app reads. No report is kept.
- **Up Next** after a restart. When RateCue was away for 15 minutes or less, it reads Music's log for that time, and the labels it kept then say what is next as well. After a longer time away they do not, and **Up Next** appears when Music next names a format, as before.
- The labels are in `~/Library/Application Support/RateCue/stream-labels.json`. For up to 48 queue items it holds Music's own tag for the item, the formats Music named and their times, and when the item began to play. It holds nothing that identifies a track. It is read back only for the same run of Music and is removed otherwise.
- **Copy Diagnostics** has a **Kept stream labels** line, and its **Decoder evidence** line says when the label behind a confirmed format was kept by an earlier run.
- For scripts and assistants, the same as values in `menu-status` and in the MCP tool `ratecue_get_format`. `labelFromEarlierRun` is true when the confirmed format on display rests on a kept label. `keptStreamLabels` gives how many items rest on one and whether the labels also say what is next (`awaitingLog`, `reportAndNext` or `reportOnly`), and is absent when there is none.
- `switchesDevice` in `menu-status` and in `ratecue_get_format`: whether RateCue is set to change the device's format itself. The warnings about Music's volume and about another rate switcher are shown only then, so a script can tell whether either is on display without reading `menuTitle`.

The first time RateCue runs, and for a track Music queued while RateCue was not running, the reading is an amber estimate as before.

### Changed

- The six menu options that were marked **(Experimental)** are now marked **(Beta)**: **MIDI Setup Switcher**, **Switch Ahead of Track Change**, **Pause Music While the Device Switches**, **Automatically Read Music Panel**, **Copy First-Track Trace** and **Developer Mode**. The prompts that turn on the switcher and the panel reader, the command line's help and the documents say **beta** for the same options. How they work has not changed, and each is still off until you turn it on. The MCP adapter is still called experimental.
- The warnings about Music's digital volume and about LosslessSwitcher are now shown only while RateCue is set to change the device: with **MIDI Setup Switcher** on, or **Auto Switch Sample Rate** in a build that offers it. Otherwise RateCue only shows the track's format, and neither is a fault in that: the format is still the track's whatever Music's volume, and another switcher has nothing of RateCue's to undo. In 0.6.0 a volume below full scale put the `⚠` in the menu bar and a line in the menu whatever RateCue was set to do. Since 0.4.0 the **⚠ LosslessSwitcher Is Running…** line was in the menu whenever LosslessSwitcher ran; its mark in the menu bar already depended on RateCue's switching. Turn switching on and a warning that applies is shown, and the prompt for **MIDI Setup Switcher** still names LosslessSwitcher when it is running.
- For scripts: `menuTitle` in `menu-status` no longer begins with `⚠` for a reduced volume while RateCue's switching is off. `musicVolume` and `otherRateSwitchers` are reported as before in `menu-status`, in the MCP tool `ratecue_get_format` and in **Copy Diagnostics**, and the session log still has its lines for both.

### Fixed

- **MIDI Setup Switcher (Beta)** writing the device twice at the start of a track whose stream is mislabelled. Music's decoder reported 32-bit for a stream labelled 16-bit. RateCue set the device to 32-bit from the report and, two seconds later, to 16-bit from Music's Lossless panel, which shows the label. The menu went on reading `≈44.1 kHz / 32-bit`. A panel reading that disagrees with the decoder's report for the track no longer moves the device, and the session log says so. A panel reading still sets the device for a track the decoder has not reported. It needed **Automatically Read Music Panel (Beta)** on, or the panel read by hand in the track's first four seconds.
- The `⚠` standing in the menu bar while LosslessSwitcher ran, with **MIDI Setup Switcher** off. Auto Switch counted as RateCue's switching whenever its setting was on. This preview does not offer Auto Switch: no output is qualified for it, the menu has no item for it and it never changes the device. A Mac on which an earlier build had left the setting on therefore showed the warning with nothing in the menu to turn off. Auto Switch now counts only in a build that offers it. Since 0.4.0.

## [0.6.0] - 2026-12-06

### Added

- A catalog track that reaches your Mac as an AAC file, and not as a stream, now reads `≈44.1 kHz / lossy` in amber where it read `— / —`. Music gives no sample rate for such a track and its streaming player logs nothing, so RateCue had no format for it. Music's file player writes a record of its own when it starts the track, and the audio queue Music builds for the track names the rate. RateCue reads both and shows them as an estimate, **Music's file player report, unverified**. MIDI Setup Switcher does not act on it. The [developer document](DEVELOPER-ENGINEER.md#a-catalog-track-music-plays-as-a-file) has the records, how they are joined, and what has and has not been checked.
- `filePlayer` as a `certaintyLevel` in `menu-status` and as `certainty` in the MCP tool `ratecue_get_format`. `filePlayerCodec` in `menu-status`: Music's code for the codec, such as `paac`. `latestFilePlayerReport` in `decoder-status`. **Copy Diagnostics** has a **File player** line.
- A warning while Music's digital volume is below full scale. Music has a volume control of its own, and it is a digital one: below 100% it makes every sample smaller before the audio reaches the device. The rate and bit depth still match, and the device is no longer sent the samples Music decoded. The menu bar shows the warning mark `⚠`, the menu shows **⚠ Music's Digital Volume Is at 70%…**, and the session log notes when the volume goes below full scale and when it returns. Resting the pointer on the menu line says why full scale matters to the sound, and choosing the line says it at more length, with what to do. The format keeps its color. RateCue reads Music's volume every two seconds and never changes it. That the samples change below full scale has not been measured with a capture.
- `musicVolume` in `menu-status`, in `status` and in the MCP tool `ratecue_get_format`: Music's own volume, 0 to 100. **Copy Diagnostics** has a **Music digital volume** line.

### Changed

- The warning mark `⚠` now leads the menu bar item, to the left of RateCue's mark, whatever the warning is. Since 0.4.0, which added the mark, it stood between the mark and the format. `menuTitle` in `menu-status` is as it was: it gives the `⚠` first.

### Fixed

- **Automatically Read Music Panel (Experimental)** trying, up to once a minute for the length of the track, to read a Lossless panel for a catalog track Music plays as a lossy file. Such a track has no Lossless panel. RateCue now sends no read for it, and **Automatic depth** under **Advanced Diagnostics** says so: `Not read: Music plays this track as a lossy file (paac), which has no Lossless panel.`
- The prompt that turns on **Automatically Read Music Panel (Experimental)** said that a panel reading "never authorizes a DAC rate change". That was not so while **MIDI Setup Switcher** is on: the switcher can act on a reading that arrives within four seconds of a track's start, as it can on one from **Read Fresh Music Lossless Panel…**. The prompt now says so. What RateCue does is not changed.
- `RateCue --help` showed four `config set` options at the left margin, outside the indented list of the others: `--auto-read-panel`, `--camera-verification`, `--relay-verification` and `--developer-mode`. They are in the list now.

## [0.5.0] - 2026-12-06

### Added

- **Keep Alerts Off the Output Device** (on by default). When macOS plays its alerts and sound effects through the device chosen under **Select Output Device**, and that device is not the Mac's built-in output, RateCue sends them to the built-in output. This changes one macOS setting, the one Audio MIDI Setup shows as **Play Alerts and Sound Effects Through This Device**. Where Music plays is not changed. RateCue does not put alerts back when the option is turned off, another device is chosen or RateCue quits. Also `config set --keep-alerts-off-output on|off`.
- `alertsOnOutputDevice` in `menu-status` and in the MCP tool `ratecue_get_format`: whether macOS plays alerts and sound effects through the chosen device. `devices` marks the built-in output (`builtIn`) and the device that plays alerts (`playsAlerts`).

### Changed

- **RateCue has a new identifier, `org.ratecue.RateCue`.** It replaces `org.damon.BitStreamManager`, the last place the project's earlier names reached your Mac. macOS treats an app with a new identifier as a new app, so after this update it asks again for what you allowed before. Your settings are copied over the first time this version runs. What you do yourself, once:
  - **Allow RateCue to control Music** when macOS asks. Until you do, no format appears.
  - **Turn Accessibility on for RateCue again** if you use **Automatically Read Music Panel**: **Music Evidence → Accessibility Access…** in the RateCue menu.
  - **Turn Launch at Login on again** if you use it.
  - If you saved a model key in Developer Mode, macOS may ask once whether RateCue may use it.

  [INSTALL.md](INSTALL.md#updating-to-050-from-an-earlier-version) has the steps, and the two commands that remove what the earlier version leaves behind. Do not run an earlier version and this one at the same time.
- For scripts and developers: the request notification is now `org.ratecue.RateCue.appRequest`, and a `menu-status` snapshot is trusted only from a running app with the new identifier. The command line and the MCP helper inside the app bundle changed with it. A script that names the app by `org.damon.BitStreamManager`, for example with `open -b`, `defaults` or `tccutil`, has to use the new identifier.
- For developers: the package, its targets and folders, and the types that carried the project's earlier name now carry RateCue. That is `Sources/RateCue`, `Sources/RateCuePlatform`, `Sources/RateCuePolicy` and `Tests/RateCueTests`, the types `RateCueApp`, `RateCueCLI` and `RateCueSettings`, `Packaging/RateCue.entitlements`, and the Info.plist keys `RateCueSensorProfiles` and `RateCueQualifiedLocalOutputs`. Nothing changes for a listener. The bundle identifier is a separate change, the first item in this list.
- `RATECUE_SIGN_IDENTITY` replaces `DAMON_SIGN_IDENTITY` for `Packaging/build-app.sh`. The earlier variable is still read, with a warning, and is to be removed after one release.
- For developers: `RateCueApp`, which was almost all of the 3,200 lines of `Sources/RateCue/main.swift`, is now written in ten files. `main.swift` keeps its state, start-up and the refresh loop, and is 1,000 lines. The rest is in nine `RateCueApp+….swift` files, one concern each. The code was moved, not changed.
- The files of a new qualification kit are named `RateCue-<rate>Hz-<depth>bit`. A kit made by an earlier build still serves `test-fixture` and `test-switch`.

### Fixed

- The MCP server told a client it was version 1.0.0 whatever the app's version, so a client could not tell which RateCue it was talking to. It now reports the app's version, the one `RateCue --version` and `ratecue_get_app_info` give.
- The MCP preference tool accepted `developerMode`, so a client that had been given the control tools could turn Developer Mode on for itself and then reach the StreamWatch tools. It no longer accepts that name. Developer Mode is turned on from the menu, or with `RateCue config set --developer-mode on`, by the person at the Mac.
- The two messages `Packaging/build-app.sh` prints about the signing identity ran on into the next line of output. They now end with a line break.

## [0.4.1] - 2026-12-05

### Changed

- **Switch Ahead of Track Change** now also acts on a skip or a step back that reaches Music from outside its window, such as one made in the iTunes Remote app on iOS. Music's window logs only the commands made in it, and that was the record RateCue read. Music's player logs every one, and RateCue now reads that record as well. In 0.4.0 the device changed half a second or more into a track skipped to from the Remote app, which was heard as a stutter where the format changed. A command made in the window is logged twice and still counts once. Over three runs on a DAC, 34 of 42 commands from the Remote app that changed the format were prepared ahead. Six of the other eight showed the faults described under Fixed. Two are limits that remain: a second step back made while the device is being set for the first, and a skip to a track that Music began a tenth of a second after the command.
- The session log and `predictedSwitch` in `menu-status` say when a command came from outside Music's window: `commandOrigin` is `window` or `elsewhere`. Music's log names no sender, so RateCue cannot say which remote control it was.

### Fixed

- A skip forward made after going back a track could change the device late, or to the wrong format first. After a step back Music has two tracks queued, the one you left and the one after it, and logs them in either order. RateCue took the one logged later for the next track, which was right only some of the time. It now takes the one Music has just queued anew. The same rule served skips made in Music's window and the **Up Next** line. Replayed from the records of the five skips on which it was heard. On the next run no skip forward changed the device late, though Music did not then log its two tracks in the order that had failed.
- A track that needed no change of device when RateCue considered it on one skip was passed over on a later skip to it.
- The second of two steps back made within a second changed the device late. The track the first step led to starts after the second command, and RateCue took that start for the second command carried out. Music's player logs a step back only when it goes to the track before, so RateCue now follows such a command until Music selects that track. Replayed from the records of the one time it happened. Two quick steps back came again on the next run, with the first leading to a track of another format. RateCue makes no second early change while the first stands, so the device again changed after the track began. Music plays the second track about a third of a second after choosing it and the device takes about half a second, so the second of two quick steps back can still change the device within the track's first second.

## [0.4.0] - 2026-12-05

### Added

- **Check for Updates…** in the menu. RateCue asks GitHub for its published releases and says whether there is one newer than the version you have. If there is, it offers to open that release's page. It downloads and installs nothing. Also `check-for-updates` on the command line, with JSON output.
- **Check for Updates Automatically** (off by default). Once a day RateCue makes the same check and adds a line to its menu when a newer release is out. Turning it on asks first and says what the request shows GitHub: your network address and the version of RateCue, and nothing about you or what you play. Also `config set --automatic-update-check`.

- **Presentation Mode** (off by default). While Music is playing, RateCue keeps the display awake, so the screen saver does not start and the Mac does not lock its screen on its own. It lets go a minute after Music stops or is paused. It needs **Monitor Apple Music**. Also `config set --presentation-mode`, and `displayKeptAwake` in `menu-status`.
- A warning when LosslessSwitcher is running. It changes the device's sample rate too, and with RateCue's switching on as well, each can undo the other's change. The menu shows **⚠ LosslessSwitcher Is Running…**, which explains what to do, the menu bar shows the warning mark while RateCue's own switching is on, and the session log notes when LosslessSwitcher starts and quits. RateCue does not quit it. `menu-status` carries `otherRateSwitchers`.
- **Processor** and **Memory** lines in **Advanced Diagnostics**: what RateCue itself is using, for the app and for the processes it starts (the `log` reader of Music's decoder records). Processor use is a percentage of one core over the last minute, with the average since launch. Memory is the figure Activity Monitor shows. Also in **Copy Diagnostics**, and as `resourceUse` in `menu-status`.

- Commands for the three menu functions that had none: `developer model check` (**Check Model Endpoint**; exits 0 only when the endpoint is ready), `developer report [--open]` (**Open StreamWatch Report**) and `developer model edit <name>` (**Edit Model…**). `--help` now lists itself.
- MCP tools, so that an assistant can read what the menu shows. `ratecue_get_format` gives the format on display, its certainty and whether it is confirmed or an estimate, the next track's format and the device's. `ratecue_get_app_info` gives the version, a newer release the app has found, Launch at Login and Accessibility access. `ratecue_get_settings` now has every on/off option and the Switch Ahead lead. With control allowed, `ratecue_set_preference` also sets **Match Bit Depth** and **Pause Music While the Device Switches**, and two tools are new: `ratecue_set_switch_ahead` and `ratecue_set_launch_at_login`. Presentation Mode and the automatic update check stay with a person, because turning them on needs a confirmation.
- `availableUpdateVersion` in `menu-status`: the newer release a check for updates found.
- A test that fails when a menu item is added without a command for it.

### Changed

- The menu bar item now carries RateCue's mark, the waveform and target ring from the app icon, in front of the format. The mark is in the icon's colors while **Monitor Apple Music** is on; the colors never change, and green and amber still belong to the format alone. When there is no format to show, it reads `RateCue` beside the mark where it read `— / —`: with **Monitor Apple Music** off, with Music closed, paused or stopped, and with both fields hidden. While **Monitor Apple Music** is off the item is dimmed and the mark has no color. `— / —` now appears only while a track plays and RateCue has no format for it. `menuTitle` in `menu-status` reads `RateCue` in those states.
- **Check Model Endpoint** and **Refresh Status** in Developer Mode now show what they found. Both used to refresh the rows of a menu that had already closed, so choosing them showed nothing. The check now ends with an alert: the endpoint is ready, did not answer, refused the key, or does not offer the model. Choosing the model already in use does the same.
- Starting, stopping or restarting a StreamWatch service, and restarting or stopping the first-track capture, leave a line in the session log.
- When Music's decoder and the label of the stream it selected disagree, RateCue shows the best information as an amber estimate. A report at a depth the bit-depth model does not weigh, such as 32-bit, or of a rendition that is not lossless, is now shown from the report: `≈44.1 kHz / 32-bit`, **Music's decoder report, unconfirmed** (`decoderReported` in `menu-status`). Before, the depth was left out and the menu read `≈44.1 kHz / —`. The decoder evidence line now says what the label says. Nothing that was amber turns green.
- A track that is not a stream, such as an AAC file you uploaded or bought, now reads `≈44.1 kHz / lossy` in amber where it read `≈44.1 kHz / —`. Music logs no decoder report for such a track, so RateCue reads Music's description of the file once and shows a lossy codec as an estimate, **Music's track rate and file kind, unverified**. It ranks below every other kind of evidence, and the device is not switched on it. `menu-status` carries the description as `trackKind`, and `probe-format` prints it for any playing track.
- RateCue now uses the network outside Developer Mode, for the update check and for nothing else, and only when you choose **Check for Updates…** or have turned the automatic check on. The specification's rule against shipping an updater command is replaced by one that allows a check and forbids downloading or installing.

## [0.3.0] - 2026-12-04

The device now changes format before the next track starts, not after, when **Switch Ahead of Track Change** is on: at a natural track change, on a skip and on going back. All of it was measured on one interface, a Schiit Eitr 2, in one day's listening.

### Added

- Timing for **Switch Ahead of Track Change**. Each predicted write records the lead setting and, in milliseconds after the decision to write, the predicted boundary, the start and return of the write, the readback and the next track's decoder report. `menu-status` carries the last one as `predictedSwitch`, and it appears in the session log and in **Copy Diagnostics**.
- **Pause Music While the Device Switches** (experimental, off by default), under **Switch Ahead of Track Change**. Music is paused just before the early write and started again when the device reports the new format, so nothing plays, and nothing is skipped, while the device changes. Also `config set --midi-switch-pause`.
- **Switch Ahead of Track Change** also acts on a skip. Music logs that it was told to skip about 200 ms before the next track starts, and RateCue then writes the format Music queued for that track at once. Without this the device changed half a second or more into the track skipped to. Music answers nothing between the skip and the start of the next track, so this write neither pauses Music nor asks it anything. Going back, or choosing another track, is still followed after the track begins. A first form of this write, which paused Music, cut into the new track on the Eitr 2. In the form described here the write went out 8 to 24 ms after the decision on seven skips there, and the next track's decoder report confirmed each.
- **Switch Ahead of Track Change** also acts when you go back to the previous track. Music logs the format it selects for that track about 300 ms before the track starts, and RateCue writes it then. Going back to the start of the current track changes nothing. On two steps back on the Eitr 2, Core Audio changed the device about 80 ms before the track began to buffer.

### Changed

- **Switch Ahead of Track Change** acts on a next track whose buffering Music logs without naming the variant. Music does that for a track it queued again after you went back. RateCue did not count such a track as buffered, so the device changed after the track began. The variant Music chose when it queued the track now stands in.
- A skip made after going back is acted on. After you go back, Music queues the next two tracks at once and nothing more when the first of them starts, so RateCue did not take the second for the next track.
- A change of format inside a track is followed whether or not Music's track rate shows it. After a restart of the Mac, Music began two tracks on a lower-quality stream and moved to 192 kHz and 96 kHz a few seconds in, while its track rate stayed at 48 kHz. RateCue showed an amber estimate and left the device at 48 kHz. Music's track rate is now required when an item is first confirmed for a track; a later change inside that item is confirmed by the variant Music switched it to.
- **Switch Ahead of Track Change** now makes its write when the lead says. The decision used to wait for a fresh reading of Music, about 140 ms, and the check before the write for another, so the write often began after the next track had started. The decision is now made on the reading already in hand, and the check before the write reads only the player state and the track's identity.

## [0.2.1] - 2026-11-29

### Fixed

- The download runs on Intel Macs as well as Apple silicon. The 0.2.0 download was built for Apple silicon only and would not open on an Intel Mac.

### Added

- An [installation guide](INSTALL.md): first launch, permissions, updating and uninstalling.

## [0.2.0] - 2026-11-29

### Added

- **Confirmed formats, in green.** A streamed track's format is shown as confirmed when Music's decoder report for the track agrees with the variant Music selected for the item and with Music's own track rate. The selected variant is the one chosen at buffering, or the one logged at queueing for the one item in six with no buffering record. A lossy stream shows its rate and `lossy`.
- **Up Next.** The format Music has buffered, or queued, for the next track, before it starts.
- **MIDI Setup Switcher** (experimental, off by default). Sets the selected device to a streamed track's format before a short deadline, with readback. With **Match Bit Depth** it writes one of the device's advertised physical formats, setting sample rate and bit depth together, so a change of depth at the same rate triggers a write.
- **Switch Ahead of Track Change** (off by default). Writes the buffered format at, or up to half a second before, the predicted end of the current track, and restores the previous format if the change does not happen.
- A live decoder feed: Music's decoder records are followed as they are written, instead of queried after each track change.
- Developer Mode: status and start/stop controls for an installed StreamWatch collector and agent.
- `decoder-status`, which reads what Music is rendering and what it has buffered or queued next.
- `devices` and `--diagnose` report the output stream's bit depth and the depths it offers.
- `config set --midi-match-bit-depth` and `--midi-switch-ahead`.
- `menu-status` states the displayed format as numbers (`displayRateHz`, `displayBitDepth`, `displayLossy`, `certaintyLevel`) and adds the feed state, the upcoming format, the device format and the switcher's status.
- **Agent Model**, in Developer Mode. The StreamWatch agent can be pointed at another model from the menu or with `developer model`: a local server such as Ollama, LM Studio or llama.cpp, or a hosted one such as Claude, OpenAI or OpenRouter. API keys are kept in the Keychain. A hosted model is confirmed each time, with what is sent and what it can cost, and is refused if the installed agent is too old to limit what it sends.
- For Claude, the agent can sign in with the Anthropic CLI's login in place of a stored key (`--anthropic-login`, or the checkbox in **Add Model…**).
- `developer status` and the menu say whether the model endpoint is on this Mac, on the local network or hosted, and tell a refused key from an unreachable endpoint. A hosted endpoint is asked only on request.
- A downloadable build, attached to the release, with its SHA-256 checksum. `Packaging/package-release.sh` produces both.
- [How RateCue compares](COMPARISON.md): RateCue beside LosslessSwitcher and nine other projects, by approach, with what each does differently and where the others are ahead.
- SPDX license identifiers in every source file, and this changelog.

### Changed

- The queued format is read from Music's variant-selection record, which Music logs as public, instead of the "highest eligible alternate" record, whose variant is a private field. RateCue no longer reads anything that needs a log-privacy profile.
- Formats read `44.1 kHz / 24-bit` everywhere, in place of `44.1k / 24`.
- A decoder report is attributed to a track by when it was logged, which is the audible boundary, and no longer by when Music began buffering the item, which is seconds to minutes earlier.
- The switcher's deadline for a decoder report runs from that report, so a change of rendition inside a track is followed.
- The **Status** line describes how the device relates to a confirmed track format, in place of **Unknown Format** for every streamed track.
- The automatic panel reader backs off between attempts.

### Fixed

- A status check stalled forever when a command it ran wrote more than a pipe holds, which a long model list does.
- Bit depth disappearing mid-track. A lookup of the Music process that came back empty for a moment was treated as Music quitting.
- Bit depth staying unknown for a whole track when Music had started buffering it more than 15 seconds early.
- A lossy stream shown with a neighbouring track's 16-bit depth.
- Bit depth lost after a pause, a seek, or a change of output route.
- A new track's start estimated from the previous track's position.
- The automatic panel reader operating Music's Lossless panel every few seconds for the rest of a track.

### Removed

- The start-window lifecycle selector and its ledger, replaced by the decoder lifecycle tracker.

## [0.1.0] - 2026-11-27

First development preview, published as a source-only pre-release: menu bar monitor, CLI, Lossless panel snapshots, correlated bit-depth estimate, qualified local-file Auto Switch, first-track diagnostics, and the experimental MCP adapter.

[0.11.6]: https://github.com/troylefevre65/RateCue/releases/tag/v0.11.6
[0.11.5]: https://github.com/troylefevre65/RateCue/releases/tag/v0.11.5
[0.11.4]: https://github.com/troylefevre65/RateCue/releases/tag/v0.11.4
[0.11.3]: https://github.com/troylefevre65/RateCue/releases/tag/v0.11.3
[0.11.2]: https://github.com/troylefevre65/RateCue/releases/tag/v0.11.2
[0.11.1]: https://github.com/troylefevre65/RateCue/releases/tag/v0.11.1
[0.11.0]: https://github.com/troylefevre65/RateCue/releases/tag/v0.11.0
[0.10.2]: https://github.com/troylefevre65/RateCue/releases/tag/v0.10.2
[0.10.1]: https://github.com/troylefevre65/RateCue/releases/tag/v0.10.1
[0.10.0]: https://github.com/troylefevre65/RateCue/releases/tag/v0.10.0
[0.9.5]: https://github.com/troylefevre65/RateCue/releases/tag/v0.9.5
[0.9.4]: https://github.com/troylefevre65/RateCue/releases/tag/v0.9.4
[0.9.3]: https://github.com/troylefevre65/RateCue/releases/tag/v0.9.3
[0.9.2]: https://github.com/troylefevre65/RateCue/releases/tag/v0.9.2
[0.9.1]: https://github.com/troylefevre65/RateCue/releases/tag/v0.9.1
[0.9.0]: https://github.com/troylefevre65/RateCue/releases/tag/v0.9.0
[0.8.5]: https://github.com/troylefevre65/RateCue/releases/tag/v0.8.5
[0.8.4]: https://github.com/troylefevre65/RateCue/releases/tag/v0.8.4
[0.8.3]: https://github.com/troylefevre65/RateCue/releases/tag/v0.8.3
[0.8.2]: https://github.com/troylefevre65/RateCue/releases/tag/v0.8.2
[0.8.1]: https://github.com/troylefevre65/RateCue/releases/tag/v0.8.1
[0.8.0]: https://github.com/troylefevre65/RateCue/releases/tag/v0.8.0
[0.7.0]: https://github.com/troylefevre65/RateCue/releases/tag/v0.7.0
[0.6.0]: https://github.com/troylefevre65/RateCue/releases/tag/v0.6.0
[0.5.0]: https://github.com/troylefevre65/RateCue/releases/tag/v0.5.0
[0.4.1]: https://github.com/troylefevre65/RateCue/releases/tag/v0.4.1
[0.4.0]: https://github.com/troylefevre65/RateCue/releases/tag/v0.4.0
[0.3.0]: https://github.com/troylefevre65/RateCue/releases/tag/v0.3.0
[0.2.1]: https://github.com/troylefevre65/RateCue/releases/tag/v0.2.1
[0.2.0]: https://github.com/troylefevre65/RateCue/releases/tag/v0.2.0
[0.1.0]: https://github.com/troylefevre65/RateCue/releases/tag/v0.1.0
