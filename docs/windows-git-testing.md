# Testing native Windows Git

This walkthrough applies and verifies this repository's native Windows **Git
configuration** from PowerShell and CMD. Applying the source also runs the
native Windows CLI/Node/Python install scripts described in the README's
[Native Windows Git, step 6](../README.md#6-cli-tools-node-and-python); this
guide doesn't cover them. Applying it changes the Windows user's global
`.gitconfig` and generates files under `.config\git`, so back up and review
first.

## 1. Install and check prerequisites

Run these commands in **Windows PowerShell**, not WSL, if the tools are
missing:

```powershell
winget install --id Git.Git --exact
winget install --id twpayne.chezmoi --exact
```

Open a new PowerShell window and check the tools and Windows OpenSSH version:

```powershell
git --version
chezmoi --version
& "$env:WINDIR\System32\OpenSSH\ssh.exe" -V
```

Git for Windows must be 2.46.0 or newer. Windows OpenSSH must support SSH
signing (8.2 or newer, including `ssh-keygen -Y`). If `chezmoi` is installed
but is not on `PATH`, locate its executable under the WinGet package directory
and set a variable to its full path for the rest of this walkthrough:

```powershell
Get-ChildItem -LiteralPath "$env:LOCALAPPDATA\Microsoft\WinGet\Packages" -Directory |
    Where-Object Name -Like 'twpayne.chezmoi_*' |
    ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Recurse -File -Filter chezmoi.exe }
$chezmoi = 'C:\full\path\to\chezmoi.exe'
```

If `chezmoi` is on `PATH`, set `$chezmoi` from the command instead:

```powershell
$chezmoi = (Get-Command chezmoi -ErrorAction Stop).Source
```

Install and unlock 1Password, enable **Settings → Developer → Use the SSH
Agent**, and register the relevant public keys with GitHub for authentication
and signing. List the identities exposed to Windows OpenSSH:

```powershell
& "$env:WINDIR\System32\OpenSSH\ssh-add.exe" -l
```

Compare the fingerprints shown by `ssh-add -l` with each account's transport
and optional signing fingerprints in `.chezmoidata/dotfiles.yaml`. Accounts
may share a fingerprint, so use the YAML rather than assuming a fixed number
of distinct keys. If the agent is unavailable, check 1Password and whether the
Windows `ssh-agent` service is occupying the agent pipe. Check script policy
with `Get-ExecutionPolicy -List`; if it blocks local scripts and your
organization permits the change, use:

```powershell
Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
```

Organization policy may override this setting. Do not weaken a policy you are
not authorized to change.

### Windows Git behavior for WSL repositories

The Windows config trusts repositories under `//wsl.localhost/*`. This lets
Git work with WSL-owned files, but intentionally trusts every repository
reachable through that host across all exposed distributions and users; it is
not limited to a particular checkout. Git 2.46.0 introduced optional
`safe.directory` leading-path matches; see the [Git 2.46 release notes](https://github.com/git/git/blob/v2.46.0/Documentation/RelNotes/2.46.0.txt).
Use Git for Windows 2.46.0 or newer. If Git is older, upgrade before relying
on this subtree rule, or maintain exact repository paths in a separate,
unmanaged protected config that Windows Git reads. Do not use `*`, which
trusts every repository; an empty `safe.directory` entry resets the list,
clearing entries configured earlier.

Only the `//wsl.localhost/` UNC spelling matches these rules. Repositories
opened through `//wsl$/` or a mapped drive receive neither this trust exception
nor the conditional LF default; use `\\wsl.localhost\...` when you want these
settings. Other Git configuration may still affect those paths.

A case-insensitive `gitdir/i` conditional include loads
`.config/git/windows-wsl.gitconfig` only when the repository's Git directory
is under `//wsl.localhost/`. The include sets `core.eol=lf` as the checkout
default only for files with text conversion enabled (`text`, or text detected
by `text=auto`); files without text conversion are not changed by `core.eol`.
The existing `core.autocrlf=false` stays in effect. Repository-local config
and `.gitattributes` remain authoritative, so `eol=crlf` or `-text` can change
or disable conversion. Changing the setting does not rewrite existing working
files. Linked worktrees are matched by the Git directory path, not only the
worktree path.

Windows Git cannot reliably observe Unix executable bits on WSL filesystems.
In a Linux-created repository with local `core.filemode=true`, it may report a
mode-only change from `100755` to `100644` even when file contents are
unchanged. Do not stage or commit that mode-only change from Windows Git or
TortoiseGit; make commits from WSL in repositories with executable files. Do
not set `core.filemode=false` in the repository's `.git/config`: Linux Git
shares that file and would stop tracking executable-bit changes. A global
setting also cannot override a repository-local `core.filemode=true`.

## 2. Make the source available on Windows

### Recommended for uncommitted changes in WSL

The changes being tested may not be committed. A fresh clone of `main` will not
include them. From anywhere inside the checkout, run this in **WSL** to copy
the current tracked and untracked non-ignored files to a new directory on the
Windows filesystem:

```bash
repo=$(git rev-parse --show-toplevel)
winhome=$(wslpath -u "$(powershell.exe -NoProfile -Command '$env:USERPROFILE' | tr -d '\r')")
dest="$winhome/dotfiles-windows-test-source"
if [ -e "$dest" ]; then
  printf 'Destination already exists; choose a different name: %s\n' "$dest"
else
  mkdir -p "$dest" &&
    git -C "$repo" ls-files -z --cached --others --exclude-standard |
    tar -C "$repo" --null -T - -cf - | tar -C "$dest" -xf -
fi
```

The copy includes tracked and untracked non-ignored files, including the
Windows-specific source files, but does not include `.git` or ignored local
files. Keep it private. This local-source test does not need GitHub access to
clone the private repository. If the destination already exists, choose a new
name and use that name in `$source` below; do not overwrite an existing test
copy unintentionally.

Alternatively, if all changes to test have been pushed and Windows can
authenticate to the private repository, clone it with Windows Git and use that
checkout as `$source`. The remaining steps use an explicit `--source` either
way, so they do not initialize or replace your normal chezmoi source.

## 3. Back up and preview

Return to **Windows PowerShell**. Set `$source` to the Windows directory made
above, and obtain the actual chezmoi home directory from the source. These
commands work with paths containing spaces:

```powershell
$source = Join-Path $env:USERPROFILE 'dotfiles-windows-test-source'
$homeDir = (& $chezmoi --source $source execute-template '{{ .chezmoi.homeDir }}').Trim()
if ($LASTEXITCODE -ne 0) { throw "chezmoi could not determine the destination home: $LASTEXITCODE" }
$homeDir
```

The managed `.gitconfig` replaces the existing global Git config. The apply
hook can also overwrite generated files under `.config\git`, which are not all
shown by `chezmoi diff`. Back up both locations before proceeding:

```powershell
$backup = Join-Path $env:USERPROFILE ("dotfiles-git-backup-" + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Path $backup | Out-Null
if (Test-Path -LiteralPath (Join-Path $homeDir '.gitconfig')) {
    Copy-Item -LiteralPath (Join-Path $homeDir '.gitconfig') -Destination $backup
}
if (Test-Path -LiteralPath (Join-Path $homeDir '.config\git')) {
    Copy-Item -LiteralPath (Join-Path $homeDir '.config\git') -Destination (Join-Path $backup 'git') -Recurse
}
"Backup: $backup"
```

Check where Git reads its effective global configuration, especially if
`HOME` or `GIT_CONFIG_GLOBAL` is set:

```powershell
"HOME=$env:HOME"
"GIT_CONFIG_GLOBAL=$env:GIT_CONFIG_GLOBAL"
git config --global --show-origin --list
"Expected config: $(Join-Path $homeDir '.gitconfig')"
```

If Git's global config comes from a different path than
`$homeDir\.gitconfig`, resolve that mismatch before applying; otherwise Git
may not use the generated configuration.

Review the targets and rendered changes:

```powershell
& $chezmoi --source $source managed --include=files
& $chezmoi --source $source managed --include=scripts
& $chezmoi --source $source diff
```

Expect `.gitconfig`, `.config/git/windows-refresh.ps1`,
`.config/git/windows-wsl.gitconfig`, the `0027-windows-git.ps1` hook, and the
`0028-windows-cli-tools.ps1`, `0029-windows-node.ps1` and
`0030-windows-python.ps1` install scripts, with no Unix provisioning. The diff does not show every file generated by the hook.
Do not proceed unless the targets and diff are expected.

## 4. Apply and refresh

After reviewing the preview, apply the Windows Git configuration and run the
manual refresh helper:

```powershell
& $chezmoi --source $source apply --verbose
if ($LASTEXITCODE -ne 0) { throw "chezmoi apply failed: $LASTEXITCODE" }
& (Join-Path $homeDir '.config\git\windows-refresh.ps1')
if (-not $?) { throw 'The Windows Git refresh failed.' }
```

Approve 1Password prompts as needed. If refresh reports missing or duplicate
fingerprints, unlock 1Password, expose the matching keys, and rerun the
refresh. When the agent is unavailable, apply may report a warning while
continuing; check the manual refresh result. Keep passing `--source $source`
to later `diff` or `apply` commands: this test copy is not a permanent
chezmoi initialization.

## 5. Verify Git, authentication, and signing

In PowerShell, verify SSH access to a repository that your account can read:

```powershell
git ls-remote git@github.com:gravytrain-willisa/dotfiles.git
```

Then create a disposable repository to check conditional identity selection
and make a real signed commit. Replace the owner variable with a non-default
`github_owner` entry from `.chezmoidata/dotfiles.yaml`. Nothing is pushed:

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
`verify-commit` should succeed. The placeholder remote is only used to select
the identity; it is not contacted. To test another owner, use a real SSH
remote for that owner. In a separate **CMD** window, run this outside any
repository:

```cmd
cd /d %USERPROFILE%
git config --show-origin --get user.email
```

The default email should match the `email` for `git.default_ssh_owner` in the
YAML. Repository-local Git settings can override these identities.

To verify a WSL repository from PowerShell, replace `YOUR-REPOSITORY` with a
repository under `~/projects` in WSL. The first line asks your default WSL
distribution for that folder's `\\wsl.localhost\<distro>\home\<user>\...` path:

```powershell
$wslRepo = (wsl.exe -e sh -c 'wslpath -w ~/projects/YOUR-REPOSITORY' | Out-String).Trim()   # your default distro and WSL user, filled in
git -C $wslRepo status --short
git -C $wslRepo config --show-origin --get core.eol
git config --global --show-origin --get-all safe.directory
```

`git status` should not report dubious ownership; the `core.eol` result should
be `lf` from `windows-wsl.gitconfig`; and the global safe-directory list should
include `//wsl.localhost/*`. This checks the selected config, not existing
working-tree bytes; only future checkouts of files with text conversion
enabled use the LF default. `tests/test-windows-git.sh`, run from WSL when
native Windows Git and PowerShell are available, also checks refusal before
the trust rule, its subtree acceptance, a native-Windows negative control,
and an actual LF checkout. It also checks the executable mode-only change,
local `core.filemode` precedence, and a one-command `core.filemode=false`
diagnostic override.

### TortoiseGit manual check

The automated checks invoke `git.exe`; they do not verify TortoiseGit's
Explorer overlays or commit dialog, some of which may use its bundled libgit2
rather than `git.exe`. On Windows, open a WSL repository using its
`\\wsl.localhost\DISTRO\...` path in Explorer and:

1. Refresh the TortoiseGit status icons and open the status dialog; confirm
   there is no dubious-ownership warning.
2. Open the commit dialog without committing. Inspect executable files for
   mode-only changes, then cancel; do not stage or commit a `100755` to
   `100644` mode change from Windows.
3. If TortoiseGit reports mode-only changes, use WSL's Linux Git for commits
   in repositories with executable files. Do not change the repository-local
   `core.filemode` setting, which Linux Git also reads.

This manual GUI check remains necessary; the command-line regression suite
does not establish TortoiseGit behavior.

## Recovery

Keep `$backup` until satisfied. To undo the test, first save any changes made
since the backup, then restore its `.gitconfig` and `git` directory to the
corresponding locations under `$homeDir`. If either location did not exist
before the test, inspect and remove only the newly generated files. Do not
restore over later work without saving it first. SSH network tests may add
GitHub host keys to `.ssh\known_hosts`. Do not run `chezmoi apply` again unless
you intend to reapply this test configuration.