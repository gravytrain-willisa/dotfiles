#!/bin/bash
if [ "${DOTFILES_TEST_CLEAN_ENV:-}" != 1 ]; then
  exec env -i HOME="${HOME:?HOME must be set}" PATH="${PATH:-/usr/bin:/bin}" DOTFILES_TEST_CLEAN_ENV=1 /bin/bash "$0" "$@"
fi
unset BASH_ENV ENV
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
chezmoi_bin="$(command -v chezmoi)"
tmp="$(mktemp -d "$root/.test-git-routing.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin" "$tmp/cache"
cp "$root/tests/fixtures/ssh.exe" "$root/tests/fixtures/ssh-add.exe" "$root/tests/fixtures/wslpath" "$tmp/bin/"
cp "$root/tests/fixtures/ssh-add.exe" "$tmp/bin/ssh-add"
cp "$root/tests/fixtures/record-ssh" "$tmp/bin/linux-ssh"
chmod +x "$tmp/bin/ssh.exe" "$tmp/bin/ssh-add.exe" "$tmp/bin/ssh-add" "$tmp/bin/linux-ssh" "$tmp/bin/wslpath"

ssh-keygen -q -t ed25519 -N '' -C 'Andrew Willis - SSH' -f "$tmp/work"
ssh-keygen -q -t ed25519 -N '' -C 'Andrew Willis - SSH (Personal)' -f "$tmp/personal"
ssh-keygen -q -t ed25519 -N '' -C 'Client account' -f "$tmp/client"
work_fp="$(ssh-keygen -lf "$tmp/work.pub" | awk '{print $2}')"
personal_fp="$(ssh-keygen -lf "$tmp/personal.pub" | awk '{print $2}')"
client_fp="$(ssh-keygen -lf "$tmp/client.pub" | awk '{print $2}')"
test_home="$tmp/git-home"
mkdir -p "$test_home/.config/git" "$test_home/.local/bin"
git_accounts_json="\"default_ssh_owner\":\"gravytrain-willisa\",\"sign_commits\":true,\"ssh_accounts\":[{\"github_owner\":\"gravytrain-willisa\",\"name\":\"Andrew Willis\",\"email\":\"andrew@gravytrain.co.uk\",\"ssh_key_fingerprint\":\"$work_fp\"},{\"github_owner\":\"nemiseph\",\"name\":\"Andrew Willis\",\"email\":\"nemiseph@hotmail.com\",\"ssh_key_fingerprint\":\"$personal_fp\"},{\"github_owner\":\"client-owner\",\"name\":\"Client Name\",\"email\":\"client@example.test\",\"ssh_key_fingerprint\":\"$client_fp\",\"signing_key_fingerprint\":\"$work_fp\"},{\"github_owner\":\"client-owner-two\",\"name\":\"Client Name\",\"email\":\"client@example.test\",\"ssh_key_fingerprint\":\"$client_fp\"}]"
override="{\"chezmoi\":{\"os\":\"linux\",\"homeDir\":\"$test_home\",\"kernel\":{\"osrelease\":\"microsoft\"}},\"git\":{$git_accounts_json}}"

render_signing_templates() {
  local source_dir="$1" os="$2" osrelease="$3" accounts_json="$4" override_data
  override_data="{\"chezmoi\":{\"os\":\"$os\",\"homeDir\":\"$test_home\",\"kernel\":{\"osrelease\":\"$osrelease\"}},\"git\":{$accounts_json}}"
  "$chezmoi_bin" --source="$source_dir" --override-data "$override_data" execute-template < "$root/dot_gitconfig.tmpl" \
    | git config --no-includes --file /dev/stdin --list > /dev/null
  "$chezmoi_bin" --source="$source_dir" --override-data "$override_data" execute-template < "$root/run_onchange_0025-fetch-git-signing-key.sh.tmpl" \
    | bash -n
  "$chezmoi_bin" --source="$source_dir" --override-data "$override_data" execute-template < "$root/dot_zshrc.tmpl" \
    | zsh -n
}

"$chezmoi_bin" --source="$root" --override-data "$override" execute-template < "$root/dot_local/bin/executable_git-ssh-with-agent.tmpl" \
  | sed -e "s~DOTFILES_WIN_OPENSSH=\"/mnt/c/Windows/System32/OpenSSH\"~DOTFILES_WIN_OPENSSH=\"$tmp/bin\"~" \
        -e "s~key_cache=\"\$HOME/.cache/dotfiles/ssh-public-keys\"~key_cache=\"$tmp/cache\"~" > "$tmp/wrapper"
chmod +x "$tmp/wrapper"
cat "$tmp/work.pub" "$tmp/personal.pub" "$tmp/client.pub" > "$tmp/agent-keys"
export TEST_AGENT_KEYS="$tmp/agent-keys" TEST_SSH_ARGS="$tmp/args" TEST_REMOTE="$tmp/remote.git"
export TEST_SSH_SOCKET="$tmp/socket"
export PATH="$tmp/bin:/usr/bin:/bin" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_SSH_COMMAND="$tmp/wrapper" GIT_SSH_VARIANT=ssh
git init -q --bare "$TEST_REMOTE"

"$chezmoi_bin" --source="$root" --override-data "$override" execute-template < "$root/run_onchange_0025-fetch-git-signing-key.sh.tmpl" \
  | sed "s~win_ssh_add=\"/mnt/c/Windows/System32/OpenSSH/ssh-add.exe\"~win_ssh_add=\"$tmp/bin/ssh-add.exe\"~" > "$tmp/configure-git-identities"
chmod +x "$tmp/configure-git-identities"
HOME="$test_home" "$tmp/configure-git-identities" > "$tmp/identity-setup.log" 2>&1
export HOME="$test_home"
work_suffix="$(printf '%s' "$work_fp" | sed 's/^SHA256://; s/+/-/g; s|/|_|g')"
personal_suffix="$(printf '%s' "$personal_fp" | sed 's/^SHA256://; s/+/-/g; s|/|_|g')"
client_suffix="$(printf '%s' "$client_fp" | sed 's/^SHA256://; s/+/-/g; s|/|_|g')"
cmp "$tmp/work.pub" "$test_home/.config/git/signing_keys/$work_suffix.pub"
cmp "$tmp/personal.pub" "$test_home/.config/git/signing_keys/$personal_suffix.pub"
grep -F 'andrew@gravytrain.co.uk namespaces="git"' "$test_home/.config/git/allowed_signers" >/dev/null
grep -F 'nemiseph@hotmail.com namespaces="git"' "$test_home/.config/git/allowed_signers" >/dev/null

rotated_home="$tmp/rotated-home"
rotated_accounts_json="\"default_ssh_owner\":\"gravytrain-willisa\",\"sign_commits\":true,\"ssh_accounts\":[{\"github_owner\":\"gravytrain-willisa\",\"name\":\"Andrew Willis\",\"email\":\"andrew@gravytrain.co.uk\",\"ssh_key_fingerprint\":\"$client_fp\"},{\"github_owner\":\"nemiseph\",\"name\":\"Andrew Willis\",\"email\":\"nemiseph@hotmail.com\",\"ssh_key_fingerprint\":\"$personal_fp\"},{\"github_owner\":\"client-owner\",\"name\":\"Client Name\",\"email\":\"client@example.test\",\"ssh_key_fingerprint\":\"$client_fp\"},{\"github_owner\":\"client-owner-two\",\"name\":\"Client Name\",\"email\":\"client@example.test\",\"ssh_key_fingerprint\":\"$client_fp\"}]"
rotated_override="{\"chezmoi\":{\"os\":\"linux\",\"homeDir\":\"$rotated_home\",\"kernel\":{\"osrelease\":\"microsoft\"}},\"git\":{$rotated_accounts_json}}"
"$chezmoi_bin" --source="$root" --override-data "$rotated_override" execute-template < "$root/run_onchange_0025-fetch-git-signing-key.sh.tmpl" \
  | sed "s~win_ssh_add=\"/mnt/c/Windows/System32/OpenSSH/ssh-add.exe\"~win_ssh_add=\"$tmp/bin/ssh-add.exe\"~" > "$tmp/configure-rotated-identities"
chmod +x "$tmp/configure-rotated-identities"
HOME="$rotated_home" "$tmp/configure-rotated-identities" > "$tmp/rotated-identity-setup.log" 2>&1
cmp "$tmp/client.pub" "$rotated_home/.config/git/signing_keys/$client_suffix.pub"
[ "$(git config --file "$rotated_home/.config/git/identities/gravytrain-willisa" user.signingkey)" = "$rotated_home/.config/git/signing_keys/$client_suffix.pub" ]
[ ! -e "$rotated_home/.config/git/signing_keys/$work_suffix.pub" ]

# Distinct SHA256 base64 characters must not collapse to the same filename.
plus_fp="SHA256:+AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
slash_fp="SHA256:/AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
collision_home="$tmp/collision-home"
collision_override="{\"chezmoi\":{\"os\":\"linux\",\"kernel\":{\"osrelease\":\"microsoft\"}},\"git\":{\"default_ssh_owner\":\"first\",\"sign_commits\":true,\"ssh_accounts\":[{\"github_owner\":\"first\",\"name\":\"First\",\"email\":\"first@example.test\",\"ssh_key_fingerprint\":\"$plus_fp\"},{\"github_owner\":\"second\",\"name\":\"Second\",\"email\":\"second@example.test\",\"ssh_key_fingerprint\":\"$slash_fp\"}]}}"
"$chezmoi_bin" --source="$root" --override-data "$collision_override" execute-template < "$root/run_onchange_0025-fetch-git-signing-key.sh.tmpl" \
  | sed "s~win_ssh_add=\"/mnt/c/Windows/System32/OpenSSH/ssh-add.exe\"~win_ssh_add=\"$tmp/bin/ssh-add.exe\"~" > "$tmp/configure-collision-identities"
HOME="$collision_home" /bin/bash "$tmp/configure-collision-identities" > "$tmp/collision.log" 2>&1
first_path="$(git config --file "$collision_home/.config/git/identities/first" user.signingkey)"
second_path="$(git config --file "$collision_home/.config/git/identities/second" user.signingkey)"
[ "$first_path" != "$second_path" ]
case "$first_path" in */-*) ;; *) exit 1 ;; esac
case "$second_path" in */_*) ;; *) exit 1 ;; esac

awk '/^git-signing-key-accounts\(\)/ { capture=1 } /^if ! git-signing-key-refresh/ { capture=0 } capture' "$tmp/configure-git-identities" > "$tmp/signing-functions.zsh"
HOME="$test_home" /usr/bin/zsh -f -c 'source "$1"; git-signing-key-refresh' -- "$tmp/signing-functions.zsh" > "$tmp/zsh-refresh.log" 2>&1

missing_agent_home="$tmp/missing-agent-home"
cat "$tmp/work.pub" "$tmp/client.pub" > "$tmp/missing-agent-keys"
HOME="$missing_agent_home" TEST_AGENT_KEYS="$tmp/missing-agent-keys" "$tmp/configure-git-identities" > "$tmp/missing-agent.log" 2>&1
grep -F "expected exactly one agent key with fingerprint $personal_fp; found 0" "$tmp/missing-agent.log" >/dev/null
[ ! -f "$missing_agent_home/.config/git/signing_keys/$personal_suffix.pub" ]

duplicate_agent_home="$tmp/duplicate-agent-home"
cat "$tmp/work.pub" "$tmp/work.pub" "$tmp/personal.pub" "$tmp/client.pub" > "$tmp/duplicate-agent-keys"
HOME="$duplicate_agent_home" TEST_AGENT_KEYS="$tmp/duplicate-agent-keys" "$tmp/configure-git-identities" > "$tmp/duplicate-agent.log" 2>&1
grep -F "expected exactly one agent key with fingerprint $work_fp; found 2" "$tmp/duplicate-agent.log" >/dev/null
[ ! -f "$duplicate_agent_home/.config/git/signing_keys/$work_suffix.pub" ]

"$chezmoi_bin" --source="$root" --override-data "$override" execute-template < "$root/dot_gitconfig.tmpl" > "$tmp/gitconfig"
git init -q "$tmp/urls"
git -C "$tmp/urls" remote add personal git@github.com:nemiseph/repo.git
git -C "$tmp/urls" remote add personal-ssh ssh://git@github.com/nemiseph/repo.git
git -C "$tmp/urls" remote add work git@github.com:someone/repo.git
git -C "$tmp/urls" remote add client git@github.com:client-owner/repo.git
git -C "$tmp/urls" remote add client-ssh ssh://git@github.com/client-owner-two/repo.git
git -C "$tmp/urls" remote add https https://github.com/nemiseph/repo.git
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$tmp/urls" remote get-url personal)" = 'git@github.com-nemiseph:nemiseph/repo.git' ]
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$tmp/urls" remote get-url personal-ssh)" = 'ssh://git@github.com-nemiseph/nemiseph/repo.git' ]
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$tmp/urls" remote get-url work)" = 'git@github.com:someone/repo.git' ]
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$tmp/urls" remote get-url client)" = 'git@github.com-client-owner:client-owner/repo.git' ]
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$tmp/urls" remote get-url client-ssh)" = 'ssh://git@github.com-client-owner-two/client-owner-two/repo.git' ]
# HTTPS: never for a configured owner, and for others only to read.
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$tmp/urls" remote get-url https)" = 'git@github.com-nemiseph:nemiseph/repo.git' ]
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$tmp/urls" remote get-url --push https)" = 'git@github.com-nemiseph:nemiseph/repo.git' ]
git -C "$tmp/urls" remote add other-https https://github.com/someone/repo.git
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$tmp/urls" remote get-url other-https)" = 'https://github.com/someone/repo.git' ]
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$tmp/urls" remote get-url --push other-https)" = 'git@github.com:someone/repo.git' ]
git -C "$tmp/urls" remote set-url --push personal https://github.com/nemiseph/repo.git
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$tmp/urls" remote get-url --push personal)" = 'git@github.com-nemiseph:nemiseph/repo.git' ]
git -C "$tmp/urls" remote add other-host https://example.test/nemiseph/repo.git
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$tmp/urls" remote get-url --push other-host)" = 'https://example.test/nemiseph/repo.git' ]

git init -q "$tmp/profile-work"
git -C "$tmp/profile-work" remote add origin git@github.com:gravytrain-willisa/repo.git
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$tmp/profile-work" config user.name)" = 'Andrew Willis' ]
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$tmp/profile-work" config user.email)" = 'andrew@gravytrain.co.uk' ]
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$tmp/profile-work" config user.signingkey)" = "$test_home/.config/git/signing_keys/$work_suffix.pub" ]

git init -q "$tmp/profile-personal-ssh"
git -C "$tmp/profile-personal-ssh" remote add origin ssh://git@github.com/nemiseph/repo.git
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$tmp/profile-personal-ssh" config user.email)" = 'nemiseph@hotmail.com' ]
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$tmp/profile-personal-ssh" config user.signingkey)" = "$test_home/.config/git/signing_keys/$personal_suffix.pub" ]

git init -q "$tmp/profile-personal-https"
git -C "$tmp/profile-personal-https" remote add origin https://github.com/nemiseph/repo.git
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$tmp/profile-personal-https" config user.email)" = 'nemiseph@hotmail.com' ]

git init -q "$tmp/profile-client"
git -C "$tmp/profile-client" remote add origin git@github.com:client-owner/repo.git
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$tmp/profile-client" config user.email)" = 'client@example.test' ]
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$tmp/profile-client" config user.signingkey)" = "$test_home/.config/git/signing_keys/$work_suffix.pub" ]

git init -q "$tmp/profile-default"
git -C "$tmp/profile-default" remote add origin git@github.com:unlisted-owner/repo.git
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$tmp/profile-default" config user.email)" = 'andrew@gravytrain.co.uk' ]

# A profile's folder falls back to its git_owner; a matching owner still decides.
git init -q "$test_home/projects-personal/third-party"
git -C "$test_home/projects-personal/third-party" remote add origin https://github.com/unlisted-owner/repo.git
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$test_home/projects-personal/third-party" config user.email)" = 'nemiseph@hotmail.com' ]
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$test_home/projects-personal/third-party" config user.signingkey)" = "$test_home/.config/git/signing_keys/$personal_suffix.pub" ]
git -C "$test_home/projects-personal/third-party" remote set-url origin git@github.com:gravytrain-willisa/repo.git
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$test_home/projects-personal/third-party" config user.email)" = 'andrew@gravytrain.co.uk' ]

git init -q "$tmp/profile-multiple-remotes"
git -C "$tmp/profile-multiple-remotes" remote add origin git@github.com:gravytrain-willisa/repo.git
git -C "$tmp/profile-multiple-remotes" remote add personal https://github.com/nemiseph/repo.git
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$tmp/profile-multiple-remotes" config user.email)" = 'nemiseph@hotmail.com' ]
git -C "$tmp/profile-multiple-remotes" config --local user.email local@example.test
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$tmp/profile-multiple-remotes" config user.email)" = 'local@example.test' ]
git -C "$tmp/profile-multiple-remotes" config --unset user.email
git -C "$tmp/profile-multiple-remotes" remote add client git@github.com:client-owner/repo.git
[ "$(GIT_CONFIG_GLOBAL="$tmp/gitconfig" git -C "$tmp/profile-multiple-remotes" config user.email)" = 'client@example.test' ]

disabled_override="{\"chezmoi\":{\"os\":\"linux\",\"homeDir\":\"$test_home\",\"kernel\":{\"osrelease\":\"microsoft\"}},\"git\":{$git_accounts_json,\"sign_commits\":false}}"
"$chezmoi_bin" --source="$root" --override-data "$disabled_override" execute-template < "$root/dot_gitconfig.tmpl" > "$tmp/unsigned-gitconfig"
if git config --no-includes --file "$tmp/unsigned-gitconfig" --get commit.gpgsign > /dev/null; then exit 1; fi
"$chezmoi_bin" --source="$root" --override-data "$disabled_override" execute-template < "$root/run_onchange_0025-fetch-git-signing-key.sh.tmpl" > "$tmp/configure-unsigned-identities"
unsigned_home="$tmp/unsigned-home"
HOME="$unsigned_home" /bin/bash "$tmp/configure-unsigned-identities"
[ "$(git config --file "$unsigned_home/.config/git/identities/nemiseph" user.email)" = 'nemiseph@hotmail.com' ]
if git config --file "$unsigned_home/.config/git/identities/nemiseph" --get user.signingkey > /dev/null; then exit 1; fi

no_sign_source="$tmp/no-sign-source"
mkdir -p "$no_sign_source/.chezmoidata"
cp -R "$root/.chezmoitemplates" "$no_sign_source/.chezmoitemplates"
sed '/^  sign_commits:/d' "$root/.chezmoidata/dotfiles.yaml" > "$no_sign_source/.chezmoidata/dotfiles.yaml"
no_sign_accounts_json="$(printf '%s\n' "$git_accounts_json" | sed 's/,"sign_commits":true//')"
no_sign_override="{\"chezmoi\":{\"os\":\"linux\",\"homeDir\":\"$test_home\",\"kernel\":{\"osrelease\":\"microsoft\"}},\"git\":{$no_sign_accounts_json}}"
disabled_accounts_json="$(printf '%s\n' "$git_accounts_json" | sed 's/"sign_commits":true/"sign_commits":false/')"
for platform in wsl darwin; do
  if [ "$platform" = wsl ]; then
    render_os=linux
    render_osrelease=microsoft
  else
    render_os=darwin
    render_osrelease=
  fi
  render_signing_templates "$root" "$render_os" "$render_osrelease" "$git_accounts_json"
  render_signing_templates "$root" "$render_os" "$render_osrelease" "$disabled_accounts_json"
  render_signing_templates "$no_sign_source" "$render_os" "$render_osrelease" "$no_sign_accounts_json"
done
"$chezmoi_bin" --source="$no_sign_source" --override-data "$no_sign_override" execute-template < "$root/dot_gitconfig.tmpl" > "$tmp/missing-sign-gitconfig"
if git config --no-includes --file "$tmp/missing-sign-gitconfig" --get commit.gpgsign > /dev/null; then exit 1; fi
git config --no-includes --file "$tmp/missing-sign-gitconfig" --get-all 'url.git@github.com-nemiseph:nemiseph/.insteadOf' | grep -Fx 'git@github.com:nemiseph/' >/dev/null
"$chezmoi_bin" --source="$no_sign_source" --override-data "$no_sign_override" execute-template < "$root/run_onchange_0025-fetch-git-signing-key.sh.tmpl" > "$tmp/configure-missing-sign-identities"
missing_sign_home="$tmp/missing-sign-home"
HOME="$missing_sign_home" /bin/bash "$tmp/configure-missing-sign-identities"
[ "$(git config --file "$missing_sign_home/.config/git/identities/nemiseph" user.email)" = 'nemiseph@hotmail.com' ]
if git config --file "$missing_sign_home/.config/git/identities/nemiseph" --get user.signingkey > /dev/null; then exit 1; fi
[ ! -e "$missing_sign_home/.config/git/allowed_signers" ]
"$chezmoi_bin" --source="$no_sign_source" --override-data "$no_sign_override" execute-template < "$root/.chezmoitemplates/git-signing-key.sh.tmpl" > "$tmp/missing-sign-helper"
if grep -F 'git-signing-key-refresh()' "$tmp/missing-sign-helper" >/dev/null; then exit 1; fi
"$chezmoi_bin" --source="$no_sign_source" --override-data "$no_sign_override" execute-template < "$root/dot_zshrc.tmpl" > "$tmp/missing-sign-zshrc"
if grep -F '  git-signing-key-refresh ' "$tmp/missing-sign-zshrc" >/dev/null; then exit 1; fi

invalid_sign_commits_accounts_json="$(printf '%s' "$git_accounts_json" | sed 's/"sign_commits":true/"sign_commits":"yes"/')"
invalid_sign_commits_override="{\"git\":{$invalid_sign_commits_accounts_json}}"
if "$chezmoi_bin" --source="$root" --override-data "$invalid_sign_commits_override" execute-template < "$root/dot_gitconfig.tmpl" > /dev/null 2>"$tmp/error"; then exit 1; fi
grep -F 'git.sign_commits must be a boolean' "$tmp/error" >/dev/null

GIT_CONFIG_GLOBAL="$tmp/gitconfig" git clone -q git@github.com:nemiseph/repo.git "$tmp/clone"
[ "$(git -C "$tmp/clone" config --get remote.origin.url)" = 'git@github.com:nemiseph/repo.git' ]
cmp "$tmp/personal.pub" "$tmp/cache/github-nemiseph.pub"
test "$(tail -n 2 "$TEST_SSH_ARGS" | head -n 1)" = git@github.com
GIT_CONFIG_GLOBAL="$tmp/gitconfig" git clone -q ssh://git@github.com/nemiseph/repo.git "$tmp/clone-ssh"
[ "$(git -C "$tmp/clone-ssh" config --get remote.origin.url)" = 'ssh://git@github.com/nemiseph/repo.git' ]
cmp "$tmp/personal.pub" "$tmp/cache/github-nemiseph.pub"
GIT_CONFIG_GLOBAL="$tmp/gitconfig" git clone -q git@github.com:client-owner-two/repo.git "$tmp/clone-client"
[ "$(git -C "$tmp/clone-client" config --get remote.origin.url)" = 'git@github.com:client-owner-two/repo.git' ]
cmp "$tmp/client.pub" "$tmp/cache/github-client-owner-two.pub"

default_client_accounts_json="$(printf '%s\n' "$git_accounts_json" | sed 's/"default_ssh_owner":"gravytrain-willisa"/"default_ssh_owner":"client-owner"/')"
default_client_override="{\"chezmoi\":{\"os\":\"linux\",\"kernel\":{\"osrelease\":\"microsoft\"}},\"git\":{$default_client_accounts_json}}"
"$chezmoi_bin" --source="$root" --override-data "$default_client_override" execute-template < "$root/dot_local/bin/executable_git-ssh-with-agent.tmpl" \
  | sed -e "s~DOTFILES_WIN_OPENSSH=\"/mnt/c/Windows/System32/OpenSSH\"~DOTFILES_WIN_OPENSSH=\"$tmp/bin\"~" \
        -e "s~key_cache=\"\$HOME/.cache/dotfiles/ssh-public-keys\"~key_cache=\"$tmp/cache\"~" > "$tmp/default-client-wrapper"
chmod +x "$tmp/default-client-wrapper"
"$tmp/default-client-wrapper" -G git@github.com
cmp "$tmp/client.pub" "$tmp/cache/github-client-owner.pub"

duplicate_owner_override="{\"git\":{\"default_ssh_owner\":\"gravytrain-willisa\",\"sign_commits\":true,\"ssh_accounts\":[{\"github_owner\":\"gravytrain-willisa\",\"name\":\"Andrew Willis\",\"email\":\"andrew@gravytrain.co.uk\",\"ssh_key_fingerprint\":\"$work_fp\"},{\"github_owner\":\"Nemiseph\",\"name\":\"Andrew Willis\",\"email\":\"nemiseph@hotmail.com\",\"ssh_key_fingerprint\":\"$personal_fp\"},{\"github_owner\":\"nemiseph\",\"name\":\"Client Name\",\"email\":\"client@example.test\",\"ssh_key_fingerprint\":\"$client_fp\"}]}}"
if "$chezmoi_bin" --source="$root" --override-data "$duplicate_owner_override" execute-template < "$root/dot_gitconfig.tmpl" > /dev/null 2>"$tmp/error"; then exit 1; fi
grep -F 'owner routing must be unambiguous' "$tmp/error" >/dev/null
invalid_name_override="{\"git\":{\"default_ssh_owner\":\"bad_name\",\"ssh_accounts\":[{\"github_owner\":\"bad_name\",\"ssh_key_fingerprint\":\"$client_fp\"}]}}"
if "$chezmoi_bin" --source="$root" --override-data "$invalid_name_override" execute-template < "$root/dot_gitconfig.tmpl" > /dev/null 2>"$tmp/error"; then exit 1; fi
grep -F 'not a valid GitHub owner name' "$tmp/error" >/dev/null
invalid_fingerprint_override="{\"git\":{\"default_ssh_owner\":\"gravytrain-willisa\",\"ssh_accounts\":[{\"github_owner\":\"gravytrain-willisa\",\"ssh_key_fingerprint\":\"not-a-fingerprint\"}]}}"
if "$chezmoi_bin" --source="$root" --override-data "$invalid_fingerprint_override" execute-template < "$root/dot_gitconfig.tmpl" > /dev/null 2>"$tmp/error"; then exit 1; fi
grep -F 'must be an OpenSSH SHA256 fingerprint' "$tmp/error" >/dev/null
malformed_entry_override="{\"git\":{\"default_ssh_owner\":\"gravytrain-willisa\",\"ssh_accounts\":[{\"github_owner\":\"gravytrain-willisa\"}]}}"
if "$chezmoi_bin" --source="$root" --override-data "$malformed_entry_override" execute-template < "$root/dot_gitconfig.tmpl" > /dev/null 2>"$tmp/error"; then exit 1; fi
grep -F 'ssh_key_fingerprint is required' "$tmp/error" >/dev/null
unknown_default_override="{\"git\":{\"default_ssh_owner\":\"missing\",\"sign_commits\":true,\"ssh_accounts\":[{\"github_owner\":\"gravytrain-willisa\",\"name\":\"Andrew Willis\",\"email\":\"andrew@gravytrain.co.uk\",\"ssh_key_fingerprint\":\"$work_fp\"}]}}"
if "$chezmoi_bin" --source="$root" --override-data "$unknown_default_override" execute-template < "$root/dot_gitconfig.tmpl" > /dev/null 2>"$tmp/error"; then exit 1; fi
grep -F 'must exactly match a github_owner entry' "$tmp/error" >/dev/null
invalid_email_override="{\"git\":{\"default_ssh_owner\":\"gravytrain-willisa\",\"sign_commits\":true,\"ssh_accounts\":[{\"github_owner\":\"gravytrain-willisa\",\"name\":\"Andrew Willis\",\"email\":\"not-an-email\",\"ssh_key_fingerprint\":\"$work_fp\"}]}}"
if "$chezmoi_bin" --source="$root" --override-data "$invalid_email_override" execute-template < "$root/dot_gitconfig.tmpl" > /dev/null 2>"$tmp/error"; then exit 1; fi
grep -F 'email must be a valid email address' "$tmp/error" >/dev/null

"$chezmoi_bin" --source="$root" --override-data "$override" execute-template < "$root/private_dot_ssh/config.tmpl" > "$tmp/ssh-config"
grep -Fx 'Host github.com-gravytrain-willisa' "$tmp/ssh-config" >/dev/null
grep -Fx 'Host github.com-nemiseph' "$tmp/ssh-config" >/dev/null
grep -Fx 'Host github.com-client-owner' "$tmp/ssh-config" >/dev/null
grep -Fx 'Host github.com-client-owner-two' "$tmp/ssh-config" >/dev/null

TEST_WSLPATH_PREFIX=WIN: "$tmp/wrapper" -G -p 2222 git@github.com
cmp "$tmp/work.pub" "$tmp/cache/github-gravytrain-willisa.pub"
grep -Fx -- 2222 "$TEST_SSH_ARGS" >/dev/null
grep -Fx -- "WIN:$tmp/cache/github-gravytrain-willisa.pub" "$TEST_SSH_ARGS" >/dev/null
grep -Fx -- NUL "$TEST_SSH_ARGS" >/dev/null
grep -Fx -- IdentitiesOnly=yes "$TEST_SSH_ARGS" >/dev/null
grep -Fx -- StrictHostKeyChecking=accept-new "$TEST_SSH_ARGS" >/dev/null
TEST_AGENT_FAIL=1 "$tmp/wrapper" -G git@example.test
grep -Fx -- git@example.test "$TEST_SSH_ARGS" >/dev/null

cat "$tmp/work.pub" "$tmp/work.pub" > "$TEST_AGENT_KEYS"
if "$tmp/wrapper" -G git@github.com 2>"$tmp/error"; then exit 1; fi
grep -F 'found 2' "$tmp/error" >/dev/null
cp "$tmp/personal.pub" "$TEST_AGENT_KEYS"
if "$tmp/wrapper" -G git@github.com 2>"$tmp/error"; then exit 1; fi
grep -F 'found 0' "$tmp/error" >/dev/null
if TEST_AGENT_FAIL=1 "$tmp/wrapper" -G git@github.com 2>"$tmp/error"; then exit 1; fi
grep -F 'cannot read public keys' "$tmp/error" >/dev/null

wrong_git_accounts_json="\"default_ssh_owner\":\"gravytrain-willisa\",\"sign_commits\":true,\"ssh_accounts\":[{\"github_owner\":\"gravytrain-willisa\",\"name\":\"Andrew Willis\",\"email\":\"andrew@gravytrain.co.uk\",\"ssh_key_fingerprint\":\"$personal_fp\"},{\"github_owner\":\"nemiseph\",\"name\":\"Andrew Willis\",\"email\":\"nemiseph@hotmail.com\",\"ssh_key_fingerprint\":\"$personal_fp\"},{\"github_owner\":\"client-owner\",\"name\":\"Client Name\",\"email\":\"client@example.test\",\"ssh_key_fingerprint\":\"$client_fp\"},{\"github_owner\":\"client-owner-two\",\"name\":\"Client Name\",\"email\":\"client@example.test\",\"ssh_key_fingerprint\":\"$client_fp\"}]"
wrong_fp_override="{\"chezmoi\":{\"os\":\"linux\",\"kernel\":{\"osrelease\":\"microsoft\"}},\"git\":{$wrong_git_accounts_json}}"
"$chezmoi_bin" --source="$root" --override-data "$wrong_fp_override" execute-template < "$root/dot_local/bin/executable_git-ssh-with-agent.tmpl" \
  | sed -e "s~DOTFILES_WIN_OPENSSH=\"/mnt/c/Windows/System32/OpenSSH\"~DOTFILES_WIN_OPENSSH=\"$tmp/bin\"~" \
        -e "s~key_cache=\"\$HOME/.cache/dotfiles/ssh-public-keys\"~key_cache=\"$tmp/cache\"~" > "$tmp/wrong-fingerprint-wrapper"
chmod +x "$tmp/wrong-fingerprint-wrapper"
cp "$tmp/work.pub" "$TEST_AGENT_KEYS"
if "$tmp/wrong-fingerprint-wrapper" -G git@github.com 2>"$tmp/error"; then exit 1; fi
grep -F "gravytrain-willisa key fingerprint $personal_fp" "$tmp/error" >/dev/null
cat "$tmp/work.pub" "$tmp/personal.pub" "$tmp/client.pub" > "$TEST_AGENT_KEYS"

clone_home="$tmp/clone-home"
mkdir -p "$clone_home/.config/dotfiles"
printf '%s\n' 'git@github.com:client-owner/repo.git' > "$clone_home/.config/dotfiles/git-repos.txt"
printf '%s\n' '# no migrations' > "$clone_home/.config/dotfiles/beanstalk-github-migrations.txt"
mkdir -p "$clone_home/.local/bin"
cp "$tmp/wrapper" "$clone_home/.local/bin/git-ssh-with-agent"
chmod +x "$clone_home/.local/bin/git-ssh-with-agent"
"$chezmoi_bin" --source="$root" --override-data "$override" execute-template < "$root/run_onchange_0018-clone-git-repos.sh.tmpl" \
  | sed -e "s~[$]HOME~$clone_home~g" \
        -e "s~DOTFILES_WIN_OPENSSH=\"/mnt/c/Windows/System32/OpenSSH\"~DOTFILES_WIN_OPENSSH=\"$tmp/bin\"~" > "$tmp/clone-wsl"
chmod +x "$tmp/clone-wsl"
if HOME="$clone_home" TEST_AGENT_FAIL=1 "$tmp/clone-wsl" 2>"$tmp/error"; then exit 1; fi
grep -F 'Enable 1Password -> Settings -> Developer -> "Use the SSH Agent"' "$tmp/error" >/dev/null
grep -F 'stop and disable the OpenSSH ssh-agent service' "$tmp/error" >/dev/null
grep -F "Then re-run 'chezmoi apply -v'." "$tmp/error" >/dev/null
[ ! -d "$clone_home/projects" ]
HOME="$clone_home" "$tmp/clone-wsl"
[ -d "$clone_home/projects/repo" ]
[ "$(git -C "$clone_home/projects/repo" config --get remote.origin.url)" = 'git@github.com:client-owner/repo.git' ]
cmp "$tmp/client.pub" "$tmp/cache/github-client-owner.pub"

clone_local_home="$tmp/clone-local-home"
mkdir -p "$clone_local_home/.config/dotfiles"
printf '%s\n' '# no repositories' > "$clone_local_home/.config/dotfiles/git-repos.txt"
printf '%s\n' '# no migrations' > "$clone_local_home/.config/dotfiles/beanstalk-github-migrations.txt"
"$chezmoi_bin" --source="$root" --override-data "$override" execute-template < "$root/run_onchange_0018-clone-git-repos.sh.tmpl" \
  | sed -e "s~[$]HOME~$clone_local_home~g" \
        -e "s~DOTFILES_WIN_OPENSSH=\"/mnt/c/Windows/System32/OpenSSH\"~DOTFILES_WIN_OPENSSH=\"$tmp/bin\"~" > "$tmp/clone-wsl-local"
chmod +x "$tmp/clone-wsl-local"
awk '{ print $1, $2, "(stdin)" }' "$tmp/work.pub" > "$tmp/local-agent-keys"
: > "$tmp/empty-local-agent-keys"
if HOME="$clone_local_home" DOTFILES_SSH_USE_LOCAL_AGENT=1 TEST_LOCAL_AGENT_KEYS="$tmp/empty-local-agent-keys" "$tmp/clone-wsl-local" 2>"$tmp/error"; then exit 1; fi
grep -F "Run 'ssh-login' to load a key into the local agent" "$tmp/error" >/dev/null
[ ! -d "$clone_local_home/projects" ]
HOME="$clone_local_home" DOTFILES_SSH_USE_LOCAL_AGENT=1 TEST_LOCAL_AGENT_KEYS="$tmp/local-agent-keys" "$tmp/clone-wsl-local"
[ -d "$clone_local_home/projects" ]

mac_clone_home="$tmp/mac-clone-home"
mkdir -p "$mac_clone_home/.config/dotfiles"
printf '%s\n' '# no repositories' > "$mac_clone_home/.config/dotfiles/git-repos.txt"
printf '%s\n' '# no migrations' > "$mac_clone_home/.config/dotfiles/beanstalk-github-migrations.txt"
mac_clone_override='{"chezmoi":{"os":"darwin","kernel":{"osrelease":""}}}'
"$chezmoi_bin" --source="$root" --override-data "$mac_clone_override" execute-template < "$root/run_onchange_0018-clone-git-repos.sh.tmpl" \
  | sed "s~[$]HOME~$mac_clone_home~g" > "$tmp/clone-mac"
chmod +x "$tmp/clone-mac"
if HOME="$mac_clone_home" TEST_AGENT_FAIL=1 "$tmp/clone-mac" 2>"$tmp/error"; then exit 1; fi
grep -F 'Enable 1Password -> Settings -> Developer -> "Use the SSH Agent"' "$tmp/error" >/dev/null
[ ! -d "$mac_clone_home/projects" ]
HOME="$mac_clone_home" "$tmp/clone-mac"
[ -d "$mac_clone_home/projects" ]

mac_override="{\"chezmoi\":{\"os\":\"darwin\",\"homeDir\":\"$test_home\",\"kernel\":{\"osrelease\":\"\"}},\"git\":{$git_accounts_json}}"
"$chezmoi_bin" --source="$root" --override-data "$mac_override" execute-template < "$root/dot_local/bin/executable_git-ssh-with-agent.tmpl" \
  | sed -e "s~key_cache=\"\$HOME/.cache/dotfiles/ssh-public-keys\"~key_cache=\"$tmp/cache\"~" \
        -e "s~exec /usr/bin/ssh~exec $tmp/bin/linux-ssh~g" > "$tmp/mac-wrapper"
chmod +x "$tmp/mac-wrapper"
cat "$tmp/work.pub" "$tmp/personal.pub" "$tmp/client.pub" > "$TEST_AGENT_KEYS"
"$chezmoi_bin" --source="$root" --override-data "$mac_override" execute-template < "$root/run_onchange_0025-fetch-git-signing-key.sh.tmpl" > "$tmp/configure-git-identities-mac"
chmod +x "$tmp/configure-git-identities-mac"
HOME="$test_home" TEST_SSH_ADD_SOCKET="$tmp/mac-refresh-socket" "$tmp/configure-git-identities-mac" > "$tmp/mac-refresh.log" 2>&1
[ "$(<"$tmp/mac-refresh-socket")" = "$test_home/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock" ]
SSH_AUTH_SOCK=stale "$tmp/mac-wrapper" -G git@github.com-nemiseph
[ "$(<"$TEST_SSH_SOCKET")" = "$HOME/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock" ]
cmp "$tmp/personal.pub" "$tmp/cache/github-nemiseph.pub"
awk '{ print $1, $2, "(stdin)" }' "$tmp/work.pub" > "$tmp/local-agent-keys"
export TEST_LOCAL_AGENT_KEYS="$tmp/local-agent-keys"
DOTFILES_SSH_USE_LOCAL_AGENT=1 "$tmp/mac-wrapper" -G git@github.com
[ "$(<"$TEST_SSH_SOCKET")" = "$HOME/.ssh/local-agent.sock" ]
grep -F '(stdin)' "$tmp/cache/github-gravytrain-willisa.pub" >/dev/null
[ "$(ssh-keygen -lf "$tmp/cache/github-gravytrain-willisa.pub" | awk '{ print $2 }')" = "$work_fp" ]

# Exercise real work and personal signed commits with separate agent keys.
"$chezmoi_bin" --source="$root" --override-data "$mac_override" execute-template < "$root/dot_local/bin/executable_git-ssh-sign-with-agent.tmpl" \
  | sed 's~$HOME/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock~$TEST_AGENT_SOCKET~' > "$test_home/.local/bin/git-ssh-sign-with-agent"
chmod +x "$test_home/.local/bin/git-ssh-sign-with-agent"
"$chezmoi_bin" --source="$root" --override-data "$mac_override" execute-template < "$root/dot_gitconfig.tmpl" > "$tmp/signing-global-config"
git init -q "$tmp/signed-work"
git -C "$tmp/signed-work" remote add origin git@github.com:gravytrain-willisa/repo.git
git init -q "$tmp/signed-personal"
git -C "$tmp/signed-personal" remote add origin git@github.com:nemiseph/repo.git
git init -q "$tmp/signed-client"
git -C "$tmp/signed-client" remote add origin git@github.com:client-owner/repo.git
git init -q "$tmp/signed-personal-missing"
git -C "$tmp/signed-personal-missing" remote add origin git@github.com:nemiseph/repo.git
export TEST_PRIVATE_KEY="$tmp/work" TEST_PERSONAL_PRIVATE_KEY="$tmp/personal" TEST_CLIENT_PRIVATE_KEY="$tmp/client"
export TEST_SIGNED_WORK="$tmp/signed-work" TEST_SIGNED_PERSONAL="$tmp/signed-personal" TEST_SIGNED_CLIENT="$tmp/signed-client"
export TEST_SIGNED_PERSONAL_MISSING="$tmp/signed-personal-missing"
PATH=/usr/bin:/bin TMPDIR="$tmp" HOME="$test_home" GIT_CONFIG_GLOBAL="$tmp/signing-global-config" GIT_CONFIG_SYSTEM=/dev/null ssh-agent -a "$tmp/agent.sock" /bin/bash -c '
  set -e
  ssh-add "$TEST_PRIVATE_KEY" "$TEST_PERSONAL_PRIVATE_KEY" "$TEST_CLIENT_PRIVATE_KEY" >/dev/null
  export TEST_AGENT_SOCKET="$SSH_AUTH_SOCK"
  [ "$(git -C "$TEST_SIGNED_WORK" config user.email)" = andrew@gravytrain.co.uk ]
  [ "$(git -C "$TEST_SIGNED_PERSONAL" config user.email)" = nemiseph@hotmail.com ]
  [ "$(git -C "$TEST_SIGNED_CLIENT" config user.email)" = client@example.test ]
  [ "$(git -C "$TEST_SIGNED_WORK" config user.signingkey)" != "$(git -C "$TEST_SIGNED_PERSONAL" config user.signingkey)" ]
  [ "$(git -C "$TEST_SIGNED_CLIENT" config user.signingkey)" = "$(git -C "$TEST_SIGNED_WORK" config user.signingkey)" ]
  git -C "$TEST_SIGNED_WORK" commit -q --allow-empty -m work-signed-test
  git -C "$TEST_SIGNED_PERSONAL" commit -q --allow-empty -m personal-signed-test
  git -C "$TEST_SIGNED_CLIENT" commit -q --allow-empty -m client-signed-with-work-key-test
  git -C "$TEST_SIGNED_WORK" verify-commit HEAD
  git -C "$TEST_SIGNED_PERSONAL" verify-commit HEAD
  git -C "$TEST_SIGNED_CLIENT" verify-commit HEAD
  [ "$(git -C "$TEST_SIGNED_WORK" log -1 --format=%G?)" = G ]
  [ "$(git -C "$TEST_SIGNED_PERSONAL" log -1 --format=%G?)" = G ]
  [ "$(git -C "$TEST_SIGNED_CLIENT" log -1 --format=%G?)" = G ]
  ssh-add -D >/dev/null
  ssh-add "$TEST_PRIVATE_KEY" >/dev/null
  if git -C "$TEST_SIGNED_PERSONAL_MISSING" commit -q --allow-empty -m must-not-fall-back; then
    echo "personal signing unexpectedly used the loaded work key" >&2
    exit 1
  fi
'
printf '%s\n' 'Git routing, multi-account clones and failure cases passed.'