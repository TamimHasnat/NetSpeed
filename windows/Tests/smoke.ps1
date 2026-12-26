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
        if (-not $value) { $failed = $true }
    }
    Stop-Process -Id $app.Id
}

Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = '.NET Runtime' } -MaxEvents 1 -ErrorAction SilentlyContinue |
    ForEach-Object { $lines += ($_.Message -split "`n" | Select-Object -First 14) }

# An annotation, so the result is readable on the run page without opening the log.
Write-Output ("::notice title=Smoke test::" + (($lines | ForEach-Object { $_.TrimEnd() }) -join '%0A'))
if ($failed) { exit 1 }
