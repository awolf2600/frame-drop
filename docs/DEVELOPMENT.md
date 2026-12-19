# Working on Frame Drop

You need Xcode, and Python 3 for the tests. The first build downloads Sparkle into `build/`.

| Command | What it does |
| --- | --- |
| `scripts/build.sh` | Builds the app and installs it in `~/Applications` |
| `scripts/build.sh --zip` | Makes `build/Frame-Drop.zip` for a release, without installing anything |
| `scripts/test.sh` | Tests transfers and pairing with a stand-in headset |
| `scripts/test.sh --live` | Tests with a real headset that's plugged in and paired. It uses a temporary folder and deletes it afterward |
| `scripts/release.sh "What changed"` | Tests, builds and publishes the current version |

## Releasing a version

1. Change `VERSION` at the top of `scripts/build.sh`.
2. Commit and push.
3. Run `scripts/release.sh "What changed"`. The download button and Check for Updates always give people the latest release.

Releases are signed with a key at `~/.config/frame-drop/update-key`, which isn't in this repo. Keep a copy of it somewhere safe. Without it, apps that are already installed can't update themselves, and people would have to download the next version by hand. If you're working on your own copy of Frame Drop, make your own key and change `UPDATE_KEY` and `UPDATE_FEED` in `scripts/build.sh`.

## How it works

- **Finding the headset:** the Frame shows up as a network adapter on USB. Frame Drop watches for it and tells headsets apart by their SSH host keys.
- **Pairing:** Frame Drop makes its own key and asks the headset's pairing service, which is part of Valve's Developer Mode and uses port 32000, to accept it.
- **Sending:** files go over with `rsync` through SSH, so an interrupted copy never looks like a finished file.
- **What's stored on the Mac:** the key and the list of paired headsets are in `~/Library/Application Support/Frame Drop`. Nothing in `~/.ssh` is read or changed.
- **Updating:** Check for Updates reads `appcast.xml` from the latest release. Frame Drop refuses the list or the download if either isn't signed with the right key. It never checks by itself.
- **Commands window:** lists every command as it runs. The list is never saved.

## Where things are

| Folder | What's in it |
| --- | --- |
| `Sources` | The app |
| `Tests` | The tests and the stand-in headset |
| `scripts` | Building, testing, releasing, getting Sparkle, and drawing the app icon |
| `docs` | This page and the pictures in the README |
