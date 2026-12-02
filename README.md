# ClawdBar 🦀

A tiny pixel Claude that lives in your **macOS menu bar** and reacts live to every Claude Code session — Terminal, iTerm, Orca, VS Code, the Claude app. Made for Macs without a Touch Bar.

## What it does

| Claude is… | Mascot |
|---|---|
| Thinking about your prompt | looks around, `…` dots |
| Reading / searching | eyes scan a page |
| Editing / writing | types on a keyboard |
| Running Bash | runs, with speed lines |
| Browsing / MCP | looks up at an orbiting dot |
| Running subagents | a mini helper hops beside it |
| Asking permission | hops with a red `!` + notification |
| Done | happy jump |
| `git commit` / `git push` | confetti party 🎉 |
| Idle / no sessions | sleeps (zzz) |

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

## How it works

Claude Code [hooks](https://code.claude.com/docs/en/hooks) call `hooks/clawdbar-hook.sh`, which writes each session's state to `~/.claude/clawdbar/sessions/`. The app polls that folder and animates. For `PermissionRequest`, the hook writes a request file and waits (up to 30s) for the app to answer `allow` / `deny`, then returns the decision JSON to Claude Code.

| File | Purpose |
|---|---|
| `Sources/main.swift` | The menu bar app (pixel art in `drawClawd` / `frame(for:)`) |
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

Inspired by [Claude Buddy](https://github.com/SyedAliAsghar-512/claude-buddy) by Syed Ali Asghar, built on [Touchbar Claude](https://github.com/nokzon/touchbar-claude) by Janelle Tan. ClawdBar is a separate, from-scratch implementation.

## License

[MIT](LICENSE) © abyssace
