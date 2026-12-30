<#
.SYNOPSIS
Installs this ActionUI package for the current user.

.DESCRIPTION
Copies the package's programs to a folder of the user's (by default %LOCALAPPDATA%\Programs\<the package's
folder name>), adds their folder to the user's PATH, adds the package's Start menu shortcuts and an entry in
Settings > Apps > Installed apps, from which it can be uninstalled (or with setup\Uninstall.ps1 in the
installed folder). Run it again to update an installation in place. A version from before there was an installer,
unpacked by hand in a folder inside that folder, is replaced too. The installed copies do not carry the mark Windows
puts on files downloaded from the internet; the package's files keep it.

It checks what the programs need on the machine: the Windows App Runtime (WinUI), which it offers to install
from Microsoft when it is missing, and WebView2's runtime (web pages), which Windows 11 has. It needs no
administrator rights, and changes nothing outside the user's own folders and settings.

It is in the unpacked package's setup folder: Install.cmd beside that folder runs it, or in a terminal
    powershell -NoProfile -ExecutionPolicy Bypass -File .\setup\Install.ps1

.PARAMETER Destination
The folder to install in, instead of %LOCALAPPDATA%\Programs\<the package's folder name>. It must be empty, not
exist, or hold an earlier version of this package, installed or unpacked by hand.

.PARAMETER NoPath
Leaves the user's PATH as it is.

.PARAMETER NoShortcuts
Adds no Start menu shortcuts.

.PARAMETER InstallRuntime
Installs the Windows App Runtime from Microsoft when it is missing, without asking.

.PARAMETER SkipRuntime
Does not check the Windows App Runtime (the programs do not start without it).
#>
[CmdletBinding()]
param(
    [string]$Destination,
    [switch]$NoPath,
    [switch]$NoShortcuts,
    [switch]$InstallRuntime,
    [switch]$SkipRuntime
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# This script and what it needs are in the package's setup folder.
$package = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $PSScriptRoot 'ActionUIInstall.psm1') -Force

# The scripts that install, which stay in the package; everything else listed in SHA256SUMS.txt is installed.
$installerOnly = @('setup\Install.ps1', 'Install.cmd')

function Fail([string]$Message) {
    Write-Host "Install: $Message" -ForegroundColor Red
    exit 1
}

# MARK: - The package

try {
    $description = Read-PackageDescription $PSScriptRoot
} catch {
    Fail $_.Exception.Message
}
Write-Host "Installing $($description.name) $($description.version) ($($description.architecture)) for $env:USERNAME"

# The machine: the package's architecture, or an x64 package on Arm64 (Windows runs it emulated).
$machine = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString().ToLowerInvariant()
if ($machine -ne $description.architecture -and -not ($machine -eq 'arm64' -and $description.architecture -eq 'x64')) {
    Fail "this package is for $($description.architecture) Windows, and this machine is $machine. Download the $machine package."
}
if ($machine -ne $description.architecture) {
    Write-Warning "This package is for x64 Windows; on this Arm64 machine its programs run emulated, slower. An arm64 package runs natively."
}

# Every file the package lists, checked against its SHA-256: an unpacking that stopped part way, or a file changed
# since the package was made, is found before anything is installed.
$sumsPath = Join-Path $package 'SHA256SUMS.txt'
if (-not (Test-Path -LiteralPath $sumsPath -PathType Leaf)) {
    Fail 'no SHA256SUMS.txt in the package''s folder: unpack the whole archive again.'
}
$files = @()
foreach ($line in [System.IO.File]::ReadAllLines($sumsPath)) {
    if ($line.Trim() -eq '') { continue }
    if ($line -notmatch '^([0-9a-fA-F]{64}) [ *](.+)$') { Fail "SHA256SUMS.txt has a line it should not have: '$line'" }
    $expected = $Matches[1]
    $relative = $Matches[2].Replace('/', '\')
    try {
        $source = Join-Inside $package $relative 'A listed file'
    } catch {
        Fail $_.Exception.Message
    }
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
        Fail "the package has no ${relative}: unpack the whole archive again."
    }
    $actual = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
    if ($actual -ne $expected.ToUpperInvariant()) {
        Fail "$relative is not the file the package was made with (SHA-256 differs): unpack the archive again."
    }
    if ($installerOnly -notcontains $relative) { $files += $relative }
}
$files += 'SHA256SUMS.txt'
foreach ($needed in "setup\$DescriptionName", 'setup\Uninstall.ps1', 'setup\ActionUIInstall.psm1') {
    if ($files -notcontains $needed) { Fail "SHA256SUMS.txt does not list $needed." }
}

# MARK: - Where

# An installation of this package elsewhere, by its Settings entry: updated where it is, never left behind with its
# entry taken over by a second one.
$installed = $null
$entry = Get-ItemProperty -LiteralPath (Join-Path $UninstallRoot $description.id) -Name InstallLocation -ErrorAction SilentlyContinue
if ($null -ne $entry -and -not [string]::IsNullOrWhiteSpace([string]$entry.InstallLocation) -and
    (Test-Path -LiteralPath (Join-Path ([string]$entry.InstallLocation) $RecordName) -PathType Leaf)) {
    $installed = [System.IO.Path]::GetFullPath([string]$entry.InstallLocation).TrimEnd('\')
}
if ([string]::IsNullOrWhiteSpace($Destination)) {
    if ($null -ne $installed) {
        $Destination = $installed
    } else {
        $Destination = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) (Join-Path 'Programs' $description.folder)
    }
}
$Destination = [System.IO.Path]::GetFullPath($Destination).TrimEnd('\')
if ($null -ne $installed -and -not [string]::Equals($installed, $Destination, [System.StringComparison]::OrdinalIgnoreCase)) {
    Fail "$($description.name) is installed in $installed. Uninstall it first (Settings > Apps), or update it there: run Install without -Destination."
}
# PATH separates its entries with ";": a folder with one in its name would go on PATH as two other entries, which
# Uninstall could not find to remove.
if (-not $NoPath -and $Destination.Contains(';')) {
    Fail "the folder's name has a "";"", which PATH cannot hold; choose another with -Destination, or use -NoPath."
}
$recordPath = Join-Path $Destination $RecordName
$previous = $null
$unpackedHere = @()
# Versions of this package unpacked by hand inside the destination, each in a folder of its own, as the packages
# without an installer were to be: the files of each, by the folder's path.
$unpacked = @{}
$program = [string](Get-Field $description 'icon')
if (Test-Path -LiteralPath $Destination) {
    if (-not (Test-Path -LiteralPath $Destination -PathType Container)) { Fail "$Destination is a file, not a folder." }
    foreach ($folder in @(Get-ChildItem -LiteralPath $Destination -Directory -Force)) {
        if ($folder.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { continue }
        $unpackedFiles = @(Get-UnpackedPackageFiles $folder.FullName $program)
        if ($unpackedFiles.Count -gt 0) { $unpacked[$folder.FullName] = $unpackedFiles }
    }
    $unpackedHere = @(Get-UnpackedPackageFiles $Destination $program)
    if (Test-Path -LiteralPath $recordPath -PathType Leaf) {
        $previous = Read-JsonFile $recordPath
        if ($previous.id -ne $description.id) {
            Fail "$Destination holds another package's installation ($($previous.id)); choose another folder with -Destination."
        }
    } elseif ($unpackedHere.Count -gt 0) {
        # Unpacked by hand right here: updated as an installation, with its own list as the record.
        $previous = [pscustomobject]@{ version = 'unknown, unpacked by hand'; files = $unpackedHere }
    } elseif ($unpacked.Count -gt 0) {
        # What else is there stays, and must not be overwritten, or removed later as this installation's.
        foreach ($relative in $files) {
            if (Test-Path -LiteralPath (Join-Path $Destination $relative)) {
                Fail "$Destination already has a $relative, which this package would replace; move it away, or choose another folder with -Destination."
            }
        }
    } elseif (@(Get-ChildItem -LiteralPath $Destination -Force).Count -gt 0) {
        # Never mixed into, or removed later with, files this script did not put there.
        Fail "$Destination holds files that are not this package's; move them away, or choose another folder with -Destination."
    }
}
$package = [System.IO.Path]::GetFullPath($package).TrimEnd('\')
if ($Destination.TrimEnd('\') -eq $package) { Fail 'the package cannot be installed into its own folder; choose another with -Destination.' }

$running = @(Get-ProcessesIn $Destination)
if ($running.Count -gt 0) {
    Fail "programs of the installation are running: $($running -join ', '). Quit them, then run Install again."
}

# MARK: - What the programs need

$runtimeMissing = $false
if (-not $SkipRuntime -and (Get-Field $description 'windowsAppRuntime')) {
    $minimum = [version]$description.windowsAppRuntime
    if (Test-WindowsAppRuntime $minimum $description.architecture) {
        Write-Host "The Windows App Runtime $($minimum.Major).x (at least $minimum) is installed."
    } else {
        $url = [string](Get-Field $description 'windowsAppRuntimeInstaller')
        Write-Host "The programs need the Windows App Runtime $($minimum.Major).x (at least $minimum, $($description.architecture)), which is not installed."
        $install = [bool]$InstallRuntime
        if (-not $install -and $url -and [Environment]::UserInteractive) {
            try {
                $choice = $Host.UI.PromptForChoice('Windows App Runtime', "Download Microsoft's installer from $url and run it?",
                    [System.Management.Automation.Host.ChoiceDescription[]]@('&Yes', '&No'), 0)
                $install = ($choice -eq 0)
            } catch {
                # PowerShell started with -NonInteractive cannot ask: as No (-InstallRuntime says yes).
                $install = $false
            }
        }
        if ($install -and $url) {
            $work = Join-Path ([System.IO.Path]::GetTempPath()) ('actionui-install-' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $work | Out-Null
            try {
                $installer = Join-Path $work "WindowsAppRuntimeInstall-$($description.architecture).exe"
                # Windows PowerShell 5.1 may not offer TLS 1.2 by itself.
                [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
                Write-Host "Downloading $url"
                Invoke-WebRequest -Uri $url -OutFile $installer -UseBasicParsing
                if (-not (Test-MicrosoftSignature $installer)) {
                    Fail 'the downloaded installer does not carry a valid Microsoft signature; it was not run.'
                }
                # It shows nothing while it works, which took about 6 minutes on a test machine.
                Write-Host 'Running the Windows App Runtime installer (it shows nothing and can take several minutes)'
                & $installer --quiet
                $status = $LASTEXITCODE
                if ($status -ne 0) { Write-Warning "The Windows App Runtime installer ended with status $status." }
            } finally {
                Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
            }
            if (-not (Test-WindowsAppRuntime $minimum $description.architecture)) {
                Write-Warning "The Windows App Runtime $minimum is still not installed (Microsoft's installer may give an older one); the programs will not start until it is."
                $runtimeMissing = $true
            }
        } else {
            $runtimeMissing = $true
        }
    }
}
if ($null -eq (Get-WebView2Version)) {
    Write-Warning 'Microsoft Edge WebView2 Runtime is not installed: web pages in ActionUI windows will not show. Get it from https://developer.microsoft.com/microsoft-edge/webview2/'
}

# MARK: - Installing

if ($null -ne $previous) {
    Write-Host "Updating the installation in $Destination (version $($previous.version))"
    # The earlier version's files go first: a file this version no longer has must not stay behind. Every recorded
    # path is checked before any is removed.
    $oldFiles = @()
    try {
        foreach ($relative in @(Get-Field $previous 'files')) { $oldFiles += Join-Inside $Destination $relative 'A recorded file' }
    } catch {
        Fail $_.Exception.Message
    }
    foreach ($old in $oldFiles) {
        if ((Test-Path -LiteralPath $old -PathType Leaf) -and -not (Test-LinkBetween $Destination $old)) { Remove-Item -LiteralPath $old -Force }
    }
} else {
    Write-Host "Installing in $Destination"
}
New-Item -ItemType Directory -Path $Destination -Force | Out-Null
# The record first, listing what is about to be copied: an installation that stops part way can still be
# updated or uninstalled. An update keeps the earlier installation's PATH entries, shortcuts and Settings entry in
# it until this one has replaced them, and each change below is recorded as soon as it is made.
$record = [ordered]@{
    id = $description.id
    name = $description.name
    version = $description.version
    architecture = $description.architecture
    files = @($files)
    path = @(Get-Field $previous 'path')
    shortcuts = @(Get-Field $previous 'shortcuts')
    settingsEntry = $(if ([string](Get-Field $previous 'settingsEntry')) { $description.id } else { $null })
}
Write-JsonFile $recordPath $record
foreach ($relative in $files) {
    $target = Join-Inside $Destination $relative 'A listed file'
    New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $package $relative) -Destination $target -Force
    # The copy keeps the mark Windows puts on what comes from the internet (Explorer puts it on every file it takes
    # out of a downloaded zip), and then SmartScreen asks again when a program is started. Running Install is the
    # user's decision to trust the package, and the copy matches SHA256SUMS.txt: as with files an installer writes
    # itself, the installed copies carry no mark. The package's own files keep it.
    Unblock-File -LiteralPath $target
}

# The PATH entries this installation added (an entry already there, by an earlier installation or by hand, stays
# the user's), kept from an update so Uninstall.ps1 removes them.
$addedPath = @(Get-Field $previous 'path')
if (-not $NoPath) {
    foreach ($relative in @(Get-Field $description 'path')) {
        $folder = Join-Inside $Destination $relative 'A PATH folder'
        if (Add-UserPathEntry $folder) {
            Write-Host "Added $folder to your PATH (terminals opened from now on find the programs)."
            $addedPath += $folder
            $record.path = @($addedPath | Select-Object -Unique)
            Write-JsonFile $recordPath $record
        }
    }
}
$record.path = @($addedPath | Select-Object -Unique)

$shortcuts = @()
if (-not $NoShortcuts) {
    $programs = [Environment]::GetFolderPath('Programs')
    $shell = New-Object -ComObject WScript.Shell
    foreach ($shortcut in @(Get-Field $description 'shortcuts')) {
        $target = Join-Inside $Destination $shortcut.target 'A shortcut target'
        $link = Join-Path $programs ($shortcut.name + '.lnk')
        $created = $shell.CreateShortcut($link)
        $created.TargetPath = $target
        $created.WorkingDirectory = Split-Path -Parent $target
        $created.Description = $shortcut.name
        $created.Save()
        $shortcuts += $link
        $record.shortcuts = @(@(Get-Field $previous 'shortcuts') + $shortcuts | Select-Object -Unique)
        Write-JsonFile $recordPath $record
        Write-Host "Added '$($shortcut.name)' to the Start menu."
    }
}
# An earlier version's shortcuts this one does not have are removed, when they are in the Start menu's folder and
# still lead into this installation (as Uninstall.ps1 checks).
$programsFolder = [System.IO.Path]::GetFullPath([Environment]::GetFolderPath('Programs')).TrimEnd('\') + '\'
foreach ($link in @(Get-Field $previous 'shortcuts')) {
    $full = [System.IO.Path]::GetFullPath([string]$link)
    if ($shortcuts -contains $full -or -not (Test-Path -LiteralPath $full -PathType Leaf)) { continue }
    if (-not $full.StartsWith($programsFolder, [System.StringComparison]::OrdinalIgnoreCase) -or -not $full.EndsWith('.lnk', [System.StringComparison]::OrdinalIgnoreCase)) { continue }
    $existing = (New-Object -ComObject WScript.Shell).CreateShortcut($full)
    $target = [string]$existing.TargetPath
    if ($target.StartsWith($Destination + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
        Remove-Item -LiteralPath $full -Force
    }
}
$record.shortcuts = @($shortcuts)
Write-JsonFile $recordPath $record

# The entry in Settings > Apps > Installed apps, which runs Uninstall.ps1.
$key = Join-Path $UninstallRoot $description.id
$powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$uninstall = Join-Path $Destination 'setup\Uninstall.ps1'
$size = 0
foreach ($relative in $files) { $size += (Get-Item -LiteralPath (Join-Path $Destination $relative)).Length }
# Recorded before the entry is made (Uninstall.ps1 removes it only when its InstallLocation is this installation).
$record.settingsEntry = $description.id
Write-JsonFile $recordPath $record
# Made only when missing: New-Item -Force would make an existing entry anew, without its values for a moment.
if (-not (Test-Path -LiteralPath $key)) { New-Item -Path $key -Force | Out-Null }
$values = [ordered]@{
    DisplayName = $description.name
    DisplayVersion = $description.version
    Publisher = $description.publisher
    InstallLocation = $Destination
    InstallDate = (Get-Date -Format 'yyyyMMdd')
    UninstallString = "`"$powershell`" -NoProfile -ExecutionPolicy Bypass -File `"$uninstall`" -Pause"
    QuietUninstallString = "`"$powershell`" -NoProfile -ExecutionPolicy Bypass -File `"$uninstall`""
}
foreach ($name in $values.Keys) { New-ItemProperty -LiteralPath $key -Name $name -Value $values[$name] -PropertyType String -Force | Out-Null }
New-ItemProperty -LiteralPath $key -Name EstimatedSize -Value ([int][math]::Ceiling($size / 1024)) -PropertyType DWord -Force | Out-Null
New-ItemProperty -LiteralPath $key -Name NoModify -Value 1 -PropertyType DWord -Force | Out-Null
New-ItemProperty -LiteralPath $key -Name NoRepair -Value 1 -PropertyType DWord -Force | Out-Null
$icon = [string](Get-Field $description 'icon')
if ($icon) { New-ItemProperty -LiteralPath $key -Name DisplayIcon -Value (Join-Inside $Destination $icon 'The icon') -PropertyType String -Force | Out-Null }

# The versions unpacked by hand, once this one is in place. A package with an installer is where an installation comes
# from (perhaps this one), not an earlier installation: it stays.
foreach ($folder in @($unpacked.Keys)) {
    if (@($unpacked[$folder] | Where-Object { (Split-Path -Leaf $_) -eq 'Install.ps1' }).Count -gt 0) { continue }
    $oldFiles = @($unpacked[$folder] | ForEach-Object { Join-Inside $folder $_ 'A listed file' })
    # Its program and its list are last: running Install again finds what could not be removed by them.
    $last = @((Join-Path $folder $program), (Join-Path $folder 'SHA256SUMS.txt'))
    $failed = $null
    foreach ($old in @($oldFiles | Where-Object { $last -notcontains $_ }) + $last) {
        if (-not (Test-Path -LiteralPath $old -PathType Leaf) -or (Test-LinkBetween $folder $old)) { continue }
        try {
            Remove-Item -LiteralPath $old -Force
        } catch {
            $failed = "${old}: $($_.Exception.Message)"
            break
        }
    }
    Remove-EmptiedFolders $Destination $oldFiles
    if ($null -ne $failed) {
        Write-Warning "Could not remove all of the earlier version in $folder ($failed). Run Install again to remove the rest, or delete the folder."
    } elseif (Test-Path -LiteralPath $folder) {
        Write-Host "Removed the earlier version from $folder; what is left there is not the package's."
    } else {
        Write-Host "Removed the earlier version in $folder."
    }
    Write-Host "What was set up with a path in that folder, such as an MCP client, needs the new path in $Destination."
}

Write-Host "Installed $($description.name) $($description.version) in $Destination."
foreach ($line in @(Get-Field $description 'notes')) {
    Write-Host ($line.Replace('{install}', $Destination))
}
if ($runtimeMissing) {
    Write-Warning "The programs need the Windows App Runtime $($description.windowsAppRuntime) ($($description.architecture)) to start: run Install again and let it install it, or get it from https://learn.microsoft.com/windows/apps/windows-app-sdk/downloads"
    exit 2
}
exit 0
