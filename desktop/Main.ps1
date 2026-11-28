param([string]$ImportManifest,[string]$DataDirectory = (Join-Path $env:LOCALAPPDATA 'FrameTrace'))
$ErrorActionPreference='Stop'
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $PSScriptRoot 'Controller.ps1')
. (Join-Path $PSScriptRoot 'Player.ps1')
$hasher=[Security.Cryptography.SHA256]::Create()
try { $mutexKey=[BitConverter]::ToString($hasher.ComputeHash([Text.Encoding]::Unicode.GetBytes([IO.Path]::GetFullPath($DataDirectory).ToUpperInvariant()))).Replace('-','') }
finally { $hasher.Dispose() }
$lock=[Threading.Mutex]::new($false,"Local\FrameTrace_$mutexKey")
$owned=$false
try {
    try { $owned=$lock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $owned=$true }
    if (!$owned) {
        $script:deskLanguage=Read-DeskLanguage $DataDirectory
        [Windows.MessageBox]::Show((Get-DeskText (New-DeskText AlreadyOpen)),(Get-DeskText (New-DeskText Title))) | Out-Null
        return
    }
    Initialize-Desk $DataDirectory
    if ($ImportManifest -and [IO.File]::Exists($ImportManifest)) {
        $inputs=@(Get-Content -Raw -Encoding UTF8 -LiteralPath $ImportManifest | ConvertFrom-Json)
        Import-DeskPaths $inputs
    }
    Show-PlatePlayer -Language $script:deskLanguage -OnLanguageChanged { param($Language) Set-DeskLanguage $Language } -OnImport { param([string[]]$Paths) Import-DeskPaths $Paths } -OnTick {
        Update-DeskPlayer
    } -OnMediaFailed { param($Path) Request-DeskProxy $Path } -OnCancel {
        param($Path) Stop-DeskFile $Path
    } -OnRetry { param($Path) Retry-DeskFile $Path } -OnWeatherReview { param($Path) Retry-DeskFile $Path -WeatherReview } -OnRemove {
        param($Path) Remove-DeskFile $Path
    } -OnClose { Close-DeskJobs }
} catch {
    [IO.Directory]::CreateDirectory($DataDirectory) | Out-Null
    $log=Join-Path $DataDirectory 'launch-error.txt'
    [IO.File]::WriteAllText($log,([string]$_ + [Environment]::NewLine + $_.ScriptStackTrace))
    $text=New-DeskText StartupError @([Environment]::NewLine,$_.Exception.Message,$log)
    [Windows.MessageBox]::Show((Get-DeskText $text),(Get-DeskText (New-DeskText Title))) | Out-Null
    exit 1
} finally {
    if ($owned) { if ($script:deskSession) { Close-DeskJobs }; $lock.ReleaseMutex() }
    $lock.Dispose()
}
