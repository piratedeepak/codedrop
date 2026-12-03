// CodeDrop content script: spots one-time-code fields, offers the latest code in a small chip
// and fills it. The page never sees the code until the user chooses to fill it.
(() => {
  if (window.__codedrop) return;
  window.__codedrop = true;

  const HINT = /one[-_ ]?time|otp|passcode|verif|2fa|mfa|two[-_ ]?factor|security[-_ ]?code|auth[a-z]*[-_ ]?code|sms[-_ ]?code|confirm[a-z]*[-_ ]?code|\bcode\b|\bpin\b|token|ओटीपी/i;
  const NOT_OTP = /phone|mobile|e-?mail|user|zip|postal|card|cvv|cvc|expir|search|amount|coupon|promo|voucher|captcha|referr|gift|discount|country|area/i;
  const TEXTUAL = new Set(["", "text", "tel", "number", "password"]);

  // ---------- detection ----------

  function labelText(el) {
    const parts = [];
    if (el.id) {
      for (const label of document.querySelectorAll(`label[for="${CSS.escape(el.id)}"]`)) parts.push(label.textContent);
    }
    const wrapping = el.closest("label");
    if (wrapping) parts.push(wrapping.textContent);
    const labelledBy = el.getAttribute("aria-labelledby");
    if (labelledBy) for (const id of labelledBy.split(/\s+/)) parts.push(document.getElementById(id)?.textContent || "");
    return parts.join(" ").slice(0, 300);
  }

  function hints(el) {
    return [el.name, el.id, el.placeholder, el.getAttribute("aria-label"), el.getAttribute("data-testid"),
            el.className, labelText(el)].filter(Boolean).join(" ");
  }

  function usable(el) {
    if (!(el instanceof HTMLInputElement) || el.disabled || el.readOnly) return false;
    if (!TEXTUAL.has(el.type)) return false;
    const r = el.getBoundingClientRect();
    return r.width > 0 && r.height > 0;
  }

  /// Split boxes: 4–8 single-character inputs side by side.
  function splitGroup(el) {
    if (!usable(el) || el.maxLength !== 1) return null;
    let node = el.parentElement;
    for (let depth = 0; node && depth < 4; depth++, node = node.parentElement) {
      const boxes = [...node.querySelectorAll("input")].filter((i) => usable(i) && i.maxLength === 1);
      if (boxes.length >= 4 && boxes.length <= 8 && boxes.includes(el)) return boxes;
    }
    return null;
  }

  function isOtpField(el) {
    if (!usable(el)) return false;
    const ac = (el.autocomplete || "").toLowerCase();
    if (ac.includes("one-time-code")) return true;
    if (/cc-|email|username|new-password|tel/.test(ac)) return false;
    if (splitGroup(el)) return true;
    const h = hints(el);
    if (!HINT.test(h) || NOT_OTP.test(h)) return false;
    if (el.type === "password" && !/otp|code|pin|one[-_ ]?time/i.test(h)) return false;
    const max = el.maxLength;
    return max === -1 || (max >= 4 && max <= 12);
  }

  // ---------- filling ----------

  const setValue = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").set;

  function setInput(el, value) {
    el.focus();
    setValue.call(el, value); // bypasses React/Vue value tracking so they see a real change
    el.dispatchEvent(new InputEvent("input", { bubbles: true, inputType: "insertText", data: value }));
    el.dispatchEvent(new Event("change", { bubbles: true }));
  }

  /// "G-123456" → "123456", "123-456" → "123456".
  function normalize(code) {
    return code.replace(/^G-/, "").replace(/[^A-Za-z0-9]/g, "");
  }

  let quietUntil = 0; // filling focuses each box; don't re-offer the code we just used

  function fill(el, code) {
    quietUntil = Date.now() + 1500;
    const value = normalize(code);
    const boxes = splitGroup(el);
    if (boxes) {
      boxes.forEach((box, i) => setInput(box, value[i] || ""));
      boxes[Math.min(value.length, boxes.length) - 1]?.focus();
    } else {
      setInput(el, el.maxLength > 0 ? value.slice(0, el.maxLength) : value);
    }
  }

  // ---------- chip ----------

  let chipHost = null;
  let chipShadow = null;
  let chipTarget = null;
  let offered = null;

  function ensureChip() {
    if (chipHost) return;
    chipHost = document.createElement("codedrop-chip");
    chipShadow = chipHost.attachShadow({ mode: "closed" });
    chipShadow.innerHTML = `
      <style>
        :host { all: initial; position: fixed; z-index: 2147483647; }
        button { all: unset; box-sizing: border-box; display: flex; gap: 10px; align-items: center; cursor: pointer;
          font: 13px/1.3 -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; color: #1f1f1f;
          background: #fff; border: 1px solid #d0d7de; border-radius: 10px; padding: 8px 12px;
          box-shadow: 0 4px 16px rgba(0,0,0,.14); max-width: 360px; }
        button:hover, button:focus-visible { background: #f1f6fe; border-color: #1a73e8; }
        .code { font: 600 15px ui-monospace, SFMono-Regular, Menlo, monospace; letter-spacing: .06em; }
        .meta { color: #5f6368; font-size: 12px; }
        .warn { color: #b3261e; font-size: 12px; font-weight: 600; }
        @media (prefers-color-scheme: dark) {
          button { background: #202124; color: #e8eaed; border-color: #3c4043; }
          button:hover { background: #28323f; } .meta { color: #9aa0a6; } .warn { color: #f2b8b5; }
        }
      </style>
      <button type="button" part="chip" aria-label="Fill verification code">
        <span>💬</span>
        <span><div><span class="label">Fill</span> <span class="code"></span></div>
          <div class="meta"></div><div class="warn" hidden></div></span>
      </button>`;
    const button = chipShadow.querySelector("button");
    button.addEventListener("mousedown", (e) => e.preventDefault()); // keep focus in the field
    button.addEventListener("click", () => fillOffered());
    document.documentElement.appendChild(chipHost);
  }

  function hideChip() {
    if (chipHost) chipHost.style.display = "none";
    chipTarget = null;
  }

  function positionChip() {
    if (!chipTarget || !chipHost) return;
    const anchor = splitGroup(chipTarget)?.[0] || chipTarget;
    const r = anchor.getBoundingClientRect();
    if (r.bottom < 0 || r.top > innerHeight) { chipHost.style.display = "none"; return; }
    chipHost.style.display = "block";
    chipHost.style.left = `${Math.max(8, Math.min(r.left, innerWidth - 370))}px`;
    const below = r.bottom + 6;
    chipHost.style.top = `${below + 56 > innerHeight ? Math.max(8, r.top - 62) : below}px`;
  }

  function age(seconds) {
    return seconds < 60 ? `${seconds}s ago` : `${Math.round(seconds / 60)} min ago`;
  }

  function showChip(el, code) {
    ensureChip();
    chipTarget = el;
    offered = code;
    chipShadow.querySelector(".code").textContent = code.code;
    chipShadow.querySelector(".meta").textContent =
      `From Messages · ${code.sender || "unknown sender"} · ${age(code.ageSeconds)}`;
    const warn = chipShadow.querySelector(".warn");
    warn.hidden = !code.isTransaction;
    warn.textContent = code.isTransaction
      ? `Payment code${code.amount ? ` for ${code.amount}` : ""}. Check the amount first.` : "";
    positionChip();
  }

  async function getCode() {
    try { return await chrome.runtime.sendMessage({ type: "getCode" }); } catch { return null; }
  }

  async function fillOffered() {
    if (!chipTarget || !offered) return;
    const target = chipTarget, code = offered;
    hideChip();
    fill(target, code.code);
    chrome.runtime.sendMessage({ type: "consume", id: code.id }).catch(() => {});
  }

  async function offerFor(el) {
    if (Date.now() < quietUntil || !isOtpField(el)) return hideChip();
    const code = await getCode();
    if (code && document.activeElement === el) showChip(el, code);
    else hideChip();
  }

  // ---------- events ----------

  document.addEventListener("focusin", (e) => offerFor(e.target), true);
  document.addEventListener("focusout", () => setTimeout(() => {
    if (chipTarget && document.activeElement !== chipTarget) hideChip();
  }, 150), true);
  document.addEventListener("keydown", (e) => {
    if (e.key === "Escape" && chipTarget) hideChip();
  }, true);
  addEventListener("scroll", positionChip, true);
  addEventListener("resize", positionChip);

  chrome.runtime.onMessage.addListener(async (message) => {
    const el = document.activeElement;
    if (!document.hasFocus() || !(el instanceof HTMLInputElement)) return;
    if (message.type === "codedrop:changed") {
      offerFor(el);
    } else if (message.type === "codedrop:fill" && usable(el)) {
      // Keyboard shortcut: the user chose this field explicitly.
      const code = await getCode();
      if (!code) return;
      hideChip();
      fill(el, code.code);
      chrome.runtime.sendMessage({ type: "consume", id: code.id }).catch(() => {});
    }
  });

  // Fields that are focused before the script loads (autofocus).
  if (document.activeElement instanceof HTMLInputElement) offerFor(document.activeElement);
})();
