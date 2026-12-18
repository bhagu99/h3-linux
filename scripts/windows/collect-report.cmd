@echo off
rem Download the reports of a running H3 Linux phone over USB and run the
rem Phase 1 checks. Run it about a minute after temporary-boot.cmd.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0collect-report.ps1" %*
set H3_RC=%ERRORLEVEL%
echo.
pause
exit /b %H3_RC%
