<div align="center">

<img src="docs/icon.png" width="128" alt="">

# usb2frame

Drag files onto your Steam Frame from a Mac, over a USB-C cable.

<a href="https://github.com/awolf2600/usb2frame/releases/latest/download/usb2frame.zip"><img src="docs/download.svg" width="280" alt="Download for Mac"></a>

Needs a Mac with Apple silicon and macOS 14 or later

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/drop-dark.webp">
  <img src="docs/drop-light.webp" width="536" alt="A file is dragged onto the usb2frame window, which lights up. When it's dropped, the icon's arrow drops into the headset again and again while the file is sent to a connected Steam Frame.">
</picture>

</div>

## Install

1. [Download usb2frame](https://github.com/awolf2600/usb2frame/releases/latest/download/usb2frame.zip) and open the zip file.
2. Drag **usb2frame** into your **Applications** folder, then open it.
3. macOS will say it can't check the app. Click **Done**.
4. Open **System Settings › Privacy & Security**, scroll down and click **Open Anyway**.

macOS asks because usb2frame isn't signed with a paid Apple developer account.

To update later, choose **usb2frame › Check for Updates…**, or turn on **Check for updates when usb2frame opens** in **usb2frame › Settings…**

## Connect your Steam Frame

You only do this once for each headset.

1. In the headset, turn on **Steam Settings › System › Enable Developer Mode**.
2. Plug the headset into your Mac with a USB-C cable that carries data, not a charge-only one.
3. In usb2frame, click **Pair…**
4. In the headset, open **Steam Settings › Developer › Pair new host** and approve your Mac.

If macOS asks whether usb2frame can find devices on your local network, click **Allow**. The headset shows up as a small network over the cable.

## What it does

- Sends files and whole folders, and picks up where it left off if the cable comes out, even after quitting
- Sends from Finder too: right-click files or folders and choose **Send to Steam Frame** (turn it on in **Settings**)
- Asks before replacing anything that's already on the headset
- Shows the headset's battery and free space
- Deletes files you sent, and makes new folders
- Opens a terminal on the headset, and puts it to sleep, restarts it or shuts it down
- Shows you every command it runs

<table>
<tr>
<td width="50%" valign="top">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/conflict-dark.webp">
  <img src="docs/conflict-light.webp" alt="A file that's already on the headset is dropped again. usb2frame offers Replace, Keep Both and Skip, and Keep Both sends it as Level pack 2.zip.">
</picture>
If something with the same name is already there, choose whether to replace it, keep both or skip it.
</td>
<td width="50%" valign="top">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/delete-dark.webp">
  <img src="docs/delete-light.webp" alt="The trash button next to a sent file is clicked. usb2frame asks first, then deletes the file from the headset.">
</picture>
Delete something you sent from the headset. usb2frame asks first.
</td>
</tr>
</table>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/commands-dark.png">
  <img src="docs/commands-light.png" alt="The Commands window, listing the ssh and rsync commands usb2frame ran to check for room, send a file and delete one.">
</picture>

The Commands window lists every command as it runs. Click the terminal button in the window, or choose **Window › Commands**.

## How it works

usb2frame is a native Swift app that uses the tools already on your Mac. The headset shows up as a small network over the USB cable, and files are sent with `rsync` over SSH. A half-sent file never shows up as a finished one, and files that already arrived aren't sent again after an interruption.

[Read the technical details](docs/HOW-IT-WORKS.md)

## Privacy

usb2frame only talks to your headset, over the cable. The one exception is checking for updates, which asks GitHub for the newest version. That only happens when you choose **Check for Updates…**, or each time usb2frame opens if you turn that on in **Settings**. It's off at first. There are no accounts and no tracking.

Pairing creates a key on your Mac that can open files and run commands on the headset. To take it off the headset, choose **Headset › Unpair Headset…**

## More

[Build it yourself or run the tests](docs/DEVELOPMENT.md)

Found a bug, or have an idea? [Open an issue](https://github.com/awolf2600/usb2frame/issues). **Help › usb2frame Help** takes you there too.

usb2frame is free to use, change and share under the [MIT license](LICENSE), except for [the website's 3D model](site/LICENSE.md), which is based on Valve's CAD files. Updates are handled by [Sparkle](https://sparkle-project.org).

This is an unofficial app. It isn't made or endorsed by Valve.
