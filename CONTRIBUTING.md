# Contributing to CodeDrop

Thanks for helping! CodeDrop handles one-time codes, so privacy rules come first.

## Never share real messages or codes

- Don't paste real SMS text, codes, phone numbers, account numbers or sender IDs into issues,
  pull requests, tests or logs.
- When a format isn't detected, **rewrite the message**: keep the wording and layout, but
  change every number, name and amount.
- Codes in tests must be made up.

## Adding a message format

Most contributions are new formats for the extractor:

1. Add a `Sample` to `agent/Tests/CodeDropCoreTests/CodeExtractorTests.swift`: in `positives`
   if a code should be found, or in `negatives` if nothing should be.
2. Run the tests: `cd agent && swift test`.
3. If it fails, adjust `agent/Sources/CodeDropCore/CodeExtractor.swift`. Keep every existing
   test passing, especially the negatives; a wrong code is worse than no code.

## Development

```bash
cd agent
swift build
swift test
.build/debug/codedrop extract "Your verification code is 123456"
```

Reading real messages (`codedrop scan` / `watch`) needs Full Disk Access for your terminal.

## Pull requests

- Keep changes focused, with a test for every behavior change.
- Code must never log, print to stderr, or write to disk any message text or code, except the
  CLI's own output that the user asked for.
- Describe how you tested.

## Code of conduct

Be kind and constructive. This project follows the
[Contributor Covenant 2.1](https://www.contributor-covenant.org/version/2/1/code_of_conduct/).

## Releasing (maintainers)

1. Bump `version` in `extension/manifest.json` (and `AgentProtocol.version` if the agent changed).
2. Commit, then tag and push: `git tag -a v0.2.0 -m "CodeDrop 0.2.0" && git push origin v0.2.0`.
3. The **Release** workflow checks the tag matches the manifest, runs the tests, and attaches
   the extension zip and `SHA256SUMS.txt` to the GitHub release (creating it with generated
   notes if needed). Edit the notes on GitHub afterwards.
