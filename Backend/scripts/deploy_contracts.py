"""
Deploy the pre-compiled contracts (build/contracts/*.json) to Ganache without Truffle.

Run inside the backend image (web3 is installed there):
    docker compose run --rm --no-deps backend python scripts/deploy_contracts.py

On a fresh Ganache (mnemonic "test test ... junk") account 0 deploys
DigitalTouristID at nonce 0 -> 0x5FbDB2315678afecb367f032d93F642f64180aa3 (CONTRACT_ADDRESS)
MedicalRecords   at nonce 1 -> 0xe7f1725E7734CE288F8367e1Bb143E90bb3F0512 (MEDICAL_CONTRACT_ADDRESS)
"""
import json
import os
import sys

from web3 import Web3

RPC_URL = os.getenv("RPC_URL", "http://ganache:8545")
BUILD_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "build", "contracts")
EXPECTED = {
    "DigitalTouristID": os.getenv("CONTRACT_ADDRESS"),
    "MedicalRecords": os.getenv("MEDICAL_CONTRACT_ADDRESS"),
}

w3 = Web3(Web3.HTTPProvider(RPC_URL))
if not w3.is_connected():
    sys.exit(f"Cannot connect to {RPC_URL}")

deployer = w3.eth.accounts[0]
print(f"RPC {RPC_URL}  chain_id={w3.eth.chain_id}  deployer={deployer}  nonce={w3.eth.get_transaction_count(deployer)}")

ok = True
for name in ("DigitalTouristID", "MedicalRecords"):
    expected = EXPECTED.get(name)
    if expected and len(w3.eth.get_code(Web3.to_checksum_address(expected))) > 0:
        print(f"{name}: already deployed at {expected}")
        continue
    with open(os.path.join(BUILD_DIR, f"{name}.json")) as f:
        artifact = json.load(f)
    contract = w3.eth.contract(abi=artifact["abi"], bytecode=artifact["bytecode"])
    tx_hash = contract.constructor().transact({"from": deployer, "gas": 6_000_000})
    receipt = w3.eth.wait_for_transaction_receipt(tx_hash, timeout=60)
    address = receipt.contractAddress
    match = expected is None or address.lower() == expected.lower()
    ok = ok and match
    print(f"{name}: deployed at {address}" + ("" if match else f"  (WARNING: env expects {expected})"))

sys.exit(0 if ok else 1)
