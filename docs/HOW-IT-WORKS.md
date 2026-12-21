# How Frame Drop works

Frame Drop is a native Mac app written in Swift. It doesn't have its own file transfer code. It runs tools that come with macOS (`rsync`, `ssh`, `ssh-keygen`, `ssh-keyscan`, `curl` and `ipconfig`) and shows what they're doing.

To see the exact commands as they run, click the terminal button in the app or choose **Window › Commands**.

## Sending files with rsync

A typical transfer runs this:

```sh
/usr/bin/rsync -rlptW --progress --exclude .DS_Store \
  -e "/usr/bin/ssh -F <settings file>" \
  "Level pack.zip" "frame:'/home/steamos/Downloads/Level pack.zip'"
```

| Option | Why it's there |
| --- | --- |
| `-r` | Copies folders with everything in them |
| `-l` | Copies symbolic links as links |
| `-p` `-t` | Keeps permissions and dates |
| `-W` | Sends whole files. Comparing old and new pieces only helps on slow connections |
| `--progress` | Reports progress, which the app reads for the progress bar, speed and time left |
| `--exclude .DS_Store` | Leaves out Finder's hidden files |
| `--ignore-times` | Added when you choose **Replace** for a file, so it's sent even if the size and date match |

**Before sending,** Frame Drop checks that the folder still exists, that there's enough room, and whether something with that name is already there. If there is, it asks you what to do.

**While sending,** `rsync` writes to a temporary name and renames the file once it's complete, so a half-sent file never appears under its real name.

**If the cable comes out,** the transfer goes back in line and runs again when the headset reconnects. `rsync` skips files that already arrived, because their size and date match. A file that was cut off partway starts over.

Transfers run one at a time, since they share one cable. Nothing is compressed, because most large files already are. In testing, it sent files at about 39 MB/s with the headset connected at USB 2 speed.

## Finding the headset

There's no Wi-Fi involved. When the Frame is plugged in, it shows up on the Mac as a USB network adapter.

1. Every 1.5 seconds, Frame Drop looks through the Mac's USB devices for one made by Valve that has a network connection.
2. The headset gives the Mac an address on that small network, so the headset is the DHCP server. `ipconfig getoption <interface> server_identifier` returns its address.
3. `ssh-keyscan` asks for the headset's SSH host key, which is how Frame Drop tells one headset from another.

If the headset is plugged in but not on USB, the Mac can still tell that something is in the port. That's how the app knows to say it's asleep or off.

## Pairing

Pairing uses a service that's part of Developer Mode on the headset. It listens on port 32000.

1. `ssh-keygen` makes a 3072-bit RSA key the first time. The service doesn't accept other kinds.
2. Frame Drop waits for the service to answer at `/properties.json`.
3. It sends the public half of the key to `/register`. The headset shows a prompt, and nothing happens until someone approves it there.
4. Once approved, the headset turns on SSH. Frame Drop remembers the headset's host key and checks that it can sign in.

Unpairing takes the key back out of `~/.ssh/authorized_keys` on the headset.

## Connecting with SSH

Frame Drop writes a temporary SSH settings file each time it connects, and deletes it when you quit. Your own SSH settings and keys in `~/.ssh` are never read or changed.

- Only Frame Drop's own key is used, and passwords are turned off.
- The headset has to present the same host key it had when you paired it.
- One shared connection stays open, so each file doesn't need its own sign-in.
- A check every 4 seconds notices when the headset stops answering.

Everything else is a short shell script run over that connection: reading free space and battery, making folders, and deleting files.

**Deleting** only works on something this copy of Frame Drop just sent to that headset. It stops if a different kind of item has taken the name since, and it isn't offered for a folder that was merged into an existing one.

**Sleep** asks Steam to act as if the power button was pressed. **Restart** and **Shut Down** use helper scripts that come with SteamOS, so no password is needed.

## What's stored on your Mac

Everything is in `~/Library/Application Support/Frame Drop`, in a folder only your account can open:

- `id_rsa` and `id_rsa.pub`, the key made for pairing
- `headsets`, the list of paired headsets

The key has no passphrase. Anyone who copies it can sign in to your headset, over Wi-Fi as well as the cable, until you unpair it.

## Updates

Updates use [Sparkle](https://sparkle-project.org), which reads `appcast.xml` from the latest GitHub release. It does that when you choose **Check for Updates…**, and each time Frame Drop opens if **Check for updates when Frame Drop opens** is turned on in the window that opens. That's off at first, and Sparkle's own schedule is always off.

**Check for Updates…** asks quietly and shows the answer in its window. If there's a newer version, **Update…** opens Sparkle's own window, which shows what's new, downloads the update and reopens Frame Drop. A check when Frame Drop opens says nothing unless there's a newer version you haven't chosen to skip.

Both the list and the download have to be signed with the right Ed25519 key, or Frame Drop refuses them.
