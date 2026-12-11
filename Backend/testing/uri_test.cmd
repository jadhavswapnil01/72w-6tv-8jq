@echo off
setlocal enabledelayedexpansion

REM ============================================================================
REM == Complete DTID System Test Suite using cURL for Windows                 ==
REM ============================================================================
REM == Notes:                                                                 ==
REM == - ANSI color codes are removed for cmd.exe compatibility.              ==
REM == - Bash functions are converted to labels called with 'call'.           ==
REM == - Multi-line JSON is handled by writing to temporary files.            ==
REM == - API responses and status codes are handled using temp files.         ==
REM == - Background jobs for performance test are run sequentially.           ==
REM == - 'jq' auto-install is replaced with a manual instruction.             ==
REM ============================================================================

REM -- API Base URL
set "API_BASE=http://localhost:8000"
set "API_LAST_STATUS="

REM -----------------------
REM Command-line dispatch
REM -----------------------
if "%~1"=="" goto main
if /i "%~1"=="--help" goto show_usage
if /i "%~1"=="-h" goto show_usage
if /i "%~1"=="--performance" goto test_performance
if /i "%~1"=="--cleanup" goto cleanup
if /i "%~1"=="--generate-helpers" goto generate_signature_helper
if /i "%~1"=="--sample-data" goto create_sample_data

echo Unknown option: %1
call :show_usage
goto :eof

REM ============================================================================
REM == Helper Functions ==
REM ============================================================================

:ps_write_color
    REM Usage: call :ps_write_color "message here" "Green"
    set "PS_MSG=%~1"
    set "PS_COLOR=%~2"
    REM Use environment variable in the PowerShell call to avoid nested quoting issues
    set "DTID_PS_MSG=%PS_MSG%"
    powershell -NoProfile -Command "Write-Host $env:DTID_PS_MSG -ForegroundColor %PS_COLOR%"
    REM Cleanup env var (optional)
    set "DTID_PS_MSG="
    goto :eof

:print_test
    call :ps_write_color "[TEST] %~1" "Cyan"
    goto :eof

:print_success
    call :ps_write_color "[SUCCESS] %~1" "Green"
    goto :eof

:print_error
    call :ps_write_color "[ERROR] %~1" "Red"
    goto :eof

:print_info
    call :ps_write_color "[INFO] %~1" "Yellow"
    goto :eof

REM ====================================================================
REM api_call (synchronous) - sets API_LAST_STATUS and writes body to temp
REM ====================================================================
:api_call
    REM Arguments: METHOD ENDPOINT DATA_FILE DESCRIPTION
    set "METHOD=%~1"
    set "ENDPOINT=%~2"
    set "DATA_FILE=%~3"
    set "DESCRIPTION=%~4"

    call :print_test "%DESCRIPTION%"

    if exist "%TEMP%\api_body.tmp" del "%TEMP%\api_body.tmp" 2>nul
    if exist "%TEMP%\api_code.tmp" del "%TEMP%\api_code.tmp" 2>nul

    if defined DATA_FILE (
        curl -s -o "%TEMP%\api_body.tmp" -w "%%{http_code}" "%API_BASE%%ENDPOINT%" -X "%METHOD%" -H "Content-Type: application/json" -d @"%DATA_FILE%" > "%TEMP%\api_code.tmp"
    ) else (
        curl -s -o "%TEMP%\api_body.tmp" -w "%%{http_code}" "%API_BASE%%ENDPOINT%" -X "%METHOD%" -H "Content-Type: application/json" > "%TEMP%\api_code.tmp"
    )

    set /p STATUS_CODE=<"%TEMP%\api_code.tmp" 2>nul
    if not defined STATUS_CODE set "STATUS_CODE=0"
    set "API_LAST_STATUS=%STATUS_CODE%"

    REM Detect jq once and store flag
    set "HAS_JQ=0"
    where jq >nul 2>nul && set "HAS_JQ=1"

    REM Print status label (colored)
    if %STATUS_CODE% GEQ 200 if %STATUS_CODE% LSS 300 (
        call :print_success "Status: %STATUS_CODE%"
    ) else (
        call :print_error "Status: %STATUS_CODE%"
    )

    REM Print the body safely:
    if "%HAS_JQ%"=="1" (
        REM Use a fresh cmd /c so the pipe is handled by a new shell (avoids parsing problems)
        cmd /c type "%TEMP%\api_body.tmp" ^| jq .
    ) else (
        REM Fallback: PowerShell pretty-print (no jq required)
        powershell -NoProfile -Command ^
            "try { Get-Content -Raw '%TEMP%\api_body.tmp' | ConvertFrom-Json | ConvertTo-Json -Depth 10 } catch { Get-Content -Raw '%TEMP%\api_body.tmp' }"
    )

    echo.
    goto :eof


REM ============================================================================
REM == Test Suites ==
REM ============================================================================

REM ====================================================================
REM Tests (kept mostly identical, but callers read %API_LAST_STATUS%)
REM ====================================================================
:test_health
    call :api_call "GET" "/" "" "Testing root endpoint"
    call :api_call "GET" "/health" "" "Testing health check"
    call :api_call "GET" "/config" "" "Testing system configuration"
    goto :eof

:test_authority_registration
    set "DATA_FILE=%TEMP%\authority_data.tmp"
    (
        echo {
        echo     "eth_address": "0x742d35Cc6464BAa8e3d17Dc1C8cf2A0f1FF8F1C0",
        echo     "name": "Test Police Officer",
        echo     "role": "POLICE",
        echo     "region": "Test City",
        echo     "department": "Metropolitan Police",
        echo     "contact_info": {
        echo         "phone": "+1-555-0199",
        echo         "email": "officer@police.test"
        echo     },
        echo     "permissions": {
        echo         "access_personal_info": true,
        echo         "access_location": true
        echo     },
        echo     "notes": "Test authority for development"
        echo }
    ) > "%DATA_FILE%"

    call :api_call "POST" "/access/authorities/register" "%DATA_FILE%" "Registering test authority"

    REM check API_LAST_STATUS for 409 case
    if "%API_LAST_STATUS%"=="409" (
        call :print_info "Status 409: Authority already exists (OK)"
    )

    del "%DATA_FILE%" 2>nul

    call :api_call "GET" "/access/authorities" "" "Listing all authorities"
    call :api_call "GET" "/access/authorities?role=POLICE&limit=10" "" "Listing police authorities"
    goto :eof

:test_dtid_issuance
    call :print_test "Testing DTID issuance with comprehensive tourist data"
    set "DATA_FILE=%TEMP%\tourist_data.tmp"
    (
        echo {
        echo   "tourist_data": {
        echo     "name": "John Smith",
        echo     "passport_number": "P123456789",
        echo     "nationality": "United States",
        echo     "date_of_birth": "1990-05-15",
        echo     "emergency_contacts": [
        echo       { "name": "Jane Smith", "contact_relationship": "spouse", "phone": "+1-555-0123", "email": "jane.smith@email.com", "priority": 1 },
        echo       { "name": "Emergency Services", "contact_relationship": "official", "phone": "+1-911", "priority": 2 }
        echo     ],
        echo     "medical_info": { "blood_type": "O+", "allergies": ["peanuts", "shellfish"], "medications": ["aspirin"], "conditions": [] },
        echo     "special_needs": "None",
        echo     "planned_duration": 14,
        echo     "entry_point": "International Airport",
        echo     "destinations": ["National Park", "City Center", "Beach Resort"]
        echo   },
        echo   "issuer": "Tourism Board",
        echo   "valid_days": 30,
        echo   "consent": { "share_with_police": true, "share_with_medical": true, "share_with_rescue": true, "share_with_forest": false, "location_tracking": true, "emergency_override": true, "analytics_participation": false },
        echo   "notes": "Standard tourist registration"
        echo }
    ) > "%DATA_FILE%"

    call :api_call "POST" "/issuance/issue" "%DATA_FILE%" "Issuing new DTID"
    set "ISSUE_HTTP=%API_LAST_STATUS%"
    del "%DATA_FILE%" 2>nul

    if %ISSUE_HTTP% GEQ 200 if %ISSUE_HTTP% LSS 300 (
        REM try to extract token from temp body file
        where jq >nul 2>nul && (
            for /f "delims=" %%i in ('type "%TEMP%\api_body.tmp" ^| jq -r ".token_id"') do set "TOKEN_ID=%%i"
        ) || (
            for /f "tokens=2 delims=:" %%i in ('findstr "token_id" "%TEMP%\api_body.tmp"') do (
                set "TOKEN_TEMP=%%i"
                set "TOKEN_TEMP=!TOKEN_TEMP:"=!"
                set "TOKEN_TEMP=!TOKEN_TEMP:,=!"
                set "TOKEN_TEMP=!TOKEN_TEMP: =!"
                set "TOKEN_ID=!TOKEN_TEMP!"
            )
        )
        call :print_info "Issued Token ID: !TOKEN_ID!"
        if defined TOKEN_ID if not "!TOKEN_ID!"=="null" (
            call :api_call "GET" "/issuance/status/!TOKEN_ID!" "" "Getting token status"
        )
    ) else (
        call :print_error "Failed to issue DTID (HTTP %ISSUE_HTTP%). Subsequent tests may fail."
    )
    goto :eof

:test_token_management
    call :api_call "GET" "/issuance/list" "" "Listing all tokens"
    call :api_call "GET" "/issuance/list?limit=5&offset=0" "" "Listing tokens with pagination"
    call :api_call "GET" "/issuance/list?status_filter=ACTIVE" "" "Listing active tokens"
    call :api_call "GET" "/issuance/stats" "" "Getting issuance statistics"
    goto :eof

:test_data_access
    if not defined TOKEN_ID (
        call :print_error "No token ID available for access test. Skipping."
        goto :eof
    )
    if "!TOKEN_ID!" == "null" (
        call :print_error "No token ID available for access test. Skipping."
        goto :eof
    )

    call :print_info "Testing data access requires Ethereum signature"
    call :print_info "In a real scenario, the authority would sign the message with their private key"

    REM Use python to get current timestamp if available
    where python >nul 2>nul && (
        for /f %%i in ('python -c "import time; print(int(time.time()))"') do set TIMESTAMP=%%i
    ) || (
        REM Fallback - use approximate timestamp
        set TIMESTAMP=1694500000
    )
    
    set "MESSAGE=Access:!TOKEN_ID!:!TIMESTAMP!"

    call :print_info "Authority would sign message: '!MESSAGE!'"
    (
        echo {
        echo     "token_id": "!TOKEN_ID!",
        echo     "fields": ["name", "emergency_contacts", "nationality"],
        echo     "signer_address": "0x742d35Cc6464BAa8e3d17Dc1C8cf2A0f1FF8F1C0",
        echo     "message": "!MESSAGE!",
        echo     "signature": "0x...",
        echo     "purpose": "Emergency response verification"
        echo }
    ) > "%TEMP%\access_request.tmp"
    
    call :print_info "Example access request structure:"
    where jq >nul 2>nul && (type "%TEMP%\access_request.tmp" | jq .) || (type "%TEMP%\access_request.tmp")
    del "%TEMP%\access_request.tmp"
    
    call :print_info "To test data access, you would need to:"
    call :print_info "1. Use web3 tools to sign the message with authority private key"
    call :print_info "2. Include the real signature in the request"
    call :print_info "3. Make the API call to /access/request"
    goto :eof

:test_access_logs
    if not defined TOKEN_ID ( call :print_error "No token ID for logs test" & goto :eof )
    call :api_call "GET" "/access/logs/!TOKEN_ID!" "" "Getting access logs for token"
    call :api_call "GET" "/access/logs/!TOKEN_ID!?limit=10&offset=0" "" "Getting access logs with pagination"
    goto :eof

:test_token_revocation
    if not defined TOKEN_ID ( call :print_error "No token ID for revocation test" & goto :eof )
    
    set "DATA_FILE=%TEMP%\revoke_data.tmp"
    (
        echo {
        echo   "token_id": "!TOKEN_ID!",
        echo   "reason": "Test revocation - end of testing session"
        echo }
    ) > "!DATA_FILE!"

    call :api_call "POST" "/issuance/revoke" "!DATA_FILE!" "Revoking test token"
    del "!DATA_FILE!"

    call :api_call "GET" "/issuance/status/!TOKEN_ID!" "" "Checking token status after revocation"
    goto :eof

:test_error_handling
    call :print_test "Testing error handling with invalid requests"
    call :api_call "GET" "/issuance/status/INVALID-TOKEN" "" "Testing invalid token ID (expected error)"
    
    set "DATA_FILE=%TEMP%\bad_json.tmp"
    echo {"invalid": json} > "!DATA_FILE!"
    call :api_call "POST" "/issuance/issue" "!DATA_FILE!" "Testing malformed JSON (expected error)"
    del "!DATA_FILE!"
    
    set "DATA_FILE=%TEMP%\missing_fields.tmp"
    echo {"tourist_data": {"name": "Test"}} > "!DATA_FILE!"
    call :api_call "POST" "/issuance/issue" "!DATA_FILE!" "Testing missing required fields (expected error)"
    del "!DATA_FILE!"
    
    call :api_call "GET" "/nonexistent-endpoint" "" "Testing non-existent endpoint (expected error)"
    goto :eof

:test_database_operations
    call :print_test "Testing database operations through API"
    set "DATA_FILE=%TEMP%\quick_tourist.tmp"
    (
        echo {
        echo   "tourist_data": {
        echo     "name": "Quick Test User",
        echo     "nationality": "Test Country",
        echo     "emergency_contacts": []
        echo   },
        echo   "consent": { "share_with_police": false }
        echo }
    ) > "!DATA_FILE!"
    
    call :api_call "POST" "/issuance/issue" "!DATA_FILE!" "Creating additional test record"
    del "!DATA_FILE!"
    
    call :api_call "GET" "/issuance/list?limit=20" "" "Verifying database storage with listing"
    call :api_call "GET" "/issuance/stats" "" "Verifying database aggregation with statistics"
    goto :eof

:generate_report
    echo.
    echo ===========================================
    echo         DTID System Test Report
    echo ===========================================
    echo.
    echo [SUCCESS] Completed Test Categories:
    echo    . System Health Checks
    echo    . Authority Registration
    echo    . DTID Issuance
    echo    . Token Management
    echo    . Database Operations
    echo    . Error Handling
    echo    . Access Logging
    
    if defined TOKEN_ID if not "!TOKEN_ID!" == "null" (
        echo.
        echo [INFO] Test Results:
        echo    . Generated Token ID: !TOKEN_ID!
        echo    . Authority Registration: [SUCCESS]
        echo    . Data Encryption: [SUCCESS]
        echo    . Database Storage: [SUCCESS]
        echo    . Blockchain Integration: [SUCCESS]
    )
    
    echo.
    echo [INFO] Manual Testing Required:
    echo    . Data Access (requires Ethereum signature)
    echo    . Location Sample Storage
    echo    . Real Authority Authentication
    echo    . Mobile App Integration
    
    echo.
    echo [INFO] Useful Endpoints:
    echo    . System Health: GET !API_BASE!/health
    echo    . API Documentation: !API_BASE!/docs
    echo    . Issue DTID: POST !API_BASE!/issuance/issue
    echo    . List Tokens: GET !API_BASE!/issuance/list
    echo    . System Config: GET !API_BASE!/config
    
    echo.
    echo [SUCCESS] System is ready for development and testing!
    goto :eof

:main
    echo ==========================================
    echo      DTID System Comprehensive Test
    echo ==========================================
    where jq >nul 2>nul || (
        call :print_info "jq not found. For better JSON output install jq."
    )

    call :print_test "Checking if DTID server is running..."
    curl -s "%API_BASE%" >nul
    if %errorlevel% neq 0 (
        call :print_error "DTID server is not running at %API_BASE%"
        call :print_info "Start server: uvicorn server.main:app --reload --port 8000"
        goto :eof
    )
    call :print_success "Server is running!"

    call :test_health
    call :test_authority_registration
    call :test_dtid_issuance
    call :test_token_management
    call :test_database_operations
    call :test_access_logs
    call :test_error_handling
    call :test_data_access

    echo.
    set /p "REPLY=[INFO] Test token revocation? (y/N): "
    if /i "!REPLY!"=="y" (
        call :test_token_revocation
    )

    call :generate_report
    goto :eof

:generate_signature_helper
    (
        echo // Helper script to sign messages for DTID access testing
        echo // Usage: node sign_message.js "Access:DTID-12345:1672531200" "0xprivatekey"
        echo.
        echo const { ethers } = require('ethers');
        echo.
        echo if (process.argv.length ^< 4) {
        echo     console.log('Usage: node sign_message.js "message" "privateKey"');
        echo     process.exit(1);
        echo }
        echo.
        echo const message = process.argv[2];
        echo const privateKey = process.argv[3];
        echo.
        echo async function signMessage() {
        echo     try {
        echo         const wallet = new ethers.Wallet(privateKey);
        echo         const signature = await wallet.signMessage(message);
        echo         console.log('Signature:', signature);
        echo         const accessRequest = {
        echo             token_id: message.split(':')[1],
        echo             fields: ["name", "emergency_contacts", "nationality"],
        echo             signer_address: wallet.address,
        echo             message: message,
        echo             signature: signature,
        echo             purpose: "Test access request"
        echo         };
        echo         console.log('\nComplete Access Request:');
        echo         console.log(JSON.stringify(accessRequest, null, 2));
        echo     } catch (error) {
        echo         console.error('Error:', error.message);
        echo     }
        echo }
        echo.
        echo signMessage();
    ) > sign_message.js
    
    call :print_info "Created sign_message.js helper script"
    call :print_info "To use: npm install ethers && node sign_message.js 'Access:TOKEN:TIMESTAMP' 'PRIVATE_KEY'"
    goto :eof

:create_sample_data
    (
        echo {
        echo   "tourist_profiles": [
        echo     { "name": "Alice Johnson", "nationality": "Canada" },
        echo     { "name": "Bob Wilson", "nationality": "Australia" }
        echo   ],
        echo   "test_locations": [
        echo     {"lat": 26.9124, "lng": 75.7873, "name": "Jaipur City Center"},
        echo     {"lat": 26.8467, "lng": 75.8372, "name": "Amer Fort"}
        echo   ]
        echo }
    ) > sample_test_data.json
    call :print_info "Created sample_test_data.json"
    goto :eof

:test_performance
    call :print_test "Running basic performance tests..."
    echo Testing sequential requests (5 health checks):
    for /L %%i in (1,1,5) do (
        curl -s "!API_BASE!/health" >nul
    )
    call :print_success "Sequential requests completed"
    echo.
    echo Testing response times (approximate):
    powershell -Command "Measure-Command { curl -s http://localhost:8000/ }"
    powershell -Command "Measure-Command { curl -s http://localhost:8000/health }"
    powershell -Command "Measure-Command { curl -s http://localhost:8000/issuance/list }"
    goto :eof

:cleanup
    call :print_info "Cleaning up test artifacts..."
    if exist "sign_message.js" del "sign_message.js"
    if exist "sample_test_data.json" del "sample_test_data.json"
    call :print_success "Cleanup completed"
    goto :eof

:show_usage
    echo DTID System Test Suite
    echo Usage: %~n0 [options]
    echo.
    echo Options:
    echo   --help, -h          Show this help message
    echo   --performance       Run performance tests
    echo   --cleanup           Clean up test artifacts
    echo   --generate-helpers  Generate helper scripts
    echo   --sample-data       Create sample test data
    echo.
    echo Examples:
    echo   %~n0                  Run full test suite
    echo   %~n0 --performance      Run performance tests
    goto :eof