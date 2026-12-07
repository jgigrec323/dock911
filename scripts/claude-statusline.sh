#!/bin/sh
# Claude Code status line. Saves each session's usage limits for the Dock911 "Claude" widget
# (one file per session, so an idle session can't overwrite a fresher one), then prints them.
input=$(cat)
dir="$HOME/.claude/dock911-status"
mkdir -p "$dir"

printf '%s' "$input" | DIR="$dir" /usr/bin/python3 -I -c '
import json, os, sys, time
data = json.load(sys.stdin)
limits = data.get("rate_limits") or {}
session_id = data.get("session_id")
if limits and session_id:
    saved = {"rate_limits": limits, "transcript_path": data.get("transcript_path")}
    path = os.path.join(os.environ["DIR"], session_id + ".json")
    with open(path + ".tmp", "w") as f:
        json.dump(saved, f)
    os.replace(path + ".tmp", path)

parts = [(data.get("model") or {}).get("display_name", "")]
session = limits.get("five_hour")
if session:
    reset = time.strftime("%H:%M", time.localtime(session["resets_at"]))
    parts.append("session %d%% (reset %s)" % (round(session["used_percentage"]), reset))
week = limits.get("seven_day")
if week:
    parts.append("week %d%%" % round(week["used_percentage"]))
print("  ·  ".join(p for p in parts if p))
'
