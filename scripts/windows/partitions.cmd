@echo off
rem Run scripts\partitions.py with a working Python 3 (not the Microsoft Store
rem stub). Used by backup-partitions.cmd and restore-partitions.cmd; can also
rem be run directly:  partitions.cmd backup^|verify^|list^|restore ...
setlocal
set "H3_PY="
py -3 -c "import sys" >nul 2>&1 && set "H3_PY=py -3"
if not defined H3_PY python -c "import sys; sys.exit(sys.version_info[0] != 3)" >nul 2>&1 && set "H3_PY=python"
if not defined H3_PY (
    echo [h3] ERROR: Python 3 is needed. Install it from https://www.python.org/downloads/
    echo      ^(tick "Add python.exe to PATH"^), then run this again.
    exit /b 2
)
%H3_PY% "%~dp0..\partitions.py" %*
exit /b %ERRORLEVEL%
