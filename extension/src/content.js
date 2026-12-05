// Runs in the page, after the site's detector (src/sites/*.js). Watches the
// page for changes and tells the background script whenever the page goes
// from content to an interruption or back. It never touches the page itself.
(() => {
  const site = globalThis.shallNotPassSite;
  const api = globalThis.browser ?? globalThis.chrome; // Firefox / Chrome
  let last = null;

  // Some sites start the next track a moment before the page shows what it
  // is. For those, the tab goes quiet the instant a track changes and stays
  // quiet until the page shows the new track, so the start of an interruption
  // is never heard. Content gets its sound back as soon as it's on screen.
  const HOLD_MAX_MS = 3000; // if the page never changes, e.g. the same song again
  // A player can report one track change more than once (Firefox does), and
  // the page can show the new track before the player reports it. A report
  // this soon after the page moved on belongs to the change already shown.
  const SETTLE_MS = 1500;
  let hold = null;
  let shown = null; // what the page shows as playing
  let shownAt = 0; // when that last changed

  window.addEventListener("shall-not-pass:track-change", () => {
    if (!site.nowPlaying) return;
    noteShown();
    if (hold) return; // already waiting for this change
    if (Date.now() - shownAt < SETTLE_MS) return check(); // the page already shows it
    hold = { from: shown, timer: setTimeout(release, HOLD_MAX_MS) };
    check();
  });

  function noteShown() {
    if (!site.nowPlaying) return;
    const now = site.nowPlaying(document);
    if (now !== shown) {
      if (shown !== null) shownAt = Date.now(); // the first look isn't a change
      shown = now;
    }
  }

  function release() {
    clearTimeout(hold?.timer);
    hold = null;
    check();
  }

  function isInterrupted() {
    if (hold && site.nowPlaying(document) === hold.from) return true;
    if (hold) {
      clearTimeout(hold.timer);
      hold = null;
    }
    return Boolean(site.isInterrupted(document));
  }

  function check() {
    noteShown();
    const interrupted = isInterrupted();
    if (interrupted === last) return;
    last = interrupted;
    if (!api.runtime?.id) {
      // The extension was reloaded or updated; this copy of the script is orphaned.
      observer.disconnect();
      clearInterval(backstop);
      return;
    }
    api.runtime.sendMessage({ type: "shall-not-pass", interrupted }).catch(() => {});
  }

  // Changes are reported the moment the page updates. The slow backstop only
  // matters if the page changes in a way the observer doesn't see.
  const observer = new MutationObserver(check);
  observer.observe(document.documentElement, {
    subtree: true,
    childList: true,
    characterData: true,
    attributes: true,
    attributeFilter: ["class", "href"],
  });
  const backstop = setInterval(check, 1000);

  // Always report once on load, so a tab left muted by a page that went away
  // mid-interruption gets its sound back.
  check();
})();
