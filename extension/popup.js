const $ = (id) => document.getElementById(id);

const HELP = {
  "host-not-installed": "The CodeDrop helper isn't installed. In the project folder run <code>./scripts/install.sh</code>, then reopen this popup.",
  "agent-not-running": "The CodeDrop agent isn't running. Run <code>launchctl kickstart -k gui/$(id -u)/com.codedrop.agent</code> or reinstall.",
  "no-access": "The agent can't read Messages. Open System Settings → Privacy &amp; Security → Full Disk Access and turn on <b>codedrop</b>.",
};

function age(seconds) {
  return seconds < 60 ? `${seconds}s ago` : `${Math.round(seconds / 60)} min ago`;
}

function render(state) {
  const { status, paused, codes } = state;
  $("paused").checked = paused;

  let problem = null;
  if (!status.connected) problem = status.error === "host-not-installed" ? "host-not-installed" : "agent-not-running";
  else if (!status.canReadMessages) problem = "no-access";

  const line = $("status");
  line.className = "status " + (problem ? "bad" : "ok");
  line.textContent = problem ? "Not connected to Messages"
    : paused ? "Paused: codes aren't offered on websites" : "Watching Messages for codes";
  $("help").hidden = !problem;
  $("help").innerHTML = problem ? HELP[problem] : "";
  if (problem && state.lastError) {
    const detail = Object.assign(document.createElement("div"), { className: "meta",
      textContent: `Details: ${state.lastError.reason} (${new Date(state.lastError.at).toLocaleTimeString()})` });
    $("help").append(detail);
  }

  const list = $("codes");
  list.replaceChildren();
  for (const code of codes) {
    const li = document.createElement("li");
    const info = document.createElement("div");
    const value = Object.assign(document.createElement("div"), { className: "code", textContent: code.code });
    const meta = Object.assign(document.createElement("div"), {
      className: "meta",
      textContent: `${code.sender || "unknown"} · ${age(code.ageSeconds)}${code.domain ? ` · only on ${code.domain}` : ""}`,
    });
    info.append(value, meta);
    if (code.isTransaction) {
      info.append(Object.assign(document.createElement("div"), {
        className: "warn", textContent: `Payment code${code.amount ? ` for ${code.amount}` : ""}`,
      }));
    }
    const copy = Object.assign(document.createElement("button"), { textContent: "Copy" });
    copy.addEventListener("click", async () => {
      await navigator.clipboard.writeText(code.code.replace(/^G-/, ""));
      await chrome.runtime.sendMessage({ type: "consume", id: code.id });
      copy.textContent = "Copied";
      setTimeout(refresh, 600);
    });
    li.append(info, copy);
    list.append(li);
  }
  $("empty").hidden = codes.length > 0 || !!problem;
}

async function refresh() {
  const state = await chrome.runtime.sendMessage({ type: "popupState" });
  if (state) render(state);
}

$("paused").addEventListener("change", async (e) => {
  await chrome.runtime.sendMessage({ type: "setPaused", paused: e.target.checked });
  refresh();
});

chrome.runtime.sendMessage({ type: "reconnect" });
refresh();
setInterval(refresh, 1000);
