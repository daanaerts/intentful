// intentful — MV3 service worker (Phase E1 friction layer).
//
// Holds a PERSISTENT Native Messaging port to the macOS app (the single brain, via
// com.intentful.bridge). The bridge pushes the lane on connect and whenever it changes, so
// the browser updates live — start/end a session and blocking follows instantly. Falls back to
// a hardcoded dev armed set when the bridge/app isn't reachable. Blocking uses
// declarativeNetRequest SESSION rules: atomic, next-navigation, auto-purged on browser restart.

const NATIVE_HOST = "com.intentful.bridge";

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
async function applyLane(lane) {
  const active = !!(lane && lane.focusing && lane.block && lane.block.length);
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

connect(); // on service-worker load
chrome.runtime.onStartup.addListener(connect);
chrome.runtime.onInstalled.addListener(connect);

// "open anyway" from the block page → allow that host for the rest of the session (the science
// release valve — escapable friction beats a wall). TODO(engine): route through the app so the
// real lane owns the exception (the 🎟️ "get out of jail free" card).
chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
  if (msg && msg.type === "allowOnce" && msg.host) {
    sessionAllowed.add(msg.host);
    applySessionAllows().then(() => sendResponse({ ok: true }));
    return true; // keep the channel open for the async response
  }
});

// Toolbar click: when connected, the app drives the session (nothing to toggle here);
// standalone, toggle the local dev session on/off.
chrome.action.onClicked.addListener(async () => {
  if (port) return;
  const { focusing = true } = await chrome.storage.local.get("focusing");
  const next = !focusing;
  await chrome.storage.local.set({ focusing: next });
  await applyLane({ ...FALLBACK, focusing: next });
});
