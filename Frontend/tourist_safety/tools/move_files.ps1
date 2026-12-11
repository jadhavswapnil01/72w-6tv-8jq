<#
.SYNOPSIS
  git-moves misplaced files and rewrites every import/export that points at them (package: and relative).
  Dry run unless -Apply is given. Run from Frontend\tourist_safety, on a clean git tree.
.USAGE
  powershell -ExecutionPolicy Bypass -File tools\move_files.ps1            # shows what would change
  powershell -ExecutionPolicy Bypass -File tools\move_files.ps1 -Apply     # does it
#>
param(
    [switch]$Apply,
    [string]$Package = 'tourist_safety'   # use the new name here if you already ran rename_dart_package.ps1
)
$ErrorActionPreference = 'Stop'
if (-not (Test-Path pubspec.yaml)) { throw 'Run this from the Flutter app root (the folder that contains pubspec.yaml).' }
$root = (Get-Location).Path
$utf8 = New-Object System.Text.UTF8Encoding($false)

$moves = @(
    @{ From = 'lib\emergency.dart';                            To = 'lib\features\registration\emergency_info_screen.dart' },
    @{ From = 'lib\itenarary.dart';                            To = 'lib\features\registration\trip_itinerary_screen.dart' },
    @{ From = 'lib\main_screen.dart';                          To = 'lib\app\shell\main_shell.dart' },
    @{ From = 'lib\widgets\enhanced_analysis_dialog.dart';     To = 'lib\features\medical\enhanced_analysis_screen.dart' },
    @{ From = 'lib\widgets\medical_upload_progress_dialog.dart'; To = 'lib\features\medical\medical_upload_progress_dialog.dart' }
)
foreach ($m in $moves) {
    $m.FromFull = [IO.Path]::GetFullPath((Join-Path $root $m.From))
    $m.ToFull   = [IO.Path]::GetFullPath((Join-Path $root $m.To))
}

function To-PackageUri([string]$full) {
    $libRoot = [IO.Path]::GetFullPath((Join-Path $root 'lib'))
    $rel = $full.Substring($libRoot.Length).TrimStart('\') -replace '\\', '/'
    return "package:$Package/$rel"
}

function Resolve-Import([string]$spec, [string]$fromFile) {
    $prefix = "package:$Package/"
    if ($spec.StartsWith($prefix)) {
        return [IO.Path]::GetFullPath((Join-Path $root ('lib\' + ($spec.Substring($prefix.Length) -replace '/', '\'))))
    }
    if ($spec -match '^(package|dart):') { return $null }
    return [IO.Path]::GetFullPath((Join-Path (Split-Path $fromFile) ($spec -replace '/', '\')))
}

$rx = [regex]"(?m)^(\s*(?:import|export|part)\s+)(['""])([^'""]+)\2"
$files = @(Get-ChildItem -Path 'lib', 'test' -Recurse -Filter *.dart -ErrorAction SilentlyContinue)
$changed = 0

Write-Host "`n== Import rewrites ==" -ForegroundColor Cyan
foreach ($f in $files) {
    $text = [IO.File]::ReadAllText($f.FullName)
    $isMoved = @($moves | Where-Object { $_.FromFull -ieq $f.FullName }).Count -gt 0
    $evaluator = [System.Text.RegularExpressions.MatchEvaluator] {
        param($mt)
        $spec = $mt.Groups[3].Value
        $target = Resolve-Import $spec $f.FullName
        if (-not $target) { return $mt.Value }
        $hit = $moves | Where-Object { $_.FromFull -ieq $target } | Select-Object -First 1
        if ($hit) { $dest = To-PackageUri $hit.ToFull }
        elseif ($isMoved -and -not $spec.StartsWith('package:')) { $dest = To-PackageUri $target }   # a moved file's relative imports
        else { return $mt.Value }
        return $mt.Groups[1].Value + $mt.Groups[2].Value + $dest + $mt.Groups[2].Value
    }
    $new = $rx.Replace($text, $evaluator)
    if ($new -ceq $text) { continue }
    $changed++
    Write-Host ("  {0}" -f (Resolve-Path -Relative $f.FullName))
    $a = $text -split "`r?`n"; $b = $new -split "`r?`n"
    for ($i = 0; $i -lt $a.Length; $i++) {
        if ($a[$i] -cne $b[$i]) {
            Write-Host ("      - {0}" -f $a[$i].Trim()) -ForegroundColor DarkRed
            Write-Host ("      + {0}" -f $b[$i].Trim()) -ForegroundColor DarkGreen
        }
    }
    if ($Apply) { [IO.File]::WriteAllText($f.FullName, $new, $utf8) }
}
Write-Host ("  {0} file(s) with rewritten imports" -f $changed)

Write-Host "`n== git mv ==" -ForegroundColor Cyan
foreach ($m in $moves) {
    if (-not (Test-Path $m.FromFull)) { Write-Host ("  [skip] {0} not found" -f $m.From) -ForegroundColor DarkGray; continue }
    Write-Host ("  {0}  ->  {1}" -f $m.From, $m.To)
    if ($Apply) {
        New-Item -ItemType Directory -Force -Path (Split-Path $m.ToFull) | Out-Null
        git mv $m.FromFull $m.ToFull
        if ($LASTEXITCODE -ne 0) { throw ("git mv failed for {0}" -f $m.From) }
    }
}

if ($Apply) { Write-Host "`nDone. Now: flutter analyze  (then commit)." -ForegroundColor Green }
else { Write-Host "`nDry run only. Re-run with -Apply to write the changes." -ForegroundColor Yellow }
