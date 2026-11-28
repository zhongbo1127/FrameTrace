param([string]$Destination)
$ErrorActionPreference='Stop'
$root=$PSScriptRoot
if (!$Destination) { $Destination=Join-Path (Split-Path $root -Parent) 'output\帧迹-Windows-x64.zip' }
$Destination=[IO.Path]::GetFullPath($Destination)
$compiler=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$launcher=Join-Path $root '帧迹.exe'
$latest=(Get-Item -LiteralPath (Join-Path $root 'Launcher.cs'),(Join-Path $root 'FrameTrace.ico') | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1).LastWriteTimeUtc
if (![IO.File]::Exists($launcher) -or [IO.File]::GetLastWriteTimeUtc($launcher) -lt $latest) {
    Push-Location -LiteralPath $root
    try {
        & $compiler /nologo /target:winexe /platform:x64 /optimize+ /codepage:65001 /reference:System.Windows.Forms.dll /reference:System.Web.Extensions.dll /win32icon:FrameTrace.ico '/out:帧迹.exe' '.\Launcher.cs'
        if ($LASTEXITCODE -ne 0) { throw '启动器编译失败。' }
    } finally { Pop-Location }
}
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
foreach ($required in @('plate-runtime\python.exe','plate-model\recognize.py','plate-model\model.py','plate-model\weather.py','plate-model\locations.py','plate-model\ensemble.py','plate-model\yolov9-t-plate.onnx','plate-model\ppocrv4-ch-rec.onnx','plate-model\y5fu_640x_sim.onnx','plate-model\rpv3_mdict_160_r3.onnx','media-tools\ffmpeg.exe','media-tools\ffprobe.exe','media-tools\source\ffmpeg-8.1.3.tar.xz','示例录像\多帧车牌示例.mp4')) {
    if (![IO.File]::Exists((Join-Path $root $required))) { throw "缺少发布资源 $required" }
}
[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Destination)) | Out-Null
$staging="$Destination.$([guid]::NewGuid().ToString('N')).tmp"
$zip=[IO.Compression.ZipFile]::Open($staging,[IO.Compression.ZipArchiveMode]::Create)
function Add-ReleaseItem([string]$Relative,[string]$Entry) {
    $from=Join-Path $root $Relative
    [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip,$from,$Entry.Replace('\','/'),[IO.Compression.CompressionLevel]::Optimal) | Out-Null
}
try {
    Add-ReleaseItem '帧迹.exe' '帧迹.exe'
    Add-ReleaseItem '帧迹.exe' 'FrameTrace.exe'
    Add-ReleaseItem '使用说明.txt' '使用说明.txt'
    Add-ReleaseItem 'USAGE.en.txt' 'USAGE.en.txt'
    Add-ReleaseItem '示例录像\多帧车牌示例.mp4' '示例录像/多帧车牌示例.mp4'
    foreach ($file in @('Main.ps1','Controller.ps1','DeskStrings.ps1','Discover.ps1','Recognition.ps1','Player.ps1','PlayerStrings.ps1','Player.xaml','Media.ps1','FrameTrace.ico','Launcher.cs')) {
        Add-ReleaseItem $file "app/$file"
    }
    foreach ($folder in @('plate-runtime','plate-model','media-tools')) {
        foreach ($item in (Get-ChildItem -File -Recurse -LiteralPath (Join-Path $root $folder))) {
            if ($item.Extension -in '.pyc','.pyo') { continue }
            $relative=$item.FullName.Substring($root.Length+1)
            Add-ReleaseItem $relative "app/$relative"
        }
    }
} finally { $zip.Dispose() }
if ([IO.File]::Exists($Destination)) {
    [IO.File]::Replace($staging,$Destination,[System.Management.Automation.Language.NullString]::Value)
} else { [IO.File]::Move($staging,$Destination) }
Get-Item -LiteralPath $Destination | Select-Object FullName,Length
