# Working on usb2frame

You need Xcode, and Python 3 for the tests. The first build downloads Sparkle into `build/`.

For what the app does under the hood, see [How usb2frame works](HOW-IT-WORKS.md).

| Command | What it does |
| --- | --- |
| `scripts/build.sh` | Builds the app and installs it in `~/Applications` |
| `scripts/build.sh --zip` | Makes `build/usb2frame.zip` for a release, without installing anything |
| `scripts/test.sh` | Tests transfers and pairing with a stand-in headset |
| `scripts/test.sh --live` | Tests with a real headset that's plugged in and paired. It uses a temporary folder and deletes it afterward |
| `scripts/release.sh "What changed"` | Tests, builds and publishes the current version |
| `scripts/site.py` | Shows the website at http://localhost:8127 |
| `scripts/make-screenshots.sh` | Records the animations and pictures in `docs` with a stand-in headset. Needs `img2webp` (`brew install webp`) |

## Releasing a version

1. Change `VERSION` at the top of `scripts/build.sh`.
2. Commit and push.
3. Run `scripts/release.sh "What changed"`. The download button and Check for Updates always give people the latest release.

The website, [usb2frame.com](https://usb2frame.com), is published by GitHub whenever something in `site` is pushed. It's also published after a release, so it shows the new version and date.

Releases are signed with a key at `~/.config/frame-drop/update-key`, which isn't in this repo. Keep a copy of it somewhere safe. Without it, apps that are already installed can't update themselves, and people would have to download the next version by hand. If you're working on your own copy of usb2frame, make your own key and change `UPDATE_KEY` and `UPDATE_FEED` in `scripts/build.sh`.

## Where things are

| Folder | What's in it |
| --- | --- |
| `Sources` | The app |
| `Tests` | The tests and the stand-in headset |
| `scripts` | Building, testing, releasing, getting Sparkle, drawing the app icon, and recording the screenshots |
| `site` | The website. Its 3D model has [its own license](../site/LICENSE.md) |
| `docs` | These pages and the pictures in the README |
