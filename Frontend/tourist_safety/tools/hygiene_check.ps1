<#
.SYNOPSIS
  Shows who still references each dead-code candidate. Delete only what reports 0 references.
.USAGE
  cd Frontend\tourist_safety
  powershell -ExecutionPolicy Bypass -File tools\hygiene_check.ps1
#>
$ErrorActionPreference = 'Stop'
if (-not (Test-Path pubspec.yaml)) { throw 'Run this from the Flutter app root (the folder that contains pubspec.yaml).' }

$dart = @(Get-ChildItem -Path 'lib', 'test', 'packages' -Recurse -Filter *.dart -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -notmatch '\\(\.dart_tool|build)\\' })
$appDart = @($dart | Where-Object { $_.FullName -notlike '*\packages\*' })

function Show-Hits($hits, [int]$max = 6) {
    foreach ($h in ($hits | Select-Object -First $max)) {
        '      {0}:{1}  {2}' -f (Resolve-Path -Relative $h.Path), $h.LineNumber, $h.Line.Trim()
    }
    if (@($hits).Count -gt $max) { '      ... and {0} more' -f (@($hits).Count - $max) }
}

# ---------------------------------------------------------------- 1. files
Write-Host "`n== 1. Files: who imports each candidate ==" -ForegroundColor Cyan
Write-Host '   (a hit on a same-named file in another folder is a false positive: read the path)' -ForegroundColor DarkGray
$files = @(
    'lib\screens\profile\settings_screen.dart',
    'lib\screens\registration\registration_step1.dart',
    'lib\features\suggestions\screens\ai_suggestions_screen.dart',
    'lib\features\auth\screens\registration_step2_screen.dart',
    'lib\widgets\photo_upload_widget.dart',
    'lib\widgets\step_indicator.dart',
    'lib\services\network_service.dart',
    'lib\models\suggestion_model.dart'
)
foreach ($f in $files) {
    if (-not (Test-Path $f)) { Write-Host ("  [gone]    {0}" -f $f) -ForegroundColor DarkGray; continue }
    $self = (Resolve-Path $f).Path
    $leaf = Split-Path $f -Leaf
    $hits = @($dart | Where-Object { $_.FullName -ne $self } | Select-String -Pattern ([regex]::Escape($leaf)))
    if ($hits.Count -eq 0) {
        Write-Host ("  [0 refs]  {0}  -> safe to delete" -f $f) -ForegroundColor Green
    } else {
        Write-Host ("  [{0} refs]  {1}" -f $hits.Count, $f) -ForegroundColor Yellow
        Show-Hits $hits
    }
}

# ---------------------------------------------------------------- 2. members
Write-Host "`n== 2. Members: 1 match = the definition only ==" -ForegroundColor Cyan
$symbols = [ordered]@{
    'lib\services\api_service.dart'           = @('baseUrl2', 'updateMyProfile', 'uploadFile', 'getPlaceDetails', 'getPlaceSuggestions',
        'getPlacePhotoUrl', 'bulkUpdateItinerary', 'getWebSocketToken', 'getWebSocketUrl', 'navigatorKey', 'LoginResponse')
    'lib\services\database_service.dart'      = @('syncItineraryToServer', 'hasDestinationsWithoutDates', 'clearGroupData', 'clearExpiredGeofences',
        'saveLiveSession', 'getActiveLiveSession', 'endLiveSession', 'saveLocationSample', 'getLocationSamples')
    'lib\services\tour_service.dart'          = @('chatbotTour')
    'lib\core\ui\keyboard_intent.dart'        = @('conversationEmpty')
    'lib\services\profile_photo_service.dart' = @('getStorageInfo', 'clearCache')
}
foreach ($file in $symbols.Keys) {
    Write-Host "  $file"
    foreach ($name in $symbols[$file]) {
        $hits = @($dart | Select-String -Pattern ("\b" + [regex]::Escape($name) + "\b"))
        $dead = $hits.Count -le 1
        Write-Host ("    {0,-28} {1} match(es){2}" -f $name, $hits.Count, $(if ($dead) { '  <- definition only' } else { '' })) `
            -ForegroundColor $(if ($dead) { 'Green' } else { 'Yellow' })
        if (-not $dead) { Show-Hits $hits 5 }
    }
}

# ---------------------------------------------------------------- 3. AppConstants
Write-Host "`n== 3. AppConstants members ==" -ForegroundColor Cyan
$cf = 'lib\utils\constants.dart'
if (Test-Path $cf) {
    $names = Select-String -Path $cf -Pattern 'static\s+const\s+[\w<>?, ]+?\s+(\w+)\s*=' | ForEach-Object { $_.Matches[0].Groups[1].Value }
    foreach ($n in $names) {
        $c = @($dart | Where-Object { $_.Name -ne 'constants.dart' } | Select-String -Pattern ("AppConstants\." + [regex]::Escape($n) + "\b")).Count
        Write-Host ("  {0,-34} {1} use(s)" -f $n, $c) -ForegroundColor $(if ($c -eq 0) { 'Green' } else { 'Gray' })
    }
    Write-Host '  (green = 0 uses = delete it)' -ForegroundColor DarkGray
}

# ---------------------------------------------------------------- 4. dependencies
Write-Host "`n== 4. pubspec dependencies: files in lib/ and test/ that import each ==" -ForegroundColor Cyan
$exempt = 'flutter', 'flutter_test', 'flutter_lints', 'cupertino_icons', 'cryptography_flutter'
$deps = New-Object System.Collections.Generic.List[object]
$section = ''
foreach ($line in Get-Content pubspec.yaml) {
    if ($line -match '^(dependencies|dev_dependencies):') { $section = $Matches[1]; continue }
    if ($line -match '^\S') { $section = ''; continue }
    if ($section -and $line -match '^  ([a-z0-9_]+):') { $deps.Add([pscustomobject]@{ Name = $Matches[1]; Section = $section }) }
}
foreach ($d in $deps) {
    if ($exempt -contains $d.Name) { continue }
    $n = @($appDart | Select-String -Pattern ("package:" + [regex]::Escape($d.Name) + "/") -List).Count
    Write-Host ("  {0,-34} {1,-17} {2} file(s)" -f $d.Name, $d.Section, $n) -ForegroundColor $(if ($n -eq 0) { 'Yellow' } else { 'Gray' })
}
Write-Host '  yellow = no Dart import. Remove it unless it is a native-only plugin; run `flutter pub deps --style=tree` to see who else needs it.' -ForegroundColor DarkGray

# ---------------------------------------------------------------- 5. leftovers
Write-Host "`n== 5. Leftover names, domains and keys ==" -ForegroundColor Cyan
$text = @(Get-ChildItem -Path 'lib', 'android\app\src', 'packages' -Recurse -File -Include *.dart, *.kt, *.xml, *.kts, *.gradle, *.json, *.yaml -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -notmatch '\\(\.dart_tool|build)\\' -and $_.Name -ne 'GeneratedPluginRegistrant.java' })
foreach ($p in @(
        @{ Label = 'Rakshatra (old name)'; Rx = '(?i)rakshatra'; Mask = $false },
        @{ Label = 'untitled4 (old Android id)'; Rx = 'untitled4'; Mask = $false },
        @{ Label = 'ngrok / pinggy domains'; Rx = 'ngrok-free|pinggy'; Mask = $false },
        @{ Label = 'dotenv usage'; Rx = 'dotenv\.|flutter_dotenv'; Mask = $false },
        @{ Label = 'Google API key literal (value hidden)'; Rx = 'AIza[0-9A-Za-z_\-]{35}'; Mask = $true })) {
    $hits = @($text | Select-String -Pattern $p.Rx)
    Write-Host ("  {0}: {1}" -f $p.Label, $hits.Count) -ForegroundColor $(if ($hits.Count -eq 0) { 'Green' } else { 'Yellow' })
    foreach ($h in ($hits | Select-Object -First 12)) {
        if ($p.Mask) { '      {0}:{1}' -f (Resolve-Path -Relative $h.Path), $h.LineNumber }
        else { '      {0}:{1}  {2}' -f (Resolve-Path -Relative $h.Path), $h.LineNumber, $h.Line.Trim() }
    }
}
Write-Host "`nDone. Nothing was changed." -ForegroundColor Cyan
