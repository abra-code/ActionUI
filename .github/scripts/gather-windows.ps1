# Copies the Windows packages Scripts/ci-windows.py made, with their .sha256 files, into
# $env:RUNNER_TEMP/dist.
#
# Usage: gather-windows.ps1, from the ActionUI checkout
# Environment: VERSION, MCP (the MCP server's version), ARCH (x64 or arm64), RUNNER_TEMP.

$ErrorActionPreference = 'Stop'

$packages = '.build/ci-windows-package'
$dist = Join-Path $env:RUNNER_TEMP 'dist'
New-Item -ItemType Directory -Force -Path $dist | Out-Null
foreach ($name in "actionui-$env:VERSION-windows-$env:ARCH", "actionui-mcp-$env:MCP-windows-$env:ARCH") {
    Copy-Item -LiteralPath "$packages/$name.zip", "$packages/$name.zip.sha256" -Destination $dist
}
Get-ChildItem -LiteralPath $dist | Format-Table Name, Length
