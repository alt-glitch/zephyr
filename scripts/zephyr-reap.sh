# zephyr-reap: kill sidbin's stale dev servers and orphaned workers so they stop
# sitting in swap. Run hourly by zephyr-reap.timer (home/memory.nix); by hand:
#   zephyr-reap --dry-run      # list what would go
#   REAP_AGE_HOURS=12 zephyr-reap
#
# Stale means one of:
#   - a dev-server process (next dev, vite, vitest, pnpm dev, live-local mocks…)
#     older than REAP_AGE_HOURS (default 48); its whole process tree goes with it
#   - a Python multiprocessing forkserver/resource_tracker whose program died
#     (reparented to init or the user manager)
#   - a live-local `e2e-*` compose stack of this user, older than REAP_AGE_HOURS,
#     with no process of this user still working in its worktree
#     (`docker compose down`: containers go, volumes stay)
# Only this user's processes are touched; other users and system services never are.

dry=0
[[ "${1:-}" == --dry-run ]] && dry=1
max_age=$(( ${REAP_AGE_HOURS:-48} * 3600 ))
dev_re='next dev( |$)|^next-server|/bin/vite(\.js)?( |$)|(^| )vite( |$)|vitest(\.mjs)?( |$)|tsx(/dist/cli\.mjs)? e2e/mocks/|pnpm( --filter [^ ]+)? (run )?dev(:[a-z-]+)?( |$)|dev-stack\.sh|turbo( run)? dev( |$)'
orphan_re='multiprocessing\.(forkserver|resource_tracker)'

ps_all=$(ps -u "$(id -u)" -o pid=,ppid=,etimes=,args=)
managers=" 1 $(pgrep -u "$(id -u)" -f '^/.*systemd --user' | tr '\n' ' ' || true)"

# pid + every descendant, from the snapshot above
tree() {
  echo "$1"
  local c
  awk -v p="$1" '$2 == p { print $1 }' <<<"$ps_all" | while read -r c; do tree "$c"; done
}

# this script and its ancestors: never reaped, even if a parent's command line
# happens to match (a shell that ran `zephyr-reap` after `next dev`, say)
self=" "
p=$$
while [[ -n "$p" && "$p" != 0 ]]; do
  self+="$p "
  p=$(awk -v p="$p" '$1 == p { print $2 }' <<<"$ps_all")
done

declare -A doomed=()
while read -r pid ppid age args; do
  [[ -z "$pid" || "$self" == *" $pid "* ]] && continue
  why=""
  if (( age > max_age )) && grep -qE "$dev_re" <<<"$args"; then
    why="dev server, up $(( age / 3600 ))h"
  elif [[ "$managers " == *" $ppid "* ]] && grep -qE "$orphan_re" <<<"$args"; then
    why="orphaned multiprocessing helper"
  fi
  [[ -z "$why" ]] && continue
  echo "reap $pid ($why): ${args:0:120}"
  for p in $(tree "$pid"); do [[ "$self" == *" $p "* ]] || doomed[$p]=1; done
done <<<"$ps_all"

if (( ${#doomed[@]} )) && (( !dry )); then
  kill -TERM "${!doomed[@]}" 2>/dev/null || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    alive=()
    for p in "${!doomed[@]}"; do [[ -d /proc/$p ]] && alive+=("$p"); done
    (( ${#alive[@]} )) || break
    sleep 1
  done
  if (( ${#alive[@]} )); then kill -KILL "${alive[@]}" 2>/dev/null || true; fi
fi

# live-local compose stacks
now=$(date +%s)
declare -A started=() wdir=()
while read -r proj wd at; do
  [[ "$proj" == e2e-* && "$wd" == "$HOME"/* ]] || continue
  t=$(date -d "$at" +%s)
  if (( t > ${started[$proj]:-0} )); then started[$proj]=$t; fi
  wdir[$proj]=$wd
done < <(docker ps -q | xargs -r docker inspect -f \
  '{{index .Config.Labels "com.docker.compose.project"}} {{index .Config.Labels "com.docker.compose.project.working_dir"}} {{.State.StartedAt}}')

for proj in "${!started[@]}"; do
  (( now - started[$proj] > max_age )) || continue
  root=$(git -C "${wdir[$proj]}" rev-parse --show-toplevel 2>/dev/null || echo "${wdir[$proj]}")
  busy=$(for c in /proc/[0-9]*/cwd; do readlink "$c" 2>/dev/null; done \
    | awk -v r="$root" '$0 == r || index($0, r "/") == 1' | wc -l)
  if (( busy )); then continue; fi
  echo "reap compose stack $proj (up $(( (now - started[$proj]) / 3600 ))h, nothing running in $root)"
  if (( !dry )); then docker compose -p "$proj" down; fi
done
