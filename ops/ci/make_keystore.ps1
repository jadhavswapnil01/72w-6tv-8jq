<#
.SYNOPSIS
  Creates the Android release keystore ONCE and the four GitHub secret values that go with it.

.DESCRIPTION
  Writes, into -OutDir (outside the project):
    saarthi-release.jks            the keystore. BACK IT UP somewhere safe (two places). If it is lost,
                                   nobody can ever install an update over the current app again.
    github-secrets.txt             the four secrets, one per line as NAME=value, for the GitHub settings page
                                   (or `gh secret set`). Delete it once they are stored.
  Nothing is printed except the folder. Refuses to run if the keystore already exists.

.EXAMPLE
  powershell -File ops\ci\make_keystore.ps1 -OutDir $env:USERPROFILE\saarthi-release-key
#>
param(
  [string]$OutDir = (Join-Path $env:USERPROFILE "saarthi-release-key"),
  [string]$Alias = "saarthi"
)
$ErrorActionPreference = "Stop"

$cmd = Get-Command keytool -ErrorAction SilentlyContinue
$keytool = if ($cmd) { $cmd.Source } else { $null }
if (-not $keytool -and $env:JAVA_HOME) { $keytool = Join-Path $env:JAVA_HOME "bin\keytool.exe" }
if (-not $keytool -or -not (Test-Path $keytool)) { throw "keytool not found: install a JDK or set JAVA_HOME." }

$jks = Join-Path $OutDir "saarthi-release.jks"
if (Test-Path $jks) { throw "$jks already exists. A release key is created once; never replace it." }
New-Item -ItemType Directory -Force $OutDir | Out-Null

# 24 random bytes -> 32 letters and digits. PKCS12 uses one password for the store and the key.
$bytes = New-Object byte[] 24
$rng = [System.Security.Cryptography.RandomNumberGenerator]::Create(); $rng.GetBytes($bytes); $rng.Dispose()
$password = ([Convert]::ToBase64String($bytes)) -replace '[^A-Za-z0-9]', 'x'

$ErrorActionPreference = "Continue"   # keytool reports progress on stderr, which is not an error
& $keytool -genkeypair -v -storetype PKCS12 -keystore $jks -alias $Alias -keyalg RSA -keysize 4096 `
  -validity 10000 -storepass $password -keypass $password -dname "CN=Saarthi, O=Saarthi" 2>&1 | Out-Null
$ErrorActionPreference = "Stop"
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $jks)) { throw "keytool failed" }

$b64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($jks))
@(
  "ANDROID_KEYSTORE_B64=$b64",
  "ANDROID_KEYSTORE_PASSWORD=$password",
  "ANDROID_KEY_ALIAS=$Alias",
  "ANDROID_KEY_PASSWORD=$password"
) | Set-Content -Path (Join-Path $OutDir "github-secrets.txt") -Encoding ascii

Write-Host "Keystore and github-secrets.txt written to $OutDir"
Write-Host "Back up saarthi-release.jks and github-secrets.txt to two safe places, then delete github-secrets.txt."
