#!/bin/bash
if [ "${DOTFILES_TEST_CLEAN_ENV:-}" != 1 ]; then
  exec env -i HOME="${HOME:?HOME must be set}" PATH="${PATH:-/usr/bin:/bin}" DOTFILES_TEST_CLEAN_ENV=1 /bin/bash "$0" "$@"
fi
unset BASH_ENV ENV
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
chezmoi_bin="$(command -v chezmoi || true)"
tmp="$(mktemp -d "$root/.test-wsl-ssh.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cp "$root/tests/fixtures/record-ssh" "$tmp/bin/ssh.exe"
cp "$root/tests/fixtures/record-ssh" "$tmp/bin/linux-ssh"
cp "$root/tests/fixtures/record-ssh" "$tmp/bin/ssh-keygen.exe"
cp "$root/tests/fixtures/record-ssh" "$tmp/bin/linux-keygen"
cp "$root/tests/fixtures/wslpath" "$tmp/bin/wslpath"
cp "$root/tests/fixtures/aws" "$tmp/bin/aws"
chmod +x "$tmp/bin/ssh.exe" "$tmp/bin/linux-ssh" "$tmp/bin/ssh-keygen.exe" "$tmp/bin/linux-keygen" "$tmp/bin/wslpath" "$tmp/bin/aws"
export TEST_SSH_ARGS="$tmp/args" TEST_SSH_SOCKET="$tmp/socket"
export PATH="$tmp/bin:/usr/bin:/bin"
override='{"chezmoi":{"os":"linux","kernel":{"osrelease":"microsoft"}}}'
if [ -z "$chezmoi_bin" ]; then
  echo 'chezmoi must be on PATH before this test' >&2
  exit 1
fi
"$chezmoi_bin" --source="$root" --override-data "$override" execute-template < "$root/dot_local/bin/executable_ssh.tmpl" \
  | sed -e "s~DOTFILES_WIN_OPENSSH=\"/mnt/c/Windows/System32/OpenSSH\"~DOTFILES_WIN_OPENSSH=\"$tmp/bin\"~" \
        -e "s~exec /usr/bin/ssh~exec $tmp/bin/linux-ssh~" > "$tmp/ssh"
chmod +x "$tmp/ssh"

SSH_AUTH_SOCK=stale "$tmp/ssh" -p 1234 user@example.test printf ok
grep -Fx -- 1234 "$TEST_SSH_ARGS" >/dev/null
[ "$(<"$TEST_SSH_SOCKET")" = unset ]
DOTFILES_SSH_USE_LOCAL_AGENT=1 "$tmp/ssh" user@example.test
[ "$(<"$TEST_SSH_SOCKET")" = "$HOME/.ssh/local-agent.sock" ]
if "$tmp/ssh" -i /tmp/key user@example.test 2>"$tmp/error"; then exit 1; fi
grep -F 'Linux path' "$tmp/error" >/dev/null
"$tmp/ssh" -L 127.0.0.1:3306:db:3306 -L 127.0.0.1:6379:cache:6379 -L3307:db:3307 user@example.test 2>"$tmp/error"
[ "$(awk '/not be reachable from WSL loopback/ { count++ } END { print count + 0 }' "$tmp/error")" = 1 ]

"$chezmoi_bin" --source="$root" --override-data "$override" execute-template < "$root/dot_local/bin/executable_git-ssh-sign-with-agent.tmpl" \
  | sed -e "s~DOTFILES_WIN_OPENSSH=\"/mnt/c/Windows/System32/OpenSSH\"~DOTFILES_WIN_OPENSSH=\"$tmp/bin\"~" \
        -e "s~exec ssh-keygen~exec $tmp/bin/linux-keygen~" > "$tmp/sign"
chmod +x "$tmp/sign"
TEST_WSLPATH_PREFIX='WIN:' "$tmp/sign" -Y sign -n git -f /test/key /test/content
grep -Fx -- WIN:/test/key "$TEST_SSH_ARGS" >/dev/null
grep -Fx -- WIN:/test/content "$TEST_SSH_ARGS" >/dev/null
grep -Fx -- git "$TEST_SSH_ARGS" >/dev/null
if TEST_WSLPATH_FAIL=1 "$tmp/sign" -Y sign -f /test/key 2>"$tmp/error"; then exit 1; fi
grep -F 'cannot convert path' "$tmp/error" >/dev/null
DOTFILES_SSH_USE_LOCAL_AGENT=1 "$tmp/sign" -Y sign
[ "$(<"$TEST_SSH_SOCKET")" = "$HOME/.ssh/local-agent.sock" ]

"$chezmoi_bin" --source="$root" --override-data "$override" execute-template < "$root/dot_local/bin/executable_connect-to-aws-jump-server.sh.tmpl" \
  | sed -e "s~ssh_command=\"\$HOME/.local/bin/ssh\"~ssh_command=\"$tmp/ssh\"~" \
        -e "s~ssh_command=/usr/bin/ssh~ssh_command=\"$tmp/bin/linux-ssh\"~" > "$tmp/jump"
chmod +x "$tmp/jump"
cp "$root/tests/fixtures/cache-ssh-add" "$tmp/bin/ssh-add"
chmod +x "$tmp/bin/ssh-add"
export TEST_CACHE_STATE="$tmp/local-agent-loaded"
if "$tmp/jump" kgm dev 192.0.2.1 2>"$tmp/error"; then exit 1; fi
grep -F "run 'ssh-login' first" "$tmp/error" >/dev/null
touch "$TEST_CACHE_STATE"
SSH_AUTH_SOCK=stale "$tmp/jump" kgm dev 192.0.2.1 2>"$tmp/error"
grep -Fx -- '127.0.0.1:3306:db.example.test:3306' "$TEST_SSH_ARGS" >/dev/null
grep -Fx -- 'gtjump@192.0.2.1' "$TEST_SSH_ARGS" >/dev/null
[ "$(<"$TEST_SSH_SOCKET")" = "$HOME/.ssh/local-agent.sock" ]
DOTFILES_SSH_USE_LOCAL_AGENT=1 DOTFILES_JUMP_USE_WINDOWS_SSH=1 "$tmp/jump" kgm dev 192.0.2.1 2>"$tmp/error"
grep -Fx -- 'gtjump@192.0.2.1' "$TEST_SSH_ARGS" >/dev/null
[ "$(<"$TEST_SSH_SOCKET")" = unset ]
[ "$(awk '/not be reachable from WSL loopback/ { count++ } END { print count + 0 }' "$tmp/error")" = 1 ]

cp "$root/tests/fixtures/cache-op" "$tmp/bin/op"
chmod +x "$tmp/bin/op"
printf '%s\n' 'op://test/key/private key' > "$tmp/manifest"
"$chezmoi_bin" --source="$root" --override-data '{"chezmoi":{"os":"linux","kernel":{"osrelease":"microsoft"}},"git":{"sign_commits":false}}' execute-template < "$root/dot_zshrc.tmpl" \
  | awk '/^_ssh_local_agent_running\(\)/ { capture=1 } /^# Login reminders/ { capture=0 } capture' \
  | sed "s~\$HOME/.config/dotfiles/ssh-keys.txt~$tmp/manifest~" > "$tmp/functions.zsh"
TEST_FUNCTIONS="$tmp/functions.zsh" TEST_CACHE_STATE="$tmp/loaded" SSH_LOCAL_AGENT_SOCK="$tmp/local.sock" \
  DOTFILES_SSH_AGENT_MANAGED=1 DOTFILES_1P_SSH_AUTH_SOCK='' DOTFILES_CACHE_TTL=14400 \
  /usr/bin/zsh -f "$root/tests/fixtures/ssh-login-probe.zsh"
printf '%s\n' 'WSL SSH delegation, fallback and jump invocation passed.'