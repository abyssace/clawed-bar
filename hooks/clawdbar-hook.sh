#!/bin/sh
# ClawdBar hook: records what each Claude Code session is doing.
# Usage: clawdbar-hook.sh idle|thinking|working|ask|done|end
# Writes ~/.claude/clawdbar/sessions/<session_id> as: "state epoch tool project host"
# Silent on stdout, except the PermissionRequest decision JSON.
state="$1"
dir="$HOME/.claude/clawdbar/sessions"
mkdir -p "$dir" 2>/dev/null
input=$(cat)
field() { v=$(printf '%s' "$input" | plutil -extract "$1" raw -o - - 2>/dev/null) || v=""; printf '%s' "$v"; }
sid=$(field session_id | tr -cd 'A-Za-z0-9_-'); [ -z "$sid" ] && sid=default
tool=$(field tool_name | tr -cd 'A-Za-z0-9_.-')
proj=$(basename "$(field cwd)" 2>/dev/null | tr -cd 'A-Za-z0-9_.-')
f="$dir/$sid"
# Where does this session live? (Orca pane, iTerm, Terminal, VS Code...)
host="${__CFBundleIdentifier:-unknown}"
[ -n "${ORCA_PANE_KEY-}${ORCA_AGENT_PANE-}" ] && host="orca:$host"
host=$(printf '%s' "$host" | tr -cd 'A-Za-z0-9_.:-')
if [ "$state" = "end" ]; then rm -f "$f"; exit 0; fi

# Permission request: ClawdBar shows it and prints your answer (✓ Allow / ✕ Deny). If it prints nothing, Claude
# Code goes on with its normal dialog.
if [ "$state" = "ask" ]; then
  printf '%s %s %s %s %s\n' waiting "$(date +%s)" "${tool:--}" "${proj:--}" "$host" > "$f.tmp" && mv "$f.tmp" "$f"
  app="$HOME/Applications/ClawdBar.app/Contents/MacOS/ClawdBar"
  [ -x "$app" ] && printf '%s' "$input" | "$app" --ask "$sid" 2>/dev/null
  exit 0
fi
# Bash milestones -> celebrate
if [ "$tool" = "Bash" ] && [ "$(field hook_event_name)" = "PostToolUse" ]; then   # PostToolUse = it succeeded
  case "$(field tool_input.command)" in
    *"git push"*) kind=push ;;
    *"git commit"*) kind=commit ;;
    *"npm test"*|*"npm run test"*|*"pnpm test"*|*"yarn test"*|*"bun test"*|*pytest*|*"go test"*|*"cargo test"*|*"swift test"*|*vitest*|*jest*|*rspec*|*"dotnet test"*) kind=tests ;;
    *) kind="" ;;
  esac
  case "$kind" in
    ?*) printf '%s %s\n' "$kind" "$(date +%s)" > "$HOME/.claude/clawdbar/event" ;;
  esac
fi
printf '%s %s %s %s %s\n' "$state" "$(date +%s)" "${tool:--}" "${proj:--}" "$host" > "$f.tmp" && mv "$f.tmp" "$f"
exit 0
