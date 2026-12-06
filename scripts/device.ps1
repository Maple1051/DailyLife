#Requires -Version 7.4
param(
    [ValidateSet('Check','Launch','Restart','Background','Tap','Swipe','Text','Layout','Screenshot','Logs','Crash','Listener','Probe')]
    [string]$Action = 'Check',
    [string]$Serial,
    [switch]$Automation,
    [int]$X = 0, [int]$Y = 0, [int]$EndX = 0, [int]$EndY = 0,
    [ValidateRange(50,5000)][int]$Duration = 350,
    [ValidatePattern('^[a-zA-Z0-9 ._-]*$')][string]$Text
)
. "$PSScriptRoot/common.ps1"
if ($Action -eq 'Check') {
    Invoke-DailyNative $DailyAdb @('devices', '-l')
    return
}
$device = Get-DailyDevice $Serial
$package = if ($Automation) { "$DailyPackage.automation" } else { $DailyPackage }
$component = "$package/$DailyActivity"
$artifacts = Join-Path $DailyRoot 'build\device-test'
switch ($Action) {
    'Launch' { Invoke-DailyAdb $device @('shell','am','start','-W','-n',$component) }
    'Restart' {
        Invoke-DailyAdb $device @('shell','am','force-stop',$package)
        Invoke-DailyAdb $device @('shell','am','start','-W','-n',$component)
    }
    { $_ -in 'Background','Tap','Swipe','Text' } {
        Assert-DailyForeground $device $package
        $inputArgs = switch ($Action) {
            'Background' { @('keyevent','KEYCODE_HOME') }
            'Tap' { @('tap',"$X","$Y") }
            'Swipe' { @('swipe',"$X","$Y","$EndX","$EndY","$Duration") }
            'Text' { @('text',$Text.Replace(' ','%s')) }
        }
        $response = & $DailyAdb -s $device shell input @inputArgs 2>&1
        $inputExit = $LASTEXITCODE
        if (($response -join '') -match 'SecurityException|INJECT_EVENTS') {
            throw 'System rejected ADB input. Xiaomi USB debugging (security settings) requires user approval.'
        }
        if ($inputExit -ne 0) { throw "ADB input failed with code $inputExit." }
        $response
    }
    'Layout' {
        Assert-DailyForeground $device $package
        $layout = Invoke-DailyAdb $device @('exec-out','uiautomator','dump','/dev/tty')
        Assert-DailyForeground $device $package
        New-Item -ItemType Directory -Force $artifacts | Out-Null
        $xml = [xml](($layout -join '') -replace 'UI hierchary dumped to:.*$', '')
        if (!($xml.SelectNodes("//node[@package='$package']").Count)) { throw 'DailyLife layout not available.' }
        foreach ($node in @($xml.SelectNodes("//node[@package!='$package']"))) {
            if ($node.ParentNode) { $null = $node.ParentNode.RemoveChild($node) }
        }
        $xml.Save((Join-Path $artifacts 'layout.xml'))
    }
    'Screenshot' {
        Assert-DailyForeground $device $package
        New-Item -ItemType Directory -Force $artifacts | Out-Null
        & $DailyAdb -s $device exec-out screencap -p > (Join-Path $artifacts 'screen.png')
        if ($LASTEXITCODE -ne 0) { throw 'Screenshot failed.' }
    }
    'Logs' {
        $appPid = (Invoke-DailyAdb $device @('shell','pidof','-s',$package) | Out-String).Trim()
        if ($appPid -notmatch '^\d+$') { throw 'DailyLife has no running process.' }
        New-Item -ItemType Directory -Force $artifacts | Out-Null
        Invoke-DailyAdb $device @('logcat','-d',"--pid=$appPid",'-t','500','flutter:I','AndroidRuntime:E','*:S') |
            Set-Content (Join-Path $artifacts 'app.log') -Encoding utf8
    }
    'Crash' {
        $history = Invoke-DailyAdb $device @('shell','dumpsys','activity','exit-info',$package)
        $failures = @($history | Where-Object {
            $_ -match ('^\s*process=' + [regex]::Escape($package) + '\s+reason=\d+\s+\([^)]*(?:CRASH|ANR)')
        })
        [pscustomobject]@{ Package = $package; CrashOrAnrCount = $failures.Count; ExitReasons = $failures }
    }
    'Listener' {
        $access = Invoke-DailyAdb $device @('shell','settings','get','secure','enabled_notification_listeners')
        $services = Invoke-DailyAdb $device @('shell','dumpsys','activity','services',$package)
        [pscustomobject]@{
            Authorized = ($access -join '') -match ([regex]::Escape("$package/"))
            ServicePresent = ($services -join '') -match 'PaymentNotificationListener'
        }
    }
    'Probe' {
        Assert-DailyForeground $device $package
        $layout = Invoke-DailyAdb $device @('exec-out','uiautomator','dump','/dev/tty')
        $xml = [xml](($layout -join '') -replace 'UI hierchary dumped to:.*$', '')
        $labels = @($xml.SelectNodes("//node[@package='$package']") |
            ForEach-Object { $_.GetAttribute('content-desc'); $_.GetAttribute('text') }) -join "`n"
        $visible = $labels -match '管理通知使用权'
        $channel = switch -Regex ($labels) {
            '当前测试：微信支付' { 'WeChat' }
            '当前测试：支付宝' { 'Alipay' }
        }
        [pscustomobject]@{
            ProbeVisible = $visible
            ActiveChannel = $channel
            ListenerConnected = if ($visible) { $labels -match '通知监听已连接' }
            AmountPresent = if ($channel) { $labels -match '金额：¥\d' }
            MerchantPresent = if ($channel) { $labels -match '商家：(?!未识别)\S' }
            TransactionTimePresent = if ($channel) { $labels -match '交易时间：(?!未识别)\S' }
            ReferencePresent = if ($channel) { $labels -match '交易或订单号：尾号' }
            Waiting = if ($channel) { $labels -match '等待新的支付相关通知' }
        }
    }
}
