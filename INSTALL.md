# Installing RateCue

RateCue is a menu bar app. Installing it is a download and one approval. It adds no audio driver and no background service, and it never sits in the audio path.

**You need** a Mac with macOS 15 or later, Apple silicon or Intel, and the Music app. **With Music it has been tried on macOS 27.2 to 27.3.1 alone.** On an older one it may not find in Music's log what it goes by: formats then stay estimates, and the DAC is left as it is. A DAC is optional: without one, RateCue still shows what is playing.

## Install

1. Open [the releases](https://github.com/troylefevre65/RateCue/releases). The newest is at the top. Under **Assets**, download its `RateCue-<version>.zip`, and double-click it to unzip.
2. Drag **RateCue** into your **Applications** folder and open it.
3. macOS asks whether to open RateCue, because it was downloaded. Confirm. You do this once. From 0.9.4 the download is signed with a Developer ID and notarized by Apple, which is what lets macOS open it. A download before 0.9.4 is not notarized, and macOS says it could not verify RateCue: see [If something goes wrong](#if-something-goes-wrong).
4. RateCue appears in the menu bar, not in the Dock. Click it and turn on **Monitor Apple Music**.
5. macOS asks whether RateCue may control Music. Click **Allow**. RateCue uses this to read what is playing.

Play something. The menu bar shows the format, for example `44.1 kHz / 24-bit`. It is green when Music's own decoder has confirmed it, and amber with `≈` while it is still an estimate, which usually lasts a second or two after a track starts.

**If every track of Apple Music reads `lossy`,** look at Music's settings, under **Playback**. **Lossless audio** has to be on, and **Streaming** at one of the two lossless choices, not at **High Quality**: [Apple's manual](https://support.apple.com/guide/music/playback-settings-musdf855a1b/mac) names them. A slow connection can leave you with `lossy` too. RateCue changes no setting of Music's.

## Let your DAC follow the music (optional)

1. In the RateCue menu, open **Select Output Device** and choose your DAC.
2. Turn on **MIDI Setup Switcher (Beta)**.

From then on, when a track's sample rate or bit depth differs from the DAC's current setting, RateCue changes the setting, as you would by hand in Audio MIDI Setup. Turn the switcher off to stop. Nothing is changed while it is off.

**If you use LosslessSwitcher, quit it first.** It changes the device's sample rate too, and with both switching, each can undo the other's change. While the switcher is on and LosslessSwitcher is open, RateCue shows **⚠ LosslessSwitcher Is Running…** in its menu. It does not quit it for you.

To have RateCue start with your Mac, turn on **Launch at Login** in its menu.

## Keep the screen on while you listen (optional)

Turn on **Presentation Mode** in the RateCue menu. While Music is playing, the display stays awake, the screen saver does not start, and the Mac does not lock its screen on its own. A minute after Music stops or is paused, your usual settings apply again. It needs **Monitor Apple Music** to be on, and it is off until you turn it on. Lock the screen yourself if you leave the Mac with others around.

## A remote in your hand (optional)

[RateCue Remote](https://github.com/troylefevre65/RateCue-Remote) controls Music on this Mac from a phone or a tablet, and shows the format that RateCue shows. It is a separate download, with a helper for the Mac and an app for the device, and [its own page](https://github.com/troylefevre65/RateCue-Remote#getting-it) has the steps. Once its helper is installed, the RateCue menu has a **RateCue Remote** submenu, where you pair a remote or remove one.

## What macOS will ask for

| Permission | When | What it is for |
|---|---|---|
| Automation (Music) | The first time you turn on **Monitor Apple Music** | Reading what Music is playing: which track, its sample rate, the volume, and where a local file is. Pausing Music and starting it again, only with **Pause Music While the Device Switches** on. And playing, pausing or skipping when you tell RateCue to, in Terminal or through a program you allow to control it |
| Accessibility. On macOS 27.3 it is given [another way](#accessibility-access-on-macos-273) | Only if you turn on **Music Evidence → Automatically Read Music Panel (Beta)** | Reading the format shown in Music's own Lossless panel |

To confirm a format RateCue reads Music's decoder reports from the system log, and macOS lets only an administrator account read that log. macOS does not ask about this, and there is nothing to grant. From an administrator account it works as it is. From a standard account every reading stays an amber estimate until you install the log helper, described next.

RateCue uses the network only when you ask it to. **Check for Updates…** asks GitHub for the list of RateCue's releases, when you choose it, or once a day if you turn on **Check for Updates Automatically**. The request shows GitHub your network address, as any visit to a website does, and the version of RateCue you have. It carries nothing about you or what you play. **Developer Mode**, which is off by default, talks to a model server only if you set one up.

### Accessibility access on macOS 27.3

macOS 27.3 moved this permission and gives it one app at a time. This is what was seen on Dec 14, 2026, with 0.8.3 on a Mac mini updated that day from macOS 27.2.1.

- **System Settings → Privacy & Security → Accessibility** no longer lists RateCue. It holds only apps with an Accessibility designation, such as screen readers, and on that Mac it was empty.
- RateCue is given access under **Privacy & Security → System & App Protection Override**. There you choose which apps RateCue may control. It needs Music and nothing else.
- **Request Access** in the RateCue menu showed nothing. macOS did not show its prompt, and RateCue 0.8.3 did not open System Settings itself. From 0.9.4 RateCue opens it: see step 1.

To give RateCue access, when **Music Evidence → Accessibility Access…** says that it is not enabled:

1. Open **System Settings → Privacy & Security → System & App Protection Override**. From 0.9.4, **Music Evidence → Accessibility Access…** has **Open System Settings**, which opens that pane and lists these steps.
2. If RateCue is already in the list, remove it. macOS is not taking that entry for the version you are running.
3. Add RateCue. macOS may offer it in the add menu under **Recently Requested**. If it does not, choose it from the Applications folder. macOS shows **Choose Apps for “RateCue.app” to Control**. Click **Choose Apps**. **Override System Protections** would let RateCue control the whole Mac, which it does not need.
4. Add **Music** to the apps RateCue may control, and click **Done**. Music is added at **Ask First**. That is enough for step 5, and macOS then asks once more at the first panel read: see below.
5. In the RateCue menu choose **Music Evidence → Accessibility Access…**. It says that access is enabled. From 0.9.4, a RateCue that opened System Settings for you says so itself, with **RateCue has access to Music's interface**, when the access comes within ten minutes.

macOS may ask for an administrator's name and password in steps 2 to 4. RateCue cannot do those steps for you, and macOS 27.3 has no question that RateCue could bring up in their place: this access is given in System Settings only. While **Automatically Read Music Panel** is on and RateCue is without the access, RateCue says so in its menu from 0.9.4, with the line `⚠ Panel Reader Has No Access to Music: Give Access…`. That line opens the same alert.

The sheet in step 4 has a **Live Activity** switch. macOS says there that RateCue's activity always appears in the menu bar while it is controlling another app, and that the switch adds a Live Activity.

**When macOS asks to let RateCue control Music.** With Music at **Ask First**, macOS asks before RateCue's first panel read. It shows **Allow “RateCue.app” to temporarily control “Music.app”?**, with **Not Now** and **Allow Until Tomorrow**. Its text says that RateCue can then access everything in Music and control it as you would, until tomorrow. RateCue uses the access to read the Lossless panel and, with **Automatically Read Music Panel** on, to open and close it.

- Click **Allow Until Tomorrow** to let RateCue read the panel. Going by that name, macOS asks again on another day.
- Until you answer, each panel read fails. In 0.8.4 the session log has `Automatic panel read: Music Accessibility attribute AXWindows failed (error -25211)`, and **Accessibility Access…** still says that access is enabled, with no word of the question.
- From 0.8.5 RateCue says it. The session log and the **Automatic depth** line under **Advanced Diagnostics** have `macOS has not let RateCue reach Music. It may be waiting for your answer to its question about RateCue and Music.`, and **Music Evidence → Accessibility Access…** says *macOS has not let RateCue reach Music*, with the two steps here and the time of the read it goes by.
- RateCue learns of your answer at its next panel read. Until then **Accessibility Access…** can still say that macOS has not let it reach Music.
- The format in the menu does not wait for the answer. Music's decoder confirmed the track here while the question was still open.
- To stop the question, open **System Settings → Privacy & Security → System & App Protection Override**, open RateCue's entry, and change Music from **Ask First** to **Always**. macOS asks you to confirm with your password.

Seen on Dec 15, 2026, with 0.8.4 on the same Mac mini. The question came one second after RateCue's first panel read and was answered with **Allow Until Tomorrow** a minute later. Two minutes after that the Music entry was changed in System Settings, and macOS then reported the access as allowed, where it had reported ask. At the next track, at 3:22 PM, RateCue read the panel: the session log has `Music's panel reads 96 kHz / 24-bit`. Not yet seen: a panel read after **Allow Until Tomorrow** alone, what follows **Not Now**, and the question on a later day.

## The log helper, for an account that is not an administrator

If you run your Mac from a standard account, RateCue cannot read the system log, and its menu has the line **⚠ Formats Stay Estimates: This Account Is Not an Administrator…**. Choose it. There are two ways on.

**Install the log helper.** Choose **Install Log Helper…**, read what it says, and choose **Install**. macOS asks for an administrator's name and password in its own dialog. RateCue is not given the password. Your account stays a standard one. The next track Music queues can then be confirmed; a track that was already queued stays an estimate until it ends.

**Or use an administrator account.** An administrator turns on **Allow this user to administer this computer** for your account in **System Settings → Users & Groups**, and you log out and in. Nothing is installed.

What the helper adds to the Mac:

| What | Where | Notes |
|---|---|---|
| A system service, `org.ratecue.logfeed` | `/Library/LaunchDaemons/org.ratecue.logfeed.plist` | Starts with the Mac and runs as root. It runs Apple's `log stream` with the same filter RateCue uses for Music, and nothing else. Its whole program is in that one file. |
| The records it keeps | `/Library/Application Support/RateCue/decoder-feed.ndjson` and `decoder-feed.previous.ndjson` | Owned by root. Any account on the Mac can read them and only root can change them. A record is kept for 12 to 24 hours, and neither file grows past about 8 MB. |

Things worth knowing before you install it:

- **It takes no input.** Nothing RateCue or any account does changes what the service runs, and RateCue runs nothing as root once it is installed.
- **What the records hold.** When Music started, buffered and skipped a track, and in what format. No title, artist or album. Other accounts on the Mac can read them, so they can see when you played music and in what format, for the last day.
- **It runs whether or not RateCue does.** It is idle while Music is not playing.
- **You can read it first.** `/Applications/RateCue.app/Contents/MacOS/RateCue log-helper script install` prints exactly what the installation runs as root. If you would sooner not type an administrator's password into a dialog, save that output to a file and run it with `sudo sh` from an administrator account.
- **RateCue checks the file.** It reads the records only when root owns the file and its folder and nobody else can write them.
- **An administrator account does not use it.** It reads the system log itself, helper or no helper.

If the service ever stops, RateCue says so: the menu has the line **⚠ The Log Helper Is Not Running…**, and formats stay estimates until it runs. Choose that line and **Install Log Helper Again…**, with an administrator's name and password, to start it. macOS starts it again by itself if it merely fails, so the line means it was stopped or turned off, for instance under **System Settings → General → Login Items & Extensions**.

To see whether it is installed, or to remove it, choose **Music Evidence → Log Helper…**. On the command line that is `RateCue log-helper status`, `install` and `remove`.

## With or without a log-privacy profile

A log-privacy profile is a configuration profile that makes macOS write the private parts of log messages in full, where it normally writes `<private>`. Some tools ask you to install one; the LosslessSwitcher 3.0 beta is an example. If you have one, it is listed under **System Settings → General → Device Management**.

**RateCue does not need one and does not use one.** It reads only what Music logs publicly about each track: its sample rate, bit depth and stream variant. It never reads titles. You can use RateCue either way, with nothing to set up.

| | Without a profile (the macOS default) | With a profile |
|---|---|---|
| Confirmed format in green, bit depth, Up Next | Works | Works the same |
| DAC switching | Works | Works the same |
| What RateCue reads from Music's log | Public fields | The same public fields. The extra detail is ignored |
| What macOS writes to its log | Private fields are hidden | Private fields are written in full, for every app |

RateCue was developed on a Mac with a profile installed, then checked with it removed. macOS began hiding the private fields again within a few minutes, with no restart. The track changes that followed were confirmed as before, including a change of bit depth that the switcher followed.

The last row is a reason not to keep a profile you no longer need. On the Mac where this was checked, Music's log with the profile installed included track titles, account identifiers and web addresses.

- **To see whether you have one:** open **System Settings → General → Device Management**. If that entry is missing, no profiles are installed. In Terminal, `profiles list` shows the same.
- **To remove one:** select it in Device Management, click the minus button and confirm. RateCue carries on unchanged. Another tool that asked for the profile may stop working, so check that first.
- **To install one:** RateCue does not provide a profile. If another tool needs one, follow that tool's instructions.

If you use RateCue's **Developer Mode** with a hosted model, a profile matters more, because the research agent can read Music's log: see [Choosing the agent's model](DEVELOPER-ENGINEER.md#choosing-the-agents-model).

## Updating

Quit RateCue from its menu, replace the app in Applications with the new one, and open it. Your settings are kept. macOS may ask you to approve the new version the same way as in step 3.

**The update from 0.11.5 to 0.11.6 keeps the signature,** so macOS should keep what it allowed 0.11.5. That was not seen before 0.11.6 was released. The log helper stays as it is, unless it was installed before 0.11.4: then install it once more, as the paragraph on 0.11.4 says.

**The update from 0.11.4 to 0.11.5 keeps the signature,** and macOS kept what it had allowed 0.11.4 on both Macs where this was looked at, on Dec 28, 2026. The log helper stays as it is, unless it was installed before 0.11.4: then install it once more, as the next paragraph says.

**The update from 0.11.3 to 0.11.4 keeps the signature,** and macOS kept what it had allowed 0.11.3 on both Macs where this was looked at, on Dec 27, 2026. **An account that uses the log helper installs it once more after the update,** with `RateCue log-helper install` and an administrator's name and password: 0.11.4 reads the record in which Music gives a track's loudness and its highest peak, and no earlier helper relays that one. Until then the menu does not say how a track was mastered, and all else works as 0.11.4 has it, unless the helper was installed before 0.11.3. Then the paragraphs on 0.11.3 and 0.11.0 say what else is missing.

**The update from 0.11.2 to 0.11.3 keeps the signature,** and macOS kept what it had allowed 0.11.2 on both Macs where this was looked at, on Dec 27, 2026. **An account that uses the log helper installs it once more after the update,** with `RateCue log-helper install` and an administrator's name and password: 0.11.3 reads the record in which Music says that it paused for an error of its own, and no earlier helper relays that one. Until then `menu-status` has no `pausedForErrorAt`, and all else works as 0.11.3 has it, unless the helper was installed before 0.11.0.

**The update from 0.11.1 to 0.11.2 keeps the signature,** and macOS kept what it had allowed 0.11.1 on both Macs where this was looked at, on Dec 27, 2026. The log helper stays as it is, unless it was installed before 0.11.0: then install it once more, as the paragraph on 0.11.0 says.

**The update from 0.11.0 to 0.11.1 keeps the signature,** and macOS kept what it had allowed 0.11.0 on both Macs where this was looked at, on Dec 27, 2026. The log helper stays as it is, unless it was installed before 0.11.0: then install it once more, as the next paragraph says.

**The update from 0.10.2 to 0.11.0 keeps the signature,** and macOS kept what it had allowed 0.10.2 on both Macs where this was looked at, on Dec 26, 2026. **An account that uses the log helper installs it once more after the update,** with `RateCue log-helper install` and an administrator's name and password: 0.11.0 reads the level that Music gives a track, and no earlier helper relays that record. Until then 0.11.0 works as 0.10.2 did. It shows no arrow for such a track, and the device's depth goes by the track alone.

**The update from 0.10.1 to 0.10.2 keeps the signature,** and macOS kept what it had allowed 0.10.1 on both Macs where this was looked at, on Dec 26, 2026. The log helper stays as it is, unless it was installed before 0.9.5: then install it once more, as the paragraph on 0.9.5 says.

**The update from 0.10.0 to 0.10.1 keeps the signature,** and macOS kept what it had allowed 0.10.0 on both Macs where this was looked at, on Dec 26, 2026. The log helper stays as it is, unless it was installed before 0.9.5: then install it once more, as the paragraph on 0.9.5 says.

**The update from 0.9.5 to 0.10.0 keeps the signature,** and macOS kept what it had allowed 0.9.5 on both Macs where this was looked at, on Dec 25, 2026. The log helper stays as it is, unless it was installed before 0.9.5: then install it once more, as the next paragraph says.

**The update from 0.9.4 to 0.9.5 keeps the signature,** and macOS kept what it had allowed 0.9.4 on the same two Macs, on Dec 24, 2026. **An account that uses the log helper installs it once more after the update,** with `RateCue log-helper install` and an administrator's name and password: the helper relays the records it was told of when it was installed, and 0.9.5 reads one that the helper of 0.9.4 does not relay. Until then 0.9.5 works as 0.9.4 did.

**The update to 0.9.4 changes the signature.** 0.9.4 is the first download signed with a Developer ID and notarized. macOS identifies it by a requirement that no earlier download meets, so expect to give RateCue its access again. Approve the Automation prompt when RateCue first reads Music. If you use the panel readers, give the Accessibility access again: from 0.9.4 the menu says when it is missing and leads to where it is given. The log helper, if you installed it, is kept. The downloads from 0.9.4 on share this signature.

Seen on Dec 23, 2026, on a MacBook Air with macOS 27.3.1, where a build signed this way replaced 0.9.3 from a standard account: the log helper's feed stayed live, the login item stayed on, and the Accessibility access was not enabled. macOS's record for RateCue had been reset before that install, so this does not show what the update alone does. On a Mac mini with macOS 27.3.1, where nothing was reset, the 0.9.4 download replaced 0.9.3 that evening and the access was kept, as the list below says.

Accessibility access, if you gave it, does not always come through an update. After one, choose **Music Evidence → Accessibility Access…**. If it says that access is not enabled, give it again. On macOS 27.3 follow [Accessibility access on macOS 27.3](#accessibility-access-on-macos-273).

Both outcomes have been seen on one Mac mini, in eighteen updates: two on Dec 14, 2026, one on Dec 15, two on Dec 18, one each on Dec 20 and Dec 21, two on Dec 23, one each on Dec 24 and Dec 25, three on Dec 26 and four on Dec 27. It had macOS 27.3 for the first eight and 27.3.1 for the last ten.

- **0.8.3 replaced 0.8.2, and the access was lost.** macOS still had the entry for 0.8.2 and did not take it for 0.8.3.
- **0.8.4 replaced 0.8.3, and the access was kept.** It had been given to 0.8.3 that afternoon under **System & App Protection Override**, with Music as the app to control. RateCue said that access was enabled, and it still said so a day later. Nothing was given again. Music was read without the Automation prompt too. The first panel read with that access, on Dec 15, brought up a question from macOS: see [Accessibility access on macOS 27.3](#accessibility-access-on-macos-273).
- **0.8.5 replaced 0.8.4, and the access was kept.** The two downloads share a signature. Music had been changed to **Always** for RateCue an hour before, and was playing. RateCue said that access was enabled ten seconds after it started, and it still said so on Dec 18. Nothing was given again, and macOS went on reporting the access as allowed, as it had since the change to **Always**. Music was read without the Automation prompt, and the settings were kept. No panel read has been seen since that update.
- **0.9.0 replaced 0.8.5, and the access was kept.** In two updates on Dec 18: a build of the 0.9.0 source replaced the 0.8.5 download in the morning, and the 0.9.0 download replaced that build at night. All three share a signature. Each time RateCue said that access was enabled at its first reading, and it still said so the next morning. Nothing was given again. Music was read without the Automation prompt, and the settings were kept. No panel read has been seen with 0.9.0.
- **0.9.1 replaced 0.9.0, and the access was kept.** On Dec 20, from the download, with Music paused. The two share a signature. RateCue said that access was enabled at its first reading, 19 seconds after it started. Nothing was given again. Music was read without the Automation prompt, and the settings were kept. No panel read has been seen with 0.9.1.
- **0.9.2 replaced 0.9.1, and the access was kept.** On Dec 21, from the download, with Music paused. The two share a signature. RateCue said that access was enabled at its first reading, 19 seconds after it started. Nothing was given again. Music was read without the Automation prompt, and the settings were kept. No panel read has been seen with 0.9.2.
- **0.9.3 replaced 0.9.2, and the access was kept.** On Dec 23, from the download, with Music paused. The two share a signature. RateCue said that access was enabled at its first reading, 15 seconds after it started. Nothing was given again. Music was read without the Automation prompt, and the settings were kept. No panel read has been seen with 0.9.3.
- **0.9.4 replaced 0.9.3, and the access was kept.** On Dec 23, from the download, with Music paused. The signature changed, to the Developer ID's. RateCue said that access was enabled at its first reading, 51 seconds after it started. Nothing was given again. Music was read from the first second, and the settings were kept.
- **0.9.5 replaced 0.9.4, 0.10.0 replaced 0.9.5, 0.10.1 replaced 0.10.0, 0.10.2 replaced 0.10.1, 0.11.0 replaced 0.10.2, 0.11.1 replaced 0.11.0, 0.11.2 replaced 0.11.1, 0.11.3 replaced 0.11.2, 0.11.4 replaced 0.11.3, and 0.11.5 replaced 0.11.4, and the access was kept each time.** On Dec 24, on Dec 25, three times on Dec 26, four times on Dec 27 and on Dec 28, from the downloads, with Music playing, or paused at the update to 0.11.2. The eleven share a signature. RateCue said that access was enabled at its first reading, and nothing was given again. The settings were kept, but for the two that 0.10.0 no longer has. A MacBook Air with macOS 27.3.1 kept its access through the same ten updates.

Why the first was lost and the others kept is not known. The signature of the download changed in the first two: the downloads 0.8.0 to 0.8.3 each have a signature of their own, and 0.8.4 carries the one the downloads up to 0.7.0 share. 0.8.5 carries it too, so the third update left the signature as it was. 0.9.0 carries it as well, and so did the build between, so the two updates of Dec 18 left it as it was too. 0.9.1 carries it, so the update of Dec 20 did the same. 0.9.2 and 0.9.3 carry it too, so the update of Dec 21 and the first of Dec 23 did as well. 0.9.4 changed it once more, and 0.9.5 to 0.11.6 carry the signature of 0.9.4. That the access came through the updates that kept the signature does not show that the signature is why: the second update changed it and kept the access as well, and so did the update to 0.9.4. What macOS logged at the update of Dec 20 points the same way. It still held the entry it made for 0.8.3, found that 0.9.1 did not match it, and answered no for that entry. It answered yes for its newer record of RateCue, the kind that lists the apps RateCue may control, and RateCue had the access. For Automation it checked the signature, and the signature matched. At the update to 0.9.3 it logged all of that again, and at the update of Dec 21 the same two answers about the access. Before macOS 27.3 the access was lost with an update: the notes for 0.8.3 record that on a MacBook Air with macOS 27.2.1. The [developer guide](DEVELOPER-ENGINEER.md#music-panel-estimates) has what macOS logged each time.

### Updating to 0.5.0 from an earlier version

RateCue has had a new identifier since 0.5.0, `org.ratecue.RateCue`. This section is for anyone updating from 0.4.1 or earlier, to 0.5.0 or to a later version. macOS treats an app with a new identifier as a new app, so it asks again for what you allowed before. Your settings are copied over the first time the new version runs. You do three things yourself, once:

1. **Music.** When macOS asks whether RateCue may control Music, click **Allow**. Until you do, no format appears.
2. **Accessibility**, only if you use **Automatically Read Music Panel**. In the RateCue menu choose **Music Evidence → Accessibility Access…**, then **Request Access**, and turn RateCue on in the list macOS shows. An entry for RateCue that is already turned on in that list is the earlier version's and does not count for this one. On macOS 27.3 the list is another one. From 0.9.4 **Accessibility Access…** has **Open System Settings** there in place of **Request Access**, and it opens that list: see [Accessibility access on macOS 27.3](#accessibility-access-on-macos-273).
3. **Launch at Login**, only if you use it. Turn it on again in the RateCue menu.

If you saved a model key in **Developer Mode**, macOS may also ask once whether RateCue may use it. Choose **Always Allow**.

The earlier version's copy of your settings and its permission grants stay on the Mac and do nothing. To remove them, run these in Terminal **after the new version has run once**, since that first run is when your settings are copied. They do not touch the settings the new version uses:

```sh
defaults delete org.damon.BitStreamManager
tccutil reset All org.damon.BitStreamManager
```

Do not run a version before 0.5.0 and this one at the same time. macOS lets both open, because their identifiers differ, and each would change your DAC's setting.

### Checking for a newer version

To find out whether there is a newer version, choose **Check for Updates…** in the RateCue menu. If there is one, RateCue offers to open its download page. It does not download or install anything itself. Turn on **Check for Updates Automatically** to have RateCue look once a day and add a line to its menu when a newer version is out. Both are new in 0.4.0; in 0.3.0 and earlier, look at the [releases page](https://github.com/troylefevre65/RateCue/releases).

## Uninstalling

1. If you installed the log helper, remove it first: choose **Music Evidence → Log Helper…** and **Remove Log Helper…**, with an administrator's name and password. It is a system service, and is not removed with the app.
2. In the RateCue menu, turn off **Launch at Login**, then choose **Quit RateCue**.
3. Move **RateCue** from Applications to the Trash.

If the app is already gone and the log helper is still there, an administrator can run `sudo launchctl bootout system/org.ratecue.logfeed`, then `sudo rm /Library/LaunchDaemons/org.ratecue.logfeed.plist` and `sudo rm -r "/Library/Application Support/RateCue"`.

That removes the app. To also remove its settings, its status file, the stream labels it keeps and its permission grants, run these in Terminal:

```sh
defaults delete org.ratecue.RateCue
rm -rf ~/Library/Application\ Support/RateCue
tccutil reset All org.ratecue.RateCue
```

If you ever ran a version before 0.5.0, it kept the same things under its own identifier. Remove those too:

```sh
defaults delete org.damon.BitStreamManager
tccutil reset All org.damon.BitStreamManager
```

Your DAC keeps whatever setting it last had. Change it in Audio MIDI Setup if you want a different one.

RateCue Remote's helper is a program of its own, and stays. [Its page](https://github.com/troylefevre65/RateCue-Remote/blob/main/INSTALL.md#removing) says how it is removed.

## If something goes wrong

- **macOS says it could not verify RateCue.** That is a download before 0.9.4, which is not notarized. Dismiss the message, open **System Settings → Privacy & Security**, scroll down to the note that RateCue was blocked, click **Open Anyway**, and confirm. You do this once. If your account on the Mac is not an administrator, macOS asks for credentials along the way, and you may have to do it from an administrator account, as two lines below. From 0.9.4 the download is notarized and this should not come up. If it does, check the download as in [Checking the download](#checking-the-download-optional).
- **There is no "Open Anyway" button, with a download before 0.9.4.** Try to open RateCue once more so that macOS records the block, then look again in **Privacy & Security**. Or remove the download flag in Terminal: `xattr -dr com.apple.quarantine /Applications/RateCue.app`
- **A download before 0.9.4 will not open from an account that is not an administrator.** When macOS asks for credentials, enter an administrator's name and password. If RateCue still does not open, sign in to an administrator account on the same Mac, open RateCue from Applications there and approve it as in step 3, then go back to your own account and open it. The second way is the one that has been seen to work, on Dec 5, 2026 with 0.4.1 on a MacBook Air. From a standard account macOS asked for credentials, they were entered, and RateCue did not open. Once it had been opened from an administrator account, it opened from the standard account too. It is not known whether the credentials were entered correctly, and they were not tried a second time, so entering them correctly may be all that is needed. This has been seen on that one Mac.
- **Every track stays an amber estimate, and the menu says `⚠ Formats Stay Estimates: This Account Is Not an Administrator…`.** Your account is a standard one, and macOS lets only an administrator account read the system log. Choose that line and install the log helper, or use an administrator account: see [The log helper](#the-log-helper-for-an-account-that-is-not-an-administrator). Seen on Dec 10, 2026 with 0.7.0 on a MacBook Air running macOS 27.2.1.
- **No format appears.** Check that **Monitor Apple Music** is on and that Music is playing. Then check **System Settings → Privacy & Security → Automation** and make sure Music is enabled under RateCue.
- **Request Access shows nothing, or the Accessibility list in System Settings is empty.** On macOS 27.3 RateCue is given access under **Privacy & Security → System & App Protection Override**, for Music only: see [Accessibility access on macOS 27.3](#accessibility-access-on-macos-273). Seen on Dec 14, 2026 with 0.8.3 on a Mac mini running macOS 27.3. From 0.9.4 **Accessibility Access…** has **Open System Settings** on macOS 27.3, which opens that pane, and no **Request Access**.
- **macOS asks whether RateCue may temporarily control Music.** The question is **Allow “RateCue.app” to temporarily control “Music.app”?**. RateCue is reading Music's Lossless panel, and on macOS 27.3 Music is at **Ask First** for it. **Allow Until Tomorrow** lets it read. [Accessibility access on macOS 27.3](#accessibility-access-on-macos-273) says what the question means and how to stop it.
- **Accessibility Access… says that macOS has not let RateCue reach Music.** From 0.8.5. macOS refused RateCue's last panel read while it reports the access as enabled. On macOS 27.3 that is the question above, waiting for an answer: look for it, or change Music to **Always**. RateCue goes by its last read, so this can stand for some minutes after you answered.
- **The DAC changes twice, or ends on the wrong rate.** Another app may be switching it as well. If the RateCue menu shows **⚠ LosslessSwitcher Is Running…**, quit LosslessSwitcher, or turn off **MIDI Setup Switcher** and let RateCue only show the format.
- **The DAC does not change.** Check that your DAC is the one selected under **Select Output Device**, and that Music is playing through it. RateCue does not reroute audio.
- **Something else.** See [Troubleshooting](README.md#troubleshooting) in the README, or [open an issue](https://github.com/troylefevre65/RateCue/issues).

## Checking the download (optional)

```sh
shasum -a 256 ~/Downloads/RateCue-*.zip
```

Compare the result with the SHA-256 on the release page.

From 0.9.4 the app is notarized, and macOS can be asked what it makes of the copy in Applications:

```sh
spctl --assess --type execute -vv /Applications/RateCue.app
```

It answers `accepted` and `source=Notarized Developer ID`.

## Building it yourself

See [Build and run](README.md#build-and-run) in the README.
