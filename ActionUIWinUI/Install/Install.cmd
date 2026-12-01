@echo off
rem Installs this ActionUI package for the current user: double-click it, or run it in a terminal (with the
rem options of Install.ps1, which tells what it does: Get-Help .\Install.ps1 -Detailed).
rem Windows PowerShell runs the script whatever the machine's script policy, for this run only.
setlocal
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install.ps1" %*
set status=%errorlevel%
rem Opened by a double-click (cmd /c), the window would close before the result could be read. The command line
rem is read with delayed expansion, after cmd has parsed the line: echoed with percent signs, a folder name with
rem an ampersand in it would split the line in two. Enabled only here, so an exclamation mark in the folder name
rem above stays as it is.
setlocal EnableDelayedExpansion
set "line=!cmdcmdline!"
if /i not "!line:/c=!"=="!line!" pause
exit /b %status%
