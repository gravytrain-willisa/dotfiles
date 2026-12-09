#!/bin/bash
# Checks the native Windows provisioning scripts (run_onchange_after_0028..0030)
# and the shared winget.aws_packages list they read alongside the WSL install
# script and update-all. Renders the templates for Windows, then (when
# PowerShell is reachable) runs the Node/Python scripts with -DryRun, which
# prints planned commands instead of changing anything.
if [ "${DOTFILES_TEST_CLEAN_ENV:-}" != 1 ]; then
  exec env -i HOME="${HOME:?HOME must be set}" PATH="${PATH:-/usr/bin:/bin}" DOTFILES_TEST_CLEAN_ENV=1 /bin/bash "$0" "$@"
fi
unset BASH_ENV ENV
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d "$root/.test-windows-tools.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

fail() {
  printf '%s\n' "$*" >&2
  exit 1
}

# tools_root is overridden so the dry-run paths prove it comes from the YAML.
windows_override='{"chezmoi":{"os":"windows","homeDir":"C:/Users/Windows Tools Test"},"windows":{"tools_root":"D:\\Tools Test\\"}}'
wsl_override='{"chezmoi":{"os":"linux","kernel":{"osrelease":"6.1.0-microsoft-standard-WSL2"}}}'
for script in 0028-windows-cli-tools 0029-windows-node 0030-windows-python; do
  chezmoi --source="$root" --override-data "$windows_override" execute-template \
    < "$root/run_onchange_after_$script.ps1.tmpl" > "$tmp/$script.ps1"
  if LC_ALL=C grep -n '[^ -~	]' "$tmp/$script.ps1" >/dev/null; then
    fail "$script.ps1 contains non-ASCII text, which Windows PowerShell 5.1 misreads without a BOM"
  fi
  head -n 1 "$tmp/$script.ps1" | grep -Fx 'param([switch]$DryRun)' >/dev/null ||
    fail "$script.ps1 must start with its param block"
done
chezmoi --source="$root" --override-data "$wsl_override" execute-template \
  < "$root/run_once_0015-install-aws-vault.sh.tmpl" > "$tmp/0015.sh"
chezmoi --source="$root" --override-data "$wsl_override" execute-template \
  < "$root/dot_zshrc.tmpl" > "$tmp/zshrc"
bash -n "$tmp/0015.sh"

# The real YAML's tools_root (outside the user profile) reaches the scripts.
real_root="$(chezmoi --source="$root" execute-template '{{ .windows.tools_root }}')"
test "$real_root" = 'C:\dev-tools' || fail "windows.tools_root is '$real_root', expected C:\dev-tools"
real_root_b64="$(printf '%s' "$real_root" | base64 | tr -d '\r\n')"
chezmoi --source="$root" --override-data '{"chezmoi":{"os":"windows","homeDir":"C:/Users/Windows Tools Test"}}' execute-template \
  < "$root/run_onchange_after_0030-windows-python.ps1.tmpl" | grep -F "'$real_root_b64'" >/dev/null ||
  fail 'rendered scripts do not embed windows.tools_root from dotfiles.yaml'

# Every shared AWS/1Password package reaches all three consumers.
ids="$(chezmoi --source="$root" execute-template '{{ range .winget.aws_packages }}{{ .id }} {{ end }}')"
test -n "$ids" || fail 'winget.aws_packages is empty'
for id in $ids; do
  grep -F "'$id'" "$tmp/0028-windows-cli-tools.ps1" >/dev/null || fail "0028 does not install $id"
  grep -F -- "--id $id -e" "$tmp/0015.sh" >/dev/null || fail "0015 does not install $id"
done
# 0015 treats winget's "already installed" (43 through WSL) as success, and
# still fails on any other winget error.
mkdir -p "$tmp/stub-bin"
printf '#!/bin/sh\nexit "$STUB_WINGET_STATUS"\n' > "$tmp/stub-bin/winget.exe"
chmod +x "$tmp/stub-bin/winget.exe"
for case_status in 0:0 43:0 1:1; do
  winget_status="${case_status%%:*}"
  want="${case_status##*:}"
  got=0
  env -i HOME="$tmp" PATH="$tmp/stub-bin:/usr/bin:/bin" STUB_WINGET_STATUS="$winget_status" \
    bash "$tmp/0015.sh" >/dev/null 2>&1 || got=$?
  if [ "$want" = 0 ]; then
    test "$got" = 0 || fail "0015 failed ($got) when winget exited $winget_status"
  else
    test "$got" != 0 || fail "0015 succeeded when winget exited $winget_status"
  fi
done
loop="$(grep -F 'for id in Starship.Starship' "$tmp/zshrc")" || fail 'update-all winget loop not found'
for id in $ids; do
  case "$loop" in *" $id"*) ;; *) fail "update-all does not upgrade $id" ;; esac
done
grep -F "'AuthorSoftware.NVMWindows'" "$tmp/0028-windows-cli-tools.ps1" >/dev/null || fail '0028 does not install nvm-windows 2.x'

power_shell=''
if command -v pwsh >/dev/null 2>&1; then
  power_shell="$(command -v pwsh)"
elif command -v powershell.exe >/dev/null 2>&1; then
  power_shell="$(command -v powershell.exe)"
fi
if [ -z "$power_shell" ]; then
  printf 'PowerShell unavailable; native dry-run checks skipped.\n'
  printf 'Windows tools template checks passed.\n'
  exit 0
fi
native_path() {
  if [[ "$power_shell" == *'.exe' ]] && command -v wslpath >/dev/null 2>&1; then
    wslpath -w "$1"
  else
    printf '%s\n' "$1"
  fi
}

# Stub release index (newest first, as nodejs.org serves it) and a
# nonexistent NVM_HOME, so the dry run doesn't depend on this machine.
printf '[{"version":"v26.3.1"},{"version":"v26.3.0"},{"version":"v24.11.0"},{"version":"v12.22.12"},{"version":"v12.22.11"}]\n' > "$tmp/index.json"
cat > "$tmp/nvm-versions.txt" <<'EOF'
# comment
26 default

24
12.22.11
EOF
cat > "$tmp/node-globals.txt" <<'EOF'
everywhere
modern >=22
legacy <13
range >=13 <25
lt24 <24
le24 <=24
gt24 >24
ge24 >=24
eq24 ==24
eqone =24
invalid >=x
EOF
sed \
  -e "s#{{ include \"dot_config/dotfiles/nvm-versions.txt\" | b64enc }}#$(base64 < "$tmp/nvm-versions.txt" | tr -d "\r\n")#" \
  -e "s#{{ include \"dot_config/dotfiles/node-globals.txt\" | b64enc }}#$(base64 < "$tmp/node-globals.txt" | tr -d "\r\n")#" \
  "$root/run_onchange_after_0029-windows-node.ps1.tmpl" > "$tmp/node-fixture.ps1.tmpl"
chezmoi --source="$root" --override-data "$windows_override" execute-template \
  < "$tmp/node-fixture.ps1.tmpl" > "$tmp/node-fixture.ps1"

# LOCALAPPDATA and ProgramFiles point at stand-ins so this machine's own
# nvm-windows install doesn't leak in, and NVM_HOME at a missing folder (no
# legacy 1.x). The "-nvm2"/"-nvm1" stand-ins contain a fake nvm.exe.
mkdir -p "$tmp/empty" "$tmp/localappdata-nvm2/Author Software/nvm" "$tmp/nvm1-home"
: > "$tmp/localappdata-nvm2/Author Software/nvm/nvm.exe"
: > "$tmp/nvm1-home/nvm.exe"
# run_dry_in <LOCALAPPDATA dir> <NVM_HOME (Windows path)> <script>
run_dry_in() {
  DOTFILES_NODE_INDEX_FILE="$(native_path "$tmp/index.json")" NVM_HOME="$2" \
    LOCALAPPDATA="$(native_path "$1")" ProgramFiles="$(native_path "$tmp/empty")" \
    WSLENV="DOTFILES_NODE_INDEX_FILE:NVM_HOME:LOCALAPPDATA:ProgramFiles${WSLENV:+:$WSLENV}" \
    "$power_shell" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "$(native_path "$3")" -DryRun 2>&1 | tr -d '\r'
}
run_dry() {
  run_dry_in "$tmp/empty" 'C:\nvm-test-missing' "$1"
}

node_out="$(run_dry "$tmp/node-fixture.ps1")"
expect() {
  printf '%s\n' "$1" | grep -Fx -- "$2" >/dev/null || fail "$(printf 'Missing expected line:\n  %s\nin output:\n%s' "$2" "$1")"
}
expect "$node_out" 'DRYRUN: C:\nvm-dry-run\nvm.exe install version 26.3.1'
expect "$node_out" 'DRYRUN: C:\nvm-dry-run\nvm.exe install version 24.11.0'
expect "$node_out" 'DRYRUN: C:\nvm-dry-run\nvm.exe install version 12.22.11'
# Each operator is checked exactly at its boundary (Node 24).
expect "$node_out" 'DRYRUN: D:\Tools Test\nodejs\v26.3.1\npm.cmd install -g --allow-scripts=everywhere,modern,gt24,ge24 everywhere modern gt24 ge24'
expect "$node_out" 'DRYRUN: D:\Tools Test\nodejs\v24.11.0\npm.cmd install -g --allow-scripts=everywhere,modern,range,le24,ge24,eq24,eqone everywhere modern range le24 ge24 eq24 eqone'
expect "$node_out" 'DRYRUN: D:\Tools Test\nodejs\v12.22.11\npm.cmd install -g --allow-scripts=everywhere,legacy,lt24,le24 everywhere legacy lt24 le24'
expect "$node_out" 'DRYRUN: C:\nvm-dry-run\nvm.exe use version 26.3.1'
expect "$node_out" 'DRYRUN: C:\nvm-dry-run\nvm.exe cfg set root=D:\Tools Test\nodejs'
expect "$node_out" 'DRYRUN: set user env npm_config_cache=D:\Tools Test\cache\npm'
# 2.x's shim folder follows root to its parent; PATH must name its .nodejs
# junction there, and shims are recreated after the npm.cmd installs.
expect "$node_out" 'DRYRUN: prepend to user PATH D:\Tools Test\.nodejs'
expect "$node_out" 'DRYRUN: C:\nvm-dry-run\utils\sync.exe reshim'
case "$node_out" in *"invalid version constraint '>=x'"*) ;; *) fail "invalid constraint was not reported: $node_out" ;; esac
case "$node_out" in *'use version 24'*|*'use version 12'*) fail "only the default version may be activated: $node_out" ;; esac

# The real manifests render and dry-run too.
real_node_out="$(run_dry "$tmp/0029-windows-node.ps1")"
case "$real_node_out" in *'nvm.exe use version 26.3.1'*) ;; *) fail "real nvm-versions.txt dry run did not activate 26: $real_node_out" ;; esac

# No nvm-windows yet: 0028 installs 2.x.
cli_out="$(run_dry "$tmp/0028-windows-cli-tools.ps1")"
case "$cli_out" in *'install --id AuthorSoftware.NVMWindows -e'*) ;; *) fail "0028 did not plan nvm-windows 2.x: $cli_out" ;; esac

# nvm-windows 2.x already installed: 0028 skips it, 0029 drives that nvm.exe.
nvm2_exe="$(native_path "$tmp/localappdata-nvm2/Author Software/nvm/nvm.exe")"
nvm2_cli_out="$(run_dry_in "$tmp/localappdata-nvm2" 'C:\nvm-test-missing' "$tmp/0028-windows-cli-tools.ps1")"
case "$nvm2_cli_out" in *NVMWindows*) fail "0028 reinstalled nvm-windows 2.x: $nvm2_cli_out" ;; esac
nvm2_node_out="$(run_dry_in "$tmp/localappdata-nvm2" 'C:\nvm-test-missing' "$tmp/0029-windows-node.ps1")"
expect "$nvm2_node_out" "DRYRUN: $nvm2_exe install version 26.3.1"
# 2.x from winget (2.0.1+) also sets NVM_HOME to its own folder: still 2.x.
nvm2_home="$(native_path "$tmp/localappdata-nvm2/Author Software/nvm")"
nvm2_home_out="$(run_dry_in "$tmp/localappdata-nvm2" "$nvm2_home" "$tmp/0029-windows-node.ps1" || true)"
case "$nvm2_home_out" in *'Legacy nvm-windows 1.x'*) fail "0029 mistook 2.x's NVM_HOME for legacy 1.x: $nvm2_home_out" ;; esac
expect "$nvm2_home_out" "DRYRUN: $nvm2_exe install version 26.3.1"
nvm2_home_cli_out="$(run_dry_in "$tmp/localappdata-nvm2" "$nvm2_home" "$tmp/0028-windows-cli-tools.ps1")"
case "$nvm2_home_cli_out" in *'Legacy nvm-windows 1.x'*|*NVMWindows*) fail "0028 mishandled 2.x with NVM_HOME: $nvm2_home_cli_out" ;; esac

# Legacy 1.x present (NVM_HOME with nvm.exe): 0028 doesn't install 2.x
# beside it, 0029 stops before planning anything.
nvm1_home="$(native_path "$tmp/nvm1-home")"
nvm1_cli_out="$(run_dry_in "$tmp/empty" "$nvm1_home" "$tmp/0028-windows-cli-tools.ps1")"
case "$nvm1_cli_out" in *'Legacy nvm-windows 1.x is installed'*) ;; *) fail "0028 did not warn about nvm-windows 1.x: $nvm1_cli_out" ;; esac
case "$nvm1_cli_out" in *'install --id AuthorSoftware.NVMWindows'*) fail "0028 planned 2.x beside 1.x: $nvm1_cli_out" ;; esac
nvm1_node_out="$(run_dry_in "$tmp/empty" "$nvm1_home" "$tmp/0029-windows-node.ps1" || true)"
case "$nvm1_node_out" in *'Legacy nvm-windows 1.x is installed'*) ;; *) fail "0029 did not stop for nvm-windows 1.x: $nvm1_node_out" ;; esac
case "$nvm1_node_out" in *'DRYRUN:'*) fail "0029 planned commands despite nvm-windows 1.x: $nvm1_node_out" ;; esac

python_out="$(run_dry "$tmp/0030-windows-python.ps1")"
pyenv_home='D:\Tools Test\pyenv\pyenv-win\'
expect "$python_out" "DRYRUN: set user env PYENV_ROOT=$pyenv_home"
expect "$python_out" "DRYRUN: ${pyenv_home}bin\\pyenv.bat update"
expect "$python_out" "DRYRUN: ${pyenv_home}bin\\pyenv.bat install 3.14.7"
expect "$python_out" "DRYRUN: ${pyenv_home}bin\\pyenv.bat global 3.14.7"
expect "$python_out" "DRYRUN: ${pyenv_home}versions\\3.14.7\\python.exe -m pip install --disable-pip-version-check pipx"
expect "$python_out" 'DRYRUN: set user env PIP_CACHE_DIR=D:\Tools Test\cache\pip'
case "$python_out" in *'pyenv-win.git D:\Tools Test\pyenv'*) ;; *) fail "pyenv-win clone not planned: $python_out" ;; esac

printf 'Windows tools template and dry-run checks passed.\n'
