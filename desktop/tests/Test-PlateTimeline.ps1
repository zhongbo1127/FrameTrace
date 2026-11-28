# Integration test for the real WPF player, its media clock, and its marker controls.
[CmdletBinding()]
param(
    [string]$AppDirectory,
    [string]$VideoPath,
    [string]$ScreenshotPath
)
$ErrorActionPreference='Stop'
if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') { throw 'Run this test with Windows PowerShell -STA.' }
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
if (!$AppDirectory) { $AppDirectory=Split-Path $PSScriptRoot -Parent }
$app=(Resolve-Path -LiteralPath $AppDirectory).Path
if (!$VideoPath) {
    $sampleBase=if ([IO.Directory]::Exists((Join-Path $app '示例录像'))) { $app } else { Split-Path $app }
    $VideoPath=Join-Path $sampleBase '示例录像\多帧车牌示例.mp4'
}
$video=(Resolve-Path -LiteralPath $VideoPath).Path
$scratch=Join-Path $env:TEMP ('frametrace-timeline-qa-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($scratch)
$second=Join-Path $scratch 'second.mp4'
& (Join-Path $app 'media-tools\ffmpeg.exe') -v error -nostdin -i $video -t 4 -map '0:v:0' -c:v copy -an $second
if ($LASTEXITCODE -ne 0) { throw 'Could not prepare a different-duration media file.' }
. (Join-Path $app 'Player.ps1')

function Assert([bool]$Pass,[string]$Description) {
    if (!$Pass) { throw $Description }
}

function New-EventFixture([string]$Path,[string]$Number,[double]$Start) {
    $samples=@(
        [pscustomobject]@{t=$Start;x=.15;y=.36;w=.12;h=.05}
        [pscustomobject]@{t=$Start+.3;x=.25;y=.36;w=.12;h=.05}
        [pscustomobject]@{t=$Start+.6;x=.35;y=.36;w=.12;h=.05}
    )
    [pscustomobject]@{Kind='Confirmed';Path=$Path;Number=$Number;Start=$Start;End=$Start+.6;Hits=3;Times=$samples.t;Boxes=$samples}
}

function Get-VisualChildren($Node) {
    for ($i=0; $i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($Node); $i++) {
        $child=[Windows.Media.VisualTreeHelper]::GetChild($Node,$i)
        Write-Output -NoEnumerate $child
        Get-VisualChildren $child
    }
}

$events=@(
    New-EventFixture $video '苏A12345' 7.0
    New-EventFixture $video '苏A23456' 3.002
    New-EventFixture $second '苏A12345' 0.8
    New-EventFixture $video '苏A34567' 3
    New-EventFixture $video '苏A12345' 3
    New-EventFixture $second '苏A45678' 2.8
    [pscustomobject]@{Kind='Suspect';Path=$second;Start=1.8;End=2.1;Best=2.05;Hits=2;Boxes=@([pscustomobject]@{t=2.05;x=.66;y=.41;w=.09;h=.04})}
)
$waiting=Join-Path $scratch 'waiting.mp4'
$sources=@(@($video,$second) | ForEach-Object { [pscustomobject]@{Path=$_;PlayPath=$_;Status='done';Occurrences=2} }) + [pscustomobject]@{Path=$waiting;PlayPath='';Status='analyzing';Occurrences=0}
$script:stage='open';$script:failure=$null
$script:expires=[DateTime]::UtcNow.AddSeconds(40)

function Invoke-TestStep {
    $u=$script:PlateUI;$c=$u.Controls
    try {
        if ([DateTime]::UtcNow -gt $script:expires) { throw "Timed out at stage $script:stage; $($c.StatusText.Text)" }
        if ($script:stage -eq 'open') {
            $u.Window.ShowInTaskbar=$false
            $u.Window.ShowActivated=$false
            Set-PlatePlayerFiles -Files $sources
            Set-PlatePlayerResults -Results $events
            $script:stage='first'
            return
        }
        if (!$u.Opened -or $u.Duration -le 0) { return }
        $u.Window.UpdateLayout()
        Invoke-CheckMarkers $u $c
    } catch {
        $script:failure="$($_.Exception.Message) at $($_.InvocationInfo.ScriptLineNumber) [$script:stage]"
        $u.Window.Close()
    }
}

function Get-Flag($Canvas,[string]$Number) {
    $found=@($Canvas.Children | Where-Object { $_ -is [Windows.Controls.Button] -and $_.Tag.Number -eq $Number })
    Assert ($found.Count -eq 1) "Expected one flag for $Number."
    $found[0]
}

function Click-Flag($Flag) {
    $click=[Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent,$Flag)
    $Flag.RaiseEvent($click)
}

function Save-WindowImage($Window,[string]$Path) {
    $view=$Window.Content
    $bitmap=[Windows.Media.Imaging.RenderTargetBitmap]::new([int][math]::Ceiling($view.ActualWidth),[int][math]::Ceiling($view.ActualHeight),96,96,[Windows.Media.PixelFormats]::Pbgra32)
    $background=[Windows.Media.DrawingVisual]::new()
    $context=$background.RenderOpen()
    $context.DrawRectangle($Window.Background,$null,[Windows.Rect]::new(0,0,$view.ActualWidth,$view.ActualHeight))
    $context.Close()
    $bitmap.Render($background)
    $bitmap.Render($view)
    $encoder=[Windows.Media.Imaging.PngBitmapEncoder]::new()
    $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $output=[IO.File]::Create($Path)
    try { $encoder.Save($output) } finally { $output.Dispose() }
}

function Check-Position($UI,$Flag,[double]$At) {
    $slider=$UI.Controls.SeekBar
    $track=$slider.Template.FindName('PART_Track',$slider)
    $x=$track.Thumb.ActualWidth/2+($track.ActualWidth-$track.Thumb.ActualWidth)*$At/$UI.Duration
    $target=$track.TranslatePoint([Windows.Point]::new($x,0),$UI.Controls.PlateFlagCanvas)
    $pole=[Windows.Controls.Canvas]::GetLeft($Flag)+7
    Assert ([Math]::Abs($pole-$target.X) -lt 2.2) "Flag pole at $pole, expected $($target.X) for $At s"
}

function Check-Color($UI,$Flag) {
    $rows=@($UI.Controls.EventList.Items | Where-Object { $_.Number -eq $Flag.Tag.Number })
    Assert ($rows.Count -gt 0) 'Corresponding sidebar row missing'
    $expected=$rows[0].Accent.ToString()
    $list=$UI.Controls.EventList
    $item=$list.ItemContainerGenerator.ContainerFromItem($rows[0])
    if ($null -eq $item) { $list.ScrollIntoView($rows[0]); $UI.Window.UpdateLayout(); $item=$list.ItemContainerGenerator.ContainerFromItem($rows[0]) }
    $backgrounds=@(Get-VisualChildren $item | Where-Object { $_ -is [Windows.Controls.Border] -and $_.Background -and $_.Background.ToString() -eq $expected })
    Assert ($backgrounds.Count -gt 0) "Rendered plate heading lacks accent $expected"
    Assert ($Flag.Foreground.ToString() -eq $expected) 'Marker and list accent differ'
    $colored=@(Get-VisualChildren $Flag | Where-Object { $_ -is [Windows.Shapes.Shape] -and $_.Fill -and $_.Fill.ToString() -eq $expected })
    Assert ($colored.Count -gt 0) 'Rendered flag glyph does not match sidebar color'
    return $expected
}

function Check-OverlayGeometry($UI,$Shape,[double]$X,[double]$Y,[double]$W,[double]$H,[int]$Angle) {
    $surface=$UI.Controls.PlateOverlay
    $naturalW=$UI.Controls.Movie.NaturalVideoWidth
    $naturalH=$UI.Controls.Movie.NaturalVideoHeight
    if ($Angle -eq 90) {
        $naturalW,$naturalH=$naturalH,$naturalW
        $X,$Y,$W,$H=(1-$Y-$H),$X,$H,$W
    }
    $scale=[Math]::Min($surface.ActualWidth/$naturalW,$surface.ActualHeight/$naturalH)
    $actualW=$naturalW*$scale; $actualH=$naturalH*$scale
    $left=($surface.ActualWidth-$actualW)/2+$X*$actualW
    $top=($surface.ActualHeight-$actualH)/2+$Y*$actualH
    Assert ([Math]::Abs([Windows.Controls.Canvas]::GetLeft($Shape)-$left) -lt 2) "Incorrect horizontal position; expected $left"
    Assert ([Math]::Abs([Windows.Controls.Canvas]::GetTop($Shape)-$top) -lt 2) "Incorrect vertical position; expected $top"
    Assert ([Math]::Abs($Shape.Width-$W*$actualW) -lt 2 -and [Math]::Abs($Shape.Height-$H*$actualH) -lt 2) 'Overlay extent does not fit video or manual rotation'
}

function Invoke-CheckMarkers($UI,$Controls) {
    $canvas=$Controls.PlateFlagCanvas
    switch ($script:stage) {
        'first' {
            if (!$canvas -or !$canvas.Children.Count) { return }
            Assert ($canvas.Children.Count -eq 3) 'A must contain three distinct flags'
            Assert ($Controls.EventList.Items.Count -eq 4 -and $Controls.PlateCount.Text -eq '3 个号码 · 4 次出现') 'Sidebar includes events from another video'
            $flags=@($canvas.Children)
            $colors=@()
            $lanes=@()
            foreach ($f in $flags) {
                Assert ($f.Tag.Path -eq $video) 'Foreign path leaked onto A'
                $at=if ($f.Tag.Number -eq '苏A23456') {3.002} else {3.0}
                Assert ([math]::Abs($f.Tag.Start-$at) -lt .00001) 'Wrong first appearance on A'
                Check-Position $UI $f $at
                $colors+=Check-Color $UI $f
                $lanes+=[Windows.Controls.Canvas]::GetTop($f)
            }
            Assert (@($colors|Sort-Object -Unique).Count -eq 3) 'Distinct numbers have identical colors'
            Assert (@($lanes|Sort-Object -Unique).Count -eq 3) 'Near-coincident flags overlap'
            $one=Get-Flag $canvas '苏A12345'
            $script:stableColor=$one.Foreground.ToString()
            $script:firstWidth=$canvas.ActualWidth
            $script:firstX=[Windows.Controls.Canvas]::GetLeft($one)
            $UI.Window.Width=$UI.Window.Width-100
            $script:stage='resize'
        }
        'resize' {
            $one=Get-Flag $canvas '苏A12345'
            Assert ($canvas.ActualWidth -lt $script:firstWidth-1) 'Timeline did not resize'
            Assert ([Windows.Controls.Canvas]::GetLeft($one) -lt $script:firstX-1) 'Flag did not follow timeline width'
            Check-Position $UI $one 3
            foreach ($f in $canvas.Children) {
                $f.BringIntoView()
                $UI.Window.UpdateLayout()
                $point=$f.TranslatePoint([Windows.Point]::new(8,7),$UI.Window)
                $hit=$UI.Window.InputHitTest($point)
                Assert ($hit -eq $f -or ($hit -is [Windows.Media.Visual] -and $hit.IsDescendantOf($f))) 'Pointer cannot reach this flag'
                Click-Flag $f
                Assert ([math]::Abs($Controls.Movie.Position.TotalSeconds-$f.Tag.Start) -lt .025) 'Flag click did not seek the media clock'
                Assert (!$UI.DesiredPlay) 'Flag click must pause the player'
            }
            $Controls.SearchBox.Text='23456'
            $script:stage='filter'
        }
        'filter' {
            Assert ($canvas.Children.Count -eq 1) 'Flags did not follow the list search'
            $null=Get-Flag $canvas '苏A23456'
            $Controls.FileList.SelectedItem=$UI.Map[$waiting]
            Assert (!$UI.Opened -and $Controls.EventList.Items.Count -eq 0 -and $canvas.Children.Count -eq 0 -and !$Controls.PlateOverlay.Children.Count) 'Switching to a pending file left stale results'
            Assert ($Controls.PlateCount.Text -eq '0 个号码 · 0 次出现' -and $Controls.SearchBox.Text -eq '23456') 'Switching to a pending file lost filter or retained counts'
            $Controls.FileList.SelectedItem=$UI.Map[$second]
            Assert ($Controls.EventList.Items.Count -eq 0 -and $Controls.SearchBox.Text -eq '23456') 'Current file filter matched another file'
            $Controls.SearchBox.Clear()
            $script:stage='second'
        }
        'second' {
            Assert ($UI.Current -eq $second) 'File selection did not open B'
            Assert ($UI.Duration -lt 5) 'Second video has stale duration'
            Assert ($canvas.Children.Count -eq 3) 'B must show its two confirmed flags and a question marker'
            Assert ($Controls.EventList.Items.Count -eq 2 -and $Controls.PlateCount.Text -eq '2 个号码 · 2 次出现') 'Unknown or foreign plates included in the sidebar'
            $one=Get-Flag $canvas '苏A12345'
            Assert ([math]::Abs($one.Tag.Start-.8) -lt .00001) 'Wrong first appearance on B'
            Assert ($one.Foreground.ToString() -eq $script:stableColor) 'Same plate changed color on file switch'
            Check-Position $UI $one .8
            Click-Flag $one
            Assert ([math]::Abs($Controls.Movie.Position.TotalSeconds-.8) -lt .025) 'Shared number sought to another file first appearance'
            $shape=$Controls.PlateOverlay.Children[0]
            Assert ($shape -and $shape.Stroke.ToString() -eq $one.Foreground.ToString()) 'Overlay and plate flag colors differ'
            Check-OverlayGeometry $UI $shape .15 .36 .12 .05 0
            Set-PlatePosition .95
            Check-OverlayGeometry $UI $Controls.PlateOverlay.Children[0] .2 .36 .12 .05 0
            Click-Flag $Controls.RotateButton
            Check-OverlayGeometry $UI $Controls.PlateOverlay.Children[0] .2 .36 .12 .05 90
            foreach ($i in 1..3) { Click-Flag $Controls.RotateButton }
            Check-OverlayGeometry $UI $Controls.PlateOverlay.Children[0] .2 .36 .12 .05 0
            $question=@($canvas.Children | Where-Object { $_.Tag.Kind -eq 'Suspect' })
            Assert ($question.Count -eq 1) 'Suspected episode lacks one review marker'
            Check-Position $UI $question[0] 2.05
            Click-Flag $question[0]
            Assert ([math]::Abs($Controls.Movie.Position.TotalSeconds-2.05) -lt .025 -and !$UI.DesiredPlay) 'Question did not seek to best frame or pause'
            Assert ($Controls.PlateOverlay.Children.Count -eq 1 -and $Controls.PlateOverlay.Children[0].StrokeDashArray.Count -eq 2) 'Uncertain rectangle is not dashed'
            Check-OverlayGeometry $UI $Controls.PlateOverlay.Children[0] .66 .41 .09 .04 0
            Set-PlatePosition 1.65
            Assert ($Controls.PlateOverlay.Children.Count -eq 0) 'Box persisted in an unsampled gap'
            Click-Flag $one
            $late=Get-Flag $canvas '苏A45678'
            Check-Position $UI $late 2.8
            if ($ScreenshotPath) {
                $Controls.EventList.ScrollIntoView($Controls.EventList.Items[0])
                $UI.Window.UpdateLayout()
                Save-WindowImage $UI.Window $ScreenshotPath
            }
            Toggle-PlatePlay
            $script:stage='playing'
        }
        'playing' {
            $at=$Controls.Movie.Position.TotalSeconds
            if ($at -lt .93) { return }
            if ($at -gt 1.39) { Set-PlatePosition .8; return }
            Assert ($UI.DesiredPlay -and $Controls.PlateOverlay.Children.Count -eq 1) 'Missing box during active playback'
            $left=[Windows.Controls.Canvas]::GetLeft($Controls.PlateOverlay.Children[0])
            Assert ($left -gt .16*$Controls.PlateOverlay.ActualWidth) 'Active playback did not move the overlay'
            Toggle-PlatePlay
            Set-PlatePlayerResults -Results @($events | Where-Object { $_.Kind -eq 'Suspect' })
            Assert ($Controls.EventList.Items.Count -eq 0 -and $canvas.Children.Count -eq 1 -and $Controls.NoEventsTitle.Text -eq '有疑似车牌待核对') 'Suspect-only video lost its marker or exposed a guessed number'
            Set-PlatePlayerResults -Results (@($events)+(New-EventFixture $second '苏A45678' .25))
            $script:stage='partial'
        }
        'partial' {
            $flag=Get-Flag $canvas '苏A45678'
            Assert ([math]::Abs($flag.Tag.Start-.25) -lt .00001) 'Earlier partial recognition result did not move existing flag'
            Check-Position $UI $flag .25
            $dense=@(
                foreach ($index in 10001..10014) { New-EventFixture $second "沪B$index" 1.4 }
            )
            Set-PlatePlayerResults -Results $dense
            $script:stage='dense'
        }
        'dense' {
            Assert ($canvas.Children.Count -eq 14) 'Lost a plate within a dense cluster'
            Assert ($Controls.PlateFlagScroll.ScrollableHeight -gt 0) 'Dense flags have no scrollable area'
            $distinct=@($canvas.Children | ForEach-Object {$_.Foreground.ToString()} | Sort-Object -Unique)
            Assert ($distinct.Count -eq 14) 'Colors repeated after the base palette'
            foreach ($f in $canvas.Children) {
                $f.BringIntoView()
                $UI.Window.UpdateLayout()
                $point=$f.TranslatePoint([Windows.Point]::new(8,7),$UI.Window)
                $hit=$UI.Window.InputHitTest($point)
                Assert ($hit -eq $f -or ($hit -is [Windows.Media.Visual] -and $hit.IsDescendantOf($f))) 'Cannot reach a scrolled marker'
            }
            Set-PlatePlayerResults -Results @()
            Assert ($canvas.Children.Count -eq 0) 'Clearing the result set left stale flags'
            $script:stage='passed'
            $UI.Window.Close()
        }
    }
}

try {
    Show-PlatePlayer -OnTick { Invoke-TestStep }
} finally {
    [IO.File]::Delete($second)
    [IO.Directory]::Delete($scratch,$false)
}
if ($script:failure) { throw $script:failure }
Assert ($script:stage -eq 'passed') 'Player closed before checks completed'
'PASS: current-file sidebar and counts, WPF media clock, confirmed colors, boxes during playback and seek, 90-degree rotation, letterboxing, suspect review and partial updates.'
