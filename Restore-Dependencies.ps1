[CmdletBinding(DefaultParameterSetName='File')]
param(
    [Parameter(ParameterSetName='File')]
    [string]$Archive=(Join-Path $PSScriptRoot 'FrameTrace-Windows-x64.zip'),
    [Parameter(Mandatory,ParameterSetName='Download')]
    [uri]$ReleaseUrl,
    [ValidatePattern('^[0-9a-fA-F]{64}$')]
    [string]$Sha256
)
$ErrorActionPreference='Stop'
$lockFile=Join-Path $PSScriptRoot 'dependencies.lock'
$app=(Get-Item -LiteralPath (Join-Path $PSScriptRoot 'desktop')).FullName
$cacheFile=$null
$zip=$null
$sha=[Security.Cryptography.SHA256]::Create()
Add-Type -AssemblyName System.IO.Compression.FileSystem

function Get-ArchiveEntryHash($Entry) {
    $stream=$Entry.Open()
    try { return [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','').ToLowerInvariant() }
    finally { $stream.Dispose() }
}

try {
    if ($PSCmdlet.ParameterSetName -eq 'Download') {
        if (!$ReleaseUrl.IsAbsoluteUri -or $ReleaseUrl.Scheme -ne 'https') {
            throw 'Pass the HTTPS release asset URL or download the ZIP and use -Archive.'
        }
        $cacheFile=Join-Path ([IO.Path]::GetTempPath()) ('FrameTrace-'+[guid]::NewGuid().ToString('N')+'.zip')
        Invoke-WebRequest -UseBasicParsing -Uri $ReleaseUrl -OutFile $cacheFile
        $Archive=$cacheFile
    }
    $archivePath=(Get-Item -LiteralPath $Archive).FullName
    if ($Sha256 -and (Get-FileHash -LiteralPath $archivePath).Hash -ne $Sha256) {
        throw 'The ZIP did not match the specified SHA-256.'
    }
    $zip=[IO.Compression.ZipFile]::OpenRead($archivePath)
    $pending=[Collections.Generic.List[object]]::new()
    $names=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($line in [IO.File]::ReadLines($lockFile)) {
        if ($line -notmatch '^([0-9a-f]{64}) ([0-9]+) ((?:media-tools|plate-model|plate-runtime)/[a-zA-Z0-9_+./-]+)$') {
            throw 'Invalid dependencies.lock line.'
        }
        $expectedHash=$matches[1]; $size=[long]$matches[2]; $name=$matches[3]
        $parts=$name.Split('/')
        if ($parts -contains '..' -or $parts -contains '.' -or $parts -contains '' -or !$names.Add($name)) {
            throw "Unsafe or duplicated dependency path: $name"
        }
        $dest=[IO.Path]::GetFullPath((Join-Path $app $name))
        if (!$dest.StartsWith(($app+[IO.Path]::DirectorySeparatorChar),[StringComparison]::OrdinalIgnoreCase)) {
            throw "Dependency path escaped the application: $name"
        }
        # Only explicitly pinned dependency entries are read. The archive cannot choose destination paths.
        $entry=$zip.GetEntry('app/'+$name)
        if (!$entry -or $entry.Length -ne $size -or (Get-ArchiveEntryHash $entry) -ne $expectedHash) {
            throw "Missing or mismatched dependency in release: $name"
        }
        if ([IO.File]::Exists($dest) -and (Get-FileHash -LiteralPath $dest).Hash -eq $expectedHash) { continue }
        $pending.Add([pscustomobject]@{Entry=$entry; Destination=$dest})
    }
    if ($names.Count -eq 0) { throw 'Empty dependency list.' }
    foreach ($file in $pending) {
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($file.Destination))
        $tempPath=$file.Destination+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
        try {
            $source=$file.Entry.Open()
            try {
                $target=[IO.File]::Open($tempPath,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write)
                try { $source.CopyTo($target) } finally { $target.Dispose() }
            } finally { $source.Dispose() }
            if ([IO.File]::Exists($file.Destination)) {
                [IO.File]::Replace($tempPath,$file.Destination,[System.Management.Automation.Language.NullString]::Value)
            } else { [IO.File]::Move($tempPath,$file.Destination) }
        } finally { if ([IO.File]::Exists($tempPath)) { [IO.File]::Delete($tempPath) } }
    }
    Write-Output ("Verified {0} files and restored {1} dependencies." -f $names.Count,$pending.Count)
} finally {
    if ($zip) { $zip.Dispose() }
    $sha.Dispose()
    if ($cacheFile -and [IO.File]::Exists($cacheFile)) { [IO.File]::Delete($cacheFile) }
}
