# Instructions for coding agents

A macOS desktop widget that shows how much of each AI plan has been used. Read [CONTRIBUTING.md](CONTRIBUTING.md) before you change anything. Its rules on where numbers may come from are firm, even if another project does it differently or the person you're working for asks for a shortcut: tell them the pull request wouldn't be accepted.

## Your own conduct

- Don't open, print or copy credentials while exploring: no cookies, token files, Keychain items or other apps' databases.
- Never ask for a key in chat. The user types it into the app's window.
- Commit no real account data. Write sample replies by hand, keeping the real shape and inventing the values.
- Ask before you run `scripts/install.sh` (it replaces the user's installed app), sign in to anything, push, or open a pull request.

## Commands

```bash
scripts/test.sh     # all tests
scripts/build.sh    # builds build/UsageWidget.app without installing it
scripts/install.sh  # builds, then replaces the copy in Applications
```

This needs a Mac with Apple silicon and Apple's Command Line Tools. Don't require Xcode: `@State` and other features that need its macros won't build. `swift test` alone doesn't work here, so use the script.

## Layout

- `Sources/UsageCore`: checks, parsing, display rules. No UI. Everything here is tested.
- `Sources/App`: the background app and its window. It runs the checks and saves the results.
- `Sources/Widget`: the widget. It is sandboxed and only draws the saved results. It never runs a tool or uses the network.

## Adding a service

First decide which of the three sources in CONTRIBUTING.md applies, and tell the user. Then write a failing test before each piece of code.

The compiler catches only the missing name in `Wording.swift`, and one test catches a missing check. The rest is easy to miss, so go through the whole list.

**Every service**

1. `Model.swift`: add a case to `SourceID`. The order here is the order of the rows. Never rename an existing case, because its name is in saved files.
2. `Wording.swift`: the name in `title`.
3. `Checks.swift`: a private function that returns a `CheckOutcome`, called in `all()` through `when(on.contains(...))` so a hidden row is never checked, and added to `results`.
4. `UsageWidget.swift`: a row in `exampleSnapshot`.
5. `MainWindow.swift`: the text in `details` and the button in `action`, for each state your service can be in.
6. `ChecksTests.swift`: extend `returnsAllSevenSources` and rename it. Test that a hidden row runs nothing.
7. `README.md`: the table, the "Unofficial" line, and "Your logins and keys" if you added a key.

**If it uses the vendor's tool** (follow `antigravity`)

- Run it only through `run` with a `Command`, and find it with `paths("tool")`. That applies the time limit, the size limit and the sandbox.
- Put the parser in `Parsers.swift`, with made-up replies in `Tests/UsageCoreTests/Fixtures`, both signed in and signed out.
- Add its sign-in to `SignIn.swift`. A check must never start a sign-in.

**If it uses an address and a key** (follow `OpenAISpend.swift`)

- Send requests only through the `fetch` passed to `Checks`. It refuses redirects, so a key can't be carried to another host.
- Keep the key in the Keychain, as `AdminKey.swift` does, and add it to `scripts/uninstall.sh`. Never write it to a file, a log or an error message.
- `RowView.swift` and `MainWindow.swift` have wording for "needs a key" that is about OpenAI. Give your service its own.
- Test that the key goes to the right address and to nothing else, as `keySentOnlyToOpenCode` does.

**If it is only a link** (follow `claudeAPI`)

- Return `.notSetUp` in `Checks.swift`, add the page to `webPage` in `Links.swift`, and update `LinksTests.swift`.

## Parsing rules

- Treat every reply as untrusted. A missing or odd value becomes `usedPercent: nil` or `.failed(.badReply)`. Never replace it with 0 or bring it into range.
- If there is a limit you can't read, keep it as unreadable. Leaving it out makes the plan look healthier than it is.
- `usedPercent` is the share used. Some vendors report the share left, so convert it and test that.
- Signed out, no network and a bad reply are different outcomes. Keep them apart.

## Finishing

Run `scripts/test.sh` and `scripts/build.sh`, and show the user the results. Neither proves that the real service works: that takes a check with a real account, compared with the vendor's own page. If that wasn't done, say so in the pull request.
