@echo off
rem Save every partition of the phone as .img files (needs root on the phone:
rem Magisk, or a recovery booted with fastboot boot). Double-click, or run:
rem   backup-partitions.cmd [folder] [--include-userdata] [--only NAME ...]
rem Run it again with the same folder to continue an interrupted backup.
call "%~dp0partitions.cmd" backup %*
set H3_RC=%ERRORLEVEL%
echo.
pause
exit /b %H3_RC%
