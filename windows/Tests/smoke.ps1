# Starts the real app, waits, and checks that it is still running and that the Overview page has data.
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes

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

# An annotation, so the result is readable on the run page without opening the log.
Write-Output ("::notice title=Smoke test::" + (($lines | ForEach-Object { $_.TrimEnd() }) -join '%0A'))
if ($failed) { exit 1 }
