// CodeDrop service worker: holds the connection to the local agent (through the native host)
// and answers content scripts and the popup. Codes live only in memory here.

const HOST = "com.codedrop.host";

let port = null;
let codes = [];            // newest first, as sent by the agent
let status = { connected: false, canReadMessages: false, error: null, agentVersion: null };
let retryDelay = 2000;
let retryTimer = null;
let nextRequestId = 1;
const pending = new Map(); // requestId -> resolve

// ---------- connection ----------

function connect() {
  if (port) return;
  clearTimeout(retryTimer);
  chrome.storage.local.set({ lastConnectAttempt: new Date().toISOString() });
  try {
    port = chrome.runtime.connectNative(HOST);
  } catch (e) {
    onDisconnect(String(e));
    return;
  }
  port.onMessage.addListener(onAgentMessage);
  port.onDisconnect.addListener(() => onDisconnect(chrome.runtime.lastError?.message));
  status.connected = true;
  request({ op: "status" });
  request({ op: "subscribe" });
}

function onDisconnect(reason) {
  port = null;
  chrome.storage.local.set({ lastError: { reason: reason || "disconnected", at: new Date().toISOString() } });
  status = { connected: false, canReadMessages: false, agentVersion: null,
             error: reason?.includes("not found") ? "host-not-installed" : (reason || "disconnected") };
  setCodes([]);
  for (const resolve of pending.values()) resolve(null);
  pending.clear();
  // A missing host won't appear on its own; retry slowly. An agent restart is usually quick.
  retryTimer = setTimeout(connect, retryDelay);
  retryDelay = Math.min(retryDelay * 2, 60000);
  // Timers die when Chrome suspends the service worker; an alarm wakes it up to retry.
  chrome.alarms.create("reconnect", { delayInMinutes: 0.5 });
}

function request(message) {
  if (!port) connect();
  if (!port) return Promise.resolve(null);
  const requestId = nextRequestId++;
  return new Promise((resolve) => {
    pending.set(requestId, resolve);
    port.postMessage({ ...message, requestId });
    setTimeout(() => { if (pending.delete(requestId)) resolve(null); }, 5000);
  });
}

function onAgentMessage(message) {
  if (message.type === "status") {
    status = { connected: true, canReadMessages: !!message.canReadMessages,
               error: message.error ?? null, agentVersion: message.agentVersion ?? null };
    retryDelay = 2000;
  } else if (message.type === "error" && message.error === "agent-not-running") {
    status = { connected: false, canReadMessages: false, error: "agent-not-running", agentVersion: null };
  }
  if (message.type === "codes") setCodes(message.codes || []);

  const resolve = pending.get(message.requestId);
  if (resolve) { pending.delete(message.requestId); resolve(message); }
}

function setCodes(next) {
  const changed = JSON.stringify(next.map((c) => c.id)) !== JSON.stringify(codes.map((c) => c.id));
  codes = next;
  chrome.action.setBadgeText({ text: codes.length ? String(codes.length) : "" });
  chrome.action.setBadgeBackgroundColor({ color: "#1a73e8" });
  if (changed) notifyActiveTab({ type: "codedrop:changed" });
}

async function notifyActiveTab(message) {
  const [tab] = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
  if (tab?.id !== undefined) chrome.tabs.sendMessage(tab.id, message).catch(() => {});
}

// ---------- choosing a code for a page ----------

async function isPaused() {
  return (await chrome.storage.local.get("paused")).paused === true;
}

/// Only secure pages (or local development) may receive codes.
function pageHost(url) {
  try {
    const u = new URL(url);
    const local = u.hostname === "localhost" || u.hostname === "127.0.0.1";
    if (u.protocol !== "https:" && !(u.protocol === "http:" && local)) return null;
    return u.hostname.toLowerCase();
  } catch { return null; }
}

/// Origin-bound codes ("@example.com #123456") go only to that site or its subdomains.
function allowedOn(code, host) {
  if (!code.domain) return true;
  const domain = code.domain.toLowerCase();
  return host === domain || host.endsWith("." + domain);
}

function publicView(code) {
  return {
    id: code.id, code: code.code, sender: code.sender, domain: code.domain,
    isTransaction: code.isTransaction, amount: code.amount,
    ageSeconds: Math.max(0, Math.round((Date.now() - code.receivedAt) / 1000)),
  };
}

async function bestCodeFor(senderInfo) {
  if (await isPaused()) return null;
  // Trust the browser's record of which frame asked, never the page.
  const host = pageHost(senderInfo.url || senderInfo.origin || "");
  if (!host) return null;
  const bound = codes.filter((c) => c.domain && allowedOn(c, host));
  const pick = bound[0] || codes.find((c) => !c.domain);
  return pick ? publicView(pick) : null;
}

async function consume(id) {
  setCodes(codes.filter((c) => c.id !== id));
  await request({ op: "consume", id });
}

// ---------- messages from content scripts and the popup ----------

const isPopup = (sender) => !sender.tab && sender.url?.startsWith(chrome.runtime.getURL(""));

chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  connect();
  (async () => {
    switch (message?.type) {
      case "getCode":
        if (!sender.tab) return null;
        return await bestCodeFor(sender);
      case "consume":
        // A page may only consume the code it was offered.
        if (sender.tab) {
          const offered = await bestCodeFor(sender);
          if (offered?.id !== message.id) return false;
        } else if (!isPopup(sender)) return false;
        await consume(message.id);
        return true;
      case "popupState":
        if (!isPopup(sender)) return null;
        return { status, paused: await isPaused(), codes: codes.map(publicView),
                 lastError: (await chrome.storage.local.get("lastError")).lastError ?? null };
      case "setPaused":
        if (!isPopup(sender)) return null;
        await chrome.storage.local.set({ paused: !!message.paused });
        return true;
      case "reconnect":
        if (!isPopup(sender)) return null;
        retryDelay = 2000;
        if (!port) connect();
        return true;
      default:
        return null;
    }
  })().then(sendResponse);
  return true; // async response
});

chrome.commands.onCommand.addListener((command) => {
  if (command === "fill-code") notifyActiveTab({ type: "codedrop:fill" });
});

chrome.alarms.onAlarm.addListener((alarm) => { if (alarm.name === "reconnect") connect(); });
chrome.tabs.onActivated.addListener(() => connect());
chrome.runtime.onStartup.addListener(connect);
chrome.runtime.onInstalled.addListener(connect);
connect();
