# Installing RateCue

RateCue is a menu bar app. Installing it is a download and one approval. It adds no audio driver and no background service, and it never sits in the audio path.

**You need** a Mac with macOS 15 or later, Apple silicon or Intel, and the Music app. A DAC is optional: without one, RateCue still shows what is playing.

## Install

1. Download `RateCue-0.2.1.zip` from the [0.2.1 release](https://github.com/troylefevre65/RateCue/releases/tag/v0.2.1) and double-click it to unzip.
2. Drag **RateCue** into your **Applications** folder and open it.
3. macOS will say it could not verify RateCue. That is expected: this preview is not notarized by Apple. Dismiss the message, open **System Settings → Privacy & Security**, scroll down to the note that RateCue was blocked, click **Open Anyway**, and confirm. You do this once.
4. RateCue appears in the menu bar, not in the Dock. Click it and turn on **Monitor Apple Music**.
5. macOS asks whether RateCue may control Music. Click **Allow**. RateCue uses this to read what is playing.

Play something. The menu bar shows the format, for example `44.1 kHz / 24-bit`. It is green when Music's own decoder has confirmed it, and amber with `≈` while it is still an estimate, which usually lasts a second or two after a track starts.

## Let your DAC follow the music (optional)

1. In the RateCue menu, open **Select Output Device** and choose your DAC.
2. Turn on **MIDI Setup Switcher (Experimental)**.

From then on, when a track's sample rate or bit depth differs from the DAC's current setting, RateCue changes the setting, as you would by hand in Audio MIDI Setup. Turn the switcher off to stop. Nothing is changed while it is off.

To have RateCue start with your Mac, turn on **Launch at Login** in its menu.

## What macOS will ask for

| Permission | When | What it is for |
|---|---|---|
| Automation (Music) | The first time you turn on **Monitor Apple Music** | Reading the playback state and each track's sample rate from Music |
| Accessibility | Only if you turn on **Music Evidence → Automatically Read Music Panel (Experimental)** | Reading the format shown in Music's own Lossless panel |
| Camera and Microphone | Only for the hardware verification features, which are off and need a calibrated profile that this preview does not include | Watching a DAC's indicator lights and listening for its relay |

RateCue does not use the network. The one exception is **Developer Mode**, which is off by default and talks to a model server only if you set one up.

## Updating

Quit RateCue from its menu, replace the app in Applications with the new one, and open it. Your settings are kept. macOS may ask you to approve the new version the same way as in step 3.

## Uninstalling

1. In the RateCue menu, turn off **Launch at Login**, then choose **Quit RateCue**.
2. Move **RateCue** from Applications to the Trash.

That removes the app. To also remove its settings, its status file and its permission grants, run these in Terminal:

```sh
defaults delete org.damon.BitStreamManager
rm -rf ~/Library/Application\ Support/RateCue
tccutil reset All org.damon.BitStreamManager
```

Your DAC keeps whatever setting it last had. Change it in Audio MIDI Setup if you want a different one.

## If something goes wrong

- **There is no "Open Anyway" button.** Try to open RateCue once more so that macOS records the block, then look again in **Privacy & Security**. Or remove the download flag in Terminal: `xattr -dr com.apple.quarantine /Applications/RateCue.app`
- **No format appears.** Check that **Monitor Apple Music** is on and that Music is playing. Then check **System Settings → Privacy & Security → Automation** and make sure Music is enabled under RateCue.
- **The DAC does not change.** Check that your DAC is the one selected under **Select Output Device**, and that Music is playing through it. RateCue does not reroute audio.
- **Something else.** See [Troubleshooting](README.md#troubleshooting) in the README, or [open an issue](https://github.com/troylefevre65/RateCue/issues).

## Checking the download (optional)

```sh
shasum -a 256 ~/Downloads/RateCue-0.2.1.zip
```

Compare the result with the SHA-256 on the release page.

## Building it yourself

See [Build and run](README.md#build-and-run) in the README.
