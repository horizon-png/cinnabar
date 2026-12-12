# Places the DX12 shader compiler pinned in dxc.json, beside this script, into a directory: the
# installer payload, or a development build's output beside cinnabar.exe. The release archive is
# cached under <Root>/.local/downloads; the archive and each extracted library must match their
# pinned SHA-256 before that library is published. -Architecture selects bin/x64 or bin/arm64
# (host PROCESSOR_ARCHITECTURE when omitted). ARM64 also installs dxil.dll, which dxcompiler loads
# from the same directory to sign DXIL.
# Usage: fetch-dxc.ps1 -Out <dir> [-Root <checkout>] [-Architecture x64|arm64]
param([Parameter(Mandatory)][string]$Out, [string]$Root = "", [string]$Architecture = "")
$ErrorActionPreference = "Stop"
# Windows PowerShell leaves $PSScriptRoot empty while binding parameter defaults.
if (-not $Root) { $Root = Join-Path $PSScriptRoot "../.." }
if (-not $Architecture) {
    $Architecture = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "arm64" } else { "x64" }
}
if ($Architecture -notin @("x64", "arm64")) { throw "Architecture must be x64 or arm64" }
$ProgressPreference = "SilentlyContinue"
$pin = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot "dxc.json") | ConvertFrom-Json
$arch = $pin.architectures.$Architecture
if (-not $arch) { throw "dxc.json does not pin $Architecture" }
$entries = @($arch.files.PSObject.Properties | ForEach-Object {
    [pscustomobject]@{ Name = $_.Name; Sha256 = ([string]$_.Value).ToLowerInvariant() }
})
if ($entries.Count -eq 0) { throw "dxc.json pins no $Architecture libraries" }

# Whether the file exists with this lowercase SHA-256; uses .NET, which both PowerShell editions share.
function Test-Sha256([string]$Path, [string]$Expected) {
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    $sha = [Security.Cryptography.SHA256]::Create()
    $stream = [IO.File]::OpenRead($Path)
    try { $digest = -join ($sha.ComputeHash($stream) | ForEach-Object { $_.ToString('x2') }) }
    finally { $stream.Dispose(); $sha.Dispose() }
    return $digest -eq $Expected
}

New-Item -ItemType Directory -Force $Out | Out-Null
$resolvedOut = (Resolve-Path -LiteralPath $Out).Path
$pending = @($entries | Where-Object { -not (Test-Sha256 (Join-Path $resolvedOut $_.Name) $_.Sha256) })
if ($pending.Count -eq 0) { return }

$cache = Join-Path (Resolve-Path -LiteralPath $Root).Path ".local/downloads"
New-Item -ItemType Directory -Force $cache | Out-Null
$archive = Join-Path $cache ([IO.Path]::GetFileName(([Uri]$pin.archive_url).AbsolutePath))
if (-not (Test-Sha256 $archive $pin.archive_sha256)) {
    $download = "$archive.partial"
    Invoke-WebRequest -UseBasicParsing -Uri $pin.archive_url -OutFile $download
    if (-not (Test-Sha256 $download $pin.archive_sha256)) {
        Remove-Item -LiteralPath $download -Force
        throw "$($pin.archive_url) does not match its pinned SHA-256"
    }
    Move-Item -LiteralPath $download -Destination $archive -Force
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [IO.Compression.ZipFile]::OpenRead($archive)
try {
    foreach ($entry in $pending) {
        $member = "$($arch.archive_directory)/$($entry.Name)"
        $library = Join-Path $resolvedOut $entry.Name
        $extracted = "$library.partial"
        $zipEntry = $zip.Entries | Where-Object { $_.FullName.Replace('\', '/') -eq $member } | Select-Object -First 1
        if (-not $zipEntry) { throw "$archive holds no $member" }
        [IO.Compression.ZipFileExtensions]::ExtractToFile($zipEntry, $extracted, $true)
        if (-not (Test-Sha256 $extracted $entry.Sha256)) {
            Remove-Item -LiteralPath $extracted -Force
            throw "$member in $archive does not match its pinned SHA-256"
        }
        Move-Item -LiteralPath $extracted -Destination $library -Force
    }
} finally {
    $zip.Dispose()
}
