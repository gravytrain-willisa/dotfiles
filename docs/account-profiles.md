# Account profiles

Gravytrain's accounts are the default everywhere this repo is used. Any number of
other profiles (`personal`, a client) exist beside it on the same OS user, each with
its own AI, GitHub, 1Password and AWS logins, project folder and clone list, and if
wanted its own T3 Code environment in the same T3 window. The folder you work in
selects the profile, so mix-ups are prevented without thinking about it.

It prevents accidents; it is not a wall against a hostile process of the same user.
Native Windows (PowerShell) has no switching: it is Gravytrain only.

## The list

`profiles` in [`.chezmoidata/dotfiles.yaml`](../.chezmoidata/dotfiles.yaml):

```yaml
profiles:
  default: gravytrain
  list:
    gravytrain:
      aws_profile: gravytrain
      op_account_id: ...   # the work 1Password account
      op_vault_id: ...     # its Employee vault
    personal:
      git_owner: nemiseph
      t3_port: 3783
      t3_tailscale_port: 8443
      op_account_id: ...   # the personal 1Password account
      op_vault_id: ...     # its Personal Dev vault
    # acme: {}      a client: one line, `chezmoi apply`, sign in
```

| | Default profile (`gravytrain`) | Every other profile `<name>` |
|---|---|---|
| Used in | every folder not in the next column | `~/projects-<name>`, `~/.account-profiles/<name>`, and everything inside its T3 Code environment |
| Claude, Codex, Antigravity, OpenCode, `gh` | the tools' normal folders | `~/.account-profiles/<name>/...` |
| Repositories | `~/projects`, a link to `~/projects-gravytrain` | `~/projects-<name>` |
| Clone list | `git-repos.txt` | `git-repos-<name>.txt` |
| 1Password variables (`op-login`) | `op-env-vars.txt` | `op-env-vars-<name>.txt` |
| Saved logins in `~/.cache` | `op-env-cache-gravytrain.<stamp>`, `aws-login-cache-...` | the same with `<name>.<stamp>` |

Settings of a profile, all optional:

| Setting | Meaning |
|---|---|
| `aws_profile` | The aws-vault profile that `login-all` signs in to. Refused in every other profile |
| `git_owner` | Git identity in its folder when no remote belongs to a configured owner; one of `git.ssh_accounts` |
| `t3_port` | Gives it its own T3 Code environment on this local port |
| `t3_tailscale_port` | The HTTPS port `t3-profile <profile> pair --tailscale` shares it on. Needs a `t3_port` |
| `op_account_id`, `op_vault_id` | Its 1Password account, and the vault aws-vault keeps its AWS keys in; both or neither. Without them it uses the default profile's |

A mistake in the list stops `chezmoi apply`.

Two profiles never share a saved login. The stamp in its file name is a fingerprint of
the profile's accounts: its `op-env-vars` list, its 1Password account, the CodeArtifact
settings and which profile owns which AWS login. When one of those changes, the old
login isn't found any more, the apply deletes it, and that profile needs `login-all`
once. A new `t3_port`, `t3_tailscale_port` or `git_owner`, another profile's list, or any other update of
the dotfiles changes nothing.

## How a shell chooses

In this order:

1. **Pinned**: `DOTFILES_PROFILE_PIN`, set only by `t3-profile`. Everything inside a
   profile's T3 Code environment has that profile, terminals included, whatever the folder.
1. **The shell it was started from.** An agent's shells keep its account wherever they
   `cd`. A terminal (interactive, on a tty) skips this and starts afresh.
1. **The folder**, otherwise the default. An open zsh terminal switches when a `cd`
   crosses over, and says so. Interactive bash doesn't.

When the profile differs from the one whose variables were inherited
(`DOTFILES_PROFILE_APPLIED`), or its accounts have changed since, everything of the old
one is dropped first: folders, tokens, AWS keys, every `*_API_KEY`, and what direnv
loaded. When they are equal nothing is dropped, so `GITHUB_TOKEN=... ./release.sh`
works inside any profile. A saved login still wins over an inherited value of the same
name (`GH_TOKEN`), so programs that run for days get renewed logins in their shells.

The default profile is only passed on by terminals, because desktop apps copy a login
shell's variables when they start; their shells then go by folder.
`DOTFILES_PROFILE_APPLIED` is always passed on, so that an app started before a change
of accounts can't hand old logins to new shells.

`gh`, `opencode` and `agy` are small wrappers in `~/.local/bin`, so agents and scripts get the
right account too:

- `opencode` gets a private server in other profiles; otherwise it would join the
  shared one, with that one's sign-ins.
- `agy` gets its own folder in other profiles (`--gemini_dir`); otherwise every profile
  would use the sign-in and conversations in `~/.gemini`. What T3 Code starts keeps the
  folder that T3 Code gives it.
  A sign-in from before this wrapper is still in `~/.gemini`: remove it with
  `AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1 agy logout` in `~`, then sign in again in each
  profile that uses `agy`.
- `gh` refuses, in every profile, until there is a sign-in or token for its host
  (`GH_HOST`, normally github.com). Without one the real `gh` takes the last token in
  the system keychain, whoever's it is. Other profiles keep their token in their own
  folder, readable only by you, like the saved logins. Git and `gh` extensions go
  through the wrapper too.
- `aws` falls back to the `[default]` keys in `~/.aws/credentials` only in Gravytrain.
  Elsewhere it finds nothing without a login.

The prompt starts with the profile (`👤 gravytrain ~/projects ...`), and
`dotfiles-env-status` shows it with its logins.

## T3 Code

T3 Code can connect one app window to several environments, each a server with its own
data, projects, threads, settings and provider sign-ins. The app's own one is
Gravytrain's. A profile with a `t3_port` gets a second one on this machine:

| Command | |
|---|---|
| `t3-profile <profile>` | Runs it with that profile's accounts, on 127.0.0.1 only |
| `t3-profile <profile> pair` | Prints a one-time link that adds it to the app, under Settings. Other options of `t3 pair`, such as `--ttl 1h`, work too |
| `t3-profile <profile> pair --tailscale` | Shares it with your other Tailscale devices, and prints a one-time link for one of them |
| `t3-profile <profile> restart` | macOS: restarts it, for example after a T3 Code update. On WSL it says how to do that by hand |

On macOS launchd starts it at login and keeps it running
([`run_after_0036`](../run_after_0036-account-profiles.sh.tmpl) writes the agent; the
errors are in `~/.account-profiles/<profile>/t3/launchd.log`). On WSL run it by hand.

### From another device

Turn on MagicDNS and HTTPS once for the whole tailnet, in the
[Tailscale DNS settings](https://login.tailscale.com/admin/dns). Then, with Tailscale
connected on both devices, run `t3-profile personal pair --tailscale` and open the link
on the other device within 5 minutes. Each new device needs its own link.

It is shared on the profile's `t3_tailscale_port`, because 443 is for the T3 Code app's
own environment. Only devices in the tailnet can reach it. Tailscale keeps sharing it
after a restart, also when the setting is changed or removed, so stop it by hand:
`tailscale serve --https=8443 off`. `tailscale serve reset` stops the app's too.
`chezmoi apply` never shares anything.

### Which one to use

In the Gravytrain environment an agent working in a personal project keeps the
Gravytrain AI account, while its shells use the personal `gh`. Use the Personal
environment for those projects.

## API keys or sign-in links?

Sign in for the AI subscriptions, and use 1Password for the rest. API keys don't use
the Claude or ChatGPT subscription: they are billed per use, and an `ANTHROPIC_API_KEY`
in the environment even takes over from the subscription. Signing in is once per
profile and machine, not daily.

| Account | Per profile | Key or token in 1Password instead? |
|---|---|---|
| Claude | `claude auth login` | Possible: `claude setup-token` makes a one-year token for the subscription, for `CLAUDE_CODE_OAUTH_TOKEN`. No Remote Control or claude.ai connectors with it |
| Codex | `codex login` (`--device-auth` without a browser) | An API key, at API prices and without some features |
| Antigravity | `agy login` (`--no-browser` prints the link) | None found |
| GitHub `gh` | `gh auth login --git-protocol ssh --skip-ssh-key` | Yes, `GH_TOKEN`: what Gravytrain and `personal` use |
| OpenCode's providers | `opencode auth login` | Yes, e.g. `OPENROUTER_API_KEY` |
| Atlassian, Tempo, Snyk, licences | - | Yes |
| AWS | `aws-login`, through aws-vault | In 1Password already |
| Git over SSH | nothing | In 1Password already, chosen by the repository's owner |

Don't sign the same GitHub user in with `gh` in two profiles: each sign-in clears that
user's entry in the keychain. Give the second profile a `GH_TOKEN` instead.

### Which 1Password account and vault

| Profile | `op_account_id`, `op_vault_id` |
|---|---|
| Has its own 1Password account (`personal`) | That account, and a vault in it |
| A client in Gravytrain's account, only API keys | Leave them out, which means Gravytrain's; its `op-env-vars-<name>.txt` names the client's vault |
| A client in Gravytrain's account, with AWS keys | Gravytrain's account ID, and the ID of the client's vault |

Every account must be signed in to the 1Password app, on Windows for WSL. The IDs are
`account_uuid` in `op account list --format=json` and `id` in `op vault list --account
<account_uuid> --format=json`.

In the lists of other profiles don't write `op://Private/...`: several accounts can have
a vault of that name (it also finds a work account's Employee vault), so with the wrong
account it could read another item instead of failing. Name a vault that only that
account has.

SSH keys don't depend on these settings. The 1Password app has one SSH agent for all its
accounts, and Git picks the key by the repository's owner. `ssh-login` only works in the
default profile, because `ssh-keys.txt` lists its keys; another profile's shells never use
the agent it fills.

### Adding a key to a profile

1. In 1Password, use one vault per profile, for example `Personal Dev`. Create an item
   of type "API Credential", with the secret in `credential`.
2. Only if the profile's items are in another 1Password account, or it has AWS logins
   that belong in its own vault: set its `op_account_id` and `op_vault_id` first
   (`op account list`, `op vault list --account ...`).
3. Add `NAME op://<vault>/<item>/credential` to `op-env-vars-<profile>.txt`
   (`op-env-vars.txt` for Gravytrain).
4. `chezmoi apply`, open a new terminal, `cd-projects <profile>`, `login-all`. Only that
   profile's shells get it. Not a terminal inside another profile's T3 Code environment:
   that keeps its own profile in every folder.
5. Restart the programs that should see it: the T3 Code app and IDEs for Gravytrain,
   `t3-profile <profile> restart` for a profile with a `t3_port` (WSL: Ctrl-C and start
   it again).

### A client with its own AWS account

1. Add `aws_profile`, `op_account_id` and `op_vault_id` to its entry. Without the last
   two, aws-vault stores the key in Gravytrain's vault.
2. WSL only: `AWS_VAULT_BACKEND` must be `op-desktop` in the Windows variables (item 17 in
   [setup-sequence.md](setup-sequence.md)). Without it the key goes to Windows' own
   credential store.
3. `chezmoi apply`, then open a new terminal app window, not a terminal in T3 Code: inside
   another profile's environment that keeps its own profile, so the key would go to that
   one's vault. `cd-projects <profile>`, and check that `echo $DOTFILES_PROFILE` prints
   the client's profile.
4. `aws-vault add <aws_profile>`, `login-all`.
5. `aws sts get-caller-identity` must name the client's account.
6. Run `login-all` once in the other profiles too: a change of who owns which AWS login
   retires all saved ones.

## Moving an existing machine to profiles

A new machine needs none of this: the first apply makes the folders and the link.

`~/projects` can't link to a folder inside itself, so the profiles' folders are its
siblings. An apply never moves anything: a real `~/projects` stays in use, and it prints
how to change that. On a Mac whose normal folders hold **personal** AI sign-ins, the
order matters:

1. Quit T3 Code, IDEs and agents, and `cd ~` in a terminal. Get the new version without
   applying it: `chezmoi git pull`.
2. Move the folders. [`scripts/move-project-folders.sh`](../scripts/move-project-folders.sh)
   leaves a link at each old path, which Git worktrees need, and takes Claude Code's
   history and memory along, because Claude files those by a folder's real path and
   doesn't follow the link. Without `--go` it only shows what it would do:
   ```bash
   cd ~
   move=~/.local/share/chezmoi/scripts/move-project-folders.sh
   "$move" ~/projects gravytrain        # then again with --go
   "$move" ~/personal personal          # then again with --go
   ```
   History of a personal folder is copied to the Personal profile and also stays with
   the normal one, so that existing T3 Code threads continue. Claude asks once more
   whether you trust each folder. `codex resume` needs `--all` to list older sessions.
3. `chezmoi apply`, and overwrite the shell files it asks about. If it stops with an
   error, solve that before any login. Close all terminals, open a new one, `login-all`.
4. Gravytrain, in `~`:
   - `env -u GH_TOKEN gh auth status`, and `env -u GH_TOKEN gh auth logout --user <name>`
     for every personal account it lists: one left in the keychain would be used again.
     Then `env -u GH_TOKEN gh auth login --git-protocol ssh --skip-ssh-key` with the
     work account, for whenever the `GH_TOKEN` from 1Password has expired.
   - Sign out and in with the work account: `claude auth logout`, `claude auth login`;
     `codex logout`, `codex login`; `agy logout`, `agy login`. Read the account name in
     the browser before approving.
   - `opencode auth list`, `opencode auth logout` for every personal account in it, then
     `opencode auth login`. Then `opencode service stop` once, so that no server with
     the old variables is left.
   - The Claude and ChatGPT desktop apps.
   - `env -u GH_TOKEN gh api user --jq .login` must name the work user.
5. Personal, after `cd-projects personal`: `gh auth login --git-protocol ssh
   --skip-ssh-key`, `claude auth login`, `codex login`, `agy login`, `opencode auth
   login`, and `login-all` if it has 1Password variables. Back in `~`, the last check of
   step 4 must still name the work user.
6. In one terminal: `cd-projects personal`, then `cd-projects gravytrain`. In each, check
   `dotfiles-env-status`, `gh api user --jq .login`, `claude auth status`, `codex login
   status` and `agy login --status`.
7. Only now start T3 Code and the IDEs. T3's providers must show the work accounts.
8. On macOS the environment runs already, unless the T3 Code app was never opened before:
   then open it once and `chezmoi apply` again. On WSL start it in a terminal of its own:
   `t3-profile personal`. Then `t3-profile personal pair`, and add the link in T3 Code under Settings as a new
   environment. macOS reports a new background item. Its providers must show the
   personal accounts, and in its terminal `echo $DOTFILES_PROFILE` must say `personal`,
   also after `cd ~`. Add the personal projects there, and start new threads there. Leave
   them in the first environment too: removing a project from T3 Code deletes all its
   threads, and the new environment starts without any. Old threads continued in the
   first environment use the Gravytrain AI accounts.

On WSL do the same; on native Windows only sign in with the work accounts.

After a change to the list, open new terminals and restart running agents. To remove or
rename a profile: sign out in it, stop sharing it if you did (`tailscale serve
--https=<t3_tailscale_port> off`), remove its `t3_port` and `t3_tailscale_port` and apply, which on macOS stops its
T3 Code environment. On WSL stop that yourself first (Ctrl-C where it runs): left running,
its shells would use Gravytrain's accounts; close its terminals and agents; remove it from the list and apply. Its
folders stay, and count as Gravytrain's from then on.

### Undoing it

Stop sharing with `tailscale serve --https=<t3_tailscale_port> off`. Remove every
`t3_port` and `t3_tailscale_port` and apply, which stops and removes the launchd agents
(`launchctl list | grep dotfiles.t3` shows none). On WSL stop the environments by hand.

Quit T3 Code, IDEs and agents, revert the change, apply, open a new terminal and run
`login-all`. chezmoi leaves these behind, so delete them: `~/.local/bin/gh`,
`~/.local/bin/opencode`, `~/.local/bin/agy`, `~/.local/bin/t3-profile`, the `op-env-vars-<name>.txt` and
`git-repos-<name>.txt` in `~/.config/dotfiles`, and the saved logins that this lists:

```bash
find ~/.cache -maxdepth 1 -type f | grep -E '/(op-env-cache|aws-login-cache|codeartifact-token)-.*\.[0-9a-f]{8}$'
```

The links and folders keep working and can stay. To put one back:
`rm ~/projects && mv ~/projects-gravytrain ~/projects` (`rm` only removes the link), and
rename its history folders in `~/.claude/projects` back.

## Limits

- An agent that goes looking can read other profiles' folders and saved logins, ask
  1Password for another account and use every SSH key.
- The Claude and ChatGPT desktop apps have one account: Gravytrain's.
- Claude's and Codex's settings, history, MCP servers and plugins are per profile; copy
  the ones you want. OpenCode's settings, npm's `~/.npmrc` and Docker's sign-ins are
  shared.
- An IDE has one set of logins, normally Gravytrain's. In a personal project its
  terminal, `gh`, Git identity and SSH key are personal, but run configurations and Git
  hooks get Gravytrain's variables (`GH_TOKEN`, AWS). Run those from a terminal if that
  matters.
- `open` typed in zsh starts an app without the terminal's accounts. From an agent, a
  script or bash it doesn't.
- An expired login stays in programs that already had it until they restart.
- Reading another owner's repository over HTTPS uses the system keychain, whatever the
  profile. Pushing to GitHub doesn't, unless a remote was given its own HTTPS push URL
  (item 23 in [setup-sequence.md](setup-sequence.md)).
- On WSL `aws-vault` passes a profile's own account and vault to `aws-vault.exe` as flags;
  adding `--op-vault-id` or `--op-desktop-account-id` yourself there is an error.
  `aws-vault.exe` called directly uses the Windows variables, which are Gravytrain's.
- An AWS profile named nowhere in `.chezmoidata/dotfiles.yaml` can be used from any
  profile; its login is saved for that profile only.
- After a T3 Code update a profile's own environment runs the old version until restarted.
- A tmux session belongs to the terminal that started it.
