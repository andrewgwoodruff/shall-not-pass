# Changelog

## Unreleased

- **Mac: no more mistaking its own volume change for yours.** Spotify applies volume changes a moment after they're sent. If an interruption started right as the volume was coming back, the late change looked like you turning the volume up, so the daemon backed off and let the interruption play. The daemon now keeps track of the changes it has sent until Spotify reports them, and decides the volume from what's playing at every step. Tests replay exact event orders (`macos/shall-not-pass.sh --self-test`) and run in CI.

## Browser extension v0.2.0

- **Firefox, [on Firefox Add-ons](https://addons.mozilla.org/firefox/addon/shall-not-pass/):** the browser extension now runs in Firefox, Zen, and other Firefox-based browsers (Firefox 142 or later). Same features, built from the same code.
- **Spotify:** songs get their sound back right away even when the player reports a track change twice (as Firefox's does), instead of after up to 3 seconds.

## Browser extension v0.1.0

- **Browser extension (new), [in the Chrome Web Store](https://chromewebstore.google.com/detail/shall-not-pass/pkmfbbfomcbicfohbkfkoadbhimolnkd):** mutes a YouTube or Spotify web player tab during an interruption and unmutes it afterward. Chrome and other Chromium browsers. See [How the browser extension works](extension/docs/how-it-works.md). On Spotify, the tab goes quiet the instant a track ends, so the start of an interruption is never heard.
- **Repo layout:** the Mac app now lives in `macos/`, making room for more products. The install command is unchanged, and existing installs keep updating as before.

## v2.0.0

A rewrite of the daemon in Swift. It is still one file, `shall-not-pass.sh`, and every installer and updater picks it up.

- **Mutes within about a tenth of a second** when an interruption starts at the end of a track. Supported apps don't announce when an interruption starts, so the daemon predicts when each track will end and checks every 50ms around that moment. A check every 2 seconds catches anything else.
- **Restores the volume as soon as your content comes back**, using the app's own playback notifications.
- **Back-to-back interruptions** are caught by fast checks for 3 seconds after each restore.
- **Can't get stuck at zero.** The volume is saved to disk before it's lowered, so a crash, a restart, or the app quitting can't lose it.
- **No drift.** The app rounds volumes; the daemon no longer lowers your volume one step per interruption.
- **You stay in charge.** Move the slider during an interruption and it backs off until the interruption ends.
- **Falls back to the v1 script** if the Xcode Command Line Tools aren't installed.
- **Updates without a clone:** re-run the install command, or `~/.local/share/shall-not-pass/update.sh`, which follows whichever install method the machine used (recorded in `install-info`).
- CI, a bug report template, [How it works](macos/docs/how-it-works.md), and [Troubleshooting](macos/docs/troubleshooting.md).

## v1

A shell script that checks every 2 seconds and lowers the volume during interruptions. Installs as a LaunchAgent, with a one-line curl install.
