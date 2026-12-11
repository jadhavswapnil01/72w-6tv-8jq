<#
.SYNOPSIS
  Renames the Dart package (tourist_safety -> saarthi_app) in pubspec.yaml and every package: import.
  This does NOT touch the Android applicationId / namespace (see PATCHES.md section 7 for that, it needs Firebase).
  Dry run unless -Apply is given. Run on a clean git tree, after move_files.ps1.
#>
param(
    [string]$Old = 'tourist_safety',
    [string]$New = 'saarthi_app',
    [switch]$Apply
)
$ErrorActionPreference = 'Stop'
if (-not (Test-Path pubspec.yaml)) { throw 'Run this from the Flutter app root (the folder that contains pubspec.yaml).' }
$utf8 = New-Object System.Text.UTF8Encoding($false)
$oldRx = [regex]::Escape("package:$Old/")

$targets = @(Get-ChildItem -Path 'lib', 'test', 'integration_test', 'tool' -Recurse -Filter *.dart -ErrorAction SilentlyContinue)
$count = 0
foreach ($f in $targets) {
    $text = [IO.File]::ReadAllText($f.FullName)
    if ($text -notmatch $oldRx) { continue }
    $count++
    if ($Apply) { [IO.File]::WriteAllText($f.FullName, ($text -replace $oldRx, "package:$New/"), $utf8) }
}
Write-Host ("{0} Dart file(s) import package:{1}/" -f $count, $Old)

$pub = [IO.File]::ReadAllText((Resolve-Path pubspec.yaml).Path)
$nameRx = "(?m)^name:\s*$([regex]::Escape($Old))\s*$"
if ($pub -match $nameRx) {
    Write-Host ("pubspec.yaml: name: {0} -> name: {1}" -f $Old, $New)
    if ($Apply) { [IO.File]::WriteAllText((Resolve-Path pubspec.yaml).Path, ($pub -replace $nameRx, "name: $New"), $utf8) }
} else {
    Write-Host 'pubspec.yaml: name line not found (already renamed?)' -ForegroundColor Yellow
}

Write-Host "`nStrings that name the package at run time (fix by hand if any):"
$strings = @(Get-ChildItem -Path 'lib', 'test', 'android\app\src' -Recurse -File -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -notmatch '\\(\.dart_tool|build)\\' -and $_.Name -ne 'GeneratedPluginRegistrant.java' } |
    Select-String -Pattern ("packages/" + [regex]::Escape($Old)) )
if ($strings.Count -eq 0) { Write-Host '  none' -ForegroundColor Green }
foreach ($s in $strings) { '  {0}:{1}  {2}' -f (Resolve-Path -Relative $s.Path), $s.LineNumber, $s.Line.Trim() }

if ($Apply) {
    Write-Host "`nDone. Now run:  flutter clean ; flutter pub get ; flutter analyze" -ForegroundColor Green
    Write-Host 'The SQLite file name (tourist_safety.db) is deliberately NOT renamed: renaming it would orphan existing local data.'
} else {
    Write-Host "`nDry run only. Re-run with -Apply to write the changes." -ForegroundColor Yellow
}
