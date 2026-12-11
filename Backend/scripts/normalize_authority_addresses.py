#!/usr/bin/env python3
"""
Script to normalize all authority addresses in the database to checksummed format.
Run this once to fix existing data.

Usage:
  python Backend/scripts/normalize_authority_addresses.py
"""

import sys
import os

# Add parent directory to path
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from dotenv import load_dotenv
from web3 import Web3
from server.db import get_db_session, Authority

# Load environment
load_dotenv(dotenv_path="C:/Users/swapn/CPP Dev/dtid-local/Backend/server/.env")

def normalize_authority_addresses():
    """Normalize all authority Ethereum addresses to checksummed format"""
    
    print("🔧 Starting authority address normalization...")
    
    with get_db_session() as db:
        authorities = db.query(Authority).all()
        
        print(f"Found {len(authorities)} authorities to process")
        
        updated_count = 0
        for authority in authorities:
            original_address = authority.eth_address
            
            try:
                # Convert to checksummed format
                checksummed = Web3.to_checksum_address(original_address)
                
                if original_address != checksummed:
                    print(f"  Normalizing: {original_address} → {checksummed}")
                    
                    # Update the address
                    authority.eth_address = checksummed
                    updated_count += 1
                else:
                    print(f"  ✓ Already correct: {original_address}")
                    
            except Exception as e:
                print(f"  ✗ Error processing {original_address}: {e}")
        
        if updated_count > 0:
            print(f"\n✅ Updated {updated_count} authority addresses")
            print("Committing changes to database...")
            # Changes are auto-committed by the context manager
        else:
            print("\n✓ All authority addresses are already in correct format")
    
    print("✅ Normalization complete!")

if __name__ == "__main__":
    normalize_authority_addresses()