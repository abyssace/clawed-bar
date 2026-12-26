# ClawdBar 🦀

A little Claude that lives in your **macOS menu bar** and reacts live to every Claude Code session — Terminal, iTerm, Orca, VS Code, the Claude app. Made for Macs without a Touch Bar.

## What it does

| Claude is… | Mascot |
|---|---|
| Thinking about your prompt | thought bubble |
| Reading files | reads an open book, turning pages |
| Searching (Grep / Glob) | magnifier over scrolling code |
| Editing / writing | paints on an easel |
| Running commands | types on a laptop |
| Browsing the web / MCP | spins a globe |
| Running subagents | directs mini helpers |
| Anything else | hammers away, sparks flying |
| Working 10+ min / 30+ min | coffee breaks / gets tired and slows down |
| Asking permission | waves with a `?` bubble + notification |
| Done | stomps, then waves a checkered flag |
| `git commit` / `git push` / tests pass | its own celebration with themed confetti |
| Idle 15 min, or late at night | sleeps in a nightcap (Zzz) |

- **Answer permission prompts without switching windows:** ✓ Allow / ✕ Deny from the notification, the menu, or the global hotkeys **⌃⌥Y / ⌃⌥N**. "Answer in terminal…" falls back to Claude Code's normal dialog (it also does so on its own after 30s).
- **All sessions in one menu**, labelled by app (`[Orca]`, `[Terminal]`, …). Click one to jump to it.
- **Notifications** when Claude needs you, cleared automatically once answered.
- Status text (`Bash 12s`), preview of every animation, open at login — all toggleable from the menu.

## Install

Requires macOS 12+ and the Xcode Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/abyssace/clawed-bar.git
cd clawed-bar
./install.sh
```

This builds `~/Applications/ClawdBar.app`, adds hooks to `~/.claude/settings.json` (existing hooks are kept; a backup is saved as `settings.json.before-clawdbar`), sets it to open at login, and launches it.

To update, `git pull` and run `./install.sh` again: the app and its hook have to match.

## How it works

Claude Code [hooks](https://code.claude.com/docs/en/hooks) call `hooks/clawdbar-hook.sh`, which writes each session's state to `~/.claude/clawdbar/sessions/`. The app polls that folder and animates. For `PermissionRequest`, the hook runs `ClawdBar --ask`, which shows the prompt in the menu bar, waits up to 30s for your answer and returns the decision JSON to Claude Code. Claude's questions and plans take more than a yes or no, so ClawdBar only tells you about them and you answer in the terminal.

Only the menu bar app can answer a prompt: the hook and the app check each other's code signature, so another program can't approve something by writing a file or pretending to be ClawdBar. It can't protect you from a program that is already able to change your files: that one could replace ClawdBar, its hook or Claude Code's own settings.

| File | Purpose |
|---|---|
| `Sources/main.swift` | The menu bar app |
| `Sources/MascotView.swift` | Shows the mascot inside the menu bar button |
| `Sources/Permissions.swift` | Carries permission prompts and answers between the hook and the app |
| `hooks/clawdbar-hook.sh` | Hook script that records session state and relays permission answers |
| `install-hooks.py` | Adds the hooks to `~/.claude/settings.json` (idempotent) |
| `build.sh` / `install.sh` | Build the app / full install |

## Uninstall

```sh
pkill -x ClawdBar
rm -rf ~/Applications/ClawdBar.app ~/Library/LaunchAgents/local.clawdbar.plist ~/.claude/clawdbar
```
Then remove the `clawdbar-hook.sh` entries from `~/.claude/settings.json`.

## Credits

The mascot and all its animations (`Sources/Mascot.swift`) are ported from [Touchbar Claude](https://github.com/nokzon/touchbar-claude) by Janelle Tan, as included in [Claude Buddy](https://github.com/SyedAliAsghar-512/claude-buddy) by Syed Ali Asghar. MIT License, see [LICENSE-touchbar-claude](LICENSE-touchbar-claude). The menu bar app, hooks, permission answering and notifications are ClawdBar's own.

## License

[MIT](LICENSE) © abyssace
