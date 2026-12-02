#!/usr/bin/env python3
"""Adds ClawdBar hooks to ~/.claude/settings.json without touching existing hooks (idempotent)."""
import json, os
path = os.path.expanduser("~/.claude/settings.json")
hook = os.path.expanduser("~/.claude/clawdbar/clawdbar-hook.sh")
events = {
    "SessionStart": "idle", "UserPromptSubmit": "thinking",
    "PreToolUse": "working", "PostToolUse": "thinking", "PostToolUseFailure": "thinking",
    "PermissionRequest": "ask", "Elicitation": "waiting", "ElicitationResult": "thinking",
    "Stop": "done", "StopFailure": "done", "SessionEnd": "end",
}
d = json.load(open(path))
hooks = d.setdefault("hooks", {})
for ev, state in events.items():
    groups = hooks.setdefault(ev, [])
    groups[:] = [g for g in groups if not any("clawdbar-hook.sh" in h.get("command", "") for h in g.get("hooks", []))]
    entry = {"hooks": [{"type": "command", "command": f'"{hook}" {state}', "timeout": 60 if state == "ask" else 5}]}
    if ev in ("PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionRequest"):
        entry["matcher"] = "*"
    groups.append(entry)
json.dump(d, open(path, "w"), indent=2)
print("ClawdBar hooks installed for:", ", ".join(events))
