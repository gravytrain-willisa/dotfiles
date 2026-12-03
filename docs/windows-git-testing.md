# Testing native Windows Git

This walkthrough applies and verifies this repository's **Git-only** native
Windows configuration from PowerShell and CMD. It does not install the rest of
the WSL/macOS environment. Applying it changes the Windows user's global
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

Git must be 2.34 or newer. Windows OpenSSH must support SSH signing (8.2 or
newer, including `ssh-keygen -Y`). If `chezmoi` is installed but is not on
`PATH`, locate its executable under the WinGet package directory and set a
variable to its full path for the rest of this walkthrough:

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

Expect `.gitconfig`, `.config/git/windows-refresh.ps1`, and the
`0027-windows-git.ps1` hook, with no Unix provisioning. The diff does not show
every file generated by the hook. Do not proceed unless the targets and diff
are expected.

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

## Recovery

Keep `$backup` until satisfied. To undo the test, first save any changes made
since the backup, then restore its `.gitconfig` and `git` directory to the
corresponding locations under `$homeDir`. If either location did not exist
before the test, inspect and remove only the newly generated files. Do not
restore over later work without saving it first. SSH network tests may add
GitHub host keys to `.ssh\known_hosts`. Do not run `chezmoi apply` again unless
you intend to reapply this test configuration.