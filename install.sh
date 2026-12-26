#!/bin/sh
# One-step install: build the app, register the Claude Code hooks, start at login, launch.
set -e
cd "$(dirname "$0")"
./build.sh
mkdir -p "$HOME/.claude/clawdbar/sessions"
cp hooks/clawdbar-hook.sh "$HOME/.claude/clawdbar/clawdbar-hook.sh"
chmod +x "$HOME/.claude/clawdbar/clawdbar-hook.sh"
# Keep the first backup: when updating, settings.json already has ClawdBar's hooks.
[ -f "$HOME/.claude/settings.json" ] && [ ! -f "$HOME/.claude/settings.json.before-clawdbar" ] && cp "$HOME/.claude/settings.json" "$HOME/.claude/settings.json.before-clawdbar"
[ -f "$HOME/.claude/settings.json" ] || echo '{}' > "$HOME/.claude/settings.json"
python3 install-hooks.py
mkdir -p "$HOME/Library/LaunchAgents"
cat > "$HOME/Library/LaunchAgents/local.clawdbar.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>local.clawdbar</string>
<key>ProgramArguments</key><array><string>/usr/bin/open</string><string>-a</string><string>$HOME/Applications/ClawdBar.app</string></array>
<key>RunAtLoad</key><true/>
</dict></plist>
PLIST
pkill -x ClawdBar 2>/dev/null || true
open "$HOME/Applications/ClawdBar.app"
echo "ClawdBar is running in your menu bar. Restart open Claude Code sessions to pick up the hooks."
