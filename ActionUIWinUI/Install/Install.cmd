@echo off
rem Installs this ActionUI package for the current user: double-click it, or run it in a terminal with the
rem options of setup\Install.ps1, which tells what it does (Get-Help alone cannot read it under the default script policy):
rem     powershell -NoProfile -ExecutionPolicy Bypass -Command "Get-Help .\setup\Install.ps1 -Detailed"
rem Windows PowerShell runs the script whatever the machine's script policy, for this run only.
rem The scripts are in the setup folder: with Explorer's hidden extensions, an Install.ps1 beside this file would
rem look the same, and Windows refuses to run it.
setlocal DisableDelayedExpansion
if exist "%~dp0setup\Install.ps1" goto run
rem Opened inside the zip, Explorer extracts this file alone.
echo The setup folder is not beside this file. Extract the whole zip first, then open the file in the extracted folder.
set status=1
goto done
:run
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup\Install.ps1" %*
set status=%errorlevel%
:done
rem Opened by a double-click (cmd /c), the window would close before the result could be read. The command line
rem is read with delayed expansion, after cmd has parsed the line: echoed with percent signs, a folder name with
rem an ampersand in it would split the line in two. Enabled only here, so an exclamation mark in the folder name
rem above stays as it is.
setlocal EnableDelayedExpansion
set "line=!cmdcmdline!"
if /i not "!line:/c=!"=="!line!" pause
exit /b %status%
