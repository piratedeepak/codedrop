# CodeDrop: SMS verification codes in Chrome (plan)

"CodeDrop" is a working name; rename freely.

**Goal:** the Safari "fill code from Messages" experience in Chrome (and other Chromium
browsers) on this Mac, using codes the iPhone already forwards to Messages.

**Constraints:** ₹0 budget, free tools only. Codes never leave the Mac. Nothing fills
without a click.

---

## 1. How it works

```
iPhone SMS ──(Text Message Forwarding)──▶ Messages.app ──▶ ~/Library/Messages/chat.db
                                                               │ (read-only)
                                            ┌──────────────────▼──────────────────┐
                                            │ codedrop-agent (LaunchAgent, Swift)  │
                                            │ • watches chat.db for new messages   │
                                            │ • extracts codes, keeps them in RAM  │
                                            │ • serves a Unix socket (owner-only)  │
                                            └──────────────────┬──────────────────┘
                                                               │ Unix socket
                                            ┌──────────────────▼──────────────────┐
                                            │ codedrop-host (native messaging shim)│
                                            │ started by Chrome, relays JSON       │
                                            └──────────────────┬──────────────────┘
                                                               │ stdio (Chrome Native Messaging)
                                            ┌──────────────────▼──────────────────┐
                                            │ Chrome extension (MV3)               │
                                            │ • finds code fields on the page      │
                                            │ • shows "Fill 482913 · HDFCBK" chip  │
                                            │ • fills only when you click          │
                                            └─────────────────────────────────────┘
```

### Why there are three parts, not two
- Reading `chat.db` needs **Full Disk Access**. macOS gives that permission to the
  *responsible process*. A native messaging host started by Chrome would count as Chrome,
  so Chrome itself would need Full Disk Access. That's far too broad.
- So a separate **agent** (its own signed app bundle, started at login) holds Full Disk
  Access. The **host** that Chrome starts is a thin relay with no special permissions.
- No localhost HTTP or WebSocket server: any website can reach `localhost`. A Unix socket
  readable only by your user, plus Chrome's per-extension native messaging allowlist, keeps
  the channel private.

## 2. Components

### 2.1 Agent (Swift, about 600 lines)
- **Read:** opens `chat.db` read-only (SQLite `mode=ro`). Watches `chat.db-wal` with
  FSEvents, with a 2-second polling fallback, and reads rows with `ROWID > last_seen`.
- **Parse messages:**
  - `message.text`, or decode `attributedBody` (an NSArchiver "typedstream" blob) when `text`
    is NULL, which is common on recent macOS.
  - `handle.id` gives the sender. `date` is nanoseconds since 2001-01-01.
  - Skip `is_from_me = 1`.
- **Extract codes** (pure function, heavily unit-tested):
  - **Origin-bound format first:** a last line of `@example.com #123456`. Store the domain;
    this code is only offered on that site.
  - **Keyword + candidate:** keywords include code, OTP, verification, passcode, PIN, "is your",
    "security code", and Hindi/regional variants. Candidates are 4–8 digits or 6–8 alphanumeric
    characters, plus formats like `G-123456` and `123-456`.
  - **Reject** amounts (₹, Rs, INR, $), phone numbers, dates and times, account suffixes like
    "XX1234", and reference/transaction IDs.
  - **Flag** transaction codes when "Rs", "txn", "debit" or "payment" appears. The chip then shows
    the amount and merchant so you see what you're approving.
- **Store:** codes live in memory only, for 3 minutes by default. They are removed after use
  or expiry and never written to disk.
- **Socket API** (`~/Library/Application Support/CodeDrop/agent.sock`, mode 0600):
  - `list` returns recent codes: code, sender, short preview, age, domain, transaction flag.
  - `consume {id}` marks a code as used.
  - `subscribe` pushes new codes as they arrive.
- **Logging:** counts and errors only, never message text or codes.

### 2.2 Native messaging host (same Swift binary, `--host` mode)
- Speaks Chrome's length-prefixed JSON over stdio and relays to the agent's socket.
- Manifest `com.codedrop.host.json` is installed for Chrome, plus Brave, Edge, Arc and Chromium
  if present (`~/Library/Application Support/<browser>/NativeMessagingHosts/`).
- `allowed_origins` lists only our extension's ID. The ID is kept stable with a `key` in the
  extension's manifest.

### 2.3 Chrome extension (Manifest V3)
- **Permissions:** `nativeMessaging`, `storage`, and a content script on `<all_urls>`. The script
  is needed to spot code fields, but the page never gets a code until you click.
- **Field detection** (in order):
  1. `autocomplete="one-time-code"`
  2. name, id, label or placeholder matching otp, code, verification, 2fa, mfa, passcode or pin,
     with `inputmode=numeric` or `maxlength` 4–8
  3. **split boxes:** 4–8 adjacent `maxlength=1` inputs
  - Detection covers iframes (`all_frames`) and fields added later (MutationObserver).
- **The chip:**
  - Rendered inside a **closed shadow root** next to the field, showing
    `482913 · VK-HDFCBK · 20s ago`, plus amount/merchant for transaction codes.
  - The code isn't in the page DOM until you click.
- **Fill:** uses the native value setter plus `input`/`change` events so React, Vue and Angular
  forms register it. Split boxes get one digit each. The form is never submitted automatically.
- **Domain rule:**
  - Origin-bound codes are offered only on a matching site (registrable domain).
  - Other codes are offered anywhere, but only if they are less than 3 minutes old.
- **Popup:** recent codes with Copy and Fill buttons, agent status and a "pause" switch.
- **Shortcut:** `⌘⇧Y` fills the newest code into the focused field.

### 2.4 Installer (`install.sh`, plus `uninstall.sh`)
- Builds the agent, signs it, and installs it to `~/Applications/CodeDrop Agent.app`.
- Adds a LaunchAgent plist and the native messaging manifests.
- Opens System Settings → Privacy & Security → Full Disk Access for you to add the agent.
- Extension: "Load unpacked" in developer mode. That's free; publishing to the Chrome Web Store
  later costs a one-time $5.

## 3. Security model

| Risk | Mitigation |
|---|---|
| A malicious page gets a code | No code in the DOM before a click; closed shadow root; origin-bound codes only fill on their own site; codes expire in 3 minutes and are single-use |
| A phishing page asks for your bank code | Origin-bound matching where senders support it; the chip shows sender, amount and merchant; never auto-fill or auto-submit |
| Another app or extension talks to the agent | Unix socket mode 0600; native messaging allowlist names only our extension ID |
| Full Disk Access is too powerful | Granted only to the small agent bundle, never to Chrome; the agent opens `chat.db` read-only and reads nothing else |
| Codes leak via logs or disk | Memory only; logs never contain message text or codes |
| A rebuild resets the permission | Sign with a stable identity (a free Apple ID "Apple Development" certificate via Xcode). Ad-hoc signatures change every build and force you to grant Full Disk Access again. |

## 4. Milestones

| # | Deliverable | Done when |
|---|---|---|
| **M0** spike | Swift CLI that prints new messages from `chat.db` (with Full Disk Access) | New SMS appears within 2 s; `attributedBody` decoded |
| **M1** extractor | Code-extraction library + about 150 synthetic test SMS (Indian banks, UPI, Google, Apple, Amazon, Swiggy, origin-bound, false positives) | ≥ 98% precision on the test set, 0 amounts or phone numbers extracted |
| **M2** agent | LaunchAgent, watcher, in-memory store, socket API | `list`/`subscribe` work; survives sleep/wake and Messages restarts |
| **M3** host + extension skeleton | Native messaging relay, popup listing codes | Popup shows a new code within 2 s |
| **M4** fill | Field detection, chip, fill for single/split/React fields, shortcut | Passes a local test page with 10 field patterns |
| **M5** safety | Expiry, single use, origin-bound matching, transaction warning, pause | Security table above verified by tests |
| **M6** install | `install.sh` / `uninstall.sh`, signing, README with screenshots | Fresh install to first fill takes under 5 minutes |
| **Later** | Email codes (Gmail API or Mail.app), Android forwarder app, Windows/Linux, Web Store listing | — |

## 5. Tech choices
- **Swift 6** (Xcode command-line tools), SQLite3 C API, FSEvents. No dependencies.
- **Extension:** plain JavaScript, no framework and no build step, so the code people load unpacked is the code they can read (changed from TypeScript + esbuild in v0.1). Field patterns are checked with `extension/test/fields.html`; Playwright tests later
  (a local test page with OTP fields).
- **Repo:** `agent/` (Swift package), `extension/`, `scripts/`, `tests/fixtures/` (synthetic SMS,
  sample `chat.db`), `docs/`.

## 6. Open questions
1. Name and icon.
2. Default code lifetime: 3 minutes or 5?
3. Should transaction codes (bank or UPI debits) require a second confirm click?
4. Which browsers besides Chrome: Brave, Arc, Edge?
5. Do you want email codes in v1, or later?
