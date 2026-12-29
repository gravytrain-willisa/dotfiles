#!/bin/bash
# One-off, for a machine that had these dotfiles before account profiles: gives an
# existing folder of repositories its profile's name, leaves a link under the old name,
# and takes Claude Code's history along. Claude files that by the folder's real path, so
# with only the link every project would start without its sessions and memory.
#
#   move-project-folders.sh <folder> <profile>        show what it would do
#   move-project-folders.sh <folder> <profile> --go   do it
#
# For example `~/projects gravytrain`, then `~/personal personal`. Quit T3 Code, IDEs and
# agents first, and run it before the first `chezmoi apply` that has profiles, because
# that clones into the profiles' folders. After an interruption, run it again.
set -euo pipefail
umask 077

die() { echo "move-project-folders: $*" >&2; exit 1; }
not_yet() { if [ -n "$go" ]; then die "$@"; else echo "  First: $*"; fi; }
if [ $# -lt 2 ] || [ $# -gt 3 ]; then
  echo "usage: move-project-folders.sh <folder> <profile> [--go]" >&2
  exit 64
fi
profile="$2"
go="${3:-}"
case "$go" in '' | --go) ;; *) die "unknown option: $go" ;; esac

repo="$(cd "$(dirname "$0")/.." && pwd -P)"
# shellcheck disable=SC2016 # a chezmoi template
profiles="$(chezmoi --source="$repo" execute-template '{{ .profiles.default }}{{ range $name, $_ := .profiles.list }} {{ $name }}{{ end }}')" ||
  die "could not read the profiles from $repo"
default="${profiles%% *}"
profiles="${profiles#* }"
case " $profiles " in *" $profile "*) ;; *) die "no such profile: $profile (there are: $profiles)" ;; esac

home="$(cd "$HOME" && pwd -P)" # how programs name it
parent="$(cd "$(dirname "$1")" 2>/dev/null && pwd -P)" || die "no such folder: $1"
name="$(basename "$1")"
[ "$parent" = "$home" ] || die "$1 is not directly in your home folder"
if [ -e "$home/$name" ] || [ -L "$home/$name" ]; then
  # As it is spelled on disk: on a Mac ~/projects also finds ~/Projects, but Claude's
  # history goes by the real name.
  spelled="$(ls -A "$home" | grep -ixF -- "$name" || true)"
  case "
$spelled
" in *"
$name
"*) ;; *) name="${spelled%%
*}" ;; esac
fi
from="$home/$name"
to="$home/projects-$profile"
[ "$from" != "$to" ] || die "$from already has its profile's name"

run() { # shows every command, so that it can be undone by hand
  printf ' '
  printf ' %q' "$@"
  echo
  [ -z "$go" ] || "$@"
}

# "<pid> <folder>" for every program of this user whose current folder is in $from.
users_of_folder() {
  local p dir
  if [ -d /proc/self ]; then
    for p in /proc/[0-9]*; do
      dir="$(readlink "$p/cwd" 2>/dev/null)" || continue
      echo "${p#/proc/} $dir"
    done
  else
    lsof -a -u "$(id -u)" -d cwd -Fpn 2>/dev/null |
      awk '/^p/ { p = substr($0, 2) } /^n/ { print p, substr($0, 2) }'
  fi | while read -r p dir; do
    case "$dir/" in "$from"/*) echo "$p $dir" ;; esac
  done
}

# Not pgrep: on macOS that leaves out the programs that this was started from. And not
# grep -q: that ends early, which pipefail takes for a failure.
if ps -axo comm= | grep -E '(^|/)claude$' >/dev/null; then
  not_yet "Claude Code is running and would go on writing to the old history. Quit it first; T3 Code and IDEs start it too"
fi

echo "Folder:"
[ ! -L "$to" ] || die "$to is a link; it must be a real folder, or not exist yet"
if [ -L "$from" ]; then
  [ "$from" -ef "$to" ] || die "$from is a link to $(readlink "$from"), not to $to"
  echo "  moved already"
else
  if [ -d "$from" ]; then
    if [ -e "$to" ] && { [ ! -d "$to" ] || [ -n "$(ls -A "$to")" ]; }; then
      die "$from and $to both exist and neither is empty. Merge them by hand first"
    fi
    busy="$(users_of_folder)"
    [ -z "$busy" ] || not_yet "these programs are still in there; quit them first (a terminal: cd ~):
$busy"
    [ ! -e "$to" ] || run rmdir "$to" # an apply made it
    run mv "$from" "$to"
  elif [ -e "$from" ]; then
    die "$from is not a folder"
  elif [ ! -d "$to" ]; then
    die "no such folder: $from"
  fi
  run ln -s "projects-$profile" "$from"
fi

# Claude's name for a folder is its path with every other character as "-", so the name
# alone does not tell ~/projects/personal-x from ~/projects-personal/x. The folders that
# its sessions ran in do; one with only a memory goes by the folders there are. Both of
# those would even share one history.
key() { local LC_ALL=C; printf '%s' "${1//[!A-Za-z0-9]/-}"; }
history="$home/.claude/projects"
belongs() { # <history folder>: yes, no, mixed or unsure
  local h="$1" wanted dir seen="" ours="" theirs="" p
  wanted="$(basename "$h")"
  while IFS= read -r dir; do
    [ -n "$dir" ] || continue
    seen=1
    [ "$history/$(key "$dir")" -ef "$h" ] || continue # not by name: a Mac ignores capitals
    case "$dir/" in "$from"/*) ours=1 ;; *) theirs=1 ;; esac
  done <<EOF
$(find "$h" -maxdepth 1 -name '*.jsonl' -exec grep -ho '"cwd":"[^"]*"' {} + 2>/dev/null | sort -u | sed 's/^"cwd":"//;s/"$//')
EOF
  if [ -z "$seen" ]; then
    set -- "$from" "$from"-*
    for p in $profiles; do set -- "$@" "$home/projects-$p"; done
    for p in "$@"; do
      for dir in "$p" "$p"/* "$p"/*/*; do
        if [ -d "$dir" ] && [ "$history/$(key "$dir")" -ef "$h" ]; then
          if [ "$p" = "$from" ]; then ours=1; else theirs=1; fi
        fi
      done
    done
  fi
  case "$ours,$theirs" in
  1,1) echo mixed; return ;;
  1,) echo yes; return ;;
  esac
  [ -z "$seen" ] || { echo no; return; }
  for p in $profiles; do
    case "$wanted-" in "$(key "$home/projects-$p")"-*) echo no; return ;; esac
  done
  echo unsure
}

echo "Claude Code's history:"
old="$(key "$from")"
rc=0
for h in "$history/$old" "$history/$old"[!A-Za-z0-9]*; do
  [ -d "$h" ] || continue
  case "$(belongs "$h")" in
  no) continue ;;
  unsure) echo "  left alone, not clear which folder it is of: $h"; continue ;;
  mixed) echo "  left alone, it belongs to a folder elsewhere too: $h"; continue ;;
  esac
  h="$(basename "$h")"
  new="$(key "$to")${h#"$old"}"
  if [ "$profile" != "$default" ]; then
    # This profile's own Claude has another history. The normal one keeps its copy too:
    # threads that T3 Code already has go on there.
    own="$home/.account-profiles/$profile/claude/projects"
    if [ -e "$own/$new" ]; then
      if ! diff -r "$history/$h" "$own/$new" >/dev/null 2>&1; then # not our finished copy
        echo "  both exist, so merge them by hand: $history/$h and $own/$new" >&2
        rc=1
        continue
      fi
    else
      run mkdir -p "$own"
      [ ! -e "$own/$new.partial" ] || run rm -rf "$own/$new.partial" # of an interrupted run
      run cp -Rp "$history/$h" "$own/$new.partial"
      run mv "$own/$new.partial" "$own/$new"
    fi
  fi
  if [ -e "$history/$new" ]; then
    echo "  both exist, so merge them by hand: $history/$h and $history/$new" >&2
    rc=1
  else
    run mv "$history/$h" "$history/$new"
  fi
done
[ -n "$go" ] || echo "Nothing was changed. Add --go to do this."
exit "$rc"
