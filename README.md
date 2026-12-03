# CodeDrop

**Fill SMS verification codes in Chrome, the way Safari does.**

Your iPhone already forwards text messages to your Mac. Safari can fill the codes from
them, but Chrome can't. CodeDrop adds that to Chrome (and Brave, Edge and Arc). Everything
runs locally on your Mac, and nothing fills without your click.

> **Status: early development.** The code extractor and Messages reader work. The background
> agent and Chrome extension are in progress; see [the plan](docs/PLAN.md).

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

## Try the code reader (today)

```bash
cd agent
swift build -c release
.build/release/codedrop extract "G-482913 is your Google verification code."
```

To read your real messages, give the app you run it from (for example Terminal) **Full Disk
Access** in System Settings → Privacy & Security → Full Disk Access, then:

```bash
.build/release/codedrop watch
```

Send yourself a code (for example, log in somewhere with SMS 2FA) and it appears within a second.

## Project layout

| Path | What |
|---|---|
| `agent/` | Swift package: code extractor, Messages reader, CLI, and (soon) the agent and native messaging host |
| `extension/` | Chrome extension (Manifest V3), in progress |
| `scripts/` | Installer and uninstaller, in progress |
| `docs/PLAN.md` | Design, security model and milestones |

## Roadmap

- [x] Code extractor with tests (global services, Indian banks and UPI, origin-bound codes)
- [x] Read-only Messages reader (`text` and `attributedBody`)
- [ ] Background agent (LaunchAgent) with a local socket
- [ ] Native messaging host
- [ ] Chrome extension: field detection, fill chip, popup, shortcut
- [ ] Installer, signing, Brave/Edge/Arc support
- [ ] Later: email codes, Android forwarder, Windows/Linux

## Contributing

Contributions are welcome, especially **new message formats** for the extractor. Please read
[CONTRIBUTING.md](CONTRIBUTING.md) first, and **never paste a real message or code** into an
issue or test; rewrite it with fake numbers and names.

## License

[MIT](LICENSE)
