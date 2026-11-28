param([Parameter(Mandatory=$true)][string]$RequestPath, [Parameter(Mandatory=$true)][string]$ResultPath)
$ErrorActionPreference = 'Stop'
$extensions = @('.mp4','.mov','.m4v','.mkv','.avi','.wmv','.mts','.m2ts','.ts','.mpeg','.mpg','.webm','.3gp','.mxf','.vob','.flv','.asf')
$files = [System.Collections.Generic.List[string]]::new()
$pending = [System.Collections.Generic.Queue[string]]::new()
$seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
$skipped = 0
foreach ($path in @(Get-Content -Raw -Encoding UTF8 -LiteralPath $RequestPath | ConvertFrom-Json)) {
    $pending.Enqueue([string]$path)
}
while ($pending.Count) {
    $path = $pending.Dequeue()
    try {
        $item = Get-Item -LiteralPath $path -ErrorAction Stop
        if (!$seen.Add($item.FullName)) { continue }
        if (!$item.PSIsContainer) {
            if ($extensions -contains $item.Extension) { $files.Add($item.FullName) }
            continue
        }
        $teslaFolder = Join-Path $item.FullName 'TeslaCam'
        if (Test-Path -LiteralPath $teslaFolder -PathType Container) { $pending.Enqueue($teslaFolder); continue }
        foreach ($child in $item.EnumerateFileSystemInfos()) {
            if ($child.Attributes -band [IO.FileAttributes]::Directory) {
                if ($child.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                    $link=(Get-Item -LiteralPath $child.FullName -Force).LinkType
                    if ($link -in @('Junction','SymbolicLink')) { continue }
                }
                $pending.Enqueue($child.FullName)
            } elseif ($extensions -contains $child.Extension) { $files.Add($child.FullName) }
        }
    } catch { $skipped++ }
}
$ordered = @($files | Sort-Object -Unique)
$json = ConvertTo-Json -InputObject ([ordered]@{files=$ordered;skipped=$skipped}) -Compress
[IO.File]::WriteAllText($ResultPath, $json, [Text.UTF8Encoding]::new($false))
