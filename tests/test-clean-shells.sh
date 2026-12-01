#!/bin/bash
if [ "${DOTFILES_TEST_CLEAN_ENV:-}" != 1 ]; then
  exec env -i HOME="${HOME:?HOME must be set}" PATH="${PATH:-/usr/bin:/bin}" DOTFILES_TEST_CLEAN_ENV=1 /bin/bash "$0" "$@"
fi
unset BASH_ENV ENV
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
chezmoi_bin="$(command -v chezmoi)"
tmp="$(mktemp -d "$root/.test-clean-shells.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin" "$tmp/cache" "$tmp/zsh"
cp "$root/tests/fixtures/record-ssh" "$tmp/bin/ssh"
chmod +x "$tmp/bin/ssh"

for platform in wsl mac; do
  if [ "$platform" = wsl ]; then
    override='{"chezmoi":{"os":"linux","kernel":{"osrelease":"microsoft"}}}'
  else
    override='{"chezmoi":{"os":"darwin","kernel":{"osrelease":""}}}'
  fi
  "$chezmoi_bin" --source="$root" --override-data "$override" execute-template < "$root/dot_config/dotfiles/env.sh.tmpl" \
    | sed -e "s~\$HOME/.cache/~$tmp/cache/~g" \
          -e "s~_dotfiles_path_front \"\$HOME/.local/bin\"~_dotfiles_path_front \"$tmp/bin\"~" \
          -e "s~\$HOME/.bash_env~$tmp/bash_env~g" > "$tmp/env"
  sed "s~\$HOME/.config/dotfiles/env.sh~$tmp/env~g" "$root/dot_zshenv" > "$tmp/zsh/.zshenv"
  sed "s~\$HOME/.config/dotfiles/env.sh~$tmp/env~g" "$root/dot_bash_env" > "$tmp/bash_env"
  sed -e "s~\$HOME/.config/dotfiles/env.sh~$tmp/env~g" \
      -e "s~\$HOME/.profile~$tmp/no-profile~g" "$root/dot_bash_profile" > "$tmp/bash_profile"
  printf '%s\n' ':' > "$tmp/zsh/.zshrc"
  printf '%s\n' 'set -e' '[ "$(command -v ssh)" = "$TEST_EXPECTED_SSH" ]' \
    '[ "${SSH_AUTH_SOCK:-unset}" = "$TEST_EXPECTED_SOCK" ]' > "$tmp/probe"
  if [ "$platform" = wsl ]; then
    sock=unset
  else
    sock="$HOME/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"
  fi
  for mode in zsh zsh-login bash bash-login zsh-interactive; do
    case "$mode" in
      zsh) shell=(/usr/bin/zsh "$tmp/probe") ;;
      zsh-login) shell=(/usr/bin/zsh -l "$tmp/probe") ;;
      bash) shell=(/bin/bash "$tmp/probe") ;;
      # --noprofile avoids touching the real HOME; source the managed profile copy instead.
      bash-login) shell=(/bin/bash --noprofile -l -c '. "$1"; . "$2"' shell "$tmp/bash_profile" "$tmp/probe") ;;
      zsh-interactive) shell=(/usr/bin/zsh -i "$tmp/probe") ;;
    esac
    env -i HOME="$HOME" PATH=/usr/bin:/bin TERM=dumb ZDOTDIR="$tmp/zsh" BASH_ENV="$tmp/bash_env" \
      TEST_EXPECTED_SSH="$tmp/bin/ssh" TEST_EXPECTED_SOCK="$sock" "${shell[@]}"
    env -i HOME="$HOME" PATH=/usr/bin:/bin TERM=dumb ZDOTDIR="$tmp/zsh" BASH_ENV="$tmp/bash_env" \
      DOTFILES_SSH_USE_LOCAL_AGENT=1 TEST_EXPECTED_SSH="$tmp/bin/ssh" \
      TEST_EXPECTED_SOCK="$HOME/.ssh/local-agent.sock" "${shell[@]}"
  done
done
printf '%s\n' 'Clean WSL/macOS shell startup modes and explicit fallback passed.'