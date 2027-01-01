#Requires -Version 7.0
# Optional Windows x64 package input, after building the app with the same bundle digest.
param(
    [Parameter(Mandatory=$true)][string]$BundleDirectory,
    [Parameter(Mandatory=$true)][string]$PackageDirectory
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'verify-argus-staging.ps1')
$verified = Get-VerifiedArgusBundle $BundleDirectory
$root = (Resolve-Path -LiteralPath $PackageDirectory).Path
$dest = Join-Path $root 'argus'
if (Test-Path -LiteralPath $dest) {
    throw 'Start with a clean package staging directory.'
}
$null = New-Item -ItemType Directory -Path $dest
$files = @('Argus.exe','Argus-0.10.1-source.zip','Argus-bundle.json','LICENSE.txt','THIRD-PARTY-NOTICES.txt')
foreach ($name in $files) {
    Copy-Item -LiteralPath (Join-Path $verified $name) -Destination $dest
}
$null = Get-VerifiedArgusBundle $dest
