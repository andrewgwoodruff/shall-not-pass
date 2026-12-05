# Firefox Add-ons listing

Copy for the listing form on [addons.mozilla.org](https://addons.mozilla.org/developers/). Upload `dist/shall-not-pass-<version>-firefox.zip` from `npm run package`.

**Where to list it:** On this site (listed). **Platforms:** Firefox for desktop only; leave Android unticked.

**Source code:** not needed. Nothing is minified or bundled; the zip is the source.

**Name:** shall-not-pass

**Add-on URL:** `shall-not-pass`

**Summary** (250 characters max): Stands watch so you don't have to. Silences a tab during interruptions on popular video and music sites, then brings the sound back.

**Description:**

> An over-engineered remote control that handles distractions for you.
>
> When something interrupts what you're watching or listening to, shall-not-pass mutes that tab. When your content comes back, it unmutes it. That's all it does.
>
> Works with:
> • YouTube
> • Spotify's web player
>
> • Doesn't block, skip, or change anything. Everything plays in full, just muted.
> • You stay in charge: unmute the tab yourself and it stays unmuted.
> • Runs only on the sites it works with. Other tabs and sites are never touched.
> • Collects nothing, stores nothing, sends nothing.
> • Open source: github.com/andrewgwoodruff/shall-not-pass
>
> Not affiliated with or endorsed by YouTube, Google, or Spotify.

**Categories:** Photos, Music & Videos; Tabs

**Support website:** https://github.com/andrewgwoodruff/shall-not-pass/issues

**Homepage:** https://github.com/andrewgwoodruff/shall-not-pass

**License:** MIT License

**Privacy policy:** optional, since it collects nothing. If asked: the published copy of [privacy.md](privacy.md).

**Screenshots:** the same drawn images as the Chrome listing, in [`store/`](../store).

**Notes to reviewer:**

> No account, setup, or options; the extension has no popup or settings. The code is plain JavaScript with no build step or minification; the uploaded zip is the source (also at github.com/andrewgwoodruff/shall-not-pass/tree/main/extension).
>
> To see it work: open a popular music video on https://www.youtube.com. When an interruption plays, the tab is muted; when the video resumes, it is unmuted. On https://open.spotify.com (signed in to a free account), skipping several songs in a row usually brings up an interruption; the tab is muted while it plays.
>
> src/sites/spotify-player.js runs in the page's main world on open.spotify.com only. It wraps HTMLMediaElement.prototype.play to listen for the player's "emptied" event and dispatches a CustomEvent to the content script; it never changes playback.
