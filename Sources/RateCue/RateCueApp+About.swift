// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import RateCuePlatform
import RateCuePolicy

// About RateCue, RateCue Help and Credits.
extension RateCueApp {
    @objc func showAbout() {
        do {
            let info = try AppInformation()
            let credits = try AppInformation.credits()
            let formatted = NSAttributedString(
                string: credits,
                attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)]
            )
            NSApp.activate()
            NSApp.orderFrontStandardAboutPanel(options: [
                .applicationName: info.name,
                .applicationVersion: info.version,
                .version: info.build,
                .credits: formatted
            ])
        } catch {
            alert("About RateCue is unavailable", detail: error.localizedDescription)
        }
    }

    @objc func showHelp() {
        alert("RateCue Help", detail: """
            Getting started
            Open Music, turn on Monitor Apple Music, and pick your output under Select Output Device. Allow Music Automation when macOS asks; if you declined, enable it in System Settings > Privacy & Security > Automation.

            Reading the display
            Green, such as 96 kHz / 24-bit, means the format is confirmed: by Music's own decoder for a streamed track, or by the file header for an authorized local file. Amber with ≈ is an estimate, and — means unknown. A lossy stream shows its rate and the word lossy, or Dolby Atmos when Music is playing that mix of the track. Green describes what Music is decoding. It does not prove what reaches your DAC.

            Up Next
            Music buffers the next track early. Up Next shows the format it has chosen (buffered) or the best one on offer (queued) before the track starts.

            Matching your DAC
            MIDI Setup Switcher (Beta) sets the selected device's sample rate, and with Match Bit Depth its bit depth, when a track's confirmed format differs. \(DepthRoom.optionTitle), off by default, is for the tracks Music turns down or up, as it does with a station's. Their samples may then need more precision than the recording's bit depth, so RateCue selects at least \(DepthRoom.bitDepth)-bit output for them when available, to reduce the risk of losing precision. The device is then not at the track's own bit depth. A track Music leaves alone keeps its own. When Music drops a track to a lossy stream because its data comes too slowly, the device is left as it is. Switch Ahead of Track Change makes that change just before the predicted end of the current track, or as soon as Music is told to skip to the next one or go back to the one before, and Pause Music While the Device Switches pauses Music a tenth of a second before the track's end for the change made there, and starts it at the next track once the device has changed. Switch for the Stream Music Steps Up To is for a track Music starts in a lesser stream than the best it lists: the device is set for the best one from the start, so it does not change when Music switches to that stream some seconds in.

            Alerts and sound effects
            Keep Alerts Off the Output Device is on by default. When macOS plays its alerts and sound effects through the device you chose under Select Output Device, RateCue sends them to this Mac's built-in output, and leaves them there. Turn the option off to hear alerts through that device.

            Other switchers
            If LosslessSwitcher is running while RateCue's switching is on, the menu says so. It changes the device's sample rate too, and with both switching, each can undo the other's change. Use one of them. RateCue does not quit other apps.

            Presentation Mode
            Keeps the display awake while Music is playing, so the screen saver does not start and the screen does not lock on its own. It needs Monitor Apple Music.

            Updates
            Check for Updates asks GitHub for RateCue's releases and tells you whether there is a newer one. It installs nothing: the new version is a download that replaces the app in Applications. Check for Updates Automatically does the same once a day and adds a line to this menu when there is one.

            Diagnostics
            Advanced Diagnostics holds the evidence behind the display, the device's formats, how much of the processor and of memory RateCue is using, session logs, and tools for local test files. Copy Diagnostics puts a summary on the clipboard.

            Command line
            The app's executable is also a CLI. Run it with --help for the commands.
            """)
    }

    @objc func showCredits() {
        do {
            alert("RateCue Credits", detail: try AppInformation.credits())
        } catch {
            alert("Credits are unavailable", detail: error.localizedDescription)
        }
    }
}
