@echo off
rem Write partition images from a backup back to the phone with fastboot.
rem   restore-partitions.cmd [folder] os                 the Android system (both slots)
rem   restore-partitions.cmd [folder] boot_a boot_b      chosen partitions
rem   restore-partitions.cmd [folder] persist --critical device-unique partitions
rem   add --dry-run to only show what would be written
rem Without arguments it lists the newest backup. The folder defaults to the
rem newest backup\partitions-* folder.
if "%~1"=="" (
    call "%~dp0partitions.cmd" list
    echo.
    echo Name the partitions to write, for example:  restore-partitions.cmd os
    echo.
    pause
    exit /b 0
)
call "%~dp0partitions.cmd" restore %*
set H3_RC=%ERRORLEVEL%
echo.
pause
exit /b %H3_RC%
