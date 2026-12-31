#!/bin/bash
# Managed by chezmoi (.chezmoitemplates/dotfiles-tmp-guard.sh, installed by
# run_onchange_0023-configure-tmp-cleanup-timer.sh.tmpl). Runs as root.
#
#   dotfiles-tmp-guard            every minute: act only when /tmp is filling up
#     >= 80%  remove rebuildable caches idle for 30 minutes
#     >= 95%  remove everything idle for 60 minutes
#   dotfiles-tmp-guard --caches   every 15 minutes: caches idle for 4 hours
#
# It removes whole entries, never single files, so nothing is left half
# deleted. An entry is a direct child of /tmp or, under claude-<uid>, one
# session's folder. One is kept if anything in it was written or read within
# the idle time, a process has it open, or it holds a socket.
# See what it did: journalctl -t dotfiles-tmp-guard
set -uo pipefail

# The DOTFILES_TMP_* overrides are for tests/test-tmp-cleanup.sh.
root="${DOTFILES_TMP_ROOT:-/tmp}"
limit_gb="${DOTFILES_TMP_MAX_GB:-40}"
lock="${DOTFILES_TMP_LOCK:-/run/dotfiles-tmp-guard.lock}"

say() {
  if [ -n "${DOTFILES_TMP_ROOT:-}" ]; then echo "$*"; else logger -t dotfiles-tmp-guard -- "$*"; fi
}

exec 9>"$lock" || exit 1
flock -n 9 || exit 0

# Percent full: space or inodes, whichever is worse. On disk, where the
# filesystem is far bigger than /tmp should ever be, also /tmp's own size
# against the limit.
usage() {
  local pct used
  if [ -n "${DOTFILES_TMP_USAGE:-}" ]; then echo "$DOTFILES_TMP_USAGE"; return; fi
  pct="$(df --output=pcent,ipcent "$root" | tail -n 1 | tr -dc '0-9 \n' | awk '{ print ($1 + 0 > $2 + 0) ? $1 + 0 : $2 + 0 }')"
  if [ "$(stat -f -c %T "$root")" != tmpfs ]; then
    used="$(du -sxk "$root" 2>/dev/null | cut -f1)"
    used=$(( ${used:-0} * 100 / (limit_gb * 1024 * 1024) ))
    if [ "$used" -gt "$pct" ]; then pct="$used"; fi
  fi
  echo "$pct"
}

# Paths under $root that processes have open, mapped or as working directory,
# and the IDs of running Claude sessions.
open_paths=''
live_ids=''
scan_processes() {
  open_paths="$(
    {
      find /proc/[0-9]* -maxdepth 2 \( -path '*/fd/*' -o -name cwd -o -name exe -o -name root \) \
        -lname "$root/*" -printf '%l\n'
      cat /proc/[0-9]*/maps | awk -v r="$root/" '{ i = index($0, r); if (i) print substr($0, i) }'
    } 2>/dev/null | sort -u
  )"
  live_ids="$(cat /proc/[0-9]*/cmdline /proc/[0-9]*/environ 2>/dev/null | tr '\0' '\n' |
    grep -aoE '[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}' | sort -u)"
}

# is_idle <entry> <minutes>
is_idle() {
  local cutoff path
  if grep -qxF -- "${1##*/}" <<<"$live_ids"; then return 1; fi
  while IFS= read -r path; do
    case "$path" in "$1" | "$1/"* | "$1 "*) return 1 ;; esac
  done <<<"$open_paths"
  cutoff="@$(( $(date +%s) - $2 * 60 ))"
  # Access times count for files only: listing a folder updates its own.
  [ -z "$(find "$1" -xdev \( -type s -o -newerct "$cutoff" -o -newermt "$cutoff" -o -type f -newerat "$cutoff" \) -print -quit 2>&1)" ]
}

# entries <caches|all>: NUL-separated candidates
entries() {
  local entry
  while IFS= read -r -d '' entry; do
    case "${entry##*/}" in
      clickup-sync-* | jest_* | node-compile-cache | v8-compile-cache-* | .pnpm-store) printf '%s\0' "$entry" ;;
      .X*-unix | .X*-lock | .ICE-unix | .font-unix | systemd-private-* | snap-private-tmp | snap.* | lost+found) ;;
      claude-*)
        if [ "$1" = all ]; then
          find "$entry" -xdev -mindepth 2 -maxdepth 2 -type d -name '????????-????-????-????-????????????' -print0
        fi
        ;;
      *) if [ "$1" = all ]; then printf '%s\0' "$entry"; fi ;;
    esac
  done < <(find "$root" -xdev -mindepth 1 -maxdepth 1 -print0)
}

# sweep <caches|all> <idle minutes>
sweep() {
  local entry kb count=0 freed=0
  scan_processes
  while IFS= read -r -d '' entry; do
    if mountpoint -q "$entry" || ! is_idle "$entry" "$2"; then continue; fi
    kb="$(du -sxk "$entry" 2>/dev/null | cut -f1)"
    if rm -rf --one-file-system -- "$entry"; then
      count=$(( count + 1 ))
      freed=$(( freed + ${kb:-0} ))
      if [ "$1" = all ]; then say "removed $entry (${kb:-0} KB)"; fi
    fi
  done < <(entries "$1")
  if [ "$count" -gt 0 ]; then say "$1 idle for $2 min: removed $count entries, $(( freed / 1024 )) MB"; fi
}

if [ "${1:-}" = --caches ]; then
  sweep caches 240
  exit 0
fi

pct="$(usage)"
if [ "$pct" -ge 80 ]; then
  sweep caches 30
fi
if [ "$pct" -ge 95 ]; then
  pct="$(usage)"
  if [ "$pct" -ge 95 ]; then
    say "$root is $pct% full: emergency cleanup"
    sweep all 60
    pct="$(usage)"
    if [ "$pct" -ge 95 ]; then
      say "$root is still $pct% full; everything left is in use or recent. Largest: $(du -xk --max-depth=1 "$root" 2>/dev/null | sort -rn | sed -n 2,6p | awk '{ printf "%s (%d MB) ", $2, $1 / 1024 }')"
    fi
  fi
fi
exit 0
