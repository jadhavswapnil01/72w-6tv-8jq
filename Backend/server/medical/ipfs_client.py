import io
import logging
import httpx
import asyncio
from typing import Optional, Dict
import os

logger = logging.getLogger(__name__)

class MedicalIPFSClient:
    def __init__(self, api_url: str = None):
        # FIX: Priority to Environment Variable for Docker compatibility
        self.api_url = api_url or os.getenv('MEDICAL_IPFS_API_URL', 'http://ipfs:5001/api/v0').rstrip('/')
        self.client = httpx.AsyncClient(timeout=30)

    async def connect(self) -> bool:
        try:
            response = await self.client.post(f"{self.api_url}/id")
            if response.status_code == 200:
                data = response.json()
                logger.info(f"Medical IPFS connected. Peer ID: {data.get('ID')}")
                return True
        except Exception as e:
            logger.error(f"IPFS connection failed: {e}")
        return False

    async def is_connected(self) -> bool:
        return await self.connect()

    async def add_file(self, file_content: bytes, filename: str = None) -> Optional[str]:
        files = {
            'file': (filename or 'file', file_content, 'application/octet-stream')
        }

        try:
            response = await self.client.post(f"{self.api_url}/add", files=files)
            if response.status_code == 200:
                return response.json().get('Hash')
            logger.error(f"IPFS add failed: {response.text}")
        except Exception as e:
            logger.error(f"IPFS add failed: {e}")
        return None

    async def get_file(self, cid: str) -> Optional[bytes]:
        try:
            response = await self.client.post(
                f"{self.api_url}/cat",
                params={'arg': cid}
            )
            if response.status_code == 200:
                return response.content
        except Exception as e:
            logger.error(f"IPFS get failed: {e}")
        return None

    async def pin_file(self, cid: str) -> bool:
        try:
            response = await self.client.post(
                f"{self.api_url}/pin/add",
                params={'arg': cid}
            )
            return response.status_code == 200
        except Exception as e:
            logger.error(f"Pin failed: {e}")
            return False

    async def get_node_info(self) -> Dict:
        try:
            ver = await self.client.post(f"{self.api_url}/version")
            node = await self.client.post(f"{self.api_url}/id")
            return {
                "status": "connected",
                "version": ver.json().get('Version'),
                "node_id": node.json().get('ID')
            }
        except Exception as e:
            return {"status": "error", "error": str(e)}

medical_ipfs_client = MedicalIPFSClient()
