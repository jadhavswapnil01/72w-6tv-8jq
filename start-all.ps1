# start-all.ps1 - bring up the whole system on ONE ngrok domain
#
#   https://<NgrokDomain>/        -> Authority dashboard (vite preview, port 3000)
#   https://<NgrokDomain>/api/... -> FastAPI backend (Docker, port 8000; "/api" stripped by vite proxy)
#
# The mobile app's .env already points to https://<NgrokDomain>/api (rebuild the APK if you change the domain).
# Supersedes start-dev.ps1 / Backend\start-docker.ps1 (those rewrite API_BASE_URL with random ngrok URLs).
#
# Usage:  .\start-all.ps1            (start)
#         .\start-all.ps1 -Down      (stop containers; close the ngrok/dashboard windows yourself)

param(
    [string]$NgrokDomain = "achromatic-unelementary-heriberto.ngrok-free.dev",
    [switch]$Down
)

$Root      = $PSScriptRoot
$Backend   = Join-Path $Root "Backend"
$Dashboard = Join-Path $Root "authority-dashboard"

Set-Location $Backend
if ($Down) { docker compose down; exit 0 }

Write-Host "[1/5] Starting infra containers (MySQL, Postgres, Redis, Ganache, IPFS)..." -ForegroundColor Cyan
docker compose up -d db postgres redis ganache ipfs
if ($LASTEXITCODE -ne 0) { Write-Host "docker compose failed - is Docker Desktop running?" -ForegroundColor Red; exit 1 }

Write-Host "[2/5] Waiting for Ganache on :8545..." -ForegroundColor Cyan
$body = '{"jsonrpc":"2.0","method":"eth_blockNumber","params":[],"id":1}'
for ($i = 0; $i -lt 60; $i++) {
    try { Invoke-RestMethod -Uri http://127.0.0.1:8545 -Method Post -Body $body -ContentType 'application/json' -TimeoutSec 2 | Out-Null; break } catch { Start-Sleep 2 }
}

# Ganache state is not persisted, so contracts are redeployed on every start.
# Fresh chain => DigitalTouristID at 0x5FbDB...aa3 and MedicalRecords at 0xe7f17...0512 (match .env.docker).
# First run only: the backend image must be built (docker compose build backend worker scheduler, ~20 min).
# (Uses the pre-compiled build/contracts artifacts + web3 inside the backend image; no global truffle needed.)
Write-Host "[3/5] Deploying smart contracts..." -ForegroundColor Cyan
docker compose run --rm --no-deps backend python scripts/deploy_contracts.py
if ($LASTEXITCODE -ne 0) { Write-Host "contract deployment failed" -ForegroundColor Red; exit 1 }

Write-Host "[4/5] Starting backend, celery worker and scheduler..." -ForegroundColor Cyan
docker compose up -d backend worker scheduler
for ($i = 0; $i -lt 90; $i++) {
    try { Invoke-WebRequest -Uri http://localhost:8000/ -UseBasicParsing -TimeoutSec 3 | Out-Null; break } catch { Start-Sleep 2 }
}

Write-Host "[5/5] Starting dashboard (port 3000) and ngrok ($NgrokDomain)..." -ForegroundColor Cyan
if (-not (Test-Path (Join-Path $Dashboard "node_modules"))) { Push-Location $Dashboard; npm ci; Pop-Location }
Start-Process powershell -ArgumentList "-NoExit", "-Command", "cd '$Dashboard'; npx vite build; npx vite preview --port 3000 --strictPort"
Start-Process powershell -ArgumentList "-NoExit", "-Command", "ngrok http 3000 --url=https://$NgrokDomain"

Write-Host ""
Write-Host "Dashboard : https://$NgrokDomain/" -ForegroundColor Green
Write-Host "Backend   : https://$NgrokDomain/api   (docs: https://$NgrokDomain/api/docs)" -ForegroundColor Green
Write-Host "Local     : http://localhost:3000  |  http://localhost:8000/docs" -ForegroundColor Green
Write-Host "Logs      : cd Backend; docker compose logs -f backend worker" -ForegroundColor Yellow
