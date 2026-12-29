<#
.SYNOPSIS
Uninstalls this ActionUI installation for the current user.

.DESCRIPTION
Removes what Install.ps1 put in place, as its record in the installed folder (install-record.json) lists it:
the installed files, the PATH entries it added, its Start menu shortcuts and its entry in Settings > Apps >
Installed apps. Files the record does not list (ones you added to the folder) stay, and so does the folder
then. The Windows App Runtime and WebView2's runtime stay: other programs use them.

The web data the programs keep (cookies, cache and site storage of web pages in their windows, in
%LOCALAPPDATA%\<program name>\WebView2) stays unless asked for: the folder is named after the program alone, so
other copies of the same program use it too. Run from Settings, it asks.

Settings runs it when the app is uninstalled there; in a terminal:
    powershell -NoProfile -ExecutionPolicy Bypass -File "<the installed folder>\setup\Uninstall.ps1"

.PARAMETER Pause
Waits for Enter before closing, so a window Settings opened shows the result, and asks whether to remove the
programs' web data too.

.PARAMETER RemoveWebData
Removes the programs' web data too, without asking.
#>
[CmdletBinding()]
param(
    [switch]$Pause,
    [switch]$RemoveWebData
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

# This script is in the installation's setup folder.
$installation = [System.IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot)).TrimEnd('\')
Import-Module (Join-Path $PSScriptRoot 'ActionUIInstall.psm1') -Force

function Finish([int]$Status) {
    if ($Pause) { [void](Read-Host 'Press Enter to close') }
    exit $Status
}

function Fail([string]$Message) {
    Write-Host "Uninstall: $Message" -ForegroundColor Red
    Finish 1
}

$recordPath = Join-Path $installation $RecordName
if (-not (Test-Path -LiteralPath $recordPath -PathType Leaf)) {
    Fail "no $RecordName in $installation, so nothing tells what to remove."
}
$record = Read-JsonFile $recordPath
if ([string]$record.id -notmatch '^[A-Za-z0-9][A-Za-z0-9 .-]*$') { Fail "$RecordName has an id it must not have: '$($record.id)'." }
Write-Host "Uninstalling $($record.name) $($record.version) from $installation"

$running = @(Get-ProcessesIn $installation)
if ($running.Count -gt 0) {
    Fail "programs of the installation are running: $($running -join ', '). Quit them, then uninstall again."
}
# Not in the folder being removed: a folder that is a process's current folder cannot be removed.
Set-Location -LiteralPath ([System.IO.Path]::GetTempPath())

# Every recorded path is checked before anything is removed.
$files = @()
try {
    foreach ($relative in @(Get-Field $record 'files')) { $files += Join-Inside $installation $relative 'A recorded file' }
} catch {
    Fail $_.Exception.Message
}

# The web data WebView2 keeps for the installed programs, where ActionUI puts it: %LOCALAPPDATA%\<the program's file
# name without .exe>\WebView2. Asked before anything is removed, removed at the end.
$webData = @()
$local = [string]$env:LOCALAPPDATA
if ($local) {
    foreach ($file in $files) {
        if (-not $file.EndsWith('.exe', [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        $name = [System.IO.Path]::GetFileNameWithoutExtension($file)
        # A plain name, never one that leads elsewhere ('.', '..').
        if ($name -notmatch '^[A-Za-z0-9][A-Za-z0-9 ._-]*$') { continue }
        $folder = Join-Path (Join-Path $local $name) 'WebView2'
        if (Test-Path -LiteralPath $folder -PathType Container) { $webData += $folder }
    }
}
$webData = @($webData | Select-Object -Unique)
$removeData = [bool]$RemoveWebData
if ($webData.Count -gt 0 -and -not $removeData -and $Pause) {
    Write-Host 'The programs keep web data (cookies, cache and site storage of web pages in their windows) in:'
    foreach ($folder in $webData) { Write-Host "    $folder" }
    Write-Host 'Other copies of the same programs use it too.'
    $removeData = (Read-Host 'Remove it as well? [y/N]') -match '^\s*(y|yes)\s*$'
}

# The Settings entry, when it is this installation's.
$entry = [string](Get-Field $record 'settingsEntry')
if ($entry) {
    $key = Join-Path $UninstallRoot $record.id
    $location = (Get-ItemProperty -LiteralPath $key -Name InstallLocation -ErrorAction SilentlyContinue)
    if ($null -ne $location -and [string]::Equals(([string]$location.InstallLocation).TrimEnd('\'), $installation, [System.StringComparison]::OrdinalIgnoreCase)) {
        Remove-Item -LiteralPath $key -Recurse -Force
        Write-Host 'Removed its entry from Settings > Apps.'
    }
}

# The Start menu shortcuts it made, when they still lead into this installation.
$shell = New-Object -ComObject WScript.Shell
$programs = [System.IO.Path]::GetFullPath([Environment]::GetFolderPath('Programs')).TrimEnd('\') + '\'
foreach ($link in @(Get-Field $record 'shortcuts')) {
    $full = [System.IO.Path]::GetFullPath([string]$link)
    if (-not $full.StartsWith($programs, [System.StringComparison]::OrdinalIgnoreCase) -or -not $full.EndsWith('.lnk', [System.StringComparison]::OrdinalIgnoreCase)) { continue }
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { continue }
    $target = [string]$shell.CreateShortcut($full).TargetPath
    if ($target.StartsWith($installation + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
        Remove-Item -LiteralPath $full -Force
        Write-Host "Removed '$([System.IO.Path]::GetFileNameWithoutExtension($full))' from the Start menu."
    }
}

# The PATH entries it added, when they name a folder of this installation.
foreach ($folder in @(Get-Field $record 'path')) {
    $full = [System.IO.Path]::GetFullPath([string]$folder).TrimEnd('\')
    if ($full.StartsWith($installation + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
        Remove-UserPathEntry $full
        Write-Host "Removed $full from your PATH."
    }
}

# The files, then the folders they leave empty (the deepest first), then the record and the folder itself.
$kept = 0
foreach ($file in $files) {
    if (Test-Path -LiteralPath $file -PathType Leaf) {
        try {
            Remove-Item -LiteralPath $file -Force
        } catch {
            Write-Warning "Could not remove ${file}: $($_.Exception.Message)"
            $kept++
        }
    }
}
# The record stays while a file it lists does: running Install there again then updates the installation, and
# Uninstall removes it.
if ($kept -eq 0) { Remove-Item -LiteralPath $recordPath -Force -ErrorAction SilentlyContinue }
# Only the folders that held recorded files, never one the user made, nor one behind a link (Windows PowerShell's
# Get-ChildItem -Recurse would follow a junction out of the installation).
$folders = @($files | ForEach-Object {
        $parent = Split-Path -Parent $_
        while ($parent.Length -gt $installation.Length) {
            $parent
            $parent = Split-Path -Parent $parent
        }
    } | Sort-Object -Unique | Sort-Object { $_.Length } -Descending)
foreach ($folder in $folders) {
    $item = Get-Item -LiteralPath $folder -Force -ErrorAction SilentlyContinue
    if ($null -eq $item -or -not $item.PSIsContainer -or ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) { continue }
    if (@(Get-ChildItem -LiteralPath $folder -Force).Count -eq 0) {
        # A folder Explorer has open cannot be removed; it stays, as a file the user added would.
        Remove-Item -LiteralPath $folder -Force -ErrorAction SilentlyContinue
    }
}
if (@(Get-ChildItem -LiteralPath $installation -Force).Count -eq 0) {
    try {
        Remove-Item -LiteralPath $installation -Force
        Write-Host "Removed $installation."
    } catch {
        Write-Warning "Could not remove the empty folder ${installation}: $($_.Exception.Message)"
    }
} elseif ($kept -eq 0) {
    Write-Host "Left ${installation}: it holds files the installation did not put there."
}
if ($removeData) {
    foreach ($folder in $webData) {
        $item = Get-Item -LiteralPath $folder -Force -ErrorAction SilentlyContinue
        $parent = Get-Item -LiteralPath (Split-Path -Parent $folder) -Force -ErrorAction SilentlyContinue
        if ($null -eq $item -or $null -eq $parent -or (($item.Attributes -bor $parent.Attributes) -band [System.IO.FileAttributes]::ReparsePoint)) { continue }
        try {
            # A link inside is removed itself, never what it leads to.
            Remove-FolderTree $item.FullName
            Write-Host "Removed the web data in $folder."
        } catch {
            Write-Warning "Could not remove the web data in ${folder} (a copy of the program may be running): $($_.Exception.Message)"
            continue
        }
        # The program's folder too when that leaves it empty; another program of the same name may keep files there.
        if (@(Get-ChildItem -LiteralPath $parent.FullName -Force).Count -eq 0) {
            Remove-Item -LiteralPath $parent.FullName -Force -ErrorAction SilentlyContinue
        }
    }
} elseif ($webData.Count -gt 0) {
    Write-Host "Kept the programs' web data in: $($webData -join ', '). Delete those folders to remove it."
}
if ($kept -gt 0) {
    Write-Warning "$kept files could not be removed. Quit what uses them, then run Install again with -Destination `"$installation`" and uninstall again."
    Finish 1
}
Write-Host "Uninstalled $($record.name)."
Finish 0
