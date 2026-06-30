// intentful — content-script enforcer (Phase E1-Safari).
//
// Safari ignores two things Chrome relies on: declarativeNetRequest `redirect` (the rule installs
// but never fires — PHASE-E.md / ADR-0004), AND a content script navigating the page to an
// extension URL. So in Safari we enforce here: read the lane, and if this host is blocked, ask the
// background to send the tab to the warm blocked.html via chrome.tabs.update (privileged → allowed).
//
// The lane is read from chrome.storage.local (written by the background on every update + a 30s
// alarm) — reliable and worker-independent, so the decision never waits on a racy worker wake-up.
// A live getLane refreshes the cache and is the cold-cache fallback. Stale cache → fail open
// (never-stuck). On Chrome this is a no-op fallback: DNR already redirected before we run.
(() => {
  const host = location.hostname;
  let done = false;
  const STALE_MS = 90000; // ignore a cache older than this (app likely gone → stop blocking)

  function enforce(lane) {
    if (done || !lane) return false;
    const block = lane.block || [];
    const hit = block.find((b) => host === b || host.endsWith("." + b)); // host or parent domain
    if (!hit) return false;
    if ((lane.authAllow || []).some((p) => host.startsWith(p))) return false; // pass auth/plumbing
    const mode = (lane.walls || []).includes(hit) ? "wall" : "breath";
    done = true;
    try { window.stop(); } catch (_) {}                       // halt the page we're leaving
    // Background does the navigation (Safari blocks content-script → extension-URL navigation).
    try { chrome.runtime.sendMessage({ type: "navigateBlock", host: hit, intent: lane.intent || "", mode }); } catch (_) {}
    // Fallback for Chrome (where content-script navigation works and DNR usually already fired).
    try {
      location.replace(chrome.runtime.getURL("blocked.html")
        + "?host=" + encodeURIComponent(hit) + "&intent=" + encodeURIComponent(lane.intent || "") + "&mode=" + mode);
    } catch (_) {}
    return true;
  }

  // Live refresh + cold-cache fallback; retries because Safari can drop the first message to a
  // sleeping worker.
  function refresh(retries) {
    try {
      chrome.runtime.sendMessage({ type: "getLane" }, (resp) => {
        if (chrome.runtime && chrome.runtime.lastError) {
          if (retries > 0) setTimeout(() => refresh(retries - 1), 120);
          return;
        }
        if (resp && resp.lane) enforce(resp.lane);
      });
    } catch (_) { /* messaging unavailable → cache path only */ }
  }

  try {
    chrome.storage.local.get("laneCache", (data) => {
      const c = data && data.laneCache;
      if (c && c.lane && c.ts && (Date.now() - c.ts) < STALE_MS) enforce(c.lane); // fast path
      refresh(3); // refresh the cache for next time; also the cold-cache fallback now
    });
  } catch (_) {
    refresh(3);
  }
})();
