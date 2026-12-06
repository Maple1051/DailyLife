#Requires -Version 7.4
param([string]$Serial, [string]$GradleInit, [switch]$Offline)
. "$PSScriptRoot/common.ps1"
$device = Get-DailyDevice $Serial
Push-Location $DailyRoot
try {
    $pubArgs = @('pub','get')
    if ($Offline) { $pubArgs += '--offline' }
    Invoke-DailyFlutter $pubArgs
} finally { Pop-Location }
Build-DailyApk -GradleInit $GradleInit -Offline:$Offline
Invoke-DailyAdb $device @('install','-r',(Join-Path $DailyRoot 'build\device-test\app-debug.apk'))
Invoke-DailyAdb $device @('shell','am','start','-W','-n',"$DailyPackage/$DailyActivity")
