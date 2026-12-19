# Frame Drop

A small Mac app that sends files to a Steam Frame over a USB-C cable. Plug the headset in, pick a folder, and drop files or folders on the window.

- It finds the Frame on USB by itself, and puts unfinished transfers back in line if the cable comes out.
- It asks before replacing anything already on the Frame.
- The trash button next to a finished transfer deletes the copy on the Frame. The original on your Mac isn't touched.
- Pick New folder… at the bottom of the Send to list to make a folder on the Frame and send files to it.
- The Headset menu can also make a new folder, open a terminal on the headset, and put it to sleep, restart it or shut it down.
- Pair each headset once, by approving this Mac inside the headset. It needs Developer Mode, and no password.
- It tells headsets apart by their SSH host keys, so you can pair more than one.
- It can tell when the headset is still plugged in but asleep or off.
- The terminal button (or Window › Commands) lists every command it runs, as it runs them. The list is never saved.
- Files go over with `rsync` through SSH, so an interrupted copy never looks like a finished file.

## Pairing

Frame Drop makes its own key the first time and asks the headset's pairing service (part of Valve's Developer Mode, port 32000) to accept it. The headset shows a prompt while Steam Settings › Developer › Pair new host is open. The key and the list of paired headsets are in `~/Library/Application Support/Frame Drop`. Nothing in `~/.ssh` is read or changed.

Anyone with that key can open files and run commands on the headset. Headset › Unpair Headset takes the key off it.

## Build

`./build.sh` puts "Frame Drop.app" in `~/Applications`. It needs Xcode.

## Test

- `./test.sh` runs the transfer code against folders on this Mac, and pairs with stand-in headsets (`Tests/fake-headset.py`). No headset needed, but it does need Python 3.
- `./test.sh --live` sends to a temporary folder on a plugged-in Frame, compares checksums and deletes it.
