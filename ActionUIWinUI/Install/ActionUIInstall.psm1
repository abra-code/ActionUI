# ActionUIInstall.psm1 - what Install.ps1 and Uninstall.ps1 share: the package's description (install.json), the
# record of an installation (install-record.json), the user's PATH, and the checks of what the programs need.
# Windows PowerShell 5.1 or PowerShell 7; no administrator rights.

Set-StrictMode -Version 3.0

# The record an installation keeps in its folder, listing what it put where, so an update or Uninstall.ps1 removes
# exactly that.
$script:RecordName = 'install-record.json'
# The package's description, beside the scripts.
$script:DescriptionName = 'install.json'
# Where Settings lists the installed apps of the current user.
$script:UninstallRoot = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall'

function Read-JsonFile([string]$Path) {
    # As UTF-8 whatever the PowerShell version's default.
    $text = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
    return $text | ConvertFrom-Json
}

function Write-JsonFile([string]$Path, $Value) {
    $text = $Value | ConvertTo-Json -Depth 6
    # UTF-8 without a byte order mark, which Windows PowerShell 5.1's Set-Content would write.
    [System.IO.File]::WriteAllText($Path, $text + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
}

# A relative path inside a package or an installation: no drive, no root, no "..", no ":" (an alternate stream).
# Throws otherwise, so a description or a record cannot send a copy or a removal elsewhere.
function Assert-RelativePath([string]$Path, [string]$What) {
    if ([string]::IsNullOrWhiteSpace($Path) -or [System.IO.Path]::IsPathRooted($Path) -or $Path.Contains(':')) {
        throw "$What is not a relative path: '$Path'"
    }
    foreach ($part in ($Path -split '[\\/]')) {
        if ($part -eq '..' -or $part -eq '.' -or $part -eq '') {
            throw "$What is not a plain relative path: '$Path'"
        }
    }
}

# The package's description, checked: what the scripts read from it is used in paths and in the registry.
function Read-PackageDescription([string]$Folder) {
    $path = Join-Path $Folder $script:DescriptionName
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "No $($script:DescriptionName) beside the script: unpack the whole archive again."
    }
    $description = Read-JsonFile $path
    foreach ($field in 'id', 'name', 'folder', 'version', 'architecture', 'publisher') {
        if (-not ($description.PSObject.Properties.Name -contains $field) -or [string]::IsNullOrWhiteSpace([string]$description.$field)) {
            throw "$($script:DescriptionName) has no $field."
        }
    }
    # The id names a registry key and the folder a folder: letters, digits, spaces, dots and hyphens only.
    if ($description.id -notmatch '^[A-Za-z0-9][A-Za-z0-9 .-]*$') { throw "$($script:DescriptionName): the id '$($description.id)' has characters it must not have." }
    if ($description.folder -notmatch '^[A-Za-z0-9][A-Za-z0-9 .-]*$') { throw "$($script:DescriptionName): the folder '$($description.folder)' has characters it must not have." }
    if ($description.architecture -notin 'x64', 'arm64') { throw "$($script:DescriptionName): unknown architecture '$($description.architecture)'." }
    foreach ($entry in @(Get-Field $description 'path')) { Assert-RelativePath $entry 'A PATH folder' }
    foreach ($shortcut in @(Get-Field $description 'shortcuts')) {
        if ($shortcut.name -notmatch '^[A-Za-z0-9][A-Za-z0-9 .-]*$') { throw "$($script:DescriptionName): the shortcut name '$($shortcut.name)' has characters it must not have." }
        Assert-RelativePath $shortcut.target 'A shortcut target'
    }
    return $description
}

# A field of a description or a record, or an empty list when it has none (or there is no record).
function Get-Field($Object, [string]$Name) {
    if ($null -ne $Object -and $Object.PSObject.Properties.Name -contains $Name -and $null -ne $Object.$Name) {
        return $Object.$Name
    }
    return @()
}

# The full path of `Relative` inside `Root`, checked to stay inside it.
function Join-Inside([string]$Root, [string]$Relative, [string]$What) {
    Assert-RelativePath $Relative $What
    $full = [System.IO.Path]::GetFullPath((Join-Path $Root $Relative))
    $prefix = [System.IO.Path]::GetFullPath($Root).TrimEnd('\') + '\'
    if (-not $full.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "$What leaves the folder: '$Relative'"
    }
    return $full
}

# The files a package unpacked in `Folder` has, by its SHA256SUMS.txt (relative paths, that file included), or none when
# `Folder` holds no such package: its list must name `Program`, the package's own program, which must be there. Packages
# older than the installer were unpacked by hand, each version in a folder of its own.
function Get-UnpackedPackageFiles([string]$Folder, [string]$Program) {
    $sums = Join-Path $Folder 'SHA256SUMS.txt'
    if (-not $Program -or -not (Test-Path -LiteralPath $sums -PathType Leaf) -or
        -not (Test-Path -LiteralPath (Join-Path $Folder $Program) -PathType Leaf)) { return @() }
    $listed = @()
    foreach ($line in [System.IO.File]::ReadAllLines($sums)) {
        if ($line.Trim() -eq '') { continue }
        if ($line -notmatch '^[0-9a-fA-F]{64} [ *](.+)$') { return @() }
        $relative = $Matches[1].Replace('/', '\')
        try {
            [void](Join-Inside $Folder $relative 'A listed file')
        } catch {
            return @()
        }
        $listed += $relative
    }
    if ($listed -notcontains $Program) { return @() }
    return $listed + 'SHA256SUMS.txt'
}

# Whether a folder between `Root` and `Path` (a full path inside it) is a link, such as a junction: what is behind one
# is not inside `Root`, and a removal there would remove another folder's file.
function Test-LinkBetween([string]$Root, [string]$Path) {
    $parent = Split-Path -Parent $Path
    while ($parent.Length -gt $Root.TrimEnd('\').Length) {
        $item = Get-Item -LiteralPath $parent -Force -ErrorAction SilentlyContinue
        if ($null -ne $item -and ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) { return $true }
        $parent = Split-Path -Parent $parent
    }
    return $false
}

# Removes the folders inside `Root` that held `Files` (full paths) and are empty now: never one the user made, nor one
# behind a link (Windows PowerShell's Get-ChildItem -Recurse would follow a junction out of `Root`).
function Remove-EmptiedFolders([string]$Root, [string[]]$Files) {
    $folders = @($Files | ForEach-Object {
            $parent = Split-Path -Parent $_
            while ($parent.Length -gt $Root.Length) {
                $parent
                $parent = Split-Path -Parent $parent
            }
        } | Sort-Object -Unique | Sort-Object { $_.Length } -Descending)
    foreach ($folder in $folders) {
        $item = Get-Item -LiteralPath $folder -Force -ErrorAction SilentlyContinue
        if ($null -eq $item -or -not $item.PSIsContainer -or ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -or
            (Test-LinkBetween $Root $folder)) { continue }
        if (@(Get-ChildItem -LiteralPath $folder -Force).Count -eq 0) {
            # A folder Explorer has open cannot be removed; it stays, as a file the user added would.
            Remove-Item -LiteralPath $folder -Force -ErrorAction SilentlyContinue
        }
    }
}

# The processes running a program from `Folder` (their names and IDs), which hold its files.
function Get-ProcessesIn([string]$Folder) {
    $prefix = [System.IO.Path]::GetFullPath($Folder).TrimEnd('\') + '\'
    $found = @()
    # From Windows' process table, not Process.Path: that reads the program's modules, which can fail for a program of
    # another architecture (an x64 one emulated on Arm64). Another user's or a protected process gives no path.
    foreach ($process in Get-CimInstance -ClassName Win32_Process -Property ProcessId, Name, ExecutablePath) {
        $path = [string]$process.ExecutablePath
        if ($path -and $path.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
            $found += "$($process.Name) ($($process.ProcessId))"
        }
    }
    return $found
}

# MARK: - The user's PATH

# The user's PATH as stored (its %NAMES% not expanded), and its entries.
function Get-UserPath {
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment')
    if ($null -eq $key) { return '' }
    try {
        return [string]$key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    } finally {
        $key.Close()
    }
}

# Stores the user's PATH as Windows does (expandable, so entries such as %USERPROFILE%\bin keep working; the
# Environment class would store it as plain text), and tells running programs that it changed, so a terminal
# opened from Explorer after this sees it.
function Set-UserPath([string]$Value) {
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
    try {
        if ([string]::IsNullOrEmpty($Value)) {
            $key.DeleteValue('Path', $false)
        } else {
            # A PATH stored as plain text (REG_SZ, as the Environment class writes it) stays plain text: Uninstall
            # leaves it exactly as it found it.
            $kind = [Microsoft.Win32.RegistryValueKind]::ExpandString
            if ($key.GetValueNames() -contains 'Path' -and $key.GetValueKind('Path') -eq [Microsoft.Win32.RegistryValueKind]::String) {
                $kind = [Microsoft.Win32.RegistryValueKind]::String
            }
            $key.SetValue('Path', $Value, $kind)
        }
    } finally {
        $key.Close()
    }
    Send-EnvironmentChanged
}

function Send-EnvironmentChanged {
    try {
        if (-not ('ActionUIInstall.Native' -as [type])) {
            Add-Type -Namespace ActionUIInstall -Name Native -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll", SetLastError = true, CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
public static extern System.IntPtr SendMessageTimeout(System.IntPtr window, uint message, System.UIntPtr wParam, string lParam, uint flags, uint timeout, out System.UIntPtr result);
'@
        }
        $result = [System.UIntPtr]::Zero
        # HWND_BROADCAST, WM_SETTINGCHANGE "Environment", SMTO_ABORTIFHUNG, at most 5 seconds.
        [void][ActionUIInstall.Native]::SendMessageTimeout([System.IntPtr]0xffff, 0x1A, [System.UIntPtr]::Zero, 'Environment', 2, 5000, [ref]$result)
    } catch {
        Write-Warning 'Could not tell running programs that PATH changed: terminals opened before signing out and in again may not see it.'
    }
}

# Whether two PATH entries name the same folder (expanded, without a trailing backslash, ignoring case).
function Test-SamePathEntry([string]$First, [string]$Second) {
    $a = [Environment]::ExpandEnvironmentVariables($First.Trim()).TrimEnd('\')
    $b = [Environment]::ExpandEnvironmentVariables($Second.Trim()).TrimEnd('\')
    return [string]::Equals($a, $b, [System.StringComparison]::OrdinalIgnoreCase)
}

# Adds `Folder` at the end of the user's PATH (and of this session's). Returns whether it added it (false when
# it was there).
# The stored text is kept as it is (empty entries and a final ";" too), so removing the entry gives it back byte for
# byte: "A;B" becomes "A;B;F", and "A;B;" becomes "A;B;F;".
function Add-UserPathEntry([string]$Folder) {
    $stored = Get-UserPath
    foreach ($entry in ($stored -split ';')) {
        if ($entry.Trim() -ne '' -and (Test-SamePathEntry $entry $Folder)) { return $false }
    }
    if ($stored -eq '') {
        Set-UserPath $Folder
    } elseif ($stored.EndsWith(';')) {
        Set-UserPath ($stored + $Folder + ';')
    } else {
        Set-UserPath ($stored + ';' + $Folder)
    }
    $env:Path = ($env:Path.TrimEnd(';') + ';' + $Folder)
    return $true
}

# Removes the entries naming `Folder` from the user's PATH, leaving the others as they are.
function Remove-UserPathEntry([string]$Folder) {
    $stored = Get-UserPath
    # Empty entries are kept, so the rest of the text stays as it was.
    $entries = @($stored -split ';')
    $kept = @($entries | Where-Object { $_.Trim() -eq '' -or -not (Test-SamePathEntry $_ $Folder) })
    if ($kept.Count -ne $entries.Count) {
        Set-UserPath ($kept -join ';')
    }
}

# MARK: - What the programs need

# The Windows App Runtime the programs start (its framework, its main package and its dynamic dependency
# lifetime manager, which an unpackaged program's bootstrapper uses), for `Architecture`, at least `Minimum`.
function Test-WindowsAppRuntime([version]$Minimum, [string]$Architecture) {
    if ($PSVersionTable.PSEdition -eq 'Core' -and -not (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue)) {
        Import-Module Appx -UseWindowsPowerShell -WarningAction SilentlyContinue
    }
    $arch = if ($Architecture -eq 'arm64') { 'Arm64' } else { 'X64' }
    $major = $Minimum.Major
    $packages = @(Get-AppxPackage | Where-Object { [string]$_.Architecture -eq $arch })
    $suitable = {
        param($Name)
        @($packages | Where-Object { $_.Name -like $Name -and [version]$_.Version -ge $Minimum }).Count -gt 0
    }
    return (& $suitable "Microsoft.WindowsAppRuntime.$major") -and
           (& $suitable "MicrosoftCorporationII.WinAppRuntime.Main.$major") -and
           (& $suitable "Microsoft.WinAppRuntime.DDLM.$major.*")
}

# The version of WebView2's runtime (web pages in ActionUI windows), or $null when it is not installed, for the
# machine or for this user.
function Get-WebView2Version {
    $client = 'Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
    foreach ($key in "HKLM:\SOFTWARE\WOW6432Node\$client", "HKLM:\SOFTWARE\$client", "HKCU:\Software\$client") {
        $value = (Get-ItemProperty -LiteralPath $key -Name pv -ErrorAction SilentlyContinue)
        if ($null -ne $value -and $value.pv -and $value.pv -ne '0.0.0.0') { return $value.pv }
    }
    return $null
}

# Whether `Path` carries a valid Authenticode signature of Microsoft's, from a certificate a Microsoft
# certification authority issued: the downloaded installer is run only then.
function Test-MicrosoftSignature([string]$Path) {
    $signature = Get-AuthenticodeSignature -LiteralPath $Path
    if ($signature.Status -ne 'Valid' -or $null -eq $signature.SignerCertificate) { return $false }
    # One part of each name per line, with a value that holds a comma quoted, so the organization is compared as a
    # whole line: text such as ", O=Microsoft Corporation," inside another part (a quoted CN) cannot match.
    $flags = [System.Security.Cryptography.X509Certificates.X500DistinguishedNameFlags]::UseNewLines
    $subject = $signature.SignerCertificate.SubjectName.Decode($flags) -split "`r?`n"
    $issuer = $signature.SignerCertificate.IssuerName.Decode($flags) -split "`r?`n"
    return ($subject -contains 'O=Microsoft Corporation') -and ($issuer -contains 'O=Microsoft Corporation')
}

# Removes the folder `Path` and everything in it. A link in it (a junction, or a symbolic link to a folder or a file)
# is removed itself, never what it leads to: Windows PowerShell's Remove-Item -Recurse would go through a junction
# and empty its target, and .NET Framework's Directory.Delete(path, $true) stops at one ("The parameter is
# incorrect": it takes it for a volume mount point).
function Remove-FolderTree([string]$Path) {
    foreach ($item in @(Get-ChildItem -LiteralPath $Path -Force)) {
        if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
            if ($item.PSIsContainer) { [System.IO.Directory]::Delete($item.FullName, $false) } else { [System.IO.File]::Delete($item.FullName) }
        } elseif ($item.PSIsContainer) {
            Remove-FolderTree $item.FullName
        } else {
            $item.Attributes = [System.IO.FileAttributes]::Normal
            [System.IO.File]::Delete($item.FullName)
        }
    }
    [System.IO.Directory]::Delete($Path, $false)
}

Export-ModuleMember -Function Read-JsonFile, Write-JsonFile, Assert-RelativePath, Read-PackageDescription, Get-Field,
    Join-Inside, Get-UnpackedPackageFiles, Test-LinkBetween, Remove-EmptiedFolders, Get-ProcessesIn, Add-UserPathEntry,
    Remove-UserPathEntry, Test-WindowsAppRuntime, Get-WebView2Version,
    Test-MicrosoftSignature, Remove-FolderTree -Variable RecordName, DescriptionName, UninstallRoot
