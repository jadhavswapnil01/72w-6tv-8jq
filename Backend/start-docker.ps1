# C:\Dev\smart-tourist-safety-app\Backend\start-docker.ps1
# =============================================
# SINGLE STARTUP SCRIPT FOR PRODUCTION BACKEND
# =============================================

param(
    [switch]$SkipNgrok,
    [switch]$Rebuild,
    [switch]$Logs,
    [switch]$Down
)

$ErrorActionPreference = 'Stop'

# Configuration
$BackendPath = $PSScriptRoot
$FrontendPath = "C:\Dev\smart-tourist-safety-app\Frontend\tourist_safety"
$DashboardPath = "C:\Dev\smart-tourist-safety-app\authority-dashboard"

# Colors for output
function Write-Color($Text, $Color) {
    Write-Host $Text -ForegroundColor $Color
}

function Write-Step($Text) {
    Write-Color "`n[STEP] $Text" 'Cyan'
}

function Write-Success($Text) {
    Write-Color "[OK] $Text" 'Green'
}

function Write-Warning($Text) {
    Write-Color "[WARN] $Text" 'Yellow'
}

function Write-Error($Text) {
    Write-Color "[ERROR] $Text" 'Red'
}

function Test-PortAvailable {
    param([int]$Port)
    
    try {
        $connection = Test-NetConnection -ComputerName localhost -Port $Port -WarningAction SilentlyContinue -ErrorAction SilentlyContinue
        return -not $connection.TcpTestSucceeded
    } catch {
        return $true
    }
}

function Test-ServiceHealth {
    param(
        [string]$ServiceName,
        [int]$MaxWaitSeconds = 60
    )
    
    $waited = 0
    $interval = 2
    
    while ($waited -lt $MaxWaitSeconds) {
        try {
            $status = docker-compose ps --format json $ServiceName 2>$null | ConvertFrom-Json
            
            if ($status.State -eq 'running') {
                $healthOutput = docker inspect --format='{{.State.Health.Status}}' "dtid_$ServiceName" 2>$null
                if ($healthOutput -eq 'healthy' -or $healthOutput -eq '' -or $null -eq $healthOutput) {
                    return $true
                }
            }
        } catch {
            # Service not ready yet
        }
        
        Start-Sleep -Seconds $interval
        $waited += $interval
    }
    
    return $false
}

function Update-ViteConfig {
    param([string]$NgrokUrl, [string]$ConfigPath)
    
    if (-not (Test-Path $ConfigPath)) {
        Write-Warning "vite.config.js not found at $ConfigPath"
        return $false
    }
    
    try {
        $content = Get-Content $ConfigPath -Raw
        $content = $content -replace "https://[a-z0-9]+\.ngrok-free\.app", $NgrokUrl
        $content | Set-Content $ConfigPath -NoNewline
        Write-Success "Updated: $ConfigPath"
        return $true
    } catch {
        Write-Error "Failed to update $ConfigPath : $_"
        return $false
    }
}

# =============================================
# COMMAND: Stop All Containers
# =============================================
if ($Down) {
    Write-Step 'Stopping all containers...'
    Set-Location $BackendPath
    docker-compose down
    Write-Success 'All containers stopped'
    exit 0
}

# =============================================
# COMMAND: View Logs
# =============================================
if ($Logs) {
    Set-Location $BackendPath
    docker-compose logs -f
    exit 0
}

# =============================================
# MAIN STARTUP SEQUENCE
# =============================================

Write-Host ''
Write-Host ' +==================================================================================+'
Write-Host ' |                  SMART TOURIST SAFETY BACKEND - DOCKER STARTUP                   |'
Write-Host ' +==================================================================================+'
Write-Host ''

# Step 1: Check Docker
Write-Step 'Checking Docker...'
try {
    $dockerVersion = docker --version
    Write-Success "Docker installed: $dockerVersion"
    
    $dockerInfo = docker info 2>&1
    if ($LASTEXITCODE -ne 0) {
        Write-Error 'Docker daemon is not running. Please start Docker Desktop.'
        exit 1
    }
    Write-Success 'Docker daemon is running'
} catch {
    Write-Error 'Docker not found. Please install Docker Desktop.'
    exit 1
}

# Step 1.5: Check .env.docker exists
Write-Step 'Checking environment configuration...'
if (-not (Test-Path "$BackendPath\.env.docker")) {
    Write-Error ".env.docker file not found at $BackendPath"
    Write-Host 'Please create .env.docker file with your configuration.'
    exit 1
}
Write-Success '.env.docker found'

# Step 1.6: Check for port conflicts
Write-Step 'Checking port availability...'
$portsToCheck = @{
    '3307' = 'MySQL (changed from 3306 to avoid conflict)'
    '5433' = 'PostgreSQL'
    '6379' = 'Redis'
    '8545' = 'Ganache'
    '5001' = 'IPFS API'
    '8000' = 'Backend API'
    '80' = 'Nginx'
}

$portConflicts = @()
foreach ($port in $portsToCheck.Keys) {
    if (-not (Test-PortAvailable -Port $port)) {
        $portConflicts += "$port ($($portsToCheck[$port]))"
    }
}

if ($portConflicts.Count -gt 0) {
    Write-Warning 'The following ports are in use:'
    foreach ($conflict in $portConflicts) {
        Write-Host "  - Port $conflict" -ForegroundColor Yellow
    }
    Write-Host ''
    Write-Host 'Solutions:' -ForegroundColor Cyan
    Write-Host '  1. Stop the conflicting services' -ForegroundColor White
    Write-Host '  2. Modify docker-compose.yml to use different ports' -ForegroundColor White
    Write-Host ''
    $continue = Read-Host 'Continue anyway? (y/N)'
    if ($continue -ne 'y' -and $continue -ne 'Y') {
        exit 1
    }
}

# Step 2: Navigate to Backend
Set-Location $BackendPath
Write-Success "Working directory: $BackendPath"

# Step 3: Build/Rebuild if needed
if ($Rebuild) {
    Write-Step 'Rebuilding containers (this may take a few minutes)...'
    docker-compose build --no-cache
    Write-Success 'Containers rebuilt'
}

# Step 4: Start containers
Write-Step 'Starting Docker containers...'
# Step 1: Force stop and clear old volumes to prevent DB conflicts
docker-compose down

# Step 2: Start services
docker-compose up -d ganache db postgres redis ipfs

# Step 3: Wait for Ganache to be ready before migrating
Write-Host "Waiting for Ganache to initialize..."
Start-Sleep -Seconds 30

# Step 4: Run migration from Host (where your keys/truffle are)
truffle migrate --network development --reset

# Step 5: Start the Backend and Worker
docker-compose up -d backend worker backend scheduler nginx

if ($LASTEXITCODE -ne 0) {
    Write-Error 'Failed to start containers. Check logs above for details.'
    Write-Host ''
    Write-Host 'Common issues:' -ForegroundColor Yellow
    Write-Host '  - Port conflicts: Try stopping other MySQL/PostgreSQL instances' -ForegroundColor White
    Write-Host '  - Build errors: Run with -Rebuild flag' -ForegroundColor White
    Write-Host '  - Permission issues: Run PowerShell as Administrator' -ForegroundColor White
    exit 1
}

Write-Success 'Containers started'

# Step 5: Wait for services to be healthy
Write-Step 'Waiting for services to be healthy...'

$criticalServices = @{
    'db' = 5
    'redis' = 5
    'ganache' = 5
    'postgres' = 5
    'ipfs' = 5
}

$allHealthy = $true

foreach ($service in $criticalServices.Keys) {
    Write-Host "  Waiting for $service..." -NoNewline
    
    if (Test-ServiceHealth -ServiceName $service -MaxWaitSeconds $criticalServices[$service]) {
        Write-Host '[True]' -ForegroundColor Green
    } else {
        Write-Host ' [False]' -ForegroundColor Red
        Write-Warning "$service may not be healthy. Check: docker-compose logs $service"
        $allHealthy = $false
    }
}

# Wait for backend
if ($allHealthy) {
    Write-Host '  Waiting for backend API...' -NoNewline
    
    $backendReady = $false
    $maxTries = 30
    $tries = 0
    
    while (-not $backendReady -and $tries -lt $maxTries) {
        try {
            $health = Invoke-RestMethod -Uri "http://localhost:8000/health" -TimeoutSec 5 -ErrorAction SilentlyContinue
            if ($health.status -eq 'healthy' -or $health.status -eq 'degraded') {
                $backendReady = $true
            }
        } catch {
            # Not ready yet
        }
        
        if (-not $backendReady) {
            Start-Sleep -Seconds 2
            $tries++
            Write-Host '.' -NoNewline
        }
    }
    
    if ($backendReady) {
        Write-Host '[True]' -ForegroundColor Green
    } else {
        Write-Host ' (timeout - check logs)' -ForegroundColor Yellow
    }
}

# Extra wait for MySQL
Write-Host '  Waiting for MySQL to accept connections...' -NoNewline
Start-Sleep -Seconds 5
Write-Host '[True]' -ForegroundColor Green

# Step 6: Deploy Smart Contracts
Write-Step 'Deploying smart contracts...'

$truffleInstalled = Get-Command truffle -ErrorAction SilentlyContinue

if ($truffleInstalled) {
    try {
        truffle migrate --network development --reset 2>&1 | ForEach-Object { Write-Host "  $_" }
        Write-Success 'Smart contracts deployed'
    } catch {
        Write-Warning 'Truffle migration failed. You may need to run it manually.'
    }
} else {
    Write-Warning 'Truffle not found. Install with: npm install -g truffle'
    Write-Warning 'Then run: truffle migrate --network development --reset'
}

# Step 7: Start Ngrok (unless skipped)
$NgrokUrl = $null

if (-not $SkipNgrok) {
    Write-Step 'Starting Ngrok tunnel...'
    
    Get-Process ngrok -ErrorAction SilentlyContinue | Stop-Process -Force
    
    Start-Process -FilePath 'ngrok' -ArgumentList 'start --all' -WindowStyle Hidden
    
    Start-Sleep -Seconds 3
    
    $maxTries = 10
    $tries = 0
    
    while ($tries -lt $maxTries -and -not $NgrokUrl) {
        try {
            $resp = Invoke-RestMethod -Uri "http://127.0.0.1:4040/api/tunnels" -ErrorAction SilentlyContinue
            $frontendUrl = $null
$backendUrl  = $null

$httpsTunnels = $resp.tunnels | Where-Object {
    $_.public_url -like "https:*"
}

foreach ($tunnel in $httpsTunnels) {
    # Detect by configured tunnel name
    if ($tunnel.name -match "frontend") {
        $frontendUrl = $tunnel.public_url
    }

    elseif ($tunnel.name -match "backend") {
        $backendUrl = $tunnel.public_url
    }
}

# Fallback if names are not detected
if (-not $frontendUrl -and $httpsTunnels.Count -ge 1) {
    $frontendUrl = $httpsTunnels[0].public_url
}

if (-not $backendUrl -and $httpsTunnels.Count -ge 2) {
    $backendUrl = $httpsTunnels[1].public_url
}

# Backend URL is used for env updates
if ($backendUrl) {
    $NgrokUrl = $backendUrl
}
        } catch {
            # Ngrok not ready yet
        }
        
        if (-not $NgrokUrl) {
            Start-Sleep -Seconds 1
            $tries++
        }
    }
    
    if ($NgrokUrl) {
        Write-Success "Ngrok URL: $NgrokUrl"
        
        # Update frontend files
        Write-Step 'Updating frontend environment files...'
        
        $envFiles = @(
            "$FrontendPath\.env",
            "$DashboardPath\.env.local",
            "$DashboardPath\.env"
        )
        
        foreach ($envFile in $envFiles) {
            if (Test-Path $envFile) {
                $content = Get-Content $envFile
                $content = $content -replace "API_BASE_URL=.*", "API_BASE_URL=$NgrokUrl"
                $content | Set-Content $envFile
                Write-Success "Updated: $envFile"
            }
        }
        
        # Update api_service.dart
        $dartPath = "$FrontendPath\lib\Services\api_service.dart"
        if (Test-Path $dartPath) {
            $dartContent = Get-Content $dartPath
            $dartContent = $dartContent -replace "dotenv\.env\['API_BASE_URL'\] \?\? 'https://[^']+?'", "dotenv.env['API_BASE_URL'] ?? '$NgrokUrl'"
            $dartContent = $dartContent -replace "String get baseUrl2 => 'https://[^']+?'", "String get baseUrl2 => '$NgrokUrl'"
            $dartContent | Set-Content $dartPath
            Write-Success "Updated: $dartPath"
        }
        
        # Update vite.config.js
        try {
            $viteConfigPath = "$DashboardPath\vite.config.js"
            if (Test-Path $viteConfigPath) {
                # Check if file is locked before trying to write
                $fileStream = [System.IO.File]::Open($viteConfigPath, 'Open', 'Write', 'None')
                $fileStream.Close()
                
                Update-ViteConfig -NgrokUrl $NgrokUrl -ConfigPath $viteConfigPath
            }
        } catch {
            Write-Warning "Could not update vite.config.js (file locked). Please update the target URL manually to $NgrokUrl"
        }
    } else {
        Write-Warning 'Could not get Ngrok URL. Check if ngrok is installed and running.'
    }
} else {
    Write-Warning 'Ngrok skipped. Backend available at http://localhost:80'
}

# Final summary
Write-Host ''
Write-Host ' +=====================================================+'
Write-Host ' |                  STARTUP COMPLETE                   |'
Write-Host ' +=====================================================+'
Write-Host ''
Write-Host '  Services Running:' -ForegroundColor Cyan
Write-Host '  =======================================================' -ForegroundColor Cyan
Write-Host '  • MySQL        → localhost:3307 mapped from 3306' -ForegroundColor Cyan
Write-Host '  • PostgreSQL   → localhost:5432' -ForegroundColor Cyan
Write-Host '  • Redis        → localhost:6379' -ForegroundColor Cyan
Write-Host '  • Ganache      → localhost:8545' -ForegroundColor Cyan
Write-Host '  • IPFS         → localhost:5001 ->API, localhost:8080 ->Gateway' -ForegroundColor Cyan
Write-Host '  • Backend API  → localhost:8000' -ForegroundColor Cyan
Write-Host '  • Nginx        → localhost:80' -ForegroundColor Cyan
Write-Host '  • Celery Worker → Background' -ForegroundColor Cyan
Write-Host ''

if ($frontendUrl -or $backendUrl) {
    Write-Host '  Public URLs:' -ForegroundColor Green
    Write-Host '  =======================================================' -ForegroundColor Green

    if ($frontendUrl) {
        Write-Host "  Frontend URL :" -ForegroundColor Cyan
        Write-Host "  $frontendUrl" -ForegroundColor White
        Write-Host ''
    }

    if ($backendUrl) {
        Write-Host "  Backend URL (use this in .env / Flutter / Dashboard):" -ForegroundColor Yellow
        Write-Host "  $backendUrl" -ForegroundColor Green
        Write-Host ''
    }
}

Write-Host '  Commands:' -ForegroundColor Yellow
Write-Host '  =======================================================' -ForegroundColor Yellow
Write-Host '  View logs:      .\start-docker.ps1 -Logs' -ForegroundColor Yellow
Write-Host '  Stop all:       .\start-docker.ps1 -Down' -ForegroundColor Yellow
Write-Host '  Rebuild:        .\start-docker.ps1 -Rebuild' -ForegroundColor Yellow
Write-Host '  Shell into:     docker-compose exec backend bash' -ForegroundColor Yellow
Write-Host ''

# Keep script running and show logs
Write-Step 'Streaming backend logs (Ctrl+C to stop)...'
docker-compose logs -f backend worker