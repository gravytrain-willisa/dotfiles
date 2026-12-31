#!/bin/bash
# Checks the native Windows provisioning scripts (run_onchange_after_0028..0030
# 0032 and 0037, run_once_after_0035), the desktop apps script for macOS/WSL (run_onchange_after_0031),
# native update-all (dot_config/dotfiles/update-all.ps1.tmpl) and the shared
# winget.aws_packages, winget.ai_packages and desktop_apps lists they read alongside the WSL install script and the
# zsh update-all. Renders the templates for Windows, then (when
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
# wsl_distro names one that can't exist, so 0032's dry run always plans it.
windows_override='{"chezmoi":{"os":"windows","homeDir":"C:/Users/Windows Tools Test"},"windows":{"tools_root":"D:\\Tools Test\\","wsl_distro":"DotfilesTestDistro"},"wsl":{"memory_gb":20,"swap_gb":16}}'
wsl_override='{"chezmoi":{"os":"linux","kernel":{"osrelease":"6.1.0-microsoft-standard-WSL2"}}}'
for script in 0028-windows-cli-tools 0029-windows-node 0030-windows-python 0032-windows-desktop-apps 0035-windows-remove-npm-ai-clis 0037-windows-wslconfig; do
  prefix=run_onchange_after
  if [ "$script" = 0035-windows-remove-npm-ai-clis ]; then prefix=run_once_after; fi
  chezmoi --source="$root" --override-data "$windows_override" execute-template \
    < "$root/${prefix}_$script.ps1.tmpl" > "$tmp/$script.ps1"
  if LC_ALL=C grep -n '[^ -~	]' "$tmp/$script.ps1" >/dev/null; then
    fail "$script.ps1 contains non-ASCII text, which Windows PowerShell 5.1 misreads without a BOM"
  fi
  head -n 1 "$tmp/$script.ps1" | grep -Fx 'param([switch]$DryRun)' >/dev/null ||
    fail "$script.ps1 must start with its param block"
done
chezmoi --source="$root" --override-data "$windows_override" execute-template \
  < "$root/dot_config/dotfiles/update-all.ps1.tmpl" > "$tmp/update-all.ps1"
if LC_ALL=C grep -n '[^ -~	]' "$tmp/update-all.ps1" >/dev/null; then
  fail "update-all.ps1 contains non-ASCII text, which Windows PowerShell 5.1 misreads without a BOM"
fi
head -n 1 "$tmp/update-all.ps1" | grep -Fx 'param([switch]$DryRun, [switch]$SkipChezmoiUpdate)' >/dev/null ||
  fail "update-all.ps1 must start with its param block"
grep -F '%USERPROFILE%\.config\dotfiles\update-all.ps1' "$root/dot_local/bin/update-all.cmd" >/dev/null ||
  fail 'update-all.cmd does not launch ~\.config\dotfiles\update-all.ps1'

# update-all.ps1 and its .cmd launcher land on native Windows only.
# managed_for <os> prints the target paths chezmoi would manage there.
managed_for() {
  chezmoi --source="$root" --destination="$tmp/dest-$1" \
    --override-data "{\"chezmoi\":{\"os\":\"$1\",\"homeDir\":\"$tmp/dest-$1\",\"kernel\":{\"osrelease\":\"6.1.0-microsoft-standard-WSL2\"}}}" \
    managed --include=files
}
windows_managed="$(managed_for windows)"
linux_managed="$(managed_for linux)"
for file in .config/dotfiles/update-all.ps1 .local/bin/update-all.cmd .local/bin/codex.cmd; do
  printf '%s\n' "$windows_managed" | grep -Fx "$file" >/dev/null || fail "$file is not installed on Windows"
  if printf '%s\n' "$linux_managed" | grep -Fx "$file" >/dev/null; then fail "$file is installed on Linux"; fi
done
for file in .local/bin/op .config/dotfiles/nvm-versions.txt; do
  if printf '%s\n' "$windows_managed" | grep -Fx "$file" >/dev/null; then fail "$file leaked into Windows mode"; fi
done
grep -F "'.local\bin'" "$tmp/0028-windows-cli-tools.ps1" >/dev/null || fail '0028 does not put ~\.local\bin on PATH'

# The WSL fallback update-all uses when Smart App Control blocks chezmoi.exe:
# Linux chezmoi applying this source to a Windows home. With os/homeDir
# overridden and WINDIR passed, it must plan exactly the Windows targets and
# scripts (nothing Unix-only) and render .gitconfig as native chezmoi would.
fallback_out="$(WINDIR='C:\WINDOWS' chezmoi --source="$root" --destination="$tmp/dest-fallback" \
  --config="$tmp/no-config.toml" --persistent-state="$tmp/fallback-state.boltdb" \
  --override-data '{"chezmoi":{"os":"windows","homeDir":"C:/Users/Windows Tools Test"}}' diff --no-pager)"
for target in .gitconfig .config/git/windows-refresh.ps1 .config/dotfiles/update-all.ps1 .local/bin/update-all.cmd \
  0027-windows-git.ps1 0028-windows-cli-tools.ps1 0029-windows-node.ps1 0030-windows-python.ps1 \
  0032-windows-desktop-apps.ps1 0035-windows-remove-npm-ai-clis.ps1 0037-windows-wslconfig.ps1 .local/bin/codex.cmd; do
  printf '%s\n' "$fallback_out" | grep -Fx "+++ b/$target" >/dev/null || fail "WSL fallback does not apply $target"
done
if printf '%s\n' "$fallback_out" | grep -E '^\+\+\+ b/\.(zshrc|zshenv|bash_env|aws|ssh)' >/dev/null; then
  fail "WSL fallback would write Unix-only files: $fallback_out"
fi
printf '%s\n' "$fallback_out" | grep -F 'sshCommand = "\"C:/WINDOWS/System32/OpenSSH/ssh.exe\"' >/dev/null ||
  fail 'WSL fallback did not render .gitconfig with WINDIR'
for needle in '[interpreters.ps1]' 'DOTFILES_CHEZMOI_TMPDIR/p:DOTFILES_CHEZMOI_WINDIR' "--persistent-state=\$DOTFILES_CHEZMOI_STATE"; do
  grep -F -- "$needle" "$tmp/update-all.ps1" >/dev/null || fail "update-all WSL fallback is missing $needle"
done

chezmoi --source="$root" --override-data "$wsl_override" execute-template \
  < "$root/run_once_0015-install-aws-vault.sh.tmpl" > "$tmp/0015.sh"
chezmoi --source="$root" --override-data "$wsl_override" execute-template \
  < "$root/dot_zshrc.tmpl" > "$tmp/zshrc"
bash -n "$tmp/0015.sh"
chezmoi --source="$root" --override-data "$wsl_override" execute-template \
  < "$root/run_onchange_after_0031-desktop-apps.sh.tmpl" > "$tmp/0031.sh"
bash -n "$tmp/0031.sh"
chezmoi --source="$root" --override-data '{"chezmoi":{"os":"darwin"}}' execute-template \
  < "$root/run_onchange_after_0031-desktop-apps.sh.tmpl" > "$tmp/0031-darwin.sh"
bash -n "$tmp/0031-darwin.sh"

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
  grep -F "'$id'," "$tmp/update-all.ps1" >/dev/null || fail "native update-all does not upgrade $id"
done
grep -F "'AuthorSoftware.NVMWindows'" "$tmp/update-all.ps1" >/dev/null || fail 'native update-all does not upgrade nvm-windows 2.x'

# The AI CLIs are winget-installed and upgraded by native Windows only, and are
# no longer npm globals, whose copies would hide them.
ai_ids="$(chezmoi --source="$root" execute-template '{{ range .winget.ai_packages }}{{ .id }} {{ end }}')"
test -n "$ai_ids" || fail 'winget.ai_packages is empty'
for id in $ai_ids; do
  grep -F "@{ Id = '$id';" "$tmp/0028-windows-cli-tools.ps1" >/dev/null || fail "0028 does not install $id"
  grep -F "'$id'," "$tmp/update-all.ps1" >/dev/null || fail "native update-all does not upgrade $id"
done
if grep -E '^(@anthropic-ai/claude-code|@openai/codex)' "$root/dot_config/dotfiles/node-globals.txt" >/dev/null; then
  fail 'node-globals.txt still installs an AI CLI'
fi

# Every desktop app reaches its installers and both update-alls; an entry
# without a key (WSL has no cask) is skipped on that platform.
app_ids="$(chezmoi --source="$root" execute-template '{{ range .desktop_apps }}{{ if and (hasKey . "winget") .winget }}{{ .winget }} {{ end }}{{ end }}')"
casks="$(chezmoi --source="$root" execute-template '{{ range .desktop_apps }}{{ if and (hasKey . "cask") .cask }}{{ .cask }} {{ end }}{{ end }}')"
test -n "$app_ids" || fail 'desktop_apps has no winget IDs'
test -n "$casks" || fail 'desktop_apps has no casks'
app_count="$(printf '%s\n' $app_ids | wc -l | tr -d ' ')"
for id in $app_ids; do
  grep -F "@{ Id = '$id';" "$tmp/0032-windows-desktop-apps.ps1" >/dev/null || fail "0032 does not install $id"
  grep -F "install_winget '$id' " "$tmp/0031.sh" >/dev/null || fail "0031 does not install $id on WSL"
  grep -F "'$id'," "$tmp/update-all.ps1" >/dev/null || fail "native update-all does not upgrade $id"
done
for cask in $casks; do
  grep -F "install_cask '$cask' " "$tmp/0031-darwin.sh" >/dev/null || fail "0031 does not install cask $cask on macOS"
done
test "$(grep -c '^install_cask ' "$tmp/0031-darwin.sh")" = "$(printf '%s\n' $casks | wc -l | tr -d ' ')" ||
  fail '0031 installs a cask for an entry without one'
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
# 0031 on WSL: an app `winget list` finds is skipped; otherwise it's
# installed, 43 (already installed) counts as success, and any other error
# fails the script after trying the rest.
printf '#!/bin/sh\necho "$1 $3" >> "$STUB_LOG"\ncase "$1" in list) exit "$STUB_LIST_STATUS" ;; *) exit "$STUB_INSTALL_STATUS" ;; esac\n' > "$tmp/stub-bin/winget.exe"
for case_status in 0:0:0:0 20:0:0:$app_count 20:43:0:$app_count 20:1:1:$app_count; do
  IFS=: read -r list_status install_status want want_installs <<< "$case_status"
  : > "$tmp/stub.log"
  got=0
  env -i HOME="$tmp" PATH="$tmp/stub-bin:/usr/bin:/bin" STUB_LOG="$tmp/stub.log" \
    STUB_LIST_STATUS="$list_status" STUB_INSTALL_STATUS="$install_status" \
    bash "$tmp/0031.sh" >/dev/null 2>&1 || got=$?
  installs="$(grep -c '^install ' "$tmp/stub.log" || true)"
  test "$installs" = "$want_installs" ||
    fail "0031 ran $installs installs (want $want_installs) with list=$list_status install=$install_status"
  if [ "$want" = 0 ]; then
    test "$got" = 0 || fail "0031 failed ($got) with list=$list_status install=$install_status"
  else
    test "$got" != 0 || fail "0031 succeeded with list=$list_status install=$install_status"
  fi
done

loop="$(grep -F 'for id in Starship.Starship' "$tmp/zshrc")" || fail 'update-all winget loop not found'
for id in $app_ids; do
  case "$loop" in *" $id"*) ;; *) fail "update-all does not upgrade desktop app $id" ;; esac
done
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
# Stand-in pyenv-win list of installable versions: the newest plain 3.14.x is
# 3.14.11 (numerically above 3.14.9), ignoring prereleases and -win32/-arm.
printf '<versions><code>3.14.9</code><code>3.14.11-win32</code><code>3.14.11</code><code>3.14.10</code><code>3.14.12a1</code><code>3.14.11-arm</code><code>3.15.0a1</code><code>3.1.5</code></versions>\n' > "$tmp/pyenv-cache.xml"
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
# run_dry_in <LOCALAPPDATA dir> <NVM_HOME (Windows path)> <script> [script args...]
# chezmoi_blocked=1 makes update-all treat chezmoi.exe as blocked by Smart App
# Control; the default 0 skips the real check, so this machine doesn't matter.
run_dry_in() {
  DOTFILES_NODE_INDEX_FILE="$(native_path "$tmp/index.json")" NVM_HOME="$2" \
    DOTFILES_PYENV_CACHE_FILE="$(native_path "$tmp/pyenv-cache.xml")" \
    LOCALAPPDATA="$(native_path "$1")" ProgramFiles="$(native_path "$tmp/empty")" \
    DOTFILES_TEST_CHEZMOI_BLOCKED="${chezmoi_blocked:-0}" \
    WSLENV="DOTFILES_NODE_INDEX_FILE:DOTFILES_PYENV_CACHE_FILE:NVM_HOME:LOCALAPPDATA:ProgramFiles:DOTFILES_TEST_CHEZMOI_BLOCKED${WSLENV:+:$WSLENV}" \
    "$power_shell" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "$(native_path "$3")" -DryRun "${@:4}" 2>&1 | tr -d '\r'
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
# nvm 2.1.0+ keeps its shim folder beside nvm.exe whatever root is, and shims
# are recreated after the npm.cmd installs. Nothing installed: nothing to trust.
expect "$node_out" 'DRYRUN: prepend to user PATH C:\nvm-dry-run\.nodejs'
case "$node_out" in *'prepend to user PATH D:'*) fail "0029 put the pre-2.1.0 shim folder on PATH: $node_out" ;; esac
case "$node_out" in *'firewall trust'*) fail "0029 trusted commands that aren't installed: $node_out" ;; esac
expect "$node_out" 'DRYRUN: C:\nvm-dry-run\utils\sync.exe reshim'
case "$node_out" in *"invalid version constraint '>=x'"*) ;; *) fail "invalid constraint was not reported: $node_out" ;; esac
case "$node_out" in *'use version 24'*|*'use version 12'*) fail "only the default version may be activated: $node_out" ;; esac

# With globals installed, 0029 and update-all trust the commands they provide
# (package.json "bin": map or string, scoped or not), each once, and no others.
trust_root="$tmp/trust-root"
add_package() {
  mkdir -p "$trust_root/nodejs/$1/node_modules/$2"
  printf '{"name":"%s","bin":%s}\n' "$2" "$3" > "$trust_root/nodejs/$1/node_modules/$2/package.json"
}
for version in v26.3.1 v24.11.0; do
  add_package "$version" @scope/tool '"bin/tool.js"'
  add_package "$version" gulp-cli '{"gulp":"bin/gulp.js"}'
  add_package "$version" npm-check-updates '{"npm-check-updates":"cli.js","ncu":"cli.js"}'
  add_package "$version" not-in-manifest '{"stranger":"cli.js"}'
done
trust_root_json="$(native_path "$trust_root" | sed 's/\\/\\\\/g')"
trust_override="{\"chezmoi\":{\"os\":\"windows\",\"homeDir\":\"C:/Users/Windows Tools Test\"},\"windows\":{\"tools_root\":\"$trust_root_json\",\"wsl_distro\":\"DotfilesTestDistro\"}}"
printf '@scope/tool >=22\ngulp-cli >=10\nnpm-check-updates >=22\n' > "$tmp/trust-globals.txt"
# render_trust <template>: with that manifest in place of node-globals.txt.
render_trust() {
  sed "s#{{ include \"dot_config/dotfiles/node-globals.txt\" | b64enc }}#$(base64 < "$tmp/trust-globals.txt" | tr -d "\r\n")#" "$1" |
    chezmoi --source="$root" --override-data "$trust_override" execute-template
}
render_trust "$root/run_onchange_after_0029-windows-node.ps1.tmpl" > "$tmp/trust-node.ps1"
render_trust "$root/dot_config/dotfiles/update-all.ps1.tmpl" > "$tmp/trust-update-all.ps1"
trust_line='nvm.exe firewall trust module add gulp ncu npm-check-updates tool'
trust_out="$(run_dry "$tmp/trust-node.ps1")"
expect "$trust_out" "DRYRUN: C:\\nvm-dry-run\\$trust_line"
trust_update_out="$(run_dry_in "$tmp/empty" 'C:\nvm-test-missing' "$tmp/trust-update-all.ps1" -SkipChezmoiUpdate)"
expect "$trust_update_out" "DRYRUN: C:\\nvm-dry-run\\$trust_line"

# An nvm older than 2.1.0 still uses the shim folder beside root.
sed 's/(& $Nvm --version) -join/"v2.0.1" -join/' "$tmp/node-fixture.ps1" > "$tmp/node-old-nvm.ps1"
expect "$(run_dry "$tmp/node-old-nvm.ps1")" 'DRYRUN: prepend to user PATH D:\Tools Test\.nodejs'

# The real manifests render and dry-run too.
real_node_out="$(run_dry "$tmp/0029-windows-node.ps1")"
case "$real_node_out" in *'nvm.exe use version 26.3.1'*) ;; *) fail "real nvm-versions.txt dry run did not activate 26: $real_node_out" ;; esac

# No nvm-windows yet: 0028 installs 2.x.
cli_out="$(run_dry "$tmp/0028-windows-cli-tools.ps1")"
case "$cli_out" in *'install --id AuthorSoftware.NVMWindows -e'*) ;; *) fail "0028 did not plan nvm-windows 2.x: $cli_out" ;; esac

# Each AI CLI is either found by `winget list` or planned.
for id in $ai_ids; do
  case "$cli_out" in *"install --id $id -e --silent"*|*' is already installed.'*) ;; *) fail "0028 neither found nor planned $id: $cli_out" ;; esac
done
ai_seen=0
for id in $ai_ids; do
  case "$cli_out" in *"install --id $id -e --silent"*) ai_seen=$((ai_seen + 1)) ;; esac
done
ai_seen=$((ai_seen + $(printf '%s\n' "$cli_out" | grep -c ' is already installed\.$' || true)))
test "$ai_seen" = "$(printf '%s\n' $ai_ids | wc -l | tr -d ' ')" || fail "0028 did not account for every AI CLI: $cli_out"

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

# 0032: each desktop app is either found by `winget list` (this machine's
# real, read-only answer) or planned; the test distro is always planned.
apps_out="$(run_dry "$tmp/0032-windows-desktop-apps.ps1")"
for id in $app_ids; do
  case "$apps_out" in *"install --id $id -e --silent"*|*' is already installed.'*) ;; *) fail "0032 neither found nor planned $id: $apps_out" ;; esac
done
test "$(printf '%s\n' "$apps_out" | grep -c -e ' is already installed\.$' -e 'winget.exe install --id ')" = "$app_count" ||
  fail "0032 did not account for every desktop app: $apps_out"
expect "$apps_out" 'DRYRUN: wsl.exe --install -d DotfilesTestDistro --no-launch'

# 0035 removes an npm copy only once its winget replacement runs. curl.exe
# stands in for the replacements: it is signed and answers --version.
move_root="$tmp/move-root"
move_local="$tmp/move-localappdata"
mkdir -p "$move_root/nodejs/v26.3.1/node_modules/@anthropic-ai/claude-code" \
  "$move_root/nodejs/v24.11.0/node_modules/@openai/codex" "$move_local/Author Software/nvm/.nodejs"
: > "$move_local/Author Software/nvm/nvm.exe"
: > "$move_local/Author Software/nvm/.nodejs/claude.exe"
move_root_win="$(native_path "$move_root")"
move_json="$(printf '%s' "$move_root_win" | sed 's/\\/\\\\/g')"
chezmoi --source="$root" --override-data "{\"chezmoi\":{\"os\":\"windows\",\"homeDir\":\"C:/Users/Windows Tools Test\"},\"windows\":{\"tools_root\":\"$move_json\"}}" \
  execute-template < "$root/run_once_after_0035-windows-remove-npm-ai-clis.ps1.tmpl" > "$tmp/move.ps1"
move_out="$(run_dry_in "$move_local" 'C:\nvm-test-missing' "$tmp/move.ps1" || true)"
case "$move_out" in *'DRYRUN:'*) fail "0035 planned a removal without a replacement: $move_out" ;; esac
case "$move_out" in *'Kept the npm copies of @anthropic-ai/claude-code, @openai/codex'*) ;; *) fail "0035 did not report the kept npm copies: $move_out" ;; esac
if [ -f /mnt/c/Windows/System32/curl.exe ]; then
  for exe in Anthropic.ClaudeCode_test/claude.exe OpenAI.Codex_test/codex-x86_64-pc-windows-msvc.exe; do
    mkdir -p "$move_local/Microsoft/WinGet/Packages/${exe%/*}"
    cp /mnt/c/Windows/System32/curl.exe "$move_local/Microsoft/WinGet/Packages/$exe"
  done
  move_out="$(run_dry_in "$move_local" 'C:\nvm-test-missing' "$tmp/move.ps1")"
  expect "$move_out" "DRYRUN: $move_root_win\\nodejs\\v26.3.1\\npm.cmd uninstall -g --prefix $move_root_win\\nodejs\\v26.3.1 @anthropic-ai/claude-code"
  expect "$move_out" "DRYRUN: $move_root_win\\nodejs\\v24.11.0\\npm.cmd uninstall -g --prefix $move_root_win\\nodejs\\v24.11.0 @openai/codex"
  test "$(printf '%s\n' "$move_out" | grep -c 'npm.cmd uninstall')" = 2 || fail "0035 planned other removals: $move_out"
  expect "$move_out" "DRYRUN: $(native_path "$move_local/Author Software/nvm/utils")\\sync.exe reshim"
  # nvm locks its shims against the user and removes them itself.
  case "$move_out" in *'DRYRUN: delete'*) fail "0035 tried to delete an nvm shim: $move_out" ;; esac

  # codex.cmd finds the zip's exe by pattern, and passes arguments and the
  # exit code through.
  cp "$root/dot_local/bin/codex.cmd" "$tmp/codex.cmd"
  run_codex() {
    (cd /mnt/c && LOCALAPPDATA="$(native_path "$1")" WSLENV="LOCALAPPDATA${WSLENV:+:$WSLENV}" \
      "$power_shell" -NoLogo -NoProfile -ExecutionPolicy Bypass -Command "& '$(native_path "$tmp/codex.cmd")' $2; exit \$LASTEXITCODE" 2>&1 | tr -d '\r')
  }
  case "$(run_codex "$move_local" --version)" in curl\ *) ;; *) fail 'codex.cmd did not run the winget exe' ;; esac
  got=0
  run_codex "$move_local" "--proto '=file' -w 'a (b) & c' 'http://localhost/(x)'" >/dev/null || got=$?
  test "$got" = 1 || fail "codex.cmd returned $got, not the exe's exit code 1"
  codex_missing="$(run_codex "$tmp/empty" --version || true)"
  case "$codex_missing" in *'winget install --id OpenAI.Codex'*) ;; *) fail "codex.cmd did not explain a missing Codex: $codex_missing" ;; esac
fi

python_out="$(run_dry "$tmp/0030-windows-python.ps1")"
pyenv_home='D:\Tools Test\pyenv\pyenv-win\'
expect "$python_out" "DRYRUN: set user env PYENV_ROOT=$pyenv_home"
# No Python installed yet: nothing to refresh the version list with, and never
# the broken `pyenv update`.
case "$python_out" in *'pyenv.bat update'*|*update_versions_cache*) fail "0030 refreshed the version list without a Python: $python_out" ;; esac
# pyenv-versions.txt's "3.14 default", nothing installed: the newest 3.14.x.
expect "$python_out" "DRYRUN: ${pyenv_home}bin\\pyenv.bat install 3.14.11"
expect "$python_out" "DRYRUN: ${pyenv_home}bin\\pyenv.bat global 3.14.11"
expect "$python_out" "DRYRUN: ${pyenv_home}versions\\3.14.11\\python.exe -m pip install --disable-pip-version-check pipx"
expect "$python_out" 'DRYRUN: set user env PIP_CACHE_DIR=D:\Tools Test\cache\pip'
case "$python_out" in *'pyenv-win.git D:\Tools Test\pyenv'*) ;; *) fail "pyenv-win clone not planned: $python_out" ;; esac

# Native update-all, without the chezmoi update + relaunch: scoped winget
# upgrades, newest patch of each nvm-versions.txt line (stub index) with its
# globals, the default made nvm's default, reshim, and the pyenv-win pull.
update_out="$(run_dry_in "$tmp/localappdata-nvm2" 'C:\nvm-test-missing' "$tmp/update-all.ps1" -SkipChezmoiUpdate)"
for id in $ids $ai_ids $app_ids AuthorSoftware.NVMWindows; do
  case "$update_out" in *"winget.exe upgrade --id $id -e --silent"*) ;; *) fail "update-all did not plan winget upgrade of $id: $update_out" ;; esac
done
case "$update_out" in *'chezmoi'*) fail "update-all ran chezmoi despite -SkipChezmoiUpdate: $update_out" ;; esac
expect "$update_out" "DRYRUN: $nvm2_exe install version 26.3.1"
expect "$update_out" "DRYRUN: $nvm2_exe use version 26.3.1"
case "$update_out" in *'D:\Tools Test\nodejs\v26.3.1\npm.cmd install -g --allow-scripts='*) ;; *) fail "update-all did not install globals into the new patch: $update_out" ;; esac
expect "$update_out" "DRYRUN: ${nvm2_exe%\\nvm.exe}\\utils\\sync.exe reshim"
expect "$update_out" "DRYRUN: prepend to user PATH ${nvm2_exe%\\nvm.exe}\\.nodejs"
case "$update_out" in *'npm-check-updates not installed, skipping'*) ;; *) fail "update-all did not skip ncu for versions without it: $update_out" ;; esac
case "$update_out" in *'-C D:\Tools Test\pyenv pull --ff-only'*) ;; *) fail "update-all did not pull pyenv-win: $update_out" ;; esac
expect "$update_out" 'DRYRUN: C:\pyenv-dry-run\python.exe D:\Tools Test\pyenv\.github\scripts\update_versions_cache.py'
case "$update_out" in *'-C D:\Tools Test\pyenv checkout -- pyenv-win/.versions_cache.xml'*'-C D:\Tools Test\pyenv pull --ff-only'*) ;; *) fail "update-all did not reset the version list before pulling: $update_out" ;; esac
case "$update_out" in *'pyenv.bat update'*) fail "update-all still runs the broken pyenv update: $update_out" ;; esac
expect "$update_out" "DRYRUN: ${pyenv_home}bin\\pyenv.bat install 3.14.11"
expect "$update_out" "DRYRUN: ${pyenv_home}versions\\3.14.11\\python.exe -m pip install --upgrade --disable-pip-version-check pip"
expect "$update_out" "DRYRUN: ${pyenv_home}bin\\pyenv.bat global 3.14.11"
expect "$update_out" "DRYRUN: ${pyenv_home}versions\\3.14.11\\python.exe -m pip install --upgrade --disable-pip-version-check openpyxl"
# Full run: chezmoi update first, then the relaunched copy does the rest.
full_out="$(run_dry_in "$tmp/localappdata-nvm2" 'C:\nvm-test-missing' "$tmp/update-all.ps1")"
case "$full_out" in *'chezmoi.exe update'*'winget.exe upgrade --id AuthorSoftware.NVMWindows'*) ;; *) fail "update-all did not chezmoi update then relaunch: $full_out" ;; esac
# chezmoi.exe blocked: Windows Git pulls the source and WSL's chezmoi applies
# it (when this machine's default WSL distribution has chezmoi, as it does
# wherever this test runs from WSL), then the relaunch as before.
# Rendered for a home that has a source clone, which the fallback requires.
mkdir -p "$tmp/fallback-home/.local/share/chezmoi/.git"
fallback_home="$(native_path "$tmp/fallback-home" | tr '\\' /)"
chezmoi --source="$root" --override-data "{\"chezmoi\":{\"os\":\"windows\",\"homeDir\":\"$fallback_home\"}}" execute-template \
  < "$root/dot_config/dotfiles/update-all.ps1.tmpl" > "$tmp/update-all-fallback.ps1"
blocked_out="$(chezmoi_blocked=1 run_dry_in "$tmp/localappdata-nvm2" 'C:\nvm-test-missing' "$tmp/update-all-fallback.ps1")"
case "$blocked_out" in *'chezmoi.exe update'*) fail "update-all ran chezmoi.exe although it is blocked: $blocked_out" ;; esac
case "$blocked_out" in *'updating through WSL instead'*) ;; *'chezmoi was not found in the default WSL distribution'*)
  printf 'Default WSL distribution has no chezmoi; WSL fallback dry run not checked.\n' ;;
  *) fail "update-all did not try the WSL fallback: $blocked_out" ;; esac
case "$blocked_out" in *'updating through WSL instead'*)
  case "$blocked_out" in *'\fallback-home\.local\share\chezmoi pull --autostash --rebase'*) ;; *) fail "WSL fallback did not pull the source: $blocked_out" ;; esac
  case "$blocked_out" in *'wsl.exe -e bash -lc set -f; IFS=;'*'exec chezmoi'*' apply'*) ;; *) fail "WSL fallback did not plan the apply: $blocked_out" ;; esac
  ;;
esac
case "$blocked_out" in *'winget.exe upgrade --id AuthorSoftware.NVMWindows'*) ;; *) fail "update-all did not relaunch after the WSL fallback: $blocked_out" ;; esac

# The interpreter update-all configures runs a .ps1 through Windows
# PowerShell from WSL's chezmoi, and run_onchange tracking holds: applied
# twice, the script runs once.
interp_args="$(sed -n "s/^ *'    args = \(.*\)'\$/\1/p" "$tmp/update-all.ps1")"
test -n "$interp_args" || fail 'interpreter args not found in update-all.ps1'
mkdir -p "$tmp/interp-src" "$tmp/interp-dest"
printf '[interpreters.ps1]\n    command = "sh"\n    args = %s\n' "$interp_args" > "$tmp/interp.toml"
printf 'Write-Output "ps1 ran"\n' > "$tmp/interp-src/run_onchange_after_0001-probe.ps1"
interp_runs=0
for _ in 1 2; do
  interp_out="$(chezmoi --source="$tmp/interp-src" --destination="$tmp/interp-dest" --config="$tmp/interp.toml" \
    --persistent-state="$tmp/interp-state.boltdb" apply 2>&1 | tr -d '\r')"
  case "$interp_out" in *'ps1 ran'*) interp_runs=$((interp_runs + 1)) ;; esac
done
test "$interp_runs" = 1 || fail "interpreter ran the probe script $interp_runs times (want 1): $interp_out"

# The pyenv-win version-list refresh, for real against a stand-in clone: the
# global version's python.exe is chosen, a longer list is kept, and a shorter
# one (a mirror failed) is replaced by the previous list. A .cmd stands in for
# python.exe and copies next.xml over the list, as the generator would.
pyroot="$tmp/pyenv-root"
mkdir -p "$pyroot/.github/scripts" "$pyroot/pyenv-win/versions/3.13.1" "$pyroot/pyenv-win/versions/3.14.7"
: > "$pyroot/.github/scripts/update_versions_cache.py"
printf '3.14.7\n' > "$pyroot/pyenv-win/version"
for v in 3.13.1 3.14.7; do
  printf '@copy /y "%%~dp0next.xml" "%%~dp1..\\..\\pyenv-win\\.versions_cache.xml" >nul\r\n' > "$pyroot/pyenv-win/versions/$v/python.cmd"
  printf '<code>a</code><code>b</code><code>c</code>\n' > "$pyroot/pyenv-win/versions/$v/next.xml"
done
printf '<code>a</code><code>b</code>\n' > "$pyroot/pyenv-win/.versions_cache.xml"
printf 'param([switch]$DryRun)\n{{ template "windows-provision.ps1.tmpl" . }}\n' |
  chezmoi --source="$root" --override-data "$windows_override" execute-template > "$tmp/pyenv-cache.ps1"
cat >> "$tmp/pyenv-cache.ps1" <<'PS1'
$root = $args[0]
$pyenvHome = Join-Path $root 'pyenv-win'
$python = (Get-PyenvPython $pyenvHome) -replace 'python\.exe$', 'python.cmd'
"python=$python"
Update-PyenvVersionCache $root $python
"grown=$(Get-PyenvCacheCount (Join-Path $pyenvHome '.versions_cache.xml'))"
Set-Content -LiteralPath (Join-Path $pyenvHome 'versions\3.14.7\next.xml') -Value '<code>a</code>'
Update-PyenvVersionCache $root $python 3>&1
"shrunk=$(Get-PyenvCacheCount (Join-Path $pyenvHome '.versions_cache.xml'))"
"installed314=$(Resolve-PythonVersion '3.14' $pyenvHome -Installed)"
"installed313=$(Resolve-PythonVersion '3.13' $pyenvHome -Installed)"
"installed312=[$(Resolve-PythonVersion '3.12' $pyenvHome -Installed)]"
"known314=$(Resolve-PythonVersion '3.14' $pyenvHome)"
"known31=$(Resolve-PythonVersion '3.1' $pyenvHome)"
"exact=$(Resolve-PythonVersion '3.12.4' $pyenvHome)"
try { Resolve-PythonVersion '3' $pyenvHome } catch { "bad=$($_.Exception.Message)" }
try { Resolve-PythonVersion '3.99' $pyenvHome } catch { "unknown=$($_.Exception.Message)" }
PS1
for v in 3.13.1 3.14.7; do : > "$pyroot/pyenv-win/versions/$v/python.exe"; done
cache_out="$(DOTFILES_PYENV_CACHE_FILE="$(native_path "$tmp/pyenv-cache.xml")" WSLENV="DOTFILES_PYENV_CACHE_FILE${WSLENV:+:$WSLENV}" "$power_shell" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "$(native_path "$tmp/pyenv-cache.ps1")" "$(native_path "$pyroot")" 2>&1 | tr -d '\r')"
case "$cache_out" in *'versions\3.14.7\python.cmd'*) ;; *) fail "Get-PyenvPython did not pick the global version: $cache_out" ;; esac
expect "$cache_out" 'grown=3'
expect "$cache_out" 'shrunk=3'
case "$cache_out" in *'kept the previous list'*) ;; *) fail "a shorter version list was not reported: $cache_out" ;; esac
expect "$cache_out" 'installed314=3.14.7'
expect "$cache_out" 'installed313=3.13.1'
expect "$cache_out" 'installed312=[]'
expect "$cache_out" 'known314=3.14.11'
expect "$cache_out" 'known31=3.1.5'
expect "$cache_out" 'exact=3.12.4'
case "$cache_out" in *"bad='3' in pyenv-versions.txt is neither"*) ;; *) fail "a malformed pyenv-versions.txt line was not rejected: $cache_out" ;; esac
case "$cache_out" in *"unknown=No Python release matches '3.99'"*) ;; *) fail "an unknown version was not rejected: $cache_out" ;; esac

# 0037 sets only memory and swap in .wslconfig, keeps everything else, saves the
# original once, and changes nothing the second time.
wsl_home="$tmp/wslconfig (home)"
mkdir -p "$wsl_home"
wslconfig_home="$(native_path "$wsl_home" | tr '\\' '/')"
chezmoi --source="$root" --override-data "{\"chezmoi\":{\"os\":\"windows\",\"homeDir\":\"$wslconfig_home\"},\"wsl\":{\"memory_gb\":20,\"swap_gb\":16}}" execute-template \
  < "$root/run_onchange_after_0037-windows-wslconfig.ps1.tmpl" > "$tmp/wslconfig.ps1"
# run_wslconfig <GB of RAM> [script args...]
run_wslconfig() {
  DOTFILES_TEST_RAM_GB="$1" WSLENV="DOTFILES_TEST_RAM_GB${WSLENV:+:$WSLENV}" \
    "$power_shell" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "$(native_path "$tmp/wslconfig.ps1")" "${@:2}" 2>&1 | tr -d '\r'
}
wslconfig_is() {
  test "$(tr -d '\r' < "$wsl_home/.wslconfig")" = "$1" || fail "unexpected .wslconfig: $(cat "$wsl_home/.wslconfig")"
}
out="$(run_wslconfig 32 -DryRun)"
case "$out" in *'DRYRUN: set memory=20GB, swap=16GB in '*) ;; *) fail "0037 dry run: $out" ;; esac
test ! -e "$wsl_home/.wslconfig" || fail '0037 -DryRun wrote .wslconfig'
run_wslconfig 32 >/dev/null
wslconfig_is $'[wsl2]\nmemory=20GB\nswap=16GB'
test ! -e "$wsl_home/.wslconfig.dotfiles-backup" || fail '0037 backed up a file that did not exist'
printf '# mine\r\n[wsl2]\r\nprocessors=4\r\nMemory = 8GB\r\n#swap=1GB\r\n\r\n[experimental]\r\nsparseVhd=true\r\nmemory=keep\r\n' > "$wsl_home/.wslconfig"
cp "$wsl_home/.wslconfig" "$tmp/wslconfig-original"
run_wslconfig 32 >/dev/null
wslconfig_is $'# mine\n[wsl2]\nmemory=20GB\nswap=16GB\nprocessors=4\n#swap=1GB\n\n[experimental]\nsparseVhd=true\nmemory=keep'
cmp "$tmp/wslconfig-original" "$wsl_home/.wslconfig.dotfiles-backup" || fail '0037 did not save the original .wslconfig'
out="$(run_wslconfig 32)"
case "$out" in *'already has memory=20GB, swap=16GB.'*) ;; *) fail "0037 is not idempotent: $out" ;; esac
run_wslconfig 16 >/dev/null
grep -F 'memory=10GB' "$wsl_home/.wslconfig" >/dev/null || fail '0037 did not lower memory on a 16 GB PC'
cmp "$tmp/wslconfig-original" "$wsl_home/.wslconfig.dotfiles-backup" || fail '0037 overwrote its backup'

printf 'Windows tools template and dry-run checks passed.\n'
