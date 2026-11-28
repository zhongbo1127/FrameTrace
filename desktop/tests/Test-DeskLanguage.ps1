# Exercise persisted settings, a running worker, and cache reuse with Windows PowerShell 5.1.
[CmdletBinding()]
param([string]$AppDirectory,[string]$VideoPath)
$ErrorActionPreference='Stop'
if (!$AppDirectory) { $AppDirectory=Split-Path $PSScriptRoot -Parent }
. (Join-Path $AppDirectory 'Controller.ps1')
if (!$VideoPath) {
    $sampleRoot=if (Test-Path -LiteralPath (Join-Path $AppDirectory '示例录像')) { $AppDirectory } else { Split-Path $AppDirectory }
    $VideoPath=Join-Path $sampleRoot '示例录像\多帧车牌示例.mp4'
}
$video=(Resolve-Path -LiteralPath $VideoPath).Path
$testRoot=Join-Path $env:TEMP ('frametrace-language-qa-'+[guid]::NewGuid().ToString('N'))

function Assert-DeskTest([bool]$Pass,[string]$Message) {
    if (!$Pass) { throw $Message }
}
function Set-PlatePlayerFiles($Files) { $script:shownFiles=$Files }
function Set-PlatePlayerResults($Results) { $script:shownResults=$Results }
function Set-PlatePlayerStatus($Text,$Percent,$CanCancel) { $script:shownStatus=$Text }

try {
    Initialize-Desk $testRoot
    Assert-DeskTest ($deskLanguage -eq 'zh-CN') 'New profiles should start in Chinese.'
    $settingsPath=Join-Path $testRoot 'settings.json'
    Assert-DeskTest (![IO.File]::Exists($settingsPath)) 'This test requires a fresh profile.'
    Add-DeskFile $video
    Save-DeskLibrary
    $switched=$false
    $watch=[Diagnostics.Stopwatch]::StartNew()
    do {
        Update-DeskPlayer
        $file=$deskFiles[$video]
        if (!$switched -and $file.Status -eq 'analyzing' -and $deskJobs.ocr.Stamp) {
            $worker=$deskJobs.ocr.Process.Id
            Assert-DeskTest ($shownStatus -match '[\u4e00-\u9fff]') 'Chinese progress is missing.'
            Set-DeskLanguage en-US
            Assert-DeskTest ((Read-DeskLanguage $testRoot) -eq 'en-US') 'The very first switch did not save the new language.'
            Update-DeskPlayer
            Assert-DeskTest ($deskJobs.ocr.Process.Id -eq $worker) 'Changing language restarted the worker.'
            Assert-DeskTest ($shownStatus -like '*In queue:*' -and $file.Message -notmatch '[\u4e00-\u9fff]') 'The running status did not switch to English.'
            $switched=$true
        }
        if ($file.Status -in 'error','cancelled') { throw $file.Message }
        Start-Sleep -Milliseconds 80
    } until ($file.Status -eq 'done' -or $watch.Elapsed.TotalMinutes -ge 6)
    Assert-DeskTest ($switched -and $file.Status -eq 'done' -and $file.Occurrences -gt 0) 'The live recognition test did not finish.'
    Assert-DeskTest ($file.Message -like '*verified across frames*') 'The completion status is not English.'
    $numbers=@($shownResults | Where-Object Kind -eq 'Confirmed' | ForEach-Object Number)
    $cacheTime=[IO.File]::GetLastWriteTimeUtc($file.ReportPath)
    Close-DeskJobs
    Initialize-Desk $testRoot
    Update-DeskPlayer
    Assert-DeskTest ($deskLanguage -eq 'en-US' -and $deskFiles[$video].Analyzed) 'The preference or cached result was lost on restart.'
    Write-DeskJson $settingsPath @{language='en-US';otherSetting='preserve'}
    Set-DeskLanguage zh-CN
    Update-DeskPlayer
    Assert-DeskTest ($deskFiles[$video].Message -match '识别完成') 'Cached Chinese status is missing.'
    Assert-DeskTest ((Read-DeskLanguage $testRoot) -eq 'zh-CN') 'Switching back to Chinese did not persist.'
    Assert-DeskTest ((Read-DeskJson (Join-Path $testRoot 'settings.json')).otherSetting -eq 'preserve') 'Saving the language changed unrelated settings.'
    Assert-DeskTest ([IO.File]::GetLastWriteTimeUtc($deskFiles[$video].ReportPath) -eq $cacheTime) 'Switching rewrote the recognition cache.'
    Assert-DeskTest (!@(Compare-Object $numbers @($shownResults | Where-Object Kind -eq 'Confirmed' | ForEach-Object Number)).Count) 'Switching changed a plate number.'
    foreach ($raw in @('', '{invalid', 'null', '1', '"en-US"', 'true', '[]', '[{"language":"en-US"}]', '{"language":["en-US"]}')) {
        [IO.File]::WriteAllText($settingsPath,$raw)
        $script:deskLanguage=Read-DeskLanguage $testRoot
        Assert-DeskTest ($deskLanguage -eq 'zh-CN') "Malformed profile did not fall back to Chinese [$raw]."
        Set-DeskLanguage en-US
        Assert-DeskTest ((Read-DeskLanguage $testRoot) -eq 'en-US') "Changing language did not repair this profile [$raw]."
    }
    'PASS: first switch without a settings file, malformed profiles, live progress, retained worker, saved language, cache and plate numbers.'
} finally {
    if ($deskSession) { Close-DeskJobs }
    $actual=[IO.Path]::GetFullPath($testRoot)
    if ([IO.Path]::GetDirectoryName($actual) -eq [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\') -and
        [IO.Path]::GetFileName($actual) -match '^frametrace-language-qa-[a-f0-9]{32}$' -and [IO.Directory]::Exists($actual)) {
        Remove-Item -LiteralPath $actual -Recurse -Force
    }
}
