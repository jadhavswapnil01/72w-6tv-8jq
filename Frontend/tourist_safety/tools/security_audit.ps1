# tools/security_audit.ps1  -  run from anywhere:  powershell -File tools\security_audit.ps1
# Prints every leftover from the security pass. Goal: no output below the "OK" lines.
$root = (Resolve-Path "$PSScriptRoot\..").Path
$skip = '\\(build|\.dart_tool|\.gradle|\.git|node_modules|\.idea)\\'
$checks = @(
  @{ Name = 'Google API key literal';      Pattern = 'AIza[0-9A-Za-z_\-]{35}' },
  @{ Name = 'Hugging Face token literal';  Pattern = 'hf_[A-Za-z0-9]{20,}' },
  @{ Name = 'dotenv still used';           Pattern = 'flutter_dotenv|dotenv\.env|dotenv\.load' },
  @{ Name = 'tunnel / dev hosts';          Pattern = 'ngrok-free\.dev|pinggy\.link' },
  @{ Name = 'test phone number';           Pattern = '7891084191' },
  @{ Name = 'old brand name';              Pattern = 'Rakshatra' },
  @{ Name = 'removed ApiService members';  Pattern = 'baseUrl2|getPlacePhotoUrl|getPlaceSuggestions|emergencyAccessBy|getWebSocketUrl' },
  @{ Name = 'legacy libs';                 Pattern = "package:location/|flutter_background_service" },
  @{ Name = 'otp sent empty';              Pattern = "otp:\s*''" }
)
$files = Get-ChildItem -Path $root -Recurse -File -Include *.dart,*.kt,*.kts,*.xml,*.yaml,*.gradle,*.properties,*.md,*.json,.env |
  Where-Object { $_.FullName -notmatch $skip -and $_.Name -ne 'secrets.json' -and $_.FullName -notmatch 'security-pack' }
foreach ($c in $checks) {
  $hits = $files | Select-String -Pattern $c.Pattern
  if ($hits) { Write-Host "[!] $($c.Name)" -ForegroundColor Yellow; $hits | ForEach-Object { "    $($_.Path.Replace($root,'')):$($_.LineNumber)" } }
  else { Write-Host "[OK] $($c.Name)" -ForegroundColor Green }
}
if (Test-Path "$root\Frontend\tourist_safety\.env") { Write-Host "[!] .env file still present" -ForegroundColor Yellow }
$ex = git -C $root ls-files 2>$null | Select-String 'GeneratedPluginRegistrant|\.env$|secrets\.json$|local\.properties$'
if ($ex) { Write-Host "[!] tracked in git (git rm --cached):" -ForegroundColor Yellow; $ex }
