#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$InputPath,
    [Parameter(Mandatory)][string]$OutputPath,
    [Parameter(Mandatory)][string]$StatusPath,
    [string]$CancelPath
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'DeskStrings.ps1')
$utf8 = [Text.UTF8Encoding]::new($false)
$runId = [guid]::NewGuid().ToString('N')
$statusTemp = $null
$partialPath = $null
$encoderStatusPath = $null
$stagePercent = 0
$encoderWarning = $null
$sourceRotation = 0.0

function Publish-MediaStatus([string]$State, [int]$Percent, $Text) {
    if (-not $StatusPath) { return }
    $json = [ordered]@{
        state = $State; progress = [Math]::Min(100,[Math]::Max(0,$Percent)); message = $Text.Zh; messageEn = $Text.En
    } | ConvertTo-Json -Compress
    [IO.File]::WriteAllText($statusTemp, $json, $utf8)
    try {
        if ([IO.File]::Exists($StatusPath)) { [IO.File]::Replace($statusTemp,$StatusPath,[System.Management.Automation.Language.NullString]::Value) }
        else { [IO.File]::Move($statusTemp,$StatusPath) }
    } catch [IO.IOException] {
        # The polling UI may have just opened the status file. Retry on the next tick.
    }
}

function Assert-MediaRunning {
    if ($CancelPath -and [IO.File]::Exists($CancelPath)) {
        throw [OperationCanceledException]::new('已取消视频兼容处理。')
    }
}

function ConvertTo-ProcessArgument([string]$Value) {
    # Windows CommandLineToArgvW escaping. No shell interprets the argument string.
    $escaped = [regex]::Replace($Value, '(\\*)"', '$1$1\"')
    $escaped = [regex]::Replace($escaped, '(\\+)$', '$1$1')
    return '"' + $escaped + '"'
}

function Invoke-MediaProcess([string]$Program,[string[]]$Arguments,[double]$Duration=0) {
    $si = New-Object Diagnostics.ProcessStartInfo
    $si.FileName = $Program
    $si.Arguments = ($Arguments | ForEach-Object { ConvertTo-ProcessArgument $_ }) -join ' '
    $si.CreateNoWindow = $true
    $si.UseShellExecute = $false
    $si.RedirectStandardError = $true
    $si.RedirectStandardOutput = $true
    $si.StandardErrorEncoding = $utf8
    $si.StandardOutputEncoding = $utf8
    $proc = New-Object Diagnostics.Process
    $proc.StartInfo = $si
    if (-not $proc.Start()) { throw (New-DeskWorkerError NoDecoder) }
    try {
        $errors = $proc.StandardError.ReadToEndAsync()
        $output = $proc.StandardOutput.ReadToEndAsync()
        while (-not $proc.WaitForExit(250)) {
            Assert-MediaRunning
            if ($Duration -gt 0 -and [IO.File]::Exists($encoderStatusPath)) {
                try {
                    $fs = [IO.File]::Open($encoderStatusPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
                    try {
                        $length = [int][Math]::Min(2048L, $fs.Length)
                        [void]$fs.Seek(-$length, [IO.SeekOrigin]::End)
                        $tail = New-Object byte[] $length
                        $readCount = $fs.Read($tail, 0, $length)
                        $progressLines = [Text.Encoding]::ASCII.GetString($tail, 0, $readCount)
                    } finally { $fs.Dispose() }
                    $matchesTime = [regex]::Matches($progressLines, '(?m)^out_time_us=(\d+)')
                    if ($matchesTime.Count -gt 0) {
                        $elapsed = [double]($matchesTime[$matchesTime.Count-1].Groups[1].Value) / 1000000.0
                        $pc = [int][Math]::Min(99, $elapsed / $Duration * 100)
                        if ($pc -gt $script:stagePercent) {
                            $script:stagePercent=$pc
                            Publish-MediaStatus 'converting' $pc (New-DeskText Converting)
                        }
                    }
                } catch [IO.IOException] {}
            }
        }
        $result = [pscustomobject]@{ ExitCode = $proc.ExitCode; Output = $output.GetAwaiter().GetResult(); Error = $errors.GetAwaiter().GetResult() }
        return $result
    } finally {
        if (-not $proc.HasExited) {
            $proc.Kill()
            $proc.WaitForExit()
        }
        $proc.Dispose()
    }
}

function Read-MediaRotation($Stream) {
    foreach ($side in @($Stream.side_data_list)) {
        if ($null -ne $side.rotation) { return ([double]$side.rotation % 360) }
    }
    if ($Stream.tags.rotate) { return ([double]$Stream.tags.rotate % 360) }
    return 0.0
}

function Convert-WithFFmpeg {
    $tool = Join-Path $PSScriptRoot 'media-tools\ffmpeg.exe'
    $probe = Join-Path $PSScriptRoot 'media-tools\ffprobe.exe'
    if (-not ([IO.File]::Exists($tool) -and [IO.File]::Exists($probe))) { throw (New-DeskWorkerError DecoderMissing) }
    $probeResult = Invoke-MediaProcess $probe @('-v','error','-protocol_whitelist','file,pipe','-show_entries','stream=codec_type,codec_name,width,height,pix_fmt:stream_side_data=rotation:stream_tags=rotate:stream_disposition=attached_pic:format=duration','-of','json',$InputPath)
    if ($probeResult.ExitCode -ne 0) { throw $probeResult.Error.Trim() }
    $info = $probeResult.Output | ConvertFrom-Json
    $video = @($info.streams | Where-Object { $_.codec_type -eq 'video' -and !$_.disposition.attached_pic }) | Select-Object -First 1
    if ($null -eq $video) { throw (New-DeskWorkerError NoTrack) }
    $duration = 0.0
    [void][double]::TryParse([string]$info.format.duration,[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$duration)
    $audio = @($info.streams | Where-Object { $_.codec_type -eq 'audio' }) | Select-Object -First 1
    $argsBase = @('-nostdin','-hide_banner','-loglevel','error','-y','-stats_period','0.5','-progress',$encoderStatusPath,'-protocol_whitelist','file,pipe','-i',$InputPath,'-map','0:V:0','-map','0:a:0?','-map_chapters','-1','-sn','-dn')
    $audioArgs = if ($null -eq $audio) { @('-an') } elseif ($audio.codec_name -eq 'aac') { @('-c:a','copy') } else { @('-c:a','aac','-b:a','160k','-ac','2') }
    # Stream copy when already interoperable avoids re-encoding Tesla H.264 and keeps original detail.
    $script:sourceRotation=Read-MediaRotation $video
    $rotated=[Math]::Abs($script:sourceRotation) -gt 0.01
    $copyVideo = !$rotated -and $video.codec_name -eq 'h264' -and $video.pix_fmt -in @('yuv420p','yuvj420p','nv12')
    $videoBitrate = [int][Math]::Min(80000000,[Math]::Max(2500000,[double]$video.width * [double]$video.height * 6))
    $encArgs = @('-vf','pad=ceil(iw/2)*2:ceil(ih/2)*2,format=nv12','-c:v','h264_mf','-b:v',[string]$videoBitrate,'-fps_mode:v','passthrough','-enc_time_base:v','demux')
    $videoArgs = if ($copyVideo) { @('-c:v','copy') } else { $encArgs }
    $ending = @('-map_metadata','-1','-metadata:s:v:0','rotate=0','-movflags','+faststart','-f','mp4',$partialPath)
    $res = Invoke-MediaProcess $tool ($argsBase + $videoArgs + $audioArgs + $ending) $duration
    if ($res.ExitCode -ne 0 -and $copyVideo) {
        Assert-MediaRunning
        $res = Invoke-MediaProcess $tool ($argsBase + $encArgs + $audioArgs + $ending) $duration
    }
    if ($res.ExitCode -ne 0 -and $rotated) {
        # A software encoder also bakes FFmpeg's display transform when the Windows encoder is unavailable.
        Assert-MediaRunning
        $software=@('-vf','pad=ceil(iw/2)*2:ceil(ih/2)*2,format=yuv420p','-c:v','mpeg4','-q:v','3','-fps_mode:v','passthrough','-enc_time_base:v','1:60000')
        $res=Invoke-MediaProcess $tool ($argsBase + $software + $audioArgs + $ending) $duration
    }
    if ($res.ExitCode -ne 0) {
        $detail = ($res.Error -split '[\r\n]+' | Where-Object { $_ } | Select-Object -Last 3) -join ' '
        throw (New-DeskWorkerError ConversionFailed $detail)
    }
    if ($rotated) {
        $check=Invoke-MediaProcess $probe @('-v','error','-select_streams','V:0','-show_entries','stream=width,height:stream_side_data=rotation:stream_tags=rotate','-of','json',$partialPath)
        if ($check.ExitCode -ne 0) { throw (New-DeskWorkerError CheckUpright) }
        $stream=@(($check.Output | ConvertFrom-Json).streams)[0]
        if (!$stream -or [Math]::Abs((Read-MediaRotation $stream)) -gt 0.01) { throw (New-DeskWorkerError UnbakedRotation) }
        if (([Math]::Abs($script:sourceRotation) % 180) -eq 90 -and
                ($stream.width -ne [Math]::Ceiling($video.height / 2.0)*2 -or $stream.height -ne [Math]::Ceiling($video.width / 2.0)*2)) {
            throw (New-DeskWorkerError WrongDimensions)
        }
    }
}

function Convert-WithWindowsMedia {
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    [void][Windows.Storage.StorageFile,Windows.Storage,ContentType=WindowsRuntime]
    [void][Windows.Media.Editing.MediaComposition,Windows.Media.Editing,ContentType=WindowsRuntime]
    [void][Windows.Media.Editing.MediaClip,Windows.Media.Editing,ContentType=WindowsRuntime]
    [void][Windows.Media.MediaProperties.MediaEncodingProfile,Windows.Media.MediaProperties,ContentType=WindowsRuntime]
    [void][Windows.Media.Transcoding.TranscodeFailureReason,Windows.Media.Transcoding,ContentType=WindowsRuntime]
    $asyncMethods = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 }
    $asyncOne = $asyncMethods | Where-Object { $_.GetParameters()[0].ParameterType.Name -eq ('IAsyncOperation' + [char]96 + '1') } | Select-Object -First 1
    Add-Type -TypeDefinition @"
using System;
using System.Threading;
public sealed class DesktopMediaPercent : IProgress<double> {
    private long encoded;
    public void Report(double value) { Interlocked.Exchange(ref encoded, BitConverter.DoubleToInt64Bits(value)); }
    public double Value { get { return BitConverter.Int64BitsToDouble(Interlocked.Read(ref encoded)); } }
}
"@
    $meter = [DesktopMediaPercent]::new()
    $asyncProgress = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
        $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 2 -and
        $_.GetParameters()[0].ParameterType.Name -eq ('IAsyncOperationWithProgress' + [char]96 + '2') -and
        $_.GetParameters()[1].ParameterType.Name -eq ('IProgress' + [char]96 + '1')
    } | Select-Object -First 1
    function Receive-MediaAsync([object]$Operation,[Type]$Type) {
        $t = $asyncOne.MakeGenericMethod($Type).Invoke($null,@($Operation))
        while (-not $t.Wait(200)) { Assert-MediaRunning }
        return $t.GetAwaiter().GetResult()
    }
    $file = Receive-MediaAsync ([Windows.Storage.StorageFile]::GetFileFromPathAsync($InputPath)) ([Windows.Storage.StorageFile])
    $clip = Receive-MediaAsync ([Windows.Media.Editing.MediaClip]::CreateFromFileAsync($file)) ([Windows.Media.Editing.MediaClip])
    $composition = New-Object Windows.Media.Editing.MediaComposition
    $clips = [Windows.Media.Editing.MediaComposition].GetProperty('Clips').GetValue($composition)
    [System.Collections.Generic.ICollection[Windows.Media.Editing.MediaClip]].GetMethod('Add').Invoke($clips,@($clip))
    $profile = [Windows.Media.MediaProperties.MediaEncodingProfile]::CreateMp4('HD1080p')
    $encoding = $clip.GetVideoEncodingProperties()
    if ($encoding.Width -gt 0 -and $encoding.Height -gt 0) {
        $profile.Video.Width = [uint32]([Math]::Ceiling($encoding.Width / 2.0) * 2)
        $profile.Video.Height = [uint32]([Math]::Ceiling($encoding.Height / 2.0) * 2)
        $profile.Video.Bitrate = [uint32][Math]::Min(80000000,[Math]::Max(2500000,[double]$encoding.Width * $encoding.Height * 6))
    }
    if ($encoding.FrameRate.Numerator -gt 0 -and $encoding.FrameRate.Denominator -gt 0) {
        $profile.Video.FrameRate.Numerator = $encoding.FrameRate.Numerator
        $profile.Video.FrameRate.Denominator = $encoding.FrameRate.Denominator
    }
    [IO.File]::WriteAllBytes($partialPath,[byte[]]@())
    $outFile = Receive-MediaAsync ([Windows.Storage.StorageFile]::GetFileFromPathAsync($partialPath)) ([Windows.Storage.StorageFile])
    $operation = $composition.RenderToFileAsync($outFile,'Precise',$profile)
    $task = $asyncProgress.MakeGenericMethod([Windows.Media.Transcoding.TranscodeFailureReason],[double]).Invoke($null,@($operation,$meter.PSObject.BaseObject))
    try {
        while (-not $task.Wait(250)) {
            Assert-MediaRunning
            $pc = [int][Math]::Min(99,$meter.Value)
            if ($pc -gt $script:stagePercent) {
                $script:stagePercent = $pc
                Publish-MediaStatus 'converting' $pc (New-DeskText WinPreview)
            }
        }
        if ([string]$task.GetAwaiter().GetResult() -ne 'None') { throw (New-DeskWorkerError WinEncoder) }
    } catch [OperationCanceledException] {
        ([Windows.Foundation.IAsyncInfo,Windows.Foundation,ContentType=WindowsRuntime].GetMethod('Cancel')).Invoke($operation,@())
        try { $task.Wait(5000) | Out-Null } catch {}
        throw
    }
}

$exitCode = 1
try {
    $InputPath = [IO.Path]::GetFullPath($InputPath)
    $OutputPath = [IO.Path]::GetFullPath($OutputPath)
    $StatusPath = [IO.Path]::GetFullPath($StatusPath)
    if ($InputPath -eq $OutputPath -or $InputPath -eq $StatusPath -or $OutputPath -eq $StatusPath) { throw (New-DeskWorkerError DistinctPaths) }
    $statusTemp = $StatusPath + '.' + $runId + '.tmp'
    $partialPath = $OutputPath + '.' + $runId + '.working.mp4'
    $encoderStatusPath = $OutputPath + '.' + $runId + '.progress'
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($OutputPath))
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($StatusPath))
    Assert-MediaRunning
    if (-not [IO.File]::Exists($InputPath)) { throw (New-DeskWorkerError Disconnected) }
    Publish-MediaStatus 'converting' 0 (New-DeskText CheckingCodec)
    try {
        Convert-WithFFmpeg
    } catch [OperationCanceledException] { throw } catch {
        $encoderWarning = Get-DeskExceptionText $_.Exception
        Assert-MediaRunning
        if ([Math]::Abs($script:sourceRotation) -gt 0.01) { throw }
        Publish-MediaStatus 'converting' $stagePercent (New-DeskText WinFallback)
        Convert-WithWindowsMedia
    }
    Assert-MediaRunning
    if ((Get-Item -LiteralPath $partialPath).Length -lt 256) { throw (New-DeskWorkerError BadPreview) }
    # The cache may have been filled by another worker. Only publish completed files.
    if ([IO.File]::Exists($OutputPath)) { [IO.File]::Replace($partialPath,$OutputPath,[System.Management.Automation.Language.NullString]::Value) }
    else { [IO.File]::Move($partialPath,$OutputPath) }
    Publish-MediaStatus 'complete' 100 (New-DeskText PreviewReady)
    $exitCode = 0
} catch [OperationCanceledException] {
    Publish-MediaStatus 'cancelled' $stagePercent (New-DeskText MediaCancelled)
    $exitCode = 2
} catch {
    $detail = Get-DeskExceptionText $_.Exception
    if ($encoderWarning) { $detail = Join-DeskText $encoderWarning $detail ' / ' }
    if ($statusTemp) { Publish-MediaStatus 'error' $stagePercent (Join-DeskText (New-DeskText CannotPreview) $detail) }
    [Console]::Error.WriteLine($detail.Zh)
} finally {
    foreach ($file in @($partialPath,$encoderStatusPath,$statusTemp)) {
        if ($file -and [IO.File]::Exists($file)) { try { [IO.File]::Delete($file) } catch {} }
    }
}
exit $exitCode
