#Requires -Version 7.4
param([string]$Serial, [string]$GradleInit, [switch]$SkipDevice, [switch]$Offline)
. "$PSScriptRoot/common.ps1"
Push-Location $DailyRoot
try {
    $pubArgs = @('pub','get')
    if ($Offline) { $pubArgs += '--offline' }
    Invoke-DailyFlutter $pubArgs
    Invoke-DailyFlutter @('analyze','--no-pub')
    Invoke-DailyFlutter @('test','--no-pub','--reporter','expanded')
    if (!$SkipDevice) {
        $device = Get-DailyDevice $Serial
        Build-DailyApk -Automation -GradleInit $GradleInit -Offline:$Offline
        $apk = Join-Path $DailyRoot 'build\device-test\automation-debug.apk'
        try {
            Invoke-DailyFlutter @('drive','--no-pub','-d',$device,'--driver=test_driver/integration_test.dart',
                '--target=integration_test/app_test.dart',"--use-application-binary=$apk")
        } catch {
            & "$PSScriptRoot/device.ps1" Crash -Serial $device -Automation
            try { & "$PSScriptRoot/device.ps1" Logs -Serial $device -Automation } catch { Write-Warning $_ }
            throw
        }
    }
} finally { Pop-Location }
