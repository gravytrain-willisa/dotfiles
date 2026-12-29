@rem `codex` on native Windows. winget (OpenAI.Codex) unpacks a zip whose exe is
@rem named codex-<arch>-pc-windows-msvc.exe, and only adds a `codex` command by
@rem symlink, which Windows refuses without Developer Mode or admin rights.
@echo off
setlocal
set "CODEX_EXE="
for /d %%D in ("%LOCALAPPDATA%\Microsoft\WinGet\Packages\OpenAI.Codex_*") do for %%F in ("%%D\codex-*-pc-windows-msvc.exe") do set "CODEX_EXE=%%F"
if not defined CODEX_EXE echo Codex CLI not found. Run: winget install --id OpenAI.Codex -e 1>&2
if not defined CODEX_EXE exit /b 1
"%CODEX_EXE%" %*
exit /b %ERRORLEVEL%
