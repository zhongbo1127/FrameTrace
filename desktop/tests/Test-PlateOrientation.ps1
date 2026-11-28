[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$VideoPath,
    [Parameter(Mandatory)][string]$ExpectedPlate,
    [double]$StartSeconds = 0,
    [double]$LengthSeconds = 2.7,
    [string]$AppDirectory
)
$ErrorActionPreference='Stop'
if (!$AppDirectory) { $AppDirectory=Split-Path $PSScriptRoot -Parent }
$source=(Get-Item -LiteralPath $VideoPath).FullName
$ffmpeg=Join-Path $AppDirectory 'media-tools\ffmpeg.exe'
$ffprobe=Join-Path $AppDirectory 'media-tools\ffprobe.exe'
$recognition=Join-Path $AppDirectory 'Recognition.ps1'
$shell=Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
$dir=Join-Path ([IO.Path]::GetTempPath()) ('frametrace-angles-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($dir)
$culture=[Globalization.CultureInfo]::InvariantCulture
$filters=[ordered]@{
    upright='null';clockwise='transpose=clock';counterclockwise='transpose=cclock';inverted='hflip,vflip'
    roll22='rotate=22*PI/180:ow=ceil(rotw(22*PI/180)/2)*2:oh=ceil(roth(22*PI/180)/2)*2'
    rollMinus22='rotate=-22*PI/180:ow=ceil(rotw(-22*PI/180)/2)*2:oh=ceil(roth(-22*PI/180)/2)*2'
}
$failures=@()
foreach ($variant in $filters.Keys) {
    $run=Join-Path $dir $variant
    [void][IO.Directory]::CreateDirectory($run)
    $clip=Join-Path $run 'clip.mp4'
    $chain='fps=10,'+$filters[$variant]+',format=nv12'
    & $ffmpeg -hide_banner -loglevel error -nostdin -y -ss $StartSeconds.ToString($culture) -i $source -t $LengthSeconds.ToString($culture) -an -vf $chain -c:v h264_mf -b:v 10M -map_metadata -1 -metadata:s:v:0 rotate=0 $clip
    if ($LASTEXITCODE -ne 0) { throw "生成方向样片失败 $variant" }
    $info=(& $ffprobe -v error -select_streams 'v:0' -show_entries 'stream_side_data=rotation:stream_tags=rotate' -of json $clip | Out-String | ConvertFrom-Json)
    foreach ($side in @($info.streams[0].side_data_list)) {
        if ($side.rotation) { throw "样片含方向标记 $variant" }
    }
    $output=Join-Path $run 'result.json'
    & $shell -NoProfile -ExecutionPolicy Bypass -File $recognition -VideoPath $clip -ResultPath $output -ProgressPath (Join-Path $run 'progress.json')
    $report=[IO.File]::ReadAllText($output) | ConvertFrom-Json
    $events=@($report.plates | Where-Object number -eq $ExpectedPlate | ForEach-Object { $_.events })
    $valid=@($events | Where-Object { $_.hits -ge 3 -and @($_.times | Sort-Object -Unique).Count -ge 3 -and $_.start -ge 0 -and $_.end -le $LengthSeconds + 0.15 })
    [pscustomobject]@{Variant=$variant;Detected=($report.plates.number -join ' ');Passed=($report.status -eq 'complete' -and $valid.Count -gt 0)}
    if ($report.status -ne 'complete' -or !$valid.Count) { $failures+=$variant }
}
if ($failures.Count) { throw "未达到多帧确认要求：$($failures -join ', ')。测试记录位于 $dir" }
