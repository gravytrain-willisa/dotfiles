#!/bin/bash
# Checks the macOS/WSL side of the AI coding CLIs: brew-packages.txt entries,
# T3 Code's Linux installer (run_once_0033) and the npm-to-Homebrew move
# (run_once_after_0034), the last two against a stand-in home with stub
# brew/npm/curl. Installs and removes nothing real.
if [ "${DOTFILES_TEST_CLEAN_ENV:-}" != 1 ]; then
  exec env -i HOME="${HOME:?HOME must be set}" PATH="${PATH:-/usr/bin:/bin}" DOTFILES_TEST_CLEAN_ENV=1 /bin/bash "$0" "$@"
fi
unset BASH_ENV ENV
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d "$root/.test-ai-clis.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

fail() {
  printf '%s\n' "$*" >&2
  exit 1
}
render() {
  chezmoi --source="$root" --override-data "{\"chezmoi\":{\"os\":\"$1\",\"kernel\":{\"osrelease\":\"6.1.0-microsoft-standard-WSL2\"}}}" \
    execute-template < "$root/$2"
}

for package in claude-code@latest codex antigravity-cli anomalyco/tap/opencode-v2; do
  grep -Fx "$package" "$root/dot_config/dotfiles/brew-packages.txt" >/dev/null || fail "brew-packages.txt lacks $package"
done

# An install that reads stdin (codex's does) must not swallow the rest of the
# manifest: a stub brew that drains it still sees every package.
for platform in linux darwin; do
  prefix="$tmp/drain-$platform"
  mkdir -p "$prefix/bin" "$prefix/home/.config/dotfiles"
  cat > "$prefix/bin/brew" <<STUB
#!/bin/sh
case "\$1" in
  shellenv) echo 'export PATH="$prefix/bin:\$PATH"' ;;
  install) echo "\$2" >> "$prefix/installed"; cat >/dev/null ;;
  *) cat >/dev/null ;;
esac
STUB
  chmod +x "$prefix/bin/brew"
  cp "$root/dot_config/dotfiles/brew-packages.txt" "$prefix/home/.config/dotfiles/"
  render "$platform" run_onchange_0004-brew-packages.sh.tmpl |
    sed -e "s~/home/linuxbrew/.linuxbrew/bin/brew~$prefix/bin/brew~g" -e "s~/opt/homebrew/bin/brew~$prefix/bin/brew~g" > "$tmp/0004-$platform.sh"
  env -i HOME="$prefix/home" PATH=/usr/bin:/bin /bin/bash "$tmp/0004-$platform.sh" >/dev/null || fail "$platform: 0004 failed"
  want="$(awk '!/^#/ && NF { print $1 }' "$root/dot_config/dotfiles/brew-packages.txt")"
  if [ "$platform" = linux ]; then want="$(printf '%s\n' "$want" | grep -vx jetbrains/junie/junie)"; fi
  test "$(cat "$prefix/installed")" = "$want" || fail "$platform: 0004 skipped packages; it installed: $(tr '\n' ' ' < "$prefix/installed")"
done

# t3: Linux only (macOS renders empty, which chezmoi skips); an existing
# launcher is kept.
test -z "$(render darwin run_once_0033-install-t3-code-linux.sh.tmpl | tr -d '[:space:]')" || fail '0033 is not empty on macOS'
render linux run_once_0033-install-t3-code-linux.sh.tmpl > "$tmp/0033.sh"
head -n 1 "$tmp/0033.sh" | grep -Fx '#!/bin/bash' >/dev/null || fail '0033 must start with its shebang'
mkdir -p "$tmp/bin" "$tmp/t3home/.local/bin"
printf '#!/bin/sh\necho "echo installer-ran"\n' > "$tmp/bin/curl"
chmod +x "$tmp/bin/curl"
run_t3() { env -i HOME="$tmp/t3home" PATH="$tmp/bin:/usr/bin:/bin" /bin/bash "$tmp/0033.sh"; }
test "$(run_t3)" = installer-ran || fail '0033 did not run the installer'
: > "$tmp/t3home/.local/bin/t3"
test -z "$(run_t3)" || fail '0033 ran although t3 exists'
render linux dot_zshrc.tmpl | grep -Fx '    env -u T3CODE_HOME t3 update' >/dev/null || fail 'update-all does not update t3 on Linux'
if render darwin dot_zshrc.tmpl | grep -F 't3 update' >/dev/null; then fail 'update-all updates t3 on macOS'; fi

for platform in linux darwin; do
  home="$tmp/home $platform"
  prefix="$tmp/brew-$platform"
  mkdir -p "$home" "$prefix/bin"
  printf '#!/bin/sh\necho "export HOMEBREW_PREFIX=%s"\n' "$prefix" > "$prefix/bin/brew"
  chmod +x "$prefix/bin/brew"
  render "$platform" run_once_after_0034-remove-npm-ai-clis.sh.tmpl |
    sed -e "s~/home/linuxbrew/.linuxbrew/bin/brew~$prefix/bin/brew~g" -e "s~/opt/homebrew/bin/brew~$prefix/bin/brew~g" > "$tmp/0034-$platform.sh"
  for version in v12.22.12 v24.1.0 v26.1.0; do
    mkdir -p "$home/.nvm/versions/node/$version/bin" "$home/.nvm/versions/node/$version/lib/node_modules/gulp-cli"
    # Stub npm: uninstall -g --prefix <dir> <package>.
    cat > "$home/.nvm/versions/node/$version/bin/npm" <<'STUB'
#!/bin/sh
[ "$1 $2 $3" = 'uninstall -g --prefix' ] || exit 9
[ "$4/bin/npm" = "$0" ] || exit 8
rm -r "$4/lib/node_modules/$5"
STUB
    chmod +x "$home/.nvm/versions/node/$version/bin/npm"
  done
  for version in v24.1.0 v26.1.0; do
    mkdir -p "$home/.nvm/versions/node/$version/lib/node_modules/@anthropic-ai/claude-code" \
      "$home/.nvm/versions/node/$version/lib/node_modules/@openai/codex"
  done
  mkdir -p "$home/.nvm/versions/node/v26.1.0/lib/node_modules/@opencode/cli"
  run_move() { env -i HOME="$home" PATH=/usr/bin:/bin /bin/bash "$tmp/0034-$platform.sh" 2>&1; }
  left() { (cd "$home/.nvm/versions/node" && printf '%s\n' */lib/node_modules/@*/* | tr '\n' ' '); }

  # Homebrew's codex works, its claude doesn't yet: only codex moves, and the
  # script fails so chezmoi retries it.
  printf '#!/bin/sh\n[ "$1" = --version ]\n' > "$prefix/bin/codex"
  printf '#!/bin/sh\nexit 1\n' > "$prefix/bin/claude"
  chmod +x "$prefix/bin/codex" "$prefix/bin/claude"
  got=0
  out="$(run_move)" || got=$?
  test "$got" != 0 || fail "$platform: 0034 succeeded without Homebrew's claude: $out"
  test "$(left)" = 'v24.1.0/lib/node_modules/@anthropic-ai/claude-code v26.1.0/lib/node_modules/@anthropic-ai/claude-code v26.1.0/lib/node_modules/@opencode/cli ' ||
    fail "$platform: unexpected packages left: $(left)"

  # Both work: claude moves too; the hand-installed OpenCode is only named.
  cp "$prefix/bin/codex" "$prefix/bin/claude"
  out="$(run_move)" || fail "$platform: 0034 failed: $out"
  test "$(left)" = 'v26.1.0/lib/node_modules/@opencode/cli ' || fail "$platform: unexpected packages left: $(left)"
  case "$out" in *'npm uninstall -g @opencode/cli'*) ;; *) fail "$platform: 0034 did not mention npm's OpenCode: $out" ;; esac
  for version in v12.22.12 v24.1.0 v26.1.0; do
    test -d "$home/.nvm/versions/node/$version/lib/node_modules/gulp-cli" || fail "$platform: 0034 removed gulp-cli"
  done
  run_move >/dev/null || fail "$platform: 0034 is not repeatable"
done
# No nvm at all (a fresh machine without Node yet).
mkdir "$tmp/bare"
env -i HOME="$tmp/bare" PATH=/usr/bin:/bin /bin/bash "$tmp/0034-linux.sh" || fail '0034 fails without nvm'

printf 'AI CLI checks passed.\n'
