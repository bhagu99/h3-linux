@echo off
rem Boot H3 Linux once from memory with fastboot (writes nothing to the phone).
rem Phone in fastboot mode first:  adb reboot bootloader
rem   temporary-boot.cmd [path\to\boot.img] [-Fastboot path\to\fastboot.exe]
rem The default image is out\boot.img. See temporary-boot.ps1.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0temporary-boot.ps1" %*
set H3_RC=%ERRORLEVEL%
echo.
pause
exit /b %H3_RC%
