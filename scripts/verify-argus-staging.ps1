# Inno never receives an unchecked Argus executable or a bundle without source.
# The expected binary digest is the same trusted build-job value passed to rustc
# when BD Explorer was compiled. An installed manifest isn't a trust anchor.
function Get-VerifiedArgusBundle([string]$Directory, [string]$ExpectedSha256 = $env:BD_EXPLORER_EMBEDDED_ARGUS_SHA256) {
    if ($ExpectedSha256 -notmatch '^[a-fA-F0-9]{64}$') {
        throw 'Expected compiled-in embedded Argus digest is required.'
    }
    $bundle = (Resolve-Path -LiteralPath $Directory -ErrorAction Stop).Path
    foreach ($name in @('Argus.exe','Argus-0.10.1-source.zip','Argus-bundle.json','LICENSE.txt','THIRD-PARTY-NOTICES.txt')) {
        if (-not (Test-Path -LiteralPath (Join-Path $bundle $name) -PathType Leaf)) {
            throw "Argus bundle input missing: $name"
        }
    }
    $m = Get-Content -LiteralPath (Join-Path $bundle 'Argus-bundle.json') -Raw | ConvertFrom-Json
    if ($m.version -cne '0.10.1' -or $m.build_metadata -cne 'bd-explorer.embedded.4' -or
        $m.upstream_commit -cne 'f5dcdf717a2207e322218ed03a403c9b4dbb54e8' -or
        $m.upstream_tree -cne '5c9404cf9dc8997be341924fd0af9093b64fb7a3' -or
        $m.modified_tree -cne '6fbde72dc8754e80a7240b2e23994424c7e46fcf' -or
        $m.patch_sha256 -cne 'b2882f093d987d20b9c24eae90d57dcebd4a173d0d2aa1acff850edd82ea4e10' -or
        $m.binary_sha256 -ne $ExpectedSha256) { throw 'Argus source or trusted binary manifest mismatch.' }
    foreach ($item in @(
        @{name='Argus.exe';sha=$ExpectedSha256},
        @{name='Argus-0.10.1-source.zip';sha=$m.source_sha256},
        @{name='LICENSE.txt';sha=$m.license_sha256},
        @{name='THIRD-PARTY-NOTICES.txt';sha=$m.notices_sha256}
    )) {
        if ($item.sha -notmatch '^[a-fA-F0-9]{64}$' -or
            (Get-FileHash -LiteralPath (Join-Path $bundle $item.name) -Algorithm SHA256).Hash -ne $item.sha) {
            throw "Argus bundle SHA-256 mismatch: $($item.name)"
        }
    }
    if ((Get-Item -LiteralPath (Join-Path $bundle 'Argus.exe')).Length -ne $m.binary_bytes -or $m.binary_bytes -gt 64MB) {
        throw 'Argus portable binary length mismatch.'
    }
    return $bundle
}
