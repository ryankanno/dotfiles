#!/usr/bin/env bash
# Wait until an agent pane has finished starting, then report its status bar.
# opencode draws the bar as "  ┃  Sp · DeepSeek 4.1 Flash LunaRoute · high" and
# draws an assistant message as "Sp · ... · 2m 14s" with no prefix, so the
# prefix is the only thing that separates the live bar from transcript text.
# A pane started with --prompt comes up on Build with the wrong provider
# (issue #69), so the bar must hold the expected labels across reads.
set -euo pipefail

usage() {
  printf 'usage: pane-ready.sh --target <handle|session:window> (--agent <label> | --layout <name>) [--provider <label>] [--model <label>] [--reads <n>] [--timeout <seconds>]\n' >&2
  exit 2
}

target="" agent="" provider="" model="" layout="" explicit_agent=0 explicit_provider=0 explicit_model=0 reads=2 timeout=60
while [[ $# -gt 0 ]]; do
  case "$1" in
    # The value guards keep a missing option value a usage error (exit 2)
    # rather than a set -u abort (exit 1).
    --target) [[ $# -ge 2 ]] || usage; target="$2"; shift 2 ;;
    --agent) [[ $# -ge 2 ]] || usage; agent="$2"; explicit_agent=1; shift 2 ;;
    --layout) [[ $# -ge 2 ]] || usage; layout="$2"; shift 2 ;;
    --provider) [[ $# -ge 2 ]] || usage; provider="$2"; explicit_provider=1; shift 2 ;;
    --model) [[ $# -ge 2 ]] || usage; model="$2"; explicit_model=1; shift 2 ;;
    --reads) [[ $# -ge 2 ]] || usage; reads="$2"; shift 2 ;;
    --timeout) [[ $# -ge 2 ]] || usage; timeout="$2"; shift 2 ;;
    *) usage ;;
  esac
done
[[ -n "$target" ]] || usage
if [[ -n "$layout" ]]; then
  # Only an opencode layout shows the status bar this waits for, and only a
  # ds41f layout pins a provider and model. An explicit --agent with --layout
  # would be a caller contradiction, so it is a usage error.
  # An explicit label that fights the layout would let a ds41f pane start on
  # the free provider and pass, which is the state issue #69 is about.
  ((explicit_agent == 0 && explicit_provider == 0 && explicit_model == 0)) || usage
  # The accepted names: the four shipped layouts, workmux's -2x variants for
  # opencode 2.x, and the local opencode-sp-ds41f, which pins the model
  # lunaroute/deepseek-4.1-flash.
  case "$layout" in
    opencode-sp | opencode-sp-2x) agent="Sp" ;;
    opencode-sp-ds41f) agent="Sp"; provider="LunaRoute"; model="DeepSeek 4.1 Flash" ;;
    opencode-mp | opencode-mp-2x) agent="Mp" ;;
    *) usage ;;
  esac
fi
[[ -n "$agent" ]] || usage
[[ "$reads" =~ ^[1-9][0-9]*$ ]] || usage
[[ "$timeout" =~ ^[1-9][0-9]*$ ]] || usage
if ((reads > timeout)); then
  printf 'pane-ready: --reads %s cannot settle within --timeout %s\n' "$reads" "$timeout" >&2
  exit 2
fi

# workmux prefixes the tmux window name with its nerdfont glyph, so a bare
# handle is resolved by comparing the name after the last space. Two windows
# that answer to it are an error: the gate would read whichever came first.
if [[ "$target" != *:* ]]; then
  resolved="$(tmux list-windows -a -F '#{session_name}:#{window_name}' 2>/dev/null | while IFS= read -r entry; do
    name="${entry#*:}"
    if [[ "${name##* }" == "$target" ]]; then printf '%s\n' "$entry"; fi
  done)" || true
  if [[ -z "$resolved" ]]; then
    printf 'pane-ready: no tmux window named %s\n' "$target" >&2
    exit 1
  fi
  if [[ "$resolved" == *$'\n'* ]]; then
    printf 'pane-ready: %s names more than one tmux window; pass <session>:<window>\n%s\n' "$target" "$resolved" >&2
    exit 1
  fi
  target="$resolved"
fi

# A target tmux cannot address fails now, not after the whole timeout.
tmux display-message -p -t "$target" '#{window_name}' >/dev/null 2>&1 || {
  printf 'pane-ready: no tmux target %s\n' "$target" >&2
  exit 1
}

# The bottom-most status bar in the capture is the live one; a bar above it is
# text from an earlier render, and a message header has no bar prefix at all.
status_bar() { # capture
  local line bar last=""
  while IFS= read -r line; do
    line="${line#"${line%%[![:space:]]*}"}"
    [[ "$line" == "┃"* ]] || continue
    bar="${line#┃}"
    bar="${bar#"${bar%%[![:space:]]*}"}"
    [[ -n "$bar" ]] || continue
    last="$bar"
  done <<<"$1"
  [[ -n "$last" ]] || return 1
  printf '%s\n' "$last"
}

held=0
capture=""
bar=""
for ((poll = 1; poll <= timeout; poll++)); do
  capture="$(tmux capture-pane -p -t "$target" 2>/dev/null || true)"
  if bar="$(status_bar "$capture")" &&
    [[ "$bar" == "$agent · "* ]] &&
    [[ -z "$provider" || "$bar" == *"$provider"* ]] &&
    [[ -z "$model" || "$bar" == *"$model"* ]]; then
    held=$((held + 1))
    if ((held >= reads)); then
      printf '%s\n' "$bar"
      exit 0
    fi
  else
    held=0
  fi
  if ((poll < timeout)); then sleep 1; fi
done

printf 'pane-ready: %s did not settle on agent %s with provider %s and model %s within %ss\n' \
  "$target" "$agent" "${provider:-any}" "${model:-any}" "$timeout" >&2
printf 'pane-ready: last status bar: %s\n' "${bar:-none}" >&2
printf 'pane-ready: last capture (tail):\n%s\n' "$(printf '%s\n' "$capture" | tail -n 5)" >&2
exit 1
