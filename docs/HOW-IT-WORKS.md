# How usb2frame works

usb2frame is a native Mac app written in Swift. It doesn't have its own file transfer code. It runs tools that come with macOS (`rsync`, `ssh`, `ssh-keygen`, `ssh-keyscan`, `curl` and `ipconfig`) and shows what they're doing.

To see the exact commands as they run, click the terminal button in the app or choose **Window › Commands**.

## Sending files with rsync

A typical transfer runs this:

```sh
/usr/bin/rsync -rlptW --progress --partial-dir=.frame-drop-partial --exclude .DS_Store \
  -e "/usr/bin/ssh -F <settings file>" \
  "Level pack.zip" "frame:'/home/steamos/Downloads/Level pack.zip'"
```

| Option | Why it's there |
| --- | --- |
| `-r` | Copies folders with everything in them |
| `-l` | Copies symbolic links as links |
| `-p` `-t` | Keeps permissions and dates |
| `-W` | Sends whole files. Comparing old and new pieces only helps on slow connections. Left out when a folder has a file that didn't finish, so `rsync` can reuse the part that arrived |
| `--progress` | Reports progress, which the app reads for the progress bar, speed and time left |
| `--partial-dir=.frame-drop-partial` | Keeps a file that didn't finish in a hidden folder next to where it was going, instead of throwing it away. Left out if **Resume interrupted sends** is turned off in **Settings** |
| `--exclude .DS_Store` | Leaves out Finder's hidden files |
| `--ignore-times` | Added when you choose **Replace** for a file, so it's sent even if the size and date match |

**Before sending,** usb2frame checks that the folder still exists, that there's enough room, and whether something with that name is already there. If there is, it asks you what to do.

**While sending,** `rsync` writes to a temporary name and renames the file once it's complete, so a half-sent file never appears under its real name.

**If the cable comes out,** the list says the transfer is paused and the icon turns red with an X, straight away. The transfer runs again when the headset reconnects. The icon is red whenever the headset isn't connected, and if you drag something onto the window then, the headset shakes its head. `rsync` skips files that already arrived, because their size and date match.

A file that was cut off partway picks up where it stopped. On its own, it's sent with `--append --partial` straight to the part in `.frame-drop-partial`, so only what's missing goes over the cable and the headset just adds it to the end. Then usb2frame moves the finished file into place. macOS's `rsync` uses an older protocol version, where `--append` also checks the whole file once it's done, the earlier part included, and sends it again in full if it doesn't match. Inside a folder, `rsync` checks the part against the original and sends only the rest. While it gets going, the list says **Picking up where it left off**.

When the cable comes out, `rsync` on the headset doesn't find out that the Mac is gone, and keeps waiting with the part it received. The headset only notices about 25 seconds later. So before each send, usb2frame stops any of its own `rsync` processes still running on the headset with `pkill`, which makes them save what they have. One that's stuck writing to the old connection and hasn't stopped after 3 seconds is killed; what it received is already in the hidden folder.

**If nothing arrives for 30 seconds** short of the end, usb2frame stops `rsync` and tries once more from where it got to. If that stalls too, the transfer is marked as failed so you can try again yourself. A folder that's rebuilding a big file from its part gets 90 seconds.

**Turning off Resume interrupted sends** in **Settings** leaves out `--partial-dir`, so a file that's cut off is thrown away and sent whole next time. A part left on the headset from before is deleted once the send is done.

The same goes for a send you stop and then try again. If you remove a stopped send from the list, usb2frame deletes its partial copy from the headset.

**If you quit with a send unfinished,** usb2frame remembers it: where the original is on your Mac, where it was going, and the headset it went to. It keeps that in `~/Library/Application Support/usb2frame/Unfinished sends.json` while part of the send may be on the headset. The next time that headset connects, usb2frame checks which of those parts are still there and puts each one back in the list with **Resume** and **Delete from Frame**. It also looks through the headset's home folder, apart from hidden folders like `.steam` and `.local` and at most five folders deep, for any other `.frame-drop-partial` folders, such as ones left by an older version. It leaves out anything changed in the last minute, which may still be arriving. A part it has no record of shows with **Find Original…**, which lets you pick the file on your Mac and picks up from there. To keep a wrong pick from landing under the name on the headset, it only accepts something with the same name. Even then, if the part isn't the start of the file you picked, the whole-file check above catches it and the file is sent again in full.

**Delete from Frame** deletes the part in the hidden folder. For a folder, it deletes the whole folder, including the files that finished, if the send made it. If the send went into a folder that was already there, only the unfinished parts are deleted, and everything else in that folder stays.

Transfers run one at a time, since they share one cable. Nothing is compressed, because most large files already are. In testing, it sent files at about 39 MB/s with the headset connected at USB 2 speed.

## Sending from Finder

**Send to Steam Frame** is a macOS service, listed under `NSServices` in the app's `Info.plist`. Finder hands the selected files and folders to usb2frame, which sends them to the folder chosen in its window, as if they had been dropped there. If usb2frame isn't open, macOS opens it first, and it gives the headset a few seconds to connect. If the headset isn't connected, it says so instead.

It's off at first. **Show Send to Steam Frame in Finder** in **Settings** turns it on and off with the same setting as the list under **Keyboard Shortcuts › Services** in System Settings, which macOS keeps in its `pbs` preferences.

## Finding the headset

There's no Wi-Fi involved. When the Frame is plugged in, it shows up on the Mac as a USB network adapter.

1. usb2frame looks through the Mac's USB devices for one made by Valve that has a network connection. It looks every 1.5 seconds, and every quarter second for a little while after something is plugged in or the headset turns up, so each step of connecting is noticed quickly.
2. The headset gives the Mac an address on that small network, so the headset is the DHCP server. `ipconfig getoption <interface> server_identifier` returns its address.
3. `ssh-keyscan` asks for the headset's SSH host key, which is how usb2frame tells one headset from another.

If the headset is plugged in but not on USB, the Mac can still tell that something is in the port. That's how the app knows to say it's asleep or off.

## Pairing

Pairing uses a service that's part of Developer Mode on the headset. It listens on port 32000.

1. `ssh-keygen` makes a 3072-bit RSA key the first time. The service doesn't accept other kinds.
2. usb2frame waits for the service to answer at `/properties.json`.
3. It sends the public half of the key to `/register`. The headset shows a prompt, and nothing happens until someone approves it there.
4. Once approved, the headset turns on SSH. usb2frame remembers the headset's host key and checks that it can sign in.

Unpairing takes the key back out of `~/.ssh/authorized_keys` on the headset.

## Connecting with SSH

usb2frame writes a temporary SSH settings file each time it connects, and deletes it when you quit. Your own SSH settings and keys in `~/.ssh` are never read or changed.

- Only usb2frame's own key is used, and passwords are turned off.
- The headset has to present the same host key it had when you paired it.
- One shared connection stays open, so each file doesn't need its own sign-in.
- A check every 4 seconds notices when the headset stops answering.

Everything else is a short shell script run over that connection: reading free space and battery, making folders, and deleting files.

**Deleting** only works on something this copy of usb2frame just sent to that headset. It stops if a different kind of item has taken the name since, and it isn't offered for a folder that was merged into an existing one.

**Sleep** asks Steam to act as if the power button was pressed. **Restart** and **Shut Down** use helper scripts that come with SteamOS, so no password is needed.

## What's stored on your Mac

Everything is in `~/Library/Application Support/usb2frame`, in a folder only your account can open:

- `id_rsa` and `id_rsa.pub`, the key made for pairing
- `headsets`, the list of paired headsets

usb2frame used to be called Frame Drop. The first time it opens, it moves `~/Library/Application Support/Frame Drop` here, so headsets paired before stay paired. A few names that other things depend on keep the old name: the bundle ID `local.frame-drop`, so earlier copies can update and keep their settings, and the hidden `.frame-drop-partial` folder on the headset, so sends left unfinished by earlier versions can still be resumed.

The key has no passphrase. Anyone who copies it can sign in to your headset, over Wi-Fi as well as the cable, until you unpair it.

## Updates

Updates use [Sparkle](https://sparkle-project.org), which reads `appcast.xml` from the latest GitHub release. It does that when you choose **Check for Updates…**, and each time usb2frame opens if **Check for updates when usb2frame opens** is turned on in **Settings**. That's off at first, and Sparkle's own schedule is always off.

**Check for Updates…** asks quietly and shows the answer in its window. If there's a newer version, **Update…** opens Sparkle's own window, which shows what's new, downloads the update and reopens usb2frame. A check when usb2frame opens says nothing unless there's a newer version you haven't chosen to skip.

Both the list and the download have to be signed with the right Ed25519 key, or usb2frame refuses them.
