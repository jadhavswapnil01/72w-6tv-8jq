<#
.SYNOPSIS
  Produces the evidence the overhaul plan asked for (Task 1.3 cold start, Task 3.5 swipe-away, Task 7.6 airplane mode,
  logcat crash check). Run with the phone on USB, debugging allowed, a debug or release build installed,
  and Protection (Guardian) switched ON in the app once.
.USAGE
  powershell -ExecutionPolicy Bypass -File tools\verify_device.ps1
  Send me tools\verify_report.txt afterwards.
#>
param(
    [string]$Pkg = 'com.example.untitled4',
    [string]$Activity = '.MainActivity',
    [string]$Serial = ''
)
$ErrorActionPreference = 'Continue'
$serialArgs = if ($Serial) { @('-s', $Serial) } else { @() }
function Run-Adb { & adb @serialArgs @args }

$report = New-Object System.Collections.Generic.List[string]
function Say([bool]$ok, [string]$msg) {
    $line = "[{0}] {1}" -f $(if ($ok) { 'PASS' } else { 'FAIL' }), $msg
    Write-Host $line -ForegroundColor $(if ($ok) { 'Green' } else { 'Red' })
    $report.Add($line)
}
function Info([string]$msg) { Write-Host "       $msg"; $report.Add("       $msg") }

function Guardian-IsForeground {
    $d = (Run-Adb shell dumpsys activity services $Pkg) -join "`n"
    return ($d -match 'GuardianService') -and ($d -match 'isForeground=true')
}

# ---- 0. device
$api = (Run-Adb shell getprop ro.build.version.sdk | Out-String).Trim()
$model = (Run-Adb shell getprop ro.product.model | Out-String).Trim()
Info "device: $model, Android API $api"
if ([int]$api -lt 34) { Info 'note: API < 34, so the Android 14 foreground-service type rules are NOT exercised by this run' }

# ---- 1. cold start (Task 1.3)
Run-Adb shell am force-stop $Pkg | Out-Null
Run-Adb logcat -c | Out-Null
$out = (Run-Adb shell am start -W -n "$Pkg/$Activity") -join "`n"
$m = [regex]::Match($out, 'TotalTime:\s*(\d+)')
if ($m.Success) {
    $ms = [int]$m.Groups[1].Value
    Say ($ms -lt 1500) "cold start TotalTime = $ms ms (target < 1500; this is time to the first drawn frame of the activity)"
} else { Say $false "could not read TotalTime from: $out" }

# ---- 2. Guardian running (Task 3.5)
Start-Sleep -Seconds 10
Say (Guardian-IsForeground) 'GuardianService is a foreground service shortly after launch'
$notif = (Run-Adb shell dumpsys notification --noredact) -join "`n"
Say ($notif -match 'saarthi_guardian') 'guardian notification (channel saarthi_guardian) is posted'

# ---- 3. swipe-away (Review focus 1)
Write-Host "`nNow swipe Saarthi away from the recent-apps screen on the phone." -ForegroundColor Yellow
Read-Host 'Press Enter here when the app card is gone'
Start-Sleep -Seconds 6
$pid2 = (Run-Adb shell pidof $Pkg | Out-String).Trim()
Info ("process after swipe: " + $(if ($pid2) { "alive (pid $pid2)" } else { 'not running' }))
Say (Guardian-IsForeground) 'GuardianService is STILL a foreground service after the swipe (UI process dead is fine)'
$notif = (Run-Adb shell dumpsys notification --noredact) -join "`n"
Say ($notif -match 'saarthi_guardian') 'guardian notification still posted after the swipe'
Say (($notif -match 'Refresh') -and ($notif -match 'Stop')) 'notification still shows its Refresh and Stop actions'
Write-Host 'Manually tap Refresh, Pause scanner and Stop on the notification now, then check the app reflects it. (Stop should end the service.)' -ForegroundColor Yellow
Read-Host 'Press Enter to continue'

# ---- 4. airplane mode (Review focus 2, Task 7.6)
Run-Adb shell am start -n "$Pkg/$Activity" | Out-Null
Start-Sleep -Seconds 4
Run-Adb logcat -c | Out-Null
$ap = (Run-Adb shell cmd connectivity airplane-mode enable 2>&1 | Out-String).Trim()
if ($ap) { Info "airplane-mode command said: $ap  (if it failed, switch airplane mode on by hand now)"; Read-Host 'Press Enter 20 s after airplane mode is on' }
else { Start-Sleep -Seconds 20 }
$log = (Run-Adb logcat -d -v brief) -join "`n"
$spam = ([regex]::Matches($log, 'Reconnecting|SocketException|Failed host lookup|Connection refused')).Count
Say ($spam -lt 20) "airplane mode: $spam network-error log lines in ~20 s (SSE should have paused, so this should be low)"
Run-Adb shell cmd connectivity airplane-mode disable 2>&1 | Out-Null

# ---- 5. crash check
$crash = (Run-Adb logcat -d -b crash | Out-String)
$fatal = ([regex]::Matches($crash, 'FATAL EXCEPTION')).Count
Say ($fatal -eq 0) "crash buffer: $fatal FATAL EXCEPTION entries"
if ($fatal -gt 0) { Info ($crash.Substring(0, [Math]::Min(1500, $crash.Length))) }

$path = Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'verify_report.txt'
$report | Set-Content -Path $path -Encoding UTF8
Write-Host "`nReport written to $path" -ForegroundColor Cyan
