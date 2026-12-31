#!/bin/bash
# Checks WSL's /tmp cleanup (run_onchange_0023 and
# .chezmoitemplates/dotfiles-tmp-guard.sh). Linux only. The guard runs without
# root on a throwaway folder; nothing in the real /tmp is touched.
# BASH_ENV would load env.sh, which calls `date`, into the stand-in `date` below.
unset BASH_ENV ENV
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d "$root/.test-tmp-cleanup.XXXXXX")"
holder=''
cleanup() {
  if [ -n "$holder" ]; then kill "$holder" 2>/dev/null || true; fi
  rm -rf "$tmp"
}
trap cleanup EXIT
fail() { printf '%s\n' "$*" >&2; exit 1; }

chezmoi --source="$root" --override-data '{"chezmoi":{"os":"linux","kernel":{"osrelease":"6.1.0-microsoft-standard-WSL2"}},"wsl":{"tmp_max_gb":7}}' \
  execute-template < "$root/run_onchange_0023-configure-tmp-cleanup-timer.sh.tmpl" > "$tmp/0023.sh"
bash -n "$tmp/0023.sh"
# block <file it is written to>: the text 0023 writes there
block() {
  awk -v target="$1 >/dev/null" '
    on && $0 == end { exit }
    on { print }
    index($0, "sudo tee " target) { on = 1; end = $0; sub(/.*<<./, "", end); sub(/.$/, "", end) }' "$tmp/0023.sh"
}

# The installed guard is the file in the repo.
block /usr/local/sbin/dotfiles-tmp-guard > "$tmp/guard"
cmp "$tmp/guard" "$root/.chezmoitemplates/dotfiles-tmp-guard.sh" || fail '0023 installs a different guard'
block /etc/systemd/system/dotfiles-tmp-guard.service | grep -Fx 'Environment=DOTFILES_TMP_MAX_GB=7' >/dev/null ||
  fail 'wsl.tmp_max_gb does not reach the guard'

# Each timer keeps a trigger for its first run: an empty assignment clears all.
for unit in systemd-tmpfiles-clean.timer.d/override.conf dotfiles-tmp-guard.timer; do
  left="$(block "/etc/systemd/system/$unit" | awk -F= '/^On/ { if ($2 == "") out = ""; else out = out " " $1 } END { print out }')"
  case "$left" in *OnBootSec*) ;; *) fail "$unit never fires: its triggers are '$left'" ;; esac
  case "$left" in *OnUnit*) ;; *) fail "$unit does not repeat: its triggers are '$left'" ;; esac
done
block /etc/tmpfiles.d/tmp.conf | grep -Fx 'D /tmp 1777 root root 2d' >/dev/null || fail '/tmp is not emptied at boot and aged at 2 days'
grep -Fx 'sudo systemctl mask tmp.mount' "$tmp/0023.sh" >/dev/null || fail '/tmp stays in memory'

# The guard only looks at change times, which can't be set back, so a copy of
# it runs with the clock moved forward.
box="$tmp/box"
live=11111111-2222-3333-4444-555555555555
dead=99999999-2222-3333-4444-555555555555
fill() {
  rm -rf "$box"
  mkdir -p "$box"/{clickup-sync-a,.pnpm-store,old-build/deep,held,cwd,.X11-unix,systemd-private-x} \
    "$box/claude-1000/project/$live" "$box/claude-1000/project/$dead" "$box/claude-1000/bash-edit-diff" "$box/with space"
  echo x | tee "$box"/{clickup-sync-a,.pnpm-store,old-build/deep,held,cwd,"with space"}/file "$box/loose" "$box/claude-1000/project/$dead/f" >/dev/null
  python3 -c 'import socket, sys, os; os.chdir(sys.argv[1]); socket.socket(socket.AF_UNIX).bind("s")' "$(mkdir -p "$box/agent"; echo "$box/agent")"
}
mkdir "$tmp/bin"
# date +%s, moved forward by $AHEAD minutes
printf '#!/bin/sh\necho $(( $(/usr/bin/date +%%s) + AHEAD * 60 ))\n' > "$tmp/bin/date"
chmod +x "$tmp/bin/date"
# guard <minutes ahead> <percent full> [args...]
guard() {
  AHEAD="$1" DOTFILES_TMP_USAGE="$2" DOTFILES_TMP_ROOT="$box" DOTFILES_TMP_LOCK="$tmp/lock" PATH="$tmp/bin:$PATH" \
    timeout 30 /bin/bash "$tmp/guard" "${@:3}"
}
gone() { local e; for e in "$@"; do [ ! -e "$box/$e" ] || fail "$e was kept"; done; }
kept() { local e; for e in "$@"; do [ -e "$box/$e" ] || fail "$e was removed"; done; }
everything=(clickup-sync-a .pnpm-store old-build held cwd .X11-unix systemd-private-x agent loose "with space" \
  "claude-1000/project/$live" "claude-1000/project/$dead" claude-1000/bash-edit-diff)

fill
(cd "$box/cwd" && exec 8<"$box/held/file" && CLAUDE_CODE_SESSION_ID=$live exec sleep 60) &
holder=$!
until [ "$(cat "/proc/$holder/comm")" = sleep ]; do sleep 0.1; done

guard 600 79 >/dev/null; kept "${everything[@]}"
guard 0 99 >/dev/null; kept "${everything[@]}"                       # all just written
guard 200 0 --caches >/dev/null; kept "${everything[@]}"             # caches: 4 hours
guard 45 99 >/dev/null; gone clickup-sync-a .pnpm-store; kept old-build loose
fill; kill "$holder"
(cd "$box/cwd" && exec 8<"$box/held/file" && CLAUDE_CODE_SESSION_ID=$live exec sleep 60) &
holder=$!
until [ "$(cat "/proc/$holder/comm")" = sleep ]; do sleep 0.1; done
guard 45 80 >/dev/null; gone clickup-sync-a .pnpm-store; kept old-build loose
out="$(guard 90 95)"
gone old-build loose "with space" "claude-1000/project/$dead"
kept held/file cwd .X11-unix systemd-private-x agent/s "claude-1000/project/$live" claude-1000/bash-edit-diff
case "$out" in *'emergency cleanup'*'still 95% full'*) ;; *) fail "the emergency was not reported: $out" ;; esac
fill
guard 241 0 --caches >/dev/null; gone clickup-sync-a .pnpm-store; kept old-build loose held

# The real measurement, against a limit it is far below.
usage="$(sed '/^if \[ "${1:-}" = --caches/,$d' "$tmp/guard"; echo usage)"
pct="$(DOTFILES_TMP_ROOT="$box" DOTFILES_TMP_LOCK="$tmp/lock" bash -c "$usage")"
case "$pct" in '' | *[!0-9]*) fail "usage is not a number: '$pct'" ;; esac

printf '/tmp cleanup checks passed.\n'
