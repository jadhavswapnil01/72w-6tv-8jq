@echo off
echo ==========================================
echo Deploying Smart Contracts
echo ==========================================

echo Starting Ganache...
start /B ganache --host 127.0.0.1 --port 8545 --accounts 10 --mnemonic "test test test test test test test test test test test junk"
timeout /t 3 /nobreak >nul

echo Compiling contracts...
call truffle compile

if %errorlevel% neq 0 (
    echo Compilation failed!
    exit /b 1
)

echo Migrating contracts...
call truffle migrate --network development --reset

if %errorlevel% equ 0 (
    echo ==========================================
    echo Deployment successful!
    echo ==========================================
    echo Update contract addresses in:
    echo 1. Backend/server/blockchain.py (DigitalTouristID)
    echo 2. Backend/server/medical/blockchain_medical.py (MedicalRecords)
) else (
    echo Deployment failed!
    exit /b 1
)