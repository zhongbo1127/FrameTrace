# WPF playback window. Run in an STA Windows PowerShell 5.1 process.
$script:PlatePlayerXaml = Join-Path $PSScriptRoot 'Player.xaml'
$script:PlateUI = $null
. (Join-Path $PSScriptRoot 'PlayerStrings.ps1')
$script:PlateStringIndex = 0

function Get-PlateField($Object, [string]$Name, $Default = $null) {
    if ($null -eq $Object) { return $Default }
    if ($Object -is [Collections.IDictionary]) {
        if ($Object.Contains($Name) -and $null -ne $Object[$Name]) { return $Object[$Name] }
    } else {
        $prop = $Object.PSObject.Properties[$Name]
        if ($null -ne $prop -and $null -ne $prop.Value) { return $prop.Value }
    }
    return $Default
}

function Format-PlateTime([double]$Seconds, [switch]$Precise) {
    $milliseconds = [long][Math]::Round(1000 * [Math]::Max(0.0,$Seconds))
    $ts = [TimeSpan]::FromMilliseconds($milliseconds)
    if ($ts.TotalHours -ge 1) {
        $t = '{0}:{1:00}:{2:00}' -f ([int][Math]::Floor($ts.TotalHours)), $ts.Minutes, $ts.Seconds
    } else { $t = '{0:00}:{1:00}' -f $ts.Minutes, $ts.Seconds }
    if ($Precise) { $t += '.{0:000}' -f $ts.Milliseconds }
    return $t
}

function Get-PlateStyle([string]$Number) {
    $u=$script:PlateUI
    if ($u.PlateStyles.ContainsKey($Number)) { return $u.PlateStyles[$Number] }
    $palette=@('#9FE1B5','#FFB58B','#A8C8FF','#EBA4D0','#E7DB85','#96DBE0','#C7ADF4','#ECA2A1','#BBD880','#9FB3E4')
    $attempt=0
    do {
        $attempt++
        $index=$u.NextPlateColor
        $u.NextPlateColor++
        if ($index -lt $palette.Count) {
            $color=[Windows.Media.ColorConverter]::ConvertFromString($palette[$index])
        } elseif ($index -lt 256) {
            # Spread additional hues around the color wheel and vary saturation for denser lists.
            $hue=(($index * 137.507764 + 23) % 360) / 60.0
            $value=0.94 - 0.08 * ($index % 2)
            $chroma=$value * (0.38 + 0.08 * ($index % 3))
            $middle=$chroma * (1 - [Math]::Abs(($hue % 2) - 1))
            $rgb=switch ([int][Math]::Floor($hue)) {
                0 { $chroma,$middle,0 }; 1 { $middle,$chroma,0 }; 2 { 0,$chroma,$middle }
                3 { 0,$middle,$chroma }; 4 { $middle,0,$chroma }; 5 { $chroma,0,$middle }
            }
            $bytes=@(foreach ($channel in $rgb) { [byte][Math]::Round(255*($channel+$value-$chroma)) })
            $color=[Windows.Media.Color]::FromRgb($bytes[0],$bytes[1],$bytes[2])
        } else {
            # Permute a 21-bit index into 2^21 light RGB colors before repeating.
            $code=([long]$index * 68891L) % 2097152
            $color=[Windows.Media.Color]::FromRgb((128+($code -band 127)),(128+(($code -shr 7) -band 127)),(128+(($code -shr 14) -band 127)))
        }
    } while ($attempt -lt 16 -and $u.UsedPlateColors.ContainsKey($color.ToString()))
    $u.UsedPlateColors[$color.ToString()]=$true
    $accent=[Windows.Media.SolidColorBrush]::new($color)
    $tintColor=[Windows.Media.Color]::FromRgb((16+0.34*($color.R-75)),(20+0.34*($color.G-75)),(24+0.34*($color.B-75)))
    $tint=[Windows.Media.SolidColorBrush]::new($tintColor)
    $accent.Freeze(); $tint.Freeze()
    $style=[pscustomobject]@{Accent=$accent;Tint=$tint}
    $u.PlateStyles[$Number]=$style
    return $style
}

function Update-PlateFlags {
    $u=$script:PlateUI
    $c=$u.Controls
    $canvas=$c.PlateFlagCanvas
    $width=$c.SeekBar.ActualWidth
    $firstByPlate=@{}
    if ($u.Opened -and $u.Duration -gt 0 -and $width -ge 16) {
        foreach ($row in $c.EventList.ItemsSource) {
            if ($row.Path -ne $u.Current) { continue }
            if (!$firstByPlate.ContainsKey($row.Number) -or $row.Start -lt $firstByPlate[$row.Number].Start) {
                $firstByPlate[$row.Number]=$row
            }
        }
    }
    $markers=@(if ($u.Opened -and $u.Duration -gt 0 -and $width -ge 16) {
        foreach ($row in $firstByPlate.Values) {
            [pscustomobject]@{At=$row.Start;Row=$row;Suspect=$false}
        }
        if (!$c.SearchBox.Text.Trim()) {
            foreach ($row in $u.CurrentSuspects) {
                [pscustomobject]@{At=[double]$row.Best;Row=$row;Suspect=$true}
            }
        }
    })
    if (!$markers.Count) {
        if ($canvas.Children.Count) { $canvas.Children.Clear() }
        $canvas.Height=0; $c.PlateFlagScroll.Visibility='Collapsed'; $u.FlagStamp=''
        return
    }
    $flags=@($markers | Sort-Object At,Suspect,@{Expression={$_.Row.Number}})
    $leftEnd=7.0; $rightEnd=$width-7.0
    $track=$c.SeekBar.Template.FindName('PART_Track',$c.SeekBar)
    if ($track -and $track.Thumb -and $track.Thumb.ActualWidth -gt 0) {
        $origin=$track.TranslatePoint([Windows.Point]::new(0,0),$c.SeekBar)
        $leftEnd=$origin.X+$track.Thumb.ActualWidth/2
        $rightEnd=$origin.X+$track.ActualWidth-$track.Thumb.ActualWidth/2
    }
    $positions=@(foreach ($mark in $flags) { "$($mark.Suspect)/$($mark.Row.Number)@$($mark.At)/$($mark.Row.Hits)" })
    $stamp="$($u.Current)|$($u.Duration)|$width|$leftEnd|$rightEnd|" + ($positions -join '|')
    if ($u.FlagStamp -eq $stamp) { return }
    $u.FlagStamp=$stamp
    $canvas.Children.Clear()
    $laneEnds=[Collections.Generic.List[double]]::new()
    foreach ($mark in $flags) {
        $row=$mark.Row
        $fraction=[Math]::Max(0.0,[Math]::Min(1.0,$mark.At/$u.Duration))
        $x=[Math]::Min($width-16.0,[Math]::Max(0.0,$leftEnd+($rightEnd-$leftEnd)*$fraction-7.0))
        $lane=0
        while ($lane -lt $laneEnds.Count -and $x -lt $laneEnds[$lane]) { $lane++ }
        if ($lane -eq $laneEnds.Count) { $laneEnds.Add(0.0) }
        $laneEnds[$lane]=$x+18.0
        $flag=[Windows.Controls.Button]::new()
        $flag.Tag=$row
        if ($mark.Suspect) {
            $flag.Style=$u.Window.FindResource('TimelineQuestion')
            $flag.ToolTip=Get-PlateText MarkerSuspect (Format-PlateTime $mark.At -Precise)
        } else {
            $flag.Style=$u.Window.FindResource('TimelineFlag')
            $flag.Foreground=$row.Accent
            $flag.ToolTip=Get-PlateText MarkerFirst $row.Number (Format-PlateTime $row.Start -Precise)
        }
        [Windows.Automation.AutomationProperties]::SetName($flag,$flag.ToolTip)
        [Windows.Controls.Canvas]::SetLeft($flag,$x)
        [Windows.Controls.Canvas]::SetTop($flag,19.0*$lane)
        $null=$canvas.Children.Add($flag)
    }
    $canvas.Height=19.0*$laneEnds.Count
    $c.PlateFlagScroll.Visibility='Visible'
}

function Set-PlateOverlayIndex {
    $u=$script:PlateUI
    $u.OverlayBuckets=@{}
    foreach ($event in $u.ResultsByPath[$u.Current]) {
        if (!$event.Boxes) { continue }
        $samples=[Collections.Generic.List[object]]::new()
        $times=[Collections.Generic.List[double]]::new()
        foreach ($box in $event.Boxes) {
            $t=[double]$box.t
            if ($t -lt 0 -or $box.w -le 0 -or $box.h -le 0) { continue }
            if ($times.Count -and $t -le $times[$times.Count-1]) { continue }
            $samples.Add($box); $times.Add($t)
        }
        if (!$times.Count) { continue }
        $track=[pscustomobject]@{Number=$event.Number;Suspect=($event.Kind -eq 'Suspect');Samples=$samples;Times=$times.ToArray()}
        # An event can last minutes. Only inspect tracks sampled near the playhead.
        $previousBin=-1
        foreach ($t in $times) {
            $first=[int][Math]::Max(0,[Math]::Floor($t-.08))
            $last=[int][Math]::Floor($t+.08)
            for ($bin=$first; $bin -le $last; $bin++) {
                if ($bin -le $previousBin) { continue }
                if (!$u.OverlayBuckets.ContainsKey($bin)) { $u.OverlayBuckets[$bin]=[Collections.Generic.List[object]]::new() }
                $u.OverlayBuckets[$bin].Add($track)
                $previousBin=$bin
            }
        }
    }
}

function Get-PlateBoxAt($Track,[double]$At) {
    $times=$Track.Times
    $index=[Array]::BinarySearch($times,$At)
    if ($index -ge 0) { $a=$Track.Samples[$index] }
    else {
        $index=-bnot $index
        $left=$null; $right=$null
        if ($index -gt 0) { $left=$Track.Samples[$index-1] }
        if ($index -lt $times.Length) { $right=$Track.Samples[$index] }
        if ($left -and $right -and $right.t-$left.t -le .65) {
            $f=($At-$left.t)/($right.t-$left.t)
            return [Windows.Rect]::new(($left.x+$f*($right.x-$left.x)),($left.y+$f*($right.y-$left.y)),($left.w+$f*($right.w-$left.w)),($left.h+$f*($right.h-$left.h)))
        }
        # Hold a lone sampled frame briefly; never extrapolate through an occlusion.
        if ($left -and $At-$left.t -le .08) { $a=$left }
        elseif ($right -and $right.t-$At -le .08) { $a=$right }
        else { return }
    }
    return [Windows.Rect]::new($a.x,$a.y,$a.w,$a.h)
}

function Update-PlateOverlays([switch]$Force) {
    $u=$script:PlateUI
    if (!$u) { return }
    $canvas=$u.Controls.PlateOverlay; $movie=$u.Controls.Movie
    if (!$u.Opened -or !$u.OverlayBuckets.Count -or $movie.NaturalVideoWidth -le 0 -or $movie.NaturalVideoHeight -le 0) {
        if ($canvas.Children.Count) { $canvas.Children.Clear() }
        $u.LastBoxTime=-1.0
        return
    }
    $at=$movie.Position.TotalSeconds
    if (!$Force -and $at -eq $u.LastBoxTime) { return }
    $u.LastBoxTime=$at
    $active=0
    $bin=[int][Math]::Floor($at)
    if ($u.OverlayBuckets.ContainsKey($bin) -and $movie.ActualWidth -gt 0 -and $movie.ActualHeight -gt 0) {
        $scale=[Math]::Min($movie.ActualWidth/$movie.NaturalVideoWidth,$movie.ActualHeight/$movie.NaturalVideoHeight)
        $w=$movie.NaturalVideoWidth*$scale; $h=$movie.NaturalVideoHeight*$scale
        $x=($movie.ActualWidth-$w)/2; $y=($movie.ActualHeight-$h)/2
        $transform=$movie.TransformToVisual($canvas)
        $filter=$u.Controls.SearchBox.Text.Trim().ToUpperInvariant()
        foreach ($track in $u.OverlayBuckets[$bin]) {
            if ($filter -and ($track.Suspect -or !$track.Number.ToUpperInvariant().Contains($filter))) { continue }
            $box=Get-PlateBoxAt $track $at
            if ($null -eq $box) { continue }
            $rect=$transform.TransformBounds([Windows.Rect]::new(($x+$box.X*$w),($y+$box.Y*$h),($box.Width*$w),($box.Height*$h)))
            if ($active -eq $canvas.Children.Count) {
                $shape=[Windows.Shapes.Rectangle]::new()
                $shape.StrokeThickness=2.5
                $shape.SetResourceReference([Windows.UIElement]::EffectProperty,'BoxShadow')
                $null=$canvas.Children.Add($shape)
            } else { $shape=$canvas.Children[$active] }
            if ($track.Suspect) {
                $shape.Stroke=$u.Window.FindResource('SuspectBrush'); $shape.StrokeDashArray=$u.Dashes
            } else {
                $shape.Stroke=(Get-PlateStyle $track.Number).Accent; $shape.StrokeDashArray=$null
            }
            $shape.Tag=$track; $shape.Width=$rect.Width; $shape.Height=$rect.Height
            [Windows.Controls.Canvas]::SetLeft($shape,$rect.X); [Windows.Controls.Canvas]::SetTop($shape,$rect.Y)
            $active++
        }
    }
    if ($canvas.Children.Count -gt $active) { $canvas.Children.RemoveRange($active,($canvas.Children.Count-$active)) }
}

function Invoke-PlateAction([string]$Name, $Argument = $null) {
    $u = $script:PlateUI
    if (!$u -or !$u.Actions.ContainsKey($Name) -or !$u.Actions[$Name]) { return }
    try { $null = & $u.Actions[$Name] $Argument }
    catch { $u.Controls.StatusText.Text = $_.Exception.Message }
}

function Set-PlatePlayerStatus {
    param([string]$Text, [double]$Percent = -1, [bool]$CanCancel = $false)
    $u = $script:PlateUI
    if (!$u) { return }
    $u.Controls.StatusText.Text = $Text
    $u.Controls.StatusText.ToolTip = $Text
    $bar = $u.Controls.JobProgress
    $bar.Visibility = if ($Percent -ge 0) { 'Visible' } else { 'Collapsed' }
    if ($Percent -ge 0) { $bar.Value = [Math]::Min(100.0,$Percent) }
    $u.CanCancel = $CanCancel
    Update-PlateActions
}

function Update-PlateActions {
    $u = $script:PlateUI
    $row = $u.Controls.FileList.SelectedItem
    $status = if ($row) { $row.Status } else { '' }
    $u.Controls.RemoveFile.Visibility = if ($row -and $u.Actions.Remove) { 'Visible' } else { 'Collapsed' }
    $u.Controls.RetryFile.Visibility = if ($status -in 'done','complete','error','failed','cancelled','canceled','missing' -and $u.Actions.Retry) { 'Visible' } else { 'Collapsed' }
    $u.Controls.RetryFile.Content = if ($status -in 'done','complete') { Get-PlateText Rescan } else { Get-PlateText Retry }
    $u.Controls.WeatherFile.Visibility = if ($status -in 'done','complete','cancelled','canceled' -and $u.Actions.WeatherReview) { 'Visible' } else { 'Collapsed' }
    $u.Controls.CancelButton.Visibility = if ($u.CanCancel -and $u.Actions.Cancel -and $status -in 'queued','preparing','analyzing','analysing','running') { 'Visible' } else { 'Collapsed' }
}

function Set-PlatePlayerFiles {
    param([AllowEmptyCollection()][object[]]$Files = @())
    $u = $script:PlateUI
    if (!$u) { return }
    $rows = New-Object Collections.ArrayList
    $map = @{}
    $u.FileInputs = $Files
    $words = @{queued='Queued'; preparing='Preparing'; analyzing='Scanning'; analysing='Scanning'; running='Scanning'; done='Done'; complete='Done'; error='Failed'; failed='Failed'; cancelled='Stopped'; canceled='Stopped'; missing='Missing'; ready='Idle'}
    foreach ($f in $Files) {
        $path = [string](Get-PlateField $f Path '')
        if (!$path -or $map.ContainsKey($path)) { continue }
        $label = [string](Get-PlateField $f Label ([IO.Path]::GetFileName($path)))
        $cam = Get-PlateLocalizedValue ([string](Get-PlateField $f Camera ''))
        $display = if ($cam -and $label -notlike "*$cam*") { "$cam  ·  $label" } else { $label }
        $status = [string](Get-PlateField $f Status 'queued')
        $state = if ($words.ContainsKey($status)) { Get-PlateText $words[$status] } else { $status }
        if ($status -in 'analyzing','analysing','running') {
            $pct = [Math]::Max(0,[Math]::Min(100,[double](Get-PlateField $f Progress 0)))
            $state += ' {0:0}%' -f $pct
        }
        if ($status -in 'complete','done' -and $null -ne (Get-PlateField $f Occurrences)) {
            $state += Get-PlateText FileCountLabel $f.Occurrences
        }
        $msg = [string](Get-PlateField $f Message '')
        $suspectCount = [int](Get-PlateField $f SuspectCount 0)
        if ($suspectCount -gt 0) {
            $msg += [Environment]::NewLine + (Get-PlateText FileSuspects $suspectCount)
        }
        $nightFrames = [int](Get-PlateField $f NightEnhancedFrames 0)
        if ($status -in 'complete','done' -and $nightFrames -gt 0) {
            $msg += [Environment]::NewLine + (Get-PlateText FileNight $nightFrames)
        }
        if ($status -in 'complete','done' -and ((Get-PlateField $f WeatherEnhancedFrames 0) -gt 0 -or (Get-PlateField $f WeatherReview $false))) {
            $msg += [Environment]::NewLine + (Get-PlateText FileWeather $f.WeatherEnhancedFrames)
        }
        $file = [pscustomobject]@{Path=$path; PlayPath=[string](Get-PlateField $f PlayPath $path); Display=$display; StateText=$state; Status=$status; Camera=$cam; Message=$msg; Detail=("$path" + [Environment]::NewLine + "$state $msg").Trim()}
        $null = $rows.Add($file)
        $map[$path]=$file
    }
    $u.Map=$map
    $u.Syncing=$true
    try {
        $u.Controls.FileList.ItemsSource=$rows
        if ($u.Current -and $map.ContainsKey($u.Current)) {
            $u.Controls.FileList.SelectedItem=$map[$u.Current]
        } elseif ($rows.Count) { $u.Controls.FileList.SelectedIndex=0 }
    } finally { $u.Syncing=$false }
    $u.Controls.EmptyFiles.Visibility=if ($rows.Count) {'Collapsed'} else {'Visible'}
    $u.Controls.FileCount.Text=[string]$rows.Count
    $selected = $u.Controls.FileList.SelectedItem
    if ($selected) {
        $playPath = $selected.PlayPath
        if ($selected.Path -ne $u.Current) {
            Open-PlateVideo $selected.Path 0 $false
        } elseif ($playPath -ne $u.MediaPath) {
            $at = if ($u.Opened) { $u.Controls.Movie.Position.TotalSeconds } else { $u.SeekAfter }
            Open-PlateVideo $selected.Path $at $u.DesiredPlay -Force
        } elseif (!$playPath) {
            Set-PlateVideoHint -UseFileState
        }
    } elseif ($u.Current) {
        $u.Controls.Movie.Close(); $u.Current=''; $u.MediaPath=''; $u.Opened=$false
        $u.DesiredPlay=$false; $u.Controls.NowPlaying.Text=''
        $u.Controls.PlayButton.IsEnabled=$false; $u.Controls.SeekBar.IsEnabled=$false; $u.Controls.RotateButton.IsEnabled=$false
        $u.Controls.TimeDisplay.Text='00:00 / 00:00'
        Update-PlateCurrentResults
        Set-PlateVideoHint Drop DropFolder
    }
    Update-PlateActions
    Update-PlateResultEmpty
}

function Set-PlatePlayerResults {
    param([AllowEmptyCollection()][object[]]$Results = @())
    $u=$script:PlateUI
    if (!$u) { return }
    $u.ResultsByPath=@{}
    foreach ($row in $Results) {
        if (!$row -or !$row.Path) { continue }
        if (!$u.ResultsByPath.ContainsKey($row.Path)) { $u.ResultsByPath[$row.Path]=[Collections.Generic.List[object]]::new() }
        $u.ResultsByPath[$row.Path].Add($row)
    }
    Update-PlateCurrentResults
}

function Update-PlateCurrentResults {
    $u=$script:PlateUI
    if ($u.Samples) { $u.Samples.IsOpen=$false }
    Set-PlateOverlayIndex
    Update-PlateEvents
}

function Update-PlateResultEmpty {
    $u=$script:PlateUI; $c=$u.Controls
    if ($c.EventList.Items.Count) { $c.EmptyEvents.Visibility='Collapsed'; return }
    $c.EmptyEvents.Visibility='Visible'
    $file=$u.Map[$u.Current]
    if (!$file) { $c.NoEventsTitle.Text=Get-PlateText NoInputTitle; $c.NoEventsBody.Text=Get-PlateText NoInputBody }
    elseif ($c.SearchBox.Text.Trim()) { $c.NoEventsTitle.Text=Get-PlateText NoMatchTitle; $c.NoEventsBody.Text=Get-PlateText NoMatchBody }
    elseif ($u.CurrentSuspects.Count) { $c.NoEventsTitle.Text=Get-PlateText SuspectTitle; $c.NoEventsBody.Text=Get-PlateText SuspectBody }
    elseif ($file.Status -in 'queued','preparing','analyzing','analysing','running') { $c.NoEventsTitle.Text=Get-PlateText AnalyzingTitle; $c.NoEventsBody.Text=Get-PlateText AnalyzingBody }
    elseif ($file.Status -in 'error','failed','cancelled','canceled','missing') { $c.NoEventsTitle.Text=Get-PlateText IncompleteTitle; $c.NoEventsBody.Text=Get-PlateText IncompleteBody }
    else { $c.NoEventsTitle.Text=Get-PlateText NoneTitle; $c.NoEventsBody.Text=Get-PlateText NoneBody }
}

function Update-PlateEvents {
    $u=$script:PlateUI
    $filter=$u.Controls.SearchBox.Text.Trim().ToUpperInvariant()
    $u.Controls.SearchHint.Visibility=if ($filter) {'Collapsed'} else {'Visible'}
    $groups=@{}
    $u.CurrentSuspects=[Collections.Generic.List[object]]::new()
    foreach ($e in $u.ResultsByPath[$u.Current]) {
        if ($e.Kind -eq 'Suspect') { $u.CurrentSuspects.Add($e); continue }
        $plate=[string](Get-PlateField $e Number '')
        if (!$plate) {continue}
        if (!$groups.ContainsKey($plate)) { $groups[$plate]=New-Object Collections.ArrayList }
        $null=$groups[$plate].Add($e)
    }
    $rows=New-Object Collections.ArrayList
    $visibleGroups=0
    foreach ($plate in ($groups.Keys | Sort-Object)) {
        $style=Get-PlateStyle $plate
        if ($filter -and !$plate.ToUpperInvariant().Contains($filter)) {continue}
        $visibleGroups++
        $first=$true; $events=$groups[$plate]
        foreach ($e in ($events | Sort-Object @{Expression={[string](Get-PlateField $_ Path '')}},@{Expression={[double](Get-PlateField $_ Start 0)}})) {
            $p=[string](Get-PlateField $e Path '')
            $begin=[double](Get-PlateField $e Start 0)
            $end=[double](Get-PlateField $e End $begin)
            $hits=[int](Get-PlateField $e Hits 0)
            $list=@(Get-PlateField $e Times | Where-Object { $null -ne $_ })
            $desc=@(foreach ($key in 'Color','Brand','Model') {
                $v=[string](Get-PlateField $e $key '')
                if ($v -and $v -notmatch '^(unknown|n/?a|未知|未识别|未确认|不确定)$') {
                    if ($key -eq 'Color') { Get-PlateLocalizedValue $v } else { $v }
                }
            })
            $vehicle=$desc -join ' · '
            $src=if ($p -and $u.Map.ContainsKey($p)) {$u.Map[$p].Display} else {[IO.Path]::GetFileName($p)}
            $range=(Format-PlateTime $begin -Precise)+' – '+(Format-PlateTime $end -Precise)
            $evText=if ($hits -gt 1) { Get-PlateText Evidence $hits } else { Get-PlateText Unverified }
            $vehicleTip=if ($vehicle) {$vehicle} else { Get-PlateText NoCarInfo }
            $minClear=[int](Get-PlateField $e MinClearFrames 0)
            if ($minClear) { $vehicleTip=(Get-PlateText MinEvidence $minClear) + [Environment]::NewLine + $vehicleTip }
            $row=[pscustomobject]@{Number=$plate;Accent=$style.Accent;Tint=$style.Tint;Path=$p;Start=$begin;End=$end;Times=$list;Source=$src;Range=$range;Evidence=$evText;CountLabel=(Get-PlateText SightingCount $events.Count);HeadingVisibility=$(if ($first){'Visible'}else{'Collapsed'});Vehicle=$vehicle;VehicleVisibility=$(if ($vehicle){'Visible'}else{'Collapsed'});SamplesLabel=(Get-PlateText ReviewFrames $list.Count);SamplesVisibility=$(if ($list.Count){'Visible'}else{'Collapsed'});Tip=("$p"+[Environment]::NewLine+"$range · $evText"+[Environment]::NewLine+"$vehicleTip");Accessible=(Get-PlateText AccessibleSighting $plate $range $src)}
            $null=$rows.Add($row); $first=$false
        }
    }
    $u.Controls.EventList.ItemsSource=$rows
    $u.Controls.PlateCount.Text=Get-PlateText PlateTotals $visibleGroups $rows.Count
    Update-PlateFlags
    Update-PlateOverlays -Force
    Update-PlateResultEmpty
}

function Set-PlateVideoHint($Title, $Description, [switch]$Retry, [switch]$UseFileState, [switch]$UseFileName, [switch]$SystemDetail) {
    $u=$script:PlateUI
    $u.Hint=@{Title=$Title;Description=$Description;UseFileState=$UseFileState.IsPresent;UseFileName=$UseFileName.IsPresent;SystemDetail=$SystemDetail.IsPresent}
    Update-PlateVideoHint
    $u.Controls.VideoPlaceholder.Visibility='Visible'
    $u.Controls.PlaybackRetry.Visibility=if($Retry){'Visible'}else{'Collapsed'}
}

function Update-PlateVideoHint {
    $u=$script:PlateUI
    $hint=$u.Hint
    if (!$hint) { return }
    $row=$u.Map[$u.Current]
    if ($hint.UseFileState -and $row) {
        $u.Controls.VideoHintTitle.Text=$row.StateText
        $u.Controls.VideoHintBody.Text=$row.Message
    } else {
        $u.Controls.VideoHintTitle.Text=Get-PlateText $hint.Title
        $u.Controls.VideoHintBody.Text=if ($hint.UseFileName) { $row.Display } elseif ($hint.SystemDetail) { $hint.Description } else { Get-PlateText $hint.Description }
    }
}

function Set-PlatePosition([double]$At) {
    $u=$script:PlateUI
    $u.SeekAfter=[Math]::Max(0.0,$At)
    if (!$u.Opened) { return }
    $boundary=[Math]::Min($u.SeekAfter,$u.Duration)
    $u.Controls.Movie.Position=[TimeSpan]::FromSeconds($boundary)
    $u.Controls.SeekBar.Value=$boundary
    Update-PlateClock
}

function Open-PlateVideo([string]$Path,[double]$At=0,[bool]$Play=$false,[switch]$Force) {
    $u=$script:PlateUI
    if (!$Path -or !$u.Map.ContainsKey($Path)) {return}
    $row=$u.Map[$Path]
    $source=$row.PlayPath
    $u.Syncing=$true
    try { $u.Controls.FileList.SelectedItem=$row } finally {$u.Syncing=$false}
    Update-PlateActions
    $u.DesiredPlay=$Play
    if ($u.Current -eq $Path -and $u.MediaPath -eq $source -and !$Force) {
        if ($u.Opened) { if ($Play) {$u.Controls.Movie.Play()} else {$u.Controls.Movie.Pause()} }
        Set-PlatePosition $At
        Update-PlateClock
        return
    }
    $u.Controls.Movie.Close()
    $angle=if ($u.ManualAngles.ContainsKey($Path)) { $u.ManualAngles[$Path] } else { 0 }
    $u.Controls.Movie.LayoutTransform=[Windows.Media.RotateTransform]::new($angle)
    $u.Current=$Path; $u.MediaPath=$source; $u.SeekAfter=$At; $u.Opened=$false; $u.Duration=0
    Update-PlateCurrentResults
    $u.Controls.PlayButton.IsEnabled=$false; $u.Controls.SeekBar.IsEnabled=$false; $u.Controls.SeekBar.Value=0; $u.Controls.RotateButton.IsEnabled=$false
    $u.Controls.PlayButton.Content=Get-PlateText Play; $u.Controls.TimeDisplay.Text='00:00 / 00:00'
    $u.Controls.NowPlaying.Text=$row.Display; $u.Controls.NowPlaying.ToolTip=$Path
    Set-PlateVideoHint Opening -UseFileName
    if (!$source) { Set-PlateVideoHint -UseFileState; return }
    try {
        $u.Controls.Movie.Source=[Uri]::new([IO.Path]::GetFullPath($source))
        $u.Controls.Movie.Pause()
    } catch { Set-PlateVideoHint Unavailable $_.Exception.Message -SystemDetail -Retry; Invoke-PlateAction MediaFailed $Path }
}

function Toggle-PlatePlay {
    $u=$script:PlateUI
    if (!$u.Opened) {return}
    $u.DesiredPlay=!$u.DesiredPlay
    if ($u.DesiredPlay) {
        $at=$u.Controls.Movie.Position.TotalSeconds
        if ($u.Duration -gt 0 -and $at -ge ($u.Duration-0.035)) { $at=0.0 }
        $u.Controls.Movie.Play()
        Set-PlatePosition $at
    } else {$u.Controls.Movie.Pause()}
    Update-PlateClock
}

function Update-PlateClock {
    $u=$script:PlateUI
    if (!$u.Opened) {return}
    $at=if($u.Seeking){$u.Controls.SeekBar.Value}else{$u.Controls.Movie.Position.TotalSeconds}
    if (!$u.Seeking) {$u.Controls.SeekBar.Value=[Math]::Min($u.Duration,[Math]::Max(0.0,$at))}
    $u.Controls.TimeDisplay.Text=(Format-PlateTime $at)+' / '+(Format-PlateTime $u.Duration)
    $u.Controls.PlayButton.Content=if($u.DesiredPlay){ Get-PlateText Pause }else{ Get-PlateText Play }
    Update-PlateOverlays
}

function Show-PlateSamples($EventRow,$Anchor) {
    $u=$script:PlateUI
    if (!$EventRow -or !$EventRow.Times.Count) {return}
    if ($u.Samples) {$u.Samples.IsOpen=$false}
    $pop=New-Object Windows.Controls.Primitives.Popup
    $pop.PlacementTarget=$Anchor; $pop.Placement='Bottom'; $pop.StaysOpen=$false
    $pop.AllowsTransparency=$true
    $border=New-Object Windows.Controls.Border
    $border.Background=[Windows.Media.BrushConverter]::new().ConvertFromString('#26343D')
    $border.Padding=[Windows.Thickness]::new(8); $border.CornerRadius=[Windows.CornerRadius]::new(5)
    $box=New-Object Windows.Controls.ListBox
    $box.Width=195; $box.MaxHeight=248; $box.Focusable=$true; $box.DisplayMemberPath='Time'
    $box.SetResourceReference([Windows.FrameworkElement]::StyleProperty,[Windows.Controls.ListBox])
    $box.Foreground=[Windows.Media.Brushes]::White; $box.Background=$border.Background
    $box.Tag=$EventRow
    $choices=@(foreach($s in $EventRow.Times) {[pscustomobject]@{Seconds=[double]$s;Time=(Format-PlateTime ([double]$s) -Precise)}})
    $box.ItemsSource=$choices
    $box.Add_SelectionChanged({
        param($sender,$eventArgs)
        if ($sender.SelectedItem) {
            $s=$sender.SelectedItem.Seconds; $path=$sender.Tag.Path
            $script:PlateUI.Samples.IsOpen=$false
            Open-PlateVideo $path $s $false
        }
    })
    $border.Child=$box; $pop.Child=$border; $u.Samples=$pop; $pop.IsOpen=$true
}

function Select-PlateInput([switch]$Folder) {
    $u=$script:PlateUI
    if ($Folder) {
        $dlg=New-Object Windows.Forms.FolderBrowserDialog
        try {
            $dlg.Description=Get-PlateText PickFolder
            $dlg.ShowNewFolderButton=$false
            if ($dlg.ShowDialog() -eq [Windows.Forms.DialogResult]::OK) { Invoke-PlateAction Import ([string[]]@($dlg.SelectedPath)) }
        } finally { $dlg.Dispose() }
    } else {
        $dlg=New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Title=Get-PlateText PickVideo; $dlg.Multiselect=$true
        $dlg.Filter=(Get-PlateText VideoFiles)+'|*.mp4;*.m4v;*.mov;*.mkv;*.avi;*.wmv;*.webm;*.mpg;*.mpeg;*.ts;*.mts;*.m2ts;*.3gp;*.3g2;*.asf;*.flv;*.vob|'+(Get-PlateText AllFiles)+'|*.*'
        if ($dlg.ShowDialog($u.Window)) { Invoke-PlateAction Import ([string[]]$dlg.FileNames) }
    }
}

function Set-PlatePlayerLanguage {
    param([ValidateSet('zh-CN','en-US')][string]$Language, [switch]$Initial)
    $u=$script:PlateUI
    if (!$u -or (!$Initial -and $Language -eq $u.Language)) { return }
    $u.Language=$Language
    $script:PlateStringIndex=if ($Language -eq 'en-US') { 1 } else { 0 }
    $u.Window.Language=[Windows.Markup.XmlLanguage]::GetLanguage($Language)
    foreach ($key in $script:PlatePlayerStrings.Keys) {
        $u.Window.Resources["Text.$key"]=$script:PlatePlayerStrings[$key][$script:PlateStringIndex]
    }
    $u.Controls.LanguagePicker.SelectedIndex=$script:PlateStringIndex
    if ($Initial) { return }
    $u.FlagStamp=''
    # Rebuild just the presentation. The media source and worker queue stay active.
    Set-PlatePlayerFiles -Files $u.FileInputs
    if ($u.Map.ContainsKey($u.Current)) { $u.Controls.NowPlaying.Text=$u.Map[$u.Current].Display }
    Update-PlateVideoHint
    if ($u.Opened) { Update-PlateClock } else { $u.Controls.PlayButton.Content=Get-PlateText Play }
    Update-PlateCurrentResults
    Invoke-PlateAction LanguageChanged $Language
    Invoke-PlateAction Tick
}

function Show-PlatePlayer {
    param([scriptblock]$OnImport,[scriptblock]$OnTick,[scriptblock]$OnClose,[scriptblock]$OnCancel,
          [scriptblock]$OnRetry,[scriptblock]$OnMediaFailed,[scriptblock]$OnRemove,[scriptblock]$OnWeatherReview,
          [ValidateSet('zh-CN','en-US')][string]$Language='zh-CN',[scriptblock]$OnLanguageChanged)
    Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Windows.Forms
    $reader=[System.Xml.XmlNodeReader]::new([xml]([IO.File]::ReadAllText($script:PlatePlayerXaml)))
    try {$window=[Windows.Markup.XamlReader]::Load($reader)} finally {$reader.Close()}
    $iconFile=Join-Path $PSScriptRoot 'FrameTrace.ico'
    if ([IO.File]::Exists($iconFile)) { $window.Icon=[Windows.Media.Imaging.BitmapFrame]::Create([Uri]::new($iconFile)) }
    $area=[Windows.SystemParameters]::WorkArea
    $window.MinWidth=[Math]::Min(780.0,$area.Width)
    $window.MinHeight=[Math]::Min(550.0,$area.Height)
    $window.Width=[Math]::Min(1190.0,$area.Width)
    $window.Height=[Math]::Min(775.0,$area.Height)
    $controls=@{}
    foreach($name in ('LanguagePicker FolderButton OpenButton NowPlaying Movie VideoSurface PlateOverlay VideoPlaceholder VideoHintTitle VideoHintBody PlaybackRetry PlayButton RotateButton SeekBar PlateFlagCanvas PlateFlagScroll TimeDisplay FileCount RetryFile WeatherFile RemoveFile CancelButton FileList EmptyFiles PlateCount SearchHint SearchBox EventList EmptyEvents NoEventsTitle NoEventsBody StatusText JobProgress' -split ' ')) {
        $controls[$name]=$window.FindName($name)
    }
    $actions=@{Import=$OnImport;Tick=$OnTick;Close=$OnClose;Cancel=$OnCancel;Retry=$OnRetry;WeatherReview=$OnWeatherReview;MediaFailed=$OnMediaFailed;Remove=$OnRemove;LanguageChanged=$OnLanguageChanged}
    $script:PlateUI=@{Window=$window;Controls=$controls;Actions=$actions;Map=@{};ManualAngles=@{};ResultsByPath=@{};OverlayBuckets=@{};Current='';MediaPath='';Opened=$false;Duration=0.0;SeekAfter=0.0;DesiredPlay=$false;Seeking=$false;Syncing=$false;CanCancel=$false;FileInputs=@();Samples=$null;LastFailed='';Closed=$false}
    $script:PlateUI.Dashes=[Windows.Media.DoubleCollection]::new([double[]]@(2,1.5))
    $script:PlateUI.Dashes.Freeze()
    $script:PlateUI.PlateStyles=@{}; $script:PlateUI.UsedPlateColors=@{}
    $script:PlateUI.NextPlateColor=0; $script:PlateUI.FlagStamp=''
    Set-PlatePlayerLanguage $Language -Initial
    $controls.LanguagePicker.Add_SelectionChanged({
        param($sender,$eventArgs)
        if ($sender.SelectedItem) { Set-PlatePlayerLanguage ([string]$sender.SelectedItem.Tag) }
    })
    $controls.SeekBar.Add_SizeChanged({Update-PlateFlags})
    $controls.Movie.Add_SizeChanged({Update-PlateOverlays -Force})
    $controls.PlateOverlay.Add_SizeChanged({Update-PlateOverlays -Force})
    $controls.PlateFlagCanvas.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent,[Windows.RoutedEventHandler]{
        param($sender,$ev)
        $flag=$ev.OriginalSource
        if ($flag -is [Windows.Controls.Button] -and $flag.Tag) {
            $at=if ($flag.Tag.Kind -eq 'Suspect') { $flag.Tag.Best } else { $flag.Tag.Start }
            Open-PlateVideo $flag.Tag.Path $at $false
            $ev.Handled=$true
        }
    })
    $controls.OpenButton.Add_Click({Select-PlateInput})
    $controls.FolderButton.Add_Click({Select-PlateInput -Folder})
    $controls.PlayButton.Add_Click({Toggle-PlatePlay})
    $controls.RotateButton.Add_Click({
        $u=$script:PlateUI
        if ($u.Opened -and $u.Current) {
            $angle=([int]$u.ManualAngles[$u.Current]+90) % 360
            $u.ManualAngles[$u.Current]=$angle
            $u.Controls.Movie.LayoutTransform=[Windows.Media.RotateTransform]::new($angle)
            $u.Controls.VideoSurface.UpdateLayout()
            Update-PlateOverlays -Force
        }
    })
    $controls.VideoSurface.Add_MouseLeftButtonDown({param($sender,$ev) if ($script:PlateUI.Opened) {Toggle-PlatePlay}})
    $controls.PlaybackRetry.Add_Click({
        $u=$script:PlateUI; $u.LastFailed=''
        Open-PlateVideo $u.Current $u.SeekAfter $u.DesiredPlay -Force
    })
    $controls.RemoveFile.Add_Click({$f=$script:PlateUI.Controls.FileList.SelectedItem;if($f){Invoke-PlateAction Remove $f.Path}})
    $controls.FileList.Add_PreviewKeyDown({
        param($sender,$ev)
        if($ev.Key -eq 'Delete' -and $sender.SelectedItem -and $script:PlateUI.Actions.Remove){
            Invoke-PlateAction Remove $sender.SelectedItem.Path
            $ev.Handled=$true
        }
    })
    $controls.RetryFile.Add_Click({$f=$script:PlateUI.Controls.FileList.SelectedItem;if($f){Invoke-PlateAction Retry $f.Path}})
    $controls.WeatherFile.Add_Click({$f=$script:PlateUI.Controls.FileList.SelectedItem;if($f){Invoke-PlateAction WeatherReview $f.Path}})
    $controls.CancelButton.Add_Click({$f=$script:PlateUI.Controls.FileList.SelectedItem;if($f){Invoke-PlateAction Cancel $f.Path}})
    $controls.FileList.Add_SelectionChanged({
        $u=$script:PlateUI
        if ($u.Syncing) {return}
        $sel=$u.Controls.FileList.SelectedItem
        if($sel){ Open-PlateVideo $sel.Path 0 $false }
    })
    $controls.SearchBox.Add_TextChanged({Update-PlateEvents})
    $controls.EventList.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent,[Windows.RoutedEventHandler]{
        param($sender,$ev)
        $button=$ev.OriginalSource
        if ($button -isnot [Windows.Controls.Button] -or !$button.Tag) {return}
        if ($button.Uid -eq 'review-times') { Show-PlateSamples $button.Tag $button }
        else { Open-PlateVideo $button.Tag.Path $button.Tag.Start $false }
        $ev.Handled=$true
    })
    $controls.Movie.Add_MediaOpened({
        $u=$script:PlateUI
        if ($u.Closed -or !$u.Controls.Movie.Source -or $u.Controls.Movie.Source.LocalPath -ne $u.MediaPath) {return}
        $natural=$u.Controls.Movie.NaturalDuration
        $u.Duration=if($natural.HasTimeSpan){$natural.TimeSpan.TotalSeconds}else{0.0}
        $u.Opened=$true; $u.LastFailed=''
        $u.Controls.VideoPlaceholder.Visibility='Collapsed'
        $u.Controls.PlayButton.IsEnabled=$true; $u.Controls.SeekBar.IsEnabled=$u.Duration -gt 0; $u.Controls.RotateButton.IsEnabled=$true
        $u.Controls.SeekBar.Maximum=[Math]::Max(0.001,$u.Duration)
        Update-PlateFlags
        if($u.DesiredPlay){$u.Controls.Movie.Play()}else{$u.Controls.Movie.Pause()}
        Set-PlatePosition $u.SeekAfter
    })
    $controls.Movie.Add_MediaEnded({
        $u=$script:PlateUI
        if ($u.Opened) {$u.DesiredPlay=$false; $u.Controls.Movie.Pause(); Update-PlateClock}
    })
    $controls.Movie.Add_MediaFailed({
        param($sender,$ev)
        $u=$script:PlateUI
        if ($u.Closed -or !$u.Current -or !$sender.Source -or $sender.Source.LocalPath -ne $u.MediaPath) {return}
        $u.Opened=$false; $u.Controls.PlayButton.IsEnabled=$false; $u.Controls.SeekBar.IsEnabled=$false; $u.Controls.RotateButton.IsEnabled=$false
        Update-PlateFlags
        Set-PlateVideoHint PreviewError ProxyHint -Retry
        Update-PlateOverlays
        $u.Controls.VideoHintBody.ToolTip=$ev.ErrorException.Message
        $stamp=$u.Current+'|'+$u.MediaPath
        if ($u.LastFailed -ne $stamp) {$u.LastFailed=$stamp; Invoke-PlateAction MediaFailed $u.Current}
    })
    $controls.SeekBar.Add_PreviewMouseLeftButtonDown({$script:PlateUI.Seeking=$true})
    $controls.SeekBar.AddHandler([Windows.UIElement]::PreviewMouseLeftButtonUpEvent,[Windows.Input.MouseButtonEventHandler]{
        if ($script:PlateUI.Seeking) {
            $v=$script:PlateUI.Controls.SeekBar.Value; $script:PlateUI.Seeking=$false; Set-PlatePosition $v
        }
    },$true)
    $controls.SeekBar.Add_LostMouseCapture({
        if($script:PlateUI.Seeking -and [Windows.Input.Mouse]::LeftButton -eq 'Released') {
            $v=$script:PlateUI.Controls.SeekBar.Value; $script:PlateUI.Seeking=$false; Set-PlatePosition $v
        }
    })
    $controls.SeekBar.Add_PreviewKeyDown({
        param($sender,$ev)
        if ($ev.Key -in 'Left','Right','Home','End') {
            $at=switch($ev.Key){Left {$sender.Value-1};Right {$sender.Value+1};Home {0};End {$script:PlateUI.Duration}}
            Set-PlatePosition $at; $ev.Handled=$true
        }
    })
    $window.Add_PreviewKeyDown({
        param($sender,$ev)
        $mods=[Windows.Input.Keyboard]::Modifiers
        if ($ev.Key -eq 'O' -and ($mods -band [Windows.Input.ModifierKeys]::Control)) {Select-PlateInput; $ev.Handled=$true;return}
        if ($ev.OriginalSource -is [Windows.Controls.TextBox] -or $script:PlateUI.Controls.LanguagePicker.IsKeyboardFocusWithin) {return}
        if ($ev.Key -eq 'Space' -and $ev.OriginalSource -isnot [Windows.Controls.Button]) {Toggle-PlatePlay; $ev.Handled=$true}
        elseif ($ev.Key -in 'Left','Right' -and $ev.OriginalSource -isnot [Windows.Controls.Slider] -and $script:PlateUI.Opened) {
            $delta=if ($ev.Key -eq 'Left') {-5} else {5}
            Set-PlatePosition ($script:PlateUI.Controls.Movie.Position.TotalSeconds+$delta); $ev.Handled=$true
        }
    })
    $window.Add_PreviewDragOver({param($sender,$ev)
        if ($ev.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) {$ev.Effects='Copy'}else{$ev.Effects='None'}
        $ev.Handled=$true
    })
    $window.Add_Drop({param($sender,$ev)
        if ($ev.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) {Invoke-PlateAction Import ([string[]]$ev.Data.GetData([Windows.DataFormats]::FileDrop));$ev.Handled=$true}
    })
    $timer=New-Object Windows.Threading.DispatcherTimer
    $timer.Interval=[TimeSpan]::FromMilliseconds(300)
    $timer.Add_Tick({ if(!$script:PlateUI.Closed){Update-PlateClock;Invoke-PlateAction Tick} })
    $overlayTimer=New-Object Windows.Threading.DispatcherTimer
    $overlayTimer.Interval=[TimeSpan]::FromMilliseconds(50)
    $overlayTimer.Add_Tick({ if (!$script:PlateUI.Closed -and $script:PlateUI.DesiredPlay) { Update-PlateOverlays } })
    $window.Add_ContentRendered({Invoke-PlateAction Tick})
    $window.Add_Closed({
        $u=$script:PlateUI
        $u.Closed=$true
        if($u.Samples){$u.Samples.IsOpen=$false}
        $u.Controls.Movie.Close()
        Invoke-PlateAction Close
    })
    Update-PlateEvents
    $timer.Start(); $overlayTimer.Start()
    try {$null=$window.ShowDialog()} finally { $timer.Stop(); $overlayTimer.Stop(); $script:PlateUI=$null }
}
