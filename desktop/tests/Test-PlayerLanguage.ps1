# Runs the real WPF player in an isolated profile with one cached, synthetic sighting.
[CmdletBinding()]
param([string]$AppDirectory, [string]$VideoPath)
$ErrorActionPreference = 'Stop'
if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') { throw 'Run Windows PowerShell with -STA.' }
Add-Type -AssemblyName PresentationFramework
if (!$AppDirectory) { $AppDirectory = Split-Path $PSScriptRoot -Parent }
$app = (Resolve-Path -LiteralPath $AppDirectory).Path
. (Join-Path $app 'Controller.ps1')
. (Join-Path $app 'Player.ps1')
if (!$VideoPath) {
    $base = if (Test-Path -LiteralPath (Join-Path $app '示例录像')) { $app } else { Split-Path $app }
    $VideoPath = Join-Path $base '示例录像/多帧车牌示例.mp4'
}
$profileDir = Join-Path $env:TEMP ('FrameTrace-Language-' + [guid]::NewGuid().ToString('N'))
$video = Get-Item -LiteralPath $VideoPath
$number = '沪A12345'
$times = @(.8, 1.1, 1.4)
$boxes = @(foreach ($t in $times) { @{t=$t; x=.2; y=.5; w=.1; h=.05} })
$event = @{start=.8; end=1.4; best=1.1; hits=3; minClearFrames=3; times=$times; boxes=$boxes; color='蓝色'}
$possible = @{start=2.0; end=2.3; best=2.1; hits=2; boxes=@(@{t=2.1; x=.5; y=.5; w=.1; h=.05})}
$script:stage = 0
$script:failure = ''
$limit = (Get-Date).AddSeconds(45)
function Require($Condition, [string]$Message) { if (!$Condition) { throw $Message } }
try {
    Initialize-Desk $profileDir
    $key = Get-DeskKey $video
    $cache = Join-Path $profileDir "results/$key.v6.json"
    Write-DeskJson $cache @{status='complete'; desktopDisplayRotation=0; duration=8; plates=@(@{number=$number; events=@($event)}); suspects=@($possible)}
    $originalHash = (Get-FileHash -LiteralPath $cache).Hash
    Add-DeskFile $video.FullName
    Show-PlatePlayer -Language $script:deskLanguage -OnLanguageChanged { param($lang) Set-DeskLanguage $lang } -OnTick {
        $ui = $script:PlateUI
        $c = $ui.Controls
        if ($script:checking) { return }
        $script:checking = $true
        try {
            Update-DeskPlayer
            if ((Get-Date) -gt $limit) { throw "Timed out at stage $script:stage" }
            if (!$ui.Opened -or !$c.EventList.Items.Count) { return }
            switch ($script:stage) {
                0 {
                    Require ($c.LanguagePicker.SelectedItem.Tag -eq 'zh-CN') 'First-run language'
                    Require ($c.PlateFlagCanvas.Children.Count -eq 2) 'Expected both a flag and a question mark'
                    $c.SearchBox.Text = '123'
                    Set-PlatePosition 1.1
                    $c.LanguagePicker.SelectedIndex = 1
                    $script:stage = 1
                }
                1 {
                    Require ($ui.Window.Title -match 'FrameTrace' -and $c.OpenButton.Content -match 'Import') 'English window and button'
                    Require ($c.SearchBox.Text -eq '123' -and $ui.Current -eq $video.FullName) 'Search and selection survive switch'
                    Require ([math]::Abs($c.Movie.Position.TotalSeconds - 1.1) -lt .06) 'Playback position survives switch'
                    $row = $c.EventList.Items[0]
                    Require ($row.Number -ceq $number -and $row.Vehicle -match 'Blue') 'Plate number and translated vehicle color'
                    Require ($c.PlateCount.Text -match '1' -and $c.PlateCount.Text -notmatch '[\u3400-\u9fff]') 'English count'
                    $c.SearchBox.Clear()
                    Require (@($c.PlateFlagCanvas.Children | Where-Object { $_.ToolTip -like 'Possible plate*' }).Count -eq 1) 'English question mark'
                    Require (@($c.PlateFlagCanvas.Children | Where-Object { $_.ToolTip -like '*first seen*' }).Count -eq 1) 'English first-sighting flag'
                    Require ((Read-DeskLanguage $profileDir) -eq 'en-US') 'Saved English preference'
                    $c.LanguagePicker.SelectedIndex = 0
                    $script:stage = 2
                }
                2 {
                    Require ($c.OpenButton.Content -match '导入' -and $c.EventList.Items[0].Vehicle -match '蓝色') 'Switching back to Chinese'
                    Require ((Read-DeskLanguage $profileDir) -eq 'zh-CN') 'Saved Chinese preference'
                    Require ((Get-FileHash -LiteralPath $cache).Hash -eq $originalHash) 'Switching rewrote the scan'
                    $script:stage = 3
                    $ui.Window.Close()
                }
            }
        } catch {
            $script:failure = $_.Exception.Message
            $ui.Window.Close()
        } finally { $script:checking = $false }
    }
    if ($script:failure -or $script:stage -ne 3) { throw "Language test failed at stage $script:stage. $script:failure" }
    'PASS WPF language switch, saved preference, plate text, media position, markers and cached evidence.'
} finally {
    if ($script:deskSession) { Close-DeskJobs }
    $temp = [IO.Path]::GetFullPath($env:TEMP)
    $dir = [IO.DirectoryInfo]::new($profileDir)
    if ($dir.Parent.FullName -eq $temp -and $dir.Name -match '^FrameTrace-Language-[0-9a-f]{32}$' -and $dir.Exists) {
        Remove-Item -LiteralPath $dir.FullName -Recurse -Force
    }
}
