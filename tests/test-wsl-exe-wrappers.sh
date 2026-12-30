#!/bin/bash
# The op/aws-vault WSL wrappers probe `<exe> --version` before exec'ing the real
# command. A Windows process drains any stdin it inherits, so the probe must not
# share the caller's: `... | op inject` has to receive its whole input.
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
tmp="$(mktemp -d "$root/.test-wsl-exe-wrappers.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
# Like a real .exe under interop: --version drains stdin; anything else echoes it.
cat > "$tmp/bin/op.exe" <<'EXE'
#!/bin/bash
if [ "$1" = --version ]; then cat >/dev/null; exit 0; fi
cat
EXE
chmod +x "$tmp/bin/op.exe"
cp "$tmp/bin/op.exe" "$tmp/bin/aws-vault.exe"
export PATH="$tmp/bin:/usr/bin:/bin"
export HOME="$tmp" # the wrappers ask env.sh for the profile
mkdir -p "$tmp/.config/dotfiles"
echo 'DOTFILES_PROFILE_APPLIED=gravytrain.x' > "$tmp/.config/dotfiles/env.sh"
override='{"chezmoi":{"os":"linux","kernel":{"osrelease":"microsoft"}}}'
input="$(printf 'A=op://Some Vault/Item/field\nB=op://Private/Item/field')"
for tool in op aws-vault; do
  "$chezmoi_bin" --source="$root" --override-data "$override" execute-template \
    < "$root/dot_local/bin/executable_$tool.tmpl" > "$tmp/$tool"
  chmod +x "$tmp/$tool"
  if [ "$(printf '%s' "$input" | "$tmp/$tool" inject)" != "$input" ]; then
    echo "$tool wrapper: startup probe consumed the piped stdin" >&2
    exit 1
  fi
done
echo 'WSL exe wrapper tests passed'
