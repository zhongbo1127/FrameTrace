[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$VideoPath,
    [Parameter(Mandatory=$true)][string]$ResultPath,
    [Parameter(Mandatory=$true)][string]$ProgressPath,
    [string]$CancelPath,
    [ValidateRange(0.08,2.0)][double]$StepSeconds=0.30,
    [switch]$WeatherReview
)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'DeskStrings.ps1')
$runtime=Join-Path $PSScriptRoot 'plate-runtime\python.exe'
$worker=Join-Path $PSScriptRoot 'plate-model\recognize.py'
try {
    if (![IO.File]::Exists($runtime) -or ![IO.File]::Exists($worker)) { throw (New-DeskWorkerError ModelsMissing) }
    $media=[IO.Path]::GetFullPath($VideoPath)
    $result=[IO.Path]::GetFullPath($ResultPath)
    $progress=[IO.Path]::GetFullPath($ProgressPath)
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($result))
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($progress))
    if (-not $CancelPath) { $CancelPath=$result+'.cancel' }
    $cancel=[IO.Path]::GetFullPath($CancelPath)
    $interval=$StepSeconds.ToString([Globalization.CultureInfo]::InvariantCulture)
    $previousWrite=[IO.File]::GetLastWriteTimeUtc($result)
    $mode=if ($WeatherReview) { 'weather' } else { 'auto' }
    & $runtime -I -B $worker $media $result $progress $cancel $interval $mode
    $workerExit=$LASTEXITCODE
    if ($workerExit -ne 0 -and (![IO.File]::Exists($result) -or [IO.File]::GetLastWriteTimeUtc($result) -eq $previousWrite)) {
        throw (New-DeskWorkerError RuntimeFailed $workerExit)
    }
    exit $workerExit
} catch {
    $text=Get-DeskExceptionText $_.Exception
    $errorResult=@{status='error';errorCode='processing';message=$text.Zh;messageEn=$text.En;duration=0;plates=@()}
    [IO.File]::WriteAllText([IO.Path]::GetFullPath($ResultPath),($errorResult | ConvertTo-Json -Depth 4),[Text.UTF8Encoding]::new($false))
    exit 1
}

