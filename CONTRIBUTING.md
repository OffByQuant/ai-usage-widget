# Contributing

Want a service that isn't here yet? Pull requests are welcome. You can write it yourself or point a coding agent at the repository: [AGENTS.md](AGENTS.md) has the steps and the files to change.

People install this because they can trust it with their accounts, so these rules matter more than any single service.

## Where a number may come from

Use the first of these that works:

1. **The vendor's own command-line tool**, already signed in on the user's Mac. The tool keeps the login, and this app only sees the numbers.
2. **The vendor's usage address, with an API key.** The user adds the key on purpose, limited to reading usage if the vendor offers that, and it is sent only to that vendor. OpenAI API works this way.
3. **A link** to the vendor's usage page, when neither of those exists. Claude API works this way. A link is a perfectly good contribution.

If the vendor doesn't document the command or address, say so in the pull request.

## Never

- Read browser cookies, or ask the user to paste them.
- Read login or session tokens saved by another app or tool, from its files, its database or the Keychain. Other trackers do this. This one doesn't.
- Send anything to anyone except the vendor whose usage is being checked. No analytics.
- Show a guess. If a number can't be read, the row must say so.
- Make a model call or spend the user's quota to find out how much is left.
- Loosen the limits on what vendor tools can do during a check (`checkProfile` in `ProcessRunner.swift`).
- Add a third-party package.

OpenCode Go is the one existing exception: its API key is read from OpenCode's local database. Please don't use it as a pattern for new services. If yours seems to need something similar, open an issue first.

## Before you open a pull request

- One service per pull request, with nothing unrelated in it.
- `scripts/test.sh` passes, with new tests for your service.
- You ran it on your own Mac with a real account, and the number matches the vendor's own page. If you couldn't, say so.
- Sample replies in the tests are made up. No real names, emails, account IDs, keys or usage. Check screenshots too.

In the description, include:

- what the app runs or which address it contacts, what it reads, and where anything is sent
- a link to the vendor's documentation, or a note that there isn't any
- a screenshot of the new row
- what you tested, and what you couldn't
- whether a coding agent wrote it. That's fine, but read the code yourself first

Every pull request is read in full before it is built, because releases run on other people's Macs. Changes to `scripts/`, signing, the Keychain code or `ProcessRunner.swift` get extra attention, so leave them out unless your service can't work without them.

By contributing, you agree that your work is released under the [MIT license](LICENSE).
