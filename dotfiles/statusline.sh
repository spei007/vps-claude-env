#!/bin/bash
input=$(cat)
model=$(echo "$input" | jq -r '.model.display_name // "?"')
dir=$(echo "$input"   | jq -r '.workspace.current_dir // .cwd // ""')
five=$(echo "$input"  | jq -r '.rate_limits.five_hour.used_percentage // empty | floor')
reset=$(echo "$input" | jq -r '.rate_limits.five_hour.resets_at // empty | floor')
week=$(echo "$input"  | jq -r '.rate_limits.seven_day.used_percentage // empty | floor')
ctx=$(echo "$input"   | jq -r '.context_window.used_percentage // empty | floor')

# remaining time until the 5-hour window resets, e.g. 2h05m
left=""
if [ -n "$reset" ]; then
  secs=$(( reset - $(date +%s) ))
  if [ "$secs" -gt 0 ]; then
    left=$(printf ' (剩%dh%02dm)' $(( secs / 3600 )) $(( secs % 3600 / 60 )))
  else
    left=' (已重置)'
  fi
fi

printf '\033[01;32m%s@%s\033[00m:\033[01;34m%s\033[00m | [%s] 5h: %s%%%s | 周: %s%% | 上下文: %s%%' \
  "$(whoami)" "$(hostname -s)" "$dir" "$model" "${five:-?}" "$left" "${week:-?}" "${ctx:-?}"
