# server/utils/eth_signature.py
import logging
from web3 import Web3
from eth_account.messages import encode_defunct

logger = logging.getLogger(__name__)

def verify_ethereum_signature(message: str, signature: str, expected_address: str) -> bool:
    """
    Verify Ethereum signature against message and expected signer address.
    Extracted into a utils module to avoid circular imports between routers.
    """
    try:
        w3 = Web3()

        logger.info(f"[SIG_VERIFY] Message: {message}")
        logger.info(f"[SIG_VERIFY] Signature: {signature[:20]}...")
        logger.info(f"[SIG_VERIFY] Expected Address: {expected_address}")

        expected_address_normalized = Web3.to_checksum_address(expected_address)

        message_hash = encode_defunct(text=message)

        recovered_address = w3.eth.account.recover_message(
            message_hash,
            signature=signature
        )

        recovered_address_normalized = Web3.to_checksum_address(recovered_address)

        is_valid = recovered_address_normalized == expected_address_normalized

        if is_valid:
            logger.info(f"[SIG_VERIFY] ✅ Signature valid for {expected_address_normalized}")
        else:
            logger.warning(
                f"[SIG_VERIFY] ❌ Signature verification failed. "
                f"Expected: {expected_address_normalized} Recovered: {recovered_address_normalized}"
            )

        return is_valid

    except Exception as e:
        logger.error(f"[SIG_VERIFY] Error during verification: {e}", exc_info=True)
        return False
