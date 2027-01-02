# dotfiles

Personal [chezmoi](https://www.chezmoi.io/)-managed dotfiles for provisioning
a consistent development environment on macOS and WSL2 Ubuntu, with a
lighter native Windows mode (Git, AWS/1Password and AI CLIs, Node and Python). GitHub account: `gravytrain-willisa`.

It provisions:
- zsh + oh-my-zsh + starship
- Homebrew/Linuxbrew packages
- Desktop apps (Docker Desktop, 1Password, JetBrains Toolbox, VS Code,
  ChatGPT, Claude, Google Antigravity, T3 Code, OpenCode; WSL itself on
  native Windows) through Homebrew casks or winget
- AI coding CLIs: `claude`, `codex`, `agy` (Antigravity), `opencode` and `t3`
- SDKMAN Java/Gradle/Maven
- nvm Node versions and global npm tools
- pyenv Python versions and pip tools
- Docker image pulls (including ECR)
- 1Password-backed SSH agent, AWS credentials (aws-vault), and API-token
  workflows
- Git config (identity, commit signing), AWS config, SSH config
- Shell aliases/helper functions, repo cloning, and update tooling

For the full ordered setup sequence and the rationale behind each step, see
[`docs/setup-sequence.md`](docs/setup-sequence.md) — this README covers the
day-to-day path: install, customize, common commands, and troubleshooting.

## Contents

- [Prerequisites](#prerequisites)
- [Quick start](#quick-start)
- [Native Windows Git](#native-windows-git)
- [Manual setup checklist](#manual-setup-checklist)
- [Common commands](#common-commands)
- [How to customize](#how-to-customize)
- [Important behavior](#important-behavior)
- [Troubleshooting](#troubleshooting)
- [Development / testing this repo](#development--testing-this-repo)
- [Repo layout](#repo-layout)
- [WSL2 disk space management](#wsl2-disk-space-management-windows-side-manual)
- [Notes](#notes)
- [Maintenance notes for agents](#maintenance-notes-for-agents)

## Prerequisites

- macOS or WSL2 Ubuntu for the full setup; native Windows supports the
  lighter mode described below (Git, AWS/1Password and AI CLIs, Node and Python).
- GitHub access to this **private** repository — the Quick start command
  below will fail on the initial `git clone` without it.
- `curl` and `git` available for the macOS/WSL quick start; native Windows
  requires Git for Windows and chezmoi to be installed before its
  bootstrap.
- Docker Desktop, the 1Password app, JetBrains Toolbox and VS Code are
  installed for you (`desktop_apps`, see "How to customize"); their first
  launch and settings are in the manual checklist below.

## Quick start

On a new macOS or WSL2 Ubuntu machine:

```bash
sh -c "$(curl -fsLS get.chezmoi.io)" -- -b "$HOME/.local/bin" init --apply gravytrain-willisa/dotfiles && exec zsh
```

For setup on native Windows, follow [Native Windows Git](#native-windows-git).
On a fresh Windows PC, do that first: its step 6 also installs WSL and the
Ubuntu distribution (`windows.wsl_distro`). Then open that distribution once
to create your Linux user, and run the command above inside it.

That single command runs every automatable setup step — it pulls the repo
and runs the chezmoi scripts in order, including getting itself and `zsh`
onto Homebrew/Linuxbrew by the end (see
[`docs/setup-sequence.md`](docs/setup-sequence.md) items 1-3 and 20,
"Shell"/"oh-my-zsh"/"Homebrew"/"Handoff", for why those two are
special-cased on a fresh machine). The trailing `&& exec zsh` picks up the
brew-managed shell for you — whether the terminal started in some other
shell (switches into zsh) or was already in zsh (replaces it with a fresh
one, reloading every rc file) — so there's no separate "open a new shell"
step to remember.

It asks for your sudo password once, near the start, then grants passwordless
sudo for the rest of the apply's bootstrap commands (see
[`docs/setup-sequence.md`](docs/setup-sequence.md) item 0, "Passwordless sudo
for the bootstrap commands") — so leave the terminal on that prompt rather
than walking away expecting an unattended install.

Everything after `init` is passed straight through to `chezmoi init`, so to
install and initialize from a specific branch instead of `main` right from
the start, add `--branch`:

```bash
sh -c "$(curl -fsLS get.chezmoi.io)" -- -b "$HOME/.local/bin" init --apply --branch my-branch gravytrain-willisa/dotfiles && exec zsh
```

See "Testing a pushed branch before merging to main" below for the caveats
that come with running against a non-`main` branch.

A handful of steps genuinely can't be automated (GUI toggles, Windows-side
settings, one-time account setup) — work through the manual checklist below
next.

## Manual setup checklist

Chezmoi can't do these for you. Item numbers below refer to
[`docs/setup-sequence.md`](docs/setup-sequence.md) for the full rationale.

### WSL2 / Windows

| Step | Action |
|---|---|
| Windows Terminal | Settings → Startup → Default profile → your WSL Ubuntu distro (item 5, "Terminal prompt") |
| Docker | Docker Desktop is installed for you (item 32, "Desktop apps"): launch it once, accept its terms, and enable WSL2 integration for your distro, if you want Docker image pulls (item 14, "Docker images") |
| 1Password app | Installed for you (item 32, "Desktop apps"): sign in once before the 1Password steps below |
| 1Password SSH Agent | 1Password → Settings → Developer → **Use the SSH Agent** (item 15, "1Password SSH agent") |
| Windows `ssh-agent` service | Must be **Stopped and Disabled**, or it owns the `openssh-ssh-agent` pipe instead of 1Password (item 15, "1Password SSH agent"). Check from WSL: `powershell.exe -NoProfile -Command "Get-Service ssh-agent \| Format-List Name,Status,StartType"` — want `Stopped` / `Disabled` (Windows' default). If not, in an **Administrator** PowerShell: `Stop-Service ssh-agent; Set-Service ssh-agent -StartupType Disabled`, then toggle 1Password's "Use the SSH Agent" off and on. Verify with `ssh-add.exe -l` from WSL |
| 1Password Windows Hello | 1Password → Settings → Security → **Unlock using Windows Hello** — required before the CLI integration toggle works (item 17, "aws-vault") |
| 1Password CLI integration | 1Password → Settings → Developer → **Integrate with 1Password CLI** (item 17, "aws-vault") |
| PowerShell execution policy | Only if you see "running scripts is disabled": `Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser` — a genuine security control, not a GUI toggle (item 5, "Terminal prompt") |
| aws-vault env vars | Set `AWS_VAULT_BACKEND`, `AWS_VAULT_OP_VAULT_ID`, `AWS_VAULT_OP_DESKTOP_ACCOUNT_ID` as persistent Windows user env vars — required before `aws-vault`/`aws-login` work at all (item 17, "aws-vault") |
| AWS region (native Windows tools only) | Set `AWS_REGION`/`AWS_DEFAULT_REGION` as persistent Windows user env vars — only needed if you run `aws-vault.exe`/`aws.exe` directly outside WSL (item 19, "AWS default region") |

### macOS

| Step | Action |
|---|---|
| Docker | Docker Desktop is installed for you as a cask (item 32, "Desktop apps"): launch it once and accept its terms, if you want Docker image pulls (item 14, "Docker images") |
| 1Password app | Installed for you as a cask (item 32, "Desktop apps"): sign in once before the 1Password steps below |
| 1Password SSH Agent | 1Password → Settings → Developer → **Use the SSH Agent** (item 15, "1Password SSH agent") |
| 1Password CLI integration | 1Password → Settings → Developer → **Integrate with 1Password CLI** — required for `op-login` and 1Password-backed `aws-vault` (item 17, "aws-vault") |
| aws-vault env vars | Set `op_vault_id`/`op_account_id` of the default profile (`profiles.list`) in [`.chezmoidata/dotfiles.yaml`](.chezmoidata/dotfiles.yaml), then `chezmoi apply` — required before `aws-vault`/`aws-login` work at all, same as WSL (item 17, "aws-vault"). `op_account_id` also pins the `op` CLI (`OP_ACCOUNT`) to that account when you have several signed in |

### Optional, either platform

| Step | Action |
|---|---|
| AI tools | Sign in once in each desktop app, and separately for the CLIs on each of Windows, WSL and macOS: `claude auth login`, `codex login`, `opencode auth login`, and `agy login` (item 33, "AI coding CLIs"). Work accounts in the normal folders; for another [account profile](docs/account-profiles.md), again after `cd-projects <profile>` |
| Account profiles | On a machine set up before they existed, or when adding one: follow [docs/account-profiles.md](docs/account-profiles.md) (item 34, "Account profiles") |
| T3 Code | Open the desktop app once: that sets up its `t3` command. On macOS then `chezmoi apply` again, which starts the account profiles' own environments ([docs/account-profiles.md](docs/account-profiles.md)). On Windows, pick your distro under Settings → Sharing & access to run agents inside WSL with the CLIs installed there (item 33) |
| `op-login` API keys | Create 1Password items for Anthropic/OpenAI/Snyk (or whatever you add to `op-env-vars.txt`) (item 18, "Env vars from 1Password") |
| Claude skills' secrets | Put skill API keys (Tempo, Atlassian) in the `AI Skills Access` vault, and the `Claude` service account's token in `GT Digital/Service Account Auth Token - Claude`. `op-login` exports it as `CLAUDE_OP_SERVICE_ACCOUNT_TOKEN` (item 18, "Claude's 1Password service account") |
| Optional `ssh-login` fallback key | Add the work key's `op://…/private key` reference to [`ssh-keys.txt`](dot_config/dotfiles/ssh-keys.txt); run `ssh-login` only for tools that need the temporary Linux-agent cache (item 15, "1Password SSH agent") |
| Per-account Git identity and signing | Set `name`, `email`, and `ssh_key_fingerprint` on each `git.ssh_accounts` entry in `.chezmoidata/dotfiles.yaml`; optionally set `signing_key_fingerprint` for a separate signing key. Add each signing key to GitHub as a Signing Key |

## Common commands

| Command | Purpose |
|---|---|
| `dotfiles-env-status` | Read-only, non-interactive: report the account profile, `op`/`aws` cache freshness and the selected SSH agent mode |
| `chezmoi diff` | Preview what `chezmoi apply` would change — renders every template, runs no scripts |
| `chezmoi apply -v` | Apply for real, printing each script's output |
| `chezmoi update` | `git pull` the source dir *then* `chezmoi apply` — use this, not plain `apply`, to pick up changes made/pushed since the source dir was last cloned |
| `update-all` | Update chezmoi, brew/apt, Node patch versions, npm globals, SDKMAN metadata, Python patch versions with pip and the `pip-packages.txt` packages, T3 Code's `t3` (WSL/Linux), the winget-installed Windows AWS/1Password CLIs and desktop apps (WSL only; on macOS the desktop apps update themselves), and the JRebel agent (WSL only) in one go (runs `chezmoi update`, so it also pulls). On native Windows, `update-all` in PowerShell or cmd does the Windows equivalent: `chezmoi update`, the winget CLIs (including the AI ones), desktop apps and nvm-windows, Node patches and npm globals, pyenv-win, and Python patches with pip and the `pip-packages.txt` packages |
| `update-node [--all]` | Install the newest patch of the default Node version (`--all`: every version in `nvm-versions.txt`), carrying over its global npm packages and pinning `nvm alias default` to the exact patch. `nvm install 24` alone never upgrades an installed 24.x |
| `update-python [--all]` | Refresh pyenv's list of releases, then install the newest patch of the default Python version (`--all`: every line in `pyenv-versions.txt`; exact lines like `3.14.7` stay put), upgrade pip in it, point `pyenv global` at it and upgrade the `pip-packages.txt` packages there |
| `link-major-versions` | Refresh the `~/.local/share/dotfiles/versions/{node,python,java}/<major>` symlinks (e.g. `node/24` → newest installed 24.x). nvm/pyenv/SDKMAN make no such link themselves. Runs automatically on every `chezmoi apply` and in `update-all` |
| `update-jrebel` | Update just the JRebel agent (WSL only), without the rest of `update-all` |
| `op-login [--refresh]` | Export the account profile's 1Password-backed env vars (`op-env-vars.txt`, or `op-env-vars-<profile>.txt`) into this shell; result is cached across shells for `credential_cache_hours`, `--refresh` re-queries |
| `aws-login [--refresh] <profile>` | Export AWS credentials for `<profile>` (12h); also refreshes CodeArtifact + ECR auth. Cached across shells for `credential_cache_hours`; `--refresh` re-authorizes |
| `aws-login-gravytrain` | Alias for `aws-login gravytrain` |
| `login-all [--refresh]` | `op-login` + `aws-login` for this shell's account profile (Gravytrain by default); SSH uses 1Password directly by default |
| `aws-logout` | Clear AWS credentials from this shell and the login cache |
| `ssh-login [--refresh]` | Opt this shell into a temporary local-agent cache for tools that require Linux OpenSSH; default account profile only; keys expire after `credential_cache_hours` |
| `git-signing-key-refresh` | On macOS/WSL, verify configured signing fingerprints against the selected SSH agent, cache public keys and rebuild `allowed_signers` |
| `ssh-logout` | Remove local-agent keys and return this shell to direct 1Password SSH |
| `docker-update-images` | Re-pull the current tag of every locally present Docker image |
| `docker-prune-all` | `docker system prune --volumes -f` |
| `git-fetch-all` | `git fetch --all --tags --force --prune --prune-tags` in every repo of this shell's account profile (`~/projects` by default) |
| `git-cleanup-all` | `git gc --aggressive` in the same repos |
| `gradle-refresh-dependencies` | Clean Gradle build with dependencies refreshed, skipping checkstyle/spotbugs tasks the project doesn't have |
| `gradle-show-dependency-updates` | `./gradlew dependencyUpdates` |
| `npm-recreate-package-lock` | Recreate `package-lock.json` and `node_modules` from scratch |
| `delete-zone-identifiers` | WSL only: delete every `*:Zone.Identifier` file (left by Windows when copying files in) under the current directory |
| `cd-projects [profile]` | To the repositories of that [account profile](docs/account-profiles.md), or of this shell's: `~/projects`, `~/projects-<profile>` |
| `t3-profile <profile> [pair [--tailscale]\|restart]` | Run that account profile's own T3 Code environment, print a link that adds it to the app (`--tailscale`: to your other Tailscale devices), or restart it (macOS) |

| `cd-chezmoi` | `cd ~/.local/share/chezmoi` (the chezmoi source directory) |
| `kgm-connect-to-jump-server <stage> <ip>` / `triton-connect-to-jump-server <stage> <ip>` | SSH tunnel to that system's jump box (needs `aws-login`; WSL-local tunnels also need `ssh-login`; set `DOTFILES_JUMP_USE_WINDOWS_SSH=1` for Windows-side DB clients) |
| `bi-dev-copy-qe-all` / `qs-dev-copy-qe-all` | Run that system's catalina, properties, jars and web copies below in order, stopping at the first failure (on WSL, every `*-dev-copy-qe-*` needs `ssh-login` first) |
| `bi-dev-copy-qe-jars` / `qs-dev-copy-qe-jars` | rsync `target/*.jar` + `target/dependency/*.jar` from `~/projects/(bi\|qs)-quote-engine` to that system's `*-app-dev` Tomcat lib dir |
| `bi-dev-copy-qe-properties` / `qs-dev-copy-qe-properties` | rsync `~/projects/sysadmin-tools/tomcat/application-configs/(bedfords\|quotesearcher)-dev` to that system's `*-app-dev` `~/gtconf` |
| `bi-dev-copy-qe-catalina` / `qs-dev-copy-qe-catalina` | rsync `bin/` + `conf/` from `~/projects/sysadmin-tools/tomcat/catalina/(bedfords\|quotesearcher)-dev` to that system's `*-app-dev` `~/tomcat/{bin,conf}` |
| `bi-dev-copy-qe-web` / `qs-dev-copy-qe-web` | rsync `~/projects/(bi\|qs)-quote-engine/src/main/webapp` to that system's `*-app-dev` `~dev-securequotedirect`/`~dev-quotesearcher` `public_html` |
| `help` | Show this list from inside the shell, plus your configured direct-server aliases |

All `bi-dev-copy-qe-*` and `qs-dev-copy-qe-*` transfers use the same helper.
The remote `ubuntu` account runs the rsync receiver and permission updates as
the destination owner with noninteractive `sudo -n`; the server must permit
that account to run these commands as the target user without prompting.
This avoids running rsync as root through user-owned destination symlinks
(such as `gtconf`), without disabling rsync's symlink protections. Transfers
use `--delete` only inside the listed managed destinations; empty or missing
sources are rejected before rsync can delete anything. Existing destination
files must be writable by the target user, or the transfer fails and the
server-side ownership/permissions need correcting. A failed transfer or
permission update is returned to the caller, so `*-all` stops immediately.
On WSL these commands refuse to run until `ssh-login` has been run: Windows
SSH drops bytes from large rsync streams (`write failed 11: Resource
temporarily unavailable`, then `Invalid block length ... protocol
incompatibility`), so they use Linux SSH with the local agent instead.

**`apply` renders whatever is already checked out in the source dir
(`~/.local/share/chezmoi`) — it never fetches from GitHub.** If a change was
made after that checkout was last cloned or pulled (by you, on another
machine, or merged by someone else), plain `chezmoi apply`/`diff` won't see
it until the source dir is updated — either `chezmoi update`, or `git pull`
inside `~/.local/share/chezmoi` directly (needed instead of `chezmoi update`
when it's a symlink to a local working copy, per "Testing against a local,
not-yet-pushed copy" below — that copy has no upstream to pull from other
than the one you're already editing).

## How to customize

| To change | Edit |
|---|---|
| Shell choice, per-owner Git identity/SSH/signing, AWS region, RDS config, server aliases | [`.chezmoidata/dotfiles.yaml`](.chezmoidata/dotfiles.yaml) |
| GitHub owners, names, emails, and authentication/signing fingerprints | `git.default_ssh_owner`, `git.sign_commits`, and `git.ssh_accounts` in [`.chezmoidata/dotfiles.yaml`](.chezmoidata/dotfiles.yaml) |
| Brew packages (plain formula, or `user/tap/formula` for a third-party tap; optional `[force-link]` to force-link a keg-only formula on macOS) | [`dot_config/dotfiles/brew-packages.txt`](dot_config/dotfiles/brew-packages.txt) |
| SDKMAN candidates (Java/Gradle/Maven) | [`dot_config/dotfiles/sdkman-packages.txt`](dot_config/dotfiles/sdkman-packages.txt) |
| Node versions (nvm; nvm-windows on native Windows) | [`dot_config/dotfiles/nvm-versions.txt`](dot_config/dotfiles/nvm-versions.txt) |
| Global npm packages (also native Windows) | [`dot_config/dotfiles/node-globals.txt`](dot_config/dotfiles/node-globals.txt) |
| Python versions (pyenv; pyenv-win on native Windows) | [`dot_config/dotfiles/pyenv-versions.txt`](dot_config/dotfiles/pyenv-versions.txt) |
| Global pip packages (also native Windows) | [`dot_config/dotfiles/pip-packages.txt`](dot_config/dotfiles/pip-packages.txt) |
| Where native Windows keeps Node/Python runtimes and npm/pip caches (outside the user profile, default `C:\dev-tools`) | `windows.tools_root` in [`.chezmoidata/dotfiles.yaml`](.chezmoidata/dotfiles.yaml) |
| Windows-native AWS/1Password CLIs installed via winget (WSL and native Windows), and upgraded by `update-all` (both) | `winget.aws_packages` in [`.chezmoidata/dotfiles.yaml`](.chezmoidata/dotfiles.yaml) |
| AI coding CLIs | macOS/WSL: [`brew-packages.txt`](dot_config/dotfiles/brew-packages.txt); native Windows: `winget.ai_packages` in [`.chezmoidata/dotfiles.yaml`](.chezmoidata/dotfiles.yaml). Not `node-globals.txt`: an npm copy comes first on `PATH` and hides them |
| Desktop apps: a Homebrew `cask` (macOS) and/or a `winget` ID (Windows, from WSL and native mode) per app; leave either out to skip that platform. Use the standard winget ID or cask, never a Microsoft Store or Mac App Store one (the stores are expected to be locked down by Intune). Uninstall a store-installed copy first, or a second copy appears | `desktop_apps` in [`.chezmoidata/dotfiles.yaml`](.chezmoidata/dotfiles.yaml) |
| The WSL distribution native Windows mode installs | `windows.wsl_distro` in [`.chezmoidata/dotfiles.yaml`](.chezmoidata/dotfiles.yaml) |
| WSL's memory and swap limits (written to `.wslconfig` by native Windows mode; then `wsl --shutdown`), and the size at which `/tmp` counts as full | `wsl` in [`.chezmoidata/dotfiles.yaml`](.chezmoidata/dotfiles.yaml) |
| Docker images to pull | [`dot_config/dotfiles/docker-images.txt`](dot_config/dotfiles/docker-images.txt) |
| Account profiles: which accounts each project folder uses | `profiles` in [`.chezmoidata/dotfiles.yaml`](.chezmoidata/dotfiles.yaml); see [docs/account-profiles.md](docs/account-profiles.md) |
| Repos to clone into `~/projects` | [`dot_config/dotfiles/git-repos.txt`](dot_config/dotfiles/git-repos.txt); for another account profile `git-repos-<profile>.txt`, into `~/projects-<profile>` |
| Beanstalk → GitHub migration pairs | [`dot_config/dotfiles/beanstalk-github-migrations.txt`](dot_config/dotfiles/beanstalk-github-migrations.txt) |
| 1Password-sourced env vars | [`dot_config/dotfiles/op-env-vars.txt`](dot_config/dotfiles/op-env-vars.txt); for another account profile `op-env-vars-<profile>.txt` |
| SSH keys for the optional `ssh-login` fallback | [`dot_config/dotfiles/ssh-keys.txt`](dot_config/dotfiles/ssh-keys.txt) |
| How long `op-login`/`aws-login` results and `ssh-login` keys are kept | `credential_cache_hours` in [`.chezmoidata/dotfiles.yaml`](.chezmoidata/dotfiles.yaml), then `chezmoi apply` (one-off: `export DOTFILES_CACHE_TTL=<seconds>` before the shell starts) |
| Shell aliases/functions (interactive only) | [`dot_zshrc.tmpl`](dot_zshrc.tmpl) — keep `help`'s static list in sync (see [CLAUDE.md](CLAUDE.md)) |
| `PATH`, tool env vars, anything a script/agent/cron job needs (every shell, interactive or not) | [`dot_config/dotfiles/env.sh.tmpl`](dot_config/dotfiles/env.sh.tmpl) — POSIX sh, silent and fast; never only `dot_zshrc.tmpl` (see [CLAUDE.md](CLAUDE.md)) |
| Terminal prompt | [`dot_config/starship.toml`](dot_config/starship.toml) |
| Git config | [`dot_gitconfig.tmpl`](dot_gitconfig.tmpl) |
| SSH config | [`private_dot_ssh/config.tmpl`](private_dot_ssh/config.tmpl) |
| AWS config file (`~/.aws/config`) | [`dot_aws/config.tmpl`](dot_aws/config.tmpl) |

After editing a manifest or template:

```bash
chezmoi apply
```

Only the script tied to the file you changed re-runs — see "Important
behavior" below for exactly when.

All manifests under `dot_config/dotfiles/*.txt` share the same convention:
one entry per line, blank lines and `#`-comments ignored, **additive-only** —
removing a line stops future installs but never uninstalls anything already
present.

### SSH and Git accounts

1Password serves SSH keys directly by default on macOS and through signed
Windows OpenSSH on both WSL and native Windows. Every `git.ssh_accounts`
entry maps a GitHub owner to its Git author name/email, authentication
fingerprint, and optionally a separate signing fingerprint.
`git.default_ssh_owner` selects the fallback
profile and must name an entry. Git keeps canonical SSH remotes unchanged but
rewrites their transport to a `github.com-<owner>` alias. The configured
owners' `https://github.com/` URLs become SSH too, and nothing is pushed to
GitHub over HTTPS, where the system keychain rather than the owner would pick
the account. Reading other repositories over HTTPS still works, because
Homebrew, nvm and public clones need it. Owner
matching is case-sensitive and must match clone URL spelling; duplicate
owners are rejected case-insensitively.

For example, add another user or organization by adding one full profile:

```yaml
  - github_owner: client-owner
    name: Andrew Willis
    email: andrew@client.example
    ssh_key_fingerprint: "SHA256:<verified-authentication-fingerprint>"
    # Optional; omitted means use ssh_key_fingerprint for signing too.
    signing_key_fingerprint: "SHA256:<verified-signing-fingerprint>"
```

Repeat an owner's name, email and fingerprint when several GitHub owners
belong to the same account. `git.sign_commits: true` signs every commit using
the signing fingerprint selected by the repository's remote owner; the
default is that owner's authentication fingerprint. Omit `sign_commits` or
set it to `false` to disable signing. Add each signing key to
the corresponding GitHub account as a **Signing Key**. The generated
`includeIf` rules select identities for canonical `git@github.com:`,
`ssh://git@github.com/`, and `https://github.com/` remote URLs. Repositories
with multiple configured-owner remotes activate multiple rules; the later
matching non-default owner in the YAML list wins. A matching non-default
owner takes precedence over the default. Repository-local `user.name`,
`user.email`, or `user.signingkey` settings override the generated profile.
Without a matching remote, Git uses the `default_ssh_owner` profile, or in
`~/projects-<profile>` that [account profile](docs/account-profiles.md)'s
`git_owner`.

On macOS and WSL, `git-signing-key-refresh` reads the agent's public-key list,
verifies each configured signing fingerprint, and writes only public keys to
`~/.config/git/signing_keys/` plus `~/.config/git/allowed_signers`. Missing
or duplicate fingerprints fail verification; there is no fallback to another
account's key. If the agent was unavailable during apply, unlock 1Password and
run the refresh command. With `ssh-login`, only the configured work key is
loaded locally, so personal Git authentication and signing require direct
1Password mode. Older explicit aliases such as `github.com-personal` are not
preserved; canonical remotes need no changes.

On WSL, PATH-based `ssh` (including `rsync`) uses Windows SSH. Small `rsync`
transfers work, but large ones can be corrupted (see the dev-copy note above),
so the `*-dev-copy-qe-*` commands require `ssh-login`. The Linux `/usr/bin/scp` and
`/usr/bin/sftp` call `/usr/bin/ssh` directly and cannot use the Windows agent;
use `rsync` or run `ssh-login` first. The jump-server command requires
`ssh-login` to bind its database tunnels on WSL loopback. If the database
client runs on Windows, set `DOTFILES_JUMP_USE_WINDOWS_SSH=1` for the command;
those forwards bind on Windows and are not reachable from WSL loopback on
this setup. Its Windows SSH wrapper reports that limitation once per command,
even with multiple `-L` forwards.

`ssh-login` is the explicit Linux-agent fallback for tunnels, `scp`/`sftp`,
Linux SSH configuration, control sockets or unsupported paths; it temporarily
copies the configured **work** key into the local agent. Local-agent mode
supports work Git repositories only because its manifest resolves through
the work 1Password account, so `ssh-login` refuses in other account profiles.
`ssh-logout` returns this shell to direct access;
expiry does not silently switch key sources. Absolute `/usr/bin/ssh` bypasses
the PATH wrapper. Proxies, TTYs and filesystem paths are not generally
interchangeable between Windows and WSL. Approvals may recur per application,
key, session or when locked, despite the four-hour remembered-approval setting.

### Native Windows Git

This repo has a **lighter native Windows mode**: Git configuration, plus the
AWS/1Password and AI CLIs, nvm-windows, pyenv-win, the desktop apps and WSL (step 6). It does not provision
other Windows dotfiles, the shell login functions (`aws-login`, `op-login`,
...), or the rest of the Unix package setup. One Git global config serves
PowerShell and CMD (and Git clients such as TortoiseGit), independently of WSL
Git. The steps below install and test it from Windows PowerShell. For testing
uncommitted source changes in WSL, use the separate
[`Windows Git testing guide`](docs/windows-git-testing.md).

#### 1. Install prerequisites

In **Windows PowerShell**, install any missing tools:

```powershell
winget install --id Git.Git --exact
winget install --id twpayne.chezmoi --exact
```

> **Smart App Control blocks chezmoi.** The winget `chezmoi.exe` is unsigned,
> so on a machine where Smart App Control is on (**Windows Security > App &
> browser control > Smart App Control**) running it fails with "An Application
> Control policy has blocked this file", and Windows offers no per-app
> exception. Native Windows mode only works where Smart App Control is off (or
> an IT policy allows chezmoi). Unsigned PowerShell scripts aren't affected,
> so step 6 can still be run on such a machine by rendering its scripts from
> WSL (shown after this note) and running each in order with
> `powershell -NoProfile -ExecutionPolicy Bypass -File <script>` (add
> `-DryRun` to preview); the Git configuration (steps 2-5) can't by hand.
> Once `update-all` is installed (below), it works around the block itself:
> it notices that `chezmoi.exe` is blocked and has WSL's chezmoi apply this
> repo to your Windows home instead, Git configuration included. Check the
> state with
> `(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy').VerifiedAndReputablePolicyState`
> (`0` off, `1` on, `2` evaluation).

Rendering step 6's scripts from a WSL checkout of this repo. These are
bash/zsh commands: run them in a **WSL** terminal (from PowerShell, type
`wsl` first), in the repo checkout (`cd ~/projects/dotfiles`), not in
PowerShell itself. First look up
your Windows home folder (asks `cmd.exe` for `%USERPROFILE%`); this sets
`$win` (its `/mnt/c/...` path) and `$data` (chezmoi's Windows `homeDir`) for
the commands below, so run them in the same terminal:

```bash
win="$(wslpath -u "$(cd /mnt/c && cmd.exe /c 'echo %USERPROFILE%' | tr -d '\r')")"; data="{\"chezmoi\":{\"os\":\"windows\",\"homeDir\":\"$(wslpath -m "$win")\"}}"; echo "$win"
```

```bash
out=/mnt/c/Users/Public/dotfiles-native-test; mkdir -p "$out"; for s in 0028-windows-cli-tools 0029-windows-node 0030-windows-python 0032-windows-desktop-apps 0037-windows-wslconfig; do chezmoi --source="$PWD" --override-data "$data" execute-template < "run_onchange_after_$s.ps1.tmpl" > "$out/$s.ps1"; done; s=0035-windows-remove-npm-ai-clis; chezmoi --source="$PWD" --override-data "$data" execute-template < "run_once_after_$s.ps1.tmpl" > "$out/$s.ps1"
```

`update-all` (end of step 6) can be installed the same way: render it into
place and copy its launcher (and the `codex` one), then run `0028` as above, which puts
`~\.local\bin` on your user `PATH`:

```bash
mkdir -p "$win/.config/dotfiles" "$win/.local/bin"; chezmoi --source="$PWD" --override-data "$data" execute-template < dot_config/dotfiles/update-all.ps1.tmpl > "$win/.config/dotfiles/update-all.ps1"; cp dot_local/bin/update-all.cmd dot_local/bin/codex.cmd "$win/.local/bin/"
```

That's only needed once. From then on, when `chezmoi.exe` is blocked,
`update-all`'s `chezmoi update` step uses your default WSL distribution's
chezmoi instead: Windows Git pulls `~\.local\share\chezmoi` (the Windows
clone of this repo), then WSL's chezmoi applies it to your Windows home as a
native `chezmoi update` would, running the `0027`-`0030` scripts through
Windows PowerShell. That includes updating `update-all` itself. It keeps its
own settings and state in `~\.config\chezmoi\chezmoi-wsl.toml` and
`chezmoistate-wsl.boltdb`, so the first such run re-runs `0027`-`0030` once.
It needs the Windows clone (as `chezmoi init` creates) and chezmoi in the
default WSL distribution; without them the step is skipped with a warning
(not counted as a failure) and you re-run the commands above after pulling
changes instead. Smart App Control's verdict on `chezmoi.exe` can change (for
example after a chezmoi upgrade), so `update-all` checks it on every run and
uses `chezmoi.exe` whenever it's allowed.

Open a new PowerShell window. Git for Windows must be 2.46.0 or newer.
Windows OpenSSH must be 8.2 or newer with `ssh-keygen -Y` support for SSH
signing. Set `$chezmoi` to the installed executable so the commands below also
work when WinGet did not add it to `PATH`:

```powershell
git --version
$ssh = Join-Path $env:WINDIR 'System32\OpenSSH\ssh.exe'
& $ssh -V
$chezmoiCommand = Get-Command chezmoi -ErrorAction SilentlyContinue
if ($chezmoiCommand) {
    $chezmoi = $chezmoiCommand.Source
} else {
    $chezmoi = Get-ChildItem -LiteralPath "$env:LOCALAPPDATA\Microsoft\WinGet\Packages" -Directory |
        Where-Object Name -Like 'twpayne.chezmoi_*' |
        ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Recurse -File -Filter chezmoi.exe } |
        Select-Object -First 1 -ExpandProperty FullName
    if (-not $chezmoi) { throw 'Could not find chezmoi.exe under the WinGet packages directory.' }
}
& $chezmoi --version
```

Install and unlock 1Password, enable **Settings → Developer → Use the SSH
Agent**, and register the configured public keys with GitHub for authentication
and signing. Check `Get-ExecutionPolicy -List`; if it blocks local scripts and
your organization permits the change, use
`Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`. Organization policy may
override this setting; do not weaken a policy you are not authorized to change.

#### Using native Git with WSL repositories

The Windows Git config trusts repositories under `//wsl.localhost/*` so Git
can work with WSL-owned files without a per-repository ownership exception.
This is intentionally broad: it trusts repositories in every distro and user
directory exposed through `//wsl.localhost`, not just repositories you
currently use. Git 2.46.0 introduced optional `safe.directory` leading-path
matches; see the [Git 2.46 release notes](https://github.com/git/git/blob/v2.46.0/Documentation/RelNotes/2.46.0.txt).
Use Git for Windows 2.46.0 or newer. If Git is older, upgrade before relying
on this subtree rule, or maintain exact repository paths in a separate,
unmanaged protected config that Windows Git reads. Do not use `*`, which
trusts every repository; an empty `safe.directory` entry resets the list,
clearing entries configured earlier.

The rules match only the `//wsl.localhost/` UNC spelling. Repositories opened
through `//wsl$/` or a mapped drive receive neither this trust exception nor
the conditional LF default; use `\\wsl.localhost\...` to get these settings.

A case-insensitive `gitdir/i` include loads
`.config/git/windows-wsl.gitconfig` only when the repository's Git directory
is under `//wsl.localhost/`. It sets `core.eol=lf` as the checkout default
only for files with text conversion enabled (`text`, or text detected by
`text=auto`); files without text conversion are not changed by `core.eol`.
`core.autocrlf=false` remains unchanged. Repository-local config and
`.gitattributes` can override or disable conversion (for example, `eol=crlf`
or `-text`). Changing this config does not rewrite files already checked out.
Linked worktrees follow the path of their Git directory, not just the
worktree directory.

Windows Git cannot reliably observe Unix executable bits on WSL filesystems.
In a Linux-created repository with local `core.filemode=true`, it may report a
mode-only change from `100755` to `100644` even when file contents are
unchanged. Do not stage or commit that mode-only change from Windows Git or
TortoiseGit; make commits from WSL in repositories with executable files. Do
not set `core.filemode=false` in the repository's `.git/config`: Linux Git
shares that file and would stop tracking executable-bit changes. A global
setting also cannot override a repository-local `core.filemode=true`.

#### 2. Authenticate and initialize chezmoi

The private dotfiles repository must be accessible before chezmoi can clone
it. Before initializing, check the source path chezmoi will use. If it already
exists, stop and inspect it rather than initializing over an existing source:

```powershell
$sourceDir = (& $chezmoi source-path).Trim()
if ($LASTEXITCODE -ne 0) { throw "Could not determine chezmoi source path: $LASTEXITCODE" }
"Source: $sourceDir"
if (Test-Path -LiteralPath $sourceDir) {
    throw 'The chezmoi source already exists. Inspect it and do not initialize over it.'
}
```

Select Windows OpenSSH for this bootstrap. Git honors `GIT_SSH_COMMAND` ahead
of `core.sshCommand` and `GIT_SSH`, so this works even if a global SSH command
is already configured. The `ssh -T` greeting should identify the configured
default owner (`git.default_ssh_owner` in `.chezmoidata/dotfiles.yaml`); GitHub
normally returns status 1 for a successful greeting because it does not
provide a shell:

```powershell
& $ssh -T git@github.com
```

Expect `Hi gravytrain-willisa!` for the current default owner. If the greeting
names a different account or authentication fails, do not initialize yet:
adjust the 1Password SSH agent configuration so it exposes the key whose
fingerprint is configured for the default owner, then repeat the check. Do
not copy private keys to disk.

After confirming the account, initialize over SSH without applying yet. The
`GIT_SSH_COMMAND` override ensures Git uses Windows OpenSSH even if
`core.sshCommand` is already set. The `finally` block restores any
pre-existing environment value:

```powershell
$previousGitSshCommand = $env:GIT_SSH_COMMAND
$env:GIT_SSH_COMMAND = '"' + $ssh.Replace('\', '/') + '"'
try {
    & $chezmoi init --source $sourceDir --ssh gravytrain-willisa/dotfiles
    if ($LASTEXITCODE -ne 0) { throw "chezmoi init failed: $LASTEXITCODE" }
} finally {
    if ($null -eq $previousGitSshCommand) {
        Remove-Item Env:GIT_SSH_COMMAND -ErrorAction SilentlyContinue
    } else {
        $env:GIT_SSH_COMMAND = $previousGitSshCommand
    }
}
```

#### 3. Back up and preview

Applying replaces the global `.gitconfig`; the hook can also overwrite
generated files under `.config\git`, which are not all shown in `chezmoi diff`.
First determine chezmoi's destination home and back up both locations:

```powershell
$homeDir = (& $chezmoi execute-template '{{ .chezmoi.homeDir }}').Trim()
if ($LASTEXITCODE -ne 0) { throw "Could not determine chezmoi home: $LASTEXITCODE" }
$backup = Join-Path $env:USERPROFILE ("dotfiles-git-backup-" + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Path $backup | Out-Null
if (Test-Path -LiteralPath (Join-Path $homeDir '.gitconfig')) {
    Copy-Item -LiteralPath (Join-Path $homeDir '.gitconfig') -Destination $backup
}
if (Test-Path -LiteralPath (Join-Path $homeDir '.config\git')) {
    Copy-Item -LiteralPath (Join-Path $homeDir '.config\git') -Destination (Join-Path $backup 'git') -Recurse
}
"Home: $homeDir"
"Backup: $backup"
```

Check where Git reads its global configuration, especially if `HOME` or
`GIT_CONFIG_GLOBAL` is set. Git must use the `.gitconfig` under `$homeDir` for
this setup to take effect; resolve any path mismatch before applying:

```powershell
"HOME=$env:HOME"
"GIT_CONFIG_GLOBAL=$env:GIT_CONFIG_GLOBAL"
git config --global --show-origin --list
"Expected config: $(Join-Path $homeDir '.gitconfig')"
```

Review the managed targets and rendered diff:

```powershell
& $chezmoi managed --include=files
& $chezmoi managed --include=scripts
& $chezmoi diff
```

Expect `.gitconfig`, `.config/git/windows-refresh.ps1`,
`.config/git/windows-wsl.gitconfig`, the `0027-windows-git.ps1` hook, and the
`0028-windows-cli-tools.ps1`, `0029-windows-node.ps1`,
`0030-windows-python.ps1`, `0032-windows-desktop-apps.ps1`,
`0035-windows-remove-npm-ai-clis.ps1` and `0037-windows-wslconfig.ps1` scripts (step 6), with no Unix provisioning. The diff does not show all files generated by the hook.
Do not apply unless the targets and changes are expected.

#### 4. Apply and refresh

After reviewing the preview, apply and run the refresh helper explicitly:

```powershell
& $chezmoi apply --verbose
if ($LASTEXITCODE -ne 0) { throw "chezmoi apply failed: $LASTEXITCODE" }
& (Join-Path $homeDir '.config\git\windows-refresh.ps1')
if (-not $?) { throw 'The Windows Git refresh failed.' }
```

Approve 1Password prompts. Apply may warn and continue if the agent is
unavailable, so check the manual refresh result. If it reports missing or
duplicate fingerprints, unlock 1Password, expose the matching keys, and rerun
the refresh. Check the Windows agent with
`& (Join-Path $env:WINDIR 'System32\OpenSSH\ssh-add.exe') -L`; if unavailable,
check 1Password's SSH agent setting and whether the Windows `ssh-agent` service
is occupying its agent pipe. The refresh never substitutes another owner's
key. Authentication and signing can use separate fingerprints.

#### 5. Verify Git, authentication, and signing

Compare the fingerprints shown by `ssh-add -L` with the account data in
`.chezmoidata/dotfiles.yaml`. Then test access to a repository your GitHub
account can read:

```powershell
git ls-remote git@github.com:gravytrain-willisa/dotfiles.git
```

Create a disposable repository to confirm conditional identity selection and
make a real signed commit. Replace the owner variable with a non-default
`github_owner` entry from `.chezmoidata/dotfiles.yaml`; nothing is pushed, and
the placeholder remote only selects that owner's identity and is not contacted:

```powershell
$owner = 'REPLACE_WITH_NON_DEFAULT_OWNER_FROM_YAML'
$testRepo = Join-Path $env:TEMP ("dotfiles-git-test-" + [guid]::NewGuid().ToString('N'))
git init $testRepo
git -C $testRepo remote add origin "git@github.com:$owner/test.git"
git -C $testRepo config --show-origin --get user.email
git -C $testRepo commit --allow-empty -m 'Windows signing test'
git -C $testRepo verify-commit HEAD
```

The selected email should match that owner's `email` in the YAML, and
`verify-commit` should succeed. To test another owner, use that owner's real
SSH remote. In a separate **CMD** window, check the default identity outside a
repository:

```cmd
cd /d %USERPROFILE%
git config --show-origin --get user.email
```

The default email should match the `email` for `git.default_ssh_owner` in the
YAML. Repository-local Git settings can override these identities. Register
each public key with the matching GitHub account for authentication and, when
signing, as a signing key. Set `git.sign_commits` to `false` to disable signing.

To check the WSL-specific settings, run these commands from PowerShell,
replacing `YOUR-REPOSITORY` with a repository under `~/projects` in WSL. The
first line asks your default WSL distribution for that folder's
`\\wsl.localhost\<distro>\home\<user>\...` path:

```powershell
$wslRepo = (wsl.exe -e sh -c 'wslpath -w ~/projects/YOUR-REPOSITORY' | Out-String).Trim()   # your default distro and WSL user, filled in
git -C $wslRepo status --short
git -C $wslRepo config --show-origin --get core.eol
git config --global --show-origin --get-all safe.directory
```

`git status` should succeed without a dubious-ownership error, `core.eol`
should be `lf` from `windows-wsl.gitconfig`, and the global safe-directory
list should include `//wsl.localhost/*`. The LF setting only controls checkout
for files with text conversion enabled; it does not rewrite files already in
the working tree. Windows Git may show mode-only executable changes; do not
commit those from Windows. TortoiseGit's Explorer status and commit dialog
were not covered by the `git.exe` tests; use the
[manual TortoiseGit checklist](docs/windows-git-testing.md#tortoisegit-manual-check)
before relying on it for WSL repositories.

#### 6. CLI tools, Node, Python, desktop apps and WSL

The same apply also runs six scripts, `0035` once only. They only add what is missing,
and re-run when the list or manifest they embed changes:

| Script | Installs | Driven by |
|---|---|---|
| `0028-windows-cli-tools.ps1` | aws-vault, AWS CLI, SAM CLI, 1Password CLI, nvm-windows 2.x (`AuthorSoftware.NVMWindows`) and the AI CLIs (Claude Code, Codex, Antigravity, OpenCode), via `winget` | `winget.aws_packages` and `winget.ai_packages` in [`.chezmoidata/dotfiles.yaml`](.chezmoidata/dotfiles.yaml) |
| `0029-windows-node.ps1` | Each Node version (a bare major such as `26` means its newest release) under `C:\dev-tools\nodejs` (nvm-windows' `root` setting), its npm globals, then makes the `default` version nvm's default | [`nvm-versions.txt`](dot_config/dotfiles/nvm-versions.txt), [`node-globals.txt`](dot_config/dotfiles/node-globals.txt) |
| `0030-windows-python.ps1` | pyenv-win (cloned to `C:\dev-tools\pyenv`), each Python version, `pyenv global` for the `default` one, and the pip packages into it | [`pyenv-versions.txt`](dot_config/dotfiles/pyenv-versions.txt), [`pip-packages.txt`](dot_config/dotfiles/pip-packages.txt) |
| `0032-windows-desktop-apps.ps1` | WSL, Docker Desktop, 1Password, JetBrains Toolbox, VS Code, ChatGPT, Claude, Antigravity, T3 Code and OpenCode via `winget` (skipping any `winget list` already finds), then the WSL distribution (`wsl --install -d <distro> --no-launch`) if it isn't there | `desktop_apps` and `windows.wsl_distro` in [`.chezmoidata/dotfiles.yaml`](.chezmoidata/dotfiles.yaml) |
| `0035-windows-remove-npm-ai-clis.ps1` | Nothing: removes the npm copies of Claude Code and Codex that earlier versions of this repo installed, once the winget ones run | fixed list |
| `0037-windows-wslconfig.ps1` | Nothing: sets WSL's `memory` and `swap` in `%USERPROFILE%\.wslconfig`, keeping the rest of the file. Run `wsl --shutdown` afterwards | `wsl` in [`.chezmoidata/dotfiles.yaml`](.chezmoidata/dotfiles.yaml) |

Node versions, pyenv-win with its Python versions, and the npm/pip download
caches (`npm_config_cache`, `PIP_CACHE_DIR`) all live under `C:\dev-tools`,
outside your user profile: they add up to a gigabyte or so of small files that
shouldn't slow down profile backups. Change the location with
`windows.tools_root` in `.chezmoidata/dotfiles.yaml`; it must be a folder you
can create without admin, which Windows allows at `C:\` by default.
`node`, `npm`, `gulp` and the other global commands run through nvm-windows'
shims, which 2.1.0 and later keep beside `nvm.exe`
(`%LOCALAPPDATA%\Author Software\nvm\.nodejs`, on your user `PATH`). Older 2.x
kept them in `C:\dev-tools` instead; after an upgrade, `0029` and `update-all`
take that old `PATH` entry off. The leftover hidden `.shim`, `.nodejs`,
`.verify` and similar in `C:\dev-tools`, plus `proxy.exe`, are then unused.

Expect UAC prompts from winget installers. Enabling WSL can need a Windows
restart: `0032` then warns rather than fails, and the next apply installs the
distribution. After that, open it once from the Start menu to create your
Linux user, and follow the [Quick start](#quick-start) inside it. nvm-windows 2.x switches versions
through shims, so setting the default needs no elevation. If the first apply
stops at `0029` because nvm-windows can't be found yet, open a new PowerShell
window and apply again. If a legacy nvm-windows **1.x** is installed
(`NVM_HOME` points outside an `Author Software\nvm` folder), `0029` stops instead: remove it as described under
"Starting over" below. If `0030` warns that
`python` resolves elsewhere, turn off `python.exe`/`python3.exe` under
**Settings > Apps > Advanced app settings > App execution aliases**. Corepack
isn't enabled on Windows; run `corepack enable` in an elevated shell if a
project needs it.

In a new PowerShell window, verify:

```powershell
aws --version; aws-vault --version; sam --version; op --version
nvm list; node -v
claude --version; codex --version; agy --version; opencode --version
pyenv versions; python -m pip show pipx
```

nvm-windows 2.x's "NVM Firewall" signs each global command and prompts for, or
blocks, one whose files changed since (`<name> changed and was not re-signed`,
or `Untrusted module '<name>' changed after running`). `0029` and `update-all`
change those files themselves, so they mark the commands from
`node-globals.txt` as trusted; nvm then no longer questions later changes to
them. A global you install by hand isn't trusted: run
`nvm firewall trust module add <command>` (the command's name, e.g. `gulp`, not
`gulp-cli`). `nvm firewall trust module list` shows what is trusted, and
`nvm firewall distrust module remove <command>` undoes it until the next apply
or `update-all` that trusts it again. `nvm doctor` checks the whole nvm setup
(PATH order, shims, versions).

To update everything later, run `update-all` in PowerShell or cmd
(`~\.local\bin\update-all.cmd`, which `0028` puts on your user `PATH`; it
starts `~\.config\dotfiles\update-all.ps1` with `-ExecutionPolicy Bypass`).
Like the zsh version, it runs `chezmoi update` (through WSL's chezmoi if
Smart App Control blocks `chezmoi.exe`; see the note under step 1), then `winget upgrade` for each
package and desktop app above (only those IDs, never `--all`), installs the newest patch of
each Node version in `nvm-versions.txt` with its globals and makes the
`default` one nvm's default, applies minor/patch npm-global updates with
`npm-check-updates` (major ones are listed for you to apply), and pulls
pyenv-win (`git pull`, then a refresh of its list of installable Python
versions with pyenv-win's own Python script, since `pyenv update` is broken on
newer Windows builds), then installs the newest patch of each minor line in
`pyenv-versions.txt`, upgrades pip, makes the `default` one `pyenv global`
and upgrades the `pip-packages.txt` packages in it. Old Node and Python
patches stay installed. Open a new
terminal afterwards. Add `-DryRun` to see what it would run. Using aws-vault
with 1Password still needs the persistent Windows env vars from the manual
setup checklist.

##### Starting over (removing nvm-windows and pyenv-win)

To test from a clean slate, or to replace a legacy nvm-windows **1.x** install
(which `0029` refuses to work alongside), remove both tools in a normal
(non-admin) PowerShell window. Close any terminals or editors running `node`
or `python` first.

nvm-windows 2.x (what this setup installs; Apps list: "NVM for Windows").
Uninstall each Node version **before** nvm itself, while `nvm.exe` still
exists; that also removes each version's "Node.js ... via nvm-windows" Apps
entry. The uninstaller leaves its `.shim` and `.verify` folders behind,
locked so your account can read them but not delete them. You own `.shim`, so
grant yourself full control (no admin needed) and delete it. `.verify` (three
small key files) is owned by Administrators, so the `Remove-Item` below can't
delete it from a normal window: remove the `Author Software` folder under
`%LOCALAPPDATA%` from an **Administrator** PowerShell using its full path, or
leave it, since the next install reuses it. Versions under `windows.tools_root`
aren't removed by the uninstaller either:

```powershell
$toolsRoot = 'C:\dev-tools'   # windows.tools_root in .chezmoidata/dotfiles.yaml
$nvm2 = Join-Path $env:LOCALAPPDATA 'Author Software\nvm'   # or Program Files\Author Software\nvm for an all-users install
& "$nvm2\nvm.exe" list
& "$nvm2\nvm.exe" uninstall 24.19.0   # repeat for each version listed
winget uninstall --id AuthorSoftware.NVMWindows -e   # or run "$nvm2\unins000.exe"
if (Test-Path $nvm2) {
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    icacls $nvm2 /grant "*$($sid):F" /T /C | Out-Null   # full control on each item, by SID
    Remove-Item -Recurse -Force $nvm2
}
$parent = Split-Path $nvm2   # the "Author Software" folder, removed only if now empty
if ((Test-Path $parent) -and -not (Get-ChildItem -Force $parent)) { Remove-Item $parent }
```

nvm-windows' data in `$toolsRoot` (its Node versions plus, from nvm older than
2.1.0, hidden `.shim`, `.nodejs`, `.verify` and similar folders and
`proxy.exe`) goes with it. For a
full clean slate, remove all of `$toolsRoot` at the end, after pyenv-win below;
like before, any `.verify` folder is owned by Administrators, so run this from
an **Administrator** PowerShell:

```powershell
Remove-Item -Recurse -Force 'C:\dev-tools'   # windows.tools_root
```

Legacy nvm-windows 1.x (winget `CoreyButler.NVMforWindows`, `NVM_HOME` outside `Author Software\nvm`):

```powershell
winget uninstall --id CoreyButler.NVMforWindows -e
foreach ($p in 'C:\nvm4w', "$env:LOCALAPPDATA\nvm", "$env:APPDATA\nvm") { if (Test-Path $p) { Remove-Item -Recurse -Force $p } }
```

pyenv-win has no uninstaller; delete its folder. Check `$env:PYENV` first if
it was installed somewhere else, e.g. by hand:

```powershell
foreach ($p in "$toolsRoot\pyenv", "$env:USERPROFILE\.pyenv") { if (Test-Path $p) { Remove-Item -Recurse -Force $p } }
```

Then remove their user environment variables and `PATH` entries. The `PATH`
edit goes through the registry so other entries' `%VAR%` references survive;
it prints what it removes:

```powershell
$key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
$raw = $key.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
$pattern = '\\pyenv-win\\|\\Author Software\\nvm|\\nvm4w\\|%NVM_HOME%|%NVM_SYMLINK%|\\dev-tools\\\.?nodejs'
$entries = $raw -split ';' | Where-Object { $_ }
$entries | Where-Object { $_ -match $pattern } | ForEach-Object { "Removing from PATH: $_" }
$key.SetValue('Path', (($entries | Where-Object { $_ -notmatch $pattern }) -join ';'), 'ExpandString')
$key.Close()
foreach ($name in 'PYENV', 'PYENV_ROOT', 'PYENV_HOME', 'NVM_HOME', 'NVM_SYMLINK', 'npm_config_cache', 'PIP_CACHE_DIR') {
    [Environment]::SetEnvironmentVariable($name, $null, 'User')
}
```

If nvm-windows 1.x was installed for all users, `NVM_HOME`/`NVM_SYMLINK` and
its `PATH` entries are machine-wide instead: remove those in **System
Properties > Environment Variables** as an administrator. Optionally delete the
download caches too (`$toolsRoot\cache`, `%LOCALAPPDATA%\npm-cache`,
`%LOCALAPPDATA%\pip\Cache`).

If these scripts already ran on this machine, make chezmoi run them again on
the next apply, then open a **new** PowerShell window (so the old `PATH` is
gone) and apply:

```powershell
& $chezmoi state delete-bucket --bucket=entryState
& $chezmoi apply --verbose
```

#### Recovery

Keep `$backup` until satisfied. To undo, save any changes made since the
backup, then restore its `.gitconfig` and `git` directory to their original
locations under `$homeDir`. If either did not exist before, inspect and remove
only the files created by this test. Do not restore over later work without
saving it first. The source clone created by `init` is separate from those
destination files; inspect its location with `& $chezmoi source-path`. Keep it
if you intend to continue using chezmoi. Only remove it for a full rollback if
it did not exist before this setup and you have saved any changes made in the
clone. Network tests may add GitHub host keys to `.ssh\known_hosts`. For
generated files and refresh behavior, see
[`docs/setup-sequence.md`](docs/setup-sequence.md), item 29. Do not run
`chezmoi apply` again unless you intend to reapply this configuration.

## Important behavior

- Manifests are additive-only — removing a line never uninstalls/removes
  anything already present; `chezmoi apply` never runs `sdk uninstall`/`nvm
  uninstall`/`pyenv uninstall`/`brew uninstall`/`pip uninstall`/`docker rmi`
  on your behalf.
- `run_once_*` scripts run once per machine ever (state tracked by chezmoi,
  not the repo) — force a re-run after editing one with `chezmoi state
  delete-bucket --bucket=scriptState`.
- `run_onchange_*` scripts re-run automatically whenever the manifest they're
  hashed against changes — no extra step needed.
- `~/.zshrc`, `~/.gitconfig`, `~/.ssh/config`, and `~/.aws/config` are fully
  chezmoi-owned and get overwritten on `chezmoi apply` — anything added to
  them by hand outside this repo is lost on the next apply (see
  [`docs/setup-sequence.md`](docs/setup-sequence.md) item 19, "AWS default
  region", for `~/.aws/config` specifically, including how to fold existing
  content back in first).
- The Windows PowerShell profile setup from WSL is append-only, not
  chezmoi-owned — only one line gets injected; the rest of your profile is
  left untouched. Native Windows mode does not edit the profile.
- WSL-exported shell env vars do **not** reach Windows-native binaries
  (`aws-vault.exe`, `aws.exe`, `sam.cmd`, `op.exe`) — those need a persistent Windows
  user env var instead (see the manual checklist above).
- Some changes (a new `PATH` entry, a new shell function) require a new
  terminal or `exec zsh` to take effect.
- `git-repos.txt`, `docker-images.txt`, and similar manifests reflect real
  internal infrastructure — **keep this repo private**.

## Troubleshooting

**WSL freezes or crashes under load, or `/tmp` is full** — WSL ran out of
memory. Check `findmnt -no FSTYPE /tmp`: `tmpfs` means `/tmp` still uses memory,
so run `wsl --shutdown` in Windows once after `chezmoi apply`. `free -h` shows
the limits; raise `wsl.memory_gb` or `wsl.swap_gb` in
`.chezmoidata/dotfiles.yaml` and apply it from native Windows. To see what the
automatic cleanup removed:
```bash
journalctl -t dotfiles-tmp-guard
```
To run it now (it does nothing below 80%):
```bash
sudo dotfiles-tmp-guard
```
See `docs/setup-sequence.md` items 26 and 35.

**Credentials / `node` / `mvn` / `aws` missing in an agent, script, `bash -c` or cron job — but fine in your terminal** — `~/.zshrc` is only read by
*interactive* zsh. Everything non-interactive shells need is loaded from
`~/.zshenv` → `~/.config/dotfiles/env.sh` (zsh, any mode) and, for bash, from
`~/.bash_env` (via `BASH_ENV`, which `env.sh` exports) / `~/.bash_profile`
(login). First run `dotfiles-env-status`: the login caches expire after
`credential_cache_hours` (a non-interactive shell can't answer 1Password's
prompt), so the fix is usually `login-all` in a real terminal. Known limit:
a bash script started from a *completely* empty environment (no `BASH_ENV`,
not a login shell) reads no startup file, so only agents launched from a
dotfiles-loaded shell, or via `zsh`/`bash -l`, get the env. `op`/`aws-vault`
are real wrappers in `~/.local/bin` (not functions) and need WSL's Windows
interop `PATH` to find the `.exe`.

**`aws-vault.exe` not found in a new shell right after install** — WSL only
re-reads the Windows `PATH` it inherits via interop at session start. Close
the current WSL terminal, run this from Windows (PowerShell or Command
Prompt, not WSL), then open a new WSL terminal:
```powershell
wsl --shutdown
```

**`aws-vault exec <profile> -- aws ...` says `exec: "aws": executable file
not found in %PATH%`** — under WSL, `aws-vault.exe` is a genuine Windows
process, so the `aws` it spawns is looked up via the Windows `%PATH%`, not
WSL's Linux `PATH` — `which aws` succeeding inside WSL doesn't mean anything
here. The setup installs the Windows AWS CLI for exactly this reason; if it
was just installed, restart WSL (`wsl --shutdown` from Windows, then open a
new terminal) so the new Windows `PATH` entry is picked up. See
`docs/setup-sequence.md` item 17, "aws-vault".

**`aws-vault` says `environment variable unset or empty: "OP_VAULT_ID"`** —
happens on **macOS too**, not just WSL: `op-desktop` hard-requires a vault id
(and an account id) with no fallback. Set `op_vault_id`/`op_account_id` of the default profile
in `.chezmoidata/dotfiles.yaml` (find the values with `op vault list` / `op
account list --format=json` — use `account_uuid` from the JSON, not the
`USER ID` column from the plain table), then `chezmoi apply` and open a new
terminal. See `docs/setup-sequence.md` item 17, "aws-vault".

**`op-login`/`ssh-login` read from the wrong 1Password account (or "item not
found")** — with several accounts signed in, `op` needs to be pinned:
the profile's `op_account_id` in `.chezmoidata/dotfiles.yaml` sets `OP_ACCOUNT`
for the CLI (and the WSL `op` wrapper forwards it to `op.exe`). Check with
`echo $OP_ACCOUNT` and `op whoami` in a **new** shell after `chezmoi apply`.
Each account profile can have its own account, so check in that profile's folder; see
[account-profiles.md](docs/account-profiles.md#which-1password-account-and-vault).

**1Password prompts on every single `aws-vault`/`op-login` call** — expected;
each is a fresh process with its own fresh authorization, and there's no
1Password setting to suppress this for third-party integrations. So
`op-login`/`aws-login` batch what they can into one prompt, and cache the
result for `credential_cache_hours` (default 4h) so new shells reuse it with
no prompt at all — see `docs/setup-sequence.md` items 17-18 ("aws-vault",
"Env vars from 1Password").

**`invalid secret reference` from `op read` or `ssh-login`**
— `op://vault/item/field` references only allow letters, digits, spaces and
`- _ .` in names, and there's no escape syntax: an item titled `Foo (SSH)`
can't be referenced by name. Either rename the item in 1Password, or use its
ID in place of the title — find it with:
```bash
op item list --vault Private --categories "SSH Key"   # ID column; op.exe on WSL
op item get "Foo (SSH)" --vault Private --fields id   # or by exact title
```
then `op://Private/<id>/public key`. Applies to `ssh-keys.txt` and
`op-env-vars.txt`; Git signing keys are selected from the SSH agent by
fingerprint and do not use an `op://` public-key reference.

**1Password SSH approval prompts (WSL)** — WSL Git uses Windows' signed
`ssh.exe` to reach 1Password's agent directly. 1Password may remember approval
for its configured window, but can still ask again for another application,
key or WSL session, or when locked; it should not need approval for every
command. `ssh-login` is an optional fallback for tools that require Linux
OpenSSH: it copies the selected key into the local agent's memory for
`credential_cache_hours` and explicitly switches this shell to that cache.
Use `ssh-logout` to clear it and return to direct 1Password access. See
`docs/setup-sequence.md` item 15.

WSL's PATH-based `ssh` uses Windows OpenSSH. Small `rsync` transfers work over
it, but large ones can be corrupted, so the `*-dev-copy-qe-*` commands require
`ssh-login`. The Linux `/usr/bin/scp` and `/usr/bin/sftp` call `/usr/bin/ssh`
directly, so they cannot reach 1Password in the default mode; use `rsync` or
run `ssh-login` first. The jump-server command keeps database tunnels inside
WSL by requiring `ssh-login` and using Linux SSH with that local agent. If the
database client runs on Windows, opt in to Windows-side forwarding with
`DOTFILES_JUMP_USE_WINDOWS_SSH=1`; those forwards bind on Windows and are not
reachable through WSL loopback on this setup. The Windows SSH wrapper reports
that limitation once per command even when multiple `-L` forwards are given.

**PowerShell says "running scripts is disabled on this system"** — the
profile that adds the starship prompt is blocked by the default execution
policy; fix once per PowerShell binary:
```powershell
Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser
```

**Cloning repos fails with `Permission denied (publickey)` or a missing key** — check that the 1Password SSH
agent is reachable. The manual step that can't be
scripted: 1Password desktop → Settings → Developer → **"Use the SSH Agent"**.
Switch it on, then re-run `chezmoi apply -v` — a script that failed isn't
recorded as having completed, so chezmoi retries it without needing to clear
script state. On WSL check what the agent is actually offering with (the
Windows binary — there is no Linux-side socket any more):
```bash
ssh-add.exe -l
```
(Plain `ssh-add -l` only reflects the local `ssh-login` agent.)
For GitHub, check that the key fingerprint matches
`.chezmoidata/dotfiles.yaml`; the wrapper rejects a missing, duplicated or
changed key instead of trying another identity.

**`ssh-add.exe -l` says "error fetching identities", or lists nothing, even
with "Use the SSH Agent" on (WSL)** — the Windows `ssh-agent` service is
probably holding the `\\.\pipe\openssh-ssh-agent` pipe instead of 1Password.
Check from WSL:
```bash
powershell.exe -NoProfile -Command "Get-Service ssh-agent | Format-List Name,Status,StartType"
```
You want `Status : Stopped` and `StartType : Disabled` (the Windows default).
If it's running, or set to Automatic/Manual, switch it off from an
**Administrator** PowerShell on Windows (this can't be done from a normal
WSL shell):
```powershell
Stop-Service ssh-agent
Set-Service ssh-agent -StartupType Disabled
```
(or `services.msc` → "OpenSSH Authentication Agent" → Startup type:
Disabled → Stop). Then toggle 1Password → Settings → Developer → "Use the SSH
Agent" off and on so it re-creates the pipe, and retry `ssh-add.exe -l`.

**`~/.local/bin/npiperelay.exe: Invalid argument`, or Windows reports Code
Integrity event 3077 (Event Viewer → Applications and Services Logs →
Microsoft → Windows → CodeIntegrity → Operational)** — that was the old
socat/npiperelay SSH agent relay. `npiperelay.exe` is unsigned, and Windows
**Smart App Control** (or an App Control/WDAC policy) refuses to run unsigned
binaries; Defender exclusions don't apply to it. The relay has been removed:
SSH now goes through the local `ssh-login` agent or Microsoft's signed
`ssh.exe`/`ssh-keygen.exe`. `chezmoi apply` cleans up the old unit and binary
(`run_onchange_0020-remove-ssh-agent-relay.sh.tmpl`). Check the Smart App
Control state with:
```bash
powershell.exe -NoProfile -Command "(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy').VerifiedAndReputablePolicyState"
```
(`1` = enforcing, `2` = evaluation, `0` = off). Turning Smart App Control off
is permanent without a Windows reset, so prefer keeping it on.

**`.../aws-vault.exe: Invalid argument` (or `op.exe: Invalid argument`) from
`login-all`/`aws-login`, and a re-run works** — a transient WSL interop
failure to start the Windows process. The `aws-vault`/`op` wrappers now probe
and retry the launch first, printing `started after N attempts` when that
saved a run. If it fails every time (`failed to start 4 times`), check
`echo $WSL_DISTRO_NAME` matches `wsl.exe --list` (a wrong value reproduces
exactly this error), then run `wsl.exe --shutdown` from Windows and reopen
the terminal. A persistent failure with Code Integrity event 3077 is Smart App
Control instead (see above).

**An IDE's own git integration (IntelliJ, VS Code, etc.) gets `Permission
denied (publickey)` on a WSL project even though `git pull`/`git push` work
fine from a terminal** — the IDE invokes `git` via `wsl.exe -d <distro> -e
git ...` directly, which execs straight into the target command rather than
going through a login shell, so it skips PAM entirely — confirmed by
`wsl.exe -e printenv SSH_AUTH_SOCK` coming back empty even with it set in
`/etc/environment`. Neither `~/.zshrc`'s export nor `/etc/environment` ever
reaches that git process. The fix is `core.sshCommand` in
`dot_gitconfig.tmpl`, pointing at `~/.local/bin/git-ssh-with-agent`
(`dot_local/bin/executable_git-ssh-with-agent.tmpl`) — a wrapper that picks
the agent itself (reusing `.chezmoitemplates/ssh-agent-sock.sh.tmpl`): Windows'
`ssh.exe` by default, or the local agent only if explicitly selected. Verify with the same
direct-`wsl.exe` invocation IntelliJ uses:
```bash
wsl.exe -d <distro> --cd <project-dir> -e git fetch origin --prune
```
If that still fails, confirm the wrapper is actually wired up:
```bash
git config --get core.sshCommand
ls -l ~/.local/bin/git-ssh-with-agent
```
and re-run `chezmoi apply -v` if either is missing/stale.

**IntelliJ fails a commit with `Couldn't get agent socket? / fatal: failed
to write commit object`, even though `fetch`/`push` work fine** — commit
signing (`gpg.format = ssh`) runs `ssh-keygen -Y sign`, a separate code path
from `core.sshCommand` that reads `SSH_AUTH_SOCK` straight from the process
environment. It hits the exact same `wsl.exe -e` bypasses-PAM gap as the
transport fix above, just at the signing step instead. Fixed the same way:
`gpg.ssh.program` in `dot_gitconfig.tmpl` points at
`~/.local/bin/git-ssh-sign-with-agent`
(`dot_local/bin/executable_git-ssh-sign-with-agent.tmpl`), which selects
1Password and Windows `ssh-keygen.exe` on WSL. Verify:
```bash
wsl.exe -d <distro> --cd <project-dir> -e git commit --allow-empty -m "test"
git config --get gpg.ssh.program
ls -l ~/.local/bin/git-ssh-sign-with-agent
```

**Using JRebel from an IntelliJ WSL run target** — IntelliJ's WSL JVM launch
execs `java` straight via `wsl.exe -e`, the same PAM-bypassing path as its
git integration above (confirmed empirically: `wsl.exe -d <distro> -e
printenv JAVA_TOOL_OPTIONS` comes back empty even with a shell export or an
`/etc/environment` entry in place), so nothing chezmoi manages —
`JREBEL_HOME`, or any other shell/`/etc/environment` export — ever reaches
it. Unlike git (`core.sshCommand`/`gpg.ssh.program`), there's no config point
to redirect through a wrapper: IntelliJ resolves the JDK to an absolute path
(typically through SDKMAN's `candidates/java/current/bin/java` symlink
chain) and execs that directly, so a wrapper would mean physically replacing
the resolved `java` binary itself, which `sdk install`/`sdk upgrade` would
silently overwrite or bypass — not worth the fragility for one IDE's launch
path. Set `JAVA_TOOL_OPTIONS` directly on the Run/Debug Configuration (or the
WSL run target) instead — IntelliJ injects environment variables into the
process it spawns directly, regardless of `wsl.exe -e` bypassing PAM. Example
(from a real working setup):
```
JAVA_TOOL_OPTIONS=-agentpath:/home/<user>/.local/share/jrebel/lib/libjrebel64.so -Drebel.projectpath.<project-id>.<module-name>=/home/<user>/projects/<project> -Drebel.license.email='you@example.com' -Drebel.license.url='https://licenses.zeroturnaround.com/<your-license-id>'
```
- `-agentpath:...` — path to the installed `.so`; `$JREBEL_HOME` (exported by
  `dot_zshrc.tmpl` as `~/.local/share/jrebel`) has to be written out in full
  here since IntelliJ's field doesn't expand shell variables. Confirm the
  actual path first: `ls $JREBEL_HOME/lib/libjrebel64.so`. If it's still
  nested one level deeper, at `$JREBEL_HOME/jrebel/lib/...`, that's a leftover
  from before `update-jrebel` started clearing `$JREBEL_HOME` on every
  refresh (see `.chezmoitemplates/jrebel-install.sh.tmpl`) — running
  `update-jrebel` once more cleans it up and moves the `.so` to
  `$JREBEL_HOME/lib/...`, so update the IntelliJ run config's `-agentpath` to
  match afterward.
- `-Drebel.projectpath.<project-id>.<module-name>=<path>` — project-specific:
  `<project-id>` is generated by JRebel per project, `<module-name>` matches
  the module name, `<path>` is the project's root inside WSL.
- `-Drebel.license.email` / `-Drebel.license.url` — user-specific, from your
  own JRebel license — never commit real values for these anywhere.

None of this can be templated by chezmoi (it's IDE-config, not a dotfile, and
two of the four values are inherently per-person/per-project), so it's set
by hand once per Run Configuration. The official JRebel IntelliJ plugin is
an alternative to hand-rolling `-D` flags like this — it manages the
equivalent settings through its own IDE UI instead.

**Docker image pulls were skipped** — Docker Desktop isn't installed/running,
or (WSL) its WSL2 integration isn't enabled. Install/start it, then re-run
`chezmoi apply`.

**ECR images specifically were skipped** — no AWS session was active when
`chezmoi apply` ran. Run `aws-login <profile>` first, then re-apply.

**`~/.aws/config` lost content you'd set up by hand** — chezmoi fully owns
and overwrites this file; anything not captured in `dot_aws/config.tmpl` is
wiped on apply. See `docs/setup-sequence.md` item 19, "AWS default region",
for how to fold existing content back in.

**A new alias/function/`PATH` entry "isn't there"** even after `chezmoi
apply -v` and `exec zsh` — two different causes, check in this order:
1. An already-running shell keeps the environment it started with; a plain
   `exec zsh` in that *same* shell should already cover this, but if you
   instead opened a brand-new terminal expecting it to pick up an edit made
   seconds ago, see #2.
2. The source dir (`~/.local/share/chezmoi`) is stale — `chezmoi apply`
   only renders whatever's already checked out there, it does not pull from
   GitHub first (see "Common commands" above). Check what commit it's
   actually on and whether that's really the one you expect:
   ```bash
   git -C ~/.local/share/chezmoi log --oneline -1
   ```
   then either `chezmoi update` (pulls + applies in one step) or, if
   `~/.local/share/chezmoi` is a symlink to a local working copy (see
   "Testing against a local, not-yet-pushed copy" below), edit that copy
   directly — there's nothing to pull.

**WSL disk usage keeps growing** — see "WSL2 disk space management" below.

For anything not covered here, [`docs/setup-sequence.md`](docs/setup-sequence.md)
has the full rationale for every step, including edge cases and the exact
error messages you might hit.

## Development / testing this repo

### SSH routing checks

Run `bash tests/test-git-routing.sh`, `bash tests/test-wsl-ssh.sh`,
`bash tests/test-wsl-exe-wrappers.sh`,
`bash tests/test-clean-shells.sh`, `bash tests/test-ai-clis.sh`,
`bash tests/test-account-profiles.sh` (macOS only, about a minute),
`bash tests/test-windows-git.sh`, `bash tests/test-tmp-cleanup.sh` (Linux only), and
`bash tests/test-windows-tools.sh` (native Windows install scripts, run with
`-DryRun` so nothing is installed) with
`chezmoi`, Git, OpenSSH and zsh
installed. They use throwaway keys and isolated temporary repositories, not
real remotes; the Windows Git test also exercises native PowerShell when it is
available. The clean-shell check uses copied startup files to avoid
changing the real home directory. On WSL, `python3 -B
tests/test-windows-ssh-interop.py` additionally requires `paramiko` and
`rsync`; it reports a failure if Windows local forwards are not reachable
from WSL loopback, while separately checking Windows and Linux forwarding.

### Testing against a local, not-yet-pushed copy

Before this repo has a GitHub remote, or while iterating on a script, point
chezmoi at the working copy directly instead of a URL. From WSL, if the repo
lives on the Windows side (e.g. `C:\...\dotfiles`), it's reachable at
`/mnt/c/...`:

```bash
mkdir -p ~/.local/share
ln -s "/mnt/c/Andrew/Gravytrain/projects/dotfiles" ~/.local/share/chezmoi
chezmoi diff     # renders every template, shows what would change, runs no scripts
chezmoi apply -v # applies for real, prints each script's output
```

The symlink is what makes plain `chezmoi diff`/`chezmoi apply` work with no
extra flags afterwards — chezmoi always reads from `~/.local/share/chezmoi`
by default, and `chezmoi init --source=...` alone only affects that one
invocation, it isn't remembered.

Notes for iterating this way:
- `run_once_*` scripts only ever run once per machine (chezmoi tracks this in
  its own state, not in the repo). To force one to re-run after editing it,
  either change its content or wipe the tracked history:
  `chezmoi state delete-bucket --bucket=scriptState`.
- `run_onchange_*` scripts re-run automatically whenever their manifest
  changes, no extra step needed.
- Once you're happy with the result, push the repo to
  `gravytrain-willisa/dotfiles` on GitHub, then re-init from there into a
  path inside WSL's native filesystem (e.g. `~/dev/dotfiles`) for day-to-day
  use — see the note on `/mnt/c/` below.

### Testing a pushed branch before merging to main

Once a branch is pushed to GitHub, point `chezmoi init` at it directly with
`--branch` instead of waiting for it to merge to `main`:

```bash
chezmoi init --branch my-branch gravytrain-willisa/dotfiles
chezmoi diff     # renders every template, shows what would change, runs no scripts
chezmoi apply -v # applies for real, prints each script's output
```

Always inspect `chezmoi diff` before `chezmoi apply -v` here — branch testing
still targets your real home directory and runs real scripts, exactly like
testing against `main` would.

`--branch` only takes effect on that `init` — it isn't remembered for later
`chezmoi update` runs the way the source-dir symlink is for the local-copy
case above, so switching back once the branch merges means either `cd`-ing
into `~/.local/share/chezmoi` and `git checkout main` directly (the source
dir is just a normal git checkout under the hood), or re-running `chezmoi
init --branch main gravytrain-willisa/dotfiles` for a clean re-clone.

If chezmoi is already initialized against this repo on the machine (i.e.
`~/.local/share/chezmoi` already exists, either as a real clone from
first-time use or as the symlink from the local-copy case above), re-running
`chezmoi init --branch` won't switch it — `git checkout my-branch` in the
source dir directly instead.

## Repo layout

```
Documentation (repo-only: README.md, CLAUDE.md, AGENTS.md, docs/, scripts/ and tests/
are kept out of $HOME by .chezmoiignore)
  docs/account-profiles.md                account profiles: settings, sign-ins, moving a machine
  docs/setup-sequence.md                 ordered setup rationale and details
  docs/windows-git-testing.md             native Windows Git setup and test guide
  scripts/move-project-folders.sh         one-off, by hand: name a project folder after its profile

Shared config / data
  .chezmoidata/dotfiles.yaml              shared data/config (see "How to customize")
  .chezmoitemplates/brew-shellenv.sh.tmpl shared brew-PATH snippet
  .chezmoitemplates/ssh-agent-sock.sh.tmpl shared SSH-agent selection snippet (local agent / ssh.exe / macOS 1Password)
  .chezmoitemplates/sudo-timeout-backstop.sh.tmpl shared sudo-cleanup-backstop snippet
  .chezmoitemplates/jrebel-install.sh.tmpl shared JRebel agent download/extract snippet
  .chezmoitemplates/git-signing-key.sh.tmpl shared git signing public-key fetch snippet
  .chezmoitemplates/validate-profiles.tmpl stops the apply on a mistake in `profiles`
  .chezmoitemplates/profile-manifests.tmpl every profile's copy of a manifest, for hashing
  .chezmoitemplates/profile-folders.sh.tmpl makes and checks the profiles' project folders
  .chezmoitemplates/real-program.sh.tmpl  lets a wrapper find its profile and the program it wraps
  .chezmoitemplates/windows-provision.ps1.tmpl shared helpers for the native Windows install scripts

Package manifests (editable, additive-only — see "How to customize")
  dot_config/dotfiles/brew-packages.txt
  dot_config/dotfiles/sdkman-packages.txt
  dot_config/dotfiles/nvm-versions.txt
  dot_config/dotfiles/node-globals.txt
  dot_config/dotfiles/pyenv-versions.txt
  dot_config/dotfiles/pip-packages.txt
  dot_config/dotfiles/docker-images.txt
  dot_config/dotfiles/git-repos.txt       (git-repos-<profile>.txt: another account profile's)
  dot_config/dotfiles/beanstalk-github-migrations.txt
  dot_config/dotfiles/op-env-vars.txt     (op-env-vars-<profile>.txt: another account profile's)
  dot_config/dotfiles/ssh-keys.txt

Shell/profile templates -> target files
  dot_zshrc.tmpl                        -> ~/.zshrc (interactive zsh only)
  dot_zshenv                            -> ~/.zshenv (every zsh) -> sources env.sh
  dot_config/dotfiles/env.sh.tmpl       -> ~/.config/dotfiles/env.sh (PATH, tool env, login-cache loads; shared by zsh and bash)
  dot_bash_env / dot_bash_profile       -> ~/.bash_env (non-interactive bash via BASH_ENV) / ~/.bash_profile (login bash)
  dot_zprofile                          -> ~/.zprofile (macOS only; re-applies env.sh after path_helper)
  dot_local/bin/executable_op.tmpl, _aws-vault.tmpl, _dotfiles-env-status.tmpl -> ~/.local/bin/ (op/aws-vault wrap the Windows .exe, WSL only)
  dot_local/bin/executable_gh.tmpl, _opencode.tmpl, _agy.tmpl -> ~/.local/bin/ (run the real one with the account profile's sign-ins)
  dot_local/bin/executable_t3-profile.tmpl -> ~/.local/bin/t3-profile (an account profile's own T3 Code environment)
  dot_gitconfig.tmpl                    -> ~/.gitconfig
  dot_config/git/windows-refresh.ps1.tmpl -> ~/.config/git/windows-refresh.ps1 (native Windows mode)
  dot_config/dotfiles/update-all.ps1.tmpl -> ~/.config/dotfiles/update-all.ps1 (native Windows update-all)
  dot_local/bin/update-all.cmd          -> ~/.local/bin/update-all.cmd (native Windows; launches update-all.ps1)
  dot_local/bin/codex.cmd               -> ~/.local/bin/codex.cmd (native Windows; runs winget's Codex CLI)
  dot_config/starship.toml              -> ~/.config/starship.toml (prompt: the account profile, then starship's default)
  dot_aws/config.tmpl                   -> ~/.aws/config
  private_dot_ssh/config.tmpl           -> ~/.ssh/config (dir mode 0700)

Utility scripts -> target files
  dot_local/bin/executable_connect-to-aws-jump-server.sh.tmpl
    -> ~/.local/bin/connect-to-aws-jump-server.sh
  dot_local/bin/executable_git-ssh-with-agent.tmpl
    -> ~/.local/bin/git-ssh-with-agent (used via dot_gitconfig.tmpl's core.sshCommand)
  dot_local/bin/executable_git-ssh-sign-with-agent.tmpl
    -> ~/.local/bin/git-ssh-sign-with-agent (commit signing)
  dot_local/bin/executable_ssh.tmpl      -> ~/.local/bin/ssh (WSL only)
  dot_local/bin/executable_link-major-versions -> ~/.local/bin/link-major-versions

Install scripts, in execution order (see docs/setup-sequence.md)
  run_once_before_0000-configure-sudo-timeout.sh.tmpl  (runs first)
  run_once_before_0001-install-zsh.sh.tmpl
  run_once_before_0002-install-oh-my-zsh.sh.tmpl
  run_once_before_0003-install-homebrew.sh.tmpl
  run_onchange_0004-brew-packages.sh.tmpl
  run_once_0005-install-sdkman.sh.tmpl
  run_onchange_0006-sdkman-packages.sh.tmpl
  run_once_0007-install-nvm.sh.tmpl
  run_onchange_0008-nvm-versions.sh.tmpl
  run_onchange_0009-node-globals.sh.tmpl
  run_once_0010-install-pyenv.sh.tmpl
  run_onchange_0011-pyenv-versions.sh.tmpl
  run_onchange_0012-pip-packages.sh.tmpl
  run_onchange_0013-docker-images.sh.tmpl
  run_once_0015-install-aws-vault.sh.tmpl
  run_once_after_0016-handoff-shell-to-brew.sh.tmpl
  run_once_after_0017-handoff-chezmoi-to-brew.sh.tmpl
  run_onchange_0018-clone-git-repos.sh.tmpl
  run_once_0019-configure-powershell-profile.sh.tmpl
  run_onchange_0020-remove-ssh-agent-relay.sh.tmpl      (WSL only; retires the old relay)
  run_once_0021-install-junie-linux.sh.tmpl             (Linux only)
  run_once_after_0022-remove-sudo-timeout.sh.tmpl       (Linux only, runs last)
  run_onchange_0023-configure-tmp-cleanup-timer.sh.tmpl (WSL only: /tmp on disk, its cleanup and the full-/tmp guard)
  run_once_0024-install-jrebel-agent.sh.tmpl            (WSL only)
  run_onchange_0025-fetch-git-signing-key.sh.tmpl       (needs 1Password CLI; warns, doesn't fail, if unavailable)
  run_after_0026-link-major-versions.sh.tmpl            (every apply: node/python/java major-version symlinks)
  run_after_0027-windows-git.ps1.tmpl                   (Windows only: refresh native Git identities and public keys)
  run_onchange_after_0028-windows-cli-tools.ps1.tmpl    (Windows only: AWS/1Password CLIs, nvm-windows + AI CLIs via winget)
  run_onchange_after_0029-windows-node.ps1.tmpl         (Windows only: nvm-windows versions + npm globals)
  run_onchange_after_0030-windows-python.ps1.tmpl       (Windows only: pyenv-win, Python versions + pip packages)
  run_onchange_after_0031-desktop-apps.sh.tmpl          (macOS: casks; WSL: winget; desktop_apps)
  run_onchange_after_0032-windows-desktop-apps.ps1.tmpl (Windows only: desktop_apps + the WSL distro via winget/wsl)
  run_once_0033-install-t3-code-linux.sh.tmpl           (Linux only: T3 Code's `t3` command)
  run_once_after_0034-remove-npm-ai-clis.sh.tmpl        (one-time: npm copies of claude/codex, once brew's run)
  run_once_after_0035-windows-remove-npm-ai-clis.ps1.tmpl (Windows only: the same, once winget's run)
  run_after_0036-account-profiles.sh.tmpl               (every apply: account profiles' folders, outdated saved logins, T3 Code launchd agents)
  run_onchange_after_0037-windows-wslconfig.ps1.tmpl    (Windows only: WSL memory/swap in .wslconfig)
```

## WSL2 disk space management (Windows side, manual)

WSL2 stores each distro as a virtual disk (`ext4.vhdx`) that grows as you
write data but does **not** automatically shrink when files are deleted —
freed space becomes free space *inside* the VHDX, invisible to Windows, so
left unmanaged it just keeps expanding. Apart from `.wslconfig`, none of this is chezmoi-managed —
it's all on the Windows side, outside anything WSL/macOS dotfiles can reach
— but it's easy to forget the specifics between machines, so it's
documented here rather than only in the cross-platform dev setup doc this
repo is built from.

These commands act on your default WSL distribution. The first line asks it
for its name (use `wsl --list --verbose` and set `$distro` by hand for a
different one); run it again in any new PowerShell window before the others.

```powershell
$distro = (wsl.exe -e sh -c 'echo $WSL_DISTRO_NAME' | Out-String).Trim(); $distro
```

**Enable sparse VHDX (Windows 11 22H2+, one-time per distro):**
```powershell
wsl --manage $distro --set-sparse true
```
If your WSL version requires it, rerun with `--allow-unsafe` appended.
Sparse-VHDX support and flags vary by WSL version, so check `wsl --help` if
either form is rejected — older WSL builds don't have this command at all.
Reclaims space automatically as files are deleted going forward. It does
**not** retroactively shrink a disk that's already bloated — for that,
compact it manually. The VHDX's location depends on how the distro was
installed (Store distros under `%LOCALAPPDATA%\Packages\...\LocalState`,
newer ones under `%LOCALAPPDATA%\wsl\{GUID}`), so look it up in WSL's own
registry entry for the distro rather than guessing. `diskpart` needs an
**Administrator** PowerShell (same Windows account, since the lookup reads
your user's registry):
```powershell
$vhdx = Get-ChildItem HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss | ForEach-Object { Get-ItemProperty $_.PSPath } | Where-Object DistributionName -eq $distro | ForEach-Object { Join-Path ($_.BasePath -replace '^\\\\\?\\', '') $_.VhdFileName }; $vhdx
wsl --shutdown
"select vdisk file=`"$vhdx`"`r`ncompact vdisk" | Set-Content -Encoding Ascii "$env:TEMP\compact-wsl.txt"
diskpart /s "$env:TEMP\compact-wsl.txt"
```

**Docker Desktop has its own, separate VHDX** (the `docker-desktop`
distribution with the WSL2 backend; `docker-desktop-data` on older Docker Desktop
versions — `wsl --list --verbose` shows which you have) that grows independently from images/containers/
build cache — manage it the same way (again, add `--allow-unsafe` only if
your WSL version requires it):
```powershell
wsl --manage docker-desktop --set-sparse true   # or docker-desktop-data on older Docker Desktop
```
Docker-level pruning is often the actual source of growth here, more so
than the VHDX setting itself:
```bash
docker system prune -a --volumes
```

**Memory and swap** in `%UserProfile%\.wslconfig` come from `wsl` in
[`.chezmoidata/dotfiles.yaml`](.chezmoidata/dotfiles.yaml) (native Windows
mode, step 6). Don't lower them to save disk space: WSL freezes when both run
out.

**Ongoing hygiene:**
- Repos already live in the Linux filesystem, not `/mnt/c/` (see "Notes"
  below) — so `node_modules`, Gradle/Maven caches, and build artifacts live
  inside the VHDX and are worth pruning periodically (`pnpm store prune`,
  `./gradlew clean`, `mvn clean`).
- SDKMAN/nvm caches (`~/.sdkman/candidates`, `~/.nvm/versions`) accumulate
  old JDK/Node versions — `sdk uninstall java <old-version>`, `nvm
  uninstall <old-version>`.
- `update-all` already runs `apt clean`/`brew cleanup` as part of its
  normal cycle.
- Always run `wsl --shutdown` before compacting — the VHDX can't be resized
  while the VM is running.

**Monthly maintenance, roughly:**
```bash
# Inside WSL, before shutting down
docker system prune -a --volumes -f
pnpm store prune
```
```powershell
# Then from Windows
wsl --shutdown
diskpart
# select vdisk file="..." ; compact vdisk
```
With sparse mode enabled, this becomes mostly self-maintaining rather than
a manual chore — worth still doing occasionally, since compaction isn't
automatic/instant even with sparse mode on.

## Notes

- The full dev environment is intended for WSL2 (Ubuntu) on Windows or macOS;
  native Windows support is limited to Git, the AWS/1Password and AI CLIs, Node and
  Python — see the cross-platform dev setup reference
  doc this was built from for the full rationale. That includes not living
  under `/mnt/c/...` long-term (slow `node_modules` installs, sluggish `git
  status`, Docker bind-mount weirdness) — the symlink trick above is a
  deliberate, temporary exception for testing before the repo has a home in
  WSL's native filesystem.
- Pin per-project tool versions with `.sdkmanrc`, `.nvmrc`, and
  `.python-version` inside each project repo — the manifests here are only
  for genuinely global, always-want-it tools. SDKMAN's `sdkman_auto_env` is
  enabled (see `docs/setup-sequence.md` item 6), so `cd`-ing into a directory
  with a `.sdkmanrc` automatically runs `sdk use` for you — no need to run it
  by hand.
- Git transport routes configured personal owners automatically; commit
  identity and signing remain global unless overridden per repository.

## Maintenance notes for agents

[CLAUDE.md](CLAUDE.md) (also linked from [AGENTS.md](AGENTS.md)) has the
full set of repo-editing conventions — naming scheme, manifest/script
pairing, template gotchas, and exactly what needs to stay in sync when you
change something. In short:

- Prefer editing a manifest under `dot_config/dotfiles/` or
  `.chezmoidata/dotfiles.yaml` over hardcoding a value in a script.
- Keep `dot_zshrc.tmpl`'s `help` output, this README's tables above, and
  `docs/setup-sequence.md`'s numbered walkthrough in sync whenever you add,
  remove, or rename a function, alias, manifest, or script.
- Manifests are additive-only by design — don't add uninstall behavior
  unless explicitly asked.
- Don't assume a WSL-exported env var is visible to a Windows-native binary.
- Don't script manual security/GUI choices (1Password settings, PowerShell
  execution policy, Windows Terminal profile) — these are genuinely manual,
  not automatable; see the checklist above for why.
