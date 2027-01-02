# Detailed setup sequence

This is the full, ordered, step-by-step walkthrough of everything `chezmoi
apply` does — the canonical explanation of *why* each piece exists, not just
*what* it does. See [`README.md`](../README.md) for the quick-start, manual
setup checklist, common commands, and everyday usage; come here when you need
the rationale behind a specific step, or before changing one (see CLAUDE.md's
"Keep README.md in sync" rule — the same rule applies to this doc).

## What it sets up, in order

0. **Passwordless sudo for the bootstrap commands (Linux only)** — runs
   before everything else, so that the whole apply costs **one** password
   prompt instead of several.
   [`run_once_before_0000-configure-sudo-timeout.sh.tmpl`](../run_once_before_0000-configure-sudo-timeout.sh.tmpl)
   installs `/etc/sudoers.d/dotfiles-sudo-timeout`, granting the current user
   `NOPASSWD` for the exact commands the rest of this apply runs as
   sudo — `apt-get update`, `/usr/local/sbin/dotfiles-append-shell *`,
   `/usr/local/sbin/dotfiles-append-environment *`, `chsh -s * <user>`, and
   — deliberately *not* a `apt-get install -y *` wildcard — one exact-match
   line per specific `apt-get install -y ...` invocation actually used
   below: the shell package (step 1), Homebrew's apt prerequisites (3),
   `unzip zip` for SDKMAN (7), pyenv's build deps (11), and `socat` (formerly used by the retired SSH
   relay, step 15; the rule is kept but nothing installs it any more). A
   wildcard there would let anything holding this rule install an arbitrary
   package for the file's whole lifetime — a root-run maintainer script is
   as good as NOPASSWD ALL — so each install this repo actually needs is
   spelled out instead; anything else still prompts normally, and a script
   whose package list drifts out of sync with this file just costs an extra
   password prompt, not a security regression.

   The two `dotfiles-append-*` entries are wildcarded on their argument, but
   that's safe here specifically because they aren't `tee`: this same step
   also installs `/usr/local/sbin/dotfiles-append-shell` and
   `/usr/local/sbin/dotfiles-append-environment` as small root-owned (not
   user-writable) scripts that validate the argument's *shape* — an
   executable path under a known shell-install directory, or a literal
   `SSH_AUTH_SOCK=...` line — before appending anything, refusing everything
   else. A bare `sudo tee -a /etc/shells`/`/etc/environment` would be an
   exact command/argument match too, but sudoers can't restrict what's
   piped into a command's stdin, only the command and its arguments — so a
   `tee` grant lets anything holding the rule append arbitrary content
   regardless of how exact the arguments look. Routing through these two
   helpers instead closes that gap: the validation lives in code the user
   can invoke but not edit, not in the sudoers pattern. (macOS has no
   NOPASSWD rule at all, so [`run_once_before_0001-install-zsh.sh.tmpl`](../run_once_before_0001-install-zsh.sh.tmpl)
   and [`run_once_after_0016-handoff-shell-to-brew.sh.tmpl`](../run_once_after_0016-handoff-shell-to-brew.sh.tmpl)
   fall back to a plain `sudo tee -a /etc/shells` there, prompting
   interactively every time — the helpers only exist on Linux.)

   A first-ever apply needs sudo in a handful of separate scripts — zsh
   (step 1), Homebrew's apt prerequisites (3), `unzip` for SDKMAN (7),
   pyenv's build deps (11), and `chsh` at the handoff (20) (the former
   `socat` install and `/etc/environment` write for the SSH relay are gone,
   step 15) — and only this first
   script's own `visudo`/`install` calls (installing the drop-in itself)
   still prompt normally, since the rule they install doesn't exist yet to
   cover them. It prints a one-line explanation before that prompt rather
   than letting a bare `[sudo: authenticate] Password:` be the first thing
   a fresh install shows.

   The drop-in is temporary, not left installed indefinitely — item 27
   removes it again once every script above has had a chance to run. But
   chezmoi aborts the entire rest of the apply the moment any one script
   exits non-zero, so a failure in any script between this one and item 27
   (a flaky network install, a bad package) would otherwise leave the
   removal step unreached and NOPASSWD installed forever, with nothing left
   running to clean it up.

   A background timer sounds like the fix but doesn't hold up in practice:
   a systemd transient unit needs systemd actually running as PID 1, which
   isn't guaranteed on WSL2 (opt-in via `systemd=true` in `/etc/wsl.conf`;
   even the tmp-cleanup timer (item 26) already treats systemd
   as best-effort rather than a hard dependency), and a transient unit
   doesn't survive a `wsl --shutdown`/reboot before it fires anyway. A
   plain detached background process has the same reboot-survival gap
   without even solving the "might not have systemd" problem. So instead,
   the backstop lives in
   [`.chezmoitemplates/sudo-timeout-backstop.sh.tmpl`](../.chezmoitemplates/sudo-timeout-backstop.sh.tmpl)
   (the private `_dotfiles_remove_stale_sudo_rule` function), included from
   two places:

   - [`dot_zshrc.tmpl`](../dot_zshrc.tmpl) — runs on every new interactive
     shell, right next to `dotfiles-login-reminder`, for as long as this
     file exists on disk at all.
   - This very script also writes that exact same function straight into
     `~/.zshrc` itself, in plain shell, bypassing chezmoi's own
     file-management step entirely, right after installing the sudoers
     rule. That's needed because `dot_zshrc.tmpl` only gets written to disk
     by a later, ordinary managed-file step in this same apply — if any
     `run_once_before_*` script after this one fails, chezmoi aborts before
     ever writing `~/.zshrc` for the first time, and the copy inside it
     would never even exist to run. Writing it here too means the backstop
     is in place from the instant the sudoers rule is, no matter what
     happens afterward; when chezmoi does get to manage `~/.zshrc` normally,
     it overwrites the whole file with `dot_zshrc.tmpl`'s content anyway
     (which includes the same function), so there's nothing to reconcile.

   Rather than guessing at how long a "stuck" apply looks like, the
   function tracks the actual `chezmoi apply` process: this script also
   records its own parent PID (chezmoi execs scripts directly, so `$PPID`
   *is* chezmoi), paired with that PID's process-start time (`/proc/<pid>`'s
   own mtime is set once, at process start), to
   `~/.cache/dotfiles-sudo-timeout.pid`. The backstop only removes the
   sudoers rule once no process matching *both* the recorded PID and start
   time is still alive — a bare PID-liveness check would eventually be
   fooled by an unrelated process reusing the same PID number long after
   chezmoi exits, quietly leaving `NOPASSWD` installed forever; pairing it
   with the start time rules that out. A `chezmoi apply` that's still
   genuinely running — a slow Homebrew or pyenv build, say — is never
   interrupted no matter how long it takes; one that's finished or crashed
   gets cleaned up on the very next shell, with no arbitrary wait at all. No
   daemon, no timer, nothing that can be lost across a reboot, and no way
   for scheduling the cleanup to itself abort the apply.

   It's `before_0000`, with the rest of the install sequence starting at
   `before_0001-install-zsh`, so there's no alphabetical tie-break involved —
   every script has a distinct `NNNN`. This step used to be numbered 19, near
   the *end*, where it would have correctly widened the window for every
   *later* session but done nothing for the apply installing it.

   **Never edits `/etc/sudoers` directly** — always a real risk, since a
   syntax error there can lock sudo out entirely — it writes to a temp file,
   validates it with `sudo visudo -cf`, and only installs it if that passes.

   Scoped `NOPASSWD` rules, not a raised timestamp, because a cached-credential
   approach turned out not to be reliable enough here — worth recording so
   it isn't re-attempted:
   - Raising sudo's `timestamp_timeout` (Ubuntu's default is 15 minutes) via
     a per-user `Defaults:user timestamp_timeout=60` drop-in. This distro
     ships **sudo-rs** (the Rust reimplementation of sudo, now default on
     recent Ubuntu WSL images; recognizable by its nonstandard
     `[sudo: authenticate] Password:` prompt, versus classic sudo's
     `[sudo] password for <user>:`). Per-user `Defaults:user ...` entries
     parse cleanly under sudo-rs 0.2.13 (`visudo -cf` accepts them) but are
     silently ignored at runtime.
   - A global `Defaults timestamp_timeout=60` (no username) does take
     effect, but even 60 minutes isn't a hard guarantee on a first-ever
     apply — Homebrew's own bootstrap plus every formula in
     `brew-packages.txt`, then the pyenv Python builds later, can add up to
     longer than that.
   - A background loop refreshing the credential (`sudo -n -v` every 60s)
     so no later script re-authenticates mid-apply. Backgrounding with
     `disown` doesn't survive: chezmoi runs each script as its own process
     group and cleans up that whole group once the script exits, killing a
     plain `&`-backgrounded child regardless of `disown` (`disown` only
     stops bash itself from sending SIGHUP on exit — it does nothing
     against an external process-group kill).
   - Detaching that loop with `setsid` instead survives the process-group
     cleanup, but most likely then fails at the one thing it exists to
     do — sudo-rs's timestamp record is scoped to the terminal you
     authenticated in (`tty_tickets` and its replacement
     `timestamp_type=global`, either of which would share the cached
     credential more broadly, are rejected outright as unknown settings
     under sudo-rs 0.2.13), and `setsid` detaches from the controlling
     terminal entirely — so `sudo -n -v` run from inside that new session
     has no matching credential to refresh.

1. **Shell** — installs `zsh` (via apt on Linux; expected preinstalled on
   macOS) and sets it as the default login shell. The chosen shell name lives
   in [`.chezmoidata/dotfiles.yaml`](../.chezmoidata/dotfiles.yaml) as `shell:
   zsh`, so every script/template reads it from one place rather than
   hardcoding it — change it there if you ever switch shells.
2. **oh-my-zsh** — installed non-interactively, without touching
   `~/.zshrc` (chezmoi owns that file — see [`dot_zshrc.tmpl`](../dot_zshrc.tmpl)).
3. **Homebrew / Linuxbrew** — Homebrew on macOS, Linuxbrew on WSL/Linux
   (with the apt prerequisites it needs: `build-essential`, `procps`, `curl`,
   `file`, `git`).
4. **Brew packages** — installed from the plain-text list in
   [`dot_config/dotfiles/brew-packages.txt`](../dot_config/dotfiles/brew-packages.txt).

   **JetBrains Junie CLI (macOS via brew, Linux via install.sh).** Listed in
   `brew-packages.txt` as `jetbrains/junie/junie`, but that formula's `url`
   has no `on_linux` branch at all — it unconditionally points at a macOS
   build, so `brew install` on Linuxbrew/WSL2 downloads a Mach-O binary that
   fails with "cannot execute binary file: Exec format error" (an upstream
   tap bug, not a Linuxbrew/WSL2 quirk).
   [`run_onchange_0004-brew-packages.sh.tmpl`](../run_onchange_0004-brew-packages.sh.tmpl)
   skips this one formula on Linux, and
   [`run_once_0021-install-junie-linux.sh.tmpl`](../run_once_0021-install-junie-linux.sh.tmpl)
   installs it there instead via JetBrains' own `install.sh`, which does
   real per-OS detection. macOS is unaffected and keeps using the formula.

   Each `brew install` runs with stdin from `/dev/null`: the loop's own stdin
   is the manifest, and installing the `codex` cask reads it, which used to
   skip every package listed after it without an error.

   **AI coding CLIs.** `claude-code@latest`, `codex`, `antigravity-cli` and
   OpenCode's own tap are listed here too, for macOS and WSL alike; see
   item 33.

   **Keg-only formulas (macOS only).** `bind` (installed for `dig`) is
   keg-only on macOS — Homebrew won't symlink it into `PATH` by default
   because macOS already ships its own older `dig`/`host`/`nslookup`. It's
   listed in `brew-packages.txt` as `bind [force-link]`; that optional
   marker tells `run_onchange_0004-brew-packages.sh.tmpl` to run `brew link
   --force` on it after install, but only on macOS. It's an opt-in marker
   rather than something applied to every keg-only formula automatically,
   since some formulas (e.g. versioned ones like `openssl@3`) are kept
   unlinked deliberately to avoid conflicts.
5. **Terminal prompt (starship)** — `starship` (installed via
   `brew-packages.txt`, item 4 above) replaces oh-my-zsh's own theme as the
   prompt, so both macOS and WSL show the exact same prompt from one shared
   binary instead of oh-my-zsh's theme system, which historically needed
   platform-specific font/glyph tweaks to render identically on both.
   `dot_zshrc.tmpl` sets `ZSH_THEME=""` (oh-my-zsh's own prompt disabled,
   rather than left to silently lose a "last one wins" race with starship)
   and initializes starship immediately after oh-my-zsh loads — starship has
   to go second, since `oh-my-zsh.sh` unconditionally sets `$PROMPT` itself
   on load and would otherwise clobber it. [`dot_config/starship.toml`](../dot_config/starship.toml)
   is starship's own default prompt with one addition: the shell's account
   profile (item 34) in front, so that you see which accounts a terminal uses.

   **Windows Terminal's default profile** is a separate, manual, Windows-side
   step this repo doesn't manage: Settings → Startup → Default profile → your
   WSL Ubuntu distro. Not automated because Windows Terminal keeps all
   profiles/themes/keybindings in one `settings.json` blob — a chezmoi
   template would either have to own that entire file (clobbering anything
   else you set there, e.g. other profiles or a colour scheme) or
   surgically patch one field inside someone else's JSON, which is more
   fragile than it's worth for a once-per-machine click. macOS has no
   equivalent step — iTerm2/Terminal.app just run the same zsh + dotfiles
   directly.

   **Native Windows PowerShell (WSL only)** — the starship binary above only
   covers prompts drawn *inside* WSL; PowerShell is a genuinely separate
   Windows process with its own PATH and its own profile, same
   "Windows-side binary" story as `aws-vault.exe`/`op.exe` (item 17 below).
   [`run_once_0019-configure-powershell-profile.sh.tmpl`](../run_once_0019-configure-powershell-profile.sh.tmpl)
   installs `starship.exe` via `winget` if missing, then configures **each**
   of Windows PowerShell (`powershell.exe`, 5.1, always present) and
   PowerShell 7+ (`pwsh.exe`, an optional separate install) that's actually
   found on the machine — the two have independent profiles. For each, it
   adds `Invoke-Expression (&starship init powershell)` to `$PROFILE` —
   asked of that PowerShell binary itself rather than assumed as a fixed
   path, since `$PROFILE` isn't guaranteed to be there already (PowerShell
   doesn't create it up front — a fresh machine genuinely has no file at
   that path until something writes one, not a broken link) and differs
   between `powershell.exe`/`pwsh.exe` (and can vary further by host).
   Append-only, not fully chezmoi-owned like `~/.zshrc` — PowerShell is
   fallback-only here (see top), so this only injects the one line it cares
   about via an idempotent `grep` check, leaving the rest of the profile
   (anything you add by hand) untouched.

   **One manual step this can't do for you:** Windows PowerShell's default
   execution policy (`Restricted`) blocks running *any* script file,
   including this profile — you'll see `... cannot be loaded because
   running scripts is disabled on this system` the first time PowerShell
   tries to load it. This is a genuine security control, not a config
   value, so the script only detects it and prints a warning (per binary
   found) rather than changing it for you. Fix once per PowerShell binary,
   no admin needed:
   ```powershell
   Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser
   ```
   `RemoteSigned` is the standard dev-machine middle ground — locally
   created scripts (this profile, or anything else of yours) run freely,
   while anything downloaded from the internet still needs a valid
   signature.
6. **SDKMAN!** — installed via the official curl installer, skipped if a
   `sdkman-cli` brew formula is already present. **Deliberately leaves
   `sdkman_auto_answer` at SDKMAN's own default (`false`)** — an earlier
   version of this script set it to `true` to stop `sdk upgrade` blocking
   on prompts, but that setting auto-accepts *every* SDKMAN prompt,
   including "switch your local default to whatever upstream currently
   recommends." In practice that silently started downloading a different
   JDK vendor/version than the one pinned in `sdkman-packages.txt`, fighting
   the exact thing that manifest exists to enforce. `update-all` (item 25)
   avoids the prompt a different way instead: it just doesn't call `sdk
   upgrade` at all. If a previous apply already flipped this to `true` on a
   given machine, this script explicitly resets it back to `false`.

   **Sets `sdkman_auto_env=true`** — the opposite risk profile from
   `sdkman_auto_answer`, so it's fine to enable unconditionally: it makes
   `sdk use` fire automatically on `cd` into a directory containing a
   per-project [`.sdkmanrc`](https://sdkman.io/usage/#use-version), and only
   ever switches to a version *you've explicitly pinned* in that file — it
   can't drift to whatever upstream recommends the way `auto_answer` did.
   Same replace-if-present/append-if-absent handling as `auto_answer` above,
   against the same `~/.sdkman/etc/config` file. Being `run_once`, this only
   takes effect on a fresh SDKMAN install or after a forced re-run (`chezmoi
   state delete-bucket --bucket=scriptState`, per the CLAUDE.md/README
   commands) — it does not retroactively flip the setting on a machine that
   already has SDKMAN installed and won't otherwise re-run this script.
7. **SDKMAN candidates** — installed from
   [`dot_config/dotfiles/sdkman-packages.txt`](../dot_config/dotfiles/sdkman-packages.txt)
   (ships with Java 21 and Java 11 Corretto — 21 pinned as the default via
   the `default` marker described below — plus Gradle 9 and Maven 3).
   `dot_zshrc.tmpl` also exports `M2_HOME` pointed at SDKMAN's
   `candidates/maven/current` symlink, for tools/IDEs (e.g. IntelliJ) that
   look for that env var rather than resolving `mvn` off `PATH` — it stays
   correct automatically since that symlink always tracks whichever Maven
   version is currently active.
8. **nvm** — installed via the official install script, skipped if an `nvm`
   brew formula is already present. Which Node versions get installed is a
   separate, manifest-driven step (next). `dot_zshrc.tmpl` also installs a
   `chpwd` hook (`_nvm_auto_use`) that switches Node on `cd` based on the
   nearest `.nvmrc` — nvm's equivalent of `sdkman_auto_env` — installing the
   version if missing and reverting to nvm's default on leaving the project.
9. **Node versions** — installed from
   [`dot_config/dotfiles/nvm-versions.txt`](../dot_config/dotfiles/nvm-versions.txt)
   (ships with Node 26 — pinned as the default via the `default` marker,
   same convention as `sdkman-packages.txt` — plus Node 24 and Node 12).
   `corepack enable` is run for every version installed, since its shims
   live under that version's own bin directory rather than being shared
   across versions, so pnpm/yarn versions come from each project's
   `package.json` `packageManager` field regardless of which Node version
   is active. Node 25+ stopped bundling corepack, so for those versions it's
   installed as a global npm package first, then enabled the same way;
   versions too old to have any corepack release (pre-14.19/16.9, e.g.
   Node 12) skip this entirely. This step never upgrades a pinned major
   (`nvm install 24` no-ops once any 24.x exists) — `update-node [--all]`
   (item 25) does, using `nvm version-remote` plus
   `--reinstall-packages-from` to carry the old patch's globals over.
10. **Node global packages** — installed from
   [`dot_config/dotfiles/node-globals.txt`](../dot_config/dotfiles/node-globals.txt)
   against **every** Node version in `nvm-versions.txt`, not just the
   default — most global tools don't work on older pinned versions (e.g.
   Node 12), so each line can carry an optional version constraint: `package
   [constraint...]`, e.g. `npm-check-updates >=16` or `something-old <=12`.
   A constraint is an operator (`>=`, `<=`, `==`/`=`, `>`, `<`) directly
   followed by a Node **major** version number, no space (`>=16`, not `>=
   16`); multiple constraints on one line are ANDed together (`>=16 <20` =
   Node 16 through 19). No constraint means "install on every version,"
   which is a behavior change from before (non-default versions used to get
   nothing at all) — existing entries with no constraint now install
   everywhere, including legacy versions, so review them if that's not
   wanted. This is major-version-only integer comparison, not full semver —
   no `^16`/`~16.2` ranges. Keep the list short regardless — anything
   project-specific belongs in that project's `devDependencies` instead.
   Claude Code and Codex used to be listed here; item 33 says why they
   moved.
11. **pyenv** — installed via the official `pyenv.run` installer, skipped if
    a `pyenv` brew formula is already present, plus the `-dev` libraries
    pyenv needs to build CPython from source. Which Python versions get
    installed is a separate, manifest-driven step (next).
12. **Python versions** — installed from
    [`dot_config/dotfiles/pyenv-versions.txt`](../dot_config/dotfiles/pyenv-versions.txt)
    (ships with one version, pinned as the default via the `default`
    marker, same convention as `sdkman-packages.txt`/`nvm-versions.txt`).
    A line is either a minor version (`3.14`, the shipped one), like
    `nvm-versions.txt`'s majors, or an exact patch (`3.14.7`) to pin one.
    For a minor line, any installed match is kept (`pyenv latest 3.14`), and
    only when there's none is the newest patch pyenv knows about installed
    (`pyenv latest -k 3.14`); `pyenv global` then gets that exact patch,
    since it doesn't take a prefix. `pyenv latest` matches whole version
    components, so `3.1` never matches `3.14.x`. Like item 8, this step never
    moves to a newer patch — `update-python [--all]` (item 25) does.
13. **pip packages** — installed from
    [`dot_config/dotfiles/pip-packages.txt`](../dot_config/dotfiles/pip-packages.txt)
    against whichever version `pyenv-versions.txt` set as global. The script
    hashes `pyenv-versions.txt` as well as its own manifest: a change there
    can install a new global Python, which starts with none of these
    packages (each Python version has its own `site-packages`).
14. **Docker images** — pulled from
    [`dot_config/dotfiles/docker-images.txt`](../dot_config/dotfiles/docker-images.txt).
    Docker Desktop itself isn't installed by this repo — it's a separate GUI
    install on both macOS and Windows — so this step skips quietly (always
    exits 0) if the `docker` CLI or daemon isn't reachable yet, or if
    there's no AWS session for any ECR-hosted images, or if an individual
    pull/login fails. Deliberately never fails the script for any of these —
    Docker not being installed yet and no `aws-login` session are the
    *expected* state on a fresh machine, not transient errors, and chezmoi
    aborts the entire rest of the apply (every later script, including the
    aws-vault, git clones, and the sudo cleanup step) the
    moment any one script exits non-zero. So there's no automatic retry for
    this script specifically — on a genuinely fresh machine, install Docker
    Desktop (enable WSL2 integration if on Windows) and/or run `aws-login
    <profile>`, then run `chezmoi apply` again by hand to trigger the pulls.
    Keep this list to
    cross-project images (a base MySQL/Playwright image, etc.) — anything
    project-specific already lives in that project's `docker-compose.yml`.
    Each line is `image[:tag] [platform]` — the platform is optional and
    only needed for images that only publish one architecture (e.g.
    `sftp:alpine linux/amd64`), which otherwise pull the wrong build (or
    fail outright) on a non-matching host; when present it's passed through
    as `docker pull --platform <platform> <image>`.

    Several entries are ECR images (`<account>.dkr.ecr.<region>.amazonaws
    .com/...`), which need a fresh login token before they'll pull. The
    script can't reuse the `ecr_auth` shell function from `dot_zshrc.tmpl`
    for this — that only exists in your interactive zsh session, not this
    script's own separate process — so it logs in directly: it scans the
    manifest for distinct ECR registry hostnames, and for each one runs `aws
    ecr get-login-password | docker login`, using the account/region
    embedded in that hostname rather than the current shell's
    `AWS_REGION`/`AWS_ACCOUNT_ID` (so it's correct even for an image from a
    different account/region than whatever profile is currently active). If
    there's no AWS session at all (`aws sts get-caller-identity` fails), it
    skips just the ECR-hosted images with a message telling you to run
    `aws-login <profile>` first and re-apply — non-ECR images (`mysql`,
    `httpd`, etc.) still pull normally either way.
15. **1Password SSH agent (no relay)** — SSH keys live in 1Password; this
    step is about getting an agent in front of `ssh`/`git`.
    [`.chezmoitemplates/ssh-agent-sock.sh.tmpl`](../.chezmoitemplates/ssh-agent-sock.sh.tmpl)
    is the single shared snippet (included by `env.sh`, both git wrappers
    and `run_onchange_0018`, so interactive shells, IDE-launched git and
    chezmoi's non-interactive bash scripts all agree). Per platform:
    - **macOS:** points `SSH_AUTH_SOCK` straight at 1Password's own Unix
      socket.
    - **WSL2** (guard: `.chezmoi.kernel.osrelease` contains `"microsoft"`):
      the 1Password agent is a Windows process on a Windows named pipe that
      Linux can't reach. This repo used to bridge it with `socat` +
      `npiperelay.exe`, but `npiperelay.exe` is **unsigned**, and Windows
      Smart App Control (or an App Control/WDAC policy) refuses to run it —
      Code Integrity event 3077, surfacing in WSL as `Invalid argument` — and
      Defender exclusions don't help. The relay was therefore removed.
      Instead, the snippet sets `DOTFILES_WIN_OPENSSH`
      (`/mnt/c/Windows/System32/OpenSSH`) so callers run Microsoft's *signed*
      `ssh.exe`/`ssh-add.exe`/`ssh-keygen.exe`, which talk to 1Password's
      pipe natively. A stale `SSH_AUTH_SOCK` (e.g. the old relay's path in
      `/etc/environment`) is unset rather than left to fail.
    - **Bare-metal Linux:** `SSH_AUTH_SOCK` is left untouched.

    The snippet is shared rather than a block inside `dot_zshrc.tmpl`
    because chezmoi runs `run_*` scripts with **bash, non-interactively** —
    `~/.zshrc` is never sourced. Step 24 includes it before cloning anything;
    without it every SSH clone failed with `Permission denied (publickey)`.

    **Manual steps (Windows).** You still have to, once, by hand:
    1. 1Password desktop app → Settings → Developer → "Use the SSH Agent" (a
       GUI toggle with no CLI/file equivalent).
    2. Make sure the Windows `ssh-agent` service is **Stopped and
       Disabled** (Windows' default), otherwise it owns the
       `\\.\pipe\openssh-ssh-agent` pipe instead of 1Password. Check from WSL:
       ```bash
       powershell.exe -NoProfile -Command "Get-Service ssh-agent | Format-List Name,Status,StartType"
       ```
       If it isn't `Stopped`/`Disabled`, run this in an **Administrator**
       PowerShell (not possible from a normal WSL shell), then toggle the
       1Password setting off and on:
       ```powershell
       Stop-Service ssh-agent
       Set-Service ssh-agent -StartupType Disabled
       ```
    Verify with `ssh-add.exe -l` (keys held by 1Password) and
    `ssh.exe -T git@github.com`. First connection to a new host auto-accepts
    its key rather than hanging (see "`~/.ssh/config`" below), without
    disabling the check: it still fails loudly if that key later changes.
    Note `ssh.exe` reads the Windows-side `%USERPROFILE%\.ssh`, not the
    WSL `~/.ssh/config`, so the git wrapper passes
    `-o StrictHostKeyChecking=accept-new` itself.

    **Cleanup of the old relay.**
    [`run_onchange_0020-remove-ssh-agent-relay.sh.tmpl`](../run_onchange_0020-remove-ssh-agent-relay.sh.tmpl)
    (WSL only) disables the old `ssh-agent-relay.service` user unit and
    removes it, `~/.local/bin/npiperelay.exe` and `~/.1password/agent.sock`.
    It deliberately leaves `socat` installed and the old `SSH_AUTH_SOCK=` line
    in `/etc/environment` (now just a dead path, unset by the snippet).

    **IDE-launched git.** IntelliJ's WSL support runs `wsl.exe -d <distro> -e
    git ...`, which execs straight into git without a login shell or PAM, so
    neither `~/.zshrc` nor `/etc/environment` is ever read — `wsl.exe -e
    printenv SSH_AUTH_SOCK` comes back empty. The fix is `core.sshCommand`
    (step 23): the wrapper re-includes the snippet itself and then
    `exec`s `ssh` (local agent) or `ssh.exe` (1Password), regardless of how
    git was launched. `gpg.ssh.program` does the same for commit signing,
    translating WSL path arguments with `wslpath -w` before calling
    `ssh-keygen.exe`.

    **Prompts and optional local cache.** 1Password may remember approval for
    its configured four-hour window, but may ask again for a new application,
    key or WSL session, or when locked. The window does not guarantee no
    prompts. `login-all` does not load SSH keys. `ssh-login` explicitly loads
    the work key from [`ssh-keys.txt`](../dot_config/dotfiles/ssh-keys.txt)
    into a local agent for `DOTFILES_CACHE_TTL` and exports
    `DOTFILES_SSH_USE_LOCAL_AGENT=1` in the current shell and its children.
    This copies the private key into agent memory, not disk. The cache expires
    without silently switching key sources; run `ssh-logout` to clear it and
    return this shell to direct 1Password access. Independent shells remain in
    direct mode unless explicitly opted in. The manifest resolves through the
    work 1Password account, so local-agent mode supports work Git repositories
    only: `ssh-login` refuses in another account profile, and a shell that
    changes to one goes back to direct mode.

    **WSL SSH interop.** `~/.local/bin/ssh` is a real executable, reached by
    PATH-based calls in loaded shells and scripts, that delegates to Windows
    SSH by default. Windows uses its own `%USERPROFILE%\.ssh\config` and
    `known_hosts`; Linux config is not consulted. Commands using absolute
    `/usr/bin/ssh`, Linux control sockets, local paths in options, proxies or
    terminal allocation may need Linux SSH; run `ssh-login` first. Simple SSH
    commands and small binary `rsync` streams passed a disposable
    local-endpoint test, not a guarantee for every path, proxy or TTY; large
    real-network `rsync` transfers were seen to lose bytes over Windows SSH,
    so `_rsync-to-dev` requires `ssh-login` on WSL. The Linux
    `/usr/bin/scp` and `/usr/bin/sftp` call `/usr/bin/ssh` directly, bypassing
    the PATH wrapper and its Windows 1Password agent; use `rsync` or run
    `ssh-login` first.

    The jump-server command uses Linux `/usr/bin/ssh` and the local agent by
    default so database tunnels bind on WSL loopback; run `ssh-login` first.
    If the database client runs on Windows, set
    `DOTFILES_JUMP_USE_WINDOWS_SSH=1` for the command to delegate to Windows
    OpenSSH instead. Those forwards bind on Windows and are not reachable
    through WSL loopback on this setup. The PATH-based SSH wrapper prints that
    limitation only once per invocation, even with multiple `-L` forwards.
    Do not disable Smart App Control or install an unsigned relay.

16. **`~/.ssh/config`** —
    [`private_dot_ssh/config.tmpl`](../private_dot_ssh/config.tmpl) →
    `~/.ssh/config` (the `private_` prefix keeps the `~/.ssh` directory
    itself at `0700`, as ssh expects). The personal GitHub alias maps to
    `github.com`; the global setting is:
    ```
    Host *
      StrictHostKeyChecking accept-new
    ```
    Previously set per-script (just for
    [`run_onchange_0018-clone-git-repos.sh.tmpl`](../run_onchange_0018-clone-git-repos.sh.tmpl),
    via a scoped `GIT_SSH_COMMAND`) so a first-ever connection to a new host
    (e.g. a Beanstalk/GitLab/self-hosted server never cloned from before)
    didn't hang a non-interactive script on "Are you sure you want to
    continue connecting (yes/no/[fingerprint])?". Centralising it here
    instead means it also covers plain interactive `ssh` and any future
    script, not just that one clone step — same `accept-new` behaviour as
    before (auto-trusts a host's key on first connection, then verifies
    against that stored key on every later connection, unlike
    `StrictHostKeyChecking=no` which disables the check permanently).

    Git pins its own `IdentityFile` and `IdentitiesOnly` settings in its
    transport wrapper (item 23), not here, so ordinary SSH does not depend on
    a public-key cache having been populated by Git. Windows OpenSSH does not
    read this Linux config; Git passes host-key and pin options explicitly.
17. **aws-vault, backed by 1Password** — stores AWS credentials in
    1Password (the `op-desktop` backend) instead of plaintext in
    `~/.aws/credentials`, via
    [`run_once_0015-install-aws-vault.sh.tmpl`](../run_once_0015-install-aws-vault.sh.tmpl).
    This one genuinely installs a *different binary* per platform, because
    `op-desktop` authenticates the connecting process's identity
    (Authenticode signature on Windows) rather than just trusting whatever
    connects to a socket — an unsigned relay (the old SSH one was
    `npiperelay.exe`) isn't a signed 1Password-aware binary and would get
    rejected:
    - **macOS**: a normal `brew install aws-vault` — no VM boundary to
      cross, `op-desktop` talks to the local 1Password app directly. The
      1Password CLI also needs installing explicitly here (`brew install
      1password-cli`) — it's not bundled with the desktop app, and
      `op-desktop`'s "Integrate with 1Password CLI" check needs it present
      even though aws-vault never shells out to `op` itself.
    - **WSL**: installed as a genuine **Windows** binary, run from
      `run_once_0015-install-aws-vault.sh.tmpl` via `winget.exe` through WSL's
      interop:
      ```
      winget install --id ByteNess.AWSVault -e --silent --accept-package-agreements --accept-source-agreements
      ```
      so it runs as a real Windows process talking to the Windows-side
      1Password app. If `aws-vault.exe` isn't found in a new shell right
      after this installs, restart WSL (`wsl --shutdown` from Windows, then
      reopen) — WSL only re-reads the Windows `PATH` it inherits via
      interop at session start. `~/.local/bin/aws-vault` (a wrapper script, so
      non-interactive shells get it too)
      replaces the old `aws-vault()` shell function so plain `aws-vault ...` on the command line
      transparently calls `aws-vault.exe` — you never need to type the
      extension. Both it and the `op` wrapper first probe the `.exe` with a
      side-effect-free `--version`, retrying up to 4 times 0.5s apart
      (`.chezmoitemplates/wsl-exe-launch-retry.sh.tmpl`): WSL interop
      occasionally fails to start a Windows process at all (`aws-vault.exe:
      Invalid argument`, seen during `login-all`), and the real command
      can't be blindly retried — a failed `aws-vault export` looks the same
      as a declined 1Password prompt, and re-running it would prompt twice.
      The probe costs ~0.3s per call; the real command still runs exactly
      once, even if every probe failed, so its own error is never hidden.
      The probe reads from `/dev/null`: a Windows process drains any stdin
      it inherits, which would otherwise swallow the template `op-login`
      pipes to `op inject`.

      Being a real Windows process cuts both ways: `aws-vault exec
      <profile> -- aws ...` spawns that `aws` child command via a native
      Windows `CreateProcess` searching `%PATH%` — it can't see WSL's
      filesystem or the Linuxbrew-installed `aws` at all (`exec: "aws":
      executable file not found in %PATH%`, even though `which aws` inside
      WSL finds it fine). So the same script also installs the **Windows**
      build of the AWS CLI via `winget install --id Amazon.AWSCLI -e`,
      purely so aws-vault.exe's child process has something to find. This
      doesn't create a config conflict: `aws-vault` injects credentials as
      env vars into that child process directly rather than making it read
      `~/.aws/config`, so the fact that native `aws.exe` would otherwise
      look at a *separate* `%USERPROFILE%\.aws\config` (not WSL's
      `~/.aws/config`) never actually comes up in practice. The AWS SAM
      CLI is handled the same way (`winget install --id Amazon.SAM-CLI
      -e`, giving `sam.cmd`) alongside the Homebrew `aws-sam-cli` used
      inside WSL, and is upgraded by `update-all` too (both the zsh one and
      native Windows' PowerShell one, item 29).

    **`op-desktop` needs three env vars on every platform, not just WSL** —
    `AWS_VAULT_BACKEND`, `AWS_VAULT_OP_VAULT_ID`, and
    `AWS_VAULT_OP_DESKTOP_ACCOUNT_ID` all hard-fail with no fallback
    regardless of OS. It's easy to assume this is a WSL-only concern (the
    error first surfaced here via the Windows-binary path), but a plain
    macOS `brew install aws-vault` hits the exact same
    `environment variable unset or empty: "OP_VAULT_ID"` error if these
    aren't set — the requirement comes from `op-desktop` itself, not from
    anything WSL-specific.

    **Where each one is set differs by platform, though:**
    - **macOS**: `aws-vault` runs as a normal native process, so
      `dot_zshrc.tmpl` can just `export` these directly — no forwarding
      problem to work around. `AWS_VAULT_BACKEND` is exported unconditionally;
      `AWS_VAULT_OP_VAULT_ID`/`AWS_VAULT_OP_DESKTOP_ACCOUNT_ID` are exported
      only when the account profile, or else the default one, has an
      `op_vault_id`/`op_account_id` in `.chezmoidata/dotfiles.yaml` (find the values as described below, then
      `chezmoi apply` and open a new terminal — same "stale environment"
      caveat as the Windows case).
    - **WSL**: env vars exported in `dot_zshrc.tmpl` do NOT reach
      `aws-vault.exe`. WSL does not forward exported shell variables to
      invoked Windows processes by default — that requires explicitly listing
      the variable in `WSLENV` with the `/u` flag, which this repo doesn't set
      up. So anything `aws-vault`-related exported in `.zshrc` only affects
      tools run *from inside WSL* — it's silently invisible to `aws-vault.exe`
      itself, with no error to indicate it. Everything `op-desktop` needs has
      to be set as a **persistent Windows user environment variable**
      instead, via PowerShell's `[Environment]::SetEnvironmentVariable`
      (registry-backed, same effect as `setx` but without `setx`'s obscure
      1024-character value-length truncation bug). None of these have a
      config file backing them for WSL, so if a value ever needs to change,
      re-run the relevant command by hand. **Every one of these requires
      closing the terminal window entirely and opening a genuinely new one
      to take effect** — re-running a command in the same window keeps using
      that session's original environment snapshot, which is the single most
      common reason this looks broken when it isn't.

    **Manual one-time setup, on Windows, in the 1Password desktop app**
    (nothing here can script a GUI toggle):
    1. Settings → Security → turn on **"Unlock using Windows Hello"** —
       this is a hard prerequisite for the next step; without it the CLI
       integration toggle either stays greyed out or the prompts fail.
    2. Settings → Developer → turn on **"Integrate with 1Password CLI"**.
       This is the same integration surface the `op` CLI and aws-vault's
       `op-desktop` backend both authenticate through — there's no
       separate aws-vault-specific setting.
    3. `winget` itself must be present (ships by default on Windows 11).

    **Required environment variables, WSL** (`op-desktop` fails outright
    without any of these three — none of them fall back to some sensible
    default despite how optional they sound in aws-vault's own docs):

    - **`AWS_VAULT_BACKEND`** — without this, aws-vault silently uses
      Windows' own default backend (`wincred`, Windows Credential Manager)
      instead of `op-desktop`. No error, the credentials just don't end up
      in 1Password.
      ```powershell
      [Environment]::SetEnvironmentVariable("AWS_VAULT_BACKEND", "op-desktop", "User")
      ```
    - **`AWS_VAULT_OP_VAULT_ID`** — which 1Password vault to store items
      in. Without it: `Unable to create a 1Password ... Desktop Integration
      keyring: Environment variable unset or empty: "OP_VAULT_ID"`. Find a
      vault's UUID with the 1Password CLI (`op.exe`, installed by the same
      `run_once_0015` script via `winget install --id AgileBits.1Password.CLI
      -e`):
      ```powershell
      op.exe vault list
      [Environment]::SetEnvironmentVariable("AWS_VAULT_OP_VAULT_ID", "<uuid-from-vault-list>", "User")
      ```
    - **`AWS_VAULT_OP_DESKTOP_ACCOUNT_ID`** — which signed-in 1Password
      account to use. Without it (or with the wrong value):
      `onepassword.NewClient returned an error: ... Error { msg: Account
      not found }`. **The `USER ID` column from `op.exe account list`'s
      default table output is the wrong value** — that's the *user's* ID
      within the account, not the account's own ID. Use the JSON output
      instead, which exposes the actual account UUID field:
      ```powershell
      op.exe account list --format=json
      ```
      Find the `account_uuid` field (not `user_uuid`) and use that:
      ```powershell
      [Environment]::SetEnvironmentVariable("AWS_VAULT_OP_DESKTOP_ACCOUNT_ID", "<account_uuid-from-json>", "User")
      ```

    **Required values, macOS** — same two identifiers, same failure modes
    (`OP_VAULT_ID` unset / account not found), but sourced into
    `dot_zshrc.tmpl` from `.chezmoidata/dotfiles.yaml` instead of set by
    hand per-machine (`AWS_VAULT_BACKEND` is exported unconditionally
    already, no config needed for that one). Same `op` CLI, no `.exe`:
    ```bash
    op vault list
    op account list --format=json   # use account_uuid, not user_uuid
    ```
    Put both under the default profile in `.chezmoidata/dotfiles.yaml`:
    ```yaml
    profiles:
      list:
        gravytrain:
          op_vault_id: <uuid-from-vault-list>
          op_account_id: <account_uuid-from-json>
    ```
    then `chezmoi apply` and open a new terminal — a `chezmoi apply` in the
    same window doesn't refresh the current shell's environment either.

    **Multiple 1Password accounts.** `op_account_id` doesn't only feed
    aws-vault: it also pins the `op` CLI itself, so `op-login`, `ssh-login`
    and the vaults named in `op-env-vars.txt`/`ssh-keys.txt` resolve in that
    account rather than whichever one `op` picks by default. Git signing
    reads public keys from the SSH agent, independently of the CLI account.
    `dot_config/dotfiles/env.sh.tmpl` exports `OP_ACCOUNT` (the CLI's
    default `--account`) for every shell; on WSL the `~/.local/bin/op`
    wrapper (`executable_op.tmpl`) sets it and lists it in `WSLENV` so it
    reaches `op.exe` (WSL forwards nothing otherwise). An `OP_ACCOUNT` already set by the caller wins
    over the config value in the wrapper. Without an
    `op_account_id` in the profile or the default one there is no pinning.

    Another account profile can have its own `op_account_id` and `op_vault_id`
    ([account-profiles.md](account-profiles.md)). On WSL the Windows variables
    above stay the default profile's; for such a profile the `aws-vault`
    wrapper passes `--op-desktop-account-id` and `--op-vault-id`, which win
    over them. Flags rather than `WSLENV`, because it isn't documented whether
    that overrides a Windows variable of the same name. Both wrappers ask
    `env.sh` which profile applies (`op` only if `OP_ACCOUNT` isn't set), also
    when an IDE starts them without any environment, and refuse to run if it
    can't tell: the fallback would be the work account.

    After setting all three (**new terminal window required**), the first
    `aws-vault` command that touches 1Password (e.g. `aws-vault add
    my-profile --backend=op-desktop`) pops a Windows Hello / 1Password
    authorization prompt — approve it once. **In practice this reprompts on
    every single subsequent `aws-vault` invocation, not just periodically**
    — `aws-vault.exe` is a one-shot CLI, and each separate process opens a
    fresh connection to 1Password's integration API, which requires its own
    fresh authorization regardless of how recently the last one happened.
    There's no 1Password setting to change this for third-party
    integrations like aws-vault; see "Reducing 1Password prompts" below for
    the actual workaround. If a profile was added before all three vars
    were set correctly (so it ended up in Windows Credential Manager
    instead of 1Password), move it across:
    ```bash
    aws-vault remove <profile> --backend=wincred
    aws-vault add <profile> --backend=op-desktop
    ```

    Usage is otherwise the standard `aws-vault` workflow: `aws-vault add
    <profile>` prompts for the access key/secret and stores them as a
    concealed-field item in 1Password (titled `aws-vault: <profile>`,
    tagged `aws-vault` by default — override with the optional
    `AWS_VAULT_OP_ITEM_TITLE_PREFIX`/`AWS_VAULT_OP_ITEM_TAG`, same
    persistent-Windows-env-var rules as above); `aws-vault exec <profile>
    -- aws s3 ls` runs a command with temporary credentials pulled from
    there.

    **Reducing 1Password prompts.** Calling `aws-vault exec <profile> --
    aws ...` once per AWS command means one 1Password prompt per command,
    since each is a fresh `aws-vault.exe` process. `dot_zshrc.tmpl` defines
    an `aws-login <profile>` shell function to avoid this: it authorizes
    **once** via `aws-vault export --format=export-env`, then `eval`s the
    resulting temporary credentials directly into your *current* shell —
    every `aws ...` call afterwards in that same terminal reuses them
    directly with no further aws-vault or 1Password involvement, for the
    12-hour session duration it requests. A plain script can't do this
    (env vars set inside a script's own subprocess vanish when it exits) —
    it has to be a shell function that runs in your shell's own process,
    which is exactly what this is:
    ```bash
    aws-login gravytrain
    aws s3 ls          # no prompt
    aws ec2 describe-instances   # still no prompt, same 12h session
    ```
    Works identically on macOS and WSL since it just calls whatever
    `aws-vault` resolves to on that platform (the plain binary, or the
    `aws-vault.exe` wrapper function above).

    `aws-login` also exports `AWS_ACCOUNT_ID`. aws-vault has no concept of
    storing an account ID itself — its keyring entry is just access
    key/secret/session token — so rather than duplicating the account ID
    somewhere it could drift out of sync with whichever credentials are
    actually active, `aws-login` derives it fresh each time via `aws sts
    get-caller-identity` immediately after exporting the credentials above.

    `aws-login` also calls `codeartifact_auth <profile>` and `ecr_auth` (both
    defined in `dot_zshrc.tmpl`), so one `aws-login <profile>` leaves you
    fully authenticated for `aws`, any CodeArtifact registry configured for
    that profile, and `docker pull`/`push` against ECR, all from the same
    1Password approval:
    - **`codeartifact_auth`** — looks up the calling profile in
      `.codeartifact` (`.chezmoidata/dotfiles.yaml`), which is keyed by
      aws-vault profile name, each mapped to a **list** of domain configs
      since one profile/account can have more than one CodeArtifact domain,
      e.g.:
      ```yaml
      codeartifact:
        gravytrain:
          - domain: gravytrain
            repository: Triton
            npm_scopes: [gravytrain]
        kgm:
          - domain: kgm
            repository: java
            env: KGM_CODEARTIFACT_AUTH_TOKEN
      ```
      For every domain listed under the matched profile it gets a
      CodeArtifact authorization token, caches it to
      `~/.cache/codeartifact-token-<profile>-<domain>-<stamp>` (`chmod 600`, one
      cache file per profile+domain pair, and per account profile through the
      stamp of item 34, so tokens for different
      profiles/domains don't clobber each other) and skips the API call on
      later logins within the token's 12h life. It exports the token as
      `env` if set, otherwise as `CODEARTIFACT_AUTH_TOKEN` — give every
      domain within the same profile a distinct `env` if more than one of
      them is npm-backed, otherwise their tokens clobber each other in the
      shared default var. If `npm_scopes` is set, it also configures npm for
      every listed scope against that domain's registry — one CodeArtifact
      repository can be the upstream for more than one npm scope, so the
      `:registry` line is written per scope while the `_authToken` line is
      written once per repository. Rather than `aws codeartifact login
      --tool npm`, which writes the literal token into `~/.npmrc` as
      plaintext, it writes a `${<env>}` placeholder — npm expands `${VAR}`
      references in `.npmrc` against the environment at request time, so the
      token itself never touches `.npmrc`. Domains that aren't npm-backed
      (e.g. `kgm`'s Maven/Gradle repository) just omit `npm_scopes` and rely
      on the exported `env` var instead. A profile with no entry in
      `.codeartifact` is skipped with a warning rather than failing
      `aws-login` outright.
    - **`ecr_auth`** — runs `aws ecr get-login-password | docker login` for
      `<account-id>.dkr.ecr.<region>.amazonaws.com`, skipping it if
      `~/.docker/config.json` already has a fresh (<11h old) entry for that
      registry.

    Both functions bail out with a clear error if run directly without
    `AWS_ACCOUNT_ID` set (i.e. without having run `aws-login` first) — they
    aren't useful standalone, since both need the account ID and shared AWS
    credentials `aws-login` sets up.
18. **Env vars from 1Password (`op-login`)** — a generic version of
    `aws-login` (item 17) for anything that just wants a plain API
    key/token in an env var, not a full backend like aws-vault: tools such
    as `claude` (Claude Code, `ANTHROPIC_API_KEY`) and `codex` (the OpenAI
    Codex CLI, `OPENAI_API_KEY`) read their credential straight from the
    environment instead of an interactive `login` flow. Rather than a
    one-off shell function per tool, `dot_zshrc.tmpl` defines a single
    generic `op-login` that reads
    [`dot_config/dotfiles/op-env-vars.txt`](../dot_config/dotfiles/op-env-vars.txt)
    — a plain-text `ENV_VAR_NAME op://vault/item/field` mapping, one per
    line, same `#`-comment/blank-line convention as every other manifest in
    this repo — and exports every var it lists. Adding a new tool's key
    later is a one-line edit to that file, not a new function.

    **One-time setup — create the 1Password items**, then add a line to
    `op-env-vars.txt` for each. It ships with two example entries
    (Anthropic + OpenAI) already written in but commented out — uncomment
    the ones you want once their 1Password items exist:
    1. Get an Anthropic API key from the
       [Anthropic Console](https://console.anthropic.com/settings/keys) →
       Create Key.
    2. Get an OpenAI API key from the
       [OpenAI Platform](https://platform.openai.com/api-keys) → Create new
       secret key.
    3. In the 1Password desktop app, add each as an **API Credentials** item
       in the `Private` vault (the credential goes in that item type's
       `credential` field), titled exactly `Anthropic API Key` /
       `OpenAI API Key` to match the shipped `op-env-vars.txt` entries —
       or use whatever title/vault you like and edit the `op://` reference
       in `op-env-vars.txt` to match instead.

    **Snyk (token + org ID)** — not shipped commented-out like the two
    above since it needs a second, non-standard field on the same item, but
    set up the same way:
    1. Get an API token from the
       [Snyk account settings page](https://app.snyk.io/account) → **General
       → Auth Token**.
    2. Get the org ID from **[app.snyk.io](https://app.snyk.io) → Settings →
       General → Org ID** for whichever org you want `snyk test`/`snyk
       monitor` to target by default. Get this right — a wrong-but-real org
       ID (e.g. one you're not a member of) fails with a
       `SNYK-OPENAPI-0004 Not found` 404 that reads like a permissions bug
       rather than a typo.
    3. In 1Password, add both to a single **API Credentials** item in the
       `Private` vault titled `Snyk API Key`: the token goes in that item
       type's built-in `credential` field; the org ID needs a **custom text
       field added to the same item** (name it e.g. `org id` — API
       Credentials items don't ship with an org-ID field by default).
    4. Add both lines to `op-env-vars.txt`:
       ```
       SNYK_TOKEN op://Private/Snyk API Key/credential
       SNYK_CFG_ORG op://Private/Snyk API Key/org id
       ```
       `SNYK_CFG_ORG` (not `SNYK_ORG`) is the Snyk CLI's own convention —
       any `snyk config` key can be set via an equivalent `SNYK_CFG_<KEY>`
       env var, so this is the env-var form of `snyk config set org=...`,
       not something specific to this repo.

    **`gh` (GitHub CLI) via `GH_TOKEN`.** Unlike the tools above, this isn't
    a case this repo has to wire up specially — the `gh` CLI itself reads
    `GH_TOKEN` straight from the environment and uses it in place of its own
    stored login, so mapping it in `op-env-vars.txt` (needs a personal
    access token with `repo` and `read:org` scopes) is enough to
    authenticate `gh` non-interactively once `op-login` has run. Without it,
    authenticating `gh` is entirely on you — nothing here runs or checks it.
    One override: if `CLAUDE_GH_TOKEN` is set (by `source claude-gh-env`
    from `gt-ai-plugins/tools/claude-github-app`), `env.sh` exports it as
    `GH_TOKEN` *after* loading the op cache, so `gh` keeps acting as the
    `gravytrain-claude[bot]` GitHub App in child shells (Claude Code's Bash
    tool included) instead of falling back to your personal PAT.

    **Claude's 1Password service account (`AI Skills Access` vault).**
    Secrets that Claude Code skills need (the Tempo and Atlassian API keys
    used by the `gt-quotesearcher` plugin, for now) live in a dedicated
    `AI Skills Access` vault. A `Claude` 1Password service account has
    read-only access to it, and nothing else. Its token is the
    `Service Account Auth Token - Claude` item in `GT Digital`. There's no
    `:` in that name because 1Password secret references reject it.
    `op-env-vars.txt` exports the token as `CLAUDE_OP_SERVICE_ACCOUNT_TOKEN`,
    deliberately **not** as `OP_SERVICE_ACCOUNT_TOKEN`. The `op` CLI
    switches to a service account whenever that variable is set, so
    exporting it globally would lock every other `op` call (`op-login
    --refresh`, `ssh-login`, …) out of `Private`/`GT Digital`. A skill passes
    it for a single command instead, so it can read the vault without a
    1Password prompt:
    ```bash
    OP_SERVICE_ACCOUNT_TOKEN="$CLAUDE_OP_SERVICE_ACCOUNT_TOKEN" op read "op://AI Skills Access/Tempo API Key/credential"
    ```
    On WSL, the `~/.local/bin/op` wrapper adds `OP_SERVICE_ACCOUNT_TOKEN` to
    `WSLENV` when it's set, so it reaches `op.exe`. In that mode the wrapper
    also skips the `OP_ACCOUNT` pin, because the token already decides the
    account. `op-login` also exports the vault's keys directly
    (`TEMPO_API_KEY`, `ATLASSIAN_*`), so the service account route is only
    a fallback for skills. It shares `op-login`'s cache TTL, so once the
    cache expires it needs `op-login` again like everything else.

    **WSL vs macOS.** Same signed-binary story as `aws-vault` above: a
    Linux `op` CLI would be
    rejected by 1Password desktop's Authenticode check, so on WSL
    `op-login` — like `aws-vault` — shells out to the winget-installed
    `op.exe` through WSL interop rather than a Linux `op` binary (no extra
    install needed; `op.exe` is already installed by
    `run_once_0015-install-aws-vault.sh.tmpl` for the `AWS_VAULT_OP_VAULT_ID`
    lookup in item 17 above). On macOS it uses the brew-installed `op` CLI
    directly. Both need the same one-time **Settings → Developer →
    "Integrate with 1Password CLI"** toggle as `aws-vault` (item 17 above)
    — it gates `op` itself, not just the SDK integration aws-vault uses.

    **Usage:**
    ```bash
    op-login
    claude     # ANTHROPIC_API_KEY already set, no login prompt
    codex      # OPENAI_API_KEY already set, no login prompt
    snyk test  # SNYK_TOKEN + SNYK_CFG_ORG already set, no --org flag needed
    ```
    Every mapped var is fetched via a single `op inject` call built from
    the whole manifest, rather than one `op read` per line — each
    `op(.exe)` invocation is a fresh process that can re-trigger
    1Password's unlock prompt (same limitation documented under "Reducing
    1Password prompts" in item 17 above), so N entries still only cost one
    prompt, not N.

    **Partial failures.** A single batched `op inject` fails outright if
    even one referenced item/field has since been renamed or deleted — with
    no fallback that would mean one bad manifest line breaking every
    credential, including ones that are still fine. So if the batched call
    fails, `op-login` automatically retries by resolving each manifest line
    individually via `op read`, exporting whatever does resolve and
    printing a warning per line that doesn't — at the cost of one 1Password
    prompt per entry instead of one shared prompt, since that's now N
    separate `op(.exe)` processes.

    **Cached across shells.** Every new terminal tab is a new shell, and a
    1Password prompt per tab gets old fast. So a fully successful `op-login`
    writes the `export` lines it just ran to `~/.cache/op-env-cache-<stamp>`
    (mode `0600`), and `aws-login` (item 17) writes the credentials it
    exported, plus `AWS_ACCOUNT_ID` and the profile name, to
    `~/.cache/aws-login-cache-<stamp>`; the stamp names the account profile
    (item 34). Every new shell re-loads whichever cache is
    younger than `DOTFILES_CACHE_TTL` (from `credential_cache_hours` in
    `.chezmoidata/dotfiles.yaml`, default 4h; a `DOTFILES_CACHE_TTL` already
    in the environment wins, and it should stay <= 12h, the lifetime of the
    AWS credentials) and deletes stale ones — no `op`/`aws-vault` call, so
    no prompt. `op-login`/`aws-login <profile>` themselves reuse a fresh
    cache too (`aws-login` only for the *same* profile; `op-login` ignores
    a cache older than `op-env-vars.txt`, so a newly added line is
    resolved); `--refresh`/`-f` forces a real login, and `aws-logout`
    clears the AWS side. A partially failed `op-login` fallback is not
    cached, so the next run retries whatever failed. The values are
    plaintext on disk for the window, but they're already plaintext in
    `env`. CodeArtifact tokens already had their own 12h file cache
    (`~/.cache/codeartifact-token-<profile>-<domain>-<stamp>`); new shells now also
    export those straight into their env vars at startup, so npm works
    without an `aws-login`.

    **Blank defaults.** Every variable named in `op-env-vars.txt`, and every
    CodeArtifact token variable from `.codeartifact`, is exported *empty* if
    it's otherwise unset (never overwriting a real value). Tools that expand
    them unconditionally — npm's `${CODEARTIFACT_AUTH_TOKEN}` placeholder in
    `.npmrc` — then no longer fail in projects that never needed the
    credential. The reminder below still fires for blank values.

    **Forgetting to run it.** Neither `op-login` nor `aws-login` (item 17)
    auto-run at shell startup — both can trigger a 1Password unlock prompt,
    and `aws-login` additionally cascades into `codeartifact_auth`/
    `ecr_auth` (a `docker login`, `npm config` writes), which is too
    disruptive to fire on every new terminal; `aws-login` also has no sane
    default `<profile>` to auto-run with. Instead, `dot_zshrc.tmpl` defines
    `dotfiles-login-reminder`, run once automatically at the end of every
    new shell's startup: it checks whether the vars in
    `op-env-vars.txt` are already set and whether `AWS_ACCOUNT_ID` is set,
    and prints a one-line reminder for whichever is missing. It only reads
    state already in the environment/on disk — no 1Password or AWS calls of
    its own — so it costs nothing and never blocks shell startup. It also
    always prints a reminder to run `help` (item 22) to see the full list of
    dotfiles-provided commands.
19. **AWS default region** —
    [`dot_aws/config.tmpl`](../dot_aws/config.tmpl) → `~/.aws/config`, with a
    single `[default]` section setting `region` from `.chezmoidata/
    dotfiles.yaml`'s `aws.default_region` (currently `eu-west-2`). Note this
    only covers the `[default]` profile — named profiles (including
    aws-vault ones) don't inherit region from it. The fix that actually
    covers "any profile missing a region" — the one that fixes AWS SDK
    errors like `STS: GetSessionToken ... Missing Region` — is
    `dot_zshrc.tmpl` exporting `AWS_REGION`/`AWS_DEFAULT_REGION` from the
    same data value; the SDK falls back to those regardless of which
    profile is active. **This only covers tools run from inside WSL**
    (Linuxbrew's `aws`, etc.) — WSL does **not** forward exported shell
    variables to invoked Windows processes by default (that needs the
    variable explicitly listed in `WSLENV` with the `/u` flag, which isn't
    set up here), so this export is invisible to `aws-vault.exe` even when
    it's launched from a WSL shell via the `aws-vault()` function. The
    actual fix for anything Windows-native — `aws-vault.exe`, `aws.exe`, or
    any other AWS tooling, whether invoked through WSL interop or directly
    from a native PowerShell/Windows Terminal session — is a **persistent
    Windows user environment variable**, set once in PowerShell:
    ```powershell
    [Environment]::SetEnvironmentVariable("AWS_REGION", "eu-west-2", "User")
    [Environment]::SetEnvironmentVariable("AWS_DEFAULT_REGION", "eu-west-2", "User")
    ```
    This persists to the Windows user environment (registry-backed, same
    effect as `setx` but without `setx`'s 1024-character value-length
    trap) — it takes effect in *new* terminal sessions, not the one you run
    it in. Change the region in one place
    (`.chezmoidata/dotfiles.yaml`) for the WSL side; this PowerShell
    command has no config file to read from, so keep the value in sync by
    hand if it ever changes.

    **Heads up if `~/.aws/config` already has content** (e.g. a
    `[profile ...]` block with `role_arn`/`mfa_serial` you set up by hand
    or via `aws-vault add`): chezmoi fully owns and overwrites this file
    once it's managed, so anything not captured in
    `dot_aws/config.tmpl` will be wiped on the next apply. If that applies
    to you, either paste the existing file's content so it can be folded
    into the template, or run `chezmoi add ~/.aws/config` yourself first to
    pull the current state into the source repo before it gets templated
    over.
20. **Handoff: shell and chezmoi both move under Homebrew** — both `zsh`
    (step 1) and `chezmoi` (bootstrapped via curl, see "Quick start" in the
    README) are installed before Homebrew exists on a fresh machine, since
    each solves its own chicken-and-egg problem (a shell to `chsh` into;
    a tool to run this whole apply in the first place). Once step 3 has
    installed Homebrew/Linuxbrew, these two last steps install the brew
    formulas for both and re-point `chsh`/remove the curl-installed binary
    accordingly, so from then on `brew upgrade` keeps both current — no
    separate update path to remember. Both run last on the *same* `chezmoi
    apply`, no second apply required.
21. **`connect-to-aws-jump-server.sh`** —
    [`dot_local/bin/executable_connect-to-aws-jump-server.sh.tmpl`](../dot_local/bin/executable_connect-to-aws-jump-server.sh.tmpl)
    → `~/.local/bin/connect-to-aws-jump-server.sh`, opens an SSH tunnel
    (`127.0.0.1:3306` locally) through the Gravytrain jump box to a given
    system's RDS cluster for a given stage, for connecting a local MySQL
    client to a database that's otherwise only reachable from inside the
    VPC:
    ```bash
    connect-to-aws-jump-server.sh <triton|kgm> <dev|staging|prod> <jump-box-ip>
    ```
    The jump box is started on demand and has no fixed IP, so that's still a
    required argument. The RDS cluster **endpoint** is no longer hardcoded,
    though: each stage's cluster identifier
    (`<stage>-<system prefix>-<random suffix>`, e.g.
    `prod-gt-triton-core-database-coredatabasecluster-0ee0jjp507zm`) carries
    an opaque, cluster-generated suffix that would silently go stale if the
    cluster were ever recreated (snapshot restore, Terraform/CDK rebuild),
    so the script instead looks it up at connect time via `aws rds
    describe-db-clusters`, matching on the stable `<stage>-<system prefix>`
    prefix. The system -> prefix mapping lives in `rds.systems` in
    `.chezmoidata/dotfiles.yaml` (`triton: gt-triton-core-database`, `kgm:
    kgm-broker-centre-databas`), not in the script, so adding a third system
    later is a one-line data change rather than a script edit. The jump
    box's SSH login user is likewise data-driven (`rds.jump_user`), not
    hardcoded. Requires AWS
    credentials already in the shell — run `aws-login <profile>` first; the
    script checks for these and exits with a clear message rather than a raw
    AWS SDK error if they're missing.

    The same SSH connection also forwards Redis (`127.0.0.1:6379`) to the
    stage's standalone ElastiCache cluster, found the same way via `aws
    elasticache describe-cache-clusters` and a `<stage>-<prefix>` match,
    with the prefix per system in `redis.systems` in
    `.chezmoidata/dotfiles.yaml`. A system with no prefix, or no/ambiguous
    match, only produces a warning — the database tunnel still comes up.

    `~/.local/bin` (where this and other chezmoi-managed scripts live) is
    not on `PATH` by default in a non-login zsh shell — that's a
    `.profile`/POSIX-sh convention, and zsh doesn't source `.profile` —
    so `dot_zshrc.tmpl` adds `export PATH="$HOME/.local/bin:$PATH"`
    explicitly near the top. **Requires a new terminal (or `exec zsh`) after
    the first `chezmoi apply` that adds this** — an already-open shell keeps
    its original `PATH` from before the export existed.
22. **Aliases** — a small "Aliases" block at the bottom of `dot_zshrc.tmpl`:
    - `docker-update-images` — re-pulls every image currently present
      locally (by repository:tag), picking up upstream updates for tags like
      `:latest` that don't otherwise get refreshed automatically.
    - `docker-prune-all` — `docker system prune --volumes -f`, reclaims
      disk space from stopped containers/dangling images/unused volumes.
    - `aws-login-gravytrain` — plain alias for `aws-login gravytrain` (item 17),
      the profile used day to day.
    - `login-all [--refresh]` — runs `op-login` and `aws-login` for the shell's
      account profile (item 34; Gravytrain by default);
      SSH uses 1Password directly unless `ssh-login` is explicitly run.
      Both commands keep their own caches, and one failure doesn't skip the
      other. A cold start may prompt per process.
    - `gradle-refresh-dependencies` — `./gradlew --refresh-dependencies
      clean build`, skipping `test` always. This is a **function, not a
      plain alias**, because `checkstyle*`/`spotbugs*` tasks should only be
      excluded (`-x`) if the project actually applies those plugins —
      excluding a task that doesn't exist fails the entire build. So it
      first runs `./gradlew tasks --all -q`, greps for anything matching
      `^(checkstyle|spotbugs)[A-Za-z0-9]*` (covers every source set —
      `checkstyleMain`, `spotbugsIntegrationTest`, whatever exists — not
      just the two most common), and only passes `-x` for tasks that showed
      up in that list. On a project with neither plugin, it degrades to a
      plain `--refresh-dependencies clean build -x test`.
    - `gradle-show-dependency-updates` — `./gradlew --refresh-dependencies
      dependencyUpdates` (the `com.github.ben-manes.versions` plugin).
    - `npm-recreate-package-lock` — blows away `package-lock.json` and
      `node_modules/` and reinstalls from scratch; useful when the lockfile
      itself seems to be the source of a dependency problem.
    - `git-fetch-all`/`git-cleanup-all` — run `git fetch --all --tags
      --force --prune --prune-tags`/`git gc --aggressive` respectively in
      every repo directly under `~/projects`, or `~/projects-<profile>` in
      another account profile (where item 24's clone script
      puts them, one directory per repo, no nesting). Best-effort, not
      all-or-nothing — each repo runs in its own subshell, so a failure in
      one doesn't abort the rest or leave the calling shell's `cwd` changed.
      An empty or missing folder is a silent no-op rather than an
      error.
    - `delete-zone-identifiers` — WSL only (rendered only when the kernel
      release contains `microsoft`). Windows leaves a
      `<file>:Zone.Identifier` sidecar (mark-of-the-web) next to files
      copied into WSL; this recursively deletes them from the current
      directory, printing each one removed.
    - `kgm-connect-to-jump-server`/`triton-connect-to-jump-server` — thin
      wrappers around item 21's `connect-to-aws-jump-server.sh` that fix the
      `<system>` argument (`kgm`/`triton` respectively), taking
      `<stage> <jump-box-ip>` as their own two arguments. **Functions, not
      aliases** — a plain `alias x='cmd ${1} ${2}'` can't take arguments at
      all; `$1`/`$2` in an alias body resolve against the *invoking shell's*
      positional parameters (usually empty), not whatever follows the alias
      on the command line, so the original `alias
      kgm-connect-to-jump-server='connect-to-aws-jump-server.sh kgm ${1}
      ${2}'` would always call the script with two empty arguments.
    - `_rsync-to-dev <host> <dest> <owner> <src files/globs...>` — shared
      helper behind every `*-dev-copy-qe-jars`/`*-dev-copy-qe-*` function
      below (same "private helper, `_`-prefixed, not listed in `help`"
      pattern as `_git_all_projects`). The `ubuntu` identity used for every
      server here can't write into another user's home directory, so the
      remote rsync receiver and permission updates run with
      `sudo -n -u <owner>` as the destination owner, not as root. The remote
      `ubuntu` account must be allowed to run rsync, find and chmod this way
      without prompting (through sudoers or a valid sudo timestamp). This is
      also important for destinations such as `gtconf`: it is a symlink
      owned by `dev-java-engine-user`, and rsync refuses to follow a
      destination symlink owned by a different user when its receiver runs
      as root. Running the receiver as the link owner keeps that protection
      enabled; the helper does not use `--insecure-links`.

      Syncing directly against the real destination lets rsync skip
      unchanged files and, via `--delete`, remove files no longer part of the
      local source. This option is limited to destinations these functions
      manage exclusively. The local source globs are symlinked into one
      staging dir first — `--copy-links` makes rsync follow them and transfer
      real content, directories included — because `--delete` only prunes
      extraneous files when syncing a whole directory, not an explicit list
      of individual files/globs. Empty or missing sources fail before rsync
      runs, preventing an empty source set from deleting destination content.
      SSH uses `ControlMaster`/`ControlPersist`. On WSL the helper refuses to
      run unless `ssh-login` is active (`DOTFILES_SSH_USE_LOCAL_AGENT=1`):
      over Windows SSH, large transfers lost bytes in the WSL↔Windows pipe
      (`write failed 11: Resource temporarily unavailable`, then rsync's
      `Invalid block length ... protocol incompatibility`), so it uses Linux
      SSH with the local agent.

      The rsync itself passes `--no-perms --no-owner --no-group`, so local
      staging metadata cannot be applied to the destination. New files are
      owned by the destination user; the follow-up `find` addresses
      `<dest>/.` as that user (so a destination symlink resolves without
      privileged traversal) and sets modes to 775 for directories and 664
      for files. The remote command first changes to `/`: SSH starts in
      `ubuntu`'s home, which the destination user may not be allowed to
      enter, and `find` otherwise fails while trying to use or restore that
      inherited working directory. No root `chown` is needed. Files already
      owned by a different user or not writable by the target user can still
      make a transfer fail and need server-side correction. The helper cleans
      up its staging directory and returns rsync/permission failures; the
      combined `bi`/`qs` deploy commands stop at the first failure.
    - `bi-dev-copy-qe-jars`/`qs-dev-copy-qe-jars` — copy freshly built
      `target/*.jar` and `target/dependency/*.jar` from
      `~/projects/(bi|qs)-quote-engine` to that system's `*-app-dev` server's
      `/home/dev-java-engine-user/tomcat/lib`, via `_rsync-to-dev`.
    - `bi-dev-copy-qe-properties`/`qs-dev-copy-qe-properties` — copy that
      system's dev Tomcat config from
      `~/projects/sysadmin-tools/tomcat/application-configs/(bedfords|quotesearcher)-dev`
      to that system's `*-app-dev` server's `/home/dev-java-engine-user/gtconf`,
      via `_rsync-to-dev`. `bedfords`/`quotesearcher` are
      `sysadmin-tools`'s own internal names for the two systems — not the
      same `bi`/`qs` prefix used everywhere else in this file, so the
      function itself translates one to the other.
    - `bi-dev-copy-qe-catalina`/`qs-dev-copy-qe-catalina` — copy that
      system's dev Tomcat `bin/` and `conf/` from
      `~/projects/sysadmin-tools/tomcat/catalina/(bedfords|quotesearcher)-dev`
      to that system's `*-app-dev` server's
      `/home/dev-java-engine-user/tomcat/{bin,conf}`, via `_rsync-to-dev`
      (one call per directory, so `--delete` prunes stale files within
      `bin/` and `conf/` only). The source is a full `CATALINA_BASE`
      skeleton, but only `bin/` and `conf/` are configuration — `lib/`
      belongs to the jars function (a `--delete` sync from the skeleton's
      empty `lib/` would wipe the deployed jars), and
      `logs`/`temp`/`work`/`webapps` are runtime state, never touched.
    - `bi-dev-copy-qe-web`/`qs-dev-copy-qe-web` — copy
      `~/projects/(bi|qs)-quote-engine/src/main/webapp` to that system's
      `*-app-dev` server's `public_html`, via `_rsync-to-dev`. The owning
      user (and so the destination path and rsync/post-sync permission user)
      differs per system: `dev-securequotedirect` for `bi`,
      `dev-quotesearcher` for `qs` — again, not the `bi`/`qs` prefix, so
      hardcoded per function rather than derived.
    - `bi-dev-copy-qe-all`/`qs-dev-copy-qe-all` — call that system's
      catalina, properties, jars and web functions above in that order
      (config before the jars that depend on it), chained with `&&` so the
      first failure stops the rest.
    - All of the above target `*-app-dev` — hostnames come from `servers` in
      `.chezmoidata/dotfiles.yaml` (`bi-app-dev`/`qs-app-dev`), never
      hardcoded.
    - Direct server SSH aliases — one `alias <name>='ssh ubuntu@<host>'` per
      entry in `servers` in `.chezmoidata/dotfiles.yaml` (a flat name ->
      hostname map), generated via a `{{ range }}` rather than hardcoded, so
      adding a server is a one-line data change. All reachable as `ubuntu`
      using whichever key the 1Password SSH agent offers (item 16) — no
      per-server user or identity file.
    - `help` — prints this whole list (everything above except `ll`, which
      is a plain `ls` convenience alias, not a dotfiles feature) plus the
      current `servers` names, so it's discoverable without reading
      `dot_zshrc.tmpl` directly. The server part is generated the same way
      the aliases themselves are, so it can't drift out of sync with
      `.chezmoidata/dotfiles.yaml`; the rest of the list needs updating by
      hand whenever a function/alias here changes (see CLAUDE.md).

23. **Git config** — [`dot_gitconfig.tmpl`](../dot_gitconfig.tmpl) →
    `~/.gitconfig`, currently just:
    ```ini
    [core]
      autocrlf = false
    ```
    `false`, not `true` — `autocrlf true`'s whole job is converting LF to
    CRLF on checkout and back on commit, which matters when Windows-native
    tools/editors are writing CRLF into files. Nothing in this setup does
    that any more (per the "do real dev inside WSL/macOS" premise this repo
    is built from); `true` here would just add a redundant, occasionally
    surprising conversion step on top of nothing that needs converting.
    Each repo's own `.gitattributes` (`* text=auto eol=lf`, already the
    convention in this repo — see [`.gitattributes`](../.gitattributes) here
    as an example) is the actual enforcement backstop, checked in and
    applied regardless of the cloning machine's global git config;
    `autocrlf false` here just stops git's own global behaviour from
    fighting that per-repo setting.

    **`core.sshCommand`** routes every ssh git invokes through
    [`dot_local/bin/executable_git-ssh-with-agent.tmpl`](../dot_local/bin/executable_git-ssh-with-agent.tmpl)
    (→ `~/.local/bin/git-ssh-with-agent`) instead of calling `ssh` directly.
    This is the fix that actually solves an IDE's git integration (IntelliJ,
    VS Code) getting `Permission denied (publickey)` on WSL —
    `/etc/environment` covers everything that inherits environment
    normally, but IntelliJ's WSL support invokes git via
    `wsl.exe -d <distro> -e git ...`, which execs straight into `git` rather
    than going through a login shell. That skips PAM entirely, so neither
    `~/.zshrc`'s export nor `/etc/environment` ever reaches that process —
    confirmed empirically: `wsl.exe -e printenv SSH_AUTH_SOCK` came back
    empty even with `/etc/environment` correctly set,
    while `wsl.exe -e printenv HOME` returned correctly, isolating the gap to
    environment propagation specifically. `core.sshCommand` sidesteps the
    whole problem: git always calls the wrapper, and the wrapper sets
    the agent itself — via the same
    [`.chezmoitemplates/ssh-agent-sock.sh.tmpl`](../.chezmoitemplates/ssh-agent-sock.sh.tmpl)
    snippet steps 15/24 use — then `exec`s `ssh` (local agent) or Windows'
    signed `ssh.exe` (1Password), so it works no matter how
    git itself was launched, without depending on any inherited environment
    at all. Verified by replicating IntelliJ's exact invocation from Windows:
    ```bash
    wsl.exe -d <distro> --cd <project-dir> -e git fetch origin --prune
    ```

    That fix covers SSH *transport* only. Commit signing (below) hits the
    identical `wsl.exe`-bypasses-PAM gap through a completely separate git
    code path — `ssh-keygen -Y sign`, not `ssh` — so `core.sshCommand` alone
    still left IntelliJ commits failing with `Couldn't get agent socket? /
    fatal: failed to write commit object`. See `gpg.ssh.program` under
    "Commit signing" below for the matching fix.

    Git owner entries in `.chezmoidata/dotfiles.yaml` now configure transport
    authentication, commit author name/email and signing together. Each
    `git.ssh_accounts` item requires `github_owner`, `name`, `email`, and
    `ssh_key_fingerprint`; an optional `signing_key_fingerprint` selects a
    separate signing key, otherwise the authentication fingerprint is used
    for signing too. `git.default_ssh_owner` (`gravytrain-willisa`) supplies
    the profile for unlisted owners or repositories without a matching
    GitHub remote. `nemiseph` and `AW-Commerce` use the personal profile.

    Apply generates one identity file per owner under
    `~/.config/git/identities/` and an unconditional include for the default
    profile. `includeIf "hasconfig:remote.*.url:..."` rules select a profile
    from canonical `git@github.com:owner/`,
    `ssh://git@github.com/owner/`, or `https://github.com/owner/` remote URLs;
    transport rewrites do not alter the stored URL. In the folder of an
    account profile with a `git_owner` (item 34), that owner's identity is the
    fallback instead of the default one. If several configured
    owners appear among a repository's remotes, all matching includes apply;
    the later matching non-default owner in the YAML list wins, regardless of
    whether the default owner's remote also matches. Repository-local
    `user.name`, `user.email`, or `user.signingkey` settings take precedence.
    Owner spelling is case-sensitive, duplicate owners are rejected
    case-insensitively, and unlisted owners use the default profile.

    **No HTTPS where an account matters.** Over HTTPS the system keychain
    picks the GitHub account, not the repository's owner. So the configured
    owners' `https://github.com/` URLs are rewritten to SSH, and a general
    `pushInsteadOf` sends every other push to GitHub over SSH as well. Reading
    other repositories over HTTPS is deliberately left alone rather than
    blocked (`protocol.https.allow = never` would do that): Homebrew's taps,
    nvm, editor and agent plugins, and public clones all use it. A URL with a
    token in it (`https://x-access-token:...@github.com/`) isn't matched
    either. Nor is a separate push URL that someone set to HTTPS
    (`git remote set-url --push`), because Git only applies `pushInsteadOf` to
    remotes without one; those of the configured owners do become SSH.

    `git.sign_commits: true` enables SSH signing for every commit. Each
    generated profile points `user.signingkey` to a public key named from its
    fingerprint in `~/.config/git/signing_keys/`; the private key stays in
    the 1Password agent. After apply, `git-signing-key-refresh` reads the
    selected agent's public-key list, requires exactly one match per
    configured signing fingerprint, caches only public keys, and regenerates
    `~/.config/git/allowed_signers` for local verification. Apply attempts the
    same refresh, but a locked/unavailable agent does not abort setup; unlock
    1Password and retry the command. Missing or duplicate keys fail closed,
    and signing never falls back to another account's key. On WSL, direct
    mode reads from Windows `ssh-add.exe`; on macOS it reads from `ssh-add`.
    The explicit `ssh-login` local-agent fallback only loads the work key, so
    personal Git signing requires direct 1Password mode.

    To add an account, add the owner, author name/email, and verified
    authentication fingerprint to `git.ssh_accounts`, then make sure the key
    is available through the agent. If signing uses another key, add its
    fingerprint as `signing_key_fingerprint`. Register every signing key in
    GitHub → Settings → SSH and GPG keys → **New SSH key**, selecting **Key
    type: Signing Key**. If the agent was unavailable during apply, run
    `git-signing-key-refresh` after unlocking it. Set `git.sign_commits: false`
    or omit `sign_commits` to disable the generated signing configuration.

    **`gpg.ssh.program`** points at
    [`dot_local/bin/executable_git-ssh-sign-with-agent.tmpl`](../dot_local/bin/executable_git-ssh-sign-with-agent.tmpl)
    (→ `~/.local/bin/git-ssh-sign-with-agent`) instead of calling
    `ssh-keygen` directly — the same fix as `core.sshCommand` above, just for
    signing instead of transport. Signing runs `ssh-keygen -Y sign`, which
    reads `SSH_AUTH_SOCK` straight from the process environment; IntelliJ's
    WSL git integration launches git via `wsl.exe -e`, skipping PAM the same
    way it does for fetch/push, so without this wrapper a commit fails with
    `Couldn't get agent socket? / fatal: failed to write commit object` even
    though the transport fix already has fetch/push working. The wrapper
    reuses the same
    [`.chezmoitemplates/ssh-agent-sock.sh.tmpl`](../.chezmoitemplates/ssh-agent-sock.sh.tmpl)
    snippet, then uses native `ssh-keygen` or Windows `ssh-keygen.exe` on WSL.
    Verify the same way — replicate
    IntelliJ's exact invocation:
    ```bash
    wsl.exe -d <distro> --cd <project-dir> -e git commit --allow-empty -m "test"
    ```

    Signing and verifying are separate halves. The refresh command writes
    `~/.config/git/allowed_signers`, pairing each configured commit email
    with its verified public signing key and scoping it with
    `namespaces="git"`; `dot_gitconfig.tmpl` points
    `gpg.ssh.allowedSignersFile` at that generated file.

    What that actually changes is **trust**, not whether signing happened:

    | | `%G?` | `git verify-commit` |
    |---|---|---|
    | key listed in allowed_signers | `G` (good) | passes |
    | key absent, or file not configured | `U` (untrusted) | exits non-zero |

    Worth knowing before trusting a spot-check: **`git log
    --show-signature` prints `Good signature` in both rows** — an untrusted
    signature only loses its principal name, it isn't labelled as untrusted.
    `git verify-commit` and `%G?` are the signals that actually
    discriminate:
    ```bash
    git log -1 --format=%G?      # G = good and trusted, U = good but untrusted
    ```

    The generated allowed-signer principal is the profile's `email`, paired
    with its configured signing key. Keep the GitHub account's verified email
    aligned with the profile so the local signing identity is meaningful.

    All of this is purely local — **GitHub's "Verified" badge is independent
    of it** and comes from step 3 above. Commits can verify cleanly here and
    still show as Unverified on GitHub until the key is added a second time
    as a Signing Key, which looks like a signing failure but isn't one.
24. **Clone git repos** —
    [`dot_config/dotfiles/git-repos.txt`](../dot_config/dotfiles/git-repos.txt)
    lists **full SSH clone URLs**, one per line (e.g.
    `git@github.com:Gravytrain-UK/gt-front-end-utils.git`) — not just
    GitHub's `<org>/<repo>` shorthand, so this supports any host (GitLab,
    Bitbucket, self-hosted) on the same list, not only GitHub;
    [`run_onchange_0018-clone-git-repos.sh.tmpl`](../run_onchange_0018-clone-git-repos.sh.tmpl)
    clones each one into its own directory under `~/projects/` (every other
    account profile's `git-repos-<profile>.txt` into `~/projects-<profile>/`,
    item 34), named from
    the URL's last path segment with any `.git` suffix stripped, e.g.
    `~/projects/gt-front-end-utils`. Same manifest pattern as the other
    `run_onchange_*` steps — add a line, `chezmoi apply`, only the new repo
    gets cloned. Skips a repo entirely if its destination directory already
    exists — re-cloning into an existing directory just fails outright, and
    this manifest is additive-only like the others (it doesn't pull/update
    existing checkouts, delete one if its line is removed, or otherwise
    touch a repo it's already cloned).

    Clones over **SSH**, not `gh repo clone` — this deliberately doesn't
    depend on the `gh` CLI being authenticated at all, and wouldn't even
    apply to a non-GitHub host anyway. SSH auth goes through the 1Password SSH agent
    (via Windows' `ssh.exe` on WSL) from "1Password as SSH vault" above, which is already required
    for any git push/pull regardless of host, so cloning works the moment
    that's set up.

    The non-interactive script sets `GIT_SSH_COMMAND` to the same installed
    wrapper and supplies the owner rewrites explicitly, even on first apply.
    Each GitHub connection checks its own key; unrelated hosts do not require
    the work GitHub key. A failed script is retried on the next apply.

    An individual `git clone` failure is **non-fatal**
    within the loop (`|| echo "Failed to clone ... — skipping" >&2`,
    matching the other manifest-driven scripts): one failure doesn't abort
    the rest of the list. `git clone` cleans up its own partial directory on
    failure, so a skipped repo doesn't leave a stub that the "already
    cloned" check would later mistake for a real checkout. The script does
    still exit non-zero at the very end if any clone failed, though, so
    chezmoi retries it on the next apply instead of that repo staying
    silently uncloned until `git-repos.txt` itself happens to change again.

    Cloning from a host never connected to before (a Beanstalk/GitLab/
    self-hosted server, say — not just GitHub) hits SSH's first-connection
    prompt: `The authenticity of host '...' can't be established ... Are
    you sure you want to continue connecting (yes/no/[fingerprint])?` —
    which blocks forever in a non-interactive script, since there's no
    stdin to answer it. This is handled globally now via
    `StrictHostKeyChecking accept-new` in item 16's `~/.ssh/config`
    (previously scoped to just this script via `GIT_SSH_COMMAND`, now
    covers plain interactive `ssh` too) — auto-trusts a host on first
    connection and adds it to `~/.ssh/known_hosts`, same as manually typing
    `yes` once, without disabling verification against that stored key on
    *later* connections, unlike `StrictHostKeyChecking=no`.

    `git-repos.txt` and the manifest of images/repos elsewhere in this repo
    (`docker-images.txt`, etc.) reflect real internal infrastructure — keep
    this dotfiles repo **private**.

    **Beanstalk -> GitHub migrations** —
    [`dot_config/dotfiles/beanstalk-github-migrations.txt`](../dot_config/dotfiles/beanstalk-github-migrations.txt)
    lists `<beanstalk clone URL> <github clone URL>` pairs, one per line,
    for repos mid-migration off Beanstalk. The same script, right after the
    clone loop above, handles each pair once its beanstalk URL has actually
    been cloned (the clone itself still comes from `git-repos.txt`, same as
    any other repo — this manifest never clones anything itself): renames
    the checkout's `main`/`master` branch to `<branch>-beanstalk`, renames
    `origin` to `beanstalk`, then adds a fresh `origin` pointing at the
    GitHub URL — so `origin` always means "where we push now" and the
    Beanstalk history stays reachable under the old remote name rather than
    being lost. Idempotent (skips a repo that already has a `beanstalk`
    remote) and skips a repo not yet cloned, rather than failing either way.
    Once a repo's migration is finished and GitHub is the sole source of
    truth, remove its line here — this manifest is for the transition only.
25. **`update-all`** — a `dot_zshrc.tmpl` function that updates everything
    this setup depends on in one go (native Windows has a PowerShell
    counterpart, see item 29):
    ```bash
    update-all
    ```
    Runs, in order: `chezmoi update` (pulls and applies the dotfiles repo,
    re-triggering any `run_onchange_*` scripts whose manifest changed
    upstream); `brew update && brew upgrade -y` followed by `brew cleanup`
    (Homebrew/Linuxbrew formulas, then removes old formula versions and
    clears brew's download cache — otherwise both just accumulate
    indefinitely); on Linux only (no apt on macOS) `sudo apt update && sudo
    apt upgrade -y` followed by `sudo apt autoremove -y && sudo apt clean`
    (same idea — drops packages no longer needed by anything installed, then
    clears `/var/cache/apt/archives`); `update-node --all`, which installs the
    newest patch of each Node version in `nvm-versions.txt` (also runnable
    standalone, default-marked version only without `--all`), migrating the
    old patch's global packages, pinning `nvm alias default` to the exact
    installed patch (every run, so drift is corrected), re-enabling corepack and re-running the
    `.nvmrc` chpwd hook so the current shell switches immediately (`.nvmrc` is
    never cached, so nothing else needs refreshing); npm globals, once per Node version in
    `nvm-versions.txt` (each has its own global `node_modules`) — runs
    `npm-check-updates` (`ncu -g --target minor -u`) to auto-apply anything
    that isn't a semver-major bump, then a plain `ncu -g` to print any
    remaining (necessarily major) updates for a human to apply by hand,
    since a major bump can change a CLI's own behavior; skips any Node
    version that doesn't have `npm-check-updates` installed (only installed
    on Node >=22 per `node-globals.txt`) rather than erroring; and finally
    `sdk selfupdate && sdk update` (SDKMAN's own updater, plus refreshing its
    candidate metadata); on Linux only, `t3 update` (item 33); `update-python --all` (also runnable standalone,
    default-marked line only without `--all`), which first refreshes pyenv's
    own list of known releases — `brew upgrade pyenv` when Homebrew manages
    it, otherwise `pyenv update` (the plugin the `pyenv.run` installer adds);
    without it a pyenv installed months ago never sees a newer patch — then
    moves each minor line of `pyenv-versions.txt` to the newest patch
    (never to an older one, if the installed patch is newer than pyenv's
    list; an exact line stays put), upgrades pip in each version with
    `python -m pip install --upgrade`, and for the `default` line points
    `pyenv global` at it and upgrades each `pip-packages.txt` package there,
    one at a time — which also installs them into a brand-new patch, the
    same job `--reinstall-packages-from` does for Node. Item 13's script only
    re-runs when a manifest changes, and installing an already-installed
    package is a no-op, so nothing else ever upgrades them; unlike npm
    globals there's no major-version hold-back, same as brew. Old patches
    stay installed (`pyenv uninstall <version>`); and, on WSL only, re-downloading the JRebel agent
    (see item 28) via the same `.chezmoitemplates/jrebel-install.sh.tmpl`
    snippet its install script uses — there's no local version pinned to
    bump, since the download URL is zeroturnaround's rolling "stable" zip.
    **Deliberately no `sdk upgrade`** — unlike brew/apt, SDKMAN candidate
    versions are pinned in `sdkman-packages.txt` (same `default`-marker
    convention as `nvm-versions.txt`/`pyenv-versions.txt`), not left to
    "whatever's newest." `sdk upgrade` doesn't just bump patch versions, it
    can also prompt to switch your local default to upstream's current
    recommendation, and auto-answering that prompt (rather than skipping
    the command) silently pulled in a completely different JDK
    vendor/version than the one pinned here — see item 6. Bump the version
    in `sdkman-packages.txt` instead, same as any other manifest in this
    repo. On WSL only, also runs `winget.exe upgrade --id ...` for each of
    the CLI packages this setup installs via winget
    (`Starship.Starship`, plus the `winget.aws_packages` list in
    `.chezmoidata/dotfiles.yaml` — `ByteNess.AWSVault`, `Amazon.AWSCLI`,
    `Amazon.SAM-CLI`, `AgileBits.1Password.CLI`, the same list item 15's
    script installs — see items 15 and 19), plus every `winget` ID in
    `desktop_apps` (item 32) — these are
    Windows-native binaries outside WSL's brew/apt, so nothing above this
    step ever touches them, and they'd otherwise silently drift out of
    date (observed in practice: a Windows-side AWS CLI several patch
    versions behind the WSL-side one). Deliberately scoped to just these
    IDs rather than `winget upgrade --all`, which would also upgrade
    unrelated Windows apps the user installed themselves; `|| true` per
    ID since `winget upgrade --id` exits non-zero when a package is
    already current, which shouldn't stop the rest of the loop or
    `update-all`. Ends with `exec zsh`, since `chezmoi update` can change
    `dot_zshrc.tmpl` itself and this shell's already-running zsh process
    won't pick that up otherwise. Deliberately a manually-invoked function,
    not a background cron/launchd job like the
    cross-platform dev setup doc's §4 suggests — `sudo apt upgrade` wants
    your password and `sdk upgrade` can prompt per-candidate, so unattended
    automation would either hang waiting for input or silently skip those
    prompts. Scheduling this (launchd on macOS, a shell-startup staleness
    check on WSL) is still open — see the doc's §4 if that's wanted later.
26. **`/tmp` on disk, and its cleanup (WSL only)** —
    [`run_onchange_0023-configure-tmp-cleanup-timer.sh.tmpl`](../run_onchange_0023-configure-tmp-cleanup-timer.sh.tmpl)
    keeps `/tmp` from taking WSL down. Skipped if this WSL instance hasn't
    opted into `systemd=true` in `/etc/wsl.conf`.

    - **On disk.** Ubuntu mounts a tmpfs on `/tmp`, so everything there uses
      WSL's memory, up to half of it, and a few agents with worktrees and
      package stores in their scratch folders can use gigabytes. The script
      masks `tmp.mount`, so from the next `wsl --shutdown` `/tmp` is an
      ordinary folder. `D /tmp` in `/etc/tmpfiles.d/tmp.conf` still empties it
      at each start. WSLg's `/tmp/.X11-unix` is mounted by a unit WSL
      generates to run after that. To undo: `sudo systemctl unmask tmp.mount`,
      then `wsl --shutdown`.
    - **Every 15 minutes** `systemd-tmpfiles-clean.timer` removes files unused
      for 2 days (upstream: daily, 10 days). No shorter: on disk a file's
      access time can lag by 24 hours. The same run removes known rebuildable
      caches (pnpm, Jest and Node caches, `clickup-sync-*`) idle for 4 hours.
      The drop-in sets `OnBootSec` again because an empty assignment to any
      `On…Sec=` clears *all* of a timer's triggers: an earlier version reset
      only `OnUnitActiveSec`, which counts from the last run, so the timer
      never ran at all.
    - **Every minute** `dotfiles-tmp-guard`
      ([source](../.chezmoitemplates/dotfiles-tmp-guard.sh)) checks how full
      `/tmp` is: space, inodes, and its size against `wsl.tmp_max_gb`. From
      80% it removes caches idle for 30 minutes, from 95% everything idle for
      an hour. It removes whole entries, not files, and keeps any that a
      process has open, that holds a socket, or that belongs to a running
      Claude session. It is installed in `/usr/local/sbin`, since root runs it.
      `journalctl -t dotfiles-tmp-guard` shows what it removed.

    Not `tmpreaper`: it has no check for open files either, and `--mtime`
    deletes freshly unpacked files that carry old dates.

    `/tmp` is only part of the memory problem; item 35 raises WSL's limits.
    [`tests/test-tmp-cleanup.sh`](../tests/test-tmp-cleanup.sh) covers this.
27. **Remove the bootstrap sudo NOPASSWD rule (Linux only)** —
    [`run_once_after_0022-remove-sudo-timeout.sh.tmpl`](../run_once_after_0022-remove-sudo-timeout.sh.tmpl)
    deletes `/etc/sudoers.d/dotfiles-sudo-timeout` and
    `~/.cache/dotfiles-sudo-timeout.pid`, both installed by item 0 above.
    Runs last (`run_once_after`), after every script that needs the
    NOPASSWD rule has already run, so there's no reason to keep passwordless
    root access installed on the machine indefinitely. Since it's
    `run_once_after`, it only runs once per machine — a later
    `chezmoi state delete-bucket --bucket=scriptState` that forces an
    earlier script to rerun by hand will hit a normal interactive sudo
    prompt instead of NOPASSWD, which is fine for that kind of deliberate
    one-off rerun.

    This is the happy-path removal only — it depends on every script before
    it in the apply having succeeded, since chezmoi stops the whole apply on
    the first failing script. The `_dotfiles_remove_stale_sudo_rule`
    backstop (see item 0) covers exactly that failure case, so the rule
    still gets removed — on the next new shell, rather than never — even if
    something earlier in the apply fails.
28. **JRebel agent (WSL only)** —
    [`run_once_0024-install-jrebel-agent.sh.tmpl`](../run_once_0024-install-jrebel-agent.sh.tmpl)
    downloads and extracts the JRebel agent (hot-reloading a running JVM
    instead of rebuild/restart/redeploy) into `$HOME/.local/share/jrebel`,
    via the shared
    [`.chezmoitemplates/jrebel-install.sh.tmpl`](../.chezmoitemplates/jrebel-install.sh.tmpl)
    snippet. `dot_zshrc.tmpl` exports `JREBEL_HOME` pointing at that
    directory (WSL only) so IDE plugin config / `-javaagent:` flags can
    reference it rather than a hardcoded path. Scoped to WSL2 only — this is
    a per-developer IDE/JVM tool, not something server images need (mirrors
    `../sysadmin-tools/bin/jrebel-update.sh`, which does the same
    download/extract on servers, but into `/opt` with `sudo` — this install
    stays user-space instead, matching nvm/pyenv/sdkman elsewhere
    in this repo). Downloads zeroturnaround's rolling "stable" zip
    (`https://dl.zeroturnaround.com/jrebel-stable-nosetup.zip`), which the
    vendor always keeps pointed at the current stable release — so there's
    no local version to check or bump, and `unzip -o` overwrites safely on
    every re-run. `run_once`, not `run_onchange`, since there's no version
    manifest to hash/trigger a re-run off — item 25's `update-all` is what
    refreshes the install afterward, on the same rolling URL. `dot_zshrc.tmpl`
    also defines a standalone `update-jrebel` function (WSL only) wrapping
    the same `.chezmoitemplates/jrebel-install.sh.tmpl` snippet, so a new
    JRebel release can be picked up without waiting for (or triggering) a
    full `update-all` run — `update-all` itself just calls `update-jrebel`
    rather than duplicating the download logic a third time.

    **IntelliJ needs this configured by hand, not via chezmoi.** An earlier
    version of this setup also tried exporting `WINHOME`/`REBEL_BASE` and
    auto-appending `-agentpath:...` to `JAVA_TOOL_OPTIONS`, both as a
    `dot_zshrc.tmpl` shell export and as a static `/etc/environment` entry
    (mirroring `SSH_AUTH_SOCK`'s pattern — see item 15/step 20). Neither
    reaches IntelliJ's own JVM launch: confirmed empirically
    (`wsl.exe -d <distro> -e printenv JAVA_TOOL_OPTIONS` came back empty even
    with `/etc/environment` correctly populated) that IntelliJ's WSL JDK
    support execs `java` straight via `wsl.exe -e`, the same PAM-bypassing
    path documented for its git integration in README.md's troubleshooting
    section — and unlike git (`core.sshCommand`/`gpg.ssh.program`), there's
    no config point to redirect `java` through a wrapper: IntelliJ resolves
    the JDK to an absolute path (typically through SDKMAN's
    `candidates/java/current/bin/java` symlink chain) and execs that
    directly, so a wrapper would mean replacing the resolved `java` binary
    itself, which `sdk install`/`sdk upgrade` would silently overwrite or
    bypass. That approach was reverted entirely — see README.md's "Using
    JRebel from an IntelliJ WSL run target" for what actually has to be set,
    by hand, on the Run/Debug Configuration (or WSL run target) instead:
    `JAVA_TOOL_OPTIONS` with `-agentpath:$JREBEL_HOME/lib/libjrebel64.so` plus
    project- and user-specific `-Drebel.*` system properties, none of which
    chezmoi can template (two of the four values are inherently
    per-person/per-project).
29. **Git owner identities and signing keys** —
    [`run_onchange_0025-fetch-git-signing-key.sh.tmpl`](../run_onchange_0025-fetch-git-signing-key.sh.tmpl)
    generates `~/.config/git/identities/<github-owner>` from each
    `git.ssh_accounts` entry in `.chezmoidata/dotfiles.yaml`. Git's global
    config includes the default profile and uses `includeIf` rules to select
    another one from the repository's original GitHub remote URL. The profile
    carries the commit author name/email and a public signing-key path; a
    separate `signing_key_fingerprint` is optional, defaulting to the
    authentication fingerprint.

    With `git.sign_commits: true`, the same script invokes
    `git-signing-key-refresh`, defined in
    [`.chezmoitemplates/git-signing-key.sh.tmpl`](../.chezmoitemplates/git-signing-key.sh.tmpl)
    and exposed in `dot_zshrc.tmpl`. It reads `ssh-add -L` on macOS or
    `ssh-add.exe -L` on WSL, fingerprints every public-key line, requires
    exactly one match for each configured signing key, and writes only
    fingerprint-named public keys under `~/.config/git/signing_keys/` plus
    `~/.config/git/allowed_signers`. It does not call `op` or store private
    keys, so there is no separate per-account 1Password reference to maintain.
    The script always writes identity profiles; unavailable agent keys only
    produce a warning so they do not abort the rest of apply. Unlock
    1Password and run `git-signing-key-refresh` when the agent is ready.
    Missing or duplicate fingerprints fail closed, and commits do not fall
    back to another owner's key. `git.sign_commits: false` or omitting
    `sign_commits` disables signing.

    **Native Windows mode's Git configuration** uses the same account data but is
    intentionally separate from WSL's Linux Git config. On Windows,
    [`.chezmoiignore`](../.chezmoiignore) excludes Unix provisioning and
    unrelated dotfiles; only `~/.gitconfig`,
    `~/.config/git/windows-wsl.gitconfig`,
    [`dot_config/git/windows-refresh.ps1.tmpl`](../dot_config/git/windows-refresh.ps1.tmpl),
    and [`run_after_0027-windows-git.ps1.tmpl`](../run_after_0027-windows-git.ps1.tmpl)
    are applied for Git (plus the install scripts described at the end of
    this item). The refresh script regenerates author profiles and an
    isolated `~/.config/git/windows_ssh_config` on every apply, then reads
    public keys from Windows OpenSSH's agent, fingerprints them with
    `ssh-keygen.exe`, and writes only exact matches under `ssh_keys/` and
    `signing_keys/`. Identity include paths, signing-key paths, the isolated
    SSH config, and refresh files all use chezmoi's home directory rather than
    relying on Git's `HOME` or `%USERPROFILE%`. The refresh script never edits
    the existing `.ssh\config` under chezmoi's home or writes private keys.
    `dot_gitconfig.tmpl` selects Windows OpenSSH for transport
    and signing; the same native Git config serves PowerShell, CMD, and Git
    clients using the global Git config. For non-GitHub hosts, the isolated
    SSH config includes the `.ssh\config` under chezmoi's home; GitHub entries
    from that file are excluded so the configured identities remain pinned.

    Git for Windows 2.46.0 or newer also trusts repositories under
    `//wsl.localhost/*`; Git 2.46 introduced optional `safe.directory`
    leading-path matches (see the
    [release notes](https://github.com/git/git/blob/v2.46.0/Documentation/RelNotes/2.46.0.txt)).
    This covers repositories across all exposed distributions and users. The
    `//wsl$/` spelling and mapped drives do not match either rule; use
    `//wsl.localhost/` paths for both. With older Git, upgrade or maintain
    exact repository paths in a separate, unmanaged protected config that
    Windows Git reads. Do not use `*`, which trusts every repository; an empty
    `safe.directory` entry resets the list and clears entries configured earlier.
    A case-insensitive `gitdir/i` include applies `core.eol=lf` only when the
    repository's Git directory is under `//wsl.localhost/`. This is a checkout
    default only for files with text conversion enabled (`text`, or text
    detected by `text=auto`); files without text conversion are not changed by
    `core.eol`. It does not rewrite existing files, and repository config and
    attributes may override or disable conversion. Linked worktrees match by
    their Git directory path.

    Windows Git cannot reliably observe Unix executable bits through WSL
    paths. A Linux-created repository with local `core.filemode=true` may show
    executable files as mode-only changes (`100755` to `100644`) in Windows
    Git or TortoiseGit. Do not stage or commit those changes from Windows; use
    WSL's Linux Git for commits in repositories with executable files. Do not
    set `core.filemode=false` in the shared repository config: Linux Git reads
    that same file and would stop tracking executable changes. TortoiseGit's
    UI behavior is not covered by the `git.exe` tests; follow the manual check
    in [`docs/windows-git-testing.md`](windows-git-testing.md#tortoisegit-manual-check).

    If the agent is unavailable, profile and routing generation still
    completes and apply reports a warning; the next apply retries. Run
    `$homeDir = (chezmoi execute-template '{{ .chezmoi.homeDir }}').Trim()`
    and then `& (Join-Path $homeDir '.config\git\windows-refresh.ps1')` in
    PowerShell after unlocking 1Password. Manual refresh returns failure if a
    configured fingerprint is missing or duplicated, and does not substitute a different
    owner's key. Before the first `chezmoi init`, authenticate Git to this
    private repository independently because the managed config does not
    exist until after the clone. Use Windows OpenSSH with the temporary
    `GIT_SSH_COMMAND` bootstrap and `chezmoi init --ssh` described in the
    README; verify `ssh -T git@github.com` identifies the expected owner.
    For a complete native Windows installation and test walkthrough, see
    [`README.md`](../README.md#native-windows-git) and
    [`docs/windows-git-testing.md`](windows-git-testing.md).

    **Native Windows CLI tools, Node, Python, desktop apps and WSL.** Beyond
    Git, native mode installs only what's useful from plain PowerShell — not
    the login functions (`aws-login`, `op-login`, CodeArtifact/ECR), which
    stay zsh-only. Four `run_onchange_after_` PowerShell scripts run after
    `0027`, sharing helpers from
    [`.chezmoitemplates/windows-provision.ps1.tmpl`](../.chezmoitemplates/windows-provision.ps1.tmpl):

    - [`run_onchange_after_0028-windows-cli-tools.ps1.tmpl`](../run_onchange_after_0028-windows-cli-tools.ps1.tmpl)
      winget-installs the `winget.ai_packages` list (item 33) and the
      `winget.aws_packages` list (the same IDs item 15
      installs on the Windows side from WSL) plus nvm-windows **2.x**
      (`AuthorSoftware.NVMWindows`, winget moniker `nvm-windows`, published
      by Author Software). 2.x counts as installed only when its `nvm.exe` is
      at one of its installer's locations (`Author Software\nvm` under
      `%LOCALAPPDATA%` for a per-user install, or Program Files), not when
      any `nvm.exe` is on `PATH`: that could be the legacy **1.x**
      (`CoreyButler.NVMforWindows`, still on winget but no longer
      developed), a different program that switches versions with an
      elevated symlink and has a different command set. Both may set
      `NVM_HOME` (2.0.1 from winget does), so 1.x is recognised as an
      `NVM_HOME` whose `nvm.exe` is *not* in an `Author Software\nvm`
      folder; `nvm.exe` has no file version to check instead. Running
      both would leave two Node managers fighting over `PATH`, so when 1.x
      is present `0028` doesn't install 2.x beside it (it warns), and `0029`
      stops with a message pointing at the README's removal steps.
    - [`run_onchange_after_0029-windows-node.ps1.tmpl`](../run_onchange_after_0029-windows-node.ps1.tmpl)
      embeds `nvm-versions.txt` and `node-globals.txt` (so editing either
      re-runs it, the same rule as item 9). Bare majors resolve to their
      newest release from nodejs.org's `index.json`, like Linux nvm, rather
      than depending on nvm-windows' partial-version handling. Versions are
      stored under `<windows.tools_root>\nodejs` (default
      `C:\dev-tools\nodejs`, set with `nvm cfg set root=...`; versions
      already under an old root aren't moved) rather than its default
      `%LOCALAPPDATA%\Author Software\nvm\installs`, and `npm_config_cache` points at
      `<root>\cache\npm`: Node versions plus their global `node_modules`
      run to hundreds of MB of small files, which shouldn't ride along in
      profile backups. Only the small `nvm.exe` install stays in the
      profile. `node`/`npm`/`npx` and each global command run through shims
      in a `.shim` folder, reached through a `.nodejs` junction that must be
      on `PATH`. nvm 2.1.0+ always keeps it beside `nvm.exe`; earlier 2.x
      kept it in the root's **parent** (so `windows.tools_root` itself). The
      script picks by `nvm --version` and takes the other one off `PATH`;
      `update-all` does the same, since its `winget upgrade` can cross
      2.1.0. The old folder's files are left in place, unused. Globals go
      in through each version's own `npm.cmd` with the same major-version
      constraint rules as item 9, rather than by switching versions with
      `nvm use` for each. Only the `default` version is made nvm's default
      (`nvm use version <v>`, through shims, so no elevation), and only
      when `nvm default --json` shows something else. nvm only creates a
      global command's shim (`claude.exe`, ...) when the install goes through
      its own npm proxy, which the per-version `npm.cmd` bypasses, so the
      script then runs nvm's `utils\sync.exe reshim`. nvm's "NVM Firewall"
      also signs each command's launcher and prompts for or blocks one that
      changed, which those installs do, so just before that the script runs
      `nvm firewall trust module add` with the commands the
      `node-globals.txt` packages provide (read from each `package.json`'s
      `bin`: `gulp-cli` provides `gulp`). That re-signs them in every Node
      version, which `reshim` alone doesn't, at the cost of nvm no longer
      questioning later changes to them; globals not in the manifest stay
      untrusted. Corepack isn't enabled (item 8 does on Unix).
    - [`run_onchange_after_0030-windows-python.ps1.tmpl`](../run_onchange_after_0030-windows-python.ps1.tmpl)
      embeds `pyenv-versions.txt` and `pip-packages.txt`. pyenv-win has no
      winget package, so it is `git clone`d (Git is already a prerequisite)
      to `<windows.tools_root>\pyenv` (default `C:\dev-tools\pyenv`) — the
      layout pyenv-win's own installer uses under `~\.pyenv`, moved out of
      the profile for the same backup reason, as is the pip cache
      (`PIP_CACHE_DIR=<root>\cache\pip`) — with `PYENV`/`PYENV_ROOT`/`PYENV_HOME` and its `bin`+`shims`
      `PATH` entries written as persistent user env vars. The `PATH` edit
      goes through the registry directly, since
      `[Environment]::SetEnvironmentVariable` would flatten other entries'
      `%VAR%` references. Then a refresh of pyenv-win's list of installable
      versions (only when something needs installing, and only once a
      pyenv-win Python exists to run it with; a fresh clone's committed list
      is as current as upstream), `pyenv install`, `pyenv global` for the `default`
      version (a minor line keeps an installed match, otherwise resolves to
      the newest plain `X.Y.Z` in that list — no prereleases, no
      `-win32`/`-arm` builds — via `Resolve-PythonVersion` in
      `windows-provision.ps1.tmpl`, as item 12 does with `pyenv latest`), and its `python -m pip install` per package, collecting
      failures and exiting non-zero like item 12. It warns, but changes
      nothing, if `python` would still resolve to the Windows App execution
      alias stub or another install.
    - [`run_onchange_after_0032-windows-desktop-apps.ps1.tmpl`](../run_onchange_after_0032-windows-desktop-apps.ps1.tmpl)
      is item 32 for native Windows: the same `desktop_apps` winget IDs, then
      the WSL distribution `windows.wsl_distro`, so a fresh PC set up from
      PowerShell first comes out ready for the WSL quick start. The distro
      check reads `wsl --list --quiet` (with `WSL_UTF8=1`, since wsl.exe
      otherwise prints UTF-16) and, if the name is missing, runs
      `wsl --install -d <distro> --no-launch`; `--no-launch` because the
      first launch asks for a Linux user name and password, which only you
      can answer. `wsl.exe` exists on every current Windows even before WSL
      is installed, and its failing `--list` counts as "no distro". A failed
      distro install only warns: enabling WSL's Virtual Machine Platform can
      need a restart first, nothing else in native mode needs WSL, and the
      next apply retries (the script re-runs because chezmoi only records a
      `run_onchange_` script that succeeded, and an app failure does make it
      fail). Keep `wsl_distro` matching the distro you already use: a
      different name means a second distro is installed beside it.

    The manifests are embedded base64-encoded and the scripts are kept
    ASCII-only, because chezmoi writes rendered scripts without a BOM and
    Windows PowerShell 5.1 reads those as the ANSI code page. Each script
    takes `-DryRun`, which prints the commands it would run instead;
    [`tests/test-windows-tools.sh`](../tests/test-windows-tools.sh) uses it.

    **Native `update-all`.**
    [`dot_config/dotfiles/update-all.ps1.tmpl`](../dot_config/dotfiles/update-all.ps1.tmpl)
    (installed as `~\.config\dotfiles\update-all.ps1`) is item 25's
    counterpart, run as `update-all` through
    [`dot_local/bin/update-all.cmd`](../dot_local/bin/update-all.cmd), a
    launcher in `~\.local\bin` (which `0028` adds to the user `PATH`) that
    starts it with `-ExecutionPolicy Bypass`. A `.cmd` rather than a
    `$PROFILE` function so it works from cmd, scripts and agents too, and
    the `.ps1` stays off `PATH` so PowerShell's `.ps1`-first lookup can't
    pick it and trip a `Restricted` policy. It runs `chezmoi update`, then
    relaunches its freshly applied self with `-SkipChezmoiUpdate` (the
    Windows stand-in for item 25's `exec zsh`) for the rest:
    `winget upgrade --id` for `winget.aws_packages`, `winget.ai_packages`,
    `AuthorSoftware.NVMWindows` and the `desktop_apps` winget IDs (scoped, never `--all`; "no update" and "not
    installed" exits are fine, anything else a warning); the newest patch of
    each `nvm-versions.txt` line, installed with its `node-globals.txt`
    packages (not the previous patch's, unlike Unix nvm's
    `--reinstall-packages-from`), and the `default` one made nvm's default;
    `npm-check-updates` minor/patch updates per version, majors only listed,
    as item 25 does, then the same trust and `reshim` as `0029`; and `git pull --ff-only` of pyenv-win
    plus the same version-list refresh; then, as item 25's
    `update-python --all`, the newest patch of each minor line of
    `pyenv-versions.txt` (resolved against that freshly refreshed list), pip
    upgraded in each, and for the `default` line `pyenv global` plus the
    `pip-packages.txt` packages. One
    failing step doesn't stop the others; it exits 1 at the end if any
    failed. The Node helpers it shares with `0029` (version resolution,
    constraint matching, global installs, shims and trust, setting the default) live in
    `windows-provision.ps1.tmpl`, and it takes `-DryRun` like the scripts.
    Where Smart App Control blocks the unsigned `chezmoi.exe` (detected by
    running `chezmoi --version` and catching its "Application Control policy"
    error, on every run, since that verdict can change), the
    `chezmoi update` step is done through WSL instead: Windows Git pulls
    `~\.local\share\chezmoi` with `--autostash --rebase` (what `chezmoi
    update` runs), then the default WSL distribution's chezmoi applies it to
    the Windows home with `chezmoi.os`/`homeDir` overridden to what a native
    chezmoi would see and `WINDIR` passed in for `dot_gitconfig.tmpl`. Its
    config, `~\.config\chezmoi\chezmoi-wsl.toml`, sets the `.ps1`
    interpreter to `sh -c` running `powershell.exe -File "$(wslpath -w
    "$0")"`, so chezmoi runs `0027`-`0030` through Windows PowerShell with its
    usual `run_after`/`run_onchange` tracking, kept in its own
    `chezmoistate-wsl.boltdb` (target paths there are `/mnt/c/...`). Values
    reach WSL through `WSLENV` rather than arguments, because Windows
    PowerShell 5.1 mangles double quotes in native arguments. Without WSL,
    chezmoi in it, or the Windows clone, the step is skipped with a warning
    rather than counted as a failure; such a machine installs `update-all`
    by rendering it from WSL (README, "Native Windows Git"), which is needed
    once either way.

    **pyenv-win's version list.** `pyenv update` (pyenv-win's
    `libexec\pyenv-update.vbs`) is broken on newer Windows builds: it parses
    the download mirrors with the legacy MSHTML `htmlfile` object, which now
    fails with "htmlfile: This command is not supported", and `pyenv.bat`
    still exits 0, so the failure is silent. pyenv-win's own CI builds the
    same `pyenv-win\.versions_cache.xml` with a standard-library Python
    script that ships in every clone (`.github\scripts\update_versions_cache.py`),
    but only commits it when a maintainer merges that week's update, which
    has been weeks to months apart. So `0030` and `update-all` run that script
    instead, with pyenv-win's global Python (`Update-PyenvVersionCache` in
    `windows-provision.ps1.tmpl`). It ignores download errors, so a result
    listing fewer versions than before is discarded with a warning.
    `update-all` resets the regenerated file before `git pull --ff-only`, so
    the local change never blocks the pull.

30. **Non-interactive shells (`~/.zshenv`, `env.sh`, `~/.bash_env`)** —
    `~/.zshrc` is read only by interactive zsh, so an agent, `zsh script`,
    `bash -c`, a cron job or an IDE task would never see anything defined
    there — not `PATH` entries for brew/SDKMAN/pyenv/nvm, not `AWS_REGION`,
    and not the credentials `op-login`/`aws-login` had exported, even
    right after `login-all`. Everything such a process needs lives in
    [`dot_config/dotfiles/env.sh.tmpl`](../dot_config/dotfiles/env.sh.tmpl)
    (POSIX sh: silent, prompt-free, ~40ms, bash-3.2-safe), loaded by
    [`dot_zshenv`](../dot_zshenv) (every zsh, via `emulate sh`),
    [`dot_bash_env`](../dot_bash_env) (non-interactive bash: `env.sh`
    exports `BASH_ENV`), [`dot_bash_profile`](../dot_bash_profile) (login
    bash) and, on macOS, [`dot_zprofile`](../dot_zprofile) (undoes
    `path_helper`'s `PATH` reordering). It also *reads* the three login
    caches (`op-env-cache`, `aws-login-cache`, per-domain CodeArtifact
    tokens) of the shell's account profile (item 34) — never writes them; the login commands that can need a
    1Password prompt stay in `dot_zshrc.tmpl`. Expired caches are deleted
    and not loaded: `dotfiles-env-status` (in `~/.local/bin`) reports which
    are stale and tells the caller to ask the human to run `login-all`.
    `op` and `aws-vault` on WSL are executables in `~/.local/bin` wrapping
    `op.exe`/`aws-vault.exe` rather than shell functions (functions don't
    survive into subprocesses). A bash script started from a completely
    empty environment (no `BASH_ENV`, not login) reads no startup file at
    all — bash offers nothing to hook there. Rule for future changes: see
    "Everything must work in interactive AND non-interactive shells" in
    [CLAUDE.md](../CLAUDE.md).

31. **Major-version symlinks (Node/Python/Java)** —
    [`run_after_0026-link-major-versions.sh.tmpl`](../run_after_0026-link-major-versions.sh.tmpl)
    runs `~/.local/bin/link-major-versions`
    ([`dot_local/bin/executable_link-major-versions`](../dot_local/bin/executable_link-major-versions))
    on **every** apply. nvm, pyenv and SDKMAN only ever expose exact
    versions (SDKMAN's `current` is the default, not a per-major link), so
    this creates `~/.local/share/dotfiles/versions/node/24`,
    `.../python/3.14` and `.../java/21`, each pointing at the newest
    installed patch of that major. Use them for IDE SDK paths, Maven
    toolchains or scripts that shouldn't change on every patch bump. The
    links sit in their own directory, never inside the tools' own, so the
    version managers don't list them as extra versions. It's `run_after_`
    rather than `run_onchange_` because installed patch versions change
    (`update-node`, `update-python`, `update-all`) without any manifest changing; `update-all`
    also calls it directly. Python's "major" is major.minor (`3.14`). For
    Java, if several vendors share a major, the `default` line in
    `sdkman-packages.txt` wins for that major, otherwise the highest. Links
    whose target was uninstalled are removed; nothing outside the links dir
    is touched.

32. **Desktop apps** —
    [`run_onchange_after_0031-desktop-apps.sh.tmpl`](../run_onchange_after_0031-desktop-apps.sh.tmpl)
    installs the GUI apps listed under `desktop_apps` in
    [`.chezmoidata/dotfiles.yaml`](../.chezmoidata/dotfiles.yaml) (Docker
    Desktop, 1Password, JetBrains Toolbox, VS Code, ChatGPT, Claude, Google
    Antigravity, T3 Code, OpenCode; WSL itself on Windows). ChatGPT includes
    the Codex desktop app, whose separate cask is deprecated.
    Each entry names a Homebrew `cask` (macOS) and/or a `winget` ID
    (Windows); a missing or empty key skips that platform (WSL has no cask).
    A YAML list rather than a `*.txt` manifest because each app needs two
    IDs; the script still re-runs whenever the list changes, since the
    rendered install calls are its content. Additive-only like the
    manifests: removing an entry uninstalls nothing.
    - **macOS**: `brew install --cask --adopt` for each cask not already in
      `brew list --cask`. `--adopt` takes over a copy you dragged into
      `/Applications` yourself. A failure only warns, unlike item 4's
      retry-on-next-apply, because the usual cause is a hand-installed app
      whose version differs from the cask's: no retry fixes that, so every
      apply would fail. Upgrades need nothing new: these apps update
      themselves (`auto_updates` casks), which `brew upgrade` deliberately
      leaves alone.
    - **WSL**: `winget.exe` through interop, as item 15 does, so the apps
      land on the Windows side. `winget list --id <id> -e` skips anything
      already installed by hand or by the vendor's own installer. Only
      standard winget IDs and Homebrew casks are used, never Microsoft Store
      (`msstore` source) or Mac App Store (`mas`) ones: the stores are
      expected to be locked down by an Intune policy. A copy installed from
      a store isn't found under the standard ID (1Password's Store build is
      a different package from `AgileBits.1Password`), so a second copy would
      be installed beside it; uninstall the store copy first. One failed install doesn't stop the rest, but the script
      exits 1 so chezmoi retries it next apply (Docker Desktop's installer
      may want a restart to finish). Docker Desktop and WSL raise UAC
      prompts. `update-all`'s winget loop (item 25) upgrades the same IDs.
    - **Plain Linux**: nothing; there is no common equivalent.
    - **Native Windows**: `0032`, described under item 29. It also installs
      the WSL distribution.

    It comes late rather than slotted before item 14's Docker
    image pulls: Docker Desktop has to be launched once by hand (terms, WSL
    integration) before it can pull anything, so running earlier would
    gain nothing on a fresh machine.

33. **AI coding CLIs** — `claude` (Claude Code), `codex`, `agy` (Google
    Antigravity), `opencode` and `t3` (T3 Code). Their desktop apps are in
    item 32's list. WSL gets the CLIs only; its desktop apps land on the
    Windows side.
    - **macOS and WSL**: `brew-packages.txt` (item 4). All but OpenCode are
      casks that also have Linux builds. `brew install` finds a cask without
      `--cask` when no formula has that name, so item 4's script needs no
      special case, and `brew upgrade` in `update-all` upgrades them.
      `claude-code@latest` rather than `claude-code`, which trails by about
      a week. OpenCode comes from its own tap, which it recommends because
      Homebrew's formula lags; `brew install` with the full
      `user/tap/formula` name also marks that formula as trusted, which
      Homebrew requires for third-party taps.
    - **Native Windows**: `winget.ai_packages`, installed by `0028` and
      upgraded by the native `update-all`. Kept apart from
      `winget.aws_packages`, which WSL also installs through interop: WSL
      has its own copies of these. `0028` asks `winget list` whether each is
      installed, because a `claude.exe` on `PATH` can be nvm's shim of an
      old npm copy. winget unpacks Codex as
      `codex-x86_64-pc-windows-msvc.exe` and only adds the `codex` name
      through a symlink, which Windows refuses without Developer Mode or
      admin rights, so
      [`dot_local/bin/codex.cmd`](../dot_local/bin/codex.cmd) provides it.
    - **T3 Code**: the desktop app bundles `t3` on macOS and Windows. On
      Linux/WSL,
      [`run_once_0033-install-t3-code-linux.sh.tmpl`](../run_once_0033-install-t3-code-linux.sh.tmpl)
      runs the vendor's installer (there is no formula), leaving any
      existing `~/.local/bin/t3` alone; `update-all` then runs `t3 update`.
    - **Moving off npm**: Claude Code and Codex used to be in
      `node-globals.txt`. Both ship native binaries now, their vendors lead
      with non-npm installs, and npm needs one copy per Node version. nvm's
      folder precedes Homebrew's on `PATH` (and its shims lead the Windows
      `PATH`), so the old copies would hide the new ones.
      [`run_once_after_0034-remove-npm-ai-clis.sh.tmpl`](../run_once_after_0034-remove-npm-ai-clis.sh.tmpl)
      and, on native Windows,
      [`run_once_after_0035-windows-remove-npm-ai-clis.ps1.tmpl`](../run_once_after_0035-windows-remove-npm-ai-clis.ps1.tmpl)
      therefore uninstall exactly those two npm packages, once, and only
      after the replacement answers `--version`; otherwise they fail so the
      next apply retries. This is the one exception to "additive only"
      below. An npm copy of OpenCode was never installed by this repo, so
      `0034` only prints the command to remove it.
    - **Sign-in** is manual, per tool and per environment, and per account
      profile (item 34).

34. **Account profiles** — `profiles` in
    [`.chezmoidata/dotfiles.yaml`](../.chezmoidata/dotfiles.yaml): Gravytrain's
    accounts by default, and other sets of accounts (personal, a client)
    beside them. How to use, add and remove them, and how to move an existing
    machine, is in [`account-profiles.md`](account-profiles.md); this is why it
    is built this way.
    - **One OS user.** Separate users would isolate better, but were not an
      option, so every tool is pointed at another folder per profile instead:
      `~/.account-profiles/<name>/`, through the variables that the tools
      themselves offer (`CLAUDE_CONFIG_DIR`, `CODEX_HOME`, `GH_CONFIG_DIR`, ...).
      The default profile sets none of them, so that desktop apps and anything
      that starts without a shell are Gravytrain's too.
    - **In `env.sh`, not `~/.zshrc`** (item 30), so agents, scripts and hooks
      get the same answer as a terminal. The folder decides, except that a
      shell started by another keeps that one's profile: an agent must not
      change accounts because it runs a command in another project.
    - **Dropping before setting.** Whatever the previous profile exported goes
      first, by name, by manifest and for every `*_API_KEY`. Each profile's
      saved logins carry a stamp, a hash of what decides its accounts, so a
      change of accounts makes the old ones unfindable instead of wrong.
      `run_after_0036` then deletes them.
    - **Wrappers for `gh`, `opencode` and `agy`** in `~/.local/bin`: the real `gh`
      falls back to the last token in the shared keychain when it has no sign-in,
      `opencode` joins a server that is already running, whoever's it is, and
      `agy` keeps its sign-in in `~/.gemini` whatever `GEMINI_HOME` says.
      [`real-program.sh.tmpl`](../.chezmoitemplates/real-program.sh.tmpl) loads
      the profile when they were started without a shell.
    - **Folders**:
      [`run_after_0036-account-profiles.sh.tmpl`](../run_after_0036-account-profiles.sh.tmpl)
      runs on every apply and makes what is missing. It stops when a folder of
      one profile is a link into another's. Codex gets a `config.toml` that
      keeps its sign-in in that folder instead of the shared keychain. The
      clone script (item 24) makes `~/projects-gravytrain` with `~/projects` as
      a link to it on a new machine. It never moves an existing `~/projects`:
      [`scripts/move-project-folders.sh`](../scripts/move-project-folders.sh)
      does, by hand, because Claude Code's history has to come along.
    - **T3 Code**: the app has one set of accounts, but can connect to several
      environments. `~/.local/bin/t3-profile` runs one with a profile's
      accounts and `DOTFILES_PROFILE_PIN`, which every shell in it follows
      whatever its folder. It refuses to start if `env.sh` didn't switch. On
      macOS `run_after_0036` writes one launchd agent per `t3_port`, because
      `t3 service install` knows only one service and passes no variables on.
      `t3-profile <name> pair --tailscale` shares one with your other Tailscale
      devices on its `t3_tailscale_port`: T3 would take 443, which the app's own
      environment uses. Only that command does, never an apply. An
      agent that doesn't stop keeps its file, and the apply fails, so that the
      next one tries again.
    - **Mistakes stop the apply**
      ([`validate-profiles.tmpl`](../.chezmoitemplates/validate-profiles.tmpl)):
      an unknown setting or name could otherwise put a shell on the wrong
      account without a word.

35. **WSL's memory and swap (native Windows only)** —
    [`run_onchange_after_0037-windows-wslconfig.ps1.tmpl`](../run_onchange_after_0037-windows-wslconfig.ps1.tmpl)
    writes `wsl.memory_gb` and `wsl.swap_gb` from `.chezmoidata/dotfiles.yaml`
    to `memory` and `swap` in `%USERPROFILE%\.wslconfig`. Without that file WSL
    gets half the PC's RAM and a quarter of that as swap: 16 GB and 4 GB on a
    32 GB PC, which several agents, JVMs and Docker filled until WSL froze. The
    swap is generous because it only costs disk space, and slow beats frozen.
    `memory` is lowered to 65% of the PC's RAM where that is less.

    Other settings, sections and comments in the file are kept, and the
    original is saved once as `.wslconfig.dotfiles-backup`. The script doesn't
    restart WSL, which would end running work: run `wsl --shutdown` yourself.
    It is a native Windows script because the file belongs to Windows, so a
    `chezmoi apply` inside WSL doesn't write it.

## Manifest conventions

Each numbered manifest (`*.txt`) is a plain newline-delimited list — blank
lines and `#`-comments are ignored. Its matching `run_onchange_*` script only
re-runs when that specific file's contents change (chezmoi hashes the
manifest into the script itself via a `# hash:` comment), so editing one list
and running `chezmoi apply` reinstalls just what changed.

**These manifests are additive only.** Removing a line stops it from being
(re)installed on future machines, but doesn't uninstall anything already
present — `chezmoi apply` never runs `sdk uninstall`/`nvm uninstall`/`pyenv
uninstall`/`brew uninstall`/`pip uninstall`/`docker rmi` on your behalf. If
you no longer want something, remove it from the list *and* uninstall/remove
it yourself with the relevant tool. The one exception is item 33's one-time
removal of the npm copies of Claude Code and Codex.

`sdkman-packages.txt` lines are `candidate version [default]` — most
candidates only ever need one line, but when a candidate has more than one
(e.g. Java 21 and Java 11 both installed), add the literal word `default` as
a third field on the line that should win, rather than relying on install
order. `nvm-versions.txt` and `pyenv-versions.txt` follow the same
convention, just with `version [default]` as the two fields (e.g.
`26 default` / `24` / `12` for Node, `3.14 default` for Python). A
`pyenv-versions.txt` line can be a minor (`3.14`, newest patch) or an exact
patch (`3.14.7`, pinned — `update-python` leaves it alone).
