<img src="docs/icon.png" width="96" alt="">

# AI Usage Widget

A macOS desktop widget that shows how much of your AI plans you have used, all in one place.

<img src="docs/widget.png" width="345" alt="The widget with example numbers for seven AI services">

*Example numbers.*

> Unofficial. Not made, endorsed or supported by Anthropic, OpenAI, Google or OpenCode.

## What it shows

| Row | How it gets the number | What you need |
|---|---|---|
| Claude, Claude Duet | Asks Claude Code for your usage. No model call | `claude`, signed in |
| OpenAI | Asks Codex for your rate limits | `codex`, signed in |
| Antigravity | `agy usage --json` | `agy`, signed in |
| OpenCode Go | OpenCode's usage address | Go connected in OpenCode |
| Claude API | A link to your usage page in the Claude Console | Nothing |
| OpenAI API | OpenAI's costs address: spending this month (UTC) | An OpenAI admin key |

Use only what you have. Untick the rest under **Rows to show**, and they are not checked at all.

## Install

You need a Mac with Apple silicon and macOS 15 or later. It was built and tested on macOS 27; older versions are untested.

### Option 1: Download the .dmg

**macOS will block the app the first time you open it.** It is self-signed, not notarized: Apple hasn't checked it, and macOS can't confirm who made it. If you'd rather not override that warning, use option 2 and build it from the code yourself.

1. Download [AI-Usage-Widget.dmg](https://github.com/OffByQuant/ai-usage-widget/releases/latest/download/AI-Usage-Widget.dmg), open it, and drag **UsageWidget** to **Applications**.
2. Open **Usage Widget** from Applications. When macOS blocks it, choose **Done**, not **Move to Trash**.
3. Open **System Settings > Privacy & Security**, scroll down to the message about UsageWidget, and click **Open Anyway**. Confirm with your password. The button is there for about an hour after step 2.
4. The app's window opens. It now starts at each login, which you can turn off there.

Only do this with a copy from this repository's [Releases page](https://github.com/OffByQuant/ai-usage-widget/releases). To check your download, compare the output of `shasum -a 256 ~/Downloads/AI-Usage-Widget.dmg` with the checksum listed there.

**To update:** open the app, click **Quit**, and repeat the steps with the new .dmg, replacing the old app.

**To remove it:** in the app, turn off **Start at login**, click **Remove key** if you saved one, and click **Quit**. Then move the app to the Trash and delete `~/Library/Application Support/UsageWidget`.

### Option 2: Build it yourself

This also needs Apple's Command Line Tools (`xcode-select --install`), but not Xcode. macOS doesn't block it, because it's built on your own Mac.

```bash
git clone https://github.com/OffByQuant/ai-usage-widget.git
cd ai-usage-widget
scripts/install.sh
```

This builds the app, puts it in Applications, and starts it now and at each login. To update, run `git pull` and `scripts/install.sh` again. To remove it, run `scripts/uninstall.sh`.

### Add the widget

Right-click the desktop, choose **Edit Widgets**, and search for **AI Usage**. Click a link on any row, or open **Usage Widget** from Applications, to sign in, choose rows or add a key.

**If a tool "wasn't found":** the app looks in `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin`, `~/.npm-global/bin`, `~/.bun/bin` and `~/.volta/bin`. Tools installed through nvm aren't found.

## Your logins and keys

- It never reads browser cookies or your Claude, OpenAI or Google login tokens. Those stay in each vendor's own tool.
- **OpenCode Go key:** read from OpenCode's local database for each check, sent only to `opencode.ai`, and never saved.
- **OpenAI admin key:** kept in your Keychain and sent only to `api.openai.com`. Create one limited to reading usage, with an expiry date, because a full admin key can manage your whole organization. If you build the app yourself, you must enter it again after each update, because macOS lets only the build that saved a key read it. Updates from the .dmg are all signed with the same certificate, so they should keep it.
- Readings are kept in `~/Library/Application Support/UsageWidget/snapshot.json`, which holds no logins or keys.
- There is no analytics, and nothing is sent to the author.

It checks at launch, every hour, after waking, and when you choose **Check now**. During checks, the vendors' tools can't open a browser or read your Documents, Desktop, Downloads or other personal folders.

## Before you use it

- **It can break.** The Claude usage request is undocumented. If a vendor changes something, that row says "Unavailable" or shows its last reading dimmed. It never shows a guess.
- **Check your vendors' terms.** Some restrict automated access. Anthropic's [consumer terms](https://www.anthropic.com/legal/consumer-terms) and OpenAI's [terms of use](https://openai.com/policies/row-terms-of-use/) don't say whether reading your own usage this way is allowed. You use it at your own risk.
- **Claude Duet** credits are shown only when Claude Code reports one. That row hasn't been tested with a real credit.

## Development

```bash
scripts/test.sh    # run the tests
scripts/build.sh   # build without installing
scripts/make-dmg.sh  # build the .dmg, making a signing certificate on the first run
```

There are no third-party packages. The number parsing, display rules and checks are in `Sources/UsageCore`, the background app is in `Sources/App`, and the widget is in `Sources/Widget`.

## Add a service

Missing one you use? Pull requests are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) has the rules, mainly no browser cookies and no saved login tokens. [AGENTS.md](AGENTS.md) has the steps, so you can point Claude Code or another coding agent at the repository.

## Credits

The approach was informed by [CodexBar](https://github.com/steipete/CodexBar) (MIT). No code was copied from it. Built with Claude Code.

[MIT license](LICENSE)
