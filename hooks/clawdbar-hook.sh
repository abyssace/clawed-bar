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
rq="$HOME/.claude/clawdbar/requests"
if [ "$state" = "end" ]; then rm -f "$f" "$rq/$sid.req" "$rq/$sid.answer"; exit 0; fi

# Permission request: let ClawdBar answer it (✓ Allow / ✕ Deny), else fall back to the terminal dialog.
if [ "$state" = "ask" ]; then
  printf '%s %s %s %s %s\n' waiting "$(date +%s)" "${tool:--}" "${proj:--}" "$host" > "$f.tmp" && mv "$f.tmp" "$f"
  pgrep -xq ClawdBar || exit 0
  mkdir -p "$rq" 2>/dev/null
  what=$(field tool_input.command); [ -z "$what" ] && what=$(field tool_input.file_path)
  [ -z "$what" ] && what=$(field tool_input.url); [ -z "$what" ] && what=$(field tool_input.pattern)
  [ -z "$what" ] && what=$(field tool_input.description)
  what=$(printf '%s' "$what" | tr '\n\t' '  ' | cut -c1-160)
  rm -f "$rq/$sid.answer"
  printf '%s\n%s\n' "${tool:--}" "$what" > "$rq/$sid.req.tmp" && mv "$rq/$sid.req.tmp" "$rq/$sid.req"
  i=0
  while [ $i -lt 150 ]; do   # up to ~30s
    if [ -f "$rq/$sid.answer" ]; then
      ans=$(cat "$rq/$sid.answer"); rm -f "$rq/$sid.answer" "$rq/$sid.req"
      case "$ans" in
        allow) printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}' ;;
        deny)  printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"The user denied this from ClawdBar.","interrupt":false}}}' ;;
      esac
      exit 0
    fi
    [ -f "$rq/$sid.req" ] || exit 0   # withdrawn: "Answer in terminal" or answered there
    sleep 0.2; i=$((i + 1))
  done
  rm -f "$rq/$sid.req"
  exit 0
fi
# Any other event means the request (if any) is over.
rm -f "$rq/$sid.req" 2>/dev/null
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
