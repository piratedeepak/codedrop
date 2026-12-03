# CodeDrop

[![CI](https://github.com/piratedeepak/codedrop/actions/workflows/ci.yml/badge.svg)](https://github.com/piratedeepak/codedrop/actions/workflows/ci.yml) [![CodeQL](https://github.com/piratedeepak/codedrop/actions/workflows/codeql.yml/badge.svg)](https://github.com/piratedeepak/codedrop/actions/workflows/codeql.yml) [![Release](https://img.shields.io/github/v/release/piratedeepak/codedrop)](https://github.com/piratedeepak/codedrop/releases/latest)

**Fill SMS verification codes in Chrome, the way Safari does.**

Your iPhone already forwards text messages to your Mac. Safari can fill the codes from
them, but Chrome can't. CodeDrop adds that to Chrome (and Brave, Edge and Arc). Everything
runs locally on your Mac, and nothing fills without your click.

📖 **The story behind it:** [I Gave Chrome Safari's Best Little Feature: One-Tap SMS Codes](https://medium.com/@piratedeepak/i-gave-chrome-safaris-best-little-feature-one-tap-sms-codes-735389c777d7) (Medium)

> **Status: early development (v0.1).** All the parts work end to end on a test machine. Expect
> rough edges, and please report codes it misses. See [the plan](docs/PLAN.md).

<p align="center">
  <img src="docs/images/chip-before.png" width="420" alt="A Fill 482913 chip under a six-box verification code field">
  <img src="docs/images/chip-after.png" width="420" alt="The same field with 482913 filled in">
</p>

## How it works

```
iPhone SMS ─▶ Messages on your Mac ─▶ ~/Library/Messages/chat.db
                                            │ read-only
                                   CodeDrop agent (finds codes, keeps them in memory)
                                            │ local socket
                                   Chrome extension ─▶ "Fill 482913 · HDFCBK"
```

- The **agent** watches Messages for new texts and picks out one-time codes.
- The **Chrome extension** spots code fields and shows a fill button next to them.
- They talk over Chrome's native messaging. No network, no cloud, no account.

## Privacy and safety

- **Local only.** Codes never leave your Mac. There is no server and no telemetry.
- **You click to fill.** Pages can't read a code before you choose to fill it, and forms are
  never submitted for you.
- **Short-lived.** Codes are kept in memory for 3 minutes, are single-use, and are never
  written to disk or logs.
- **Site-locked codes.** When a message ends with `@example.com #123456`, the code only fills on
  `example.com`, which helps against phishing.
- **Payment codes show the amount.** Bank and UPI debit codes show the amount before you fill.
- **Minimal permission.** Only the small agent gets Full Disk Access, to read Messages. Chrome
  never does.

See [SECURITY.md](SECURITY.md) to report a vulnerability.

## Requirements

- macOS 13 or later, with Messages set up and **Text Message Forwarding** turned on (iPhone →
  Settings → Apps → Messages → Text Message Forwarding).
- Xcode command-line tools (Swift 6) to build.
- Chrome, Brave, Edge or Arc.

## Install

```bash
git clone https://github.com/piratedeepak/codedrop.git
cd codedrop
./scripts/install.sh
```

The installer builds the agent, installs it in `~/Library/Application Support/CodeDrop`, starts
it with launchd and registers it with every Chromium browser it finds. Nothing needs `sudo`.
Then:

1. **Give the agent Full Disk Access** (it needs this to read Messages): System Settings →
   Privacy & Security → Full Disk Access → **+** → press ⌘⇧G and paste
   `~/Library/Application Support/CodeDrop/bin/codedrop`.
2. **Load the extension:** open `chrome://extensions`, turn on Developer mode, click **Load
   unpacked** and choose the `extension` folder.
3. **Check:** `~/Library/Application\ Support/CodeDrop/bin/codedrop status` should say
   `reading Messages: yes`.

Now focus a verification-code field: when a code arrives, a **Fill 482913** chip appears under it.
<kbd>⌘⇧Y</kbd> fills the focused field, and the toolbar popup lists recent codes with a Copy
button.

To remove everything: `./scripts/uninstall.sh`.

## Command line

```bash
codedrop extract "G-482913 is your Google verification code."   # test the extractor
codedrop status                                                  # is the agent reading Messages?
codedrop list                                                    # codes the agent holds now
codedrop watch                                                   # print codes as they arrive*
```

\*`watch` and `scan` read Messages directly, so the terminal app needs Full Disk Access.

## Project layout

| Path | What |
|---|---|
| `agent/` | Swift package: code extractor, Messages reader, agent (socket server), native messaging host, CLI |
| `extension/` | Chrome extension (Manifest V3, plain JavaScript, no build step). `test/fields.html` is the field test page |
| `scripts/` | `install.sh` and `uninstall.sh` |
| `docs/PLAN.md` | Design, security model and milestones |

## Roadmap

- [x] Code extractor with tests (global services, Indian banks and UPI, origin-bound codes)
- [x] Read-only Messages reader (`text` and `attributedBody`)
- [x] Background agent (LaunchAgent) with an owner-only Unix socket
- [x] Native messaging host
- [x] Chrome extension: field detection, fill chip, popup, shortcut
- [x] Installer for Chrome, Brave, Edge, Arc, Vivaldi, Chromium
- [ ] Signed and notarized build (so Full Disk Access survives updates)
- [ ] Chrome Web Store listing
- [ ] More message formats (send rewritten examples!)
- [ ] Later: email codes, Android forwarder, Windows/Linux

## Contributing

Contributions are welcome, especially **new message formats** for the extractor. Please read
[CONTRIBUTING.md](CONTRIBUTING.md) first, and **never paste a real message or code** into an
issue or test; rewrite it with fake numbers and names.

## License

[MIT](LICENSE)
