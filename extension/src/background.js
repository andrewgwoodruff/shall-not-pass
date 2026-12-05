// Chrome runs this as a service worker and loads mute.js here; Firefox runs
// it as a background page with mute.js already listed before it.
if (typeof importScripts === "function") importScripts("mute.js");

// Firefox's `browser` returns promises everywhere; Chrome's `chrome` does too.
const api = globalThis.browser ?? globalThis.chrome;
const muter = createMuter(api.tabs, api.runtime.id);

api.runtime.onMessage.addListener((message, sender) => {
  if (message?.type !== "shall-not-pass" || sender.tab?.id === undefined) return;
  // Only the top-level page speaks for a tab, never an embedded frame.
  if (sender.frameId !== 0) return;
  muter.report(sender.tab.id, message.interrupted === true);
});

api.runtime.onInstalled.addListener(() => muter.releaseAll());
