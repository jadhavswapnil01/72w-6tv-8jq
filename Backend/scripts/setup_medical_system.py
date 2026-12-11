"""
Medical System Setup Verification Script
Run this after completing integration to verify everything works
"""

import sys
import os
import subprocess
import time
import requests
import mysql.connector
from pathlib import Path

def check_python_packages():
    """Check if required Python packages are installed"""
    required = ['ipfshttpclient', 'web3', 'cryptography', 'fastapi', 'sqlalchemy']
    missing = []
    
    for package in required:
        try:
            __import__(package)
            print(f"✓ {package} installed")
        except ImportError:
            missing.append(package)
            print(f"✗ {package} missing")
    
    if missing:
        print(f"\nInstall missing packages: pip install {' '.join(missing)}")
        return False
    return True

def check_mysql_tables():
    """Check if medical tables exist in database"""
    try:
        conn = mysql.connector.connect(
            host='localhost',
            user='root',
            password='root123',
            database='dtid_db'
        )
        cursor = conn.cursor()
        
        tables = [
            'medical_records',
            'medical_sharing_bundles',
            'medical_access_tokens',
            'medical_shared_deks',
            'medical_audit_log'
        ]
        
        all_exist = True
        for table in tables:
            cursor.execute(f"SHOW TABLES LIKE '{table}'")
            if cursor.fetchone():
                print(f"✓ Table {table} exists")
            else:
                print(f"✗ Table {table} missing")
                all_exist = False
        
        cursor.close()
        conn.close()
        return all_exist
    except Exception as e:
        print(f"✗ Database connection failed: {e}")
        return False

def check_ipfs():
    """Check if IPFS is installed and can be started"""
    ipfs_path = r"C:\ipfs\ipfs.exe"
    
    if not os.path.exists(ipfs_path):
        print(f"✗ IPFS not found at {ipfs_path}")
        return False
    
    print(f"✓ IPFS found at {ipfs_path}")
    
    try:
        # Check if IPFS is initialized
        result = subprocess.run([ipfs_path, 'version'], 
                              capture_output=True, text=True)
        print(f"✓ IPFS version: {result.stdout.strip()}")
        return True
    except Exception as e:
        print(f"✗ IPFS check failed: {e}")
        return False

def check_ganache():
    """Check if Ganache is installed"""
    try:
        result = subprocess.run(['ganache --version'],
                              capture_output=True, text=True)
        print(f"✓ Ganache installed: {result.stdout.strip()}")
        return True
    except FileNotFoundError:
        print("✗ Ganache not found. Install with: npm install -g ganache")
        return False

def check_contracts():
    """Check if contracts are compiled"""
    build_path = Path('Backend/build/contracts')
    
    if not build_path.exists():
        print("✗ Contracts not compiled. Run: truffle compile")
        return False
    
    medical_contract = build_path / 'MedicalRecords.json'
    dtid_contract = build_path / 'DigitalTouristID.json'
    
    if medical_contract.exists():
        print("✓ MedicalRecords contract compiled")
    else:
        print("✗ MedicalRecords contract not compiled")
        return False
    
    if dtid_contract.exists():
        print("✓ DigitalTouristID contract compiled")
    else:
        print("✗ DigitalTouristID contract not compiled")
        return False
    
    return True

def check_file_structure():
    """Check if all required files are in place"""
    files = [
        'Backend/server/medical/__init__.py',
        'Backend/server/medical/ipfs_client.py',
        'Backend/server/medical/encryption.py',
        'Backend/server/medical/blockchain_medical.py',
        'Backend/server/medical/database.py',
        'Backend/server/medical/ml_analyzer.py',
        'Backend/server/routers/medical.py',
        'Backend/contracts/MedicalRecords.sol'
    ]
    
    all_exist = True
    for file in files:
        if os.path.exists(file):
            print(f"✓ {file}")
        else:
            print(f"✗ {file} missing")
            all_exist = False
    
    return all_exist

def main():
    print("=" * 60)
    print("Medical Records System - Setup Verification")
    print("=" * 60)
    print()
    
    checks = [
        ("Python Packages", check_python_packages),
        ("MySQL Tables", check_mysql_tables),
        ("IPFS Installation", check_ipfs),
        ("Ganache Installation", check_ganache),
        ("Smart Contracts", check_contracts),
        ("File Structure", check_file_structure)
    ]
    
    results = {}
    for name, check_func in checks:
        print(f"\n--- {name} ---")
        results[name] = check_func()
    
    print("\n" + "=" * 60)
    print("VERIFICATION SUMMARY")
    print("=" * 60)
    
    all_passed = True
    for name, result in results.items():
        status = "PASS" if result else "FAIL"
        print(f"{name}: {status}")
        if not result:
            all_passed = False
    
    print("=" * 60)
    
    if all_passed:
        print("\n✓ All checks passed! System ready to start.")
        print("\nNext steps:")
        print("1. Start the backend: python -m uvicorn server.main:app --reload")
        print("2. Test health endpoint: curl http://localhost:8000/health")
    else:
        print("\n✗ Some checks failed. Please fix issues before starting.")
        return 1
    
    return 0

if __name__ == "__main__":
    sys.exit(main())