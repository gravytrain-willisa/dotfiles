param(
    [Parameter(Mandatory = $true)][string]$RefreshScript,
    [Parameter(Mandatory = $true)][string]$UnsignedRefreshScript,
    [Parameter(Mandatory = $true)][string]$RealRefreshScript,
    [Parameter(Mandatory = $true)][string]$RealPublicKey,
    [Parameter(Mandatory = $true)][string]$RealFingerprint,
    [Parameter(Mandatory = $true)][string]$TestDirectory
)

$ErrorActionPreference = 'Stop'

function Assert-True {
    param($Condition, [string]$Message)

    if (-not $Condition) {
        throw $Message
    }
}

function Assert-Equal {
    param([string]$Expected, [string]$Actual, [string]$Message)

    if ($Expected -cne $Actual) {
        throw "$Message Expected '$Expected', got '$Actual'."
    }
}

$gitCommand = Get-Command git.exe -ErrorAction SilentlyContinue
if ($null -eq $gitCommand) {
    Write-Output 'Windows Git not found; native PowerShell refresh checks skipped.'
    exit 0
}

$fingerprintA = 'SHA256:' + ('A' * 43)
$fingerprintB = 'SHA256:' + ('B' * 43)
$fingerprintC = 'SHA256:' + ('C' * 43)
$fingerprintD = 'SHA256:' + ('D' * 43)
$keyA = 'ssh-ed25519 AAAA work-key'
$keyB = 'ssh-ed25519 AAAA personal-signing-key'
$keyC = 'ssh-ed25519 AAAA client-transport-key'
$keyD = 'ssh-ed25519 AAAA client-signing-key'
$testRoot = Join-Path $TestDirectory 'windows git test'
$originalAgentFile = $env:DOTFILES_WINDOWS_TEST_AGENT_FILE
$originalAgentMode = $env:DOTFILES_WINDOWS_TEST_AGENT_MODE
$agentScript = Join-Path $testRoot 'ssh-add-test.ps1'
$nativeAgentScript = Join-Path $testRoot 'ssh-add-native-test.cmd'
$keygenScript = Join-Path $testRoot 'ssh-keygen-test.ps1'
$agentFile = Join-Path $testRoot 'agent-keys.pub'
$gitPath = $gitCommand.Source

try {
    New-Item -ItemType Directory -Path $testRoot -Force | Out-Null
    @'
if ($env:DOTFILES_WINDOWS_TEST_AGENT_MODE -eq 'unavailable') {
    $global:LASTEXITCODE = 1
    return
}
if ($env:DOTFILES_WINDOWS_TEST_AGENT_MODE -eq 'empty') {
    Write-Output 'The agent has no identities.'
    $global:LASTEXITCODE = 1
    return
}
Get-Content -LiteralPath $env:DOTFILES_WINDOWS_TEST_AGENT_FILE
$global:LASTEXITCODE = 0
'@ | Set-Content -LiteralPath $agentScript -Encoding ASCII
    @'
$publicKeyPath = $args[1]
$publicKey = ([IO.File]::ReadAllText($publicKeyPath)).Trim()
switch -Regex ($publicKey) {
    ' work-key$' { $fingerprint = $env:DOTFILES_WINDOWS_TEST_FP_A; break }
    ' personal-signing-key$' { $fingerprint = $env:DOTFILES_WINDOWS_TEST_FP_B; break }
    ' client-transport-key$' { $fingerprint = $env:DOTFILES_WINDOWS_TEST_FP_C; break }
    ' client-signing-key$' { $fingerprint = $env:DOTFILES_WINDOWS_TEST_FP_D; break }
    default { $global:LASTEXITCODE = 1; return }
}
Write-Output "256 $fingerprint (ED25519)"
$global:LASTEXITCODE = 0
'@ | Set-Content -LiteralPath $keygenScript -Encoding ASCII
    @'
@echo off
if /I "%DOTFILES_WINDOWS_TEST_AGENT_MODE%"=="native-unavailable" (
    echo Error connecting to agent: No such file or directory 1>&2
    exit /b 1
)
if /I "%DOTFILES_WINDOWS_TEST_AGENT_MODE%"=="native-empty-stdout" (
    echo The agent has no identities.
    exit /b 1
)
if /I "%DOTFILES_WINDOWS_TEST_AGENT_MODE%"=="native-empty-stderr" (
    echo The agent has no identities. 1>&2
    exit /b 1
)
exit /b 1
'@ | Set-Content -LiteralPath $nativeAgentScript -Encoding ASCII

    $env:DOTFILES_WINDOWS_TEST_AGENT_FILE = $agentFile
    $env:DOTFILES_WINDOWS_TEST_FP_A = $fingerprintA
    $env:DOTFILES_WINDOWS_TEST_FP_B = $fingerprintB
    $env:DOTFILES_WINDOWS_TEST_FP_C = $fingerprintC
    $env:DOTFILES_WINDOWS_TEST_FP_D = $fingerprintD

    function Invoke-RefreshCase {
        param([string]$ScriptPath, [string]$ProfileName, [string[]]$AgentKeys, [string]$AgentMode = 'available', [string]$SshAddPath = $agentScript)

        $profilePath = Join-Path $testRoot $ProfileName
        New-Item -ItemType Directory -Path $profilePath -Force | Out-Null
        $env:DOTFILES_WINDOWS_TEST_AGENT_MODE = $AgentMode
        [IO.File]::WriteAllText($agentFile, (($AgentKeys -join "`n") + "`n"), [Text.UTF8Encoding]::new($false))
        $warnings = @(& $ScriptPath -DuringApply -ProfilePath $profilePath -SshAddPath $SshAddPath -SshKeygenPath $keygenScript -WarningAction Continue 3>&1 | Where-Object { $_ -is [Management.Automation.WarningRecord] })
        return ,@{ ProfilePath = $profilePath; Warnings = @($warnings) }
    }

    function Get-GitConfigValue {
        param([string]$ConfigPath, [string]$Key)

        $value = & $gitPath config --file $ConfigPath --get $Key
        if ($LASTEXITCODE -ne 0) {
            throw "git config could not read '$Key' from '$ConfigPath'."
        }
        return [string]$value
    }

    function Get-OpenSshConfig {
        param([string]$SshPath, [string]$ConfigPath, [string]$HostName)

        $previousErrorActionPreference = $ErrorActionPreference
        try {
            $ErrorActionPreference = 'Continue'
            $output = & $SshPath -G -F $ConfigPath $HostName 2>&1
            $exitCode = $LASTEXITCODE
        }
        finally {
            $ErrorActionPreference = $previousErrorActionPreference
        }
        if ($exitCode -ne 0) {
            throw "OpenSSH could not read its config for '$HostName' (exit code $exitCode): $($output -join ' ')"
        }
        return $output
    }

    function Invoke-NativeGit {
        param([string[]]$GitArguments)

        $previousErrorActionPreference = $ErrorActionPreference
        try {
            $ErrorActionPreference = 'Continue'
            $output = & $gitPath @GitArguments 2>&1
            $exitCode = $LASTEXITCODE
        }
        finally {
            $ErrorActionPreference = $previousErrorActionPreference
        }
        return @{ Output = @($output); ExitCode = $exitCode }
    }

    function Test-WslGitSettings {
        if (-not $TestDirectory.StartsWith('\\wsl.localhost\', [StringComparison]::OrdinalIgnoreCase)) {
            Write-Output 'Native WSL Git checks skipped (test directory is not on the //wsl.localhost share).'
            return
        }

        $versionOutput = & $gitPath --version
        $versionMatch = [regex]::Match([string]$versionOutput, '\b(\d+\.\d+\.\d+)')
        if (-not $versionMatch.Success -or [version]$versionMatch.Groups[1].Value -lt [version]'2.46.0') {
            throw "Git for Windows 2.46.0 or newer is required for WSL subtree trust; found '$versionOutput'."
        }

        $nativeTestRoot = Join-Path $env:TEMP ("dotfiles-wsl-git-test-" + [guid]::NewGuid().ToString('N'))
        $originalGlobalConfig = $env:GIT_CONFIG_GLOBAL
        $originalNoSystem = $env:GIT_CONFIG_NOSYSTEM
        $wslRepo = Join-Path $TestDirectory 'wsl-subtree'
        $wslLineEndingConfig = Join-Path $nativeTestRoot '.config\git\windows-wsl.gitconfig'
        $wslLineEndingConfigPath = $wslLineEndingConfig.Replace('\', '/')
        $globalConfig = Join-Path $nativeTestRoot 'gitconfig'
        $globalConfigWithoutTrust = Join-Path $nativeTestRoot 'gitconfig-without-trust'

        try {
            New-Item -ItemType Directory -Path (Split-Path -Parent $wslLineEndingConfig) -Force | Out-Null
            [IO.File]::WriteAllText($wslLineEndingConfig, "[core]`n  eol = lf`n", [Text.UTF8Encoding]::new($false))
            $includeConfig = @"
    [includeIf "gitdir/i://wsl.localhost/**"]
      path = "$wslLineEndingConfigPath"
"@
            [IO.File]::WriteAllText($globalConfigWithoutTrust, $includeConfig, [Text.UTF8Encoding]::new($false))
            $trustedConfig = @"
    [core]
      filemode = false

    [safe]
      directory = //wsl.localhost/*

    $includeConfig
"@
            [IO.File]::WriteAllText($globalConfig, $trustedConfig, [Text.UTF8Encoding]::new($false))

            $env:GIT_CONFIG_NOSYSTEM = '1'
            $env:GIT_CONFIG_GLOBAL = $globalConfigWithoutTrust
            $untrustedResult = Invoke-NativeGit @('-C', $wslRepo, 'status', '--short')
            Assert-True ($untrustedResult.ExitCode -ne 0) 'A WSL UNC repository should be rejected without a safe.directory exception.'
            Assert-True (($untrustedResult.Output -join "`n") -match '(?i)dubious ownership|unsafe repository') 'The untrusted WSL repository should fail specifically on ownership.'

            $env:GIT_CONFIG_GLOBAL = $globalConfig
            $trustedResult = Invoke-NativeGit @('-C', $wslRepo, 'status', '--short')
            Assert-Equal '0' ([string]$trustedResult.ExitCode) 'The WSL subtree safe.directory rule should permit a repository under //wsl.localhost.'
            $eolResult = Invoke-NativeGit @('-C', $wslRepo, 'config', '--get', 'core.eol')
            Assert-Equal '0' ([string]$eolResult.ExitCode) 'The conditional WSL include should resolve core.eol.'
            Assert-Equal 'lf' ([string]($eolResult.Output | Select-Object -First 1)) 'The WSL conditional include should select LF line endings.'

            $globalFileModeResult = Invoke-NativeGit @('config', '--global', '--get', 'core.filemode')
            Assert-Equal '0' ([string]$globalFileModeResult.ExitCode) 'The test global config should set core.filemode=false.'
            Assert-Equal 'false' ([string]($globalFileModeResult.Output | Select-Object -First 1)) 'The test global config should disable file mode tracking.'
            $localFileModeResult = Invoke-NativeGit @('-C', $wslRepo, 'config', '--local', '--get', 'core.filemode')
            Assert-Equal '0' ([string]$localFileModeResult.ExitCode) 'The Linux-created repository should set core.filemode=true.'
            Assert-Equal 'true' ([string]($localFileModeResult.Output | Select-Object -First 1)) 'The WSL repository should retain Linux file mode tracking.'
            $effectiveFileModeResult = Invoke-NativeGit @('-C', $wslRepo, 'config', '--get', 'core.filemode')
            Assert-Equal 'true' ([string]($effectiveFileModeResult.Output | Select-Object -First 1)) 'Repository-local core.filemode=true should override the global false value.'
            $modeStatusResult = Invoke-NativeGit @('-C', $wslRepo, 'status', '--short', '--', 'run.sh')
            Assert-Equal '0' ([string]$modeStatusResult.ExitCode) 'Git status should complete for the WSL executable fixture.'
            Assert-True (($modeStatusResult.Output -join "`n") -match ' M run\.sh') 'Windows Git should report the Linux executable mode as a change.'
            $modeDiffResult = Invoke-NativeGit @('-C', $wslRepo, 'diff', '--summary', '--', 'run.sh')
            Assert-True (($modeDiffResult.Output -join "`n") -match 'mode change 100755 => 100644') 'The WSL executable should appear as a mode-only 100755-to-100644 change.'
            $suppressedModeStatus = Invoke-NativeGit @('-c', 'core.filemode=false', '-C', $wslRepo, 'status', '--short', '--', 'run.sh')
            Assert-Equal '0' ([string]$suppressedModeStatus.ExitCode) 'A command-scoped core.filemode=false override should complete.'
            Assert-Equal '' ([string]($suppressedModeStatus.Output -join '').Trim()) 'Command-scoped core.filemode=false should suppress the mode-only change without editing repository config.'

            $nativeRepo = Join-Path $nativeTestRoot 'native-repo'
            $initResult = Invoke-NativeGit @('init', '--quiet', $nativeRepo)
            Assert-Equal '0' ([string]$initResult.ExitCode) 'The native Windows negative-control repository should initialize.'
            $nativeEolResult = Invoke-NativeGit @('-C', $nativeRepo, 'config', '--get', 'core.eol')
            Assert-True ($nativeEolResult.ExitCode -ne 0) 'The WSL-only core.eol setting must not apply to a native Windows repository.'

            $lineEndingFile = Join-Path $wslRepo 'line-endings.txt'
            [IO.File]::WriteAllText($lineEndingFile, "dirty`r`n", [Text.UTF8Encoding]::new($false))
            $checkoutResult = Invoke-NativeGit @('-C', $wslRepo, 'checkout', '--', 'line-endings.txt')
            Assert-Equal '0' ([string]$checkoutResult.ExitCode) 'Git should restore the tracked WSL text file.'
            Assert-Equal "first line`nsecond line`n" ([IO.File]::ReadAllText($lineEndingFile)) 'The WSL checkout should contain LF, not CRLF, line endings.'
            Write-Output "Windows Git $($versionMatch.Groups[1].Value) WSL trust, LF, and executable-mode checks passed."
        }
        finally {
            if ($null -eq $originalGlobalConfig) {
                Remove-Item Env:GIT_CONFIG_GLOBAL -ErrorAction SilentlyContinue
            } else {
                $env:GIT_CONFIG_GLOBAL = $originalGlobalConfig
            }
            if ($null -eq $originalNoSystem) {
                Remove-Item Env:GIT_CONFIG_NOSYSTEM -ErrorAction SilentlyContinue
            } else {
                $env:GIT_CONFIG_NOSYSTEM = $originalNoSystem
            }
            Remove-Item -LiteralPath $nativeTestRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

        $allKeys = @($keyA, $keyB, $keyC, $keyD)
        Test-WslGitSettings
        $normal = Invoke-RefreshCase -ScriptPath $RefreshScript -ProfileName 'normal profile with spaces' -AgentKeys $allKeys
    Assert-Equal '0' ([string]$normal.Warnings.Count) 'A complete agent should refresh without warnings.'
    $identityDir = Join-Path $normal.ProfilePath '.config\git\identities'
    Assert-Equal "Work O'Neil" (Get-GitConfigValue (Join-Path $identityDir 'work') 'user.name') 'Names with apostrophes must survive identity generation.'
    Assert-True ([IO.File]::ReadAllText((Join-Path $identityDir 'personal')).Contains(('Personal Ren' + [char]0xE9 + 'e'))) 'UTF-8 names must survive Windows PowerShell script decoding.'
    Assert-Equal "work.o'neil@example.test" (Get-GitConfigValue (Join-Path $identityDir 'work') 'user.email') 'Email addresses with apostrophes must survive identity generation.'
    Assert-Equal 'personal@example.test' (Get-GitConfigValue (Join-Path $identityDir 'personal') 'user.email') 'Personal identity email was not generated.'
    $suffixA = $fingerprintA.Substring(7)
    $suffixB = $fingerprintB.Substring(7)
    $transportKeyPath = Join-Path $normal.ProfilePath ".config\git\ssh_keys\$suffixA.pub"
    $signingKeyPath = Join-Path $normal.ProfilePath ".config\git\signing_keys\$suffixB.pub"
    Assert-Equal $keyA ([IO.File]::ReadAllText($transportKeyPath).Trim()) 'Shared transport fingerprints should write one verified public key.'
    Assert-Equal $keyB ([IO.File]::ReadAllText($signingKeyPath).Trim()) 'Separate signing fingerprints should write their own verified public key.'
    $personalSigningKey = (Get-GitConfigValue (Join-Path $identityDir 'personal') 'user.signingkey').Replace('\', '/')
    $expectedSigningKey = $signingKeyPath.Replace('\', '/')
    Assert-Equal $expectedSigningKey $personalSigningKey 'The profile should refer to its separate signing public key.'
    $sshConfig = [IO.File]::ReadAllText((Join-Path $normal.ProfilePath '.config\git\windows_ssh_config'))
    Assert-True $sshConfig.Contains("Host github.com-personal") 'Owner SSH alias was not generated.'
    Assert-True $sshConfig.Contains("IdentityFile `"$($transportKeyPath.Replace('\', '/'))`"") 'SSH IdentityFile paths with spaces must be quoted.'
    $includedConfig = (Join-Path $normal.ProfilePath '.ssh\config').Replace('\', '/')
    Assert-True $sshConfig.Contains("Include `"$includedConfig`"") 'Other hosts should use the profile SSH config.'
    $sshCommand = Get-Command ssh.exe -ErrorAction SilentlyContinue
    if ($null -ne $sshCommand -and -not $normal.ProfilePath.StartsWith('\\wsl.localhost\')) {
        $legacyConfigDir = Join-Path $normal.ProfilePath '.ssh'
        New-Item -ItemType Directory -Path $legacyConfigDir -Force | Out-Null
        $legacyConfig = @'
Host gitlab.example
  User preserved-user
Host github.com github.com-personal
  User inherited-user
  IdentityFile inherited-key
'@
        [IO.File]::WriteAllText((Join-Path $legacyConfigDir 'config'), $legacyConfig, [Text.UTF8Encoding]::new($false))
        $sshConfigPath = Join-Path $normal.ProfilePath '.config\git\windows_ssh_config'
        $otherHostOutput = Get-OpenSshConfig -SshPath $sshCommand.Source -ConfigPath $sshConfigPath -HostName 'gitlab.example'
        Assert-True ($otherHostOutput -contains 'user preserved-user') 'Other Git hosts should retain the existing SSH config.'
        $githubOutput = Get-OpenSshConfig -SshPath $sshCommand.Source -ConfigPath $sshConfigPath -HostName 'github.com-personal'
        Assert-True ($githubOutput -contains 'user git') 'GitHub aliases should use the pinned Git user.'
        Assert-True (-not ($githubOutput -contains 'user inherited-user')) 'Conflicting legacy GitHub config must not override pinned identities.'
        Assert-True (-not ($githubOutput -contains 'identityfile inherited-key')) 'Conflicting legacy GitHub keys must not be offered.'
    }
    else {
        Write-Output 'Native OpenSSH configuration check skipped (unavailable or WSL UNC ownership).'
    }
    $allowedSigners = [IO.File]::ReadAllLines((Join-Path $normal.ProfilePath '.config\git\allowed_signers'))
    Assert-Equal '3' ([string]$allowedSigners.Length) 'Allowed signers should include every configured account.'
    Assert-True ($allowedSigners -match '^personal@example\.test namespaces="git" ') 'Separate signing key must be included in allowed_signers.'
    Assert-True ($allowedSigners -match "^work\.o'neil@example\.test namespaces=`"git`" ") 'An apostrophe in an email must survive allowed_signers generation.'

    $missing = Invoke-RefreshCase -ScriptPath $RefreshScript -ProfileName 'missing-key profile' -AgentKeys @($keyA, $keyB, $keyC)
    Assert-True (Test-Path -LiteralPath (Join-Path $missing.ProfilePath '.config\git\identities\client')) 'A missing key must not prevent author identity generation.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $missing.ProfilePath ".config\git\signing_keys\$($fingerprintD.Substring(7)).pub"))) 'A different key must not be written for a missing fingerprint.'

    $duplicate = Invoke-RefreshCase -ScriptPath $RefreshScript -ProfileName 'duplicate-key profile' -AgentKeys @($keyA, $keyA, $keyB, $keyC, $keyD)
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $duplicate.ProfilePath ".config\git\ssh_keys\$suffixA.pub"))) 'A duplicate transport fingerprint must not be selected.'
    $duplicateAfterSuccess = Invoke-RefreshCase -ScriptPath $RefreshScript -ProfileName 'normal profile with spaces' -AgentKeys @($keyA, $keyA, $keyB, $keyC, $keyD)
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $duplicateAfterSuccess.ProfilePath ".config\git\ssh_keys\$suffixA.pub"))) 'A duplicate fingerprint must invalidate a previously cached transport key.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $duplicateAfterSuccess.ProfilePath ".config\git\signing_keys\$suffixA.pub"))) 'A duplicate fingerprint must invalidate a previously cached signing key.'

    $lockedGitDir = Join-Path (Join-Path $testRoot 'locked-agent profile') '.config\git'
    New-Item -ItemType Directory -Path $lockedGitDir -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $lockedGitDir 'allowed_signers'), 'cached trusted signer', [Text.UTF8Encoding]::new($false))
    $unavailable = Invoke-RefreshCase -ScriptPath $RefreshScript -ProfileName 'locked-agent profile' -AgentKeys @() -AgentMode unavailable
    Assert-True (Test-Path -LiteralPath (Join-Path $unavailable.ProfilePath '.config\git\identities\work')) 'Identities must still be generated when the agent is unavailable.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $unavailable.ProfilePath ".config\git\ssh_keys\$suffixA.pub"))) 'Unavailable agent keys must not be fabricated.'
    Assert-Equal 'cached trusted signer' ([IO.File]::ReadAllText((Join-Path $lockedGitDir 'allowed_signers'))) 'An unavailable agent should preserve the last verified signer list.'
    $recovered = Invoke-RefreshCase -ScriptPath $RefreshScript -ProfileName 'locked-agent profile' -AgentKeys $allKeys
    Assert-True (Test-Path -LiteralPath (Join-Path $recovered.ProfilePath ".config\git\ssh_keys\$suffixA.pub")) 'A later refresh should recover after the agent becomes available.'
    Assert-Equal '3' ([string]([IO.File]::ReadAllLines((Join-Path $lockedGitDir 'allowed_signers'))).Length) 'A successful retry should replace stale signer data.'

    $emptyGitDir = Join-Path (Join-Path $testRoot 'empty-agent profile') '.config\git'
    New-Item -ItemType Directory -Path $emptyGitDir -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $emptyGitDir 'allowed_signers'), 'stale signer', [Text.UTF8Encoding]::new($false))
    $emptyAgent = Invoke-RefreshCase -ScriptPath $RefreshScript -ProfileName 'empty-agent profile' -AgentKeys @() -AgentMode empty
    Assert-Equal '' ([IO.File]::ReadAllText((Join-Path $emptyAgent.ProfilePath '.config\git\allowed_signers'))) 'A readable agent with no configured keys should clear stale signer trust.'

    $nativeUnavailableGitDir = Join-Path (Join-Path $testRoot 'native unavailable profile') '.config\git'
    New-Item -ItemType Directory -Path $nativeUnavailableGitDir -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $nativeUnavailableGitDir 'allowed_signers'), 'cached trusted signer', [Text.UTF8Encoding]::new($false))
    $nativeUnavailable = Invoke-RefreshCase -ScriptPath $RefreshScript -ProfileName 'native unavailable profile' -AgentKeys @() -AgentMode native-unavailable -SshAddPath $nativeAgentScript
    $nativeUnavailableWarnings = $nativeUnavailable.Warnings -join "`n"
    Assert-True ($nativeUnavailableWarnings.Contains('Unlock 1Password and enable its SSH agent.')) "Native ssh-add stderr should produce actionable agent recovery guidance. Captured warnings: $nativeUnavailableWarnings"
    Assert-True (-not $nativeUnavailableWarnings.Contains('Error connecting to agent:')) 'Native ssh-add stderr should not replace the actionable recovery guidance.'
    Assert-Equal 'cached trusted signer' ([IO.File]::ReadAllText((Join-Path $nativeUnavailable.ProfilePath '.config\git\allowed_signers'))) 'An unavailable native agent should preserve the last verified signer list.'

    foreach ($emptyAgentMode in @('native-empty-stdout', 'native-empty-stderr')) {
        $profileName = "${emptyAgentMode} profile"
        $emptyGitDir = Join-Path (Join-Path $testRoot $profileName) '.config\git'
        New-Item -ItemType Directory -Path $emptyGitDir -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $emptyGitDir 'allowed_signers'), 'stale signer', [Text.UTF8Encoding]::new($false))
        $nativeEmpty = Invoke-RefreshCase -ScriptPath $RefreshScript -ProfileName $profileName -AgentKeys @() -AgentMode $emptyAgentMode -SshAddPath $nativeAgentScript
        Assert-Equal '' ([IO.File]::ReadAllText((Join-Path $nativeEmpty.ProfilePath '.config\git\allowed_signers'))) "A native empty-agent response on $emptyAgentMode should clear stale signer trust."
    }

    $unsigned = Invoke-RefreshCase -ScriptPath $UnsignedRefreshScript -ProfileName 'unsigned profile' -AgentKeys @($keyA, $keyC)
    $unsignedIdentity = Join-Path $unsigned.ProfilePath '.config\git\identities\personal'
    $unsignedText = [IO.File]::ReadAllText($unsignedIdentity)
    Assert-True (-not $unsignedText.Contains('signingkey')) 'Unsigned identities must not configure signing keys.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $unsigned.ProfilePath '.config\git\allowed_signers'))) 'Unsigned mode must not generate allowed_signers.'

    $realKeygen = Join-Path $env:WINDIR 'System32\OpenSSH\ssh-keygen.exe'
    if (Test-Path -LiteralPath $realKeygen) {
        $realProfile = Join-Path $testRoot 'real fingerprint profile'
        $env:DOTFILES_WINDOWS_TEST_AGENT_MODE = 'available'
        $realKey = ([IO.File]::ReadAllText($RealPublicKey)).Trim()
        [IO.File]::WriteAllText($agentFile, $realKey + "`n", [Text.UTF8Encoding]::new($false))
        & $RealRefreshScript -DuringApply -ProfilePath $realProfile -SshAddPath $agentScript -SshKeygenPath $realKeygen | Out-Null
        $realSuffix = $RealFingerprint.Substring(7).Replace('+', '-').Replace('/', '_')
        $realKeyPath = Join-Path $realProfile ".config\git\ssh_keys\$realSuffix.pub"
        Assert-Equal $realKey ([IO.File]::ReadAllText($realKeyPath).Trim()) 'Windows ssh-keygen must verify and select a real agent public key.'
    }
    else {
        Write-Output 'Windows ssh-keygen unavailable; real fingerprint check skipped.'
    }

    $manualProfile = Join-Path $testRoot 'manual failure profile'
    New-Item -ItemType Directory -Path $manualProfile -Force | Out-Null
    $env:DOTFILES_WINDOWS_TEST_AGENT_MODE = 'unavailable'
    [IO.File]::WriteAllText($agentFile, '', [Text.UTF8Encoding]::new($false))
    $hostPath = Join-Path $PSHOME 'powershell.exe'
    if (-not (Test-Path -LiteralPath $hostPath)) {
        $hostPath = Join-Path $PSHOME 'pwsh.exe'
    }
    if (Test-Path -LiteralPath $hostPath) {
        $processInfo = New-Object Diagnostics.ProcessStartInfo
        $processInfo.FileName = $hostPath
        $arguments = @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $RefreshScript, '-ProfilePath', $manualProfile, '-SshAddPath', $agentScript, '-SshKeygenPath', $keygenScript)
        $processInfo.Arguments = ($arguments | ForEach-Object { '"' + $_.Replace('"', '\"') + '"' }) -join ' '
        $processInfo.UseShellExecute = $false
        $process = [Diagnostics.Process]::Start($processInfo)
        $process.WaitForExit()
        Assert-Equal '1' ([string]$process.ExitCode) 'Manual refresh should return failure when the agent is unavailable.'
        $process.Dispose()
    }

    Write-Output 'Windows PowerShell refresh behavior checks passed.'
}
catch {
    Write-Error $_
    exit 1
}
finally {
    $env:DOTFILES_WINDOWS_TEST_AGENT_FILE = $originalAgentFile
    $env:DOTFILES_WINDOWS_TEST_AGENT_MODE = $originalAgentMode
    Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction SilentlyContinue
}