$ErrorActionPreference = 'Stop'
$DailyRoot = Split-Path $PSScriptRoot -Parent
$DailySdk = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { 'D:\android\SDK' }
$DailyAdb = Join-Path $DailySdk 'platform-tools\adb.exe'
$DailyPackage = 'com.dailylife.daily_life'
$DailyActivity = "$DailyPackage.MainActivity"

function Invoke-DailyNative([string]$Executable, [string[]]$Arguments) {
    & $Executable @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Executable exited with code $LASTEXITCODE" }
}

function Get-DailyDevice([string]$Serial) {
    $inventory = Invoke-DailyNative $DailyAdb @('devices', '-l')
    $online = @($inventory | Where-Object { $_ -match '^\S+\s+device\s' } |
        ForEach-Object { ($_ -split '\s+')[0] })
    if ($Serial) {
        if ($Serial -notin $online) { throw 'Specified device is unavailable or not USB-authorized.' }
        return $Serial
    }
    if ($online.Count -ne 1) { throw 'Connect and authorize exactly one device, or provide -Serial.' }
    return $online[0]
}

function Invoke-DailyAdb([string]$Device, [string[]]$Arguments) {
    Invoke-DailyNative $DailyAdb (@('-s', $Device) + $Arguments)
}

function Invoke-DailyFlutter([string[]]$Arguments) {
    $env:ANDROID_HOME = $DailySdk
    if ($env:DAILYLIFE_FLUTTER_ROOT) {
        $env:FLUTTER_ROOT = $env:DAILYLIFE_FLUTTER_ROOT
        Invoke-DailyNative (Join-Path $env:FLUTTER_ROOT 'bin\cache\dart-sdk\bin\dart.exe') (
            @( (Join-Path $env:FLUTTER_ROOT 'bin\cache\flutter_tools.snapshot') ) + $Arguments
        )
    } else {
        Invoke-DailyNative 'flutter' $Arguments
    }
}

function Assert-DailyForeground([string]$Device, [string]$Package) {
    $top = Invoke-DailyAdb $Device @('shell', 'dumpsys', 'activity', 'activities') |
        Where-Object { $_ -match 'topResumedActivity' }
    $window = Invoke-DailyAdb $Device @('shell', 'dumpsys', 'window') |
        Where-Object { $_ -match 'mCurrentFocus=' }
    $component = [regex]::Escape("$Package/")
    if (($top -join '') -notmatch $component -or ($window -join '') -notmatch $component) {
        throw 'DailyLife must be foreground on the unlocked device.'
    }
}

function Build-DailyApk([switch]$Automation, [string]$GradleInit, [switch]$Offline) {
    $env:ANDROID_HOME = $DailySdk
    $previous = $env:ORG_GRADLE_PROJECT_dailyLifeAutomation
    $env:ORG_GRADLE_PROJECT_dailyLifeAutomation = if ($Automation) { 'true' } else { 'false' }
    $target = if ($Automation) { 'integration_test/app_test.dart' } else { 'lib/main.dart' }
    Push-Location $DailyRoot
    try {
        if ($GradleInit) {
            $init = (Resolve-Path -LiteralPath $GradleInit).Path
            $env:DAILY_ENGINE_REPO = Split-Path $init -Parent
            Push-Location android
            try {
                $gradleArgs = @('assembleDebug', '-I', $init,
                    "-Ptarget=$target", "-Pflutter.androidSdkRoot=$DailySdk",
                    "-Pflutter.installedNdkVersions=$((Get-ChildItem (Join-Path $DailySdk 'ndk') -Directory).Name -join ',')")
                if ($Offline) { $gradleArgs += '--offline' }
                Invoke-DailyNative '.\gradlew.bat' $gradleArgs
            } finally { Pop-Location }
        } else {
            Invoke-DailyFlutter @('build', 'apk', '--debug', '--no-pub', '--target', $target)
        }
        $kind = if ($Automation) { 'automation' } else { 'app' }
        $destination = Join-Path $DailyRoot "build\device-test\$kind-debug.apk"
        $expectedPackage = if ($Automation) { "$DailyPackage.automation" } else { $DailyPackage }
        $aapt = Get-ChildItem (Join-Path $DailySdk 'build-tools') -Filter aapt.exe -File -Recurse |
            Sort-Object FullName -Descending | Select-Object -First 1
        if (!$aapt) { throw 'Android SDK Build Tools aapt.exe not found.' }
        $apk = 'build\app\outputs\flutter-apk\app-debug.apk'
        $badging = Invoke-DailyNative $aapt.FullName @('dump','badging',$apk)
        if (!($badging -match "^package: name='$([regex]::Escape($expectedPackage))'")) {
            throw "APK package ID does not match $expectedPackage. Installation aborted."
        }
        New-Item -ItemType Directory -Force (Split-Path $destination) | Out-Null
        Copy-Item -LiteralPath $apk -Destination $destination -Force
        Write-Information "APK: $destination" -InformationAction Continue
    } finally {
        $env:ORG_GRADLE_PROJECT_dailyLifeAutomation = $previous
        Pop-Location
    }
}
