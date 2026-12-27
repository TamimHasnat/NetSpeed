# Starts the real app, waits, and checks that it is still running and that the Overview page has data.
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes

# Every widget reading switched on, with the widget parked against the right edge: all of it must stay on screen.
Add-Type -AssemblyName System.Windows.Forms
$screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
New-Item -ItemType Directory -Force "$env:APPDATA/NetSpeed" | Out-Null
Set-Content "$env:APPDATA/NetSpeed/settings.txt" @('barCpu=1', 'barMemory=1', 'barGpu=1', 'barDisk=1', "widgetX=$($screen.Right - 60)", 'widgetY=200')

$app = Start-Process "$PWD/out/NetSpeed.exe" -PassThru
Start-Sleep -Seconds 30

$lines = @("running after 30 s: $(-not $app.HasExited)")
$failed = $app.HasExited

if (-not $failed) {
    $byProcess = New-Object System.Windows.Automation.PropertyCondition(
        [System.Windows.Automation.AutomationElement]::ProcessIdProperty, $app.Id)
    $windows = [System.Windows.Automation.AutomationElement]::RootElement.FindAll('Children', $byProcess)
    foreach ($id in 'CpuText', 'MemoryText', 'DiskText', 'DownText', 'KindText', 'DeviceText', 'PublicText') {
        $byId = New-Object System.Windows.Automation.PropertyCondition(
            [System.Windows.Automation.AutomationElement]::AutomationIdProperty, $id)
        $value = ''
        foreach ($window in $windows) {
            $element = $window.FindFirst('Descendants', $byId)
            if ($element) { $value = $element.Current.Name }
        }
        $lines += "$id = '$value'"
        if (-not $value -or $value -eq '...') { $failed = $true }
    }
    $widget = $null
    foreach ($window in $windows) { if ($window.Current.Name -eq 'NetSpeed widget') { $widget = $window } }
    if ($widget) {
        $byId = New-Object System.Windows.Automation.PropertyCondition(
            [System.Windows.Automation.AutomationElement]::AutomationIdProperty, 'WidgetText')
        $label = $widget.FindFirst('Descendants', $byId)
        $box = $widget.Current.BoundingRectangle
        $text = if ($label) { $label.Current.Name } else { '' }
        $lines += "widget '$($text -replace '\r?\n', ' / ')' at $($box.Left)..$($box.Right) of $($screen.Width)"
        if ($box.Right -gt $screen.Right -or $text -notmatch 'CPU' -or $text -notmatch 'GPU' -or $text -notmatch 'Free') { $failed = $true }
        if ($label -and $label.Current.BoundingRectangle.Right -gt $box.Right) { $failed = $true }
    } else { $lines += 'widget window not found'; $failed = $true }
    # Open every page once: none of them may end the app or log a problem.
    $isPage = New-Object System.Windows.Automation.PropertyCondition(
        [System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::TabItem)
    foreach ($window in $windows) {
        foreach ($page in $window.FindAll('Descendants', $isPage)) {
            $page.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
            Start-Sleep -Seconds 4
            $lines += "opened $($page.Current.Name), still running: $(-not $app.HasExited)"
            if ($app.HasExited) { $failed = $true }
        }
    }
    if (-not $app.HasExited) { Stop-Process -Id $app.Id }
}

Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = '.NET Runtime' } -MaxEvents 1 -ErrorAction SilentlyContinue |
    ForEach-Object { $lines += ($_.Message -split "`n" | Select-Object -First 14) }

$log = "$env:APPDATA/NetSpeed/error.log"
if (Test-Path $log) { $failed = $true; $lines += Get-Content $log -TotalCount 12 }

# The updater: a copy of the app must be able to replace itself while running and start again.
if (-not $failed) {
    New-Item -ItemType Directory -Force "$env:TEMP/upd" | Out-Null
    Copy-Item "$PWD/out/NetSpeed.exe*" "$env:TEMP/upd"
    Compress-Archive -Path "$PWD/out/NetSpeed.exe*" -DestinationPath "$env:TEMP/upd/new.zip" -Force
    Get-Process NetSpeed -ErrorAction SilentlyContinue | Stop-Process
    Start-Sleep -Seconds 3
    Start-Process "$env:TEMP/upd/NetSpeed.exe" -ArgumentList '--apply-update', "$env:TEMP/upd/new.zip" -Wait:$false
    Start-Sleep -Seconds 20
    $after = Get-Process NetSpeed -ErrorAction SilentlyContinue
    $ok = [bool]$after -and (Test-Path "$env:TEMP/upd/NetSpeed.exe")
    $lines += "update replaced the app and restarted it: $ok"
    if (-not $ok) { $failed = $true }
    $after | Stop-Process
}

# An annotation, so the result is readable on the run page without opening the log.
Write-Output ("::notice title=Smoke test::" + (($lines | ForEach-Object { $_.TrimEnd() }) -join '%0A'))
if ($failed) { exit 1 }
