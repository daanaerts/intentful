// intentful — MV3 service worker (Phase E1 friction layer).
//
// Holds a PERSISTENT Native Messaging port to the macOS app (the single brain, via
// eu.intentful.bridge). The bridge pushes the lane on connect and whenever it changes, so
// the browser updates live — start/end a session and blocking follows instantly. Falls back to
// a hardcoded dev armed set when the bridge/app isn't reachable. Blocking uses
// declarativeNetRequest SESSION rules: atomic, next-navigation, auto-purged on browser restart.

const NATIVE_HOST = "eu.intentful.bridge";

// Fallback dev guard (ADR-0003) — used ONLY when the bridge/app isn't reachable.
const FALLBACK = {
  focusing: true,
  block: ["x.com", "instagram.com", "facebook.com"],
  authAllow: ["accounts.", "login.", "auth.", "oauth", "sso.", "signin."],
  intent: "",
};

const RULE_AUTH_ALLOW = 1;    // priority 2: never block identity/auth plumbing
const RULE_SESSION_ALLOW = 2; // priority 3: per-session "open anyway" exceptions
const REDIRECT_BASE = 100;    // priority 1: one redirect rule per blocked host (100, 101, …)
const REDIRECT_MAX = 64;      // cap on simultaneous blocked hosts (for clean rule removal)

const redirectIds = Array.from({ length: REDIRECT_MAX }, (_, i) => REDIRECT_BASE + i);
const sessionAllowed = new Set(); // hosts the user chose to open anyway, this session
const escapeRe = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");

function laneRules(lane) {
  const out = [];
  const auth = (lane.authAllow || []).map(escapeRe).join("|");
  if (auth) {
    // "pass the plumbing" — auth/identity hosts always proceed (PHASE-E.md §5).
    out.push({
      id: RULE_AUTH_ALLOW, priority: 2, action: { type: "allow" },
      condition: { regexFilter: `^https?://(${auth})`, resourceTypes: ["main_frame"] },
    });
  }
  // "gate the consumption" — one rule per blocked host, a STATIC redirect URL with the host,
  // active intent, and ADR-0017 zone baked in. A host in `walls` is the wall (block list → no
  // "open anyway"); everything else is the gray one-breath (8s breath, then "open anyway").
  // requestDomains matches the host and its subdomains.
  const walls = new Set(lane.walls || []);
  (lane.block || []).slice(0, REDIRECT_MAX).forEach((host, i) => {
    const mode = walls.has(host) ? "wall" : "breath";
    const url = chrome.runtime.getURL("blocked.html")
      + "?host=" + encodeURIComponent(host)
      + "&intent=" + encodeURIComponent(lane.intent || "")
      + "&mode=" + mode;
    out.push({
      id: REDIRECT_BASE + i, priority: 1,
      action: { type: "redirect", redirect: { url } },
      condition: { requestDomains: [host], resourceTypes: ["main_frame"] },
    });
  });
  return out;
}

async function applySessionAllows() {
  const hosts = [...sessionAllowed];
  const add = hosts.length ? [{
    id: RULE_SESSION_ALLOW, priority: 3, action: { type: "allow" },
    condition: { requestDomains: hosts, resourceTypes: ["main_frame"] },
  }] : [];
  await chrome.declarativeNetRequest.updateSessionRules({ removeRuleIds: [RULE_SESSION_ALLOW], addRules: add });
}

let lastActive = false;
let lastLane = null;   // most recent lane applied (Safari content-script can ask for it)
async function applyLane(lane) {
  lastLane = lane;
  // Cache for the Safari content-script enforcer: it reads this from storage at document_start
  // (reliable, no worker-wakeup race) instead of doing a live round-trip. `ts` lets the content
  // script fail open if the cache goes stale (the app died and stopped refreshing) — never-stuck.
  try { chrome.storage.local.set({ laneCache: { lane, ts: Date.now() } }); } catch (_) {}
  // Always-on block list (ADR-0019): block whenever the lane carries gated hosts — the user's
  // block-list walls, held regardless of an active session. The bridge sends them only while the
  // app's heartbeat is fresh (stale → empty → unblock), so the never-stuck guarantee is preserved.
  const active = !!(lane && lane.block && lane.block.length);
  // A session boundary (start or end) clears last session's "open anyway" exceptions.
  if (active !== lastActive) {
    sessionAllowed.clear(); await applySessionAllows(); lastActive = active;
  } else if (active) {
    // A host that moves INTO the wall (block list) mid-session must lose any "open anyway"
    // exception — otherwise its priority-3 allow rule silently overrides the priority-1 wall
    // redirect and the wall never bites. Runs on every live lane push (ADR-0017).
    const walls = new Set(lane.walls || []);
    let pruned = false;
    for (const h of [...sessionAllowed]) { if (walls.has(h)) { sessionAllowed.delete(h); pruned = true; } }
    if (pruned) await applySessionAllows();
  }
  await chrome.declarativeNetRequest.updateSessionRules({
    removeRuleIds: [RULE_AUTH_ALLOW, ...redirectIds],
    addRules: active ? laneRules(lane) : [],
  });
  await chrome.action.setBadgeText({ text: active ? "on" : "" });
  if (active) await chrome.action.setBadgeBackgroundColor({ color: "#2f5d4f" }); // pine
}

// --- persistent bridge connection (live lane pushes) ---
let port = null;

function connect() {
  if (port) return;
  let p;
  try { p = chrome.runtime.connectNative(NATIVE_HOST); }
  catch (_) { void useFallback(); scheduleReconnect(); return; }
  port = p;
  p.onMessage.addListener((msg) => {
    if (msg && msg.type === "lane") applyLane(msg.lane);
    // type "ping" is the keepalive — receiving it keeps this worker awake; nothing else to do.
  });
  p.onDisconnect.addListener(() => {
    void chrome.runtime.lastError; // swallow "host not found" / disconnect errors
    port = null;
    void useFallback();
    scheduleReconnect();
  });
}
function scheduleReconnect() { setTimeout(connect, 5000); }

// Bridge/app unreachable → render the local dev guard so blocking still works standalone.
async function useFallback() {
  const { focusing = true } = await chrome.storage.local.get("focusing");
  await applyLane({ ...FALLBACK, focusing });
}

// --- Safari transport (poll, not push) ---
// Safari Web Extensions have no `connectNative` and no persistent host port: the lane is read
// on demand from the SafariWebExtensionHandler via `sendNativeMessage` (which reads the same
// app-group lane.json the bridge does). We poll — on navigation for snappiness, plus an alarm
// backstop — instead of receiving live pushes. Chrome is unaffected (it never takes this path).
// Detect Safari by user agent — NOT by `connectNative`, because Safari may *define* that
// function (non-functional) and send us down the wrong path. Safari's UA has "Safari" but not
// "Chrome"/"Chromium"/"Edg". Only real Chromium with a working connectNative takes the push path.
const ua = (typeof navigator !== "undefined" && navigator.userAgent) || "";
const isSafari = /safari/i.test(ua) && !/chrome|chromium|edg|android/i.test(ua);
const hasConnectNative = !isSafari && typeof chrome?.runtime?.connectNative === "function";
const nativeApi = (typeof browser !== "undefined") ? browser : chrome;
const SAFARI_APP_ID = "eu.intentful.app"; // ignored by Safari, required by the signature

async function pollSafari() {
  // Safari's sendNativeMessage signature has varied — try (appId, message) then (message).
  const ask = async () => {
    try { return await nativeApi.runtime.sendNativeMessage(SAFARI_APP_ID, { type: "getLane" }); }
    catch (_) { return await nativeApi.runtime.sendNativeMessage({ type: "getLane" }); }
  };
  try {
    const resp = await ask();
    if (resp && resp.type === "lane") await applyLane(resp.lane);
  } catch (_) { /* handler not reachable → leave last lane; alarm/next nav retries */ }
}

function startSafariPolling() {
  pollSafari();                                          // immediately on load
  try {
    chrome.alarms.create("intentful-poll", { periodInMinutes: 0.5 }); // backstop heartbeat
    chrome.alarms.onAlarm.addListener((a) => { if (a.name === "intentful-poll") pollSafari(); });
  } catch (e) { console.log("[intentful] alarms unavailable:", e && e.message); }
  // Re-read right when the user navigates — that's the moment blocking must be current.
  try {
    chrome.tabs.onUpdated.addListener((_id, info) => { if (info.status === "loading") pollSafari(); });
  } catch (e) { console.log("[intentful] tabs.onUpdated unavailable:", e && e.message); }
}

if (hasConnectNative) {
  connect(); // Chrome: persistent push port — on service-worker load
  chrome.runtime.onStartup.addListener(connect);
  chrome.runtime.onInstalled.addListener(connect);
} else {
  startSafariPolling(); // Safari: on-demand poll
  chrome.runtime.onStartup.addListener(pollSafari);
  chrome.runtime.onInstalled.addListener(pollSafari);
}

// "open anyway" from the block page → allow that host for the rest of the session (the science
// release valve — escapable friction beats a wall). TODO(engine): route through the app so the
// real lane owns the exception (the 🎟️ "get out of jail free" card).
// All top-level listener registrations are guarded: an undefined chrome.* API on one browser
// must NOT throw and abort service-worker evaluation (which would silently disable everything).
try {
  chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
    if (msg && msg.type === "allowOnce" && msg.host) {
      sessionAllowed.add(msg.host);
      applySessionAllows().then(() => sendResponse({ ok: true }));
      return true; // keep the channel open for the async response
    }
    // Safari enforcer asks us to navigate its tab to the warm block page — content scripts can't
    // navigate to an extension URL, but chrome.tabs.update (privileged) can. _sender.tab.id is the
    // page that hit the block. Needs only host permission for the tab (we have <all_urls>).
    if (msg && msg.type === "navigateBlock" && _sender && _sender.tab && _sender.tab.id != null) {
      const url = chrome.runtime.getURL("blocked.html")
        + "?host=" + encodeURIComponent(msg.host || "")
        + "&intent=" + encodeURIComponent(msg.intent || "")
        + "&mode=" + (msg.mode || "breath");
      try { chrome.tabs.update(_sender.tab.id, { url }); }
      catch (e) { console.log("[intentful] tabs.update failed:", e && e.message); }
      return false;
    }
    // Safari content-script lane fetch. Reply IMMEDIATELY from the in-memory lane (or, if the
    // worker just cold-started and has none yet, do one native read), and kick an async refresh
    // so the cache stays warm — never make the caller wait on a native round-trip (that was the
    // ~2s redirect lag). lastLane survives as long as the worker lives; the storage cache + the
    // app-group file survive worker termination.
    if (msg && msg.type === "getLane") {
      if (lastLane) { sendResponse({ ok: true, alive: true, lane: lastLane }); pollSafari(); return false; }
      pollSafari().then(() => sendResponse({ ok: true, alive: true, lane: lastLane }));
      return true; // async: cold worker, must read native once before replying
    }
  });
} catch (e) { console.log("[intentful] onMessage unavailable:", e && e.message); }

// Toolbar click: when the app drives us (Chrome port connected, or Safari handler present),
// there's nothing to toggle — just refresh from the brain. Standalone Chrome with no bridge
// falls through to toggling the local dev session on/off.
try {
  chrome.action.onClicked.addListener(async () => {
    if (port) return;
    if (!hasConnectNative) { pollSafari(); return; } // Safari: app owns the session; just re-read
    const { focusing = true } = await chrome.storage.local.get("focusing");
    const next = !focusing;
    await chrome.storage.local.set({ focusing: next });
    await applyLane({ ...FALLBACK, focusing: next });
  });
} catch (e) { console.log("[intentful] action.onClicked unavailable:", e && e.message); }
