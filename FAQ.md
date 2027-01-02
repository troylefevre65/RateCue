# RateCue FAQ

Short answers to common questions about RateCue. For what changed in each version, see the [releases page](https://github.com/troylefevre65/RateCue/releases).

## The basics

### What does RateCue do?

RateCue is a macOS menu bar app and command-line tool for people who play Apple Music on a Mac, usually through an external DAC. It shows the sample rate and bit depth of the current track, shows the format of the next one, and can set your DAC to match.

It is free and open source under GPL-3.0. It is a preview, so expect rough edges.

### Does RateCue touch the audio?

No. It installs no audio driver, creates no virtual device and opens no audio stream. It reads what Music reports about each track. If you turn on switching, it changes your DAC's format setting, the same setting you would change by hand in Audio MIDI Setup. One further option, off by default, pauses Music while the DAC switches.

### What do I need to run it?

A Mac and the Music app. A DAC is optional: without one, RateCue still shows what is playing. The [installation guide](INSTALL.md) has the macOS requirement and the steps.

### Can I control Music from my phone?

Not with RateCue itself. [RateCue Remote](https://github.com/troylefevre65/RateCue-Remote), a separate project of mine, does that from a phone or a tablet on your home network: play, pause, skip, search, and what plays next, with the format that RateCue shows. It is a development preview too. [Its page](https://github.com/troylefevre65/RateCue-Remote#getting-it) says which devices it has an app for.

## Reading the display

### What do green and amber mean?

- **Green:** Music's own records confirm the format.
- **Amber with ≈:** the format is an estimate.
- **A dash (—):** RateCue doesn't know the value. It does not guess.

### Does green mean bit-perfect?

No. Not resampled does not mean unprocessed.

Green means Music's own records confirm the format. RateCue can't see the samples that reach your DAC, so it can't prove that nothing else changed them. For example, your DAC can show 96 kHz for a 96 kHz track while Music's own volume slider, set below 100%, is changing every sample.

### Why does RateCue warn me about Music's volume?

Music has its own volume slider, separate from the Mac's volume. Below 100%, it makes every sample smaller before the audio reaches your DAC. The sample rate and bit depth still match, but the DAC no longer gets the samples Music decoded.

**Pause the music and turn your DAC or amplifier down first,** because full scale is louder, and it is so at once. Then set the slider in Music's window to full, play, and set the listening level on your DAC or amplifier. If nothing after Music has a volume control of its own, leave the slider where the music is comfortable.

RateCue shows this warning, a red ⚠ in the menu bar, only while one of its switching options is on. It never changes Music's volume.

### Why does RateCue say that Music turns a track down?

Music can even out the loudness of tracks. It calls this Sound Check, and it works like the volume slider: every sample is made smaller, or for a quiet track larger, before the audio reaches your DAC. The slider itself does not move. RateCue reads this from Music's log and shows it only while one of its switching options is on: a violet arrow after the format in the menu bar, down or up. A red ⚠ is for something you can put right, such as the slider.

If Sound Check is on in Music's settings, under **Playback**, turn it off. Music evens out the tracks of a station even with Sound Check off, and RateCue knows of no setting that stops that. To hear such a track as it is, play it from its album or from a playlist.

### Why does Music do that to a station?

Most likely to spare you the volume control. A station mixes tracks from many albums, and albums are mastered at very different loudness. Apple gives that reason for Sound Check in its [brief for mastering engineers](https://www.apple.com/apple-music/apple-digital-masters/docs/apple-digital-masters.pdf): it is there "to prevent jarring volume changes while a device is shuffling songs". Apple does not say why a station gets it with the setting off.

It has a side effect that you can hear, and at a high volume it can be a loud one: see the next question.

### Why did the music get louder when I put a song next?

Because Music stopped holding the track down. A song you put next ends the evening out of a station's tracks at once, and for the track that is playing too. That track goes to full level in the middle.

How much louder it gets depends on how far Music had turned it down. By arithmetic:

| The menu says Music turns the track down to | A song put next makes it louder by |
| --- | --- |
| 75% | 2.5 dB |
| 58% | 4.7 dB |
| 45% | 6.9 dB |
| 32%, the lowest seen | 9.9 dB |

**So look at the menu bar before you put a song next while a station plays. If a violet ↓ stands after the format, turn your amplifier down first.** RateCue shows the arrow only while one of its switching options is on.

- **In Music's own window nothing asks you first.** RateCue learns of the song from Music's log, when the music is louder already, and it changes nothing in Music.
- **A remote can ask.** RateCue tells other programs the level, so an app can warn you before it puts the song next. [RateCue Remote](https://github.com/troylefevre65/RateCue-Remote)'s app for Android asks from version 0.3.2 on.

It was seen three times, in Music's log on a Mac mini with macOS 27.3.1 and Music 1.7.3. The track that was playing went to 100% each time: from 58% and from 73% on Dec 26, 2026, and from 71% on Dec 27. That is 4.7, 2.7 and 3.0 dB. A listener heard the first. Nobody has put a song next at 32%, or in a pause. What happens with Sound Check turned on in Music's settings is not known either.

### Why does the station start loud after the song I put next?

For the same reason, the other way round. When your song ends the station goes on, and Music turns its tracks down again. It was late with the first of them all three times this was seen, on Dec 26 and 27, 2026. The track began at full level, and dropped by 5.0 dB after 0.6 seconds, by 5.5 dB after 1.4 seconds, and by 7.0 dB after 0.4 seconds. The station's later tracks had their level before they were heard.

If you turned your amplifier down for the song you put next, leave it down until the station's next track has begun.

### Does it hurt the sound when Music turns a track down?

Nobody has measured it. It may cost a little, and there is a reason to expect that: when Music turns a track down or up, the new samples may need more precision than the recording's bit depth. By arithmetic it depends on the bit depth your DAC is set to.

- **DAC set to 24 bits:** a 16-bit track has eight bits to spare, which is more than any level seen so far takes.
- **DAC set to 16 bits:** there is nothing to spare. At the lowest level seen, 32%, nearly two of the 16 no longer get through. RateCue's menu says so: `14.3 of 16 Bits Get Through`.

RateCue sets your DAC to the track's own format all the same, 16 bits for a 16-bit track, because that is what it is there to confirm. The arrow in the menu bar tells you when Music turns a track down or up.

If you would rather have the room, turn on **At Least 24 Bits When Music Changes the Level**, under **Match Bit Depth**. For such a track RateCue then selects at least 24-bit output when your DAC offers it, to reduce the risk of losing precision. A track that Music leaves alone keeps its own bit depth. Your DAC can be silent for a moment while its format changes, so RateCue gives it the bits between two tracks and not while one plays. After a skip your DAC can change once more as the track begins, because Music says only then that it leaves the track alone. When you turn the option on or off, your DAC changes at once.

### Has anyone seen the 24-bit option work?

What it sets, yes. Whether it makes a difference to the sound, no.

- **Seen:** for an hour and a half on Dec 27, 2026, one DAC was read back after each track had begun, with RateCue 0.11.3 and the option on. Of 17 tracks at 16 bits that Music turned down or up, it had 24 bits for 16. The other one was skipped to from a track at the same sample rate that Music had left alone, and RateCue does not change your DAC for that while a track plays. For the four tracks at 16 bits that Music left alone it had 16.
- **Not seen:** nobody has captured what reaches a DAC, and nobody has compared the two settings by ear. How Music rounds is not known either. So the option is a precaution, and not a proven gain.

Up to RateCue 0.11.2 the DAC stays at 24 bits until the sample rate changes, so it can show 24 bits for any 16-bit track. RateCue 0.11.1 also waits for the next track after your click, and RateCue 0.11.0 does all of this without asking.

A quiet track that Music turns up should not be clipped. By the levels in its log, Music stops short of full scale.

### Could RateCue undo what Music does to a track?

No, and that is not planned. RateCue stays out of the sound: Music sends it straight to your DAC. To undo the change, RateCue would have to take in everything Music plays, multiply it back and play it itself, which its [specification](SPECIFICATION.md) rules out.

It would be a risk as well. Music can change the level in the middle of a track, and a correction that came a moment late would play that moment too loud, by up to 10 dB at the levels seen so far.

If a station sounds too quiet, turn up your amplifier. To hear a track as it is, play it from its album or from a playlist.

### What does "Loudness War" mean in the menu?

That the track was mastered so loud that there is little room between its average and its highest peak. No sample can be larger than full scale. To make a track louder than that allows, as a rule its peaks are pressed down and everything else is brought up to them. For years records were made that way to sound louder than the next one, and that race is called the loudness war. Apple's [brief for mastering engineers](https://www.apple.com/apple-music/apple-digital-masters/docs/apple-digital-masters.pdf) names it too.

RateCue says it from −9 LUFS on. LUFS is a measure of how loud a whole track is on average, and closer to 0 is louder. Music brings the tracks of a station to −16, so it turns such a track down to 45% or less there. RateCue knows the numbers of a track and not how they came about: a steady sound has small peaks by nature.

### Does a better format bring back what a loud master lost?

No. What was pressed out of the peaks is not in the file, whether it is 16-bit at 44.1 kHz or 24-bit at 192 kHz. Nor does it come back when Music, or you, turn the track down. A 16-bit track whose peaks were left alone has more left of them than a loud master in 24 bits.

What can help is another edition. The original and a remaster of one album are often mastered differently. Play both, and compare the line in RateCue's menu.

### What is a dynamic master?

One whose peaks stand far above its average, by 14 dB or more, and by 8 dB or more above its loudest three seconds. The second is there because a track with quiet passages has a low average, and can still be pressed flat where it is loud.

RateCue says how much room the peaks were left. It does not say that the music is good, or that a loud master is bad: some artists want that sound. The numbers are Music's own, and RateCue measures nothing.

### Why does a track I expected to be lossless have no bit depth?

Music may be playing its Dolby Atmos mix. That is a separate, lossy stream, and Music plays it in place of the lossless one when its Dolby Atmos setting allows. RateCue names it as Dolby Atmos. To hear the lossless stereo stream, turn Dolby Atmos off in Music's settings under **Playback**. RateCue does not change Music's settings.

Or Music is set to a lossy stream, and then every track of Apple Music reads `lossy`. In the same settings **Lossless audio** has to be on, and **Streaming** at one of the two lossless choices, not at **High Quality**: [Apple's manual](https://support.apple.com/guide/music/playback-settings-musdf855a1b/mac) names them.

### Why are the first tracks amber after I open RateCue?

This is expected. RateCue confirms a format by checking Music's decoder report against a label Music logs when it queues the track. Music logs that label once, so a track queued before RateCue was running can only be an estimate. Green returns with the first track Music queues while RateCue runs.

### Why is every track amber?

Check whether your Mac account is an administrator. macOS lets only administrator accounts read the system log, which is where Music writes the records RateCue uses to confirm a format.

On a standard account, the RateCue menu tells you this and offers a **log helper**. It is a small system service that copies Music's decoder records into a file RateCue can read. Your account stays a standard one. The [installation guide](INSTALL.md#the-log-helper-for-an-account-that-is-not-an-administrator) says what the helper adds to your Mac and how to remove it.

## Switching your DAC

### Do I have to let RateCue change my DAC?

No. Switching is off until you choose your DAC under **Select Output Device** and turn on **MIDI Setup Switcher**, which is in beta. Without it, RateCue shows you the format and leaves your DAC's format alone.

It changes only a device that macOS lists as connected by USB or Thunderbolt. With any other, RateCue still shows the format, and the switcher does nothing. In 0.11.6 the menu does not tell you when the device you chose is one that it cannot change.

### Does Switch Ahead wait for a gap between songs?

No. It changes the DAC just before the current track ends, using a lead time you choose. Sample rate and bit depth are set together.

**Switch Ahead of Track Change** is in beta and off by default. To find it, turn on **MIDI Setup Switcher** in the RateCue menu first. Switch Ahead then stands beneath it. While the switcher is off, the menu does not show it.

<p align="center">
  <img src="Branding/RateCue-Switch-Ahead.png" alt="The list under Switch Ahead of Track Change in RateCue 0.11.6: Off, At the Predicted Track End, which is ticked, and 150, 300 or 500 ms Before the Predicted Track End. Below a line is Pause Music While the Device Switches (Beta), also ticked." width="324">
</p>

<p align="center"><em>The choices in 0.11.6, with the switch set for the predicted end of the track and the pause turned on.</em></p>

### What happens on a gapless album?

It depends on the format.

- **Same format all the way through:** the DAC doesn't change and Music isn't paused, so the album stays gapless.
- **The format changes between two tracks:** it can't be fully seamless, because the DAC has to switch.

For the second case, you can turn on **Pause Music While the Device Switches**, which is also in beta and off by default. Music pauses about a tenth of a second before the end of the track, the DAC switches, and the next track starts from its beginning. The cost is a silence, about a second when the sample rate changes, and that last tenth of a second isn't played. With some purchased or uploaded files, Music plays that last tenth after the silence instead.

With the pause off, the DAC switches while Music keeps playing. The end of the track can lose up to the lead time you chose. If the DAC takes longer than that to switch, the rest is missing from the start of the next track.

### Does it work when I skip or go back?

Usually. With Switch Ahead on, RateCue changes the DAC as soon as Music is told to skip or go back, so the change normally lands before the new track starts. Music isn't paused for these changes, even with the pause option on.

The change can still land after the track begins if you:

- pick a different track by hand
- skip before Music has queued the next track
- go back in the last seconds of a track, or go back twice within a second

### Will I still hear my DAC click?

If your DAC switches with relays, yes. RateCue changes when the switch happens, not how your DAC makes it. With Switch Ahead on, the aim is for the click to come before the new track starts, not a moment into it.

### Which devices can RateCue switch?

USB and Thunderbolt devices, and only while Music is playing to the device and no other app is.

### My DAC sits behind a USB converter. What does RateCue see?

The converter. RateCue sets and reads back the device your Mac is connected to. A DAC behind it follows on its own and reports nothing to the Mac, so any extra time it takes to lock is not something RateCue can measure.

### What happens to my DAC when I quit RateCue, or unplug the DAC?

**When you quit RateCue,** the DAC stays at the last format. RateCue puts nothing back: it writes nothing as it quits, and it doesn't keep what the DAC had before. The same goes for turning **MIDI Setup Switcher** off. The DAC keeps that format until something changes it: you in Audio MIDI Setup, or another app. If you go on playing through it, macOS converts whatever has another sample rate.

This is about that one DAC. RateCue sets only the device you chose under **Select Output Device**. Your Mac's speakers and any other output keep their own rates.

**When you unplug the DAC,** RateCue writes nothing and chooses no other device. Once the DAC is back, RateCue sets it at the next track that needs another format, and not in the middle of the one that plays.

One case differs. With **Switch Ahead of Track Change** on, a DAC that was set for a track that then doesn't come gets back what it had.

### Can I run RateCue and LosslessSwitcher together?

You can, but let only one of them do the switching. Both change the device's sample rate, so each can undo the other's change. While RateCue's switching is on and LosslessSwitcher is open, RateCue shows a warning in its menu.

### Why do my Mac's alert sounds no longer play through my DAC?

**Keep Alerts Off the Output Device** is on by default. When macOS is set to play alerts and sound effects through the DAC you chose in RateCue, RateCue sends them to the Mac's own speakers, so they don't interrupt your music. You can turn it off in the menu.

RateCue doesn't move alerts back when you turn the option off or quit. To move them yourself, use Audio MIDI Setup or System Settings.

## How it compares

### Why use RateCue instead of another app?

Use RateCue if you want to see what Apple Music is playing, and how sure the app is about it, without anything added to the audio path.

- **LosslessSwitcher** is the well-known app for this, and it inspired RateCue. RateCue is written from scratch and focuses on showing how sure it is about each format.
- **Nativerate** has an Exclusive Mode that sends Music through its own virtual output device and aims for bit-perfect playback. If that is your goal, look at Nativerate.
- **MyAudioFormat** is a broader tool for managing audio devices, formats and presets. RateCue is only about Apple Music.

[How RateCue compares](COMPARISON.md) sets it beside LosslessSwitcher, Nativerate and eight other projects, and says where they are ahead.

## Permissions and feedback

### What permissions does RateCue ask for?

- **Automation, for Music:** needed. This is how RateCue reads what Music is playing. It is also how it pauses Music while your DAC switches, if you turn that option on.
- **Accessibility:** needed only for the optional readers of Music's Lossless panel, such as **Automatically Read Music Panel**. Some versions of macOS give this access in a different place in System Settings.

The [installation guide](INSTALL.md#what-macos-will-ask-for) has the details.

### What has it been tested on?

Switching has been tried on one setup: a Mac connected to a Schiit Eitr 2, feeding a Schiit Yggdrasil. The display has also been used on a MacBook Air playing through its own speakers. Reports from other hardware are very welcome.

### How do I report a problem or a result?

Open an [issue](https://github.com/troylefevre65/RateCue/issues) and include:

- your Mac, macOS version and RateCue version
- your DAC, and any converter in front of it
- which switching options are on
- the format you expected, what RateCue showed and in what color, and what your DAC showed
- what you heard, if the problem was at a track change
- the text from **Advanced Diagnostics → Copy Diagnostics**

Issues are public, so leave out track titles, personal file paths and device identifiers. Copy Diagnostics is designed to omit them, but look it over before you post.

### Is RateCue affiliated with Apple?

No. It is an independent project, and it is not affiliated with Apple or LosslessSwitcher.
