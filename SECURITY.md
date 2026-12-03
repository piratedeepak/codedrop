# Security policy

CodeDrop handles one-time codes, so security reports get priority.

## Reporting a vulnerability

Please **don't open a public issue**. Use GitHub's private
[security advisory form](../../security/advisories/new) instead. Include steps to reproduce
with fake data only.

We aim to reply within 7 days.

## What counts

Anything that could let something other than the user get a code, for example:
- a web page reading a code before the user clicks fill
- another extension or local app talking to the agent or native messaging host
- codes or message text written to disk or logs
- a code filled on the wrong site despite an `@domain #code` binding
- the agent reading anything beyond `~/Library/Messages/chat.db`

## Design

See the security model in [docs/PLAN.md](docs/PLAN.md#3-security-model).
