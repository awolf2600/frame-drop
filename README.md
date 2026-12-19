<div align="center">

<img src="docs/icon.png" width="128" alt="">

# Frame Drop

Drag files onto your Steam Frame from a Mac, over a USB-C cable.

<a href="https://github.com/awolf2600/frame-drop/releases/latest/download/Frame-Drop.zip"><img src="docs/download.svg" width="280" alt="Download for Mac"></a>

Needs a Mac with Apple silicon and macOS 14 or later

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/window-dark.png">
  <img src="docs/window-light.png" width="510" alt="The Frame Drop window, sending a file to a connected Steam Frame">
</picture>

</div>

## Install

1. [Download Frame Drop](https://github.com/awolf2600/frame-drop/releases/latest/download/Frame-Drop.zip) and open the zip file.
2. Drag **Frame Drop** into your **Applications** folder, then open it.
3. macOS will say it can't check the app. Click **Done**.
4. Open **System Settings › Privacy & Security**, scroll down and click **Open Anyway**.

macOS asks because Frame Drop isn't signed with a paid Apple developer account.

To update later, choose **Frame Drop › Check for Updates…**

## Connect your Steam Frame

You only do this once for each headset.

1. In the headset, turn on **Steam Settings › System › Enable Developer Mode**.
2. Plug the headset into your Mac with a USB-C cable that carries data, not a charge-only one.
3. In Frame Drop, click **Pair…**
4. In the headset, open **Steam Settings › Developer › Pair new host** and approve your Mac.

If macOS asks whether Frame Drop can find devices on your local network, click **Allow**. The headset shows up as a small network over the cable.

## What it does

- Sends files and whole folders, and carries on with the rest if the cable comes out
- Asks before replacing anything that's already on the headset
- Shows the headset's battery and free space
- Deletes files you sent, and makes new folders
- Opens a terminal on the headset, and puts it to sleep, restarts it or shuts it down
- Shows you every command it runs

## How it works

Frame Drop is a native Swift app that uses the tools already on your Mac. The headset shows up as a small network over the USB cable, and files are sent with `rsync` over SSH. A half-sent file never shows up as a finished one, and files that already arrived aren't sent again after an interruption.

[Read the technical details](docs/HOW-IT-WORKS.md)

## Privacy

Frame Drop only talks to your headset, over the cable. The one exception is **Check for Updates…**, which asks GitHub for the newest version, and only when you click it. There are no accounts and no tracking.

Pairing creates a key on your Mac that can open files and run commands on the headset. To take it off the headset, choose **Headset › Unpair Headset…**

## More

[Build it yourself or run the tests](docs/DEVELOPMENT.md)

Frame Drop is free to use, change and share under the [MIT license](LICENSE). Updates are handled by [Sparkle](https://sparkle-project.org).

This is an unofficial app. It isn't made or endorsed by Valve.
