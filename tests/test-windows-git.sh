#!/bin/bash
if [ "${DOTFILES_TEST_CLEAN_ENV:-}" != 1 ]; then
  exec env -i HOME="${HOME:?HOME must be set}" PATH="${PATH:-/usr/bin:/bin}" DOTFILES_TEST_CLEAN_ENV=1 /bin/bash "$0" "$@"
fi
unset BASH_ENV ENV
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d "$root/.test-windows-git.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

fp_a="SHA256:$(printf '%043d' 0 | tr '0' 'A')"
fp_b="SHA256:$(printf '%043d' 0 | tr '0' 'B')"
fp_c="SHA256:$(printf '%043d' 0 | tr '0' 'C')"
fp_d="SHA256:$(printf '%043d' 0 | tr '0' 'D')"
override_format='{"chezmoi":{"os":"windows","homeDir":"C:/Users/Windows Git Test"},"profiles":{"list":{"personal":{"git_owner":"work"}}},"git":{"default_ssh_owner":"work","sign_commits":%s,"ssh_accounts":[{"github_owner":"work","name":"Work O\u0027Neil","email":"work.o\u0027neil@example.test","ssh_key_fingerprint":"%s","signing_key_fingerprint":"%s"},{"github_owner":"personal","name":"Personal Ren\u00e9e","email":"personal@example.test","ssh_key_fingerprint":"%s","signing_key_fingerprint":"%s"},{"github_owner":"client","name":"Client Author","email":"client@example.test","ssh_key_fingerprint":"%s","signing_key_fingerprint":"%s"}]}}'
signed_override="$(printf "$override_format" true "$fp_a" "$fp_a" "$fp_a" "$fp_b" "$fp_c" "$fp_d")"
unsigned_override="$(printf "$override_format" false "$fp_a" "$fp_a" "$fp_a" "$fp_b" "$fp_c" "$fp_d")"
ssh-keygen -q -t ed25519 -N '' -f "$tmp/real-test-key"
real_fingerprint="$(ssh-keygen -lf "$tmp/real-test-key.pub" -E sha256 | awk '{print $2}')"
real_override="$(printf "$override_format" true "$real_fingerprint" "$real_fingerprint" "$real_fingerprint" "$real_fingerprint" "$real_fingerprint" "$real_fingerprint")"

chezmoi --source="$root" --override-data "$signed_override" execute-template < "$root/dot_gitconfig.tmpl" > "$tmp/windows.gitconfig"
chezmoi --source="$root" --override-data '{"chezmoi":{"os":"linux","homeDir":"/home/dotfiles-test"}}' execute-template < "$root/dot_gitconfig.tmpl" > "$tmp/linux.gitconfig"
chezmoi --source="$root" --override-data "$signed_override" execute-template < "$root/dot_config/git/windows-refresh.ps1.tmpl" > "$tmp/windows-refresh.ps1"
chezmoi --source="$root" --override-data "$unsigned_override" execute-template < "$root/dot_gitconfig.tmpl" > "$tmp/windows-unsigned.gitconfig"
chezmoi --source="$root" --override-data "$unsigned_override" execute-template < "$root/dot_config/git/windows-refresh.ps1.tmpl" > "$tmp/windows-refresh-unsigned.ps1"
chezmoi --source="$root" --override-data "$real_override" execute-template < "$root/dot_config/git/windows-refresh.ps1.tmpl" > "$tmp/windows-refresh-real.ps1"
home_b64="$(printf '%s' 'C:/Users/Windows Git Test' | base64 | tr -d '\r\n')"
grep -F "FromBase64String('$home_b64')" "$tmp/windows-refresh.ps1" >/dev/null
grep -F "FromBase64String('$home_b64')" <(chezmoi --source="$root" --override-data "$signed_override" execute-template < "$root/run_after_0027-windows-git.ps1.tmpl") >/dev/null
WINDIR='D:\Windows Test' chezmoi --source="$root" --override-data "$signed_override" execute-template < "$root/dot_gitconfig.tmpl" > "$tmp/windows-alternate-dir.gitconfig"
test "$(git config --file "$tmp/windows-alternate-dir.gitconfig" --get core.sshCommand)" = '"D:/Windows Test/System32/OpenSSH/ssh.exe" -F "C:/Users/Windows Git Test/.config/git/windows_ssh_config"'
test "$(git config --file "$tmp/windows-alternate-dir.gitconfig" --get gpg.ssh.program)" = 'D:/Windows Test/System32/OpenSSH/ssh-keygen.exe'
dry_run_output="$(chezmoi --source="$root" --destination="$tmp/destination" --override-data "$signed_override" apply --dry-run --verbose 2>&1)"
case "$dry_run_output" in
    *windows-refresh.ps1*) ;;
    *) printf 'Windows dry-run did not select the Git refresh target:\n%s\n' "$dry_run_output" >&2; exit 1 ;;
esac
case "$dry_run_output" in
    *.zshrc*|*.bash_env*|*.zprofile*) printf 'Windows dry-run selected an unrelated Unix dotfile:\n%s\n' "$dry_run_output" >&2; exit 1 ;;
esac
windows_scripts="$(chezmoi --source="$root" --destination="$tmp/destination" --override-data "$signed_override" managed --include=scripts)"
test "$windows_scripts" = $'0027-windows-git.ps1\n0028-windows-cli-tools.ps1\n0029-windows-node.ps1\n0030-windows-python.ps1\n0032-windows-desktop-apps.ps1\n0035-windows-remove-npm-ai-clis.ps1' || { printf 'Unexpected Windows scripts:\n%s\n' "$windows_scripts" >&2; exit 1; }
windows_files="$(chezmoi --source="$root" --destination="$tmp/destination" --override-data "$signed_override" managed --include=files)"
test "$windows_files" = $'.config/dotfiles/update-all.ps1\n.config/git/windows-refresh.ps1\n.config/git/windows-wsl.gitconfig\n.gitconfig\n.local/bin/codex.cmd\n.local/bin/update-all.cmd' || { printf 'Unexpected Windows files:\n%s\n' "$windows_files" >&2; exit 1; }
for platform in linux darwin; do
    scripts="$(chezmoi --source="$root" --destination="$tmp/destination" --override-data "{\"chezmoi\":{\"os\":\"$platform\"}}" managed --include=scripts)"
    case "$scripts" in
        *0027-windows-git.ps1*|*0028-windows-cli-tools.ps1*|*0029-windows-node.ps1*|*0030-windows-python.ps1*|*0032-windows-desktop-apps.ps1*|*0035-windows-remove-npm-ai-clis.ps1*) printf '%s unexpectedly manages a native Windows script\n' "$platform" >&2; exit 1 ;;
    esac
    files="$(chezmoi --source="$root" --destination="$tmp/destination" --override-data "{\"chezmoi\":{\"os\":\"$platform\"}}" managed --include=files,dirs)"
    case "$files" in
        *.config/git/windows-refresh.ps1*|*.config/git/windows-wsl.gitconfig*) printf '%s unexpectedly manages a Windows Git config file\n' "$platform" >&2; exit 1 ;;
    esac
    repo_only="$(printf '%s\n' "$files" | grep -E '^(README\.md|CLAUDE\.md|AGENTS\.md|dotfiles\.iml|docs(/|$)|tests(/|$))' || true)"
    test -z "$repo_only" || { printf '%s unexpectedly manages repo-only files:\n%s\n' "$platform" "$repo_only" >&2; exit 1; }
done

git config --file "$tmp/windows.gitconfig" --list >/dev/null
git config --file "$tmp/windows-unsigned.gitconfig" --list >/dev/null

expected_ssh_command='"C:/Windows/System32/OpenSSH/ssh.exe" -F "C:/Users/Windows Git Test/.config/git/windows_ssh_config"'
test "$(git config --file "$tmp/windows.gitconfig" --get core.sshCommand)" = "$expected_ssh_command"
test "$(git config --file "$tmp/windows.gitconfig" --get gpg.ssh.program)" = 'C:/Windows/System32/OpenSSH/ssh-keygen.exe'
test "$(git config --file "$tmp/windows.gitconfig" --get safe.directory)" = '//wsl.localhost/*'
grep -F '[includeIf "gitdir/i://wsl.localhost/**"]' "$tmp/windows.gitconfig" >/dev/null
test "$(git config --file "$tmp/windows.gitconfig" --get 'includeIf.gitdir/i://wsl.localhost/**.path')" = 'C:/Users/Windows Git Test/.config/git/windows-wsl.gitconfig'
test "$(git config --file "$root/dot_config/git/windows-wsl.gitconfig" --get core.eol)" = lf
if grep -F '[includeIf "gitdir/i://wsl.localhost/**"]' "$tmp/linux.gitconfig" >/dev/null || grep -F '[safe]' "$tmp/linux.gitconfig" >/dev/null; then
    printf 'Unix Git config unexpectedly includes the native Windows WSL settings\n' >&2
    exit 1
fi
test "$(git config --file "$tmp/windows.gitconfig" --get include.path)" = 'C:/Users/Windows Git Test/.config/git/identities/work'
test "$(git config --file "$tmp/windows.gitconfig" --get gpg.ssh.allowedSignersFile)" = 'C:/Users/Windows Git Test/.config/git/allowed_signers'
test "$(git config --file "$tmp/windows.gitconfig" --get gpg.format)" = ssh
test "$(git config --file "$tmp/windows.gitconfig" --get commit.gpgsign)" = true
git config --file "$tmp/windows.gitconfig" --get-all 'url.git@github.com-personal:personal/.insteadOf' | grep -Fx 'git@github.com:personal/' >/dev/null
git config --file "$tmp/windows.gitconfig" --get-all 'url.ssh://git@github.com-client/client/.insteadOf' | grep -Fx 'ssh://git@github.com/client/' >/dev/null
if git config --file "$tmp/windows-unsigned.gitconfig" --get gpg.format >/dev/null; then
    printf 'unsigned Windows config unexpectedly enables SSH signing\n' >&2
    exit 1
fi
if git config --file "$tmp/windows-unsigned.gitconfig" --get commit.gpgsign >/dev/null; then
    printf 'unsigned Windows config unexpectedly enables commit signing\n' >&2
    exit 1
fi

test_home="$tmp/git home"
mkdir -p "$test_home/.config/git/identities" "$tmp/repos"
sed "s|C:/Users/Windows Git Test/.config/git/identities/|$test_home/.config/git/identities/|g" "$tmp/windows.gitconfig" > "$test_home/.gitconfig"
for identity in work personal client; do
    git config --file "$test_home/.config/git/identities/$identity" user.name "$identity identity"
    git config --file "$test_home/.config/git/identities/$identity" user.email "$identity@example.test"
done

make_repo() {
    local name="$1" url="$2"
    git init -q "$tmp/repos/$name"
    git -C "$tmp/repos/$name" remote add origin "$url"
}
make_repo default 'git@github.com:other/repo.git'
make_repo personal 'git@github.com:personal/repo.git'
make_repo client 'https://github.com/client/repo.git'

mkdir -p "$tmp/wsl-subtree"
git -C "$tmp/wsl-subtree" init -q
git -C "$tmp/wsl-subtree" config core.autocrlf false
git -C "$tmp/wsl-subtree" config core.filemode true
git -C "$tmp/wsl-subtree" config commit.gpgsign false
git -C "$tmp/wsl-subtree" config user.name 'Windows Git Test'
git -C "$tmp/wsl-subtree" config user.email windows-git-test@example.invalid
printf '*.txt text\n' > "$tmp/wsl-subtree/.gitattributes"
printf 'first line\nsecond line\n' > "$tmp/wsl-subtree/line-endings.txt"
printf '#!/bin/sh\nexit 0\n' > "$tmp/wsl-subtree/run.sh"
chmod +x "$tmp/wsl-subtree/run.sh"
git -C "$tmp/wsl-subtree" add .gitattributes line-endings.txt run.sh
git -C "$tmp/wsl-subtree" commit -qm 'prepare WSL UNC Git behavior test'

git_with_test_home() {
    HOME="$tmp/alternate Git HOME" GIT_CONFIG_GLOBAL="$test_home/.gitconfig" git "$@"
}
test "$(git_with_test_home -C "$tmp/repos/default" config user.name)" = 'work identity'
test "$(git_with_test_home -C "$tmp/repos/personal" config user.name)" = 'personal identity'
test "$(git_with_test_home -C "$tmp/repos/client" config user.name)" = 'client identity'
test "$(git_with_test_home -C "$tmp/repos/personal" remote get-url origin)" = 'git@github.com-personal:personal/repo.git'

power_shell=''
if command -v pwsh >/dev/null 2>&1; then
    power_shell="$(command -v pwsh)"
elif command -v powershell.exe >/dev/null 2>&1; then
    power_shell="$(command -v powershell.exe)"
elif command -v powershell >/dev/null 2>&1; then
    power_shell="$(command -v powershell)"
fi

if [[ -n "$power_shell" ]]; then
    native_path() {
        case "$(uname -s)" in
            Linux)
                if [[ "$power_shell" == *'.exe' ]] && command -v wslpath >/dev/null 2>&1; then
                    wslpath -w "$1"
                else
                    printf '%s\n' "$1"
                fi
                ;;
            MINGW*|MSYS*|CYGWIN*)
                cygpath -w "$1"
                ;;
            *)
                printf '%s\n' "$1"
                ;;
        esac
    }
    "$power_shell" -NoLogo -NoProfile -ExecutionPolicy Bypass \
        -File "$(native_path "$root/tests/test-windows-git.ps1")" \
        "$(native_path "$tmp/windows-refresh.ps1")" \
        "$(native_path "$tmp/windows-refresh-unsigned.ps1")" \
        "$(native_path "$tmp/windows-refresh-real.ps1")" \
        "$(native_path "$tmp/real-test-key.pub")" \
        "$real_fingerprint" \
        "$(native_path "$tmp")"
else
    printf 'PowerShell unavailable; native refresh behavior checks skipped.\n'
fi

printf 'Windows Git template, routing, signing, and identity checks passed.\n'