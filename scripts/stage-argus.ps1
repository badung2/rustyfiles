#Requires -Version 7.0
# Build the exact upstream Argus source with the narrowly scoped embedded patch.
param([Parameter(Mandatory=$true)][string]$OutputDirectory)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$version = '0.10.1'
$commit = 'f5dcdf717a2207e322218ed03a403c9b4dbb54e8'
$tree = '5c9404cf9dc8997be341924fd0af9093b64fb7a3'
$modifiedTree = '6c6ed1b22f44e44ad739060a145d22c2ae7c3ad0'
$patchSha = '62c04fd24e235bb6b07f4ed432aa22f56f58e79bf58a73316711fce545b81cf6'
$metadata = 'bd-explorer.embedded.3'
$rust = '1.101.0-x86_64-pc-windows-msvc'
$upstream = 'https://github.com/Ray-lea/Argus'
$patch = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../third_party_patches/argus/v0.10.1-bd-explorer-embedded.patch')).Path
if ((Get-FileHash -LiteralPath $patch -Algorithm SHA256).Hash -ne $patchSha) {
    throw 'Checked-in Argus source patch SHA-256 mismatch.'
}
$destination = (New-Item -ItemType Directory -Path $OutputDirectory -Force).FullName
$scratch = (New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ('mtt-argus-src-' + [Guid]::NewGuid().ToString('N')))).FullName
$previous = @{
    ARGUS_BUILD_METADATA = $env:ARGUS_BUILD_METADATA
    CARGO_BUILD_JOBS = $env:CARGO_BUILD_JOBS
    CARGO_PROFILE_RELEASE_LTO = $env:CARGO_PROFILE_RELEASE_LTO
    CARGO_INCREMENTAL = $env:CARGO_INCREMENTAL
    CARGO_TERM_COLOR = $env:CARGO_TERM_COLOR
    CARGO_TARGET_DIR = $env:CARGO_TARGET_DIR
}
try {
    $source = Join-Path $scratch 'source'
    git -c core.autocrlf=false clone --quiet --depth 1 --branch "v$version" "$upstream.git" $source
    if ($LASTEXITCODE -ne 0) { throw 'Argus matching source checkout failed.' }
    $actualCommit = git -C $source rev-parse HEAD
    if ($LASTEXITCODE -ne 0 -or $actualCommit -cne $commit) { throw 'Unexpected Argus source commit.' }
    $actualTree = git -C $source rev-parse 'HEAD^{tree}'
    if ($LASTEXITCODE -ne 0 -or $actualTree -cne $tree) { throw 'Unexpected Argus source tree.' }
    if ((git -C $source ls-tree -r HEAD) -match '^160000 ') { throw 'Argus source now requires submodule contents.' }
    if ($LASTEXITCODE -ne 0) { throw 'Unable to check Argus source for submodules.' }
    if ((Get-Content -LiteralPath (Join-Path $source '.rust-version') -Raw).Trim() -cne '1.101.0') {
        throw 'Unexpected Argus source Rust version.'
    }
    $pawnSource = Join-Path $source 'crates/argus-service/vendor/pawnio/source-0.2.12.tar.gz'
    if ((Get-FileHash -LiteralPath $pawnSource -Algorithm SHA256).Hash -ne
        'acceb8c303da50b190df6efce0a7cac94cba967723424a965ba39862f1c4617e') {
        throw 'Bundled PawnIO.Modules source SHA-256 mismatch.'
    }
    git -C $source apply --index --check --whitespace=error $patch
    if ($LASTEXITCODE) { throw 'Argus embedded source patch failed validation.' }
    git -C $source apply --index --whitespace=error $patch
    if ($LASTEXITCODE) { throw 'Argus embedded source patch failed.' }
    $actualModified = git -C $source write-tree
    if ($LASTEXITCODE -or $actualModified -cne $modifiedTree) { throw 'Unexpected patched Argus source tree.' }
    git -C $source diff --exit-code
    if ($LASTEXITCODE) { throw 'Argus working tree differs from the verified modified source index.' }

    $archive = Join-Path $scratch "Argus-$version-source.zip"
    git -C $source archive --format=zip "--prefix=Argus-$version/" "--output=$archive" $modifiedTree
    if ($LASTEXITCODE -ne 0) { throw 'Argus modified source archive failed.' }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($archive)
    try {
        foreach ($entry in @('LICENSE','THIRD-PARTY-NOTICES.txt','Cargo.lock','Cargo.toml','.rust-version','.node-version',
            'scripts/build.mjs','src-gpui/Cargo.toml','vendor/gpui/Cargo.toml',
            'crates/argus-service/vendor/pawnio/source-0.2.12.tar.gz',
            '.github/workflows/signing.yml','docs-en/development/environment.md','BD-EXPLORER-MODIFICATIONS.md')) {
            if ($null -eq $zip.GetEntry("Argus-$version/$entry")) {
                throw "Argus source archive missing: $entry"
            }
        }
    } finally {
        $zip.Dispose()
    }

    # The official source build script builds the required task-manager helper
    # binaries before the host. No signing, upstream update or prebuilt new DLL.
    $env:ARGUS_BUILD_METADATA = $metadata
    $env:CARGO_PROFILE_RELEASE_LTO = 'thin'
    $env:CARGO_INCREMENTAL = '0'
    $env:CARGO_TERM_COLOR = 'never'
    $env:CARGO_TARGET_DIR = Join-Path $source 'target'
    $expectedNode = (Get-Content -LiteralPath (Join-Path $source '.node-version') -Raw).Trim()
    $actualNode = (& node.exe --version).Trim()
    if ($LASTEXITCODE -or $actualNode -cne "v$expectedNode") { throw "Expected upstream Node $expectedNode, got $actualNode." }
    & rustup.exe run $rust rustc -V
    if ($LASTEXITCODE) { throw 'Required Argus Rust toolchain unavailable.' }
    $attempts = @()
    $built = $false
    $memoryPattern='(?i)rustc-LLVM ERROR: out of memory|LLVM ERROR: out of memory|memory allocation of \d+ bytes failed|fatal error LNK1102|fatal error C1060|os error 1455|ERROR_COMMITMENT_LIMIT|STATUS_COMMITMENT_LIMIT|STATUS_NO_MEMORY|the paging file is too small|not enough memory resources|not enough memory to complete this operation|0xc0000017|0xc000012d'
    Push-Location $source
    try {
        foreach ($jobs in @(4,3,2)) {
            $env:CARGO_BUILD_JOBS = [string]$jobs
            $log = Join-Path $scratch "argus-jobs-$jobs.log"
            $watch = [Diagnostics.Stopwatch]::StartNew()
            Write-Host "Build patched Argus (jobs=$jobs)."
            # Keep a single target, never clean between explicit memory failures.
            # The stage is run by PowerShell 7, as in the upstream CI workflow.
            $PSNativeCommandUseErrorActionPreference = $false
            & rustup.exe run $rust node.exe scripts/build.mjs --arch x64 2>&1 | Tee-Object -FilePath $log | ForEach-Object { Write-Host $_ }
            $code = $LASTEXITCODE
            $watch.Stop()
            $diagnostics = Get-Content -LiteralPath $log -Raw
            $resourceFailure = $code -ne 0 -and $diagnostics -match $memoryPattern -and $diagnostics -notmatch '(?im)^\s*error\[E\d{4}\]'
            $attempts += [ordered]@{jobs=$jobs;exit_code=$code;elapsed_seconds=[math]::Round($watch.Elapsed.TotalSeconds,3);explicit_memory_failure=$resourceFailure}
            if ($code -eq 0) { $built = $true; break }
            if (-not $resourceFailure -or $jobs -eq 2) { throw "Patched Argus build failed (exit $code, jobs $jobs); no further retry." }
        }
    } finally { Pop-Location }
    if (-not $built) { throw 'Missing successful Argus source build.' }
    $exe = Join-Path $source 'target/release/argus.exe'
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf) -or (Get-Item -LiteralPath $exe).Length -gt 64MB) {
        throw 'Patched Argus executable missing or exceeds the protected launcher size limit.'
    }
    $argusDigest = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()
    $manifest = [ordered]@{
        version=$version;build_metadata=$metadata;upstream_commit=$commit;upstream_tree=$tree;modified_tree=$modifiedTree;patch_sha256=$patchSha
        binary_sha256=$argusDigest;binary_bytes=(Get-Item -LiteralPath $exe).Length
        source_sha256=(Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
        license_sha256=(Get-FileHash -LiteralPath (Join-Path $source 'LICENSE') -Algorithm SHA256).Hash.ToLowerInvariant()
        notices_sha256=(Get-FileHash -LiteralPath (Join-Path $source 'THIRD-PARTY-NOTICES.txt') -Algorithm SHA256).Hash.ToLowerInvariant()
        rust_toolchain=$rust;node=$actualNode;lto='thin';attempts=$attempts
    }
    Copy-Item -LiteralPath $exe -Destination (Join-Path $destination 'Argus.exe') -Force
    Copy-Item -LiteralPath $archive -Destination $destination -Force
    Copy-Item -LiteralPath (Join-Path $source 'LICENSE') -Destination (Join-Path $destination 'LICENSE.txt') -Force
    Copy-Item -LiteralPath (Join-Path $source 'THIRD-PARTY-NOTICES.txt') -Destination $destination -Force
    $manifest | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $destination 'Argus-bundle.json') -Encoding UTF8
    Write-Host ($manifest | ConvertTo-Json -Depth 6 -Compress)
    Write-Host "Verified patched Argus $version x64 build and matching source: $argusDigest"
} finally {
    foreach ($name in $previous.Keys) {
        [Environment]::SetEnvironmentVariable($name,$previous[$name],[EnvironmentVariableTarget]::Process)
    }
    Remove-Item -LiteralPath $scratch -Recurse -Force
}
