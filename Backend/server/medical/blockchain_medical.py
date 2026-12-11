# blockchain_medical.py
import os
import logging
from typing import Optional

from web3 import Web3
from web3.exceptions import TransactionNotFound

logger = logging.getLogger(__name__)


class MedicalBlockchainManager:
    def __init__(self, ganache_url: str = None, private_key: Optional[str] = None):
        # FIX: Check Environment Variable first
        
        """
        If private_key is provided (or ETH_PRIVATE_KEY env var exists), transactions will be signed locally.
        Otherwise the manager will attempt to use unlocked accounts provided by the node (e.g. Ganache UI).
        """
        self.ganache_url = ganache_url or os.getenv('MEDICAL_GANACHE_URL', 'http://ganache:8545')
        self.private_key = private_key or os.getenv("ETH_PRIVATE_KEY")
        self.w3: Optional[Web3] = None
        self.contract = None
        self.contract_address = None
        self._account_address: Optional[str] = None

        self.connect()

    def connect(self) -> bool:
        """Connect to Ganache / RPC endpoint"""
        try:
            self.w3 = Web3(Web3.HTTPProvider(self.ganache_url))
            if not self.w3 or not self.w3.is_connected():
                logger.error("Medical blockchain connection failed: provider not connected")
                return False

            # If private key present, derive account address
            if self.private_key:
                acct = self.w3.eth.account.from_key(self.private_key)
                self._account_address = self.w3.to_checksum_address(acct.address)
                logger.info(f"Using local signing account: {self._account_address}")
            else:
                # If node has unlocked accounts, use the first one as default sender
                try:
                    node_accounts = self.w3.eth.accounts
                    if node_accounts:
                        self._account_address = self.w3.to_checksum_address(node_accounts[0])
                        logger.info(f"No private key provided, using node account: {self._account_address}")
                    else:
                        logger.warning("No private key and node returned no accounts. Transactions will fail unless provided.")
                except Exception:
                    logger.warning("Unable to read node accounts; continuing without default account.")

            logger.info("Medical blockchain connected (chain_id=%s)", getattr(self.w3.eth, "chain_id", "unknown"))
            return True
        except Exception as e:
            logger.error(f"Blockchain connection failed: {e}", exc_info=True)
            return False

    def set_contract(self, address: str, abi: list) -> bool:
        """Set contract instance (address should be checksummed or convertible)"""
        try:
            if not self.w3 or not self.w3.is_connected():
                logger.error("Cannot set contract: not connected to node")
                return False

            self.contract_address = self.w3.to_checksum_address(address)
            self.contract = self.w3.eth.contract(address=self.contract_address, abi=abi)
            logger.info(f"Contract set at {self.contract_address}")
            return True
        except Exception as e:
            logger.error(f"Contract setup failed: {e}", exc_info=True)
            return False

    def add_record(self, file_hash: str, tourist_id: str) -> Optional[str]:
        """
        Add record to blockchain. Returns tx hash hex (string) on success or None on failure.
        Uses local signing if private_key configured; otherwise attempts to use node-unlocked account.
        """
        if not self.w3 or not self.contract:
            logger.error("add_record called but web3 or contract not configured")
            return None

        try:
            func = self.contract.functions.addRecord(file_hash, tourist_id)

            # If we have a local private key -> build, sign, send_raw_transaction
            if self.private_key and self._account_address:
                from_addr = self._account_address
                chain_id = self.w3.eth.chain_id
                nonce = self.w3.eth.get_transaction_count(from_addr)

                # Build tx; keep gas a safe default (you may tune it)
                tx = func.build_transaction({
                    "from": from_addr,
                    "nonce": nonce,
                    "gas": 300_000,
                    "gasPrice": self.w3.to_wei('1', 'gwei'),
                    "chainId": chain_id
                })

                signed = self.w3.eth.account.sign_transaction(tx, private_key=self.private_key)
                raw = signed.raw_transaction
                tx_hash = self.w3.eth.send_raw_transaction(raw)
                receipt = self.w3.eth.wait_for_transaction_receipt(tx_hash)

                logger.info(f"addRecord tx sent (signed) tx_hash={tx_hash.hex()} receipt_status={receipt.status}")
                return tx_hash.hex()

            # Otherwise try to transact using node's unlocked account
            elif self._account_address:
                tx_hash = func.transact({"from": self._account_address})
                receipt = self.w3.eth.wait_for_transaction_receipt(tx_hash)
                logger.info(f"addRecord tx sent (node transact) tx_hash={tx_hash.hex()} receipt_status={receipt.status}")
                return tx_hash.hex()

            else:
                logger.error("No sender address available (no private key and no node accounts unlocked)")
                return None

        except Exception as e:
            # Try to give useful debug info
            logger.error(f"Blockchain add failed: {e}", exc_info=True)
            return None


MEDICAL_CONTRACT_ABI = [
    {"inputs": [{"name": "_fileHash", "type": "string"}, {"name": "_patientId", "type": "string"}],
     "name": "addRecord", "outputs": [], "stateMutability": "nonpayable", "type": "function"},
    {"inputs": [{"name": "_fileHash", "type": "string"}], "name": "getRecord",
     "outputs": [{"name": "", "type": "string"}, {"name": "", "type": "uint256"}],
     "stateMutability": "view", "type": "function"},
    {"inputs": [{"name": "_fileHash", "type": "string"}], "name": "recordExists",
     "outputs": [{"name": "", "type": "bool"}], "stateMutability": "view", "type": "function"}
]

medical_blockchain_manager = MedicalBlockchainManager()
medical_blockchain_manager.set_contract(
    # Truffle deploys DigitalTouristID (nonce 0) then MedicalRecords (nonce 1) on a fresh Ganache
    os.getenv("MEDICAL_CONTRACT_ADDRESS", "0xe7f1725E7734CE288F8367e1Bb143E90bb3F0512"),
    MEDICAL_CONTRACT_ABI
)