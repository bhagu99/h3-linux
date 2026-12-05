@echo off
rem Back up an Android phone over USB before unlocking it. Double-click this
rem file, or run:  backup-phone.cmd [destination folder] [-NoApks] [-NoHash]
rem See backup-phone.ps1 for what is and is not copied.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0backup-phone.ps1" %*
set H3_RC=%ERRORLEVEL%
echo.
pause
exit /b %H3_RC%
