@rem update-all for native Windows: runs ~\.config\dotfiles\update-all.ps1
@rem (dot_config/dotfiles/update-all.ps1.tmpl) whatever the execution policy.
@powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%USERPROFILE%\.config\dotfiles\update-all.ps1" %*
@exit /b %ERRORLEVEL%
