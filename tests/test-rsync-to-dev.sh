#!/bin/bash
if [ "${DOTFILES_TEST_CLEAN_ENV:-}" != 1 ]; then
  exec env -i HOME="${HOME:?HOME must be set}" PATH="${PATH:-/usr/bin:/bin}" DOTFILES_TEST_CLEAN_ENV=1 /bin/bash "$0" "$@"
fi
unset BASH_ENV ENV
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
chezmoi_bin="$(command -v chezmoi || true)"
if [ -z "$chezmoi_bin" ]; then
  echo 'chezmoi must be on PATH before this test' >&2
  exit 1
fi
tmp="$(mktemp -d "$root/.test-rsync-to-dev.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/home/projects" "$tmp/stages" "$tmp/empty-home"

make_file() {
  mkdir -p "$(dirname "$1")"
  printf 'test fixture\n' > "$1"
}

for project in bi-quote-engine qs-quote-engine; do
  make_file "$tmp/home/projects/$project/target/test.jar"
  make_file "$tmp/home/projects/$project/target/dependency/test-dependency.jar"
  make_file "$tmp/home/projects/$project/src/main/webapp/index.html"
done
for system in bedfords quotesearcher; do
  make_file "$tmp/home/projects/sysadmin-tools/tomcat/application-configs/$system-dev/app.properties"
  make_file "$tmp/home/projects/sysadmin-tools/tomcat/catalina/$system-dev/bin/startup.sh"
  make_file "$tmp/home/projects/sysadmin-tools/tomcat/catalina/$system-dev/conf/server.xml"
done

run_platform() {
  local platform="$1" override rendered functions
  case "$platform" in
    wsl) override='{"chezmoi":{"os":"linux","kernel":{"osrelease":"microsoft"}}}' ;;
    mac) override='{"chezmoi":{"os":"darwin","kernel":{"osrelease":""}}}' ;;
    *) echo "unknown test platform: $platform" >&2; return 1 ;;
  esac
  rendered="$tmp/$platform.zshrc"
  functions="$tmp/$platform-functions.zsh"
  HOME="$tmp/home" "$chezmoi_bin" --source="$root" --override-data "$override" execute-template < "$root/dot_zshrc.tmpl" > "$rendered"
  HOME="$tmp/home" zsh -f -n "$rendered"
  sed -n '/^_rsync-to-dev() {/,/^# Connect to other servers —/p' "$rendered" | sed '$d' > "$functions"
  [ -s "$functions" ]
  zsh -f -n "$functions"
  mkdir -p "$tmp/stages/$platform"
  PLATFORM="$platform" TEST_HOME="$tmp/home" TEST_EMPTY_HOME="$tmp/empty-home" \
    TEST_REMOTE_HOME="$tmp/remote-home/$platform/ubuntu" \
    TEST_REMOTE_DEST="$tmp/remote-root/$platform/safe/destination" \
    TEST_RSYNC_LOG="$tmp/$platform-rsync.log" TEST_SSH_LOG="$tmp/$platform-ssh.log" \
    TEST_SUDO_PWD_LOG="$tmp/$platform-sudo-pwd.log" \
    HOME="$tmp/home" TMPDIR="$tmp/stages/$platform" /usr/bin/zsh -f "$root/tests/fixtures/rsync-to-dev-test.zsh" "$functions"
  [ -z "$(find "$tmp/stages/$platform" -mindepth 1 -print -quit)" ] || {
    echo "$platform left staging files after transfer/failure cases" >&2
    return 1
  }
}

run_platform wsl
run_platform mac
printf '%s\n' 'WSL/macOS rsync deploy ownership, deletion guards, error propagation and cleanup passed.'