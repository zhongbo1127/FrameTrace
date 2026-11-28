# UI callbacks and local job orchestration. All mutable state is owned by the WPF dispatcher.
. (Join-Path $PSScriptRoot 'DeskStrings.ps1')

function Write-DeskJson($Path, $Value) {
    $staging = "$Path.$([guid]::NewGuid().ToString('N')).tmp"
    [IO.File]::WriteAllText($staging,(ConvertTo-Json -InputObject $Value -Depth 12 -Compress),[Text.UTF8Encoding]::new($false))
    if ([IO.File]::Exists($Path)) {
        [IO.File]::Replace($staging,$Path,[System.Management.Automation.Language.NullString]::Value)
    } else {
        [IO.File]::Move($staging,$Path)
    }
}
function Read-DeskJson($Path) {
    if (!$Path -or ![IO.File]::Exists($Path)) { return }
    try { return (ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($Path))) } catch { return }
}
function Read-DeskSettings([string]$Path) {
    $settings = [ordered]@{}
    if ([IO.File]::Exists($Path)) {
        $raw = [IO.File]::ReadAllText($Path).TrimStart()
        # Windows PowerShell unwraps top-level JSON arrays and can treat an
        # empty pipeline result as a PSCustomObject. Only accept a JSON object.
        if ($raw.StartsWith('{')) {
            try { $parsed = ConvertFrom-Json -InputObject $raw -ErrorAction Stop }
            catch { return $settings }
            foreach ($item in $parsed.PSObject.Properties) { $settings[$item.Name] = $item.Value }
        }
    }
    return $settings
}
function Read-DeskLanguage([string]$DataDirectory) {
    try { $settings = Read-DeskSettings (Join-Path $DataDirectory 'settings.json') }
    catch { return 'zh-CN' }
    if ($settings['language'] -is [string] -and $settings['language'] -eq 'en-US') { return 'en-US' }
    return 'zh-CN'
}
function Set-DeskLanguage([ValidateSet('zh-CN','en-US')][string]$Language) {
    if ($Language -eq $script:deskLanguage) { return }
    $path = Join-Path $script:deskRoot 'settings.json'
    try {
        $settings = Read-DeskSettings $path
        $settings['language'] = $Language
        Write-DeskJson $path $settings
    }
    catch { throw (Get-DeskText (New-DeskText CannotSaveLanguage) $Language) }
    $script:deskLanguage = $Language
    $script:deskFilesDirty = $true
    $script:deskResultsDirty = $true
    $script:deskStatusStamp = ''
}
function Initialize-Desk([string]$HomeDir) {
    $HomeDir=[IO.Path]::GetFullPath($HomeDir)
    $script:deskRoot = $HomeDir
    $script:deskLanguage = Read-DeskLanguage $HomeDir
    $script:deskFiles = [ordered]@{}
    $script:deskJobs = @{}
    $script:deskProbe = $null
    $script:deskImports = [System.Collections.Queue]::new()
    $script:deskImportJob = $null
    $script:deskResultRows = @{}
    $script:deskFilesDirty = $true
    $script:deskResultsDirty = $true
    $script:deskClosed = $false
    $script:deskHint=New-DeskText ImportHint
    $script:deskStatusStamp = ''
    foreach ($part in @('jobs','results','proxies')) {
        [IO.Directory]::CreateDirectory((Join-Path $HomeDir $part)) | Out-Null
    }
    $script:deskSession = Join-Path (Join-Path $HomeDir 'jobs') ([guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($deskSession) | Out-Null
    $saved = Read-DeskJson (Join-Path $HomeDir 'library.json')
    foreach ($path in @($saved.files)) {
        if ($path) { Add-DeskFile $path }
    }
}
function Save-DeskLibrary {
    $paths = @($script:deskFiles.Values | ForEach-Object { $_.Path })
    Write-DeskJson (Join-Path $script:deskRoot 'library.json') ([ordered]@{version=1;files=$paths})
}
function Get-DeskKey($File) {
    $data = '{0}|{1}|{2}' -f $File.FullName.ToUpperInvariant(),$File.Length,$File.LastWriteTimeUtc.Ticks
    $hash = [Security.Cryptography.SHA256]::Create()
    try { ([BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($data)))).Replace('-','').ToLowerInvariant() }
    finally { $hash.Dispose() }
}
function Set-DeskPlateRows($File, $Report) {
    $confirmed = @(foreach ($plate in @($Report.plates)) {
        if (!$plate -or !$plate.number) { continue }
        foreach ($occ in @($plate.events)) {
            if (!$occ -or [int]$occ.hits -lt 3) { continue }
            [pscustomobject]@{
                Number=[string]$plate.number; Path=$File.Path; FileName=$File.Label; Camera=$File.Camera
                Start=[double]$occ.start; End=[double]$occ.end; Best=[double]$occ.best; Hits=[int]$occ.hits
                Color=[string]$occ.color; Brand=[string]$occ.brand; Model=[string]$occ.model; MinClearFrames=[int]$occ.minClearFrames
                Times=@($occ.times | Where-Object { $null -ne $_ }); Boxes=$occ.boxes
                Kind='Confirmed'; Status='confirmed'
            }
        }
    })
    $suspects = @(foreach ($suspect in $Report.suspects) {
        if ($null -eq $suspect.best -or !$suspect.boxes) { continue }
        [pscustomobject]@{
            Path=$File.Path; FileName=$File.Label; Camera=$File.Camera; Kind='Suspect'; Status='suspect'
            Start=[double]$suspect.start; End=[double]$suspect.end; Best=[double]$suspect.best
            Hits=[int]$suspect.hits; Boxes=$suspect.boxes
        }
    })
    $script:deskResultRows[$File.Path] = $confirmed + $suspects
    $File.Occurrences=$confirmed.Count
    $File.SuspectCount=$suspects.Count
    $script:deskResultsDirty = $true
}
function Add-DeskFile([string]$Path) {
    if (!$Path) { return }
    $present = [IO.File]::Exists($Path)
    $item = [IO.FileInfo]::new($Path)
    $Path = $item.FullName
    $key = if ($present) { Get-DeskKey $item } else { '' }
    if ($script:deskFiles.Contains($Path) -and $script:deskFiles[$Path].Id -eq $key) { return }
    if ($script:deskFiles.Contains($Path)) { Stop-DeskFile $Path }
    $camera = ''
    $cameras = @{front='前方';back='后方';rear='后方';left_repeater='左侧';right_repeater='右侧';left_pillar='左侧柱';right_pillar='右侧柱';left_fender='左前侧';right_fender='右前侧';narrow_front='前方窄角';wide_front='前方广角';cabin='车内'}
    if ($item.BaseName -match '(?i)[-_](narrow_front|wide_front|left_repeater|right_repeater|left_pillar|right_pillar|left_fender|right_fender|front|back|rear|cabin)$') {
        $camera = $cameras[$Matches[1]]
    }
    # A new verifier must also recheck older reports that contained plausible misreads.
    $proxy = if ($present) { Join-Path (Join-Path $script:deskRoot 'proxies') "$key.upright2.mp4" } else { '' }
    $report = if ($present) { Join-Path (Join-Path $script:deskRoot 'results') "$key.v6.json" } else { '' }
    $f = [pscustomobject]@{
        Id=$key;Path=$Path;Label=$item.Name;Camera=$camera;PlayPath=$Path;Status='queued';Progress=0;Message='';Text=(New-DeskText Waiting)
        ProxyPath=$proxy;ReportPath=$report;WantProxy=$false;TriedProxy=$false;Analyzed=$false;Priority=$false
        NeedProbe=$false; Rotation=$null; Occurrences=0; SuspectCount=0; AnalyzeProxy=$false; NightEnhancedFrames=0; WeatherEnhancedFrames=0; WeatherReview=$false
    }
    if (!$present) { $f.Status='missing'; $f.Text=New-DeskText Missing }
    elseif ([IO.File]::Exists($proxy) -and [IO.FileInfo]::new($proxy).Length -gt 0) { $f.PlayPath=$proxy; $f.TriedProxy=$true }
    elseif ($item.Extension -notin @('.mp4','.m4v','.mov','.wmv')) { $f.WantProxy=$true; $f.PlayPath=''; $f.Status='preparing'; $f.Text=New-DeskText WaitingPreview }
    else { $f.NeedProbe=$true; $f.PlayPath=''; $f.Text=New-DeskText Orientation }
    $script:deskFiles[$Path]=$f
    $stored=Read-DeskJson $report
    if ($stored -and $stored.status -eq 'complete') {
        Set-DeskPlateRows $f $stored
        $f.NightEnhancedFrames=[int]$stored.nightEnhancedFrames
        $f.WeatherEnhancedFrames=[int]$stored.weatherEnhancedFrames
        $f.WeatherReview=[bool]$stored.weatherReview
        $f.Analyzed=$true
        if ($f.NeedProbe -and $null -ne $stored.desktopDisplayRotation) {
            Set-DeskOrientation $f ([double]$stored.desktopDisplayRotation)
        }
        if (!$f.WantProxy -and !$f.NeedProbe) { $f.Status='done'; $f.Progress=100; $f.Text=New-DeskText DoneCount $f.Occurrences }
    } else { $script:deskResultRows.Remove($Path); $script:deskResultsDirty=$true }
    $script:deskFilesDirty=$true
}
function Set-DeskOrientation($File,[double]$Degrees) {
    $File.NeedProbe=$false
    $File.Rotation=$Degrees
    if ([Math]::Abs($Degrees % 360) -gt 0.01) {
        $File.WantProxy=$true; $File.PlayPath=''; $File.Status='preparing'
        $File.Text=New-DeskText Upright
    } else {
        $File.PlayPath=$File.Path
        if ($File.Analyzed) { $File.Status='done'; $File.Progress=100; $File.Text=New-DeskText DoneCount $File.Occurrences }
        else { $File.Status='queued'; $File.Text=New-DeskText Waiting }
    }
}
function Update-DeskOrientation {
    $job=$script:deskProbe
    if ($job) {
        if (!$job.Process.HasExited -and $job.Watch.Elapsed.TotalSeconds -gt 12) { $job.Process.Kill() }
        if (!$job.Process.HasExited) { return }
        $file=$script:deskFiles[$job.Path]
        if ($file -and $file.Id -eq $job.Id -and $file.NeedProbe -and $file.Status -ne 'cancelled') {
            $rotation=0
            if ($job.Process.ExitCode -eq 0) {
                try {
                    $meta=ConvertFrom-Json -InputObject $job.Output.GetAwaiter().GetResult()
                    $stream=@($meta.streams)[0]
                    $matrix=@($stream.side_data_list | Where-Object { $null -ne $_.rotation } | Select-Object -First 1)
                    if ($matrix.Count) { $rotation=[double]$matrix[0].rotation }
                    elseif ($stream.tags.rotate) { $rotation=[double]$stream.tags.rotate }
                } catch { $rotation=0 }
            }
            Set-DeskOrientation $file $rotation
            $script:deskFilesDirty=$true
        }
        $job.Process.Dispose()
        $script:deskProbe=$null
    }
    $candidate=$null
    if ($script:PlateUI -and $script:PlateUI.Current) { $candidate=$script:deskFiles[$script:PlateUI.Current] }
    if (!$candidate -or !$candidate.NeedProbe -or $candidate.Status -eq 'cancelled') {
        $candidate=$script:deskFiles.Values | Where-Object { $_.NeedProbe -and $_.Status -ne 'cancelled' } | Select-Object -First 1
    }
    if (!$candidate) { return }
    $info=[Diagnostics.ProcessStartInfo]::new()
    $info.FileName=Join-Path $PSScriptRoot 'media-tools\ffprobe.exe'
    $info.UseShellExecute=$false; $info.CreateNoWindow=$true; $info.RedirectStandardOutput=$true
    $info.Arguments='-v quiet -protocol_whitelist file,pipe -select_streams v:0 -show_entries stream_side_data=rotation:stream_tags=rotate -of json -i "'+$candidate.Path+'"'
    try {
        $process=[Diagnostics.Process]::Start($info)
        $script:deskProbe=@{Path=$candidate.Path;Id=$candidate.Id;Process=$process;Output=$process.StandardOutput.ReadToEndAsync();Watch=[Diagnostics.Stopwatch]::StartNew()}
    } catch {
        Set-DeskOrientation $candidate 0
        $script:deskFilesDirty=$true
    }
}
function Start-DeskProcess([string]$ScriptFile,[string[]]$Arguments) {
    $si=[Diagnostics.ProcessStartInfo]::new()
    $si.FileName=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $si.UseShellExecute=$false
    $si.CreateNoWindow=$true
    $si.WindowStyle=[Diagnostics.ProcessWindowStyle]::Hidden
    # Windows filenames cannot contain double quotes. These arguments are switches and file paths only.
    $si.Arguments='-NoProfile -NoLogo -NonInteractive -ExecutionPolicy Bypass -STA -File "'+$ScriptFile+'" '+(($Arguments | ForEach-Object { '"'+$_+'"' }) -join ' ')
    $si.WorkingDirectory=$PSScriptRoot
    return [Diagnostics.Process]::Start($si)
}
function New-DeskTaskDir {
    $d=Join-Path $script:deskSession ([guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($d) | Out-Null
    return $d
}
function Clear-DeskTask([string]$DataFile) {
    $dir=[IO.DirectoryInfo]::new([IO.Path]::GetDirectoryName($DataFile))
    if ($dir.Parent.FullName -ne $script:deskSession -or $dir.Name -notmatch '^[a-f0-9]{32}$') { return }
    foreach ($name in @('result.json','progress.json','partial.json','files.json','request.json','cancel')) {
        try { [IO.File]::Delete((Join-Path $dir.FullName $name)) } catch [IO.IOException] {}
    }
    try { $dir.Delete($false) } catch [IO.IOException] {}
}
function Import-DeskPaths([string[]]$Paths) {
    $batch=@($Paths | Where-Object {$_})
    if (!$batch.Count) { return }
    $script:deskImports.Enqueue($batch)
    $script:deskHint=New-DeskText Discovering
}
function Update-DeskImports {
    $job=$script:deskImportJob
    if ($job -and $job.Process.HasExited) {
        $d=Read-DeskJson $job.Result
        Clear-DeskTask $job.Result
        $job.Process.Dispose()
        $script:deskImportJob=$null
        if ($null -eq $d) { $script:deskHint=New-DeskText UnreadableList }
        else {
            $count=0
            foreach ($path in @($d.files)) { if ($path) { Add-DeskFile $path; $count++ } }
            if ($count -gt 0) { Save-DeskLibrary; $script:deskHint=New-DeskText Imported $count }
            else { $script:deskHint=New-DeskText NoVideos }
            if ($d.skipped) { $script:deskHint=Join-DeskText $script:deskHint (New-DeskText Skipped $d.skipped) }
        }
    }
    if (!$script:deskImportJob -and $script:deskImports.Count) {
        $dir=New-DeskTaskDir
        $req=Join-Path $dir 'request.json'; $out=Join-Path $dir 'files.json'
        Write-DeskJson $req @($script:deskImports.Dequeue())
        $proc=Start-DeskProcess (Join-Path $PSScriptRoot 'Discover.ps1') @('-RequestPath',$req,'-ResultPath',$out)
        $script:deskImportJob=@{Process=$proc;Result=$out}
    }
}
function Start-DeskJob($File, [string]$Kind) {
    $dir=New-DeskTaskDir
    $result=Join-Path $dir 'result.json';$progress=Join-Path $dir 'progress.json';$cancel=Join-Path $dir 'cancel'
    $File.Progress=0
    if ($Kind -eq 'proxy') {
        $File.TriedProxy=$true; $File.Status='preparing'; $File.Text=New-DeskText MakingPreview
        $proc=Start-DeskProcess (Join-Path $PSScriptRoot 'Media.ps1') @('-InputPath',$File.Path,'-OutputPath',$File.ProxyPath,'-StatusPath',$progress,'-CancelPath',$cancel)
    } else {
        $File.Status='analyzing'; $File.Text=New-DeskText Analyzing
        $analysisInput=if ($File.AnalyzeProxy) { $File.ProxyPath } else { $File.Path }
        $workerArgs=@('-VideoPath',$analysisInput,'-ResultPath',$result,'-ProgressPath',$progress,'-CancelPath',$cancel)
        if ($File.WeatherReview) { $workerArgs+='-WeatherReview' }
        $proc=Start-DeskProcess (Join-Path $PSScriptRoot 'Recognition.ps1') $workerArgs
    }
    $script:deskJobs[$Kind]=@{Process=$proc;Path=$File.Path;Id=$File.Id;Progress=$progress;Result=$result;Partial=(Join-Path $dir 'partial.json');PartialVersion=0;Cancel=$cancel;Cancelled=$false;Kind=$Kind;Stamp=''}
    $script:deskFilesDirty=$true
}
function Request-DeskProxy([string]$Path) {
    if (!$Path) { return }
    $Path=[IO.Path]::GetFullPath($Path)
    if (!$script:deskFiles.Contains($Path)) { return }
    $f=$script:deskFiles[$Path]
    if ($f.Status -in @('missing','cancelled') -or $f.WantProxy) { return }
    if ($f.TriedProxy) {
        $f.Text=New-DeskText PlaybackFailed
        $script:deskFilesDirty=$true
        return
    }
    $f.WantProxy=$true; $f.Priority=$true; $f.Status='preparing'; $f.Text=New-DeskText PreparingPreview
    $reader=$script:deskJobs['ocr']
    if ($reader -and $reader.Path -eq $Path -and !$reader.Process.HasExited) {
        $reader.Cancelled=$true
        [IO.File]::WriteAllText($reader.Cancel,'proxy requested')
    }
    $script:deskFilesDirty=$true
}
function Remove-DeskFile([string]$Path) {
    if ($Path) { $Path=[IO.Path]::GetFullPath($Path) }
    if (!$Path -or !$script:deskFiles.Contains($Path)) { return }
    Stop-DeskFile $Path
    $script:deskFiles.Remove($Path)
    $script:deskResultRows.Remove($Path)
    $script:deskFilesDirty=$true; $script:deskResultsDirty=$true
    $script:deskHint=New-DeskText Removed
    Save-DeskLibrary
}
function Stop-DeskFile([string]$Path) {
    if ($Path) { $Path=[IO.Path]::GetFullPath($Path) }
    if (!$Path -or !$script:deskFiles.Contains($Path)) { return }
    $f=$script:deskFiles[$Path]
    if ($f.Status -notin @('queued','preparing','analyzing')) { return }
    foreach ($j in @($script:deskJobs.Values)) {
        if ($j.Path -eq $Path) { $j.Cancelled=$true; [IO.File]::WriteAllText($j.Cancel,'cancel') }
    }
    $f.Status='cancelled'; $f.WantProxy=$false; $f.Text=New-DeskText Cancelled
    Restore-DeskReview $f
    $script:deskFilesDirty=$true
}
function Restore-DeskReview($File) {
    if (!$File.WeatherReview) { return }
    $prior=Read-DeskJson $File.ReportPath
    if (!$prior -or $prior.status -ne 'complete') { return }
    Set-DeskPlateRows $File $prior
    $File.WeatherReview=[bool]$prior.weatherReview
    $File.NightEnhancedFrames=[int]$prior.nightEnhancedFrames
    $File.WeatherEnhancedFrames=[int]$prior.weatherEnhancedFrames
    $File.Analyzed=$true; $File.Status='done'; $File.Progress=100
    $File.Text=New-DeskText ReviewStopped
}
function Retry-DeskFile([string]$Path,[switch]$WeatherReview) {
    if ($Path) { $Path=[IO.Path]::GetFullPath($Path) }
    if (!$script:deskFiles.Contains($Path)) { return }
    $f=$script:deskFiles[$Path]
    if ($f.Status -notin @('done','cancelled','error','missing')) { return }
    if (![IO.File]::Exists($Path)) { $f.Status='missing';$f.Text=New-DeskText Reconnect;$script:deskFilesDirty=$true;return }
    if ($f.Id -ne (Get-DeskKey ([IO.FileInfo]::new($Path)))) { Add-DeskFile $Path; return }
    if (!$WeatherReview -and $f.ReportPath -and [IO.File]::Exists($f.ReportPath)) { [IO.File]::Delete($f.ReportPath) }
    $script:deskResultRows.Remove($f.Path); $script:deskResultsDirty=$true; $f.Occurrences=0; $f.SuspectCount=0
    $f.TriedProxy=($f.PlayPath -eq $f.ProxyPath -and [IO.File]::Exists($f.ProxyPath))
    $f.WantProxy=(!$f.TriedProxy -and (($f.Rotation -and [Math]::Abs($f.Rotation % 360) -gt 0.01) -or [IO.Path]::GetExtension($Path) -notin @('.mp4','.mov','.m4v','.wmv')))
    $f.Analyzed=$false;$f.Progress=0;$f.NightEnhancedFrames=0;$f.Status='queued';$f.Priority=$true;$f.Text=New-DeskText RetryQueued
    $f.AnalyzeProxy=$false
    $f.WeatherEnhancedFrames=0; $f.WeatherReview=[bool]$WeatherReview
    $script:deskFilesDirty=$true
}
function Complete-DeskJob($Job,$File,$ExitCode) {
    if ($Job.Cancelled -or $File.Status -eq 'cancelled' -or $File.Id -ne $Job.Id) { return }
    if ($Job.Kind -eq 'proxy') {
        $File.WantProxy=$false
        if ($ExitCode -eq 0 -and [IO.File]::Exists($File.ProxyPath)) {
            $File.PlayPath=$File.ProxyPath
            if ($File.Analyzed) { $File.Status='done'; $File.Progress=100; $File.Text=New-DeskText ReadyPlayback }
            else { $File.Status='queued'; $File.Text=New-DeskText ReadyAnalysis }
        } else {
            $state=Read-DeskJson $Job.Progress; $File.Status='error'
            $File.Text=if ($state.message) { Get-DeskWorkerText $state } else { New-DeskText DecodeFailed }
            if ($File.Camera -or $File.Path -match '[/\\]TeslaCam[/\\]') {
                $File.Text=Join-DeskText $File.Text (New-DeskText TeslaDecrypt)
            }
        }
        return
    }
    $report=Read-DeskJson $Job.Result
    if ($ExitCode -eq 0 -and $report.status -eq 'complete') {
        $report | Add-Member -Force -NotePropertyName desktopDisplayRotation -NotePropertyValue $File.Rotation
        Write-DeskJson $File.ReportPath $report
        Set-DeskPlateRows $File $report
        $File.NightEnhancedFrames=[int]$report.nightEnhancedFrames
        $File.WeatherEnhancedFrames=[int]$report.weatherEnhancedFrames
        $File.Analyzed=$true
        if (!$File.WantProxy) {
            $File.Status='done'; $File.Progress=100
            $File.Text=New-DeskText Verified $File.Occurrences
        }
    } elseif ($report.errorCode -eq 'decode' -and !$File.AnalyzeProxy -and [IO.File]::Exists($File.ProxyPath)) {
        $File.AnalyzeProxy=$true; $File.Status='queued'; $File.Text=New-DeskText AnalyzePreview
    } elseif ($report.errorCode -eq 'decode' -and !$File.TriedProxy) {
        $File.AnalyzeProxy=$true; Request-DeskProxy $File.Path
    }
    else {
        $File.Status='error'; $File.Text=if ($report.message) { Get-DeskWorkerText $report } else { New-DeskText WorkerFailed $ExitCode }
        Restore-DeskReview $File
    }
}
function Update-DeskQueue {
    Update-DeskOrientation
    foreach ($kind in @('proxy','ocr')) {
        $job=$script:deskJobs[$kind]
        if (!$job) { continue }
        $f=$script:deskFiles[$job.Path]
        if ($job.Process.HasExited) {
            $code=$job.Process.ExitCode; $job.Process.Dispose(); $script:deskJobs.Remove($kind)
            Complete-DeskJob $job $f $code
            Clear-DeskTask $job.Result
            $script:deskFilesDirty=$true
        } elseif (!$job.Cancelled -and $f.Id -eq $job.Id -and $f.Status -ne 'cancelled') {
            $stamp=[IO.File]::GetLastWriteTimeUtc($job.Progress).Ticks
            if ($job.Stamp -ne $stamp) {
                $state=Read-DeskJson $job.Progress
                if ($state) {
                    $job.Stamp=$stamp
                    $f.Progress=[Math]::Max(0,[Math]::Min(100,[int]$state.progress))
                    if ($state.message) { $f.Text=Get-DeskWorkerText $state }
                    if ($null -ne $state.plates) { Set-DeskPlateRows $f $state }
                    if ($state.partialVersion -and $state.partialVersion -ne $job.PartialVersion) {
                        $snapshot=Read-DeskJson $job.Partial
                        if ($snapshot) { Set-DeskPlateRows $f $snapshot; $job.PartialVersion=$state.partialVersion }
                    }
                    $script:deskFilesDirty=$true
                }
            }
        }
    }
    foreach ($kind in @('proxy','ocr')) {
        if ($script:deskJobs.ContainsKey($kind)) { continue }
        $other=if ($kind -eq 'ocr') { $script:deskJobs['proxy'] } else { $script:deskJobs['ocr'] }
        $ready=@($script:deskFiles.Values | Where-Object {
            !$_.NeedProbe -and $_.Status -notin @('cancelled','missing','error') -and (!$other -or $other.Path -ne $_.Path) -and
            (($kind -eq 'proxy' -and $_.WantProxy) -or ($kind -eq 'ocr' -and !$_.Analyzed -and !$_.WantProxy))
        } | Sort-Object -Property @{Expression='Priority';Descending=$true},Path)
        if ($ready.Count) { Start-DeskJob $ready[0] $kind }
    }
}
function Update-DeskPlayer {
    if ($script:deskClosed) { return }
    Update-DeskImports
    Update-DeskQueue
    if ($script:deskFilesDirty) {
        $script:deskFilesDirty=$false
        foreach ($f in $script:deskFiles.Values) { $f.Message=Get-DeskText $f.Text }
        Set-PlatePlayerFiles -Files @($script:deskFiles.Values)
    }
    if ($script:deskResultsDirty) {
        $script:deskResultsDirty=$false
        $rows=@(foreach ($f in $script:deskFiles.Values) { foreach ($row in @($script:deskResultRows[$f.Path])) { if ($row) { $row } } })
        Set-PlatePlayerResults -Results $rows
    }
    $active=@($script:deskFiles.Values | Where-Object Status -in @('analyzing','preparing','queued'))
    $hint=Get-DeskText $script:deskHint; $percent=-1
    if ($active.Count) {
        $current=if ($script:deskJobs['ocr']) { $script:deskFiles[$script:deskJobs['ocr'].Path] } elseif ($script:deskJobs['proxy']) { $script:deskFiles[$script:deskJobs['proxy'].Path] } else { $active[0] }
        $hint=Get-DeskText (New-DeskText Queue @($current.Label, (Get-DeskText $current.Text), $active.Count))
        $percent=[int]$current.Progress
    }
    $stamp="$hint|$percent|$($active.Count)"
    if ($script:deskStatusStamp -ne $stamp) { $script:deskStatusStamp=$stamp; Set-PlatePlayerStatus -Text $hint -Percent $percent -CanCancel ($active.Count -gt 0) }
}
function Close-DeskJobs {
    if ($script:deskClosed) { return }
    $script:deskClosed=$true
    if ($script:deskProbe) {
        if (!$script:deskProbe.Process.HasExited) { $script:deskProbe.Process.Kill() }
        $script:deskProbe.Process.Dispose(); $script:deskProbe=$null
    }
    foreach ($j in @($script:deskJobs.Values)) { [IO.File]::WriteAllText($j.Cancel,'cancel') }
    if ($script:deskImportJob -and !$script:deskImportJob.Process.HasExited) { $script:deskImportJob.Process.Kill() }
    # Give each worker time to stop its decoder and release files before another launch.
    foreach ($j in @($script:deskJobs.Values)) {
        if ($j.Process.WaitForExit(3000)) { Clear-DeskTask $j.Result }
        $j.Process.Dispose()
    }
    if ($script:deskImportJob) {
        if ($script:deskImportJob.Process.WaitForExit(500)) { Clear-DeskTask $script:deskImportJob.Result }
        $script:deskImportJob.Process.Dispose()
    }
    try { [IO.Directory]::Delete($script:deskSession,$false) } catch [IO.IOException] {}
}
