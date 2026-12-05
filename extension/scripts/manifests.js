// Turns the Chrome manifest into Firefox's. The differences:
//
// - Background: Firefox runs a background page from a list of scripts
//   instead of a service worker, so mute.js is listed rather than imported.
// - An add-on ID, which Firefox needs to sign and update the extension. It
//   can never change once published.
// - A declaration that it collects no data, which Firefox Add-ons requires.
// - Firefox 142 or later: it has every feature used here (the in-page
//   Spotify script needs 128; the data declaration needs 140 on desktop
//   and 142 on Android, and the linter checks against both).
export const FIREFOX_ID = "shall-not-pass@andrewgwoodruff.github.io";

export function firefoxManifest(chrome) {
  const { minimum_chrome_version, background, ...rest } = chrome;
  return {
    ...rest,
    background: { scripts: ["src/mute.js", background.service_worker] },
    browser_specific_settings: {
      gecko: {
        id: FIREFOX_ID,
        strict_min_version: "142.0",
        data_collection_permissions: { required: ["none"] },
      },
    },
  };
}
